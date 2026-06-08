# IDM Lab

Local FreeIPA + Keycloak stack for testing RHDH authentication against a Red Hat IDM-like environment.

**Demo guide (architecture, auth flows, step-by-step):** [`DEMO.md`](./DEMO.md)

## Prerequisites

- **Podman v5.4.1+ rootless** (recommended — same model as rhdh-local)
- cgroups v2 enabled (`/sys/fs/cgroup/cgroup.controllers` exists)
- `/etc/subuid` and `/etc/subgid` entries for your user (configured by default on Fedora)
- ~4 GB RAM free (FreeIPA first boot can take 10–20 minutes)
- `/etc/hosts` for **first install** — do not map `ipa.lab.local` to `127.0.0.1` (FreeIPA rejects loopback). Either omit the entry (compose `extra_hosts` is enough) or use:

  ```
  172.28.0.10 ipa.lab.local
  ```

- `/etc/hosts` for **web UI from the browser** (after install) — the bridge IP is often unreachable rootless; use localhost instead:

  ```
  127.0.0.1 ipa.lab.local
  ```

  Keycloak host entry for browser access:

  ```
  127.0.0.1 keycloak.lab.local
  ```

## Container image

Uses the official [freeipa/freeipa-server](https://hub.docker.com/r/freeipa/freeipa-server) image on **Fedora** (`fedora-43` by default). Public on Docker Hub — **no registry login or Red Hat subscription** required.

```bash
# optional override in idm-lab/.env
FREEIPA_IMAGE=freeipa/freeipa-server:fedora-43
```

Why Fedora and not RHEL? RHEL/UBI images need an active subscription (`rhsm`) to pull and update packages. Fedora matches the same FreeIPA/389-ds stack used in IDM demos and keeps the repo credential-free.

If you change `FREEIPA_IMAGE` after a successful install, reset the data volume (OS mismatch):

```bash
./idm-lab/scripts/reset-freeipa-data.sh
./idm-lab/scripts/up-and-bootstrap.sh
```

## Rootless Podman

Yes — this lab is designed for **rootless Podman**. The [official FreeIPA container](https://github.com/freeipa/freeipa-container) supports rootless mode; `podman run` without `--privileged` or cgroup host mounts is sufficient.

What we avoid (rootful-only patterns):

- `cgroup: host` and `/sys/fs/cgroup` bind mounts (Docker rootful workarounds)
- Privileged ports on the host (LDAP/API use `8389` and `8443`, not `389`/`443`)

If the data volume fails to initialize, run once before the first start:

```bash
./idm-lab/scripts/prepare-rootless-volumes.sh
```

Do **not** use the `:U` volume flag on `freeipa/data` — it re-chowns the tree on every container start and breaks Directory Server (UID 389) after the first restart.

Verify rootless mode:

```bash
podman info --format '{{.Host.Security.Rootless}}'   # should print true
```

Docker rootless is possible with cgroups v2 but is not the primary target for this lab.

## PR1: FreeIPA + demo data

```bash
./idm-lab/scripts/preflight-check.sh
mkdir -p idm-lab/freeipa/data
cp idm-lab/.env.example idm-lab/.env
./idm-lab/scripts/up-and-bootstrap.sh
```

`up-and-bootstrap.sh` starts FreeIPA, waits until healthy, provisions demo users, and verifies.

First start installs FreeIPA into `idm-lab/freeipa/data/` (gitignored). Subsequent starts reuse that volume.

If a previous attempt failed (container exits quickly with code 123), reset the volume and retry:

```bash
podman compose -f idm-lab/compose.yaml down
rm -rf idm-lab/freeipa/data
mkdir -p idm-lab/freeipa/data
podman compose -f idm-lab/compose.yaml --env-file idm-lab/.env up -d
```

### Verify

The `ipa` CLI requires Kerberos credentials — always `kinit admin` first:

```bash
./idm-lab/scripts/verify-demo-data.sh
```

Or manually:

```bash
podman exec idm-lab-freeipa bash -c 'echo Secret123 | kinit admin && ipa user-show alice'
```

Demo password for alice, bob, carol, and ldap-bind: `Secret123` (override with `DEMO_USER_PASSWORD` in `.env`).

FreeIPA web UI:

1. Add to `/etc/hosts`: `127.0.0.1 ipa.lab.local`
2. Open **exactly**: https://ipa.lab.local:8443/ipa/ui/ (the `:8443` port is required)
3. Login: `admin` / `Secret123` (or `alice` / `Secret123` after bootstrap)

If login returns **401 / "No session cookie found"**, reload Apache config:

```bash
podman exec idm-lab-freeipa systemctl reload httpd
```

If the page loads blank, restart the container so lab Apache overrides are mounted:

```bash
podman compose -f idm-lab/compose.yaml --env-file idm-lab/.env up -d freeipa
podman exec idm-lab-freeipa bash /scripts/configure-lab-ui.sh /data
podman exec idm-lab-freeipa ipactl start httpd
```

Alternative UI (FreeIPA 4.13+): https://ipa.lab.local:8443/ipa/modern-ui/

Rootless Podman cannot bind host ports 80/443; Apache rewrite rules redirect browsers to `:8080`/`:8443`. Lab Apache overrides (Referer normalization, session cookie paths) are installed by `configure-lab-ui.sh` after install — not mounted directly into `conf.d` because Fedora images do not ship httpd until install completes.

### Reset

```bash
./idm-lab/scripts/reset-idm-lab.sh
./idm-lab/scripts/up-and-bootstrap.sh
```

FreeIPA-only reset (keeps Keycloak DB):

```bash
./idm-lab/scripts/reset-freeipa-data.sh
```

## PR2: Keycloak + LDAP federation

Keycloak acts as an **RHBK stand-in**: OIDC login for RHDH (PR3) with users federated from FreeIPA via LDAP.

Images (public, no registry login):

| Service | Default image |
|---------|---------------|
| Keycloak | `quay.io/keycloak/keycloak:26.0` |
| PostgreSQL | `docker.io/library/postgres:16-alpine` |

```bash
mkdir -p idm-lab/keycloak/postgres-data
./idm-lab/scripts/up-and-bootstrap.sh   # starts FreeIPA + Keycloak + bootstraps both
```

Or on an already-running FreeIPA stack:

```bash
podman compose -f idm-lab/compose.yaml --env-file idm-lab/.env up -d postgres keycloak
./idm-lab/scripts/bootstrap-keycloak.sh
./idm-lab/scripts/verify-keycloak.sh
```

### Verify

```bash
./idm-lab/scripts/verify-keycloak.sh
```

Checks realm `rhdh-lab`, LDAP federation, federated user `alice`, and OIDC password login with `ldap_uuid` claim.

### Access

Add to `/etc/hosts`:

```
127.0.0.1 ipa.lab.local keycloak.lab.local
```

| Service | URL | Credentials |
|---------|-----|-------------|
| Keycloak admin | http://keycloak.lab.local:8180/admin | `admin` / `admin` |
| Realm login | http://keycloak.lab.local:8180/realms/rhdh-lab/account | `alice` / `Secret123` |
| OIDC metadata | http://keycloak.lab.local:8180/realms/rhdh-lab/.well-known/openid-configuration | — |

Port **8180** is used because FreeIPA already publishes HTTP on host **8080**.

Keycloak hostname v2 (`KC_HOSTNAME` + `KC_HOSTNAME_BACKCHANNEL_DYNAMIC`) advertises **:8180** for browser login URLs and **:8080** for backchannel token/JWKS calls from RHDH on the Docker network. Without this split, OIDC popups redirect to `:8080` and hit FreeIPA instead of Keycloak.

The `keycloak-frontchannel-proxy` sidecar (socat) forwards **:8180 → :8080** on the Docker network so RHDH can reach OIDC logout/revocation URLs (`revocation_endpoint` uses the frontchannel port). Host browser access still uses `127.0.0.1:8180` → container `:8080`.

`KEYCLOAK_METADATA_URL` uses `keycloak.lab.local:8080` (RHDH joins the idm-lab network via `compose.rhdh-integration.yaml`).

LDAP federation settings (FreeIPA / RHDS vendor): (Docker bridge IP — Keycloak Java LDAP fails with `ipa.lab.local`)
- Bind DN: `uid=ldap-bind,cn=users,cn=accounts,dc=lab,dc=local`
- UUID attribute: `ipaUniqueID` → claim `ldap_uuid` (for PR3 catalog matching)
- OIDC client `rhdh-local` pre-created for RHDH wiring

## PR3: RHDH OIDC + ldapOrg wiring

Hybrid auth (production IDM + RHBK pattern):

- **Login:** OIDC via Keycloak (`oidcLdapUuidMatchingAnnotation`)
- **Catalog:** `ldapOrg` from FreeIPA (`ipaUniqueID`)

Default `compose.yaml` is unchanged — integration is opt-in.

```bash
./idm-lab/scripts/up-and-bootstrap.sh      # PR1+PR2
./idm-lab/scripts/enable-rhdh-auth.sh      # copy configs + plugins
./idm-lab/scripts/enable-rhdh-rbac.sh      # optional: RBAC policies + UI
./idm-lab/scripts/up-with-rhdh.sh          # start RHDH on idm-lab network
./idm-lab/scripts/verify-rhdh-auth.sh
./idm-lab/scripts/verify-rhdh-rbac.sh      # if RBAC enabled
```

`/etc/hosts`: `127.0.0.1 ipa.lab.local keycloak.lab.local`

Manual test: http://localhost:7007 → Sign in with OIDC → `alice` / `Secret123`

| File | Purpose |
|------|---------|
| `idm-lab/configs/app-config.idm-lab.example.yaml` | OIDC auth + sign-in resolver |
| `idm-lab/configs/app-config.idm-lab-rbac.example.yaml` | RBAC `permission` block |
| `idm-lab/configs/rbac-policies.csv` | Casbin CSV: groups → roles → permissions |
| `idm-lab/configs/dynamic-plugins.idm-lab.yaml` | LDAP plugin `pluginConfig` template |
| `idm-lab/configs/dynamic-plugins.rbac.idm-lab.yaml` | RBAC frontend plugin wiring |
| `idm-lab/compose.rhdh-integration.yaml` | RHDH ↔ idm-lab network |

`KEYCLOAK_METADATA_URL` uses `keycloak.lab.local:8080` (RHDH joins the idm-lab network via `compose.rhdh-integration.yaml`).

## PR4: RHDH RBAC (group → role policies)

Maps ldapOrg groups to RBAC roles via CSV (`rbac-policies.csv`):

- `rhdh-admins` → full catalog + scaffolder + RBAC admin UI
- `rhdh-developers` → read/create catalog + scaffolder
- `rhdh-viewers` → read-only

RBAC backend is bundled in the RHDH image; enable the frontend plugin via `enable-rhdh-rbac.sh`.

## Roadmap

| PR | Scope |
|----|-------|
| PR1 | FreeIPA + bootstrap (this document) |
| PR2 | Keycloak + LDAP federation |
| PR3 | RHDH OIDC + ldapOrg wiring + full docs (this document) |
| PR4 | RBAC policies + verification (this document) |
