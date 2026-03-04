#!/usr/bin/env bash
# Logs command implementation

LOG_DIR="$HOME/.dnd/logs"

show_logs_help() {
    cat <<EOF
Использование: dnd logs [OPTIONS]

Options:
  --last             Show last log file
  --list             List all log files with metadata
  --clear            Delete all log files
  -h, --help         Show this help

Examples:
  dnd logs --last
  dnd logs --list
  dnd logs --clear
EOF
}

run_logs() {
    case "${1:-}" in
        --last)
            logs_last
            ;;
        --list)
            logs_list
            ;;
        --clear)
            logs_clear
            ;;
        -h|--help)
            show_logs_help
            ;;
        *)
            echo "Error: unknown option '${1:-}'" >&2
            show_logs_help >&2
            exit 1
            ;;
    esac
}

logs_list() {
    if [[ ! -d "$LOG_DIR" ]]; then
        echo "No logs directory found: $LOG_DIR"
        exit 0
    fi
    
    local log_files=($(ls -t "$LOG_DIR"/*.log 2>/dev/null))
    
    if [[ ${#log_files[@]} -eq 0 ]]; then
        echo "No log files found in $LOG_DIR"
        exit 0
    fi
    
    echo "Log files in $LOG_DIR:"
    echo ""
    printf "  %-17s %-8s %-16s %-10s %-12s %s\n" "Date/Time" "Pipeline" "Host" "Service" "Environment" "File"
    echo "  $(printf '%.0s-' {1..17}) $(printf '%.0s-' {1..8}) $(printf '%.0s-' {1..16}) $(printf '%.0s-' {1..10}) $(printf '%.0s-' {1..12}) $(printf '%.0s-' {1..17})"
    
    for log_file in "${log_files[@]}"; do
        local date pipeline host service environment filename
        filename=$(basename "$log_file")
        
        date=$(grep "^# Date:" "$log_file" 2>/dev/null | cut -d: -f2- | xargs)
        pipeline=$(grep "^# Pipeline:" "$log_file" 2>/dev/null | cut -d: -f2- | xargs)
        host=$(grep "^# Host:" "$log_file" 2>/dev/null | cut -d: -f2- | xargs)
        service=$(grep "^# Service:" "$log_file" 2>/dev/null | cut -d: -f2- | xargs)
        environment=$(grep "^# Environment:" "$log_file" 2>/dev/null | cut -d: -f2- | xargs)
        
        date=$(echo "$date" | cut -c1-16)
        [[ -z "$pipeline" ]] && pipeline="-"
        [[ -z "$host" ]] && host="-"
        [[ -z "$service" ]] && service="-"
        [[ -z "$environment" ]] && environment="-"
        
        printf "  %-17s %-8s %-16s %-10s %-12s %s\n" "$date" "$pipeline" "$host" "$service" "$environment" "$filename"
    done
    
    echo ""
    echo "Total: ${#log_files[@]} log files"
}

logs_last() {
    if [[ ! -d "$LOG_DIR" ]]; then
        echo "No logs directory found: $LOG_DIR" >&2
        exit 1
    fi
    
    local last_log=$(ls -t "$LOG_DIR"/*.log 2>/dev/null | head -1)
    
    if [[ -z "$last_log" ]]; then
        echo "No log files found" >&2
        exit 1
    fi
    
    cat "$last_log"
}

logs_clear() {
    if [[ ! -d "$LOG_DIR" ]]; then
        echo "No logs directory found: $LOG_DIR"
        exit 0
    fi
    
    local count=$(find "$LOG_DIR" -name "*.log" -type f | wc -l)
    
    if [[ $count -eq 0 ]]; then
        echo "No log files to delete"
        exit 0
    fi
    
    rm -f "$LOG_DIR"/*.log
    echo "Deleted $count log file(s)"
}
