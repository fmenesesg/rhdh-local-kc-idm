#!/usr/bin/env bash
# Preflight checks before starting the idm-lab FreeIPA stack.
set -euo pipefail

HOSTNAME="${IPA_HOST:-ipa.lab.local}"
KEYCLOAK_HOST="${KEYCLOAK_HOST:-keycloak.lab.local}"
EXPECTED_IP="${IPA_EXPECTED_IP:-172.28.0.10}"
ERR=0

echo "Checking idm-lab preflight..."

if ! podman info --format '{{.Host.Security.Rootless}}' 2>/dev/null | grep -q true; then
  echo "WARN: Podman does not appear to be running rootless." >&2
fi

if grep -E "^127\.0\.0\.1[[:space:]]+${HOSTNAME}(\s|$)" /etc/hosts 2>/dev/null; then
  echo "WARN: /etc/hosts maps ${HOSTNAME} to 127.0.0.1 (OK — compose uses extra_hosts)." >&2
fi

if grep -E "^127\.0\.0\.1[[:space:]].*${KEYCLOAK_HOST}(\s|$)" /etc/hosts 2>/dev/null; then
  echo "NOTE: ${KEYCLOAK_HOST} reachable via 127.0.0.1 (OK for Keycloak UI from browser)."
else
  echo "NOTE: add '127.0.0.1 ${KEYCLOAK_HOST}' to /etc/hosts for Keycloak admin console from browser."
fi

if grep -E "^${EXPECTED_IP}[[:space:]]+${HOSTNAME}(\s|$)" /etc/hosts 2>/dev/null; then
  echo "NOTE: ${HOSTNAME} -> ${EXPECTED_IP} in /etc/hosts (OK for install)."
else
  echo "NOTE: no /etc/hosts entry for ${HOSTNAME} — OK for install (container uses extra_hosts)."
  echo "      After install, add '127.0.0.1 ${HOSTNAME}' for web UI from the browser."
fi

if [[ ! -f idm-lab/.env ]]; then
  echo "WARN: idm-lab/.env not found. Copy from idm-lab/.env.example" >&2
fi

if [[ $ERR -ne 0 ]]; then
  exit 1
fi

echo "Preflight OK."
