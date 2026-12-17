# BCCE IS Chart - Overridable Values

This document lists all values that can be overridden from the base `bcce` umbrella chart when deploying the `bcce-is` (TIBCO BusinessConnect Container Edition - Interior Server) subchart.

## Overview

The `bcce-is` chart can be deployed standalone or as part of the `bcce` umbrella chart. When deployed via the umbrella chart, values can be overridden in the base chart's `values.yaml` under the `bcce-is:` section.

## Currently Configured Overrides

These values are currently overridden in the base `bcce` chart's `values.yaml`:

### Deployment Control
- `enabled: false` - Deploy the IS service (disabled by default)
- `replicaCount: 1` - Number of IS pod replicas

### Global Configuration
- `global.imageCredentials.create: false` - Don't create image pull secret (use base chart's secret)

### Image Configuration
- `imageCredentials.create: false` - Don't create chart-specific registry secret

### Database Configuration
- `database.url: ""` - JDBC URL (empty - uses subchart default)
- `database.driver: ""` - Database driver (empty - uses subchart default)
- `database.username: ""` - Database username (empty - uses subchart default)
- `database.password: ""` - Database password (empty - uses subchart default)

### Gateway Configuration
- `gateway.prefix: "AX.BCCE"` - Gateway prefix for message processing
- `gateway.installationName: "BCCE-CONTAINER"` - Installation name

### FsRest Configuration
- `fsRest.retry.intervalDuration: "5000"` - Retry interval for FsRest calls
- `fsRest.retry.count: "3"` - Retry count for FsRest calls
- `fsRest.baseUrl: ""` - FsRest service URL (defaults to dynamic FQDN)

### TAS Configuration
- `tas.baseURL: ""` - TAS service URL (defaults to dynamic FQDN)

### ConfigStore Configuration
- `configStore.disableCacheForQA: "false"` - Cache settings for QA automation

### Service Configuration
- `service.type: ClusterIP` - Service type (auto-changes to NodePort when external access enabled)
- `service.port: 8080` - Service port
- `service.targetPort: 8080` - Container target port
- `service.nodePort: 32012` - NodePort (when type is NodePort)

### Resource Limits
- `resources.limits.cpu: "500m"` - CPU limit
- `resources.limits.memory: "2Gi"` - Memory limit
- `resources.requests.cpu: "250m"` - CPU request
- `resources.requests.memory: "512Mi"` - Memory request

## All Available Values

Complete list of all values that can be overridden, organized by category:

### 1. Global Configuration

```yaml
bcce-is:
  global:
    # Namespace override (defaults to release namespace)
    namespace: "helm-test"

    # BCCE instance name for multi-tenant deployments
    instanceName: ""

    # Common labels for all resources
    labels: {}

    # Common annotations for all resources
    annotations: {}

    # Global image tag - applies to all BCCE services if set
    # Priority: Local image.tag > global.imageTag > Chart.AppVersion
    imageTag: ""

    # Global image registry - applies to all BCCE services if set
    imageRegistry: ""

    # External hostname for accessing BCCE services from outside cluster
    externalHost: ""

    # External access configuration for NodePort services
    externalAccess:
      enabled: false
      services:
        bcceIs:
          enabled: false
          nodePort: 32012

    # Global image pull secrets configuration
    imageCredentials:
      create: false
      registry: "<REGISTRY_URL>"
      username: ""
      password: ""
      email: "<EMAIL>"
```

### 2. Image Configuration

```yaml
bcce-is:
  image:
    repository: "<REGISTRY_URL>/bcce-is"
    tag: "<IMAGE_TAG>"
    pullPolicy: IfNotPresent
    pullSecrets: []
```

### 3. Image Registry Credentials

```yaml
bcce-is:
  imageCredentials:
    create: true
    registry: "<REGISTRY_URL>"
    username: "myuser"
    password: "Tibco@123"
    email: "<EMAIL>"
```

### 4. Replica Count

```yaml
bcce-is:
  replicaCount: 1
```

### 5. Name Overrides

```yaml
bcce-is:
  nameOverride: ""
  fullnameOverride: ""
```

### 6. Service Dependencies

```yaml
bcce-is:
  # Wait for Configuration Services before starting
  waitForConfigServices: true

  # Configuration Services required by IS
  requiredServices:
    bcceAus:
      enabled: false
      host: "bcce-cms"
      port: 6070
    bcceCms:
      enabled: true
      host: "bcce-cms"
      port: 6070
```

### 7. Database Configuration

```yaml
bcce-is:
  database:
    # JDBC connection
    url: "jdbc:mysql://<DB_HOST>:3306/cmshelm?useSSL=false&allowPublicKeyRetrieval=true"
    driver: "com.mysql.cj.jdbc.Driver"
    username: "cms"
    password: "dGliY28xMjM="

    # Database info for NOTES.txt
    config:
      type: "mysql"
      hostname: "<DB_HOST>"
      port: 3306
      databasename: "ishelm"
```

### 8. Gateway Configuration

```yaml
bcce-is:
  gateway:
    prefix: "AX.BCCE"
    installationName: "BCCE-CONTAINER"
```

### 9. FsRest Configuration

```yaml
bcce-is:
  fsRest:
    retry:
      intervalDuration: "5000"
      count: "3"
    baseUrl: ""  # defaults to http://{instance}-fsrest.{namespace}.svc.cluster.local:8080/ForesightREST
                 # where {instance} is global.instanceName, falling back to the release name.
                 # CORRECTED (TCMCE-438): this previously said bcce-cms:6070 and claimed
                 # ForesightREST was "served by bcce-cms since the 1.8.0 consolidation".
                 # Both false — fsrest is its own optional subchart on 8080 and was never
                 # folded into CMS; cms:6070 returns 403 (unmapped). See BCCE-6027.
                 # Set only for a genuinely custom URL.
    nfsHome: "/mount/path"
```

### 10. TAS Configuration

```yaml
bcce-is:
  tas:
    baseURL: ""  # defaults to http://{instance}-bcce-cms.{namespace}.svc.cluster.local:6070/cms/v1
                 # where {instance} is global.instanceName, falling back to the release name
```

### 11. ConfigStore Configuration

```yaml
bcce-is:
  configStore:
    disableCacheForQA: "false"
```

### 12. Features Configuration

```yaml
bcce-is:
  features:
    # Blank = derived from the transaction store (BCCE-6370): "true"/"false" for
    # elasticsearch/opensearch, "false"/"false" for rdbms. Set explicitly to override.
    tasAuditLogEnable: ""
    tasNRLogEnable: ""
    useCachedJmsProducer: "true"
    rfc9112Compliant: "true"
    tempFileCleanupEnable: "true"
    tempFileCleanupIntervalDays: "2"
```

### 13. ConfigMap Configuration

```yaml
bcce-is:
  configMaps:
    name: "bcce-is-configmap"
    create: true

  configMap:
    enabled: true
    data: {}
```

### 14. Secrets Configuration

```yaml
bcce-is:
  secrets:
    # Database secret
    database:
      name: "bcce-is-database"
      create: true
      existingSecret: ""
      configFile: "config/database.properties"
      mountPath: "/usr/bcce-is/database"
      keys:
        properties: "database.properties"

    # Log4j2 configuration (BCCE-4941, R6/R7.1: configFile/key/mountPath are now genuinely
    # read — before this ticket this chart had NO configFile key at all, and the container
    # mount/configurationFile env were hardcoded literals this doc wrongly implied were
    # overridable; see the Logging Configuration section below)
    log4j2:
      name: "bcce-is-log4j2"
      create: true
      existingSecret: ""
      configFile: ""      # chart-relative path, or (--set-file) literal content; "" = ship
                           # the bundled default asset
      mountPath: "/usr/bcce-is/log4j"
      key: "log4j2.xml"

    # Customized properties
    customized:
      name: "bcce-is-customized"
      create: true
      existingSecret: ""
      configFile: "config/customized.properties"
      mountPath: "/usr/bcce-is/customized"
      keys:
        properties: "customized.properties"

    # Encryption key
    encryptionKey:
      name: "bcce-is-encryption-key"
      create: true
      existingSecret: ""
      configFile: "config/encryption_key.properties"
      mountPath: "/usr/bcce-is/key"
      keys:
        properties: "encryption_key.properties"

  secret:
    enabled: true
    data: {}
```

### 15. Volume Mounts

```yaml
bcce-is:
  volumeMounts:
    database:
      name: "bcce-is-database"
      mountPath: "/usr/bcce-is/database"
      readOnly: true
      secretName: "bcce-is-database"

    # NOTE (BCCE-4941): this volumeMounts.log4j2 block is NOT what the chart actually
    # reads for the log4j mount — deployment.yaml reads secrets.log4j2.mountPath directly
    # (see Logging Configuration below, and secrets.log4j2 above). This entry predates
    # that and was never wired to anything; left as-is (pre-existing, out of this
    # ticket's scope), but do not use it to change the mount path.
    log4j2:
      name: "bcce-is-log4j"
      mountPath: "/usr/bcce-is/log4j"
      readOnly: true
      secretName: "bcce-is-log4j2"

    customized:
      name: "bcce-is-customized"
      mountPath: "/usr/bcce-is/customized"
      readOnly: true
      secretName: "bcce-is-customized"

    encryptionKey:
      name: "bcce-is-encryption-key"
      mountPath: "/usr/bcce-is/key"
      readOnly: true
      secretName: "bcce-is-encryption-key"

    hostPath:
      enabled: true
      path: "/mount/path"
```

### 16. Service Configuration

```yaml
bcce-is:
  service:
    type: ClusterIP
    port: 8080
    targetPort: 8080
    nodePort: 32012
    annotations: {}
```

### 17. Service Account & RBAC

```yaml
bcce-is:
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
      jobs: true
```

### 18. Resources

```yaml
bcce-is:
  resources:
    limits:
      cpu: 1000m
      memory: 2048Mi
    requests:
      cpu: 500m
      memory: 1024Mi
```

### 19. Health Checks

```yaml
bcce-is:
  healthCheck:
    interval: "60"
    readiness:
      initialDelaySeconds: 180
      periodSeconds: 10
    liveness:
      initialDelaySeconds: 180
      periodSeconds: 60
```

### 20. Security Context

```yaml
bcce-is:
  podSecurityContext:
    runAsUser: 1100
    runAsGroup: 2000
    runAsNonRoot: true
    fsGroup: 2000
    fsGroupChangePolicy: OnRootMismatch
    seccompProfile:
      type: RuntimeDefault

  securityContext:
    allowPrivilegeEscalation: false
    capabilities:
      drop:
      - ALL
    readOnlyRootFilesystem: false
```

Identity lives at **pod** level only; the container block is hardening only. That is
forced by the API — `allowPrivilegeEscalation`, `capabilities` and
`readOnlyRootFilesystem` are container-only fields that are never inherited, while
`runAsUser`/`runAsGroup`/`runAsNonRoot` *are* inherited, so restating them on a
container running the pod's own image only creates a second place to drift. The same
three hardening fields are set on the three `storage-preflight-*` containers (BCCE-6027 /
P1-T12, from the shared `bcceCommon.storagePreflightContainers` helper) and on
`check-db-connectivity` and `check-db-schema`.

*Corrected in BCCE-6027 (P1-T19). Two things above are new: `runAsNonRoot: true` at pod
level (previously absent, so the kubelet did not enforce what uid 1100 already was),
and the container block's `capabilities`/`readOnlyRootFilesystem` — which this document
had listed for some time but `values.yaml` did **not** actually contain. Until P1-T19
the real container securityContext was `allowPrivilegeEscalation: false` and nothing
else, making `bcce-is` one of only two workloads in the fleet dropping no capabilities.
The identity fields shown here previously (`runAsNonRoot`/`runAsUser` under
`securityContext`) were removed as redundant with the pod block.*

### 21. Pod Configuration

```yaml
bcce-is:
  podLabels: {}
```

*`podAnnotations` was removed in BCCE-5717. It was declared in `values.yaml` but no template
ever rendered it, so setting it did nothing. Pod annotations on `bcce-is` come from
`bcce-is.annotations` (chart `annotations` merged with `global.annotations`); the day-2
restart nonce is `restartedAt`, rendered by `bcceCommon.restartAnnotation`.*

### 22. Pod Scheduling

```yaml
bcce-is:
  nodeSelector: {}

  tolerations: []

  affinity: {}
```

### 23. Autoscaling

```yaml
bcce-is:
  autoscaling:
    enabled: false
    minReplicas: 1
    maxReplicas: 10
    targetCPUUtilizationPercentage: 70
    targetMemoryUtilizationPercentage: 80
```

### 24. Schema Validation

```yaml
bcce-is:
  schemaInit:
    enabled: true
    checkTable: "BC_AS_VERSION_INFO"
    timeout: 600
    retryInterval: 5
    image:
      registry: ""
      repository: ""
      tag: ""
      pullPolicy: IfNotPresent
    resources:
      limits:
        cpu: 100m
        memory: 128Mi
      requests:
        cpu: 50m
        memory: 64Mi
```

### 25. Ingress

```yaml
bcce-is:
  ingress:
    enabled: false
    className: ""
    annotations: {}
    hosts:
      - host: bcce-is.local
        paths:
          - path: /
            pathType: Prefix
    tls: []
```

### 26. Network Policy

```yaml
bcce-is:
  networkPolicy:
    enabled: false
    policyTypes:
      - Ingress
      - Egress
    ingress: []
    egress: []
```

### 27. Pod Disruption Budget

```yaml
bcce-is:
  podDisruptionBudget:
    enabled: false
    minAvailable: 1
```

### 28. Environment Variables

```yaml
bcce-is:
  env:
    JAVA_OPTS: "-Xms512m -Xmx1024m"
    IS_LOG_LEVEL: "INFO"

  debug: false
```

### 29. Logging Configuration

BCCE-4941: two log-level switches, settable globally (reaching all eight services) or
per-service (this chart wins when set). Both ship as an empty string, not a literal
"INFO"/"ERROR" — see the values.yaml comment for why a literal default would break
precedence detection.

```yaml
bcce-is:
  logging:
    rootLevel: ""        # effective default: INFO
    frameworkLevel: ""   # effective default: ERROR

global:
  logging:
    rootLevel: ""
    frameworkLevel: ""
```

These are rendered as the `BCCE_LOG_LEVEL`/`BCCE_FRAMEWORK_LOG_LEVEL` environment variables
substituted into `config/log4j2.xml`'s `${env:...}` tokens — not the `IS_LOG_LEVEL` entry
shown in section 28, which is unrelated (and read by nothing).

```bash
helm upgrade bcce bcce --set bcce-is.logging.rootLevel=DEBUG   # this service only
helm upgrade bcce bcce --set global.logging.rootLevel=DEBUG    # every service
```

## Usage Examples

### Example 1: Enable IS Service

```yaml
# In bcce/values.yaml
bcce-is:
  enabled: true
```

### Example 2: Override Image Tag

```yaml
bcce-is:
  image:
    tag: "<IMAGE_TAG>"
```

### Example 3: Scale Replicas

```yaml
bcce-is:
  replicaCount: 3

  resources:
    limits:
      cpu: "1500m"
      memory: "3Gi"
    requests:
      cpu: "750m"
      memory: "1536Mi"
```

### Example 4: Enable External Access via NodePort

```yaml
bcce-is:
  global:
    externalAccess:
      enabled: true
      services:
        bcceIs:
          enabled: true
          nodePort: 32012
```

### Example 5: Custom Database Configuration

```yaml
bcce-is:
  database:
    url: "jdbc:mysql://mysql.example.com:3306/bcce_is?useSSL=true"
    driver: "com.mysql.cj.jdbc.Driver"
    username: "is_user"
    password: "aXNfdXNlcl9wYXNzd29yZA=="
```

### Example 6: Custom Service URLs

```yaml
bcce-is:
  tas:
    baseURL: "http://custom-cms.example.com:6070/cms/v1"

  fsRest:
    baseUrl: "http://custom-fsrest.example.com:8080/ForesightREST"
```

### Example 7: Enable Autoscaling

```yaml
bcce-is:
  autoscaling:
    enabled: true
    minReplicas: 2
    maxReplicas: 8
    targetCPUUtilizationPercentage: 70
    targetMemoryUtilizationPercentage: 80

  resources:
    requests:
      cpu: "500m"
      memory: "1024Mi"
```

### Example 8: Use Shared Secrets

```yaml
bcce-is:
  secrets:
    log4j2:
      create: false
      existingSecret: "common-log4j2"

    customized:
      create: false
      existingSecret: "common-customized"
```

### Example 9: Configure Features

```yaml
bcce-is:
  features:
    tasAuditLogEnable: "true"
    tasNRLogEnable: "true"
    useCachedJmsProducer: "false"
    rfc9112Compliant: "true"
    tempFileCleanupEnable: "true"
    tempFileCleanupIntervalDays: "7"
```

### Example 10: Complete Override in values.yaml

```yaml
# In your custom values file or bcce/values.yaml
bcce-is:
  enabled: true
  replicaCount: 2

  global:
    imageTag: "<IMAGE_TAG>"
    imageRegistry: "myregistry.azurecr.io"
    namespace: "production"
    externalAccess:
      enabled: true
      services:
        bcceIs:
          enabled: true
          nodePort: 32012

  database:
    url: "jdbc:mysql://prod-mysql:3306/bcce_is?useSSL=true"
    username: "is_prod"
    password: "cHJvZF9pc19wYXNzd29yZA=="

  gateway:
    prefix: "AX.BCCE"
    installationName: "BCCE-PRODUCTION"

  # Both derive from a sibling Service's name when left blank, which is what a
  # production install wants — but from DIFFERENT siblings. tas derives from
  # bcce-cms (AuditSafe really was folded into CMS by the 1.8.0 consolidation);
  # fsRest derives from the fsrest subchart, which was NOT (TCMCE-438 corrected
  # this example, which previously claimed both landed on CMS).
  tas:
    baseURL: ""      # -> {instance}-bcce-cms...:6070/cms/v1

  fsRest:
    baseUrl: ""      # -> {instance}-fsrest...:8080/ForesightREST

  resources:
    limits:
      cpu: "2000m"
      memory: "4Gi"
    requests:
      cpu: "1000m"
      memory: "2Gi"

  autoscaling:
    enabled: true
    minReplicas: 2
    maxReplicas: 6

  schemaInit:
    enabled: true
    timeout: 900
```

## Notes

1. **Image Tag Priority**: The image tag resolution follows this priority:
   - Local `image.tag` (highest priority)
   - Global `global.imageTag`
   - `Chart.AppVersion` (fallback)

2. **Registry Secret Creation**: When `global.imageCredentials.create` is `true` in the base chart, the subchart should set `imageCredentials.create: false` to avoid creating duplicate secrets.

3. **Service Type Switching**: The service automatically switches to `NodePort` type when:
   - `global.externalAccess.enabled` is `true`, AND
   - `global.externalAccess.services.bcceIs.enabled` is `true`

4. **Dynamic Service Names**: Service names are generated dynamically from `{instance}`,
   which is `global.instanceName` falling back to the release name. The two differ in
   CP mode, where the orchestrator sets a release name that is not the instance name:
   - IS service: `{instance}-bcce-is`
   - AUS service reference: now internal to `bcce-cms` (AUS was merged into CMS)
   - CMS service reference: `{instance}-bcce-cms.{{ namespace }}.svc.cluster.local`
   - CMS TAS reference: `{instance}-bcce-cms.{{ namespace }}.svc.cluster.local:6070/cms/v1`

5. **Schema Validation**: The IS chart includes schema validation using an init container that ensures the database schema exists before the IS service starts. This prevents startup failures due to missing database tables.

6. **Health Check Delays**: IS has relatively long initial delays (180 seconds) for both liveness and readiness probes because the service takes time to initialize message processing pipelines. Adjust these based on your deployment environment.

7. **Dependent Services**: IS depends on:
   - **bcce-cms**: ConfigStore Management Server and Authentication (required)
   - **bcce-cms**: TAS audit endpoint (auto-configured; no separate AuditSafe service required)
   - **Database**: MySQL/Oracle/SQL Server (required)
   - The chart includes init containers to wait for these dependencies before starting

8. **Service Groups**: IS belongs to the "Runtime Services" group and will only be deployed after all "Configuration Services" (AUS, CMS, DS) are healthy.

9. **Shared Secrets**: Multiple secrets can be shared across BCCE services:
   - `log4j2`: Logging configuration
   - `customized`: Custom properties
   - `encryptionKey`: Encryption keys
   - Set `create: false` and provide `existingSecret` to use shared secrets

10. **Multi-tenant Deployments**: Use different release names for multiple IS instances:
    ```bash
    helm install tenant1 bcce/ --set bcce-is.enabled=true
    helm install tenant2 bcce/ --set bcce-is.enabled=true
    ```
    Each will have unique service names: `tenant1-bcce-is`, `tenant2-bcce-is`

11. **Security Context**: The chart runs as non-root user (UID 1100, GID 2000, FSGroup 2000) by default with security best practices applied. That triple is the `bcce-is` image's own identity (`groupadd bcceGroup --gid 2000`, `useradd bcceUser --uid 1100 --gid 2000`), and therefore the ownership of the store IS shares with `bcce-ps` and `fsrest` — override all three together or not at all. `fsGroupChangePolicy` defaults to `OnRootMismatch`; leaving it at Kubernetes' `Always` makes the kubelet recursively chown the entire store on every pod start. Adjust `podSecurityContext` and `securityContext` if your environment requires different settings.

12. **Volume Mounts**: All secrets are mounted as read-only volumes. The paths are configurable under `volumeMounts` and referenced by the application through environment variables.

13. **RBAC**: The chart creates a ServiceAccount, Role, and RoleBinding with least-privilege access. It has permissions to read ConfigMaps, Secrets, Pods, Services, and Jobs within its namespace.

14. **Features Configuration**:
    - `tasAuditLogEnable`: Post audit entries to CMS (`true`) or write them to BC_TRANSACTIONS/BC_MESSAGES (`false`). Blank = derived: `true` for elasticsearch/opensearch, `false` for rdbms (BCCE-6370)
    - `tasNRLogEnable`: Same for non-repudiation entries. Blank = derived: `false` in every mode
    - `useCachedJmsProducer`: Use cached JMS producer for performance
    - `rfc9112Compliant`: Enable RFC 9112 compliance
    - `tempFileCleanupEnable`: Enable temporary file cleanup
    - `tempFileCleanupIntervalDays`: Cleanup interval in days

15. **Role and Purpose**:
    - **bcce-is** is the Interior Server component
    - Handles EDI document processing, message routing, and business process execution
    - Processes trading partner communications and manages message transformations
    - Critical for BCCE message processing operations - should be highly available in production

16. **FsRest Integration**: IS integrates with ForesightREST for additional processing capabilities. Configure the baseUrl and retry settings based on your FsRest deployment.

17. **Gateway Configuration**: The gateway prefix and installation name are used for message processing identification and routing within the BCCE platform.

18. **Autoscaling**: When enabling HPA, ensure:
    - Metrics server is installed in your cluster
    - Resource requests are properly configured
    - Database and dependent services can handle increased load from scaled pods
    - Consider message processing throughput when configuring scaling thresholds</content>
<parameter name="filePath">c:\Users\ssuryan\codebcce\bccehelm\bcce-is\OVERRIDABLE_VALUES.md