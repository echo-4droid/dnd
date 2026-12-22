#!/usr/bin/env bash
# .NET deployment stages

SSH_KEY=""
SSH_OPTIONS=(-o StrictHostKeyChecking=no -o LogLevel=ERROR)
DND_AGENT_PID=""

set_ssh_key() {
    if [[ ! -f "$1" || ! -r "$1" ]]; then
        echo "Ошибка: не удалось прочитать закрытый ключ SSH '$1'." >&2
        return 1
    fi

    SSH_KEY="$1"
    [[ "$SSH_KEY" == /* ]] || SSH_KEY="$PWD/$SSH_KEY"
}

check_dependencies() {
    local deps=(ssh "$@")
    if [[ -n "$SSH_KEY" ]]; then
        deps+=(ssh-agent ssh-add)
    else
        deps+=(sshpass)
    fi

    local cmd
    for cmd in "${deps[@]}"; do
        if ! command -v "$cmd" &>/dev/null; then
            echo "Ошибка: не найден '$cmd'. Установите его и повторите попытку." >&2
            exit 1
        fi
    done
}

init_ssh() {
    local prompt="Пароль SSH и sudo: "
    if [[ -n "$SSH_KEY" ]]; then
        local SSH_AUTH_SOCK SSH_AGENT_PID agent_env
        agent_env=$(ssh-agent -s) || return 1
        eval "$agent_env" >/dev/null
        DND_AGENT_PID="$SSH_AGENT_PID"
        ssh-add -q "$SSH_KEY" || return 1

        SSH_OPTIONS+=(-i "$SSH_KEY" -o "IdentityAgent=\"$SSH_AUTH_SOCK\""
            -o IdentitiesOnly=yes -o PreferredAuthentications=publickey
            -o BatchMode=yes -o ForwardAgent=no -o ControlPath=none)
        prompt="Пароль sudo на сервере (Enter, если не нужен): "
    fi

    IFS= read -rsp "$prompt" SUDO_PASSWORD || return 1
    echo
}

stop_ssh_agent() {
    if [[ -n "$DND_AGENT_PID" ]]; then
        kill "$DND_AGENT_PID" 2>/dev/null || true
    fi
}

run_ssh_client() {
    local client="$1"
    shift
    if [[ -n "$SSH_KEY" ]]; then
        "$client" "${SSH_OPTIONS[@]}" "$@"
    else
        sshpass -d 4 "$client" "${SSH_OPTIONS[@]}" "$@" 4<<< "$SUDO_PASSWORD"
    fi
}

run_ssh() {
    run_ssh_output "$1" >> "$LOG_FILE"
}

run_scp() {
    log_write "[SCP] scp -P $SSH_PORT $*"
    run_ssh_client scp -P "$SSH_PORT" "$@" >> "$LOG_FILE" 2>&1
}

run_sudo() {
    log_write "[SUDO] $1"
    run_ssh "sudo -S $1" <<< "$SUDO_PASSWORD"
}

run_ssh_output() {
    log_write "[SSH] ssh -p $SSH_PORT $SSH_USER@$SSH_HOST $1"
    run_ssh_client ssh -p "$SSH_PORT" "$SSH_USER@$SSH_HOST" "$1" 2>> "$LOG_FILE"
}

run_sudo_output() {
    log_write "[SUDO] $1"
    run_ssh_output "sudo -S $1" <<< "$SUDO_PASSWORD" | tail -n 1
}

run_cmd() {
    log_write "[CMD] $*"
    "$@" >> "$LOG_FILE" 2>&1
}

collect_all_projects() {
    local start_dir="$1"
    declare -A all_projects
    declare -a queue=()
    
    local start_csproj
    start_csproj=$(find "$start_dir" -maxdepth 1 -name "*.csproj" 2>/dev/null | head -1)
    [[ -z "$start_csproj" ]] && { echo 1; return; }
    
    queue+=("$start_csproj")
    
    while [[ ${#queue[@]} -gt 0 ]]; do
        local current="${queue[0]}"
        queue=("${queue[@]:1}")
        
        local proj_dir=$(dirname "$current")
        local abs_path=$(cd "$proj_dir" 2>/dev/null && pwd)/$(basename "$current")
        
        [[ -n "${all_projects[$abs_path]}" ]] && continue
        all_projects[$abs_path]=1
        
        while IFS= read -r ref; do
            [[ "$ref" =~ \.csproj$ ]] || continue
            local ref_path=$(cd "$proj_dir" 2>/dev/null && realpath "$ref" 2>/dev/null)
            [[ -n "$ref_path" && -f "$ref_path" ]] && queue+=("$ref_path")
        done < <(dotnet list "$abs_path" reference 2>/dev/null)
    done
    
    echo "${#all_projects[@]}"
}

run_restore_progress() {
    local project_dir="$1"
    local restored=0
    local restore_failed=false
    
    [ -z "$TOTAL_PROJECTS" ] && TOTAL_PROJECTS=1
    
    log_write "[CMD] dotnet restore $project_dir -r linux-x64"
    
    while IFS= read -r line; do
        echo "$line" >> "$LOG_FILE"
        if [[ "$line" =~ Restored\ .*/([^/]+)\.csproj ]]; then
            ((restored++))
            update_progress $((restored * 30 / TOTAL_PROJECTS)) 100
        fi
        if [[ "$line" == *"error"* ]] && [[ "$line" != *"0 Error(s)"* ]]; then
            restore_failed=true
        fi
    done < <(dotnet restore "$project_dir" -r linux-x64 2>&1)
    
    if $restore_failed; then
        return 1
    fi
    update_progress 30 100
    return 0
}

run_publish_progress() {
    local project_dir="$1"
    local output_dir="$2"
    local published=0
    local publish_failed=false
    declare -A seen_projects
    
    [ -z "$TOTAL_PROJECTS" ] && TOTAL_PROJECTS=1

    local publish_args=(
        -c Release
        -r linux-x64
        -o "$output_dir"
        --no-restore
        --self-contained
        -v minimal
    )

    if [[ -n "${ENVIRONMENT:-}" ]]; then
        publish_args+=("-p:DeploymentEnvironment=$ENVIRONMENT")
    fi
    
    log_write "[CMD] dotnet publish $project_dir ${publish_args[*]}"
    
    local pattern="^[[:space:]]*([A-Za-z._]+) ->"
    
    while IFS= read -r line; do
        echo "$line" >> "$LOG_FILE"
        if [[ "$line" =~ $pattern ]]; then
            local project="${BASH_REMATCH[1]}"
            if [[ -z "${seen_projects[$project]}" ]]; then
                seen_projects[$project]=1
                ((published++))
                update_progress $((30 + published * 70 / TOTAL_PROJECTS)) 100
            fi
        fi
        if [[ "$line" == *"error"* ]] && [[ "$line" != *"0 Error(s)"* ]]; then
            publish_failed=true
        fi
    done < <(dotnet publish "$project_dir" "${publish_args[@]}" 2>&1)
    
    if $publish_failed; then
        return 1
    fi
    update_progress 100 100
    return 0
}

run_archive_progress() {
    local archive_path="$1"
    local total_files
    
    total_files=$(find . -type f 2>/dev/null | wc -l)
    [ "$total_files" -eq 0 ] && total_files=1
    
    log_write "[CMD] tar -cf $archive_path ."
    rm -f "$archive_path"
    update_progress 5 100
    
    while IFS= read -r pct; do
        if [[ "$pct" =~ ^[0-9]+$ ]]; then
            update_progress $((5 + pct * 95 / 100)) 100
        fi
    done < <(tar cf - . 2>> "$LOG_FILE" | pv -l -s "$total_files" -n 2>&1 > "$archive_path")
    
    if [[ -f "$archive_path" && -s "$archive_path" ]]; then
        update_progress 100 100
        return 0
    fi
    return 1
}

run_upload_progress() {
    local source_file="$1"
    local target="$2"
    local current_pct=0
    
    if [[ ! -f "$source_file" ]]; then
        log_write "[ERROR] File not found: $source_file"
        return 1
    fi
    
    local file_size
    file_size=$(stat -c%s "$source_file" 2>/dev/null || stat -f%z "$source_file" 2>/dev/null)
    
    log_write "[SCP] pv -> ssh -p $SSH_PORT $source_file -> $target"
    
    local pipe=$(mktemp -u)
    mkfifo "$pipe"
    
    (pv -n -s "$file_size" "$source_file" 2>"$pipe" | \
     run_ssh_output "cat > '$target'") &
    local transfer_pid=$!
    
    while IFS= read -r pct; do
        if [[ "$pct" =~ ^[0-9]+$ ]] && [[ "$pct" != "$current_pct" ]]; then
            current_pct="$pct"
            update_progress "$pct" 100
        fi
    done < "$pipe"
    
    wait $transfer_pid
    local exit_code=$?
    
    rm -f "$pipe"
    return $exit_code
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
    if ! run_ssh "command -v tar &>/dev/null"; then
        echo "SUBSTAGE:ERROR: tar не установлен на сервере"
        exit 1
    fi
    update_progress 100 100
}

stage_build() {
    if [[ -z "$WORKTREE_DIR" ]]; then
        env_load
    fi
    
    local build_path="$WORKTREE_DIR"
    if [[ -n "$PROJECT_REL_PATH" && "$PROJECT_REL_PATH" != "." ]]; then
        build_path="$WORKTREE_DIR/$PROJECT_REL_PATH"
    fi
    
    if [[ -z "$TOTAL_PROJECTS" ]]; then
        run_substage "Анализ структуры проекта"
        TOTAL_PROJECTS=$(collect_all_projects "$build_path")
        env_save_project_count "$TOTAL_PROJECTS"
    fi
    
    run_substage "Восстановление пакетов (dotnet restore)"
    if ! run_restore_progress "$build_path"; then
        echo "SUBSTAGE:ERROR: dotnet restore failed"
        exit 1
    fi
    
    run_substage "Компиляция и публикация (dotnet publish)"
    if ! run_publish_progress "$build_path" "$WORKTREE_DIR/publish"; then
        echo "SUBSTAGE:ERROR: dotnet publish failed"
        exit 1
    fi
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
    fi
    update_progress 5 100

    run_substage "Создание архива"
    if ! run_archive_progress "$WORKTREE_DIR/app.tar"; then
        echo "SUBSTAGE:ERROR: Не удалось создать архив"
        exit 1
    fi
}

stage_upload() {
    if [[ -z "$WORKTREE_DIR" ]]; then
        env_load
    fi
    
    local max_attempts=2
    local attempt=1
    
    while [[ $attempt -le $max_attempts ]]; do
        if [[ $attempt -gt 1 ]]; then
            run_substage "Повторная попытка загрузки ($attempt/$max_attempts)"
            update_progress 0 100
            sleep 1
        else
            run_substage "Копирование архива на сервер"
        fi
        
        if run_upload_progress "$WORKTREE_DIR/app.tar" "/tmp/app.tar"; then
            return 0
        fi
        
        log_write "[RETRY] Upload attempt $attempt failed"
        ((attempt++))
    done
    
    echo "SUBSTAGE:ERROR: Не удалось загрузить архив на сервер после $max_attempts попыток"
    exit 1
}

stage_backup() {
    run_substage "Проверка наличия текущей версии"
    if run_ssh "[ -d '$DEPLOY_PATH' ]"; then
        update_progress 10 100

        local backup_timestamp=$(date +%Y-%m-%d_%H-%M-%S)
        BACKUP_PATH=".dnd/backups/$SERVICE_NAME/$backup_timestamp"

        run_substage "Создание структуры каталогов"
        run_ssh "mkdir -p ~/'$BACKUP_PATH'"
        update_progress 20 100

        run_substage "Удаление старых бекапов (хранятся 3 последних)"
        run_ssh "ls -1r ~/.dnd/backups/'$SERVICE_NAME'/ 2>/dev/null | tail -n +4 | while read old; do rm -rf ~/.dnd/backups/'$SERVICE_NAME'/\"\$old\"; done || true"
        update_progress 30 100

        run_substage "Создание архива: $backup_timestamp"
        run_sudo "tar -czf /tmp/backup.tar.gz -C '$DEPLOY_PATH' ."
        run_sudo "chown $SSH_USER:$SSH_USER /tmp/backup.tar.gz"
        run_ssh "mv /tmp/backup.tar.gz ~/'$BACKUP_PATH/backup.tar.gz'"
        update_progress 70 100

        run_substage "Сохранение метаданных"
        run_ssh "echo '$DEPLOY_PATH' > ~/'$BACKUP_PATH/.backup'"
        update_progress 100 100

        env_save_backup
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
    run_sudo "tar xf /tmp/app.tar -C '$DEPLOY_PATH'"
    update_progress 70 100

    run_substage "Запуск сервиса"
    run_sudo "systemctl start '$SERVICE_NAME'"
    update_progress 100 100
}

stage_verify() {
    local max_attempts=3
    local attempt=1
    
    while [[ $attempt -le $max_attempts ]]; do
        if [[ $attempt -gt 1 ]]; then
            run_substage "Повторная проверка статуса ($attempt/$max_attempts)"
            sleep 1
        else
            run_substage "Проверка статуса сервиса"
        fi
        
        local status
        status=$(run_sudo_output "systemctl is-active '$SERVICE_NAME'")
        
        if [ "$status" == "active" ]; then
            update_progress 100 100
            return 0
        fi
        
        log_write "[RETRY] Verify attempt $attempt failed, status: $status"
        ((attempt++))
    done
    
    echo "SUBSTAGE:ERROR: сервис не активен после $max_attempts попыток (статус: $status)"
    exit 1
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
    update_progress 25 100

    run_substage "Удаление текущей версии"
    run_sudo "rm -rf '$DEPLOY_PATH'"
    run_sudo "mkdir -p '$DEPLOY_PATH'"
    update_progress 50 100

    run_substage "Восстановление из архива"
    run_sudo "tar -xzf \$HOME/'$BACKUP_PATH/backup.tar.gz' -C '$DEPLOY_PATH'"
    update_progress 75 100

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
    run_substage "Удаление временных файлов на сервере"
    run_sudo "rm -f /tmp/app.tar" || true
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
    run_sudo "rm -f /tmp/app.tar" || true
    update_progress 100 100
}
