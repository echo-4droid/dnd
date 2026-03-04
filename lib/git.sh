#!/usr/bin/env bash
# Git worktree functions for deployment

GIT_ROOT=""
WORKTREE_BRANCH=""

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
EOF
}

env_save_backup() {
    cat >> "$ENV_FILE" << EOF
BACKUP_PATH=$(printf '%q' "$BACKUP_PATH")
EOF
}

create_worktree() {
    run_substage "Поиск корня репозитория"
    if ! find_git_root; then
        echo "SUBSTAGE:ERROR: git репозиторий не найден (проверено 3 уровня вверх)"
        exit 1
    fi
    update_progress 20 100

    local source_ref="${SOURCE_BRANCH:-HEAD}"
    if [[ -n "$SOURCE_BRANCH" ]]; then
        run_substage "Проверка существования ветки: $SOURCE_BRANCH"
        if ! git -C "$GIT_ROOT" rev-parse --verify "$SOURCE_BRANCH" &>/dev/null; then
            echo "SUBSTAGE:ERROR: ветка '$SOURCE_BRANCH' не найдена"
            exit 1
        fi
    fi
    update_progress 30 100

    run_substage "Создание временной ветки от $source_ref"
    WORKTREE_BRANCH="deploy/$(date +%Y%m%d%H%M%S)-$RANDOM"
    update_progress 40 100

    run_substage "Подготовка директории worktrees"
    mkdir -p "$HOME/.dnd/worktrees"
    WORKTREE_DIR="$HOME/.dnd/worktrees/${WORKTREE_BRANCH//\//-}"
    update_progress 60 100

    run_substage "Создание worktree: $WORKTREE_BRANCH"
    if ! git -C "$GIT_ROOT" worktree add "$WORKTREE_DIR" -b "$WORKTREE_BRANCH" "$source_ref" >> "$LOG_FILE" 2>&1; then
        echo "SUBSTAGE:ERROR: не удалось создать worktree"
        exit 1
    fi
    env_save_worktree
    update_progress 100 100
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
