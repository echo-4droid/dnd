#!/usr/bin/env bash

# =============================================================================
# Deploy script for .NET applications
# =============================================================================

# Enable strict error handling
set -euo pipefail

# Get script directory and set absolute paths
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
LOG_DIR="${SCRIPT_DIR}/logs"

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

# Initialize variables
declare user host port password project_dir app_path service_name environment='' rollup_region=''
declare -a required_tools=("dotnet" "zip" "sshpass" "ssh" "scp" "git")
declare -g CURRENT_OPERATION="none"
declare -g BACKUP_PATH=""
declare -g SERVICE_NAME=""
declare -g ABSOLUTE_PROJECT_DIR=""

# Git worktree variables
declare -g GIT_ROOT_DIR=""
declare -g WORKTREE_PATH=""
declare -g WORKTREE_BRANCH=""
declare -g ORIGINAL_DIR=""
declare -g USE_WORKTREE=false

# =============================================================================
# Interrupt Handlers
# =============================================================================

handle_interrupt() {
    echo -e "${INFO} Script interrupted by user!"

    case $CURRENT_OPERATION in
        "publish")
            if [[ -n "$ABSOLUTE_PROJECT_DIR" ]]; then
                local log_file="${LOG_DIR}/publish.log"

                (
                    progress_wrapper "Cleaning up publish artifacts" \
                        "if [ -d \"${ABSOLUTE_PROJECT_DIR}/bin/publish\" ]; then rm -r \"${ABSOLUTE_PROJECT_DIR}/bin/publish\"; fi >> '${log_file}' 2>&1"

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
            if [[ -n "$ABSOLUTE_PROJECT_DIR" ]]; then
                local log_file="${LOG_DIR}/archivate.log"

                (
                    progress_wrapper "Cleaning up archive" \
                        "if [ -f \"${ABSOLUTE_PROJECT_DIR}/bin/app.zip\" ]; then rm -f \"${ABSOLUTE_PROJECT_DIR}/bin/app.zip\"; fi >> '${log_file}' 2>&1"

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
            if [[ -n "$ABSOLUTE_PROJECT_DIR" ]]; then
                local log_file="${LOG_DIR}/upload.log"

                (
                    progress_wrapper "Cleaning up archive" \
                        "if [ -f \"${ABSOLUTE_PROJECT_DIR}/bin/app.zip\" ]; then rm -f \"${ABSOLUTE_PROJECT_DIR}/bin/app.zip\"; fi >> '${log_file}' 2>&1"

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
            if [[ -n "$BACKUP_PATH" && -n "$SERVICE_NAME" ]]; then
                local log_file="${LOG_DIR}/deploy.log"

                (
                    progress_wrapper "Rolling back deployment" \
                        "restore '${BACKUP_PATH}' >> '${log_file}' 2>&1"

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
    if [ "$USE_WORKTREE" = true ] || [ -n "$WORKTREE_PATH" ]; then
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
        local abs_project_dir="${SCRIPT_DIR}/${project_dir}"
        if [ ! -d "$abs_project_dir" ]; then
            echo -e "${FAIL} Project directory does not exist: ${abs_project_dir}"
            ((errors++))
        fi

        # Check for .csproj or .sln file
        if ! ls "${abs_project_dir}"/*.csproj "${abs_project_dir}"/*.sln 1> /dev/null 2>&1; then
            echo -e "${FAIL} No .csproj or .sln file found in: ${abs_project_dir}"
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

# Create temporary worktree
setup_worktree() {
    local log_file="${LOG_DIR}/worktree.log"

    # Try to find git root from current directory
    ORIGINAL_DIR="$(pwd)"
    GIT_ROOT_DIR="$(find_git_root "$ORIGINAL_DIR")" || {
        echo -e "${INFO} Git repository not found, working without worktree"
        USE_WORKTREE=false
        return 0
    }

    USE_WORKTREE=true

    # Create worktrees directory
    local worktrees_base="/tmp/deploy/worktrees"
    mkdir -p "$worktrees_base"

    # Generate unique worktree path and branch name
    local timestamp="$(date +%Y%m%d_%H%M%S)"
    local repo_name="$(basename "$GIT_ROOT_DIR")"
    WORKTREE_PATH="${worktrees_base}/${repo_name}_${timestamp}"
    WORKTREE_BRANCH="deploy_temp_${timestamp}"

    # Get current branch name
    local current_branch="$(git -C "$GIT_ROOT_DIR" rev-parse --abbrev-ref HEAD)"

    # Check if worktree path already exists (from previous failed run)
    if [ -d "$WORKTREE_PATH" ]; then
        echo -e "${INFO} Worktree path already exists, removing..."
        git -C "$GIT_ROOT_DIR" worktree remove "$WORKTREE_PATH" --force 2>> "$log_file" || {
            echo -e "${FAIL} Failed to remove existing worktree"
            USE_WORKTREE=false
            return 1
        }
    fi

    # Create worktree and checkout files directly (without --no-checkout)
    (
        progress_wrapper "Creating git worktree" \
            "git -C '${GIT_ROOT_DIR}' worktree add -b '${WORKTREE_BRANCH}' '${WORKTREE_PATH}' '${current_branch}' 2>&1"

        if [ $? -ne 0 ]; then
            echo -e "${FAIL} Creating git worktree failed"
            exit 1
        fi
    ) || {
        echo -e "${INFO} Cleaning up failed worktree..."
        cleanup_worktree
        return 1
    }

    echo -e "${DONE} Git worktree created at ${WORKTREE_PATH}"
    echo -e "${INFO} Temporary branch: ${WORKTREE_BRANCH}"
}

# Cleanup worktree and temporary branch
cleanup_worktree() {
    if [ "$USE_WORKTREE" = false ] || [ -z "$WORKTREE_PATH" ]; then
        echo -e "${DONE} No worktree to cleanup"
        return 0
    fi

    local log_file="${LOG_DIR}/worktree.log"

    # Remove worktree (this also removes the temporary branch)
    if [ -d "$WORKTREE_PATH" ]; then
        (
            progress_wrapper "Removing git worktree" \
                "git -C '${GIT_ROOT_DIR}' worktree remove '${WORKTREE_PATH}' --force 2>&1"

            if [ $? -ne 0 ]; then
                echo -e "${FAIL} Removing git worktree failed"
                exit 1
            fi
        ) || exit 1

        echo -e "${DONE} Git worktree removed"
    fi

    # Reset variables
    GIT_ROOT_DIR=""
    WORKTREE_PATH=""
    WORKTREE_BRANCH=""
    ORIGINAL_DIR=""
    USE_WORKTREE=false
}

# =============================================================================
# Argument Parsing
# =============================================================================

parse_arguments() {
    while [ -n "${1:-}" ]; do
        case "$1" in
            -h|--help)
                echo "Usage: $0 -U <user> -H <host> -p <port> -D <project_directory> -d <app_path> -s <service_name> [OPTIONS]"
                echo "Options:"
                echo "  -e <environment>     Specify environment to keep (e.g., testing, staging) and delete others"
                echo "  -r <rollup_region>   Specify rollup region (e.g., EU, CS)"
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

start_progress_animation() {
    local message="$1"
    local count=0
    local max_dots=3
    local delay=0.5

    echo -ne "\033[s"

    while true; do
        case $((count % (max_dots + 1))) in
            0) dots="" ;;
            1) dots="." ;;
            2) dots=".." ;;
            3) dots="..."; count=-1 ;;
        esac

        echo -ne "\033[u${INFO} ${message} ${dots}\033[K"
        ((count++))
        sleep $delay
    done
}

progress_wrapper() {
    local message="$1"
    local command="$2"

    start_progress_animation "${message}" &
    local anim_pid=$!

    eval "$command"
    local result=$?

    kill $anim_pid 2>/dev/null
    wait $anim_pid 2>/dev/null

    echo -ne "\033[u\033[K"

    return $result
}

# =============================================================================
# Publish
# =============================================================================

publish() {
    local log_file="${LOG_DIR}/publish.log"

    [ -z "$project_dir" ] && { echo -e "${FAIL} No project directory given"; return 1; }

    CURRENT_OPERATION="publish"

    ABSOLUTE_PROJECT_DIR="${SCRIPT_DIR}/${project_dir}"

    (
        cd "$ABSOLUTE_PROJECT_DIR" || { echo -e "${FAIL} Invalid project directory: ${ABSOLUTE_PROJECT_DIR}"; exit 1; }

        progress_wrapper "Building and publishing project ${project_dir}" \
            "dotnet publish -c Release -r linux-x64 -o bin/publish --self-contained >> '${log_file}' 2>&1"

        if [ $? -ne 0 ]; then
            echo -e "${FAIL} Building and publishing project ${project_dir} failed"
            show_log_error "$log_file" 15
            exit 1
        fi
    ) || exit 1

    CURRENT_OPERATION="none"

    echo -e "${DONE} Building and publishing project ${project_dir} completed"
}

# =============================================================================
# Archivate
# =============================================================================

archivate() {
    local log_file="${LOG_DIR}/archivate.log"

    [ -z "$project_dir" ] && { echo -e "${FAIL} No project directory given"; return 1; }

    CURRENT_OPERATION="archivate"

    ABSOLUTE_PROJECT_DIR="${SCRIPT_DIR}/${project_dir}"

    (
        cd "${ABSOLUTE_PROJECT_DIR}/bin/publish" || { echo -e "${FAIL} Publish directory not found"; exit 1; }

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

    CURRENT_OPERATION="none"

    echo -e "${DONE} Archiving application: ${project_dir} completed"
}

# =============================================================================
# Upload
# =============================================================================

upload() {
    local log_file="${LOG_DIR}/upload.log"
    ABSOLUTE_PROJECT_DIR="${SCRIPT_DIR}/${project_dir}"
    local archive="${ABSOLUTE_PROJECT_DIR}/bin/app.zip"

    [ ! -f "$archive" ] && { echo -e "${FAIL} Archive not found: ${archive}"; return 1; }

    CURRENT_OPERATION="upload"

    (
        cd "${ABSOLUTE_PROJECT_DIR}/bin/publish" || { echo -e "${FAIL} Publish directory not found"; exit 1; }

        progress_wrapper "Uploading archive to ${host}" \
            "sshpass -p '${password}' scp -o StrictHostKeyChecking=no -o LogLevel=ERROR -P '${port}' '${archive}' '${user}@${host}:/home/${user}' >> '${log_file}' 2>&1"

        if [ $? -ne 0 ]; then
            echo -e "${FAIL} Uploading archive to ${host} failed"
            show_log_error "$log_file" 15
            exit 1
        fi
    ) || exit 1

    CURRENT_OPERATION="none"

    echo -e "${DONE} Uploading archive to ${host} completed"
}

# =============================================================================
# Backup
# =============================================================================

backup() {
    local log_file="${LOG_DIR}/backup.log"

    if ! sshpass -p "$password" ssh -T \
        -o StrictHostKeyChecking=no \
        -o LogLevel=ERROR \
        -p "$port" \
        "${user}@${host}" \
        "[ -d '$app_path' ]"; then

        echo -e "${DONE} Source directory does not exist, skipping backup"
        BACKUP_PATH=""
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

    BACKUP_PATH=$backup_dir

    echo -e "${DONE} Creating backup completed"
}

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

restore() {
    local backup_path="${1:-}"

    if [ -z "$backup_path" ]; then
        echo -e "${FAIL} No backup path provided for restore"
        return 1
    fi

    local log_file="${LOG_DIR}/restore.log"
    local command="rm -rf ${app_path} && mv ${backup_path} ${app_path} && systemctl restart ${service_name}"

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

deploy() {
    local log_file="${LOG_DIR}/deploy.log"

    CURRENT_OPERATION="deploy"
    SERVICE_NAME=$service_name

    if ! backup; then
        return 1
    fi

    trap 'echo -e "${FAIL} Deployment failed. Initiating rollback ..."; restore "$BACKUP_PATH"' ERR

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

    if ! clear_backup "$BACKUP_PATH"; then
        return 1
    fi

    trap - ERR

    SERVICE_NAME=""
    BACKUP_PATH=""
    CURRENT_OPERATION="none"
}

# =============================================================================
# Main
# =============================================================================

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
    setup_worktree

    # Change to worktree directory if available
    if [ "$USE_WORKTREE" = true ] && [ -n "$WORKTREE_PATH" ]; then
        cd "$WORKTREE_PATH"
        echo -e "${INFO} Working from worktree: ${WORKTREE_PATH}"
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
    if [ "$USE_WORKTREE" = true ]; then
        cleanup_worktree
    fi
}

main "$@"
