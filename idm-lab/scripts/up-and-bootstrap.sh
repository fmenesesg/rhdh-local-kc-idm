#!/usr/bin/env bash
# Start FreeIPA, wait until healthy, then provision demo data via podman exec.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
REPO="$(cd "${ROOT}/.." && pwd)"
COMPOSE=(podman compose -f "${ROOT}/compose.yaml" --env-file "${ROOT}/.env")
DATA_DIR="${ROOT}/freeipa/data"
MARKER="${DATA_DIR}/.bootstrap-done"
MAX_WAIT="${MAX_WAIT_SECONDS:-1800}"
POLL="${POLL_SECONDS:-30}"

is_configured() {
  [[ -f "${DATA_DIR}/etc/ipa/default.conf" ]] && grep -q 'ipa_server_installed' "${DATA_DIR}/etc/ipa/default.conf" 2>/dev/null
}

wait_healthy() {
  local elapsed=0
  echo "Waiting for idm-lab-freeipa to become healthy (max ${MAX_WAIT}s)..."
  while (( elapsed < MAX_WAIT )); do
    local state health
    state="$(podman inspect idm-lab-freeipa --format '{{.State.Status}}' 2>/dev/null || echo missing)"
    health="$(podman inspect idm-lab-freeipa --format '{{if .State.Health}}{{.State.Health.Status}}{{else}}none{{end}}' 2>/dev/null || echo missing)"

    if [[ "${state}" == "exited" ]]; then
      echo "ERROR: idm-lab-freeipa exited." >&2
      podman logs idm-lab-freeipa 2>&1 | tail -30 >&2
      return 1
    fi

    if [[ "${health}" == "healthy" ]]; then
      echo "FreeIPA is healthy."
      return 0
    fi

    echo "  [${elapsed}s] status=${state} health=${health}"
    sleep "${POLL}"
    elapsed=$((elapsed + POLL))
  done

  echo "ERROR: timed out waiting for healthy FreeIPA." >&2
  return 1
}

run_bootstrap() {
  if [[ -f "${MARKER}" ]]; then
    echo "Bootstrap already done."
    return 0
  fi

  echo "Running demo data bootstrap inside idm-lab-freeipa..."
  podman exec \
    -e HOME=/tmp \
    -e IPA_REALM="${IPA_REALM:-LAB.LOCAL}" \
    -e IPA_DOMAIN="${IPA_DOMAIN:-lab.local}" \
    -e IPA_ADMIN_PASSWORD="${IPA_ADMIN_PASSWORD:-Secret123}" \
    -e DEMO_USER_PASSWORD="${DEMO_USER_PASSWORD:-Secret123}" \
    idm-lab-freeipa bash /scripts/bootstrap-demo-data.sh
}

cd "${REPO}"

if ! is_configured; then
  "${ROOT}/scripts/preflight-check.sh"
  if [[ ! -d "${DATA_DIR}/etc" ]]; then
    "${ROOT}/scripts/prepare-rootless-volumes.sh"
  fi
fi

echo "Starting FreeIPA..."
"${COMPOSE[@]}" up -d freeipa postgres keycloak

wait_healthy
podman exec idm-lab-freeipa bash /scripts/configure-lab-ui.sh /data
podman exec idm-lab-freeipa ipactl start httpd 2>/dev/null || true
run_bootstrap
"${ROOT}/scripts/verify-demo-data.sh"

echo "Waiting for Keycloak..."
"${ROOT}/scripts/wait-for-keycloak.sh"
"${ROOT}/scripts/bootstrap-keycloak.sh"
"${ROOT}/scripts/verify-keycloak.sh"

echo ""
echo "IDM lab is ready."
echo "  FreeIPA UI:  https://ipa.lab.local:8443/ipa/ui/"
echo "  Keycloak:    http://keycloak.lab.local:${KEYCLOAK_PORT:-8180}/admin"
echo "  Realm:       ${KEYCLOAK_REALM:-rhdh-lab}"
echo "  LDAP:        ldap://127.0.0.1:8389"
echo ""
echo "Add to /etc/hosts:"
echo "  127.0.0.1 ipa.lab.local keycloak.lab.local"
