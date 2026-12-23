#!/usr/bin/env bash
# .NET deployment stages

APP_ARCHIVE="app.tar.gz"
REMOTE_DIR=""
SSH_KEY=""
SSH_OPTIONS=(-o StrictHostKeyChecking=no -o LogLevel=ERROR)
DND_AGENT_PID=""
USE_SSH_AGENT=false
MASTER_DIR=""
MASTER_PID=""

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
    if $USE_SSH_AGENT && [[ -n "$SSH_KEY" ]]; then
        echo "Ошибка: нельзя объединить -i и --ssh-agent." >&2
        exit 1
    fi
    if $USE_SSH_AGENT; then
        deps+=(setsid ssh-keygen)
    else
        if [[ -n "$SSH_KEY" ]]; then
            deps+=(ssh-agent ssh-add)
        else
            deps+=(sshpass)
        fi
        [[ "$PIPELINE" == net ]] && deps+=(ping)
    fi

    local cmd
    for cmd in "${deps[@]}"; do
        if ! command -v "$cmd" &>/dev/null; then
            echo "Ошибка: не найден '$cmd'. Установите его и повторите попытку." >&2
            exit 1
        fi
    done
}

public_identity() {
    local path="$1"
    case "$path" in
        '~/'*|'${HOME}/'*) path="$HOME/${path#*/}" ;;
    esac
    [[ "$path" == *.pub && -f "$path" && -r "$path" ]] || return 1

    # С именем файла ssh-keygen читает и закрытые ключи. На stdin подаём одну строку OpenSSH.
    [[ $(grep -c '[^[:space:]]' "$path") == 1 ]] || return 1
    ssh-keygen -l -f - < "$path" >/dev/null 2>&1
}

open_ssh_master() {
    local target="$SSH_USER@$SSH_HOST" config option value agent=SSH_AUTH_SOCK
    local -a options=(-o BatchMode=yes -o StrictHostKeyChecking=yes
        -o PreferredAuthentications=publickey -o ForwardAgent=no -o AddKeysToAgent=no
        -o IdentityFile=none -o PKCS11Provider=none -o ClearAllForwardings=yes
        -o ControlPersist=no -o ForkAfterAuthentication=no -o ConnectTimeout=20)
    [[ -z "$SSH_PORT" ]] || options+=(-p "$SSH_PORT")

    # OpenSSH суммирует IdentityFile. Старый путь к ключу позволит обойти отказ агента.
    config=$(ssh -G -T "${options[@]}" -- "$target") || return 1
    while read -r option value; do
        case "$option" in
            port) SSH_PORT="$value" ;;
            identityagent) agent="$value" ;;
            identityfile)
                if [[ "$value" != none ]] && ! public_identity "$value"; then
                    echo "Ошибка: для --ssh-agent укажите в IdentityFile открытый ключ .pub или уберите путь к закрытому ключу." >&2
                    return 1
                fi
                ;;
        esac
    done <<< "$config"

    [[ "$agent" != SSH_AUTH_SOCK ]] || agent="${SSH_AUTH_SOCK:-}"
    if [[ -z "$agent" || "$agent" == none || ( "$agent" == /* && ! -S "$agent" ) ]]; then
        echo "Ошибка: агент SSH недоступен. Запустите агент и проверьте IdentityAgent в ~/.ssh/config или SSH_AUTH_SOCK." >&2
        return 1
    fi

    MASTER_DIR=$(mktemp -d /tmp/dnd-ssh.XXXXXXXX) || return 1
    local socket="$MASTER_DIR/control"
    log_write "[SSH] ControlMaster $target:$SSH_PORT"
    # Сигнал группе dnd не должен оборвать соединение до отката.
    setsid ssh -nMTN -S "$socket" "${options[@]}" -- "$target" 2>> "$LOG_FILE" &
    MASTER_PID=$!
    local deadline=$((SECONDS + 150))
    while [[ ! -S "$socket" ]]; do
        if (( SECONDS >= deadline )) || ! kill -0 "$MASTER_PID" 2>/dev/null; then
            echo "Ошибка: не удалось открыть SSH-соединение. Проверьте доступ к ключу и отпечаток сервера в known_hosts. Подробности в $LOG_FILE" >&2
            return 1
        fi
        sleep 0.1
    done

    # Если master завершился, OpenSSH по умолчанию пробует подключиться заново.
    SSH_OPTIONS=(-F none -o "ControlPath=$socket" -o ProxyCommand=false -o BatchMode=yes)
}

init_ssh() {
    local prompt="Пароль sudo на сервере (Enter, если не нужен): "
    if $USE_SSH_AGENT; then
        trap 'exit 130' INT TERM HUP
        open_ssh_master || return 1
    elif [[ -n "$SSH_KEY" ]]; then
        local SSH_AUTH_SOCK SSH_AGENT_PID agent_env
        agent_env=$(ssh-agent -s) || return 1
        eval "$agent_env" >/dev/null
        DND_AGENT_PID="$SSH_AGENT_PID"
        ssh-add -q "$SSH_KEY" || return 1

        SSH_OPTIONS+=(-i "$SSH_KEY" -o "IdentityAgent=\"$SSH_AUTH_SOCK\""
            -o IdentitiesOnly=yes -o PreferredAuthentications=publickey
            -o BatchMode=yes -o ForwardAgent=no -o ControlPath=none)
    else
        prompt="Пароль SSH и sudo: "
    fi

    SSH_PORT="${SSH_PORT:-22}"
    export -n SUDO_PASSWORD
    IFS= read -rsp "$prompt" SUDO_PASSWORD || return 1
    echo
}

close_ssh() {
    if [[ -n "$MASTER_PID" ]]; then
        kill "$MASTER_PID" 2>/dev/null || true
        wait "$MASTER_PID" 2>/dev/null || true
    fi
    if [[ -n "$MASTER_DIR" ]]; then
        rm -f "$MASTER_DIR/control"
        rmdir "$MASTER_DIR"
    fi
    if [[ -n "$DND_AGENT_PID" ]]; then
        kill "$DND_AGENT_PID" 2>/dev/null || true
    fi
}

run_ssh_client() {
    local client="$1"
    shift
    if $USE_SSH_AGENT || [[ -n "$SSH_KEY" ]]; then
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
    run_dotnet_progress restore "$project_dir" -r linux-x64 || return $?
    update_progress 30 100
}

run_publish_progress() {
    local project_dir="$1"
    local output_dir="$2"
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
    
    run_dotnet_progress publish "$project_dir" "${publish_args[@]}" || return $?
    update_progress 100 100
}

run_dotnet_progress() (
    local pipe_dir
    pipe_dir=$(mktemp -d) || return 1
    local pipe="$pipe_dir/output"
    trap 'rm -f "$pipe"; rmdir "$pipe_dir"' EXIT
    mkfifo "$pipe" || return 1

    log_write "[CMD] dotnet $*"
    dotnet "$@" > "$pipe" 2>&1 &
    local pid=$!

    local total=${TOTAL_PROJECTS:-1}
    local count=0
    local line project
    declare -A seen_projects
    local pattern="^[[:space:]]*([A-Za-z._]+) ->"
    while IFS= read -r line || [[ -n "$line" ]]; do
        log_write "$line"
        if [[ "$1" == restore && "$line" =~ Restored\ .*/([^/]+)\.csproj ]]; then
            ((count++))
            if (( count < total )); then update_progress $((count * 30 / total)) 100; fi
        elif [[ "$1" == publish && "$line" =~ $pattern ]]; then
            project="${BASH_REMATCH[1]}"
            [[ -n "${seen_projects[$project]}" ]] && continue
            seen_projects[$project]=1
            ((count++))
            if (( count < total )); then update_progress $((30 + count * 70 / total)) 100; fi
        fi
    done < "$pipe"

    local status=0
    wait "$pid" || status=$?
    log_write "[CMD] dotnet $1: exit $status"
    return "$status"
)

run_archive_progress() (
    local archive_path="$1"
    local pipe_dir
    pipe_dir=$(mktemp -d) || return 1
    local pipe="$pipe_dir/entries"
    trap 'rm -f "$pipe"; rmdir "$pipe_dir"' EXIT
    mkfifo "$pipe" || return 1

    local total count=0 last=5 percent
    total=$(find . -print | wc -l)
    (( total > 0 )) || return 1

    log_write "[CMD] tar -czvf $archive_path ."
    rm -f "$archive_path" || return 1
    tar -czvf "$archive_path" . > "$pipe" 2>> "$LOG_FILE" &
    local pid=$!

    while IFS= read -r _; do
        ((count++))
        percent=$((5 + count * 95 / total))
        if (( percent > last && percent < 100 )); then
            update_progress "$percent" 100
            last=$percent
        fi
    done < "$pipe"

    if ! wait "$pid" || [[ ! -s "$archive_path" ]]; then
        rm -f "$archive_path"
        return 1
    fi
    update_progress 100 100
)

run_upload_progress() (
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
    
    local pipe_dir
    pipe_dir=$(mktemp -d) || return 1
    local pipe="$pipe_dir/progress"
    trap 'rm -f "$pipe"; rmdir "$pipe_dir"' EXIT
    mkfifo "$pipe" || return 1
    
    (pv -n -s "$file_size" "$source_file" 2>"$pipe" | \
     run_ssh_output "cat > '$target'") &
    local transfer_pid=$!
    
    while IFS= read -r pct; do
        if [[ "$pct" =~ ^[0-9]+$ ]] && [[ "$pct" != "$current_pct" ]]; then
            current_pct="$pct"
            update_progress "$pct" 100
        fi
    done < "$pipe"
    
    wait "$transfer_pid"
)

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
    if ! $USE_SSH_AGENT; then
        run_substage "Проверка доступности хоста (ping)"
        if ! ping -c1 -W2 "$SSH_HOST" &>/dev/null; then
            echo "SUBSTAGE:ERROR: хост $SSH_HOST недоступен"
            exit 1
        fi
    fi
    update_progress 40 100

    run_substage "Проверка SSH аутентификации"
    if ! run_ssh "echo OK"; then
        echo "SUBSTAGE:ERROR: не удаётся подключиться по SSH"
        exit 1
    fi
    update_progress 80 100

    run_substage "Проверка наличия необходимых команд на сервере"
    if ! run_ssh "command -v tar >/dev/null && command -v gzip >/dev/null"; then
        echo "SUBSTAGE:ERROR: на сервере нужны tar и gzip"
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

    run_substage "Создание архива $APP_ARCHIVE"
    if ! run_archive_progress "$WORKTREE_DIR/$APP_ARCHIVE"; then
        echo "SUBSTAGE:ERROR: Не удалось создать архив"
        exit 1
    fi
}

# Путь остаётся в основном процессе, даже если подэтап загрузки прервали.
prepare_remote_dir() {
    local reply dir interrupted=false
    trap 'interrupted=true' INT TERM HUP
    if reply=$(trap '' INT TERM HUP; run_ssh_output "mktemp -d /tmp/dnd-deploy.XXXXXXXXXX" </dev/null); then
        # При входе оболочка может напечатать приветствие перед результатом mktemp.
        dir=${reply##*$'\n'}
        if [[ $dir =~ ^/tmp/dnd-deploy\.[a-zA-Z0-9]{10}$ ]]; then
            REMOTE_DIR="$dir"
        fi
    fi
    trap 'handle_interrupt' INT TERM HUP
    if $interrupted; then handle_interrupt; fi

    if [[ -z "$REMOTE_DIR" ]]; then
        log_write "[ERROR] Не удалось создать временный каталог на сервере."
        echo "Ошибка: не удалось создать временный каталог на сервере. Подробности в $LOG_FILE" >&2
        return 1
    fi
    log_write "[SSH] Временный каталог: $REMOTE_DIR"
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
        
        if run_upload_progress "$WORKTREE_DIR/$APP_ARCHIVE" "$REMOTE_DIR/$APP_ARCHIVE"; then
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
        run_ssh "mkdir -p ~/'$BACKUP_PATH'" || return 1
        update_progress 20 100

        run_substage "Удаление старых бекапов (хранятся 3 последних)"
        run_ssh "ls -1r ~/.dnd/backups/'$SERVICE_NAME'/ 2>/dev/null | tail -n +4 | while read old; do rm -rf ~/.dnd/backups/'$SERVICE_NAME'/\"\$old\"; done || true"
        update_progress 30 100

        run_substage "Создание архива: $backup_timestamp"
        run_sudo "tar -czf - -C '$DEPLOY_PATH' . > '$REMOTE_DIR/backup.tar.gz'" || return 1
        run_ssh "mv '$REMOTE_DIR/backup.tar.gz' ~/'$BACKUP_PATH/backup.tar.gz'" || return 1
        update_progress 70 100

        run_substage "Сохранение метаданных"
        run_ssh "echo '$DEPLOY_PATH' > ~/'$BACKUP_PATH/.backup'" || return 1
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
    if ! run_sudo "tar -xzf '$REMOTE_DIR/$APP_ARCHIVE' -C '$DEPLOY_PATH'"; then
        echo "SUBSTAGE:ERROR: не удалось распаковать $APP_ARCHIVE"
        exit 1
    fi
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
    run_substage "Проверка резервной копии"
    if ! run_ssh "tar -tzf \$HOME/'$BACKUP_PATH/backup.tar.gz' >/dev/null"; then
        echo "SUBSTAGE:ERROR: архив недоступен или повреждён"
        return 1
    fi

    run_substage "Остановка сервиса"
    run_sudo "systemctl stop '$SERVICE_NAME' || true" || return 1
    update_progress 25 100

    run_substage "Удаление текущей версии"
    run_sudo "rm -rf '$DEPLOY_PATH'" || return 1
    run_sudo "mkdir -p '$DEPLOY_PATH'" || return 1
    update_progress 50 100

    run_substage "Восстановление из архива"
    run_sudo "tar -xzf \$HOME/'$BACKUP_PATH/backup.tar.gz' -C '$DEPLOY_PATH'" || return 1
    update_progress 75 100

    run_substage "Запуск сервиса"
    run_sudo "systemctl start '$SERVICE_NAME'" || return 1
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
    [[ -n "$REMOTE_DIR" ]] || return 0
    if ! run_ssh "rm -rf -- '$REMOTE_DIR'" </dev/null; then
        local warning="Не удалось удалить временный каталог $REMOTE_DIR на сервере."
        log_write "[WARN] $warning"
        echo "Предупреждение: $warning" >&2
    fi
}
