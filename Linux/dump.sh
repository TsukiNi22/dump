#!/bin/bash
# Usage: sudo bash dump.sh [update | status | <setup>]
#   (nothing)  loading screen (S: system update, any other key: the menu), then the menu
#   update     loading screen running the system update, then the menu
#   status     state of every setup in the terminal (nothing is run)
#   <setup>    the menu opened on a setup: keys, pam, lock, intruder, dotfile, package, custom, ai, n8n, git, grub,
#              wayland (usb = keys, boot / plymouth = grub)
#
# Everything happens in one fzf window: the main menu (📂 opens the sub-menu of a setup, ➜ option of the dump,
# ⚙️ runs: enter twice) and the sub-menus (their actions, ↩ Back / esc: main menu). A setup runs in the background
# (ctrl-c stops it), its output is shown live on the right and its questions are asked in the list of the window
# (utils.sh ask_* -> fzf --listen API); after it the cursor is back on the entry that ran.
# Internal modes called by fzf (state shared in $DUMP_STATE_DIR):
#   --entries               print the entries of the current menu
#   --header                print the header (legend, keys, armed run, running / last setup)
#   --prompt                print the prompt (menu, sub-menu or running)
#   --input                 print the fzf actions of the input line (hidden while a task runs)
#   --preview <n>           details of the entry n + its state + its last / running output
#   --action <n> <f> <q>    enter: open / run the entry n, or validate a question (<f> = selected items, <q> = query)
#   --escape                esc: cancel a question / an armed run, back to the main menu, or quit
#   --focus <n>             the cursor moved: the armed run is cancelled
#   --interrupt             ctrl-c: stop the running setup, or quit
#   --toggle-log            ctrl-l: switch the preview between the end and the whole output
#   --task <level> <n>      run the entry n of a menu (background)
# The tasks are called by their name (task_of, run_logged) and cleanup by the EXIT trap: shellcheck doesn't see it
# once the program ends with exit
# shellcheck disable=SC2329
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$SCRIPT_DIR/utils.sh"
source "$SCRIPT_DIR/status.sh"

# The fzf of the github releases (when the one of the repositories is too old) is in /usr/local/bin
export PATH="/usr/local/bin:$PATH"
SELF="$SCRIPT_DIR/dump.sh"
SELF_Q=$(printf '%q' "$SELF")
OS_ID=$(. /etc/os-release && echo "${ID:-linux}")
FZF_MIN_VERSION="0.59.0" # show-input / hide-input, the focus event, transform-*
FZF_RELEASES_API="https://api.github.com/repos/junegunn/fzf/releases/latest"
FZF_RELEASES_URL="https://github.com/junegunn/fzf/releases/download"

# =========================
# Menus
# =========================
# Main menu: "<id>|<kind>|<label>", kind: menu (opens the sub-menu of the setup), option (setting of the dump, runs at
# once), run (runs: enter twice), quit
MAIN_ITEMS=(
    "update|run|System Update"
    "keys|option|Usb Keys"
    "pam|menu|Pam Usb"
    "lock|menu|Usb Lock & Power Shutdown"
    "intruder|menu|Screen Of Intruder"
    "dotfile|run|Dotfile"
    "package|run|Package & App"
    "custom|menu|Custom Package & Binary"
    "ai|menu|AI"
    "n8n|menu|N8n"
    "git|menu|Git"
    "grub|menu|Grub & Plymouth"
    "wayland|menu|Wayland"
    "quit|quit|Quit"
)

# Actions of the sub-menu of a setup: "<do>|<label>", <do> given to its launch.sh --do (every action runs: enter twice)
sub_items() {
    case "$1" in
        pam) printf '%s\n' "Activate|Activate: password + usb key" \
            "Deactivate|Deactivate: password only" ;;
        lock) printf '%s\n' "lock-on|USB Lock: activate" "lock-off|USB Lock: deactivate" \
            "power-on|Power Shutdown: activate" "power-off|Power Shutdown: deactivate" \
            "both-on|Both: activate" "both-off|Both: deactivate" ;;
        intruder) printf '%s\n' "failed|Activate: on a failed password" \
            "interval|Activate: every N seconds while locked" "both|Activate: both" \
            "Deactivate|Deactivate" ;;
        custom) printf '%s\n' "universe|universe: repositories (mandatory / auto)" \
            "all|All: libs + xsuite" "libs|Libs: libutils + brain" "xsuite|xsuite: xstyle, xdesk, xmouse, xcluster" \
            "libutils|libutils" "brain|brain" "xstyle|xstyle" "xdesk|xdesk" "xmouse|xmouse" "xcluster|xcluster" ;;
        ai) printf '%s\n' "Claude Code|Claude Code" "Ollama|Ollama" "Skills|Skills" "Skills context|Skills context" \
            "Claude Code,Skills,Skills context|Claude Code + skills + context" ;;
        n8n) printf '%s\n' "Activate|Activate: localhost:5678" "Deactivate|Deactivate" ;;
        git) printf '%s\n' "config|Config: user, folders, ssh key" "clone|Clone repositories" ;;
        grub) printf '%s\n' "order|Boot order (UEFI)" "menu|Boot mode: GRUB menu" \
            "direct|Boot mode: one system directly" "os-prober|os-prober: other systems in GRUB" \
            "default|GRUB default entry" "reboot|Reboot once to..." "restore|Restore the boot" "theme|GRUB theme" \
            "plymouth|Plymouth theme" ;;
        wayland) printf '%s\n' "all|Wayland: every style + switcher" "system|System" "dev|Dev / low level" \
            "ado|Ado / blue rose" "tty|Terminal / better-tty" "miku|Miku" "photographer|Photographer" \
            "remove|Remove the config" ;;
    esac
}

# Entries of a sub-menu: "<do>|run|<label>" + Back
sub_entries() {
    sub_items "$1" | sed 's/^\([^|]*\)|/\1|run|/'
    echo "back|back|Back"
}

# Entry <n> (index of fzf, 0 = first) of a menu: entry_at <level> <n>
entry_at() {
    [[ "$2" =~ ^[0-9]+$ ]] || return 0
    if [[ "$1" == "main" ]]; then
        echo "${MAIN_ITEMS[$2]:-}"
    else
        sub_entries "$1" | sed -n "$(($2 + 1))p"
    fi
}

main_label() {
    local item

    for item in "${MAIN_ITEMS[@]}"; do
        if [[ "${item%%|*}" == "$1" ]]; then
            echo "${item##*|}"
            return 0
        fi
    done
}

main_index() {
    local i

    for i in "${!MAIN_ITEMS[@]}"; do
        if [[ "${MAIN_ITEMS[$i]%%|*}" == "$1" ]]; then
            echo "$i"
            return 0
        fi
    done
    return 1
}

main_kind() {
    local index

    index=$(main_index "$1") || return 1
    cut -d '|' -f 2 <<< "${MAIN_ITEMS[$index]}"
}

# Folder of the launch.sh of a setup
setup_dir() {
    case "$1" in
        pam) echo "pam_usb" ;;
        lock) echo "usb_lock_and_power_shutdown" ;;
        intruder) echo "take_screen_of_intruder" ;;
        package) echo "package_app" ;;
        custom) echo "custom_package" ;;
        grub) echo "grub_plymouth" ;;
        *) echo "$1" ;;
    esac
}

# Setup of a command line name (aliases: usb = keys, boot / plymouth = grub)
setup_alias() {
    case "$1" in
        usb) echo "keys" ;;
        boot|plymouth) echo "grub" ;;
        quit) return 1 ;;
        *) main_index "$1" > /dev/null && echo "$1" ;;
    esac
}

# =========================
# State
# =========================
DUMP_STATE_DIR="${DUMP_STATE_DIR:-}"
USB_STATE_FILE="$DUMP_STATE_DIR/usb"
RUNNING_FILE="$DUMP_STATE_DIR/running" # "<pid> <key> <index> <name>" of the running task
MODE_FILE="$DUMP_STATE_DIR/mode"       # menu | answer (a task waits for an answer)
LEVEL_FILE="$DUMP_STATE_DIR/level"     # main | <setup id> (its sub-menu is open)
ARMED_FILE="$DUMP_STATE_DIR/armed"     # "<level> <index>": enter pressed once on a run entry
MAIN_POS_FILE="$DUMP_STATE_DIR/main_pos" # Index of the main entry of the open sub-menu (Back goes back on it)
EMOJI_PAD_FILE="$DUMP_STATE_DIR/emoji_pad" # Spaces after the ⚙️ icon in the list and the header (measure_emoji)
EMOJI_PAD=$(cat "$EMOJI_PAD_FILE" 2> /dev/null || true)
EMOJI_PAD="${EMOJI_PAD:- }"

# State file: one key per line, "main:<vendor-id>:<device-id>" or "cancel:<vendor-id>:<device-id>"
# Set MAIN_USBS and CANCEL_USBS ("<vendor-id>:<device-id>,...")
load_usbs() {
    local line

    MAIN_USBS=""
    CANCEL_USBS=""
    if [[ -f "$USB_STATE_FILE" ]]; then
        while read -r line; do
            case "$line" in
                main:*) MAIN_USBS+="${MAIN_USBS:+,}${line#main:}" ;;
                cancel:*) CANCEL_USBS+="${CANCEL_USBS:+,}${line#cancel:}" ;;
            esac
        done < "$USB_STATE_FILE"
    fi
    return 0
}

# Save MAIN_USBS and CANCEL_USBS
save_usbs() {
    local usb

    {
        for usb in ${MAIN_USBS//,/ }; do echo "main:$usb"; done
        for usb in ${CANCEL_USBS//,/ }; do echo "cancel:$usb"; done
    } > "$USB_STATE_FILE"
}

# Print "<pid> <key> <index> <name>" of the running task (nothing when no task runs)
running_task() {
    local pid

    [[ -f "$RUNNING_FILE" ]] || return 0
    read -r pid _ < "$RUNNING_FILE"
    if kill -0 "$pid" 2> /dev/null; then
        cat "$RUNNING_FILE"
    fi
}

mode() {
    cat "$MODE_FILE" 2> /dev/null || echo "menu"
}

level() {
    cat "$LEVEL_FILE" 2> /dev/null || echo "main"
}

# =========================
# Usb selection
# =========================
# Ask the usb keys of a role one by one, print "<vendor-id>:<device-id>" per line (nothing when none),
# return 1 when cancelled. A key already chosen, or listed in <excluded> (the keys of the other role), isn't proposed
select_usb_list() {
    local header="$1"
    local excluded="$2"
    local -a chosen=()
    local -a choices=()
    local selected=""
    local usb=""
    local vendor_id=""
    local device_id=""
    local line

    while true; do
        choices=()
        while read -r line; do
            usb="${line%% *}"
            if ! usb_in_list "$usb" "$excluded" && ! usb_in_list "$usb" "$(IFS=,; echo "${chosen[*]:-}")"; then
                choices+=("$usb - ${line#* }")
            fi
        done < <(lsusb | awk '{print $6 " " substr($0, index($0, $7))}')
        selected=$(ask_choose "$header (chosen: ${chosen[*]:-none})" "${choices[@]}" "Manual" "Done") || return 1
        case "$selected" in
            "Manual")
                vendor_id=$(ask_input "Usb vendor-id (ex: ffff):") || return 1
                device_id=$(ask_input "Usb device-id (ex: 5678):") || return 1
                usb="$vendor_id:$device_id"
                ;;
            "Done"|"")
                break
                ;;
            *)
                usb="${selected%% *}"
                ;;
        esac
        if [[ ! "$usb" =~ ^[0-9A-Fa-f]{4}:[0-9A-Fa-f]{4}$ ]]; then
            warning "'$usb' is not a vendor-id:device-id"
        elif usb_in_list "$usb" "$excluded"; then
            warning "$usb is already used by the other role: a key can't be a main key and a cancel key"
        elif usb_in_list "$usb" "$(IFS=,; echo "${chosen[*]:-}")"; then
            warning "$usb is already chosen"
        else
            chosen+=("${usb,,}")
        fi
    done
    if [[ ${#chosen[@]} -gt 0 ]]; then
        printf '%s\n' "${chosen[@]}"
    fi
    return 0
}

# Print the state of the selected usb keys of a role
check_usbs() {
    local name="$1"
    local list="$2"
    local usb

    if [[ -z "$list" ]]; then
        info "No $name usb set"
        return 0
    fi
    for usb in ${list//,/ }; do
        if lsusb -d "$usb" > /dev/null 2>&1; then
            ok "The $name usb has been found ($usb)"
        else
            failed "Can't find the $name usb ($usb): it is saved but not plugged"
        fi
    done
}

# Ask the main (security) keys then the cancel keys, saved in the state: no key can be in both lists
# Cancelled -> the current keys are kept, return 1
select_usbs() {
    local main
    local cancel

    if ! main=$(select_usb_list "Main usb keys (optional but recommended)" ""); then
        skipped "Usb keys unchanged"
        return 1
    fi
    main=$(paste -sd, <<< "$main")
    if ! cancel=$(select_usb_list "Cancel usb keys (optional, not a main key)" "$main"); then
        skipped "Usb keys unchanged"
        return 1
    fi
    cancel=$(paste -sd, <<< "$cancel")
    MAIN_USBS="$main"
    CANCEL_USBS="$cancel"
    if usbs_overlap "$MAIN_USBS" "$CANCEL_USBS" > /dev/null; then
        failed "A key can't be both a main key and a cancel key"
        return 1
    fi
    check_usbs "main" "$MAIN_USBS"
    check_usbs "cancel" "$CANCEL_USBS"
    save_usbs
}

# =========================
# Menu tools
# =========================
fzf_ok() {
    local version

    command -v fzf > /dev/null || return 1
    version=$(fzf --version | awk '{print $1}')
    [[ "$(printf '%s\n' "$FZF_MIN_VERSION" "$version" | sort -V | head -n 1)" == "$FZF_MIN_VERSION" ]]
}

# Tools of the menu: fzf (recent enough), gum (questions of a setup run alone), curl (fzf API), gawk (outputs),
# lsusb (usb keys), less
menu_tools_ok() {
    local tool

    for tool in gum curl gawk lsusb less; do
        command -v "$tool" > /dev/null || return 1
    done
    fzf_ok
}

# fzf of its github releases into /usr/local/bin (the one of the repositories is too old for the menu: debian...)
install_fzf_release() {
    local arch
    local version
    local tmp
    local status=0

    case "$(uname -m)" in
        x86_64) arch="amd64" ;;
        aarch64) arch="arm64" ;;
        armv7l) arch="armv7" ;;
        *) failed "No fzf release for $(uname -m)"; return 1 ;;
    esac
    version=$(curl -fsSL "$FZF_RELEASES_API" | sed -n 's/.*"tag_name": *"v\{0,1\}\([^"]*\)".*/\1/p' | head -n 1)
    if [[ -z "$version" ]]; then
        failed "Can't find the last fzf release ($FZF_RELEASES_API)"
        return 1
    fi
    tmp=$(mktemp -d)
    curl -fsSL -o "$tmp/fzf.tar.gz" "$FZF_RELEASES_URL/v$version/fzf-$version-linux_$arch.tar.gz" \
        && tar -xzf "$tmp/fzf.tar.gz" -C "$tmp" \
        && install -m 755 "$tmp/fzf" /usr/local/bin/fzf || status=1
    rm -rf "$tmp"
    hash -r
    return "$status"
}

task_menu_tools() {
    install_packages gum fzf usbutils less curl gawk || return 1
    hash -r
    if ! fzf_ok; then
        warning "fzf $(fzf --version 2> /dev/null | awk '{print $1}') is too old for the menu (>= $FZF_MIN_VERSION needed)"
        run_step "FZF-RELEASE" "fzf of its github releases (/usr/local/bin/fzf)" install_fzf_release || return 1
    fi
}

# =========================
# Tasks
# =========================
task_update() {
    local status=0

    section "UPDATE"
    run_step "UPDATE-PACKAGE" "Update of the packages" pkg_update || status=1
    if has_flatpak_apps; then
        run_step "UPDATE-FLATPAK" "Update of the flatpak apps" flatpak_update || status=1
    fi
    if command -v fwupdmgr > /dev/null; then
        firmware_updates
    fi
    section "MENU-TOOLS"
    task_menu_tools || status=1
    return "$status"
}

task_usb_keys() {
    section "USB-KEYS"
    select_usbs || true
}

# Run a setup: task_setup <id> [<do>]
task_setup() {
    local script

    script="$SCRIPT_DIR/$(setup_dir "$1")/launch.sh"
    if [[ -n "${2:-}" ]]; then
        bash "$script" --do "$2"
    else
        bash "$script"
    fi
}

# Run a setup needing a main usb key (pam, lock, intruder): task_usb_setup <id> <do>
# A deactivation works without key; an activation without a main key plugged proposes to choose the keys first
task_usb_setup() {
    local id="$1"
    local action="$2"
    local choice

    load_usbs
    if [[ "$action" != "Deactivate" && "$action" != *-off ]] && ! usbs_any_plugged "$MAIN_USBS"; then
        choice=$(ask_choose "$TASK_NAME needs a main usb key plugged:" "Choose the usb keys now") || choice="Cancel"
        if [[ "$choice" == "Cancel" ]]; then
            skipped "$TASK_NAME (no main usb key)"
            return 0
        fi
        section "USB-KEYS"
        if ! select_usbs; then
            skipped "$TASK_NAME (no main usb key)"
            return 0
        fi
        load_usbs
        if ! usbs_any_plugged "$MAIN_USBS"; then
            failed "No main usb key plugged: plug one of them and run it again"
            return 1
        fi
        section "$(main_label "$id")"
    fi
    bash "$SCRIPT_DIR/$(setup_dir "$id")/launch.sh" --do "$action" "$MAIN_USBS" "$CANCEL_USBS"
}

# Set TASK_KEY (log / status files: the setup id), TASK_NAME and TASK_CMD of an entry: task_of <level> <id> <label>
# return 1 for an entry that runs nothing
task_of() {
    local level="$1"
    local id="$2"
    local action=""

    if [[ "$level" != "main" ]]; then
        action="$id"
        id="$level"
    fi
    TASK_KEY="$id"
    TASK_NAME="$(main_label "$id")${action:+ › $3}"
    case "$id" in
        update) TASK_CMD=(task_update) ;;
        keys) TASK_CMD=(task_usb_keys) ;;
        pam|lock|intruder) TASK_CMD=(task_usb_setup "$id" "$action") ;;
        quit|back|"") return 1 ;;
        *) TASK_CMD=(task_setup "$id" "$action") ;;
    esac
}

# Run a task in the background: everything (questions excepted) goes to <key>.log, the result to <key>.status
# run_task <level> <index>, the cursor is put back on the entry at the end
run_task() {
    local level="$1"
    local index="$2"
    local action
    local label
    local status=0

    IFS='|' read -r action _ label <<< "$(entry_at "$level" "$index")"
    task_of "$level" "$action" "$label" || return 0
    export DUMP_LOG="$DUMP_STATE_DIR/$TASK_KEY.log"
    echo "$$ $TASK_KEY $index $TASK_NAME" > "$RUNNING_FILE"
    fzf_post "$MENU_ACTIONS"
    {
        "${TASK_CMD[@]}" || status=1
        echo
        if [[ "$status" -eq 0 ]]; then
            ok "Done"
        else
            failed "Failed (see the errors above)"
        fi
    } > "$DUMP_LOG" 2>&1 < /dev/null
    if [[ "$status" -eq 0 ]]; then
        echo "OK $TASK_NAME $(date +%H:%M:%S)" > "$DUMP_STATE_DIR/$TASK_KEY.status"
    else
        echo "FAILED $TASK_NAME $(date +%H:%M:%S)" > "$DUMP_STATE_DIR/$TASK_KEY.status"
    fi
    echo "$TASK_KEY" > "$DUMP_STATE_DIR/last"
    rm -f "$RUNNING_FILE"
    status_reset
    fzf_post "$MENU_ACTIONS+pos($((index + 1)))"
}

# =========================
# Menu
# =========================
# Icon of a kind of entry (📂 sub-menu, ➜ option, ⚙️ runs, ↩ back, 🚪 quit) + its spaces: 3 columns each on screen
# (⚙️ has a variation selector: 2 columns for fzf, 1 or 2 for the terminal, EMOJI_PAD fills the rest)
entry_icon() {
    case "$1" in
        menu) printf '%s' "📂 " ;;
        option) printf '%s' "${YELLOW}${BOLD}➜${RESET}  " ;;
        run) printf '%s' "⚙️$EMOJI_PAD" ;;
        back) printf '%s' "↩  " ;;
        quit) printf '%s' "🚪 " ;;
    esac
}

# Max width of a line of the list: 45% of the window (the preview takes 55%) minus the borders, the pointer and 2
# free columns. The width of the terminal itself (FZF_COLUMNS is the one inside the borders, only set in a reload):
# the states are cut at the same place at the start and after a reload
list_room() {
    local columns

    columns=$(stty size < /dev/tty 2> /dev/null | cut -d ' ' -f 2 || true)
    if [[ -z "$columns" && -n "${FZF_COLUMNS:-}" ]]; then
        columns=$((FZF_COLUMNS + 4))
    fi
    echo $(((${columns:-100} - 2) * 45 / 100 - 6))
}

# Print the entries of the current menu (one per line) with the state of each setup / action
# While a task runs the list is locked: one line, the output is on the right (questions excepted)
# Every line ends with a space: fzf clears a replaced line only up to the end of the old one, and on a terminal
# drawing ⚙️ on 1 column (VTE) a line with it ends 1 column before where fzf thinks: the column left is that space
menu_entries() {
    local pid=""
    local name=""
    local level
    local item
    local id
    local kind
    local label
    local state
    local text
    local width=0
    local state_room
    local -a items=()

    read -r pid _ _ name <<< "$(running_task)" || true
    if [[ -n "$pid" ]]; then
        echo "${YELLOW}${BOLD}⏳ Running: $name${RESET} "
        return 0
    fi
    level=$(level)
    if [[ "$level" == "main" ]]; then
        items=("${MAIN_ITEMS[@]}")
    else
        mapfile -t items < <(sub_entries "$level")
    fi
    for item in "${items[@]}"; do
        label="${item##*|}"
        if [[ ${#label} -gt "$width" ]]; then
            width=${#label}
        fi
    done
    # Room of a state: the line minus the icon, the label, the gap and the "● "
    state_room=$(($(list_room) - 3 - width - 4))
    for item in "${items[@]}"; do
        IFS='|' read -r id kind label <<< "$item"
        state=""
        if [[ "$level" == "main" && "$kind" != "quit" ]]; then
            state=$(status_of "$id")
        elif [[ "$level" != "main" && "$kind" == "run" ]]; then
            state=$(sub_note "$level" "$id")
        fi
        text="${state#*|}"
        # No room (narrow window): no state, it is in the preview (fzf would cut the line with ··, 1 column further
        # on a ⚙️ line)
        if [[ "$state_room" -lt 8 ]]; then
            state=""
        elif [[ ${#text} -gt "$state_room" ]]; then
            state="${state%%|*}|${text:0:$((state_room - 1))}…"
        fi
        if [[ -n "$state" ]]; then
            # Padded by characters: printf %-*s counts bytes
            printf '%s%s%*s  %s \n' "$(entry_icon "$kind")" "$label" $((width - ${#label})) "" "$(status_text "$state")"
        else
            echo "$(entry_icon "$kind")$label "
        fi
    done
}

# Colored result of a status file: "✔ NAME 12:00:00" / "✘ NAME 12:00:00" / "■ NAME 12:00:00 (stopped)"
status_line() {
    local result
    local rest

    read -r result rest < "$1"
    case "$result" in
        OK) echo "${GREEN}${BOLD}✔${RESET} $rest" ;;
        CANCELLED) echo "${YELLOW}${BOLD}■${RESET} $rest ${GREY}(stopped)${RESET}" ;;
        *) echo "${RED}${BOLD}✘${RESET} $rest" ;;
    esac
}

menu_header() {
    local pid=""
    local level
    local armed_level=""
    local armed_index=""
    local label
    local last

    read -r pid _ <<< "$(running_task)" || true
    level=$(level)
    echo "${GREY}📂 menu • ${YELLOW}➜${GREY} option • ⚙️${EMOJI_PAD}runs (enter twice)${RESET}"
    if [[ -n "$pid" ]]; then
        echo "${GREY}ctrl-c stop the run • output on the right${RESET}"
        return 0
    fi
    if [[ "$level" == "main" ]]; then
        echo "${GREY}enter open / run • esc quit • ctrl-l whole output${RESET}"
    else
        echo "${GREY}enter run • esc back • ctrl-l whole output${RESET}"
    fi
    if [[ -f "$ARMED_FILE" ]]; then
        read -r armed_level armed_index < "$ARMED_FILE" || true
        label=$(entry_at "$armed_level" "$armed_index" | cut -d '|' -f 3)
        echo "${YELLOW}${BOLD}⚙️${EMOJI_PAD}Enter again to run: $label${RESET} ${GREY}(move / esc: cancel)${RESET}"
    elif [[ -f "$DUMP_STATE_DIR/last" ]]; then
        last=$(cat "$DUMP_STATE_DIR/last")
        echo "Last: $(status_line "$DUMP_STATE_DIR/$last.status")"
    else
        echo "${GREY}No setup run yet${RESET}"
    fi
}

menu_prompt() {
    local level

    level=$(level)
    if [[ -n "$(running_task)" ]]; then
        echo "Running ❯ "
    elif [[ "$level" == "main" ]]; then
        echo "Setup ❯ "
    else
        echo "$(main_label "$level") ❯ "
    fi
}

# Draw a task output at the width of the preview, in the style of describe.sh:
# @@SECTION@@ -> cyan sub-title, @@BOX@@ (command output) -> grey block, [ OK ]... tags -> colored bullets,
# long lines cut with … (no wrap). render_log full|summary (summary: the blocks folded on one line)
render_log() {
    LC_ALL=C.UTF-8 gawk -v width="${RENDER_WIDTH:-${FZF_PREVIEW_COLUMNS:-80}}" -v margin="${RENDER_MARGIN:-}" -v mode="$1" \
        -v cyan="$CYAN" -v grey="$GREY" -v green="$GREEN" -v red="$RED" -v yellow="$YELLOW" -v blue="$BLUE" \
        -v bold="$BOLD" -v reset="$RESET" '
        function cut(text, room) {
            return length(text) > room ? substr(text, 1, room - 1) "…" : text
        }
        function line(text) {
            print margin text
            fflush()
        }
        # The └ of a closed block waits for the next line: a result goes on it (└ ✔ ...)
        function close_box() {
            if (closing)
                line(grey "  └" reset)
            closing = 0
        }
        function result(symbol, text) {
            if (closing)
                line(grey "  └ " reset symbol reset " " cut(text, width - 7))
            else
                line("  " symbol reset " " cut(text, width - 5))
            closing = 0
        }
        {
            gsub(/\033\[[0-9;?]*[A-Za-z]/, "")
            gsub(/\r/, "")
        }
        /^@@SECTION@@ / {
            close_box()
            line("")
            line(cyan bold substr($0, 13) reset)
            next
        }
        /^@@BOX@@ / {
            close_box()
            box = substr($0, 9)
            count = 0
            if (mode == "full")
                line(grey "  ┌ " box reset)
            next
        }
        /^@@BOXEND@@ / {
            if (mode == "full")
                closing = 1
            else
                line(grey "  ▸ " box " (" count " lines, ctrl-l)" reset)
            box = ""
            next
        }
        box != "" {
            count++
            if (mode == "full" && $0 != "")
                line(grey "  │ " reset cut($0, width - 5))
            next
        }
        /^\[  OK  \] / { result(green "✔", substr($0, 10)); next }
        /^\[FAILED\] / { result(red bold "✘", substr($0, 10)); next }
        /^\[ SKIP \] / { result(yellow "–", substr($0, 10)); next }
        /^\[ WARN \] / { result(yellow "⚠", substr($0, 10)); next }
        /^\[ INFO \] / { result(blue "•", substr($0, 10)); next }
        /^$/ { next }
        {
            close_box()
            line("  " cut($0, width - 3))
        }
        END { close_box() }
    '
}

# Title of a task in the describe.sh style
task_title() {
    echo "${BOLD}${MAGENTA}$1${RESET}"
    echo "${GREY}$(repeat "─" ${#1})${RESET}"
}

# Sub-title of the output: "<label> ─────────"
output_title() {
    local plain

    # Display width (wc -L: an emoji is 2 columns), the rule stops 1 column before the edge (no wrap)
    plain=$(sed 's/\x1b\[[0-9;]*m//g' <<< "$1" | wc -L)
    echo
    echo "$1 ${GREY}$(repeat "─" $((${FZF_PREVIEW_COLUMNS:-80} - plain - 2)))${RESET}"
}

# Output of a task: live while it runs (until the task ends), folded or whole (ctrl-l) when finished
show_output() {
    local key="$1"
    local pid="$2"
    local log="$DUMP_STATE_DIR/$key.log"

    [[ -f "$log" ]] || return 0
    if [[ -n "$pid" ]]; then
        tail -n +1 -f --pid="$pid" "$log" | render_log full
    elif [[ -f "$DUMP_STATE_DIR/full_log" ]]; then
        render_log full < "$log"
    else
        render_log summary < "$log"
    fi
}

preview_entry() {
    local index="$1"
    local pid=""
    local key=""
    local name=""
    local level
    local id
    local kind
    local label
    local setup
    local describe_key
    local state=""

    read -r pid key _ name <<< "$(running_task)" || true
    # A question is asked: output of the task asking it
    if [[ "$(mode)" == "answer" && -n "$pid" ]]; then
        task_title "$name"
        output_title "${MAGENTA}${BOLD}❯${RESET} ${BOLD}Waiting for your answer${RESET} ${GREY}(list on the left)${RESET}"
        render_log full < "$DUMP_STATE_DIR/$key.log"
        return 0
    fi
    # A task runs (list locked): its live output
    if [[ -n "$pid" ]]; then
        task_title "$name"
        output_title "${BOLD}Live output${RESET}"
        show_output "$key" "$pid"
        return 0
    fi
    level=$(level)
    IFS='|' read -r id kind label <<< "$(entry_at "$level" "$index")"
    [[ -n "${id:-}" ]] || return 0
    if [[ "$level" == "main" ]]; then
        setup="$id"
        describe_key="$id"
        if [[ "$kind" != "quit" ]]; then
            state=$(status_of "$id")
        fi
    else
        setup="$level"
        describe_key="$level/$id"
        if [[ "$kind" == "back" ]]; then
            describe_key="back"
        else
            state=$(sub_note "$level" "$id")
        fi
    fi
    bash "$SCRIPT_DIR/describe.sh" "$describe_key" "$([[ "$level" != "main" ]] && echo "$label")"
    if [[ -n "$state" ]]; then
        output_title "${BOLD}Now${RESET}"
        echo "  $(status_text "$state")"
    fi
    if [[ "$kind" != "back" && "$kind" != "quit" && -f "$DUMP_STATE_DIR/$setup.status" ]]; then
        output_title "${BOLD}Last run${RESET} $(status_line "$DUMP_STATE_DIR/$setup.status")"
        show_output "$setup" ""
    fi
}

# Actions putting the list back (menu, sub-menu, or the locked running line) after a question / a task change
MENU_ACTIONS="reload-sync(bash $SELF_Q --entries)+transform-prompt(bash $SELF_Q --prompt)"
MENU_ACTIONS+="+transform-header(bash $SELF_Q --header)+transform(bash $SELF_Q --input)"
MENU_ACTIONS+="+clear-query+deselect-all+refresh-preview"

# Run an entry in the background (setsid: own process group, stopped by ctrl-c): start_task <level> <index>
start_task() {
    rm -f "$ARMED_FILE"
    setsid bash "$SELF" --task "$1" "$2" > /dev/null 2>&1 < /dev/null &
    echo "transform-header(bash $SELF_Q --header)+refresh-preview"
}

# Back from a sub-menu to the main menu, on the entry it was opened from
back_to_main() {
    local pos

    pos=$(cat "$MAIN_POS_FILE" 2> /dev/null || echo 0)
    rm -f "$ARMED_FILE"
    echo "main" > "$LEVEL_FILE"
    echo "$MENU_ACTIONS+pos($((pos + 1)))"
}

# Enter: validate the question, or open / run the entry
action_enter() {
    local index="$1"
    local selected_file="$2"
    local query="$3"
    local dir="$DUMP_STATE_DIR/ask"
    local level
    local id
    local kind

    if [[ "$(mode)" == "answer" ]]; then
        case "$(cat "$dir/kind")" in
            choose|multi)
                # Nothing under the cursor (filtered out): wait for a valid choice
                if [[ ! -s "$selected_file" ]]; then
                    echo "ignore"
                    return 0
                fi
                cp "$selected_file" "$dir/answer" ;;
            input) printf '%s\n' "$query" > "$dir/answer" ;;
            write) tr -s ' ' '\n' <<< "$query" > "$dir/answer" ;;
        esac
        echo "menu" > "$MODE_FILE"
        echo "ok" > "$dir/status"
        echo "$MENU_ACTIONS"
        return 0
    fi

    # List locked while a task runs
    if [[ -n "$(running_task)" ]]; then
        echo "ignore"
        return 0
    fi
    level=$(level)
    IFS='|' read -r id kind _ <<< "$(entry_at "$level" "$index")"
    case "${kind:-}" in
        menu)
            rm -f "$ARMED_FILE"
            echo "$index" > "$MAIN_POS_FILE"
            echo "$id" > "$LEVEL_FILE"
            echo "$MENU_ACTIONS+first"
            ;;
        back) back_to_main ;;
        quit) echo "abort" ;;
        option) start_task "$level" "$index" ;;
        run)
            # Enter twice: the first one only asks for the confirmation (header)
            if [[ "$(cat "$ARMED_FILE" 2> /dev/null)" == "$level $index" ]]; then
                start_task "$level" "$index"
            else
                echo "$level $index" > "$ARMED_FILE"
                echo "transform-header(bash $SELF_Q --header)"
            fi
            ;;
        *) echo "ignore" ;;
    esac
}

# Esc: cancel the question / the armed run, back to the main menu, or quit (not while a setup runs)
action_escape() {
    if [[ "$(mode)" == "answer" ]]; then
        echo "menu" > "$MODE_FILE"
        echo "cancel" > "$DUMP_STATE_DIR/ask/status"
        echo "$MENU_ACTIONS"
    elif [[ -n "$(running_task)" ]]; then
        echo "transform-header(bash $SELF_Q --header; echo '${RED}A setup is running: ctrl-c stops it${RESET}')"
    elif [[ -f "$ARMED_FILE" ]]; then
        rm -f "$ARMED_FILE"
        echo "transform-header(bash $SELF_Q --header)"
    elif [[ "$(level)" != "main" ]]; then
        back_to_main
    else
        echo "abort"
    fi
}

# The cursor moved: the armed run (enter pressed once) is cancelled
action_focus() {
    if [[ -f "$ARMED_FILE" && "$(cat "$ARMED_FILE")" != "$(level) $1" ]]; then
        rm -f "$ARMED_FILE"
        echo "transform-header(bash $SELF_Q --header)"
    fi
}

# Ctrl-c: stop the running setup (its whole process group), or quit
action_interrupt() {
    local pid=""
    local key=""
    local index=""
    local name=""
    local i

    read -r pid key index name <<< "$(running_task)" || true
    if [[ -z "$pid" ]]; then
        echo "abort"
        return 0
    fi
    kill -TERM -- "-$pid" 2> /dev/null || true
    for ((i = 0; i < 20; i++)); do
        kill -0 -- "-$pid" 2> /dev/null || break
        sleep 0.1
    done
    kill -KILL -- "-$pid" 2> /dev/null || true
    {
        echo
        skipped "Stopped (ctrl-c)"
    } >> "$DUMP_STATE_DIR/$key.log" 2>&1
    echo "CANCELLED $name $(date +%H:%M:%S)" > "$DUMP_STATE_DIR/$key.status"
    echo "$key" > "$DUMP_STATE_DIR/last"
    rm -f "$RUNNING_FILE" "$ARMED_FILE"
    echo "menu" > "$MODE_FILE"
    status_reset
    echo "$MENU_ACTIONS+pos($((index + 1)))"
}

# =========================
# Loading screen
# =========================
BANNER=(
    "██╗  ██╗ █████╗ ██████╗ ████████╗ █████╗ ███╗   ██╗██╗ █████╗ "
    "╚██╗██╔╝██╔══██╗██╔══██╗╚══██╔══╝██╔══██╗████╗  ██║██║██╔══██╗"
    " ╚███╔╝ ███████║██████╔╝   ██║   ███████║██╔██╗ ██║██║███████║"
    " ██╔██╗ ██╔══██║██╔══██╗   ██║   ██╔══██║██║╚██╗██║██║██╔══██║"
    "██╔╝ ██╗██║  ██║██║  ██║   ██║   ██║  ██║██║ ╚████║██║██║  ██║"
    "╚═╝  ╚═╝╚═╝  ╚═╝╚═╝  ╚═╝   ╚═╝   ╚═╝  ╚═╝╚═╝  ╚═══╝╚═╝╚═╝  ╚═╝"
)
BANNER_WIDTH=63
LOADING_LOG_WIDTH=90  # Max width of the logs under the title
PRESS_SHADES=(245 244 243 242 241 240 240 241 242 243 244 245 245) # Greys of the prompts (light -> dark -> light)
PRESS_SHADE_DELAY=0.12 # Seconds per shade
PRESSED_KEY=""

# Print <text> (display width <width>) centered on <columns>
center_on() {
    printf '%*s%s\n' $((($1 - $2) / 2)) "" "$3"
}

# Grey breathing prompt (rewritten in place) until a key, the key in PRESSED_KEY: wait_key <margin> <text>
wait_key() {
    local margin="$1"
    local text="$2"
    local shade

    # Keys typed before don't count
    while read -rsn 1 -t 0.01 _ < /dev/tty; do :; done
    PRESSED_KEY=""
    while true; do
        for shade in "${PRESS_SHADES[@]}"; do
            printf '\r%s  \033[38;5;%sm%s%s' "$margin" "$shade" "$text" "$RESET"
            if IFS= read -rsn 1 -t "$PRESS_SHADE_DELAY" PRESSED_KEY < /dev/tty; then
                # The rest of a key sequence (arrows...) doesn't go to the menu
                while read -rsn 1 -t 0.05 _ < /dev/tty; do :; done
                printf '\r\033[K'
                return 0
            fi
        done
    done
}

# Run a task with its logs in the scroll region: run_logged <margin> <width> <task function>
# its log / status are the ones of the System Update entry, return the status of the task
run_logged() {
    local margin="$1"
    local width="$2"
    local log="$DUMP_STATE_DIR/update.log"
    local status

    # In the background + wait: a signal (kill...) is handled at once, not after the end of the task
    {
        (
            export DUMP_LOG="$log"
            "$3" 2>&1
            echo "$?" > "$DUMP_STATE_DIR/update_status"
        ) < /dev/null | tee -a "$log" | RENDER_WIDTH="$width" RENDER_MARGIN="$margin" render_log full
    } &
    wait "$!" || true
    status=$(cat "$DUMP_STATE_DIR/update_status" 2> /dev/null || echo 1)
    if [[ "$status" -eq 0 ]]; then
        echo "OK System Update $(date +%H:%M:%S)" > "$DUMP_STATE_DIR/update.status"
    else
        echo "FAILED System Update $(date +%H:%M:%S)" > "$DUMP_STATE_DIR/update.status"
    fi
    echo "update" > "$DUMP_STATE_DIR/last"
    return "$status"
}

# Fixed centered title at the top (+ the last update), the logs scroll below it (terminal scroll region)
# loading_screen ask | update | tools
#   ask     S: the system update, any other key: the menu
#   update  the system update at once
#   tools   only the missing tools of the menu
loading_screen() {
    local mode="$1"
    local columns
    local lines
    local top
    local width
    local line
    local subtitle
    local margin
    local updated
    local ran=false
    local status=0
    local warm_pid=""

    columns=$(tput cols)
    lines=$(tput lines)
    # The keys typed during the loading aren't shown (restored at the end, or by cleanup on any exit)
    stty -echo -icanon < /dev/tty 2> /dev/null || true
    width=$((columns - 4 < LOADING_LOG_WIDTH ? columns - 4 : LOADING_LOG_WIDTH))
    margin=$(printf '%*s' $(((columns - width) / 2)) "")
    clear
    tput civis
    echo
    for line in "${BANNER[@]}"; do
        center_on "$columns" "$BANNER_WIDTH" "${MAGENTA}${BOLD}$line${RESET}"
    done
    subtitle="Linux dump script ($OS_NAME) - by Tsukini"
    center_on "$columns" "${#subtitle}" "${GREY}$subtitle${RESET}"
    updated="Last system update: $(last_update_text)"
    center_on "$columns" "${#updated}" "${GREY}$updated${RESET}"
    echo
    center_on "$columns" "$width" "${GREY}$(repeat "─" "$width")${RESET}"
    top=$((${#BANNER[@]} + 6))
    printf '\033[%d;%dr' "$((top + 1))" "$lines"
    tput cup "$top" 0

    # The menu can't open without its tools: installed first
    if ! menu_tools_ok; then
        ran=true
        run_logged "$margin" "$width" task_menu_tools || status=1
    fi
    if [[ "$mode" == "ask" && "$status" -eq 0 ]]; then
        # The states of the menu are computed meanwhile
        (for id in "${STATUS_IDS[@]}"; do status_of "$id" > /dev/null 2>&1 || true; done) &
        warm_pid=$!
        wait_key "$margin" "Press S to update the system • any other key: menu"
        if [[ "${PRESSED_KEY,,}" == "s" ]]; then
            mode="update"
        fi
    fi
    if [[ "$mode" == "update" ]]; then
        ran=true
        run_logged "$margin" "$width" task_update || status=1
        if [[ -n "$warm_pid" ]]; then
            wait "$warm_pid" 2> /dev/null || true
        fi
        status_reset
    fi
    if [[ "$ran" == true ]]; then
        echo
        if [[ "$status" -ne 0 ]] || ! menu_tools_ok; then
            echo "$margin  ${RED}${BOLD}✘${RESET} Failed ${GREY}(details in System Update)${RESET}"
        else
            echo "$margin  ${GREEN}✔${RESET} Ready"
        fi
        wait_key "$margin" "Press any key to continue..."
    fi
    restore_terminal
    if ! menu_tools_ok; then
        failed "The tools of the menu are missing (fzf >= $FZF_MIN_VERSION, gum, curl, gawk, lsusb, less): it can't open"
        exit 1
    fi
}

# =========================
# Internal modes (called by fzf)
# =========================
case "${1:-}" in
    --entries) menu_entries; exit 0 ;;
    --header) menu_header; exit 0 ;;
    --prompt) menu_prompt; exit 0 ;;
    --input)
        # No typing while the list is locked (a question shows it again, see utils.sh menu_ask)
        if [[ -n "$(running_task)" ]]; then echo "hide-input+disable-search"; else echo "show-input+enable-search"; fi
        exit 0 ;;
    --preview) preview_entry "${2:-}"; exit 0 ;;
    --action) action_enter "${2:-}" "${3:-}" "${4:-}"; exit 0 ;;
    --escape) action_escape; exit 0 ;;
    --focus) action_focus "${2:-}"; exit 0 ;;
    --interrupt) action_interrupt; exit 0 ;;
    --toggle-log)
        if [[ -f "$DUMP_STATE_DIR/full_log" ]]; then
            rm -f "$DUMP_STATE_DIR/full_log"
        else
            touch "$DUMP_STATE_DIR/full_log"
        fi
        exit 0 ;;
    --task) run_task "$2" "$3"; exit 0 ;;
esac

# =========================
# Program
# =========================
usage() {
    local ids=""
    local item

    for item in "${MAIN_ITEMS[@]}"; do
        if [[ "${item%%|*}" != "update" && "${item%%|*}" != "quit" ]]; then
            ids+="${ids:+, }${item%%|*}"
        fi
    done
    echo "Usage: dump [update | status | <setup>]"
    echo "  (nothing)  the menu (S on the loading screen: system update)"
    echo "  update     system update, then the menu"
    echo "  status     state of every setup (nothing is run)"
    echo "  <setup>    the menu opened on a setup: $ids (usb = keys, boot / plymouth = grub)"
}

MENU_OPEN=false # fzf is open (on its alternate screen)

# Columns of an emoji with a variation selector (⚙️) on this terminal: fzf counts 2, some terminals draw 1 (VTE).
# Asked to the terminal (cursor position after it): on 1 column the icon gets one more space (EMOJI_PAD), the labels
# stay aligned with the 📂 ones
measure_emoji() {
    local reply=""

    EMOJI_PAD=" "
    if stty -echo -icanon < /dev/tty 2> /dev/null; then
        # ESC[6n -> ESC[<row>;<col>R (keys typed meanwhile can come before it)
        printf '\r⚙️\033[6n' > /dev/tty
        read -r -s -d R -t 1 reply < /dev/tty || true
        printf '\r\033[K' > /dev/tty
        stty sane < /dev/tty 2> /dev/null || true
        if [[ "$reply" =~ \[[0-9]+\;2$ ]]; then
            EMOJI_PAD="  "
        fi
    fi
    printf '%s' "$EMOJI_PAD" > "$EMOJI_PAD_FILE"
}

# Put the terminal back as it was: scroll region, cursor, echo / line mode, colors
# (restore_terminal full: also leave the alternate screen of an fzf still open)
restore_terminal() {
    if [[ "${1:-}" == "full" ]]; then
        tput rmcup > /dev/tty 2> /dev/null || true
    fi
    # The reset of the scroll region moves the cursor to the top: saved before, put back after
    printf '\0337\033[r\0338\033[0m' > /dev/tty 2> /dev/null || true
    tput cnorm > /dev/tty 2> /dev/null || true
    stty sane < /dev/tty 2> /dev/null || true
}

# Kill a process and all its descendants (children first)
kill_tree() {
    local child

    for child in $(pgrep -P "$1"); do
        kill_tree "$child"
    done
    kill "$1" 2> /dev/null || true
}

# Any exit (end, error, ctrl-c, kill, terminal closed): stop the running task (own process group from setsid),
# the loading / fzf still running, remove the state and restore the terminal
# (the alternate screen only when fzf was still open: leaving it moves the cursor back where fzf started)
cleanup() {
    local pid
    local child

    trap - EXIT INT TERM HUP
    if [[ -f "$RUNNING_FILE" ]]; then
        read -r pid _ < "$RUNNING_FILE" || true
        kill -- "-$pid" 2> /dev/null || true
    fi
    for child in $(pgrep -P "$$"); do
        kill_tree "$child"
    done
    rm -rf "$DUMP_STATE_DIR"
    if [[ "$MENU_OPEN" == true ]]; then
        restore_terminal full
    else
        restore_terminal
    fi
}

# The program is one block ending with exit: bash has read all of it before it starts, so a dump.sh changed while
# the menu is open (edit, git pull) can't make it go on in the new file at the place of the old one
{
    START_MODE="ask"
    START_SETUP=""
    start_pos=1
    case "${1:-}" in
        "") ;;
        update) START_MODE="update" ;;
        status) print_status; exit 0 ;;
        help|-h|--help) usage; exit 0 ;;
        *)
            if ! START_SETUP=$(setup_alias "$1"); then
                failed "Unknown setup '$1'"
                usage
                exit 1
            fi
            START_MODE="quiet"
            ;;
    esac

    DUMP_STATE_DIR=$(mktemp -d)
    export DUMP_STATE_DIR
    USB_STATE_FILE="$DUMP_STATE_DIR/usb"
    RUNNING_FILE="$DUMP_STATE_DIR/running"
    MODE_FILE="$DUMP_STATE_DIR/mode"
    LEVEL_FILE="$DUMP_STATE_DIR/level"
    ARMED_FILE="$DUMP_STATE_DIR/armed"
    MAIN_POS_FILE="$DUMP_STATE_DIR/main_pos"
    EMOJI_PAD_FILE="$DUMP_STATE_DIR/emoji_pad"
    trap cleanup EXIT
    # A signal goes through exit -> the EXIT trap runs once (130 = ctrl-c, 143 = kill, 129 = hangup)
    trap 'exit 130' INT
    trap 'exit 143' TERM
    trap 'exit 129' HUP
    echo "menu" > "$MODE_FILE"
    echo "main" > "$LEVEL_FILE"

    if [[ -n "$START_SETUP" ]]; then
        index=$(main_index "$START_SETUP")
        if [[ "$(main_kind "$START_SETUP")" == "menu" ]]; then
            echo "$index" > "$MAIN_POS_FILE"
            echo "$START_SETUP" > "$LEVEL_FILE"
        else
            start_pos=$((index + 1))
        fi
    fi
    if [[ "$START_MODE" != "quiet" ]]; then
        loading_screen "$START_MODE"
    elif ! menu_tools_ok; then
        loading_screen tools
    fi
    measure_emoji

    armed_q=$(printf '%q' "$ARMED_FILE")
    MENU_OPEN=true
    bash "$SELF" --entries | fzf --listen --no-sort --layout=reverse --height=100% --cycle --no-info --multi --ansi \
        --with-shell "bash -c" \
        --border rounded --border-label " 🔻 ${OS_ID^^}-DUMP 🔻 " --border-label-pos 0:bottom \
        --header "$(bash "$SELF" --header)" --header-first \
        --prompt "$(bash "$SELF" --prompt)" --pointer "👉" --marker "✔" \
        --preview "bash $SELF_Q --preview {n}" \
        --preview-window "right,55%,wrap-word,follow,border-rounded" --preview-wrap-sign "    " \
        --preview-label " Details & output " \
        --bind "start:pos($start_pos)" \
        --bind "enter:transform(bash $SELF_Q --action {n} {+f} {q})" \
        --bind "esc:transform(bash $SELF_Q --escape)" \
        --bind "ctrl-c:transform(bash $SELF_Q --interrupt)" \
        --bind "focus:transform([[ -f $armed_q ]] && bash $SELF_Q --focus {n} || true)" \
        --bind "ctrl-l:execute-silent(bash $SELF_Q --toggle-log)+refresh-preview" \
        --color "border:6,label:5:bold,preview-border:6,preview-label:6:bold,header:7,prompt:6,pointer:5,marker:5" \
        --color "hl:5,hl+:5,fg+:15:bold,bg+:236" \
        > /dev/null &
    # fzf reads its keys on /dev/tty: in the background + wait, a signal is handled at once
    wait "$!" || true
    MENU_OPEN=false
    clear
    echo "👋 Exiting..."
    exit
}
