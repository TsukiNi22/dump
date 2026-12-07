#!/bin/bash
# Usage: sudo bash take_screen_of_intruder/set-file.sh <main usbs> <max pictures> <cancel usbs> <mode> <interval>
# (lists: "<vendor-id>:<device-id>,...", max pictures: 0 = unlimited, mode: failed | interval | both,
# interval: seconds between two pictures while the screen is locked)
# Install the capture scripts and start the usb-capture service (root: it reads the failed passwords of the journal)
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$SCRIPT_DIR/../utils.sh"

MAIN_USBS="${1:?Error: missing main usbs}"
MAX_PICTURES="${2:-0}"
CANCEL_USBS="${3:-}"
MODE="${4:-failed}"
INTERVAL="${5:-1}"
SERVICE="usb-capture.service"
BIN_DIR="/usr/local/bin"

if overlap=$(usbs_overlap "$MAIN_USBS" "$CANCEL_USBS"); then
    failed "A key can't be both a main key and a cancel key ($overlap)"
    exit 1
fi

# Pictures folder of the user in its language (~/Images, ~/Pictures...), ~/Pictures without xdg-user-dir
pictures_dir() {
    local dir

    dir=$(run_as_user xdg-user-dir PICTURES 2> /dev/null || true)
    if [[ -z "$dir" || "$dir" == "$USER_HOME" ]]; then
        dir="$USER_HOME/Pictures"
    fi
    echo "$dir/Intruder_Picture"
}

OUTPUT_DIR=$(pictures_dir)
tmp_file=$(mktemp)
trap 'rm -f "$tmp_file"' EXIT

sed -e "s|MAIN_USBSV|$(escape_sed "$MAIN_USBS")|g" \
    -e "s|CANCEL_USBSV|$(escape_sed "$CANCEL_USBS")|g" \
    -e "s|WHOAMI|$(escape_sed "$SUDO_USER")|g" \
    -e "s|OUTPUT_DIRV|$(escape_sed "$OUTPUT_DIR")|g" \
    -e "s|MAX_PICTURESV|$(escape_sed "$MAX_PICTURES")|g" \
    "$SCRIPT_DIR/check-usb-and-capture.sh" > "$tmp_file"
install_root_file 755 "$tmp_file" "$BIN_DIR/check-usb-and-capture.sh"
ok "Usb-And-Capture script setup (pictures in $OUTPUT_DIR)"

sed -e "s|MODEV|$(escape_sed "$MODE")|g" \
    -e "s|INTERVALV|$(escape_sed "$INTERVAL")|g" \
    "$SCRIPT_DIR/usb-capture-listener.sh" > "$tmp_file"
install_root_file 755 "$tmp_file" "$BIN_DIR/usb-capture-listener.sh"
ok "Usb-Capture-Listener script setup"

install_root_file 644 "$SCRIPT_DIR/$SERVICE" "/etc/systemd/system/$SERVICE"
ok "Usb-Capture service setup"

systemctl daemon-reload
systemctl enable "$SERVICE"
systemctl restart "$SERVICE"
ok "Start of the Usb-Capture service"
