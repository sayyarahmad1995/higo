#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."
test -f .env || { echo "Create .env from .env.example first." >&2; exit 1; }
docker compose config -q
# Read only the volume identifier, never display rendered credentials.
source scripts/deployment-settings.sh
volume="$(docker compose config --environment | read_deployment_settings DB_VOLUME)"
docker volume inspect "$volume" >/dev/null
echo "Configured database volume verified."
docker ps --filter "volume=$volume" --format 'table {{.Names}}\t{{.Status}}'
echo "If an old database container is listed, do not start the unified stack yet."
docker compose build core admin frontend
echo "Application images built. Existing containers were not stopped."
