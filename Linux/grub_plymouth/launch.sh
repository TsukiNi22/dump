#!/bin/bash
# Usage: sudo bash grub_plymouth/launch.sh [--do <action>] (action asked when not given)
# Boot of the computer, one action per run:
#   order      UEFI boot order, chosen entry by entry (put back at each boot if wanted: dump-boot-order.service)
#   menu       GRUB menu at each boot: this system first, Windows & the other systems in its menu, timeout
#   direct     one system started directly at power on (the others: the boot menu key of the firmware, F12...)
#   os-prober  Windows & the other systems in the GRUB menu (on / off)
#   default    default entry of the GRUB menu
#   reboot     reboot once into another entry (BootNext) or into the firmware setup
#   restore    boot state of before the last change, or of before the first change of the dump
#   theme      GRUB theme from a repository with an install.sh
#   plymouth   plymouth theme of plymouth_theme/ (initramfs regenerated)
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$SCRIPT_DIR/../utils.sh"

DO=""
if [[ "${1:-}" == "--do" ]]; then
    DO="${2:-}"
    shift 2
fi

THEME_DIR="$SCRIPT_DIR/plymouth_theme"
PLYMOUTH_THEMES="/usr/share/plymouth/themes"
GRUB_DEFAULT_FILE="/etc/default/grub"
MKINITCPIO_CONF="/etc/mkinitcpio.conf"
BOOT_ORDER="$SCRIPT_DIR/boot-order.sh"
ORDER_SCRIPT="/usr/local/bin/dump-boot-order.sh"
ORDER_SERVICE="dump-boot-order.service"
SAVED_ORDER="/etc/dump/boot-order"
BACKUP_DIR="/var/lib/dump/boot" # original/ (before the first change of the dump), last/ (before the last change)
DIRECT_TIMEOUT=2                # Seconds of the hidden GRUB of the direct mode (Esc held: its menu)
MENU_TIMEOUT=10                 # Timeout given back to a menu that was hidden

case "$OS_FAMILY" in
    rpm) GRUB_CFG="/boot/grub2/grub.cfg"; GRUB_TOOL="grub2" ;;
    *) GRUB_CFG="/boot/grub/grub.cfg"; GRUB_TOOL="grub" ;;
esac

# =========================
# Checks
# =========================
is_uefi() {
    [[ -d /sys/firmware/efi ]]
}

require_uefi() {
    if ! is_uefi; then
        failed "Not a UEFI system (legacy BIOS): no UEFI boot entries"
        return 1
    fi
    ensure_commands "efibootmgr:efibootmgr"
}

require_grub() {
    if [[ ! -f "$GRUB_DEFAULT_FILE" ]]; then
        failed "No $GRUB_DEFAULT_FILE: GRUB isn't the boot loader of this system"
        return 1
    fi
}

# =========================
# Grub
# =========================
# Value of a variable of /etc/default/grub, without its quotes (empty when missing)
grub_var() {
    sed -n "s/^$1=//p" "$GRUB_DEFAULT_FILE" | tail -n 1 | sed -e 's/^"\(.*\)"$/\1/' -e "s/^'\(.*\)'$/\1/"
}

# Set a variable of /etc/default/grub (value written as given: quote it when needed), added when missing
set_grub_var() {
    if grep -q "^$1=" "$GRUB_DEFAULT_FILE"; then
        sed -i "s|^$1=.*|$1=$(escape_sed "$2")|" "$GRUB_DEFAULT_FILE"
    else
        echo "$1=$2" >> "$GRUB_DEFAULT_FILE"
    fi
}

grub_editenv() {
    "$GRUB_TOOL-editenv" - "$@"
}

# grub.cfg generated again from /etc/default/grub and /etc/grub.d
grub_mkconfig() {
    local status=0

    box_open "GRUB-MKCONFIG"
    case "$OS_FAMILY" in
        deb) update-grub ;;
        *) "$GRUB_TOOL-mkconfig" -o "$GRUB_CFG" ;;
    esac || status=1
    box_close "GRUB-MKCONFIG"
    if [[ "$status" -ne 0 ]]; then
        failed "grub.cfg not generated ($GRUB_CFG)"
        return 1
    fi
    ok "grub.cfg generated ($GRUB_CFG)"
}

# "<id>\t<title>" of the top-level entries of grub.cfg (other systems of os-prober, firmware setup...), the fedora
# kernels (BLS entries) aren't in it
grub_entries() {
    [[ -f "$GRUB_CFG" ]] || return 0
    sed -n -e "s/^menuentry '\([^']*\)'.*\$menuentry_id_option '\([^']*\)'.*/\2\t\1/p" \
        -e "/\$menuentry_id_option/! s/^menuentry '\([^']*\)'.*/\t\1/p" "$GRUB_CFG"
}

# The other systems found by os-prober in the menu
list_grub_systems() {
    local id
    local title
    local found=false

    while IFS=$'\t' read -r id title; do
        if [[ "$id" == osprober-* ]]; then
            info "In the GRUB menu: $title"
            found=true
        fi
    done < <(grub_entries)
    if [[ "$found" == false ]]; then
        warning "os-prober found no other system (Windows...) for the GRUB menu"
    fi
}

# =========================
# UEFI entries
# =========================
ENTRIES=""  # "<num>\t<active>\t<key>\t<label>" (boot-order.sh list), loaded by load_entries
THIS_DIR="" # EFI folder of the running system (the entry it started from: \efi\fedora\)

# EFI folder of an entry key (\efi\fedora\shimx64.efi -> \efi\fedora\), empty for an entry without file
key_dir() {
    if [[ -n "$1" && "$1" != label:* ]]; then
        echo "${1%\\*}\\"
    fi
}

load_entries() {
    local current

    ENTRIES=$(bash "$BOOT_ORDER" list) || return 1
    current=$(efibootmgr | awk '/^BootCurrent:/ {print $2}')
    THIS_DIR=$(key_dir "$(awk -F'\t' -v num="$current" '$1 == num {print $3}' <<< "$ENTRIES")")
}

entry_field() {
    awk -F'\t' -v num="$1" -v field="$2" '$1 == num {print $field; exit}' <<< "$ENTRIES"
}

# Choice lines of the entries out of <excluded> (nums separated by spaces): "0003 • Fedora (\efi\fedora\shimx64.efi)"
entry_choices() {
    local excluded=" ${1:-} "
    local num
    local active
    local key
    local label
    local details

    while IFS=$'\t' read -r num active key label; do
        [[ -z "$num" || "$excluded" == *" $num "* ]] && continue
        details="$key"
        if [[ "$key" == label:* ]]; then
            details="no EFI file"
        elif [[ -n "$THIS_DIR" && "$(key_dir "$key")" == "$THIS_DIR" ]]; then
            details+=", this system"
        fi
        if [[ "$active" != 1 ]]; then
            details+=", inactive"
        fi
        echo "$num • $label ($details)"
    done <<< "$ENTRIES"
}

# "Windows Boot Manager > fedora > kali" of entry numbers
order_text() {
    local num
    local text=""

    for num in "$@"; do
        text+="${text:+ > }$(entry_field "$num" 4)"
    done
    echo "${text:-none}"
}

# Boot order: <num>... first, then the others of the current order
set_boot_order() {
    local -a order=("$@")
    local num

    for num in $(efibootmgr | awk '/^BootOrder:/ {gsub(",", " ", $2); print $2}'); do
        if [[ " ${order[*]} " != *" $num "* ]]; then
            order+=("$num")
        fi
    done
    if ! efibootmgr -q -o "$(IFS=,; echo "${order[*]}")"; then
        failed "Boot order not changed (efibootmgr)"
        return 1
    fi
    ok "Boot order: $(order_text "${order[@]}")"
}

# The order is put back at each boot: <num>... first in the saved order too (the next boot would put the old one back)
update_kept_order() {
    local -a order=("$@")
    local key
    local num

    [[ -s "$SAVED_ORDER" ]] || return 0
    while IFS=$'\t' read -r key _; do
        num=$(awk -F'\t' -v key="$key" '$3 == key {print $1; exit}' <<< "$ENTRIES")
        if [[ -n "$num" && " ${order[*]} " != *" $num "* ]]; then
            order+=("$num")
        fi
    done < "$SAVED_ORDER"
    bash "$BOOT_ORDER" save "${order[@]}"
    info "Order kept at each boot updated: $(order_text "${order[@]}")"
}

install_order_service() {
    install_root_file 755 "$BOOT_ORDER" "$ORDER_SCRIPT"
    install_root_file 644 "$SCRIPT_DIR/$ORDER_SERVICE" "/etc/systemd/system/$ORDER_SERVICE"
    systemctl daemon-reload
    systemctl enable "$ORDER_SERVICE" 2> /dev/null
}

remove_order_service() {
    if [[ -f "/etc/systemd/system/$ORDER_SERVICE" ]]; then
        systemctl disable "$ORDER_SERVICE" 2> /dev/null || true
        rm -f "/etc/systemd/system/$ORDER_SERVICE" "$ORDER_SCRIPT"
        systemctl daemon-reload
    fi
    rm -f "$SAVED_ORDER"
}

# =========================
# Backups
# =========================
# Boot state saved before each change: original/ once (before the first change of the dump), last/ each time
save_boot_state() {
    local dir

    for dir in "$BACKUP_DIR/original" "$BACKUP_DIR/last"; do
        if [[ "$dir" == */original && -d "$dir" ]]; then
            continue
        fi
        rm -rf "$dir"
        command mkdir -p "$dir"
        if [[ -f "$GRUB_DEFAULT_FILE" ]]; then
            cp -a "$GRUB_DEFAULT_FILE" "$dir/grub"
            grub_editenv list 2> /dev/null | sed -n 's/^saved_entry=//p' > "$dir/saved_entry" || true
        fi
        if [[ -f "$SAVED_ORDER" ]]; then
            cp -a "$SAVED_ORDER" "$dir/boot-order.saved"
        fi
        if is_uefi && command -v efibootmgr > /dev/null; then
            efibootmgr | awk '/^BootOrder:/ {print $2}' > "$dir/BootOrder"
        fi
        date '+%Y-%m-%d %H:%M' > "$dir/date"
    done
}

# Put back a saved state (folder of save_boot_state)
restore_state() {
    local dir="$1"
    local num
    local -a order=()

    if [[ -f "$dir/grub" ]]; then
        cp "$dir/grub" "$GRUB_DEFAULT_FILE"
        ok "$GRUB_DEFAULT_FILE put back"
        if [[ -s "$dir/saved_entry" ]]; then
            grub_editenv set "saved_entry=$(cat "$dir/saved_entry")" 2> /dev/null || true
        fi
    fi
    if [[ -s "$dir/BootOrder" ]] && is_uefi; then
        load_entries
        # Only the entries that still exist
        for num in $(tr ',' ' ' < "$dir/BootOrder"); do
            if [[ -n "$(entry_field "$num" 1)" ]]; then
                order+=("$num")
            fi
        done
        if [[ ${#order[@]} -gt 0 ]]; then
            set_boot_order "${order[@]}"
        fi
    fi
    if [[ -f "$dir/boot-order.saved" ]]; then
        command mkdir -p "$(dirname "$SAVED_ORDER")"
        cp "$dir/boot-order.saved" "$SAVED_ORDER"
        install_order_service
        ok "Order kept at each boot put back"
    elif [[ -f "$SAVED_ORDER" ]]; then
        remove_order_service
        info "The boot order isn't put back at each boot anymore"
    fi
    if [[ -f "$GRUB_DEFAULT_FILE" ]]; then
        grub_mkconfig
    fi
}

# =========================
# Actions
# =========================
action_order() {
    local -a chosen=()
    local -a choices=()
    local selected
    local keep
    local total

    require_uefi || return 1
    load_entries || return 1
    total=$(grep -c . <<< "$ENTRIES")
    while [[ ${#chosen[@]} -lt "$total" ]]; do
        mapfile -t choices < <(entry_choices "${chosen[*]:-}")
        if ! selected=$(ask_choose "Boot order, entry n°$((${#chosen[@]} + 1)) (chosen: $(order_text "${chosen[@]}"); Done: the others keep their order)" \
            "${choices[@]}" "Done"); then
            skipped "Boot order unchanged"
            return 0
        fi
        [[ "$selected" == "Done" ]] && break
        chosen+=("${selected%% *}")
    done
    if [[ ${#chosen[@]} -eq 0 ]]; then
        skipped "Boot order unchanged (nothing chosen)"
        return 0
    fi
    save_boot_state
    set_boot_order "${chosen[@]}" || return 1
    keep=$(ask_choose "Put this order back at each boot? (a Windows update often puts Windows first again)" \
        "Yes (recommended)" "No") || keep="No"
    if [[ "$keep" == Yes* ]]; then
        bash "$BOOT_ORDER" save "${chosen[@]}"
        install_order_service
        ok "Order put back at each boot ($ORDER_SERVICE): $(order_text "${chosen[@]}")"
    else
        remove_order_service
        info "The boot order isn't put back at each boot"
    fi
}

action_menu() {
    local choice
    local timeout
    local current

    require_grub || return 1
    choice=$(ask_choose "GRUB menu at each boot, it waits:" \
        "Until I choose" "5 seconds" "10 seconds" "Other") || { skipped "Boot mode unchanged"; return 0; }
    case "$choice" in
        "Until I choose") timeout=-1 ;;
        "5 seconds") timeout=5 ;;
        "10 seconds") timeout=10 ;;
        *)
            timeout=$(ask_input "Seconds before the default entry starts (-1: until I choose):" "$MENU_TIMEOUT") \
                || { skipped "Boot mode unchanged"; return 0; }
            if [[ ! "$timeout" =~ ^-?[0-9]+$ ]]; then
                failed "'$timeout' is not a number"
                return 1
            fi
            ;;
    esac
    ensure_commands "os-prober:os-prober" || warning "os-prober can't be installed: only this system in the menu"
    save_boot_state
    set_grub_var GRUB_TIMEOUT_STYLE menu
    set_grub_var GRUB_TIMEOUT "$timeout"
    set_grub_var GRUB_DISABLE_OS_PROBER false
    # fedora hides the menu after a good boot when menu_auto_hide is set
    if [[ "$OS_FAMILY" == "rpm" ]]; then
        grub_editenv unset menu_auto_hide 2> /dev/null || true
    fi
    grub_mkconfig || return 1
    list_grub_systems
    # The GRUB of this system first: its menu shows at power on
    if is_uefi && ensure_commands "efibootmgr:efibootmgr"; then
        load_entries
        current=$(efibootmgr | awk '/^BootCurrent:/ {print $2}')
        if [[ -n "$current" ]] && set_boot_order "$current"; then
            update_kept_order "$current"
        fi
    fi
    if [[ "$timeout" -lt 0 ]]; then
        ok "GRUB menu at each boot, it waits for your choice"
    else
        ok "GRUB menu at each boot, the default entry starts after $timeout s"
    fi
}

action_direct() {
    local -a choices=()
    local selected
    local num
    local key
    local timeout

    require_uefi || return 1
    load_entries || return 1
    mapfile -t choices < <(entry_choices "")
    selected=$(ask_choose "System started directly at power on (the others: boot menu key of the firmware, F12...):" \
        "${choices[@]}") || { skipped "Boot mode unchanged"; return 0; }
    num="${selected%% *}"
    key=$(entry_field "$num" 3)
    save_boot_state
    set_boot_order "$num" || return 1
    update_kept_order "$num"
    if [[ -f "$GRUB_DEFAULT_FILE" ]]; then
        if [[ -n "$THIS_DIR" && "$(key_dir "$key")" == "$THIS_DIR" ]]; then
            # This system first: its GRUB is hidden (its menu shows when Esc / Shift is held at the start)
            set_grub_var GRUB_TIMEOUT_STYLE hidden
            set_grub_var GRUB_TIMEOUT "$DIRECT_TIMEOUT"
            info "GRUB hidden: hold Esc (or Shift) at power on to see its menu"
        else
            # Another system first: the GRUB menu shows when it is chosen in the boot menu of the firmware
            if [[ "$(grub_var GRUB_TIMEOUT_STYLE)" == "hidden" ]]; then
                set_grub_var GRUB_TIMEOUT_STYLE menu
                set_grub_var GRUB_TIMEOUT "$MENU_TIMEOUT"
            fi
            timeout=$(grub_var GRUB_TIMEOUT)
            info "The GRUB menu shows when it is chosen in the boot menu of the firmware (timeout: ${timeout:-?} s)"
        fi
        grub_mkconfig || return 1
    fi
    ok "$(entry_field "$num" 4) starts directly at power on"
}

action_os_prober() {
    require_grub || return 1
    save_boot_state
    if [[ "$(grub_var GRUB_DISABLE_OS_PROBER)" == "false" ]]; then
        set_grub_var GRUB_DISABLE_OS_PROBER true
        grub_mkconfig || return 1
        ok "Windows & the other systems removed from the GRUB menu"
        return 0
    fi
    ensure_commands "os-prober:os-prober" || return 1
    set_grub_var GRUB_DISABLE_OS_PROBER false
    grub_mkconfig || return 1
    list_grub_systems
    ok "Windows & the other systems added to the GRUB menu"
}

# The newest kernel of this system (fedora: BLS entry through grubby)
default_newest() {
    local kernel

    case "$OS_FAMILY" in
        rpm)
            set_grub_var GRUB_DEFAULT saved
            kernel=$(find /boot -maxdepth 1 -name 'vmlinuz-*' ! -name '*rescue*' | sort -V | tail -n 1)
            if [[ -n "$kernel" ]]; then
                grubby --set-default="$kernel" > /dev/null
            fi
            ;;
        *) set_grub_var GRUB_DEFAULT 0 ;;
    esac
}

action_default() {
    local newest="This system (newest kernel, follows the updates)"
    local -a choices=("$newest")
    local selected
    local id
    local title
    local chosen_id=""

    require_grub || return 1
    while IFS=$'\t' read -r id title; do
        if [[ -n "$title" ]]; then
            choices+=("$title")
        fi
    done < <(grub_entries)
    if [[ "$(grub_var GRUB_DISABLE_OS_PROBER)" != "false" ]]; then
        info "Windows & the other systems aren't in the GRUB menu: 'Windows & other systems in GRUB' adds them"
    fi
    selected=$(ask_choose "Default entry of the GRUB menu:" "${choices[@]}") \
        || { skipped "GRUB default entry unchanged"; return 0; }
    save_boot_state
    if [[ "$selected" == "$newest" ]]; then
        default_newest
    else
        while IFS=$'\t' read -r id title; do
            if [[ "$title" == "$selected" ]]; then
                chosen_id="${id:-$title}"
                break
            fi
        done < <(grub_entries)
        set_grub_var GRUB_DEFAULT "\"$chosen_id\""
    fi
    grub_mkconfig || return 1
    ok "GRUB default entry: $selected"
}

action_reboot() {
    local -a choices=()
    local firmware="Firmware setup (BIOS / UEFI)"
    local selected
    local num
    local when

    require_uefi || return 1
    load_entries || return 1
    mapfile -t choices < <(entry_choices "")
    selected=$(ask_choose "Reboot once to (the boot order doesn't change):" "${choices[@]}" "$firmware") \
        || { skipped "Reboot"; return 0; }
    if [[ "$selected" == "$firmware" ]]; then
        ask_choose "Reboot into the firmware setup now?" "Reboot now" > /dev/null || { skipped "Reboot"; return 0; }
        info "Rebooting into the firmware setup..."
        sleep 1
        systemctl reboot --firmware-setup
        return 0
    fi
    num="${selected%% *}"
    if ! efibootmgr -q -n "$num"; then
        failed "Next boot not set (efibootmgr)"
        return 1
    fi
    ok "Next boot only: $(entry_field "$num" 4) (BootNext $num, 'efibootmgr -N' cancels it)"
    when=$(ask_choose "Reboot now?" "Reboot now" "Later (the next boot goes there once)") || when="Later"
    if [[ "$when" == "Reboot now" ]]; then
        info "Rebooting..."
        sleep 1
        systemctl reboot
    fi
}

action_restore() {
    local -a choices=()
    local selected
    local dir
    local tmp

    if [[ -d "$BACKUP_DIR/last" ]]; then
        choices+=("Before the last change ($(cat "$BACKUP_DIR/last/date"))")
    fi
    if [[ -d "$BACKUP_DIR/original" ]]; then
        choices+=("Before the first change of the dump ($(cat "$BACKUP_DIR/original/date"))")
    fi
    if [[ ${#choices[@]} -eq 0 ]]; then
        info "No boot change saved yet: nothing to restore"
        return 0
    fi
    selected=$(ask_choose "Restore the boot state:" "${choices[@]}") || { skipped "Restore"; return 0; }
    case "$selected" in
        "Before the last change"*) dir="$BACKUP_DIR/last" ;;
        *) dir="$BACKUP_DIR/original" ;;
    esac
    # The current state is saved first (the restore can be undone too)
    tmp=$(mktemp -d)
    cp -a "$dir/." "$tmp/"
    save_boot_state
    restore_state "$tmp"
    rm -rf "$tmp"
    ok "Boot state restored: ${selected,}"
}

action_theme() {
    local repo_url
    local clone_dir
    local status=0

    ensure_commands "git:git" || return 1
    repo_url=$(ask_input "Link of a GRUB theme repository (with an install.sh):") || repo_url=""
    if [[ -z "$repo_url" ]]; then
        skipped "GRUB theme"
        return 0
    fi
    clone_dir=$(mktemp -d)
    run_step "DOWNLOAD-GRUB-THEME" "Download of the GRUB theme" git clone --depth 1 "$repo_url" "$clone_dir" || status=1
    if [[ "$status" -eq 0 && ! -f "$clone_dir/install.sh" ]]; then
        failed "No install.sh in $repo_url"
        status=1
    fi
    if [[ "$status" -eq 0 ]]; then
        save_boot_state
        run_step "INSTALLATION-GRUB-THEME" "Installation of the GRUB theme" \
            bash -c 'cd "$0" && bash install.sh < /dev/null' "$clone_dir" || status=1
    fi
    rm -rf "$clone_dir"
    return "$status"
}

# Arch: the plymouth hook in the initramfs, after udev / systemd (arch wiki)
setup_mkinitcpio_hook() {
    if grep -qE '^HOOKS=.*\bplymouth\b' "$MKINITCPIO_CONF"; then
        ok "Plymouth hook already in $MKINITCPIO_CONF"
        return 0
    fi
    cp -f "$MKINITCPIO_CONF" "$MKINITCPIO_CONF.dump_script.bak"
    sed -i -E '/^HOOKS=/ s/\b(systemd|udev)\b/\1 plymouth/' "$MKINITCPIO_CONF"
    if ! grep -qE '^HOOKS=.*\bplymouth\b' "$MKINITCPIO_CONF"; then
        warning "No udev / systemd hook in $MKINITCPIO_CONF: add 'plymouth' to HOOKS yourself"
        return 0
    fi
    ok "Plymouth hook added in $MKINITCPIO_CONF"
}

# Kernel parameters showing the splash: fedora "rhgb quiet" (in GRUB_CMDLINE_LINUX, and in the BLS entries through
# grubby: grub2-mkconfig doesn't change them), the others "quiet splash" in GRUB_CMDLINE_LINUX(_DEFAULT)
setup_splash() {
    local kernel_args

    if [[ ! -f "$GRUB_DEFAULT_FILE" ]]; then
        warning "No $GRUB_DEFAULT_FILE (not grub): add 'quiet splash' to the kernel parameters of your boot loader"
        return 0
    fi
    if [[ "$OS_FAMILY" == "rpm" ]] && command -v grubby > /dev/null; then
        if ! grep -qE '^GRUB_CMDLINE_LINUX=.*\brhgb\b' "$GRUB_DEFAULT_FILE"; then
            save_boot_state
            sed -i -E '/^GRUB_CMDLINE_LINUX=/ { s/\b(rhgb|quiet)\b ?//g; s/="/="rhgb quiet /; s/ "$/"/ }' \
                "$GRUB_DEFAULT_FILE"
        fi
        # Captured first, no pipe into grep -q: it ends the pipe early (SIGPIPE, the test fails under pipefail)
        kernel_args=$(grubby --info=ALL 2> /dev/null | grep '^args=' || true)
        if grep -qvE '\brhgb\b' <<< "$kernel_args"; then
            grubby --update-kernel=ALL --args="rhgb quiet"
            ok "Kernel parameters: rhgb quiet added (every kernel)"
        else
            ok "Splash already in the kernel parameters (rhgb)"
        fi
        return 0
    fi
    if grep -qE '^GRUB_CMDLINE_LINUX(_DEFAULT)?=.*\b(splash|rhgb)\b' "$GRUB_DEFAULT_FILE"; then
        ok "Splash already in the kernel parameters"
        return 0
    fi
    save_boot_state
    if grep -q '^GRUB_CMDLINE_LINUX_DEFAULT=' "$GRUB_DEFAULT_FILE"; then
        sed -i -E '/^GRUB_CMDLINE_LINUX_DEFAULT=/ { s/\bquiet\b ?//; s/="/="quiet splash /; s/ "$/"/ }' "$GRUB_DEFAULT_FILE"
    else
        echo 'GRUB_CMDLINE_LINUX_DEFAULT="quiet splash"' >> "$GRUB_DEFAULT_FILE"
    fi
    ok "Kernel parameters: $(grep '^GRUB_CMDLINE_LINUX_DEFAULT=' "$GRUB_DEFAULT_FILE")"
    grub_mkconfig
}

action_plymouth() {
    local theme_path
    local theme_name
    local status=0

    install_packages gum dracut plymouth plymouth-scripts plymouth-plugin-script plymouth-system-theme || return 1
    theme_path=$(find "$THEME_DIR" -mindepth 1 -maxdepth 1 -type d | head -n 1)
    if [[ -z "$theme_path" ]]; then
        failed "No plymouth theme found in $THEME_DIR"
        return 1
    fi
    theme_name=$(basename "$theme_path")
    info "Plymouth theme used: $theme_path"
    rm -rf "${PLYMOUTH_THEMES:?}/$theme_name"
    cp -r "$theme_path" "$PLYMOUTH_THEMES/"
    restorecon -R "$PLYMOUTH_THEMES/$theme_name" 2> /dev/null || true
    ok "Plymouth theme copied"
    if [[ "$OS_FAMILY" == "arch" ]]; then
        setup_mkinitcpio_hook
    fi
    setup_splash || warning "grub.cfg not regenerated: run the grub mkconfig of your system"
    # The initramfs embeds the theme: regenerated (can take a while)
    # fedora: dracut / debian: update-initramfs (both through -R), arch: mkinitcpio
    info "Start regeneration of the initramfs"
    case "$OS_FAMILY" in
        arch) plymouth-set-default-theme "$theme_name" && mkinitcpio -P ;;
        *) plymouth-set-default-theme -R "$theme_name" ;;
    esac || status=1
    if [[ "$status" -ne 0 ]]; then
        failed "Plymouth theme selection ($theme_name)"
        return 1
    fi
    ok "Plymouth setup ($theme_name): visible at the next boot"
}

# =========================
# Program
# =========================
ACTIONS=(
    "order|Boot order (UEFI)"
    "menu|Boot mode: GRUB menu at each boot"
    "direct|Boot mode: one system started directly"
    "os-prober|Windows & other systems in GRUB (on / off)"
    "default|GRUB default entry"
    "reboot|Reboot once to..."
    "restore|Restore the boot"
    "theme|GRUB theme"
    "plymouth|Plymouth theme"
)

if [[ -z "$DO" ]]; then
    labels=()
    for action in "${ACTIONS[@]}"; do
        labels+=("${action#*|}")
    done
    choice=$(ask_choose "Grub & Plymouth:" "${labels[@]}") || { skipped "Grub & Plymouth"; exit 0; }
    for action in "${ACTIONS[@]}"; do
        if [[ "${action#*|}" == "$choice" ]]; then
            DO="${action%%|*}"
        fi
    done
fi
case "$DO" in
    order) action_order ;;
    menu) action_menu ;;
    direct) action_direct ;;
    os-prober) action_os_prober ;;
    default) action_default ;;
    reboot) action_reboot ;;
    restore) action_restore ;;
    theme) action_theme ;;
    plymouth) action_plymouth ;;
    *)
        failed "Unknown action '$DO' (order, menu, direct, os-prober, default, reboot, restore, theme, plymouth)"
        exit 1
        ;;
esac
