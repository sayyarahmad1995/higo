#!/usr/bin/env bash
# Read only whitelisted settings from Compose's interpolation environment.
# Never eval/source .env, export arbitrary settings, or print secrets.
read_deployment_settings() {
 local key value line url_pattern
 local -A values=()
 local -a keys=("$@")
 url_pattern='^(https://[A-Za-z0-9.-]+/[A-Za-z0-9_./-]+|git@[A-Za-z0-9.-]+:[A-Za-z0-9_./-]+|ssh://git@[A-Za-z0-9.-]+/[A-Za-z0-9_./-]+)$'
 while IFS= read -r line; do
  [[ "$line" == *=* ]] || continue
  key="${line%%=*}"
  case "$key" in
   CORE_REPO_URL|CORE_REPO_REF|ADMIN_REPO_URL|ADMIN_REPO_REF|DB_VOLUME|COMPOSE_PROJECT_NAME|CORE_SOURCE_DIR|ADMIN_SOURCE_DIR|CORE_HTTP_PORT|ADMIN_HTTP_PORT|DB_HOST_PORT)
    [[ ! -v "values[$key]" ]] || { echo "Duplicate setting: $key" >&2; return 1; }
    values[$key]="${line#*=}"
    ;;
  esac
 done
 for key in "${keys[@]}"; do
  case "$key" in
   CORE_REPO_URL|CORE_REPO_REF|ADMIN_REPO_URL|ADMIN_REPO_REF|DB_VOLUME|COMPOSE_PROJECT_NAME|CORE_SOURCE_DIR|ADMIN_SOURCE_DIR|CORE_HTTP_PORT|ADMIN_HTTP_PORT|DB_HOST_PORT) ;;
   *) return 1 ;;
  esac
  value="${values[$key]:-}"
  [[ -n "$value" && "$value" != *$'\r'* ]] || { echo "Missing or invalid $key" >&2; return 1; }
  case "$key" in
   *_URL) [[ "$value" =~ $url_pattern ]] || { echo "Use a credential-free Git clone URL for $key" >&2; return 1; };;
   *_REF) [[ "$value" != -* && ! "$value" =~ [[:space:]] ]] || { echo "Invalid Git reference for $key" >&2; return 1; };;
   DB_VOLUME|COMPOSE_PROJECT_NAME) [[ "$value" =~ ^[a-z0-9][a-z0-9_-]*$ ]] || { echo "Invalid $key" >&2; return 1; };;
   CORE_HTTP_PORT|ADMIN_HTTP_PORT|DB_HOST_PORT) [[ "$value" =~ ^[1-9][0-9]{0,4}$ ]] && (( value <= 65535 )) || { echo "Invalid $key" >&2; return 1; };;
   CORE_SOURCE_DIR) [[ "$value" == .sources/core ]] || { echo "Use .sources/core" >&2; return 1; };;
   ADMIN_SOURCE_DIR) [[ "$value" == .sources/admin ]] || { echo "Use .sources/admin" >&2; return 1; };;
  esac
  printf '%s\n' "$value"
 done
}
