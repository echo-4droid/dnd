#!/usr/bin/env bash
# Restore command implementation

source "$SCRIPT_DIR/lib/log.sh"
source "$SCRIPT_DIR/lib/ui.sh"
source "$SCRIPT_DIR/lib/pipelines/net.sh"

SELECTED_RESULT=""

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
    
    read -sp "Пароль: " SUDO_PASSWORD
    echo
    
    log_init
    
    local selected_service
    if [[ -n "$SERVICE_NAME" ]]; then
        selected_service="$SERVICE_NAME"
    else
        select_service
        [[ $? -ne 0 ]] && exit 1
        selected_service="$SELECTED_RESULT"
    fi
    
    local selected_backup
    if $use_last; then
        get_last_backup "$selected_service"
        [[ $? -ne 0 ]] && exit 1
        selected_backup="$SELECTED_RESULT"
    else
        select_backup "$selected_service"
        [[ $? -ne 0 ]] && exit 1
        selected_backup="$SELECTED_RESULT"
    fi
    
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

show_spinner() {
    local message="$1"
    local i=0
    while true; do
        printf "\r%s %s" "${SPINNER_CHARS[$((i % 10))]}" "$message" >&2
        sleep 0.1
        ((i++))
    done
}

select_service() {
    local spinner_pid
    
    show_spinner "Получение списка сервисов..." &
    spinner_pid=$!
    
    local services
    services=$(run_ssh_output "ls -1 ~/.dnd/backups/")
    
    kill $spinner_pid 2>/dev/null
    wait $spinner_pid 2>/dev/null
    
    if [[ -z "$services" ]]; then
        printf "\r${RED}✗${NC} Получение списка сервисов...     \n" >&2
        echo "  Сервисы не найдены в ~/.dnd/backups/" >&2
        return 1
    fi
    
    printf "\r${GREEN}✓${NC} Получение списка сервисов...     \n" >&2
    
    echo "" >&2
    echo "Доступные сервисы:" >&2
    
    local i=1
    while IFS= read -r svc; do
        printf "  ${GREEN}•${NC} %d) %s\n" "$i" "$svc" >&2
        ((i++))
    done <<< "$services"
    echo "" >&2
    
    read -p "Выберите сервис (1-N): " choice
    
    if [[ ! "$choice" =~ ^[0-9]+$ ]]; then
        echo "Неверный выбор" >&2
        return 1
    fi
    
    local selected
    selected=$(echo "$services" | sed -n "${choice}p")
    
    if [[ -z "$selected" ]]; then
        echo "Неверный выбор" >&2
        return 1
    fi
    
    SELECTED_RESULT="$selected"
    return 0
}

select_backup() {
    local service="$1"
    local spinner_pid
    
    show_spinner "Получение списка бекапов..." &
    spinner_pid=$!
    
    local backups
    backups=$(run_ssh_output "ls -1r ~/.dnd/backups/'$service'/ 2>/dev/null")
    
    kill $spinner_pid 2>/dev/null
    wait $spinner_pid 2>/dev/null
    
    if [[ -z "$backups" ]]; then
        printf "\r${RED}✗${NC} Получение списка бекапов...     \n" >&2
        echo "  Бекапы не найдены для сервиса '$service'" >&2
        return 1
    fi
    
    printf "\r${GREEN}✓${NC} Получение списка бекапов...     \n" >&2
    
    echo "" >&2
    echo "Доступные бекапы для '$service':" >&2
    
    local i=1
    while IFS= read -r bkp; do
        printf "  ${GREEN}•${NC} %d) %s\n" "$i" "$bkp" >&2
        ((i++))
    done <<< "$backups"
    echo "" >&2
    
    read -p "Выберите бекап (1-N): " choice
    
    if [[ ! "$choice" =~ ^[0-9]+$ ]]; then
        echo "Неверный выбор" >&2
        return 1
    fi
    
    local selected
    selected=$(echo "$backups" | sed -n "${choice}p")
    
    if [[ -z "$selected" ]]; then
        echo "Неверный выбор" >&2
        return 1
    fi
    
    SELECTED_RESULT="$selected"
    return 0
}

get_last_backup() {
    local service="$1"
    local spinner_pid
    
    show_spinner "Поиск последнего бекапа..." &
    spinner_pid=$!
    
    local backup
    backup=$(run_ssh_output "ls -1t ~/.dnd/backups/'$service'/ 2>/dev/null | head -1")
    
    kill $spinner_pid 2>/dev/null
    wait $spinner_pid 2>/dev/null
    
    if [[ -z "$backup" ]]; then
        printf "\r${RED}✗${NC} Поиск последнего бекапа...     \n" >&2
        echo "  Бекапы не найдены для сервиса '$service'" >&2
        return 1
    fi
    
    printf "\r${GREEN}✓${NC} Поиск последнего бекапа...     \n" >&2
    echo "  Найден: $backup" >&2
    
    SELECTED_RESULT="$backup"
    return 0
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
