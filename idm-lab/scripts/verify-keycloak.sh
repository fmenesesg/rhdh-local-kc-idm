#!/usr/bin/env bash
# Verify Keycloak realm, LDAP federation, and demo user login.
set -euo pipefail

CONTAINER="${KEYCLOAK_CONTAINER:-idm-lab-keycloak}"
REALM="${KEYCLOAK_REALM:-rhdh-lab}"
ADMIN="${KEYCLOAK_ADMIN:-admin}"
ADMIN_PASSWORD="${KEYCLOAK_ADMIN_PASSWORD:-admin}"
CLIENT_ID="${AUTH_OIDC_CLIENT_ID:-rhdh-local}"
CLIENT_SECRET="${AUTH_OIDC_CLIENT_SECRET:-change-me}"
KEYCLOAK_HOST="${KEYCLOAK_HOST:-keycloak.lab.local}"
KEYCLOAK_PORT="${KEYCLOAK_PORT:-8180}"
KEYCLOAK_BASE="${KEYCLOAK_BASE:-http://127.0.0.1:${KEYCLOAK_PORT}}"
DEMO_USER="${KEYCLOAK_TEST_USER:-alice}"
DEMO_PASSWORD="${DEMO_USER_PASSWORD:-Secret123}"

kcadm() {
  podman exec "${CONTAINER}" /opt/keycloak/bin/kcadm.sh "$@"
}

echo "Checking Keycloak realm ${REALM}..."
podman exec "${CONTAINER}" /opt/keycloak/bin/kcadm.sh config credentials \
  --server "http://localhost:8080" \
  --realm master \
  --user "${ADMIN}" \
  --password "${ADMIN_PASSWORD}" >/dev/null

kcadm get "realms/${REALM}" --fields realm,enabled | grep -q "${REALM}"

echo "Checking LDAP federation component..."
LDAP_ID="$(kcadm get components -r "${REALM}" -q name=freeipa -q providerId=ldap \
  --fields id --format csv --noquotes | head -1)"
[[ -n "${LDAP_ID}" ]]

echo "Checking federated user ${DEMO_USER}..."
kcadm get users -r "${REALM}" -q "username=${DEMO_USER}" --fields username | grep -q "${DEMO_USER}"

echo "Checking OIDC client ${CLIENT_ID}..."
kcadm get clients -r "${REALM}" -q "clientId=${CLIENT_ID}" --fields clientId | grep -q "${CLIENT_ID}"

echo "Testing password login via OIDC token endpoint..."
TOKEN="$(
  curl -sf -X POST "${KEYCLOAK_BASE}/realms/${REALM}/protocol/openid-connect/token" \
    -d "grant_type=password" \
    -d "client_id=${CLIENT_ID}" \
    -d "client_secret=${CLIENT_SECRET}" \
    -d "username=${DEMO_USER}" \
    -d "password=${DEMO_PASSWORD}" \
    | python3 -c "import sys,json; print(json.load(sys.stdin)['access_token'])"
)"
[[ -n "${TOKEN}" ]]

echo "Checking ldap_uuid claim in access token..."
python3 - <<PY
import base64, json, sys
token = "${TOKEN}".split(".")[1]
token += "=" * (-len(token) % 4)
payload = json.loads(base64.urlsafe_b64decode(token))
assert payload.get("preferred_username") == "${DEMO_USER}", payload
assert payload.get("ldap_uuid"), "missing ldap_uuid claim"
print("ldap_uuid:", payload["ldap_uuid"])
PY

echo "All Keycloak checks passed."
