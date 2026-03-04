#!/usr/bin/env bash
# .NET deployment stages

run_ssh() {
    local actual_cmd="$1"
    local log_cmd="${2:-$actual_cmd}"
    log_write "[SSH] ssh -p $SSH_PORT $SSH_USER@$SSH_HOST $log_cmd"
    sshpass -p "$SUDO_PASSWORD" ssh -o StrictHostKeyChecking=no -o LogLevel=ERROR -p "$SSH_PORT" "$SSH_USER@$SSH_HOST" "$actual_cmd" >> "$LOG_FILE" 2>&1
}

run_scp() {
    log_write "[SCP] scp -P $SSH_PORT $*"
    sshpass -p "$SUDO_PASSWORD" scp -o StrictHostKeyChecking=no -o LogLevel=ERROR -P "$SSH_PORT" "$@" >> "$LOG_FILE" 2>&1
}

run_sudo() {
    log_write "[SUDO] $1"
    run_ssh "echo '$SUDO_PASSWORD' | sudo -S $1" "sudo -S $1"
}

run_ssh_output() {
    local actual_cmd="$1"
    local log_cmd="${2:-$actual_cmd}"
    log_write "[SSH] ssh -p $SSH_PORT $SSH_USER@$SSH_HOST $log_cmd"
    sshpass -p "$SUDO_PASSWORD" ssh -o StrictHostKeyChecking=no -o LogLevel=ERROR -p "$SSH_PORT" "$SSH_USER@$SSH_HOST" "$actual_cmd" 2>> "$LOG_FILE"
}

run_sudo_output() {
    log_write "[SUDO] $1"
    run_ssh_output "echo '$SUDO_PASSWORD' | sudo -S $1" "sudo -S $1" | tail -n 1
}

run_cmd() {
    log_write "[CMD] $*"
    "$@" >> "$LOG_FILE" 2>&1
}

stage_validate_args() {
    run_substage "Проверка наличия обязательных параметров"
    update_progress 25 100

    run_substage "Проверка корректности порта"
    if ! [[ "$SSH_PORT" =~ ^[0-9]+$ ]] || [ "$SSH_PORT" -lt 1 ] || [ "$SSH_PORT" -gt 65535 ]; then
        echo "SUBSTAGE:ERROR: некорректный порт"
        exit 1
    fi
    update_progress 50 100

    run_substage "Проверка существования локального пути"
    if [ ! -d "$PROJECT_PATH" ]; then
        echo "SUBSTAGE:ERROR: директория проекта '$PROJECT_PATH' не найдена"
        exit 1
    fi
    PROJECT_PATH=$(cd "$PROJECT_PATH" && pwd)
    update_progress 75 100

    run_substage "Проверка доступности инструментов"
    if ! command -v dotnet &>/dev/null; then
        echo "SUBSTAGE:ERROR: dotnet не установлен"
        exit 1
    fi
    update_progress 100 100
}

stage_check_connection() {
    run_substage "Проверка доступности хоста (ping)"
    if ! ping -c1 -W2 "$SSH_HOST" &>/dev/null; then
        echo "SUBSTAGE:ERROR: хост $SSH_HOST недоступен"
        exit 1
    fi
    update_progress 40 100

    run_substage "Проверка SSH аутентификации"
    if ! run_ssh "echo OK"; then
        echo "SUBSTAGE:ERROR: не удаётся подключиться по SSH"
        exit 1
    fi
    update_progress 80 100

    run_substage "Проверка наличия необходимых команд на сервере"
    if ! run_ssh "command -v unzip &>/dev/null"; then
        echo "SUBSTAGE:ERROR: unzip не установлен на сервере"
        exit 1
    fi
    update_progress 100 100
}

stage_build() {
    if [[ -z "$WORKTREE_DIR" ]]; then
        env_load
    fi
    
    run_substage "Восстановление пакетов (dotnet restore)"
    if ! run_cmd dotnet restore "$WORKTREE_DIR" -r linux-x64; then
        echo "SUBSTAGE:ERROR: dotnet restore failed"
        exit 1
    fi
    update_progress 30 100

    run_substage "Компиляция и публикация (dotnet publish)"
    if ! run_cmd dotnet publish "$WORKTREE_DIR" -c Release -r linux-x64 -o "$WORKTREE_DIR/publish" --no-restore --self-contained; then
        echo "SUBSTAGE:ERROR: dotnet publish failed"
        exit 1
    fi
    update_progress 100 100
}

stage_archive() {
    if [[ -z "$WORKTREE_DIR" ]]; then
        env_load
    fi
    
    local publish_dir="$WORKTREE_DIR/publish"
    
    if [[ ! -d "$publish_dir" ]]; then
        echo "SUBSTAGE:ERROR: Директория publish не найдена: $publish_dir"
        exit 1
    fi
    
    cd "$publish_dir" || {
        echo "SUBSTAGE:ERROR: Не удалось перейти в $publish_dir"
        exit 1
    }

    if [ -n "$ENVIRONMENT" ]; then
        run_substage "Очистка конфигурационных файлов (окружение: $ENVIRONMENT, регион: ${REGION:-—})"
        local keep_files=("appsettings.json" "appsettings.${ENVIRONMENT}.json")
        if [ -n "$REGION" ]; then
            keep_files+=("appsettings.${ENVIRONMENT}.${REGION}.json")
        fi

        for f in appsettings.*.json; do
            [ "$f" = "appsettings.json" ] && continue
            local keep=0
            for k in "${keep_files[@]}"; do
                if [ "$f" = "$k" ]; then
                    keep=1
                    break
                fi
            done
            if [ $keep -eq 0 ]; then
                rm -f "$f"
            fi
        done
        update_progress 50 100
    else
        update_progress 50 100
    fi

    run_substage "Создание ZIP‑архива"
    rm -f "$WORKTREE_DIR/app.zip"
    if ! run_cmd zip -qr "$WORKTREE_DIR/app.zip" .; then
        echo "SUBSTAGE:ERROR: Не удалось создать архив"
        exit 1
    fi
    update_progress 100 100
}

stage_upload() {
    if [[ -z "$WORKTREE_DIR" ]]; then
        env_load
    fi
    
    run_substage "Копирование архива на сервер"
    run_scp "$WORKTREE_DIR/app.zip" "$SSH_USER@$SSH_HOST:/tmp/app.zip"
    update_progress 100 100
}

stage_backup() {
    run_substage "Проверка наличия текущей версии"
    if run_ssh "[ -d '$DEPLOY_PATH' ]"; then
        update_progress 30 100

        BACKUP_PATH="${DEPLOY_PATH}_backup_$(date +%Y%m%d%H%M%S)"
        run_substage "Создание резервной копии: $(basename "$BACKUP_PATH")"
        run_sudo "cp -r '$DEPLOY_PATH' '$BACKUP_PATH'"
        env_save_backup
        update_progress 100 100
    else
        run_substage "Директория не существует, бэкап не требуется"
        BACKUP_PATH=""
        env_save_backup
        update_progress 100 100
    fi
}

stage_deploy() {
    run_substage "Остановка сервиса $SERVICE_NAME"
    run_sudo "systemctl stop '$SERVICE_NAME' || true"
    update_progress 20 100

    run_substage "Подготовка целевой директории"
    run_sudo "mkdir -p '$DEPLOY_PATH'"
    update_progress 35 100

    run_substage "Очистка целевой директории"
    run_sudo "find '$DEPLOY_PATH' -mindepth 1 -delete"
    update_progress 50 100

    run_substage "Распаковка новой версии"
    run_sudo "unzip -q /tmp/app.zip -d '$DEPLOY_PATH'"
    update_progress 70 100

    run_substage "Запуск сервиса"
    run_sudo "systemctl start '$SERVICE_NAME'"
    update_progress 100 100
}

stage_verify() {
    run_substage "Проверка статуса сервиса"
    local status
    status=$(run_sudo_output "systemctl is-active '$SERVICE_NAME'")
    if [ "$status" != "active" ]; then
        echo "SUBSTAGE:ERROR: сервис не активен (статус: $status)"
        exit 1
    fi
    update_progress 100 100
}

stage_rollback() {
    if [[ -z "$BACKUP_PATH" ]]; then
        env_load
    fi
    
    if [ -z "$BACKUP_PATH" ]; then
        run_substage "Нет резервной копии для отката"
        update_progress 100 100
        return 0
    fi

    run_substage "Остановка сервиса"
    run_sudo "systemctl stop '$SERVICE_NAME' || true"
    update_progress 30 100

    run_substage "Удаление текущей версии"
    run_sudo "rm -rf '$DEPLOY_PATH'"
    update_progress 60 100

    run_substage "Восстановление из резервной копии"
    run_sudo "mv '$BACKUP_PATH' '$DEPLOY_PATH'"
    update_progress 85 100

    run_substage "Запуск сервиса"
    run_sudo "systemctl start '$SERVICE_NAME'"
    update_progress 100 100
}

cleanup_local() {
    if [[ -z "$WORKTREE_DIR" ]]; then
        env_load
    fi
    
    if [[ -n "$WORKTREE_DIR" && -d "$WORKTREE_DIR" ]]; then
        run_substage "Удаление worktree"
        git -C "$GIT_ROOT" worktree remove "$WORKTREE_DIR" --force >> "$LOG_FILE" 2>&1 || true
        update_progress 50 100
        
        run_substage "Удаление временной ветки"
        git -C "$GIT_ROOT" branch -D "$WORKTREE_BRANCH" >> "$LOG_FILE" 2>&1 || true
    fi
    update_progress 100 100
}

cleanup_server() {
    if [[ -z "$BACKUP_PATH" ]]; then
        env_load
    fi
    
    run_substage "Удаление временных файлов на сервере"
    run_sudo "rm -f /tmp/app.zip" || true
    update_progress 50 100
    
    if [[ -n "$BACKUP_PATH" ]]; then
        run_substage "Удаление backup"
        run_sudo "rm -rf '$BACKUP_PATH'" || true
    fi
    update_progress 100 100
}

cleanup_rollback() {
    if [[ -z "$BACKUP_PATH" ]]; then
        env_load
    fi
    
    run_substage "Остановка сервиса"
    run_sudo "systemctl stop '$SERVICE_NAME' || true"
    update_progress 20 100
    
    run_substage "Восстановление из backup"
    run_sudo "rm -rf '$DEPLOY_PATH'" || true
    if [[ -n "$BACKUP_PATH" ]]; then
        run_sudo "mv '$BACKUP_PATH' '$DEPLOY_PATH'" || true
    fi
    update_progress 50 100
    
    run_substage "Запуск сервиса"
    run_sudo "systemctl start '$SERVICE_NAME'" || true
    update_progress 75 100
    
    run_substage "Удаление временных файлов"
    run_sudo "rm -f /tmp/app.zip" || true
    update_progress 100 100
}