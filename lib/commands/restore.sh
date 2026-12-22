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
  -i PATH            SSH private key (prompts for its passphrase if encrypted)
  -s NAME            Service name (optional, will prompt if not specified)
  --last             Automatically select last backup
  -h, --help         Show this help

Examples:
  dnd restore -U admin -H example.com
  dnd restore -U admin -H example.com -s myapp --last
  dnd restore -U admin -H example.com -p 2222 -i ~/.ssh/id_ed25519 -s api
EOF
}

run_restore() {
    if [[ "${1:-}" == "-h" || "${1:-}" == "--help" ]]; then
        show_restore_help
        exit 0
    fi
    
    local use_last=false
    
    while getopts "U:H:p:i:s:h-:" opt; do
        case "$opt" in
            U) SSH_USER="$OPTARG" ;;
            H) SSH_HOST="$OPTARG" ;;
            p) SSH_PORT="$OPTARG" ;;
            i) set_ssh_key "$OPTARG" || exit 1 ;;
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
    
    check_dependencies
    log_init
    trap 'handle_restore_exit' EXIT
    init_ssh || exit 1
    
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
    trap 'INTERRUPTED=true' INT TERM
    
    run_stage_with_log "Восстановление" stage_restore || exit 1
    
    printf "\r\n"
}

handle_restore_exit() {
    local exit_code=$?
    stop_ssh_agent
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

read_backup_entries() {
    local message="$1"
    local command="$2"
    local empty_message="$3"

    show_spinner "$message" &
    local spinner_pid=$!

    local entries
    entries=$(run_ssh_output "$command")
    local status=$?

    kill "$spinner_pid" 2>/dev/null
    wait "$spinner_pid" 2>/dev/null

    if [[ $status -ne 0 || -z "$entries" ]]; then
        printf "\r${RED}✗${NC} %s     \n" "$message" >&2
        # При ошибке подключения ssh возвращает 255, при неверном пароле sshpass возвращает 5.
        if [[ $status -eq 255 || $status -eq 5 ]]; then
            echo "  Не удалось подключиться по SSH к $SSH_USER@$SSH_HOST. Подробности в $LOG_FILE" >&2
        else
            echo "  $empty_message" >&2
        fi
        return 1
    fi

    printf "\r${GREEN}✓${NC} %s     \n" "$message" >&2
    printf '%s\n' "$entries"
}

select_service() {
    local services
    services=$(read_backup_entries "Получение списка сервисов..." \
        "ls -1 ~/.dnd/backups/" "Сервисы не найдены в ~/.dnd/backups/") || return 1
    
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
    local backups
    backups=$(read_backup_entries "Получение списка бекапов..." \
        "ls -1r ~/.dnd/backups/'$service'/ 2>/dev/null" "Бекапы не найдены для сервиса '$service'") || return 1
    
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
    SELECTED_RESULT=$(read_backup_entries "Поиск последнего бекапа..." \
        "ls -1t ~/.dnd/backups/'$service'/ 2>/dev/null | head -1" "Бекапы не найдены для сервиса '$service'") || return 1
    echo "  Найден: $SELECTED_RESULT" >&2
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
