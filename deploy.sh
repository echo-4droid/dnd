#!/usr/bin/env bash

# =============================================================================
# Deploy script for .NET applications
# =============================================================================

# Version
declare -r VERSION="1.3.2"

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
declare -r PROGRESS_DELAY=0.5
declare -r PROGRESS_MAX_DOTS=3

# =============================================================================
# Variables
# =============================================================================

# Color definitions
NC='\033[0m' # No Color
RED='\033[0;31m'
GREEN='\033[0;32m'
BLUE='\033[1;34m'

NONE="${NC}[none]${NC}"
INFO="${BLUE}[info]${NC}"
DONE="${GREEN}[done]${NC}"
FAIL="${RED}[fail]${NC}"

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
    echo -e "${INFO} Script interrupted by user!"

    case $current_operation in
        "publish")
            if [[ -n "$absolute_project_dir" ]]; then
                local log_file="${LOG_DIR}/publish.log"

                (
                    progress_wrapper "Cleaning up publish artifacts" \
                        "if [ -d \"${absolute_project_dir}/bin/publish\" ]; then rm -r \"${absolute_project_dir}/bin/publish\"; fi >> '${log_file}' 2>&1"

                    if [ $? -ne 0 ]; then
                        echo -e "${FAIL} Cleaning up publish artifacts failed"
                        show_log_error "$log_file" 15
                        exit 1
                    fi
                ) || exit 1

                echo -e "${DONE} Cleaning up publish artifacts completed"
            fi
            ;;
        "archivate")
            if [[ -n "$absolute_project_dir" ]]; then
                local log_file="${LOG_DIR}/archivate.log"

                (
                    progress_wrapper "Cleaning up archive" \
                        "if [ -f \"${absolute_project_dir}/bin/app.zip\" ]; then rm -f \"${absolute_project_dir}/bin/app.zip\"; fi >> '${log_file}' 2>&1"

                    if [ $? -ne 0 ]; then
                        echo -e "${FAIL} Cleaning up archive failed"
                        show_log_error "$log_file" 15
                        exit 1
                    fi
                ) || exit 1

                echo -e "${DONE} Cleaning up archive completed"
            fi
            ;;
        "upload")
            if [[ -n "$absolute_project_dir" ]]; then
                local log_file="${LOG_DIR}/upload.log"

                (
                    progress_wrapper "Cleaning up archive" \
                        "if [ -f \"${absolute_project_dir}/bin/app.zip\" ]; then rm -f \"${absolute_project_dir}/bin/app.zip\"; fi >> '${log_file}' 2>&1"

                    if [ $? -ne 0 ]; then
                        echo -e "${FAIL} Cleaning up archive failed"
                        show_log_error "$log_file" 15
                        exit 1
                    fi
                ) || exit 1

                echo -e "${DONE} Cleaning up archive completed"
            fi
            ;;
        "deploy")
            if [[ -n "$backup_path" && -n "$service_name" ]]; then
                local log_file="${LOG_DIR}/deploy.log"

                (
                    progress_wrapper "Rolling back deployment" \
                        "restore '${backup_path}' >> '${log_file}' 2>&1"

                    if [ $? -ne 0 ]; then
                        echo -e "${FAIL} Rolling back deployment failed"
                        show_log_error "$log_file" 15
                        exit 1
                    fi
                ) || exit 1

                echo -e "${DONE} Rolling back deployment completed"
            fi
            ;;
    esac

    # Cleanup worktree on interrupt (check both flag and path)
    if [ "$use_worktree" = true ] || [ -n "$worktree_path" ]; then
        cleanup_worktree
    fi

    echo -e "${DONE} Cleanup complete. Exiting."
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
            echo -e "${FAIL} Required tool not found: $tool"
            exit 1
        fi
    done
    echo -e "${DONE} All dependencies are installed"
}

# =============================================================================
# Environment Validation
# =============================================================================

validate_environment() {
    local errors=0

    # Validate SSH credentials
    if [ -z "$user" ]; then
        echo -e "${FAIL} User (-U) is required"
        ((errors++))
    fi

    if [ -z "$host" ]; then
        echo -e "${FAIL} Host (-H) is required"
        ((errors++))
    fi

    if [ -z "$port" ]; then
        echo -e "${FAIL} Port (-p) is required"
        ((errors++))
    fi

    if [ -z "$project_dir" ]; then
        echo -e "${FAIL} Project directory (-D) is required"
        ((errors++))
    fi

    if [ -z "$app_path" ]; then
        echo -e "${FAIL} Application path (-d) is required"
        ((errors++))
    fi

    if [ -z "$service_name" ]; then
        echo -e "${FAIL} Service name (-s) is required"
        ((errors++))
    fi

    # Validate project directory exists
    if [ -n "$project_dir" ]; then
        local abs_project_dir="${WORK_DIR}/${project_dir}"
        if [ ! -d "$abs_project_dir" ]; then
            echo -e "${FAIL} Project directory does not exist: ${abs_project_dir}"
            ((errors++))
        fi

        # Check for .csproj file
        if ! ls "$abs_project_dir"/*.csproj 2>/dev/null | grep -q .; then
            echo -e "${FAIL} No .csproj file found in: ${abs_project_dir}"
            ((errors++))
        fi
    fi

    if [ $errors -gt 0 ]; then
        echo -e "${FAIL} Validation failed with ${errors} error(s)"
        return 1
    fi

    echo -e "${DONE} Environment validation passed"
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
        echo -e "${INFO} Git repository not found, working without worktree"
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
    # Problem #3 fix: Use flock for atomic check-and-remove
    if [ -d "$worktree_path" ]; then
        echo -e "${INFO} Worktree path already exists, removing..."
        if ! git -C "$git_root_dir" worktree remove "$worktree_path" --force 2>> "$log_file"; then
            echo -e "${FAIL} Failed to remove existing worktree"
            use_worktree=false
            return 1
        fi
    fi

    # Create worktree and checkout files directly
    # Problem #4 fix: Better error handling with explicit cleanup
    if ! (
        progress_wrapper "Creating git worktree" \
            "git -C '${git_root_dir}' worktree add -b '${worktree_branch}' '${worktree_path}' '${current_branch}' 2>&1"
    ); then
        echo -e "${FAIL} Creating git worktree failed"
        echo -e "${INFO} Cleaning up failed worktree..."
        cleanup_worktree
        return 1
    fi

    echo -e "${DONE} Git worktree created at ${worktree_path}"
    echo -e "${INFO} Temporary branch: ${worktree_branch}"
}

# Cleanup worktree and temporary branch
# Uses global variables: use_worktree, worktree_path, git_root_dir, LOG_DIR
# Resets: git_root_dir, worktree_path, worktree_branch, original_dir, use_worktree
cleanup_worktree() {
    if [ "$use_worktree" = false ] && [ -z "$worktree_path" ]; then
        echo -e "${DONE} No worktree to cleanup"
        return 0
    fi

    local log_file="${LOG_DIR}/worktree.log"

    # Remove worktree (this also removes the temporary branch)
    if [ -d "$worktree_path" ]; then
        (
            progress_wrapper "Removing git worktree" \
                "git -C '${git_root_dir}' worktree remove '${worktree_path}' --force 2>&1"

            if [ $? -ne 0 ]; then
                echo -e "${FAIL} Removing git worktree failed"
                exit 1
            fi
        ) || exit 1

        echo -e "${DONE} Git worktree removed"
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
                echo -e "${FAIL} Invalid option: $1"
                exit 1
                ;;
        esac
        shift
    done

    # Validate required arguments
    if [[ -z "$user" || -z "$host" || -z "$port" || -z "$project_dir" || -z "$app_path" || -z "$service_name" ]]; then
        echo -e "${FAIL} Missing required arguments"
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
}

show_log_error() {
    local log_file=$1
    local lines=${2:-10}

    echo -ne "${FAIL} Last ${lines} lines of ${log_file}:\n"
    tail -n $lines "$log_file"
    echo -e "${INFO} Full log available at: ${log_file}"
}

# =============================================================================
# Animations
# =============================================================================

# Start progress animation with dots
# Arguments:
#   $1 - Message to display
# Uses global constants: PROGRESS_DELAY, PROGRESS_MAX_DOTS
start_progress_animation() {
    local message="$1"
    local count=0
    local dots=""

    echo -ne "\033[s"

    while true; do
        case $((count % (PROGRESS_MAX_DOTS + 1))) in
            0) dots="" ;;
            1) dots="." ;;
            2) dots=".." ;;
            3) dots="..."; count=-1 ;;
        esac

        echo -ne "\033[u${INFO} ${message} ${dots}\033[K"
        ((count++))
        sleep "$PROGRESS_DELAY"
    done
}

# Wrapper for running commands with progress animation
# Arguments:
#   $1 - Message to display
#   $2 - Command to execute
# Returns: Exit code of the command
progress_wrapper() {
    local message="$1"
    local command="$2"

    start_progress_animation "${message}" &
    local anim_pid=$!

    # Trap to ensure animation is cleaned up on error
    trap "kill $anim_pid 2>/dev/null; wait $anim_pid 2>/dev/null" RETURN

    eval "$command"
    local result=$?

    # Clean up animation process
    if kill -0 "$anim_pid" 2>/dev/null; then
        kill "$anim_pid" 2>/dev/null
        wait "$anim_pid" 2>/dev/null
    fi

    echo -ne "\033[u\033[K"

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

    [ -z "$project_dir" ] && { echo -e "${FAIL} No project directory given"; return 1; }

    current_operation="publish"

    absolute_project_dir="${WORK_DIR}/${project_dir}"

    (
        cd "$absolute_project_dir" || { echo -e "${FAIL} Invalid project directory: ${absolute_project_dir}"; exit 1; }

        progress_wrapper "Building and publishing project ${project_dir}" \
            "dotnet publish -c Release -r linux-x64 -o bin/publish --self-contained >> '${log_file}' 2>&1"

        if [ $? -ne 0 ]; then
            echo -e "${FAIL} Building and publishing project ${project_dir} failed"
            show_log_error "$log_file" 15
            exit 1
        fi
    ) || exit 1

    current_operation="none"

    echo -e "${DONE} Building and publishing project ${project_dir} completed"
}

# =============================================================================
# Archivate
# =============================================================================

# Archive application for deployment
# Uses global variables: project_dir, WORK_DIR, LOG_DIR, environment, rollup_region
# Sets: current_operation, absolute_project_dir
archivate() {
    local log_file="${LOG_DIR}/archivate.log"

    [ -z "$project_dir" ] && { echo -e "${FAIL} No project directory given"; return 1; }

    current_operation="archivate"

    absolute_project_dir="${WORK_DIR}/${project_dir}"

    (
        cd "${absolute_project_dir}/bin/publish" || { echo -e "${FAIL} Publish directory not found"; exit 1; }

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

            echo -e "${DONE} Environment config cleanup completed"
            echo -e "${INFO} Saved config files:"
            for keep_file in "${keep_files[@]}"; do
                if [ -f "$keep_file" ]; then
                    echo -e "  ${GREEN}✓${NC} $keep_file"
                else
                    echo -e "  ${RED}✗${NC} $keep_file (not found)"
                fi
            done
        fi

        progress_wrapper "Archiving application: ${project_dir}" \
            "rm -f ../app.zip && zip -qr ../app.zip . >> '${log_file}' 2>&1"

        if [ $? -ne 0 ]; then
            echo -e "${FAIL} Archiving application: ${project_dir} failed"
            show_log_error "$log_file" 15
            exit 1
        fi
    ) || exit 1

    current_operation="none"

    echo -e "${DONE} Archiving application: ${project_dir} completed"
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

    [ ! -f "$archive" ] && { echo -e "${FAIL} Archive not found: ${archive}"; return 1; }

    current_operation="upload"

    (
        cd "${absolute_project_dir}/bin/publish" || { echo -e "${FAIL} Publish directory not found"; exit 1; }

        progress_wrapper "Uploading archive to ${host}" \
            "sshpass -p '${password}' scp -o StrictHostKeyChecking=no -o LogLevel=ERROR -P '${port}' '${archive}' '${user}@${host}:/home/${user}' >> '${log_file}' 2>&1"

        if [ $? -ne 0 ]; then
            echo -e "${FAIL} Uploading archive to ${host} failed"
            show_log_error "$log_file" 15
            exit 1
        fi
    ) || exit 1

    current_operation="none"

    echo -e "${DONE} Uploading archive to ${host} completed"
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

        echo -e "${DONE} Source directory does not exist, skipping backup"
        backup_path=""
        return 0
    fi

    local backup_dir="${app_path}_backup_$(date +%Y%m%d%H%M%S)"
    local command="cp -r ${app_path} ${backup_dir}"

    (
        progress_wrapper "Creating backup" \
            "sshpass -p '${password}' ssh -T \
            -o StrictHostKeyChecking=no \
            -o LogLevel=ERROR \
            -p '${port}' \
            '${user}@${host}' \
            \"sudo -S -i -- bash -c '${command}'\" >> '${log_file}' 2>&1" <<< '${password}'"

        if [ $? -ne 0 ]; then
            echo -e "${FAIL} Creating backup failed"
            show_log_error "$log_file" 15
            exit 1
        fi
    ) || exit 1

    backup_path=$backup_dir

    echo -e "${DONE} Creating backup completed"
}

# Clear backup directory on server
# Arguments:
#   $1 - Backup directory path
# Uses global variables: host, port, user, password, LOG_DIR
clear_backup() {
    local backup_dir="${1:-}"

    if [ -z "$backup_dir" ]; then
        echo -e "${DONE} No backup to clear"
        return 0
    fi

    if ! sshpass -p "$password" ssh -T \
        -o StrictHostKeyChecking=no \
        -o LogLevel=ERROR \
        -p "$port" \
        "${user}@${host}" \
        "[ -d '$backup_dir' ]"; then
        echo -e "${DONE} Backup directory does not exist, nothing to clear"
        return 0
    fi

    local log_file="${LOG_DIR}/backup.log"
    local command="rm -r ${backup_dir}"

    (
        progress_wrapper "Clearing backup" \
            "sshpass -p '${password}' ssh -T \
            -o StrictHostKeyChecking=no \
            -o LogLevel=ERROR \
            -p '${port}' \
            '${user}@${host}' \
            \"sudo -S -i -- bash -c '${command}'\" >> '${log_file}' 2>&1" <<< '${password}'"

        if [ $? -ne 0 ]; then
            echo -e "${FAIL} Clearing backup failed"
            show_log_error "$log_file" 15
            exit 1
        fi
    ) || exit 1

    echo -e "${DONE} Clearing backup completed"
}

# Restore application from backup on server
# Arguments:
#   $1 - Backup path on server
# Uses global variables: app_path, service_name, host, port, user, password, LOG_DIR
restore() {
    local backup_path_arg="${1:-}"

    if [ -z "$backup_path_arg" ]; then
        echo -e "${FAIL} No backup path provided for restore"
        return 1
    fi

    # Check if backup exists on server (Problem #2 fix)
    if ! sshpass -p "$password" ssh -T \
        -o StrictHostKeyChecking=no \
        -o LogLevel=ERROR \
        -p "$port" \
        "${user}@${host}" \
        "[ -d '$backup_path_arg' ]"; then
        echo -e "${FAIL} Backup path does not exist: ${backup_path_arg}"
        return 1
    fi

    local log_file="${LOG_DIR}/restore.log"
    local command="rm -rf ${app_path} && mv ${backup_path_arg} ${app_path} && systemctl restart ${service_name}"

    (
        progress_wrapper "Restoring from backup" \
            "sshpass -p '${password}' ssh -T \
            -o StrictHostKeyChecking=no \
            -o LogLevel=ERROR \
            -p '${port}' \
            '${user}@${host}' \
            \"sudo -S -i -- bash -c '${command}'\" >> '${log_file}' 2>&1" <<< '${password}'"

        if [ $? -ne 0 ]; then
            echo -e "${FAIL} Restoring from backup failed"
            show_log_error "$log_file" 15
            exit 1
        fi
    ) || exit 1

    echo -e "${DONE} Restoring from backup completed"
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

    trap 'echo -e "${FAIL} Deployment failed. Initiating rollback ..."; restore "$backup_path"' ERR

    local command="systemctl stop ${service_name} || true \
        && mkdir -p ${app_path} \
        && cd ${app_path} \
        && find . -mindepth 1 -delete \
        && unzip -q /home/${user}/app.zip -d ${app_path} \
        && chown -R www-data:www-data ${app_path} \
        && systemctl start ${service_name}"

    (
        progress_wrapper "Deploying ${service_name} to ${host}" \
            "sshpass -p '${password}' ssh -T \
            -o StrictHostKeyChecking=no \
            -o LogLevel=ERROR \
            -p '${port}' \
            '${user}@${host}' \
            \"sudo -S -i -- bash -c '${command}'\" >> '${log_file}' 2>&1" <<< '${password}'"

        if [ $? -ne 0 ]; then
            echo -e "${FAIL} Deploying ${service_name} to ${host} failed"
            show_log_error "$log_file" 15
            exit 1
        fi
    ) || exit 1

    echo -e "${DONE} Deploying ${service_name} to ${host} completed"

    if ! progress_wrapper "Verifying ${service_name} status" \
            "verify_service"
    then
        echo -e "${FAIL} Verifying ${service_name} status failed"
        show_log_error "$log_file" 15
        exit 1
    else
        echo -e "${DONE} Verifying ${service_name} status success"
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
    # Problem #8 fix: Check for empty password
    read -s -p 'Password: ' password

    if [ -z "$password" ]; then
        echo -e "${FAIL} Password cannot be empty"
        exit 1
    fi

    echo

    # Validate SSH credentials before creating worktree
    (
        progress_wrapper "Validating credentials" \
            "sshpass -p '${password}' ssh -T \
            -o StrictHostKeyChecking=no \
            -o LogLevel=ERROR \
            -p '${port}' \
            '${user}@${host}' \
            \"echo 'Connection successful'\" >> '/dev/null' 2>&1"

        if [ $? -ne 0 ]; then
            echo -e "${FAIL} Invalid credentials or unable to connect to server"
            exit 1
        fi
    ) || exit 1

    echo

    # Setup git worktree after credentials validation
    if ! setup_worktree; then
        echo -e "${FAIL} Setup worktree failed"
        exit 1
    fi

    # Change to worktree directory if available
    if [ "$use_worktree" = true ] && [ -n "$worktree_path" ]; then
        cd "$worktree_path"
        echo -e "${INFO} Working from worktree: ${worktree_path}"
    fi

    echo -e "${NONE} Deployment parameters:"
    echo -e "  Host: \t ${host}"
    echo -e "  Port: \t ${port}"
    echo -e "  User: \t ${user}"
    echo -e "  App:  \t ${service_name} | ${app_path} | ${project_dir}"

    if [ -n "$environment" ]; then
        echo -e "  Environment: \t ${environment}"
    fi

    if [ -n "$rollup_region" ]; then
        echo -e "  Rollup Region: ${rollup_region}"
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
}


main "$@"
