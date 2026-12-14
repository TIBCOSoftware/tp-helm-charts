# fsrest Chart - Overridable Values

This document lists all values that can be overridden from the base `bcce`
umbrella chart when deploying the `fsrest` (ForesightREST API Service)
subchart.

## Overview

The `fsrest` chart can be deployed standalone or as part of the `bcce` umbrella
chart. When deployed via the umbrella chart, values are overridden in the base
chart's `values.yaml` under the `fsrest:` section. fsrest ships **disabled by
default** (`fsrest.enabled: false`); enable it explicitly.

## Currently Configured Overrides

These values are currently set in the base `bcce` chart's `values.yaml` under
`fsrest:`:

### Deployment Control
- `enabled: false` - Deploy the fsrest service (disabled by default, EDI-only)
- `replicaCount: 1` - Number of fsrest pod replicas

### Image Configuration
- `image.registry: ""` - Registry (inherits `global.imageRegistry`)
- `image.repository: "fsrest"` - Image repository
- `image.tag: "1.2.0"` - Image tag, pinned to the fsrest appVersion
  (independent of the BCCE core `imageTag` anchor)
- `image.pullPolicy: Always` - Image pull policy

### ForesightREST Configuration
- `fsrest.host: "fsrest"` - Server host label
- `fsrest.port: 8080` - Container port
- `fsrest.logLevel: ""` - FSRest raw log level escape hatch (BCCE-4941, R5.1 — see §4a
  below for the four-tier precedence and the vendor-confirmed 0-5 mapping; shipped empty,
  effective default `"1"`)
- ~~`fsrest.ediMountPath`~~ / ~~`fsrest.dirs.*`~~ - **REMOVED (BCCE-6027 / S-6)**, and
  rejected at render time. The EDI mount is the fixed `/mnt/bcce/fsrest-data`, identical
  to bcce-is's mount for the same store, and the five `FSREST_*DIR` keys are fixed
  sub-directories of it
- `fsrest.callbacks.*: ""` - Callback endpoints (blank = derive in-cluster defaults)

### Dependent Service Coordinates
- `cms.serviceName: "bcce-cms"` / `cms.port: 6070` - CMS callback target (all callbacks including message-post)

### Service Configuration
- `service.type: ClusterIP` - Service type (auto-switches to NodePort on external access)
- `service.port: 8080` / `service.targetPort: 8080` - Service / container port
- `service.externalAccess.enabled: false` - Expose the legacy fixed NodePort
- `service.externalAccess.nodePort: 30100` - NodePort when external access enabled

### Storage — GLOBAL ONLY, this chart has no `storage` values
- ~~`storage.*`~~ - **REMOVED IN FULL (BCCE-6027 / P3-T1)**, and rejected at render time. The
  EDI store is SHARED with bcce-is, which owns and creates the claim, so a value set on this
  (referencing) side could only ever point the reference somewhere the owner did not — measured,
  `--set fsrest.storage.edi.existingClaimName=X` gave fsrest that claim while bcce-is went on
  creating and mounting the real one, at exit 0. This completes the retirement that
  ~~`storage.mountPath`~~ (S-6) and ~~`storage.pvc.*`~~ (S-13) began
- `global.storage.mode: ""` - `hostPath` | `pvc` (blank = install-mode default)
- `global.storage.edi.enabled: true` - Must stay `true` while fsrest is enabled; `false` (no EDI store) refuses `fsrest.enabled: true`
- `global.storage.edi.hostPath.path: ""` - Node-local dir for the shared EDI store (hostPath
  mode); the same store bcce-is mounts as `data-secondary`, so one key moves both consumers
- `global.storage.edi.pvc.existingClaimName: ""` - Reuse a pre-provisioned **RWX** claim for the
  shared EDI store — the EFS / Azure Files / GKE path
- `global.storage.edi.pvc.storageClass: ""` / `size` / `accessModes` - Shape of the shared EDI PVC,
  which **bcce-is** creates
- The container **mount path** is not on this list and never becomes a knob: it is the hardcoded
  `/mnt/bcce/fsrest-data`, identical to bcce-is's, because bcce-is hands fsrest absolute
  canonical paths resolved in its own filesystem (S-6)

### Init Containers
- `initContainers.waitForCms.enabled: true` - Wait for bcce-cms
- `global.storage.preflight.enabled: true` - Storage preflight on the EDI store
  (global tier only; there is deliberately no `fsrest.storage.preflight.*` spelling)

## All Available Values

Complete list of all values that can be overridden, organized by category.

### 1. Deployment Control

```yaml
fsrest:
  enabled: false
  replicaCount: 1
  nameOverride: ""
  fullnameOverride: ""
  namespace: ""
```

### 2. Image Configuration

```yaml
fsrest:
  image:
    registry: ""            # inherits global.imageRegistry
    repository: "fsrest"
    tag: "1.2.0"            # pin the specific fsrest build, e.g. 1.2.0.123
    pullPolicy: Always
    pullSecrets: []
```

### 3. Image Registry Credentials

```yaml
fsrest:
  registryCredentials:
    create: false
    secretName: ""
    existingSecret: ""
    registry: "<REGISTRY_URL>"
    username: "myuser"
    password: "<PASSWORD>"
    email: "<EMAIL>"
```

### 4. ForesightREST Server

```yaml
fsrest:
  fsrest:
    host: "fsrest"
    port: 8080
    logLevel: ""             # BCCE-4941 (R5.1): RAW escape hatch, see §4a below. Shipped
                              # empty, not "1" — see the values.yaml comment for why.
    # ediMountPath and dirs.* REMOVED (BCCE-6027 / S-6) — the EDI mount is the fixed
    # /mnt/bcce/fsrest-data and the five FSREST_*DIR keys are fixed sub-dirs of it
    callbacks:              # blank = derive in-cluster defaults
      valCallbackAddr: ""
      transCallbackAddr: ""
      fileRequestCallbackAddr: ""
      messagePostAddr: ""
```

### 4a. Logging — four-tier precedence (BCCE-4941, R5.1/§3.3)

Unlike the other seven services, fsrest's log level is a vendor-defined NUMBER
(`FSREST_LOGLEVEL`), not a log4j2/log4js level name. Four explicit tiers, highest
precedence first:

| # | Source | Meaning |
|---|---|---|
| 1 | `fsrest.fsrest.logLevel` | Raw numeric, used AS-IS, never translated. **Wins over everything.** |
| 2 | `fsrest.logging.rootLevel` | Named level, translated via the vendor map below |
| 3 | `global.logging.rootLevel` | Named level, translated via the vendor map below |
| 4 | *(nothing set anywhere)* | `"1"` — today's unchanged default (Warnings) |

**Why the raw tier is retained, not retired or aliased (R5.1):** it is a working,
documented key, unlike every key R6 retires elsewhere — and the numeric mapping below,
while now confirmed against vendor documentation, is the operator's only recourse if a
future translation turns out to be wrong for their install.

```yaml
fsrest:
  logging:
    rootLevel: ""        # effective default: INFO (translated below)
    frameworkLevel: ""   # documented no-op -- read nowhere in fsrest (AC4)

global:
  logging:
    rootLevel: ""
    frameworkLevel: ""
```

**AUTHORITATIVE MAPPING** (TIBCO Foresight® REST API User Guide,
`TIB_fs-restapi_1.2.0_user-guide.pdf`, p.70, "LogLevel"):

| Level name | fsrest value | Vendor meaning |
|---|---|---|
| ERROR, FATAL | `0` | Errors |
| WARN | `1` | Warnings *(fsrest's own unchanged default)* |
| *(not reachable from a level name — use tier 1 directly)* | `2` | Recommendations |
| INFO | `3` | Informational |
| *(not reachable from a level name — use tier 1 directly)* | `4` | *(undefined)* |
| DEBUG, TRACE, ALL | `5` | Debug |

**There is no level that MEANS off.** `0` means *Errors*, which still logs — it is not a
silence state. Setting `global.logging.rootLevel` or `fsrest.logging.rootLevel` to `OFF`
therefore **clamps fsrest to `0`** (Errors, its own floor) rather than failing the render —
the same "nearest rung fsrest can manage" rule already governs the loud end of this map
(`TRACE`/`ALL` both clamp to `5`, the loudest rung fsrest has), so this is that same rule
applied at the quiet end, not an exception to it. Not silent in practice: the umbrella's
`NOTES.txt` (R9) shows the resolved level per service, so an operator who set the global
switch to `OFF` sees fsrest sitting at `0` alongside seven services at `OFF`, at install
time. If you need the *exact* vendor value `2` (Recommendations) or `4` (undefined), set
`fsrest.fsrest.logLevel` directly — those two, like `OFF`, have no log4j-vocabulary
counterpart to translate from.

**Quote `OFF`, if you ever write it.** A bare, unquoted `OFF` in a YAML values file is
parsed as the YAML 1.1 boolean `false` by Helm's own loader, which this key's string-typed
schema then rejects outright ("got boolean, want string") before the chart ever sees the
string you meant. Write `rootLevel: "OFF"` (quoted) to get the clamp described above;
`--set`/`--set-string` on the CLI do not have this quirk.

```bash
helm upgrade bcce bcce --set fsrest.fsrest.logLevel=3            # raw escape hatch
helm upgrade bcce bcce --set global.logging.rootLevel=DEBUG      # translated, every service
```

**The number is a verbosity threshold, not a severity (BCCE-6563).** The user guide calls
`0` *Errors*, but in the FsREST code level 0 is `FSParams.LOGLEVEL0_ALWAYS`: a message prints
when its own call level is at or below this setting, and the "always" messages at level 0
include informational ones (the engine banner) as well as errors. So the number decides
**how much** FsREST prints. The **severity** shown for each line comes from the image's
console formatter — see the chart README, *Logs (Real-time / History)*.

### 4b. Log shipping — the fluent-bit sidecar (BCCE-6563, BCCE-6564)

There is **no per-service setting at all**. `global.logging.fluentbit.enabled` is the one
switch for all eight services (on the Control Plane the recipe writes it from the
provisioning wizard's *Logs Processing* switch; the Data Plane flag
`global.cp.logging.fluentbit.enabled` is not read). With it on, fsrest gets the shared
`fluent-bit` sidecar, the `bcce-logs` emptyDir, a mount of the `{instance}-fsrest-fluentbit`
ConfigMap and `FSREST_LOG_FILE=/bcce-logs/fsrest.log`. The ConfigMap itself is always there
(BCCE-6564 D18), switch on or off. A `fsrest.logging.fluentbit` block is
**refused** — this chart's `logging` schema is closed — and so is one on any other subchart.

The sidecar's image and resources are set once, for all eight, in the umbrella values:

```yaml
global:
  logging:
    fluentbit:
      enabled: false                 # THE switch; missing = off
      image:                         # no registry key: the sidecar uses the instance registry
        repository: common-fluentbit #   (global.imageRegistry, else the CP-injected
        tag: "5.1.5"                 #   global.cp.containerRegistry)
        pullPolicy: ""               # default: global.imagePullPolicy, else IfNotPresent
      resources:                     # MERGED key by key with these defaults
        requests: {cpu: 10m, memory: 10Mi}
        limits:   {cpu: 100m, memory: 100Mi}
```

`--set global.logging.fluentbit.resources.limits.cpu=250m` changes that one value and keeps
the other three.

To return to the vendor console — no formatter, no `fsrest.log`, no masking, and Tomcat's
`[localhost]` logger left file-only; only the start script's own few lines stay in the new format,
plus one `WARN [start]` line saying raw is on — add an env entry. The sidecar then has nothing to ship:

```yaml
fsrest:
  env:
    - name: FSREST_LOG_FORMAT
      value: raw
```

### 5. Dependent Service Coordinates

```yaml
fsrest:
  cms:
    serviceName: "bcce-cms"
    port: 6070
```

### 6. JVM Options

```yaml
fsrest:
  javaOpts: "-Xms512m -Xmx1024m"   # rendered as JAVA_OPTS only when non-empty
```

### 7. Service Configuration

```yaml
fsrest:
  service:
    type: ClusterIP
    port: 8080
    targetPort: 8080
    annotations: {}
    externalAccess:
      enabled: false      # true -> service becomes NodePort
      host: ""
      nodePort: 30100
```

### 8. Health Checks

```yaml
fsrest:
  healthcheck:
    readinessProbe:
      enabled: true
      tcpSocket:
        port: 8080
      initialDelaySeconds: 60
      periodSeconds: 10
      timeoutSeconds: 5
      failureThreshold: 3
    livenessProbe:
      enabled: true
      tcpSocket:
        port: 8080
      initialDelaySeconds: 60
      periodSeconds: 60
      timeoutSeconds: 5
      failureThreshold: 3
```

### 9. Resources

```yaml
fsrest:
  resources:
    requests:
      memory: 1024Mi
      ephemeral-storage: 2Gi
    limits:
      ephemeral-storage: 5Gi
```

### 10. Security Context

```yaml
fsrest:
  podSecurityContext:
    runAsUser: 1100
    runAsGroup: 2000
    runAsNonRoot: true
    fsGroup: 2000
    fsGroupChangePolicy: OnRootMismatch
    seccompProfile:
      type: RuntimeDefault
  securityContext:          # container-level: hardening only, no identity
    allowPrivilegeEscalation: false
    capabilities:
      drop:
      - ALL
    readOnlyRootFilesystem: false
```

`1100:2000` is the identity the `bcce-is` image defines (`groupadd bcceGroup --gid 2000`,
`useradd bcceUser --uid 1100 --gid 2000`) and therefore the ownership of the EDI store
fsrest shares with it — override all three together or not at all. Leave
`fsGroupChangePolicy` at `OnRootMismatch`: `Always` makes the kubelet recursively
chown the entire store on every pod start.

Identity is set at **pod** level only; the container block is hardening only, and both
init containers get the same three fields. That is forced by the API —
`allowPrivilegeEscalation`, `capabilities` and `readOnlyRootFilesystem` are
container-only and are never inherited, so a pod cannot hold them on a container's
behalf.

*BCCE-6027 (P1-T19): `securityContext` was `{}` and `runAsNonRoot` was absent. `{}` does
not mean "inherit the pod's" — it means unset, and it left the `fsrest` container the
only workload in the chart with no container securityContext at all.*

### 11. Service Account & RBAC

```yaml
fsrest:
  serviceAccount:
    create: true
    annotations: {}
    name: ""
  rbac:
    create: true
```

### 12. Storage (EDI data volume) — configured on `global`, not on `fsrest`

`fsrest` declares **no** storage values. The whole `fsrest.storage.*` tier was deleted in
BCCE-6027 / P3-T1 and is rejected at render time, along with the `storage.mountPath` (S-6) and
`storage.pvc.*` (S-13) retirements that preceded it.

```yaml
global:
  storage:
    mode: ""                 # hostPath | pvc (blank = install-mode default)
    hostPath:
      secondary: ""          # node-local dir for the SHARED EDI store (= bcce-is data-secondary)
    edi:                     # the SHARED EDI store, in pvc mode (BCCE-5672)
      existingClaimName: ""  # reuse a pre-provisioned RWX claim (EFS / Azure Files / GKE)
      storageClass: ""       # RWX class for the shared claim, which bcce-is creates
      size: ""               # default 10Gi
      accessModes: []        # default [ReadWriteMany]
# The container mount path is NOT configurable: /mnt/bcce/fsrest-data, fixed (S-6).
```

> There is no fsrest-only tier any more, and that is the point rather than a simplification.
> The store is **shared with bcce-is**, which owns and creates the claim; setting only one side
> is what de-synced it before BCCE-6027, and there was never a correct per-side value to set.

### 13. Init Containers

```yaml
fsrest:
  initContainers:
    waitForCms:
      enabled: true
      host: ""             # blank = {instance}-bcce-cms, where {instance} is
                           # global.instanceName falling back to the release name.
                           # Leave blank: hardcoding the release name here pins the
                           # host past any future chart fix, and in CP mode the
                           # release name is not the instance name.
      port: 6070
      healthPath: "/cms/v1/serverInfo/status"
      retryInterval: 5
      timeout: 300
```

### 14. Timezone

```yaml
fsrest:
  timezone: ""             # rendered as TZ env only when non-empty
```

### 15. Extra Environment Variables

```yaml
fsrest:
  env:
    - name: EXTRA_VAR
      value: "value"
    - name: FROM_SECRET
      valueFrom:
        secretKeyRef:
          name: my-secret
          key: my-key
```

## Usage Examples

### Example 1: Enable fsrest

```yaml
# In bcce/values.yaml
fsrest:
  enabled: true
```

### Example 2: Pin a Specific Image Build

```yaml
fsrest:
  image:
    tag: "1.2.0.123"
```

### Example 3: Expose fsrest via NodePort

```yaml
fsrest:
  service:
    externalAccess:
      enabled: true
      nodePort: 30100
```

### Example 4: hostPath EDI Store (single node / dev)

The EDI store is shared with bcce-is, so set it once globally — that moves both
consumers. Overriding it per-side is what used to de-sync the store (BCCE-6027 / S-2).

```yaml
global:
  storage:
    mode: hostPath
    hostPath:
      secondary: /data/fsrest    # bcce-is data-secondary AND fsrest
```

### Example 5: Pre-provisioned PVC (EFS / Azure Files / GKE)

Set it **globally**. The EDI store is shared with bcce-is, so one key points both sides at the
same claim and no PVC is created for it.

```yaml
global:
  storage:
    mode: pvc                            # or installMode: cp
    edi:
      existingClaimName: bcce-edi-shared
```

> **Not `fsrest.storage.pvc.existingClaimName`, and not `fsrest.storage.edi.existingClaimName`
> either.** The first was removed in BCCE-6027 (S-13) — it was read by nothing, because fsrest
> creates no PVC. The second was removed by P3-T1 for the opposite reason: it WAS read, and it
> moved only fsrest's reference while bcce-is went on creating and mounting the real claim.
> Both are rejected at render time.

### Example 6: Dynamically-provisioned PVC

fsrest never creates a PVC — **bcce-is owns the shared EDI claim** and fsrest references it. So
"dynamic provisioning for fsrest" means giving that one claim an RWX class:

```yaml
global:
  storage:
    mode: pvc                            # or installMode: cp
    edi:
      storageClass: my-rwx-class         # MUST be ReadWriteMany
      size: 20Gi
```

> `ReadWriteMany` is required: bcce-is and fsrest can schedule to different nodes. An RWO class
> (or an unset class inheriting an RWO cluster default) leaves the claim `Pending` forever.

### Example 7: Share the EDI Store with bcce-is (multi node)

Nothing to do — sharing is guaranteed by the chart since BCCE-6027. Enable fsrest and, if you
want a specific pre-provisioned share, name it **once**:

```yaml
global:
  storage:
    mode: pvc
    edi:
      existingClaimName: bcce-edi-shared   # bcce-is AND fsrest reference this one claim
fsrest:
  enabled: true
```

> The old form of this example set `bcce-is.storage.pvc.existingClaimName` alongside fsrest's.
> It was wrong on both halves: fsrest's key was dead, and `bcce-is.storage.pvc.*` shaped the
> **`data`** store, not the EDI one — so following it repointed the wrong volume and still left
> the EDI stores unshared. Both spellings are now deleted and rejected (BCCE-6027 / P3-T1).
> (`bcce-is.storage.pvc.*` was described here as bcce-is's *private primary* claim
> `<Release>-bcce-is-data`. It was neither private nor called that after P2-T1: there is ONE
> shared `data` claim, `<instanceBase>-data-pvc`, that bcce-is and bcce-ps both mount.)

### Example 8: Custom Callback Endpoints

```yaml
fsrest:
  fsrest:
    callbacks:
      valCallbackAddr: "http://cms.example.com:6070/cms/v1/fsIntegration/operationInfo"
      messagePostAddr: "http://cms.example.com:6070/cms/v1/intercom/post"
```

### Example 9: Disable Init-Container Ordering

```yaml
fsrest:
  initContainers:
    waitForCms:
      enabled: false
```

### Example 10: Complete Override in values.yaml

```yaml
global:
  storage:
    mode: pvc
    edi:
      existingClaimName: bcce-edi-shared   # bcce-is AND fsrest reference this one claim
fsrest:
  enabled: true
  replicaCount: 2
  image:
    tag: "1.2.0.123"
  fsrest:
    logLevel: "3"
  service:
    externalAccess:
      enabled: true
      nodePort: 30100
  resources:
    requests:
      memory: 2048Mi
      ephemeral-storage: 4Gi
    limits:
      ephemeral-storage: 8Gi
```

> The storage half of this example sits under `global:`, not under `fsrest:`, and that is not a
> style preference — the `fsrest.storage.*` block it used to carry is deleted and rejected
> (BCCE-6027 / P3-T1).

## Notes

1. **Image Tag Priority**: fsrest pins its own tag (`fsrest:1.2.0`). Resolution
   follows: local `image.tag` (highest) > `global.imageTag` > `Chart.AppVersion`
   (`1.2.0`). Because fsrest is decoupled from the BCCE core `imageTag`, set
   `fsrest.image.tag` to the exact fsrest build.

2. **Disabled by Default**: fsrest is EDI-only and ships `enabled: false`. A
   default `helm install` does not deploy it — set `fsrest.enabled=true`.

3. **Service Type Switching**: The service becomes `NodePort` when either
   `service.type=NodePort` OR `service.externalAccess.enabled=true`.

4. **Dynamic Service Names**: fsrest's Service is `{instance}-fsrest` (standard
   fullname, no `bcce-` prefix). All callback URLs (including `FSREST_MESSAGEPOSTADDR`)
   derive `{instance}-bcce-cms.<ns>.svc.cluster.local:6070`. `{instance}` is
   `global.instanceName` falling back to the release name; the two differ in CP mode.

5. **Port Correction**: the legacy script's `:30001` was the old CMS NodePort.
   The Helm CMS service exposes ClusterIP `6070`, so the chart derives that for
   all four callback addresses.

6. **EDI Sub-directories**: the five `FSREST_*DIR` keys are fixed sub-dirs of the
   single mount path (`datafiles`, `guidelines`, `maps`, `jobs`, `controlfiles`).
   Not individually overridable — `fsrest.dirs.*` was retired by BCCE-6027 / S-6
   because an override pointed a directory outside the store bcce-is shares.

7. **Shared EDI Store**: fsrest and bcce-is share ONE backing store (host directory
   or RWX PVC) **at the same container path**, `/mnt/bcce/fsrest-data`. Both are
   guaranteed by the chart — nothing to configure. A matching store at differing
   container paths is NOT sufficient: bcce-is sends absolute canonical paths
   resolved in its own filesystem. Leave `bcce-is.fsRest.nfsHome` blank to derive
   the same path.

8. **Init Containers**: `storage-preflight-edi` (storage) then `wait-for-cms`
   (checkurl) gate startup on the `bcce-helper-utility` image, replacing the legacy
   script's `kubectl get services … grep` pre-flight checks. The storage preflight is
   an addition beyond the script (BCCE-6027 / P1-T12) and is controlled from
   `global.storage.preflight.*`, not from this chart's values.

9. **Security Context**: pods run as non-root (UID 1100, GID 2000, FSGroup 2000)
   by default. UID/GID match the legacy script; FSGroup deliberately diverges from
   the script's 3000 to match the `1100:2000` ownership of the EDI store fsrest
   shares with `bcce-is` (BCCE-6027 / S-4 — see `../PARITY.md`).

10. **ConfigMap Checksum**: the pod template carries a `checksum/config`
    annotation, so editing the EDI directory configuration triggers an automatic
    rolling restart on `helm upgrade`.
