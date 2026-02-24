#!/usr/bin/env bash

# =============================================================================
# Install script for deploy.sh
# =============================================================================
# Automatically installs all required dependencies for deploy.sh
# Supports: Ubuntu, Debian, CentOS, RHEL, Fedora, WSL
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

# Install .NET SDK
install_dotnet() {
    log_info "Checking .NET SDK..."
    
    if command_exists dotnet; then
        local version
        version=$(dotnet --version)
        log_done ".NET SDK already installed (version: $version)"
        return 0
    fi
    
    log_info "Installing .NET SDK..."
    
    # Download and run Microsoft's install script
    local install_script="/tmp/dotnet-install.sh"
    
    if command_exists curl; then
        curl -sSL "https://dot.net/v1/dotnet-install.sh" -o "$install_script"
    elif command_exists wget; then
        wget -q "https://dot.net/v1/dotnet-install.sh" -O "$install_script"
    else
        log_fail "Neither curl nor wget found. Please install one of them first."
        return 1
    fi
    
    chmod +x "$install_script"
    
    # Install .NET SDK to default location
    if "$install_script" --channel 8.0; then
        log_done ".NET SDK 8.0 installed successfully"
        
        # Add to PATH if not already present
        if ! grep -q 'DOTNET_ROOT' ~/.bashrc; then
            echo "" >> ~/.bashrc
            echo "# .NET SDK" >> ~/.bashrc
            echo 'export DOTNET_ROOT="$HOME/.dotnet"' >> ~/.bashrc
            echo 'export PATH="$PATH:$DOTNET_ROOT"' >> ~/.bashrc
            log_info "Added .NET to PATH in ~/.bashrc"
            log_info "Run 'source ~/.bashrc' or restart your terminal to use dotnet"
        fi
    else
        log_fail "Failed to install .NET SDK"
        return 1
    fi
    
    rm -f "$install_script"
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

# Check and install git
install_git() {
    log_info "Checking git..."
    if command_exists git; then
        log_done "git already installed ($(git --version))"
    else
        install_packages git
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
        # sshpass may not be available in default repos on some systems
        if ! install_packages sshpass; then
            log_warn "sshpass not found in repositories."
            log_info "You may need to install it manually:"
            log_info "  Ubuntu/Debian: sudo apt install sshpass"
            log_info "  Or build from source: https://sourceforge.net/projects/sshpass/"
        fi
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

# Create global alias for deploy.sh
create_alias() {
    local script_dir
    script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
    local script_path="${script_dir}/deploy.sh"
    
    log_info "Setting up global deploy alias..."
    
    # Check if script is in PATH
    if echo "$PATH" | grep -q "$script_dir"; then
        log_done "Script directory already in PATH"
    else
        log_info "Creating symlink in /usr/local/bin..."
        if sudo ln -sf "$script_path" /usr/local/bin/deploy 2>/dev/null; then
            log_done "Created symlink: /usr/local/bin/deploy -> $script_path"
            log_info "You can now run 'deploy' from anywhere"
        else
            log_warn "Could not create symlink. You may need to add the directory to PATH manually."
            log_info "Add to ~/.bashrc: export PATH=\"\$PATH:${script_dir}\""
        fi
    fi
    
    # Make deploy.sh executable
    if chmod +x "$script_path" 2>/dev/null; then
        log_done "Made deploy.sh executable"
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
    echo "  2. Run 'deploy --help' to see usage instructions"
    echo "  3. Run 'deploy --version' to verify installation"
    echo ""
    echo "Example usage:"
    echo "  deploy -U user -H example.com -p 22 \\"
    echo "    -D path/to/project \\"
    echo "    -d /var/www/myapp \\"
    echo "    -s myapp.service"
    echo ""
    echo "=============================================="
}

# =============================================================================
# Main
# =============================================================================

main() {
    echo ""
    echo "=============================================="
    echo "     deploy.sh Installation Script           "
    echo "=============================================="
    echo ""
    
    check_root
    detect_package_manager
    
    log_info "Installing dependencies..."
    echo ""
    
    # Install core dependencies
    install_curl
    install_git
    install_zip
    install_ssh
    install_sshpass
    
    # Install .NET SDK (optional but recommended)
    echo ""
    install_dotnet
    
    # Create global alias
    echo ""
    create_alias
    
    # Print summary
    print_summary
}

# Run main function
main "$@"
