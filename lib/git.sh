#!/usr/bin/env bash
# Git worktree functions for deployment

GIT_ROOT=""
WORKTREE_BRANCH=""

run_worktree_progress() {
    local worktree_dir="$1"
    local branch="$2"
    local source_ref="$3"
    
    log_write "[GIT] worktree add $worktree_dir -b $branch $source_ref"
    
    local git_cmd="git -C '$GIT_ROOT' worktree add '$worktree_dir' -b '$branch' '$source_ref'"
    
    while IFS= read -r line; do
        echo "$line" >> "$LOG_FILE"
        if [[ "$line" =~ Updating\ files:[[:space:]]+([0-9]+)% ]]; then
            local pct=${BASH_REMATCH[1]}
            update_progress $((10 + pct * 90 / 100)) 100
        fi
    done < <(stdbuf -oL script -qf /dev/null -c "$git_cmd" 2>&1 | stdbuf -oL tr '\r' '\n')
    
    return $?
}

find_git_root() {
    local dir="${PROJECT_PATH:-$(pwd)}"
    local levels=0
    
    if [[ -d "$dir" ]]; then
        dir="$(cd "$dir" && pwd)"
    fi
    
    while [[ $levels -le 3 ]]; do
        if [[ -e "$dir/.git" ]]; then
            GIT_ROOT="$dir"
            return 0
        fi
        [[ "$dir" == "/" ]] && break
        dir="$(dirname "$dir")"
        ((levels++))
    done
    return 1
}

env_save_worktree() {
    cat > "$ENV_FILE" << EOF
GIT_ROOT=$(printf '%q' "$GIT_ROOT")
WORKTREE_DIR=$(printf '%q' "$WORKTREE_DIR")
WORKTREE_BRANCH=$(printf '%q' "$WORKTREE_BRANCH")
PROJECT_REL_PATH=$(printf '%q' "$PROJECT_REL_PATH")
EOF
}

env_save_backup() {
    cat >> "$ENV_FILE" << EOF
BACKUP_PATH=$(printf '%q' "$BACKUP_PATH")
EOF
}

env_save_project_count() {
    cat >> "$ENV_FILE" << EOF
TOTAL_PROJECTS=$1
EOF
}

create_worktree() {
    run_substage "Поиск корня репозитория"
    if ! find_git_root; then
        echo "SUBSTAGE:ERROR: git репозиторий не найден (проверено 3 уровня вверх)"
        exit 1
    fi
    
    run_substage "Вычисление относительного пути проекта"
    local abs_project_path
    abs_project_path=$(cd "$PROJECT_PATH" 2>/dev/null && pwd)
    PROJECT_REL_PATH="${abs_project_path#$GIT_ROOT/}"
    if [[ "$PROJECT_REL_PATH" == "$abs_project_path" ]]; then
        PROJECT_REL_PATH="."
    fi
    update_progress 2 100

    local source_ref="${SOURCE_BRANCH:-HEAD}"
    if [[ -n "$SOURCE_BRANCH" ]]; then
        run_substage "Проверка существования ветки: $SOURCE_BRANCH"
        if ! git -C "$GIT_ROOT" rev-parse --verify "$SOURCE_BRANCH" &>/dev/null; then
            echo "SUBSTAGE:ERROR: ветка '$SOURCE_BRANCH' не найдена"
            exit 1
        fi
    fi
    update_progress 4 100

    run_substage "Создание временной ветки от $source_ref"
    WORKTREE_BRANCH="deploy/$(date +%Y%m%d%H%M%S)-$RANDOM"
    update_progress 6 100

    run_substage "Подготовка директории worktrees"
    mkdir -p "$HOME/.dnd/worktrees"
    WORKTREE_DIR="$HOME/.dnd/worktrees/${WORKTREE_BRANCH//\//-}"
    update_progress 10 100

    run_substage "Создание worktree: $WORKTREE_BRANCH"
    if ! run_worktree_progress "$WORKTREE_DIR" "$WORKTREE_BRANCH" "$source_ref"; then
        echo "SUBSTAGE:ERROR: не удалось создать worktree"
        exit 1
    fi
    env_save_worktree
}

remove_worktree() {
    if [[ -z "$WORKTREE_DIR" ]]; then
        env_load
    fi
    
    if [[ -z "$GIT_ROOT" ]]; then
        find_git_root || return 1
    fi
    
    if [[ -n "$WORKTREE_DIR" && -d "$WORKTREE_DIR" ]]; then
        run_substage "Удаление worktree"
        git -C "$GIT_ROOT" worktree remove "$WORKTREE_DIR" --force >> "$LOG_FILE" 2>&1 || true
        
        run_substage "Удаление временной ветки"
        git -C "$GIT_ROOT" branch -D "$WORKTREE_BRANCH" >> "$LOG_FILE" 2>&1 || true
    fi
    update_progress 100 100
}
