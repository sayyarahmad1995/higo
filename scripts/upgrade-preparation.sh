#!/usr/bin/env bash
# Shared candidate preparation. Call only with the deployment lock held.
source scripts/source-ref.sh
source scripts/deployment-settings.sh
die() { echo "$*" >&2; exit 1; }
declare -A running_ids=() running_images=() runtime_tags=() candidate_images=()
upgrade_git_clean() {
 local status
 status="$(git -C "$1" status --porcelain --untracked-files=all)" || return 1
 [[ -z "$status" ]]
}
upgrade_managed_sources() {
 local name dir url old
 for name in core admin; do
  dir=".sources/$name"
  if [[ "$name" == core ]]; then url="${cfg[0]}"; old="$core_old"; else url="${cfg[1]}"; old="$admin_old"; fi
  [[ ! -L "$dir" && -d "$dir/.git" && ! -L "$dir/.git" ]] || die "Invalid managed checkout: $name"
  [[ "$(git -C "$dir" config --get-all remote.origin.url)" == "$url" && "$(git -C "$dir" rev-parse HEAD)" == "$old" ]] && upgrade_git_clean "$dir" || die "Managed source mismatch: $name"
 done
}
upgrade_validate_request() {
[[ $# -eq 3 ]] || die "Explicit PROJECT CORE_SHA ADMIN_SHA required"
project="$1"; core_target="$2"; admin_target="$3"
[[ "$project" =~ ^[a-z0-9][a-z0-9_-]*$ && "$core_target" =~ ^[a-f0-9]{40}$ && "$admin_target" =~ ^[a-f0-9]{40}$ ]] || die "Explicit project and two full lowercase commit SHAs required."
while IFS= read -r key; do
 case "$key" in COMPOSE_*|DB_*|CORE_*|ADMIN_*|OTP_KEY|DOCUMENT_ENCRYPTION_KEY|GEO_*|GEOGRAPHY_ENABLED|MAPS_BROWSER_KEY|REVIEW_*) die "Unset exported configuration override: $key";; esac
done < <(compgen -e)
for file in .env .deployed-revisions compose.yaml; do
 [[ -f "$file" && ! -L "$file" ]] || die "Missing or unsafe $file"
done
[[ ! -L .sources && -d .sources ]] || die "Missing managed sources"
[[ ! -e .upgrade-state && ! -L .upgrade-state ]] || die "Unresolved upgrade state"
}
upgrade_preflight() {
 [[ ! -e .upgrade-state && ! -L .upgrade-state ]] || die "Unresolved upgrade state"
 local tooling_status
 tooling_status="$(git status --porcelain --untracked-files=no)"
 [[ -z "$tooling_status" ]] || die "Deployment tooling has local tracked changes"
 [[ -f config/gateway.conf && ! -L config/gateway.conf ]] || die "Missing gateway configuration"
 running_ids=(); running_images=(); runtime_tags=()
mapfile -t revisions < .deployed-revisions
[[ ${#revisions[@]} -eq 2 && "${revisions[0]}" =~ ^CORE_RESOLVED_COMMIT=([a-f0-9]{40})$ ]] || die "Invalid deployed Core revision"
core_old="${BASH_REMATCH[1]}"
[[ "${revisions[1]}" =~ ^ADMIN_RESOLVED_COMMIT=([a-f0-9]{40})$ ]] || die "Invalid deployed Admin revision"
admin_old="${BASH_REMATCH[1]}"
[[ "$core_old" != "$core_target" || "$admin_old" != "$admin_target" ]] || die "Already deployed; no upgrade needed"
settings="$(docker compose -f compose.yaml config --environment | read_deployment_settings CORE_REPO_URL ADMIN_REPO_URL DB_VOLUME COMPOSE_PROJECT_NAME CORE_SOURCE_DIR ADMIN_SOURCE_DIR)"
mapfile -t cfg <<< "$settings"
[[ ${#cfg[@]} -eq 6 && "${cfg[3]}" == "$project" ]] || die "Project/configuration mismatch"
volume="${cfg[2]}"
upgrade_managed_sources
compose=(docker compose -f compose.yaml -p "$project")
for service in postgres core gateway admin frontend; do
 id="$("${compose[@]}" ps -q "$service")"
 [[ "$id" =~ ^[a-f0-9]{64}$ ]] || die "Expected one running $service container"
 [[ "$(docker inspect --format '{{.State.Health.Status}}' "$id")" == healthy ]] || die "Unhealthy $service"
 [[ "$(docker inspect --format '{{index .Config.Labels "com.docker.compose.project.working_dir"}}' "$id")" == "$PWD" ]] || die "Container belongs to another checkout"
 hash="$("${compose[@]}" config --hash "$service")"
 read -r hash_service hash_value hash_extra <<< "$hash"
 [[ "$hash_service" == "$service" && -z "$hash_extra" && "$hash_value" == "$(docker inspect --format '{{index .Config.Labels "com.docker.compose.config-hash"}}' "$id")" ]] || die "Running configuration mismatch: $service"
 running_ids[$service]="$id"
 running_images[$service]="$(docker inspect --format '{{.Image}}' "$id")"
 if [[ "$service" == postgres ]]; then
  [[ "$(docker inspect --format '{{range .Mounts}}{{if eq .Destination "/var/lib/postgresql/data"}}{{.Name}}{{end}}{{end}}' "$id")" == "$volume" ]] || die "Database volume mismatch"
  ref="$("${compose[@]}" config --images postgres)"
  [[ "$ref" =~ @sha256:[a-f0-9]{64}$ && "$(docker image inspect --format '{{.Id}}' "$ref")" == "$(docker inspect --format '{{.Image}}' "$id")" ]] || die "Database image mismatch"
 fi
done
[[ -z "$(docker ps -q --filter "label=com.docker.compose.project=$project" --filter "label=com.docker.compose.service=migrate")" ]] || die "Migrator already running"
 [[ "$(docker ps -aq --no-trunc --filter "volume=$volume")" == "${running_ids[postgres]}" ]] || die "Database volume is attached to another container"
 local actual expected service image_tag
 actual="$(docker ps -q --no-trunc --filter "label=com.docker.compose.project=$project" | sort)"
 expected="$(printf '%s\n' "${running_ids[@]}" | sort)"
 [[ "$actual" == "$expected" ]] || die "Unexpected running project containers"
 for service in core admin frontend migrate; do
  # Build-only services have implicit project-service tags. Compose
  # config --images can omit them or include dependency images.
  image_tag="$project-$service"
  if [[ "$service" == migrate ]]; then
   running_images[$service]="$(docker image inspect --format '{{.Id}}' "$image_tag")"
  else
   local container_image
   container_image="$(docker inspect --format '{{.Config.Image}}' "${running_ids[$service]}")"
   [[ "$container_image" == "$image_tag" || "$container_image" == "$image_tag:latest" ]] || die "Unexpected running Compose image name: $service"
  fi
  runtime_tags[$service]="$image_tag"
  [[ "$(docker image inspect --format '{{.Id}}' "$image_tag")" == "${running_images[$service]}" ]] || die "Current image tag differs from running image: $service"
 done
}
upgrade_snapshot() {
 local service
 for service in postgres core gateway admin frontend; do
  printf '%s|%s|%s\n' "$service" "${running_ids[$service]}" "${running_images[$service]}"
 done
 printf 'migrate||%s\n' "${running_images[migrate]}"
}
upgrade_prepare() {
# Each attempt has its own directory and image tags, including failed attempts.
[[ ! -L .upgrade-stage ]] || die "Unsafe staging directory"
mkdir -p .upgrade-stage
stage="$(mktemp -d .upgrade-stage/candidate-XXXXXXXXXXXX)"
tag="${stage##*/}"
printf '%s\n' "$project" > "$stage/project"
upgrade_snapshot > "$stage/running-containers"
sha256sum .env compose.yaml config/gateway.conf > "$stage/config-checksums"
printf '%s\n' "$(git rev-parse HEAD)" > "$stage/tooling-revision"
printf 'CORE_RESOLVED_COMMIT=%s\nADMIN_RESOLVED_COMMIT=%s\n' "$core_target" "$admin_target" > "$stage/target-revisions"
cp .deployed-revisions "$stage/previous-revisions"
for name in core admin; do
 if [[ "$name" == core ]]; then url="${cfg[0]}"; target="$core_target"; old="$core_old"; else url="${cfg[1]}"; target="$admin_target"; old="$admin_old"; fi
 dir="$stage/$name"
 git init -q "$dir"
 git -C "$dir" remote add origin "$url"
 commit="$(fetch_commit "$dir" "$target")"
 [[ "$commit" == "$target" ]] || die "Candidate SHA mismatch"
 # Refuse backwards or divergent changes in this development upgrade path.
 if ! git -C "$dir" cat-file -e "$old^{commit}" 2>/dev/null; then fetch_commit "$dir" "$old" >/dev/null; fi
 git -C "$dir" merge-base --is-ancestor "$old" "$target" || die "Candidate is not a descendant: $name"
 git -C "$dir" -c core.hooksPath=/dev/null -c core.autocrlf=false checkout --detach "$commit"
done
cat > "$stage/compose.candidate.yaml" <<EOF
services:
  core:
    image: platform-upgrade/core:$tag
    build:
      context: $stage/core
  migrate:
    image: platform-upgrade/migrate:$tag
    build:
      context: $stage/core
  admin:
    image: platform-upgrade/admin:$tag
    build:
      context: $stage/admin
  frontend:
    image: platform-upgrade/frontend:$tag
    build:
      context: $stage/admin/frontend
EOF
for service in core migrate admin frontend; do
 if docker image inspect "platform-upgrade/$service:$tag" >/dev/null 2>&1; then die "Candidate image tag already exists"; fi
done
docker compose -f compose.yaml -f "$stage/compose.candidate.yaml" -p "$project" --profile tools build core migrate admin frontend
for service in core migrate admin frontend; do
 image="$(docker image inspect --format '{{.Id}}' "platform-upgrade/$service:$tag")"
 [[ "$image" =~ ^sha256:[a-f0-9]{64}$ ]] || die "Missing candidate image"
 printf '%s=%s\n' "$service" "$image" >> "$stage/image-ids"
done
cmp -s .deployed-revisions "$stage/previous-revisions" || die "Deployed revisions changed during build"
[[ "$(git rev-parse HEAD)" == "$(cat "$stage/tooling-revision")" ]] || die "Deployment tooling changed during build"
upgrade_preflight
cmp -s "$stage/running-containers" <(upgrade_snapshot) || die "Running deployment changed during build"
sha256sum --check --status "$stage/config-checksums" || die "Configuration changed during build"
touch "$stage/PREPARED"
}
upgrade_validate_candidate() {
 local service id name target
 upgrade_managed_sources
 [[ -f "$stage/PREPARED" ]] || die "Candidate is incomplete"
 cmp -s .deployed-revisions "$stage/previous-revisions" || die "Deployed revisions changed"
 sha256sum --check --status "$stage/config-checksums" || die "Configuration changed"
 [[ "$(git rev-parse HEAD)" == "$(cat "$stage/tooling-revision")" ]] || die "Deployment tooling changed"
 for service in core migrate admin frontend; do
  id="$(docker image inspect --format '{{.Id}}' "platform-upgrade/$service:$tag")"
  [[ "$id" =~ ^sha256:[a-f0-9]{64}$ ]] || die "Invalid candidate image identity"
  grep -Fxq "$service=$id" "$stage/image-ids" || die "Candidate image changed: $service"
  candidate_images[$service]="$id"
 done
 for name in core admin; do
  if [[ "$name" == core ]]; then target="$core_target"; else target="$admin_target"; fi
  [[ "$(git -C "$stage/$name" rev-parse HEAD)" == "$target" ]] && upgrade_git_clean "$stage/$name" || die "Candidate source changed: $name"
 done
}
