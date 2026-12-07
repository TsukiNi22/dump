#!/bin/bash
# Usage: bash describe.sh <entry> [<label>]
# Details of a menu entry, shown in the preview of the menu (fzf)
# <entry>: a setup of the main menu (update, keys, pam...), an action of a sub-menu (<setup>/<action>: grub/order...),
# back or quit; the first line says what enter does (📂 opens a menu, ➜ changes an option, ⚙️ runs)
# <label>: label of the entry in its menu, title of an action of a sub-menu
set -euo pipefail

BOLD=$'\033[1m'
MAGENTA=$'\033[35m'
CYAN=$'\033[36m'
YELLOW=$'\033[33m'
GREEN=$'\033[32m'
GREY=$'\033[90m'
RESET=$'\033[0m'

ENTRY="${1:-}"
LABEL="${2:-}"
# Spaces after ⚙️ / ↩️ measured by dump.sh for this terminal (aligned with the 📂 line)
EMOJI_PAD=$(cat "${DUMP_STATE_DIR:-/nonexistent}/emoji_pad" 2> /dev/null || true)
EMOJI_PAD="${EMOJI_PAD:- }"

title() {
    echo "${BOLD}${MAGENTA}$1${RESET}"
    echo "${GREY}$(printf '─%.0s' $(seq 1 ${#1}))${RESET}"
}

# What enter does on the entry
kind() {
    case "$1" in
        menu) echo "📂 ${CYAN}Menu${RESET}: enter opens its actions ${GREY}(nothing runs yet)${RESET}" ;;
        run) echo "⚙️${EMOJI_PAD}${YELLOW}Runs${RESET}: enter twice ${GREY}(first one: confirmation, ctrl-c: stop)${RESET}" ;;
        option) echo "${YELLOW}➜${RESET}  ${GREEN}Option of the dump${RESET}: enter changes it ${GREY}(questions in the list, nothing installed)${RESET}" ;;
        back) echo "↩️${EMOJI_PAD}Back to the main menu ${GREY}(esc does it too)${RESET}" ;;
        quit) echo "🚪 Leave the menu" ;;
    esac
    echo
}

note() {
    echo
    echo "${YELLOW}⚠ $1${RESET}"
}

# Bullets "- " -> "•", lines ending with ':' -> cyan sub-titles
format() {
    sed -e "s/^\( *\)- /\1${CYAN}•${RESET} /" -e "s/^\([A-Z][^•]*:\)$/${CYAN}${BOLD}\1${RESET}/"
}

usb_needed() {
    echo "${YELLOW}Activation: a main usb key plugged${RESET} (not chosen: proposed when it starts), deactivation: none"
    echo
}

{
    case "$ENTRY" in
        # =========================
        # Main menu
        # =========================
        update)
            title "System Update"
            kind run
            echo "Not run at launch anymore (S on the loading screen, or 'dump update'):"
            echo "  - update of every package (dnf / apt / pacman)"
            echo "  - update of the flatpak apps"
            echo "  - firmware updates of fwupd: listed only (install them with fwupdmgr update)"
            echo "  - tools of the menu: fzf (>= 0.59, release of github when too old), gum, curl, gawk, usbutils, less"
            ;;
        keys)
            title "Usb Keys"
            kind option
            echo "Choose the usbs of the 3 usb setups, as many as you want (from lsusb or written by hand):"
            echo "  - main keys (security): Pam Usb, Usb Lock & Power Shutdown, Screen Of Intruder"
            echo "  - cancel keys (optional): stop the Usb Lock & Power Shutdown and the Screen Of Intruder"
            note "Kept until the menu closes; a key is either a main key or a cancel key, never both"
            ;;
        pam)
            title "Pam Usb"
            kind menu
            echo "Password AND a main usb key to log in / unlock / sudo (pam_usb):"
            echo "  - Activate: build pam_usb, its config, the auth stack"
            echo "  - Deactivate: password only again"
            ;;
        lock)
            title "Usb Lock & Power Shutdown"
            kind menu
            echo "Udev rules, each one activated or deactivated alone or both:"
            echo "  - USB Lock: the last main usb removed -> lock the session + suspend"
            echo "  - Power Shutdown: the charger unplugged -> power off"
            echo "  - a cancel usb plugged: nothing happens"
            ;;
        intruder)
            title "Screen Of Intruder"
            kind menu
            echo "Webcam pictures of a possible intruder (no main usb plugged), in ~/Pictures/Intruder_Picture"
            echo "(the pictures folder of your language: ~/Images...):"
            echo "  - at each failed password (login / unlock), or every N seconds while locked, or both"
            echo "  - Deactivate: stop & remove the service"
            ;;
        dotfile)
            title "Dotfile"
            kind run
            echo "Packages: neovim, vim, zsh, zoxide, fastfetch, chafa, sl, tmux, gcc, tree-sitter-cli, clangd, nasm,"
            echo "  shellcheck, npm, rust, cargo, rust-src"
            echo
            echo "  - Oh-My-Zsh (unattended), zsh as default shell"
            echo "  - ~/.zshrc (old one saved in ~/.zshrc.bak), 'dump' alias -> this repository"
            echo "  - ~/.config/nvim: lazy.nvim, rose-pine, treesitter, nvim-cmp, headers & protos"
            echo "  - Language servers of nvim (C / C++, asm, JS / TS / React / Node, Rust, Python, Lua, shell, web, toml...)"
            echo "  - ~/.config/fastfetch: random picture at each launch (rdm_img.sh)"
            echo "  - ~/.tmux.conf + ~/.config/tmux/mode.sh (vi modes), ~/.config/git/ignore"
            note "Your ~/.zshrc is replaced (saved first)"
            ;;
        package)
            title "Package & App"
            kind run
            echo "Repositories: RPM Fusion (free & nonfree), Flathub, vscode"
            echo
            echo "  - base: git, curl, wget, tree, ripgrep, gh, asciiquarium"
            echo "  - dev: gcc, clang, cmake, ccache, gtest, valgrind, python3, tmux"
            echo "  - GPU drivers from the hardware (lspci): NVIDIA driver + CUDA, AMD mesa + ROCm, Intel media + vulkan"
            echo "  - libs (lua, json, httplib, sodium, libconfig, ncurses, qt6), htop, nmap, rsync, glow, doxygen, llvm, perf"
            echo "  - mingw64 cross compiler (fedora only)"
            echo "  - docker (moby-engine, docker-compose, docker group)"
            echo "  - CSFML, binwalk, gobuster, hydra, john, wireshark (wireshark group)"
            echo "  - apps: vscode, telegram, qbittorrent, vesktop & sober (flatpak)"
            note "A failed step is reported and the next ones still run"
            ;;
        custom)
            title "Custom Package & Binary"
            kind menu
            echo "Packages of TsukiNi22 from my-universe (its repositories for dnf / apt / pacman set up first):"
            echo "  - libs: libutils, brain (every build)"
            echo "  - xsuite: xstyle, xdesk, xmouse, xcluster"
            echo "  - pre-release channel (-pre: the newest version), the stable one when there is no -pre"
            ;;
        ai)
            title "AI"
            kind menu
            echo "  - Claude Code, Ollama"
            echo "  - the skills and the context of the ai-utils repository"
            note "The xsuite tools of the skills (xcluster, xstyle): Custom Package & Binary"
            ;;
        n8n)
            title "N8n"
            kind menu
            echo "n8n workflow automation, http://localhost:5678 (local only), as a rootless podman container"
            ;;
        git)
            title "Git"
            kind menu
            echo "  - Config: git user, delivery folders, github ssh key"
            echo "  - Clone: your repositories (libs, xsuite, tools...)"
            ;;
        grub)
            title "Grub & Plymouth"
            kind menu
            echo "Boot of the computer:"
            echo "  - boot order of the UEFI (kept at each boot if wanted), GRUB menu at each boot or one system directly"
            echo "  - Windows & other systems in GRUB, its default entry, reboot once to another system / the BIOS"
            echo "  - restore the boot, GRUB theme, plymouth theme (animated loading / shutdown / reboot)"
            ;;
        wayland)
            title "Wayland"
            kind menu
            echo "Hyprland + the configs of github.com/TsukiNi22/wayland-desktop (styles inspired by its POCs):"
            echo "  - every style with a switcher, or one style alone, or remove the config"
            ;;
        quit)
            title "Quit"
            kind quit
            echo "Leave the menu (ctrl-c too when nothing runs)"
            ;;
        back)
            title "Back"
            kind back
            ;;

        # =========================
        # Pam Usb
        # =========================
        pam/Activate)
            title "Pam Usb › ${LABEL:-Activate}"
            kind run
            usb_needed
            echo "  - build pam_usb from github.com/mcdope/pam_usb"
            echo "  - /etc/security/pam_usb.conf: vendor, model, serial, volume uuid of every plugged main usb (any of them works)"
            echo "  - password AND one main usb (never a cancel usb) to log in / unlock / sudo:"
            echo "    fedora: marked block in system-auth & password-auth (rebuilt by authselect first)"
            echo "    debian: pam-auth-update profile, arch: marked block in system-auth"
            note "Enabled only when pam_usb.so is in the pam folder with all its libraries (no lock-out)"
            ;;
        pam/Deactivate)
            title "Pam Usb › ${LABEL:-Deactivate}"
            kind run
            echo "  - remove the block / profile of the auth stack: password only"
            ;;

        # =========================
        # Usb Lock & Power Shutdown
        # =========================
        lock/*-on)
            title "Usb Lock & Power Shutdown › ${LABEL:-Activate}"
            kind run
            usb_needed
            case "$ENTRY" in
                lock/lock-on) echo "  - USB Lock: one udev rule per main usb, the last one removed -> lock the session + suspend" ;;
                lock/power-on) echo "  - Power Shutdown: udev rule, the charger unplugged -> power off" ;;
                lock/both-on) echo "  - USB Lock (last main usb removed -> lock + suspend) and Power Shutdown (charger unplugged -> power off)" ;;
            esac
            echo "  - /usr/local/bin/usb-lock_power-shutdown.sh run by the rules"
            echo "  - a cancel usb plugged: nothing happens"
            ;;
        lock/*-off)
            title "Usb Lock & Power Shutdown › ${LABEL:-Deactivate}"
            kind run
            case "$ENTRY" in
                lock/lock-off) echo "  - remove the USB Lock rule" ;;
                lock/power-off) echo "  - remove the Power Shutdown rule" ;;
                lock/both-off) echo "  - remove both rules" ;;
            esac
            echo "  - the script is removed when no rule is left, udev reloaded"
            ;;

        # =========================
        # Screen Of Intruder
        # =========================
        intruder/failed|intruder/interval|intruder/both)
            title "Screen Of Intruder › ${LABEL:-Activate}"
            kind run
            usb_needed
            case "$ENTRY" in
                intruder/failed)
                    echo "  - a picture at each failed password of a login / an unlock (journal: pam_unix, pam_usb; not ssh),"
                    echo "    when the screen is locked or nobody is logged in, one per 2 s at most" ;;
                intruder/interval)
                    echo "  - a picture every N seconds while the screen is locked (N asked, 1 = every second)" ;;
                intruder/both)
                    echo "  - a picture at each failed password + every N seconds while locked (N asked)" ;;
            esac
            echo "  - nothing while a main usb (or a cancel usb) is plugged"
            echo "  - ~/Pictures/Intruder_Picture/intruder_<date>.jpg (your pictures folder), owned by you"
            echo "  - max number of pictures kept (asked, 0 = unlimited): the oldest ones are deleted"
            echo "  - usb-capture.service (root: reads the failed passwords of the journal)"
            ;;
        intruder/Deactivate)
            title "Screen Of Intruder › ${LABEL:-Deactivate}"
            kind run
            echo "  - stop & remove usb-capture.service and its scripts (the pictures are kept)"
            ;;

        # =========================
        # Custom Package & Binary
        # =========================
        custom/*)
            title "Custom Package & Binary › ${LABEL:-${ENTRY#custom/}}"
            kind run
            echo "Always first: the my-universe repositories (install.sh, rewritten with the packages added since)"
            echo
            case "$ENTRY" in
                custom/universe) echo "  - only the repositories (mandatory / auto: set up before any other package anyway)" ;;
                custom/all) echo "  - libutils, brain, xstyle, xdesk, xmouse, xcluster" ;;
                custom/libs) echo "  - libutils + brain: every build (optimized, debug, asan + headers)" ;;
                custom/xsuite) echo "  - xstyle, xdesk, xmouse, xcluster" ;;
                custom/libutils)
                    echo "  - libutils: every build (optimized, debug, asan + headers)"
                    echo "  - arch, packages not usable: built from its sources into /usr/local" ;;
                custom/brain) echo "  - brain (libbrain): every build (optimized, debug, asan + headers)" ;;
                custom/xstyle) echo "  - xstyle, the coding style checker (built from its repository when it has no package)" ;;
                custom/xdesk) echo "  - xdesk, remote desktop & terminal" ;;
                custom/xmouse) echo "  - xmouse" ;;
                custom/xcluster)
                    echo "  - xcluster (ex claude-cluster): many Claude Code sessions at once, driven by a global session"
                    echo "  - an old xcluster built in ~/.local/bin hides the package: its removal is proposed" ;;
            esac
            echo "  - pre-release channel (-pre: the newest version, a newer stable replaces it by itself),"
            echo "    the stable package when there is no -pre"
            ;;

        # =========================
        # AI
        # =========================
        ai/*)
            title "AI › ${LABEL:-${ENTRY#ai/}}"
            kind run
            [[ "$ENTRY" == *"Claude Code"* ]] && echo "  - Claude Code: native installer (~/.local/bin/claude, updates itself)"
            [[ "$ENTRY" == "ai/Ollama" ]] && echo "  - Ollama: official installer (/usr/local/bin/ollama + ollama.service), run again = update"
            [[ "$ENTRY" == *"Skills"* && "$ENTRY" != "ai/Skills context" ]] && echo "  - Skills: every skill of ai-utils in ~/.claude/skills"
            [[ "$ENTRY" == *"context"* ]] && echo "  - Skills context: CLAUDE.md, RTK.md, hooks and rtk in ~/.claude"
            note "The skills come from the local clone of the Git setup, or a managed clone otherwise"
            ;;

        # =========================
        # N8n
        # =========================
        n8n/Activate)
            title "N8n › ${LABEL:-Activate}"
            kind run
            echo "  - podman (rootless) + quadlet ~/.config/containers/systemd/n8n.container"
            echo "  - systemd user service n8n.service (host network, restarts always, started at login)"
            echo "  - http://localhost:5678 (local only, data in the volume n8n_data)"
            note "The image is pulled by the first start (can take a few minutes)"
            ;;
        n8n/Deactivate)
            title "N8n › ${LABEL:-Deactivate}"
            kind run
            echo "  - stop and remove the service (the volume n8n_data keeps the workflows)"
            ;;

        # =========================
        # Git
        # =========================
        git/config)
            title "Git › ${LABEL:-Config}"
            kind run
            echo "  - git user (name, email), core.editor nvim, init.defaultBranch main, push.autoSetupRemote"
            echo "  - ~/delivery & ~/personal_delivery repositories"
            echo "  - ~/.ssh/git key: ed25519 (or ed25519-sk on a FIDO2 key), passphrase typed hidden"
            echo "    on the terminal, 256 KDF rounds (slow brute force of a stolen key)"
            echo "  - github host in ~/.ssh/config: post-quantum key exchange only"
            echo "    (mlkem768x25519 / sntrup761x25519), key kept in the agent after the first unlock"
            ;;
        git/clone)
            title "Git › ${LABEL:-Clone}"
            kind run
            echo "Clone (https, push with ssh) any of:"
            echo "  - libutils, cpp_project_template, banana-brain, context-forge -> ~/personal_delivery/cpp/"
            echo "  - xsuite: xstyle, xdesk, xmouse, xnote, xcluster -> ~/personal_delivery/xsuite/"
            echo "  - ai-utils, docker-image, my-universe, wayland-desktop -> ~/personal_delivery/other/"
            echo "  - TsukiNi22 (profile README) -> ~/personal_delivery/TsukiNi22"
            echo "  - other links (separated by spaces) -> chosen folder"
            note "A repository already cloned is kept as it is"
            ;;

        # =========================
        # Grub & Plymouth
        # =========================
        grub/order)
            title "Grub & Plymouth › ${LABEL:-Boot order}"
            kind run
            echo "Order of the UEFI boot entries (Windows Boot Manager, fedora, usb...), the first one starts at power on:"
            echo "  - chosen one by one (Done: the others keep their order)"
            echo "  - kept at each boot if wanted (dump-boot-order.service puts it back: a Windows update often puts"
            echo "    Windows first again)"
            note "The boot menu key of the firmware (F12...) still gives every entry"
            ;;
        grub/menu)
            title "Grub & Plymouth › ${LABEL:-GRUB menu at each boot}"
            kind run
            echo "  - the GRUB of this system first in the boot order: its menu shows at each power on"
            echo "  - it waits for your choice, or N seconds before its default entry (asked)"
            echo "  - Windows & the other systems added to it (os-prober)"
            ;;
        grub/direct)
            title "Grub & Plymouth › ${LABEL:-One system started directly}"
            kind run
            echo "  - the chosen entry first in the boot order: it starts at power on"
            echo "  - this system chosen: its GRUB is hidden (hold Esc / Shift at power on to see it)"
            echo "  - another system chosen (Windows...): GRUB shows its menu when you pick it with the boot key (F12...)"
            ;;
        grub/os-prober)
            title "Grub & Plymouth › ${LABEL:-Windows & other systems in GRUB}"
            kind run
            echo "  - on: os-prober adds Windows & the other systems to the GRUB menu"
            echo "  - off: only this system in it"
            echo "  - grub.cfg generated again"
            ;;
        grub/default)
            title "Grub & Plymouth › ${LABEL:-GRUB default entry}"
            kind run
            echo "  - the entry started at the end of the timeout of the GRUB menu"
            echo "  - this system (newest kernel, follows the updates), Windows, another system..."
            ;;
        grub/reboot)
            title "Grub & Plymouth › ${LABEL:-Reboot once to...}"
            kind run
            echo "  - the next boot only goes to the chosen entry (BootNext), the order doesn't change"
            echo "  - or the firmware setup (BIOS / UEFI)"
            echo "  - reboot now or later"
            note "Shell: reboot_to <entry>, reboot_windows, reboot_bios"
            ;;
        grub/restore)
            title "Grub & Plymouth › ${LABEL:-Restore the boot}"
            kind run
            echo "  - the boot state of before the last change, or of before the first change of the dump"
            echo "  - /etc/default/grub, boot order, order kept at each boot, grub.cfg generated again"
            note "Saved in /var/lib/dump/boot before each change (the restore can be undone too)"
            ;;
        grub/theme)
            title "Grub & Plymouth › ${LABEL:-GRUB theme}"
            kind run
            echo "  - a theme from a repository with an install.sh (link asked, empty to cancel)"
            ;;
        grub/plymouth)
            title "Grub & Plymouth › ${LABEL:-Plymouth theme}"
            kind run
            echo "  - theme of grub_plymouth/plymouth_theme (loader_2): animated 'loading...' at boot (password of the"
            echo "    disk too), 'shutdown...' / 'reboot...' at the end"
            echo "  - kernel parameters of the splash checked (fedora: rhgb quiet in every kernel)"
            echo "  - initramfs generated again (can take a while)"
            ;;

        # =========================
        # Wayland
        # =========================
        wayland/*)
            title "Wayland › ${LABEL:-${ENTRY#wayland/}}"
            kind run
            case "$ENTRY" in
                wayland/all) echo "  - every style + a switcher in the top bar (click: menu, scroll: next), Super: overview" ;;
                wayland/remove) echo "  - remove the config (the saved files are put back)" ;;
                *) echo "  - the style ${ENTRY#wayland/} alone" ;;
            esac
            echo "  - configs of the local clone (~/personal_delivery/other/wayland-desktop on main) or a managed clone"
            echo "  - its install.sh installs the packages of the config for the distribution (hyprland, waybar, quickshell,"
            echo "    cava, the live wallpapers...; fedora: copr sdegler/hyprland), then the configs"
            note "The files already there are saved once (*.wd-backup); log out and choose Hyprland at the login screen"
            ;;
        *)
            echo "No description for '$ENTRY'"
            ;;
    esac
} | format
