#!/usr/bin/env bash
# .NET deployment stages

stage_validate_args() {
    run_substage "Проверка наличия обязательных параметров"
    update_progress 25 100

    run_substage "Проверка корректности порта"
    if ! [[ "$SSH_PORT" =~ ^[0-9]+$ ]] || [ "$SSH_PORT" -lt 1 ] || [ "$SSH_PORT" -gt 65535 ]; then
        echo "Ошибка: некорректный порт" >&2
        exit 1
    fi
    update_progress 50 100

    run_substage "Проверка существования локального пути"
    if [ ! -d "$PROJECT_PATH" ]; then
        echo "Ошибка: директория проекта '$PROJECT_PATH' не найдена" >&2
        exit 1
    fi
    PROJECT_PATH=$(realpath "$PROJECT_PATH")
    update_progress 75 100

    run_substage "Проверка доступности инструментов"
    if ! command -v dotnet &>/dev/null; then
        echo "Ошибка: dotnet не установлен" >&2
        exit 1
    fi
    update_progress 100 100
}

stage_check_connection() {
    run_substage "Проверка доступности хоста (ping)"
    if ! ping -c1 -W2 "$SSH_HOST" &>/dev/null; then
        echo "Ошибка: хост $SSH_HOST недоступен" >&2
        exit 1
    fi
    update_progress 40 100

    run_substage "Проверка SSH аутентификации"
    if ! ssh -o ConnectTimeout=5 -p "$SSH_PORT" "$SSH_USER@$SSH_HOST" "echo OK" &>/dev/null; then
        echo "Ошибка: не удаётся подключиться по SSH" >&2
        exit 1
    fi
    update_progress 80 100

    run_substage "Проверка наличия необходимых команд на сервере"
    ssh -p "$SSH_PORT" "$SSH_USER@$SSH_HOST" "command -v unzip &>/dev/null || { echo 'unzip missing' >&2; exit 1; }"
    update_progress 100 100
}

create_worktree() {
    WORKTREE_DIR=$(mktemp -d)
    run_substage "Создание временной директории: $(basename "$WORKTREE_DIR")"
    update_progress 50 100

    run_substage "Копирование файлов проекта"
    rsync -a --exclude='bin' --exclude='obj' "$PROJECT_PATH/" "$WORKTREE_DIR/"
    update_progress 100 100
}

stage_build() {
    run_substage "Восстановление пакетов (dotnet restore)"
    dotnet restore "$WORKTREE_DIR"
    update_progress 30 100

    run_substage "Компиляция и публикация (dotnet publish)"
    dotnet publish "$WORKTREE_DIR" -c Release -r linux-x64 -o "$WORKTREE_DIR/publish" --self-contained
    update_progress 100 100
}

stage_archive() {
    local publish_dir="$WORKTREE_DIR/publish"
    cd "$publish_dir"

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
    zip -qr "$WORKTREE_DIR/app.zip" .
    update_progress 100 100
}

stage_upload() {
    run_substage "Копирование архива на сервер"
    scp -P "$SSH_PORT" "$WORKTREE_DIR/app.zip" "$SSH_USER@$SSH_HOST:/tmp/app.zip"
    update_progress 100 100
}

stage_backup() {
    run_substage "Проверка наличия текущей версии"
    if ssh -p "$SSH_PORT" "$SSH_USER@$SSH_HOST" "[ -d '$DEPLOY_PATH' ]"; then
        update_progress 30 100

        BACKUP_PATH="${DEPLOY_PATH}_backup_$(date +%Y%m%d%H%M%S)"
        run_substage "Создание резервной копии: $(basename "$BACKUP_PATH")"
        ssh -p "$SSH_PORT" "$SSH_USER@$SSH_HOST" \
            "echo '$SUDO_PASSWORD' | sudo -S cp -r '$DEPLOY_PATH' '$BACKUP_PATH'"
        update_progress 100 100
    else
        run_substage "Директория не существует, бэкап не требуется"
        BACKUP_PATH=""
        update_progress 100 100
    fi
}

stage_deploy() {
    run_substage "Остановка сервиса $SERVICE_NAME"
    ssh -p "$SSH_PORT" "$SSH_USER@$SSH_HOST" \
        "echo '$SUDO_PASSWORD' | sudo -S systemctl stop '$SERVICE_NAME' || true"
    update_progress 20 100

    run_substage "Подготовка целевой директории"
    ssh -p "$SSH_PORT" "$SSH_USER@$SSH_HOST" \
        "echo '$SUDO_PASSWORD' | sudo -S mkdir -p '$DEPLOY_PATH'"
    update_progress 35 100

    run_substage "Очистка целевой директории"
    ssh -p "$SSH_PORT" "$SSH_USER@$SSH_HOST" \
        "echo '$SUDO_PASSWORD' | sudo -S find '$DEPLOY_PATH' -mindepth 1 -delete"
    update_progress 50 100

    run_substage "Распаковка новой версии"
    ssh -p "$SSH_PORT" "$SSH_USER@$SSH_HOST" \
        "echo '$SUDO_PASSWORD' | sudo -S unzip -q /tmp/app.zip -d '$DEPLOY_PATH'"
    update_progress 70 100

    run_substage "Установка прав (www-data:www-data)"
    ssh -p "$SSH_PORT" "$SSH_USER@$SSH_HOST" \
        "echo '$SUDO_PASSWORD' | sudo -S chown -R www-data:www-data '$DEPLOY_PATH'"
    update_progress 85 100

    run_substage "Запуск сервиса"
    ssh -p "$SSH_PORT" "$SSH_USER@$SSH_HOST" \
        "echo '$SUDO_PASSWORD' | sudo -S systemctl start '$SERVICE_NAME'"
    update_progress 100 100
}

stage_verify() {
    run_substage "Проверка статуса сервиса"
    local status
    status=$(ssh -p "$SSH_PORT" "$SSH_USER@$SSH_HOST" "systemctl is-active '$SERVICE_NAME'")
    if [ "$status" != "active" ]; then
        echo "Ошибка: сервис не активен (статус: $status)" >&2
        exit 1
    fi
    update_progress 100 100
}

stage_rollback() {
    if [ -z "$BACKUP_PATH" ]; then
        run_substage "Нет резервной копии для отката"
        update_progress 100 100
        return 0
    fi

    run_substage "Остановка сервиса"
    ssh -p "$SSH_PORT" "$SSH_USER@$SSH_HOST" \
        "echo '$SUDO_PASSWORD' | sudo -S systemctl stop '$SERVICE_NAME' || true"
    update_progress 30 100

    run_substage "Удаление текущей версии"
    ssh -p "$SSH_PORT" "$SSH_USER@$SSH_HOST" \
        "echo '$SUDO_PASSWORD' | sudo -S rm -rf '$DEPLOY_PATH'"
    update_progress 60 100

    run_substage "Восстановление из резервной копии"
    ssh -p "$SSH_PORT" "$SSH_USER@$SSH_HOST" \
        "echo '$SUDO_PASSWORD' | sudo -S mv '$BACKUP_PATH' '$DEPLOY_PATH'"
    update_progress 85 100

    run_substage "Запуск сервиса"
    ssh -p "$SSH_PORT" "$SSH_USER@$SSH_HOST" \
        "echo '$SUDO_PASSWORD' | sudo -S systemctl start '$SERVICE_NAME'"
    update_progress 100 100
}

remove_worktree() {
    if [ -n "$WORKTREE_DIR" ] && [ -d "$WORKTREE_DIR" ]; then
        run_substage "Удаление временной директории"
        rm -rf "$WORKTREE_DIR"
        update_progress 100 100
    else
        update_progress 100 100
    fi
}