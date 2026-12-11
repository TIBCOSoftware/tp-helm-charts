# BCCE IS (Interior Service) Kubernetes Resources Documentation

This document lists all Kubernetes resources, properties, ConfigMaps, volume mounts, secrets, and other K8s objects created for the bcce-is service. This information is provided for customers who want to create their own charts and need to know the required configurations.

Object names and the `app.kubernetes.io/instance` label below are written as `{instance}`,
which is `global.instanceName` falling back to the Helm release name. The two differ in CP
mode, where the orchestrator sets a release name that is not the instance name.

## Table of Contents
1. [Overview](#overview)
2. [Prerequisites](#prerequisites)
3. [Kubernetes Resources](#kubernetes-resources)
4. [ConfigMap](#configmap)
5. [Secrets](#secrets)
6. [Volume Mounts](#volume-mounts)
7. [Environment Variables](#environment-variables)
8. [Pre-Install Schema Check Job](#pre-install-schema-check-job)
9. [Service Configuration](#service-configuration)
10. [Deployment Configuration](#deployment-configuration)
11. [Health Probes](#health-probes)
12. [Security Context](#security-context)
13. [Resource Requirements](#resource-requirements)
14. [Validation and Troubleshooting](#validation-and-troubleshooting)

---

## Overview

The BCCE IS (Interior Server) deployment consists of the following Kubernetes resources:
- **Pre-Install Job**: Schema-checker validates database schema before deployment (MANDATORY GATING)
- **Deployment**: Manages the IS application pods
- **Service**: Exposes the IS service (ClusterIP on port 8080)
- **ConfigMap**: Stores IS gateway and hibernate properties
- **Secrets**: Stores sensitive configuration (Database, Log4j2, Customized properties, Encryption key)
- **ServiceAccount**: Manages pod identity and RBAC integration
- **Role**: Namespace-scoped RBAC permissions
- **RoleBinding**: Binds Role to ServiceAccount

---

## Prerequisites

### Required Database Schema
**CRITICAL**: The bcce-is database schema MUST exist before deployment. The pre-install schema-check job will **FAIL the installation** if the schema does not exist.

**Required Table**: `BC_IS_VERSION_INFO`

**Schema Check Process**:
1. Pre-install hook Job runs using `bcce-helper-utility:1.8.0` image
2. Checks for existence of `BC_IS_VERSION_INFO` table
3. If table does NOT exist → Job fails with exit code 1 → Helm installation ABORTS
4. If table exists → Job succeeds → Deployment proceeds

## Kubernetes Resources

### 1. Pre-Install Schema Check Job — **not emitted by this chart**

> `charts/bcce-is/templates/` contains no Job manifest and no Job is rendered in any mode.
> The schema check runs as the `check-db-schema` **init container** on the Deployment
> instead. The names and hook annotations below describe the hook design, not an object
> the chart creates.

**Resource Type**: `batch/v1/Job`  
**Name**: `{instance}-bcce-is-schema-check`  
**Namespace**: Configurable via `global.namespace`

**Hook Annotations**:
```yaml
annotations:
  "helm.sh/hook": pre-install,pre-upgrade
  "helm.sh/hook-weight": "0"
  "helm.sh/hook-delete-policy": before-hook-creation,hook-succeeded
```

**Purpose**: **MANDATORY DATABASE GATING** - Validates that the database schema exists before allowing deployment.

**Container Image**: `<REGISTRY_URL>/bcce-schema-checker:<SCHEMA_CHECKER_TAG>`

**Environment Variables**:
- `DATABASE_URL`: From secret
- `DATABASE_USERNAME`: From secret
- `DATABASE_PASSWORD`: From secret
- `CHECK_TABLE`: `BC_IS_VERSION_INFO`
- `FAIL_IF_NOT_EXISTS`: `true` (forces failure if schema missing)

**Failure Behavior**:
- If schema does NOT exist → Job exits with code 1 → **Helm install/upgrade FAILS**
- Installation is completely blocked until schema exists
- User must create schema first, then retry Helm installation

**Configuration**:
```yaml
schemaCheck:
  enabled: true
  checkTable: "BC_IS_VERSION_INFO"
  image:
    repository: "<REGISTRY_URL>/bcce-schema-checker"
    tag: "<SCHEMA_CHECKER_TAG>"
```

---

### 2. Deployment (`bcce-is`)

**Resource Type**: `apps/v1/Deployment`  
**Name**: `{instance}-bcce-is`  
**Namespace**: Configurable via `global.namespace` (default: `helm-test`)

**Labels**:
```yaml
app.kubernetes.io/name: bcce-is
app.kubernetes.io/instance: {instance}
app.kubernetes.io/version: "1.6.1"
app.kubernetes.io/managed-by: Helm
helm.sh/chart: bcce-is-1.6.1
app.kubernetes.io/part-of: bcce
app.kubernetes.io/component: integration
```

**Replicas**: 1 (default, configurable via `replicaCount`)

**Container Ports**:
- **http**: 8080 (containerPort)

**Security Context**:
```yaml
podSecurityContext:
  runAsUser: 1100
  runAsGroup: 2000
  runAsNonRoot: true
  fsGroup: 2000
  fsGroupChangePolicy: OnRootMismatch
  seccompProfile:
    type: RuntimeDefault

# Container-level: hardening only, no identity. Applied identically to the
# bcce-is container and to all five init containers (storage-preflight-data,
# storage-preflight-edi, storage-preflight-license-cache, check-db-connectivity,
# check-db-schema) — these three fields are container-only and are NOT
# inherited from the pod, so each container must carry them itself.
securityContext:
  allowPrivilegeEscalation: false
  readOnlyRootFilesystem: false  # Allows /tmp/healthy file writes
  capabilities:
    drop:
    - ALL
```

*BCCE-6027 (P1-T19): `runAsNonRoot: true` added at pod level, and the container block's
identity fields (`runAsNonRoot`/`runAsUser`) removed as redundant — the pod already
supplies them and they inherit. Note the `capabilities.drop` shown here was
**aspirational** in earlier revisions: until P1-T19 the real `securityContext` in
`values.yaml` held `allowPrivilegeEscalation: false` alone.*

---

### 3. Service (`bcce-is`) — **not emitted by this chart**

> `charts/bcce-is/templates/` contains no `service.yaml` and no `{instance}-bcce-is`
> Service is rendered in any mode. `bcce-is` is an outbound client of `bcce-cms`; nothing
> in the chart set connects *to* it. The shape below is what a Service would need if you
> add one.

**Resource Type**: `v1/Service`  
**Name**: `{instance}-bcce-is`  
**Type**: `ClusterIP` (default)

**Ports**:
- **Port**: 8080 (service port)
- **TargetPort**: http (8080)
- **NodePort**: 32012 (only when service.type is NodePort)
- **Protocol**: TCP

**Selector**:
```yaml
app.kubernetes.io/name: bcce-is
app.kubernetes.io/instance: {instance}
```

**Purpose**: Exposes IS Interior Server for internal cluster communication with other BCCE components.

---

### 4. ServiceAccount

**Resource Type**: `v1/ServiceAccount`  
**Name**: `{instance}-bcce-is`  
**Auto-mount Service Account Token**: `false` (fixed, not configurable)

**Labels**:
```yaml
app.kubernetes.io/name: bcce-is
app.kubernetes.io/instance: {instance}
app.kubernetes.io/part-of: bcce
```

---

### 5. Role (RBAC)

**Resource Type**: `rbac.authorization.k8s.io/v1/Role`  
**Name**: `{instance}-bcce-is`  
**Creation Condition**: `rbac.create: true`

**Rules**:

| Resource | API Groups | Verbs | Purpose |
|----------|------------|-------|---------|
| configmaps | "" | get, list, watch | Read gateway and hibernate configuration |
| secrets | "" | get, list, watch | Access database, log4j2, encryption key, customized properties |
| pods | "" | get, list | Self pod metadata discovery |
| services | "" | get, list | Service discovery (TAS, ForesightREST) |
| jobs | batch | get, list, watch | Monitor schema-check pre-install job status |

**Configuration**:
```yaml
rbac:
  create: true
  rules:
    configmaps: true
    secrets: true
    pods: true
    services: true
    jobs: true  # Required for schema-check job monitoring
```

---

### 6. RoleBinding (RBAC)

**Resource Type**: `rbac.authorization.k8s.io/v1/RoleBinding`  
**Name**: `{instance}-bcce-is`  
**Subjects**: ServiceAccount `{instance}-bcce-is`  
**RoleRef**: Role `{instance}-bcce-is`

---

## ConfigMap

**Resource Type**: `v1/ConfigMap`  
**Name**: `{instance}-bcce-is-configmap`  
**Namespace**: Same as deployment

**Data Keys**:

### Gateway Database Configuration
```yaml
"gatewayProperties.server.bc.repo.db.driver": "com.mysql.cj.jdbc.Driver"
"gatewayProperties.server.bc.repo.db.url": "jdbc:mysql://<DB_HOST>:3306/ishelm?..."
"gatewayProperties.server.prefix": "AX.BCCE"
"gatewayProperties.server.installationName": "BCCE-CONTAINER"
```

### Hibernate Configuration
```yaml
"hibernate.connection.driver_class": "com.mysql.cj.jdbc.Driver"
"hibernate.connection.url": "jdbc:mysql://<DB_HOST>:3306/ishelm?..."
```

### ForesightREST Retry Configuration
```yaml
"fsRestProperties.retry.interval.duration": "5000"
"fsRestProperties.retry.count": "3"
```

**Usage**: All ConfigMap keys are injected as environment variables via `configMapKeyRef`.

---

## Secrets

### 1. Database Secret

**Resource Type**: `v1/Secret`  
**Name**: `{instance}-bcce-is-database`  
**Type**: `Opaque`

**Data Keys**:
```yaml
database.properties: <base64 encoded>
url: <base64 encoded JDBC URL>
username: <base64 encoded username>
password: <base64 encoded password>
```

**Configuration File**: `config/database.properties`
```properties
is_database_username=root
is_database_password=dGliY28xMjM=  # base64 encoded
```

**Mount Path**: `/usr/bcce-is/database`  
**Volume Name**: `bcce-database`  
**File Created**: `/usr/bcce-is/database/database.properties`

---

### 2. Log4j2 Secret

**Resource Type**: `v1/Secret`  
**Name**: `{instance}-bcce-is-log4j2`  
**Type**: `Opaque`

**Data Keys**:
```yaml
log4j2.xml: <base64 encoded XML configuration>
```

**Configuration File**: `config/log4j2.xml`  
**Mount Path**: `/usr/bcce-is/log4j`  
**Volume Name**: `bcce-log4j`  
**File Created**: `/usr/bcce-is/log4j/log4j2.xml`
**Twin**: `{instance}-bcce-is-log4j2-fluentbit`, the same file plus the `/bcce-logs` appender (`config/log4j2-fluentbit.xml`), same key and mount (always rendered; mounted instead when the Fluent Bit switch is on, BCCE-6564 D23)

---

### 3. Customized Properties Secret

**Resource Type**: `v1/Secret`  
**Name**: `{instance}-bcce-is-customized`  
**Type**: `Opaque`

**Data Keys**:
```yaml
customized.properties: <base64 encoded>
```

**Configuration File**: `config/customized.properties`
```properties
# Custom BCCE properties for performance tuning
#bcce.default.core.pool.size=8
#bcce.default.max.pool.size=16
```

**Mount Path**: `/usr/bcce-is/customized`  
**Volume Name**: `bcce-customized`  
**File Created**: `/usr/bcce-is/customized/customized.properties`

---

### 4. Encryption Key Secret

**Resource Type**: `v1/Secret`  
**Name**: `{instance}-bcce-is-encryption-key`  
**Type**: `Opaque`

**Data Keys**:
```yaml
encryption_key.properties: <base64 encoded>
```

**Configuration File**: `config/encryption_key.properties`
```properties
BC_ENCRYPTION_KEY=H4sIAAAAAAAAAPv3nyGAIYkhlS...  # gzipped+base64
```

**Mount Path**: `/usr/bcce-is/key`  
**Volume Name**: `encryption-key`  
**File Created**: `/usr/bcce-is/key/encryption_key.properties`

**⚠️ CRITICAL WARNING**: 
- **NEVER modify this encryption key after initial deployment**
- Passwords are encrypted and stored in database using this key
- Changing the key makes existing encrypted passwords unrecoverable
- If new key needed, complete BCCE redeployment required

---

## Volume Mounts

### Summary Table

| Volume Name | Backing | Mount Path | Read Only | Purpose |
|-------------|---------|------------|-----------|---------|
| `bcce-log4j` | Secret `{instance}-bcce-is-log4j2` (`…-log4j2-fluentbit` when the Fluent Bit switch is on) | `/usr/bcce-is/log4j` | ✅ | Log4j2 configuration |
| `bcce-customized` | Secret `{instance}-bcce-is-customized` | `/usr/bcce-is/customized` | ✅ | Custom BCCE properties |
| `encryption-key` | Secret `{instance}-bcce-is-encryption-key` | `/usr/bcce-is/key` | ✅ | Encryption key for passwords |
| `bcce-license` | Secret `{instance}-bcce-license` (umbrella) | `global.license.mountPath`, default `/usr/bcce-is/license` | ✅ | Licence file. Only when `bcceCommon.licenseFileEnabled` |
| `data-primary` | hostPath `global.storage.data.hostPath.path` \| PVC `{instanceBase}-data-pvc` (RWX, shared with `bcce-ps`) | `/mnt/bcce/data` | ❌ | Runtime/config data store **and** the cross-pod document handoff |
| `data-secondary` | hostPath `global.storage.edi.hostPath.path` \| PVC `{instanceBase}-edi-pvc` (RWX, shared with `fsrest`) \| `emptyDir` (emptyDir mode, or `global.storage.edi.enabled: false`) | `/mnt/bcce/fsrest-data` | ❌ | EDI file handoff; exported as `fsrest.nfs.home` |

> **Both `Backing` cells name GLOBAL keys, and that is now the only spelling.** They read
> `storage.hostPath.*` until BCCE-6027 P3-T1 deleted the per-service tier; setting
> `bcce-is.storage.*` is refused at render time. The `data-primary` claim name was also
> stale: P2-T1 collapsed `{release}-bcce-is-data` and `{release}-bcce-ps-data` into the one
> `{instanceBase}-data-pvc` that both pods mount, because that store is a cross-pod handoff
> rather than two private ones.
| `license-cache` | `emptyDir` | `/mnt/bcce/license-cache` | ❌ | Licence local storage + `licensecerts` JKS truststore; exported as `license.local.cache.dir` |
| `bcce-logs`, `bcce-fluentbit-config` | `emptyDir`, ConfigMap | `/bcce-logs` | ❌ | Only when the fluent-bit sidecar is enabled (BCCE-5687) |

> **`license-cache` is deliberately its own volume (BCCE-6027 / P1-T11, defect S-24).**
> `license.local.cache.dir` used to be `/mnt/bcce/data/license-cache`, i.e. a subdirectory
> of `data-primary` — the same container path, and in standalone the same node directory,
> that `bcce-ps` mounts. It holds a JKS truststore with the password `changeit` that
> validates the licence server's TLS certificate, and the poller ingests untrusted partner
> files, so that placement had no tenancy boundary. **No other workload mounts this volume,
> in either install mode.** It is an `emptyDir` because there was never anything persisted
> to preserve: nothing created the directory, so `licenseCachePath` resolved to null and the
> cache was inert.

> **This table was stale before BCCE-6027 / P1-T11 and is corrected here.** It listed a
> `bcce-database` volume (retired with the `database.properties` file by BCCE-6029) and a
> `mount-volume` at `/mount/path` (no such volume has ever rendered), and it omitted both
> storage volumes and the licence Secret mount. Read `templates/deployment.yaml` as the
> source of truth; the `volumes:` and `volumeMounts:` blocks are spelled out inline there.

---

## Environment Variables

### From ConfigMap (via configMapKeyRef)

| Variable Name | ConfigMap Key | Purpose |
|--------------|---------------|---------|
| `gatewayProperties.server.bc.repo.db.driver` | `gatewayProperties.server.bc.repo.db.driver` | Database driver |
| `gatewayProperties.server.bc.repo.db.url` | `gatewayProperties.server.bc.repo.db.url` | Database URL |
| `gatewayProperties.server.prefix` | `gatewayProperties.server.prefix` | Installation prefix |
| `gatewayProperties.server.installationName` | `gatewayProperties.server.installationName` | Installation name |
| `hibernate.connection.driver_class` | `hibernate.connection.driver_class` | Hibernate driver |
| `hibernate.connection.url` | `hibernate.connection.url` | Hibernate connection URL |
| `fsRestProperties.retry.interval.duration` | `fsRestProperties.retry.interval.duration` | ForesightREST retry interval |
| `fsRestProperties.retry.count` | `fsRestProperties.retry.count` | ForesightREST retry count |

### Direct Values (hardcoded in values.yaml)

| Variable Name | Default Value | Purpose |
|--------------|---------------|---------|
| `database.properties` | `/usr/bcce-is/database/database.properties` | Database properties file path |
| `bcce.edi.config.dir` | `/usr/bcce-is/config` | BCCE EDI configuration directory |
| `log4j2.configurationFile` | `/usr/bcce-is/log4j/log4j2.xml` | Log4j2 configuration file path |
| `customized.property.file` | `/usr/bcce-is/customized/customized.properties` | Customized properties file path |
| `bc.encryption.key.file` | `/usr/bcce-is/key/encryption_key.properties` | Encryption key file path |
| `bcce.healthy.check.interval` | `60` | Health check interval (seconds) |
| `bc.tas.auditLog.enable` | `true` (ES/OS), `false` (rdbms) | Post audit to CMS (`true`) or write it to the DB (`false`); `features.tasAuditLogEnable`, blank = derived (BCCE-6370) |
| `bc.tas.NRLog.enable` | `false` | Same for NR logging; `features.tasNRLogEnable`, blank = derived |
| `bc.useCachedJmsProducer` | `true` | Use cached JMS producer |
| `rfc9112.compliant` | `true` | RFC9112 compliance |
| `bcce.tempfile.cleanup.enable` | `true` | Enable temp file cleanup |
| `bcce.tempfile.cleanup.interval.days` | `2` | Temp file cleanup interval |
| `java.io.tmpdir` | `/tmp/` | Java temp directory |
| `tasProperties.server.baseURL` | `http://{instance}-bcce-cms.{namespace}.svc.cluster.local:6070/cms/v1` | TAS base URL (served by bcce-cms). `{instance}` = `global.instanceName`, falling back to the release name |
| `fsRestProperties.server.baseUrl` | `http://{instance}-fsrest.{namespace}.svc.cluster.local:8080/ForesightREST` | ForesightREST base URL. Served by the **fsrest** subchart on 8080 — fsrest was NOT folded into CMS by the 1.8.0 consolidation, and `bcce-cms:6070/ForesightREST` returns 403 (unmapped). Corrected by TCMCE-438; see BCCE-6027. `{instance}` = `global.instanceName`, falling back to the release name |
| `fsrest.nfs.home` | `/mount/path` | ForesightREST NFS home |
| `JAVA_OPTS` | `-Xmx1024m -Xms512m` | JVM options |

### Field Reference

| Variable Name | Field Path | Purpose |
|--------------|-----------|---------|
| `pod.ip` | `status.podIP` | Pod IP address |

---

## Health Probes

### Readiness Probe (File-Based)

**Type**: `exec`  
**Command**:
```bash
cat /tmp/healthy
```

**Configuration**:
```yaml
initialDelaySeconds: 180
periodSeconds: 10
timeoutSeconds: 5
failureThreshold: 3
```

**Purpose**: Checks if `/tmp/healthy` file exists. The IS application creates this file when ready to accept traffic.

---

### Liveness Probe (File Age Check)

**Type**: `exec`  
**Command**:
```bash
/bin/sh -c "if [ ! -f /tmp/healthy ] || [ $(find /tmp/healthy -mmin +2) ]; then \
  echo 'The /tmp/healthy file is old. Stopping the Java process...'; \
  kill -15 1; \
  exit 1; \
else \
  exit 0; \
fi"
```

**Configuration**:
```yaml
initialDelaySeconds: 180
periodSeconds: 60
timeoutSeconds: 5
failureThreshold: 3
```

**Purpose**: 
- Checks if `/tmp/healthy` file exists
- Checks if file is older than 2 minutes
- If file doesn't exist or is stale → kills Java process → triggers pod restart

**Lifecycle Hook**:
```yaml
lifecycle:
  preStop:
    exec:
      command:
        - "/bin/sh"
        - "-c"
        - "rm -f /tmp/healthy"
```
Removes `/tmp/healthy` before pod termination to prevent false-positive health checks.

---

## Resource Requirements

**Default Values**:
```yaml
resources:
  requests:
    cpu: 500m
    memory: 1Gi
  limits:
    cpu: 1000m
    memory: 2Gi
```

**Purpose**:
- **Requests**: Guaranteed resources allocated by scheduler
- **Limits**: Maximum resources pod can consume

**Recommendations**:
- For production: Increase based on transaction volume and integration complexity
- Monitor actual usage and adjust accordingly

---

## Validation and Troubleshooting

### 1. Verify Schema Check Job Succeeded

```bash
kubectl get job -l app.kubernetes.io/instance={instance} -n helm-test
kubectl logs job/{instance}-bcce-is-schema-check -n helm-test
```

**Expected Output**: Job should show "Completed" status. If failed, schema doesn't exist.

---

### 2. Check All Resources Created

```bash
kubectl get all,secrets,configmaps,sa,role,rolebinding \
  -l app.kubernetes.io/instance={instance} -n helm-test
```

**Expected Resources**:
- 1 Deployment
- 1 Service
- 1 ServiceAccount
- 1 Role
- 1 RoleBinding
- 1 ConfigMap
- 4 Secrets (database, log4j2, customized, encryption-key)
- + the `{instance}-bcce-is-log4j2-fluentbit` twin Secret (always rendered; mounted instead when the Fluent Bit switch is on, BCCE-6564 D23)

---

### 3. Verify Health Check File

```bash
kubectl exec deployment/{instance}-bcce-is -n helm-test -- cat /tmp/healthy
```

**Expected**: File exists and contains success status.

---

### 4. Check Volume Mounts

```bash
kubectl exec deployment/{instance}-bcce-is -n helm-test -- ls -la /usr/bcce-is/
```

**Expected Directories**:
- `/usr/bcce-is/database/`
- `/usr/bcce-is/log4j/`
- `/usr/bcce-is/customized/`
- `/usr/bcce-is/key/`

---

### 5. Verify Environment Variables

```bash
kubectl exec deployment/{instance}-bcce-is -n helm-test -- env | grep -E "(gateway|hibernate|fsRest)"
```

**Expected**: All ConfigMap keys injected as environment variables.

---

### 6. Check Database Connectivity

```bash
kubectl logs deployment/{instance}-bcce-is -n helm-test | grep -i "database\|connection"
```

**Expected**: Successful database connection logs, no connection errors.

---

### 7. Common Issues

#### Issue: Schema Check Job Fails
**Cause**: `BC_IS_VERSION_INFO` table doesn't exist in database  
**Solution**: Create database schema first (run bcce-is application standalone once or use schema scripts)

#### Issue: Pod CrashLoopBackOff
**Cause**: 
1. Database not accessible
2. Encryption key mismatch
3. Missing secrets

**Solution**:
```bash
kubectl describe pod <pod-name> -n helm-test
kubectl logs <pod-name> -n helm-test --previous
```

#### Issue: Health Check Fails
**Cause**: `/tmp/healthy` file not created or stale  
**Solution**: Check application logs for startup errors

---

## Integration with Other BCCE Components

### Dependencies

| Component | Service Name | Port | Purpose |
|-----------|--------------|------|---------|
| BCCE CMS (TAS) | `bcce-cms` | 6070 | TAS audit logging endpoint |
| ForesightREST | `fsrest` | 8080 | REST API integration |
| BCCE CMS | `bcce-cms` | 8080 | Content management |
| BCCE CMS (Auth) | `bcce-cms` | 6070 | Authentication (AUS merged into CMS) |

**Service Discovery**: bcce-is uses ClusterIP service names for inter-component communication.

---

## Summary

This chart creates a production-ready bcce-is deployment with:
- ✅ **Mandatory pre-install schema validation** (prevents deployment without database)
- ✅ **Comprehensive RBAC** (least-privilege access)
- ✅ **Secure secrets management** (database, encryption key, log4j2, customized properties)
- ✅ **File-based health checks** (/tmp/healthy with age validation)
- ✅ **Integration with BCCE ecosystem** (TAS, ForesightREST, CMS, AUS)
- ✅ **Configurable resources** (CPU, memory)
- ✅ **Production security context** (non-root, dropped capabilities)

**For more information**: https://docs.tibco.com/products/tibco-businessconnect-container-edition
