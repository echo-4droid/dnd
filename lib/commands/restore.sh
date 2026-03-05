#!/usr/bin/env bash
# Restore command implementation

source "$SCRIPT_DIR/lib/log.sh"
source "$SCRIPT_DIR/lib/pipelines/net.sh"

show_restore_help() {
    cat <<EOF
Использование: dnd restore [OPTIONS]

Options:
  -U USER            SSH user (required)
  -H HOST            SSH host (required)
  -p PORT            SSH port (default: 22)
  -s NAME            Service name (optional, will prompt if not specified)
  --last             Automatically select last backup
  -h, --help         Show this help

Examples:
  dnd restore -U admin -H example.com
  dnd restore -U admin -H example.com -s myapp --last
  dnd restore -U admin -H example.com -p 2222 -s api
EOF
}

run_restore() {
    if [[ "${1:-}" == "-h" || "${1:-}" == "--help" ]]; then
        show_restore_help
        exit 0
    fi
    
    local use_last=false
    
    while getopts "U:H:p:s:h-:" opt; do
        case "$opt" in
            U) SSH_USER="$OPTARG" ;;
            H) SSH_HOST="$OPTARG" ;;
            p) SSH_PORT="$OPTARG" ;;
            s) SERVICE_NAME="$OPTARG" ;;
            h) show_restore_help; exit 0 ;;
            -)
                case "$OPTARG" in
                    last) use_last=true ;;
                    help) show_restore_help; exit 0 ;;
                    *) echo "Error: unknown option --$OPTARG" >&2; exit 1 ;;
                esac
                ;;
            ?) show_restore_help >&2; exit 1 ;;
        esac
    done
    
    SSH_PORT="${SSH_PORT:-22}"
    
    if [[ -z "$SSH_USER" || -z "$SSH_HOST" ]]; then
        echo "Error: -U and -H are required" >&2
        show_restore_help >&2
        exit 1
    fi
    
    read -sp "Password for sudo on remote server: " SUDO_PASSWORD
    echo
    
    log_init
    trap 'log_close 1' ERR
    
    local selected_service
    if [[ -n "$SERVICE_NAME" ]]; then
        selected_service="$SERVICE_NAME"
    else
        selected_service=$(select_service)
        [[ -z "$selected_service" ]] && exit 1
    fi
    
    local selected_backup
    if $use_last; then
        selected_backup=$(get_last_backup "$selected_service")
    else
        selected_backup=$(select_backup "$selected_service")
    fi
    [[ -z "$selected_backup" ]] && exit 1
    
    do_restore "$selected_service" "$selected_backup"
    
    trap - ERR
    log_close 0
}

select_service() {
    local services
    services=$(run_ssh_output "ls -1 ~/.dnd/backups/")
    
    if [[ -z "$services" ]]; then
        echo "No backup services found in ~/.dnd/backups/" >&2
        return 1
    fi
    
    echo "" >&2
    echo "Available services:" >&2
    
    local i=1
    while IFS= read -r svc; do
        printf "  %d) %s\n" "$i" "$svc" >&2
        ((i++))
    done <<< "$services"
    echo "" >&2
    
    read -p "Select service (1-N): " choice
    
    if [[ ! "$choice" =~ ^[0-9]+$ ]]; then
        echo "Invalid selection" >&2
        return 1
    fi
    
    local selected
    selected=$(echo "$services" | sed -n "${choice}p")
    
    if [[ -z "$selected" ]]; then
        echo "Invalid selection" >&2
        return 1
    fi
    
    echo "$selected"
}

select_backup() {
    local service="$1"
    local backups
    backups=$(run_ssh_output "ls -1r ~/.dnd/backups/'$service'/ 2>/dev/null")
    
    if [[ -z "$backups" ]]; then
        echo "No backups found for service '$service'" >&2
        return 1
    fi
    
    echo "" >&2
    echo "Available backups for '$service':" >&2
    
    local i=1
    while IFS= read -r bkp; do
        printf "  %d) %s\n" "$i" "$bkp" >&2
        ((i++))
    done <<< "$backups"
    echo "" >&2
    
    read -p "Select backup (1-N): " choice
    
    if [[ ! "$choice" =~ ^[0-9]+$ ]]; then
        echo "Invalid selection" >&2
        return 1
    fi
    
    local selected
    selected=$(echo "$backups" | sed -n "${choice}p")
    
    if [[ -z "$selected" ]]; then
        echo "Invalid selection" >&2
        return 1
    fi
    
    echo "$selected"
}

get_last_backup() {
    local service="$1"
    local backup
    backup=$(run_ssh_output "ls -1t ~/.dnd/backups/'$service'/ 2>/dev/null | head -1")
    
    if [[ -z "$backup" ]]; then
        echo "No backups found for service '$service'" >&2
        return 1
    fi
    
    echo "$backup"
}

do_restore() {
    local service="$1"
    local backup="$2"
    local backup_relpath=".dnd/backups/$service/$backup"
    
    echo ""
    echo "Restoring from: $backup"
    
    local deploy_path
    deploy_path=$(run_ssh_output "cat ~/'$backup_relpath/.backup' 2>/dev/null")
    
    if [[ -z "$deploy_path" ]]; then
        echo "Error: .backup file not found or empty" >&2
        return 1
    fi
    
    echo "Deploy path: $deploy_path"
    
    local systemd_service="${SERVICE_NAME:-$service}"
    
    log_write "[RESTORE] Starting restore: $service/$backup -> $deploy_path"
    
    echo "Stopping service..."
    run_sudo "systemctl stop '$systemd_service' || true"
    
    echo "Removing current version..."
    run_sudo "rm -rf '$deploy_path'"
    run_sudo "mkdir -p '$deploy_path'"
    
    echo "Extracting backup..."
    run_sudo "tar -xzf ~/'$backup_relpath/backup.tar.gz' -C '$deploy_path'"
    
    echo "Starting service..."
    run_sudo "systemctl start '$systemd_service'"
    
    echo ""
    echo "Restore completed successfully!"
    log_write "[RESTORE] Completed successfully"
}
