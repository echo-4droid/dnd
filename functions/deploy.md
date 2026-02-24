#!/usr/bin/env bash

# Verify service status
verify_service() {
    local attempts=3
    local delay=5

    for ((i=1; i<=attempts; i++)); do
        local status=$(sshpass -p "$password" ssh -T \
            -o StrictHostKeyChecking=no \
            -o LogLevel=ERROR \
            -p "$port" \
            "${user}@${host}" \
            "systemctl is-active ${service_name}")
            
        if [[ "$status" == "active" ]]; then
            return 0
        else
            sleep "$delay"
        fi
    done
    
    return 1
}

# Deploy application
deploy() {
    local log_file="${LOG_DIR}/deploy.log"

    # Устанавливаем текущую операцию
    CURRENT_OPERATION="deploy"
    SERVICE_NAME=$service_name

    # Create backup
    if ! backup; then
        return 1
    fi

    # Set trap for automatic rollback on error
    trap 'echo -e "${FAIL} Deployment failed. Initiating rollback ..."; restore "$BACKUP_PATH"' ERR
    
    local command="systemctl stop ${service_name} || true \
        && mkdir -p ${app_path} \
        && cd ${app_path} \
        && find . -mindepth 1 -delete \
        && unzip -q /home/${user}/app.zip -d ${app_path} \
        && chown -R www-data:www-data ${app_path} \
        && systemctl start ${service_name}"

    # Execute deployment commands
    (
        progress_wrapper "Deploying ${service_name} to ${host}" \
            "sshpass -p '${password}' ssh -T \
            -o StrictHostKeyChecking=no \
            -o LogLevel=ERROR \
            -p '${port}' \
            '${user}@${host}' \
            \"echo ${password} | sudo -S -i -- bash -c '${command[@]}'\" >> '${log_file}' 2>&1"

        if [ $? -ne 0 ]; then
            echo -e "${FAIL} Deploying ${service_name} to ${host} failed"
            show_log_error "$log_file" 15
            exit 1
        fi
    ) || exit 1

    echo -e "${DONE} Deploying ${service_name} to ${host} completed"

    # Verify service status
    if ! progress_wrapper "Verifying ${service_name} status" \
            "verify_service"
    then
        echo -e "${FAIL} Verifying ${service_name} status failed"
        show_log_error "$log_file" 15
        exit 1
    else
        echo -e "${DONE} Verifying ${service_name} status success"
    fi

    # Clear backup
    if ! clear "$BACKUP_PATH"; then
        return 1
    fi

    # Remove trap
    trap - ERR

    SERVICE_NAME=""
    BACKUP_PATH=""
    CURRENT_OPERATION="none"
}
