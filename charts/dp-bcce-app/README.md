# TIBCO BCCE Helm Chart - Quick Start Guide

## Overview

This Helm chart deploys TIBCO BusinessConnect Container Edition (BCCE) — a complete, containerized B2B integration platform. The chart uses an umbrella design pattern to orchestrate deployment of five core services (currently supports BCCE 1.8.0):

- **bcce-cms** — ConfigStore Management Server (includes Authentication Server)
- **bcce-as** — Admin Server
- **bcce-is** — Interior Server
- **bcce-gs** — Gateway Server
- **bcce-ps** — Poller Server

Three optional services are included but **disabled by default** — enable with `--set <name>.enabled=true`:

- **bcce-cas** — Config API Server (REST API gateway, NodePort 30020)
- **bcce-pmp** — Partner Management Portal (web portal, NodePort 30030; uses independent versioning 1.2.0)
- **fsrest** — ForesightREST API Service (EDI validation/translation, ClusterIP 8080; image version 1.2.0; requires shared EDI data store with bcce-is)

> **Install the umbrella, never a subchart on its own.** The shared `bcceCommon.*` helper
> library lives in exactly one place — `charts/bcce-common/` — and every service chart resolves
> those helpers through Helm's flat template namespace when the umbrella loads them together.
> Running `helm install`/`helm template` against `charts/<service>/` directly therefore fails
> with `no template "bcceCommon.effectiveNamespace" associated with template "gotpl"`.
> To deploy a single service, install the umbrella with only that service enabled
> (`--set <name>.enabled=true` and the rest `false`). See BCCE-5958.

## Prerequisites

- **Kubernetes**: 1.29 or later
- **Helm**: 3.x
- **Docker** (or Podman) installed and configured for image builds
- **BCCE package**: required for the JRE RPM during helper image build
- **Database**: MySQL, PostgreSQL, Oracle or SQL Server (see `documentation/database.md`)
- **Container registry**: where the helper utility image will be pushed (e.g., Azure Container Registry, Docker Hub, or private registry)
- **Docker login**: authenticated to your target registry before building

**Optional Prerequisites** (only for local build method):
- **Java 17**: required only if using `-BuildMethod local` flag
- **Gradle 8.14+**: required only if using `-BuildMethod local` flag

## Step 1 — Build and Push the Helper Utility Image

The helper utility image is used in init containers to validate dependencies (database, connectivity, services) before BCCE pods start. Build and push this image to your registry.

**Build Methods:**
- **Docker-only (Default)**: No Java required on your host. Docker compiles internally. Recommended for most users.
- **Local**: Requires Java 17 & Gradle. Useful for development or incremental builds.

**Before starting:**
- Log in to your container registry:
  ```powershell
  docker login <your-registry-host>
  ```
- Locate the JRE RPM in your BCCE package installation (in the `images/tibcojre64/` folder)

**Run the build script:**

**Windows (use pwsh - PowerShell 7+):**
```powershell
cd helpers
pwsh -File .\build-push-helper.ps1
```

⚠️ **Important:** Always use `pwsh` (PowerShell 7+), NOT `powershell.exe` (Windows PowerShell 5.1).

**Linux/macOS:**
```bash
cd helpers
./build-push-helper.sh
```

**The script will interactively prompt you for:**
1. **Registry URL** — e.g., `myregistry.azurecr.io` or `docker.io/myusername`
2. **Image tag** — (default: `1.8.0`)
3. **JRE file path** — full path to the JRE RPM file from your BCCE package for Example : bcce-1.8.0\images\tibcojre64
4. **Push to registry?** — `yes` or `no` (recommended: `yes`)

**Optional parameters:**
```powershell
# Use local build if Java is installed on your system
pwsh -File .\build-push-helper.ps1 -BuildMethod local

# Specify registry and tag without prompts
pwsh -File .\build-push-helper.ps1 -Registry "myregistry.azurecr.io" -Tag "1.0.1"

# Build and push in one command
pwsh -File .\build-push-helper.ps1 -Registry "myregistry.azurecr.io" -Tag "1.0.1" -Push
```

After successful completion, verify the image exists in your registry:
```bash
docker images | grep bcce-helper-utility
```

For advanced build options, build method details, and troubleshooting, refer to the `helpers/README.md` documentation.

## Step 2 — Configure Required Values

Modify the `values.yaml` file in the chart root (for ex: bcce\values.yaml). The file has pre-configured defaults; update all fields marked as `# mandatory` below:

```yaml
global:
  imageRegistry: myregistry.azurecr.io  # mandatory: must match your built images
  imageTag: "1.8.0.001"  # mandatory: must match your built images
  imagePullPolicy: IfNotPresent

  # Choose ONE of the following:
  # Option 1: Reference an existing registry secret
  imagePullSecrets:  # mandatory: one of the two options
    - name: registry-secret

  # Option 2: Create a registry secret automatically (uncomment if using this)
  # registryCredentials:
  #   create: true
  #   server: #your registry  # mandatory if creating secret
  #   username: username  # mandatory if creating secret
  #   password: password  # mandatory if creating secret
  #   email: user@example.com  # not mandatory if creating secret

  helperImages:
    helperUtility:
      # registry: blank takes the instance registry; set it only if the helper image is in another registry
      repository: bcce-helper-utility
      tag: "1.8.0"  # mandatory: must match your built helper image tag

  # Licensing is optional and off by default (see documentation/license.md). For a license
  # file copied into this chart's config/ directory, uncomment:
  # license:
  #   enabled: true
  #   type: file
  #   filePath: "config/license.bin"

  # The ONE place the database is configured — for bcce-cms, bcce-is and bcce-ps alike.
  # There is no per-service database.* tier; setting one on a subchart now fails the
  # render, naming this replacement. See documentation/database.md.
  database:
    url: "jdbc:mysql://mysql-host:3306/bcce?useSSL=false&allowPublicKeyRetrieval=true"  # mandatory
    driver: "com.mysql.cj.jdbc.Driver"  # mandatory
    username: bcce_user  # mandatory, unless existingSecret is set
    password: bcce_password  # mandatory, unless existingSecret is set
    profile: mysql  # mandatory: mysql | oracle | sqlserver | postgres, must agree with the driver/url above

# ============================================================================
# BCCE SERVICES CONFIGURATION
# ============================================================================

bcce-cms:
  enabled: true

bcce-is:
  enabled: true

bcce-as:
  enabled: true  # Admin Server

bcce-gs:
  enabled: false  # Gateway Server

bcce-ps:
  enabled: false  # Poller Server (optional)

bcce-cas:
  enabled: false  # Config API Server (optional, NodePort 30020)

bcce-pmp:
  enabled: false  # Partner Management Portal (optional, NodePort 30030)
  # Note: bcce-pmp uses independent versioning — set image.tag separately (e.g. 1.2.0.001)

fsrest:
  enabled: false  # ForesightREST API (EDI-only, optional)
  # Note: fsrest image version is 1.2.0 (set as default; override with build suffix e.g. 1.2.0.001)
  # fsrest has no storage keys: it mounts the EDI store, set at global.storage
  # (see documentation/storage.md), at the fixed path /mnt/bcce/fsrest-data.
```

**Key Notes:**
- **Mandatory global fields**: `imageRegistry`, `imageTag`, one of (`imagePullSecrets` or `registryCredentials`), `helperImages.helperUtility.tag`, `database.*` (see `documentation/database.md`)
- **Search**: the default `global.search.searchType` is `elasticsearch` with an empty `host`, so set `global.search.host` (and `port`, `scheme`) for your search engine, or set `searchType: rdbms` to keep transactions in the database (see `documentation/search.md`)
- **Storage**: the default in standalone is `hostPath`, node directories `/mnt/bcce/data` and `/mnt/bcce/fsrest-data`, which must be writable by uid 1100 / gid 2000; choose a `global.storage.profile` or `mode` that fits your cluster (see `documentation/storage.md`)
- **Licensing** is optional and off by default: a license file, a license server or the Data Plane license (see `documentation/license.md`)
- **Mandatory per-service fields**: none of the core services carry their own mandatory fields beyond `enabled` — the database connection is configured once, globally, for all of `bcce-cms`, `bcce-is` and `bcce-ps`
- For complete parameter lists and per-service requirements, refer to `charts/<service-name>/documentation/`

## Step 3 — Update Chart Dependencies

Download the subchart dependencies:

```bash
helm dependency update
```

## Step 3.5 — Understand Two-Phase Deployment

BCCE requires a two-phase deployment strategy due to service interdependencies:

### Phase 1: Configuration Services

Deploy the configuration services first by setting these to `enabled: true` in `values.yaml`:
- `bcce-cms` (ConfigStore Management Server, includes Authentication Server)
- `bcce-as` (Admin Server)

Keep Runtime Services disabled:
- `bcce-is` — set to `enabled: false`
- `bcce-gs` — set to `enabled: false`
- `bcce-ps` — set to `enabled: false`

Deploy Phase 1:
```bash
helm install bcce-release . \
  --namespace bcce-helm \
  --create-namespace
```

Wait for all Configuration Services to be healthy:
```bash
kubectl get pods -n bcce-helm --watch
# Wait until all are Running and Ready
```

### Between Phases: Application Configuration

Once Configuration Services are running, log into **bcce-as** (Admin Server) to perform these configuration steps in the application:

1. **Import Configuration** — Upload your BCCE configuration file (application-specific format)
2. **Set EMS Details** — Configure Enterprise Messaging Service (EMS) connection details. **Required for**: bcce-is, bcce-gs, bcce-ps
3. **Generate Gateway Token** (gs-token) — Generate the security token needed by bcce-gs, then
   **hand it to the chart** (see the note below — this step is not complete until you do)
4. **Configure Pollers** — Set up poller engines for bcce-ps (supports email, file, FTP, and other inbound/outbound configurations)

These settings are application-specific and must be done via the bcce-as web interface before deploying Runtime Services.

> **Getting the token to bcce-gs.** By default the chart supplies no token. On a standalone install, give
> it the token in one of three ways (see [documentation/gs-token.md](documentation/gs-token.md)):
>
> - as values, one file per key: `--set-file global.gsToken.content.hostKey=./hostKey --set-file
>   global.gsToken.content.peerCert=./peerCert --set-file global.gsToken.content.intercompProps=./intercompProps`
>   (`intercompJMSCert` and `jmsOAuth2Cert` are optional), passed again on every `helm upgrade`: Helm's stored copy of
>   the values does not keep the files' binary bytes;
> - as files in the folder `config/gstoken/` of this chart directory (`global.gsToken.dir`), read when Helm renders
>   this directory;
> - as a Secret you create, named by `global.gsToken.existingSecret`.
>
> On a standalone install without `existingSecret`, `hostKey`, `peerCert` and `intercompProps` go together: some but
> not all of them fails the render, and so does any of them set empty in `content`. On the Control Plane (`global.installMode: cp`) the chart renders
> the token Secret, `<instance>-bcce-gs-config`, with no data, and `bcce-cms` writes the token into it.
>
> Until the token is in the Secret it mounts, `bcce-gs` waits at its init container, `gs-token-gate`, and the pod
> shows `Init:0/1`; `kubectl logs <gs-pod> -c gs-token-gate -n <namespace>` names the files it is still waiting for. A
> Secret named by `existingSecret` that does not exist yet stops the pod before the gate runs: see the pod's events.

### Phase 2: Runtime Services

After configuration is complete, update `values.yaml` to enable Runtime Services:
- `bcce-is` — set to `enabled: true`
- `bcce-gs` — set to `enabled: true`
- `bcce-ps` — set to `enabled: true`

Deploy Phase 2:
```bash
helm upgrade bcce-release . \
  --namespace bcce-helm
```

Wait for Runtime Services to be healthy:
```bash
kubectl get pods -n bcce-helm --watch
```

## Database TLS on Control Plane

On a Control Plane install the database connection comes from the **Database Resource** you select
in the provisioning wizard. Its **Enable SSL** and **Reject Unauthorized** settings, and the CA
Secret it names (**sslCertSecretName** + **sslCACertSecretKey**, a PEM with one or more
certificates), decide the JDBC URL and whether the server's certificate is checked. In standalone
mode none of this applies: you supply the whole `global.database.url` yourself.

| Engine | SSL off | SSL on, Reject Unauthorized = false | SSL on, Reject Unauthorized = true |
|---|---|---|---|
| MySQL | plain | encrypted, certificate **not** checked | encrypted, chain checked against the CA |
| PostgreSQL | plain | encrypted, certificate **not** checked | encrypted, chain checked against the CA |
| SQL Server | plain | encrypted, certificate **not** checked | encrypted, chain **and host name** checked |
| Oracle | plain | encrypted, chain checked against the CA (**same as true**) | encrypted, chain checked against the CA |

- **The host name is not checked**, except on SQL Server at Reject Unauthorized = true: the SQL
  Server driver has no chain-only mode and the Database Resource has no field to name the
  certificate's host, so `dbHost` must match a name on the server certificate.
- **Oracle always checks the chain when SSL is on**, even with Reject Unauthorized = false. Oracle
  JDBC has no "encrypt without verifying" mode. This is stricter than the other three engines at the
  same setting: a server whose certificate does not chain to the CA Secret is rejected. The
  `db-ca-truststore` init container prints this at every start of an Oracle instance with SSL on.
- **Oracle TLS needs the listener's TCPS port** (commonly 2484), not its plain port (commonly 1521).
  SSL on with a plain port fails with `ORA-17002` ("I/O error: Connection closed"); SSL off with a
  TCPS port fails with `ORA-17800` ("Got minus one from a read call").
- **Oracle URL form.** `global.database.oracleUrlFormat` is `serviceName` by default
  (`jdbc:oracle:thin:@//host:port/NAME`, or `@tcps://host:port/NAME?ssl_server_dn_match=false` with
  SSL on). Set `sid` for `jdbc:oracle:thin:@host:port:NAME` (with SSL on, a TCPS connect
  descriptor). A SID cannot reach a pluggable database (`ORA-12505`).
- **The CA is added to the JDK's public roots**, not substituted for them: an init container builds
  an augmented copy of `cacerts` at pod start. No wallet or keystore is needed.
- **A missing CA Secret or key** is reported by the `db-ca-truststore` init container, naming both,
  and the pod stays in `Init:CrashLoopBackOff`. Once the Secret exists in the instance's namespace,
  the same pod starts by itself, without being deleted (measured: Running 236 s after the Secret was
  created; the wait depends on the kubelet's restart back-off, up to 5 minutes). The Control Plane
  does not check that the Secret exists when you create the Database Resource.
- **Drivers** are the ones you upload as supplements (catalog: mysql-connector-j 26.10.0, postgresql
  42.7.13, mssql-jdbc 13.6.0.jre11, ojdbc8 23.26.3.0.0). Older drivers are untested; ojdbc older
  than 19c very probably cannot parse the `?ssl_server_dn_match=false` parameter.
- `dbHost` and `dbName` go into the URL as they are: an IPv6 address, or a database name containing
  `?`, `/` or `)`, gives an unusable URL.
- Client certificates (mutual TLS) are not supported.

## Upgrading

```bash
helm upgrade bcce-release . \
  --namespace bcce-helm
```

Pass again on every `helm upgrade` any `--set-file` flags you used at install (for example the
`global.gsToken.content.*` files): Helm does not keep the files' bytes.

### Oracle on Control Plane: new URL default, and TLS

1. **`global.database.oracleUrlFormat` now defaults to `serviceName` (it was `sid`).** A Control
   Plane instance on Oracle that relied on the old default gets a service-name URL
   (`@//host:port/NAME`) after the upgrade. If its database name is a SID, set
   `global.database.oracleUrlFormat: sid` to keep the old URL. A change that only alters the URL does
   not restart the pods: the running pods keep the old URL until they next restart.
2. **Oracle with SSL on now connects over TCPS.** Before this release an Oracle Database Resource with
   SSL on and Reject Unauthorized = false got a plain URL (TLS was silently dropped), and Reject
   Unauthorized = true refused to install. Now both connect over TCPS and check the server certificate
   against the CA Secret. An existing instance whose Database Resource has SSL on but points at the
   listener's plain port stops connecting after the upgrade (`ORA-17002`): correct the port, or turn
   SSL off on the resource. An existing instance with SSL on whose CA Secret does not exist in the
   namespace now stops at Init (`db-ca-truststore` names the missing Secret and key); before, it
   needed no Secret because TLS was dropped. Create the Secret, or turn SSL off on the resource.

### Logging values

Log levels, each service's log4j2 configuration and the fluent-bit log shipper are described in
[documentation/logging.md](documentation/logging.md). Under an enabled service, each of the keys
`secrets.log4j2.keys`, `secrets.log4j2.filePath`, `paths.log4j2`, `paths.log4j2Dir` and
`logging.fluentbit` fails the render; on the seven log4j services the message names the key to use.

### Search values

The transaction store, the search connection, its TLS and mutual TLS, the credentials and the bcce-cms image
are described in [documentation/search.md](documentation/search.md). `global.search.fixedIndexMode`,
`global.search.type` and `global.search.keystorePassword` fail the render on any value, an empty one included.

### Storage values

Where bcce-is, bcce-ps and fsrest keep their files (the two stores, the profiles and modes, the claims and the storage
preflight) is described in [documentation/storage.md](documentation/storage.md). The retired storage keys listed there,
among them `global.storageClass` and the `storage` block of bcce-is, bcce-ps and fsrest, fail the render.

### GS startup token values

The GS startup token is configured under `global.gsToken`, described in
[documentation/gs-token.md](documentation/gs-token.md). `bcce-gs.secrets.combined` and every key under it fail the
render, also while `bcce-gs` is disabled; `secrets.combined.create` on any other service fails it while that service is
enabled.

### Supplement values

Supplements and their three delivery modes are described in [documentation/supplements.md](documentation/supplements.md).
`global.artifactDeliveryMode` fails the render on any value: set `global.protocolDeliveryMode` and
`global.supplementDeliveryMode` instead.

## Uninstalling

```bash
helm uninstall bcce-release --namespace bcce-helm
```

The storage claims the chart created are kept by default (`global.storage.retain`), so they survive
the uninstall; see [documentation/storage.md](documentation/storage.md) for keeping or removing them.

## Values Reference

Generated from `values.yaml`'s own `# --` comments — the authoritative key/type/default list
for every value this chart and its subcharts accept. For the keys that need more than one line
to explain — install mode differences, BCCE-specific scenarios, migration notes — see
`documentation/<section>.md` (e.g. `documentation/database.md` for `global.database`) and each
subchart's own `documentation/`.

| Key | Type | Default | Description |
|-----|------|---------|-------------|
| bcce-as | object | `{"enabled":true,"image":{"repository":"bcce-as","tag":""},"replicaCount":1,"service":{"externalAccess":{"enabled":true,"nodePort":30000},"type":""},"ssl":{"enabled":true}}` | -------------------------------------------------------------------------- |
| bcce-as.enabled | bool | `true` | Install bcce-as (true) or leave it out (false). For any other value Helm installs bcce-as unless tags.configuration is the boolean false. See documentation/subcharts.md. |
| bcce-cas | object | `{"cas":{"cmsUrl":"","host":"bcce-cas","port":7070},"enabled":false,"image":{"repository":"bcce-cas","tag":""},"replicaCount":1,"service":{"externalAccess":{"enabled":true,"nodePort":30020},"port":7070,"targetPort":7070,"type":""}}` | -------------------------------------------------------------------------- |
| bcce-cas.enabled | bool | `false` | Install bcce-cas (true) or leave it out (false). For any other value Helm installs bcce-cas unless tags.runtime is the boolean false. See documentation/subcharts.md. |
| bcce-cms | object | `{"cms":{"fsRest":{"baseUrl":""}},"enabled":true,"image":{"repository":"bcce-cms","tag":""},"replicaCount":1,"service":{"externalAccess":{"enabled":false,"nodePort":30001},"port":6070,"targetPort":6070,"type":"ClusterIP"}}` | -------------------------------------------------------------------------- |
| bcce-cms.enabled | bool | `true` | Install bcce-cms (true) or leave it out (false). For any other value Helm installs bcce-cms unless tags.configuration is the boolean false. See documentation/subcharts.md. |
| bcce-gs | object | `{"enabled":false,"gateway":{"binding":{"ddtpPort":12000,"mgmtPort":6700},"installation":{"name":"BCCE-CONTAINER","prefix":"AX.BCCE"},"services":"HTTP:http"},"image":{"repository":"bcce-gs","tag":""},"replicaCount":1,"service":{"nodePorts":{"http":30003,"https":30004,"httpsCA":30005},"ports":{"http":6700,"https":6705,"httpsCA":6707},"type":""}}` | -------------------------------------------------------------------------- |
| bcce-gs.enabled | bool | `false` | Install bcce-gs (true) or leave it out (false). For any other value Helm installs bcce-gs unless tags.runtime is the boolean false. See documentation/subcharts.md. |
| bcce-is | object | `{"enabled":false,"fsRest":{"baseUrl":"","retry":{"count":"3","intervalDuration":"5000"}},"image":{"repository":"bcce-is","tag":""},"replicaCount":1,"tas":{"baseURL":""}}` | -------------------------------------------------------------------------- |
| bcce-is.enabled | bool | `false` | Install bcce-is (true) or leave it out (false). For any other value Helm installs bcce-is unless tags.runtime is the boolean false. See documentation/subcharts.md. |
| bcce-pmp | object | `{"enabled":false,"image":{"repository":"bcce-pmp","tag":""},"pmp":{"cmsUrl":"","host":"bcce-pmp","port":8290,"recaptcha":{"enabled":false,"siteKey":""}},"replicaCount":1,"service":{"externalAccess":{"enabled":true,"nodePort":30030},"port":8290,"targetPort":8290,"type":""},"ssl":{"enabled":false}}` | -------------------------------------------------------------------------- |
| bcce-pmp.enabled | bool | `false` | Install bcce-pmp (true) or leave it out (false). For any other value Helm installs bcce-pmp unless tags.runtime is the boolean false. See documentation/subcharts.md. |
| bcce-pmp.image.tag | string | `""` | bcce-pmp is versioned independently (1.2.x): set its own tag. If left empty it takes global.imageTag, which is the BCCE version and normally not a bcce-pmp tag. |
| bcce-ps | object | `{"enabled":false,"image":{"repository":"bcce-ps","tag":""},"pollers":{"engines":"","inbound":{"email":{"instances":1,"refreshRate":300,"weight":10},"file":{"instances":1,"refreshRate":300,"weight":10},"ftp":{"instances":1,"refreshRate":300,"shared":"/mnt/ftp-shared","weight":10}},"internal":{"credentials":{"instances":"","refreshRate":300,"weight":10},"hibernate":{"instances":"","refreshRate":300,"weight":10},"mdn":{"instances":"","refreshRate":300,"weight":10},"queue":{"instances":"","refreshRate":300,"weight":10},"resend":{"instances":"","refreshRate":300,"weight":10},"scheduler":{"instances":"","refreshRate":300,"weight":10}},"outbound":{"file":{"instances":1,"refreshRate":300,"weight":10}}},"replicaCount":1,"tas":{"baseURL":""}}` | -------------------------------------------------------------------------- |
| bcce-ps.enabled | bool | `false` | Install bcce-ps (true) or leave it out (false). For any other value Helm installs bcce-ps unless tags.runtime is the boolean false. See documentation/subcharts.md. |
| fsrest | object | `{"cms":{"port":6070,"serviceName":"bcce-cms"},"enabled":false,"image":{"repository":"fsrest","tag":"1.2.0"},"replicaCount":1,"service":{"externalAccess":{"enabled":false,"nodePort":30100},"port":8080,"targetPort":8080,"type":"ClusterIP"}}` | -------------------------------------------------------------------------- |
| fsrest.enabled | bool | `false` | Install fsrest (true) or leave it out (false); fsrest serves EDI workloads only. Any other value fails fsrest's values schema, unless tags.runtime is the boolean false, which leaves fsrest out. See documentation/subcharts.md. |
| global.annotations | object | `{}` | Annotations added to the umbrella's database ConfigMap and Secret, search ConfigMap and registry Secret, to the Deployments of bcce-as, bcce-cas, bcce-cms, bcce-pmp and fsrest, to the pod templates of bcce-is and bcce-ps, and to the claims bcce-is creates; to no other object. A service's own annotations win over these on a shared key. Each value is a string of at most 1024 characters. See documentation/annotations.md. |
| global.database | object | `{"configMapName":"","driver":"","existingSecret":"","hikariPoolSize":10,"oracleUrlFormat":"serviceName","password":"","profile":"","secretName":"","showSql":false,"url":"","username":""}` | The ONE place the database is configured, for cms/is/ps alike, in both standalone and cp mode — see documentation/database.md in the chart directory for the full standalone/cp, existingSecret, TLS and tuning-knob guide. |
| global.database.configMapName | string | `""` | Override the name of the chart-created DB ConfigMap. Blank => `<instanceName or releaseName>-database-configmap`. |
| global.database.driver | string | `""` | JDBC driver class, e.g. com.mysql.cj.jdbc.Driver. Standalone only and required there; in cp mode leave blank and it is derived from the injected Database Resource. |
| global.database.existingSecret | string | `""` | Name of an existing Secret already publishing DATABASE_USERNAME/DATABASE_PASSWORD; when set, the chart creates no Secret of its own. |
| global.database.hikariPoolSize | int | `10` | Maximum size of the HikariCP connection pool, per pod. Read by bcce-cms only. |
| global.database.oracleUrlFormat | string | `"serviceName"` | Oracle URL form, "serviceName" or "sid". Oracle + cp only — in standalone mode global.database.url already supplies the whole connection string, so this has no effect there. |
| global.database.password | string | `""` | Database password. Standalone only, required unless existingSecret is set; in cp mode leave blank and it is supplied by the injected Database Resource. |
| global.database.profile | string | `""` | Spring profile selecting the database dialect: mysql, oracle, sqlserver or postgres. Required in standalone; blank derives it from the Database Resource in cp mode. Read by bcce-cms only. |
| global.database.secretName | string | `""` | Override the name of the chart-created DB Secret. Blank => `<instanceName or releaseName>-database-secret`. Ignored when existingSecret is set. |
| global.database.showSql | bool | `false` | Echo generated SQL to the bcce-cms log. Debugging aid only. |
| global.database.url | string | `""` | JDBC connection string, e.g. jdbc:mysql://db.example.com:3306/bcce. Standalone only and required there; in cp mode leave blank and it is derived from the injected Database Resource. |
| global.database.username | string | `""` | Database user. Standalone only, required unless existingSecret is set; in cp mode leave blank and it is supplied by the injected Database Resource. |
| global.externalHost | string | `""` | Host the install notes print: on the External host line; in the bcce-cms and bcce-as URLs while that service's service.type is NodePort; in the bcce-gs URL, unless bcce-gs.service.externalAccess.host is set or bcce-gs's service.type is set to another type; and as the fallback host in bcce-cms's and bcce-as's own notes while their service.externalAccess.enabled is on. It sets no Kubernetes object. See documentation/external-host.md. |
| global.gsToken | object | `{"content":{},"dir":"config/gstoken","existingSecret":""}` | Where bcce-gs's startup token comes from (see documentation/gs-token.md). The chart renders one Secret for it, `<instance>-bcce-gs-config`, in both install modes. On the Control Plane the chart renders it with no data and bcce-cms writes the token into it; on a standalone install the chart builds it from content and the folder, unless existingSecret names a Secret for bcce-gs to mount instead. |
| global.gsToken.content | object | `{}` | The token as values. On a standalone install without existingSecret the chart builds the token from hostKey, peerCert and intercompProps together, one file each with --set-file `global.gsToken.content.<key>=<file>`, and optionally intercompJMSCert and jmsOAuth2Cert, and some but not all of the three (counting content and the folder together), or any of them empty in content, fails the render. Not read on the Control Plane. |
| global.gsToken.dir | string | `"config/gstoken"` | Folder in the umbrella chart the token is read from on a standalone install without existingSecret: the file `<dir>/<key>` for each key content does not set. Empty: the folder is not read. |
| global.gsToken.existingSecret | string | `""` | Name of a Secret you create holding the token, in either install mode: bcce-gs mounts it instead of the chart's Secret, which then renders with no data, and content and the folder are not read. Empty: not set. |
| global.helperImages | object | `{"helperUtility":{"pullPolicy":"","registry":"","repository":"bcce-helper-utility","tag":"1.8.0"}}` | The helper-utility image, which every service runs as init containers before its main container. See documentation/images.md. |
| global.helperImages.helperUtility.pullPolicy | string | `""` | Pull policy of the helper-utility init containers alone: Always, IfNotPresent or Never. Blank takes global.imagePullPolicy. |
| global.helperImages.helperUtility.registry | string | `""` | Registry of the helper-utility image. Blank takes the instance registry (global.imageRegistry, or global.cp.containerRegistry in cp). |
| global.helperImages.helperUtility.repository | string | `"bcce-helper-utility"` | Repository of the helper-utility image. |
| global.helperImages.helperUtility.tag | string | `"1.8.0"` | Tag of the helper-utility image; global.imageTag does not change it. |
| global.imagePullPolicy | string | `"IfNotPresent"` | Pull policy of every container listed in documentation/images.md: Always, IfNotPresent or Never. A narrower setting wins for its own containers: global.helperImages.helperUtility.pullPolicy, global.logging.fluentbit.image.pullPolicy, oauth2ClientRegistration.image.pullPolicy, and a protocol or supplement entry's pullPolicy for its init container. Protocol and supplement image volumes take their entry's pullPolicy, else IfNotPresent. |
| global.imagePullSecrets | list | `[]` | Pull secrets every Deployment's pods list after the registry Secret (and, in cp, after global.cp.containerRegistry.secret), in order and each name once. Each entry is `{name: <Secret name>}`. |
| global.imageRegistry | string | `""` | Registry of every image the chart composes (see documentation/images.md), used as given: a host, host:port or host/path. Empty: in standalone, images have no registry; in cp, the registry is global.cp.containerRegistry url/repository. In cp the OIDC client-registration Jobs pull from global.cp.containerRegistry whatever this is. The helper-utility image can name its own (global.helperImages.helperUtility.registry). |
| global.imageTag | string | `""` | Tag of every service image whose `<service>.image.tag` is blank; a service's own tag wins for that service. A service with no tag from either key fails the render, naming both keys. The helper-utility, fluent-bit, protocol, supplement and OIDC Job images keep their own tags. |
| global.installMode | string | `"standalone"` | Where this instance runs: "standalone" (the default), a Kubernetes install you deploy with Helm yourself, or "cp", an instance the TIBCO Platform Control Plane provisions on a Data Plane. The mode selects the defaults that differ between the two: standalone exposes bcce-as, bcce-cas, bcce-gs and bcce-pmp on NodePort Services, gives each service its own ServiceAccount and every service but bcce-cms a Role and RoleBinding, keeps data in directories on the node and reads global.database; cp makes every Service ClusterIP, runs every pod as the Data Plane service account, serves the web UIs through Ingresses on the Data Plane's ingress controller, keeps data in emptyDir volumes, adds the platform.tibco.com labels and reads the Database Resource. An explicit service.type, global.storage.profile or global.storage.mode still wins over the mode's default; hostPath, as a profile or a mode, is for standalone installs. A cp install also needs the global.cp values the Control Plane injects. See documentation/install-mode.md. |
| global.instanceName | string | `""` | Name of this BCCE instance: the prefix of the object names the chart derives (e.g. `<name>-bcce-cms`), the value of the app.kubernetes.io/instance label and, when set, of the bcce.tibco.com/instance label. Leave empty to use the Helm release name. Lowercase letters, digits and '-', at most 54 characters. Give each instance in a namespace its own name, and keep it for the life of the instance: renaming an installed instance is not supported. See documentation/instance-name.md. |
| global.labels | object | `{}` | Labels added to the metadata of every object the chart renders, beside the labels the chart sets itself; never to pod templates or selectors. A service's own labels (for example bcce-cms.labels) win over these on a shared key. Keys may only be added: helm.sh/chart, app.kubernetes.io/name, instance, version, managed-by, part-of, component and instance-name, bcce.tibco.com/instance and every key starting platform.tibco.com/ belong to the chart, and setting one fails the render, naming it. See documentation/labels.md. |
| global.license | object | `{"dataPlaneSecretKey":"","dataPlaneSecretName":"","enabled":false,"fileName":"license.bin","filePath":"","mountPath":"","secretName":"bcce-license","serverUrl":"","type":"file","useDataPlaneLicense":false}` | This instance's license, read by bcce-is and fsrest only (see documentation/license.md): a license server, a license file or the Data Plane license, at most one, in that order. None by default. |
| global.license.dataPlaneSecretKey | string | `""` | Key of the license in the Data Plane license Secret, which fsrest reads as fileName; bcce-is mounts the whole Secret. Empty: license-file.bin. |
| global.license.dataPlaneSecretName | string | `""` | Name of the Data Plane license Secret, used as given. Empty: cp-license-file-secret. |
| global.license.enabled | bool | `false` | Turn on this instance's own license: a license server (type url) or a license file (type file). With false, type, filePath and serverUrl configure no license; useDataPlaneLicense still applies. |
| global.license.fileName | string | `"license.bin"` | File name of the license: the license Secret's key and the file fsrest reads (its TIB_ACTIVATION is `<mountPath>/<fileName>`). Blank: license.bin. |
| global.license.filePath | string | `""` | For a license file: the path of a file inside the chart (for example config/license.bin, the file copied into the chart's config/ directory), or the license content itself, as --set-file `global.license.filePath=<file>` passes it. Must be non-empty while enabled with type file. |
| global.license.mountPath | string | `""` | Directory bcce-is and fsrest mount the license at, for a license file or the Data Plane license. Empty: /usr/bcce-is/license for bcce-is, /usr/local/tomcat/license for fsrest. |
| global.license.secretName | string | `"bcce-license"` | Name of the license Secret the chart renders for a license file, after the instance prefix: `<instance>-<secretName>` (see documentation/instance-name.md). Blank: bcce-license. |
| global.license.serverUrl | string | `""` | For a license server: its absolute URL, which bcce-is and fsrest get as TIB_ACTIVATION. |
| global.license.type | string | `"file"` | file or url: which of this instance's own licenses enabled turns on (file: filePath, url: serverUrl). |
| global.license.useDataPlaneLicense | bool | `false` | Mount the Data Plane license Secret (dataPlaneSecretName) on bcce-is and fsrest when neither a license server nor a license file is on, in either install mode. The chart does not create that Secret. |
| global.logging | object | `{"fluentbit":{"enabled":false,"image":{"pullPolicy":"","repository":"common-fluentbit","tag":"5.1.5"},"resources":{"limits":{"cpu":"100m","memory":"100Mi"},"requests":{"cpu":"10m","memory":"10Mi"}}},"frameworkLevel":"","rootLevel":""}` | Log levels of the eight services and the fluent-bit log shipper (see documentation/logging.md). A service's own logging block wins over these levels for that service. |
| global.logging.fluentbit | object | `{"enabled":false,"image":{"pullPolicy":"","repository":"common-fluentbit","tag":"5.1.5"},"resources":{"limits":{"cpu":"100m","memory":"100Mi"},"requests":{"cpu":"10m","memory":"10Mi"}}}` | The fluent-bit log shipper of all eight services; there is no per-service setting. |
| global.logging.fluentbit.enabled | bool | `false` | true: every service's pod gets a fluent-bit container that sends its logs to the Data Plane's log collector. false, null or no value: none. global.cp.logging.fluentbit.enabled is not read. |
| global.logging.fluentbit.image | object | `{"pullPolicy":"","repository":"common-fluentbit","tag":"5.1.5"}` | The fluent-bit image, under the instance registry (see documentation/images.md). |
| global.logging.fluentbit.image.pullPolicy | string | `""` | Pull policy of the fluent-bit containers: Always, IfNotPresent or Never. Empty takes global.imagePullPolicy (see documentation/images.md). |
| global.logging.fluentbit.image.repository | string | `"common-fluentbit"` | Image name, not empty. |
| global.logging.fluentbit.image.tag | string | `"5.1.5"` | Image tag, not empty. |
| global.logging.fluentbit.resources | object | `{"limits":{"cpu":"100m","memory":"100Mi"},"requests":{"cpu":"10m","memory":"10Mi"}}` | Resources of every fluent-bit container. A partial override keeps the other values. |
| global.logging.frameworkLevel | string | `""` | Level of the framework loggers in the configurations bcce-cas, bcce-cms, bcce-gs, bcce-is and bcce-ps ship with: Spring's transaction and ORM loggers and Hibernate's, and on bcce-gs and bcce-ps also Tomcat's HTTP/1.1 processor and the JDK's HttpURLConnection. Empty: ERROR. |
| global.logging.rootLevel | string | `""` | Level of every service's root logger, a log level name such as INFO or DEBUG. Empty: INFO (fsrest: 1; fsrest maps level names to its own numbers). In a values file, quote OFF ("OFF"). |
| global.namespace | string | `""` | Leave empty (recommended): every object is placed in the release namespace, the one given to helm with --namespace/-n. If set, it must equal that namespace; any other value fails the render, so it cannot place the instance anywhere else. There is no per-service namespace: setting one on an enabled service (e.g. bcce-cms.namespace) fails the render. See documentation/namespace.md. |
| global.protocolDeliveryMode | string | `"imageVolume"` | How protocols reach bcce-cms, bcce-is and bcce-ps (see documentation/protocols.md): imageVolume (the default) mounts each entry's image as a volume and needs a cluster that serves image volumes; initContainer copies it into an emptyDir with an init container. |
| global.protocols | list | `[]` | Protocols for bcce-cms, bcce-is and bcce-ps (see documentation/protocols.md). Each entry has an id; a version, which with the id names the directory the protocol is mounted at; and repo and tag, the repository name and tag of the protocol's image. A service's own non-empty protocols list replaces this one for that service. |
| global.registryCredentials | object | `{"create":false,"email":"","existingSecret":"","password":"","secretName":"","server":"","username":""}` | The instance's registry Secret, listed first on every Deployment's pods: created by the chart from the credentials below (create), or one you made (existingSecret, which wins). |
| global.registryCredentials.create | bool | `false` | Create a kubernetes.io/dockerconfigjson Secret from server, username, password and email. No effect when existingSecret is set. |
| global.registryCredentials.email | string | `""` | Registry e-mail address. |
| global.registryCredentials.existingSecret | string | `""` | Name of a registry Secret you made in the release namespace. When set, the chart creates no Secret and the pods list this one; it wins over create and secretName. |
| global.registryCredentials.password | string | `""` | Registry password. |
| global.registryCredentials.secretName | string | `""` | Name of the Secret the chart creates. Blank: `<instance>-registry-secret` (see documentation/instance-name.md). Without create, nothing is created. |
| global.registryCredentials.server | string | `""` | Registry host the credential is for: the key of its auths entry. |
| global.registryCredentials.username | string | `""` | Registry user name. |
| global.search | object | `{"apiKey":"","apiKeyEncoded":"","apiKeyId":"","authMode":"basic","caCertSecretKey":"","certSecretName":"","host":"","hostnameVerification":"false","includeSystemTrust":true,"index":"","mtlsClientCertSecretKey":"","mtlsClientPrivateKeySecretKey":"","mtlsEnabled":false,"password":"","port":"9200","refreshPolicy":"WAIT_UNTIL","scheme":"http","searchType":"elasticsearch","username":"","validateCertificate":false}` | The transaction store of bcce-cms and its search connection (see documentation/search.md). In cp, an attached Search Resource supplies the connection, and with none attached the store is rdbms. |
| global.search.apiKey | string | `""` | With authMode apiKey, the API key's secret, beside apiKeyId; it goes into bcce-cms's credentials Secret, when the chart renders that Secret, and nowhere else. |
| global.search.apiKeyEncoded | string | `""` | With authMode apiKey, Elasticsearch's encoded API key, base64(id:api_key), in place of apiKeyId and apiKey; it goes into bcce-cms's credentials Secret, when the chart renders that Secret, and nowhere else. Not read in cp. |
| global.search.apiKeyId | string | `""` | With authMode apiKey, the API key's id, beside apiKey; it goes into bcce-cms's credentials Secret, when the chart renders that Secret, and nowhere else. |
| global.search.authMode | string | `"basic"` | basic or apiKey; apiKey is not supported with opensearch. In cp, the Search Resource's authType. |
| global.search.caCertSecretKey | string | `""` | Key in certSecretName holding the CA certificate (PEM), mounted as ca.crt. In cp, the Search Resource's sslCACertSecretKey. |
| global.search.certSecretName | string | `""` | Name of the Secret holding the CA certificate and the client keys, one you create. In cp, the Search Resource's sslCertSecretName. |
| global.search.host | string | `""` | Host of the search engine; in standalone, the umbrella search ConfigMap renders when it is set (not in rdbms). In cp, the Search Resource's endpoint. |
| global.search.hostnameVerification | string | `"false"` | "true": bcce-cms checks the search server's host name against its certificate. A string, "true" or "false". |
| global.search.includeSystemTrust | bool | `true` | true: the JDK's CAs are trusted beside the configured CA. false: the configured CA only. |
| global.search.index | string | `""` | Empty: the rolling index, bcce-cms's per-tenant monthly indexes. Otherwise the complete name of one fixed index, matching ^[a-z0-9][a-z0-9_.-]*$; surrounding spaces are removed. In cp, the Search Resource's index. |
| global.search.mtlsClientCertSecretKey | string | `""` | Key in certSecretName holding the client certificate (PEM), for mutual TLS. In cp, the Search Resource's sslClientCertSecretKey. |
| global.search.mtlsClientPrivateKeySecretKey | string | `""` | Key in certSecretName holding the client private key (PEM), for mutual TLS. In cp, the Search Resource's sslClientPrivateKeySecretKey. |
| global.search.mtlsEnabled | bool | `false` | true: mutual TLS, with both client keys and certSecretName, or in create mode with both client halves (bcce-cms.secrets.searchCert). false: client keys configured are not used. Not read in cp, where both of the Search Resource's client keys turn mutual TLS on. |
| global.search.password | string | `""` | With authMode basic, the password, as given; it goes into bcce-cms's credentials Secret, when the chart renders that Secret, and nowhere else. |
| global.search.port | string | `"9200"` | Port of the search engine, a string. In cp, the Search Resource's port. |
| global.search.refreshPolicy | string | `"WAIT_UNTIL"` | Refresh policy of bcce-cms's writes: WAIT_UNTIL, IMMEDIATE or NONE. Empty: WAIT_UNTIL. |
| global.search.scheme | string | `"http"` | http or https. In cp, the Search Resource's scheme. |
| global.search.searchType | string | `"elasticsearch"` | The transaction store: elasticsearch, opensearch or rdbms. With rdbms, transactions are kept in the database and the other global.search keys have no effect on the render, except that the retired keys still fail it and the values schema still checks them. In cp the Search Resource selects the store. |
| global.search.username | string | `""` | With authMode basic, the user name, as given; it goes into bcce-cms's credentials Secret, when the chart renders that Secret, and nowhere else. |
| global.search.validateCertificate | bool | `false` | true: bcce-cms validates the search server's certificate chain. |
| global.storage | object | `{"data":{"hostPath":{"path":"/mnt/bcce/data"},"pvc":{"accessModes":[],"annotations":{},"claimName":"","createPVC":"","existingClaimName":"","labels":{},"selector":{},"size":"10Gi","storageClass":"","volumeMode":"Filesystem"}},"edi":{"enabled":true,"hostPath":{"path":"/mnt/bcce/fsrest-data"},"pvc":{"accessModes":[],"annotations":{},"claimName":"","createPVC":"","existingClaimName":"","labels":{},"selector":{},"size":"10Gi","storageClass":"","volumeMode":"Filesystem"}},"mode":"","preflight":{"enabled":true,"failClosed":true,"resources":{"limits":{"cpu":"200m","memory":"128Mi"},"requests":{"cpu":"50m","memory":"64Mi"}},"retryInterval":5,"timeout":60},"profile":"","retain":""}` | Where bcce-is, bcce-ps and fsrest keep their files (see documentation/storage.md): the `data` store (bcce-is and bcce-ps, /mnt/bcce/data) and the `edi` store (bcce-is and fsrest, /mnt/bcce/fsrest-data), each a node directory, a PersistentVolumeClaim or a per-pod emptyDir. The one place storage is set: the services have no storage keys of their own. |
| global.storage.data | object | `{"hostPath":{"path":"/mnt/bcce/data"},"pvc":{"accessModes":[],"annotations":{},"claimName":"","createPVC":"","existingClaimName":"","labels":{},"selector":{},"size":"10Gi","storageClass":"","volumeMode":"Filesystem"}}` | The data store: bcce-is and bcce-ps, mounted at /mnt/bcce/data as data-primary on both. |
| global.storage.data.hostPath | object | `{"path":"/mnt/bcce/data"}` | Read in hostPath mode. |
| global.storage.data.hostPath.path | string | `"/mnt/bcce/data"` | The node directory (DirectoryOrCreate). Empty: /mnt/bcce/data. |
| global.storage.data.pvc | object | `{"accessModes":[],"annotations":{},"claimName":"","createPVC":"","existingClaimName":"","labels":{},"selector":{},"size":"10Gi","storageClass":"","volumeMode":"Filesystem"}` | Read in pvc mode, where bcce-is creates the claim and bcce-ps mounts it; accessModes is also read in the other modes, for co-location. |
| global.storage.data.pvc.accessModes | list | `[]` | ReadWriteOnce or ReadWriteMany, for this store alone. Empty: the profile's (ReadWriteOnce under singleNode, else ReadWriteMany). Without ReadWriteMany, bcce-ps is scheduled onto bcce-is's node. |
| global.storage.data.pvc.annotations | object | `{}` | Added to the claim's annotations; a key the claim already carries, or helm.sh/resource-policy, fails the render. |
| global.storage.data.pvc.claimName | string | `""` | The name of the claim the chart creates. Empty: `<instance>-data-pvc`. |
| global.storage.data.pvc.createPVC | string | `""` | Empty: create the claim unless existingClaimName is set. true: create it. false (or "false"): create none; both services still mount the claim by its name. |
| global.storage.data.pvc.existingClaimName | string | `""` | An existing claim to mount; the chart then creates no claim for this store. Wins over claimName. |
| global.storage.data.pvc.labels | object | `{}` | Added to the claim's labels; a key the claim already carries fails the render. |
| global.storage.data.pvc.selector | object | `{}` | spec.selector of the claim. Empty: none. |
| global.storage.data.pvc.size | string | `"10Gi"` | The claim's storage request. Empty: 10Gi. |
| global.storage.data.pvc.storageClass | string | `""` | storageClassName of the claim. Empty: global.cp.resources.storage.storageClassName, else none. |
| global.storage.data.pvc.volumeMode | string | `"Filesystem"` | Filesystem or Block. |
| global.storage.edi | object | `{"enabled":true,"hostPath":{"path":"/mnt/bcce/fsrest-data"},"pvc":{"accessModes":[],"annotations":{},"claimName":"","createPVC":"","existingClaimName":"","labels":{},"selector":{},"size":"10Gi","storageClass":"","volumeMode":"Filesystem"}}` | The EDI store: bcce-is and fsrest, mounted at /mnt/bcce/fsrest-data (data-secondary on bcce-is, edi-mount-volume on fsrest). |
| global.storage.edi.enabled | bool | `true` | false (a boolean): no EDI store. No EDI claim or node directory, bcce-is gets a per-pod emptyDir at /mnt/bcce/fsrest-data, the EDI store's own settings (edi.hostPath, edi.pvc) are not read (the retired edi keys still fail), and fsrest must be disabled too. |
| global.storage.edi.hostPath | object | `{"path":"/mnt/bcce/fsrest-data"}` | Read in hostPath mode. |
| global.storage.edi.hostPath.path | string | `"/mnt/bcce/fsrest-data"` | The node directory (DirectoryOrCreate). Empty: /mnt/bcce/fsrest-data. |
| global.storage.edi.pvc | object | `{"accessModes":[],"annotations":{},"claimName":"","createPVC":"","existingClaimName":"","labels":{},"selector":{},"size":"10Gi","storageClass":"","volumeMode":"Filesystem"}` | Read in pvc mode, where bcce-is creates the claim and fsrest mounts it; accessModes is also read in the other modes, for co-location. |
| global.storage.edi.pvc.accessModes | list | `[]` | ReadWriteOnce or ReadWriteMany, for this store alone. Empty: the profile's (ReadWriteOnce under singleNode, else ReadWriteMany). Without ReadWriteMany, fsrest is scheduled onto bcce-is's node. |
| global.storage.edi.pvc.annotations | object | `{}` | Added to the claim's annotations; a key the claim already carries, or helm.sh/resource-policy, fails the render. |
| global.storage.edi.pvc.claimName | string | `""` | The name of the claim the chart creates. Empty: `<instance>-edi-pvc`. |
| global.storage.edi.pvc.createPVC | string | `""` | Empty: create the claim unless existingClaimName is set. true: create it. false (or "false"): create none; both services still mount the claim by its name. |
| global.storage.edi.pvc.existingClaimName | string | `""` | An existing claim to mount; the chart then creates no claim for this store. Wins over claimName. |
| global.storage.edi.pvc.labels | object | `{}` | Added to the claim's labels; a key the claim already carries fails the render. |
| global.storage.edi.pvc.selector | object | `{}` | spec.selector of the claim. Empty: none. |
| global.storage.edi.pvc.size | string | `"10Gi"` | The claim's storage request. Empty: 10Gi. |
| global.storage.edi.pvc.storageClass | string | `""` | storageClassName of the claim. Empty: global.cp.resources.storage.storageClassName, else none. |
| global.storage.edi.pvc.volumeMode | string | `"Filesystem"` | Filesystem or Block. |
| global.storage.mode | string | `""` | hostPath, pvc or emptyDir, for both stores; overrides the profile. With pvc the claims are ReadWriteOnce under singleNode, else ReadWriteMany. Empty: from the profile. |
| global.storage.preflight | object | `{"enabled":true,"failClosed":true,"resources":{"limits":{"cpu":"200m","memory":"128Mi"},"requests":{"cpu":"50m","memory":"64Mi"}},"retryInterval":5,"timeout":60}` | The storage preflight: init containers that check each storage volume before bcce-is, bcce-ps and fsrest start. |
| global.storage.preflight.enabled | bool | `true` | false (a boolean) removes the five preflight containers and nothing else. |
| global.storage.preflight.failClosed | bool | `true` | FAIL_CLOSED of every preflight container; empty or null: true. |
| global.storage.preflight.resources | object | `{"limits":{"cpu":"200m","memory":"128Mi"},"requests":{"cpu":"50m","memory":"64Mi"}}` | Resources of every preflight container; a value is merged into these. |
| global.storage.preflight.retryInterval | int | `5` | RETRY_INTERVAL in seconds, at least 1. |
| global.storage.preflight.timeout | int | `60` | TIMEOUT in seconds; 0 or null: 60. |
| global.storage.profile | string | `""` | ephemeral (emptyDir, no claims), singleNode (a claim per store, ReadWriteOnce, bcce-ps and fsrest on bcce-is's node), multiNode (a claim per store, ReadWriteMany) or hostPath (node directories; not in cp). Empty: hostPath in standalone, emptyDir in cp. |
| global.storage.retain | string | `""` | Whether the claims the chart creates carry helm.sh/resource-policy: keep. Empty, null and true keep it; false or "false" leave it off. |
| global.supplementDeliveryMode | string | `"imageVolume"` | How supplements reach bcce-cms, bcce-is and bcce-ps (see documentation/supplements.md): imageVolume (the default) mounts each entry's image as a volume; initContainer copies it into an emptyDir with an init container; artifactManager fetches the entry's uploaded files from the Artifact Manager into an emptyDir. |
| global.supplements | list | `[]` | Supplement bundles for bcce-cms, bcce-is and bcce-ps (see documentation/supplements.md). Each entry has an id and either repo and tag, the repository name and tag of the bundle image (imageVolume and initContainer delivery), or files and stagingPath, the files uploaded through the Control Plane's provisioning wizard (artifactManager delivery). A service's own non-empty supplements list replaces this one for that service. |
| global.timezone | string | `""` | Timezone of every enabled service, a time zone name its image can resolve (for example UTC): the value of the TZ environment variable of each service's main container and, on the Java services (bcce-cas, bcce-cms, bcce-gs, bcce-is, bcce-ps, fsrest), of the -Duser.timezone flag the chart writes at the end of JAVA_OPTS. A service's own timezone, when not empty, replaces it for that service. While both are "" (the default) the chart sets neither. See documentation/timezone.md. |
| metadata.notes | string | `"TIBCO BusinessConnect Container Edition has been deployed.\n\nThis is an umbrella deployment managing multiple BCCE services.\n\nEnabled services:\n{{- if .Values.bcce-ps.enabled }}\n- bcce-ps (Protocol Service): EDI polling and routing\n{{- end }}\n\nTo check the status of the deployment:\n  kubectl get all -n {{ .Values.global.namespace }}\n\nFor detailed logs:\n  kubectl logs -f deployment/<service-name> -n {{ .Values.global.namespace }}\n\nFor bcce-ps specific operations:\n  # Check poller status\n  kubectl get configmap bcce-ps-config -n bcce\n\n  # View poller logs\n  kubectl logs -f deployment/bcce-ps -n bcce\n\n  # Scale individual pollers\n  kubectl set env deployment/bcce-ps BCCE_POLLER_IB_FTP_INSTANCES=5 -n bcce\n"` | Deployment notes text, rendered into the Helm install notes. |
| oauth2ClientRegistration.binaryPath | string | `"infra-oauth-client"` | Only used when ignoreFailure=true: the binary/entrypoint name (on PATH) or an absolute path to it inside the image. Confirm against the image's ENTRYPOINT. |
| oauth2ClientRegistration.enabled | bool | `true` | Register the OIDC client at provision time. Renders only on a Control Plane install with global.cp.secrets.iat set. |
| oauth2ClientRegistration.ignoreFailure | bool | `false` | fail-and-ignore: when true the job runs under /bin/sh, logs any error, and ALWAYS exits 0 so a registration failure never fails the BCCE release. REQUIRES the infra-oauth-client image to contain /bin/sh — leave false until confirmed. false = native entrypoint (blocking, identical to devhub/bw5). |
| oauth2ClientRegistration.image.name | string | `"infra-oauth-client"` | Image of the OIDC client registration job. |
| oauth2ClientRegistration.image.pullPolicy | string | `""` | Blank => global.imagePullPolicy, else IfNotPresent. |
| oauth2ClientRegistration.image.tag | string | `"1007"` | Image tag of the registration job. |
| oauth2ClientRegistration.outputSecretName | string | `""` | Secret holding client_id/client_secret. Blank => "<release>-oauth2-client-credentials". The CMS consumer must reference the SAME name. |
| oauth2ClientRegistration.podSecurityContext | object | `{"fsGroup":1000,"fsGroupChangePolicy":"Always","runAsGroup":1000,"runAsNonRoot":true,"runAsUser":1000,"seccompProfile":{"type":"RuntimeDefault"}}` | Pod-level identity. The infra-oauth-client image runs as root by default, so a non-root UID MUST be set here — otherwise runAsNonRoot fails the container with CreateContainerConfigError ("image will run as root"). Mirrors the bw5/devhub provisioner pattern (UID/GID 1000). BCCE-6352: seccompProfile RuntimeDefault, as on the eight service workloads (S-25). PSA `restricted` requires it, and without it a namespace enforcing `restricted` refuses these hook Jobs' pods, so provisioning stops at the pre-install hook (measured on a CP data plane). Both Jobs in templates/oauth2-client-jobs.yaml read this block. |
| oauth2ClientRegistration.resources | object | `{"limits":{"cpu":"100m","memory":"100Mi"},"requests":{"cpu":"50m","memory":"50Mi"}}` | BCCE-6352: always rendered on both Jobs (no longer gated on global.cp.enableResourceConstraints, which the CP never sets). Set to null to omit. |
| oauth2ClientRegistration.securityContext | object | `{"allowPrivilegeEscalation":false,"capabilities":{"drop":["ALL"]},"readOnlyRootFilesystem":true}` | Container security context of the registration jobs. |
| oauth2ClientRegistration.startupProbe | object | `{}` | BCCE-6352: enable a startup probe on both Jobs only if a security policy is blocking you from deploying (e.g. a Kyverno require-pod-probes rule, which has no Job exemption); otherwise it is not recommended -- a run-to-completion Job has nothing for it to check. The kubelet probes only while the container runs, and a failed startup probe kills it. The infra-oauth-client image has NO shell and no coreutils (tag 1007: its only executable is /usr/operator/bin/oauth-client), so `touch`/`sh -c` probes cannot work; call the binary itself -- `--version` exits 0 with no network or cluster access. |

## Further Reference

- `documentation/<section>.md` — scenario documentation for each global/umbrella values section
- `charts/<service-name>/documentation/` — service-specific configuration and available parameters for each BCCE service (a `README.md` where the service has one, and `OVERRIDABLE_VALUES.md`)
- `helpers/README.md` — helper utility build options and examples
