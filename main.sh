#!/usr/bin/env bash
#
# main.sh — главный скрипт для деплоя .NET‑приложений с прогресс‑баром
# Версия: 0.2.0
#

# ---------- Параметры по умолчанию ----------
SSH_USER=""
SSH_HOST=""
SSH_PORT="22"
PROJECT_PATH=""          # локальный путь к проекту (относительно скрипта)
DEPLOY_PATH=""           # путь на сервере
SERVICE_NAME=""
ENVIRONMENT=""
REGION=""

SCRIPT_VERSION="0.2.0"

# ---------- Функции для работы с аргументами ----------
show_help() {
    cat <<EOF
Использование: $0 [ОПЦИИ]

Обязательные опции:
  -U USER      SSH‐пользователь
  -H HOST      хост сервера
  -p PORT      SSH‐порт (по умолчанию 22)
  -D PATH      путь к проекту (локально, относительно скрипта)
  -d PATH      путь размещения на сервере
  -s NAME      имя systemd‐сервиса

Опциональные опции:
  -e ENV       окружение (production, staging, …)
  -r REGION    регион для rollup
  -h           показать эту справку
  -v           показать версию

Пример:
  $0 -U admin -H 192.168.1.100 -p 22 -D src/MyApp -d /var/www/myapp -s myapp.service -e production
EOF
}

show_version() {
    echo "main.sh версия $SCRIPT_VERSION"
}

# ---------- Проверка наличия обязательных инструментов ----------
check_dependencies() {
    local deps=("dotnet" "ssh" "rsync" "zip" "ping")
    for cmd in "${deps[@]}"; do
        if ! command -v "$cmd" &>/dev/null; then
            echo "Ошибка: не найден '$cmd'. Установите его и повторите попытку." >&2
            exit 1
        fi
    done
}

# ---------- Разбор аргументов командной строки ----------
while getopts "U:H:p:D:d:s:e:r:hv" opt; do
    case "$opt" in
        U) SSH_USER="$OPTARG" ;;
        H) SSH_HOST="$OPTARG" ;;
        p) SSH_PORT="$OPTARG" ;;
        D) PROJECT_PATH="$OPTARG" ;;
        d) DEPLOY_PATH="$OPTARG" ;;
        s) SERVICE_NAME="$OPTARG" ;;
        e) ENVIRONMENT="$OPTARG" ;;
        r) REGION="$OPTARG" ;;
        h) show_help; exit 0 ;;
        v) show_version; exit 0 ;;
        ?) show_help >&2; exit 1 ;;
    esac
done

# ---------- Быстрая проверка обязательных параметров ----------
if [[ -z "$SSH_USER" || -z "$SSH_HOST" || -z "$PROJECT_PATH" || -z "$DEPLOY_PATH" || -z "$SERVICE_NAME" ]]; then
    echo "Ошибка: не все обязательные параметры указаны." >&2
    show_help >&2
    exit 1
fi

# ---------- Проверка зависимостей ----------
check_dependencies

# ---------- Запрос пароля sudo для удалённого сервера ----------
read -sp "Password for sudo on remote server: " SUDO_PASSWORD
echo

# ---------- Определение директории скрипта и импорт модулей ----------
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$SCRIPT_DIR/lib/ui.sh"
source "$SCRIPT_DIR/lib/net.sh"
source "$SCRIPT_DIR/lib/git.sh"

# ---------- Основная логика деплоя ----------
main() {
    hide_cursor
    trap 'show_cursor; exit' INT TERM EXIT

    local rollback_needed=false
    BACKUP_PATH=""   # будет заполнено в stage_backup
    WORKTREE_DIR=""  # будет заполнено в create_worktree

    run_stage "Валидация аргументов" stage_validate_args || exit 1
    run_stage "Проверка подключения к серверу" stage_check_connection || exit 1

    run_stage "Подготовка worktree" create_worktree || {
        echo "  Не удалось создать worktree, выход." >&2
        exit 1
    }

    run_stage "Сборка" stage_build || rollback_needed=true
    if ! $rollback_needed; then
        run_stage "Архивация" stage_archive || rollback_needed=true
    fi
    if ! $rollback_needed; then
        run_stage "Загрузка на сервер" stage_upload || rollback_needed=true
    fi
    if ! $rollback_needed; then
        run_stage "Бэкап текущей версии" stage_backup || rollback_needed=true
    fi
    if ! $rollback_needed; then
        run_stage "Деплой" stage_deploy || rollback_needed=true
    fi
    if ! $rollback_needed; then
        run_stage "Проверка" stage_verify || rollback_needed=true
    fi

    if $rollback_needed; then
        echo
        echo "  Обнаружена ошибка, запускается откат..."
        run_stage "Откат" stage_rollback || {
            echo "  Критическая ошибка при откате! Требуется ручное вмешательство." >&2
            exit 1
        }
        echo "  Откат выполнен. Деплой не удался."
        exit 1
    fi

    run_stage "Очистка worktree" remove_worktree

    printf "\r\n"

    show_cursor
    trap - INT TERM EXIT
}

main "$@"