#!/bin/bash
# Usage: sudo bash pam_usb/launch.sh [--do Activate | Deactivate] [<main usbs> [<cancel usbs>]]
# (lists: "<vendor-id>:<device-id>,...", action asked when not given)
# Build pam_usb and require a main usb key in the auth stack (password AND one of the keys), deactivate it without usb
# (the cancel keys never unlock anything)
# Fedora-like / arch-like: marked block at the start of the auth stack, debian-like: pam-auth-update profile
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$SCRIPT_DIR/../utils.sh"

DO=""
if [[ "${1:-}" == "--do" ]]; then
    DO="${2:-}"
    shift 2
fi
MAIN_USBS="${1:-}"
CANCEL_USBS="${2:-}"
PAM_USB_REPO="https://github.com/mcdope/pam_usb.git"
PAM_BLOCK_START="# >>> dump_script pam_usb >>>"
PAM_BLOCK_END="# <<< dump_script pam_usb <<<"
PAM_LINE_REQUIRED="auth        required                                     pam_usb.so"
PAM_LINE_SUFFICIENT="auth        sufficient                                   pam_usb.so"
DEB_PROFILE="/usr/share/pam-configs/dump-pam-usb" # Own debian profile (the one of pam_usb makes the usb sufficient alone)
DEB_PAM_USB_PROFILE="/usr/share/pam-configs/libpam-usb"

# =========================
# Pam stack
# =========================
# Folder of the pam modules of this system (where pam_unix.so is)
pam_module_dir() {
    local module

    module=$(find /usr/lib64 /usr/lib /lib64 /lib -path '*/security/pam_unix.so' 2> /dev/null | head -n 1)
    dirname "$module"
}

# Auth files holding the block: fedora (authselect) system-auth & password-auth, arch system-auth
pam_files() {
    case "$OS_FAMILY" in
        rpm) echo "/etc/pam.d/system-auth /etc/pam.d/password-auth" ;;
        arch) echo "/etc/pam.d/system-auth" ;;
    esac
}

# Fedora: the authselect files rebuilt from the current profile (removes any old manual edit)
authselect_reset() {
    local profile

    if [[ "$OS_FAMILY" != "rpm" ]] || ! command -v authselect > /dev/null; then
        return 0
    fi
    profile=$(authselect current --raw 2> /dev/null) || return 0
    # shellcheck disable=SC2086 # <profile> <feature...>
    authselect select $profile --force > /dev/null
    ok "Pam files rebuilt by authselect ($profile)"
}

# Remove pam_usb from the auth stack (the lines of a block that were changed are put back: "#orig <line>")
pam_disable() {
    local file

    if [[ "$OS_FAMILY" == "deb" ]]; then
        if [[ -f "$DEB_PROFILE" ]]; then
            pam-auth-update --package --remove dump-pam-usb
            rm -f "$DEB_PROFILE"
        fi
        ok "Pam usb removed from the debian auth stack"
        return 0
    fi
    authselect_reset
    for file in $(pam_files); do
        if [[ -f "$file" ]]; then
            awk -v start="$PAM_BLOCK_START" -v end="$PAM_BLOCK_END" '
                $0 == start { inside = 1; next }
                $0 == end { inside = 0; next }
                inside && /^#orig / { print substr($0, 7) }
                !inside { print }
            ' "$file" > "$file.dump_script" && cat "$file.dump_script" > "$file" && rm -f "$file.dump_script"
            ok "Pam usb removed from $file"
        fi
    done
}

# Require pam_usb in the auth stack (password AND usb key, no module can skip the key)
pam_enable() {
    local file

    if [[ "$OS_FAMILY" == "deb" ]]; then
        # The profile of pam_usb (usb alone, enabled by default) must not be applied by a next pam-auth-update
        rm -f "$DEB_PAM_USB_PROFILE"
        # The profile lines of a field start with a tab (pam-auth-update format)
        printf '%s\n' \
            "Name: pam_usb required (dump_script: password AND usb key)" \
            "Default: yes" \
            "Priority: 0" \
            "Auth-Type: Additional" \
            "Auth:" \
            "$(printf '\trequired\tpam_usb.so')" > "$DEB_PROFILE"
        pam-auth-update --package --enable dump-pam-usb
        ok "Pam usb added to the debian auth stack (pam-auth-update)"
        return 0
    fi
    pam_disable
    for file in $(pam_files); do
        # Password first, the key after (asked before the key is checked: a key still waking up after a resume has
        # the time to be seen, one prompt only)
        # - "sufficient pam_unix" stack (fedora): pam_unix requisite then pam_usb sufficient, a fingerprint skips the
        #   password only (never the key)
        # - other stacks (arch): pam_usb required after the last auth line
        awk -v start="$PAM_BLOCK_START" -v end="$PAM_BLOCK_END" \
            -v usb_sufficient="$PAM_LINE_SUFFICIENT" -v usb_required="$PAM_LINE_REQUIRED" \
            -v unix_mode="$(grep -qE '^auth[[:space:]]+sufficient[[:space:]]+pam_unix\.so' "$file" && echo 1)" '
            function block(old, new1, new2) {
                print start; print "#orig " old; print new1; if (new2 != "") print new2; print end
            }
            unix_mode && /^auth[[:space:]]+sufficient[[:space:]]+pam_fprintd\.so/ {
                line = $0; sub(/sufficient/, "[success=1 default=ignore]", line); block($0, line, ""); next
            }
            unix_mode && /^auth[[:space:]]+sufficient[[:space:]]+pam_unix\.so/ {
                line = $0; sub(/sufficient/, "requisite ", line); block($0, line, usb_sufficient); next
            }
            unix_mode { print; next }
            { lines[++count] = $0; if (/^-?auth[[:space:]]/) last = count }
            END {
                for (i = 1; i <= count; i++) {
                    print lines[i]
                    if (i == last) { print start; print usb_required; print end }
                }
            }
        ' "$file" > "$file.dump_script" && cat "$file.dump_script" > "$file" && rm -f "$file.dump_script"
        ok "Pam usb required in $file (password first, then the key)"
    done
}

# =========================
# Program
# =========================
CHOICE="$DO"
if [[ -z "$CHOICE" ]]; then
    CHOICE="Deactivate"
    if usbs_any_plugged "$MAIN_USBS"; then
        CHOICE=$(ask_choose "Pam usb:" "Activate" "Deactivate") || CHOICE="Cancel"
    fi
fi
case "$CHOICE" in
    "Activate") ;;
    "Deactivate") pam_disable; exit 0 ;;
    "Cancel") skipped "Pam usb"; exit 0 ;;
    *) failed "Unknown action '$CHOICE' (Activate, Deactivate)"; exit 1 ;;
esac
# Without a main key plugged the stack would need a key nobody can check now: every login blocked !!!
if ! usbs_any_plugged "$MAIN_USBS"; then
    failed "No main usb plugged: the activation needs one (Deactivate works without)"
    exit 1
fi
install_packages gum gcc make git python3 pkgconf-pkg-config pam-devel libxml2-devel glib2-devel \
    udisks-devel libudisks2-devel libevdev-devel || exit 1

# Build, installed in the pam folder of this system (the Makefile guesses it wrong on arch)
PAM_DIR=$(pam_module_dir)
if [[ -z "$PAM_DIR" || "$PAM_DIR" == "." ]]; then
    failed "Can't find the pam modules folder (pam_unix.so)"
    exit 1
fi
build_dir=$(mktemp -d)
trap 'rm -rf "$build_dir"' EXIT
box_open "DOWNLOAD-PAM-USB"
build_status=0
git clone --depth 1 "$PAM_USB_REPO" "$build_dir" \
    && make -C "$build_dir" > /dev/null \
    && make -C "$build_dir" install LIBDIR="${PAM_DIR#/}" PAM_USB_DEST="$PAM_DIR" > /dev/null \
    || build_status=1
box_close "DOWNLOAD-PAM-USB"

# A missing module (or library) in the auth stack would block every login !!!
if [[ "$build_status" -ne 0 || ! -f "$PAM_DIR/pam_usb.so" ]]; then
    failed "Build of pam usb ($PAM_DIR/pam_usb.so not installed)"
    exit 1
fi
if [[ "$(ldd "$PAM_DIR/pam_usb.so")" == *"not found"* ]]; then
    failed "pam_usb.so misses libraries: $(ldd "$PAM_DIR/pam_usb.so" | grep 'not found' | awk '{print $1}' | tr '\n' ' ')"
    exit 1
fi
ok "Download pam usb ($PAM_DIR/pam_usb.so)"

if ! bash "$SCRIPT_DIR/set-file.sh" "$MAIN_USBS" "$CANCEL_USBS"; then
    failed "Setup of the pam usb config"
    exit 1
fi
pam_enable
ok "Pam usb: password AND a main usb key required to log in"
