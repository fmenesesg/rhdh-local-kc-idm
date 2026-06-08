#!/usr/bin/env bash
# Wait until Keycloak admin API responds.
set -euo pipefail

CONTAINER="${KEYCLOAK_CONTAINER:-idm-lab-keycloak}"
ADMIN="${KEYCLOAK_ADMIN:-admin}"
ADMIN_PASSWORD="${KEYCLOAK_ADMIN_PASSWORD:-admin}"
MAX_ATTEMPTS="${MAX_ATTEMPTS:-60}"
SLEEP_SECONDS="${SLEEP_SECONDS:-5}"

echo "Waiting for Keycloak admin API in ${CONTAINER} (max ${MAX_ATTEMPTS} attempts)..."

for attempt in $(seq 1 "${MAX_ATTEMPTS}"); do
  if podman exec "${CONTAINER}" /opt/keycloak/bin/kcadm.sh config credentials \
      --server "http://localhost:8080" \
      --realm master \
      --user "${ADMIN}" \
      --password "${ADMIN_PASSWORD}" >/dev/null 2>&1; then
    echo "Keycloak admin API ready (attempt ${attempt}/${MAX_ATTEMPTS})."
    exit 0
  fi
  echo "Attempt ${attempt}/${MAX_ATTEMPTS}: Keycloak not ready yet..."
  sleep "${SLEEP_SECONDS}"
done

echo "Timed out waiting for Keycloak admin API." >&2
exit 1
