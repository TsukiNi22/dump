#!/bin/bash
# Real state of the setups (sourced only, never executed: by dump.sh after utils.sh, root)
set -euo pipefail
#   status_of <id>         "<state>|<text>", state: on (set up), partial, off (not set up), info (a fact, no state)
#   sub_note <id> <do>     "<state>|<text>" of an action of a sub-menu (current choice...), empty when none
#   print_status           table of every setup in the terminal (dump status)
# The results are cached in $DUMP_STATE_DIR/status (status_reset after each run)

STATUS_IDS=(update keys pam lock intruder dotfile package custom ai n8n git grub wayland)
STATUS_GRUB_FILE="/etc/default/grub"
STATUS_PLYMOUTH_CONF="/etc/plymouth/plymouthd.conf"
STATUS_PLYMOUTH_DEFAULTS="/usr/share/plymouth/plymouthd.defaults"
STATUS_USB_RULE="/etc/udev/rules.d/80-usb-lock.rules"
STATUS_POWER_RULE="/etc/udev/rules.d/80-power-shutdown.rules"
STATUS_INTRUDER_SERVICE="/etc/systemd/system/usb-capture.service"
STATUS_INTRUDER_LISTENER="/usr/local/bin/usb-capture-listener.sh"
STATUS_PAM_BLOCK="# >>> dump_script pam_usb >>>"
STATUS_PAM_DEB_PROFILE="/usr/share/pam-configs/dump-pam-usb"
STATUS_N8N_QUADLET=".config/containers/systemd/n8n.container" # In the home of the user
STATUS_ORDER_SERVICE="/etc/systemd/system/dump-boot-order.service"

# =========================
# Cache
# =========================
status_dir() {
    [[ -n "${DUMP_STATE_DIR:-}" ]] && echo "$DUMP_STATE_DIR/status"
}

# Output of a function, cached: cached <key> <function> [arg...]
cached() {
    local key="${1//\//_}"
    local dir
    shift

    dir=$(status_dir)
    if [[ -n "$dir" && -f "$dir/$key" ]]; then
        cat "$dir/$key"
        return 0
    fi
    if [[ -z "$dir" ]]; then
        "$@"
        return 0
    fi
    command mkdir -p "$dir"
    # Written aside then moved: another process (preview, list) never reads half of it
    "$@" > "$dir/$key.$$" 2> /dev/null || true
    mv -f "$dir/$key.$$" "$dir/$key"
    cat "$dir/$key"
}

status_reset() {
    local dir

    dir=$(status_dir)
    [[ -n "$dir" ]] && rm -rf "$dir"
    return 0
}

# =========================
# Helpers
# =========================
# Value of a variable of /etc/default/grub without its quotes
status_grub_var() {
    [[ -f "$STATUS_GRUB_FILE" ]] || return 0
    sed -n "s/^$1=//p" "$STATUS_GRUB_FILE" | tail -n 1 | sed -e 's/^"\(.*\)"$/\1/' -e "s/^'\(.*\)'$/\1/"
}

# on / partial / off from <found> of <total>: count_state <found> <total>
count_state() {
    if [[ "$1" -eq "$2" ]]; then
        echo "on"
    elif [[ "$1" -gt 0 ]]; then
        echo "partial"
    else
        echo "off"
    fi
}

# State of a set of items, short to fit in the list: "on|all set up (4/4)", "partial|missing: a, b (2/4)",
# "off|not set up (0/4)": items_state <found names, one per line> <every name>...
items_state() {
    local found="$1"
    local -a missing=()
    local name
    local total
    local count

    shift
    total=$#
    for name in "$@"; do
        if ! \grep -qxF -- "$name" <<< "$found"; then
            missing+=("$name")
        fi
    done
    count=$((total - ${#missing[@]}))
    if [[ "$count" -eq "$total" ]]; then
        echo "on|all set up ($count/$total)"
    elif [[ "$count" -gt 0 ]]; then
        echo "partial|missing: $(joined "${missing[@]}") ($count/$total)"
    else
        echo "off|not set up (0/$total)"
    fi
}

# First UEFI entries "a > b > c" of uefi_entries, short labels (Windows Boot Manager -> Windows): fit in the list
short_order() {
    head -n 3 <<< "$1" | cut -f 4 | sed 's/^Windows Boot Manager$/Windows/' | paste -sd '>' | sed 's/>/ > /g'
}

# "a, b" of the names whose check passed: joined <name>...
joined() {
    local text=""
    local name

    for name in "$@"; do
        text+="${text:+, }$name"
    done
    echo "$text"
}

# UEFI entries "<num>\t<active>\t<key>\t<label>" (boot order first), empty without UEFI / efibootmgr
uefi_entries() {
    if [[ -d /sys/firmware/efi ]] && command -v efibootmgr > /dev/null; then
        bash "$SCRIPT_DIR/grub_plymouth/boot-order.sh" list 2> /dev/null || true
    fi
}

# EFI folder of the entry the system started from (\efi\fedora\)
this_efi_dir() {
    local current
    local key

    current=$(efibootmgr 2> /dev/null | awk '/^BootCurrent:/ {print $2}')
    key=$(awk -F'\t' -v num="$current" '$1 == num {print $3}' <<< "$(cached uefi_entries uefi_entries)")
    if [[ -n "$key" && "$key" != label:* ]]; then
        echo "${key%\\*}\\"
    fi
}

# Boot mode: "menu|GRUB menu at each boot (10 s)" / "direct|<label> starts directly" / "" (no UEFI / no GRUB)
boot_mode() {
    local entries
    local first_key
    local first_label
    local style
    local timeout
    local this_dir

    entries=$(cached uefi_entries uefi_entries)
    style=$(status_grub_var GRUB_TIMEOUT_STYLE)
    timeout=$(status_grub_var GRUB_TIMEOUT)
    if [[ -z "$entries" ]]; then
        [[ -f "$STATUS_GRUB_FILE" && "$style" != "hidden" ]] && echo "menu|GRUB menu at each boot"
        return 0
    fi
    first_key=$(head -n 1 <<< "$entries" | cut -f 3)
    first_label=$(head -n 1 <<< "$entries" | cut -f 4)
    this_dir=$(cached this_efi_dir this_efi_dir)
    if [[ -n "$this_dir" && "$first_key" == "$this_dir"* && "$style" != "hidden" && -f "$STATUS_GRUB_FILE" ]]; then
        if [[ "$timeout" == "-1" ]]; then
            echo "menu|GRUB menu at each boot (waits for a choice)"
        else
            echo "menu|GRUB menu at each boot (${timeout:-?} s)"
        fi
    else
        echo "direct|${first_label/#Windows Boot Manager/Windows} directly"
    fi
}

plymouth_theme() {
    local theme=""

    if [[ -f "$STATUS_PLYMOUTH_CONF" ]]; then
        theme=$(sed -n 's/^Theme=//p' "$STATUS_PLYMOUTH_CONF" | tail -n 1)
    fi
    if [[ -z "$theme" && -f "$STATUS_PLYMOUTH_DEFAULTS" ]]; then
        theme=$(sed -n 's/^Theme=//p' "$STATUS_PLYMOUTH_DEFAULTS" | tail -n 1)
    fi
    echo "$theme"
}

intruder_mode() {
    if [[ ! -f "$STATUS_INTRUDER_SERVICE" ]]; then
        return 0
    fi
    if [[ -f "$STATUS_INTRUDER_LISTENER" ]] && \grep -q '^MODE=' "$STATUS_INTRUDER_LISTENER"; then
        sed -n 's/^MODE="\(.*\)"$/\1/p' "$STATUS_INTRUDER_LISTENER"
    else
        echo "interval" # Install of before the modes: a picture every second while locked
    fi
}

intruder_interval() {
    if [[ -f "$STATUS_INTRUDER_LISTENER" ]]; then
        sed -n 's/^INTERVAL="\(.*\)"$/\1/p' "$STATUS_INTRUDER_LISTENER"
    fi
}

pam_active() {
    if [[ "$OS_FAMILY" == "deb" ]]; then
        [[ -f "$STATUS_PAM_DEB_PROFILE" ]]
    else
        \grep -qF "$STATUS_PAM_BLOCK" /etc/pam.d/system-auth 2> /dev/null
    fi
}

# Setups of the AI menu installed (one name per line)
ai_installed() {
    [[ -x "$USER_HOME/.local/bin/claude" ]] && echo "Claude Code"
    command -v ollama > /dev/null && echo "Ollama"
    [[ -n "$(ls -A "$USER_HOME/.claude/skills" 2> /dev/null)" ]] && echo "Skills"
    [[ -f "$USER_HOME/.claude/CLAUDE.md" ]] && echo "Skills context"
    return 0
}

# Packages of the Custom Package menu installed (one name per line, universe = its repositories)
custom_installed() {
    local tool

    if compgen -G "/etc/yum.repos.d/*universe*" > /dev/null || compgen -G "/etc/apt/sources.list.d/*universe*" > /dev/null \
        || \grep -qi "universe" /etc/pacman.conf 2> /dev/null; then
        echo "universe"
    fi
    [[ -d /usr/include/utils || -d /usr/local/include/utils ]] && echo "libutils"
    [[ -d /usr/include/brain || -d /usr/local/include/brain ]] && echo "brain"
    for tool in xstyle xdesk xmouse xcluster; do
        command -v "$tool" > /dev/null && echo "$tool"
    done
    return 0
}

# =========================
# Setups
# =========================
status_update() {
    echo "info|last update: $(last_update_text)"
}

status_keys() {
    local text

    if [[ -z "${DUMP_STATE_DIR:-}" ]]; then
        echo "info|chosen in the menu (kept until it closes)"
        return 0
    fi
    load_usbs
    if [[ -z "$MAIN_USBS" && -z "$CANCEL_USBS" ]]; then
        echo "off|none chosen (optional)"
        return 0
    fi
    text="main: ${MAIN_USBS:-none}, cancel: ${CANCEL_USBS:-none}"
    if usbs_any_plugged "$MAIN_USBS"; then
        echo "on|$text"
    else
        echo "partial|$text (no main key plugged)"
    fi
}

status_pam() {
    if pam_active; then
        echo "on|active: password + usb key"
    else
        echo "off|not set up (password only)"
    fi
}

status_lock() {
    if [[ -f "$STATUS_USB_RULE" && -f "$STATUS_POWER_RULE" ]]; then
        echo "on|usb lock + power shutdown"
    elif [[ -f "$STATUS_USB_RULE" ]]; then
        echo "partial|usb lock only"
    elif [[ -f "$STATUS_POWER_RULE" ]]; then
        echo "partial|power shutdown only"
    else
        echo "off|not set up"
    fi
}

status_intruder() {
    local mode
    local interval
    local text

    mode=$(intruder_mode)
    interval=$(intruder_interval)
    interval="${interval:-1}"
    case "$mode" in
        "") echo "off|not set up"; return 0 ;;
        failed) text="a picture at each failed password" ;;
        interval) text="a picture every $interval s while locked" ;;
        both) text="failed passwords + every $interval s while locked" ;;
        *) text="mode $mode" ;;
    esac
    if systemctl is-active --quiet usb-capture.service; then
        echo "on|$text"
    else
        echo "partial|$text (service stopped)"
    fi
}

status_dotfile() {
    local -a found=()

    [[ -d "$USER_HOME/.oh-my-zsh" ]] && found+=("zsh")
    [[ -f "$USER_HOME/.config/nvim/init.lua" ]] && found+=("nvim")
    [[ -f "$USER_HOME/.tmux.conf" ]] && found+=("tmux")
    [[ -d "$USER_HOME/.config/fastfetch" ]] && found+=("fastfetch")
    items_state "$(printf '%s\n' "${found[@]}")" zsh nvim tmux fastfetch
}

status_package() {
    local -a tools=(gh cmake valgrind docker nmap glow code)
    local tool
    local installed=""

    for tool in "${tools[@]}"; do
        command -v "$tool" > /dev/null && installed+="$tool"$'\n'
    done
    items_state "$installed" "${tools[@]}"
}

status_custom() {
    items_state "$(custom_installed)" universe libutils brain xstyle xdesk xmouse xcluster
}

status_ai() {
    items_state "$(ai_installed)" "Claude Code" Ollama Skills "Skills context"
}

status_n8n() {
    if [[ -f "$USER_HOME/$STATUS_N8N_QUADLET" ]]; then
        echo "on|http://localhost:5678"
    else
        echo "off|not set up"
    fi
}

status_git() {
    local name
    local -a found=()

    name=$(run_as_user git config --global user.name 2> /dev/null || true)
    [[ -n "$name" ]] && found+=("user $name")
    [[ -f "$USER_HOME/.ssh/git" ]] && found+=("ssh key")
    if [[ ${#found[@]} -eq 0 ]]; then
        echo "off|not set up"
        return 0
    fi
    echo "$(count_state ${#found[@]} 2)|$(joined "${found[@]}")"
}

status_grub() {
    local mode
    local -a parts=()

    mode=$(cached boot_mode boot_mode)
    [[ -n "$mode" ]] && parts+=("${mode#*|}")
    [[ "$(status_grub_var GRUB_DISABLE_OS_PROBER)" == "false" ]] && parts+=("other OS in GRUB")
    [[ -n "$(plymouth_theme)" ]] && parts+=("plymouth $(plymouth_theme)")
    echo "info|$(joined "${parts[@]}")"
}

status_wayland() {
    local -a found=()

    if command -v Hyprland > /dev/null || command -v hyprland > /dev/null; then
        found+=("hyprland")
    fi
    [[ -d "$USER_HOME/.config/hypr" ]] && found+=("configs")
    if [[ ${#found[@]} -eq 0 ]]; then
        echo "off|not set up"
        return 0
    fi
    echo "$(count_state ${#found[@]} 2)|$(joined "${found[@]}")"
}

# "<state>|<text>" of a setup (empty for an entry without state)
status_of() {
    if declare -F "status_$1" > /dev/null; then
        cached "$1" "status_$1"
    fi
}

# =========================
# Sub-menus
# =========================
# Mark of the current choice: "on|current" when <condition command> passes
current_if() {
    if "$@"; then
        echo "on|current"
    fi
}

grub_note() {
    local entries
    local mode

    case "$1" in
        order)
            entries=$(cached uefi_entries uefi_entries)
            [[ -z "$entries" ]] && return 0
            if [[ -f "$STATUS_ORDER_SERVICE" ]]; then
                echo "on|kept: $(short_order "$entries")"
            else
                echo "info|now: $(short_order "$entries")"
            fi
            ;;
        menu|direct)
            mode=$(cached boot_mode boot_mode)
            if [[ "${mode%%|*}" == "$1" ]]; then
                echo "on|current: ${mode#*|}"
            fi
            ;;
        os-prober)
            if [[ "$(status_grub_var GRUB_DISABLE_OS_PROBER)" == "false" ]]; then
                echo "on|on"
            else
                echo "off|off"
            fi
            ;;
        default) [[ -f "$STATUS_GRUB_FILE" ]] && echo "info|now: $(status_grub_var GRUB_DEFAULT)" ;;
        reboot) [[ -n "$(efibootmgr 2> /dev/null | sed -n 's/^BootNext: //p')" ]] && echo "info|a next boot is set" ;;
        restore) [[ -d /var/lib/dump/boot/last ]] && echo "info|saved $(cat /var/lib/dump/boot/last/date)" ;;
        theme)
            [[ -n "$(status_grub_var GRUB_THEME)" ]] && echo "info|now: $(basename "$(dirname "$(status_grub_var GRUB_THEME)")")"
            ;;
        plymouth) [[ -n "$(plymouth_theme)" ]] && echo "info|now: $(plymouth_theme)" ;;
    esac
    return 0
}

sub_note_raw() {
    local id="$1"
    local action="$2"

    case "$id" in
        pam)
            case "$action" in
                Activate) current_if pam_active ;;
                Deactivate) current_if ! pam_active ;;
            esac
            ;;
        lock)
            case "$action" in
                lock-on) current_if test -f "$STATUS_USB_RULE" ;;
                power-on) current_if test -f "$STATUS_POWER_RULE" ;;
                both-on) current_if test -f "$STATUS_USB_RULE" -a -f "$STATUS_POWER_RULE" ;;
            esac
            ;;
        intruder)
            if [[ "$action" == "Deactivate" ]]; then
                current_if test -z "$(intruder_mode)"
            else
                current_if test "$(intruder_mode)" == "$action"
            fi
            ;;
        n8n)
            case "$action" in
                Activate) current_if test -f "$USER_HOME/$STATUS_N8N_QUADLET" ;;
                Deactivate) current_if test ! -f "$USER_HOME/$STATUS_N8N_QUADLET" ;;
            esac
            ;;
        ai)
            if [[ "$action" != *,* ]] && \grep -qxF -- "$action" <<< "$(ai_installed)"; then
                echo "on|installed"
            fi
            ;;
        custom)
            case "$action" in
                all) [[ "$(custom_installed | \grep -cvx universe)" -eq 6 ]] && echo "on|installed" ;;
                libs) [[ "$(custom_installed | \grep -cxE 'libutils|brain')" -eq 2 ]] && echo "on|installed" ;;
                xsuite) [[ "$(custom_installed | \grep -cxE 'x[a-z]+')" -eq 4 ]] && echo "on|installed" ;;
                *) \grep -qxF -- "$action" <<< "$(custom_installed)" && echo "on|installed" ;;
            esac
            ;;
        git)
            [[ "$action" == "config" && "$(cached git status_git)" == on\|* ]] && echo "on|done"
            ;;
        grub) grub_note "$action" ;;
    esac
    return 0
}

sub_note() {
    cached "$1/$2" sub_note_raw "$1" "$2"
}

# =========================
# Display
# =========================
# Colored state: "● text" (on), "◐ text" (partial), "○ text" (off), "text" (info)
status_text() {
    local state="${1%%|*}"
    local text="${1#*|}"

    case "$state" in
        on) echo "${GREEN}● $text${RESET}" ;;
        partial) echo "${YELLOW}◐ $text${RESET}" ;;
        off) echo "${GREY}○ $text${RESET}" ;;
        *) echo "${GREY}$text${RESET}" ;;
    esac
}

# Table of every setup (dump status)
print_status() {
    local id
    local label
    local width=28

    echo
    echo "  ${BOLD}${MAGENTA}Dump status${RESET} ${GREY}($OS_NAME)${RESET}"
    echo "  ${GREY}$(repeat "─" 70)${RESET}"
    for id in "${STATUS_IDS[@]}"; do
        label=$(main_label "$id")
        printf '  %s%*s %s\n' "$label" $((width - ${#label})) "" "$(status_text "$(status_of "$id")")"
    done
    echo
    echo "  ${GREY}● set up   ◐ partly   ○ not set up${RESET}"
    echo
}
