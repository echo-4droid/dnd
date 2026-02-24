#!/usr/bin/env bash

# =============================================================================
# Deploy script for .NET applications
# =============================================================================

# Version
declare -r VERSION="1.4.0"

# Enable strict error handling
set -euo pipefail

# Get script directory and set absolute paths
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
WORK_DIR="$(pwd)"
LOG_DIR="${HOME}/.deploy/logs"

# =============================================================================
# Constants
# =============================================================================

# Animation constants
declare -r PROGRESS_DELAY=0.1
declare -r SPINNER_FRAMES=("⠋" "⠙" "⠹" "⠸" "⠼" "⠴" "⠦" "⠧" "⠇" "⠏")
declare -r PROGRESS_BAR_WIDTH=10

# Progress file directory
declare -g PROGRESS_DIR=""

# =============================================================================
# Variables
# =============================================================================

# Color definitions
NC='\033[0m' # No Color
RED='\033[0;31m'
GREEN='\033[0;32m'
BLUE='\033[1;34m'
YELLOW='\033[1;33m'

# Output indentation (3 spaces for spinner width)
declare -r INDENT="   "

# Initialize variables (snake_case naming)
declare user host port password project_dir app_path service_name environment='' rollup_region=''
declare -a required_tools=("dotnet" "zip" "sshpass" "ssh" "scp" "git")
declare -g current_operation="none"
declare -g backup_path=""
declare -g service_name=""
declare -g absolute_project_dir=""

# Git worktree variables
declare -g git_root_dir=""
declare -g worktree_path=""
declare -g worktree_branch=""
declare -g original_dir=""
declare -g use_worktree=false

# =============================================================================
# Interrupt Handlers
# =============================================================================

handle_interrupt() {
    log_info "Script interrupted by user!"

    case $current_operation in
        "publish")
            if [[ -n "$absolute_project_dir" ]]; then
                local log_file="${LOG_DIR}/publish.log"

                (
                    progress_wrapper "Cleaning up publish artifacts" \
                        "if [ -d \"${absolute_project_dir}/bin/publish\" ]; then rm -r \"${absolute_project_dir}/bin/publish\"; fi >> '${log_file}' 2>&1"

                    if [ $? -ne 0 ]; then
                        log_error "Cleaning up publish artifacts failed"
                        show_log_error "$log_file" 15
                        exit 1
                    fi
                ) || exit 1

                log_success "Cleaning up publish artifacts"
            fi
            ;;
        "archivate")
            if [[ -n "$absolute_project_dir" ]]; then
                local log_file="${LOG_DIR}/archivate.log"

                (
                    progress_wrapper "Cleaning up archive" \
                        "if [ -f \"${absolute_project_dir}/bin/app.zip\" ]; then rm -f \"${absolute_project_dir}/bin/app.zip\"; fi >> '${log_file}' 2>&1"

                    if [ $? -ne 0 ]; then
                        log_error "Cleaning up archive failed"
                        show_log_error "$log_file" 15
                        exit 1
                    fi
                ) || exit 1

                log_success "Cleaning up archive"
            fi
            ;;
        "upload")
            if [[ -n "$absolute_project_dir" ]]; then
                local log_file="${LOG_DIR}/upload.log"

                (
                    progress_wrapper "Cleaning up archive" \
                        "if [ -f \"${absolute_project_dir}/bin/app.zip\" ]; then rm -f \"${absolute_project_dir}/bin/app.zip\"; fi >> '${log_file}' 2>&1"

                    if [ $? -ne 0 ]; then
                        log_error "Cleaning up archive failed"
                        show_log_error "$log_file" 15
                        exit 1
                    fi
                ) || exit 1

                log_success "Cleaning up archive"
            fi
            ;;
        "deploy")
            if [[ -n "$backup_path" && -n "$service_name" ]]; then
                local log_file="${LOG_DIR}/deploy.log"

                (
                    progress_wrapper "Rolling back deployment" \
                        "restore '${backup_path}' >> '${log_file}' 2>&1"

                    if [ $? -ne 0 ]; then
                        log_error "Rolling back deployment failed"
                        show_log_error "$log_file" 15
                        exit 1
                    fi
                ) || exit 1

                log_success "Rolling back deployment"
            fi
            ;;
    esac

    # Cleanup worktree on interrupt (check both flag and path)
    if [ "$use_worktree" = true ] || [ -n "$worktree_path" ]; then
        cleanup_worktree
    fi

    log_success "Cleanup complete. Exiting."
    exit 1
}

init_signals() {
    trap handle_interrupt SIGINT SIGTERM
}

# =============================================================================
# Dependencies
# =============================================================================

check_dependencies() {
    for tool in "${required_tools[@]}"; do
        if ! command -v "$tool" &> /dev/null; then
            log_error "Required tool not found: $tool"
            exit 1
        fi
    done
    log_success "All dependencies are installed"
}

# =============================================================================
# Environment Validation
# =============================================================================

validate_environment() {
    local errors=0

    # Validate SSH credentials
    if [ -z "$user" ]; then
        log_error "User (-U) is required"
        ((errors++))
    fi

    if [ -z "$host" ]; then
        log_error "Host (-H) is required"
        ((errors++))
    fi

    if [ -z "$port" ]; then
        log_error "Port (-p) is required"
        ((errors++))
    fi

    if [ -z "$project_dir" ]; then
        log_error "Project directory (-D) is required"
        ((errors++))
    fi

    if [ -z "$app_path" ]; then
        log_error "Application path (-d) is required"
        ((errors++))
    fi

    if [ -z "$service_name" ]; then
        log_error "Service name (-s) is required"
        ((errors++))
    fi

    # Validate project directory exists
    if [ -n "$project_dir" ]; then
        local abs_project_dir="${WORK_DIR}/${project_dir}"
        if [ ! -d "$abs_project_dir" ]; then
            log_error "Project directory does not exist: ${abs_project_dir}"
            ((errors++))
        fi

        # Check for .csproj file
        if ! ls "$abs_project_dir"/*.csproj 2>/dev/null | grep -q .; then
            log_error "No .csproj file found in: ${abs_project_dir}"
            ((errors++))
        fi
    fi

    if [ $errors -gt 0 ]; then
        log_error "Validation failed with ${errors} error(s)"
        return 1
    fi

    log_success "Environment validation passed"
    return 0
}

# =============================================================================
# Git Worktree Functions
# =============================================================================

# Find git repository root (search up to 5 levels up)
# Arguments:
#   $1 - Starting directory
# Returns: Git root path on success, exits with 1 on failure
find_git_root() {
    local current_dir="$1"
    local max_depth=5
    local depth=0

    while [ $depth -lt $max_depth ]; do
        if [ -d "$current_dir/.git" ]; then
            echo "$current_dir"
            return 0
        fi

        # Move to parent directory
        local parent_dir="$(dirname "$current_dir")"

        # Stop if we've reached the filesystem root
        if [ "$parent_dir" == "$current_dir" ]; then
            break
        fi

        current_dir="$parent_dir"
        ((depth++))
    done

    return 1
}

# Create temporary worktree for safe deployment
# Uses global variables: LOG_DIR, git_root_dir, worktree_path, worktree_branch, original_dir, use_worktree
# Sets: git_root_dir, worktree_path, worktree_branch, original_dir, use_worktree
setup_worktree() {
    local log_file="${LOG_DIR}/worktree.log"

    # Try to find git root from current directory
    original_dir="$(pwd)"
    git_root_dir="$(find_git_root "$original_dir")" || {
        log_info "Git repository not found, working without worktree"
        use_worktree=false
        return 0
    }

    use_worktree=true

    # Create worktrees directory
    local worktrees_base="/tmp/deploy/worktrees"
    mkdir -p "$worktrees_base"

    # Generate unique worktree path and branch name
    local timestamp="$(date +%Y%m%d_%H%M%S)"
    local repo_name="$(basename "$git_root_dir")"
    worktree_path="${worktrees_base}/${repo_name}_${timestamp}"
    worktree_branch="deploy_temp_${timestamp}"

    # Get current branch name
    local current_branch="$(git -C "$git_root_dir" rev-parse --abbrev-ref HEAD)"

    # Check if worktree path already exists (from previous failed run)
    if [ -d "$worktree_path" ]; then
        log_info "Worktree path already exists, removing..."
        if ! git -C "$git_root_dir" worktree remove "$worktree_path" --force 2>> "$log_file"; then
            log_error "Failed to remove existing worktree"
            use_worktree=false
            return 1
        fi
    fi

    # Create worktree and checkout files directly
    if ! progress_wrapper "Creating git worktree" \
        "git -C '${git_root_dir}' worktree add -b '${worktree_branch}' '${worktree_path}' '${current_branch}' 2>&1"
    then
        log_error "Creating git worktree failed"
        log_info "Cleaning up failed worktree..."
        cleanup_worktree
        return 1
    fi

    log_success "Git worktree created at ${worktree_path}"
    log_info "Temporary branch: ${worktree_branch}"
}

# Cleanup worktree and temporary branch
# Uses global variables: use_worktree, worktree_path, git_root_dir, LOG_DIR
# Resets: git_root_dir, worktree_path, worktree_branch, original_dir, use_worktree
cleanup_worktree() {
    if [ "$use_worktree" = false ] && [ -z "$worktree_path" ]; then
        log_success "No worktree to cleanup"
        return 0
    fi

    local log_file="${LOG_DIR}/worktree.log"

    # Remove worktree (this also removes the temporary branch)
    if [ -d "$worktree_path" ]; then
        progress_wrapper "Removing git worktree" \
            "git -C '${git_root_dir}' worktree remove '${worktree_path}' --force 2>&1"

        if [ $? -ne 0 ]; then
            log_error "Removing git worktree failed"
            exit 1
        fi

        log_success "Git worktree removed"
    fi

    # Reset variables
    git_root_dir=""
    worktree_path=""
    worktree_branch=""
    original_dir=""
    use_worktree=false
}

# =============================================================================
# Argument Parsing
# =============================================================================

parse_arguments() {
    while [ -n "${1:-}" ]; do
        case "$1" in
            -v|--version)
                echo "deploy.sh version ${VERSION}"
                exit 0
                ;;
            -h|--help)
                echo "Usage: $0 -U <user> -H <host> -p <port> -D <project_directory> -d <app_path> -s <service_name> [OPTIONS]"
                echo "Options:"
                echo "  -e <environment>     Specify environment to keep (e.g., testing, staging) and delete others"
                echo "  -r <rollup_region>   Specify rollup region (e.g., EU, CS)"
                echo "  -v, --version        Show version information"
                echo ""
                echo "Git worktree:"
                echo "  Script automatically creates a temporary git worktree in /tmp/deploy/worktrees"
                echo "  for safe deployment without affecting your working directory."
                echo "  Worktree and temporary branch are cleaned up after deployment."
                exit 0
                ;;
            -U)
                shift
                user="${1:-}"
                ;;
            -H)
                shift
                host="${1:-}"
                ;;
            -p)
                shift
                port="${1:-}"
                ;;
            -D)
                shift
                project_dir="${1:-}"
                ;;
            -d)
                shift
                app_path="${1:-}"
                ;;
            -s)
                shift
                service_name="${1:-}"
                ;;
            -e)
                shift
                environment="${1:-}"
                ;;
            -r)
                shift
                rollup_region="${1:-}"
                ;;
            *)
                log_error "Invalid option: $1"
                exit 1
                ;;
        esac
        shift
    done

    # Validate required arguments
    if [[ -z "$user" || -z "$host" || -z "$port" || -z "$project_dir" || -z "$app_path" || -z "$service_name" ]]; then
        log_error "Missing required arguments"
        echo "Usage: $0 -U <user> -H <host> -p <port> -D <project_directory> -d <deploy_directory> -s <service_name>"
        exit 1
    fi
}

# =============================================================================
# Logging
# =============================================================================

init_logging() {
    mkdir -p "$LOG_DIR"
    for log in "${LOG_DIR}/"{publish,archivate,upload,deploy,backup,restore,cleanup,worktree}.log
    do
        > "$log"
    done
    
    # Create progress directory
    PROGRESS_DIR=$(mktemp -d)
}

cleanup_progress() {
    if [[ -n "$PROGRESS_DIR" && -d "$PROGRESS_DIR" ]]; then
        rm -rf "$PROGRESS_DIR"
    fi
}

show_log_error() {
    local log_file=$1
    local lines=${2:-10}

    echo -ne "${INDENT}${RED}✗${NC} Last ${lines} lines of ${log_file}:\n"
    tail -n $lines "$log_file"
    echo -e "${INDENT}${BLUE}ℹ${NC} Full log available at: ${log_file}"
}

# Log functions with consistent indentation
log_info() {
    echo -e "${INDENT}${BLUE}ℹ${NC} $1"
}

log_success() {
    echo -e "${INDENT}${GREEN}✓${NC} $1"
}

log_error() {
    echo -e "${INDENT}${RED}✗${NC} $1"
}

# =============================================================================
# Animations / Progress UI
# =============================================================================

# Draw spinner frame
# Arguments:
#   $1 - Frame index
#   $2 - Message
draw_spinner() {
    local frame_idx=$1
    local message=$2
    local spinner="${SPINNER_FRAMES[$((frame_idx % ${#SPINNER_FRAMES[@]}))]}"
    echo -ne "${spinner} ${message}"
}

# Draw progress bar
# Arguments:
#   $1 - Progress percentage (0-100)
draw_progress_bar() {
    local progress=$1
    local filled=$((progress * PROGRESS_BAR_WIDTH / 100))
    local empty=$((PROGRESS_BAR_WIDTH - filled))
    
    local bar="["
    for ((i=0; i<filled; i++)); do bar+="="; done
    if ((progress < 100)); then bar+=">"; else bar+="="; fi
    for ((i=filled+1; i<PROGRESS_BAR_WIDTH; i++)); do bar+="."; done
    bar+="]"
    
    echo -ne "${bar} ${progress}% "
}

# Start spinner animation in background
# Arguments:
#   $1 - Message
#   $2 - Progress file path
# Returns: PID of background process
start_spinner() {
    local message="$1"
    local progress_file="$2"
    local frame=0
    local last_progress=-1
    
    # Save cursor position
    echo -ne "\033[s"
    
    while true; do
        # Read progress from file if exists
        local progress=0
        if [[ -f "$progress_file" ]]; then
            progress=$(cat "$progress_file" 2>/dev/null || echo 0)
            # Clamp to 0-100
            ((progress < 0)) && progress=0
            ((progress > 100)) && progress=100
        fi
        
        # Restore cursor and clear line
        echo -ne "\033[u\033[K"
        
        # Draw spinner and message
        draw_spinner $frame "$message"
        
        # Draw padding dots to align progress bar
        local msg_len=${#message}
        local dots_needed=$(( (40 - msg_len) / 3 ))
        ((dots_needed < 1)) && dots_needed=1
        for ((i=0; i<dots_needed; i++)); do echo -ne "..."; done
        echo -ne " "
        
        # Draw progress bar only if progress changed
        if ((progress > 0)); then
            draw_progress_bar $progress
        fi
        
        ((frame++))
        sleep "$PROGRESS_DELAY"
    done
}

# Stop spinner and show result
# Arguments:
#   $1 - PID of spinner process
#   $2 - Message
#   $3 - Success (true/false)
stop_spinner() {
    local pid=$1
    local message="$2"
    local success=$3
    
    # Kill spinner process
    if kill -0 "$pid" 2>/dev/null; then
        kill "$pid" 2>/dev/null
        wait "$pid" 2>/dev/null
    fi
    
    # Restore cursor and clear line
    echo -ne "\033[u\033[K"
    
    # Show result
    if [[ "$success" == "true" ]]; then
        echo -e "${GREEN}✓${NC} ${message}"
    else
        echo -e "${RED}✗${NC} ${message}"
    fi
}

# Wrapper for running commands with progress animation
# Arguments:
#   $1 - Message to display
#   $2 - Command to execute
#   $3 - Progress file path (optional)
# Returns: Exit code of the command
progress_wrapper() {
    local message="$1"
    local command="$2"
    local progress_file="${3:-}"
    
    # Start spinner in background
    start_spinner "$message" "$progress_file" &
    local spinner_pid=$!
    
    # Execute command
    eval "$command"
    local result=$?
    
    # Stop spinner and show result
    if ((result == 0)); then
        stop_spinner $spinner_pid "$message" "true"
    else
        stop_spinner $spinner_pid "$message" "false"
    fi
    
    return $result
}

# =============================================================================
# Publish
# =============================================================================

# Build and publish .NET application
# Uses global variables: project_dir, WORK_DIR, LOG_DIR
# Sets: current_operation, absolute_project_dir
publish() {
    local log_file="${LOG_DIR}/publish.log"

    [ -z "$project_dir" ] && { log_error "No project directory given"; return 1; }

    current_operation="publish"

    absolute_project_dir="${WORK_DIR}/${project_dir}"

    (
        cd "$absolute_project_dir" || { log_error "Invalid project directory: ${absolute_project_dir}"; exit 1; }

        progress_wrapper "Building and publishing project ${project_dir}" \
            "dotnet publish -c Release -r linux-x64 -o bin/publish --self-contained >> '${log_file}' 2>&1"

        if [ $? -ne 0 ]; then
            log_error "Building and publishing project ${project_dir} failed"
            show_log_error "$log_file" 15
            exit 1
        fi
    ) || exit 1

    current_operation="none"

    log_success "Building and publishing project ${project_dir}"
}

# =============================================================================
# Archivate
# =============================================================================

# Archive application for deployment
# Uses global variables: project_dir, WORK_DIR, LOG_DIR, environment, rollup_region
# Sets: current_operation, absolute_project_dir
archivate() {
    local log_file="${LOG_DIR}/archivate.log"

    [ -z "$project_dir" ] && { log_error "No project directory given"; return 1; }

    current_operation="archivate"

    absolute_project_dir="${WORK_DIR}/${project_dir}"

    (
        cd "${absolute_project_dir}/bin/publish" || { log_error "Publish directory not found"; exit 1; }

        if [ -n "$environment" ]; then
            local keep_files=("./appsettings.json" "./appsettings.${environment}.json")

            if [ -n "$rollup_region" ]; then
                keep_files+=("./appsettings.${environment}.${rollup_region}.json")
            fi

            local delete_list=$(find . -maxdepth 1 -name "appsettings.*.json" ! -name "appsettings.json")

            for file in $delete_list; do
                local should_keep=false
                for keep in "${keep_files[@]}"; do
                    if [[ "$file" == "$keep" ]]; then
                        should_keep=true
                        break
                    fi
                done

                if [ "$should_keep" = false ]; then
                    rm -f "$file"
                fi
            done

            log_success "Environment config cleanup completed"
            log_info "Saved config files:"
            for keep_file in "${keep_files[@]}"; do
                if [ -f "$keep_file" ]; then
                    echo -e "   ${GREEN}✓${NC} $keep_file"
                else
                    echo -e "   ${RED}✗${NC} $keep_file (not found)"
                fi
            done
        fi

        progress_wrapper "Archiving application: ${project_dir}" \
            "rm -f ../app.zip && zip -qr ../app.zip . >> '${log_file}' 2>&1"

        if [ $? -ne 0 ]; then
            log_error "Archiving application: ${project_dir} failed"
            show_log_error "$log_file" 15
            exit 1
        fi
    ) || exit 1

    current_operation="none"

    log_success "Archiving application: ${project_dir}"
}

# =============================================================================
# Upload
# =============================================================================

# Upload archive to server
# Uses global variables: project_dir, WORK_DIR, LOG_DIR, host, port, user, password
# Sets: current_operation, absolute_project_dir
upload() {
    local log_file="${LOG_DIR}/upload.log"
    absolute_project_dir="${WORK_DIR}/${project_dir}"
    local archive="${absolute_project_dir}/bin/app.zip"

    [ ! -f "$archive" ] && { log_error "Archive not found: ${archive}"; return 1; }

    current_operation="upload"

    (
        cd "${absolute_project_dir}/bin/publish" || { log_error "Publish directory not found"; exit 1; }

        progress_wrapper "Uploading archive to ${host}" \
            "sshpass -p '${password}' scp -o StrictHostKeyChecking=no -o LogLevel=ERROR -P '${port}' '${archive}' '${user}@${host}:/home/${user}' >> '${log_file}' 2>&1"

        if [ $? -ne 0 ]; then
            log_error "Uploading archive to ${host} failed"
            show_log_error "$log_file" 15
            exit 1
        fi
    ) || exit 1

    current_operation="none"

    log_success "Uploading archive to ${host}"
}

# =============================================================================
# Backup
# =============================================================================

# Backup application directory on server
# Uses global variables: app_path, host, port, user, password, LOG_DIR
# Sets: backup_path
backup() {
    local log_file="${LOG_DIR}/backup.log"

    if ! sshpass -p "$password" ssh -T \
        -o StrictHostKeyChecking=no \
        -o LogLevel=ERROR \
        -p "$port" \
        "${user}@${host}" \
        "[ -d '$app_path' ]"; then

        log_success "Source directory does not exist, skipping backup"
        backup_path=""
        return 0
    fi

    local backup_dir="${app_path}_backup_$(date +%Y%m%d%H%M%S)"
    local command="cp -r ${app_path} ${backup_dir}"

    progress_wrapper "Creating backup" \
        "sshpass -p '${password}' ssh -T \
        -o StrictHostKeyChecking=no \
        -o LogLevel=ERROR \
        -p '${port}' \
        '${user}@${host}' \
        \"sudo -S -i -- bash -c '${command}'\" >> '${log_file}' 2>&1" <<< '${password}'"

    if [ $? -ne 0 ]; then
        log_error "Creating backup failed"
        show_log_error "$log_file" 15
        exit 1
    fi

    backup_path=$backup_dir

    log_success "Creating backup"
}

# Clear backup directory on server
# Arguments:
#   $1 - Backup directory path
# Uses global variables: host, port, user, password, LOG_DIR
clear_backup() {
    local backup_dir="${1:-}"

    if [ -z "$backup_dir" ]; then
        log_success "No backup to clear"
        return 0
    fi

    if ! sshpass -p "$password" ssh -T \
        -o StrictHostKeyChecking=no \
        -o LogLevel=ERROR \
        -p "$port" \
        "${user}@${host}" \
        "[ -d '$backup_dir' ]"; then
        log_success "Backup directory does not exist, nothing to clear"
        return 0
    fi

    local log_file="${LOG_DIR}/backup.log"
    local command="rm -r ${backup_dir}"

    progress_wrapper "Clearing backup" \
        "sshpass -p '${password}' ssh -T \
        -o StrictHostKeyChecking=no \
        -o LogLevel=ERROR \
        -p '${port}' \
        '${user}@${host}' \
        \"sudo -S -i -- bash -c '${command}'\" >> '${log_file}' 2>&1" <<< '${password}'"

    if [ $? -ne 0 ]; then
        log_error "Clearing backup failed"
        show_log_error "$log_file" 15
        exit 1
    fi

    log_success "Clearing backup"
}

# Restore application from backup on server
# Arguments:
#   $1 - Backup path on server
# Uses global variables: app_path, service_name, host, port, user, password, LOG_DIR
restore() {
    local backup_path_arg="${1:-}"

    if [ -z "$backup_path_arg" ]; then
        log_error "No backup path provided for restore"
        return 1
    fi

    # Check if backup exists on server
    if ! sshpass -p "$password" ssh -T \
        -o StrictHostKeyChecking=no \
        -o LogLevel=ERROR \
        -p "$port" \
        "${user}@${host}" \
        "[ -d '$backup_path_arg' ]"; then
        log_error "Backup path does not exist: ${backup_path_arg}"
        return 1
    fi

    local log_file="${LOG_DIR}/restore.log"
    local command="rm -rf ${app_path} && mv ${backup_path_arg} ${app_path} && systemctl restart ${service_name}"

    progress_wrapper "Restoring from backup" \
        "sshpass -p '${password}' ssh -T \
        -o StrictHostKeyChecking=no \
        -o LogLevel=ERROR \
        -p '${port}' \
        '${user}@${host}' \
        \"sudo -S -i -- bash -c '${command}'\" >> '${log_file}' 2>&1" <<< '${password}'"

    if [ $? -ne 0 ]; then
        log_error "Restoring from backup failed"
        show_log_error "$log_file" 15
        exit 1
    fi

    log_success "Restoring from backup"
}

# =============================================================================
# Deploy
# =============================================================================

# Verify service status on server
# Uses global variables: service_name, host, port, user, password
# Returns: 0 if service is active, 1 otherwise
verify_service() {
    local attempts=3
    local delay=5

    for ((i=1; i<=attempts; i++)); do
        local status=$(sshpass -p "$password" ssh -T \
            -o StrictHostKeyChecking=no \
            -o LogLevel=ERROR \
            -p "$port" \
            "${user}@${host}" \
            "systemctl is-active ${service_name}")

        if [[ "$status" == "active" ]]; then
            return 0
        else
            sleep "$delay"
        fi
    done

    return 1
}

# Deploy application to server
# Uses global variables: service_name, app_path, host, port, user, password, LOG_DIR
# Sets: current_operation, backup_path, service_name
deploy() {
    local log_file="${LOG_DIR}/deploy.log"

    current_operation="deploy"
    service_name=$service_name

    if ! backup; then
        return 1
    fi

    trap 'log_error "Deployment failed. Initiating rollback ..."; restore "$backup_path"' ERR

    local command="systemctl stop ${service_name} || true \
        && mkdir -p ${app_path} \
        && cd ${app_path} \
        && find . -mindepth 1 -delete \
        && unzip -q /home/${user}/app.zip -d ${app_path} \
        && chown -R www-data:www-data ${app_path} \
        && systemctl start ${service_name}"

    progress_wrapper "Deploying ${service_name} to ${host}" \
        "sshpass -p '${password}' ssh -T \
        -o StrictHostKeyChecking=no \
        -o LogLevel=ERROR \
        -p '${port}' \
        '${user}@${host}' \
        \"sudo -S -i -- bash -c '${command}'\" >> '${log_file}' 2>&1" <<< '${password}'"

    if [ $? -ne 0 ]; then
        log_error "Deploying ${service_name} to ${host} failed"
        show_log_error "$log_file" 15
        exit 1
    fi

    log_success "Deploying ${service_name} to ${host}"

    if ! progress_wrapper "Verifying ${service_name} status" \
            "verify_service"
    then
        log_error "Verifying ${service_name} status failed"
        show_log_error "$log_file" 15
        exit 1
    else
        log_success "Verifying ${service_name} status"
    fi

    if ! clear_backup "$backup_path"; then
        return 1
    fi

    trap - ERR

    service_name=""
    backup_path=""
    current_operation="none"
}

# =============================================================================
# Main
# =============================================================================

# Main entry point
# Arguments: Command line arguments parsed by parse_arguments()
main() {
    init_signals
    check_dependencies
    parse_arguments "$@"
    init_logging

    # Validate environment before requesting password
    if ! validate_environment; then
        exit 1
    fi

    # Request password first (before any operations)
    read -s -p 'Password: ' password

    if [ -z "$password" ]; then
        log_error "Password cannot be empty"
        exit 1
    fi

    echo

    # Validate SSH credentials before creating worktree
    if ! progress_wrapper "Validating credentials" \
        "sshpass -p '${password}' ssh -T \
        -o StrictHostKeyChecking=no \
        -o LogLevel=ERROR \
        -p '${port}' \
        '${user}@${host}' \
        \"echo 'Connection successful'\" >> '/dev/null' 2>&1"
    then
        log_error "Invalid credentials or unable to connect to server"
        exit 1
    fi

    echo

    # Setup git worktree after credentials validation
    if ! setup_worktree; then
        log_error "Setup worktree failed"
        exit 1
    fi

    # Change to worktree directory if available
    if [ "$use_worktree" = true ] && [ -n "$worktree_path" ]; then
        cd "$worktree_path"
        log_info "Working from worktree: ${worktree_path}"
    fi

    echo
    log_info "Deployment parameters:"
    echo "   Host:    ${host}"
    echo "   Port:    ${port}"
    echo "   User:    ${user}"
    echo "   App:     ${service_name} | ${app_path} | ${project_dir}"

    if [ -n "$environment" ]; then
        echo "   Environment: ${environment}"
    fi

    if [ -n "$rollup_region" ]; then
        echo "   Rollup Region: ${rollup_region}"
    fi
    echo

    publish
    archivate
    upload
    deploy

    # Cleanup worktree after successful deployment
    if [ "$use_worktree" = true ]; then
        cleanup_worktree
    fi

    # Cleanup progress directory
    cleanup_progress
}


main "$@"
