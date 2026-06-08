#!/usr/bin/env bash
# Verify FreeIPA demo users/groups (requires kinit — ipa CLI always needs Kerberos).
set -euo pipefail

CONTAINER="${IPA_CONTAINER:-idm-lab-freeipa}"
ADMIN_PASSWORD="${IPA_ADMIN_PASSWORD:-Secret123}"
REALM="${IPA_REALM:-LAB.LOCAL}"

run_ipa() {
  podman exec "${CONTAINER}" bash -c "echo '${ADMIN_PASSWORD}' | kinit admin@${REALM} >/dev/null 2>&1 && ipa $*"
}

echo "Checking demo users..."
run_ipa user-show alice
run_ipa user-show bob
run_ipa user-show carol
run_ipa user-show ldap-bind

echo "Checking demo groups..."
run_ipa group-show rhdh-admins
run_ipa group-show rhdh-developers
run_ipa group-show rhdh-viewers

echo "All demo data present."
