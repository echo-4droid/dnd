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

create_worktree() {
    run_substage "Поиск корня репозитория"
    if ! find_git_root; then
        echo "SUBSTAGE:ERROR: git репозиторий не найден (проверено 3 уровня вверх)"
        exit 1
    fi
    update_progress 20 100

    run_substage "Создание временной ветки"
    WORKTREE_BRANCH="deploy-$(date +%Y%m%d%H%M%S)-$RANDOM"
    update_progress 40 100

    run_substage "Подготовка директории worktrees"
    mkdir -p "$HOME/.deploy/worktrees"
    WORKTREE_DIR="$HOME/.deploy/worktrees/$(basename "$PROJECT_PATH")-$WORKTREE_BRANCH"
    update_progress 60 100

    run_substage "Создание worktree: $WORKTREE_BRANCH"
    if ! git -C "$GIT_ROOT" worktree add "$WORKTREE_DIR" -b "$WORKTREE_BRANCH" HEAD 2>/dev/null; then
        echo "SUBSTAGE:ERROR: не удалось создать worktree"
        exit 1
    fi
    update_progress 100 100
}

remove_worktree() {
    if [[ -n "$WORKTREE_DIR" && -d "$WORKTREE_DIR" ]]; then
        run_substage "Удаление worktree"
        git -C "$GIT_ROOT" worktree remove "$WORKTREE_DIR" --force 2>/dev/null || true
        
        run_substage "Удаление временной ветки"
        git -C "$GIT_ROOT" branch -D "$WORKTREE_BRANCH" 2>/dev/null || true
    fi
    update_progress 100 100
}
