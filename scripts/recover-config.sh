#!/usr/bin/env bash
# Docker-only recovery; no Docker socket or credentials in arguments.
set -euo pipefail
 echo "Legacy recovery is available only at the previous URL-based deployment revision. Use the fresh-install template." >&2
 exit 1
cd "$(dirname "${BASH_SOURCE[0]}")/.."
docker inspect higo-shared-db-postgres-1 higo-core-core-1 higo-admin-shared-admin-1 |
  docker run --rm -i --network none --user "$(id -u):$(id -g)" \
    --mount "type=bind,source=$PWD,target=/deployment" \
    python:3.13-alpine python /deployment/scripts/recover-config.py --inspect-stdin
