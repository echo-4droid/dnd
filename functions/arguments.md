#!/usr/bin/env bash

# Argument parsing
parse_arguments() {
    while [ -n "${1:-}" ]; do
        case "$1" in
            -h|--help)
                echo "Usage: $0 -U <user> -H <host> -p <port> -D <project_directory> -d <app_path> -s <service_name> [OPTIONS]"
                echo "Options:"
                echo "  -e <environment>     Specify environment to keep (e.g., testing, staging) and delete others"
                echo "  -r <rollup_region>   Specify rollup region (e.g., EU, CS)"
                exit 0
                ;;
            -U)
                shift
                user="${1:-}"
                ;;
            -H)
                shift
                host="${1:-}"
                ;;
            -p)
                shift
                port="${1:-}"
                ;;
            -D) 
                shift
                project_dir="${1:-}"
                ;;
            -d) 
                shift
                app_path="${1:-}"
                ;;
            -s) 
                shift
                service_name="${1:-}"
                ;;
            -e)
                shift
                environment="${1:-}"
                ;;
            -r)
                shift
                rollup_region="${1:-}"
                ;;
            *)
                echo -e "${FAIL} Invalid option: $1"
                exit 1
                ;;
        esac
        shift
    done

    # Validate required arguments
    if [[ -z "$user" || -z "$host" || -z "$port" || -z "$project_dir" || -z "$app_path" || -z "$service_name" ]]; then
        echo -e "${FAIL} Missing required arguments"
        echo "Usage: $0 -U <user> -H <host> -p <port> -D <project_directory> -d <deploy_directory> -s <service_name>"
        exit 1
    fi
}
