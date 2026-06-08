# Demo: Autenticación RHDH con Red Hat IDM + RHBK (local)

Esta demo reproduce **localmente** el patrón de autenticación híbrido que se usa en producción con **Red Hat Identity Management (IDM / FreeIPA)** y **Red Hat Build of Keycloak (RHBK)**.

El objetivo es validar, sin infraestructura real, que un usuario puede:

1. **Iniciar sesión** en Red Hat Developer Hub (RHDH) vía OIDC (Keycloak).
2. **Ser reconocido** en el catálogo gracias al matching UUID entre el token OIDC y las entidades LDAP.
3. **Ver sus grupos** sincronizados desde IDM (base para RBAC en una fase posterior).

> **Nota:** Esta demo es solo para desarrollo y pruebas. No sustituye un despliegue productivo de IDM, RHBK ni RHDH.

Documentación operativa (troubleshooting, reset, rootless Podman): [`idm-lab/README.md`](./README.md).

---

## Qué simula cada componente

| Componente local | Simula en producción | Rol en la demo |
|------------------|----------------------|----------------|
| **FreeIPA** (`freeipa/freeipa-server`) | Red Hat IDM | Directorio LDAP/Kerberos; usuarios, grupos y `ipaUniqueID` |
| **Keycloak** (`quay.io/keycloak/keycloak`) | RHBK | IdP OIDC; federación LDAP hacia FreeIPA |
| **PostgreSQL** | Base de datos de RHBK | Persistencia del realm Keycloak |
| **RHDH** (`rhdh-local`) | Red Hat Developer Hub | Portal; login OIDC + catálogo `ldapOrg` |

### Modelo híbrido (decisión de diseño)

RHDH 1.9 **separa autenticación y aprovisionamiento**:

| Capa | Mecanismo | Origen de datos |
|------|-----------|-----------------|
| **Login** | OIDC (`auth.providers.oidc`) | Keycloak → realm `rhdh-lab` |
| **Catálogo** | `ldapOrg` (plugin LDAP dinámico) | FreeIPA directo (`ipaUniqueID`) |
| **Matching** | `oidcLdapUuidMatchingAnnotation` | Claim `ldap_uuid` ↔ anotación `backstage.io/ldap-uuid` |
| **Autorización (RBAC)** | *Fuera de alcance en esta demo* | Fase futura |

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
        PG["PostgreSQL<br/>172.28.0.21"]
    end

    Browser -->|"http://localhost:7007"| RHDH
    Browser -->|"UI admin / login<br/>:8180 → KC:8080"| KC
    Browser -->|"UI IDM<br/>:8443 → IPA:443"| IPA

    RHDH ---|"compose.rhdh-integration.yaml"| IDMLab
    Plugins -.->|"instala plugin LDAP"| RHDH

    RHDH -->|"OIDC metadata + tokens<br/>keycloak.lab.local:8080"| KC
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

### 3. Autorización (RBAC) — fase futura

En producción, el plugin **RBAC** de RHDH mapea roles a grupos del catálogo (`rhdh-admins`, `rhdh-developers`, …) y evalúa permisos en cada acción.

```mermaid
flowchart LR
    subgraph Hoy["Esta demo (PR1–PR3)"]
        A1["Login OIDC ✅"]
        A2["Catálogo ldapOrg ✅"]
        A3["Grupos en spec.memberOf ✅"]
    end

    subgraph Futuro["Fase 5 (pendiente)"]
        B1["Plugin RBAC"]
        B2["Políticas por rol"]
        B3["permission.enabled: true"]
    end

    A3 -.->|"grupos listos<br/>para mapear"| B1
    B1 --> B2 --> B3
```

En esta demo, `permission.enabled` permanece en `false`; los grupos se sincronizan pero **no se aplican políticas de acceso**.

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

### Paso 2 — Habilitar auth en RHDH

Copia configs, habilita el plugin LDAP dinámico y exporta variables al `.env` del repo:

```bash
./idm-lab/scripts/enable-rhdh-auth.sh
```

### Paso 3 — Levantar RHDH integrado con el lab

```bash
./idm-lab/scripts/up-with-rhdh.sh
```

Este script:

1. Asegura que idm-lab está arriba.
2. Recrea RHDH en la red `idm-lab` (`compose.rhdh-integration.yaml`).
3. Reinstala plugins dinámicos (incluye LDAP catalog).
4. Ejecuta `verify-rhdh-auth.sh`.

### Paso 4 — Prueba manual en el navegador

1. Abre http://localhost:7007
2. **Sign in with OIDC**
3. Login en Keycloak: `alice` / `Secret123`
4. Deberías volver a RHDH autenticada como `alice`

### Paso 5 — Verificación automatizada (opcional)

```bash
./idm-lab/scripts/verify-rhdh-auth.sh
```

Comprueba:

- Health de RHDH
- Metadata OIDC de Keycloak
- Usuarios `alice`, `bob`, `carol` en el catálogo
- Anotación `backstage.io/ldap-uuid` en alice
- Claim `ldap_uuid` en token OIDC (coincide con el catálogo)

---

## Escenarios que puedes demostrar

| Escenario | Qué hacer | Qué observar |
|-----------|-----------|--------------|
| Login exitoso | OIDC como `alice` | Sesión activa; identidad vinculada al User del catálogo |
| Usuario sin catálogo | Crear user en Keycloak sin sync LDAP | Login falla por UUID mismatch |
| Grupos IDM | API catálogo: `GET /api/catalog/entities/by-name/user/default/alice` | `spec.memberOf` incluye `rhdh-admins` |
| Admin IDM | https://ipa.lab.local:8443/ipa/ui/ | Usuarios y grupos demo |
| Admin Keycloak | http://keycloak.lab.local:8180/admin | Realm `rhdh-lab`, federación LDAP, client `rhdh-local` |
| Token OIDC | `./idm-lab/scripts/verify-keycloak.sh` | Claim `ldap_uuid` presente |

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

Recrea Keycloak y reinicia RHDH:

```bash
podman compose -f idm-lab/compose.yaml --env-file idm-lab/.env up -d keycloak
podman rm -f rhdh && ./idm-lab/scripts/up-with-rhdh.sh
```

Verifica que la metadata vista desde RHDH expone auth en `:8180` y token en `:8080`:

```bash
podman exec rhdh curl -sf http://keycloak.lab.local:8080/realms/rhdh-lab/.well-known/openid-configuration \
  | python3 -c "import json,sys; d=json.load(sys.stdin); print(d['authorization_endpoint']); print(d['token_endpoint'])"
```

---

## Referencias

- [Authentication in Red Hat Developer Hub 1.9](https://docs.redhat.com/en/documentation/red_hat_developer_hub/1.9/html/authentication_in_red_hat_developer_hub/) — modelo auth + provisioning
- [Keycloak + FreeIPA LDAP federation](https://access.redhat.com/solutions/3010401)
- [freeipa/freeipa-server](https://hub.docker.com/r/freeipa/freeipa-server) — imagen pública, sin suscripción
- Guía operativa del lab: [`idm-lab/README.md`](./README.md)
