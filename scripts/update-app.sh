#!/usr/bin/env bash
# Reviewed Admin-only update; no migration, database or Core changes.
set -euo pipefail
umask 077
cd "$(dirname "${BASH_SOURCE[0]}")/.."
source scripts/upgrade-preparation.sh
source scripts/upgrade-actions.sh
source scripts/upgrade-execution.sh
[[ $# -eq 2 && "$1" == admin && "$2" =~ ^[a-f0-9]{40}$ ]] || die "Usage: bash scripts/update-app.sh admin ADMIN_SHA (Core changes require upgrade.sh)"
[[ -f .deployed-revisions && ! -L .deployed-revisions ]] || die "Missing deployment revisions"
mapfile -t requested < .deployed-revisions
[[ ${#requested[@]} -eq 2 && "${requested[0]}" =~ ^CORE_RESOLVED_COMMIT=([a-f0-9]{40})$ ]] || die "Invalid Core revision"
unchanged_core="${BASH_REMATCH[1]}"
project="$(docker compose -f compose.yaml config --environment | read_deployment_settings COMPOSE_PROJECT_NAME)"
upgrade_validate_request "$project" "$unchanged_core" "$2"
# Reuse the durable failure journal. Only stop Admin services on failure.
stop_upgrade_writers() { "${compose[@]}" stop frontend admin; }
install_upgrade_traps
mkdir .deploy.lock || die "Deployment lock exists"
lock_owned=true
upgrade_preflight
[[ "$core_old" == "$core_target" ]] || die "Core revision changed while acquiring lock"
[[ ! -L .upgrade-stage ]] || die "Unsafe staging directory"
mkdir -p .upgrade-stage
stage="$(mktemp -d .upgrade-stage/admin-XXXXXXXXXXXX)"
tag="${stage##*/}"
upgrade_snapshot > "$stage/running-containers"
sha256sum .env compose.yaml config/gateway.conf > "$stage/config-checksums"
git rev-parse HEAD > "$stage/tooling-revision"
cp .deployed-revisions "$stage/previous-revisions"
printf 'CORE_RESOLVED_COMMIT=%s\nADMIN_RESOLVED_COMMIT=%s\n' "$core_old" "$admin_target" > "$stage/target-revisions"
git init -q "$stage/admin"
git -C "$stage/admin" remote add origin "${cfg[1]}"
commit="$(fetch_commit "$stage/admin" "$admin_target")"
[[ "$commit" == "$admin_target" ]] || die "Candidate SHA mismatch"
if ! git -C "$stage/admin" cat-file -e "$admin_old^{commit}" 2>/dev/null; then fetch_commit "$stage/admin" "$admin_old" >/dev/null; fi
git -C "$stage/admin" merge-base --is-ancestor "$admin_old" "$admin_target" || die "Candidate is not a descendant: admin"
git -C "$stage/admin" -c core.hooksPath=/dev/null -c core.autocrlf=false checkout --detach "$commit"
cat > "$stage/compose.candidate.yaml" <<EOF
services:
  admin:
    image: platform-upgrade/admin:$tag
    build:
      context: $stage/admin
  frontend:
    image: platform-upgrade/frontend:$tag
    build:
      context: $stage/admin/frontend
EOF
for service in admin frontend; do
 if docker image inspect "platform-upgrade/$service:$tag" >/dev/null 2>&1; then die "Candidate image tag already exists"; fi
done
docker compose -f compose.yaml -f "$stage/compose.candidate.yaml" -p "$project" build admin frontend
for service in admin frontend; do
 image="$(docker image inspect --format '{{.Id}}' "platform-upgrade/$service:$tag")"
 [[ "$image" =~ ^sha256:[a-f0-9]{64}$ ]] || die "Missing candidate image"
 candidate_images[$service]="$image"
 printf '%s=%s\n' "$service" "$image" >> "$stage/image-ids"
done
cmp -s .deployed-revisions "$stage/previous-revisions" || die "Deployment changed during build"
[[ "$(git rev-parse HEAD)" == "$(cat "$stage/tooling-revision")" ]] || die "Tooling changed during build"
upgrade_preflight
cmp -s "$stage/running-containers" <(upgrade_snapshot) || die "Running deployment changed during build"
sha256sum --check --status "$stage/config-checksums" || die "Configuration changed during build"
[[ "$(git -C "$stage/admin" rev-parse HEAD)" == "$admin_target" ]] && upgrade_git_clean "$stage/admin" || die "Candidate source changed"
for service in admin frontend; do
 [[ "$(docker image inspect --format '{{.Id}}' "platform-upgrade/$service:$tag")" == "${candidate_images[$service]}" ]] || die "Candidate tag changed"
 old_tag="platform-upgrade/previous-$service:$tag"
 if docker image inspect "$old_tag" >/dev/null 2>&1; then die "Previous image tag already exists"; fi
 docker image tag "${running_images[$service]}" "$old_tag"
done
mkdir "$state"
execution_owned=true
printf '%s\n' "$project" > "$state/project"
printf '%s\n' "$stage" > "$state/stage"
printf 'admin-only\n' > "$state/mode"
cp "$stage/previous-revisions" "$stage/target-revisions" "$stage/running-containers" "$stage/image-ids" "$stage/config-checksums" "$state/"
printf '%s\n' "$volume" > "$state/database-volume"
sync -f .
record_upgrade_phase admin-activation-started
stop_upgrade_writers
upgrade_managed_sources
for service in admin frontend; do
 [[ "$(docker image inspect --format '{{.Id}}' "${runtime_tags[$service]}")" == "${running_images[$service]}" ]] || die "Old tag changed"
 docker image tag "${candidate_images[$service]}" "${runtime_tags[$service]}"
done
mv .sources/admin "$stage/previous-admin"
mv "$stage/admin" .sources/admin
sync -f .
for service in admin frontend; do
 "${compose[@]}" up -d --force-recreate --no-build --pull never --no-deps --wait --wait-timeout 120 "$service"
done
assert_upgrade_database
for service in core gateway postgres; do
 id="$("${compose[@]}" ps -q "$service")"
 [[ "$id" == "${running_ids[$service]}" && "$(docker inspect --format '{{.Image}}' "$id")" == "${running_images[$service]}" && "$(docker inspect --format '{{.State.Health.Status}}' "$id")" == healthy ]] || die "Untargeted container changed: $service"
done
[[ "$(git -C .sources/core rev-parse HEAD)" == "$core_old" && "$(git -C .sources/admin rev-parse HEAD)" == "$admin_target" ]] || die "Source promotion mismatch"
sha256sum --check --status "$stage/config-checksums" || die "Configuration changed"
for service in admin frontend; do
 id="$("${compose[@]}" ps -q "$service")"
 [[ "$id" =~ ^[a-f0-9]{64}$ && "$id" != "${running_ids[$service]}" && "$(docker inspect --format '{{.Image}}' "$id")" == "${candidate_images[$service]}" && "$(docker inspect --format '{{.State.Health.Status}}' "$id")" == healthy ]] || die "Candidate verification failed: $service"
done
upgrade_http_status "$id" http://127.0.0.1/api/health 200
upgrade_http_status "$id" http://127.0.0.1/ 200
upgrade_http_status "$id" http://127.0.0.1/api/auth/me 401
record_upgrade_phase recording-revisions
install -m 600 "$state/target-revisions" "$state/new-revisions"
mv -f "$state/new-revisions" .deployed-revisions
sync -f .
record_upgrade_phase complete
mv "$state" "$stage/execution"
sync -f .
echo "Admin update completed; Core, gateway, database and migration history untouched. Authenticated browser acceptance is still required."
