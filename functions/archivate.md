#!/usr/bin/env bash

# Archive application
archivate() {
    local log_file="${LOG_DIR}/archivate.log"
    
    [ -z "$project_dir" ] && { echo -e "${FAIL} No project directory given"; return 1; }

    CURRENT_OPERATION="archivate"
    
    local absolute_project_dir="${SCRIPT_DIR}/${project_dir}"

    (
        cd "${absolute_project_dir}/bin/publish" || { echo -e "${FAIL} Publish directory not found"; exit 1; }
        
        # Удаление других конфигураций, если задано конкретное окружение
        if [ -n "$environment" ]; then
            local keep_files=("./appsettings.json" "./appsettings.${environment}.json")

            # Если задан регион, добавляем его в список сохраняемых
            if [ -n "$rollup_region" ]; then
                keep_files+=("./appsettings.${environment}.${rollup_region}.json")
            fi

            # Формируем список файлов для удаления
            local delete_list=$(find . -maxdepth 1 -name "appsettings.*.json" ! -name "appsettings.json")

            for file in $delete_list; do
                local should_keep=false
                for keep in "${keep_files[@]}"; do
                    if [[ "$file" == "$keep" ]]; then
                        should_keep=true
                        break
                    fi
                done

                if [ "$should_keep" = false ]; then
                    rm -f "$file"
                fi
            done

            # Выводим список сохраненных файлов
            echo -e "${DONE} Environment config cleanup completed"
            echo -e "${INFO} Saved config files:"
            for keep_file in "${keep_files[@]}"; do
                if [ -f "$keep_file" ]; then
                    echo -e "  ${GREEN}✓${NC} $keep_file"
                else
                    echo -e "  ${RED}✗${NC} $keep_file (not found)"
                fi
            done
        fi

        progress_wrapper "Archiving application: ${project_dir}" \
            "rm -f ../app.zip && zip -qr ../app.zip . >> '${log_file}' 2>&1"

        if [ $? -ne 0 ]; then
            echo -e "${FAIL} Archiving application: ${project_dir} failed"
            show_log_error "$log_file" 15
            exit 1
        fi
    ) || exit 1

    CURRENT_OPERATION="none"

    echo -e "${DONE} Archiving application: ${project_dir} completed"
}
