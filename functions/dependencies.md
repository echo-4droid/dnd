#!/usr/bin/env bash

# Check for required tools
check_dependencies() {
    for tool in "${required_tools[@]}"; do
        if ! command -v "$tool" &> /dev/null; then
            echo -e "${FAIL} $tool is required but not installed"
            exit 1
        fi
    done
}
