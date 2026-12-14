# Overridable Values - BCCE Gateway Server Helm Chart

This document lists all values that can be overridden when installing or upgrading the bcce-gs Helm chart.

## Usage

Override values using `-f` flag or `--set` option:

```bash
# Using a values file
helm install bcce-gs ./bcce-gs -f my-values.yaml

# Using --set options
helm install bcce-gs ./bcce-gs \
  --set image.repository=10.233.7.219:443/bcce-gs \
  --set image.tag=1.7.0.009 \
  --set deployment.useStatefulSet=true
```

## Global Configuration

### `global.namespace`
- **Type**: string
- **Default**: "" (uses release namespace)
- **Description**: Kubernetes namespace for all resources

```yaml
global:
  namespace: "bcce-production"
```

### `global.instanceName`
- **Type**: string
- **Default**: ""
- **Description**: Instance identifier for multi-instance deployments
- **Pattern**: `^([a-z0-9]([-a-z0-9]*[a-z0-9])?)?$`

```yaml
global:
  instanceName: "production-gateway"
```

### `global.labels`
- **Type**: object
- **Default**: {}
- **Description**: Additional labels for all resources

```yaml
global:
  labels:
    environment: production
    team: integration
```

### `global.annotations`
- **Type**: object
- **Default**: {}
- **Description**: Additional annotations for all resources

```yaml
global:
  annotations:
    owner: "team@example.com"
    jira-ticket: "BCCE-1234"
```

### `global.imageTag`
- **Type**: string
- **Default**: ""
- **Description**: Global image tag (overridden by image.tag)

```yaml
global:
  imageTag: "1.7.0.009"
```

## Deployment Mode

### `deployment.useStatefulSet`
- **Type**: boolean
- **Default**: false
- **Description**: Deploy as StatefulSet (true) or Deployment (false)
- **Required**: Yes

```yaml
deployment:
  useStatefulSet: false  # Standard Deployment
  # OR
  useStatefulSet: true   # StatefulSet with DDTP
```

## Container Image

### `image.repository`
- **Type**: string
- **Default**: ""
- **Description**: Docker image repository (REQUIRED)
- **Example**: `10.233.7.219:443/bcce-gs`

```yaml
image:
  repository: "10.233.7.219:443/bcce-gs"
```

### `image.tag`
- **Type**: string
- **Default**: "" (uses Chart.AppVersion)
- **Description**: Image version

```yaml
image:
  tag: "1.7.0.009"
```

### `image.pullPolicy`
- **Type**: string
- **Default**: `IfNotPresent`
- **Options**: `IfNotPresent`, `Always`, `Never`
- **Description**: Kubernetes image pull policy

```yaml
image:
  pullPolicy: "Always"
```

### `image.pullSecrets`
- **Type**: array
- **Default**: []
- **Description**: Pre-existing image pull secrets

```yaml
image:
  pullSecrets:
  - name: harbor-credentials
```

## Image Credentials

### `imageCredentials.create`
- **Type**: boolean
- **Default**: false
- **Description**: Auto-create image pull secret

### `imageCredentials.registry`
- **Type**: string
- **Description**: Docker registry URL (required if create=true)

### `imageCredentials.username`
- **Type**: string
- **Description**: Registry username (required if create=true)

### `imageCredentials.password`
- **Type**: string
- **Description**: Registry password (required if create=true)

```yaml
imageCredentials:
  create: true
  registry: "10.233.7.219:443"
  username: "admin"
  password: "Harbor123!"
  email: "admin@example.com"
```

## Gateway Configuration

### `gateway.installation.prefix`
- **Type**: string
- **Default**: `AX.BCCE`
- **Description**: Installation prefix (REQUIRED)

### `gateway.installation.name`
- **Type**: string
- **Default**: `BCCE-CONTAINER`
- **Description**: Installation name (REQUIRED)

```yaml
gateway:
  installation:
    prefix: "AX.BCCE"
    name: "BCCE-CONTAINER"
```

### `gateway.binding.mgmtPort`
- **Type**: integer
- **Default**: 6700
- **Description**: Management port
- **Range**: 1-65535

### `gateway.binding.ddtpPort`
- **Type**: integer
- **Default**: 12000
- **Description**: DDTP port (StatefulSet mode)
- **Range**: 1-65535

```yaml
gateway:
  binding:
    mgmtPort: 6700
    ddtpPort: 12000
```

### `gateway.services`
- **Type**: string
- **Default**: `HTTP,HTTPS,HTTPS-CA`
- **Description**: Enabled gateway services

```yaml
gateway:
  services: "HTTP,HTTPS,HTTPS-CA"
```

### `gateway.ddtp.externalUrl`
- **Type**: string
- **Default**: ""
- **Description**: External DDTP URL (REQUIRED for StatefulSet mode)
- **Example**: `http://10.233.7.219:30080/ddtp`

```yaml
gateway:
  ddtp:
    externalUrl: "http://10.233.7.219:30080/ddtp"
```

### `gateway.intercomp.installation.prefix`
- **Type**: string
- **Description**: Inter-component installation prefix (REQUIRED for StatefulSet)

### `gateway.intercomp.installation.name`
- **Type**: string
- **Description**: Inter-component installation name (REQUIRED for StatefulSet)

### `gateway.intercomp.jms.jndi.url`
- **Type**: string
- **Description**: JNDI URL (REQUIRED for StatefulSet)
- **Example**: `tcp://ems-server:7222`

### `gateway.intercomp.jms.jndi.cf`
- **Type**: string
- **Description**: JNDI connection factory name

### `gateway.intercomp.jms.jndi.user`
- **Type**: string
- **Description**: JNDI username

### `gateway.intercomp.jms.jndi.password`
- **Type**: string
- **Description**: JNDI password

```yaml
gateway:
  intercomp:
    installation:
      prefix: "AX.BCCE"
      name: "BCCE-DDTP"
    jms:
      jndi:
        url: "tcp://ems-server:7222"
        cf: "ConnFactory"
        user: "admin"
        password: "password"
      qcf: "QueueConnFactory"
      tcf: "TopicConnFactory"
      user: "admin"
      password: "password"
      reconnect:
        duration: "300"
      secure: "false"
      verify:
        host: "false"
      expected:
        hostname: "ems.example.com"
      strongCipherOnly: "false"
      useTrace: "false"
```

## Service Configuration

### `service.type`
- **Type**: string
- **Default**: `NodePort`
- **Options**: `ClusterIP`, `NodePort`, `LoadBalancer`
- **Description**: Kubernetes service type

### `service.ports.http`
- **Type**: integer
- **Default**: 6700
- **Description**: HTTP service port

### `service.ports.https`
- **Type**: integer
- **Default**: 6701
- **Description**: HTTPS service port

### `service.ports.httpsCA`
- **Type**: integer
- **Default**: 6702
- **Description**: HTTPS-CA service port

### `service.nodePorts.http`
- **Type**: integer
- **Default**: 30700
- **Description**: HTTP NodePort (when type=NodePort)

### `service.nodePorts.https`
- **Type**: integer
- **Default**: 30701
- **Description**: HTTPS NodePort (when type=NodePort)

### `service.nodePorts.httpsCA`
- **Type**: integer
- **Default**: 30702
- **Description**: HTTPS-CA NodePort (when type=NodePort)

```yaml
service:
  type: "NodePort"
  ports:
    http: 6700
    https: 6701
    httpsCA: 6702
  nodePorts:
    http: 30700
    https: 30701
    httpsCA: 30702
```

## Replica Count

### `replicaCount`
- **Type**: integer
- **Default**: 1
- **Description**: Number of replicas

```yaml
replicaCount: 3
```

## Envoy Configuration (StatefulSet Mode Only)

### `envoy.enabled`
- **Type**: boolean
- **Default**: true
- **Description**: Enable Envoy proxy

### `envoy.replicaCount`
- **Type**: integer
- **Default**: 1
- **Description**: Number of Envoy proxy replicas

### `envoy.image.repository`
- **Type**: string
- **Default**: `envoyproxy/envoy`
- **Description**: Envoy image repository

### `envoy.image.tag`
- **Type**: string
- **Default**: `v1.28-latest`
- **Description**: Envoy image tag

### `envoy.image.pullPolicy`
- **Type**: string
- **Default**: `IfNotPresent`

### `envoy.service.type`
- **Type**: string
- **Default**: `NodePort`
- **Options**: `ClusterIP`, `NodePort`, `LoadBalancer`

### `envoy.service.ports.ddtp`
- **Type**: integer
- **Default**: 32007
- **Description**: DDTP proxy service port

### `envoy.service.ports.admin`
- **Type**: integer
- **Default**: 9901
- **Description**: Envoy admin service port

### `envoy.service.nodePorts.ddtp`
- **Type**: integer
- **Default**: 32007
- **Description**: DDTP proxy NodePort

### `envoy.tls.create`
- **Type**: boolean
- **Default**: false
- **Description**: Create Envoy TLS secret from files

### `envoy.tls.certificatePath`
- **Type**: string
- **Default**: `config/envoy-cert.pem`
- **Description**: Path to Envoy certificate file

### `envoy.tls.privateKeyPath`
- **Type**: string
- **Default**: `config/envoy-key.pem`
- **Description**: Path to Envoy private key file

### `envoy.resources`
- **Type**: object
- **Description**: Envoy resource requests and limits

```yaml
envoy:
  enabled: true
  replicaCount: 1
  image:
    repository: "envoyproxy/envoy"
    tag: "v1.28-latest"
  service:
    type: "NodePort"
    ports:
      ddtp: 32007
      admin: 9901
    nodePorts:
      ddtp: 32007
  tls:
    create: false
  resources:
    requests:
      memory: "128Mi"
      cpu: "100m"
    limits:
      memory: "256Mi"
      cpu: "200m"
```

## File Paths

<!-- BCCE-4941 (N5, R7.1): paths.log4j2Dir / paths.log4j2 documented here are RETIRED. They
     drove the container mount, the secret_path env and the configurationFile env as two
     independently-settable values that agreed only by coincidence — see the Logging
     Configuration section below for the replacement, secrets.log4j2.mountPath + .key.
     Setting either key now fails the render naming that replacement. Deleted rather than
     left describing a key that no longer exists, which is exactly how bcce-is's own
     OVERRIDABLE_VALUES.md came to document a configFile key that never existed in the
     first place (§0.1's D3a) — a stale doc section surviving the key it describes is a
     repeat of a defect this ticket already found once, not a new risk class. -->

### `paths.customizedDir`
- **Type**: string
- **Default**: `/usr/bcce-gs/customized`
- **Description**: Customized properties directory

### `paths.customized`
- **Type**: string
- **Default**: `/usr/bcce-gs/customized/customized.properties`
- **Description**: Customized properties file path

### `paths.encryptionKeyDir`
- **Type**: string
- **Default**: `/usr/bcce-gs/key`
- **Description**: Encryption key directory

### `paths.encryptionKey`
- **Type**: string
- **Default**: `/usr/bcce-gs/key/encryption_key.properties`
- **Description**: Encryption key file path

### `paths.gsConfigDir`
- **Type**: string
- **Default**: `/usr/bcce-gs/gsconfig`
- **Description**: Gateway Server config directory

### `paths.webengineRoot`
- **Type**: string
- **Default**: `/usr/bcce-gs/webengine`
- **Description**: Web engine root directory

### `paths.homeDir`
- **Type**: string
- **Default**: `/usr/bcce-gs`
- **Description**: Gateway Server home directory

### `paths.javaTmpDir`
- **Type**: string
- **Default**: `/tmp/`
- **Description**: Java temporary directory

```yaml
paths:
  # log4j2Dir / log4j2 REMOVED (BCCE-4941 / R7.1) — see secrets.log4j2.mountPath below.
  customizedDir: /usr/bcce-gs/customized
  customized: /usr/bcce-gs/customized/customized.properties
  encryptionKeyDir: /usr/bcce-gs/key
  encryptionKey: /usr/bcce-gs/key/encryption_key.properties
  gsConfigDir: /usr/bcce-gs/gsconfig
  webengineRoot: /usr/bcce-gs/webengine
  homeDir: /usr/bcce-gs
  javaTmpDir: /tmp/
```

## ConfigStore Configuration

### `configStore.disableCacheForQA`
- **Type**: string
- **Default**: `false`
- **Options**: `true`, `false`
- **Description**: Disable ConfigStore cache for QA automation

```yaml
configStore:
  disableCacheForQA: "false"
```

## Secrets Configuration

### `secrets.log4j2.create`
- **Type**: boolean
- **Default**: true

### `secrets.log4j2.configFile`
- **Type**: string
- **Default**: `config/log4j2.xml`
- **Description**: BCCE-4941 (R6): renamed from `filePath`, converging on the same leaf
  name the other six log4j services use. Chart-relative path, or (via `--set-file`)
  literal file content.

### `secrets.log4j2.key`
- **Type**: string
- **Default**: `log4j2.xml`
- **Description**: BCCE-4941 (R6/R7.1): new. The Secret's own data key.

### `secrets.log4j2.mountPath`
- **Type**: string
- **Default**: `/usr/bcce-gs/log4j`
- **Description**: BCCE-4941 (R7.1): new. The ONE authoritative path, now shared by the
  container mount, the `secret_path` env, and the `log4j2.configurationFile` env — see
  the Logging Configuration section below. Replaces the retired `paths.log4j2Dir` /
  `paths.log4j2`.

### `secrets.log4j2.existingSecret`
- **Type**: string
- **Default**: ""

### `secrets.customized.create`
- **Type**: boolean
- **Default**: true

### `secrets.customized.filePath`
- **Type**: string
- **Default**: `config/customized.properties`

### `secrets.customized.existingSecret`
- **Type**: string
- **Default**: ""

### `secrets.encryptionKey.create`
- **Type**: boolean
- **Default**: true

### `secrets.encryptionKey.filePath`
- **Type**: string
- **Default**: `config/encryption_key.properties`

### `secrets.encryptionKey.existingSecret`
- **Type**: string
- **Default**: ""

### `secrets.credentials.create`
- **Type**: boolean
- **Default**: false

### `secrets.credentials.filePath`
- **Type**: string
- **Default**: `config/credentials.properties`

### `secrets.credentials.existingSecret`
- **Type**: string
- **Default**: ""

### `secrets.certificate.create`
- **Type**: boolean
- **Default**: false

### `secrets.certificate.filePath`
- **Type**: string
- **Default**: `config/certificate.pem`

### `secrets.certificate.existingSecret`
- **Type**: string
- **Default**: ""

### `secrets.privateKey.create`
- **Type**: boolean
- **Default**: false

### `secrets.privateKey.filePath`
- **Type**: string
- **Default**: `config/privatekey.pem`

### `secrets.privateKey.existingSecret`
- **Type**: string
- **Default**: ""

### `secrets.hostKey.create`
- **Type**: boolean
- **Default**: false

### `secrets.hostKey.filePath`
- **Type**: string
- **Default**: `config/hostkey.pem`

### `secrets.hostKey.existingSecret`
- **Type**: string
- **Default**: ""

```yaml
secrets:
  log4j2:
    create: true
    configFile: "config/log4j2.xml"  # was filePath (BCCE-4941 / R6)
    key: "log4j2.xml"                # new (BCCE-4941 / R6)
    mountPath: "/usr/bcce-gs/log4j"  # new (BCCE-4941 / R7.1)
    existingSecret: ""
  customized:
    create: true
    filePath: "config/customized.properties"
    existingSecret: ""
  encryptionKey:
    create: true
    filePath: "config/encryption_key.properties"
    existingSecret: ""
  credentials:
    create: false
    filePath: "config/credentials.properties"
    existingSecret: ""
  certificate:
    create: false
    filePath: "config/certificate.pem"
    existingSecret: ""
  privateKey:
    create: false
    filePath: "config/privatekey.pem"
    existingSecret: ""
  hostKey:
    create: false
    filePath: "config/hostkey.pem"
    existingSecret: ""
```

## Resource Limits

### `resources.requests.memory`
- **Type**: string
- **Default**: `2Gi`
- **Description**: Memory request

### `resources.requests.cpu`
- **Type**: string
- **Default**: `1000m`
- **Description**: CPU request

### `resources.limits.memory`
- **Type**: string
- **Default**: `4Gi`
- **Description**: Memory limit

### `resources.limits.cpu`
- **Type**: string
- **Default**: `2000m`
- **Description**: CPU limit

```yaml
resources:
  requests:
    memory: "2Gi"
    cpu: "1000m"
  limits:
    memory: "4Gi"
    cpu: "2000m"
```

## Java and Timezone

### `javaOpts`
- **Type**: string
- **Default**: ""
- **Description**: JVM options
- **Example**: `-Xmx2g -Xms1g`

### `timeZone`
- **Type**: string
- **Default**: ""
- **Description**: Container timezone
- **Example**: `America/New_York`

```yaml
javaOpts: "-Xmx2g -Xms1g"
timeZone: "America/New_York"
```

## Logging Configuration

BCCE-4941: two log-level switches, settable globally (reaching all eight services) or
per-service (this chart wins when set). Both ship as an empty string, not a literal
"INFO"/"ERROR" — a literal default would break precedence detection (see values.yaml).

### `logging.rootLevel`
- **Type**: string
- **Default**: "" (effective default: INFO — fixes a prior defect where this chart
  shipped `DEBUG`, the one service already globally verbose by accident)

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
helm upgrade bcce bcce --set bcce-gs.logging.rootLevel=DEBUG   # this service only
helm upgrade bcce bcce --set global.logging.rootLevel=DEBUG    # every service
```

## Health Checks

### `readinessProbe.tcpSocket.port`
- **Type**: integer
- **Default**: 6700

### `readinessProbe.initialDelaySeconds`
- **Type**: integer
- **Default**: 60

### `readinessProbe.periodSeconds`
- **Type**: integer
- **Default**: 10

### `livenessProbe.tcpSocket.port`
- **Type**: integer
- **Default**: 6700

### `livenessProbe.initialDelaySeconds`
- **Type**: integer
- **Default**: 60

### `livenessProbe.periodSeconds`
- **Type**: integer
- **Default**: 60

```yaml
readinessProbe:
  tcpSocket:
    port: 6700
  initialDelaySeconds: 60
  periodSeconds: 10

livenessProbe:
  tcpSocket:
    port: 6700
  initialDelaySeconds: 60
  periodSeconds: 60
```

## Security Context

### `podSecurityContext`
- **Type**: object
- **Default**: runAsNonRoot: true, runAsUser: 1100, runAsGroup: 2000, fsGroup: 2000, seccompProfile.type: RuntimeDefault

### `securityContext`
- **Type**: object
- **Default**: allowPrivilegeEscalation: false, capabilities.drop: [ALL], readOnlyRootFilesystem: false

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

Both blocks were `{}` until BCCE-6027 (S-19), which closed BCCE-5928: `bcce-gs` was the
only workload in the fleet with no securityContext at either level, in both install
modes. Because `deployment.yaml` gates each block on truthiness, an empty map rendered
*nothing* rather than an empty stanza, so the pod took the node's defaults.

`1100:2000` is `GS/Dockerfile`'s own identity (`groupadd bcceGroup --gid 2000`,
`useradd bcceUser --uid 1100 --gid 2000`, `USER bcceUser`), matching `bcce-is`, `bcce-ps`,
`bcce-cms` and `bcce-cas` — not a value chosen for this chart. An earlier revision of
this page documented `runAsUser: 1000` / `fsGroup: 1000`, which is no image's identity,
and `readOnlyRootFilesystem: true`, which would break GS: it writes to its filesystem at
runtime, and the whole fleet is deliberately `false`.

`fsGroup` is not inert despite this chart having no data volume: the kubelet applies it
to secret/configMap/projected volumes, and this pod mounts four secrets (log4j2, certs,
customized, encryption-key). No `fsGroupChangePolicy` is set — that exists to avoid a
recursive chown of a large store, and these are a few KiB of tmpfs.

## Service Account

### `serviceAccount.create`
- **Type**: boolean
- **Default**: true

### `serviceAccount.annotations`
- **Type**: object
- **Default**: {}

### `serviceAccount.name`
- **Type**: string
- **Default**: "" (uses default naming)

```yaml
serviceAccount:
  create: true
  annotations:
    description: "BCCE Gateway Server service account"
  name: "bcce-gs-custom"
```

## RBAC

### `rbac.create`
- **Type**: boolean
- **Default**: true

```yaml
rbac:
  create: true
```

## Node Selection

### `nodeSelector`
- **Type**: object
- **Default**: {}
- **Description**: Node labels for pod scheduling

### `tolerations`
- **Type**: array
- **Default**: []
- **Description**: Pod tolerations

### `affinity`
- **Type**: object
- **Default**: {}
- **Description**: Pod affinity rules

```yaml
nodeSelector:
  kubernetes.io/hostname: worker-1

tolerations:
- key: dedicated
  operator: Equal
  value: gateway-servers
  effect: NoSchedule

affinity:
  podAntiAffinity:
    preferredDuringSchedulingIgnoredDuringExecution:
    - weight: 100
      podAffinityTerm:
        labelSelector:
          matchExpressions:
          - key: app.kubernetes.io/name
            operator: In
            values:
            - bcce-gs
        topologyKey: kubernetes.io/hostname
```

## Complete Example

```yaml
# Standard Deployment Mode
deployment:
  useStatefulSet: false

image:
  repository: "10.233.7.219:443/bcce-gs"
  tag: "1.7.0.009"
  pullPolicy: IfNotPresent

gateway:
  installation:
    prefix: "AX.BCCE"
    name: "BCCE-CONTAINER"
  binding:
    mgmtPort: 6700
  services: "HTTP,HTTPS,HTTPS-CA"

service:
  type: NodePort
  ports:
    http: 6700
  nodePorts:
    http: 30700

resources:
  requests:
    memory: "2Gi"
    cpu: "1000m"
  limits:
    memory: "4Gi"
    cpu: "2000m"

javaOpts: "-Xmx2g -Xms1g"
```

```yaml
# StatefulSet with DDTP Mode
deployment:
  useStatefulSet: true

image:
  repository: "10.233.7.219:443/bcce-gs"
  tag: "1.7.0.009"

gateway:
  installation:
    prefix: "AX.BCCE"
    name: "BCCE-CONTAINER"
  binding:
    mgmtPort: 6700
    ddtpPort: 12000
  ddtp:
    externalUrl: "http://10.233.7.219:30080/ddtp"
  intercomp:
    installation:
      prefix: "AX.BCCE"
      name: "BCCE-DDTP"
    jms:
      jndi:
        url: "tcp://ems-server:7222"
        cf: "ConnFactory"

replicaCount: 2

resources:
  requests:
    memory: "2Gi"
    cpu: "1000m"
  limits:
    memory: "4Gi"
    cpu: "2000m"
```
