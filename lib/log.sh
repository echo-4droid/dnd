#!/usr/bin/env bash
# Logging functions for deployment

LOG_DIR="$HOME/.deploy/logs"
LOG_FILE=""

log_init() {
    mkdir -p "$LOG_DIR"
    LOG_FILE="$LOG_DIR/$(date +%Y%m%d-%H%M%S).log"
    
    cat > "$LOG_FILE" << EOF
# DEPLOY INFO
# Date: $(date '+%Y-%m-%d %H:%M:%S')
# Pipeline: ${PIPELINE:-unknown}
# Command: ${FULL_COMMAND:-unknown}
# Host: ${SSH_HOST:-unknown}
# Service: ${SERVICE_NAME:-unknown}
# Environment: ${ENVIRONMENT:-unknown}
# Region: ${REGION:-unknown}
# --- OUTPUT ---
EOF
}

log_write() {
    echo "$1" >> "$LOG_FILE"
}

log_close() {
    if [[ -n "$LOG_FILE" && -f "$LOG_FILE" ]]; then
        echo "" >> "$LOG_FILE"
        echo "# --- END ---" >> "$LOG_FILE"
        echo "# Exit code: ${1:-0}" >> "$LOG_FILE"
    fi
}
