# BCCE AdminServer Kubernetes Resources Documentation

This document lists all Kubernetes resources, properties, ConfigMaps, volume mounts, secrets, and other K8s objects created for the bcce-as service. This information is provided for customers who want to create their own charts and need to know the required configurations.

Object names and the `app.kubernetes.io/instance` label below are written as `{instance}`,
which is `global.instanceName` falling back to the Helm release name. The two differ in CP
mode, where the orchestrator sets a release name that is not the instance name.

## Table of Contents
1. [Overview](#overview)
2. [Values Schema Validation](#values-schema-validation)
3. [Kubernetes Resources](#kubernetes-resources)
4. [ConfigMap](#configmap)
5. [Secrets](#secrets)
6. [Volume Mounts](#volume-mounts)
7. [Environment Variables](#environment-variables)
8. [Service Configuration](#service-configuration)
9. [Deployment Configuration](#deployment-configuration)
10. [Health Probes](#health-probes)
11. [Security Context](#security-context)
12. [Resource Requirements](#resource-requirements)

---

## Overview

The BCCE AS (AdminServer) deployment consists of the following Kubernetes resources:
- **Deployment**: Manages the AS application pods (with optional init containers)
- **Service**: Exposes the AS service (NodePort on port 30000)
- **ConfigMap**: Stores AS configuration properties
- **Secrets**: Stores sensitive configuration files (Log4j2, SSL certificates)
- **ServiceAccount**: Manages pod identity and RBAC permissions
- **Role & RoleBinding**: Define namespace-scoped RBAC permissions
- **Init Containers**: Optional dependency checking for bcce-cms

---

## Values Schema Validation

### Overview

The chart includes a **values.schema.json** file that provides automatic validation of configuration values during Helm operations (`install`, `upgrade`, `lint`). This schema ensures configuration correctness before deployment and provides clear, actionable error messages.

### Purpose

The schema validates:
- **Required fields** are provided
- **Data types** are correct (strings, integers, booleans)
- **Value ranges** are within acceptable limits
- **Format patterns** match expected structures
- **Dependencies** between related fields are satisfied

### Validated Fields

#### Critical Required Fields
| Field | Type | Validation | Description |
|-------|------|------------|-------------|
| `image.repository` | string | Non-empty | Container image repository URL |
| `image.tag` | string | Non-empty | Container image version tag |
| `as.host` | string | Kubernetes name pattern | AS service hostname |
| `as.port` | integer | 1-65535 | AS service port |
| `as.cmsUrl` | string | HTTP/HTTPS URL pattern | CMS service full URL |
| `as.tasUrl` | string | HTTP/HTTPS URL pattern | TAS service full URL |
| `service.type` | string | enum: ClusterIP, NodePort, LoadBalancer | Kubernetes service type |
| `service.port` | integer | 1-65535 | Service port |
| `service.targetPort` | integer | 1-65535 | Container target port |
| `resources.limits.cpu` | string | Kubernetes CPU format | CPU limit (e.g., "500m", "2") |
| `resources.limits.memory` | string | Kubernetes memory format | Memory limit (e.g., "2Gi", "512Mi") |
| `resources.requests.cpu` | string | Kubernetes CPU format | CPU request |
| `resources.requests.memory` | string | Kubernetes memory format | Memory request |
| `secrets.log4j2.name` | string | Kubernetes name pattern | Log4j2 secret name |

#### Optional Fields with Validation
- `service.nodePort`: 30000-32767 (NodePort range)
- `podSecurityContext.runAsUser`: Non-negative integer
- `ssl.certificate.secretName`: Kubernetes name pattern (when SSL enabled)
- `ssl.privateKey.secretName`: Kubernetes name pattern (when SSL enabled)
- `initContainer.dependencies.*.port`: 1-65535
- `autoscaling.targetCPUUtilizationPercentage`: 1-100

### Usage Examples

**Successful validation:**
```bash
helm install bcce-as ./bcce-as
# ==> Linting .
# 1 chart(s) linted, 0 chart(s) failed
```

**Validation errors:**

```bash
# Missing required field
helm install bcce-as ./bcce-as --set image.repository=""
# [ERROR] - at '/image/repository': minLength: got 0, want 1

# Invalid port number
helm install bcce-as ./bcce-as --set as.port=99999
# [ERROR] - at '/as/port': maximum: got 99,999, want 65,535

# Invalid URL format
helm install bcce-as ./bcce-as --set as.cmsUrl="invalid-url"
# [ERROR] - at '/as/cmsUrl': 'invalid-url' does not match pattern '^https?://...'

# Invalid CPU format
helm install bcce-as ./bcce-as --set resources.limits.cpu="invalid"
# [ERROR] - at '/resources/limits/cpu': 'invalid' does not match pattern '^([0-9]+m|[0-9]+(\\.[0-9]+)?)$'
```

### Field Descriptions

Each field in the schema includes:
- **Type**: Expected data type (string, integer, boolean, object, array)
- **Description**: Detailed explanation of the field's purpose and usage
- **Pattern**: Regex pattern for string validation (where applicable)
- **Range**: Minimum/maximum values for integers
- **Examples**: Sample valid values in the description
- **Dependencies**: Related fields that must be set together

### Benefits

1. **Early error detection**: Catch configuration issues before deployment
2. **Clear error messages**: Understand exactly what needs to be fixed
3. **Documentation**: Built-in field descriptions serve as inline documentation
4. **Type safety**: Prevent type-related runtime errors
5. **Consistency**: Ensure configurations follow Kubernetes conventions
6. **Validation on every operation**: Automatic checking during install, upgrade, and lint

### Schema File Location

The schema is located at: `values.schema.json` in the chart root directory. It follows the [JSON Schema Draft-07](http://json-schema.org/draft-07/schema#) specification.

---

## Kubernetes Resources

### 1. Deployment (`bcce-as`)

**Resource Type**: `apps/v1/Deployment`  
**Name**: `{instance}-bcce-as`  
**Namespace**: Configurable (default: `helm-test`)

**Labels**:
```yaml
app.kubernetes.io/name: bcce-as
app.kubernetes.io/instance: {instance}
app.kubernetes.io/component: frontend
app.kubernetes.io/part-of: bcce
app.kubernetes.io/managed-by: Helm
helm.sh/chart: bcce-as-<version>
```

**Selector**:
```yaml
matchLabels:
  app.kubernetes.io/name: bcce-as
  app.kubernetes.io/instance: {instance}
```

> **BCCE-5670**: this selector was a bare `run: bcce-as` before 1.8.0. It is now
> instance-scoped, so two BCCE instances in one namespace cannot cross-select each
> other's pods. `spec.selector.matchLabels` is immutable — upgrading an existing
> install requires delete and recreate; see the release notes.

**Replicas**: 1 (default, configurable)

---

### 2. Service (`bcce-as`)

**Resource Type**: `v1/Service`  
**Name**: `{instance}-bcce-as`  
**Namespace**: Configurable (default: `helm-test`)

**Type**: `NodePort` (configurable to ClusterIP or LoadBalancer)

**Ports**:
- **Port**: 8280 (internal service port)
- **TargetPort**: 8280 (container port)
- **NodePort**: 30000 (for external access)
- **Protocol**: TCP

**Selector**:
```yaml
app.kubernetes.io/name: bcce-as
app.kubernetes.io/instance: {instance}
```

**Traffic Policy**: `externalTrafficPolicy: Cluster`  
**Session Affinity**: `None`

---

### 3. ServiceAccount

**Resource Type**: `v1/ServiceAccount`  
**Name**: `{instance}-bcce-as` (e.g., `test-bcce-as`)  
**Namespace**: Configurable (default: `helm-test`)

**Auto-mount Service Account Token**: `false` (fixed, not configurable)

**Purpose**: Provides pod identity for RBAC authorization. The ServiceAccount name is derived the same way as every other object in this chart — from `global.instanceName`, falling back to the Helm release name.

**Labels**:
```yaml
helm.sh/chart: bcce-as-1.6.1
app.kubernetes.io/name: bcce-as
app.kubernetes.io/instance: {instance}
app.kubernetes.io/version: "1.6.1"
app.kubernetes.io/managed-by: Helm
app.kubernetes.io/part-of: bcce
```

---

### 4. Role (RBAC)

**Resource Type**: `rbac.authorization.k8s.io/v1/Role`  
**Name**: `{instance}-bcce-as` (e.g., `test-bcce-as`)  
**Namespace**: Configurable (default: `helm-test`)

**Enabled By**: `rbac.create: true` (default)

**Purpose**: Defines namespace-scoped permissions for bcce-as pods with least-privilege access.

**Rules**:

| API Groups | Resources | Verbs | Purpose |
|------------|-----------|-------|---------|
| `""` (core) | `configmaps` | `get`, `list`, `watch` | Read application configuration from ConfigMaps |
| `""` (core) | `secrets` | `get`, `list`, `watch` | Access SSL certificates, log4j2 config, and other secrets |
| `""` (core) | `pods` | `get`, `list` | Discover own pod metadata and status |
| `""` (core) | `services` | `get`, `list` | Service discovery for dependencies (bcce-cms) |

**Security Note**: All permissions are **read-only**. No create, update, delete, or patch permissions are granted.

**Configuration**:
```yaml
# Disable RBAC if not needed
rbac:
  create: false

# Customize permissions
rbac:
  create: true
  rules:
    configmaps: true
    secrets: true
    pods: false      # Disable pod discovery
    services: false  # Disable service discovery
```

---

### 5. RoleBinding (RBAC)

**Resource Type**: `rbac.authorization.k8s.io/v1/RoleBinding`  
**Name**: `{instance}-bcce-as` (e.g., `test-bcce-as`)  
**Namespace**: Configurable (default: `helm-test`)

**Enabled By**: `rbac.create: true` (default)

**Purpose**: Binds the Role to the ServiceAccount, granting permissions to bcce-as pods.

**Role Reference**:
```yaml
kind: Role
name: {instance}-bcce-as
apiGroup: rbac.authorization.k8s.io
```

**Subjects**:
```yaml
- kind: ServiceAccount
  name: {instance}-bcce-as
  namespace: <namespace>
```

**Relationship**: Links the ServiceAccount (pod identity) → Role (permissions) in the same namespace.

---

## ConfigMap

### `bcce-as-configmap`

**Resource Type**: `v1/ConfigMap`  
**Name**: `bcce-as-configmap`  
**Namespace**: Configurable

**Data**:
| Key | Description | Default Value | Type |
|-----|-------------|---------------|------|
| `AS_HOST` | AS service hostname | `bcce-as` | String |
| `AS_PORT` | AS service port | `8280` | String |
| `AS_CMS_URL` | CMS service URL for content management | `http://{instance}-bcce-cms.<namespace>.svc.cluster.local:6070/cms/v1` | String |

`AS_CMS_URL` is derived from **bcce-cms's own name**, not pasted: override it with
`bcce-as.as.cmsUrl` only when CMS is genuinely reached at some other URL.

**Usage**: Referenced as environment variables in the deployment using `configMapKeyRef`.

> **No `TAS_URL` key.** AuditSafe-WS was consolidated away in 1.8.0 and TAS is served by
> **bcce-cms** on the same `:6070` endpoint, so the ConfigMap emits three keys, not four.
> `bcce-as.as.tasUrl` survives in `values.schema.json` only — setting it validates and has
> no effect.

---

## Secrets

### 1. Log4j2 Configuration Secret

**Resource Type**: `v1/Secret`  
**Default Name**: `bcce-as-common-log4j2-json`  
**Custom Name**: Configurable via `secrets.log4j2.name`  
**Type**: `Opaque`

**Data**:
| Key | Description | Source File |
|-----|-------------|-------------|
| `log4j2.json` | Log4j2 logging configuration in JSON format | `config/log4j2.json` |

**Content Example**:
```json
{
  "configuration": {
    "status": "warn",
    "appenders": {
      "Console": {
        "name": "Console",
        "target": "SYSTEM_OUT",
        "PatternLayout": {
          "pattern": "%d{ISO8601} [%t] %-5level %logger{36} - %msg%n"
        }
      }
    },
    "loggers": {
      "root": {
        "level": "info",
        "appender-ref": {
          "ref": "Console"
        }
      }
    }
  }
}
```

---

### 2. SSL Certificate Secret (Optional)

**Resource Type**: `v1/Secret`  
**Default Name**: `bcce-as-certificate`  
**Custom Name**: Configurable via `ssl.certificate.secretName`  
**Type**: `Opaque`  
**Creation Condition**: Only created when `ssl.enabled=true` and `ssl.certificate.existingSecret` is not set

**Data**:
| Key | Description | Source File |
|-----|-------------|-------------|
| `certificate.pem` | SSL/TLS certificate file | `config/certificate.pem` |

**Content Format**:
```pem
-----BEGIN CERTIFICATE-----
MIIDxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx
...certificate content...
-----END CERTIFICATE-----
```

**Configuration**:
```yaml
ssl:
  certificate:
    existingSecret: ""           # Use existing secret
    secretName: "bcce-as-certificate"
    key: "certificate.pem"
    mountPath: "/usr/bcce-as/certificate"
```

---

### 3. SSL Private Key Secret (Optional)

**Resource Type**: `v1/Secret`  
**Default Name**: `bcce-as-private-key`  
**Custom Name**: Configurable via `ssl.privateKey.secretName`  
**Type**: `Opaque`  
**Creation Condition**: Only created when `ssl.enabled=true` and `ssl.privateKey.existingSecret` is not set

**Data**:
| Key | Description | Source File |
|-----|-------------|-------------|
| `private_key.pem` | SSL/TLS private key file | `config/private_key.pem` |
| `passphrase` (configurable via `ssl.privateKey.passphraseKey`) | Passphrase for an encrypted key, when set | `ssl.privateKey.passphrase` |

**Content Format**:
```pem
-----BEGIN PRIVATE KEY-----
MIIEvgIBADANBgkqhkiG9w0BAQEFAASCBKgwggSkAgEAAoIBAQxxxxxxxxxxxxxxxxx
...private key content...
-----END PRIVATE KEY-----
```

**Configuration**:
```yaml
ssl:
  privateKey:
    existingSecret: ""           # Use existing secret
    secretName: "bcce-as-private-key"
    key: "private_key.pem"
    mountPath: "/usr/bcce-as/private-key"
```

**Security Notes**:
- SSL secrets are only created when SSL is enabled
- Private key must be kept secure and access-controlled
- Certificate and private key must match for SSL to work
- Replace default files with production certificates
- Consider using cert-manager for automatic certificate management

---

## Volume Mounts

The following volumes are mounted in the bcce-as container:

### 1. Log4j2 Configuration Volume

**Volume Name**: `bcce-log4j`  
**Mount Path**: `/usr/bcce-as/log4j/`  
**Secret Source**: `bcce-as-common-log4j2-json` (or custom)  
**Read-Only**: No (default)

**Files**:
- `/usr/bcce-as/log4j/log4j2.json`

---

### 2. SSL Certificate Volume (Optional)

**Volume Name**: `bcce-certificate`  
**Mount Path**: `/usr/bcce-as/certificate/`  
**Secret Source**: `bcce-as-certificate` (or custom via `ssl.certificate.secretName`)  
**Read-Only**: No (default)  
**Creation Condition**: Only mounted when `ssl.enabled=true`

**Files**:
- `/usr/bcce-as/certificate/certificate.pem`

**Configuration**:
```yaml
ssl:
  enabled: true
  certificate:
    mountPath: "/usr/bcce-as/certificate"
    key: "certificate.pem"
```

---

### 3. SSL Private Key Volume (Optional)

**Volume Name**: `bcce-private-key`  
**Mount Path**: `/usr/bcce-as/private-key/`  
**Secret Source**: `bcce-as-private-key` (or custom via `ssl.privateKey.secretName`)  
**Read-Only**: No (default)  
**Creation Condition**: Only mounted when `ssl.enabled=true`

**Files**:
- `/usr/bcce-as/private-key/private_key.pem`

**Configuration**:
```yaml
ssl:
  enabled: true
  privateKey:
    mountPath: "/usr/bcce-as/private-key"
    key: "private_key.pem"
```

---

## Environment Variables

The following environment variables are configured in the bcce-as deployment:

### From ConfigMap (using configMapKeyRef)

| Variable Name | ConfigMap Key | Default Value | Description |
|---------------|---------------|---------------|-------------|
| `AS_HOST` | `AS_HOST` | `bcce-as` | Hostname of the AS service |
| `AS_PORT` | `AS_PORT` | `8280` | Port number of the AS service |
| `AS_CMS_URL` | `AS_CMS_URL` | `http://{instance}-bcce-cms.<namespace>.svc.cluster.local:6070/cms/v1` | URL of the CMS service |

`TAS_URL` is **not** emitted — see the ConfigMap section above.

### Direct Environment Variables

| Variable Name | Default Value | Description |
|---------------|---------------|-------------|
| `log4j2_configurationFile` | `/usr/bcce-as/log4j/log4j2.json` | Path to Log4j2 configuration file |
| `JAVA_OPTS` | `-Xms512m -Xmx1536m -XX:+UseG1GC` | JVM options for Java runtime |

### SSL Environment Variables (Optional)

**Creation Condition**: Only set when `ssl.enabled=true`

| Variable Name | Default Value | Description |
|---------------|---------------|-------------|
| `ssl_enabled` | `true` | Indicates SSL/HTTPS is enabled |
| `ssl_private_key` | `/usr/bcce-as/private-key/private_key.pem` | Path to SSL private key file |
| `ssl_certificate` | `/usr/bcce-as/certificate/certificate.pem` | Path to SSL certificate file |
| `ssl_private_key_passphrase` | *(from Secret, or absent)* | Passphrase for an encrypted private key, sourced via `secretKeyRef` (`optional: true`) |

**SSL Configuration Example**:
```yaml
ssl:
  enabled: true
  certificate:
    mountPath: "/usr/bcce-as/certificate"
    key: "certificate.pem"
  privateKey:
    mountPath: "/usr/bcce-as/private-key"
    key: "private_key.pem"
```

**Resulting Environment Variables**:
```bash
ssl_enabled=true
ssl_private_key=/usr/bcce-as/private-key/private_key.pem
ssl_certificate=/usr/bcce-as/certificate/certificate.pem
ssl_private_key_passphrase=<value from Secret, or absent>
```

### Custom Environment Variables

Additional environment variables can be added via the `env` array in values.yaml:

```yaml
env:
  - name: CUSTOM_VAR
    value: "custom-value"
  - name: SECRET_VAR
    valueFrom:
      secretKeyRef:
        name: my-secret
        key: secret-key
```

---

## Service Configuration

### Service Specification

```yaml
type: NodePort
externalTrafficPolicy: Cluster
ports:
  - port: 8280
    targetPort: 8280
    protocol: TCP
    nodePort: 30000
selector:
  app.kubernetes.io/name: bcce-as
  app.kubernetes.io/instance: {instance}
sessionAffinity: None
```

### Access Methods

**External Access (NodePort)**:
```bash
# Get node IP
NODE_IP=$(kubectl get nodes -o jsonpath='{.items[0].status.addresses[?(@.type=="ExternalIP")].address}')
# Access service
curl http://$NODE_IP:30000
```

**Internal Access (ClusterIP)** — substitute `{instance}` before running:
```bash
curl http://{instance}-bcce-as.<namespace>.svc.cluster.local:8280
```

**Port Forwarding** — substitute `{instance}` before running:
```bash
kubectl port-forward svc/{instance}-bcce-as 8280:8280 -n <namespace>
curl http://localhost:8280
```

---

## Deployment Configuration

### Init Containers (Optional)

The deployment includes optional init containers that check if dependent services are ready before starting the main bcce-as container.

#### Init Container 1: wait-for-cms

**Purpose**: Waits for bcce-cms service to be ready  
**Image**: `busybox:1.35` (configurable)  
**Command**: HTTP health check using `wget --spider`  
**Creation Condition**: Only created when `initContainer.dependencies.checkCms.enabled=true` (default: true)

**Configuration**:
```yaml
initContainer:
  dependencies:
    checkCms:
      enabled: true
      host: "bcce-cms"
      port: 6070
      healthPath: "/cms/v1/serverInfo/status"
      timeout: 300  # seconds (5 minutes)
```

**Execution Order**:
1. `wait-for-cms` runs first (if enabled)
2. Main `bcce-as` container starts only after all init containers succeed

**Network Requirements**:
- Kubernetes DNS for service discovery
- TCP connectivity to dependent services
- No Kubernetes API access required
- No additional RBAC permissions needed

**Disabling Init Containers**:
```yaml
# Disable all
initContainer:
  dependencies:
    checkCms:
      enabled: false
```

**Troubleshooting**:
```bash
# Check init container logs
kubectl logs <pod-name> -c wait-for-cms -n <namespace>

# Check if init containers completed
kubectl describe pod <pod-name> -n <namespace> | grep -A 10 "Init Containers"
```

---

### Container Configuration

**Image**: `<registry>/bcce-as:1.6.1.<build-num>`  
**Image Pull Policy**: `Always` (default from original template)  
**Container Port**: `8280/TCP`

### Pod Template Labels

```yaml
app.kubernetes.io/name: bcce-as
app.kubernetes.io/instance: {instance}
```

Under a CP-managed install (`global.installMode: cp`, with `global.cp.*` supplying
the values) the pod template additionally carries the twelve `platform.tibco.com/*`
observability labels. Those are pod
labels only and are deliberately **not** part of the selector.

### Annotations

Checksums are automatically added to trigger rolling updates when configs change:
```yaml
checksum/configmap: <sha256sum>
checksum/secret-log4j2: <sha256sum>
# SSL-specific checksums (when SSL enabled)
checksum/secret-certificate: <sha256sum>
checksum/secret-private-key: <sha256sum>
```

### SSL-Specific Deployment Configuration

**SSL Enablement**: Controlled by `ssl.enabled` in values.yaml

**When SSL is Enabled** (`ssl.enabled=true`):

1. **Additional Environment Variables**:
   ```yaml
   env:
     - name: ssl_enabled
       value: "true"
     - name: ssl_private_key
       value: "/usr/bcce-as/private-key/private_key.pem"
     - name: ssl_certificate
       value: "/usr/bcce-as/certificate/certificate.pem"
     - name: ssl_private_key_passphrase
       valueFrom:
         secretKeyRef:
           name: bcce-as-private-key  # or custom name
           key: passphrase
           optional: true
   ```

2. **Additional Volume Mounts**:
   ```yaml
   volumeMounts:
     - name: bcce-private-key
       mountPath: /usr/bcce-as/private-key
     - name: bcce-certificate
       mountPath: /usr/bcce-as/certificate
   ```

3. **Additional Volumes**:
   ```yaml
   volumes:
     - name: bcce-private-key
       secret:
         secretName: bcce-as-private-key  # or custom name
     - name: bcce-certificate
       secret:
         secretName: bcce-as-certificate  # or custom name
   ```

**When SSL is Disabled** (`ssl.enabled=false`):
- No SSL environment variables are set
- No SSL volume mounts are created
- No SSL volumes are defined
- SSL secrets are not created

**SSL Configuration Templates**:

The deployment template conditionally includes SSL resources using:
```yaml
{{- if .Values.ssl.enabled }}
# SSL-specific configuration
{{- end }}
```

---

## Health Probes

### Readiness Probe

**Type**: TCP Socket  
**Port**: `8280`  
**Initial Delay**: `60 seconds`  
**Period**: `10 seconds`  
**Timeout**: `5 seconds` (Helm default)  
**Failure Threshold**: `3` (Helm default)

```yaml
readinessProbe:
  tcpSocket:
    port: 8280
  initialDelaySeconds: 60
  periodSeconds: 10
```

### Liveness Probe

**Type**: TCP Socket  
**Port**: `8280`  
**Initial Delay**: `60 seconds`  
**Period**: `60 seconds`  
**Timeout**: `5 seconds` (Helm default)  
**Failure Threshold**: `3` (Helm default)

```yaml
livenessProbe:
  tcpSocket:
    port: 8280
  initialDelaySeconds: 60
  periodSeconds: 60
```

### Startup Probe (Helm Enhancement)

**Type**: TCP Socket  
**Port**: `8280`  
**Initial Delay**: `30 seconds`  
**Period**: `10 seconds`  
**Failure Threshold**: `30` (allows up to 5 minutes for startup)

```yaml
startupProbe:
  tcpSocket:
    port: 8280
  initialDelaySeconds: 30
  periodSeconds: 10
  failureThreshold: 30
```

---

## Security Context

### Pod Security Context

```yaml
podSecurityContext:
  runAsNonRoot: true
  runAsUser: 1000
  runAsGroup: 2000
  fsGroup: 2000
  seccompProfile:
    type: RuntimeDefault
```

**Explanation**:
- **runAsNonRoot**: Ensures the container doesn't run as root
- **runAsUser**: 1000 - UID of the non-root user
- **runAsGroup**: 2000 - GID of the non-root group
- **fsGroup**: 2000 - Group ID for mounted volumes, and the `node` account's primary gid in the image
- **seccompProfile**: Uses runtime default seccomp profile for enhanced security

### Container Security Context (Helm Enhancement)

```yaml
securityContext:
  allowPrivilegeEscalation: false
  capabilities:
    drop:
    - ALL
  readOnlyRootFilesystem: false
```

**Explanation**:
- **allowPrivilegeEscalation**: Prevents privilege escalation
- **capabilities.drop**: Drops all Linux capabilities
- **readOnlyRootFilesystem**: false (AS needs write access for logs/temp files)

---

## Resource Requirements

### Default Resource Limits (from original template)

```yaml
resources: {}
```

**Note**: Original template doesn't specify resources. It's recommended to add resource limits in production.

### Recommended Resource Limits (Helm defaults)

```yaml
resources:
  limits:
    cpu: 2
    memory: 2Gi
  requests:
    cpu: 1
    memory: 1Gi
```

---

## DNS and Networking

**DNS Policy**: `ClusterFirst`  
**Restart Policy**: `Always`  
**Scheduler Name**: `default-scheduler`

---

## Image Pull Secrets

**Template Variable**: `_IMAGE_PULL_SECRETS_`  
**Helm Configuration**:

```yaml
image:
  pullSecrets:
    - name: my-registry-secret
```

---

## Dependencies

The bcce-as service depends on the following services:

| Service | Hostname | Port | Purpose |
|---------|----------|------|---------|
| BCCE CMS | `{instance}-bcce-cms` | `6070` | Content Management Service — also serves TAS since the 1.8.0 consolidation |

**Note**: The original k8s template doesn't include init containers for dependency checks, but the Helm chart can be enhanced with init containers to wait for dependencies.

---

## Complete YAML Example (from k8s-scripts)

### Original Deployment Template

**Note**: this is the original k8s-scripts template, reproduced verbatim for
parity reference — it is **not** what the chart emits today. Its `run: bcce-as`
label and selector were replaced in 1.8.0 (BCCE-5670) by
`app.kubernetes.io/name` + `app.kubernetes.io/instance`. See
[Kubernetes Resources](#kubernetes-resources) above for the current shape.

```yaml
apiVersion: apps/v1
kind: Deployment
metadata:
  labels:
    run: bcce-as
  name: bcce-as
  namespace: <namespace>
spec:
  replicas: <replicas>
  selector:
    matchLabels:
      run: bcce-as
  template:
    metadata:
      labels:
        run: bcce-as
    spec:
      containers:
      - env:
        - name: AS_HOST
          valueFrom:
            configMapKeyRef:
              name: bcce-as-configmap
              key: AS_HOST
        - name: AS_PORT
          valueFrom:
            configMapKeyRef:
              name: bcce-as-configmap
              key: AS_PORT
        - name: AS_CMS_URL
          valueFrom:
            configMapKeyRef:
              name: bcce-as-configmap
              key: AS_CMS_URL
        - name: TAS_URL
          valueFrom:
            configMapKeyRef:
              name: bcce-as-configmap
              key: TAS_URL
        - name: log4j2_configurationFile
          value: /usr/bcce-as/log4j/log4j2.json
        image: <registry>/bcce-as:1.6.1.<build>
        imagePullPolicy: Always
        name: bcce-as
        ports:
        - containerPort: 8280
          protocol: TCP
        readinessProbe:
          tcpSocket:
            port: 8280
          initialDelaySeconds: 60
          periodSeconds: 10
        livenessProbe:
          tcpSocket:
            port: 8280
          initialDelaySeconds: 60
          periodSeconds: 60
        volumeMounts:
        - name: bcce-log4j
          mountPath: /usr/bcce-as/log4j
      imagePullSecrets:
        - name: <pull-secret>
      volumes:
      - name: bcce-log4j
        secret:
          secretName: bcce-as-common-log4j2-json
      securityContext:
        runAsUser: 1000
        runAsGroup: 2000
        fsGroup: 2000
```

---

## Customization Guide

### For Custom Helm Charts

If you're creating your own Helm chart for bcce-as, ensure you include:

1. **Required Resources**:
   - Deployment selecting on `app.kubernetes.io/name: bcce-as` **and**
     `app.kubernetes.io/instance: {instance}` (instance-scoped, so two
     instances in one namespace stay isolated)
   - Service with NodePort on 30000 (or custom)
   - ConfigMap with AS configuration
   - Secrets for log4j2

2. **Required Environment Variables**:
   - All variables from ConfigMap (AS_HOST, AS_PORT, AS_CMS_URL — there is no TAS_URL key)
   - `log4j2_configurationFile` pointing to mounted log4j2.json
   - Optional: JAVA_OPTS for JVM tuning

3. **Required Volume Mounts**:
   - `/usr/bcce-as/log4j/` from log4j2 secret

4. **Required Health Checks**:
   - Readiness probe on port 8280 (TCP)
   - Liveness probe on port 8280 (TCP)

5. **Required Security Context**:
   - Run as non-root (UID 1000, GID 2000, fsGroup 2000)
   - Drop all capabilities (Helm enhancement)
   - Disable privilege escalation (Helm enhancement)

---

## Migration from k8s-scripts to Helm

### Key Differences

| Aspect | k8s-scripts | Helm Chart |
|--------|-------------|------------|
| Configuration | Template variables | values.yaml |
| Secrets | Pre-created | Created from config/ files |
| Resource limits | Not specified | Configurable with defaults |
| Init containers | None | Optional dependency checks |
| Startup probe | None | Added for better startup handling |
| Security context | Pod level only | Pod + Container level |
| Checksums | None | Auto-generated for config changes |

### Migration Steps

1. Copy current secret contents to `config/` directory
2. Update `values.yaml` with your configuration
3. Test with `helm template` to verify output
4. Deploy with `helm install --dry-run` first
5. Perform actual deployment with `helm install`

---

## Support and Further Information

For detailed Helm chart configuration options, see:
- `values.yaml` - All configurable parameters
- `config/README.md` - Configuration file documentation
- `templates/NOTES.txt` - Post-installation instructions

For troubleshooting (substitute `{instance}` before running):
```bash
# Check pod status
kubectl get pods -n <namespace> -l app.kubernetes.io/name=bcce-as,app.kubernetes.io/instance={instance}

# View logs
kubectl logs -n <namespace> -l app.kubernetes.io/name=bcce-as,app.kubernetes.io/instance={instance}

# Describe deployment
kubectl describe deployment {instance}-bcce-as -n <namespace>

# Check ConfigMap
kubectl get configmap {instance}-bcce-as-configmap -n <namespace> -o yaml

# Verify secrets
kubectl get secrets -n <namespace> | grep -E 'log4j|certificate|private-key'

# Verify SSL secrets (when SSL enabled)
kubectl get secrets -n <namespace> | grep -E 'certificate|private-key'
kubectl describe secret {instance}-bcce-as-certificate -n <namespace>
kubectl describe secret {instance}-bcce-as-private-key -n <namespace>

# Check RBAC resources
kubectl get serviceaccount -n <namespace> | grep bcce-as
kubectl get role -n <namespace> | grep bcce-as
kubectl get rolebinding -n <namespace> | grep bcce-as
kubectl describe role {instance}-bcce-as -n <namespace>
kubectl describe rolebinding {instance}-bcce-as -n <namespace>
```

---

## RBAC Troubleshooting

### Common RBAC Issues

#### 1. Permission Denied Errors

**Symptom**: Pod logs show "forbidden" or "permission denied" errors when accessing Kubernetes resources.

**Solution**:
```bash
# Verify Role exists and has correct permissions
kubectl describe role {instance}-bcce-as -n <namespace>

# Expected output should show:
# - PolicyRule for configmaps: get, list, watch
# - PolicyRule for secrets: get, list, watch
# - PolicyRule for pods: get, list
# - PolicyRule for services: get, list

# Verify RoleBinding exists
kubectl describe rolebinding {instance}-bcce-as -n <namespace>

# Expected output should show:
# - Role Reference: {instance}-bcce-as
# - Subject: ServiceAccount {instance}-bcce-as
```

#### 2. ServiceAccount Not Bound to Role

**Symptom**: RBAC resources exist but pods still cannot access resources.

**Solution**:
```bash
# Check if ServiceAccount is properly referenced in deployment
kubectl get deployment {instance}-bcce-as -n <namespace> -o yaml | grep serviceAccountName

# Expected output: serviceAccountName: {instance}-bcce-as

# Verify RoleBinding links ServiceAccount to Role
kubectl get rolebinding {instance}-bcce-as -n <namespace> -o yaml
```

#### 3. RBAC Resources Not Created

**Symptom**: Role and RoleBinding are missing after installation.

**Solution**:
```bash
# Check if RBAC is enabled in values
helm get values <release-name> -n <namespace> | grep -A 5 rbac

# If rbac.create is false, enable it:
helm upgrade <release-name> ./bcce-as --set rbac.create=true -n <namespace>

# Or reinstall with RBAC enabled:
helm uninstall <release-name> -n <namespace>
helm install <release-name> ./bcce-as --set rbac.create=true -n <namespace>
```

#### 4. Wrong Namespace

**Symptom**: RBAC resources exist but in different namespace than pods.

**Solution**:
```bash
# Role and RoleBinding are namespace-scoped - they must be in the same namespace as pods
kubectl get role,rolebinding -n <correct-namespace> | grep bcce-as

# If in wrong namespace, reinstall chart:
helm uninstall <release-name> -n <wrong-namespace>
helm install <release-name> ./bcce-as -n <correct-namespace>
```

#### 5. Custom ServiceAccount Conflict

**Symptom**: Using custom ServiceAccount but RBAC not working.

**Solution**:
```bash
# If using custom ServiceAccount, update RoleBinding subject:
kubectl edit rolebinding {instance}-bcce-as -n <namespace>

# Change subjects[0].name to match your custom ServiceAccount name

# Or use Helm to set custom ServiceAccount:
helm upgrade <release-name> ./bcce-as \
  --set serviceAccount.name=my-custom-sa \
  --set rbac.create=true \
  -n <namespace>
```

### Verifying RBAC Permissions

Test if ServiceAccount has correct permissions:

```bash
# Test configmap access
kubectl auth can-i get configmaps \
  --as=system:serviceaccount:<namespace>:{instance}-bcce-as \
  -n <namespace>

# Test secret access
kubectl auth can-i list secrets \
  --as=system:serviceaccount:<namespace>:{instance}-bcce-as \
  -n <namespace>

# Test pod access
kubectl auth can-i get pods \
  --as=system:serviceaccount:<namespace>:{instance}-bcce-as \
  -n <namespace>

# Test service access
kubectl auth can-i list services \
  --as=system:serviceaccount:<namespace>:{instance}-bcce-as \
  -n <namespace>

# All commands should return "yes" if RBAC is configured correctly
```

### Disabling RBAC

If RBAC is not required in your cluster:

```yaml
# values.yaml
rbac:
  create: false
```

**Warning**: Ensure your ServiceAccount has necessary permissions through other means (ClusterRole, custom Role, etc.) before disabling chart-managed RBAC.

---

## SSL/HTTPS Configuration Reference

### Complete SSL Configuration Example

```yaml
# values.yaml
ssl:
  enabled: true
  certificate:
    existingSecret: ""              # Use existing secret if available
    secretName: "bcce-as-certificate"
    key: "certificate.pem"
    mountPath: "/usr/bcce-as/certificate"
  privateKey:
    existingSecret: ""              # Use existing secret if available
    secretName: "bcce-as-private-key"
    key: "private_key.pem"
    mountPath: "/usr/bcce-as/private-key"
```

### SSL Deployment Validation

**Check SSL is properly configured**:
```bash
# Verify SSL environment variables are set
kubectl exec -it <pod-name> -n <namespace> -- env | grep ssl

# Check certificate and key files exist
kubectl exec -it <pod-name> -n <namespace> -- ls -la /usr/bcce-as/certificate/
kubectl exec -it <pod-name> -n <namespace> -- ls -la /usr/bcce-as/private-key/

# Verify certificate content (first few lines)
kubectl exec -it <pod-name> -n <namespace> -- head -5 /usr/bcce-as/certificate/certificate.pem

# Test SSL connectivity (if service supports HTTPS)
kubectl exec -it <pod-name> -n <namespace> -- curl -k https://localhost:8280
```

### SSL File Requirements

**Certificate File** (`certificate.pem`):
- Must be in PEM format
- Should include the full certificate chain if using intermediate CAs
- File must be readable by the application (UID 1000)

**Private Key File** (`private_key.pem`):
- Must be in PEM format
- Must match the certificate
- Must be kept secure and not shared
- File must be readable by the application (UID 1000)

### SSL Secret Management Best Practices

1. **Use External Secret Management**:
   - Consider using cert-manager for automatic certificate management
   - Use external secret operators (e.g., External Secrets Operator)
   - Integrate with cloud provider secret managers (AWS Secrets Manager, Azure Key Vault, GCP Secret Manager)

2. **Certificate Rotation**:
   - Monitor certificate expiration dates
   - Implement automated certificate renewal
   - Test certificate updates in non-production environments

3. **Security**:
   - Limit access to SSL secrets using RBAC
   - Use network policies to restrict certificate access
   - Regularly audit secret access patterns

### SSL Troubleshooting

**Common SSL Issues**:

1. **Certificate/Key Mismatch**:
   ```bash
   # Verify certificate and key match
   kubectl exec -it <pod-name> -n <namespace> -- openssl x509 -noout -modulus -in /usr/bcce-as/certificate/certificate.pem | openssl md5
   kubectl exec -it <pod-name> -n <namespace> -- openssl rsa -noout -modulus -in /usr/bcce-as/private-key/private_key.pem | openssl md5
   ```

2. **File Permission Issues**:
   ```bash
   # Check file permissions
   kubectl exec -it <pod-name> -n <namespace> -- ls -la /usr/bcce-as/certificate/
   kubectl exec -it <pod-name> -n <namespace> -- ls -la /usr/bcce-as/private-key/
   ```

3. **Secret Not Found**:
   ```bash
   # Check if SSL secrets exist
   kubectl get secrets -n <namespace> | grep -E 'certificate|private-key'
   
   # Verify secret content
   kubectl get secret bcce-as-certificate -n <namespace> -o yaml
   kubectl get secret bcce-as-private-key -n <namespace> -o yaml
   ```

4. **SSL Environment Variables Not Set**:
   ```bash
   # Check if SSL is enabled in deployment
   kubectl get deployment bcce-as -n <namespace> -o yaml | grep -A 5 -B 5 ssl_enabled
   ```
