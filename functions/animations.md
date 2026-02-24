#!/usr/bin/env bash

# Анимация точек
start_progress_animation() {
    local message="$1"
    local count=0
    local max_dots=3
    local delay=0.5
    
    # Сохраняем позицию курсора
    echo -ne "\033[s"
    
    while true; do
        case $((count % (max_dots + 1))) in
            0) dots="" ;;
            1) dots="." ;;
            2) dots=".." ;;
            3) dots="..."; count=-1 ;;
        esac
        
        # Восстанавливаем позицию и выводим текст
        echo -ne "\033[u${INFO} ${message} ${dots}\033[K"
        ((count++))
        sleep $delay
    done
}

# Запуск и остановка анимации
progress_wrapper() {
    local message="$1"
    local command="$2"
    
    # Запускаем анимацию в фоне
    start_progress_animation "${message}" &
    local anim_pid=$!
    
    # Выполняем команду и сохраняем результат
    eval "$command"
    local result=$?
    
    # Останавливаем анимацию и очищаем строку
    kill $anim_pid 2>/dev/null
    wait $anim_pid 2>/dev/null
    
    # Очищаем строку анимации
    echo -ne "\033[u\033[K"
    
    return $result
}
