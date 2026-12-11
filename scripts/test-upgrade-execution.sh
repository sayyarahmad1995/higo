#!/usr/bin/env bash
# Fault injection against the actual durable sequence, using stub operations.
set -euo pipefail
root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
cat > "$tmp/runner" <<'RUNNER'
set -euo pipefail
source "$1/scripts/upgrade-execution.sh"
project=fixture; volume=fixture_data; backup_root=/unused
stage=.upgrade-stage/candidate-fixture
mkdir -p "$stage" .deploy.lock
lock_owned=true
printf 'old\n' > .deployed-revisions
cp .deployed-revisions "$stage/previous-revisions"
printf 'new\n' > "$stage/target-revisions"
touch "$stage/running-containers" "$stage/image-ids" "$stage/config-checksums"
event() {
 printf '%s\n' "$1" >> calls
 if [[ "$FAIL_AT" == "$1" ]]; then return 42; fi
 if [[ "$FAIL_AT" == "term:$1" ]]; then kill -TERM "$BASHPID"; fi
 if [[ "$FAIL_AT" == "kill:$1" ]]; then kill -KILL "$BASHPID"; fi
}
stop_upgrade_writers() { event stop; }
assert_upgrade_quiescent() { event quiescent; }
upgrade_capture_database() { event capture; }
make_verified_upgrade_backup() { event backup; event verify-backup; }
upgrade_recheck_database() { event recheck; }
upgrade_validate_candidate() { event candidate; }
migrate_upgrade_candidate() { event migrate; }
upgrade_verify_migration() { event verify-migration; }
activate_upgrade_candidate() { event activate; }
verify_upgrade_candidate() { event verify-candidate; }
install_upgrade_traps
execute_upgrade
RUNNER
run_case() {
 local fault="$1" phase="$2" forbidden="$3" dir="$tmp/${1//:/-}" rc=0
 mkdir "$dir"
 (cd "$dir"; FAIL_AT="$fault" bash "$tmp/runner" "$root") > "$dir/output" 2>&1 || rc=$?
 [[ "$rc" -ne 0 ]]
 [[ "$(cat "$dir/.upgrade-state/phase")" == "$phase" ]]
 [[ "$(cat "$dir/.deployed-revisions")" == old ]]
 if [[ -n "$forbidden" ]] && grep -Fxq "$forbidden" "$dir/calls"; then echo "Forbidden action executed: $forbidden" >&2; exit 1; fi
 if [[ "$fault" == kill:* ]]; then
  [[ -d "$dir/.deploy.lock" && ! -e "$dir/.upgrade-state/failure" ]]
 else
  [[ ! -e "$dir/.deploy.lock" && -f "$dir/.upgrade-state/failure" ]]
  [[ "$(tail -n 1 "$dir/calls")" == stop ]]
 fi
}
run_case stop quiescing migrate
run_case quiescent quiescing migrate
run_case capture quiescing migrate
run_case backup backup-started migrate
run_case verify-backup backup-started migrate
run_case recheck backup-verified migrate
run_case candidate backup-verified migrate
run_case migrate migration-started activate
run_case term:migrate migration-started activate
run_case kill:migrate migration-started activate
run_case verify-migration migration-completed activate
run_case activate activation-started verify-candidate
run_case verify-candidate activation-started ""
mkdir "$tmp/success"
(cd "$tmp/success"; FAIL_AT=none bash "$tmp/runner" "$root")
[[ "$(cat "$tmp/success/.deployed-revisions")" == new ]]
[[ ! -e "$tmp/success/.upgrade-state" && ! -e "$tmp/success/.deploy.lock" ]]
[[ "$(cat "$tmp/success/.upgrade-stage/candidate-fixture/execution/phase")" == complete ]]
diff -u <(printf '%s\n' stop quiescent capture backup verify-backup quiescent recheck candidate migrate verify-migration activate verify-candidate) "$tmp/success/calls"

# Refused lock acquisition must not stop or modify another invocation's state.
mkdir -p "$tmp/other/.deploy.lock" "$tmp/other/.upgrade-state"
printf 'migration-started\n' > "$tmp/other/.upgrade-state/phase"
if (cd "$tmp/other"; bash -c 'set -euo pipefail; source "$1/scripts/upgrade-execution.sh"; stop_upgrade_writers(){ touch interference; }; install_upgrade_traps; mkdir .deploy.lock; lock_owned=true' bash "$root"); then exit 1; fi
[[ -d "$tmp/other/.deploy.lock" && ! -e "$tmp/other/interference" && ! -e "$tmp/other/.upgrade-state/failure" ]]
[[ "$(cat "$tmp/other/.upgrade-state/phase")" == migration-started ]]
