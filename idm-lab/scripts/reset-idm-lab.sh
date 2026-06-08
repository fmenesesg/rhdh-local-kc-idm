#!/usr/bin/env bash
# Reset the full idm-lab stack (FreeIPA + Keycloak data).
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
REPO="$(cd "${ROOT}/.." && pwd)"

echo "Stopping idm-lab stack..."
podman compose -f "${ROOT}/compose.yaml" down 2>/dev/null || true

for dir in "${ROOT}/freeipa/data" "${ROOT}/keycloak/postgres-data"; do
  if [[ -d "${dir}" ]]; then
    echo "Removing ${dir} via podman unshare..."
    podman unshare rm -rf "${dir}"
  fi
  mkdir -p "${dir}"
done

echo "Full idm-lab reset complete. Start again with:"
echo "  ./idm-lab/scripts/up-and-bootstrap.sh"
