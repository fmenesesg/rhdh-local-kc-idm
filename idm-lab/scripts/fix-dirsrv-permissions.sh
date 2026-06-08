#!/usr/bin/env bash
# Fix Directory Server ownership after accidental :U volume re-chown.
# Run if dirsrv fails to start after container restart (Permission denied on dse.ldif).
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
DATA="${ROOT}/freeipa/data"

echo "Restoring dirsrv ownership (UID 389) under ${DATA}..."
podman unshare chown -R 389:389 \
  "${DATA}/etc/dirsrv" \
  "${DATA}/var/lib/dirsrv" \
  "${DATA}/var/log/dirsrv"

echo "Restart FreeIPA: podman restart idm-lab-freeipa"
