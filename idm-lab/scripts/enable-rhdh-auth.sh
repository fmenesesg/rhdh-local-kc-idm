#!/usr/bin/env bash
# Enable RHDH OIDC + ldapOrg wiring for the idm-lab stack (PR3).
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
REPO="$(cd "${ROOT}/.." && pwd)"

APP_CONFIG_EXAMPLE="${ROOT}/configs/app-config.idm-lab.example.yaml"
APP_CONFIG_ACTIVE="${ROOT}/configs/app-config.idm-lab.yaml"
PLUGINS_INCLUDE="${ROOT}/configs/dynamic-plugins.idm-lab.yaml"
OVERRIDE="${REPO}/configs/dynamic-plugins/dynamic-plugins.override.yaml"
OVERRIDE_EXAMPLE="${REPO}/configs/dynamic-plugins/dynamic-plugins.override.example.yaml"
ENV_FILE="${ROOT}/.env"
ROOT_ENV="${REPO}/.env"

if [[ ! -f "${APP_CONFIG_EXAMPLE}" ]]; then
  echo "ERROR: missing ${APP_CONFIG_EXAMPLE}" >&2
  exit 1
fi

if [[ ! -f "${ENV_FILE}" ]]; then
  echo "ERROR: missing ${ENV_FILE}. Copy from idm-lab/.env.example first." >&2
  exit 1
fi

echo "Installing ${APP_CONFIG_ACTIVE}..."
cp "${APP_CONFIG_EXAMPLE}" "${APP_CONFIG_ACTIVE}"

if [[ ! -f "${OVERRIDE}" ]]; then
  echo "Creating ${OVERRIDE} from example..."
  cp "${OVERRIDE_EXAMPLE}" "${OVERRIDE}"
fi

PLUGINS_TEMPLATE="${ROOT}/configs/dynamic-plugins.idm-lab.yaml"

if ! grep -q "backstage-plugin-catalog-backend-module-ldap-dynamic" "${OVERRIDE}"; then
  echo "Enabling LDAP catalog dynamic plugin from ${PLUGINS_TEMPLATE}..."
  if [[ ! -f "${PLUGINS_TEMPLATE}" ]]; then
    echo "ERROR: missing ${PLUGINS_TEMPLATE}" >&2
    exit 1
  fi
  printf '\n' >>"${OVERRIDE}"
  tail -n +5 "${PLUGINS_TEMPLATE}" >>"${OVERRIDE}"
fi

# Export idm-lab secrets into repo .env for RHDH container (compose env_file).
touch "${ROOT_ENV}"
append_env() {
  local key="$1"
  local value="$2"
  if grep -q "^${key}=" "${ROOT_ENV}" 2>/dev/null; then
    sed -i "s|^${key}=.*|${key}=${value}|" "${ROOT_ENV}"
  else
    echo "${key}=${value}" >>"${ROOT_ENV}"
  fi
}

# shellcheck disable=SC1090
source "${ENV_FILE}"

append_env "SESSION_SECRET" "${SESSION_SECRET:-change-me-to-a-random-string-at-least-32-chars}"
append_env "AUTH_OIDC_CLIENT_ID" "${AUTH_OIDC_CLIENT_ID:-rhdh-local}"
append_env "AUTH_OIDC_CLIENT_SECRET" "${AUTH_OIDC_CLIENT_SECRET:-change-me}"
append_env "KEYCLOAK_METADATA_URL" "${KEYCLOAK_METADATA_URL:-http://keycloak.lab.local:8080/realms/rhdh-lab/.well-known/openid-configuration}"
append_env "LDAP_BIND_DN" "${LDAP_BIND_DN:-uid=ldap-bind,cn=users,cn=accounts,dc=lab,dc=local}"
append_env "LDAP_BIND_PASSWORD" "${LDAP_BIND_PASSWORD:-Secret123}"
append_env "LDAP_BIND_SECRET" "${LDAP_BIND_SECRET:-${LDAP_BIND_PASSWORD:-Secret123}}"
append_env "LDAP_CONNECTION_URL" "${LDAP_CONNECTION_URL:-ldap://172.28.0.10:389}"
append_env "LDAP_TARGET_URL" "${LDAP_TARGET_URL:-${LDAP_CONNECTION_URL:-ldap://172.28.0.10:389}}"
append_env "LDAP_USERS_DN" "${LDAP_USERS_DN:-cn=users,cn=accounts,dc=lab,dc=local}"
append_env "LDAP_GROUPS_DN" "${LDAP_GROUPS_DN:-cn=groups,cn=accounts,dc=lab,dc=local}"

echo ""
echo "RHDH auth wiring enabled."
echo ""
echo "Next steps:"
echo "  1. Ensure /etc/hosts has: 127.0.0.1 ipa.lab.local keycloak.lab.local"
echo "  2. Start full stack:"
echo "       ./idm-lab/scripts/up-with-rhdh.sh"
echo "  3. Verify:"
echo "       ./idm-lab/scripts/verify-rhdh-auth.sh"
echo ""
echo "Login at http://localhost:7007 with alice / Secret123 (OIDC)."
