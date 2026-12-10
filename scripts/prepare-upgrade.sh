#!/usr/bin/env bash
# Preparation only; no running containers or database changes.
set -euo pipefail
umask 077
cd "$(dirname "${BASH_SOURCE[0]}")/.."
source scripts/upgrade-preparation.sh
upgrade_validate_request "$@"
mkdir .deploy.lock || die "Deployment lock exists"
trap 'rmdir .deploy.lock' EXIT
upgrade_preflight
upgrade_prepare
echo "Candidate images prepared: $stage"
echo "Preparation only; no running deployment changes or migrations performed."
