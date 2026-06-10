#!/usr/bin/env bash
# Verify RHDH RBAC integration with idm-lab groups and CSV policies.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"

RHDH_URL="${RHDH_URL:-http://localhost:7007}"
STATIC_TOKEN="${RHDH_STATIC_TOKEN:-development}"

echo "Running base auth checks..."
"${ROOT}/scripts/verify-rhdh-auth.sh"

echo "Checking RBAC policies are loaded..."
POLICIES="$(
  curl -sf -H "Authorization: Bearer ${STATIC_TOKEN}" \
    "${RHDH_URL}/api/permission/policies" 2>/dev/null || true
)"
if [[ -z "${POLICIES}" ]]; then
  echo "ERROR: /api/permission/policies returned empty — is permission.enabled true?" >&2
  echo "Run ./idm-lab/scripts/enable-rhdh-rbac.sh and ./idm-lab/scripts/up-with-rhdh.sh" >&2
  exit 1
fi

python3 - <<'PY' "${POLICIES}"
import json, sys
policies = json.loads(sys.argv[1])
refs = {p.get("entityReference", "") for p in policies}
needed = {
    "role:default/rhdh-admin",
    "role:default/rhdh-developer",
    "role:default/rhdh-viewer",
}
missing = sorted(needed - refs)
if missing:
    raise SystemExit(f"ERROR: missing RBAC roles in policies: {missing}")
print("RBAC roles present:", ", ".join(sorted(needed)))
PY

check_role_policy() {
  local role="$1"
  local permission="$2"
  local expect="$3"
  local policies
  policies="$(
    curl -sf -H "Authorization: Bearer ${STATIC_TOKEN}" \
      "${RHDH_URL}/api/permission/policies/${role//:/\/}" 2>/dev/null || true
  )"
  python3 - <<PY "${policies}" "${permission}" "${expect}"
import json, sys
policies = json.loads(sys.argv[1])
permission = sys.argv[2]
expect = sys.argv[3]
for p in policies:
    if p.get("permission") == permission and p.get("effect") == expect:
        print(f"  {permission} → {expect}")
        break
else:
    raise SystemExit(f"ERROR: {permission} {expect} not found for role policies")
PY
}

echo "Checking role permission matrix (from CSV)..."
check_role_policy "role:default/rhdh-admin" "catalog.entity.create" "allow"
check_role_policy "role:default/rhdh-admin" "adoption-insights.events.read" "allow"
check_role_policy "role:default/rhdh-developer" "catalog.entity.create" "allow"

VIEWER_POLICIES="$(
  curl -sf -H "Authorization: Bearer ${STATIC_TOKEN}" \
    "${RHDH_URL}/api/permission/policies/role/default/rhdh-viewer" 2>/dev/null || true
)"
python3 - <<'PY' "${VIEWER_POLICIES}"
import json, sys
policies = json.loads(sys.argv[1])
for p in policies:
    if p.get("permission") == "catalog.entity.create":
        raise SystemExit("ERROR: viewer role must not allow catalog.entity.create")
print("  catalog.entity.create → denied (no policy)")
PY

echo "Checking group → role bindings in catalog..."
for group in rhdh-admins rhdh-developers rhdh-viewers; do
  curl -sf -H "Authorization: Bearer ${STATIC_TOKEN}" \
    "${RHDH_URL}/api/catalog/entities/by-name/group/default/${group}" >/dev/null \
    || { echo "ERROR: catalog group ${group} not found" >&2; exit 1; }
  echo "  group:default/${group} OK"
done

echo "Checking ldapOrg group membership..."
python3 - <<'PY'
import json, urllib.request

base = "http://localhost:7007"
token = "development"
headers = {"Authorization": f"Bearer {token}"}

def fetch_group(name):
    req = urllib.request.Request(
        f"{base}/api/catalog/entities/by-name/group/default/{name}",
        headers=headers,
    )
    with urllib.request.urlopen(req) as resp:
        return json.load(resp)

expected = {
    "rhdh-admins": "alice",
    "rhdh-developers": "bob",
    "rhdh-viewers": "carol",
}
for group, user in expected.items():
    entity = fetch_group(group)
    members = entity.get("relations") or []
    user_refs = {
        r["targetRef"]
        for r in members
        if r.get("type") == "hasMember" and r.get("targetRef", "").startswith("user:")
    }
    want = f"user:default/{user}"
    if want not in user_refs:
        raise SystemExit(f"ERROR: {want} not in group:default/{group} (relations: {user_refs})")
    print(f"  {user} ∈ group:default/{group}")
PY

echo ""
echo "All RBAC checks passed."
echo "Manual: sign in as carol — Catalog Import should be restricted; as alice open ${RHDH_URL}/rbac"
