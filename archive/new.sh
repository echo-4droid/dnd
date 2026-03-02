#!/usr/bin/env bash
#
# deploy.sh — скрипт для деплоя .NET‑приложений с прогресс‑баром
# Версия: 0.2.0
#

# ---------- Подключаем механизм прогресса (из seek.sh) ----------
# Скрыть курсор
hide_cursor() {
    printf '\033[?25l'
}

# Показать курсор
show_cursor() {
    printf '\033[?25h'
}

GREEN=$'\033[0;32m'
RED=$'\033[0;31m'
NC=$'\033[0m'
SPINNER_CHARS=('⠋' '⠙' '⠹' '⠸' '⠼' '⠴' '⠦' '⠧' '⠇' '⠏')

draw_progress_bar() {
    local percent=$1
    local width=20
    local filled
    if (( percent >= 100 )); then
        filled=$width
    else
        filled=$(( percent * width / 100 ))
    fi
    local empty=$(( width - filled ))
    local bar=""
    for ((i=0; i<filled; i++)); do bar+="█"; done
    for ((i=0; i<empty; i++)); do bar+="░"; done
    printf "%s %3d%%" "$bar" "$percent"
}

run_stage() {
    local stage_name="$1"
    local stage_func="$2"

    local pipe_dir=$(mktemp -d)
    local pipe="$pipe_dir/output"
    mkfifo "$pipe"

    (
        update_progress() {
            local current=$1
            local total=$2
            local percent=$(( current * 100 / total ))
            echo "PROGRESS:$percent"
        }
        run_substage() {
            local message="$1"
            echo "SUBSTAGE:$message"
        }
        $stage_func
    ) > "$pipe" &
    local task_pid=$!

    exec 3< "$pipe"

    local substages_count=0
    local current_progress=0
    local i=0

    spinner_char="${SPINNER_CHARS[0]}"
    progress_bar=$(draw_progress_bar 0)
    printf "%s %s %s\n" "$spinner_char" "$stage_name" "$progress_bar"

    while true; do
        if ! kill -0 "$task_pid" 2>/dev/null; then
            while read -t 0.1 -r line <&3; do
                case "$line" in
                    PROGRESS:*) current_progress="${line#PROGRESS:}" ;;
                    SUBSTAGE:*)
                        printf "  • %s\n\r" "${line#SUBSTAGE:}"
                        ((substages_count++))
                        ;;
                esac
            done
            break
        fi

        if read -t 0.1 -r line <&3; then
            case "$line" in
                PROGRESS:*) current_progress="${line#PROGRESS:}" ;;
                SUBSTAGE:*)
                    printf "  • %s\n\r" "${line#SUBSTAGE:}"
                    ((substages_count++))
                    ;;
            esac
        fi

        if [[ $substages_count -ge 0 ]]; then
            printf "\033[%dA" "$((substages_count + 1))"
        fi
        printf "\r"
        spinner_char="${SPINNER_CHARS[$i]}"
        progress_bar=$(draw_progress_bar "$current_progress")
        printf "%s %s %s" "$spinner_char" "$stage_name" "$progress_bar"
        printf "\033[K"
        if [[ $substages_count -ge 0 ]]; then
            printf "\033[%dB" "$((substages_count + 1))"
        fi
        printf "\r"

        i=$(( (i + 1) % ${#SPINNER_CHARS[@]} ))
    done

    exec 3<&-
    wait "$task_pid"
    local exit_code=$?

    if [[ $exit_code -eq 0 ]]; then
        result_symbol="${GREEN}✓${NC}"
    else
        result_symbol="${RED}✗${NC}"
    fi

    printf "\033[%dA" "$((substages_count + 1))"
    printf "\r"
    progress_bar=$(draw_progress_bar "$current_progress")
    printf "%s %s %s" "$result_symbol" "$stage_name" "$progress_bar"
    printf "\033[K"
    printf "\033[%dB" "$((substages_count + 1))"

    rm -rf "$pipe_dir"
    return $exit_code
}
# ---------- Конец блока прогресса ----------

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
    echo "deploy.sh версия $SCRIPT_VERSION"
}

# ---------- Проверка наличия обязательных инструментов ----------
check_dependencies() {
    local deps=("dotnet" "ssh" "rsync" "git" "zip")
    for cmd in "${deps[@]}"; do
        if ! command -v "$cmd" &>/dev/null; then
            echo "Ошибка: не найден '$cmd'. Установите его и повторите попытку." >&2
            exit 1
        fi
    done
}

# ---------- Новые этапы (заглушки) ----------
stage_validate_args() {
    run_substage "Проверка обязательных параметров"
    sleep 1
    update_progress 30 100

    run_substage "Проверка формата порта"
    sleep 1
    update_progress 60 100

    run_substage "Проверка существования локального пути"
    sleep 1
    update_progress 100 100
}

stage_check_connection() {
    run_substage "Проверка доступности хоста (ping)"
    sleep 1
    update_progress 40 100

    run_substage "Проверка SSH аутентификации"
    sleep 1
    update_progress 80 100

    run_substage "Проверка наличия необходимых команд на сервере"
    sleep 1
    update_progress 100 100
}

# ---------- Работа с Git Worktree (заготовки) ----------
WORKTREE_DIR=""
create_worktree() {
    run_substage "Создание Git worktree"
    # Например:
    # local repo_root=$(git rev-parse --show-toplevel)
    # WORKTREE_DIR=$(mktemp -d)
    # git worktree add "$WORKTREE_DIR" HEAD
    sleep 1
    update_progress 100 100
}

remove_worktree() {
    if [[ -n "$WORKTREE_DIR" && -d "$WORKTREE_DIR" ]]; then
        run_substage "Удаление Git worktree"
        # git worktree remove "$WORKTREE_DIR"
        # rm -rf "$WORKTREE_DIR"
        sleep 0.5
    fi
    update_progress 100 100
}

# ---------- Этапы деплоя (заглушки) ----------
stage_build() {
    run_substage "Восстановление пакетов"
    # dotnet restore "$PROJECT_PATH"
    sleep 1
    update_progress 20 100

    run_substage "Компиляция в Release"
    # dotnet publish "$PROJECT_PATH" -c Release -o "$WORKTREE_DIR/publish"
    sleep 2
    update_progress 100 100
}

stage_archive() {
    run_substage "Создание ZIP‑архива"
    # (cd "$WORKTREE_DIR/publish" && zip -r "$WORKTREE_DIR/app.zip" .)
    sleep 1
    update_progress 100 100
}

stage_upload() {
    run_substage "Копирование архива на сервер"
    # scp -P "$SSH_PORT" "$WORKTREE_DIR/app.zip" "$SSH_USER@$SSH_HOST:/tmp/"
    sleep 2
    update_progress 100 100
}

stage_backup() {
    run_substage "Создание резервной копии текущей версии"
    # ssh -p "$SSH_PORT" "$SSH_USER@$SSH_HOST" "cp -r $DEPLOY_PATH ${DEPLOY_PATH}.backup-$(date +%Y%m%d-%H%M%S)"
    sleep 1
    update_progress 100 100
}

stage_deploy() {
    run_substage "Остановка сервиса"
    # ssh -p "$SSH_PORT" "$SSH_USER@$SSH_HOST" "sudo systemctl stop $SERVICE_NAME"
    sleep 1
    update_progress 20 100

    run_substage "Распаковка новой версии"
    # ssh -p "$SSH_PORT" "$SSH_USER@$SSH_HOST" "sudo unzip -o /tmp/app.zip -d $DEPLOY_PATH"
    sleep 2
    update_progress 60 100

    run_substage "Настройка прав и перезапуск сервиса"
    # ssh -p "$SSH_PORT" "$SSH_USER@$SSH_HOST" "sudo chown -R appuser:appuser $DEPLOY_PATH && sudo systemctl start $SERVICE_NAME"
    sleep 1
    update_progress 100 100
}

stage_verify() {
    run_substage "Проверка статуса сервиса"
    # ssh -p "$SSH_PORT" "$SSH_USER@$SSH_HOST" "systemctl is-active --quiet $SERVICE_NAME"
    sleep 1
    update_progress 100 100
}

stage_rollback() {
    run_substage "Восстановление из последнего бекапа"
    # ssh -p "$SSH_PORT" "$SSH_USER@$SSH_HOST" "sudo systemctl stop $SERVICE_NAME"
    # ... команды восстановления
    sleep 2
    update_progress 100 100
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

# ---------- Быстрая проверка обязательных параметров (до запуска прогресса) ----------
if [[ -z "$SSH_USER" || -z "$SSH_HOST" || -z "$PROJECT_PATH" || -z "$DEPLOY_PATH" || -z "$SERVICE_NAME" ]]; then
    echo "Ошибка: не все обязательные параметры указаны." >&2
    show_help >&2
    exit 1
fi

# ---------- Проверка зависимостей ----------
check_dependencies

# ---------- Основная логика деплоя ----------
main() {
    # Скрываем курсор и гарантируем его восстановление при выходе
    hide_cursor
    trap 'show_cursor; exit' INT TERM EXIT

    local rollback_needed=false

    # Этапы предварительной проверки (при ошибке — выход без отката)
    run_stage "Валидация аргументов" stage_validate_args || exit 1
    run_stage "Проверка подключения к серверу" stage_check_connection || exit 1

    # Создаём worktree
    run_stage "Подготовка worktree" create_worktree || {
        echo "  Не удалось создать worktree, выход." >&2
        exit 1
    }

    # Этапы деплоя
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

    # Откат при ошибке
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

    # Очистка
    run_stage "Очистка worktree" remove_worktree
    
    printf "\r\n"
    
    # Восстанавливаем курсор
    show_cursor
    trap - INT TERM EXIT   # снимаем ловушку, если больше не нужна
}

# Запускаем основную функцию
main