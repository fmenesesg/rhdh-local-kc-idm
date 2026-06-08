#!/usr/bin/env bash
# Start idm-lab + RHDH with auth wiring enabled.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
REPO="$(cd "${ROOT}/.." && pwd)"

COMPOSE_IDM=(podman compose -f "${ROOT}/compose.yaml" --env-file "${ROOT}/.env")
COMPOSE_RHDH=(
  podman compose
  -f "${REPO}/compose.yaml"
  -f "${ROOT}/compose.yaml"
  -f "${ROOT}/compose.rhdh-integration.yaml"
  --env-file "${ROOT}/.env"
)

if [[ ! -f "${ROOT}/configs/app-config.idm-lab.yaml" ]]; then
  echo "ERROR: run ./idm-lab/scripts/enable-rhdh-auth.sh first." >&2
  exit 1
fi

"${ROOT}/scripts/preflight-check.sh"

echo "Starting idm-lab stack..."
if [[ -f "${ROOT}/freeipa/data/etc/ipa/default.conf" ]]; then
  "${COMPOSE_IDM[@]}" up -d
  "${ROOT}/scripts/wait-for-keycloak.sh"
  "${ROOT}/scripts/bootstrap-keycloak.sh" 2>/dev/null || true
else
  "${ROOT}/scripts/up-and-bootstrap.sh"
fi

echo "Recreating RHDH with idm-lab network..."
"${COMPOSE_RHDH[@]}" down rhdh install-dynamic-plugins 2>/dev/null || true
"${COMPOSE_RHDH[@]}" up -d install-dynamic-plugins
"${COMPOSE_RHDH[@]}" up -d rhdh

echo "Waiting for RHDH..."
for _ in $(seq 1 60); do
  if curl -sf http://localhost:7007/healthcheck >/dev/null 2>&1 \
    && curl -sf -H "Authorization: Bearer development" \
      "http://localhost:7007/api/catalog/entities?filter=kind=User" >/dev/null 2>&1; then
    if podman logs rhdh 2>&1 | tail -20 | grep -q "Plugin initialization complete"; then
      echo "RHDH is up."
      break
    fi
  fi
  sleep 5
done

"${ROOT}/scripts/verify-rhdh-auth.sh"

if grep -q "^permission:" "${ROOT}/configs/app-config.idm-lab.yaml" 2>/dev/null; then
  "${ROOT}/scripts/verify-rhdh-rbac.sh"
fi
