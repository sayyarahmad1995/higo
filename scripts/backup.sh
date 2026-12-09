#!/usr/bin/env bash
# Dedicated development cluster backup; stop application writers first.
set -euo pipefail
umask 077
cd "$(dirname "${BASH_SOURCE[0]}")/.."
[[ $# -eq 0 ]] || { echo "Usage: bash scripts/backup.sh" >&2; exit 2; }
container="$(docker compose ps -q postgres)"
[[ -n "$container" ]] || { echo "PostgreSQL is not running." >&2; exit 1; }
for service in core admin; do
 [[ -z "$(docker compose ps -q --status running "$service")" ]] || { echo "Stop Core and Admin before backup." >&2; exit 1; }
done
base="${BACKUP_DIR:-$HOME/.local/share/platform/backups}"
mkdir -p "$base"
chmod 700 "$base"
bundle="$(mktemp -d "$base/cluster-$(date -u +%Y%m%dT%H%M%SZ)-XXXXXX")"
# Keep failed bundles clearly marked. Never report a partial backup as complete.
touch "$bundle/INCOMPLETE"
docker exec "$container" sh -ec 'printf "%s\n" "$POSTGRES_USER" "$POSTGRES_DB"' > "$bundle/identity"
mapfile -t ids < "$bundle/identity"
[[ ${#ids[@]} -eq 2 && "${ids[0]}" =~ ^[a-z][a-z0-9_]{0,62}$ && "${ids[1]}" =~ ^[a-z][a-z0-9_]{0,62}$ && "${ids[1]}" != postgres && "${ids[1]}" != template0 && "${ids[1]}" != template1 ]] || { echo "Unsupported database identity." >&2; exit 1; }
docker inspect --format '{{.Image}}' "$container" > "$bundle/image-id"
docker inspect --format '{{.Config.Image}}' "$container" > "$bundle/image-ref"
# Includes password hashes. Treat the entire bundle as a credential.
docker exec "$container" sh -ec 'pg_dumpall -U "$POSTGRES_USER" --globals-only' > "$bundle/globals.sql"
docker exec "$container" sh -ec 'pg_dump -U "$POSTGRES_USER" -d "$POSTGRES_DB" --format=custom --create' > "$bundle/database.dump"
docker exec -i "$container" sh -ec 'psql -XAt -v ON_ERROR_STOP=1 -U "$POSTGRES_USER" -d "$POSTGRES_DB"' < scripts/database-inventory.sql > "$bundle/inventory"
docker exec -i "$container" pg_restore -l < "$bundle/database.dump" > "$bundle/archive-list"
# Keep application keys and runtime passwords for recovery, separately protected.
install -m 600 .env "$bundle/deployment.env"
if [[ -f .deployed-revisions ]]; then install -m 600 .deployed-revisions "$bundle/deployed-revisions"; else echo "Missing deployed source revisions." >&2; exit 1; fi
git rev-parse HEAD > "$bundle/deployment-revision"
(cd "$bundle"; sha256sum identity image-id image-ref globals.sql database.dump inventory archive-list deployment.env deployed-revisions deployment-revision > SHA256SUMS)
rm "$bundle/INCOMPLETE"
printf 'Backup created (restore verification still required): %s\n' "$bundle"
