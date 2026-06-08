#!/usr/bin/env bash
# Reset the FreeIPA data volume after a failed install.
# Rootless Podman creates files owned by subuid ranges that plain rm cannot delete.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
DATA_DIR="${ROOT}/freeipa/data"

echo "Stopping idm-lab stack..."
podman compose -f "${ROOT}/compose.yaml" down 2>/dev/null || true

if [[ -d "${DATA_DIR}" ]]; then
  echo "Removing ${DATA_DIR} via podman unshare..."
  podman unshare rm -rf "${DATA_DIR}"
fi

mkdir -p "${DATA_DIR}"
echo "Volume reset. For full stack reset use: ./idm-lab/scripts/reset-idm-lab.sh"
echo "Start again with:"
echo "  podman compose -f idm-lab/compose.yaml --env-file idm-lab/.env up -d"
