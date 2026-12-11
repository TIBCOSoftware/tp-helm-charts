# BCCE CMS (ConfigStore Management Server) Kubernetes Resources Documentation

This document lists all Kubernetes resources, properties, ConfigMaps, volume mounts, secrets, and other K8s objects created for the bcce-cms service. This information is provided for customers who want to create their own charts and need to know the required configurations.

Object names and the `app.kubernetes.io/instance` label below are written as `{instance}`,
which is `global.instanceName` falling back to the Helm release name. The two differ in CP
mode, where the orchestrator sets a release name that is not the instance name. A bare
`bcce-cms` is never the name of anything this chart creates.

## Table of Contents
1. [Overview](#overview)
2. [Kubernetes Resources](#kubernetes-resources)
   - Job (Schema Initialization)
   - ServiceAccount
   - Role (RBAC)
   - RoleBinding (RBAC)
   - ConfigMap
   - Secrets
3. [Volume Mounts](#volume-mounts)
4. [Environment Variables](#environment-variables)
5. [Service Configuration](#service-configuration)
6. [Deployment Configuration](#deployment-configuration)
7. [Health Probes](#health-probes)
8. [Security Context](#security-context)
9. [Resource Requirements](#resource-requirements)
10. [Init Containers](#init-containers)
11. [Schema Initialization](#schema-initialization)
12. [Validation and Troubleshooting](#validation-and-troubleshooting)
13. [Integration with Other BCCE Components](#integration-with-other-bcce-components)

---

## Overview

The BCCE CMS (ConfigStore Management Server) deployment consists of the following Kubernetes resources:
- **Job** (Optional): Schema initialization job that runs as Helm pre-install/pre-upgrade hook
- **Deployment**: Manages the CMS application pods with init containers
- **Service**: Exposes the CMS service (ClusterIP on port 6070)
- **ConfigMap**: Stores CMS application properties
- **Secrets**: Stores sensitive configuration (Database credentials, Encryption key, Log4j2, Credentials, Customized properties)
  
  Note: The `credentials`, `customized` and `encryptionKey` secrets support providing file contents at install time using Helm's `--set-file` flag. See OVERRIDABLE_VALUES.md for examples and details.
- **ServiceAccount**: Manages pod identity for RBAC
- **Role (RBAC)**: Defines least-privilege permissions for CMS pods
- **RoleBinding (RBAC)**: Binds ServiceAccount to Role for permission enforcement
- **Init Containers**: 
  - AUS service availability check
  - Schema initialization check and wait (when enabled)

---

## Kubernetes Resources

### 1. Deployment (`bcce-cms`)

**Resource Type**: `apps/v1/Deployment`  
**Name**: `{instance}-bcce-cms` (e.g., `test-bcce-cms`)  
**Namespace**: Configurable via `global.namespace` (default: `helm-test`)

**Labels**:
```yaml
app.kubernetes.io/name: bcce-cms
app.kubernetes.io/instance: {instance}
app.kubernetes.io/version: "1.6.1"
app.kubernetes.io/managed-by: Helm
helm.sh/chart: bcce-cms-1.6.1
app.kubernetes.io/part-of: bcce
```

**Annotations**:
```yaml
checksum/config: {{ sha256sum of configmap.yaml }}
checksum/secret-database: {{ sha256sum of secret-database.yaml }}
checksum/secret-encryptionkey: {{ sha256sum of secret-encryptionkey.yaml }}
checksum/secret-credentials: {{ sha256sum of secret-credentials.yaml }}
```
*These checksums trigger pod restarts when configurations change*

**Selector**:
```yaml
matchLabels:
  app.kubernetes.io/name: bcce-cms
  app.kubernetes.io/instance: {instance}
```

**Replicas**: 1 (default, configurable via `replicaCount`)

---

### 2. Service (`bcce-cms`)

**Resource Type**: `v1/Service`  
**Name**: `{instance}-bcce-cms`  
**Namespace**: Configurable (default: `helm-test`)

**Type**: `ClusterIP` (default, configurable to `NodePort` or `LoadBalancer`)

**Ports**:
- **Port**: 6070 (internal service port)
- **TargetPort**: 6070 (container port)
- **NodePort**: 32020 (only when service.type is NodePort)
- **Protocol**: TCP

**Selector**:
```yaml
app.kubernetes.io/name: bcce-cms
app.kubernetes.io/instance: {instance}
```

**Purpose**: Exposes CMS management endpoints for:
- Trading partner management
- Protocol configuration
- Alert management
- System configuration
- REST API access

---

### 3. Job (Schema Initialization) — **not emitted by this chart**

> Schema-init Job support was removed; `charts/bcce-cms/templates/` contains no Job
> manifest and no Job is rendered in any mode. The shape below is kept as a description
> of the hook design only. *(This warning was previously an HTML comment, which is
> invisible in every rendered view of this file.)*

**Resource Type**: `batch/v1/Job`  
**Name**: `{instance}-bcce-cms-schema-init`  
**Namespace**: Configurable (default: `helm-test`)  

**Helm Annotations**:
```yaml
annotations:
  helm.sh/hook: pre-install,pre-upgrade
  helm.sh/hook-weight: "-5"
  helm.sh/hook-delete-policy: before-hook-creation
```

**Purpose**: 
- Runs as a Helm hook before the main deployment
- Initializes the database schema on first installation
- Idempotent - skips if schema already exists
- Ensures schema is ready before CMS deployment starts

**Labels**:
```yaml
app.kubernetes.io/name: bcce-cms
app.kubernetes.io/instance: {instance}
app.kubernetes.io/component: schema-init
app.kubernetes.io/part-of: bcce
```

**Job Spec**:
```yaml
backoffLimit: 3  # Retry up to 3 times on failure
ttlSecondsAfterFinished: 300  # Auto-cleanup after 5 minutes
restartPolicy: Never  # Don't restart on failure
```

**Init Containers** (run sequentially):

1. **check-schema**:
  - Image configuration for schema-init removed
   - Purpose: Check if schema table exists in database
   - Command: Query `information_schema.tables` for `BC_AS_VERSION_INFO` table
   - Writes result to shared volume (`/schema-check/result`):
     - `"SKIP"` if table exists
     - `"RUN"` if table missing
   - Always exits with code 0 (success)
  - Environment variables for DB are provided from `database.*` values and mounted secret (`secrets.database`)

**Main Container** (runs only if init containers succeed):

- **Name**: `schema-init`
- **Image**: Same as main CMS deployment (`{{ .Values.image.repository }}:{{ .Values.image.tag }}`)
- **Purpose**: Run CMS application to create database schema
- **Ports**: 6070 (HTTP)
- **Health Probes**:
  - Liveness: `/cms/v1/serverInfo/status`
  - Readiness: `/cms/v1/serverInfo/status`
  - Initial delay: 180s
-- **Environment Variables**: All CMS environment variables (JAVA_OPTS, etc.). Database credentials and URL are managed by `database.*` and the generated secret.
- **Volume Mounts**: 
  - ConfigMap for application properties
  - Shared `emptyDir` volume for schema check result
- **Behavior**: 
  - Checks `/schema-check/result` file
  - If `"SKIP"`: Exits immediately with success
  - If `"RUN"`: Runs bcce-cms to create schema
  - Job succeeds when readiness probe passes (if schema created)
  - Pod terminates after completion

**Configuration Values**:
```yaml
<!-- Schema initialization references removed -->
  enabled: false  # Enable schema initialization
  checkTable: "BC_AS_VERSION_INFO"  # Table to verify schema
  job:
    restartPolicy: Never
    backOffLimit: 3
    ttlSecondsAfterFinished: 300
  initContainer:
    image: "mysql:8.0"
    timeout: 300  # Used by deployment init container
  resources:
    limits:
      cpu: 500m
      memory: 1Gi
    requests:
      cpu: 250m
      memory: 512Mi
```

**Execution Flow**:
```
Helm Install/Upgrade
    ↓
Pre-Install Hook: schema-init Job
    ↓
Init: check-schema (query BC_AS_VERSION_INFO table)
    ↓
    ├─ Table exists → Write "SKIP" → Job succeeds (quick exit)
    │
    └─ Table missing → Write "RUN" → Continue to main container
           ↓
       Main: schema-init (run CMS to create schema)
           ↓
       Wait for readiness probe (CMS ready)
           ↓
       Job succeeds → Schema initialized
           ↓
Main Deployment starts
    ↓
Init: wait-for-schema (waits for table)
    ↓
Main: bcce-cms container
```

---

### 4. ServiceAccount

**Resource Type**: `v1/ServiceAccount`  
**Name**: `{instance}-bcce-cms`  
**Namespace**: Configurable (default: `helm-test`)

**Purpose**: Provides pod identity for Kubernetes RBAC (Role-Based Access Control). The ServiceAccount is bound to a Role that grants least-privilege access to necessary Kubernetes resources.

**Labels**:
```yaml
helm.sh/chart: bcce-cms-1.6.1
app.kubernetes.io/name: bcce-cms
app.kubernetes.io/instance: {instance}
app.kubernetes.io/version: "1.6.1"
app.kubernetes.io/managed-by: Helm
app.kubernetes.io/part-of: bcce
```

**Configuration**:
```yaml
serviceAccount:
  create: true        # Create ServiceAccount
  annotations: {}     # Optional annotations
  name: ""           # Auto-generated if not specified
```

**RBAC Integration**: When `rbac.create: true`, this ServiceAccount is automatically bound to a Role via RoleBinding, granting read-only access to ConfigMaps, Secrets, Pods, and Services within the namespace.

---

### 4. Role (RBAC)

**Resource Type**: `rbac.authorization.k8s.io/v1/Role`  
**Name**: `{instance}-bcce-cms`  
**Namespace**: Configurable (default: `helm-test`)

**Purpose**: Defines Kubernetes RBAC permissions for CMS pods following the least-privilege principle. Only grants read-only access to essential resources.

**Permissions**:

| Resource | API Group | Verbs | Purpose |
|----------|-----------|-------|---------|
| `configmaps` | `""` (core) | `get`, `list`, `watch` | Read application configuration |
| `secrets` | `""` (core) | `get`, `list`, `watch` | Read sensitive data (database, log4j2, credentials, customized, encryption key) |
| `pods` | `""` (core) | `get`, `list` | Read pod metadata for health checks |
| `services` | `""` (core) | `get`, `list` | Discover service endpoints |

**Configuration**:
```yaml
rbac:
  create: true  # Enable RBAC resources
  rules:
    configmaps: true  # Allow reading ConfigMaps
    secrets: true     # Allow reading Secrets
    pods: true        # Allow reading Pods
    services: true    # Allow reading Services
```

**YAML Definition**:
```yaml
apiVersion: rbac.authorization.k8s.io/v1
kind: Role
metadata:
  name: {{ include "bcce-cms.fullname" . }}
  namespace: {{ include "bcce-cms.namespace" . }}
rules:
  - apiGroups: [""]
    resources: ["configmaps"]
    verbs: ["get", "list", "watch"]
  - apiGroups: [""]
    resources: ["secrets"]
    verbs: ["get", "list", "watch"]
  - apiGroups: [""]
    resources: ["pods"]
    verbs: ["get", "list"]
  - apiGroups: [""]
    resources: ["services"]
    verbs: ["get", "list"]
```

**Security Features**:
- **Namespace-scoped**: Permissions limited to deployment namespace only
- **Read-only**: No write, update, or delete permissions
- **Least-privilege**: Only essential resources are accessible
- **No cluster-level access**: ClusterRole is not used

**Disabling RBAC**:
If your cluster doesn't support RBAC or you want to use a custom Role:
```yaml
rbac:
  create: false
```

---

### 5. RoleBinding (RBAC)

**Resource Type**: `rbac.authorization.k8s.io/v1/RoleBinding`  
**Name**: `{instance}-bcce-cms`  
**Namespace**: Configurable (default: `helm-test`)

**Purpose**: Binds the ServiceAccount to the Role, granting CMS pods the permissions defined in the Role.

**Binding Details**:
- **Role Reference**: `{instance}-bcce-cms` (Role)
- **Subject**: `{instance}-bcce-cms` (ServiceAccount)
- **Namespace**: Same as deployment namespace

**YAML Definition**:
```yaml
apiVersion: rbac.authorization.k8s.io/v1
kind: RoleBinding
metadata:
  name: {{ include "bcce-cms.fullname" . }}
  namespace: {{ include "bcce-cms.namespace" . }}
roleRef:
  apiGroup: rbac.authorization.k8s.io
  kind: Role
  name: {{ include "bcce-cms.fullname" . }}
subjects:
  - kind: ServiceAccount
    name: {{ include "bcce-cms.serviceAccountName" . }}
    namespace: {{ include "bcce-cms.namespace" . }}
```

**Effect**: Allows CMS pods to:
1. Read ConfigMaps for configuration
2. Read Secrets for sensitive data
3. Query pod status for health monitoring
4. Discover services for connectivity

---

## ConfigMap

### `bcce-cms-configmap`

**Resource Type**: `v1/ConfigMap`  
**Name**: `bcce-cms-configmap` (configurable via `configMaps.name`)  
**Namespace**: Configurable

**Data**:
| Key | Description | Source |
|-----|-------------|--------|
| `application.properties` | CMS configuration properties | Generated from values.yaml configuration |

**Content Example**:
```properties
# CMS Server Configuration
cms.server.port=6070

# Database Configuration
database.url={{ .Values.database.url }}
database.driver={{ .Values.database.driver }}
database.username={{ .Values.database.username }}
database.hikariPoolSize={{ .Values.database.hikariPoolSize }}
database.showSql={{ .Values.database.showSql }}

# BCCE Configuration
bcce.rest.rateLimit={{ .Values.bcce.rest.rateLimit }}
bcce.installation.prefix={{ .Values.bcce.installation.prefix }}
bcce.installation.name={{ .Values.bcce.installation.name }}
bcce.admin.pwdExpiredMonth={{ .Values.bcce.admin.pwdExpiredMonth }}

# CMS Features
cms.disableUac={{ .Values.cms.disableUac }}
cms.swagger.enabled={{ .Values.cms.swagger.enabled }}
```

**Purpose**: Non-sensitive application configuration accessed by CMS pods.

---

## Secrets

### 1. Database Secret (`bcce-cms-database`)

**Resource Type**: `v1/Secret`  
**Name**: `bcce-cms-database` (configurable via `secrets.database.name`)  
**Type**: `Opaque`

**Data**:
| Key | Description | Source File |
|-----|-------------|-------------|
| `database.properties` | Database connection credentials | `config/database.properties` |

**Content Example**:
```properties
database.url=jdbc:mysql://mysql-server:3306/cms_db?useSSL=false
database.driver=com.mysql.cj.jdbc.Driver
database.username=cms_user
database.password=SecurePassword123
```

**Mount Path**: `/usr/bcce-cms/database`  
**Read-Only**: Yes

**Purpose**: Stores database connection credentials securely. CMS requires database access for storing trading partners, protocols, alerts, and configurations.

---

### 2. Log4j2 Secret (`bcce-cms-log4j2`)

**Resource Type**: `v1/Secret`  
**Name**: `bcce-cms-log4j2` (configurable via `secrets.log4j2.name`)  
**Twin**: `bcce-cms-log4j2-fluentbit`, the same file plus the `/bcce-logs` appender (`config/log4j2-fluentbit.xml`), same key and mount (always rendered; mounted instead when the Fluent Bit switch is on, BCCE-6564 D23)  
**Type**: `Opaque`

**Data**:
| Key | Description | Source File |
|-----|-------------|-------------|
| `log4j2.xml` | Log4j2 logging configuration | `config/log4j2.xml` |

**Content Example**:
```xml
<?xml version="1.0" encoding="UTF-8"?>
<Configuration status="INFO">
  <Appenders>
    <Console name="Console" target="SYSTEM_OUT">
      <PatternLayout pattern="%d{HH:mm:ss.SSS} [%t] %-5level %logger{36} - %msg%n"/>
    </Console>
  </Appenders>
  <Loggers>
    <Root level="info">
      <AppenderRef ref="Console"/>
    </Root>
  </Loggers>
</Configuration>
```

**Mount Path**: `/usr/bcce-cms/log4j`  
**Read-Only**: Yes

**Purpose**: Configures logging behavior for CMS application.

**Sharing**: Can use `existingSecret: "common-log4j2"` to share log configuration across BCCE components.

---

### 3. Credentials Secret (`bcce-cms-credentials`)

**Resource Type**: `v1/Secret`  
**Name**: `bcce-cms-credentials` (configurable via `secrets.credentials.name`)  
**Type**: `Opaque`

**Data**:
| Key | Description | Source File |
|-----|-------------|-------------|
| `credentials.properties` | Application credentials | `config/credentials.properties`  |

**Content Example**:
```properties
# Application credentials
admin.username=admin
admin.password=encrypted_password_here
api.key=api_key_here
```

**Mount Path**: `/usr/bcce-cms/credentials`  
**Read-Only**: Yes

**Purpose**: Stores application-level credentials and API keys.

**Sharing**: Can use `existingSecret: "common-credentials"` to share credentials across BCCE components.

---

### 4. Customized Properties Secret (`bcce-cms-customized`)

**Resource Type**: `v1/Secret`  
**Name**: `bcce-cms-customized` (configurable via `secrets.customized.name`)  
**Type**: `Opaque`

**Data**:
| Key | Description | Source File |
|-----|-------------|-------------|
| `customized.properties` | Custom CMS configuration | `config/customized.properties` |

**Content Example**:
```properties
# Custom CMS properties
custom.feature.enabled=true
custom.timeout=30
custom.endpoint=https://custom-service:8443
```

**Mount Path**: `/usr/bcce-cms/customized`  
**Read-Only**: Yes

**Purpose**: Stores custom CMS configuration properties for environment-specific settings.

---

### 5. Encryption Key Secret (`bcce-cms-encryption-key`)

**Resource Type**: `v1/Secret`  
**Name**: `bcce-cms-encryption-key` (configurable via `secrets.encryptionKey.name`)  
**Type**: `Opaque`

**Data**:
| Key | Description | Source File |
|-----|-------------|-------------|
| `encryption_key.properties` | Encryption key for sensitive data | `config/encryption_key.properties` |

**Content Example**:
```properties
# Encryption key for CMS
encryption.key=Base64EncodedEncryptionKey
encryption.algorithm=AES256
```

**Mount Path**: `/usr/bcce-cms/key`  
**Read-Only**: Yes

**Purpose**: Stores encryption keys used by CMS to encrypt sensitive data in the database (passwords, certificates, etc.).

---

## Volume Mounts

### Overview

CMS requires 5 volume mounts for configuration and secrets:

| Volume Name | Mount Path | Source | Read Only | Purpose |
|-------------|------------|--------|-----------|---------|
| `config-volume` | `/usr/bcce-cms/config` | ConfigMap: `bcce-cms-configmap` | Yes | Application properties |
| `database-secret-volume` | `/usr/bcce-cms/database` | Secret: `bcce-cms-database` | Yes | Database credentials |
| `log4j2-secret-volume` | `/usr/bcce-cms/log4j` | Secret: `bcce-cms-log4j2` (`bcce-cms-log4j2-fluentbit` when the Fluent Bit switch is on) | Yes | Log4j2 configuration |
| `credentials-secret-volume` | `/usr/bcce-cms/credentials` | Secret: `bcce-cms-credentials` | Yes | Application credentials |
| `customized-secret-volume` | `/usr/bcce-cms/customized` | Secret: `bcce-cms-customized` | Yes | Custom properties |
| `encryption-key-secret-volume` | `/usr/bcce-cms/key` | Secret: `bcce-cms-encryption-key` | Yes | Encryption keys |

### Volume Definitions

```yaml
volumes:
  - name: config-volume
    configMap:
      name: bcce-cms-configmap
  - name: database-secret-volume
    secret:
      secretName: bcce-cms-database
  - name: log4j2-secret-volume
    secret:
      secretName: bcce-cms-log4j2
  - name: credentials-secret-volume
    secret:
      secretName: bcce-cms-credentials
  - name: customized-secret-volume
    secret:
      secretName: bcce-cms-customized
  - name: encryption-key-secret-volume
    secret:
      secretName: bcce-cms-encryption-key
```

### File Structure Inside Container

```
/usr/bcce-cms/
├── config/
│   └── application.properties          # From ConfigMap
├── database/
│   └── database.properties            # From Secret
├── log4j/
│   └── log4j2.xml                     # From Secret
├── credentials/
│   └── credentials.properties          # From Secret
├── customized/
│   └── customized.properties          # From Secret
└── key/
    └── encryption_key.properties      # From Secret
```

---

## Environment Variables

### ConfigMap-Based Variables

```yaml
- name: CMS_SERVER_PORT
  valueFrom:
    configMapKeyRef:
      name: bcce-cms-configmap
      key: CMS_SERVER_PORT
```

### Explicit Variables

| Variable | Default | Description |
|----------|---------|-------------|
| `DATABASE_URL` | From values | Database JDBC URL |
| `DATABASE_USERNAME` | From values | Database username |
| `DATABASE_PASSWORD` | From values | Database password |
| `JAVA_OPTS` | `-Xms512m -Xmx1024m` | JVM options |
| `CMS_LOG_LEVEL` | `INFO` | Application log level |
| `CMS_CONFIG_PATH` | `/opt/tibco/bcce/cms/config` | Configuration path |

---

## Service Configuration

### Service Specification

```yaml
apiVersion: v1
kind: Service
metadata:
  name: bcce-cms
  namespace: helm-test
spec:
  type: ClusterIP
  ports:
    - port: 6070
      targetPort: 6070
      protocol: TCP
      name: http
  selector:
    app.kubernetes.io/name: bcce-cms
    app.kubernetes.io/instance: test-release
```

### Service Types

**ClusterIP** (Default):
- Internal cluster access only
- Used for service-to-service communication
- Example: bcce-as → bcce-cms

**NodePort**:
```yaml
service:
  type: NodePort
  port: 6070
  nodePort: 32020
```
- Exposes on all node IPs
- Access: `http://<node-ip>:32020`

**LoadBalancer**:
```yaml
service:
  type: LoadBalancer
  port: 6070
```
- Cloud provider load balancer
- External IP assigned automatically

---

## Deployment Configuration

### Pod Specification

**Replica Count**: 1 (default)

**Container Specification**:
```yaml
containers:
  - name: bcce-cms
    image: 10.233.7.219:443/bcce-cms:1.6.1.004
    ports:
      - containerPort: 6070
        protocol: TCP
    env:
      - name: CMS_SERVER_PORT
        value: "6070"
    resources:
      limits:
        cpu: 1000m
        memory: 2Gi
      requests:
        cpu: 500m
        memory: 1Gi
```

---

## Health Probes

### Startup Probe

**Purpose**: Checks if CMS has started successfully

```yaml
startupProbe:
  httpGet:
    path: /cms/v1/serverInfo/status
    port: 6070
  initialDelaySeconds: 60
  periodSeconds: 10
  timeoutSeconds: 5
  failureThreshold: 30
```

- **Initial Delay**: 60 seconds
- **Period**: Check every 10 seconds
- **Timeout**: 5 seconds per check
- **Failure Threshold**: 30 failures (5 minutes total) before giving up

### Readiness Probe

**Purpose**: Checks if CMS is ready to accept traffic

```yaml
readinessProbe:
  httpGet:
    path: /cms/v1/serverInfo/status
    port: 6070
  initialDelaySeconds: 90
  periodSeconds: 10
  timeoutSeconds: 5
  failureThreshold: 3
```

- **Initial Delay**: 90 seconds
- **Period**: Check every 10 seconds
- **Failure Threshold**: 3 failures before marking not ready

### Liveness Probe

**Purpose**: Checks if CMS is still running

```yaml
livenessProbe:
  httpGet:
    path: /cms/v1/serverInfo/status
    port: 6070
  initialDelaySeconds: 120
  periodSeconds: 60
  timeoutSeconds: 5
  failureThreshold: 3
```

- **Initial Delay**: 120 seconds
- **Period**: Check every 60 seconds
- **Failure Threshold**: 3 failures before restarting container

---

## Security Context

### Pod Security Context

```yaml
podSecurityContext:
  runAsNonRoot: true
  runAsUser: 1100
  runAsGroup: 2000
  fsGroup: 2000
  seccompProfile:
    type: RuntimeDefault
```

- **Run As User**: UID 1100 (non-root)
- **Run As Group**: GID 2000
- **FS Group**: GID 2000 (for volume permissions)
- **Non-Root Enforcement**: Enabled

> **Corrected.** Earlier revisions of this block gave `runAsUser: 1200` and
> `runAsUser: 1200` again below, `fsGroup: 3000`, and a `fsGroupChangePolicy:
> "OnRootMismatch"` entry. None of the three matched `values.yaml`: `CMS/Dockerfile`
> creates **1100**:2000 (uid 1200 is defined by no image in the fleet), `fsGroup` is
> **2000** since BCCE-6027 / S-4, and this chart sets **no** `fsGroupChangePolicy` at
> all — that field exists on `bcce-is`, `bcce-ps` and `fsrest`, which have data
> volumes worth skipping a recursive chown on.

### Container Security Context

Hardening only — no identity. Applied identically to the `bcce-cms` container and to
both init containers (`check-db-connectivity`, `check-search-connectivity`):

```yaml
securityContext:
  allowPrivilegeEscalation: false
  readOnlyRootFilesystem: false
  capabilities:
    drop:
      - ALL
```

- **Privilege Escalation**: Disabled
- **Capabilities**: All dropped
- **Identity**: inherited from the pod (1100:2000, `runAsNonRoot: true`) — deliberately
  not restated. These three fields, by contrast, are container-only in the Kubernetes
  API and are **never** inherited, so every container must carry them itself.

*BCCE-6027 (P1-T19): container-level `runAsNonRoot`/`runAsUser` removed as redundant
with the pod block; the two init containers previously had no securityContext at all.*

---

## Resource Requirements

### Default Resources

```yaml
resources:
  limits:
    cpu: 1000m      # 1 CPU core
    memory: 2Gi     # 2 GB RAM
  requests:
    cpu: 500m       # 0.5 CPU cores
    memory: 1Gi     # 1 GB RAM
```

### Recommendations by Deployment Size

| Environment | CPU Request | CPU Limit | Memory Request | Memory Limit |
|-------------|-------------|-----------|----------------|--------------|
| Development | 250m | 500m | 512Mi | 1Gi |
| Testing | 500m | 1000m | 1Gi | 2Gi |
| Production (Small) | 1000m | 2000m | 2Gi | 4Gi |
| Production (Large) | 2000m | 4000m | 4Gi | 8Gi |

### JVM Alignment

Align `JAVA_OPTS` with memory limits:
- **1Gi limit**: `-Xms512m -Xmx768m`
- **2Gi limit**: `-Xms1g -Xmx1536m`
- **4Gi limit**: `-Xms2g -Xmx3g`

---

## Init Containers

The deployment uses init containers to ensure proper startup sequence and dependencies.

### 1. Schema Initialization Wait (wait-for-schema)

**Condition**: Only present when `schemaInit.enabled: true`

**Purpose**: Waits for database schema to be initialized before starting the main CMS container

**Configuration**:
```yaml
schemaInit:
  enabled: true
  checkTable: "BC_AS_VERSION_INFO"
  initContainer:
    image: "mysql:8.0"
    timeout: 300  # Maximum wait time in seconds
```

**Container Spec**:
```yaml
initContainers:
  - name: wait-for-schema
    image: mysql:8.0
    imagePullPolicy: IfNotPresent
    command:
      - sh
      - -c
      - |
        echo "Checking if schema table BC_AS_VERSION_INFO exists..."
        
        # Extract database connection details
        DB_URL="${DATABASE_URL}"
        DB_HOST=$(echo $DB_URL | sed -n 's/.*:\/\/\([^:]*\):.*/\1/p')
        DB_PORT=$(echo $DB_URL | sed -n 's/.*:\([0-9]*\)\/.*/\1/p')
        DB_NAME=$(echo $DB_URL | sed -n 's/.*\/\([^?]*\).*/\1/p')
        
        echo "Connecting to database: ${DB_NAME} at ${DB_HOST}:${DB_PORT}"
        
        # Loop until schema is initialized
        MAX_WAIT=300
        ELAPSED=0
        RETRY_INTERVAL=5
        
        while [ $ELAPSED -lt $MAX_WAIT ]; do
          # Check if table exists
          TABLE_EXISTS=$(mysql -h ${DB_HOST} -P ${DB_PORT} -u ${DATABASE_USERNAME} \
            -p${DATABASE_PASSWORD} -D ${DB_NAME} -N -B -e \
            "SELECT COUNT(*) FROM information_schema.tables \
             WHERE table_schema='${DB_NAME}' AND table_name='BC_AS_VERSION_INFO';" \
            2>/dev/null || echo "0")
          
          if [ "$TABLE_EXISTS" = "1" ]; then
            echo "Schema table BC_AS_VERSION_INFO exists. Schema is initialized."
            echo "Proceeding with bcce-cms deployment."
            exit 0
          else
            echo "Schema table does not exist yet. Waiting... (${ELAPSED}s/${MAX_WAIT}s)"
            sleep $RETRY_INTERVAL
            ELAPSED=$((ELAPSED + RETRY_INTERVAL))
          fi
        done
        
        echo "ERROR: Timeout waiting for schema initialization after ${MAX_WAIT}s"
        exit 1
    env:
      - name: DATABASE_URL
        valueFrom:
          secretKeyRef:
            name: bcce-cms-database
            key: url
      - name: DATABASE_USERNAME
        valueFrom:
          secretKeyRef:
            name: bcce-cms-database
            key: username
      - name: DATABASE_PASSWORD
        valueFrom:
          secretKeyRef:
            name: bcce-cms-database
            key: password
```

**Behavior**:
- Polls database every 5 seconds for schema table existence
- Continues for up to 300 seconds (configurable via `schemaInit.initContainer.timeout`)
- Exits successfully when table found
- Fails with timeout error if table not found within timeout period

**Why it's needed**: 
- Ensures schema initialization job has completed before starting CMS
- Prevents CMS from starting with incomplete schema
- Provides clear failure message if schema initialization fails
- Works with Helm hooks to coordinate job and deployment timing

---

### Init Container Execution Order

When init containers are enabled:

1. **wait-for-schema** runs first (if schema init enabled)
   - Waits for schema table to exist
   - Polls database until table found or timeout

2. **Main CMS container** starts only after init succeeds
   - Schema guaranteed to exist
   - Safe to start CMS application

---

## Schema Initialization

### Overview

The bcce-cms chart supports automated database schema initialization through a Kubernetes Job that runs as a Helm pre-install/pre-upgrade hook.

### Architecture

**Components**:
1. **Schema Init Job** (Helm Hook)
   - Runs before deployment
   - Creates schema if missing
   - Completes when CMS reaches ready state

2. **Deployment Init Container** (wait-for-schema)
   - Waits for schema to exist
   - Polls database for schema table
   - Blocks deployment until schema ready

### Execution Flow

```
Helm Install/Upgrade Triggered
        ↓
┌───────────────────────────────────────┐
│  PRE-INSTALL/PRE-UPGRADE HOOK         │
│  Job: bcce-cms-schema-init            │
│                                        │
│  Init: check-schema                   │
│    ↓                                   │
│  ┌─ Table exists? → Yes → Job Success │
│  │                                     │
│  └─ No ↓                               │
│    Container: schema-init             │
│    (Run CMS to create schema)         │
│    ↓                                   │
│    Wait for readiness probe           │
│    ↓                                   │
│    Job Success                         │
└───────────────────────────────────────┘
        ↓
┌───────────────────────────────────────┐
│  MAIN DEPLOYMENT                      │
│  Deployment: bcce-cms                 │
│                                        │
│  Init: wait-for-schema                │
│    (Poll database for table)          │
│    ↓                                   │
│  Container: bcce-cms                  │
│    (Start CMS application)            │
└───────────────────────────────────────┘
```

### Configuration

**Enable Schema Initialization**:
```yaml
schemaInit:
  enabled: true
  checkTable: "BC_AS_VERSION_INFO"
```

**Full Configuration Options**:
```yaml
schemaInit:
  # Enable/disable schema initialization
  enabled: false
  
  # Table to check if schema exists
  checkTable: "BC_AS_VERSION_INFO"
  
  # Job configuration
  job:
    restartPolicy: Never
    backOffLimit: 3  # Retry up to 3 times
    ttlSecondsAfterFinished: 300  # Cleanup after 5 minutes
  
  # Init container settings
  initContainer:
    image: "mysql:8.0"  # Image with DB client
    timeout: 300  # Max wait in deployment init container
  
  # Resource limits for schema init job
  resources:
    limits:
      cpu: 500m
      memory: 1Gi
    requests:
      cpu: 250m
      memory: 512Mi
```

### Behavior Characteristics

**Idempotent**:
- Can be run multiple times safely
- Checks if schema exists before creating
- Skips initialization if table found

**Sequential**:
- Job runs before deployment (Helm hook)
- Deployment waits for schema (init container)
- Prevents race conditions

**Validated**:
- Job succeeds only when CMS reaches ready state
- Deployment polls database for confirmation
- Clear failure messages if schema creation fails

**Auto-cleanup**:
- Completed job pods deleted after 300 seconds
- Failed job pods kept for troubleshooting
- Job resource itself remains for audit

### Monitoring

**Check Job Status**:
```bash
# List jobs
kubectl get jobs -n <namespace>

# Job details
kubectl describe job bcce-cms-schema-init -n <namespace>

# Job logs
kubectl logs job/bcce-cms-schema-init -c schema-init -n <namespace>

# Init container logs
kubectl logs job/bcce-cms-schema-init -c check-schema -n <namespace>
```

**Check Deployment Init Container**:
```bash
# View wait-for-schema logs
kubectl logs deployment/bcce-cms -c wait-for-schema -n <namespace>

# Describe pod to see init container status
kubectl describe pod -l app.kubernetes.io/name=bcce-cms -n <namespace>
```

### Troubleshooting Schema Initialization

#### Job Stuck or Failing

**Check job status**:
```bash
kubectl get job bcce-cms-schema-init -n <namespace>
kubectl describe job bcce-cms-schema-init -n <namespace>
```

**Common Issues**:

1. **Database Connection Failed**:
   ```bash
   # Check schema check logs
   kubectl logs job/bcce-cms-schema-init -c check-schema -n <namespace>
   
   # Verify database connectivity
   kubectl exec -it deployment/bcce-cms -n <namespace> -- \
     mysql -h <db-host> -u <username> -p<password> -e "SELECT 1"
   ```

3. **Schema Creation Timeout**:
   ```bash
   # Check schema-init container logs
   kubectl logs job/bcce-cms-schema-init -c schema-init -n <namespace>
   
   # Check readiness probe status
   kubectl describe pod -l app.kubernetes.io/component=schema-init -n <namespace>
   ```

4. **Increase Resources**:
   ```yaml
   schemaInit:
     resources:
       limits:
         cpu: 1000m
         memory: 2Gi
   ```

#### Deployment Stuck Waiting for Schema

**Check deployment init container**:
```bash
# View wait-for-schema logs
kubectl logs deployment/bcce-cms -c wait-for-schema -n <namespace> -f

# Check if job completed
kubectl get job bcce-cms-schema-init -n <namespace>
```

**Solutions**:

1. **Verify job succeeded**:
   ```bash
   kubectl get job bcce-cms-schema-init -n <namespace>
   # Should show COMPLETIONS: 1/1
   ```

2. **Check database table exists**:
   ```bash
   kubectl exec -it deployment/bcce-cms -n <namespace> -- \
     mysql -h <db-host> -u <username> -p<password> -D <database> -e \
     "SELECT COUNT(*) FROM information_schema.tables \
      WHERE table_schema='<database>' AND table_name='BC_AS_VERSION_INFO'"
   ```

3. **Increase timeout**:
   ```yaml
   schemaInit:
     initContainer:
       timeout: 600  # Increase to 10 minutes
   ```

#### Manual Schema Verification

**Check if schema table exists**:
```bash
# Connect to database
kubectl exec -it deployment/bcce-cms -n <namespace> -- mysql \
  -h <db-host> -P <db-port> -u <username> -p<password> -D <database>

# Query for schema table
SELECT * FROM information_schema.tables 
WHERE table_schema='<database>' 
  AND table_name='BC_AS_VERSION_INFO';
```

### Disabling Schema Initialization

If you prefer manual schema management:
```yaml
schemaInit:
  enabled: false
```

**Note**: With schema init disabled:
- No job will be created
- No wait-for-schema init container
- Deployment starts immediately
- You must ensure schema exists manually

---

## Validation and Troubleshooting

### Pre-Installation Validation

```bash
# Validate chart syntax
helm lint ./bcce-cms

# Dry-run to check rendered templates
helm install bcce-cms ./bcce-cms --dry-run --debug

# Template rendering test
helm template bcce-cms ./bcce-cms > rendered.yaml
```

### Post-Installation Checks

```bash
# Check all resources are created
kubectl get all -l app.kubernetes.io/name=bcce-cms -n <namespace>

# Verify pod status
kubectl get pods -l app.kubernetes.io/name=bcce-cms -n <namespace>

# Check init container status
kubectl describe pod <pod-name> -n <namespace> | grep -A 10 "Init Containers"

# Verify ConfigMap
kubectl get configmap bcce-cms-configmap -n <namespace> -o yaml

# Verify secrets exist
kubectl get secrets -n <namespace> | grep -E 'bcce-cms-database|bcce-cms-log4j2|bcce-cms-credentials|bcce-cms-customized|bcce-cms-encryption-key'
```

### Common Issues

#### 1. Pod Stuck in Init State

**Symptom**: Pod remains in Init:0/1 status

**Solution**:
```bash
# Check init container logs
kubectl logs <pod-name> -c wait-for-schema -n <namespace>

# Describe pod to see init container status
kubectl describe pod -l app.kubernetes.io/name=bcce-cms -n <namespace>
```

#### 2. CMS Pod Failing to Start

**Symptom**: Pod crashes or restarts frequently

**Solution**:
```bash
# Check application logs
kubectl logs <pod-name> -n <namespace> --previous

# Verify all secrets are mounted correctly
kubectl exec <pod-name> -n <namespace> -- ls -la /usr/bcce-cms/

# Check resource constraints
kubectl describe pod <pod-name> -n <namespace> | grep -A 5 "Limits"
```

#### 3. Service Not Accessible

**Symptom**: Cannot connect to CMS service

**Solution**:
```bash
# Verify service has endpoints  (substitute {instance} throughout)
kubectl describe svc {instance}-bcce-cms -n <namespace>

# Check pod readiness
kubectl get pods -l app.kubernetes.io/name=bcce-cms,app.kubernetes.io/instance={instance} -n <namespace>

# Test service connectivity from another pod
kubectl run -it --rm curl --image=curlimages/curl --restart=Never -n <namespace> -- \
  curl http://{instance}-bcce-cms:6070/cms/v1/serverInfo/status
```

> The bare host `bcce-cms` is **not** a Service name in any configuration — every object
> this chart creates is prefixed. Substitute `{instance}` (`global.instanceName`, falling
> back to the release name) before running these, and pass `-n <namespace>` to
> `kubectl run` so the probe pod lands beside the Service it is testing.

#### 4. Database Connection Issues

**Symptom**: CMS logs show database connection errors

**Solution**:
```bash
# Verify database secret
kubectl get secret bcce-cms-database -n <namespace> -o yaml

# Check database connectivity from pod
kubectl exec <pod-name> -n <namespace> -- nc -zv <db-host> <db-port>

# Verify database credentials are correct
kubectl exec <pod-name> -n <namespace> -- cat /usr/bcce-cms/database/database.properties
```

#### 5. RBAC Permission Issues

**Symptom**: Pod logs show "forbidden" errors when accessing Kubernetes API

**Solution**:
```bash
# Check if RBAC resources exist
kubectl get role,rolebinding -l app.kubernetes.io/name=bcce-cms -n <namespace>

# Verify ServiceAccount is bound to Role
kubectl describe rolebinding {instance}-bcce-cms -n <namespace>

# Check Role permissions
kubectl describe role {instance}-bcce-cms -n <namespace>

# Verify pod is using correct ServiceAccount
kubectl get pod <pod-name> -n <namespace> -o jsonpath='{.spec.serviceAccountName}'

# Test permissions manually
kubectl auth can-i get configmaps --as=system:serviceaccount:<namespace>:<sa-name> -n <namespace>
```

**Common RBAC Issues**:

1. **RBAC disabled in values**: Set `rbac.create: true` in values.yaml
2. **Wrong ServiceAccount**: Verify pod uses correct ServiceAccount
3. **Cluster doesn't support RBAC**: Some managed clusters have RBAC restrictions
4. **Insufficient permissions**: Add required resources to `rbac.rules`
5. **Namespace mismatch**: Ensure Role, RoleBinding, and ServiceAccount are in same namespace

---

## Integration with Other BCCE Components

### Required Dependencies

**Database**:
- **Required**: Yes
- **Supported**: MySQL 5.7+/8.0+, PostgreSQL 12+, Oracle, SQL Server
- **Purpose**: Store trading partners, protocols, alerts, configurations
- **Credentials**: `bcce-cms-database` secret

### Dependent Services

The following BCCE services depend on CMS:

**bcce-as (AdminServer/Frontend)**:
- Purpose: UI for CMS management
- Connection: HTTP REST API
- Endpoint: `http://{instance}-bcce-cms.<namespace>.svc.cluster.local:6070/cms/v1/*`

**TAS (Tenant Access Service)**:
- Purpose: Multi-tenant data access
- Connection: HTTP REST API
- Served by **bcce-cms** on the same `:6070` endpoint since the 1.8.0 consolidation.
  There is no separate `bcce-tas` Service.

**bcce-protocols (B2B Protocols)**:
- Purpose: Protocol configuration retrieval
- Connection: HTTP REST API

### Network Requirements

**Inbound**:
- Port 6070 (HTTP) - REST API endpoints for management operations

**Outbound**:
- Database port - typically 3306 (MySQL), 1521 (Oracle), 1433 (SQL Server)

---

## Additional Resources

- **Helm Chart Repository**: See repository README for installation instructions
- **BCCE Documentation**: Refer to TIBCO BCCE product documentation
- **Kubernetes Documentation**: https://kubernetes.io/docs/
- **Helm Documentation**: https://helm.sh/docs/

---

## Appendix

### Default Values Reference

See `values.yaml` for complete default configuration.

### Environment Variable Reference

| Variable | Default | Description |
|----------|---------|-------------|
| `database.properties` | `/usr/bcce-cms/database/database.properties` | Database config path |
| `log4j2.configurationFile` | `/usr/bcce-cms/log4j/log4j2.xml` | Log4j2 config path |
| `credentials.file` | `/usr/bcce-cms/credentials/credentials.properties` | Credentials path |
| `customized.file` | `/usr/bcce-cms/customized/customized.properties` | Custom properties path |
| `encryption.key.file` | `/usr/bcce-cms/key/encryption_key.properties` | Encryption key path |
| `cms.server.port` | `6070` | Server port |
| `fsRestProperties.server.baseUrl` | `http://{instance}-fsrest.{namespace}.svc.cluster.local:8080/ForesightREST` | ForesightREST base URL, used by PMP's Self-Validation Tool . Override with `cms.fsRest.baseUrl`. Served by the **fsrest** subchart on 8080 — fsrest was not folded into CMS by the 1.8.0 consolidation, and `bcce-cms:6070/ForesightREST` returns 403 (unmapped). Same property and same derivation as `bcce-is`; keep the two in step. Requires `fsrest.enabled: true` |
| `JAVA_OPTS` | `-Xms512m -Xmx1024m` | JVM options |

### Secret Key Reference

| Secret Name | Key | Description |
|-------------|-----|-------------|
| `bcce-cms-database` | `database.properties` | Database credentials |
| `bcce-cms-log4j2` | `log4j2.xml` | Logging configuration |
| `bcce-cms-log4j2-fluentbit` | `log4j2.xml` | The same plus the `/bcce-logs` appender (always rendered; mounted instead when the Fluent Bit switch is on, BCCE-6564 D23) |
| `bcce-cms-credentials` | `credentials.properties` | Application credentials |
| `bcce-cms-customized` | `customized.properties` | Custom properties |
| `bcce-cms-encryption-key` | `encryption_key.properties` | Encryption keys |

---

*Document Version: 1.0*  
*Last Updated: October 31, 2025*  
*Chart Version: 1.6.1*
