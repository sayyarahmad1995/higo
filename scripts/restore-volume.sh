#!/usr/bin/env bash
# Shared internal helper: caller must own a newly created, empty volume.
# Never pass an existing application volume.
restore_new_volume() (
 set -euo pipefail
 umask 077
 local bundle="$1" volume="$2" image="$3" admin="$4" db="$5"
 local verify filtered actual password cid
 verify="platform-recovery-$(date +%s)-$$-$RANDOM"
 filtered="$(mktemp)"
 actual="$(mktemp)"
 cid=""
 trap 'rm -f "$filtered" "$actual"; if [[ -n "$cid" ]]; then docker rm -f "$cid" >/dev/null 2>&1 || true; fi' EXIT
 # Use normal SCRAM host authentication, not the isolated verifier's trust mode.
 # The temporary bootstrap password is replaced by the archived role verifier.
 password="$(od -An -N32 -tx1 /dev/urandom | tr -d ' \n')"
 cid="$(POSTGRES_PASSWORD="$password" docker run -d --name "$verify" --network none -e POSTGRES_PASSWORD -e POSTGRES_HOST_AUTH_METHOD=scram-sha-256 -e POSTGRES_USER="$admin" -e POSTGRES_DB=postgres --mount "type=volume,source=$volume,target=/var/lib/postgresql/data" "$image")"
 unset password
 for i in $(seq 1 90); do
  if docker exec "$cid" pg_isready -h 127.0.0.1 -U "$admin" -d postgres >/dev/null 2>&1; then break; fi
  sleep 1
 done
 docker exec "$cid" pg_isready -h 127.0.0.1 -U "$admin" -d postgres >/dev/null
 awk -v role="$admin" '
  $0 == "CREATE ROLE " role ";" || $0 == "CREATE ROLE \"" role "\";" { count++; next }
  { print }
  END { if (count != 1) exit 1 }
 ' "$bundle/globals.sql" > "$filtered"
 docker exec -i "$cid" psql -X -v ON_ERROR_STOP=1 -U "$admin" -d postgres < "$filtered" >/dev/null
 docker exec -i "$cid" pg_restore --exit-on-error --create -U "$admin" -d postgres < "$bundle/database.dump"
 docker exec -i "$cid" psql -XAt -v ON_ERROR_STOP=1 -U "$admin" -d "$db" < scripts/database-inventory.sql > "$actual"
 diff -u "$bundle/inventory" "$actual"
 # initdb may add loopback trust entries ahead of the appended host rule.
 # Replace the entire HBA policy in this dedicated, newly restored cluster.
 # Local socket access is retained for container-local maintenance only.
 docker exec -i -u postgres "$cid" sh -ec 'umask 077; cat > "$PGDATA/pg_hba.conf.recovery"; mv "$PGDATA/pg_hba.conf.recovery" "$PGDATA/pg_hba.conf"' <<'HBA'
local all all trust
host all all 0.0.0.0/0 scram-sha-256
host all all ::/0 scram-sha-256
HBA
 docker exec "$cid" psql -XAt -v ON_ERROR_STOP=1 -U "$admin" -d "$db" -c "SELECT count(*) FROM pg_hba_file_rules WHERE error IS NOT NULL" | grep -x 0 >/dev/null
 docker stop "$cid" >/dev/null
 docker rm "$cid" >/dev/null
 cid=""
 echo "Restored and verified new database volume."
)
