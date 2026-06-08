#!/usr/bin/env bash
# Wait until the FreeIPA LDAP service responds on localhost.
set -euo pipefail

HOST="${LDAP_HOST:-localhost}"
PORT="${LDAP_PORT:-389}"
MAX_ATTEMPTS="${MAX_ATTEMPTS:-120}"
SLEEP_SECONDS="${SLEEP_SECONDS:-5}"

echo "Waiting for LDAP at ${HOST}:${PORT} (max ${MAX_ATTEMPTS} attempts)..."

for attempt in $(seq 1 "${MAX_ATTEMPTS}"); do
  if ldapsearch -x -H "ldap://${HOST}:${PORT}" -b "" -s base "(objectclass=*)" >/dev/null 2>&1; then
    echo "LDAP is ready (attempt ${attempt}/${MAX_ATTEMPTS})."
    exit 0
  fi
  echo "Attempt ${attempt}/${MAX_ATTEMPTS}: LDAP not ready yet..."
  sleep "${SLEEP_SECONDS}"
done

echo "Timed out waiting for LDAP at ${HOST}:${PORT}." >&2
exit 1
