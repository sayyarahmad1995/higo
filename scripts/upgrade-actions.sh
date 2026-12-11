#!/usr/bin/env bash
# Operations used by the durable upgrade sequence.
stop_upgrade_writers() {
 "${compose[@]}" stop frontend gateway admin core
}
assert_upgrade_database() {
 local id
 id="$("${compose[@]}" ps -q postgres)"
 [[ "$id" == "${running_ids[postgres]}" ]] || die "PostgreSQL container changed"
 [[ "$(docker inspect --format '{{.State.Health.Status}}' "$id")" == healthy && "$(docker inspect --format '{{.Image}}' "$id")" == "${running_images[postgres]}" ]] || die "PostgreSQL image or health changed"
 [[ "$(docker inspect --format '{{range .Mounts}}{{if eq .Destination "/var/lib/postgresql/data"}}{{.Name}}{{end}}{{end}}' "$id")" == "$volume" ]] || die "PostgreSQL volume changed"
}
assert_upgrade_quiescent() {
 assert_upgrade_database
 [[ "$(docker ps -q --no-trunc --filter "label=com.docker.compose.project=$project")" == "${running_ids[postgres]}" ]] || die "Unexpected running project containers during downtime"
 [[ "$(upgrade_db_read "SELECT count(*) FROM pg_stat_activity WHERE backend_type='client backend' AND pid<>pg_backend_pid()")" == 0 ]] || die "External database clients still connected"
 sha256sum --check --status "$stage/config-checksums" || die "Configuration changed"
}
retain_upgrade_images() {
 local service old_tag
 for service in core migrate admin frontend; do
  old_tag="platform-upgrade/previous-$service:$tag"
  if docker image inspect "$old_tag" >/dev/null 2>&1; then die "Previous image tag already exists"; fi
  docker image tag "${running_images[$service]}" "$old_tag"
 done
}
make_verified_upgrade_backup() {
 local -a bundles
 COMPOSE_FILE=compose.yaml COMPOSE_PROJECT_NAME="$project" BACKUP_DIR="$backup_root" bash scripts/backup.sh --pre-upgrade
 shopt -s nullglob
 bundles=("$backup_root"/cluster-*)
 shopt -u nullglob
 [[ ${#bundles[@]} -eq 1 && -d "${bundles[0]}" && ! -L "${bundles[0]}" ]] || die "Expected exactly one new backup bundle"
 printf '%s\n' "${bundles[0]}" > "$state/backup-path"
 sync -f "$state"
 cmp -s "${bundles[0]}/deployed-revisions" "$state/previous-revisions" || die "Backup source provenance mismatch"
 cmp -s "${bundles[0]}/deployment.env" .env || die "Backup configuration mismatch"
 [[ "$(cat "${bundles[0]}/image-id")" == "${running_images[postgres]}" ]] || die "Backup database image mismatch"
 bash scripts/verify-backup.sh "${bundles[0]}"
}
migrate_upgrade_candidate() {
 assert_upgrade_quiescent
 docker compose -f compose.yaml -f "$stage/compose.candidate.yaml" -p "$project" --profile tools run --rm --no-deps --pull never -T -e "HIGO_RELEASE_REF=$core_target" migrate
 assert_upgrade_quiescent
}
activate_upgrade_candidate() {
 local service name
 # Check all current tags before modifying any. Retained images are diagnostic
 # artifacts; never automatically run them after the migration boundary.
 for service in core migrate admin frontend; do
  [[ "$(docker image inspect --format '{{.Id}}' "${runtime_tags[$service]}")" == "${running_images[$service]}" ]] || die "Old image tag changed: $service"
 done
 for service in core migrate admin frontend; do
  docker image tag "${candidate_images[$service]}" "${runtime_tags[$service]}"
 done
 # Preserve the entire former worktrees. Promotion uses local renames only.
 for name in core admin; do
  [[ ! -e "$stage/previous-$name" && ! -L "$stage/previous-$name" ]] || die "Previous source path already exists"
  upgrade_git_clean ".sources/$name" || die "Managed source changed: $name"
  mv ".sources/$name" "$stage/previous-$name"
  mv "$stage/$name" ".sources/$name"
 done
 [[ "$(git -C .sources/core rev-parse HEAD)" == "$core_target" && "$(git -C .sources/admin rev-parse HEAD)" == "$admin_target" ]] || die "Source promotion mismatch"
 sync -f .
 # Compose may reuse a stopped container despite retagging its image (e.g.
 # image metadata differences between engines). Require replacement explicitly.
 # Do not recreate or upgrade PostgreSQL. Both Nginx definitions stay unchanged.
 "${compose[@]}" up -d --force-recreate --no-build --pull never --no-deps --wait --wait-timeout 120 core
 "${compose[@]}" up -d --no-build --pull never --no-deps --wait --wait-timeout 120 gateway
 "${compose[@]}" up -d --force-recreate --no-build --pull never --no-deps --wait --wait-timeout 120 admin
 "${compose[@]}" up -d --force-recreate --no-build --pull never --no-deps --wait --wait-timeout 120 frontend
}
upgrade_http_status() {
 local id="$1" url="$2" expected="$3" output rc=0 status
 output="$(docker exec "$id" wget -S -O /dev/null -T 10 "$url" 2>&1)" || rc=$?
 status="$(awk '/^[[:space:]]*HTTP\/[0-9.]+ [0-9][0-9][0-9]( |$)/ {print $2}' <<< "$output")"
 [[ "$status" == "$expected" ]] || die "Unexpected HTTP status for $url (expected $expected; received ${status:-none}; wget exit $rc)"
 if [[ "$expected" == 2* ]]; then [[ "$rc" -eq 0 ]] || die "HTTP probe failed for $url"; else [[ "$rc" -ne 0 ]] || die "Expected HTTP rejection for $url"; fi
}
verify_upgrade_candidate() {
 local service id expected
 assert_upgrade_database
 sha256sum --check --status "$stage/config-checksums" || die "Configuration changed"
 declare -A new_ids=()
 for service in core gateway admin frontend; do
  id="$("${compose[@]}" ps -q "$service")"
  [[ "$id" =~ ^[a-f0-9]{64}$ && "$(docker inspect --format '{{.State.Health.Status}}' "$id")" == healthy ]] || die "Unhealthy candidate service: $service"
  if [[ "$service" == gateway ]]; then expected="${running_images[gateway]}"; else expected="${candidate_images[$service]}"; fi
  local actual_image
  actual_image="$(docker inspect --format '{{.Image}}' "$id")"
  [[ "$actual_image" == "$expected" ]] || die "Unexpected running image: $service (expected $expected; actual $actual_image)"
  if [[ "$service" != gateway ]]; then [[ "$id" != "${running_ids[$service]}" ]] || die "Candidate container was not replaced: $service"; fi
  new_ids[$service]="$id"
 done
 upgrade_http_status "${new_ids[gateway]}" http://127.0.0.1:8081/healthz 204
 upgrade_http_status "${new_ids[gateway]}" http://127.0.0.1:8081/readyz 204
 upgrade_http_status "${new_ids[gateway]}" http://127.0.0.1:8081/internal/v1/geography/countries 404
 upgrade_http_status "${new_ids[gateway]}" http://127.0.0.1:8082/healthz 204
 upgrade_http_status "${new_ids[frontend]}" http://127.0.0.1/api/health 200
 upgrade_http_status "${new_ids[frontend]}" http://127.0.0.1/ 200
 upgrade_http_status "${new_ids[frontend]}" http://127.0.0.1/api/auth/me 401
}
