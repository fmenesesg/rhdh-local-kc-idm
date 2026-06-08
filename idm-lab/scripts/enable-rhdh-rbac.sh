#!/usr/bin/env bash
# Enable RHDH RBAC on top of idm-lab OIDC + ldapOrg wiring (Phase 5).
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
REPO="$(cd "${ROOT}/.." && pwd)"

APP_CONFIG_ACTIVE="${ROOT}/configs/app-config.idm-lab.yaml"
RBAC_APP_CONFIG="${ROOT}/configs/app-config.idm-lab-rbac.example.yaml"
RBAC_PLUGINS="${ROOT}/configs/dynamic-plugins.rbac.idm-lab.yaml"
RBAC_POLICIES="${ROOT}/configs/rbac-policies.csv"
OVERRIDE="${REPO}/configs/dynamic-plugins/dynamic-plugins.override.yaml"

if [[ ! -f "${RBAC_APP_CONFIG}" || ! -f "${RBAC_PLUGINS}" || ! -f "${RBAC_POLICIES}" ]]; then
  echo "ERROR: missing RBAC config templates under idm-lab/configs/" >&2
  exit 1
fi

if [[ ! -f "${APP_CONFIG_ACTIVE}" ]]; then
  echo "Auth config not found — running enable-rhdh-auth.sh first..."
  "${ROOT}/scripts/enable-rhdh-auth.sh"
fi

if ! grep -q "^permission:" "${APP_CONFIG_ACTIVE}" 2>/dev/null; then
  echo "Merging RBAC app-config into ${APP_CONFIG_ACTIVE}..."
  printf '\n' >>"${APP_CONFIG_ACTIVE}"
  cat "${RBAC_APP_CONFIG}" >>"${APP_CONFIG_ACTIVE}"
else
  echo "RBAC permission block already present in ${APP_CONFIG_ACTIVE}."
fi

if ! grep -qE '^[[:space:]]*- package:.*backstage-community-plugin-rbac' "${OVERRIDE}"; then
  echo "Enabling RBAC frontend dynamic plugin..."
  printf '\n' >>"${OVERRIDE}"
  tail -n +5 "${RBAC_PLUGINS}" >>"${OVERRIDE}"
else
  echo "RBAC frontend plugin already enabled in ${OVERRIDE}."
fi

echo ""
echo "RHDH RBAC wiring enabled."
echo ""
echo "Policies: ${RBAC_POLICIES}"
echo "  rhdh-admins     → role:default/rhdh-admin     (alice)"
echo "  rhdh-developers → role:default/rhdh-developer (bob)"
echo "  rhdh-viewers    → role:default/rhdh-viewer    (carol)"
echo ""
echo "Next steps:"
echo "  1. Recreate RHDH (plugins + permission framework reload):"
echo "       ./idm-lab/scripts/up-with-rhdh.sh"
echo "  2. Verify:"
echo "       ./idm-lab/scripts/verify-rhdh-rbac.sh"
echo ""
echo "Manual: sign in as carol and confirm Catalog Import / Create is restricted."
