#!/usr/bin/env bash
# Full path against synthetic Git repositories and the real deployment Compose
# contract. Run ONLY on a disposable CI runner. No private source access.
set -euo pipefail
umask 077
cd "$(dirname "${BASH_SOURCE[0]}")/.."
[[ "${CI:-}" == true && "${GITHUB_ACTIONS:-}" == true && -n "${RUNNER_TEMP:-}" ]] || { echo "CI-only fixture" >&2; exit 1; }
[[ ! -e .env && ! -e .sources && ! -e .deployed-revisions && ! -e .upgrade-state ]] || exit 1
source scripts/upgrade-migrations.sh
tmp="$(mktemp -d "$RUNNER_TEMP/upgrade-fixture-XXXXXXXX")"
project="upgrade-ci-${GITHUB_RUN_ID}-${GITHUB_RUN_ATTEMPT}"
volume="${project}_data"
fixture=tests/upgrade-fixture
export GIT_CONFIG_GLOBAL="$tmp/gitconfig"
export BACKUP_DIR="$tmp/backups"
cleanup() {
 # This project and external volume were created by this fixture only.
 if [[ -f .env ]]; then docker compose -p "$project" down --volumes || true; fi
 if [[ "$created_volume" == true ]]; then docker volume rm "$volume" || true; fi
}
created_volume=false
trap cleanup EXIT
[[ -z "$(docker ps -aq --filter "label=com.docker.compose.project=$project")" ]] || exit 1
if docker volume inspect "$volume" >/dev/null 2>&1; then exit 1; fi
for name in core admin; do
 git init -q "$tmp/$name"
 git -C "$tmp/$name" config user.name Fixture
 git -C "$tmp/$name" config user.email fixture@example.invalid
 git config --global "url.file://$tmp/$name.insteadOf" "https://fixture.invalid/$name"
 cp "$fixture/server.go" "$tmp/$name/server.go"
 printf 'v1\n' > "$tmp/$name/version"
 printf '.git\n' > "$tmp/$name/.dockerignore"
done
cp "$fixture/core.Dockerfile" "$tmp/core/Dockerfile"
cp "$fixture/migrate.sh" "$tmp/core/migrate.sh"
mkdir -p "$tmp/core/internal/database/migrations" "$tmp/core/internal/database/history/admin"
for n in 0001 0002 0003 0004 0005 0012; do printf 'SELECT %s;\n' "$n" > "$tmp/core/internal/database/migrations/${n}_core_fixture.sql"; done
for name in 001_admin_auth.sql 001a_legacy_audit_bridge.sql 002_admin_audit.sql 003_admin_account_provisioning_audit.sql 004_admin_management_audit.sql 005_driver_review_audit.sql; do printf 'SELECT 1;\n' > "$tmp/core/internal/database/history/admin/$name"; done
commit_core_plan() {
 git -C "$tmp/core" add .
 git -C "$tmp/core" commit -qm "$1"
 migration_manifest "$tmp/core" HEAD "$tmp/core/plan" true
 git -C "$tmp/core" add plan
 if ! git -C "$tmp/core" diff --cached --quiet; then git -C "$tmp/core" commit -qm plan; fi
}
commit_core_plan old
old_core="$(git -C "$tmp/core" rev-parse HEAD)"
cp "$fixture/admin.Dockerfile" "$tmp/admin/Dockerfile"
mkdir "$tmp/admin/frontend"
cp "$fixture/frontend.Dockerfile" "$tmp/admin/frontend/Dockerfile"
cp "$fixture/frontend.conf" "$tmp/admin/frontend/default.conf"
printf 'fixture v1\n' > "$tmp/admin/frontend/index.html"
git -C "$tmp/admin" add .
git -C "$tmp/admin" commit -qm old
old_admin="$(git -C "$tmp/admin" rev-parse HEAD)"
printf 'v2\n' > "$tmp/core/version"
printf 'SELECT 13;\n' > "$tmp/core/internal/database/migrations/0013_administration_fixture.sql"
commit_core_plan candidate
new_core="$(git -C "$tmp/core" rev-parse HEAD)"
printf 'v2\n' > "$tmp/admin/version"
printf 'fixture v2\n' > "$tmp/admin/frontend/index.html"
git -C "$tmp/admin" add .
git -C "$tmp/admin" commit -qm candidate
new_admin="$(git -C "$tmp/admin" rev-parse HEAD)"
# A reviewed descendant that fails image build must leave the live stack intact.
git -C "$tmp/core" checkout -qb build-failure
printf 'INVALID_DOCKERFILE_INSTRUCTION\n' > "$tmp/core/Dockerfile"
git -C "$tmp/core" add .
git -C "$tmp/core" commit -qm broken-build
broken_core="$(git -C "$tmp/core" rev-parse HEAD)"
git -C "$tmp/core" checkout -q --detach "$new_core"
git -C "$tmp/core" checkout -qb migration-failure
# Commit an actual fixture database write before returning failure, to verify
# that the orchestrator does not assume all migration work rolled back.
cat > "$tmp/core/migrate.sh" <<'FAIL'
#!/bin/sh
set -eu
PGPASSWORD="$DB_PASSWORD" psql -X -v ON_ERROR_STOP=1 -h "$DB_HOST" -U "$DB_USER" -d "$DB_NAME" -c "INSERT INTO core.example VALUES (2,'partial-migration')"
exit 42
FAIL
git -C "$tmp/core" add .
git -C "$tmp/core" commit -qm broken-migration
failed_core="$(git -C "$tmp/core" rev-parse HEAD)"
cp .env.example .env
cat >> .env <<ENV
COMPOSE_PROJECT_NAME=$project
CORE_REPO_URL=https://fixture.invalid/core
CORE_REPO_REF=$old_core
ADMIN_REPO_URL=https://fixture.invalid/admin
ADMIN_REPO_REF=$old_admin
DB_VOLUME=$volume
DB_NAME=upgrade_ci
DB_USER=postgres
DB_PASSWORD=fixture-postgres
DB_CORE_USER=upgrade_core
DB_CORE_PASSWORD=fixture-core
DB_ADMIN_USER=upgrade_admin
DB_ADMIN_PASSWORD=fixture-admin
OTP_KEY=fixture-only
CORE_HTTP_PORT=18080
ADMIN_HTTP_PORT=18090
DB_HOST_PORT=15433
ENV
# Fresh fixture install creates the external volume; the cleanup trap is scoped
# to this unique CI project and is never used by the operator upgrade script.
created_volume=true
bash scripts/deploy.sh
# Prove the fixture's static file is readable by the independent Nginx worker
# before running upgrade; a private host umask must not break public assets.
curl -fsS http://127.0.0.1:18090/ | grep -x 'fixture v1'
cp .deployed-revisions "$tmp/old-revisions"
cp .env "$tmp/original-env"
postgres_id="$(docker compose ps -q postgres)"
snapshot() { docker compose ps -q | sort; }
snapshot > "$tmp/old-containers"
for service in core admin frontend; do docker compose ps -q "$service" > "$tmp/old-$service-id"; done
reject_unchanged() {
 if bash scripts/upgrade.sh --external-writers-stopped "$@" > "$tmp/rejected.log" 2>&1; then echo "Unexpected upgrade success" >&2; exit 1; fi
 cmp "$tmp/old-revisions" .deployed-revisions
 cmp "$tmp/old-containers" <(snapshot)
 [[ ! -e .upgrade-state ]]
}
reject_unchanged "$project" "$old_core" "$old_admin"
reject_unchanged other-project "$new_core" "$new_admin"
touch .sources/core/untracked
reject_unchanged "$project" "$new_core" "$new_admin"
rm .sources/core/untracked
mkdir .deploy.lock
reject_unchanged "$project" "$new_core" "$new_admin"
[[ -d .deploy.lock ]]
rmdir .deploy.lock
reject_unchanged "$project" "$broken_core" "$new_admin"
grep -F 'INVALID_DOCKERFILE_INSTRUCTION' "$tmp/rejected.log" || { cat "$tmp/rejected.log"; exit 1; }
# Real compatibility rejection: corrupt just the fixture ledger, then restore
# the exact original value before proceeding. No application upgrade occurred.
checksum="$(docker compose exec -T postgres psql -XAt -U postgres -d upgrade_ci -c 'SELECT checksum FROM migration.schema_migrations WHERE version=1')"
docker compose exec -T postgres psql -X -v ON_ERROR_STOP=1 -U postgres -d upgrade_ci -c "UPDATE migration.schema_migrations SET checksum='bad' WHERE version=1"
reject_unchanged "$project" "$new_core" "$new_admin"
grep -F 'Migration compatibility failed' "$tmp/rejected.log"
docker compose exec -T postgres psql -X -v ON_ERROR_STOP=1 -U postgres -d upgrade_ci -c "UPDATE migration.schema_migrations SET checksum='$checksum' WHERE version=1"
bash scripts/upgrade.sh --external-writers-stopped "$project" "$new_core" "$new_admin"
printf 'CORE_RESOLVED_COMMIT=%s\nADMIN_RESOLVED_COMMIT=%s\n' "$new_core" "$new_admin" > "$tmp/new-revisions"
cmp "$tmp/new-revisions" .deployed-revisions
cmp "$tmp/original-env" .env
for service in core admin frontend; do
 [[ "$(docker compose ps -q "$service")" != "$(cat "$tmp/old-$service-id")" ]]
done
[[ "$(docker compose ps -q postgres)" == "$postgres_id" ]]
[[ "$(git -C .sources/core rev-parse HEAD)" == "$new_core" && "$(git -C .sources/admin rev-parse HEAD)" == "$new_admin" ]]
[[ ! -e .upgrade-state && ! -e .deploy.lock ]]
docker compose exec -T postgres psql -XAt -U postgres -d upgrade_ci -c 'SELECT count(*) FROM migration.schema_migrations' | grep -x 13
docker compose exec -T core sh -ec 'PGPASSWORD="$DB_CORE_PASSWORD" psql -XAt -h postgres -U "$DB_CORE_USER" -d "$DB_NAME" -c "SELECT value FROM core.example WHERE id=1"' | grep -x fixture-preserved
docker compose exec -T admin sh -ec 'PGPASSWORD="$DB_ADMIN_PASSWORD" psql -XAt -h postgres -U "$DB_ADMIN_USER" -d "$DB_NAME" -c "SELECT name FROM administration.admin_accounts WHERE id=1"' | grep -x fixture-admin
if docker compose exec -T core sh -ec 'PGPASSWORD=wrong psql -XAt -h postgres -U "$DB_CORE_USER" -d "$DB_NAME" -c "SELECT 1"' > "$tmp/auth-error" 2>&1; then exit 1; fi
grep -F 'password authentication failed' "$tmp/auth-error"
curl -fsS http://127.0.0.1:18080/api/v1/version | grep -x v2
curl -fsS http://127.0.0.1:18090/api/version | grep -x v2
curl -fsS http://127.0.0.1:18090/ | grep -x 'fixture v2'
mapfile -t completed < <(find .upgrade-stage -path '*/execution/phase' -type f)
[[ ${#completed[@]} -eq 1 && "$(cat "${completed[0]}")" == complete ]]
backup_path="$(cat "$(dirname "${completed[0]}")/backup-path")"
cmp "$tmp/old-revisions" "$backup_path/deployed-revisions"
[[ -f "$backup_path/SHA256SUMS" && ! -e "$backup_path/INCOMPLETE" ]]
# Targeted Admin-only revision: no migrator or Core/gateway/PostgreSQL restart.
printf 'v3\n' > "$tmp/admin/version"
printf 'fixture v3\n' > "$tmp/admin/frontend/index.html"
git -C "$tmp/admin" add .
git -C "$tmp/admin" commit -qm admin-only
target_admin="$(git -C "$tmp/admin" rev-parse HEAD)"
for service in core gateway postgres admin frontend; do docker compose ps -q "$service" > "$tmp/target-before-$service"; done
docker compose exec -T postgres psql -XAt -U postgres -d upgrade_ci -c 'SELECT row_to_json(m)::text FROM migration.schema_migrations m ORDER BY version' > "$tmp/ledger-before"
snapshot > "$tmp/target-before"
if bash scripts/update-app.sh core "$new_core"; then exit 1; fi
if bash scripts/update-app.sh admin "$new_admin"; then exit 1; fi
cmp "$tmp/target-before" <(snapshot)
cmp "$tmp/new-revisions" .deployed-revisions
bash scripts/update-app.sh admin "$target_admin"
for service in core gateway postgres; do [[ "$(docker compose ps -q "$service")" == "$(cat "$tmp/target-before-$service")" ]]; done
for service in admin frontend; do [[ "$(docker compose ps -q "$service")" != "$(cat "$tmp/target-before-$service")" ]]; done
cmp "$tmp/ledger-before" <(docker compose exec -T postgres psql -XAt -U postgres -d upgrade_ci -c 'SELECT row_to_json(m)::text FROM migration.schema_migrations m ORDER BY version')
cmp "$tmp/original-env" .env
curl -fsS http://127.0.0.1:18080/api/v1/version | grep -x v2
curl -fsS http://127.0.0.1:18090/api/version | grep -x v3
curl -fsS http://127.0.0.1:18090/ | grep -x 'fixture v3'
[[ ! -e .upgrade-state && ! -e .deploy.lock ]]
[[ "$(git -C .sources/admin rev-parse HEAD)" == "$target_admin" ]]
new_admin="$target_admin"
printf 'CORE_RESOLVED_COMMIT=%s\nADMIN_RESOLVED_COMMIT=%s\n' "$new_core" "$new_admin" > "$tmp/new-revisions"
cmp "$tmp/new-revisions" .deployed-revisions
# Actual partially committed migration failure. No candidate start, no old
# application restart, no revision promotion, no storage deletion.
if bash scripts/upgrade.sh --external-writers-stopped "$project" "$failed_core" "$new_admin"; then exit 1; fi
[[ "$(cat .upgrade-state/phase)" == migration-started ]]
cmp "$tmp/new-revisions" .deployed-revisions
[[ "$(docker compose ps -q postgres)" == "$postgres_id" ]]
for service in core gateway admin frontend; do [[ -z "$(docker compose ps -q --status running "$service")" ]]; done
docker compose exec -T postgres psql -XAt -U postgres -d upgrade_ci -c 'SELECT value FROM core.example WHERE id=2' | grep -x partial-migration
[[ -f "$(cat .upgrade-state/backup-path)/SHA256SUMS" ]]
if bash scripts/upgrade.sh --external-writers-stopped "$project" "$failed_core" "$new_admin"; then exit 1; fi
[[ "$(cat .upgrade-state/phase)" == migration-started ]]
