#!/usr/bin/env bash

# =============================================================================
# Install script for dnd
# =============================================================================
# Automatically installs all required dependencies for dnd
# Supports: Ubuntu, Debian, CentOS, RHEL, Fedora, WSL
# 
# Installs automatically:
#   - curl, zip, ssh, sshpass, pv, script
# 
# Checks and requires (not installed automatically):
#   - git (version checked)
#   - .NET SDK (version checked)
#   - ping (iputils)
# =============================================================================

set -euo pipefail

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

# Check if running as root
check_root() {
    if [ "$EUID" -eq 0 ]; then
        log_warn "Running as root is not recommended. Script will run with sudo where needed."
    fi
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

# Check if command exists
command_exists() {
    command -v "$1" &> /dev/null
}

# Install system packages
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

    # Update package list
    log_info "Updating package list..."
    if ! eval "$PKG_UPDATE" &> /dev/null; then
        log_warn "Failed to update package list, continuing anyway..."
    fi

    # Install packages
    if eval "$PKG_INSTALL" "${missing[@]}"; then
        log_done "Successfully installed: ${missing[*]}"
        return 0
    else
        log_fail "Failed to install packages"
        return 1
    fi
}

# Check and install zip
install_zip() {
    log_info "Checking zip..."
    if command_exists zip; then
        log_done "zip already installed"
    else
        install_packages zip
    fi
}

# Check and install sshpass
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

# Check and install rsync
install_rsync() {
    log_info "Checking rsync..."
    if command_exists rsync; then
        log_done "rsync already installed"
    else
        install_packages rsync
    fi
}

# Check and install pv (pipe viewer for progress)
install_pv() {
    log_info "Checking pv..."
    if command_exists pv; then
        log_done "pv already installed"
    else
        install_packages pv
    fi
}

# Check and install script (from bsdutils/util-linux)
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

# Check for ping (required, but not installed automatically)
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

# Check and install ssh (openssh-client)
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

# Check and install curl (for downloads)
install_curl() {
    log_info "Checking curl..."
    if command_exists curl; then
        log_done "curl already installed"
    else
        install_packages curl
    fi
}

# Check for git (required, but not installed automatically)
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

# Check for .NET SDK (required, but not installed automatically)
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

# Create global alias for dnd
create_alias() {
    local script_dir
    script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
    local script_path="${script_dir}/dnd"
    
    log_info "Setting up global dnd command..."
    
    # Check if script is in PATH
    if echo "$PATH" | grep -q "$script_dir"; then
        log_done "Script directory already in PATH"
    else
        log_info "Creating symlink in /usr/local/bin..."
        if sudo ln -sf "$script_path" /usr/local/bin/dnd 2>/dev/null; then
            log_done "Created symlink: /usr/local/bin/dnd -> $script_path"
            log_info "Note: dnd is now accessible globally"
        else
            log_warn "Could not create symlink. You may need to add the directory to PATH manually."
            log_info "Add to ~/.bashrc: export PATH=\"\$PATH:${script_dir}\""
        fi
    fi
    
    # Make dnd executable
    if chmod +x "$script_path" 2>/dev/null; then
        log_done "Made dnd executable"
    fi
}

# Print installation summary
print_summary() {
    echo ""
    echo "=============================================="
    echo "           Installation Complete!            "
    echo "=============================================="
    echo ""
    log_done "All dependencies have been installed successfully!"
    echo ""
    echo "Next steps:"
    echo "  1. Run 'source ~/.bashrc' to update your PATH"
    echo "  2. Run 'dnd --help' to see usage instructions"
    echo "  3. Run 'dnd --version' to verify installation"
    echo ""
    echo "Example usage:"
    echo "  dnd deploy --net -U user -H example.com -p 22 \\"
    echo "    -D path/to/project \\"
    echo "    -d /var/www/myapp \\"
    echo "    -s myapp.service"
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

    check_root
    detect_package_manager

    log_info "Installing dependencies..."
    echo ""

    # Install core dependencies
    install_curl
    install_zip
    install_ssh
    install_sshpass
    install_pv
    install_script

    echo ""
    log_info "Checking required dependencies..."
    echo ""

    # Check for git, .NET and ping (not installed automatically)
    check_git
    check_dotnet
    check_ping

    # Create global alias
    echo ""
    create_alias

    # Print summary
    print_summary
}

# Run main function
main "$@"
