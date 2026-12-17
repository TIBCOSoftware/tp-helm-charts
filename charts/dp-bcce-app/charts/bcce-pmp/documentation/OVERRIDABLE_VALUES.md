# Overridable Values - BCCE Password Management Portal Helm Chart

This document lists all values that can be overridden when installing or upgrading the bcce-pmp Helm chart.

## Usage

Override values using `-f` flag or `--set` option:

```bash
# Using a values file
helm install bcce-pmp ./bcce-pmp -f my-values.yaml

# Using --set options
helm install bcce-pmp ./bcce-pmp \
  --set image.repository=<REGISTRY_HOST>:<REGISTRY_PORT>/bcce-pmp \
  --set image.tag=1.2.0.001
```

> **Note**: bcce-pmp uses independent versioning. The image tag is `1.2.0.001` (not the same as other BCCE components).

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
- **Description**: bcce-helper-utility image used by init containers (waits for CMS)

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
- **Default**: "bcce-pmp"
- **Description**: Docker image repository (REQUIRED)
- **Example**: `<REGISTRY_HOST>:<REGISTRY_PORT>/bcce-pmp`

### `image.tag`
- **Type**: string
- **Default**: "" (MANDATORY)
- **Description**: Image version — must be set to a non-empty value. bcce-pmp uses independent versioning.

```yaml
image:
  registry: "<REGISTRY_HOST>:<REGISTRY_PORT>"
  repository: "bcce-pmp"
  tag: "1.2.0.001"
  pullPolicy: Always
```

### `image.pullPolicy`
- **Type**: string
- **Default**: `Always`
- **Options**: `IfNotPresent`, `Always`, `Never`
- **Description**: Kubernetes image pull policy

## PMP Application Settings

### `pmp.host`
- **Type**: string
- **Default**: "bcce-pmp"
- **Description**: Hostname of the PMP service

### `pmp.port`
- **Type**: integer
- **Default**: 8290
- **Description**: Port the PMP service listens on

### `pmp.cmsUrl`
- **Type**: string
- **Default**: ""
- **Description**: Internal URL of the BCCE CMS service

### `pmp.recaptcha.enabled`
- **Type**: boolean
- **Default**: false
- **Description**: Enable reCAPTCHA for the portal login page

### `pmp.recaptcha.siteKey`
- **Type**: string
- **Default**: ""
- **Description**: Google reCAPTCHA site key

### `pmp.redirectUrl`
- **Type**: string
- **Default**: ""
- **Description**: URL to redirect to after login

```yaml
pmp:
  host: "bcce-pmp"
  port: 8290
  cmsUrl: "http://my-release-bcce-cms:6070"
  cmsUrl: "http://my-release-bcce-cms:6070"
  recaptcha:
    enabled: false
    siteKey: ""
  redirectUrl: ""
```

## SSL

### `ssl.enabled`
- **Type**: boolean
- **Default**: false
- **Description**: Enable SSL/TLS for the PMP service

### `ssl.certificate`
- **Type**: object
- **Description**: TLS certificate configuration

### `ssl.privateKey`
- **Type**: object
- **Description**: TLS private key configuration

### `ssl.privateKey.passphrase`
- **Type**: string
- **Default**: `""`
- **Description**: Passphrase for an encrypted private key. Standalone mode only (PMP's `ssl.enabled` defaults to `false`; BCCE-5946/5955 blocks it in cp mode entirely). Prefer `existingSecret` over this inline value in production.

### `ssl.privateKey.passphraseKey`
- **Type**: string
- **Default**: `"passphrase"`
- **Description**: Secret data key holding the passphrase.

```yaml
ssl:
  enabled: false
  certificate:
    existingSecret: ""
    secretName: "bcce-pmp-certificate"
    key: "certificate.pem"
    mountPath: "/usr/bcce-pmp/certificate"
    filePath: ""
  privateKey:
    existingSecret: ""
    secretName: "bcce-pmp-private-key"
    key: "private_key.pem"
    mountPath: "/usr/bcce-pmp/private-key"
    filePath: ""
    passphrase: ""
    passphraseKey: "passphrase"
```

## Service

### `service.type`
- **Type**: string
- **Default**: `NodePort`
- **Description**: Kubernetes service type

### `service.port`
- **Type**: integer
- **Default**: 8290
- **Description**: Service port

### `service.targetPort`
- **Type**: integer
- **Default**: 8290
- **Description**: Container target port

### `service.externalAccess.enabled`
- **Type**: boolean
- **Default**: true
- **Description**: Expose service via NodePort

### `service.externalAccess.nodePort`
- **Type**: integer
- **Default**: 30030
- **Description**: NodePort for external access

```yaml
service:
  type: NodePort
  port: 8290
  targetPort: 8290
  externalAccess:
    enabled: true
    nodePort: 30030
```

## Health Checks

### `healthcheck.readinessProbe`
- **Type**: object
- **Default**: enabled, tcpSocket on port 8290, initial delay 60s
- **Description**: Readiness probe configuration

### `healthcheck.livenessProbe`
- **Type**: object
- **Default**: enabled, tcpSocket on port 8290, initial delay 60s, period 60s
- **Description**: Liveness probe configuration

```yaml
healthcheck:
  readinessProbe:
    enabled: true
    tcpSocket:
      port: 8290
    initialDelaySeconds: 60
    periodSeconds: 10
    timeoutSeconds: 5
    failureThreshold: 3
  livenessProbe:
    enabled: true
    tcpSocket:
      port: 8290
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
- **Default**: runAsNonRoot: true, runAsUser: 1000, runAsGroup: 2000, fsGroup: 2000, seccompProfile.type: RuntimeDefault

### `securityContext`
- **Type**: object
- **Default**: allowPrivilegeEscalation: false, drop ALL capabilities, readOnlyRootFilesystem: false

```yaml
podSecurityContext:
  runAsNonRoot: true
  runAsUser: 1000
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

```yaml
logging:
  rootLevel: ""        # effective default: INFO (fixes a prior defect where this service
                        # shipped "error", quieter than every other service)
  frameworkLevel: ""   # documented no-op -- bcce-pmp has no framework loggers (AC4)

global:
  logging:
    rootLevel: ""
    frameworkLevel: ""
```

```bash
helm upgrade bcce bcce --set bcce-pmp.logging.rootLevel=DEBUG   # this service only
helm upgrade bcce bcce --set global.logging.rootLevel=DEBUG     # every service
```

## Secrets

### `secrets.log4j2`
- **Type**: object
- **Description**: Log4j2 JSON configuration secret

```yaml
secrets:
  log4j2:
    existingSecret: ""       # Use a pre-created secret instead
    name: "bcce-pmp-common-log4j2-json"
    key: "log4j2.json"
    mountPath: "/usr/bcce-pmp/log4j"  # BCCE-4941 (R7.1): the ONE authoritative source,
                                      # shared by the container mount AND the
                                      # log4j2_configurationFile env below -- previously two
                                      # independently-settable values agreeing only by
                                      # coincidence
    configFile: ""                   # BCCE-4941 (R6): chart-relative path, or
                                      # (--set-file) literal file content; "" = ship the
                                      # bundled default asset
```

## Volume Mounts

### `volumeMounts`
- **Type**: list
- **Default**: `[]`
- **Description**: Additional volume mounts for the PMP container, rendered ALONGSIDE the
  chart's own log4j mount (which renders unconditionally and is no longer part of this
  list's default, BCCE-4941).

> **Breaking change if you override this list (BCCE-4941 / R7.2).** Before this ticket,
> this list's sole default entry WAS the load-bearing log4j mount (`bcce-log4j`). If your
> values file overrides `volumeMounts` and your override retyped that entry to avoid
> losing it, **remove it** — the chart now renders its own `bcce-log4j` mount
> unconditionally, ahead of this list, and a duplicate `mountPath` is hard-rejected by the
> Kubernetes API server at `helm upgrade` (`must be unique`), not merely untidy.

## Init Containers

### `initContainers.waitForAus`
- **Type**: object
- **Default**: enabled: false
- **Description**: Disabled (BCCE-5156) — AUS was merged into bcce-cms, so there is no
  standalone AUS service to wait for; startup is gated on bcce-cms via `waitForCms`. The
  key is retained as `enabled: false` only so existing values overrides that reference it
  do not error.

### `initContainers.waitForCms`
- **Type**: object
- **Default**: enabled: true, port: 6070
- **Description**: Wait for bcce-cms to be healthy before starting

```yaml
initContainers:
  waitForAus:
    enabled: false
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
- **Default**: `[{name: NODE_OPTIONS, value: "--max-old-space-size=1536"}]`
- **Description**: Additional environment variables, rendered ALONGSIDE the chart's own
  `log4j2_configurationFile` and `BCCE_LOG_LEVEL`/`BCCE_FRAMEWORK_LOG_LEVEL` entries (see
  Logging Configuration above), which are no longer part of this list's default (BCCE-4941).

> **Breaking change if you override this list (BCCE-4941 / R7.2).** Before this ticket,
> this list's first default entry WAS the load-bearing `log4j2_configurationFile`. If your
> values file overrides `env` and your override retyped that entry to avoid losing it,
> **remove it** — the chart now renders it unconditionally, ahead of this list. A duplicate
> env *name* is accepted, but the API server warns it "may be dropped when using apply" —
> not a guarantee, so don't rely on last-one-wins.

```yaml
env:
  - name: MY_CUSTOM_VAR
    value: "my-value"
```
