#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."
# These must fail before any Docker or Git operation.
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
for tool in docker git; do
 printf '#!/bin/bash\ntouch "%s/called"\nexit 99\n' "$tmp" > "$tmp/$tool"
 chmod +x "$tmp/$tool"
done
export PATH="$tmp:$PATH"
sha=0123456789abcdef0123456789abcdef01234567
reject() {
 if bash scripts/prepare-upgrade.sh "$@" > "$tmp/output" 2>&1; then echo "Invalid invocation accepted" >&2; exit 1; fi
 [[ ! -e "$tmp/called" ]]
}
reject
reject platform main "$sha"
reject platform "$sha" refs/heads/main
reject '../other' "$sha" "$sha"
reject platform "$sha" "$sha" extra
export COMPOSE_PROJECT_NAME=wrong
reject platform "$sha" "$sha"
grep -F 'Unset exported configuration override' "$tmp/output"
