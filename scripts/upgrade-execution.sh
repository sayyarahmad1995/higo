#!/usr/bin/env bash
# Durable sequencing; no automatic restart of old binaries, even before the
# migration boundary. Keep the last entered phase for explicit diagnosis.
state=.upgrade-state
lock_owned=false
execution_owned=false
record_upgrade_phase() {
 local phase="$1"
 printf '%s\n' "$phase" > "$state/phase.tmp"
 mv -f "$state/phase.tmp" "$state/phase"
 printf '%s %s\n' "$(date -u +%FT%TZ)" "$phase" >> "$state/journal"
 sync -f "$state"
 echo "Upgrade phase: $phase"
}
upgrade_on_exit() {
 local rc=$? phase=unknown
 trap - EXIT INT TERM HUP
 if (( rc != 0 )) && [[ "$lock_owned" == true && "$execution_owned" == true && -d "$state" && ! -L "$state" ]]; then
  phase="$(cat "$state/phase" 2>/dev/null || echo unknown)"
  # No migration cancellation or database/volume deletion. If activation was
  # attempted, stop application writers even if health checks failed.
  if [[ "$phase" != unknown && "$phase" != complete ]]; then
   if ! stop_upgrade_writers; then echo "Could not confirm application writers stopped; inspect the selected project immediately." >&2; fi
  fi
  printf 'exit=%s\nphase=%s\n' "$rc" "$phase" > "$state/failure" || true
  sync -f "$state" || true
  echo "Upgrade incomplete at $phase. Preserve $state, staging and backup. Do not rerun or restart old services; inspect docs/UPGRADES.md." >&2
 fi
 if [[ "$lock_owned" == true ]]; then
  rmdir .deploy.lock || { echo "Deployment lock retained; inspect manually." >&2; if (( rc == 0 )); then rc=1; fi; }
 fi
 exit "$rc"
}
install_upgrade_traps() {
 trap upgrade_on_exit EXIT
 trap 'exit 130' INT
 trap 'exit 143' TERM
 trap 'exit 129' HUP
}
execute_upgrade() {
 mkdir "$state"
 execution_owned=true
 printf '%s\n' "$project" > "$state/project"
 printf '%s\n' "$stage" > "$state/stage"
 cp "$stage/previous-revisions" "$stage/target-revisions" "$stage/running-containers" "$stage/image-ids" "$stage/config-checksums" "$state/"
 printf '%s\n' "$volume" > "$state/database-volume"
 printf '%s\n' "$backup_root" > "$state/backup-root"
 sync -f .
 record_upgrade_phase quiescing
 stop_upgrade_writers
 assert_upgrade_quiescent
 upgrade_capture_database
 record_upgrade_phase backup-started
 make_verified_upgrade_backup
 record_upgrade_phase backup-verified
 assert_upgrade_quiescent
 upgrade_recheck_database
 upgrade_validate_candidate
 record_upgrade_phase migration-started
 migrate_upgrade_candidate
 record_upgrade_phase migration-completed
 upgrade_verify_migration
 record_upgrade_phase activation-started
 activate_upgrade_candidate
 verify_upgrade_candidate
 record_upgrade_phase recording-revisions
 install -m 600 "$state/target-revisions" "$state/new-revisions"
 mv -f "$state/new-revisions" .deployed-revisions
 sync -f .
 record_upgrade_phase complete
 mv "$state" "$stage/execution"
 sync -f .
 echo "Upgrade completed. Verified backup and execution journal retained. Authenticated browser acceptance is still required."
}
