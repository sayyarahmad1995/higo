#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."
source scripts/deployment-settings.sh
[[ "$(printf 'CORE_HTTP_PORT=18080\nADMIN_HTTP_PORT=18090\nDB_HOST_PORT=15433\n' | read_deployment_settings CORE_HTTP_PORT ADMIN_HTTP_PORT DB_HOST_PORT)" == $'18080\n18090\n15433' ]]
for invalid in 0 65536 08080 abc; do
 if printf 'CORE_HTTP_PORT=%s\n' "$invalid" | read_deployment_settings CORE_HTTP_PORT; then exit 1; fi
done
if bash scripts/restore.sh --isolated platform-recovery; then exit 1; fi
echo "Recovery port validation passed."
