#!/usr/bin/env bash

# Color definitions
NC='\033[0m' # No Color
RED='\033[0;31m'
GREEN='\033[0;32m'
BLUE='\033[1;34m'

NONE="${NC}[none]${NC}"
INFO="${BLUE}[info]${NC}"
DONE="${GREEN}[done]${NC}"
FAIL="${RED}[fail]${NC}"

# Initialize variables
declare user host port password project_dir app_path service_name environment='' rollup_region=''
declare -a required_tools=("dotnet" "zip" "sshpass" "ssh" "scp")
declare -g CURRENT_OPERATION="none"
declare -g BACKUP_PATH=""
declare -g SERVICE_NAME=""
