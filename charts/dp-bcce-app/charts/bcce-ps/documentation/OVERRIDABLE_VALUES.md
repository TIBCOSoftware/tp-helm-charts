# Overridable Values Reference

This document provides a comprehensive reference for all values that can be overridden when deploying the bcce-ps Helm chart. Use this guide to customize the chart for your specific environment.

## How to Override Values

### Method 1: Command Line

```bash
helm install bcce-ps ./bcce-ps \
  --set image.tag="1.7.0" \
  --set replicaCount=3 \
  --set "database.url=jdbc:mysql://host:3306/bcce_ps"
```

### Method 2: Values File

Create `custom-values.yaml`:

```yaml
image:
  tag: "1.7.0"
replicaCount: 3
database:
  url: "jdbc:mysql://host:3306/bcce_ps"
```

Then:
```bash
helm install bcce-ps ./bcce-ps --values custom-values.yaml
```

### Method 3: Multiple Values Files

```bash
helm install bcce-ps ./bcce-ps \
  --values defaults.yaml \
  --values secrets.yaml \
  --values platform.yaml
```

Values are merged left-to-right, with later values overriding earlier ones.

---

## Global Configuration

### global.namespace

| Property | Value |
|----------|-------|
| **Type** | String |
| **Required** | No |
| **Default** | `bcce` |
| **Description** | Kubernetes namespace for deployment |
| **Example Override** | `--set global.namespace=production` |

```yaml
global:
  namespace: bcce
```

### global.instanceName

| Property | Value |
|----------|-------|
| **Type** | String |
| **Required** | No |
| **Default** | `BCCE-Instance-PS` |
| **Description** | BCCE instance identifier for logging and identification |
| **Example Override** | `--set global.instanceName="Production-BCCE"` |

```yaml
global:
  instanceName: "BCCE-Instance-PS"
```

### global.imageRegistry

| Property | Value |
|----------|-------|
| **Type** | String |
| **Required** | No |
| **Default** | `docker.io` |
| **Description** | Default container image registry |
| **Supported Registries** | docker.io, quay.io, gcr.io, ecr, acr, etc. |
| **Example Override** | `--set global.imageRegistry=gcr.io/my-project` |

```yaml
global:
  imageRegistry: docker.io
```

### global.imageTag

| Property | Value |
|----------|-------|
| **Type** | String |
| **Required** | No |
| **Default** | Chart appVersion (auto-detected) |
| **Description** | Global default image tag (can be overridden per image) |
| **Example Override** | `--set global.imageTag="1.6.1-alpine"` |

```yaml
global:
  imageTag: "1.6.1"
```

### global.helperImages

| Property | Value |
|----------|-------|
| **Type** | Object |
| **Required** | No |
| **Description** | Helper image configurations for init containers |

```yaml
global:
  helperImages:
    schemaChecker:
      registry: docker.io
      repository: tibco/bcce-helper-utility
      tag: "1.8.0"
    # busybox (deprecated) - use global.helperImages.helperUtility instead
    busybox:
      registry: docker.io
      repository: busybox
      tag: "1.35"
```

---

## Image Configuration

### image.registry

| Property | Value |
|----------|-------|
| **Type** | String |
| **Required** | No |
| **Default** | `{{ .Values.global.imageRegistry }}` |
| **Description** | Container image registry for bcce-ps |
| **Example Override** | `--set image.registry=gcr.io` |

```yaml
image:
  registry: docker.io
```

### image.repository

| Property | Value |
|----------|-------|
| **Type** | String |
| **Required** | Yes |
| **Default** | `tibco/bcce-ps` |
| **Description** | Container image repository path |
| **Example Override** | `--set image.repository=my-registry/bcce-ps` |

```yaml
image:
  repository: tibco/bcce-ps
```

### image.tag

| Property | Value |
|----------|-------|
| **Type** | String |
| **Required** | No |
| **Default** | Chart appVersion (1.6.1) |
| **Description** | Container image tag |
| **Supported Tags** | 1.6.0, 1.6.1, 1.7.0, latest |
| **Example Override** | `--set image.tag="1.7.0"` |

```yaml
image:
  tag: "1.6.1"
```

### image.pullPolicy

| Property | Value |
|----------|-------|
| **Type** | String |
| **Required** | No |
| **Default** | `IfNotPresent` |
| **Description** | Image pull policy |
| **Allowed Values** | Always, IfNotPresent, Never |
| **Use Case** | `Always` for latest dev builds, `Never` for private registries |
| **Example Override** | `--set image.pullPolicy=Always` |

```yaml
image:
  pullPolicy: IfNotPresent
```

---

## Deployment Configuration

### replicaCount

| Property | Value |
|----------|-------|
| **Type** | Integer |
| **Required** | No |
| **Default** | `1` |
| **Range** | 1-N |
| **Description** | Number of bcce-ps pod replicas |
| **Considerations** | Increase for high availability and load distribution |
| **Example Override** | `--set replicaCount=3` |

```yaml
replicaCount: 1
```

### strategy

| Property | Value |
|----------|-------|
| **Type** | Object |
| **Required** | No |
| **Default** | RollingUpdate with maxUnavailable: 1 |
| **Description** | Pod update strategy |

```yaml
strategy:
  type: RollingUpdate
  rollingUpdate:
    maxUnavailable: 1
    maxSurge: 1
```

---

## Database Configuration

### database.driver

| Property | Value |
|----------|-------|
| **Type** | String |
| **Required** | Yes |
| **Default** | `com.mysql.jdbc.Driver` |
| **Description** | JDBC driver class name |
| **Supported Databases** | MySQL, PostgreSQL, Oracle, SQL Server |
| **Example Override** | `--set database.driver="oracle.jdbc.OracleDriver"` |

```yaml
database:
  driver: com.mysql.jdbc.Driver
```

### database.url

| Property | Value |
|----------|-------|
| **Type** | String |
| **Required** | Yes |
| **Default** | `jdbc:mysql://localhost:3306/bcce_ps` |
| **Description** | JDBC connection URL |
| **Format** | `jdbc:<vendor>://<host>:<port>/<database>` |
| **Example MySQL** | `jdbc:mysql://mysql.example.com:3306/bcce_ps` |
| **Example PostgreSQL** | `jdbc:postgresql://postgres.example.com:5432/bcce_ps` |
| **Example Oracle** | `jdbc:oracle:thin:@oracle.example.com:1521:BCCE` |
| **Example SQL Server** | `jdbc:sqlserver://sqlserver.example.com:1433;databaseName=bcce_ps` |
| **Example Override** | `--set 'database.url=jdbc:mysql://db.svc.cluster.local:3306/bcce_ps'` |

```yaml
database:
  url: "jdbc:mysql://localhost:3306/bcce_ps"
```

### database.username

| Property | Value |
|----------|-------|
| **Type** | String |
| **Required** | Yes |
| **Default** | `bcce_user` |
| **Description** | Database user account |
| **Permissions Required** | SELECT, INSERT, UPDATE, DELETE, CREATE, ALTER |
| **Example Override** | `--set database.username="prod_bcce"` |

```yaml
database:
  username: "bcce_user"
```

### database.password

| Property | Value |
|----------|-------|
| **Type** | String |
| **Required** | Yes |
| **Default** | `changeme` |
| **Security Note** | NEVER commit to version control; use secrets management |
| **Example Override** | Via secrets file, not command line |
| **Recommended** | Use `database.passwordSecret` instead |

```yaml
database:
  password: "changeme"
```

### database.passwordSecret

| Property | Value |
|----------|-------|
| **Type** | Object |
| **Required** | No (if `password` is set) |
| **Default** | Undefined |
| **Description** | Reference to existing Kubernetes secret containing password |
| **Use Case** | For production; keeps passwords out of values files |

```yaml
database:
  passwordSecret:
    name: "db-password-secret"
    key: "password"
```

**Creating the Secret**:
```bash
kubectl create secret generic db-password-secret \
  --from-literal=password='your-secure-password' \
  -n bcce
```

### database.createSecret

| Property | Value |
|----------|-------|
| **Type** | Boolean |
| **Required** | No |
| **Default** | `true` |
| **Description** | Whether to create the database secret |
| **Use Case** | Set to `false` if using existing secret |
| **Example Override** | `--set database.createSecret=false` |

```yaml
database:
  createSecret: true
```

### database.schema

| Property | Value |
|----------|-------|
| **Type** | String |
| **Required** | No |
| **Default** | `bcce_ps` |
| **Description** | Database schema name |
| **Example Override** | `--set database.schema="bcce_production"` |

```yaml
database:
  schema: "bcce_ps"
```

### database.connectionPool

| Property | Value |
|----------|-------|
| **Type** | Object |
| **Required** | No |
| **Description** | Database connection pool settings (Hibernate C3P0) |

```yaml
database:
  connectionPool:
    minSize: 5
    maxSize: 20
    timeout: 3600
    idleConnectionTestPeriod: 300
```

---

## Logging Configuration

> **BCCE-4941 note, read before the rest of this section.** `logging.rootLevel` and
> `logging.frameworkLevel`, documented immediately below, are the two REAL, currently
> read keys this ticket adds — the two global/per-service log-level switches (see R1/R2).
> Everything else in this section (`logging.appenders`, `logging.files`,
> `logging.createSecret`) describes a structure that does **not** exist anywhere in this
> chart's `values.yaml` or templates — pre-existing, unrelated to this ticket, and not
> corrected here (out of scope; flagged for whoever owns this doc next). Do not set
> `logging.appenders.*` or `logging.files.*` expecting an effect; nothing reads them.

### logging.rootLevel (BCCE-4941, R1/R2)

| Property | Value |
|----------|-------|
| **Type** | string |
| **Required** | No |
| **Default** | `""` (effective default: INFO) |
| **Description** | Per-service override of the Root logger level. Empty = inherit `global.logging.rootLevel`. A non-empty value here wins over the global switch. |

### logging.frameworkLevel (BCCE-4941, R1/R3)

| Property | Value |
|----------|-------|
| **Type** | string |
| **Required** | No |
| **Default** | `""` (effective default: ERROR) |
| **Description** | Per-service override of the **four controllable** third-party loggers: `org.springframework.transaction`, `org.springframework.orm.jpa`, `org.hibernate`, `org.hibernate.orm.connections.pooling`. Empty = inherit `global.logging.frameworkLevel`. ⚠ `bcce-ps` **also** pins `org.apache.coyote.http11.Http11Processor` and `sun.net.www.protocol.http.HttpURLConnection`, but **this key does not reach them and nothing in Log4j2 can** — both log through `java.util.logging`, and the image has no active JUL→Log4j2 bridge (no `log4j-jul` jar, no `-Djava.util.logging.manager`). Those two entries are inert and were equally inert on 1.7.x at `INFO`, so this is not a regression. Measured on `bcce-gs` under BCCE-4941: at root level `ERROR`, an INFO-severity `Http11Processor` line still appeared, in `java.util.logging`'s own format. Tracked as a separate defect. |

```yaml
logging:
  rootLevel: ""
  frameworkLevel: ""

global:
  logging:
    rootLevel: ""
    frameworkLevel: ""
```

```bash
helm upgrade bcce bcce --set bcce-ps.logging.rootLevel=DEBUG   # this service only
helm upgrade bcce bcce --set global.logging.rootLevel=DEBUG    # every service
```

### logging.appenders (pre-existing, read by nothing — see the note above)

| Property | Value |
|----------|-------|
| **Type** | Object |
| **Required** | No |
| **Default** | See `config/log4j2.xml` |
| **Description** | Logging configuration is controlled by the `log4j2.xml` configuration file or the `secrets.log4j2.configFile` value. |

```yaml
logging:
  appenders:
    console: true
```
### logging.appenders

| Property | Value |
|----------|-------|
| **Type** | Object |
| **Required** | No |
| **Description** | Log appender configurations |

```yaml
logging:
  appenders:
    console: true           # Log to console/stdout
    file: true              # Log to rolling file
    async: true             # Use async appender
```

### logging.files

| Property | Value |
|----------|-------|
| **Type** | Object |
| **Required** | No |
| **Description** | Log file configurations |

```yaml
logging:
  files:
    bcce:
      path: /var/log/bcce-ps/bcce.log
      maxSize: 10485760     # 10MB
      maxBackupIndex: 5
    ftp:
      path: /var/log/bcce-ps/ftp-poller.log
      maxSize: 5242880      # 5MB
      maxBackupIndex: 3
    hibernate:
      path: /var/log/bcce-ps/hibernate.log
      maxSize: 5242880
      maxBackupIndex: 3
```

### logging.createSecret

| Property | Value |
|----------|-------|
| **Type** | Boolean |
| **Required** | No |
| **Default** | `true` |
| **Description** | Whether to create log4j2 configuration secret |
| **Example Override** | `--set logging.createSecret=false` |

```yaml
logging:
  createSecret: true
```

---

## Encryption Configuration

### encryption.algorithm

| Property | Value |
|----------|-------|
| **Type** | String |
| **Required** | No |
| **Default** | `AES` |
| **Description** | Encryption algorithm |
| **Allowed Values** | AES, DES, TripleDES |
| **Example Override** | `--set encryption.algorithm=AES` |

```yaml
encryption:
  algorithm: AES
```

### encryption.mode

| Property | Value |
|----------|-------|
| **Type** | String |
| **Required** | No |
| **Default** | `CBC` |
| **Description** | Cipher mode |
| **Allowed Values** | CBC, ECB, CTR, GCM |
| **Example Override** | `--set encryption.mode=CBC` |

```yaml
encryption:
  mode: CBC
```

### encryption.keyLength

| Property | Value |
|----------|-------|
| **Type** | Integer |
| **Required** | No |
| **Default** | `256` |
| **Description** | Encryption key length in bits |
| **Allowed Values** | 128, 192, 256 |
| **Example Override** | `--set encryption.keyLength=256` |

```yaml
encryption:
  keyLength: 256
```

### encryption.key

| Property | Value |
|----------|-------|
| **Type** | String |
| **Required** | No |
| **Default** | `ChangeMe-12345` |
| **Security Note** | NEVER commit to version control |
| **Format** | Base64-encoded 256-bit key |
| **Example Override** | Via secrets file only |

```yaml
encryption:
  key: "ChangeMe-12345"
```

### encryption.createSecret

| Property | Value |
|----------|-------|
| **Type** | Boolean |
| **Required** | No |
| **Default** | `true` |
| **Description** | Whether to create encryption key secret |
| **Example Override** | `--set encryption.createSecret=false` |

```yaml
encryption:
  createSecret: true
```

---

## Poller Configuration

### pollers.engines

| Property | Value |
|----------|-------|
| **Type** | String (comma-separated list) |
| **Required** | No |
| **Default** | All 10 engines enabled |
| **Description** | Master list of enabled poller engines |

```yaml
pollers:
  engines: "inbound.email,inbound.file,outbound.file,inbound.ftp,internal.mdn,internal.scheduler,internal.resend,internal.hibernate,internal.credentials,internal.queue"
```

### pollers.inbound.email.*

| Property | Type | Required | Default | Description |
|----------|------|----------|---------|-------------|
| `instances` | Integer | No | `1` | Parallel email polling threads |
| `refreshRate` | Integer | No | `10000` | Poll interval in milliseconds |
| `weight` | Integer | No | `1` | Thread allocation weight |

```yaml
pollers:
  inbound:
    email:
      instances: 1
      refreshRate: 10000
      weight: 1
```

### pollers.inbound.file.*

| Property | Type | Required | Default | Description |
|----------|------|----------|---------|-------------|
| `instances` | Integer | No | `2` | Parallel file polling threads |
| `refreshRate` | Integer | No | `10000` | Poll interval in milliseconds |
| `weight` | Integer | No | `1` | Thread allocation weight |

```yaml
pollers:
  inbound:
    file:
      instances: 2
      refreshRate: 10000
      weight: 1
```

### pollers.inbound.ftp.*

| Property | Type | Required | Default | Description |
|----------|------|----------|---------|-------------|
| `instances` | Integer | No | `2` | Parallel FTP polling threads |
| `refreshRate` | Integer | No | `30000` | Poll interval in milliseconds |
| `weight` | Integer | No | `1` | Thread allocation weight |
| `shared` | String | **Yes** | `/mnt/ftp-shared` | FTP shared storage mount path |

```yaml
pollers:
  inbound:
    ftp:
      instances: 2
      refreshRate: 30000
      weight: 1
      shared: /mnt/ftp-shared
```

### pollers.outbound.file.*

| Property | Type | Required | Default | Description |
|----------|------|----------|---------|-------------|
| `instances` | Integer | No | `1` | Parallel outbound file writer threads |
| `refreshRate` | Integer | No | `10000` | Poll interval in milliseconds |
| `weight` | Integer | No | `1` | Thread allocation weight |

```yaml
pollers:
  outbound:
    file:
      instances: 1
      refreshRate: 10000
      weight: 1
```

### pollers.internal.*

Internal pollers (mdn, scheduler, resend, hibernate, credentials, queue) support the same structure:

```yaml
pollers:
  internal:
    mdn:
      instances: auto
      refreshRate: 5000
      weight: 1
    scheduler:
      instances: auto
      refreshRate: 5000
      weight: 1
    resend:
      instances: auto
      refreshRate: 5000
      weight: 1
    hibernate:
      instances: auto
      refreshRate: 5000
      weight: 1
    credentials:
      instances: auto
      refreshRate: 5000
      weight: 1
    queue:
      instances: auto
      refreshRate: 5000
      weight: 1
```

---

## Health Checks

### healthChecks.readinessProbe

| Property | Type | Default | Description |
|----------|------|---------|-------------|
| `initialDelaySeconds` | Integer | `60` | Seconds before first check |
| `periodSeconds` | Integer | `10` | Seconds between checks |
| `timeoutSeconds` | Integer | `5` | Seconds to wait for response |
| `failureThreshold` | Integer | `3` | Failed attempts before NotReady |
| `successThreshold` | Integer | `1` | Successful attempts to become Ready |

```yaml
healthChecks:
  readinessProbe:
    initialDelaySeconds: 60
    periodSeconds: 10
    timeoutSeconds: 5
    failureThreshold: 3
    successThreshold: 1
```

### healthChecks.livenessProbe

| Property | Type | Default | Description |
|----------|------|---------|-------------|
| `initialDelaySeconds` | Integer | `120` | Seconds before first check |
| `periodSeconds` | Integer | `60` | Seconds between checks |
| `timeoutSeconds` | Integer | `5` | Seconds to wait for response |
| `failureThreshold` | Integer | `2` | Failed attempts before restart |
| `successThreshold` | Integer | `1` | Successful attempts to mark healthy |

```yaml
healthChecks:
  livenessProbe:
    initialDelaySeconds: 120
    periodSeconds: 60
    timeoutSeconds: 5
    failureThreshold: 2
    successThreshold: 1
```

---

## Volume & Storage Configuration

> **BCCE-6027:** this section used to document `volumes.storage.{type,hostPath,pvc}`
> — a `hostPath` / `pvc` pair defaulting to the host path `/data/bcce-ps-ftp`. Those
> keys never existed as far as a render was concerned: no bcce-ps template reads
> `.Values.volumes`, and setting any of them changed nothing. They have been deleted
> from `values.yaml`. bcce-ps's real storage knobs are `global.storage.*`, below.

bcce-ps mounts exactly **one** data volume, `data-primary`, at the fixed container
path `/mnt/bcce/data`. That single mount is also the inbound-FTP staging directory:
the deployment hardcodes `bcce.poller.ib.ftp.shared` to `/mnt/bcce/data`, so there is
no separate FTP volume to configure.

> **BCCE-6027 (P1-T14 / S-15).** This paragraph used to end *"The mount is private
> per instance — in `pvc` mode each release gets its own RWO claim (BCCE-5672),
> *not* a shared RWX one."* The mount is **not** private. `/mnt/bcce/data` is the
> cross-pod document store: `bcce-ps`'s inbound file poller picks a document up
> from it and the separate `bcce-is` pod unlinks it at transaction completion
> (design decision D-9, confirmed by the product owner). The shared RDBMS carries
> coordination and transaction metadata, not the document file, and BCCE-5672
> decided isolation between **instances**, not between services.
>
> What the storage keys actually do today: in `hostPath` mode `bcce-ps` and
> `bcce-is` both land on one node directory and the handoff works; in `pvc` mode
> they used to get two different RWO claims and **the handoff was broken**, masked
> only because both subcharts ship `enabled: false`. **BCCE-6027 P2-T1** collapsed
> them into one `ReadWriteMany` `data` claim. Size and class that claim with the
> keys below, but do not expect them to isolate `bcce-ps` from `bcce-is` — that
> separation is the defect, not the design.

> ### ⚠ `bcce-ps.storage.*` NO LONGER EXISTS — use `global.storage.*`
>
> **BCCE-6027 P3-T1 (defects S-7 and S-9).** This section used to document
> `storage.mode`, `storage.hostPath.primary` and `storage.pvc.*` as bcce-ps
> overrides, with the worked example `--set bcce-ps.storage.mode=pvc`. **That
> example silently split the shared store**: it put `bcce-ps` on a claim nothing
> created while `bcce-is` stayed on the node filesystem, and `helm` exited 0. The
> whole per-service tier has been deleted from `values.yaml` and is **rejected at
> render time** — setting any of these keys now fails the render with a message
> naming its global replacement.
>
> Three of the seven keys were dead on top of being wrong: since P2-T1
> `bcce-ps/templates/pvc.yaml` emits **nothing** in every mode (`bcce-is` is the
> sole owner of the shared claim), so `createPVC`, `storageClass` and `size`
> reached zero rendered objects from this chart. `accessModes` never reached a
> claim either — its only readers are the pod-affinity rule and the preflight
> container's `EXPECTED_ACCESS_MODE`.

The one store bcce-ps mounts is configured **once, globally**, so that every
consumer of it moves together. Set these on the umbrella, not on `bcce-ps`:

| Retired `bcce-ps` key | Use instead |
|---|---|
| `storage.mode` | `global.storage.mode` |
| `storage.hostPath.primary` | `global.storage.data.hostPath.path` |
| `storage.pvc.existingClaimName` | `global.storage.data.pvc.existingClaimName` |
| `storage.pvc.createPVC` | `global.storage.data.pvc.createPVC` |
| `storage.pvc.storageClass` | `global.storage.data.pvc.storageClass` |
| `storage.pvc.size` | `global.storage.data.pvc.size` |
| `storage.pvc.accessModes` | `global.storage.data.pvc.accessModes` |

```yaml
# umbrella values.yaml — moves bcce-is and bcce-ps together
global:
  storage:
    mode: pvc
    pvc:
      createPVC: true
      storageClass: fast-ssd
      size: 15Gi
```

The equivalent `hostPath` form, also global:

```yaml
global:
  storage:
    mode: hostPath
    hostPath:
      primary: /data/bcce
```

See the umbrella `values.yaml` `storage:` block for the full key list, including
`global.storage.retain` and `global.storage.preflight.*`, which have never had a
per-service spelling.

**Common StorageClasses**:
- AWS: `gp2`, `gp3` (EBS), `efs` (EFS)
- Azure: `default`, `managed-premium`, `azurefile`
- GCP: `standard`, `premium-rwo`, `premium-rwx`
- Generic: `local-path` (Rancher), `openebs-hostpath`

---

## Dependencies Configuration

### tas.baseURL

Where bcce-ps reaches CMS. Rendered into the `tasProperties.server.baseURL`
environment variable on the application container.

| Property | Type | Required | Default | Description |
|----------|------|----------|---------|-------------|
| `tas.baseURL` | String | No | `""` (derived) | Full base URL of the TAS API, served by bcce-cms |

Blank derives
`http://<cms-service>.<namespace>.svc.cluster.local:6070/cms/v1`, where
`<cms-service>` follows bcce-cms's own naming rule: `global.instanceName`
falling back to the release name, suffixed with `-bcce-cms` unless the base
already contains it. Leave it blank unless CMS is genuinely reached at some
other URL.

```yaml
tas:
  baseURL: ""
```

> Set `tas.baseURL`, **not** an `env` entry. Helm replaces lists wholesale, so
> overriding one entry of `env` means restating all of it; `tas.baseURL` is a
> scalar and merges. Prior to BCCE-5965 this value lived in `env` as the literal
> `http://bcce-cms:6070/cms/v1`, which matched no Service under any
> configuration.

#### Upgrading from a release that overrode `env` (BCCE-5965)

Restating the whole `env` list was the **only** way to correct this URL before
this release, so a values file that already does it is the expected case, not an
unusual one.

**If your values carry a `tasProperties.server.baseURL` entry under `bcce-ps.env`,
remove that entry and set `tas.baseURL` instead.**

Leaving it in place renders the variable **twice** — the chart appends the derived
entry after your list. What happens next depends on the path, none of the outcomes
is what you want, and none of them is loud. Measured on kind v1.36 / helm 3.21.1,
with the operator's value deliberately set to an external CMS so a silent override
would be visible:

| path | outcome |
|---|---|
| **`helm upgrade`** that changes **only** the tas entry (or nothing else in `env`) | **Succeeds.** The strategic-merge patch collapses the two entries on the `name` merge key; the live object keeps **9** entries and **your value survives**. But helm's stored manifest keeps **10**, so `helm get manifest` disagrees with the cluster from then on. |
| **`helm upgrade`** that **also changes or adds any other `env` entry at or after** your `tasProperties.server.baseURL` — `JAVA_OPTS`, `java.io.tmpdir`, `bcce.healthy.check.interval`, or a new entry | **Fails**, and **nothing is applied**: `Error: UPGRADE FAILED: cannot patch "<rel>-bcce-ps" with kind Deployment: The order in patch list: [...] doesn't match $setElementOrder list: [...]`. `$setElementOrder` carries the merge key twice while the patch emits the two in the opposite order, and a third element whose key sits between them makes the check non-monotonic. It does **not** depend on the tas *value* — an upgrade that changes only `JAVA_OPTS`, leaving tas byte-identical to what is live, still fails. Remove the `env` entry and set `tas.baseURL`, then re-run; that clears it. |
| **Fresh `helm install`** | The duplicate is kept in the object (**10** entries) and the kubelet takes the **last**, so the **chart's derived value wins and yours is discarded**. |

**Do not reach for `--force`.** It still fails, *and* it mutates the object on the way
out — measured on a clean release, it left the live Deployment on **10** entries with
the duplicate in place.

**The asymmetry is the sharpest part of this.** The same values file and the same chart
give a **different effective CMS URL** depending on how you apply them: install keeps
the chart's derived value, upgrade keeps yours. So validating on a fresh install and
then rolling to production with `helm upgrade` gives you an answer you did not test —
in whichever direction. Remove the `env` entry and the question does not arise.

The only tell on the install path is a warning on helm's **stderr** (not stdout, and
not in `helm get notes`):

```
Warning: spec.template.spec.containers[0].env[<n>]: hides previous definition of "tasProperties.server.baseURL", which may be dropped when using apply
```

`<n>` is the index in the rendered list and varies with the length of your `env`.

Since BCCE-5965 the umbrella's `NOTES.txt` also prints the effective CMS URL, and an
`ACTION REQUIRED` block when it sees a `tasProperties.server.baseURL` entry in
`bcce-ps.env`, on every install and every **successful** upgrade — so on the
succeeding-upgrade path, where there is no stderr warning at all, that is the only
channel that says anything.

**It cannot reach you if the upgrade fails**, though: helm never gets to the NOTES
stage, so the row-2 failure above arrives with the `$setElementOrder` error and
nothing else. That error text is the only breadcrumb, which is why it is quoted here
verbatim.

### dependencies.cms

> ⚠️ **Not implemented — this block has no effect.** `dependencies` is not a key
> in `values.yaml` and no template reads it, and bcce-ps has no `wait-for-cms`
> init container for it to configure (its init containers are
> `check-db-connectivity` and `check-db-schema`). To point bcce-ps at CMS, use
> `tas.baseURL` above. Retained here only so the discrepancy is visible; see
> also `documentation/kubernetes-resources.md`, which documents the same absent
> init container.

| Property | Type | Required | Default | Description |
|----------|------|----------|---------|-------------|
| `host` | String | No | `bcce-cms` | Service hostname/IP |
| `port` | Integer | No | `8080` | Service port |
| `enabled` | Boolean | No | `true` | Enable CMS init container |
| `timeout` | Integer | No | `5000` | Connection timeout (ms) |

```yaml
dependencies:
  cms:
    host: bcce-cms
    port: 8080
    enabled: true
    timeout: 5000
```

---

## Java Options

### javaOpts

| Property | Value |
|----------|-------|
| **Type** | String |
| **Required** | No |
| **Default** | `-Xms512m -Xmx2048m -XX:ActiveProcessorCount=2 -XX:+UseG1GC` |
| **Description** | JVM startup arguments. Rendered by the shared `bcceCommon.renderEnvWithJavaTZ` helper (`bcce-common/templates/_helpers.tpl`), which also appends `-Duser.timezone=<tz>` to this value when an effective timezone is set (see the `timezone` value), and (BCCE-4941 / D5/R7) composes in `-Dlog4j2.configurationFile=<secrets.log4j2.mountPath>/<secrets.log4j2.key>` — do not add either yourself. `ActiveProcessorCount` is a hand-maintained value, not derived from `resources.limits.cpu`: if you change the CPU limit, update this string to match (`max(1, floor(limits.cpu millicores / 1000))`), or the JVM's ergonomic GC selection can silently fall back from G1 to a single-threaded Serial collector. |
| **Example Override** | `--set javaOpts="-Xms512m -Xmx1024m -XX:+UseG1GC"` |

```yaml
javaOpts: "-Xms512m -Xmx2048m -XX:ActiveProcessorCount=2 -XX:+UseG1GC"
```

> **BCCE-4941: the log4j2 `-D` flag used to be baked into this default string (and into a
> separate `env` literal) — both removed.** PS used to declare its log4j2 config path THREE
> times (D5): the `-D` here, an `env` literal, and `secrets.log4j2.mountPath`. The `-D`
> silently outranked the other two, so moving `secrets.log4j2.mountPath` had no effect on
> where the JVM actually looked. All three now collapse onto `secrets.log4j2.mountPath` +
> `.key`, composed into this one `javaOpts`-derived `JAVA_OPTS` entry — moving the mountPath
> now moves the flag with it.

> **Renamed from `javaOptions` (BCCE-6131).** This section used to document the key as
> `javaOptions` — that name was never read by any template in this chart; setting it had no
> effect. A `bcce-ps.javaOptions` override sitting in the umbrella `values.yaml` was the same
> dead key, and has been deleted rather than renamed. As of BCCE-6131,
> `bcceCommon.assertRemovedValues` hard-**fails** the render if a chart is given a `javaOptions`
> key (see `bcce-common/templates/_helpers.tpl`) — carrying one forward from an older values file
> no longer does nothing silently, it aborts the install. **If you are migrating an existing
> values file, delete the old `javaOptions` line — do not rename it to `javaOpts` in place**,
> unless you also copy across the full flag set shown above. A bare rename that drops
> `-XX:ActiveProcessorCount`/`-XX:+UseG1GC` would silently move this JVM from the G1 garbage
> collector to a single-threaded Serial one (see the `ActiveProcessorCount` note above).

**Common Options**:

```yaml
# Memory Configuration
javaOpts: "-Xms512m -Xmx2048m"

# With Garbage Collection tuning
javaOpts: "-Xms1024m -Xmx4096m -XX:+UseG1GC -XX:MaxGCPauseMillis=200"

# With additional logging
javaOpts: "-Xms1024m -Xmx2048m -XX:+UnlockDiagnosticVMOptions -XX:+LogCompilation"

# For debugging (development only)
javaOpts: "-Xms1024m -Xmx2048m -agentlib:jdwp=transport=dt_socket,server=y,suspend=n,address=5005"
```

---

## Service Configuration

### service.type

| Property | Value |
|----------|-------|
| **Type** | String |
| **Required** | No |
| **Default** | `ClusterIP` |
| **Description** | Kubernetes service type |
| **Allowed Values** | ClusterIP, NodePort, LoadBalancer |
| **Example Override** | `--set service.type=LoadBalancer` |

```yaml
service:
  type: ClusterIP
```

### service.port

| Property | Value |
|----------|-------|
| **Type** | Integer |
| **Required** | No |
| **Default** | `8080` |
| **Description** | Service port |
| **Example Override** | `--set service.port=80` |

```yaml
service:
  port: 8080
```

---

## Security Configuration

### securityContext

Pod-level security context:

```yaml
podSecurityContext:
  runAsNonRoot: true
  runAsUser: 1100
  runAsGroup: 2000
  fsGroup: 2000
  fsGroupChangePolicy: OnRootMismatch
  seccompProfile:
    type: RuntimeDefault
```

`1100:2000` is the identity the `bcce-ps` image defines (`groupadd bcceGroup --gid 2000`,
`useradd bcceUser --uid 1100 --gid 2000`) and therefore the ownership of the store PS
shares with `bcce-is` — override all three together or not at all. Leave
`fsGroupChangePolicy` at `OnRootMismatch`: `Always` makes the kubelet recursively
chown the entire store on every pod start.

Container-level security context — hardening only, no identity. The same three fields
are applied to the `storage-preflight-data`, `check-db-connectivity` and `check-db-schema` init containers:

```yaml
securityContext:
  allowPrivilegeEscalation: false
  readOnlyRootFilesystem: false
  capabilities:
    drop:
    - ALL
```

Identity is deliberately absent: `runAsUser`/`runAsGroup`/`runAsNonRoot` are inherited
from the pod block above, and these containers all run images whose identity already
matches it. The three fields shown here are **not** inheritable — they are container-only
in the Kubernetes API — which is why each container must state them itself.

*BCCE-6027 (P1-T19): the container block previously duplicated `runAsNonRoot: true` and
`runAsUser: 1100` from the pod block (removed — redundant, and a second place to drift),
and listed `CAP_NET_RAW` alongside `ALL` in the drop list (removed — `ALL` already
subsumes it, and the capabilities API takes names without the `CAP_` prefix, so as
written it matched no capability at all). The init containers previously had
`allowPrivilegeEscalation` and nothing else.*

### podSecurityPolicy

| Property | Value |
|----------|-------|
| **Type** | Boolean |
| **Required** | No |
| **Default** | `false` |
| **Description** | Enable pod security policy enforcement |
| **Kubernetes 1.25+** | Pod Security Standards replace PSP |

---

## Resource Requirements

### resources.requests

Minimum resources pod needs:

| Property | Type | Required | Default | Description |
|----------|------|----------|---------|-------------|
| `memory` | String | No | `1Gi` | Minimum memory |
| `cpu` | String | No | `500m` | Minimum CPU (millicores) |

```yaml
resources:
  requests:
    memory: "1Gi"
    cpu: "500m"
```

### resources.limits

Maximum resources pod can use:

| Property | Type | Required | Default | Description |
|----------|------|----------|---------|-------------|
| `memory` | String | No | `2Gi` | Maximum memory |
| `cpu` | String | No | `1000m` | Maximum CPU (millicores) |

```yaml
resources:
  limits:
    memory: "2Gi"
    cpu: "1000m"
```

---

## Configuration File Contents

### database.properties

Located at: `/usr/bcce-ps/database/database.properties`

```properties
# JDBC Configuration
driver.class={{ .Values.database.driver }}
database.url={{ .Values.database.url }}
database.user={{ .Values.database.username }}
database.password={{ .Values.database.password }}

# Connection Pool Settings
hibernate.c3p0.min_size={{ .Values.database.connectionPool.minSize }}
hibernate.c3p0.max_size={{ .Values.database.connectionPool.maxSize }}
hibernate.c3p0.timeout={{ .Values.database.connectionPool.timeout }}

# Additional Configuration
hibernate.jdbc.batch_size=20
hibernate.jdbc.use_scrollable_resultset=false
```

### log4j2.xml

Located at: `/usr/bcce-ps/log4j2/log4j2.xml`

Default Log4j2 configuration with:
- Console appender (stdout)
- Rolling file appender (/var/log/bcce-ps/)
- Logger definitions for bcce, hibernate, FTP poller
- Configurable log levels

### customized.properties

Located at: `/usr/bcce-ps/customized/customized.properties`

Custom application properties including:
- EDI document validation settings
- Separator characters configuration
- Poller retry and timeout settings
- SSL/TLS configuration
- Performance tuning parameters

### encryption_key.properties

Located at: `/usr/bcce-ps/key/encryption_key.properties`

Encryption configuration:
- Encryption algorithm and mode
- Key length
- Key and IV values
- Key rotation policies

---

## Complete Example Configuration

```yaml
# Global Settings
global:
  namespace: bcce
  instanceName: "BCCE-Production"
  imageRegistry: docker.io

# Image Configuration
image:
  repository: tibco/bcce-ps
  tag: "1.6.1"
  pullPolicy: IfNotPresent

# Deployment
replicaCount: 3

# Database
database:
  driver: com.mysql.jdbc.Driver
  url: "jdbc:mysql://mysql.bcce.svc.cluster.local:3306/bcce_ps"
  username: bcce_user
  passwordSecret:
    name: db-password-secret
    key: password
  connectionPool:
    minSize: 10
    maxSize: 30
    timeout: 3600

# Logging
logging:
  level: INFO
  appenders:
    console: true
    file: true
  createSecret: true

# Encryption
encryption:
  algorithm: AES
  mode: CBC
  keyLength: 256
  createSecret: true

# Poller Configuration
pollers:
  inbound:
    email:
      instances: 2
      refreshRate: 5000
      weight: 1
    file:
      instances: 3
      refreshRate: 10000
      weight: 1
    ftp:
      instances: 3
      refreshRate: 5000
      weight: 2
      shared: /mnt/ftp-shared
  outbound:
    file:
      instances: 2
      refreshRate: 10000
      weight: 1
  internal:
    mdn:
      instances: auto
      refreshRate: 5000
      weight: 1
    scheduler:
      instances: auto
      refreshRate: 5000
      weight: 1

# Health Checks
healthChecks:
  readinessProbe:
    initialDelaySeconds: 60
    periodSeconds: 10
  livenessProbe:
    initialDelaySeconds: 120
    periodSeconds: 60

# Storage
volumes:
  storage:
    type: pvc
    pvc:
      storageClass: fast-ssd
      size: 20Gi
      accessMode: ReadWriteOnce

# Dependencies
dependencies:
  cms:
    host: bcce-cms
    port: 8080
    enabled: true

# Java Options (key is `javaOpts`, singular — see the Java Options section above;
# `javaOptions` is retired and fails the render, BCCE-6131)
javaOpts: "-Xms2048m -Xmx4096m -XX:ActiveProcessorCount=2 -XX:+UseG1GC -XX:MaxGCPauseMillis=200"

# Service
service:
  type: ClusterIP
  port: 8080

# Resources
resources:
  requests:
    memory: "2Gi"
    cpu: "1000m"
  limits:
    memory: "4Gi"
    cpu: "2000m"
```

---

**Last Updated**: $(date)
**Chart Version**: 1.6.1
**Helm Version**: 3.0+
