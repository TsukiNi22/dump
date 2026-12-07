#!/bin/bash
# Usage: sudo bash take_screen_of_intruder/launch.sh [--do <action>] [<main usbs> [<cancel usbs>]]
# (lists: "<vendor-id>:<device-id>,...", action asked when not given:
#   failed      a picture at each failed password (login / unlock)
#   interval    a picture every N seconds while the screen is locked (N asked)
#   both        the two
#   Deactivate  stop & remove the service)
# Webcam pictures of a possible intruder when no main usb is plugged (deactivate it without usb)
# (asks the max number of pictures kept: 0 = unlimited, else the oldest ones are deleted)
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
SERVICE="usb-capture.service"
BIN_DIR="/usr/local/bin"

deactivate() {
    systemctl disable --now "$SERVICE" 2> /dev/null || true
    rm -f "/etc/systemd/system/$SERVICE" "$BIN_DIR/check-usb-and-capture.sh" "$BIN_DIR/usb-capture-listener.sh"
    systemctl daemon-reload
    ok "Usb-Capture service & scripts removed"
}

# Ask a whole number: ask_number <header> <default> <min>, return 1 when cancelled
ask_number() {
    local value

    while true; do
        value=$(ask_input "$1" "$2") || return 1
        value="${value:-$2}"
        if [[ "$value" =~ ^[0-9]+$ && "$value" -ge "$3" ]]; then
            echo "$value"
            return 0
        fi
        warning "'$value' is not a number of at least $3"
    done
}

if [[ "$DO" == "Deactivate" ]]; then
    deactivate
    exit 0
fi
if ! usbs_any_plugged "$MAIN_USBS"; then
    if [[ -n "$DO" ]]; then
        failed "No main usb plugged: the activation needs one (Deactivate works without)"
        exit 1
    fi
    DO="Deactivate"
fi
if [[ -z "$DO" ]]; then
    choice=$(ask_choose "Screen of intruder:" "Activate: each failed password" "Activate: every N seconds while locked" \
        "Activate: both" "Deactivate") || choice="Cancel"
    case "$choice" in
        *"failed password") DO="failed" ;;
        *"seconds while locked") DO="interval" ;;
        *"both") DO="both" ;;
        "Deactivate") DO="Deactivate" ;;
        *) skipped "Screen of intruder"; exit 0 ;;
    esac
fi
case "$DO" in
    failed|interval|both) ;;
    "Deactivate") deactivate; exit 0 ;;
    *) failed "Unknown action '$DO' (failed, interval, both, Deactivate)"; exit 1 ;;
esac

install_packages gum fswebcam usbutils xdg-user-dirs || exit 1

INTERVAL=1
if [[ "$DO" != "failed" ]]; then
    if ! INTERVAL=$(ask_number "Seconds between two pictures while the screen is locked (1 = every second):" 1 1); then
        skipped "Screen of intruder"
        exit 0
    fi
fi
if ! MAX_PICTURES=$(ask_number "Max number of pictures kept (0 = unlimited):" 0 0); then
    skipped "Screen of intruder"
    exit 0
fi
case "$DO" in
    failed) info "A picture at each failed password (login / unlock), no main usb plugged" ;;
    interval) info "A picture every $INTERVAL s while the screen is locked, no main usb plugged" ;;
    both) info "A picture at each failed password + every $INTERVAL s while locked, no main usb plugged" ;;
esac
if [[ "$MAX_PICTURES" -eq 0 ]]; then
    info "No limit of pictures"
else
    info "Only the $MAX_PICTURES last pictures are kept"
fi

if ! bash "$SCRIPT_DIR/set-file.sh" "$MAIN_USBS" "$MAX_PICTURES" "$CANCEL_USBS" "$DO" "$INTERVAL"; then
    failed "Setup of take screen of intruder file"
    exit 1
fi
