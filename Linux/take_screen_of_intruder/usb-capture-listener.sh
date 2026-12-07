#!/bin/bash
# Run the pictures of check-usb-and-capture.sh (MODEV / INTERVALV are replaced at the installation):
#   failed    a picture at each failed password of a login / an unlock (journal: pam_unix, pam_usb; not sshd)
#   interval  a picture every INTERVALV seconds while the screen is locked
#   both      the two
set -euo pipefail

MODE="MODEV"
INTERVAL="INTERVALV"
CAPTURE="/usr/local/bin/check-usb-and-capture.sh"
FAILED_PATTERN='pam_unix\([^)]*:auth\): authentication failure|pam_usb.*([Dd]enied|[Ff]ail)'

if [[ "$MODE" == "interval" || "$MODE" == "both" ]]; then
    while true; do
        "$CAPTURE" locked || true
        sleep "$INTERVAL"
    done &
fi
if [[ "$MODE" == "failed" || "$MODE" == "both" ]]; then
    journalctl -f -n 0 -o short 2> /dev/null \
        | grep --line-buffered -E "$FAILED_PATTERN" \
        | grep --line-buffered -v sshd \
        | while read -r _; do
            "$CAPTURE" failed || true
        done &
fi
wait
