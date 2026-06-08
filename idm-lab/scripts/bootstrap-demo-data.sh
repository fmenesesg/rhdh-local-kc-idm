#!/usr/bin/env bash
# Provision demo users, groups, and ldap-bind service account in FreeIPA.
# Idempotent: safe to re-run; skips entities that already exist.
set -euo pipefail

export HOME="${HOME:-/tmp}"
mkdir -p "${HOME}/.ipa/log"

REALM="${IPA_REALM:-LAB.LOCAL}"
DOMAIN="${IPA_DOMAIN:-lab.local}"
ADMIN_PASSWORD="${IPA_ADMIN_PASSWORD:?IPA_ADMIN_PASSWORD is required}"
DEMO_PASSWORD="${DEMO_USER_PASSWORD:-Secret123}"
MARKER_FILE="/data/.bootstrap-done"

if [[ -f "${MARKER_FILE}" ]]; then
  echo "Bootstrap already completed (${MARKER_FILE} exists). Skipping."
  exit 0
fi

write_krb5_conf() {
  # Inside a configured server container, keep the installed krb5.conf.
  if [[ -e /etc/ipa/default.conf ]]; then
    return 0
  fi
  cat >/etc/krb5.conf <<EOF
[libdefaults]
 default_realm = ${REALM}
 dns_lookup_realm = false
 dns_lookup_kdc = false
 rdns = false

[realms]
 ${REALM} = {
  kdc = localhost:88
  admin_server = localhost:749
  master_kdc = localhost:88
 }

[domain_realm]
 .${DOMAIN} = ${REALM}
 ${DOMAIN} = ${REALM}
EOF
}

ensure_group() {
  local name="$1"
  local desc="$2"
  if ipa group-show "${name}" >/dev/null 2>&1; then
    echo "Group ${name} already exists."
  else
    ipa group-add "${name}" --desc="${desc}"
  fi
}

ensure_user() {
  local uid="$1"
  local first="$2"
  local last="$3"
  local email="$4"
  if ipa user-show "${uid}" >/dev/null 2>&1; then
    echo "User ${uid} already exists."
    if ipa user-show "${uid}" | grep -q 'Password: False'; then
      set_user_password "${uid}"
    fi
  else
    ipa user-add "${uid}" --first="${first}" --last="${last}" --email="${email}"
    set_user_password "${uid}"
  fi
}

add_member() {
  local group="$1"
  local user="$2"
  if ipa group-show "${group}" | grep -q "Member users:.*${user}"; then
    echo "${user} already in ${group}."
  else
    ipa group-add-member "${group}" --users="${user}"
  fi
}

set_user_password() {
  local uid="$1"
  printf '%s\n%s\n' "${DEMO_PASSWORD}" "${DEMO_PASSWORD}" | ipa user-mod "${uid}" --password
}

write_krb5_conf
"$(dirname "$0")/wait-for-ipa.sh"

echo "Waiting for Kerberos (kinit admin)..."
for attempt in $(seq 1 60); do
  if echo "${ADMIN_PASSWORD}" | kinit "admin@${REALM}" 2>/dev/null; then
    echo "Kerberos ready (attempt ${attempt})."
    break
  fi
  if [[ "${attempt}" -eq 60 ]]; then
    echo "Timed out waiting for Kerberos admin@${REALM}." >&2
    exit 1
  fi
  echo "Attempt ${attempt}/60: KDC not ready yet..."
  sleep 10
done

echo "Waiting for IPA admin API..."

ensure_group "rhdh-admins" "RHDH platform administrators"
ensure_group "rhdh-developers" "RHDH developers"
ensure_group "rhdh-viewers" "RHDH read-only users"

ensure_user "alice" "Alice" "Admin" "alice@${DOMAIN}"
ensure_user "bob" "Bob" "Developer" "bob@${DOMAIN}"
ensure_user "carol" "Carol" "Viewer" "carol@${DOMAIN}"
ensure_user "ldap-bind" "LDAP" "Bind" "ldap-bind@${DOMAIN}"
set_user_password "ldap-bind"

add_member "rhdh-admins" "alice"
add_member "rhdh-developers" "bob"
add_member "rhdh-viewers" "carol"

ensure_ldap_bind_read() {
  local role
  for role in "System: Read Users and Groups" "System: Read Group Membership"; do
    if ipa role-show "${role}" >/dev/null 2>&1; then
      if ipa role-show "${role}" | grep -q "Member users:.*ldap-bind"; then
        echo "ldap-bind already in ${role}."
      else
        ipa role-add-member "${role}" --users=ldap-bind
      fi
    fi
  done
}

ensure_ldap_bind_read

touch "${MARKER_FILE}"
echo "Bootstrap complete. Demo users: alice, bob, carol (password: ${DEMO_PASSWORD})"
