#!/usr/bin/env bash
# Install lab Apache overrides for rootless ports (8080/8443) and Referer normalization.
# Do not patch xmlrpc_uri — the ipa CLI on the server connects on port 443 inside
# the container; browser API calls use relative URLs and Apache rewrites.
set -euo pipefail

DATA="${1:-/data}"
CONF="${DATA}/etc/ipa/default.conf"

if [[ ! -f "${CONF}" ]]; then
  echo "Skip lab UI config: ${CONF} not found (install not finished?)."
  exit 0
fi

LAB_APACHE="/scripts/lab"
if [[ -d /etc/httpd/conf.d && -d "${LAB_APACHE}" ]]; then
  echo "Installing lab Apache overrides into /etc/httpd/conf.d/..."
  install -m 644 "${LAB_APACHE}/ipa-rewrite.conf" /etc/httpd/conf.d/ipa-rewrite.conf
  install -m 644 "${LAB_APACHE}/zz-ipa-lab-headers.conf" /etc/httpd/conf.d/zz-ipa-lab-headers.conf
else
  echo "Skip Apache overrides: httpd or ${LAB_APACHE} not ready."
fi
