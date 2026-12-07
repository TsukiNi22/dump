# Dump Script for Linux

### Script to automatically set Pam Usb / Usb Lock & Power Shutdown / Screen Of Intruder / Dotfile / Package & App / Custom Package & Binary / AI / N8n / Git / Grub & Plymouth / Wayland

![Loading screen](docs/img/loading.png)

> [!WARNING]
> The script must be run with `sudo` from the user account (the config files belong to `$SUDO_USER`).

| Family | Distributions (`ID` / `ID_LIKE` of `/etc/os-release`) | Packages |
| ------ | ------------------------------------------------------ | -------- |
| fedora-like | Fedora, RHEL, CentOS, Rocky, Alma... | `dnf` |
| debian-like | Debian, Ubuntu, Mint, Pop!_OS... | `apt` |
| arch-like | Arch, Manjaro, EndeavourOS... | `pacman` |

> [!NOTE]
> The package names are translated for each family, a package missing from the repositories of the distribution is
> reported and skipped (or installed another way: `gum` from the Charm repository, `asciiquarium` from its sources...).

Clone the repository:
```bash
git clone https://github.com/TsukiNi22/dump.git ~/dump
```

Launch the installation:
```bash
cd ~/dump
sudo make            # the menu
sudo make update     # system update, then the menu
sudo make status     # state of every setup in the terminal (nothing is run)
sudo make grub       # the menu opened on a setup: keys, pam, lock, intruder, dotfile, package, custom, ai, n8n, git, grub, wayland
```

> [!TIP]
> Once the dotfiles are installed, the `dump` alias of the zshrc runs `sudo make` in this repository (path written by
> the Dotfile setup, wherever it was cloned): `dump`, `dump update`, `dump status`, `dump grub`... (`usb` = `keys`,
> `boot` / `plymouth` = `grub`).

> [!NOTE]
> The loading screen shows the date of the last system update: `S` runs it (logs below the title), any other key opens
> the menu. Then everything runs in one `fzf` window: a setup runs in the background with its output shown live on the
> right (details, state and output of its last run, `ctrl-l`: whole output), and its questions are asked in the list
> of the window. Every setup can also be run alone (`gum` prompts, `fzf` without gum): `sudo bash Linux/<setup>/launch.sh`
> (`--do <action>`: one action of its sub-menu, nothing asked).

| Entry | Enter |
| ----- | ----- |
| 📂 menu | opens the sub-menu of the setup: its actions, `↩️ Back` / `esc` goes back to the main menu |
| ➜ option | changes a setting of the dump at once (`Usb Keys`) |
| ⚙️ runs | twice: the first one asks for the confirmation (moving or `esc` cancels it) |
| 🚪 Quit | leaves the menu (`esc` / `ctrl-c` too when nothing runs) |

> [!NOTE]
> Each setup shows its real state, read on the system: `●` set up, `◐` partly, `○` not set up (ex: `Pam Usb ● active`,
> `Grub & Plymouth ◐ menu at each boot, 10 s`), and each action of a sub-menu what it is now. `ctrl-c` while a setup
> runs stops it alone (its whole process group), the menu stays open.

| Menu (details of the hovered setup) | Setup running (list locked, live output) | Question of a setup |
| ----------------------------------- | ---------------------------------------- | ------------------- |
| ![Menu](docs/img/menu.png) | ![Setup running](docs/img/running.png) | ![Question](docs/img/question.png) |

## Content of the setups

### Dotfile
| Config | Content |
| ------ | ------- |
| `Zsh` | `.zshrc` with `Oh-My-Zsh`, `zoxide`, aliases (git, make, cmake, docker...) |
| `Neovim` | `lazy.nvim`, `rose-pine`, `nvim-treesitter`, `nvim-cmp`, Xartania / Epitech headers & protos, language servers (C / C++, asm, JS / TS / React / Node, Rust, Python, Lua, shell, HTML / CSS, JSON / YAML / TOML, Markdown, CMake) with the help under the mouse |
| `Fastfetch` | Random picture at each launch (`rdm_img.sh`, `chafa`) |
| `Tmux` | `zsh` as default shell |
| `Git` | Global ignore (`~/.config/git/ignore`) |

### Package
`gcc`, `clang`, `cmake`, `ccache`, `gtest`, `valgrind`, `docker`, `tmux`, `sl`, `csfml`, `binwalk`, `john`, `gobuster`,
`hydra`, `asciiquarium`, `gh`, `ripgrep`

### App
`vscode`, `qBittorrent`, `vesktop`, `sober`, `wireshark`, `Telegram`

### Custom Package & Binary
Packages of [my-universe](https://github.com/TsukiNi22/my-universe), in its pre-release channel (`<name>-pre`: the
newest version, a newer stable release replaces it by itself), the stable package when a project has no `-pre`:

| Name | Content |
| ---- | ------- |
| [`universe`](https://tsukini22.github.io/my-universe/) | The package repositories of my-universe (rpm / deb / pacman): mandatory, set up first by every other choice |
| `All`, `Libs`, `xsuite` | Groups: every package, `libutils` + `brain`, the xsuite tools |
| [`libutils`](https://github.com/TsukiNi22/libutils) | Every build (optimized, debug, asan + headers; built from the sources on arch as a fallback) |
| `brain` | `libbrain`, every build (optimized, debug, asan + headers) |
| [`xstyle`](https://github.com/TsukiNi22/xstyle) | Coding style checker (built from its repository in `/usr/local` when it has no package) |
| [`xdesk`](https://github.com/TsukiNi22/xdesk) | Remote desktop & terminal (Qt6 or TTY, TLS 1.3 post-quantum) |
| [`xmouse`](https://github.com/TsukiNi22/xmouse) | xsuite tool |
| [`xcluster`](https://github.com/TsukiNi22/xcluster) | Many Claude Code sessions driven by a global one (ex `claude-cluster`: the removal of an old build in `~/.local/bin` is proposed) |

### AI
| Name | Content |
| ---- | ------- |
| `Claude Code` | Native installer (`~/.local/bin/claude`) |
| `Ollama` | Official installer (`/usr/local/bin/ollama`, `ollama.service`) |
| `Skills` | Every skill of the [ai-utils](https://github.com/TsukiNi22/ai-utils) repository in `~/.claude/skills` |
| `Skills context` | `CLAUDE.md`, `RTK.md`, hooks and `rtk` (branch `context` of the ai-utils repository) |

> [!TIP]
> The xsuite tools used by the skills (`xcluster`, `xstyle`) are packages: Custom Package & Binary.

### Git
Git user config, `~/delivery` & `~/personal_delivery`, `~/.ssh/git` key, then clone (https, push with ssh) any of:

> [!NOTE]
> The `~/.ssh/git` key is an `ed25519` key (the strongest type of OpenSSH and GitHub, no post-quantum signature key
> exists for ssh yet) or an `ed25519-sk` key on a FIDO2 security key, protected by a passphrase (256 KDF rounds).
> The quantum resistance comes from the key exchange: the github host of `~/.ssh/config` only allows the
> post-quantum hybrids `mlkem768x25519-sha256` and `sntrup761x25519-sha512`.

| Repository | Folder |
| ---------- | ------ |
| `libutils`, `cpp_project_template`, `banana-brain`, `context-forge` | `~/personal_delivery/cpp/` |
| xsuite: `xstyle`, `xdesk`, `xmouse`, `xnote`, `xcluster` | `~/personal_delivery/xsuite/` |
| `ai-utils` | `~/personal_delivery/other/ai-utils` (used by the AI setup) |
| `docker-image`, `my-universe`, `wayland-desktop` | `~/personal_delivery/other/` |
| `TsukiNi22` (profile README) | `~/personal_delivery/TsukiNi22` |
| Other links (separated by spaces) | Chosen folder (default: `~/personal_delivery`) |

> [!CAUTION]
> The Pam Usb setup requires a main usb key (password AND one of the main usbs) in the auth stack, the password asked
> first then the key checked: marked blocks in `/etc/pam.d/system-auth` (+ `password-auth` on fedora-like, rebuilt by
> `authselect` first) or a `pam-auth-update` profile on debian-like. It is only enabled when `pam_usb.so` is installed with all its libraries.

### Screen Of Intruder
Webcam pictures of a possible intruder when no main usb (nor cancel usb) is plugged, in the pictures folder of the user
(`xdg-user-dir PICTURES`: `~/Pictures`, `~/Images`...) `/Intruder_Picture`, the oldest ones deleted over the max asked:

| Mode | Picture |
| ---- | ------- |
| `failed` | at each failed password of a login / an unlock (journal: `pam_unix`, `pam_usb`; never `sshd`), when the screen is locked or nobody is logged in |
| `interval` | every N seconds while the screen is locked |
| `both` | both |

### Grub & Plymouth
| Action | Content |
| ------ | ------- |
| `Boot order` | Order of the UEFI entries chosen one by one, kept at each boot if wanted (`dump-boot-order.service`: a Windows update often puts Windows first again) |
| `GRUB menu at each boot` | The GRUB of this system first, its menu waits N seconds, Windows & the other systems in it (`os-prober`) |
| `One system started directly` | The chosen entry first in the UEFI order; this system chosen: GRUB hidden (`Esc` / `Shift` at power on shows it) |
| `Windows & other systems` | `os-prober` on / off |
| `GRUB default entry` | This system (newest kernel), Windows, another system... |
| `Reboot once to...` | Next boot only (UEFI `BootNext`) to an entry or the firmware setup, now or later |
| `Restore the boot` | State of before the last change, or of before the first change of the dump (`/var/lib/dump/boot`) |
| `GRUB theme` | A theme repository with an `install.sh` |
| `Plymouth theme` | `loader_2`: animated `loading...` at boot (disk password too), `shutdown...` / `reboot...` at the end |

> [!TIP]
> The zshrc has `reboot_to <part of a name | Boot number>` (alone: the entries), `reboot_windows` and `reboot_bios`.

### Wayland
[Hyprland](https://hypr.land) and the configs of the [wayland-desktop](https://github.com/TsukiNi22/wayland-desktop)
repository, chosen when the setup starts; its `install.sh` (`main` branch: the local clone of the Git setup, else a managed
clone in `~/.local/share/wayland-desktop`) installs the packages of the chosen config for the distribution, then the configs:

| Choice | Content |
| ------ | ------- |
| `Wayland` | every style + a switcher in the top bar (click: menu, scroll: next / previous, `Super+Shift+W`), GNOME-like overview (`Super`), live wallpapers |
| `System`, `Dev / low level`, `Ado / blue rose`, `Terminal / better-tty`, `Miku`, `Photographer` | one style alone |
| `Remove the config` | remove the configs, the saved files are put back (the packages stay) |

> [!NOTE]
> The packages (Hyprland, waybar, quickshell, cava, the live wallpapers, the radio of the Ado and Miku styles...) and their
> names per distribution (fedora-like with the copr `sdegler/hyprland`, debian-like, arch-like) are listed in the
> `install.sh` of wayland-desktop; one missing in the repositories of the family is skipped. Log out and choose Hyprland at
> the login screen.

## Get Information about usb id (`vendor-id` / `device-id`)

The usb is chosen from the `lsusb` list in the menu, or written by hand with `Manual`:
```
Bus 001 Device 001: ID 1d6b:0002 Linux Foundation 2.0 root hub
Bus 001 Device 003: ID 5986:211b Bison Electronics Inc. HD Webcam
Bus 001 Device 005: ID 8087:0033 Intel Corp. AX211 Bluetooth
Bus 001 Device 012: ID 04d9:a09f Holtek Semiconductor, Inc. E-Signal LUOM G10 Mechanical Gaming Mouse
Bus 001 Device 019: ID ffff:5678 USB Disk 2.0
Bus 002 Device 001: ID 1d6b:0003 Linux Foundation 3.0 root hub
```

For the `USB Disk 2.0` the `vendor-id` is `ffff` and the `device-id` is `5678`.

| Usb | Used by |
| --- | ------- |
| main keys (`vendor-id:device-id`, as many as wanted) | Pam Usb (any of them unlocks), Usb Lock & Power Shutdown (lock when the last one is removed), Screen Of Intruder (picture when none is plugged) |
| cancel keys (optional, as many as wanted) | Usb Lock & Power Shutdown and Screen Of Intruder: one plugged -> nothing happens |

> [!IMPORTANT]
> A key is either a main key or a cancel key, never both: the selection refuses a key already used by the other role
> and the setups refuse a state where a key is in both lists. A cancel key never unlocks the session (Pam Usb).

> [!NOTE]
> The usb keys are optional (`Usb Keys` in the menu). An activation of the 3 usb setups without a plugged main usb
> proposes to choose the keys when it starts; a deactivation needs no key.
