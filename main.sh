#!/usr/bin/env bash

# Enable strict error handling
set -euo pipefail

# Get script directory and set absolute paths
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
LOG_DIR="${SCRIPT_DIR}/logs"

# Import functions
source "${SCRIPT_DIR}/functions/variables.sh"
source "${SCRIPT_DIR}/functions/interrupts.sh"
source "${SCRIPT_DIR}/functions/dependencies.sh"
source "${SCRIPT_DIR}/functions/arguments.sh"
source "${SCRIPT_DIR}/functions/logging.sh"
source "${SCRIPT_DIR}/functions/animations.sh"

source "${SCRIPT_DIR}/functions/publish.sh"
source "${SCRIPT_DIR}/functions/archivate.sh"
source "${SCRIPT_DIR}/functions/upload.sh"
source "${SCRIPT_DIR}/functions/backup.sh"
source "${SCRIPT_DIR}/functions/deploy.sh"

main() {
    init_signals  # Инициализируем обработчики сигналов
    check_dependencies
    parse_arguments "$@"
    init_logging

    read -s -p 'Password: ' password

    echo

    # Проверка подключения по ssh
    (
        progress_wrapper "Validating credentials" \
            "sshpass -p '${password}' ssh -T \
            -o StrictHostKeyChecking=no \
            -o LogLevel=ERROR \
            -p '${port}' \
            '${user}@${host}' \
            \"echo 'Connection successful'\" >> '/dev/null' 2>&1"

        if [ $? -ne 0 ]; then
            echo -e "${FAIL} Invalid credentials or unable to connect to server"
            exit 1
        fi
    ) || exit 1

    echo

    echo -e "${NONE} Deployment parameters:"
    echo -e "  Host: \t ${host}"
    echo -e "  Port: \t ${port}"
    echo -e "  User: \t ${user}"
    echo -e "  App:  \t ${service_name} | ${app_path} | ${project_dir}"

    if [ -n "$environment" ]; then
        echo -e "  Environment: \t ${environment}"
    fi
    
    if [ -n "$rollup_region" ]; then
        echo -e "  Rollup Region: ${rollup_region}"
    fi
    echo 

    publish
    archivate
    upload
    deploy
}

main "$@"
