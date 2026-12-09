#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."
source scripts/deployment-settings.sh
input=$'DB_PASSWORD=not-for-output\nCORE_REPO_URL=https://github.com/example/core.git\nCORE_REPO_REF=main\nDB_VOLUME=platform_data\nCOMPOSE_PROJECT_NAME=platform\nCORE_SOURCE_DIR=.sources/core\nADMIN_SOURCE_DIR=.sources/admin'
[[ "$(printf '%s\n' "$input" | read_deployment_settings CORE_REPO_URL CORE_REPO_REF DB_VOLUME COMPOSE_PROJECT_NAME)" == $'https://github.com/example/core.git\nmain\nplatform_data\nplatform' ]]
if printf 'DB_VOLUME=bad name\n' | read_deployment_settings DB_VOLUME; then exit 1; fi
if printf 'CORE_REPO_URL=https://token@github.com/example/core.git\n' | read_deployment_settings CORE_REPO_URL; then exit 1; fi
if printf 'DB_VOLUME=a\nDB_VOLUME=b\n' | read_deployment_settings DB_VOLUME; then exit 1; fi
if printf 'CORE_REPO_REF=--help\n' | read_deployment_settings CORE_REPO_REF; then exit 1; fi
if printf 'DB_PASSWORD=secret\n' | read_deployment_settings DB_PASSWORD; then exit 1; fi
if printf 'DB_VOLUME=\n' | read_deployment_settings DB_VOLUME; then exit 1; fi
echo "Deployment settings tests passed."
