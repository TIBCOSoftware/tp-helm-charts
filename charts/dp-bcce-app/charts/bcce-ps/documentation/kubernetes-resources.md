# Kubernetes Resources Reference

This document provides a complete technical reference for all Kubernetes resources created and managed by the bcce-ps Helm chart.

## Table of Contents

1. [Deployment](#deployment)
2. [Service](#service)
3. [ConfigMap](#configmap)
4. [Secrets](#secrets)
5. [ServiceAccount & RBAC](#serviceaccount--rbac)
6. [Volumes & Mounts](#volumes--mounts)
7. [Init Containers](#init-containers)
8. [Health Probes](#health-probes)
9. [Environment Variables](#environment-variables)
10. [Resource Requirements](#resource-requirements)
11. [Security Context](#security-context)

## Deployment

### Kubernetes Resource: `Deployment`

**Name**: `{{ include "bcce-ps.fullname" . }}`

**Replicas**: Configurable via `replicaCount` in values.yaml (default: 1)

**Key Characteristics**:
- **Restart Policy**: Always (automatic pod restart on failure)
- **Termination Grace Period**: 600 seconds (10 minutes for graceful shutdown)
- **Update Strategy**: RollingUpdate with 1 maxUnavailable pod

### Pod Template Specification

#### Image Configuration

```yaml
image:
  registry: docker.io                    # Container registry
  repository: tibco/bcce-ps             # Image repository
  tag: "1.6.1"                          # Image tag
  pullPolicy: IfNotPresent              # Always/IfNotPresent/Never
```

**Image Resolution Priority**:
1. If `image.tag` is specified: Uses `{registry}/{repository}:{tag}`
2. Otherwise: Uses `{registry}/{repository}:{{ .Chart.AppVersion }}`

#### Container Configuration

**Container Name**: `bcce-ps`

**Port Exposure**:
```yaml
containerPort: 8080  # container port only - this chart exposes no Service
protocol: TCP
```

### Label Selector

All pods are labeled with:

```yaml
labels:
  app.kubernetes.io/name: bcce-ps
  app.kubernetes.io/instance: {instance}
```

where `{instance}` is `global.instanceName` falling back to the Helm release name. The two
differ in CP mode, where the orchestrator sets a release name that is not the instance name.
The same two keys are `spec.selector.matchLabels`, so two instances in one namespace cannot
cross-select each other's pods.

Use in kubectl commands (substitute `{instance}`):
```bash
kubectl get pods -l app.kubernetes.io/name=bcce-ps,app.kubernetes.io/instance={instance} -n bcce
kubectl logs  -l app.kubernetes.io/name=bcce-ps,app.kubernetes.io/instance={instance} -n bcce
```

## Service

**This chart creates no Service.** `charts/bcce-ps/templates/` has no `service.yaml`, and no
`{instance}-bcce-ps` Service is rendered in any mode. `bcce-ps` is reached by nothing — it is
an outbound client of `bcce-cms` (see `tas.baseURL`), not a server other charts call. There is
no `bcce-ps` DNS name to connect to; add a Service of your own if you need one.

## ConfigMap

### Kubernetes Resource: `ConfigMap`

**Name**: `{{ include "bcce-ps.fullname" . }}-config`

**Purpose**: Stores all non-sensitive configuration values as environment variables

### ConfigMap Keys Structure

The ConfigMap contains 42+ configuration keys organized by category:

#### 1. Database Configuration (6 keys)

```yaml
bcce.database.driver: "com.mysql.jdbc.Driver"
bcce.database.url: "jdbc:mysql://mysql:3306/bcce_ps"
bcce.database.prefix: "DB_"
bcce.database.installation.name: "BCCE-PS"
bcce.hibernate.c3p0.min_size: "5"
bcce.hibernate.c3p0.max_size: "20"
```

#### 2. Poller Engines Master (1 key)

```yaml
bcce.poller.engines: "inbound.email,inbound.file,outbound.file,inbound.ftp,internal.mdn,internal.scheduler,internal.resend,internal.hibernate,internal.credentials,internal.queue"
```

#### 3. Inbound Email Poller (3 keys)

```yaml
bcce.poller.ib.email.instances: "1"
bcce.poller.ib.email.refresh.rate: "10000"
bcce.poller.ib.email.weight: "1"
```

#### 4. Inbound File Poller (3 keys)

```yaml
bcce.poller.ib.file.instances: "2"
bcce.poller.ib.file.refresh.rate: "10000"
bcce.poller.ib.file.weight: "1"
```

#### 5. Outbound File Poller (3 keys)

```yaml
bcce.poller.ob.file.instances: "1"
bcce.poller.ob.file.refresh.rate: "10000"
bcce.poller.ob.file.weight: "1"
```

#### 6. Inbound FTP Poller (3 keys)

```yaml
bcce.poller.ib.ftp.instances: "2"
bcce.poller.ib.ftp.refresh.rate: "30000"
bcce.poller.ib.ftp.weight: "1"
```

#### 7. Internal Pollers (18 keys - 6 pollers × 3 each)

**Internal MDN**:
```yaml
bcce.poller.internal.mdn.instances: "auto"
bcce.poller.internal.mdn.refresh.rate: "5000"
bcce.poller.internal.mdn.weight: "1"
```

**Internal Scheduler**:
```yaml
bcce.poller.internal.scheduler.instances: "auto"
bcce.poller.internal.scheduler.refresh.rate: "5000"
bcce.poller.internal.scheduler.weight: "1"
```

**Internal Resend**:
```yaml
bcce.poller.internal.resend.instances: "auto"
bcce.poller.internal.resend.refresh.rate: "5000"
bcce.poller.internal.resend.weight: "1"
```

**Internal Hibernate**:
```yaml
bcce.poller.internal.hibernate.instances: "auto"
bcce.poller.internal.hibernate.refresh.rate: "5000"
bcce.poller.internal.hibernate.weight: "1"
```

**Internal Credentials**:
```yaml
bcce.poller.internal.credentials.instances: "auto"
bcce.poller.internal.credentials.refresh.rate: "5000"
bcce.poller.internal.credentials.weight: "1"
```

**Internal Queue**:
```yaml
bcce.poller.internal.queue.instances: "auto"
bcce.poller.internal.queue.refresh.rate: "5000"
bcce.poller.internal.queue.weight: "1"
```

#### 8. Miscellaneous (1 key)

```yaml
bcce.cache.disable.for.qa.automation: "false"
```

### Accessing ConfigMap Data

**From Kubectl**:
```bash
kubectl get configmap bcce-ps-config -n bcce -o yaml
kubectl get configmap bcce-ps-config -n bcce -o jsonpath='{.data.bcce\.poller\.engines}'
```

**From Pod**:
```bash
# All keys as environment variables (via envFrom)
echo $BCCE_POLLER_ENGINES
echo $BCCE_POLLER_IB_EMAIL_INSTANCES
```

## Secrets

The bcce-ps chart creates four separate secrets for sensitive data management:

### 1. Database Credentials Secret

**Name**: `{{ include "bcce-ps.databaseSecretName" . }}`

**Default Name**: `bcce-ps-db-secret`

**Data Keys**:
```yaml
database.properties: |
  # JDBC Configuration
  driver.class=com.mysql.jdbc.Driver
  database.url=jdbc:mysql://mysql:3306/bcce_ps
  database.user=bcce_user
  database.password=<encrypted>
  
  # Connection Pool Settings
  hibernate.c3p0.min_size=5
  hibernate.c3p0.max_size=20
  hibernate.c3p0.timeout=3600
  
  # Additional Configuration
  hibernate.jdbc.batch_size=20
  hibernate.jdbc.use_scrollable_resultset=false
```

**Mount Path**: `/usr/bcce-ps/database`

**File Location in Pod**: `/usr/bcce-ps/database/database.properties`

**Creation**: Conditional - only created if `database.createSecret: true`

### 2. Logging Configuration Secret

**Name**: `{{ include "bcce-ps.log4j2SecretName" . }}`

**Default Name**: `bcce-ps-log4j2-secret`

**Data Keys**:
```yaml
log4j2.xml: |
  <?xml version="1.0" encoding="UTF-8"?>
  <Configuration packages="org.apache.logging.log4j.core">
    <Appenders>
      <Console name="Console" target="SYSTEM_OUT">
        <PatternLayout pattern="%d{ISO8601} [%t] %-5p %c{1} - %m%n"/>
      </Console>
      <RollingFile name="BCCEFile" fileName="/var/log/bcce-ps/bcce.log"
                    filePattern="/var/log/bcce-ps/bcce-%i.log">
        <PatternLayout pattern="%d{ISO8601} [%t] %-5p %c{1} - %m%n"/>
        <SizeBasedTriggeringPolicy size="10MB"/>
        <DefaultRolloverStrategy max="5"/>
      </RollingFile>
    </Appenders>
    <Loggers>
      <Logger name="com.tibco.bcce" level="info"/>
      <Logger name="org.apache.commons.net" level="debug"/>
      <Root level="warn">
        <AppenderRef ref="Console"/>
        <AppenderRef ref="BCCEFile"/>
      </Root>
    </Loggers>
  </Configuration>
```

**Mount Path**: `/usr/bcce-ps/log4j2`

**File Location in Pod**: `/usr/bcce-ps/log4j2/log4j2.xml`

**Creation**: Conditional - only created if `logging.createSecret: true`

### 3. Customized Properties Secret

**Name**: `{{ include "bcce-ps.customizedSecretName" . }}`

**Default Name**: `bcce-ps-customized-secret`

**Data Keys**:
```yaml
customized.properties: |
  # EDI Processing Configuration
  edi.document.validation.enabled=true
  edi.segment.separator.character=~
  edi.element.separator.character=*
  edi.component.separator.character=:
  
  # Poller Behavior
  poller.retry.attempts=3
  poller.retry.delay.seconds=60
  poller.timeout.seconds=300
  
  # Security Settings
  ssl.enabled=true
  ssl.protocol=TLSv1.2
  ssl.certificate.validation=true
  
  # Performance Tuning
  message.queue.size=1000
  thread.pool.size=50
  socket.timeout.milliseconds=30000
```

**Mount Path**: `/usr/bcce-ps/customized`

**File Location in Pod**: `/usr/bcce-ps/customized/customized.properties`

**Creation**: Conditional - only created if `encryption.createSecret: true`

### 4. Encryption Key Secret

**Name**: `{{ include "bcce-ps.encryptionKeySecretName" . }}`

**Default Name**: `bcce-ps-encryption-key-secret`

**Data Keys**:
```yaml
encryption_key.properties: |
  # Encryption Algorithm Configuration
  encryption.algorithm=AES
  encryption.cipher.mode=CBC
  encryption.padding.scheme=PKCS5Padding
  encryption.key.length=256
  encryption.key=<base64-encoded-256-bit-key>
  encryption.initialization.vector=<base64-encoded-iv>
  
  # Key Management
  encryption.key.provider=default
  encryption.key.rotation.enabled=false
  encryption.key.rotation.days=90
```

**Mount Path**: `/usr/bcce-ps/key`

**File Location in Pod**: `/usr/bcce-ps/key/encryption_key.properties`

**Creation**: Conditional - only created if `encryption.createSecret: true`

### Secret Access Control

Secrets are mounted read-only as volumes in the pod. They are NOT exposed as environment variables (security best practice).

**Viewing Secret Values**:
```bash
# WARNING: This shows base64-encoded values in clear text
kubectl get secret bcce-ps-db-secret -n bcce -o yaml

# Decode specific key
kubectl get secret bcce-ps-db-secret -n bcce \
  -o jsonpath='{.data.database\.properties}' | base64 --decode
```

## ServiceAccount & RBAC

### ServiceAccount

**Name**: `{{ include "bcce-ps.fullname" . }}`

**Default Name**: `bcce-ps`

**Purpose**: Provides identity for the bcce-ps pods to interact with Kubernetes API

**Namespace**: Inherits from chart installation namespace

### Role

**Name**: `{{ include "bcce-ps.fullname" . }}`

**Scope**: Namespaced (applies only to release namespace)

**Permissions Granted**:

```yaml
rules:
  - apiGroups: [""]
    resources: ["configmaps"]
    verbs: ["get", "list", "watch"]
    
  - apiGroups: [""]
    resources: ["secrets"]
    verbs: ["get", "list", "watch"]
    
  - apiGroups: [""]
    resources: ["pods"]
    verbs: ["get", "list", "watch"]
    
  - apiGroups: [""]
    resources: ["services"]
    verbs: ["get", "list", "watch"]
```

### RoleBinding

**Name**: `{{ include "bcce-ps.fullname" . }}`

**Purpose**: Binds the Role to the ServiceAccount

**Binding**:
```yaml
roleRef:
  apiGroup: rbac.authorization.k8s.io
  kind: Role
  name: bcce-ps
subjects:
  - kind: ServiceAccount
    name: bcce-ps
    namespace: <release-namespace>
```

### Checking RBAC Permissions

```bash
# Get ServiceAccount
kubectl get serviceaccount bcce-ps -n bcce -o yaml

# Get Role
kubectl get role bcce-ps -n bcce -o yaml

# Get RoleBinding
kubectl get rolebinding bcce-ps -n bcce -o yaml

# Test RBAC with kubectl auth
kubectl auth can-i get configmap --as=system:serviceaccount:bcce:bcce-ps -n bcce
```

## Volumes & Mounts

### Volume Configuration

#### 1. ConfigMap Volume

**Name**: `config`

**Source**: ConfigMap `bcce-ps-config`

**Mount Path in Pod**: `/etc/bcce-ps/config`

**Access Mode**: Read-only

**Files Exposed**:
- `bcce.poller.engines` (as environment variable via `envFrom`)
- All database configuration keys
- All poller configuration keys

#### 2. Database Secret Volume

**Name**: `db-volume`

**Source**: Secret `bcce-ps-db-secret`

**Mount Path in Pod**: `/usr/bcce-ps/database`

**Access Mode**: Read-only

**Files Exposed**:
- `database.properties` → `/usr/bcce-ps/database/database.properties`

#### 3. Log4j2 Configuration Volume

**Name**: `log4j2-volume`

**Source**: Secret `bcce-ps-log4j2-secret`

**Mount Path in Pod**: `/usr/bcce-ps/log4j2`

**Access Mode**: Read-only

**Files Exposed**:
- `log4j2.xml` → `/usr/bcce-ps/log4j2/log4j2.xml`

#### 4. Customized Properties Volume

**Name**: `customized-volume`

**Source**: Secret `bcce-ps-customized-secret`

**Mount Path in Pod**: `/usr/bcce-ps/customized`

**Access Mode**: Read-only

**Files Exposed**:
- `customized.properties` → `/usr/bcce-ps/customized/customized.properties`

#### 5. Encryption Key Volume

**Name**: `encryption-key-volume`

**Source**: Secret `bcce-ps-encryption-key-secret`

**Mount Path in Pod**: `/usr/bcce-ps/key`

**Access Mode**: Read-only

**Files Exposed**:
- `encryption_key.properties` → `/usr/bcce-ps/key/encryption_key.properties`

#### 6. Primary Data Volume

**Name**: `data-primary`

**Mount Path in Pod**: `/mnt/bcce/data` (fixed — identical in both storage modes)

**Access Mode**: Read-write

This is bcce-ps's only data volume, and it doubles as the inbound-FTP staging
directory: the deployment hardcodes the env var `bcce.poller.ib.ftp.shared` to
`/mnt/bcce/data`. There is no separate FTP volume.

> **BCCE-6027:** this entry previously described a `shared-ftp-volume` mounted at
> `/mnt/ftp-shared` and backed by `/data/bcce-ps-ftp` or a `bcce-ps-ftp-pvc` claim.
> No such volume, path or claim was ever rendered — it documented the dead
> `volumes.storage.*` values block, now deleted.
>
> **BCCE-6027 (P1-T14 / S-15)** corrects the second half of this note, which used
> to read *"'Shared' in `bcce.poller.ib.ftp.shared` means shared within this pod,
> not across pods."* The **property** is indeed pod-local — only `bcce-ps`'s
> Deployment sets it, and `bcce-is` never reads it — but the **volume** it names
> is not. `/mnt/bcce/data` is the cross-pod document store: `bcce-ps`'s inbound
> file poller picks a document up from it and the separate `bcce-is` pod unlinks
> it at transaction completion (design decision D-9, confirmed by the product
> owner). See *Per-instance isolation* below for what that means for the claim.

**Volume Type** (conditional on the mode resolved from `global.storage.mode`; there is
no `bcce-ps.storage.mode` — BCCE-6027 P3-T1 deleted the per-service tier and the render
rejects it):

**Option A: hostPath (single-node dev/test)**
```yaml
volumes:
  - name: data-primary
    hostPath:
      path: {{ $storage.hostPath.primary }}   # global.storage.data.hostPath.path, default /mnt/bcce/data
      type: DirectoryOrCreate
```

**Option B: PersistentVolumeClaim (cloud/multi-node)**
```yaml
volumes:
  - name: data-primary
    persistentVolumeClaim:
      claimName: {{ $storage.pvc.claimName }} # the ONE shared RWX claim, <instanceBase>-data-pvc
```

> **BCCE-6027 P2-T1.** That comment used to read *"per-instance RWO, e.g.
> `<Release>-bcce-ps-data`"*. There is no `bcce-ps` claim: `bcce-ps/templates/pvc.yaml`
> emits nothing in every mode and `bcce-is` is the sole owner of the one shared
> `<instanceBase>-data-pvc`, at `ReadWriteMany`. Class and size it with
> `global.storage.data.pvc.*` (P3-T1 deleted the `bcce-ps.storage.pvc.*` spelling).

> **BCCE-6027 (P1-T14 / S-15).** This paragraph used to read *"Per-instance
> isolation is required here (BCCE-5672): two instances must never write the same
> backing store, so this is a private RWO claim, not a shared RWX one."* The first
> clause is right and the conclusion does not follow from it.
>
> `/mnt/bcce/data` is a **cross-pod shared store**, not a private one. `bcce-ps`'s
> inbound file poller picks a document up from it and the separate `bcce-is` pod
> unlinks it when the transaction completes — a filesystem handoff across two pods
> (design decision D-9, confirmed by the product owner). The `bcce-ps` chart's own
> `values.yaml` carried the same error and explains it at length; the short version
> is that the shared RDBMS carries *coordination* (`BC_POLLER_INFO` under a
> `DBLock`) and transaction metadata, not the document file, and that "the IS
> engine runs in-process in the poller" does not imply "no cross-pod handoff".
>
> BCCE-5672 is about **instances**, not services: its SEV-1 was two BCCE instances
> on one node writing the same fixed host directories, and its answer was
> release-scoped claims. That still holds. The `<Chart.Name>` component that also
> puts `bcce-is` and `bcce-ps` on *different* claims within one instance fell out
> of the naming and was never decided.

**Where that leaves the claim today:**

| Mode | `bcce-ps` `/mnt/bcce/data` | `bcce-is` `/mnt/bcce/data` | Handoff |
|---|---|---|---|
| `hostPath` (standalone default) | node dir `/mnt/bcce/data` | the same node dir | **works** (single node only) |
| `pvc` (cp default) | claim `<Release>-bcce-ps-data`, RWO | claim `<Release>-bcce-is-data`, RWO | **broken** — two different backing stores |

The `pvc`-mode breakage is masked only because both subcharts ship
`enabled: false`. **BCCE-6027 P2-T1** is the fix: it collapses the two claims into
one `data` claim and defaults it to `ReadWriteMany`, so the handoff holds in both
modes. Until it lands, treat the claim name above as current behaviour, not as
the intended topology.

### Volume Mount Summary

| Mount Path | Secret/ConfigMap | Access | Purpose |
|------------|------------------|--------|---------|
| `/etc/bcce-ps/config` | ConfigMap (bcce-ps-config) | RO | Poller config env vars |
| `/usr/bcce-ps/database` | Secret (bcce-ps-db-secret) | RO | Database connection |
| `/usr/bcce-ps/log4j2` | Secret (bcce-ps-log4j2-secret) | RO | Logging configuration |
| `/usr/bcce-ps/customized` | Secret (bcce-ps-customized-secret) | RO | Custom properties |
| `/usr/bcce-ps/key` | Secret (bcce-ps-encryption-key-secret) | RO | Encryption settings |
| `/mnt/bcce/data` | PVC or hostPath (`data-primary`) | RW | Poller data + inbound-FTP staging |

## Init Containers

Init containers run sequentially before the main container starts. They validate prerequisites and wait for dependencies.

### 1. Schema Validator Init Container

**Name**: `wait-for-schema-table`

**Condition**: Enabled if `initContainers.checkDbSchema.enabled: true`

**Image**: `{{ include "bcce-ps.schemaCheckerImage" . }}`

**Default Image**: `tibco/bcce-helper-utility:1.8.0`

**Command**:
```bash
java -jar /app/schema-checker.jar
EXIT_CODE=$?
echo "Schema-checker exit code: $EXIT_CODE"
```

**Purpose**: 
- Validates database schema compatibility
- Checks BC_IS_VERSION_INFO table exists
- Ensures database is initialized before application starts

**Success Criteria**: Exit code 0

**Failure Handling**: Pod fails to start, preventing deployment of incompatible versions

### 2. Wait for BCCE-CMS Service — **not emitted by this chart**

> `bcce-ps` renders three init containers when no artifacts are configured:
> `storage-preflight-data` (added by BCCE-6027 / P1-T12), `check-db-connectivity` and
> `check-db-schema`. BCCE-6323 adds a fourth and a fifth whenever `global.supplements[]`
> or `global.protocols[]` is set in an emptyDir-backed delivery mode —
> `init-supplement-<id>` **before all three** (the two DB probes read their JDBC driver
> out of that mount, and the helper image no longer bundles one) and
> `init-protocol-<id>` last. So `storage-preflight-data` no longer necessarily "runs
> FIRST", as a prior revision of this note said. There is no `wait-for-cms` and no `dependencies.cms.*` key in
> `charts/bcce-ps/values.yaml`; the host and port below are not defaults of anything.
> The section is kept only as a description of the shape used by `bcce-as`, `bcce-cas`,
> `bcce-pmp` and `fsrest`, whose `initContainers.waitForCms` **does** exist and defaults
> to `{instance}-bcce-cms:6070`, not to a bare `bcce-cms:8080`.

**Name**: `wait-for-cms`

**Condition**: Enabled if `dependencies.cms.enabled: true`

**Image**: `busybox:1.35`

**Command**:
```bash
sh -c "until nc -z {{ .Values.dependencies.cms.host }} {{ .Values.dependencies.cms.port }}; do echo waiting for CMS; sleep 2; done"
```

**Default Values**:
- Host: `bcce-cms`
- Port: `8080`

**Purpose**: Blocks pod startup until CMS service is accessible

**Timeout**: None (retries indefinitely)

### Init Container Execution Flow

```
Pod Start Request
    ↓
[0] storage-preflight-data
    ├─ Proves /mnt/bcce/data is mounted, a directory and writable by uid 1100
    │  (writes a probe file and stats it back; never File.canWrite())
    ├─ On failure → prints uid/gid/groups, the dir's owner and mode, and the fix,
    │               then FAILS CLOSED (opt out: global.storage.preflight.enabled=false)
    └─ On success → Continue
    ↓
[1] wait-for-schema-table
    ├─ Validates BC_IS_VERSION_INFO table
    └─ On success → Continue
    └─ On failure → Pod fails
    ↓
[2] wait-for-cms
    ├─ Checks CMS connectivity on port 8080
    └─ On success → Continue
    └─ On timeout → Pod waits indefinitely
    ↓
Main Container (bcce-ps) Starts
```

## Health Probes

Health probes ensure the pod is running correctly and traffic is routed appropriately.

### Readiness Probe

**Purpose**: Determines if pod can accept traffic

**Probe Type**: `exec` (command-based)

**Command**:
```bash
test -f /tmp/healthy
```

**Configuration**:
```yaml
readinessProbe:
  exec:
    command: ["test", "-f", "/tmp/healthy"]
  initialDelaySeconds: 60      # Wait 60s before first check
  periodSeconds: 10            # Check every 10 seconds
  timeoutSeconds: 5            # Timeout if check takes >5s
  failureThreshold: 3          # Mark failed after 3 consecutive failures
  successThreshold: 1          # Mark healthy after 1 success
```

**Expected Behavior**:
- Initially: Pod is `NotReady` (init containers still running)
- After 60s: First readiness check (looks for /tmp/healthy file)
- On success: Pod status = `Ready`, traffic routed to pod
- On failure: Pod status = `NotReady`, traffic NOT routed

### Liveness Probe

**Purpose**: Determines if pod should be restarted

**Probe Type**: `exec` (command-based)

**Command**:
```bash
test -f /tmp/healthy && [ $(find /tmp/healthy -type f -mmin +60) ]
```

**Configuration**:
```yaml
livenessProbe:
  exec:
    command: ["test", "-f", "/tmp/healthy", "-a", "-mmin", "+60", "/tmp/healthy"]
  initialDelaySeconds: 120     # Wait 120s before first check
  periodSeconds: 60            # Check every 60 seconds
  timeoutSeconds: 5            # Timeout if check takes >5s
  failureThreshold: 2          # Restart after 2 consecutive failures
  successThreshold: 1          # Mark healthy after 1 success
```

**Expected Behavior**:
- Initially: Pod is alive (init containers running)
- After 120s: First liveness check
- On success: Pod continues running
- On failure: Pod is terminated and restarted by Kubernetes

### Health File Creation and Maintenance

The bcce-ps application is responsible for creating and maintaining the `/tmp/healthy` file:

```bash
# Application startup
touch /tmp/healthy

# During execution (must keep file recent)
# Application periodically updates file timestamp
# OR creates new file every minute

# On graceful shutdown
rm -f /tmp/healthy
```

### Graceful Shutdown

**Termination Grace Period**: 600 seconds (10 minutes)

**PreStop Hook**:
```bash
#!/bin/bash
rm -f /tmp/healthy
sleep 30  # Allow load balancer to drain connections
```

**Shutdown Flow**:
1. Pod receives SIGTERM signal
2. PreStop hook executes: `rm -f /tmp/healthy`
3. Kubernetes waits up to 600 seconds
4. Readiness probe fails (file removed)
5. Load balancer stops sending traffic
6. Application gracefully shuts down connections
7. Pod terminates

## Environment Variables

### Environment Variables Set from ConfigMap (envFrom)

**Source**: ConfigMap `bcce-ps-config`

**Method**: `envFrom.configMapRef`

**Result**: All ConfigMap keys become environment variables with automatic naming:

```
ConfigMap Key               → Environment Variable
bcce.poller.engines        → BCCE_POLLER_ENGINES
bcce.poller.ib.email.instances → BCCE_POLLER_IB_EMAIL_INSTANCES
bcce.poller.ib.email.refresh.rate → BCCE_POLLER_IB_EMAIL_REFRESH_RATE
```

### Individual Environment Variables

Additional environment variables set directly in the container spec:

```yaml
env:
  - name: INSTANCE_NAME
    value: {{ .Values.global.instanceName | quote }}
    
  - name: BCCE_PS_INSTANCE_NAME
    value: {{ .Values.global.instanceName | quote }}
    
  - name: BCCE_PS_HOME
    value: /usr/bcce-ps
    
  - name: LOG_PATH
    value: /var/log/bcce-ps
    
  - name: POLLER_REFRESH_INTERVAL
    value: {{ .Values.pollers.refreshInterval | quote }}
    
  - name: DATABASE_URL
    value: {{ .Values.database.url | quote }}
    
  - name: DATABASE_DRIVER
    value: {{ .Values.database.driver | quote }}
```

`JAVA_OPTS` is **not** a static entry in the deployment template the way the ones above are — it
does not appear as a literal `{{ .Values.javaOptions | quote }}` line anywhere in this chart
(that shape never existed; documenting it here was itself the defect BCCE-6131 fixed). It is
rendered by one shared call, further down the same `env:` block:

```yaml
{{- include "bcceCommon.renderEnvWithJavaTZ" . | nindent 8 }}
```

That helper (`bcce-common/templates/_helpers.tpl`) reads the chart-root scalar `.Values.javaOpts`
(singular — **not** `javaOptions`) and emits a `JAVA_OPTS` entry from it, appending
`-Duser.timezone=<tz>` when an effective timezone is set. Setting `javaOptions` (plural-looking
form) instead is now a hard render failure (`bcceCommon.assertRemovedValues`), not a silent no-op.

### Complete Environment Variable List

| Env Variable | Source | Example Value | Purpose |
|--------------|--------|---------------|---------|
| `BCCE_POLLER_ENGINES` | ConfigMap | `inbound.email,inbound.file,...` | Master engines list |
| `BCCE_POLLER_IB_EMAIL_INSTANCES` | ConfigMap | `1` | Email poller parallelism |
| `BCCE_POLLER_IB_FILE_INSTANCES` | ConfigMap | `2` | File poller parallelism |
| `BCCE_POLLER_IB_FTP_INSTANCES` | ConfigMap | `2` | FTP poller parallelism |
| ... | ConfigMap | ... | (All 42 ConfigMap keys) |
| `INSTANCE_NAME` | Values | `bcce-production` | BCCE instance name |
| `BCCE_PS_HOME` | Deployment | `/usr/bcce-ps` | App home directory |
| `LOG_PATH` | Deployment | `/var/log/bcce-ps` | Log directory |
| `DATABASE_URL` | Values | `jdbc:mysql://...` | JDBC connection URL |
| `DATABASE_DRIVER` | Values | `com.mysql.jdbc.Driver` | JDBC driver class |
| `JAVA_OPTS` | Values (`.Values.javaOpts`, via `bcceCommon.renderEnvWithJavaTZ`) | `-Xms512m -Xmx2048m -XX:ActiveProcessorCount=2 -XX:+UseG1GC -Dlog4j2.configurationFile=/usr/bcce-ps/log4j/log4j2.xml` | JVM arguments |
| `bc.tas.auditLog.enable` / `bc.tas.NRLog.enable` | Deployment (rdbms only) | `false` | Rendered only when the transaction store is rdbms (BCCE-6370): PS writes audit/NR entries to BC_TRANSACTIONS/BC_MESSAGES instead of posting them to CMS. Not rendered for ES/OS (the image's `properties.ini` applies). A same-named entry in `env` wins and suppresses the chart's |

## Resource Requirements

### Default Resource Limits

```yaml
resources:
  requests:
    memory: "1Gi"        # Minimum memory needed
    cpu: "500m"          # Minimum CPU (0.5 core)
  limits:
    memory: "2Gi"        # Maximum memory allowed
    cpu: "1000m"         # Maximum CPU (1 core)
```

### Memory Breakdown

**Typical Memory Usage**:
- JVM Base: ~400-500 MB
- Poller Thread Pool: ~100-150 MB per instance
- Message Queue Buffer: ~200-300 MB
- Database Connection Pool: ~50-100 MB
- Other (Logging, Cache): ~100-150 MB

**Minimum Recommendations**:
- Single instance, low volume: 512 MB
- Standard deployment: 1 GB
- High-volume environment: 2-4 GB

### CPU Breakdown

**Typical CPU Usage**:
- Idle state: <50m (5%)
- Standard polling: 100-300m (10-30%)
- High-volume processing: 500m-1000m (50-100%)

**Recommendations**:
- Single instance: 250m-500m
- Standard deployment: 500m-1000m
- High-volume: 1000m-2000m per pod

## Security Context

### Pod Security Context

Applied to all containers in the pod:

```yaml
podSecurityContext:
  runAsNonRoot: true                      # Must run as non-root user
  runAsUser: 1100                         # BCCE application user ID
  runAsGroup: 2000                        # BCCE application group ID
  fsGroup: 2000                           # File system group for volumes
  fsGroupChangePolicy: OnRootMismatch     # Skip the recursive chown when root matches
  seccompProfile:
    type: RuntimeDefault                  # BCCE-6027 (S-25) -- pod level, so init containers inherit
```

### User and Permissions

These are the identities `PS/Dockerfile` itself creates (`groupadd bcceGroup --gid 2000`,
`useradd bcceUser --uid 1100 --gid 2000`), which is why the store PS shares with `bcce-is`
is owned `1100:2000`. Override them together or not at all.

| ID | Type | Name | Purpose |
|----|------|------|---------|
| 1100 | User ID | `runAsUser` | Application process owner |
| 2000 | Group ID | `fsGroup` | Application group ownership, and volume access group |

`fsGroupChangePolicy: OnRootMismatch` is load-bearing, not a nicety. With the default
(`Always`) the kubelet recursively chowns the whole volume on every pod start, which on
a production-sized store adds minutes to startup.

### File Permissions

```bash
# Secret volume mounts (read-only), owned root:<fsGroup> by the kubelet
/usr/bcce-ps/log4j:      0640 (root:2000)   # log4j2-secret
/usr/bcce-ps/customized: 0640 (root:2000)   # customized-secret
/usr/bcce-ps/key:        0640 (root:2000)   # encryption-key-secret

# Writable data volume
/mnt/bcce/data:  pvc mode      -> (root:2000, g+rwx applied by fsGroup)  # data-primary
/mnt/bcce/data:  hostPath mode -> WHATEVER THE NODE SAYS, typically root:root 0755
```

**`fsGroup` IS INERT ON THE hostPath ARM, AND THIS BLOCK USED TO CLAIM OTHERWISE**
(corrected under BCCE-6027 / P1-T12). The kubelet applies `fsGroup` ownership only to
volume types it manages; `hostPath` is not one of them, so a `DirectoryOrCreate` volume
keeps the `root:root 0755` the kubelet created it with while this container runs
`1100:2000` — present, mounted, and not writable. That is H0: the first symptom is an
`IOException` from inside the application naming neither the uid nor the owner.
The `storage-preflight-data` init container (BCCE-6027 / S-3, S-4) now catches it before
the application starts and prints the effective identity, the directory's real owner and
mode, and the `chown`/`chmod` that fixes it. Only the `pvc` line above is what `fsGroup`
actually delivers.

BCCE-6027 (P1-T20): the `0640` above is set explicitly, via
`defaultMode: {{ include "bcceCommon.secretDefaultMode" . }}` on each secret volume.
Omitting `defaultMode` is not "unset" — Kubernetes substitutes **0644**, i.e. the
encryption key and the customized properties were world-readable to every container in
the pod, including the fluent-bit sidecar, which runs as uid 1000 while this container
runs as 1100.

The **group** bit is what grants this container access, not the owner bit. Kubernetes
owns secret-volume files as `root:<fsGroup>` and nothing here runs as root, so `0400`
would lock the application out of its own configuration. `fsGroup: 2000` is what makes
`0640` readable: it is applied as a supplemental group to every container regardless of
whether the gid exists in the image (it does here — `PS/Dockerfile` creates gid 2000).

Three earlier claims in this block were wrong and have been corrected against the render:
there is no `/usr/bcce-ps/database` mount and never was; the log4j path is
`/usr/bcce-ps/log4j`, not `/usr/bcce-ps/log4j2`; and `/var/log/bcce-ps` is an in-image
directory, not a volume. The mode was documented as `444` and the ownership as
`bcce:bcce-volumes`; neither has ever matched the chart — the image's uid 1100 is
`bcceUser` and its gid 2000 is `bcceGroup` (`PS/Dockerfile:3-4`).

### Container Security Context

```yaml
containerSecurityContext:
  allowPrivilegeEscalation: false     # Prevent privilege escalation
  readOnlyRootFilesystem: false       # Allow write to filesystem
  capabilities:
    drop: ["ALL"]                     # Drop all capabilities
```

### Security Best Practices

1. **No Root Access**: Application runs as user 1100
2. **No Privilege Escalation**: Cannot become root
3. **Read-only Secrets**: Configuration files mounted read-only
4. **Dropped Capabilities**: All Linux capabilities removed
5. **Network Policies**: Recommended to configure NetworkPolicies
6. **RBAC**: Limited permissions via Role
7. **Secrets Encryption**: Use Kubernetes secret encryption at rest

### Checking Security Context

```bash
# View security context in deployment
kubectl get deployment bcce-ps -n bcce -o yaml | grep -A 20 securityContext

# View actual pod security context
kubectl get pod <pod-name> -n bcce -o jsonpath='{.spec.securityContext}'

# Verify running user in container
# The account names come from PS/Dockerfile: `groupadd bcceGroup --gid 2000`,
# `useradd bcceUser --uid 1100 --gid 2000`.
kubectl exec <pod-name> -n bcce -- whoami
# Output: bcceUser

kubectl exec <pod-name> -n bcce -- id
# Output: uid=1100(bcceUser) gid=2000(bcceGroup) groups=2000(bcceGroup)
```

A supplementary group in that `groups=` list that is *not* 2000 means `fsGroup` has been
overridden away from the image's own gid — the store is owned `1100:2000`, so keep them
in step.

---

**Last Updated**: $(date)
**Chart Version**: 1.6.1
**Kubernetes Version**: 1.19+
