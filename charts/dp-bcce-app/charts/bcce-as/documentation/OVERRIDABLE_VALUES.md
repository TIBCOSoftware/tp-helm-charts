# BCCE-AS Helm Chart - Overridable Values from Base Chart

## Overview
This document lists all values that can be overridden in the bcce-as subchart when deploying via the base bcce umbrella chart.

---

## Currently Configured Overrides in Base Chart

The following values are explicitly set in the `bcce:` section of the base chart's `values.yaml`:

### Service Configuration
```yaml
bcce-as:
  enabled: true
  
  service:
    type: NodePort
    nodePort: 32000
```
- **bcce-as.enabled**: Deploy bcce-as service (default: true)
- **bcce-as.service.type**: Service type (default: NodePort)
- **bcce-as.service.nodePort**: External node port (default: 32000)

### Global Configuration Inheritance
```yaml
  global:
    imageCredentials:
      create: false
```
- **bcce-as.global.imageCredentials.create**: Use base chart's registry secret instead of creating local one (default: false)

### Service URLs (Dynamic Configuration)
```yaml
  as:
    cmsUrl: ""
```
- **bcce-as.as.cmsUrl**: Custom CMS URL (default: auto-generated)

### Dependency Health Checks
```yaml
  initContainer:
    dependencies:
      checkAus:
        host: ""
        enabled: true
      checkCms:
        host: ""
        enabled: true
```
- **bcce-as.initContainer.dependencies.checkAus.host**: Custom AUS host
- **bcce-as.initContainer.dependencies.checkAus.enabled**: Enable AUS dependency check (default: true)
- **bcce-as.initContainer.dependencies.checkCms.host**: Custom CMS host
- **bcce-as.initContainer.dependencies.checkCms.enabled**: Enable CMS dependency check (default: true)
- **bcce-as.initContainer.dependencies.checkAuditsafeWs.host**: Custom AuditSafe WS host
- **bcce-as.initContainer.dependencies.checkAuditsafeWs.enabled**: Enable AuditSafe WS dependency check (default: true)

---

## All Available Values for Override

### Image Configuration
```yaml
bcce-as:
  image:
    repository: "<REGISTRY_HOST>/bcce-as"
    tag: "<IMAGE_TAG>"
    pullPolicy: IfNotPresent
    pullSecrets: []
```
- **bcce-as.image.repository**: Docker image repository
- **bcce-as.image.tag**: Image tag (inherits from global.imageTag if not set)
- **bcce-as.image.pullPolicy**: Image pull policy (Always | IfNotPresent | Never)
- **bcce-as.image.pullSecrets**: List of pull secret names

### Replica and Scaling
```yaml
bcce-as:
  replicaCount: 1
```
- **bcce-as.replicaCount**: Number of pod replicas (autoscaling managed at umbrella chart level)

### Service Account and RBAC
```yaml
bcce-as:
  serviceAccount:
    create: true
    annotations: {}
    name: ""
  
  rbac:
    create: true
    rules:
      configmaps: true
      secrets: true
      pods: true
      services: true
```
- **bcce-as.serviceAccount.create**: Create service account
- **bcce-as.serviceAccount.annotations**: Service account annotations
- **bcce-as.serviceAccount.name**: Custom service account name
- **bcce-as.rbac.create**: Create RBAC resources (Role and RoleBinding)
- **bcce-as.rbac.rules.configmaps**: Allow reading ConfigMaps
- **bcce-as.rbac.rules.secrets**: Allow reading Secrets
- **bcce-as.rbac.rules.pods**: Allow reading Pod information
- **bcce-as.rbac.rules.services**: Allow reading Services

### Resource Management
```yaml
bcce-as:
  resources:
    limits:
      cpu: 500m
      memory: 2Gi
    requests:
      cpu: 500m
      memory: 1Gi
```
- **bcce-as.resources.limits.cpu**: CPU limit per pod
- **bcce-as.resources.limits.memory**: Memory limit per pod
- **bcce-as.resources.requests.cpu**: CPU request per pod
- **bcce-as.resources.requests.memory**: Memory request per pod

### Security Context
```yaml
bcce-as:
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
- **bcce-as.podSecurityContext.runAsNonRoot**: Enforce non-root user
- **bcce-as.podSecurityContext.runAsUser**: User ID to run container
- **bcce-as.podSecurityContext.runAsGroup**: Group ID for processes
- **bcce-as.podSecurityContext.fsGroup**: File system group ID
- **bcce-as.podSecurityContext.seccompProfile.type**: Seccomp profile type
- **bcce-as.securityContext.allowPrivilegeEscalation**: Prevent privilege escalation
- **bcce-as.securityContext.capabilities.drop**: Drop Linux capabilities
- **bcce-as.securityContext.readOnlyRootFilesystem**: Use read-only root filesystem

### SSL/TLS Configuration
```yaml
bcce-as:
  ssl:
    enabled: false
    certificate:
      existingSecret: ""
      secretName: "bcce-as-certificate"
      key: "certificate.pem"
      mountPath: "/usr/bcce-as/certificate"
    privateKey:
      existingSecret: ""
      secretName: "bcce-as-private-key"
      key: "private_key.pem"
      mountPath: "/usr/bcce-as/private-key"
      passphrase: ""
      passphraseKey: "passphrase"
```
- **bcce-as.ssl.enabled**: Enable SSL/TLS
- **bcce-as.ssl.certificate.existingSecret**: Use existing certificate secret
- **bcce-as.ssl.certificate.secretName**: Certificate secret name
- **bcce-as.ssl.certificate.key**: Key in secret for certificate file
- **bcce-as.ssl.certificate.mountPath**: Mount path for certificate
- **bcce-as.ssl.privateKey.existingSecret**: Use existing private key secret
- **bcce-as.ssl.privateKey.secretName**: Private key secret name
- **bcce-as.ssl.privateKey.key**: Key in secret for private key file
- **bcce-as.ssl.privateKey.mountPath**: Mount path for private key
- **bcce-as.ssl.privateKey.passphrase**: Passphrase for an encrypted private key (empty = unencrypted key, the default). Standalone mode only (BCCE-5946/5955); prefer `existingSecret` over an inline value in production — an inline passphrase is retrievable via `helm get values <release>` (O3).
- **bcce-as.ssl.privateKey.passphraseKey**: Secret data key holding the passphrase (default: `passphrase`)

### Application Server Configuration
```yaml
bcce-as:
  as:
    host: "bcce-as"
    port: 8280
    cmsUrl: ""
```
- **bcce-as.as.host**: Service hostname
- **bcce-as.as.port**: Service port
- **bcce-as.as.cmsUrl**: Custom CMS URL (empty for auto-generation)

### Init Containers (Dependency Checks)
```yaml
bcce-as:
  initContainer:
    dependencies:
      checkAus:
        enabled: false
        host: "bcce-cms"
        port: 6070
        healthPath: "/cms/v1/serverInfo/status"
        timeout: 300
      checkCms:
        enabled: true
        host: "bcce-cms"
        port: 6070
        healthPath: "/cms/v1/serverInfo/status"
        timeout: 300
    image:
      repository: "busybox"
      tag: "1.35"
      pullPolicy: IfNotPresent
    resources:
      limits:
        cpu: 100m
        memory: 128Mi
      requests:
        cpu: 50m
        memory: 64Mi
```
- **bcce-as.initContainer.dependencies.checkAus.enabled**: Enable AUS dependency check
- **bcce-as.initContainer.dependencies.checkAus.host**: AUS service hostname
- **bcce-as.initContainer.dependencies.checkAus.port**: AUS service port
- **bcce-as.initContainer.dependencies.checkAus.healthPath**: Health check path
- **bcce-as.initContainer.dependencies.checkAus.timeout**: Timeout in seconds
- **bcce-as.initContainer.dependencies.checkCms.enabled**: Enable CMS dependency check
- **bcce-as.initContainer.dependencies.checkCms.host**: CMS service hostname
- **bcce-as.initContainer.dependencies.checkCms.port**: CMS service port
- **bcce-as.initContainer.dependencies.checkCms.healthPath**: Health check path
- **bcce-as.initContainer.dependencies.checkCms.timeout**: Timeout in seconds
- **bcce-as.initContainer.dependencies.checkAuditsafeWs.enabled**: Enable AuditSafe WS dependency check
- **bcce-as.initContainer.dependencies.checkAuditsafeWs.host**: AuditSafe WS service hostname
- **bcce-as.initContainer.dependencies.checkAuditsafeWs.port**: AuditSafe WS service port
- **bcce-as.initContainer.dependencies.checkAuditsafeWs.healthPath**: Health check path
- **bcce-as.initContainer.dependencies.checkAuditsafeWs.timeout**: Timeout in seconds
- **bcce-as.initContainer.image.repository**: Init container image repository
- **bcce-as.initContainer.image.tag**: Init container image tag
- **bcce-as.initContainer.image.pullPolicy**: Init container image pull policy
- **bcce-as.initContainer.resources.limits.cpu**: Init container CPU limit
- **bcce-as.initContainer.resources.limits.memory**: Init container memory limit
- **bcce-as.initContainer.resources.requests.cpu**: Init container CPU request
- **bcce-as.initContainer.resources.requests.memory**: Init container memory request

### Health Checks
```yaml
bcce-as:
  healthcheck:
    startupProbe:
      enabled: true
      tcpSocket:
        port: 8280
      initialDelaySeconds: 30
      periodSeconds: 10
      timeoutSeconds: 5
      failureThreshold: 30
      successThreshold: 1
    readinessProbe:
      enabled: true
      tcpSocket:
        port: 8280
      initialDelaySeconds: 60
      periodSeconds: 10
      timeoutSeconds: 5
      failureThreshold: 3
      successThreshold: 1
    livenessProbe:
      enabled: true
      tcpSocket:
        port: 8280
      initialDelaySeconds: 60
      periodSeconds: 60
      timeoutSeconds: 5
      failureThreshold: 3
      successThreshold: 1
```
- **bcce-as.healthcheck.startupProbe.enabled**: Enable startup probe
- **bcce-as.healthcheck.startupProbe.tcpSocket.port**: Port for startup probe
- **bcce-as.healthcheck.startupProbe.initialDelaySeconds**: Initial delay for startup probe
- **bcce-as.healthcheck.startupProbe.periodSeconds**: Period for startup probe checks
- **bcce-as.healthcheck.startupProbe.timeoutSeconds**: Timeout for startup probe
- **bcce-as.healthcheck.startupProbe.failureThreshold**: Failure threshold for startup probe
- **bcce-as.healthcheck.readinessProbe.enabled**: Enable readiness probe
- **bcce-as.healthcheck.readinessProbe.tcpSocket.port**: Port for readiness probe
- **bcce-as.healthcheck.readinessProbe.initialDelaySeconds**: Initial delay for readiness probe
- **bcce-as.healthcheck.readinessProbe.periodSeconds**: Period for readiness probe checks
- **bcce-as.healthcheck.readinessProbe.timeoutSeconds**: Timeout for readiness probe
- **bcce-as.healthcheck.readinessProbe.failureThreshold**: Failure threshold for readiness probe
- **bcce-as.healthcheck.livenessProbe.enabled**: Enable liveness probe
- **bcce-as.healthcheck.livenessProbe.tcpSocket.port**: Port for liveness probe
- **bcce-as.healthcheck.livenessProbe.initialDelaySeconds**: Initial delay for liveness probe
- **bcce-as.healthcheck.livenessProbe.periodSeconds**: Period for liveness probe checks
- **bcce-as.healthcheck.livenessProbe.timeoutSeconds**: Timeout for liveness probe
- **bcce-as.healthcheck.livenessProbe.failureThreshold**: Failure threshold for liveness probe

### Volume Mounts
```yaml
bcce-as:
  volumeMounts: []
```
- **bcce-as.volumeMounts**: Additional volume mounts for the AS container, rendered
  ALONGSIDE the chart's own log4j mount (which renders unconditionally and is no longer
  part of this list's default, BCCE-4941).

> **Breaking change if you override this list (BCCE-4941 / R7.2).** Before this ticket,
> this list's sole default entry WAS the load-bearing log4j mount (`bcce-log4j`). If your
> values file overrides `volumeMounts` and your override retyped that entry to avoid
> losing it, **remove it** — the chart now renders its own `bcce-log4j` mount
> unconditionally, ahead of this list, and a duplicate `mountPath` is hard-rejected by the
> Kubernetes API server at `helm upgrade` (`must be unique`), not merely untidy.

### Environment Variables
```yaml
bcce-as:
  env:
    - name: JAVA_OPTS
      value: "-Xms512m -Xmx1536m -XX:+UseG1GC"
```
- **bcce-as.env**: Additional environment variables, rendered ALONGSIDE the chart's own
  `log4j2_configurationFile` and `BCCE_LOG_LEVEL`/`BCCE_FRAMEWORK_LOG_LEVEL` entries (see
  Logging Configuration below), which are no longer part of this list's default (BCCE-4941).

> **Breaking change if you override this list (BCCE-4941 / R7.2).** Before this ticket,
> this list's first default entry WAS the load-bearing `log4j2_configurationFile`. If your
> values file overrides `env` and your override retyped that entry to avoid losing it,
> **remove it** — the chart now renders it unconditionally, ahead of this list. A duplicate
> env *name* is accepted, but the API server warns it "may be dropped when using apply" —
> not a guarantee, so don't rely on last-one-wins.

### Secrets Configuration
```yaml
bcce-as:
  secrets:
    log4j2:
      existingSecret: ""
      name: "bcce-as-common-log4j2-json"
      key: "log4j2.json"
      mountPath: "/usr/bcce-as/log4j"
      configFile: ""    # BCCE-4941 (R6): chart-relative path, or (--set-file) literal
                         # file content; "" = ship the bundled default asset
```
- **bcce-as.secrets.log4j2.existingSecret**: Use existing log4j2 secret
- **bcce-as.secrets.log4j2.name**: Log4j2 secret name
- **bcce-as.secrets.log4j2.key**: Key in secret for log4j2 configuration
- **bcce-as.secrets.log4j2.mountPath**: Mount path for log4j2 configuration — now the ONE
  authoritative source, shared by the container mount AND the `log4j2_configurationFile`
  env (BCCE-4941 / R7.1; previously two independently-settable values agreeing only by
  coincidence)
- **bcce-as.secrets.log4j2.configFile**: File-override escape hatch (BCCE-4941 / R6) — new

## Logging Configuration

BCCE-4941: two log-level switches, settable globally (reaching all eight services) or
per-service (this chart wins when set). Both ship as an empty string, not a literal
"INFO"/"ERROR" — a literal default would break precedence detection.

```yaml
bcce-as:
  logging:
    rootLevel: ""        # effective default: INFO (fixes a prior defect where this
                          # service shipped "error", quieter than every other service)
    frameworkLevel: ""   # documented no-op -- bcce-as has no framework loggers (AC4)

global:
  logging:
    rootLevel: ""
    frameworkLevel: ""
```

```bash
helm upgrade bcce bcce --set bcce-as.logging.rootLevel=DEBUG   # this service only
helm upgrade bcce bcce --set global.logging.rootLevel=DEBUG    # every service
```

### Pod and Node Affinity
```yaml
bcce-as:
  nodeSelector: {}
  tolerations: []
  affinity: {}
  podAnnotations: {}
  podLabels: {}
```
- **bcce-as.nodeSelector**: Node selector labels for pod scheduling
- **bcce-as.tolerations**: Pod tolerations for node taints
- **bcce-as.affinity**: Pod affinity and anti-affinity rules
- **bcce-as.podAnnotations**: Pod annotations
- **bcce-as.podLabels**: Pod labels

### Name Overrides
```yaml
bcce-as:
  nameOverride: ""
  fullnameOverride: ""
```
- **bcce-as.nameOverride**: Override chart name
- **bcce-as.fullnameOverride**: Override full release name

### Global Configuration (Inherited from Base Chart)
```yaml
bcce-as:
  global:
    namespace: "helm-test"
    instanceName: ""
    labels: {}
    annotations: {}
    externalHost: "<EXTERNAL_HOST>"
    imagePullSecrets:
      - name: "bcce-registry-secret"
    imageCredentials:
      create: false
      registry: "<REGISTRY_HOST>"
      username: "<USERNAME>"
      password: "<PASSWORD>"
      email: "noreply@example.com"
```
- **bcce-as.global.namespace**: Target namespace (inherited from base chart)
- **bcce-as.global.instanceName**: Instance name for multi-tenancy
- **bcce-as.global.labels**: Common labels for all resources
- **bcce-as.global.annotations**: Common annotations for all resources
- **bcce-as.global.externalHost**: External host for NodePort/LoadBalancer URLs
- **bcce-as.global.imagePullSecrets**: Image pull secret references
- **bcce-as.global.imageCredentials.create**: Create registry secret
- **bcce-as.global.imageCredentials.registry**: Docker registry URL
- **bcce-as.global.imageCredentials.username**: Registry username
- **bcce-as.global.imageCredentials.password**: Registry password
- **bcce-as.global.imageCredentials.email**: Registry email

---

## Usage Examples

### Override Image Tag
```bash
helm install bcce ./bcce \
  --set bcce-as.image.tag="<IMAGE_TAG>"
```

### Override Replica Count
```bash
helm install bcce ./bcce \
  --set bcce-as.replicaCount=3
```

### Disable CMS Dependency Check
```bash
helm install bcce ./bcce \
  --set bcce-as.initContainer.dependencies.checkCms.enabled=false
```

### Custom CMS URL
```bash
helm install bcce ./bcce \
  --set bcce-as.as.cmsUrl="http://external-cms:6070/cms/v1"
```

### Enable Autoscaling
```bash
helm install bcce ./bcce \
  --set bcce-as.autoscaling.enabled=true \
  --set bcce-as.autoscaling.minReplicas=2 \
  --set bcce-as.autoscaling.maxReplicas=5
```

### Enable SSL with Custom Certificate
```bash
helm install bcce ./bcce \
  --set bcce-as.ssl.enabled=true \
  --set bcce-as.ssl.certificate.existingSecret="my-cert-secret"
```

### Multiple Overrides
```bash
helm install bcce ./bcce \
  -f custom-values.yaml \
  --set bcce-as.replicaCount=3 \
  --set bcce-as.image.tag="<IMAGE_TAG>" \
  --set bcce-as.resources.limits.memory="4Gi"
```

---

## Notes

1. **Global Values Inheritance**: Values under `bcce-as.global.*` are automatically passed to the subchart template context
2. **Image Tag Priority**: 
   - Local `image.tag` takes precedence
   - Falls back to `global.imageTag` from base chart
   - Falls back to `Chart.AppVersion` if both are empty
3. **Dynamic URL Generation**: When `cmsUrl` is empty it is generated from `global.instanceName` (falling back to the release name) and the namespace — the same base the CMS Service is named from. In CP mode the two differ, so the release name alone would name a host that does not exist. `tasUrl` is **no longer consumed by any template**: it survives in `values.schema.json` only, left over from the AuditSafe-WS service that was consolidated away in 1.8.0. Setting it validates and has no effect.
4. **Registry Secret**: By default, base chart creates the secret (`imageCredentials.create: false` in bcce-as means it reuses the base chart's secret)
5. **Namespace**: The `global.namespace` value from base chart is used to set the deployment namespace

