# Overridable Values - BCCE Configuration API Server Helm Chart

This document lists all values that can be overridden when installing or upgrading the bcce-cas Helm chart.

## Usage

Override values using `-f` flag or `--set` option:

```bash
# Using a values file
helm install bcce-cas ./bcce-cas -f my-values.yaml

# Using --set options
helm install bcce-cas ./bcce-cas \
  --set image.repository=<REGISTRY_HOST>:<REGISTRY_PORT>/bcce-cas \
  --set image.tag=1.8.0.001
```

## Basic Configuration

### `namespace`
- **Type**: string
- **Default**: "" (uses release namespace)
- **Description**: Kubernetes namespace for all resources

```yaml
namespace: "bcce-production"
```

### `externalHost`
- **Type**: string
- **Default**: ""
- **Description**: External hostname for accessing the service

```yaml
externalHost: "bcce.example.com"
```

### `imagePullSecrets`
- **Type**: list
- **Default**: []
- **Description**: List of image pull secret names

```yaml
imagePullSecrets:
  - name: my-registry-secret
```

### `labels`
- **Type**: object
- **Default**: {}
- **Description**: Additional labels applied to all resources

```yaml
labels:
  environment: production
  team: integration
```

### `annotations`
- **Type**: object
- **Default**: {}
- **Description**: Additional annotations applied to all resources

```yaml
annotations:
  owner: "team@example.com"
```

## Registry Credentials

### `registryCredentials.create`
- **Type**: boolean
- **Default**: false
- **Description**: Create a registry pull secret from the values below

### `registryCredentials.existingSecret`
- **Type**: string
- **Default**: ""
- **Description**: Name of an existing registry pull secret to use

### `registryCredentials.registry`
- **Type**: string
- **Default**: ""
- **Description**: Registry hostname (e.g. `<REGISTRY_HOST>:<REGISTRY_PORT>`)

```yaml
registryCredentials:
  create: true
  registry: "<REGISTRY_HOST>:<REGISTRY_PORT>"
  username: "myuser"
  password: "mypassword"
  email: "user@example.com"
```

## Helper Images

### `helperImages.helperUtility`
- **Type**: object
- **Default**: registry: "", repository: "", tag: ""
- **Description**: bcce-helper-utility image used by init containers (waits for dependencies)

```yaml
helperImages:
  helperUtility:
    registry: "<REGISTRY_HOST>:<REGISTRY_PORT>"
    repository: "bcce-helper-utility"
    tag: "1.8.0"
```

## Container Image

### `image.registry`
- **Type**: string
- **Default**: ""
- **Description**: Docker registry hostname

### `image.repository`
- **Type**: string
- **Default**: "bcce-cas"
- **Description**: Docker image repository (REQUIRED)
- **Example**: `<REGISTRY_HOST>:<REGISTRY_PORT>/bcce-cas`

### `image.tag`
- **Type**: string
- **Default**: "" (MANDATORY)
- **Description**: Image version — must be set to a non-empty value

```yaml
image:
  registry: "<REGISTRY_HOST>:<REGISTRY_PORT>"
  repository: "bcce-cas"
  tag: "1.8.0.001"
  pullPolicy: Always
```

### `image.pullPolicy`
- **Type**: string
- **Default**: `Always`
- **Options**: `IfNotPresent`, `Always`, `Never`
- **Description**: Kubernetes image pull policy

## CAS Application Settings

### `cas.host`
- **Type**: string
- **Default**: "bcce-cas"
- **Description**: Hostname of the CAS service

### `cas.port`
- **Type**: integer
- **Default**: 7070
- **Description**: Port the CAS service listens on

### `cas.cmsUrl`
- **Type**: string
- **Default**: ""
- **Description**: Internal URL of the BCCE CMS service

```yaml
cas:
  host: "bcce-cas"
  port: 7070
  cmsUrl: "http://my-release-bcce-cms:6070"
```

## Service

### `service.type`
- **Type**: string
- **Default**: `NodePort`
- **Description**: Kubernetes service type

### `service.port`
- **Type**: integer
- **Default**: 7070
- **Description**: Service port

### `service.targetPort`
- **Type**: integer
- **Default**: 7070
- **Description**: Container target port

### `service.externalAccess.enabled`
- **Type**: boolean
- **Default**: true
- **Description**: Expose service via NodePort

### `service.externalAccess.nodePort`
- **Type**: integer
- **Default**: 30020
- **Description**: NodePort for external access

```yaml
service:
  type: NodePort
  port: 7070
  targetPort: 7070
  externalAccess:
    enabled: true
    nodePort: 30020
```

## Health Checks

### `healthcheck.readinessProbe`
- **Type**: object
- **Default**: enabled, httpGet on port 7070, initial delay 60s
- **Description**: Readiness probe configuration

### `healthcheck.livenessProbe`
- **Type**: object
- **Default**: enabled, httpGet on port 7070, initial delay 60s, period 60s
- **Description**: Liveness probe configuration

```yaml
healthcheck:
  readinessProbe:
    enabled: true
    httpGet:
      path: /
      port: 7070
    initialDelaySeconds: 60
    periodSeconds: 10
    timeoutSeconds: 5
    failureThreshold: 3
  livenessProbe:
    enabled: true
    httpGet:
      path: /
      port: 7070
    initialDelaySeconds: 60
    periodSeconds: 60
    timeoutSeconds: 5
    failureThreshold: 3
```

## Resources

### `resources`
- **Type**: object
- **Default**: 500m/2Gi limits, 100m/512Mi requests
- **Description**: CPU and memory resource requests and limits

```yaml
resources:
  limits:
    cpu: 500m
    memory: 2Gi
  requests:
    cpu: 100m
    memory: 512Mi
```

## Security Context

### `podSecurityContext`
- **Type**: object
- **Default**: runAsNonRoot: true, runAsUser: 1100, runAsGroup: 2000, fsGroup: 2000, seccompProfile.type: RuntimeDefault

### `securityContext`
- **Type**: object
- **Default**: allowPrivilegeEscalation: false, drop ALL capabilities, readOnlyRootFilesystem: false

```yaml
podSecurityContext:
  runAsNonRoot: true
  runAsUser: 1100
  runAsGroup: 2000
  fsGroup: 2000
  seccompProfile:
    type: RuntimeDefault

securityContext:
  allowPrivilegeEscalation: false
  capabilities:
    drop:
    - ALL
  readOnlyRootFilesystem: false
```

## Service Account

### `serviceAccount.create`
- **Type**: boolean
- **Default**: true
- **Description**: Create a dedicated ServiceAccount

### `serviceAccount.name`
- **Type**: string
- **Default**: "" (auto-generated)
- **Description**: Override the ServiceAccount name

```yaml
serviceAccount:
  create: true
  annotations: {}
  name: ""
```

## RBAC

### `rbac.create`
- **Type**: boolean
- **Default**: true
- **Description**: Create Role and RoleBinding for the service account

## Timezone

### `timezone`
- **Type**: string
- **Default**: ""
- **Description**: Container timezone (e.g. `America/New_York`). Empty = UTC

```yaml
timezone: "America/New_York"
```

## Logging Configuration

BCCE-4941: two log-level switches, settable globally (reaching all eight services) or
per-service (this chart wins when set). Both ship as an empty string, not a literal
"INFO"/"ERROR" — a literal default would break precedence detection.

### `logging.rootLevel`
- **Type**: string
- **Default**: "" (effective default: INFO)

### `logging.frameworkLevel`
- **Type**: string
- **Default**: "" (effective default: ERROR)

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
helm upgrade bcce bcce --set bcce-cas.logging.rootLevel=DEBUG   # this service only
helm upgrade bcce bcce --set global.logging.rootLevel=DEBUG     # every service
```

## Secrets

### `secrets.log4j2`
- **Type**: object
- **Description**: Log4j2 configuration secret

```yaml
secrets:
  log4j2:
    existingSecret: ""       # Use a pre-created secret instead
    name: "bcce-cas-common-log4j2"
    key: "log4j2.xml"
    mountPath: "/usr/bcce-cas/log4j"
    configFile: ""           # BCCE-4941 (R6): chart-relative path, or (--set-file) literal
                              # file content; "" = ship the bundled default asset
```

## Volume Mounts

### `volumeMounts`
- **Type**: list
- **Default**: `[]`
- **Description**: Additional volume mounts for the CAS container, rendered ALONGSIDE the
  chart's own log4j mount (which renders unconditionally and is no longer part of this
  list's default, BCCE-4941).

> **Breaking change if you override this list (BCCE-4941 / R7.2).** Before this ticket,
> this list's sole default entry WAS the load-bearing log4j mount (`bcce-log4j` at
> `secrets.log4j2.mountPath`). If your values file overrides `volumeMounts` and your
> override retyped that entry to avoid losing it, **remove it** — the chart now renders its
> own `bcce-log4j` mount unconditionally, ahead of this list, and a duplicate `mountPath` is
> hard-rejected by the Kubernetes API server at `helm upgrade` (`must be unique`), not
> merely untidy.

```yaml
volumeMounts:
  - name: my-extra-volume
    mountPath: /custom/path
    readOnly: true
```

## Init Containers

### `initContainers.waitForCms`
- **Type**: object
- **Default**: enabled: true, port: 6070
- **Description**: Wait for bcce-cms to be healthy before starting

```yaml
initContainers:
  waitForCms:
    enabled: true
    port: 6070
    healthPath: "/cms/v1/serverInfo/status"
    retryInterval: 5
    timeout: 300
    resources:
      limits:
        cpu: 100m
        memory: 128Mi
      requests:
        cpu: 50m
        memory: 64Mi
```

## Extra Environment Variables

### `env`
- **Type**: list
- **Default**: []
- **Description**: Additional environment variables injected into the container

```yaml
env:
  - name: MY_CUSTOM_VAR
    value: "my-value"
  - name: MY_SECRET_VAR
    valueFrom:
      secretKeyRef:
        name: my-secret
        key: my-key
```
