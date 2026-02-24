#!/usr/bin/env bash

# Обработчик прерывания
handle_interrupt() {
    echo -e "${INFO} Script interrupted by user!"
    
    case $CURRENT_OPERATION in
        "publish")
            if [[ ! -z "$absolute_project_dir" ]]; then
                local log_file="${LOG_DIR}/publish.log"

                (
                    progress_wrapper "Cleaning up publish artifacts" \
                        "if [ -d \"${absolute_project_dir}/bin/publish\" ]; then rm -r \"${absolute_project_dir}/bin/publish\"; fi >> '${log_file}' 2>&1"

                    if [ $? -ne 0 ]; then
                        echo -e "${FAIL} Cleaning up publish artifacts failed"
                        show_log_error "$log_file" 15
                        exit 1
                    fi
                ) || exit 1

                echo -e "${DONE} Cleaning up publish artifacts completed"
            fi
            ;;
        "archivate")
            if [[ ! -z "$absolute_project_dir" ]]; then
                local log_file="${LOG_DIR}/archivate.log"
                
                (
                    progress_wrapper "Cleaning up archive" \
                        "if [ -f \"${absolute_project_dir}/bin/app.zip\" ]; then rm -f \"${absolute_project_dir}/bin/app.zip\"; fi >> '${log_file}' 2>&1"

                    if [ $? -ne 0 ]; then
                        echo -e "${FAIL} Cleaning up archive failed"
                        show_log_error "$log_file" 15
                        exit 1
                    fi
                ) || exit 1

                echo -e "${DONE} Cleaning up archive completed"
            fi
            ;;
        "upload")
            if [[ ! -z "$absolute_project_dir" ]]; then
                local log_file="${LOG_DIR}/archivate.log"
                
                (
                    progress_wrapper "Cleaning up archive" \
                        "if [ -f \"${absolute_project_dir}/bin/app.zip\" ]; then rm -f \"${absolute_project_dir}/bin/app.zip\"; fi >> '${log_file}' 2>&1"

                    if [ $? -ne 0 ]; then
                        echo -e "${FAIL} Cleaning up archive failed"
                        show_log_error "$log_file" 15
                        exit 1
                    fi
                ) || exit 1

                echo -e "${DONE} Cleaning up archive completed"
            fi
            ;;
        "deploy")
            if [[ -n "$BACKUP_PATH" && -n "$SERVICE_NAME" ]]; then
                local log_file="${LOG_DIR}/deploy.log"

                (
                    progress_wrapper "Rolling back deployment" \
                        "restore '{$BACKUP_PATH}' >> '${log_file}' 2>&1"

                    if [ $? -ne 0 ]; then
                        echo -e "${FAIL} Rolling back deployment failed"
                        show_log_error "$log_file" 15
                        exit 1
                    fi
                ) || exit 1

                echo -e "${DONE} Rolling back deployment completed"
            fi
            ;;
    esac

    echo -e "${DONE} Cleanup complete. Exiting."
    exit 1
}

# Инициализация обработчиков сигналов
init_signals() {
    trap handle_interrupt SIGINT SIGTERM
}
