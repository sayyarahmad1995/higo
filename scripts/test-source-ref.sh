#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."
source scripts/source-ref.sh
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
git init -q -b main "$tmp/origin"
git -C "$tmp/origin" -c user.name=Test -c user.email=test@example.invalid commit -qm first --allow-empty
first="$(git -C "$tmp/origin" rev-parse HEAD)"
git -C "$tmp/origin" -c user.name=Test -c user.email=test@example.invalid tag -am release v1
git -C "$tmp/origin" -c user.name=Test -c user.email=test@example.invalid commit -qm second --allow-empty
second="$(git -C "$tmp/origin" rev-parse HEAD)"
git init -q "$tmp/clone"
git -C "$tmp/clone" remote add origin "$tmp/origin"
[[ "$(fetch_commit "$tmp/clone" main)" == "$second" ]]
[[ "$(fetch_commit "$tmp/clone" v1)" == "$first" ]]
[[ "$(fetch_commit "$tmp/clone" "$first")" == "$first" ]]
git -C "$tmp/origin" branch v1
if fetch_commit "$tmp/clone" v1; then exit 1; fi
[[ "$(fetch_commit "$tmp/clone" refs/heads/v1)" == "$second" ]]
[[ "$(fetch_commit "$tmp/clone" refs/tags/v1)" == "$first" ]]
if fetch_commit "$tmp/clone" missing; then exit 1; fi
if fetch_commit "$tmp/clone" --help; then exit 1; fi
echo "Source reference tests passed."
