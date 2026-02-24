#!/usr/bin/env bash

# Upload archive
upload() {
    local log_file="${LOG_DIR}/upload.log"
    local absolute_project_dir="${SCRIPT_DIR}/${project_dir}"
    local archive="${absolute_project_dir}/bin/app.zip"
    
    [ ! -f "$archive" ] && { echo -e "${FAIL} Archive not found: ${archive}"; return 1; }

    CURRENT_OPERATION="upload"

    (
        cd "${absolute_project_dir}/bin/publish" || { echo -e "${FAIL} Publish directory not found"; exit 1; }
        
        progress_wrapper "Uploading archive to ${host}" \
            "sshpass -p '${password}' scp -o StrictHostKeyChecking=no -o LogLevel=ERROR -P '${port}' '${archive}' '${user}@${host}:/home/${user}' >> '${log_file}' 2>&1"

        if [ $? -ne 0 ]; then
            echo -e "${FAIL} Uploading archive to ${host} failed"
            show_log_error "$log_file" 15
            exit 1
        fi
    ) || exit 1
    
    CURRENT_OPERATION="none"

    echo -e "${DONE} Uploading archive to ${host} completed"
}
