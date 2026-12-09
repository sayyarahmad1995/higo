#!/usr/bin/env bash
# Fresh install only. Credentials are handled by Git's existing SSH agent or
# credential helper. Do not source .env: it is Compose data, not shell code.
set -euo pipefail
umask 077
cd "$(dirname "${BASH_SOURCE[0]}")/.."
source scripts/source-ref.sh
[[ $# -eq 0 ]] || { echo "Usage: bash scripts/deploy.sh" >&2; exit 2; }
[[ -f .env && ! -L .env ]] || { echo "Create .env from .env.example first." >&2; exit 1; }
mkdir .deploy.lock || { echo "Deployment lock exists; verify no installer is running." >&2; exit 1; }
trap 'rm -f .deploy.lock/revisions; rmdir .deploy.lock' EXIT
# Parse via Compose itself, using its environment output without displaying it.
# Only nonsecret source/project settings are passed out of the parser.
settings="$(docker compose config --environment | docker run --rm -i --network none python:3.13-alpine python -c '
import sys,re
env=dict(line.rstrip("\n").split("=",1) for line in sys.stdin if "=" in line)
keys=["CORE_REPO_URL","CORE_REPO_REF","ADMIN_REPO_URL","ADMIN_REPO_REF","DB_VOLUME","COMPOSE_PROJECT_NAME","CORE_SOURCE_DIR","ADMIN_SOURCE_DIR"]
for k in keys:
 v=env.get(k,"")
 if not v or any(c in v for c in "\r\n"): raise SystemExit("Missing or invalid "+k)
 if k.endswith("_REF") and (v.startswith("-") or any(c.isspace() for c in v)): raise SystemExit("Invalid Git reference for "+k)
 if k.endswith("_URL") and not re.fullmatch(r"(?:https://[A-Za-z0-9.-]+/[A-Za-z0-9_./-]+|git@[A-Za-z0-9.-]+:[A-Za-z0-9_./-]+|ssh://git@[A-Za-z0-9.-]+/[A-Za-z0-9_./-]+)",v): raise SystemExit("Use a credential-free Git clone URL for "+k)
 if k in ("DB_VOLUME","COMPOSE_PROJECT_NAME") and not re.fullmatch("[a-z0-9][a-z0-9_-]*",v): raise SystemExit("Invalid "+k)
 if k=="CORE_SOURCE_DIR" and v!=".sources/core": raise SystemExit("Use .sources/core")
 if k=="ADMIN_SOURCE_DIR" and v!=".sources/admin": raise SystemExit("Use .sources/admin")
 print(v)
')"
mapfile -t cfg <<< "$settings"
[[ ${#cfg[@]} -eq 8 ]] || exit 1
volume="${cfg[4]}"
project="${cfg[5]}"
# Do not take over a preexisting volume or stack. This is a fresh installer,
# not an upgrade or recovery command.
if docker volume inspect "$volume" >/dev/null 2>&1; then
 echo "Database volume already exists; refusing fresh install." >&2; exit 1
fi
if [[ -n "$(docker ps -aq --filter "label=com.docker.compose.project=$project")" ]]; then
 echo "Project containers already exist; refusing fresh install." >&2; exit 1
fi
[[ ! -L .sources ]] || { echo "Invalid source directory" >&2; exit 1; }
mkdir -p .sources
fetch_source() {
 local name="$1" url="$2" ref="$3" dir=".sources/$1" commit
 if [[ -e "$dir" || -L "$dir" ]]; then
  [[ ! -L "$dir" && -d "$dir/.git" ]] || { echo "Invalid managed checkout: $name" >&2; return 1; }
  [[ "$(git -C "$dir" remote get-url origin)" == "$url" ]] || { echo "Repository URL mismatch: $name" >&2; return 1; }
  [[ -z "$(git -C "$dir" status --porcelain --untracked-files=all)" ]] || { echo "Managed checkout has local changes: $name" >&2; return 1; }
 else
  git init -q "$dir"
  git -C "$dir" remote add origin "$url"
 fi
 commit="$(fetch_commit "$dir" "$ref")"
 git -C "$dir" -c core.hooksPath=/dev/null checkout --detach "$commit"
 [[ "$(git -C "$dir" rev-parse HEAD)" == "$commit" ]]
 printf "%s=%s\n" "${name^^}_RESOLVED_COMMIT" "$commit" >> .deploy.lock/revisions
 echo "$name source verified at $commit"
}
fetch_source core "${cfg[0]}" "${cfg[1]}"
fetch_source admin "${cfg[2]}" "${cfg[3]}"
docker compose config -q
# Build before creating database storage; failures here leave no database.
docker compose --profile tools build core admin frontend migrate
docker volume create "$volume" >/dev/null
docker compose up -d --no-build --wait postgres
docker compose --profile tools run --rm --no-deps migrate
docker compose up -d --no-build --wait
docker compose ps
mv .deploy.lock/revisions .deployed-revisions
echo "Platform started. Create the initial administrator interactively (see README)."
