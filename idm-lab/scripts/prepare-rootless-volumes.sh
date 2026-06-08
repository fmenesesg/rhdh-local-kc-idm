#!/usr/bin/env bash
# Prepare host directories for rootless Podman volume mounts.
# Run once before the first `podman compose up` if :U on the volume is not enough.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
DATA_DIR="${ROOT}/freeipa/data"

mkdir -p "${DATA_DIR}"

if command -v podman >/dev/null 2>&1; then
  echo "Setting ownership on ${DATA_DIR} for rootless Podman..."
  podman unshare chown -R 0:0 "${DATA_DIR}"
else
  echo "podman not found; create ${DATA_DIR} manually and ensure it is writable by your user." >&2
  exit 1
fi

echo "Ready. Start with: podman compose -f idm-lab/compose.yaml --env-file idm-lab/.env up -d"
