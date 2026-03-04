#!/usr/bin/env bash
# Environment variables persistence across subshells

ENV_FILE="$HOME/.dnd/.env"

env_init() {
    mkdir -p "$(dirname "$ENV_FILE")"
    : > "$ENV_FILE"
}

env_load() {
    [[ -f "$ENV_FILE" ]] && source "$ENV_FILE"
}

env_close() {
    rm -f "$ENV_FILE"
}
