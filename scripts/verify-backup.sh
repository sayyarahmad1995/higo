#!/usr/bin/env bash
# Restore into an isolated disposable cluster, never an existing database.
set -euo pipefail
umask 077
cd "$(dirname "${BASH_SOURCE[0]}")/.."
[[ $# -eq 1 ]] || { echo "Usage: bash scripts/verify-backup.sh BACKUP_DIRECTORY" >&2; exit 2; }
bundle="$(realpath "$1")"
[[ ! -e "$bundle/INCOMPLETE" && -f "$bundle/SHA256SUMS" ]] || { echo "Incomplete backup." >&2; exit 1; }
(cd "$bundle"; sha256sum --check --strict SHA256SUMS)
mapfile -t ids < "$bundle/identity"
[[ ${#ids[@]} -eq 2 ]] || exit 1
admin="${ids[0]}"
db="${ids[1]}"
[[ "$admin" =~ ^[a-z][a-z0-9_]{0,62}$ && "$db" =~ ^[a-z][a-z0-9_]{0,62}$ ]] || exit 1
# Initialize with the original administrator so template extension ownership
# matches the original cluster. Skip exactly its duplicate CREATE ROLE.
[[ "$db" != postgres && "$db" != template0 && "$db" != template1 ]] || { echo "Reserved database name; manual recovery required." >&2; exit 1; }
verify="platform-full-restore-$(date +%s)-$$"
bundle_filtered="$(mktemp)"
verify_id=""
actual=""
cleanup() {
 rm -f "$bundle_filtered"
 if [[ -n "$actual" ]]; then rm -f "$actual"; fi
 if [[ -n "$verify_id" ]]; then docker rm -f -v "$verify_id" >/dev/null 2>&1 || true; fi
}
trap cleanup EXIT
image="$(cat "$bundle/image-id")"
if ! docker image inspect "$image" >/dev/null 2>&1; then
 ref="$(cat "$bundle/image-ref")"
 [[ "$ref" =~ @sha256:[a-f0-9]{64}$ ]] || { echo "Original image absent; immutable image reference required." >&2; exit 1; }
 docker pull "$ref"
 [[ "$(docker image inspect --format '{{.Id}}' "$ref")" == "$image" ]] || { echo "Database image mismatch." >&2; exit 1; }
fi
verify_id="$(docker run -d --name "$verify" --network none -e POSTGRES_HOST_AUTH_METHOD=trust -e POSTGRES_USER="$admin" -e POSTGRES_DB=postgres "$image")"
[[ "$verify_id" =~ ^[a-f0-9]{64}$ ]] || exit 1
for i in $(seq 1 90); do
 if docker exec "$verify_id" pg_isready -h 127.0.0.1 -U "$admin" -d postgres >/dev/null 2>&1; then break; fi
 sleep 1
done
docker exec "$verify_id" pg_isready -h 127.0.0.1 -U "$admin" -d postgres >/dev/null
# The PostGIS image may create extensions in its initial database; restore
# the archive's own CREATE DATABASE from template0 instead.
awk -v role="$admin" '
 $0 == "CREATE ROLE " role ";" || $0 == "CREATE ROLE \"" role "\";" { count++; next }
 { print }
 END { if (count != 1) exit 1 }
' "$bundle/globals.sql" > "$bundle_filtered"
docker exec -i "$verify_id" psql -X -v ON_ERROR_STOP=1 -U "$admin" -d postgres < "$bundle_filtered" >/dev/null
docker exec -i "$verify_id" pg_restore --exit-on-error --create -U "$admin" -d postgres < "$bundle/database.dump"
# Compare original inventory entries without ownership or ACL normalization.
actual="$(mktemp)"
docker exec -i "$verify_id" psql -XAt -v ON_ERROR_STOP=1 -U "$admin" -d "$db" < scripts/database-inventory.sql > "$actual"
diff -u "$bundle/inventory" "$actual"
printf 'Verified isolated restore including roles, memberships, object ownership, grants, extensions and migration ledger.\n'
