#!/usr/bin/env bash
# Fresh install only. Credentials are handled by Git's existing SSH agent or
# credential helper. Do not source .env: it is Compose data, not shell code.
set -euo pipefail
umask 077
cd "$(dirname "${BASH_SOURCE[0]}")/.."
source scripts/source-ref.sh
source scripts/deployment-settings.sh
[[ $# -eq 0 ]] || { echo "Usage: bash scripts/deploy.sh" >&2; exit 2; }
[[ -f .env && ! -L .env ]] || { echo "Create .env from .env.example first." >&2; exit 1; }
[[ ! -e .upgrade-state && ! -L .upgrade-state ]] || { echo "Unresolved upgrade state." >&2; exit 1; }
mkdir .deploy.lock || { echo "Deployment lock exists; verify no installer is running." >&2; exit 1; }
trap 'rm -f .deploy.lock/revisions; rmdir .deploy.lock' EXIT
# Parse via Compose itself, using its environment output without displaying it.
# Only nonsecret source/project settings are passed out of the parser.
settings="$(docker compose config --environment | read_deployment_settings CORE_REPO_URL CORE_REPO_REF ADMIN_REPO_URL ADMIN_REPO_REF DB_VOLUME COMPOSE_PROJECT_NAME CORE_SOURCE_DIR ADMIN_SOURCE_DIR)"
mapfile -t cfg <<< "$settings"
[[ ${#cfg[@]} -eq 8 ]] || exit 1
volume="${cfg[4]}"
project="${cfg[5]}"
# Do not take over a preexisting volume or stack. This is a fresh installer,
# not an upgrade or recovery command.
if docker volume inspect "$volume" >/dev/null 2>&1; then
 echo "Database volume already exists; refusing fresh install." >&2; exit 1
fi
if [[ -n "$(docker ps -aq --filter "label=com.docker.compose.project=$project")" ]]; then
 echo "Project containers already exist; refusing fresh install." >&2; exit 1
fi
[[ ! -L .sources ]] || { echo "Invalid source directory" >&2; exit 1; }
mkdir -p .sources
source scripts/managed-source.sh
fetch_source core "${cfg[0]}" "${cfg[1]}"
fetch_source admin "${cfg[2]}" "${cfg[3]}"
docker compose config -q
# Build before creating database storage; failures here leave no database.
docker compose --profile tools build core admin frontend migrate
docker volume create "$volume" >/dev/null
docker compose up -d --no-build --wait postgres
docker compose --profile tools run --rm --no-deps migrate
docker compose up -d --no-build --wait
docker compose ps
mv .deploy.lock/revisions .deployed-revisions
echo "Platform started. Create the initial administrator interactively (see README)."
