#!/usr/bin/env bash
# Provision Keycloak realm rhdh-lab with FreeIPA LDAP federation.
# Idempotent: safe to re-run.
set -euo pipefail

CONTAINER="${KEYCLOAK_CONTAINER:-idm-lab-keycloak}"
REALM="${KEYCLOAK_REALM:-rhdh-lab}"
ADMIN="${KEYCLOAK_ADMIN:-admin}"
ADMIN_PASSWORD="${KEYCLOAK_ADMIN_PASSWORD:-admin}"
CLIENT_ID="${AUTH_OIDC_CLIENT_ID:-rhdh-local}"
CLIENT_SECRET="${AUTH_OIDC_CLIENT_SECRET:-change-me}"

LDAP_HOST="${LDAP_HOST:-ipa.lab.local}"
LDAP_PORT="${LDAP_PORT:-389}"
# Java LDAP in Keycloak fails against ipa.lab.local (SocketReset) — use bridge IP.
LDAP_CONNECTION_URL="${LDAP_CONNECTION_URL:-ldap://172.28.0.10:389}"
LDAP_BIND_DN="${LDAP_BIND_DN:-uid=ldap-bind,cn=users,cn=accounts,dc=lab,dc=local}"
LDAP_BIND_PASSWORD="${LDAP_BIND_PASSWORD:-Secret123}"
LDAP_USERS_DN="${LDAP_USERS_DN:-cn=users,cn=accounts,dc=lab,dc=local}"
LDAP_GROUPS_DN="${LDAP_GROUPS_DN:-cn=groups,cn=accounts,dc=lab,dc=local}"

KEYCLOAK_BASE="${KEYCLOAK_BASE:-http://127.0.0.1:${KEYCLOAK_PORT:-8180}}"

kcadm() {
  podman exec "${CONTAINER}" /opt/keycloak/bin/kcadm.sh "$@"
}

realm_exists() {
  kcadm get "realms/${REALM}" >/dev/null 2>&1
}

ldap_component_id() {
  kcadm get components -r "${REALM}" -q name=freeipa -q providerId=ldap \
    --fields id --format csv --noquotes 2>/dev/null | head -1
}

"$(dirname "$0")/wait-for-keycloak.sh"

echo "Creating realm ${REALM}..."
if ! realm_exists; then
  kcadm create realms -s "realm=${REALM}" -s enabled=true -s registrationAllowed=false \
    -s loginWithEmailAllowed=true -s duplicateEmailsAllowed=false \
    -s resetPasswordAllowed=false -s editUsernameAllowed=false \
    -s sslRequired=none
else
  echo "Realm ${REALM} already exists."
fi

if [[ -z "$(ldap_component_id)" ]]; then
  echo "Adding FreeIPA LDAP user federation (RHDS vendor)..."
  kcadm create components -r "${REALM}" \
    -s name=freeipa \
    -s providerId=ldap \
    -s providerType=org.keycloak.storage.UserStorageProvider \
    -s 'config.enabled=["true"]' \
    -s 'config.priority=["0"]' \
    -s 'config.fullSyncPeriod=["86400"]' \
    -s 'config.changedSyncPeriod=["3600"]' \
    -s 'config.batchSizeForSync=["1000"]' \
    -s 'config.editMode=["READ_ONLY"]' \
    -s 'config.syncRegistrations=["false"]' \
    -s 'config.vendor=["rhds"]' \
    -s 'config.usernameLDAPAttribute=["uid"]' \
    -s 'config.rdnLDAPAttribute=["uid"]' \
    -s 'config.uuidLDAPAttribute=["ipaUniqueID"]' \
    -s 'config.userObjectClasses=["inetOrgPerson, organizationalPerson"]' \
    -s "config.connectionUrl=[\"${LDAP_CONNECTION_URL}\"]" \
    -s "config.usersDn=[\"${LDAP_USERS_DN}\"]" \
    -s 'config.authType=["simple"]' \
    -s "config.bindDn=[\"${LDAP_BIND_DN}\"]" \
    -s "config.bindCredential=[\"${LDAP_BIND_PASSWORD}\"]" \
    -s 'config.searchScope=["1"]' \
    -s 'config.useTruststoreSpi=["ldapsOnly"]' \
    -s 'config.connectionPooling=["true"]' \
    -s 'config.pagination=["true"]' \
    -s "config.groupsDn=[\"${LDAP_GROUPS_DN}\"]" \
    -s 'config.groupNameLDAPAttribute=["cn"]' \
    -s 'config.groupObjectClasses=["groupOfNames"]' \
    -s 'config.membershipLDAPAttribute=["member"]' \
    -s 'config.membershipAttributeType=["DN"]' \
    -s 'config.mode=["READ_ONLY"]' \
    -s 'config.userRolesRetrieveStrategy=["LOAD_GROUPS_BY_MEMBER_ATTRIBUTE"]' \
    -s 'config.memberofLDAPAttribute=["memberOf"]'
else
  echo "LDAP federation component already exists."
fi

LDAP_ID="$(ldap_component_id)"
if [[ -z "${LDAP_ID}" ]]; then
  echo "ERROR: LDAP federation component not found after create." >&2
  exit 1
fi

if ! kcadm get components -r "${REALM}" -q name=ldap-uuid -q providerId=user-attribute-ldap-mapper \
    --fields id --format csv --noquotes 2>/dev/null | grep -q .; then
  echo "Adding ldap_uuid user attribute mapper..."
  kcadm create components -r "${REALM}" \
    -s name=ldap-uuid \
    -s providerId=user-attribute-ldap-mapper \
    -s providerType=org.keycloak.storage.ldap.mappers.LDAPStorageMapper \
    -s "parentId=${LDAP_ID}" \
    -s 'config."ldap.attribute"=["ipaUniqueID"]' \
    -s 'config."user.model.attribute"=["ldap_uuid"]' \
    -s 'config."read.only"=["true"]' \
    -s 'config."always.read.value.from.ldap"=["true"]'
fi

if ! kcadm get components -r "${REALM}" -q name=group-mapper -q providerId=group-ldap-mapper \
    --fields id --format csv --noquotes 2>/dev/null | grep -q .; then
  echo "Adding LDAP group mapper..."
  kcadm create components -r "${REALM}" \
    -s name=group-mapper \
    -s providerId=group-ldap-mapper \
    -s providerType=org.keycloak.storage.ldap.mappers.LDAPStorageMapper \
    -s "parentId=${LDAP_ID}" \
    -s 'config."groups.dn"=["'"${LDAP_GROUPS_DN}"'"]' \
    -s 'config."group.name.ldap.attribute"=["cn"]' \
    -s 'config."group.object.classes"=["groupOfNames"]' \
    -s 'config."membership.ldap.attribute"=["member"]' \
    -s 'config."membership.attribute.type"=["DN"]' \
    -s 'config.mode=["READ_ONLY"]' \
    -s 'config."user.roles.retrieve.strategy"=["LOAD_GROUPS_BY_MEMBER_ATTRIBUTE"]' \
    -s 'config."memberof.ldap.attribute"=["memberOf"]'
fi

echo "Triggering LDAP full sync..."
ADMIN_TOKEN="$(
  curl -sf -X POST "${KEYCLOAK_BASE}/realms/master/protocol/openid-connect/token" \
    -d client_id=admin-cli \
    -d "username=${ADMIN}" \
    -d "password=${ADMIN_PASSWORD}" \
    -d grant_type=password \
    | python3 -c "import sys,json; print(json.load(sys.stdin)['access_token'])"
)"
SYNC_RESULT="$(
  curl -sf -X POST \
    "${KEYCLOAK_BASE}/admin/realms/${REALM}/user-storage/${LDAP_ID}/sync?action=triggerFullSync" \
    -H "Authorization: Bearer ${ADMIN_TOKEN}"
)"
echo "${SYNC_RESULT}"

if ! kcadm get clients -r "${REALM}" -q "clientId=${CLIENT_ID}" --fields id --format csv --noquotes 2>/dev/null | grep -q .; then
  echo "Creating OIDC client ${CLIENT_ID} (for PR3 RHDH wiring)..."
  kcadm create clients -r "${REALM}" \
    -s "clientId=${CLIENT_ID}" \
    -s enabled=true \
    -s publicClient=false \
    -s "secret=${CLIENT_SECRET}" \
    -s 'redirectUris=["http://localhost:7007/*","http://127.0.0.1:7007/*"]' \
    -s 'webOrigins=["+"]' \
    -s standardFlowEnabled=true \
    -s directAccessGrantsEnabled=true \
    -s serviceAccountsEnabled=false
fi

CLIENT_UUID="$(kcadm get clients -r "${REALM}" -q "clientId=${CLIENT_ID}" \
  --fields id --format csv --noquotes | head -1)"
if [[ -n "${CLIENT_UUID}" ]] && ! kcadm get "clients/${CLIENT_UUID}/protocol-mappers/models" -r "${REALM}" \
    --fields name --format csv --noquotes 2>/dev/null | grep -qx ldap-uuid-claim; then
  echo "Adding ldap_uuid OIDC claim mapper on ${CLIENT_ID}..."
  ADMIN_TOKEN="$(
    curl -sf -X POST "${KEYCLOAK_BASE}/realms/master/protocol/openid-connect/token" \
      -d client_id=admin-cli \
      -d "username=${ADMIN}" \
      -d "password=${ADMIN_PASSWORD}" \
      -d grant_type=password \
      | python3 -c "import sys,json; print(json.load(sys.stdin)['access_token'])"
  )"
  curl -sf -X POST \
    "${KEYCLOAK_BASE}/admin/realms/${REALM}/clients/${CLIENT_UUID}/protocol-mappers/models" \
    -H "Authorization: Bearer ${ADMIN_TOKEN}" \
    -H "Content-Type: application/json" \
    -d '{"name":"ldap-uuid-claim","protocol":"openid-connect","protocolMapper":"oidc-usermodel-attribute-mapper","config":{"user.attribute":"ldap_uuid","claim.name":"ldap_uuid","jsonType.label":"String","access.token.claim":"true","id.token.claim":"true","userinfo.token.claim":"true"}}'
  echo
fi

echo "Keycloak bootstrap complete."
echo "  Admin console: http://${KEYCLOAK_HOST:-keycloak.lab.local}:${KEYCLOAK_PORT:-8180}/admin"
echo "  Realm: ${REALM}"
echo "  Test login: alice / ${DEMO_USER_PASSWORD:-Secret123}"
