#!/usr/bin/env bash
# Mirror the centralized Core historical plan. Read Git blobs, never execute SQL
# from a checkout. The actual target Core migrator is still the only SQL runner.
migration_manifest() {
 local repo="$1" ref="$2" output="$3" verify_worktree="${4:-false}"
 local listing name path checksum worktree_checksum domain legacy version n=0 i
 local -a core_files history_files
 local -a admin_history=(001_admin_auth.sql 001a_legacy_audit_bridge.sql 002_admin_audit.sql 003_admin_account_provisioning_audit.sql 004_admin_management_audit.sql 005_driver_review_audit.sql)
 listing="$(git -C "$repo" ls-tree --name-only "$ref:internal/database/migrations")" || return 1
 mapfile -t core_files <<< "$listing"
 listing="$(git -C "$repo" ls-tree --name-only "$ref:internal/database/history/admin")" || return 1
 mapfile -t history_files <<< "$listing"
 [[ ${#core_files[@]} -ge 5 && ${#history_files[@]} -eq 6 ]] || return 1
 for i in "${!admin_history[@]}"; do [[ "${history_files[$i]}" == "${admin_history[$i]}" ]] || return 1; done
 : > "$output" || return 1
 # Core versions 1–5, immutable Admin versions 6–11, then global 12+.
 for i in $(seq 0 "$((${#core_files[@]} + 5))"); do
  n=$((i+1))
  if (( n >= 6 && n <= 11 )); then
   name="${admin_history[n-6]}"; domain=administration; legacy="$name"
   path="internal/database/history/admin/$name"
  else
   if (( n <= 5 )); then name="${core_files[n-1]}"; else name="${core_files[n-7]}"; fi
   [[ "$name" =~ ^([0-9]{4})_[a-z0-9_]+\.sql$ ]] || return 1
   version=$((10#${BASH_REMATCH[1]}))
   [[ "$version" -eq "$n" ]] || return 1
   domain=core; legacy="$n"
   if (( n >= 12 )); then
    [[ "$name" =~ ^[0-9]{4}_(core|administration)_[a-z0-9_]+\.sql$ ]] || return 1
    domain="${BASH_REMATCH[1]}"
   fi
   path="internal/database/migrations/$name"
  fi
  checksum="$(git -C "$repo" show "$ref:$path" | sha256sum)" || return 1
  checksum="${checksum%% *}"
  [[ "$checksum" =~ ^[a-f0-9]{64}$ ]] || return 1
  if [[ "$verify_worktree" == true ]]; then
   [[ -f "$repo/$path" && ! -L "$repo/$path" ]] || return 1
   worktree_checksum="$(sha256sum "$repo/$path")" || return 1
   [[ "${worktree_checksum%% *}" == "$checksum" ]] || return 1
  fi
  printf '%s|%s|%s|%s|%s|null\n' "$n" "$name" "$domain" "$checksum" "$legacy" >> "$output" || return 1
 done
}
validate_migration_history() {
 local old="$1" candidate="$2" live="$3" count
 [[ -s "$old" && -s "$candidate" && -s "$live" ]] || return 1
 cmp -s "$old" "$live" || return 1
 count="$(wc -l < "$old")" || return 1
 head -n "$count" "$candidate" | cmp -s "$old" -
}
upgrade_db_read() {
 # Explicit TCP authentication, read-only transaction default, bounded query.
 docker exec "${running_ids[postgres]}" sh -ec 'PGPASSWORD="$POSTGRES_PASSWORD" PGOPTIONS="-c default_transaction_read_only=on -c statement_timeout=30000" psql -XAt -v ON_ERROR_STOP=1 -h 127.0.0.1 -U "$POSTGRES_USER" -d "$POSTGRES_DB" -c "$1"' sh "$1"
}
upgrade_read_ledger() {
 upgrade_db_read "SELECT version,name,domain,checksum,historical_version,CASE WHEN historical_checksum IS NULL THEN 'null' ELSE 'non-null' END FROM migration.schema_migrations ORDER BY version"
}
upgrade_read_full_ledger() {
 upgrade_db_read "SELECT row_to_json(m)::text FROM migration.schema_migrations m ORDER BY version"
}
upgrade_validate_migration_plan() {
 migration_manifest "$stage/core" "$core_old" "$stage/old-plan" || die "Unsupported deployed migration plan"
 migration_manifest "$stage/core" "$core_target" "$stage/target-plan" true || die "Unsupported or modified candidate migration plan"
 upgrade_read_ledger > "$stage/live-plan"
 validate_migration_history "$stage/old-plan" "$stage/target-plan" "$stage/live-plan" || die "Migration compatibility failed: live ledger must exactly match deployed plan and candidate must preserve it"
}
upgrade_capture_database() {
 upgrade_read_ledger > "$state/live-plan"
 validate_migration_history "$stage/old-plan" "$stage/target-plan" "$state/live-plan" || die "Migration compatibility changed"
 upgrade_read_full_ledger > "$state/previous-ledger"
 upgrade_db_read "SELECT count(*) FROM administration.admin_accounts" > "$state/admin-count"
 grep -Eq '^[0-9]+$' "$state/admin-count" || die "Invalid administrator count"
}
upgrade_recheck_database() {
 migration_manifest "$stage/core" "$core_target" "$state/rechecked-target-plan" true || die "Candidate migration bytes changed"
 cmp -s "$stage/target-plan" "$state/rechecked-target-plan" || die "Candidate migration plan changed"
 upgrade_read_ledger | cmp -s "$state/live-plan" - || die "Database ledger changed during backup"
 upgrade_read_full_ledger | cmp -s "$state/previous-ledger" - || die "Database ledger metadata changed during backup"
 upgrade_db_read "SELECT count(*) FROM administration.admin_accounts" | cmp -s "$state/admin-count" - || die "Administrator count changed during backup"
}
upgrade_verify_migration() {
 local count
 upgrade_read_ledger | cmp -s "$stage/target-plan" - || die "Target migration ledger is incomplete or incorrect"
 upgrade_read_full_ledger > "$state/result-ledger"
 count="$(wc -l < "$state/previous-ledger")"
 head -n "$count" "$state/result-ledger" | cmp -s "$state/previous-ledger" - || die "Existing ledger records were changed"
 upgrade_db_read "SELECT count(*) FROM administration.admin_accounts" | cmp -s "$state/admin-count" - || die "Administrator count changed"
}
