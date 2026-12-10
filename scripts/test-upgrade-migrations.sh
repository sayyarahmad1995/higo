#!/usr/bin/env bash
set -euo pipefail
root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
source "$root/scripts/upgrade-migrations.sh"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
repo="$tmp/repo"
git init -q "$repo"
git -C "$repo" config user.name Fixture
git -C "$repo" config user.email fixture@example.invalid
mkdir -p "$repo/internal/database/migrations" "$repo/internal/database/history/admin"
for n in 0001 0002 0003 0004 0005 0012; do printf 'SELECT %s;\n' "$n" > "$repo/internal/database/migrations/${n}_core_fixture.sql"; done
for name in 001_admin_auth.sql 001a_legacy_audit_bridge.sql 002_admin_audit.sql 003_admin_account_provisioning_audit.sql 004_admin_management_audit.sql 005_driver_review_audit.sql; do printf 'SELECT 1;\r\n' > "$repo/internal/database/history/admin/$name"; done
git -C "$repo" add .
git -C "$repo" commit -qm old
old="$(git -C "$repo" rev-parse HEAD)"
migration_manifest "$repo" "$old" "$tmp/old" true
[[ "$(wc -l < "$tmp/old")" -eq 12 ]]
cp "$tmp/old" "$tmp/live"
printf 'SELECT 13;\n' > "$repo/internal/database/migrations/0013_administration_fixture.sql"
git -C "$repo" add .
git -C "$repo" commit -qm next
target="$(git -C "$repo" rev-parse HEAD)"
migration_manifest "$repo" "$target" "$tmp/target" true
[[ "$(wc -l < "$tmp/target")" -eq 13 ]]
validate_migration_history "$tmp/old" "$tmp/target" "$tmp/live"
validate_migration_history "$tmp/old" "$tmp/old" "$tmp/live"
sed '1s/null$/non-null/' "$tmp/live" > "$tmp/bad"
if validate_migration_history "$tmp/old" "$tmp/target" "$tmp/bad"; then exit 1; fi
tail -n +2 "$tmp/live" > "$tmp/bad"
if validate_migration_history "$tmp/old" "$tmp/target" "$tmp/bad"; then exit 1; fi
printf 'changed\n' >> "$repo/internal/database/migrations/0001_core_fixture.sql"
if migration_manifest "$repo" "$target" "$tmp/bad" true; then exit 1; fi
git -C "$repo" add .
git -C "$repo" commit -qm changed
migration_manifest "$repo" HEAD "$tmp/bad" true
if validate_migration_history "$tmp/old" "$tmp/bad" "$tmp/live"; then exit 1; fi
mv "$repo/internal/database/migrations/0013_administration_fixture.sql" "$repo/internal/database/migrations/0014_administration_fixture.sql"
git -C "$repo" add -A
git -C "$repo" commit -qm gap
if migration_manifest "$repo" HEAD "$tmp/bad" true; then exit 1; fi
