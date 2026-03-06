#!/usr/bin/env bash
# Restore command implementation

source "$SCRIPT_DIR/lib/log.sh"
source "$SCRIPT_DIR/lib/ui.sh"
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
    
    RESTORE_SERVICE="$selected_service"
    RESTORE_BACKUP="$selected_backup"
    
    hide_cursor
    trap 'handle_restore_exit' EXIT
    trap 'INTERRUPTED=true' INT TERM
    
    run_stage_with_log "Восстановление" stage_restore || exit 1
    
    printf "\r\n"
    
    show_cursor
    trap - INT TERM EXIT
    log_close 0
}

handle_restore_exit() {
    local exit_code=$?
    show_cursor
    log_close $exit_code
}

run_stage_with_log() {
    local stage_name="$1"
    local stage_func="$2"
    
    log_write ""
    log_write "[STAGE] $stage_name"
    
    if run_stage "$stage_name" "$stage_func"; then
        log_write "[STAGE] $stage_name: SUCCESS"
        return 0
    else
        log_write "[STAGE] $stage_name: FAILED"
        return 1
    fi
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

stage_restore() {
    local backup_relpath=".dnd/backups/$RESTORE_SERVICE/$RESTORE_BACKUP"
    
    run_substage "Получение информации о бекапе"
    DEPLOY_PATH=$(run_ssh_output "cat ~/'$backup_relpath/.backup' 2>/dev/null")
    
    if [[ -z "$DEPLOY_PATH" ]]; then
        echo "SUBSTAGE:ERROR: файл .backup не найден или пуст"
        exit 1
    fi
    update_progress 10 100
    
    local systemd_service="${SERVICE_NAME:-$RESTORE_SERVICE}"
    
    log_write "[RESTORE] Starting restore: $RESTORE_SERVICE/$RESTORE_BACKUP -> $DEPLOY_PATH"
    
    run_substage "Остановка сервиса"
    run_sudo "systemctl stop '$systemd_service' || true"
    update_progress 25 100
    
    run_substage "Удаление текущей версии"
    run_sudo "rm -rf '$DEPLOY_PATH'"
    run_sudo "mkdir -p '$DEPLOY_PATH'"
    update_progress 40 100
    
    run_substage "Распаковка бекапа"
    run_sudo "tar -xzf ~/'$backup_relpath/backup.tar.gz' -C '$DEPLOY_PATH'"
    update_progress 75 100
    
    run_substage "Запуск сервиса"
    run_sudo "systemctl start '$systemd_service'"
    update_progress 90 100
    
    run_substage "Проверка статуса"
    local status
    status=$(run_sudo_output "systemctl is-active '$systemd_service'")
    if [ "$status" != "active" ]; then
        echo "SUBSTAGE:ERROR: сервис не активен (статус: $status)"
        exit 1
    fi
    update_progress 100 100
    
    log_write "[RESTORE] Completed successfully"
}
