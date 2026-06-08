#!/usr/bin/env bash
# Verify RHDH OIDC + ldapOrg integration with idm-lab.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
REPO="$(cd "${ROOT}/.." && pwd)"

RHDH_URL="${RHDH_URL:-http://localhost:7007}"
STATIC_TOKEN="${RHDH_STATIC_TOKEN:-development}"
KEYCLOAK_BASE="${KEYCLOAK_BASE:-http://127.0.0.1:${KEYCLOAK_PORT:-8180}}"
REALM="${KEYCLOAK_REALM:-rhdh-lab}"
CLIENT_ID="${AUTH_OIDC_CLIENT_ID:-rhdh-local}"
CLIENT_SECRET="${AUTH_OIDC_CLIENT_SECRET:-change-me}"
DEMO_USER="${KEYCLOAK_TEST_USER:-alice}"
DEMO_PASSWORD="${DEMO_USER_PASSWORD:-Secret123}"

echo "Checking RHDH health..."
curl -sf "${RHDH_URL}/healthcheck" >/dev/null

echo "Checking OIDC metadata..."
curl -sf "${KEYCLOAK_BASE}/realms/${REALM}/.well-known/openid-configuration" | grep -q '"issuer"'

echo "Checking Keycloak frontchannel :8180 from RHDH network (logout/revoke)..."
if podman ps --format '{{.Names}}' 2>/dev/null | grep -q '^rhdh$'; then
  podman exec rhdh sh -c \
    'curl -sf --connect-timeout 3 http://keycloak.lab.local:8180/realms/rhdh-lab/.well-known/openid-configuration >/dev/null' \
    || {
      echo "ERROR: RHDH cannot reach keycloak.lab.local:8180 (OIDC logout/revoke will fail)." >&2
      echo "Ensure idm-lab-keycloak-frontchannel-proxy is running (see idm-lab/compose.yaml)." >&2
      exit 1
    }
  echo "  keycloak.lab.local:8180 reachable from RHDH container"
fi

echo "Checking ldapOrg synced users in catalog..."
for attempt in $(seq 1 24); do
  USERS="$(
    curl -sf -H "Authorization: Bearer ${STATIC_TOKEN}" \
      "${RHDH_URL}/api/catalog/entities?filter=kind=User" \
      | python3 -c "import sys,json; data=json.load(sys.stdin); print(' '.join(e['metadata']['name'] for e in data if 'metadata' in e))" 2>/dev/null || true
  )"
  if echo "${USERS}" | grep -qw alice; then
    break
  fi
  echo "Waiting for ldapOrg sync (attempt ${attempt}/24)..."
  sleep 5
done
for user in alice bob carol; do
  echo "${USERS}" | grep -qw "${user}" || {
    echo "ERROR: catalog user ${user} not found (got: ${USERS})" >&2
    exit 1
  }
done

echo "Checking ldap_uuid annotation on alice..."
curl -sf -H "Authorization: Bearer ${STATIC_TOKEN}" \
  "${RHDH_URL}/api/catalog/entities/by-name/user/default/alice" \
  | python3 -c "
import json, sys
entity = json.load(sys.stdin)
ann = entity.get('metadata', {}).get('annotations', {})
uid = ann.get('backstage.io/ldap-uuid') or ann.get('ldap/id')
assert uid, f'no ldap uuid annotation on alice: {ann}'
print('alice ldap annotation:', uid)
"

echo "Checking OIDC password grant for ${DEMO_USER}..."
TOKEN="$(
  curl -sf -X POST "${KEYCLOAK_BASE}/realms/${REALM}/protocol/openid-connect/token" \
    -d "grant_type=password" \
    -d "client_id=${CLIENT_ID}" \
    -d "client_secret=${CLIENT_SECRET}" \
    -d "username=${DEMO_USER}" \
    -d "password=${DEMO_PASSWORD}" \
    | python3 -c "import sys,json; print(json.load(sys.stdin)['access_token'])"
)"
python3 - <<PY
import base64, json
token = "${TOKEN}".split(".")[1]
token += "=" * (-len(token) % 4)
payload = json.loads(base64.urlsafe_b64decode(token))
assert payload.get("ldap_uuid"), payload
print("ldap_uuid claim:", payload["ldap_uuid"])
PY

echo "All RHDH auth checks passed."
echo "Manual test: open ${RHDH_URL} and sign in with OIDC as ${DEMO_USER}."
