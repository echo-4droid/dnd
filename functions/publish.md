#!/usr/bin/env bash

publish() {
    local log_file="${LOG_DIR}/publish.log"
    
    [ -z "$project_dir" ] && { echo -e "${FAIL} No project directory given"; return 1; }

    # Устанавливаем текущую операцию
    CURRENT_OPERATION="publish"

    local absolute_project_dir="${SCRIPT_DIR}/${project_dir}"

    # Build and publish
    (
        cd "$absolute_project_dir" || { echo -e "${FAIL} Invalid project directory: ${absolute_project_dir}"; exit 1; }
        
        progress_wrapper "Building and publishing project ${project_dir}" \
            "dotnet publish -c Release -r linux-x64 -o bin/publish --self-contained >> '${log_file}' 2>&1"

        if [ $? -ne 0 ]; then
            echo -e "${FAIL} Building and publishing project ${project_dir} failed"
            show_log_error "$log_file" 15
            exit 1
        fi
    ) || exit 1

    CURRENT_OPERATION="none"

    echo -e "${DONE} Building and publishing project ${project_dir} completed"
}
