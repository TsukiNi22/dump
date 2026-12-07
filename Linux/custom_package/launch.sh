#!/bin/bash
# Usage: sudo bash custom_package/launch.sh [--do <packages>] (asked when not given)
# (packages separated by commas: universe, libutils, brain, xstyle, xdesk, xmouse, xcluster, or the groups libs,
# xsuite, all)
# Install the packages of TsukiNi22 from my-universe, its repositories (dnf / apt / pacman) always set up first:
# - pre-release channel (<name>-pre, the newest version: a newer stable replaces it by itself), the stable package when
#   there is no pre-release
# - libs (libutils, brain): every build (optimized, debug, asan + headers), libutils built from the sources on arch when
#   its packages can't be used
# - xsuite (xstyle, xdesk, xmouse, xcluster): the tool, xstyle built from its repository when it has no package
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$SCRIPT_DIR/../utils.sh"

DO=""
if [[ "${1:-}" == "--do" ]]; then
    DO="${2:-}"
    shift 2
fi

# Registers every package repository of my-universe (libutils, brain, context-forge, xsuite...) for dnf / apt / pacman
UNIVERSE_SETUP_URL="https://${GITHUB_USER,,}.github.io/my-universe/install.sh"
LIBUTILS_REPO="https://github.com/$GITHUB_USER/libutils.git"
XSTYLE_REPO="https://github.com/$GITHUB_USER/xstyle.git"
# Builds of a lib: <lib><build>(-pre), optimized (op), debug (db) and asan (as) with their headers (dev)
LIB_BUILDS=("" -dev -op -dev-op -db -dev-db -as -dev-as)
LIBS=(libutils brain)
XSUITE=(xstyle xdesk xmouse xcluster)
# xcluster built from its sources before its package (+ the link of its old name): hide the package in the PATH
OLD_XCLUSTER=("$USER_HOME/.local/bin/xcluster" "$USER_HOME/.local/bin/claude-cluster")

# The source builds (libutils on arch, xstyle) need clang++, cmake and openssl
install_packages gum git curl gpg cmake make clang gcc-c++ python3 openssl-devel || exit 1

# =========================
# Channel
# =========================
# Pre-release name of a package when it exists, else the stable one: channel_name <package>
channel_name() {
    if pkg_available "$1-pre"; then
        echo "$1-pre"
    else
        echo "$1"
    fi
}

# Every build of a lib, in the channel of its main package: install_lib <package>
install_lib() {
    local suffix=""
    local build
    local -a names=()

    if pkg_available "$1-pre"; then
        suffix="-pre"
    elif ! pkg_available "$1"; then
        warning "no $1 package for $OS_FAMILY"
        return 1
    fi
    for build in "${LIB_BUILDS[@]}"; do
        names+=("$1$build$suffix")
    done
    info "$1: ${names[*]}"
    pkg_install "${names[@]}"
}

# A tool of the xsuite: install_tool <name>
install_tool() {
    if ! pkg_available "$1-pre" && ! pkg_available "$1"; then
        warning "no $1 package for $OS_FAMILY yet: see https://github.com/$GITHUB_USER/$1"
        return 1
    fi
    pkg_install "$(channel_name "$1")"
}

# =========================
# Setups
# =========================
# Repositories of every package of my-universe, run again each time: install.sh rewrites its own files with the packages
# added since (a repository already set up on its own is kept)
setup_universe() {
    curl -fsSL "$UNIVERSE_SETUP_URL" | bash -s -- --no-sudo
}

# Fallback of arch: Debug + Asan + Optimized builds from the sources into /usr/local
setup_libutils_sources() {
    local build_dir

    build_dir=$(mktemp -d)
    git clone -q --depth 1 "$LIBUTILS_REPO" "$build_dir/libutils" \
        && cmake -S "$build_dir/libutils" -B "$build_dir/libutils/build" \
        && cmake --build "$build_dir/libutils/build" --target install_release --parallel "$(nproc)"
    local status=$?
    rm -rf "$build_dir"
    return "$status"
}

setup_libutils() {
    if install_lib libutils; then
        return 0
    fi
    if [[ "$OS_FAMILY" == "arch" ]]; then
        warning "libutils can't be installed from the my-universe repositories: built from the sources"
        setup_libutils_sources
        return
    fi
    return 1
}

setup_brain() {
    install_lib libbrain
}

# Package xstyle, else built from its repository into /usr/local (needs libutils)
setup_xstyle() {
    local build_dir

    if install_tool xstyle; then
        return 0
    fi
    warning "xstyle built from $XSTYLE_REPO"
    if ! pkg_available libutils-dev && ! pkg_available libutils-dev-pre && [[ ! -d /usr/local/include/utils ]]; then
        setup_libutils || return 1
    fi
    build_dir=$(mktemp -d)
    git clone -q --depth 1 "$XSTYLE_REPO" "$build_dir/xstyle" \
        && cmake -S "$build_dir/xstyle" -B "$build_dir/xstyle/build" -DCMAKE_BUILD_TYPE=Optimized \
        && cmake --build "$build_dir/xstyle/build" --parallel "$(nproc)" \
        && cmake --install "$build_dir/xstyle/build" --prefix /usr/local
    local status=$?
    rm -rf "$build_dir"
    return "$status"
}

# No source fallback: their builds need Qt6 and more, see their README
setup_xdesk() {
    install_tool xdesk
}

setup_xmouse() {
    install_tool xmouse
}

setup_xcluster() {
    install_tool xcluster
}

# The old xcluster of ~/.local/bin comes before the package in the PATH: removed when the user wants
remove_old_xcluster() {
    local file
    local choice
    local -a found=()

    for file in "${OLD_XCLUSTER[@]}"; do
        if [[ -e "$file" || -L "$file" ]]; then
            found+=("$file")
        fi
    done
    if [[ ${#found[@]} -eq 0 || ! -x /usr/bin/xcluster ]]; then
        return 0
    fi
    info "Old xcluster built from its sources: ${found[*]} (comes before /usr/bin/xcluster in the PATH)"
    choice=$(ask_choose "Remove the old xcluster of ~/.local/bin (the package /usr/bin/xcluster is used then)?" \
        "Remove" "Keep") || choice="Keep"
    if [[ "$choice" != "Remove" ]]; then
        skipped "Old xcluster kept (${found[*]})"
        return 0
    fi
    rm -f "${found[@]}"
    ok "Old xcluster removed: the package is used"
}

# =========================
# Program
# =========================
CHOICES="${DO//,/$'\n'}"
if [[ -z "$CHOICES" ]]; then
    CHOICES=$(ask_choose --multi --selected "$(IFS=,; echo "${LIBS[*]},${XSUITE[*]}")" \
        "Packages to install (my-universe repositories set up first):" "${LIBS[@]}" "${XSUITE[@]}") || CHOICES=""
fi
if [[ -z "$CHOICES" ]]; then
    skipped "Custom package & binary"
    exit 0
fi

# Groups expanded, each package once (mapfile: a setup reading stdin would eat the next choices of a while read loop)
mapfile -t ASKED <<< "$CHOICES"
SELECTED=()
for choice in "${ASKED[@]}"; do
    case "$choice" in
        all) names=("${LIBS[@]}" "${XSUITE[@]}") ;;
        libs) names=("${LIBS[@]}") ;;
        xsuite) names=("${XSUITE[@]}") ;;
        *) names=("$choice") ;;
    esac
    for name in "${names[@]}"; do
        if [[ " ${SELECTED[*]} " != *" $name "* ]]; then
            SELECTED+=("$name")
        fi
    done
done

status=0
# Mandatory: every package comes from these repositories
run_step "SETUP-UNIVERSE" "my-universe repositories" setup_universe || status=1
for choice in "${SELECTED[@]}"; do
    [[ "$choice" == "universe" ]] && continue
    if [[ " ${LIBS[*]} ${XSUITE[*]} " != *" $choice "* ]]; then
        failed "Unknown custom package '$choice' (universe, ${LIBS[*]}, ${XSUITE[*]}, libs, xsuite, all)"
        status=1
        continue
    fi
    run_step "SETUP-${choice^^}" "Setup of $choice" "setup_$choice" || status=1
    if [[ "$choice" == "xcluster" ]]; then
        remove_old_xcluster
    fi
done
exit "$status"
