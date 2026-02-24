#!/usr/bin/env bash

# Backup application
backup() {
    local log_file="${LOG_DIR}/backup.log"

    # Проверяем существование каталога приложения перед созданием бекапа
    if ! sshpass -p "$password" ssh -T \
        -o StrictHostKeyChecking=no \
        -o LogLevel=ERROR \
        -p "$port" \
        "${user}@${host}" \
        "[ -d '$app_path' ]"; then
        
        echo -e "${DONE} Source directory does not exist, skipping backup"
        BACKUP_PATH=""
        return 0
    fi

    local backup_dir="${app_path}_backup_$(date +%Y%m%d%H%M%S)"
    local command="cp -r ${app_path} ${backup_dir}"
    
    (
        progress_wrapper "Creating backup" \
            "sshpass -p '${password}' ssh -T \
            -o StrictHostKeyChecking=no \
            -o LogLevel=ERROR \
            -p '${port}' \
            '${user}@${host}' \
            \"echo ${password} | sudo -S -i -- bash -c '${command[@]}'\" >> '${log_file}' 2>&1"

        if [ $? -ne 0 ]; then
            echo -e "${FAIL} Creating backup failed"
            show_log_error "$log_file" 15
            exit 1
        fi
    ) || exit 1

    BACKUP_PATH=$backup_dir

    echo -e "${DONE} Creating backup completed"
}

# Clear backup
clear() {
    local backup_dir="${1:-}"

    # Если не передан путь к бекапу или он пустой, просто выходим
    if [ -z "$backup_dir" ]; then
        echo -e "${DONE} No backup to clear"
        return 0
    fi

    # Если бекап не существует, тоже выходим
    if ! sshpass -p "$password" ssh -T \
        -o StrictHostKeyChecking=no \
        -o LogLevel=ERROR \
        -p "$port" \
        "${user}@${host}" \
        "[ -d '$backup_dir' ]"; then
        echo -e "${DONE} Backup directory does not exist, nothing to clear"
        return 0
    fi

    local log_file="${LOG_DIR}/backup.log"
    local command="rm -r ${backup_dir}"
    
    (
        progress_wrapper "Clearing backup" \
            "sshpass -p '${password}' ssh -T \
            -o StrictHostKeyChecking=no \
            -o LogLevel=ERROR \
            -p '${port}' \
            '${user}@${host}' \
            \"echo ${password} | sudo -S -i -- bash -c '${command[@]}'\" >> '${log_file}' 2>&1"

        if [ $? -ne 0 ]; then
            echo -e "${FAIL} Clearing backup failed"
            show_log_error "$log_file" 15
            exit 1
        fi
    ) || exit 1

    echo -e "${DONE} Clearing backup completed"
}

# Restore from backup
restore() {
    local backup_path="${1:-}"

    # Если не передан путь к бекапу, выходим с ошибкой
    if [ -z "$backup_path" ]; then
        echo -e "${FAIL} No backup path provided for restore"
        return 1
    fi

    local log_file="${LOG_DIR}/restore.log"
    local command="rm -rf ${app_path} && mv ${backup_path} ${app_path} && systemctl restart ${service_name}"

    (
        progress_wrapper "Restoring from backup" \
            "sshpass -p '${password}' ssh -T \
            -o StrictHostKeyChecking=no \
            -o LogLevel=ERROR \
            -p '${port}' \
            '${user}@${host}' \
            \"echo ${password} | sudo -S -i -- bash -c '${command[@]}'\" >> '${log_file}' 2>&1"

        if [ $? -ne 0 ]; then
            echo -e "${FAIL} Restoring from backup failed"
            show_log_error "$log_file" 15
            exit 1
        fi
    ) || exit 1

    echo -e "${DONE} Restoring from backup completed"
}
