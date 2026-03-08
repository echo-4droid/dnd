#!/usr/bin/env bash
# UI functions for progress display

hide_cursor() {
    stty -echoctl 2>/dev/null || true
    printf '\033[?25l'
}

show_cursor() {
    stty echoctl 2>/dev/null || true
    printf '\033[?25h'
}

readonly GREEN=$'\033[0;32m'
readonly RED=$'\033[0;31m'
readonly NC=$'\033[0m'
readonly SPINNER_CHARS=('⠋' '⠙' '⠹' '⠸' '⠼' '⠴' '⠦' '⠧' '⠇' '⠏')

draw_progress_bar() {
    local percent=$1
    local width=20
    local filled
    if (( percent >= 100 )); then
        filled=$width
    else
        filled=$(( percent * width / 100 ))
    fi
    local empty=$(( width - filled ))
    local bar=""
    for ((i=0; i<filled; i++)); do bar+="█"; done
    for ((i=0; i<empty; i++)); do bar+="░"; done
    printf "%s %3d%%" "$bar" "$percent"
}

INTERRUPTED=false
STAGE_INTERRUPTED=false

run_stage() {
    local stage_name="$1"
    local stage_func="$2"
    
    local _raw_trap=$(trap -p INT)
    local saved_int_handler="${_raw_trap#trap -- \'}"
    saved_int_handler="${saved_int_handler%\'*}"
    
    STAGE_INTERRUPTED=false
    trap 'STAGE_INTERRUPTED=true' INT

    local pipe_dir=$(mktemp -d)
    local pipe="$pipe_dir/output"
    mkfifo "$pipe"

    (
        trap 'exit 130' INT
        update_progress() {
            local current=$1
            local total=$2
            local percent=$(( current * 100 / total ))
            echo "PROGRESS:$percent"
        }
        run_substage() {
            local message="$1"
            echo "SUBSTAGE:$message"
        }
        $stage_func
    ) > "$pipe" &
    local task_pid=$!

    exec 3< "$pipe"

    local substages_count=0
    local current_progress=0
    local interrupted_shown=false
    local i=0
    local last_progress=""
    local substages_buffer=()

    spinner_char="${SPINNER_CHARS[0]}"
    progress_bar=$(draw_progress_bar 0)
    printf "%s %s %s\n" "$spinner_char" "$stage_name" "$progress_bar"

    while true; do
        if $STAGE_INTERRUPTED && ! $interrupted_shown; then
            printf "  ${RED}• Прервано пользователем${NC}\n"
            ((substages_count++))
            interrupted_shown=true
        fi
        
        if ! kill -0 "$task_pid" 2>/dev/null; then
            while read -t 0.01 -r line <&3 2>/dev/null; do
                case "$line" in
                    PROGRESS:*) last_progress="${line#PROGRESS:}" ;;
                    SUBSTAGE:ERROR:*)
                        printf "  ${RED}• %s${NC}\n\r" "${line#SUBSTAGE:ERROR:}"
                        ((substages_count++))
                        ;;
                    SUBSTAGE:*)
                        printf "  • %s\n\r" "${line#SUBSTAGE:}"
                        ((substages_count++))
                        ;;
                    *)
                        printf "  %s\n\r" "$line"
                        ((substages_count++))
                        ;;
                esac
            done
            if [[ -n "$last_progress" ]]; then
                current_progress="$last_progress"
            fi
            break
        fi

        last_progress=""
        substages_buffer=()
        
        while read -t 0.01 -r line <&3 2>/dev/null; do
            case "$line" in
                PROGRESS:*) last_progress="${line#PROGRESS:}" ;;
                SUBSTAGE:ERROR:*) substages_buffer+=("$line") ;;
                SUBSTAGE:*) substages_buffer+=("$line") ;;
                *) substages_buffer+=("$line") ;;
            esac
        done
        
        for line in "${substages_buffer[@]}"; do
            case "$line" in
                SUBSTAGE:ERROR:*)
                    printf "  ${RED}• %s${NC}\n\r" "${line#SUBSTAGE:ERROR:}"
                    ((substages_count++))
                    ;;
                SUBSTAGE:*)
                    printf "  • %s\n\r" "${line#SUBSTAGE:}"
                    ((substages_count++))
                    ;;
                *)
                    printf "  %s\n\r" "$line"
                    ((substages_count++))
                    ;;
            esac
        done
        
        if [[ -n "$last_progress" ]]; then
            current_progress="$last_progress"
        fi

        if [[ $substages_count -ge 0 ]]; then
            printf "\033[%dA" "$((substages_count + 1))"
        fi
        printf "\r"
        spinner_char="${SPINNER_CHARS[$i]}"
        progress_bar=$(draw_progress_bar "$current_progress")
        printf "%s %s %s" "$spinner_char" "$stage_name" "$progress_bar"
        printf "\033[K"
        if [[ $substages_count -ge 0 ]]; then
            printf "\033[%dB" "$((substages_count + 1))"
        fi
        printf "\r"

        i=$(( (i + 1) % ${#SPINNER_CHARS[@]} ))
        sleep 0.1
    done

    exec 3<&-
    wait "$task_pid"
    local exit_code=$?
    
    if [[ -n "$saved_int_handler" ]]; then
        trap "$saved_int_handler" INT
    else
        trap - INT
    fi

    if [[ $exit_code -eq 130 ]]; then
        INTERRUPTED=true
        if ! $interrupted_shown; then
            printf "  ${RED}• Прервано пользователем${NC}\n"
            ((substages_count++))
        fi
        result_symbol="${RED}✗${NC}"
    elif [[ $exit_code -eq 0 ]]; then
        result_symbol="${GREEN}✓${NC}"
    else
        result_symbol="${RED}✗${NC}"
    fi

    printf "\033[%dA" "$((substages_count + 1))"
    printf "\r"
    
    if [[ $exit_code -eq 0 ]]; then
        printf "%s %s" "$result_symbol" "$stage_name"
        printf "\033[J"
        printf "\n"
    else
        progress_bar=$(draw_progress_bar "$current_progress")
        printf "%s %s %s" "$result_symbol" "$stage_name" "$progress_bar"
        printf "\033[K"
        printf "\033[%dB" "$((substages_count + 1))"
    fi
    printf "\r"

    rm -rf "$pipe_dir"
    return $exit_code
}