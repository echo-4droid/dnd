#!/usr/bin/env bash
# Deploy command implementation

source "$SCRIPT_DIR/lib/log.sh"
source "$SCRIPT_DIR/lib/ui.sh"
source "$SCRIPT_DIR/lib/git.sh"
source "$SCRIPT_DIR/lib/pipelines/net.sh"
source "$SCRIPT_DIR/lib/env.sh"

show_deploy_help() {
    cat <<EOF
Использование: dnd deploy [OPTIONS]

Pipeline options:
  --net              Deploy .NET application

.NET pipeline options:
  -U USER            SSH user (required)
  -H HOST            SSH host (required)
  -p PORT            SSH port (default: 22)
  -i PATH            SSH private key (prompts for its passphrase if encrypted)
  -D PATH            Local project path (default: current directory)
  -d PATH            Remote deploy path (required)
  -s NAME            Systemd service name (required)
  -e ENV             Environment and MSBuild DeploymentEnvironment
  -r REGION          Region for configuration
  -b, --branch NAME  Source branch for deployment (default: HEAD)
  --no-backup        Skip backup and automatic rollback

Other options:
  -h, --help         Show this help
  -v, --version      Show version

Examples:
  dnd deploy --net -U admin -H example.com -p 22 -i ~/.ssh/id_ed25519 \\
      -D MyApp -d /opt/myapp -s myapp -e production -r EU

  dnd deploy --net -U admin -H example.com \\
      -d /opt/myapp -s myapp --branch develop --no-backup
EOF
}

run_deploy() {
    if [[ "${1:-}" == "-h" || "${1:-}" == "--help" ]]; then
        show_deploy_help
        exit 0
    fi
    
    if [[ "${1:-}" == "-v" || "${1:-}" == "--version" ]]; then
        echo "dnd version $SCRIPT_VERSION"
        exit 0
    fi
    
    local pipeline=""
    
    if [[ "${1:-}" == "--net" ]]; then
        pipeline="net"
        shift
    fi
    
    if [[ -z "$pipeline" ]]; then
        echo "Error: pipeline not specified. Use --net for .NET deployment." >&2
        echo "Run 'dnd deploy --help' for more information." >&2
        exit 1
    fi
    
    FULL_COMMAND="dnd deploy --net $*"
    
    local backup_enabled=true
    while getopts "U:H:p:i:D:d:s:e:r:b:hv-:" opt; do
        case "$opt" in
            U) SSH_USER="$OPTARG" ;;
            H) SSH_HOST="$OPTARG" ;;
            p) SSH_PORT="$OPTARG" ;;
            i) set_ssh_key "$OPTARG" || exit 1 ;;
            D) PROJECT_PATH="$OPTARG" ;;
            d) DEPLOY_PATH="$OPTARG" ;;
            s) SERVICE_NAME="$OPTARG" ;;
            e) ENVIRONMENT="$OPTARG" ;;
            r) REGION="$OPTARG" ;;
            b) SOURCE_BRANCH="$OPTARG" ;;
            h) show_deploy_help; exit 0 ;;
            v) echo "dnd version $SCRIPT_VERSION"; exit 0 ;;
            -)
                case "$OPTARG" in
                    no-backup) backup_enabled=false ;;
                    branch)
                        if [[ -z "${!OPTIND}" || "${!OPTIND}" == -* ]]; then
                            echo "Error: --branch requires a branch name." >&2
                            exit 1
                        fi
                        SOURCE_BRANCH="${!OPTIND}"
                        ((OPTIND++))
                        ;;
                    help) show_deploy_help; exit 0 ;;
                    version) echo "dnd version $SCRIPT_VERSION"; exit 0 ;;
                    *) echo "Error: unknown option --$OPTARG" >&2; exit 1 ;;
                esac
                ;;
            ?) show_deploy_help >&2; exit 1 ;;
        esac
    done
    
    PROJECT_PATH="${PROJECT_PATH:-.}"
    SSH_PORT="${SSH_PORT:-22}"
    
    if [[ -z "$SSH_USER" || -z "$SSH_HOST" || -z "$DEPLOY_PATH" || -z "$SERVICE_NAME" ]]; then
        echo "Error: missing required parameters." >&2
        show_deploy_help >&2
        exit 1
    fi
    
    check_dependencies dotnet script tar gzip pv ping

    local deploy_failed=false
    CLEANUP_SERVER=false
    BACKUP_PATH=""
    WORKTREE_DIR=""
    
    PIPELINE="$pipeline"
    log_init
    env_init
    trap 'handle_exit' EXIT
    init_ssh || exit 1
    
    hide_cursor
    trap 'handle_interrupt' INT TERM
    
    run_stage_with_log "Валидация аргументов" stage_validate_args || exit 1
    run_stage_with_log "Проверка подключения к серверу" stage_check_connection || exit 1
    
    run_stage_with_log "Подготовка worktree" create_worktree || {
        echo "  Не удалось создать worktree, выход." >&2
        exit 1
    }
    
    run_stage_with_log "Сборка" stage_build || deploy_failed=true
    if $INTERRUPTED; then handle_interrupt; fi
    if ! $deploy_failed; then
        run_stage_with_log "Архивация" stage_archive || deploy_failed=true
    fi
    if $INTERRUPTED; then handle_interrupt; fi
    if ! $deploy_failed; then
        run_stage_with_log "Загрузка на сервер" stage_upload || deploy_failed=true
        CLEANUP_SERVER=true
    fi
    if $INTERRUPTED; then handle_interrupt; fi
    if ! $deploy_failed && $backup_enabled; then
        run_stage_with_log "Бэкап текущей версии" stage_backup || deploy_failed=true
    fi
    if $INTERRUPTED; then handle_interrupt; fi
    if ! $deploy_failed; then
        run_stage_with_log "Деплой" stage_deploy || deploy_failed=true
    fi
    if $INTERRUPTED; then handle_interrupt; fi
    if ! $deploy_failed; then
        run_stage_with_log "Проверка" stage_verify || deploy_failed=true
    fi
    if $INTERRUPTED; then handle_interrupt; fi
    
    if $deploy_failed; then
        echo
        if ! $backup_enabled; then
            echo "  Деплой не удался. Автоматический откат отключён (--no-backup)." >&2
            exit 1
        fi

        echo "  Обнаружена ошибка, запускается откат..."
        run_stage_with_log "Откат" stage_rollback || {
            echo "  Критическая ошибка при откате! Требуется ручное вмешательство." >&2
            exit 1
        }
        echo "  Откат выполнен. Деплой не удался."
        exit 1
    fi
    
    run_stage_with_log "Очистка worktree" remove_worktree
    
    printf "\r\n"
}

handle_interrupt() {
    show_cursor
    printf "\n"
    
    if $backup_enabled && [[ -n "$BACKUP_PATH" ]]; then
        run_cleanup_stage "rollback"
    elif $CLEANUP_SERVER; then
        run_cleanup_stage "server"
    fi
    
    run_cleanup_stage "local"
    exit 130
}

handle_exit() {
    local exit_code=$?
    stop_ssh_agent
    show_cursor
    if [[ $exit_code -ne 0 && $exit_code -ne 130 ]]; then
        env_load
        if [[ -n "$WORKTREE_DIR" && -d "$WORKTREE_DIR" ]]; then
            cleanup_local_silent
        fi
    fi
    log_close $exit_code
    env_close
}

run_cleanup_stage() {
    local type="$1"
    local stage_name
    
    case "$type" in
        "rollback")
            stage_name="Откат"
            run_stage "$stage_name" cleanup_rollback || true
            ;;
        "server")
            stage_name="Очистка сервера"
            run_stage "$stage_name" cleanup_server || true
            ;;
        "local")
            stage_name="Очистка"
            run_stage "$stage_name" cleanup_local || true
            ;;
    esac
}

cleanup_local_silent() {
    if [[ -z "$WORKTREE_DIR" ]]; then
        env_load
    fi
    
    [[ -z "$GIT_ROOT" ]] && find_git_root
    
    git -C "$GIT_ROOT" worktree remove "$WORKTREE_DIR" --force >> "$LOG_FILE" 2>&1 || rm -rf "$WORKTREE_DIR"
    git -C "$GIT_ROOT" branch -D "$WORKTREE_BRANCH" >> "$LOG_FILE" 2>&1 || true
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
