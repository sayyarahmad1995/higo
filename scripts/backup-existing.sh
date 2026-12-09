#!/usr/bin/env bash
# Back up an existing running database and restore into a disposable container.
set -euo pipefail
umask 077
source_container="${1:-higo-shared-db-postgres-1}"
backup_dir="${BACKUP_DIR:-$HOME/.local/share/platform/backups}"
mkdir -p "$backup_dir"
chmod 700 "$backup_dir"
stamp="$(date -u +%Y%m%dT%H%M%SZ)"
dump="$(mktemp "$backup_dir/database-$stamp-XXXXXX")"
verify="platform-restore-check-$(date +%s)-$$"
cleanup() { docker rm -f -v "$verify" >/dev/null 2>&1 || true; }
trap cleanup EXIT
docker exec "$source_container" sh -ec 'pg_dump -U "$POSTGRES_USER" -d "$POSTGRES_DB" -Fc' > "$dump"
test -s "$dump"
docker exec -i "$source_container" pg_restore -l < "$dump" >/dev/null
image="$(docker inspect --format '{{.Image}}' "$source_container")"
docker run -d --name "$verify" --network none -e POSTGRES_HOST_AUTH_METHOD=trust -e POSTGRES_DB=postgres "$image" >/dev/null
for i in $(seq 1 60); do
  if docker exec "$verify" pg_isready -h 127.0.0.1 -U postgres -d postgres >/dev/null 2>&1; then break; fi
  sleep 1
done
docker exec "$verify" pg_isready -h 127.0.0.1 -U postgres -d postgres >/dev/null
docker exec "$verify" createdb -U postgres -T template0 restore_check
docker exec -i "$verify" pg_restore --exit-on-error --no-owner --no-privileges -U postgres -d restore_check < "$dump"
# Compare exact ledger rows and table counts where present. Writes must be
# quiesced for a meaningful comparison; this is an isolated restore only.
sql="SELECT count(*) FROM core.geo_countries; SELECT count(*) FROM core.geo_operational_areas; SELECT count(*) FROM administration.admin_accounts;"
# The ledger is guaranteed by the current central migration contract.
ledger="SELECT version,checksum FROM migration.schema_migrations ORDER BY version"
docker exec "$source_container" sh -ec 'psql -XAt -v ON_ERROR_STOP=1 -U "$POSTGRES_USER" -d "$POSTGRES_DB" -c "$1"' sh "$ledger" > "$dump.ledger"
docker exec "$verify" psql -XAt -v ON_ERROR_STOP=1 -U postgres -d restore_check -c "$ledger" | diff - "$dump.ledger"
docker exec "$source_container" sh -ec 'psql -XAt -v ON_ERROR_STOP=1 -U "$POSTGRES_USER" -d "$POSTGRES_DB" -c "$1"' sh "$sql" > "$dump.counts"
docker exec "$verify" psql -XAt -v ON_ERROR_STOP=1 -U postgres -d restore_check -c "$sql" | diff - "$dump.counts"
sha256sum "$dump" > "$dump.sha256"
printf 'Verified logical data restore: %s\n' "$dump"
printf 'Role ownership and grants are NOT verified; preserve the original volume and separate role/bootstrap configuration.\n'
