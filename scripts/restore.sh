#!/usr/bin/env bash
# Replacement-host recovery only. Never overwrite an existing stack or volume.
set -euo pipefail
umask 077
cd "$(dirname "${BASH_SOURCE[0]}")/.."
source scripts/source-ref.sh
source scripts/deployment-settings.sh
source scripts/managed-source.sh
source scripts/restore-volume.sh
isolated=false
if [[ $# -eq 7 && "$1" == --isolated ]]; then
 isolated=true
 test_project="$2"; test_volume="$3"; test_core_port="$4"; test_admin_port="$5"; test_db_port="$6"
 shift 6
fi
[[ $# -eq 1 ]] || { echo "Usage: bash scripts/restore.sh [--isolated PROJECT VOLUME CORE_PORT ADMIN_PORT DB_PORT] BACKUP_DIRECTORY" >&2; exit 2; }
bundle="$(realpath "$1")"
[[ ! -e "$bundle/INCOMPLETE" && -f "$bundle/SHA256SUMS" ]] || { echo "Incomplete backup." >&2; exit 1; }
# Require every expected file to be covered by the manifest.
for file in identity image-id image-ref globals.sql database.dump inventory archive-list deployment.env deployed-revisions deployment-revision; do
 [[ -f "$bundle/$file" && ! -L "$bundle/$file" ]] || exit 1
 grep -Eq "^[a-f0-9]{64}  $file$" "$bundle/SHA256SUMS" || exit 1
done
(cd "$bundle"; sha256sum --check --strict SHA256SUMS)
[[ ! -e .env && ! -L .env && ! -e .deployed-revisions && ! -L .deployed-revisions ]] || { echo "Existing deployment configuration; use a fresh checkout on a replacement host." >&2; exit 1; }
# Reject ambient Compose and application configuration overrides.
while IFS= read -r key; do
 case "$key" in COMPOSE_*|DB_*|CORE_*|ADMIN_*|OTP_KEY|DOCUMENT_ENCRYPTION_KEY|GEO_*|GEOGRAPHY_ENABLED|MAPS_BROWSER_KEY|REVIEW_*) echo "Unset exported configuration override: $key" >&2; exit 1;; esac
done < <(compgen -e)
mapfile -t ids < "$bundle/identity"
[[ ${#ids[@]} -eq 2 ]] || exit 1
admin="${ids[0]}"; db="${ids[1]}"
[[ "$admin" =~ ^[a-z][a-z0-9_]{0,62}$ && "$db" =~ ^[a-z][a-z0-9_]{0,62}$ && "$db" != postgres && "$db" != template0 && "$db" != template1 ]] || exit 1
mapfile -t revisions < "$bundle/deployed-revisions"
[[ ${#revisions[@]} -eq 2 && "${revisions[0]}" =~ ^CORE_RESOLVED_COMMIT=([a-f0-9]{40})$ ]] || { echo "Invalid recorded Core revision." >&2; exit 1; }
core_ref="${BASH_REMATCH[1]}"
[[ "${revisions[1]}" =~ ^ADMIN_RESOLVED_COMMIT=([a-f0-9]{40})$ ]] || { echo "Invalid recorded Admin revision." >&2; exit 1; }
admin_ref="${BASH_REMATCH[1]}"
[[ ! -e .upgrade-state && ! -L .upgrade-state ]] || { echo "Unresolved upgrade state." >&2; exit 1; }
mkdir .deploy.lock || { echo "Deployment lock exists." >&2; exit 1; }
trap 'rm -f .deploy.lock/revisions .deploy.lock/recovery.env; rmdir .deploy.lock' EXIT
# Validate backup configuration before installing it locally.
settings="$(docker compose --env-file "$bundle/deployment.env" config --environment | read_deployment_settings CORE_REPO_URL ADMIN_REPO_URL DB_VOLUME COMPOSE_PROJECT_NAME CORE_SOURCE_DIR ADMIN_SOURCE_DIR CORE_HTTP_PORT ADMIN_HTTP_PORT DB_HOST_PORT)"
mapfile -t cfg <<< "$settings"
[[ ${#cfg[@]} -eq 9 ]] || exit 1
volume="${cfg[2]}"; project="${cfg[3]}"
install -m 600 "$bundle/deployment.env" .deploy.lock/recovery.env
if "$isolated"; then
 [[ "$test_project" =~ ^[a-z0-9][a-z0-9_-]*$ && "$test_volume" =~ ^[a-z0-9][a-z0-9_-]*$ ]] || { echo "Invalid isolated resource name." >&2; exit 1; }
 [[ "$test_project" != "$project" && "$test_volume" != "$volume" ]] || { echo "Isolated recovery requires different project and volume." >&2; exit 1; }
 for port in "$test_core_port" "$test_admin_port" "$test_db_port"; do
  [[ "$port" =~ ^[1-9][0-9]{0,4}$ ]] && (( port >= 1024 && port <= 65535 )) || { echo "Invalid isolated port." >&2; exit 1; }
  [[ "$port" != "${cfg[6]}" && "$port" != "${cfg[7]}" && "$port" != "${cfg[8]}" ]] || { echo "Isolated port overlaps original deployment." >&2; exit 1; }
 done
 [[ "$test_core_port" != "$test_admin_port" && "$test_core_port" != "$test_db_port" && "$test_admin_port" != "$test_db_port" ]] || { echo "Isolated ports must differ." >&2; exit 1; }
 project="$test_project"; volume="$test_volume"
 printf '\nCOMPOSE_PROJECT_NAME=%s\nDB_VOLUME=%s\nCORE_HTTP_PORT=%s\nADMIN_HTTP_PORT=%s\nDB_HOST_PORT=%s\n' "$project" "$volume" "$test_core_port" "$test_admin_port" "$test_db_port" >> .deploy.lock/recovery.env
fi
# Use a private copy; the original backup remains immutable.
printf '\nCORE_REPO_REF=%s\nADMIN_REPO_REF=%s\n' "$core_ref" "$admin_ref" >> .deploy.lock/recovery.env
docker compose --env-file .deploy.lock/recovery.env config -q
# Reject existing project networks and volumes, including the socket volume.
[[ -z "$(docker network ls -q --filter "label=com.docker.compose.project=$project")" && -z "$(docker volume ls -q --filter "label=com.docker.compose.project=$project")" ]] || { echo "Project resources already exist; refusing recovery." >&2; exit 1; }
if docker volume inspect "$volume" >/dev/null 2>&1; then echo "Database volume already exists; refusing recovery." >&2; exit 1; fi
[[ -z "$(docker ps -aq --filter "label=com.docker.compose.project=$project")" ]] || { echo "Project containers already exist; refusing recovery." >&2; exit 1; }
# Check source image content against the reviewed Compose image.
ref="$(docker compose --env-file .deploy.lock/recovery.env config --images postgres)"
[[ "$ref" =~ @sha256:[a-f0-9]{64}$ ]] || exit 1
docker pull "$ref"
image="$(docker image inspect --format '{{.Id}}' "$ref")"
[[ "$image" == "$(cat "$bundle/image-id")" ]] || { echo "Recorded database image differs from current Compose image; manual compatible recovery required." >&2; exit 1; }
[[ ! -L .sources ]] || exit 1
mkdir -p .sources
fetch_source core "${cfg[0]}" "$core_ref"
fetch_source admin "${cfg[1]}" "$admin_ref"
cmp "$bundle/deployed-revisions" .deploy.lock/revisions
install -m 600 .deploy.lock/recovery.env .env
docker compose config -q
docker compose --profile tools build core admin frontend migrate
# Recheck immediately before creation; never remove a failed recovery volume.
if docker volume inspect "$volume" >/dev/null 2>&1; then echo "Database volume appeared; refusing recovery." >&2; exit 1; fi
marker="recovery-$(date +%s)-$$-$RANDOM"
docker volume create --label "platform.recovery=$marker" "$volume" >/dev/null
[[ "$(docker volume inspect --format '{{index .Labels "platform.recovery"}}' "$volume")" == "$marker" ]] || exit 1
restore_new_volume "$bundle" "$volume" "$image" "$admin" "$db"
docker compose up -d --no-build --wait postgres
# Confirm the restored administrator password and database identity via TCP.
docker compose exec -T postgres sh -ec 'test "$POSTGRES_USER" = "$1"; test "$POSTGRES_DB" = "$2"; PGPASSWORD="$POSTGRES_PASSWORD" psql -XAt -h 127.0.0.1 -U "$POSTGRES_USER" -d "$POSTGRES_DB" -v ON_ERROR_STOP=1 -c "SELECT 1" >/dev/null' sh "$admin" "$db"
# Never run migrations or bootstrap a new application administrator during recovery.
docker compose up -d --no-build --wait
docker compose ps
mv .deploy.lock/revisions .deployed-revisions
if "$isolated"; then
 echo "Isolated recovery completed. Test only the alternate ports; do not direct live traffic to this copy."
else
 echo "Recovery completed. Verify authenticated application operations before cutover."
fi
