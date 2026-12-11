#!/usr/bin/env bash
# Development-only forward upgrade. No automatic rollback or resume.
set -euo pipefail
umask 077
cd "$(dirname "${BASH_SOURCE[0]}")/.."
source scripts/upgrade-preparation.sh
source scripts/upgrade-migrations.sh
source scripts/upgrade-actions.sh
source scripts/upgrade-execution.sh
[[ $# -eq 4 && "$1" == --external-writers-stopped ]] || die "Usage: bash scripts/upgrade.sh --external-writers-stopped PROJECT CORE_SHA ADMIN_SHA"
shift
upgrade_validate_request "$@"
install_upgrade_traps
mkdir .deploy.lock || die "Deployment lock exists"
lock_owned=true
upgrade_preflight
upgrade_prepare
upgrade_validate_candidate
upgrade_validate_migration_plan
retain_upgrade_images
# The backup base must be outside the checkout, and must not be a bundle.
backup_base="$(realpath -m "${BACKUP_DIR:-$HOME/.local/share/platform/backups}")"
[[ "$backup_base" != / && "$backup_base" != "$PWD" && "$backup_base" != "$PWD/"* && ! -e "$backup_base/SHA256SUMS" && ! -e "$backup_base/INCOMPLETE" ]] || die "Unsafe backup base"
mkdir -p "$backup_base"
backup_root="$(mktemp -d "$backup_base/pre-upgrade-XXXXXXXXXXXX")"
execute_upgrade
