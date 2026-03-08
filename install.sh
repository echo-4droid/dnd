#!/usr/bin/env bash

# =============================================================================
# Install script for dnd
# =============================================================================
# Installation: curl -fsSL https://raw.githubusercontent.com/echo-4droid/dnd/main/install.sh | bash
#
# What it does:
#   1. Downloads dnd and lib/ to ~/.dnd/
#   2. Installs system dependencies: curl, zip, ssh, sshpass, pv, script
#   3. Checks for required tools: git, dotnet, ping
#   4. Creates symlink: /usr/local/bin/dnd -> ~/.dnd/dnd
#
# Supports: Ubuntu, Debian, CentOS, RHEL, Fedora, WSL
# =============================================================================

set -euo pipefail

# Configuration
REPO_OWNER="echo-4droid"
REPO_NAME="dnd"
REPO_BRANCH="main"
INSTALL_DIR="$HOME/.dnd"
GITHUB_RAW="https://raw.githubusercontent.com/${REPO_OWNER}/${REPO_NAME}/${REPO_BRANCH}"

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
# Download Functions
# =============================================================================

download_file() {
    local remote_path="$1"
    local local_path="$2"
    local url="${GITHUB_RAW}/${remote_path}"
    
    log_info "Downloading: $remote_path"
    
    if curl -fsSL "$url" -o "$local_path" 2>/dev/null; then
        return 0
    else
        log_fail "Failed to download: $remote_path"
        return 1
    fi
}

download_dnd() {
    log_info "Downloading dnd files to $INSTALL_DIR..."
    
    if [ -d "$INSTALL_DIR" ]; then
        log_info "Removing existing installation..."
        rm -rf "$INSTALL_DIR"
    fi
    
    mkdir -p "$INSTALL_DIR"
    mkdir -p "$INSTALL_DIR/lib/commands"
    mkdir -p "$INSTALL_DIR/lib/pipelines"
    
    local files=(
        "dnd"
        "lib/commands/deploy.sh"
        "lib/commands/restore.sh"
        "lib/commands/logs.sh"
        "lib/pipelines/net.sh"
        "lib/env.sh"
        "lib/git.sh"
        "lib/log.sh"
        "lib/ui.sh"
        "AGENTS.md"
    )
    
    local failed=()
    
    for file in "${files[@]}"; do
        local local_path="$INSTALL_DIR/$file"
        local local_dir
        local_dir=$(dirname "$local_path")
        
        mkdir -p "$local_dir"
        
        if download_file "$file" "$local_path"; then
            :
        else
            failed+=("$file")
        fi
    done
    
    if [ ${#failed[@]} -gt 0 ]; then
        log_fail "Failed to download files: ${failed[*]}"
        return 1
    fi
    
    chmod +x "$INSTALL_DIR/dnd"
    
    log_done "All files downloaded successfully"
    return 0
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

install_zip() {
    log_info "Checking zip..."
    if command_exists zip; then
        log_done "zip already installed"
    else
        install_packages zip
    fi
}

install_ssh() {
    log_info "Checking SSH client..."
    if command_exists ssh; then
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
    log_info "Creating global dnd command..."
    
    if sudo ln -sf "$INSTALL_DIR/dnd" /usr/local/bin/dnd 2>/dev/null; then
        log_done "Created symlink: /usr/local/bin/dnd -> $INSTALL_DIR/dnd"
    else
        log_warn "Could not create symlink. You may need to add dnd to PATH manually."
        log_info "Add to ~/.bashrc: export PATH=\"\$PATH:$INSTALL_DIR\""
    fi
}

print_summary() {
    echo ""
    echo "=============================================="
    echo "           Installation Complete!            "
    echo "=============================================="
    echo ""
    log_done "dnd installed to $INSTALL_DIR"
    echo ""
    echo "Next steps:"
    echo "  1. Run 'source ~/.bashrc' or open new terminal"
    echo "  2. Run 'dnd --help' to see usage instructions"
    echo "  3. Run 'dnd --version' to verify installation"
    echo ""
    echo "Example usage:"
    echo "  dnd deploy --net -U user -H example.com -p 22 \\"
    echo "    -D path/to/project \\"
    echo "    -d /var/www/myapp \\"
    echo "    -s myapp.service"
    echo ""
    echo "Restore from backup:"
    echo "  dnd restore -U user -H example.com -s myapp --last"
    echo ""
    echo "Manage logs:"
    echo "  dnd logs --list"
    echo "  dnd logs --clear"
    echo ""
    echo "=============================================="
}

# =============================================================================
# Main
# =============================================================================

main() {
    echo ""
    echo "=============================================="
    echo "     dnd Installation Script                 "
    echo "=============================================="
    echo ""

    detect_package_manager

    echo ""
    log_info "Step 1: Downloading dnd..."
    echo ""
    
    install_curl
    download_dnd || exit 1

    echo ""
    log_info "Step 2: Installing system dependencies..."
    echo ""

    install_zip
    install_ssh
    install_sshpass
    install_pv
    install_script

    echo ""
    log_info "Step 3: Checking required dependencies..."
    echo ""

    check_git
    check_dotnet
    check_ping

    echo ""
    log_info "Step 4: Creating symlink..."
    echo ""

    create_symlink

    print_summary
}

main "$@"
