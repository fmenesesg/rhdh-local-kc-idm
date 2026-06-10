# Demo: Autenticación y RBAC en RHDH con Red Hat IDM + RHBK (local)

Esta demo reproduce **localmente** el patrón híbrido de **autenticación y autorización** que se usa en producción con **Red Hat Identity Management (IDM / FreeIPA)** y **Red Hat Build of Keycloak (RHBK)**.

El objetivo es validar, sin infraestructura real, el flujo completo:

1. **Iniciar sesión** en Red Hat Developer Hub (RHDH) vía OIDC (Keycloak).
2. **Ser reconocido** en el catálogo gracias al matching UUID entre el token OIDC y las entidades LDAP.
3. **Heredar grupos** sincronizados desde IDM (`ldapOrg`) y **aplicar RBAC** (roles → permisos).
4. **Cerrar sesión** correctamente (revocación OIDC) y cambiar de usuario demo.

> **Nota:** Esta demo es solo para desarrollo y pruebas. No sustituye un despliegue productivo de IDM, RHBK ni RHDH.

Documentación operativa (troubleshooting, reset, rootless Podman): [`idm-lab/README.md`](./README.md).

### Estado del lab

| Capacidad | Script de verificación | Estado |
|-----------|------------------------|--------|
| FreeIPA + usuarios/grupos demo | `verify-demo-data.sh` | ✅ |
| Keycloak + federación LDAP | `verify-keycloak.sh` | ✅ |
| RHDH OIDC + ldapOrg | `verify-rhdh-auth.sh` | ✅ |
| RBAC (grupos → roles → permisos) | `verify-rhdh-rbac.sh` | ✅ |
| Logout OIDC (revoke en `:8180`) | manual + check en `verify-rhdh-auth.sh` | ✅ |

---

## Qué simula cada componente

| Componente local | Simula en producción | Rol en la demo |
|------------------|----------------------|----------------|
| **FreeIPA** (`freeipa/freeipa-server`) | Red Hat IDM | Directorio LDAP/Kerberos; usuarios, grupos y `ipaUniqueID` |
| **Keycloak** (`quay.io/keycloak/keycloak`) | RHBK | IdP OIDC; federación LDAP hacia FreeIPA |
| **keycloak-frontchannel-proxy** (socat) | — | Reenvía `:8180` → `:8080` en red Docker (logout/revoke OIDC) |
| **PostgreSQL** | Base de datos de RHBK | Persistencia del realm Keycloak |
| **RHDH** (`rhdh-local`) | Red Hat Developer Hub | Portal; OIDC + catálogo `ldapOrg` + RBAC |

### Modelo híbrido (decisión de diseño)

RHDH 1.9 **separa autenticación y aprovisionamiento**:

| Capa | Mecanismo | Origen de datos |
|------|-----------|-----------------|
| **Login** | OIDC (`auth.providers.oidc`) | Keycloak → realm `rhdh-lab` |
| **Catálogo** | `ldapOrg` (plugin LDAP dinámico) | FreeIPA directo (`ipaUniqueID`) |
| **Matching** | `oidcLdapUuidMatchingAnnotation` | Claim `ldap_uuid` ↔ anotación `backstage.io/ldap-uuid` |
| **Autorización (RBAC)** | Plugin RBAC + CSV (`permission.enabled`) | Grupos IDM → roles → permisos catálogo/scaffolder |

---

## Diagrama de arquitectura

Redes Docker/Podman y puertos expuestos al host:

```mermaid
flowchart TB
    subgraph Host["Tu máquina (host)"]
        Browser["Navegador"]
    end

    subgraph RHDHNet["Red rhdh-local_default"]
        RHDH["RHDH<br/>:7007"]
        Plugins["install-dynamic-plugins<br/>(job)"]
    end

    subgraph IDMLab["Red idm-lab (172.28.0.0/24)"]
        IPA["FreeIPA<br/>ipa.lab.local<br/>172.28.0.10<br/>LDAP :389 / UI :8443"]
        KC["Keycloak<br/>keycloak.lab.local<br/>172.28.0.20<br/>HTTP :8080"]
        Proxy["frontchannel-proxy<br/>:8180 → :8080"]
        PG["PostgreSQL<br/>172.28.0.21"]
    end

    Browser -->|"http://localhost:7007"| RHDH
    Browser -->|"UI admin / login<br/>host :8180 → KC:8080"| KC
    Browser -->|"UI IDM<br/>:8443 → IPA:443"| IPA

    RHDH ---|"compose.rhdh-integration.yaml"| IDMLab
    Plugins -.->|"instala plugins LDAP + RBAC"| RHDH

    RHDH -->|"OIDC tokens/JWKS<br/>keycloak.lab.local:8080"| KC
    RHDH -->|"OIDC logout/revoke<br/>keycloak.lab.local:8180"| Proxy
    Proxy --> KC
    RHDH -->|"ldapOrg sync<br/>ldap://172.28.0.10:389"| IPA

    KC -->|"LDAP federation<br/>ldap://172.28.0.10:389"| IPA
    KC --> PG

    style IPA fill:#e8f4fd,stroke:#0066cc
    style KC fill:#fff3e0,stroke:#e65100
    style RHDH fill:#fce4ec,stroke:#c62828
    style PG fill:#f3e5f5,stroke:#6a1b9a
```

### Puertos en el host (rootless Podman)

| Servicio | URL desde el navegador | Credenciales demo |
|----------|------------------------|-------------------|
| RHDH | http://localhost:7007 | OIDC → `alice` / `Secret123` |
| Keycloak Admin | http://keycloak.lab.local:8180/admin | `admin` / `admin` |
| Keycloak (realm) | http://keycloak.lab.local:8180/realms/rhdh-lab/account | `alice` / `Secret123` |
| FreeIPA UI | https://ipa.lab.local:8443/ipa/ui/ | `admin` o `alice` / `Secret123` |

Requiere en `/etc/hosts`:

```
127.0.0.1 ipa.lab.local keycloak.lab.local
```

---

## Flujo de autenticación y autorización

### 1. Aprovisionamiento del catálogo (en background)

Antes (o en paralelo) al primer login, RHDH sincroniza usuarios y grupos desde FreeIPA:

```mermaid
sequenceDiagram
    participant RHDH as RHDH Backend
    participant IPA as FreeIPA (IDM)
    participant Cat as Software Catalog

    Note over RHDH,IPA: Tarea programada ldapOrg (cada 5 min + al arrancar)

    RHDH->>IPA: LDAP bind (uid=ldap-bind, ...)
    RHDH->>IPA: Search users (cn=users,... filter uid=*)
    RHDH->>IPA: Search groups (cn=groups,...)
    IPA-->>RHDH: Entradas + ipaUniqueID
    RHDH->>Cat: User/Group entities<br/>annotation backstage.io/ldap-uuid
```

Cada usuario del catálogo lleva la anotación `backstage.io/ldap-uuid` con el valor de `ipaUniqueID` de FreeIPA.

### 2. Login OIDC y matching de identidad

Cuando el usuario hace clic en **Sign in with OIDC**:

```mermaid
sequenceDiagram
    actor User as Usuario (alice)
    participant Browser as Navegador
    participant RHDH as RHDH
    participant KC as Keycloak (RHBK)
    participant IPA as FreeIPA (IDM)
    participant Cat as Catálogo RHDH

    User->>Browser: Abre localhost:7007
    Browser->>RHDH: GET /
    RHDH-->>Browser: Redirect → Keycloak authorize URL

    Browser->>KC: Login (alice / Secret123)
    KC->>IPA: Validar credenciales vía LDAP federation
    IPA-->>KC: Usuario + ipaUniqueID
    KC-->>Browser: Authorization code → tokens OIDC<br/>claim ldap_uuid = ipaUniqueID

    Browser->>RHDH: Callback con code
    RHDH->>KC: Intercambio code + validación JWT
    RHDH->>Cat: Buscar User con<br/>backstage.io/ldap-uuid = ldap_uuid del token
    Cat-->>RHDH: user:default/alice
    RHDH-->>Browser: Sesión autenticada ✅
```

**Resolver:** `oidcLdapUuidMatchingAnnotation` con `ldapUuidKey: ldap_uuid`.

Si el UUID del token no coincide con ningún usuario del catálogo, el login falla aunque las credenciales sean correctas en Keycloak. Por eso **ldapOrg debe estar sincronizado antes**.

### 3. Autorización (RBAC)

El plugin **RBAC** de RHDH mapea roles a grupos del catálogo (`rhdh-admins`, `rhdh-developers`, `rhdh-viewers`) y evalúa permisos en cada acción.

```mermaid
flowchart LR
    subgraph IDM["FreeIPA / ldapOrg"]
        G1["group: rhdh-admins"]
        G2["group: rhdh-developers"]
        G3["group: rhdh-viewers"]
    end

    subgraph RBAC["RHDH RBAC (CSV)"]
        R1["role: rhdh-admin"]
        R2["role: rhdh-developer"]
        R3["role: rhdh-viewer"]
    end

    subgraph Perm["Permisos"]
        P1["catalog read/create"]
        P2["scaffolder tasks"]
    end

    G1 --> R1
    G2 --> R2
    G3 --> R3
    R1 --> P1
    R2 --> P1
    R3 -->|"solo read"| P1
    R1 & R2 --> P2
```

Políticas en `idm-lab/configs/rbac-policies.csv`:

| Grupo IDM | Usuario demo | Rol RHDH | Permisos |
|-----------|--------------|----------|----------|
| `rhdh-admins` | alice | `rhdh-admin` | Catálogo completo + scaffolder + RBAC + Adoption Insights |
| `rhdh-developers` | bob | `rhdh-developer` | Lectura + registro en catálogo + scaffolder |
| `rhdh-viewers` | carol | `rhdh-viewer` | Solo lectura |

Habilitación: `./idm-lab/scripts/enable-rhdh-rbac.sh` (requiere auth habilitado).

### 4. Logout OIDC

Al cerrar sesión, RHDH revoca el refresh token en Keycloak (`revocation_endpoint`, puerto **8180** en metadatos). El sidecar `keycloak-frontchannel-proxy` expone ese puerto dentro de la red Docker para que el backend de RHDH no reciba `ECONNREFUSED`.

Flujo manual: **Settings → Sign out** → vuelve a la pantalla de login → inicia sesión con otro usuario demo (`bob`, `carol`).

---

## Datos de demo

Usuarios y grupos creados por `bootstrap-demo-data.sh`:

| Usuario | Contraseña | Grupos RHDH | Perfil |
|---------|------------|-------------|--------|
| `alice` | `Secret123` | `rhdh-admins` | Administradora de plataforma |
| `bob` | `Secret123` | `rhdh-developers` | Desarrollador |
| `carol` | `Secret123` | `rhdh-viewers` | Solo lectura |
| `ldap-bind` | `Secret123` | — | Cuenta de servicio (LDAP bind; no login humano) |
| `admin` | `Secret123` | — | Administrador FreeIPA |

Grupos: `rhdh-admins`, `rhdh-developers`, `rhdh-viewers`.

---

## Cómo ejecutar la demo (paso a paso)

Recorrido completo verificado en RHDH 1.9 + Podman rootless.

### Prerrequisitos

- Podman v5.4.1+ **rootless** (recomendado)
- ~4 GB RAM libres (primer arranque de FreeIPA: 10–20 min)
- `/etc/hosts` con `127.0.0.1 ipa.lab.local keycloak.lab.local`

### Paso 1 — Levantar el lab de identidad (FreeIPA + Keycloak)

Desde la raíz del repo:

```bash
mkdir -p idm-lab/freeipa/data idm-lab/keycloak/postgres-data
cp idm-lab/.env.example idm-lab/.env
./idm-lab/scripts/up-and-bootstrap.sh
```

Verifica:

```bash
./idm-lab/scripts/verify-demo-data.sh
./idm-lab/scripts/verify-keycloak.sh
```

### Paso 2 — Habilitar auth y RBAC en RHDH

```bash
./idm-lab/scripts/enable-rhdh-auth.sh
./idm-lab/scripts/enable-rhdh-rbac.sh
```

- **Auth:** OIDC + plugin LDAP (`ldapOrg`) + matching UUID.
- **RBAC:** `permission.enabled`, `rbac-policies.csv`, UI en `/rbac` (menú **Administration → RBAC**).

### Paso 3 — Levantar RHDH integrado con el lab

```bash
./idm-lab/scripts/up-with-rhdh.sh
```

Este script:

1. Asegura que idm-lab está arriba (incluye `keycloak-frontchannel-proxy`).
2. Recrea RHDH en la red `idm-lab` (`compose.rhdh-integration.yaml`).
3. Reinstala plugins dinámicos (LDAP catalog + RBAC).
4. Ejecuta `verify-rhdh-auth.sh` y `verify-rhdh-rbac.sh`.

### Paso 4 — Prueba manual en el navegador

**Administradora (alice)**

1. Abre http://localhost:7007 → **Sign in with OIDC** → `alice` / `Secret123`
2. Comprueba identidad en Settings y acceso a **Administration → RBAC** (`/rbac`)
3. **Sign out** (Settings) — debe completar sin error 500

**Desarrollador (bob)**

1. Login OIDC como `bob` / `Secret123`
2. Catálogo y scaffolder accesibles; puede registrar componentes

**Visor (carol)**

1. Login OIDC como `carol` / `Secret123`
2. Catálogo legible; **Catalog Import** / registro restringido (solo lectura)

### Paso 5 — Verificación automatizada

```bash
./idm-lab/scripts/verify-rhdh-auth.sh
./idm-lab/scripts/verify-rhdh-rbac.sh
```

Comprueba auth:

- Health de RHDH
- Metadata OIDC de Keycloak
- `keycloak.lab.local:8180` alcanzable desde RHDH (logout/revoke)
- Usuarios `alice`, `bob`, `carol` en el catálogo
- Anotación `backstage.io/ldap-uuid` en alice
- Claim `ldap_uuid` en token OIDC (coincide con el catálogo)

Comprueba RBAC:

- Políticas CSV cargadas (`/api/permission/policies`)
- Roles `rhdh-admin`, `rhdh-developer`, `rhdh-viewer`
- Membresía ldapOrg en grupos demo
- Matriz de permisos (`catalog.entity.create`: allow admin/dev, deny viewer)

### Archivos clave

| Archivo | Propósito |
|---------|-----------|
| `idm-lab/configs/app-config.idm-lab.example.yaml` | OIDC + resolver UUID |
| `idm-lab/configs/app-config.idm-lab-rbac.example.yaml` | Bloque `permission.rbac` |
| `idm-lab/configs/rbac-policies.csv` | Políticas Casbin (grupos → roles) |
| `idm-lab/configs/dynamic-plugins.idm-lab.yaml` | Plugin LDAP `ldapOrg` |
| `idm-lab/configs/dynamic-plugins.rbac.idm-lab.yaml` | Plugin frontend RBAC |
| `idm-lab/compose.rhdh-integration.yaml` | Red compartida RHDH ↔ idm-lab |

## Escenarios que puedes demostrar

| Escenario | Qué hacer | Qué observar |
|-----------|-----------|--------------|
| Login exitoso | OIDC como `alice` | Sesión activa; identidad vinculada al User del catálogo |
| Logout + cambio de usuario | Sign out → login como `bob` o `carol` | Sin error 500; nueva sesión con permisos distintos |
| Usuario sin catálogo | Crear user en Keycloak sin sync LDAP | Login falla por UUID mismatch |
| Grupos IDM | API catálogo: `GET /api/catalog/entities/by-name/user/default/alice` | Relación `memberOf` → `rhdh-admins` |
| Admin IDM | https://ipa.lab.local:8443/ipa/ui/ | Usuarios y grupos demo |
| Admin Keycloak | http://keycloak.lab.local:8180/admin | Realm `rhdh-lab`, federación LDAP, client `rhdh-local` |
| RBAC developer | OIDC como `bob` | Catálogo + scaffolder; puede crear entidades |
| RBAC viewer | OIDC como `carol` | Catálogo legible; registro/import restringido |
| RBAC admin UI | OIDC como `alice` → `/rbac` | Políticas y roles visibles |

---

## Compose: capas del stack

El lab **no modifica** el `compose.yaml` por defecto. Es opt-in mediante overlays:

```bash
# Solo idm-lab (sin RHDH)
podman compose -f idm-lab/compose.yaml --env-file idm-lab/.env up -d

# Stack completo (RHDH + idm-lab)
podman compose \
  -f compose.yaml \
  -f idm-lab/compose.yaml \
  -f idm-lab/compose.rhdh-integration.yaml \
  --env-file idm-lab/.env \
  up -d
```

---

## Reset y limpieza

```bash
# Reset completo (FreeIPA + Keycloak + volúmenes)
./idm-lab/scripts/reset-idm-lab.sh

# Volver a empezar
./idm-lab/scripts/up-and-bootstrap.sh
./idm-lab/scripts/enable-rhdh-auth.sh
./idm-lab/scripts/enable-rhdh-rbac.sh
./idm-lab/scripts/up-with-rhdh.sh
```

---

## Troubleshooting

### Login OIDC abre `keycloak.lab.local:8080` y devuelve 404

FreeIPA publica HTTP en el puerto **8080** del host; Keycloak usa **8180**. Si el popup de login apunta a `:8080`, el navegador llega a FreeIPA, no a Keycloak.

**Causa:** metadatos OIDC generados sin separación frontchannel/backchannel.

**Solución:** Keycloak debe tener en `compose.yaml`:

```yaml
KC_HOSTNAME: http://keycloak.lab.local:8180
KC_HOSTNAME_BACKCHANNEL_DYNAMIC: "true"
```

Recrea Keycloak (incluye el proxy frontchannel) y reinicia RHDH:

```bash
podman compose -f idm-lab/compose.yaml --env-file idm-lab/.env up -d keycloak keycloak-frontchannel-proxy
podman rm -f rhdh && ./idm-lab/scripts/up-with-rhdh.sh
```

Verifica que la metadata vista desde RHDH expone auth en `:8180` y token en `:8080`:

```bash
podman exec rhdh curl -sf http://keycloak.lab.local:8080/realms/rhdh-lab/.well-known/openid-configuration \
  | python3 -c "import json,sys; d=json.load(sys.stdin); print(d['authorization_endpoint']); print(d['token_endpoint'])"
```

### Logout OIDC devuelve 500 (`ECONNREFUSED` en `/api/auth/oidc/logout`)

Al cerrar sesión, el backend de RHDH revoca el refresh token contra el `revocation_endpoint` de Keycloak, que en los metadatos OIDC usa el puerto **8180** (frontchannel). Desde la red Docker, Keycloak solo escucha en **8080**; el mapeo `8180:8080` del host no aplica a otros contenedores.

**Síntoma:** `POST /api/auth/oidc/logout?env=production` → 500, `code: ECONNREFUSED`.

**Solución:** el servicio `keycloak-frontchannel-proxy` (socat) en `compose.yaml` reenvía `:8180` → `:8080` dentro de la red idm-lab:

```bash
podman compose -f idm-lab/compose.yaml --env-file idm-lab/.env up -d keycloak keycloak-frontchannel-proxy
```

Verifica desde el contenedor RHDH:

```bash
podman exec rhdh curl -sf http://keycloak.lab.local:8180/realms/rhdh-lab/.well-known/openid-configuration | head -c 60
```

---

## Referencias

- [Authentication in Red Hat Developer Hub 1.9](https://docs.redhat.com/en/documentation/red_hat_developer_hub/1.9/html/authentication_in_red_hat_developer_hub/) — modelo auth + provisioning
- [Authorization in Red Hat Developer Hub 1.9](https://docs.redhat.com/en/documentation/red_hat_developer_hub/1.9/html/authorization_in_red_hat_developer_hub/) — RBAC y políticas CSV
- [Keycloak + FreeIPA LDAP federation](https://access.redhat.com/solutions/3010401)
- [freeipa/freeipa-server](https://hub.docker.com/r/freeipa/freeipa-server) — imagen pública, sin suscripción
- Guía operativa del lab: [`idm-lab/README.md`](./README.md)
