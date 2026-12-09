#!/usr/bin/env bash
# Legacy transition is intentionally unavailable on the fresh-install contract.
echo "Legacy recovery is available only at the previous URL-based deployment revision. Use the fresh-install template." >&2
exit 1
