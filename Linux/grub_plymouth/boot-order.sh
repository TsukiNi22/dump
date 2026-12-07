#!/bin/bash
# Usage: boot-order.sh list | save <num>... | apply
# UEFI boot entries (efibootmgr), known by their EFI file: an OS that recreates its entry gets a new Boot#### number
#   list           "<num>\t<active>\t<key>\t<label>" per entry, in the current boot order (the others at the end)
#   save <num>...  keep these entries first, in this order (saved in /etc/dump/boot-order), the others after them
#   apply          put the saved order back when it changed (run at each boot by dump-boot-order.service, installed as
#                  /usr/local/bin/dump-boot-order.sh: Windows updates often put Windows Boot Manager first again)
set -euo pipefail

SAVED_ORDER="/etc/dump/boot-order" # "<key>\t<label>" per line, the first one boots first

# Every entry, in the BootOrder then the ones out of it
# key = EFI file in lower case (\efi\fedora\shimx64.efi), "label:<label>" for an entry without file (usb, network)
list_entries() {
    efibootmgr -v | LC_ALL=C awk '
        function show(num) {
            printf "%s\t%d\t%s\t%s\n", num, active[num], key[num], label[num]
        }
        /^BootOrder:/ {
            count = split($2, order, ",")
            next
        }
        /^Boot[0-9A-Fa-f][0-9A-Fa-f][0-9A-Fa-f][0-9A-Fa-f][* ]/ {
            num = substr($0, 5, 4)
            active[num] = (substr($0, 9, 1) == "*")
            rest = substr($0, 11)
            tab = index(rest, "\t")
            label[num] = tab ? substr(rest, 1, tab - 1) : rest
            sub(/[ \t]+$/, "", label[num])
            key[num] = "label:" label[num]
            if (match(rest, /\\[Ee][Ff][Ii]\\[^ \t)]*\.[Ee][Ff][Ii]/))
                key[num] = tolower(substr(rest, RSTART, RLENGTH))
            nums[++total] = num
        }
        END {
            for (i = 1; i <= count; i++) {
                if (order[i] in label && !(order[i] in done)) {
                    show(order[i])
                    done[order[i]] = 1
                }
            }
            for (i = 1; i <= total; i++) {
                if (!(nums[i] in done))
                    show(nums[i])
            }
        }
    '
}

current_order() {
    efibootmgr | awk '/^BootOrder:/ {print $2}'
}

save_order() {
    local entries
    local num

    entries=$(list_entries)
    command mkdir -p "$(dirname "$SAVED_ORDER")"
    for num in "$@"; do
        awk -F'\t' -v num="$num" '$1 == num {print $3 "\t" $4; exit}' <<< "$entries"
    done > "$SAVED_ORDER"
}

# The saved entries first (found again by their key), then the others in their current order
apply_order() {
    local entries
    local current
    local wanted
    local key
    local num
    local -a order=()

    [[ -s "$SAVED_ORDER" ]] || return 0
    entries=$(list_entries)
    current=$(current_order)
    while IFS=$'\t' read -r key _; do
        num=$(awk -F'\t' -v key="$key" '$3 == key {print $1; exit}' <<< "$entries")
        if [[ -n "$num" && " ${order[*]:-} " != *" $num "* ]]; then
            order+=("$num")
        fi
    done < "$SAVED_ORDER"
    for num in ${current//,/ }; do
        if [[ " ${order[*]:-} " != *" $num "* ]]; then
            order+=("$num")
        fi
    done
    [[ ${#order[@]} -gt 0 ]] || return 0
    wanted=$(IFS=,; echo "${order[*]}")
    if [[ "$wanted" == "$current" ]]; then
        echo "Boot order unchanged ($current)"
        return 0
    fi
    efibootmgr -q -o "$wanted"
    echo "Boot order put back: $wanted (was $current)"
}

if [[ ! -d /sys/firmware/efi ]]; then
    echo "Not a UEFI system: no boot order to handle" >&2
    exit 1
fi
case "${1:-}" in
    list) list_entries ;;
    save) shift; save_order "$@" ;;
    apply) apply_order ;;
    *)
        echo "Usage: $0 list | save <num>... | apply" >&2
        exit 1
        ;;
esac
