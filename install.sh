#!/usr/bin/env bash

# =============================================================================
# Install script for dnd
# =============================================================================
# Installation: curl -fsSL https://raw.githubusercontent.com/echo-4droid/dnd/master/install.sh | bash
#
# From a checkout: bash install.sh --local
# Both methods update program files without removing logs or worktrees.
#
# Supports: Ubuntu, Debian, CentOS, RHEL, Fedora, WSL
# =============================================================================

set -euo pipefail

# Configuration
REPO_OWNER="echo-4droid"
REPO_NAME="dnd"
REPO_BRANCH="master"
INSTALL_DIR="$HOME/.dnd"
ARCHIVE_URL="https://codeload.github.com/${REPO_OWNER}/${REPO_NAME}/tar.gz/refs/heads/${REPO_BRANCH}"

# Colors
NC='\033[0m'
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'

INFO="${BLUE}[info]${NC}"
DONE="${GREEN}[done]${NC}"
FAIL="${RED}[fail]${NC}"
WARN="${YELLOW}[warn]${NC}"

# =============================================================================
# Helper Functions
# =============================================================================

log_info() {
    echo -e "${INFO} $1"
}

log_done() {
    echo -e "${DONE} $1"
}

log_fail() {
    echo -e "${FAIL} $1"
}

log_warn() {
    echo -e "${WARN} $1"
}

# Detect package manager
detect_package_manager() {
    if command -v apt &> /dev/null; then
        PKG_MANAGER="apt"
        PKG_UPDATE="sudo apt update"
        PKG_INSTALL="sudo apt install -y"
    elif command -v yum &> /dev/null; then
        PKG_MANAGER="yum"
        PKG_UPDATE="sudo yum check-update"
        PKG_INSTALL="sudo yum install -y"
    elif command -v dnf &> /dev/null; then
        PKG_MANAGER="dnf"
        PKG_UPDATE="sudo dnf check-update"
        PKG_INSTALL="sudo dnf install -y"
    elif command -v zypper &> /dev/null; then
        PKG_MANAGER="zypper"
        PKG_UPDATE="sudo zypper refresh"
        PKG_INSTALL="sudo zypper install -y"
    elif command -v pacman &> /dev/null; then
        PKG_MANAGER="pacman"
        PKG_UPDATE="sudo pacman -Sy"
        PKG_INSTALL="sudo pacman -S --noconfirm"
    else
        log_fail "Unsupported package manager. Please install dependencies manually."
        exit 1
    fi
    
    log_info "Detected package manager: $PKG_MANAGER"
}

command_exists() {
    command -v "$1" &> /dev/null
}

install_packages() {
    local packages=("$@")
    local missing=()

    for pkg in "${packages[@]}"; do
        if ! command_exists "$pkg"; then
            missing+=("$pkg")
        else
            log_done "$pkg already installed"
        fi
    done

    if [ ${#missing[@]} -eq 0 ]; then
        log_done "All packages are already installed"
        return 0
    fi

    log_info "Installing missing packages: ${missing[*]}"

    log_info "Updating package list..."
    eval "$PKG_UPDATE" &> /dev/null || log_warn "Failed to update package list, continuing..."

    if eval "$PKG_INSTALL" "${missing[@]}"; then
        log_done "Successfully installed: ${missing[*]}"
        return 0
    else
        log_fail "Failed to install packages"
        return 1
    fi
}

# =============================================================================
# Installation
# =============================================================================

install_dnd() (
    local source_dir="$1"
    local stage file
    mkdir -p "$INSTALL_DIR"
    stage=$(mktemp -d "$INSTALL_DIR/.install.XXXXXXXX")
    trap 'rm -rf -- "$stage"' EXIT

    if [[ -z "$source_dir" ]]; then
        log_info "Downloading $REPO_NAME from $REPO_BRANCH..."
        source_dir="$stage/source"
        mkdir "$source_dir"
        curl -fsSL "$ARCHIVE_URL" -o "$stage/dnd.tar.gz"
        tar -xzf "$stage/dnd.tar.gz" --strip-components=1 -C "$source_dir"
    fi

    local files=(
        "lib/env.sh"
        "lib/git.sh"
        "lib/log.sh"
        "lib/ui.sh"
        "lib/pipelines/net.sh"
        "lib/commands/deploy.sh"
        "lib/commands/restore.sh"
        "lib/commands/logs.sh"
        "AGENTS.md"
        "dnd"
    )

    for file in "${files[@]}"; do
        install -Dm644 "$source_dir/$file" "$stage/new/$file"
        if [[ "$file" != AGENTS.md ]]; then
            bash -n "$stage/new/$file"
        fi
    done
    chmod 755 "$stage/new/dnd"
    "$stage/new/dnd" deploy --help >/dev/null
    "$stage/new/dnd" restore --help >/dev/null
    "$stage/new/dnd" logs --help >/dev/null

    mkdir -p "$INSTALL_DIR/lib/commands" "$INSTALL_DIR/lib/pipelines"
    mkdir -p "$stage/old/lib/commands" "$stage/old/lib/pipelines"
    for file in "${files[@]}"; do
        if [[ -e "$INSTALL_DIR/$file" || -L "$INSTALL_DIR/$file" ]]; then
            cp -pP "$INSTALL_DIR/$file" "$stage/old/$file"
        fi
    done

    # Пока идёт замена, при ошибке возвращаем только уже обновлённые файлы.
    trap 'rollback_install "$stage" "${files[@]}"' EXIT
    trap 'exit 130' INT TERM HUP
    for file in "${files[@]}"; do
        mv -fT "$stage/new/$file" "$INSTALL_DIR/$file"
    done
    "$INSTALL_DIR/dnd" --version
    trap 'rm -rf -- "$stage"' EXIT
)

rollback_install() {
    local stage="$1" file
    shift
    log_fail "Installation failed. Restoring previous files..."
    for file in "$@"; do
        [[ -e "$stage/new/$file" ]] && continue
        if [[ -e "$stage/old/$file" || -L "$stage/old/$file" ]]; then
            mv -fT "$stage/old/$file" "$INSTALL_DIR/$file"
        else
            rm -f -- "$INSTALL_DIR/$file"
        fi
    done
    rm -rf -- "$stage"
}

# =============================================================================
# Dependency Functions
# =============================================================================

install_curl() {
    log_info "Checking curl..."
    if command_exists curl; then
        log_done "curl already installed"
    else
        install_packages curl
    fi
}

install_ssh() {
    log_info "Checking SSH client..."
    if command_exists ssh && command_exists ssh-agent && command_exists ssh-add; then
        log_done "SSH client already installed ($(ssh -V 2>&1 | cut -d' ' -f1-2))"
    else
        if [ "$PKG_MANAGER" = "apt" ]; then
            install_packages openssh-client
        elif [ "$PKG_MANAGER" = "yum" ] || [ "$PKG_MANAGER" = "dnf" ]; then
            install_packages openssh-clients
        elif [ "$PKG_MANAGER" = "zypper" ]; then
            install_packages openssh
        elif [ "$PKG_MANAGER" = "pacman" ]; then
            install_packages openssh
        fi
    fi
}

install_sshpass() {
    log_info "Checking sshpass..."
    if command_exists sshpass; then
        log_done "sshpass already installed"
    else
        if ! install_packages sshpass; then
            log_warn "sshpass not found in repositories."
            log_info "You may need to install it manually:"
            log_info "  Ubuntu/Debian: sudo apt install sshpass"
            log_info "  Or build from source: https://sourceforge.net/projects/sshpass/"
        fi
    fi
}

install_pv() {
    log_info "Checking pv..."
    if command_exists pv; then
        log_done "pv already installed"
    else
        install_packages pv
    fi
}

install_script() {
    log_info "Checking script..."
    if command_exists script; then
        log_done "script already installed"
    else
        if [ "$PKG_MANAGER" = "apt" ]; then
            install_packages bsdutils
        elif [ "$PKG_MANAGER" = "yum" ] || [ "$PKG_MANAGER" = "dnf" ]; then
            install_packages util-linux
        elif [ "$PKG_MANAGER" = "zypper" ]; then
            install_packages util-linux
        elif [ "$PKG_MANAGER" = "pacman" ]; then
            install_packages util-linux
        fi
    fi
}

check_ping() {
    log_info "Checking ping..."
    if command_exists ping; then
        log_done "ping already installed"
    else
        log_fail "ping is not installed!"
        log_info "Please install ping manually:"
        log_info "  Ubuntu/Debian: sudo apt install iputils-ping"
        log_info "  CentOS/RHEL: sudo yum install iputils"
        log_info "  Fedora: sudo dnf install iputils"
        log_info "  Arch: sudo pacman -S iputils"
        exit 1
    fi
}

check_git() {
    log_info "Checking git..."
    if command_exists git; then
        log_done "git already installed ($(git --version))"
    else
        log_fail "git is not installed!"
        log_info "Please install git manually:"
        log_info "  Ubuntu/Debian: sudo apt install git"
        log_info "  CentOS/RHEL: sudo yum install git"
        log_info "  Fedora: sudo dnf install git"
        log_info "  Arch: sudo pacman -S git"
        exit 1
    fi
}

check_dotnet() {
    log_info "Checking .NET SDK..."
    if command_exists dotnet; then
        local version
        version=$(dotnet --version)
        log_done ".NET SDK already installed (version: $version)"
    else
        log_fail ".NET SDK is not installed!"
        log_info "Please install .NET SDK manually:"
        log_info "  Official installer: https://dotnet.microsoft.com/download"
        log_info "  Or run: curl -sSL https://dot.net/v1/dotnet-install.sh | bash"
        exit 1
    fi
}

create_symlink() {
    local link=/usr/local/bin/dnd
    if [[ ! -e "$link" && ! -L "$link" ]]; then
        sudo ln -sT "$INSTALL_DIR/dnd" "$link" || log_warn "Could not create $link."
    fi
}

main() {
    local source_dir=""
    if [[ $# -eq 1 && "$1" == --local && -n "${BASH_SOURCE[0]:-}" ]]; then
        source_dir=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
    elif [[ $# -ne 0 ]]; then
        echo "Usage: bash install.sh [--local]" >&2
        exit 1
    fi

    if (( BASH_VERSINFO[0] < 4 )); then
        log_fail "dnd requires Bash 4 or newer."
        exit 1
    fi

    check_git
    check_dotnet
    check_ping
    detect_package_manager

    if [[ -z "$source_dir" ]]; then
        install_curl
    fi
    install_ssh
    install_sshpass
    install_pv
    install_script
    install_packages tar gzip

    local cmd
    for cmd in ssh ssh-agent ssh-add pv script tar gzip; do
        if ! command_exists "$cmd"; then
            log_fail "Missing command: $cmd"
            exit 1
        fi
    done

    install_dnd "$source_dir"
    create_symlink
    log_done "Installed in $INSTALL_DIR"
    if ! command_exists sshpass; then
        log_warn "Only SSH key authentication (-i) is available until you install sshpass."
    fi
    if [[ "$(command -v dnd)" -ef "$INSTALL_DIR/dnd" ]]; then
        log_info "Run dnd --help to see available commands."
    else
        log_warn "To use this installation, add the following line to your shell profile:"
        echo '  export PATH="$HOME/.dnd:$PATH"'
    fi
}

main "$@"
