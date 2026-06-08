#!/usr/bin/env bash
# Wrapper for the bootstrap sidecar: set up IPA client paths then provision demo data.
set -euo pipefail

export HOME="${HOME:-/tmp}"
mkdir -p "${HOME}/.ipa/log"

# Sidecar bypasses /usr/local/sbin/init — recreate /data → /etc symlinks for ipa CLI.
/usr/local/bin/populate-volume-from-template /data >/dev/null 2>&1 || true

exec /scripts/bootstrap-demo-data.sh
