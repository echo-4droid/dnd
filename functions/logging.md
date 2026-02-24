#!/usr/bin/env bash

# Initialize logging
init_logging() {
    mkdir -p "$LOG_DIR"
    # Очищаем существующие логи и создаем новые файлы при необходимости
    for log in "${LOG_DIR}/"{publish,archivate,upload,deploy,backup,restore,cleanup}.log
    do
        > "$log"  # Очистка файла (аналог truncate -s 0)
    done
}

# Общая функция для вывода ошибок
show_log_error() {
    local log_file=$1
    local lines=${2:-10} # По умолчанию последние 10 строк
    
    echo -ne "${FAIL} Last ${lines} lines of ${log_file}:\n"
    tail -n $lines "$log_file"
    echo -e "${INFO} Full log available at: ${log_file}"
}
