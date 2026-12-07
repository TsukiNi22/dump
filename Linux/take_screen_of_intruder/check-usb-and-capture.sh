#!/bin/bash
# Usage: check-usb-and-capture.sh locked | failed (run as root by usb-capture-listener.sh)
# Take a webcam picture of a possible intruder when no main usb (nor cancel usb) is plugged:
#   locked  the screen of WHOAMI is locked
#   failed  a password failed while the screen is locked or nobody is logged in (a failed sudo in the open session is
#           WHOAMI), one picture per FAILED_DELAY seconds at most
# (MAIN_USBSV / CANCEL_USBSV (lists "<vendor-id>:<device-id>" separated by commas) / WHOAMI / OUTPUT_DIRV /
# MAX_PICTURESV are replaced at the installation)
set -euo pipefail

TRIGGER="${1:-locked}"
MAIN_USBS="MAIN_USBSV"
CANCEL_USBS="CANCEL_USBSV"
USER_NAME="WHOAMI"
OUTPUT_DIR="OUTPUT_DIRV"
MAX_PICTURES="MAX_PICTURESV" # 0 = unlimited, else the oldest pictures are deleted
LAST_FAILED="/run/usb-capture.failed" # Time of the last picture of a failed password
FAILED_DELAY=2

# Check that at least one usb of a list is plugged
any_plugged() {
    local usb

    for usb in ${1//,/ }; do
        if lsusb -d "$usb" > /dev/null 2>&1; then
            return 0
        fi
    done
    return 1
}

# Graphical session of the user (x11 / wayland): the columns of loginctl list-sessions change between versions
user_session() {
    local id

    for id in $(loginctl show-user "$USER_NAME" -p Sessions --value 2> /dev/null); do
        if [[ "$(loginctl show-session "$id" -p Class --value 2> /dev/null)" == "user" \
            && "$(loginctl show-session "$id" -p Type --value 2> /dev/null)" =~ ^(x11|wayland)$ ]]; then
            echo "$id"
            return 0
        fi
    done
}

screen_locked() {
    [[ -n "$1" && "$(loginctl show-session "$1" -p LockedHint --value 2> /dev/null)" == "yes" ]]
}

capture() {
    local photo

    photo="$OUTPUT_DIR/intruder_$(date +"%Y-%m-%d_%H-%M-%S").jpg"
    command mkdir -p "$OUTPUT_DIR"
    chown "$USER_NAME:" "$OUTPUT_DIR"
    # fswebcam (fedora / debian), ffmpeg on arch (fswebcam only in the AUR)
    if command -v fswebcam > /dev/null; then
        fswebcam -q -r 1280x720 --jpeg 85 -D 1 "$photo"
    else
        ffmpeg -loglevel error -f v4l2 -video_size 1280x720 -i /dev/video0 -frames:v 1 -y "$photo"
    fi
    chown "$USER_NAME:" "$photo" 2> /dev/null || true
    # The names hold the date -> sorted by name = from the oldest
    if [[ "$MAX_PICTURES" -gt 0 ]]; then
        find "$OUTPUT_DIR" -maxdepth 1 -name 'intruder_*.jpg' | sort | head -n -"$MAX_PICTURES" | xargs -r rm -f
    fi
}

if any_plugged "$MAIN_USBS" || any_plugged "$CANCEL_USBS"; then
    exit 0
fi
session=$(user_session)
case "$TRIGGER" in
    locked)
        screen_locked "$session" || exit 0
        ;;
    failed)
        if [[ -n "$session" ]] && ! screen_locked "$session"; then
            exit 0
        fi
        now=$(date +%s)
        if [[ -f "$LAST_FAILED" && $((now - $(cat "$LAST_FAILED"))) -lt "$FAILED_DELAY" ]]; then
            exit 0
        fi
        echo "$now" > "$LAST_FAILED"
        ;;
    *)
        exit 0
        ;;
esac
capture
exit 0
