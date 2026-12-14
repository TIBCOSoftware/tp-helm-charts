# fsrest (ForesightREST API Service) Kubernetes Resources Documentation

This document lists all Kubernetes resources, properties, ConfigMap keys, volume
mounts, and environment variables created for the `fsrest` service. This
information is provided for customers who want to create their own charts and need
to know the required configurations.

## Table of Contents
1. [Overview](#overview)
2. [Prerequisites](#prerequisites)
3. [Kubernetes Resources](#kubernetes-resources)
4. [ConfigMap](#configmap)
5. [Volume Mounts and Storage](#volume-mounts-and-storage)
6. [Init Containers](#init-containers)
7. [Environment Variables](#environment-variables)
8. [Service Configuration](#service-configuration)
9. [Health Probes](#health-probes)
10. [Security Context](#security-context)
11. [Resource Requirements](#resource-requirements)
12. [Integration with Other BCCE Components](#integration-with-other-bcce-components)
13. [Validation and Troubleshooting](#validation-and-troubleshooting)

---

## Overview

The fsrest (ForesightREST API Service) deployment consists of the following
Kubernetes resources:
- **Deployment**: Manages the fsrest application pods
- **Service**: Exposes fsrest (ClusterIP on port 8080 by default)
- **ConfigMap**: Stores the five EDI directory paths (`FSREST_*DIR`)
- **ServiceAccount**: Manages pod identity and RBAC integration
- **Role**: Namespace-scoped RBAC permissions
- **RoleBinding**: Binds Role to ServiceAccount
- **Registry Secret** (optional): Created when `registryCredentials.create: true`
- **fluent-bit ConfigMap** (BCCE-6563): `{instance}-fsrest-fluentbit`, rendered always
  (BCCE-6564 D18); the fluent-bit sidecar mounts it only when `global.logging.fluentbit.enabled`
  is true — see §3a

This chart creates **no PersistentVolumeClaim**, in either storage mode. In `pvc` mode it
references the shared EDI claim that **bcce-is** owns and creates; in `hostPath` mode there is
no claim at all. See §8 below.

fsrest is **disabled by default** (`fsrest.enabled: false`). Enable it with
`--set fsrest.enabled=true`.

---

## Prerequisites

- BCCE CMS reachable at `{instance}-bcce-cms:6070` (callbacks + wait-for-CMS + message-post),
  where `{instance}` is `global.instanceName` falling back to the release name — the two
  differ in CP mode, where the orchestrator sets a release name that is not the instance name
- An EDI data store (hostPath directory or PVC), ideally **shared with bcce-is**

---

## Kubernetes Resources

### 1. Deployment (`fsrest`)

**Resource Type**: `apps/v1/Deployment`
**Name**: `{instance}-fsrest`
**Namespace**: Configurable via `global.namespace` (default: release namespace)

**Labels**:
```yaml
app.kubernetes.io/name: fsrest
app.kubernetes.io/instance: {instance}
app.kubernetes.io/managed-by: Helm
helm.sh/chart: fsrest-1.8.0
app.kubernetes.io/part-of: bcce
```

**Selector / Pod Labels**: `app.kubernetes.io/name: fsrest` + `app.kubernetes.io/instance: {instance}`

> **BCCE-5670**: this was a bare `run: fsrest` before 1.8.0. The selector is now
> instance-scoped so two BCCE instances in one namespace cannot cross-select each
> other's pods. `spec.selector.matchLabels` is immutable — upgrading an existing
> install requires delete and recreate; see the release notes.

**Replicas**: 1 (default, configurable via `replicaCount`)

**Container Ports**:
- 8080/TCP (containerPort)

**Pod Annotations**:
- `checksum/config`: SHA256 of the rendered ConfigMap (triggers rolling restart on change)
- `checksum/configmap-fluentbit` (CP log shipping only, BCCE-6563): SHA256 of the rendered
  `{instance}-fsrest-fluentbit` ConfigMap — fluent-bit does not watch its config file, so a
  config-only upgrade still rolls the pod. Absent when the gate is off.

**Containers**: `fsrest`, plus `fluent-bit` when `global.logging.fluentbit.enabled` is
true (BCCE-6563, BCCE-6564 — see §3a and *Security Context*).

**dnsPolicy**: `ClusterFirst`  ·  **restartPolicy**: `Always`  ·  **schedulerName**: `default-scheduler`

---

### 2. Service (`fsrest`)

**Resource Type**: `v1/Service`
**Name**: `{instance}-fsrest`
**Type**: `ClusterIP` (default; becomes `NodePort` when `service.type=NodePort`
or `service.externalAccess.enabled=true`)

**Ports**:
- **Port**: 8080 (service port), name `http`
- **TargetPort**: 8080 (container target port)
- **NodePort**: 30100 (only when external access enabled)
- **Protocol**: TCP

**Selector**: `app.kubernetes.io/name: fsrest` + `app.kubernetes.io/instance: {instance}`  ·  **sessionAffinity**: `None`

**Purpose**: Exposes fsrest for in-cluster consumption by bcce-is at
`http://{instance}-fsrest.<namespace>.svc.cluster.local:8080/ForesightREST`.

---

### 3. ConfigMap

**Resource Type**: `v1/ConfigMap`
**Name**: `{instance}-fsrest-configmap`

**Data Keys** (the five EDI directory paths):
```yaml
FSREST_LOGLEVEL:    "1"
FSREST_DATADIR:     "/mnt/bcce/fsrest-data/datafiles"
FSREST_GUIDELINEDIR: "/mnt/bcce/fsrest-data/guidelines"
FSREST_MAPDIR:      "/mnt/bcce/fsrest-data/maps"
FSREST_JOBSDIR:     "/mnt/bcce/fsrest-data/jobs"
FSREST_CONTROLDIR:  "/mnt/bcce/fsrest-data/controlfiles"
```

Each directory is `<mount path>/<subdir>`, where the mount path is the hardcoded
`/mnt/bcce/fsrest-data` — identical to bcce-is's mount for the same store. None of
this is overridable: `storage.mountPath`, `fsrest.ediMountPath` and `fsrest.dirs.*`
were retired by BCCE-6027 / S-6 and are rejected at render time. All keys are
injected into the container as environment variables via `configMapKeyRef`.

---

### 3a. fluent-bit ConfigMap (used by CP log shipping)

**Resource Type**: `v1/ConfigMap`
**Name**: `{instance}-fsrest-fluentbit`
**Creation Condition**: always (BCCE-6564 D18); mounted only when
`global.logging.fluentbit.enabled` is true (the instance's switch, BCCE-6564; the same single
switch as the other seven services — there is no per-service switch). It renders with the
switch off so that an Update turning it off never deletes a ConfigMap the old pods still mount
mid-rollout.

The fluent-bit config the `fluent-bit` sidecar loads from `/fluent-bit/etc/`. Its body is the
shared, service-agnostic one from `bcce-common` (`templates/_fluentbit.tpl`): tail
`/bcce-logs/*.log`, start a record on a `yyyy-MM-ddTHH:mm:ss,SSS LEVEL ` line, parse it as
`formattedlog`, and OTLP-push to the Data Plane's `otel-userapp-logs:4318`. Mounted with
`defaultMode: 0640`.

fsrest has no log4j2 configuration for the chart to swap. What the sidecar tails is
`/bcce-logs/fsrest.log`, which an fsrest image built with BCCE-6563 writes when
`FSREST_LOG_FILE` is set (see *Environment Variables*); rotated copies are
`fsrest.log.1..3`, outside the `*.log` glob. An older fsrest image (the catalog's
`1.2.0.028-CP-T06` and earlier) ignores the variable and the sidecar tails an empty
directory.

---

### 4. ServiceAccount

**Resource Type**: `v1/ServiceAccount`
**Name**: `{instance}-fsrest`
**Auto-mount Service Account Token**: `false` (fixed, not configurable)
**Creation Condition**: `serviceAccount.create: true`

---

### 5. Role (RBAC)

**Resource Type**: `rbac.authorization.k8s.io/v1/Role`
**Name**: `{instance}-fsrest`
**Creation Condition**: `rbac.create: true`

**Rules**:

| Resource | API Groups | Verbs | Purpose |
|----------|------------|-------|---------|
| configmaps | "" | get, list, watch | Read the EDI directory ConfigMap |
| secrets | "" | get, list, watch | Access the registry secret |
| pods | "" | get, list, watch | Self pod metadata discovery |
| services | "" | get, list, watch | Service discovery (CMS) |

---

### 6. RoleBinding (RBAC)

**Resource Type**: `rbac.authorization.k8s.io/v1/RoleBinding`
**Name**: `{instance}-fsrest`
**Subjects**: ServiceAccount `{instance}-fsrest`
**RoleRef**: Role `{instance}-fsrest`

---

### 7. Registry Secret (optional)

**Resource Type**: `v1/Secret` (type `kubernetes.io/dockerconfigjson`)
**Name**: `{instance}-fsrest-registry` (or `registryCredentials.secretName`)
**Creation Condition**: `registryCredentials.create: true`

Provides image-pull credentials when the umbrella-level registry secret is not used.

---

### 8. PersistentVolumeClaim — **none; this chart creates no PVC**

**Creation Condition**: never, in either mode. `templates/pvc.yaml` is comment-only and emits
nothing by design.

In `pvc` mode fsrest **references** the shared EDI claim (default `<instanceBase>-edi-pvc`,
resolved by `bcceCommon.resolvedStorage`); **bcce-is is its single owner** and
`charts/bcce-is/templates/pvc.yaml` is the one template that emits it, so exactly one PVC
manifest exists per shared store. In `hostPath` mode the volume is a host directory and there
is no claim at all.

To point that claim at a pre-provisioned RWX file share (AWS EFS, Azure Files, GKE), or to give
it a class, configure the store — not this chart:

| Want | Set |
|---|---|
| Reuse an existing RWX claim | `global.storage.edi.pvc.existingClaimName` |
| Auto-create with a class | `global.storage.edi.pvc.storageClass` (must be RWX) |

> `fsrest.storage.pvc.*` was removed in BCCE-6027 (S-13) and is rejected at render time. All
> five of its keys were dead — this section previously documented them as the creation
> condition for a PVC that no code path has ever emitted. **P3-T1 then removed the rest of the
> tier**, `fsrest.storage.{mode,hostPath.secondary,edi.*}` included, for the complementary
> reason: those were live, and being live on the referencing side of a claim someone else owns
> is what let one side of the shared store move without the other. There is no
> `fsrest.storage.*` spelling of anything now — the table above is the whole surface.

---

## Volume Mounts and Storage

fsrest writes EDI files into `datafiles/guidelines/maps/jobs/controlfiles` under
a **single** mount path; the five `FSREST_*DIR` ConfigMap keys are sub-directories
of it. Backing storage is resolved via `bcceCommon.resolvedStorage`.

### Summary Table

| Volume Name | Backing | Mount Path | Purpose |
|-------------|---------|------------|---------|
| `edi-mount-volume` | hostPath OR PVC | `/mnt/bcce/fsrest-data` (fixed) | EDI data (5 sub-dirs) |
| `bcce-logs` *(CP log shipping only)* | `emptyDir: {}` | `/bcce-logs` — read-write in `fsrest`, read-only in `fluent-bit` | `fsrest.log`, which the sidecar tails (BCCE-6563) |
| `bcce-fluentbit-config` *(CP log shipping only)* | ConfigMap `{instance}-fsrest-fluentbit`, `defaultMode: 0640` | `/fluent-bit/etc/` in `fluent-bit` only | the sidecar's config (§3a) |

The two log-shipping volumes render only when `global.logging.fluentbit.enabled` is true,
in either install mode, and come from the shared `bcceCommon.fluentbitVolumes` /
`bcceCommon.fluentbitAppLogMount` helpers — the same ones the other seven services use.

**Volume Definition (hostPath mode)**:
```yaml
volumes:
  - name: edi-mount-volume
    hostPath:
      path: {{ storage.hostPath.secondary }}   # global.storage.edi.hostPath.path — the shared
                                               # EDI store, same as bcce-is data-secondary
      type: DirectoryOrCreate
```

**Volume Definition (pvc mode)**:
```yaml
volumes:
  - name: edi-mount-volume
    persistentVolumeClaim:
      claimName: {{ resolved claim name }}
```

Cloud file shares (AWS EFS, Azure Files, GKE / OpenShift) are consumed as a
**pre-provisioned RWX PVC** via `global.storage.edi.pvc.existingClaimName` — the shared-store key,
which points bcce-is and fsrest at the same claim. (The `fsrest.storage.pvc.*` keys this line
used to name were dead and are now rejected — BCCE-6027 / S-13.)

### Sharing with bcce-is

`edi-mount-volume` and the bcce-is `data-secondary` volume resolve to the SAME host
directory or PVC claim, mounted at the SAME container path `/mnt/bcce/fsrest-data`,
in both storage arms and with no operator wiring (BCCE-6027 / S-2 + S-6). Container
paths deliberately do NOT differ — bcce-is sends fsrest absolute canonical paths
resolved in its own filesystem, so a matching store alone would not be enough. See
the chart README's "Sharing the EDI store with bcce-is".

---

## Init Containers

One init container gates startup, running the
`bcce-helper-utility` image (`global.helperImages.helperUtility`, fallback
`busybox:1.35`):

| Init Container | Check | Target | Default Behavior |
|----------------|-------|--------|------------------|
| `storage-preflight-edi` | `storage` | the shared EDI store at `/mnt/bcce/fsrest-data` | Prove it is mounted, a directory and writable by uid 1100; create the six `bcceCommon.ediSubdirs` sub-directories; fail closed |
| `wait-for-cms` | `checkurl` | `{instance}-bcce-cms:6070/cms/v1/serverInfo/status` | Poll until HTTP 200/302 |

`wait-for-cms` is gated by its own `.enabled` flag and exposes `retryInterval` (5s) and
`timeout` (300s). `storage-preflight-edi` is gated by `global.storage.preflight.enabled`
(default on; **an absent key means enabled**) and runs FIRST — it is deterministic, so
diagnosing a permission defect before a network wait that can burn 300s costs nothing.

*BCCE-6027 (P1-T12) replaced `init-edi-dirs` with `storage-preflight-edi`. The old
container ran a bare `mkdir -p` of the six EDI sub-directories and CrashLooped without
diagnosis on the root:root 0755 hostPath that `DirectoryOrCreate` produces. The six are
still created (`REQUIRE_SUBDIRS` + `CREATE_MISSING=true`), and when they cannot be, the
effective uid/gid/groups, the directory's owner and mode and the remediation command are
printed instead of inferred. `bcce-is` mounts the same store and now requires the same six,
so they no longer depend on fsrest having started first.*

Init-container security context (**both** `wait-for-cms` and `storage-preflight-edi`):
`allowPrivilegeEscalation: false`, `capabilities.drop: [ALL]`,
`readOnlyRootFilesystem: false`. **No identity fields** — they inherit `1100:2000` and
`runAsNonRoot: true` from the pod.

`1100:2000` is also the `bcce-helper-utility` image's own identity (`useradd
bcceUser --uid 1100 --gid 2000`, `USER bcceUser`), so pod and image already
agree and there is nothing to restate. It was 1000 with no `runAsGroup`, a uid that does
not exist in that image (BCCE-6027 / S-18); S-18 corrected the value and **P1-T19**
removed the duplicate outright, so the two can no longer drift apart.

*BCCE-6027 (P1-T19) changed two things here. The identity triple shown in earlier
revisions is gone from `wait-for-cms` — including its `runAsNonRoot: true`, which moved
**up** to `podSecurityContext` rather than away, so the assertion still applies (and now
covers all three containers). And the then-current `init-edi-dirs`, which previously had no
securityContext at all, gained the same three hardening fields; `storage-preflight-edi`,
which replaced it under P1-T12, carries them from the shared
`bcceCommon.storagePreflightContainers` helper.*

---

## Environment Variables

### From ConfigMap (via configMapKeyRef)

| Variable | ConfigMap Key | Purpose |
|----------|---------------|---------|
| `FSREST_LOGLEVEL` | `FSREST_LOGLEVEL` | Log verbosity (0-5) |
| `FSREST_DATADIR` | `FSREST_DATADIR` | EDI data files directory |
| `FSREST_GUIDELINEDIR` | `FSREST_GUIDELINEDIR` | EDI guidelines directory |
| `FSREST_MAPDIR` | `FSREST_MAPDIR` | EDI maps directory |
| `FSREST_JOBSDIR` | `FSREST_JOBSDIR` | EDI jobs directory |
| `FSREST_CONTROLDIR` | `FSREST_CONTROLDIR` | EDI control files directory |

### Direct Values (derived / configurable)

| Variable | Default (derived) | Purpose |
|----------|-------------------|---------|
| `FSREST_VALCALLBACKADDR` | `http://{instance}-bcce-cms.<ns>.svc.cluster.local:6070/cms/v1/fsIntegration/operationInfo` | Validation callback |
| `FSREST_TRANSCALLBACKADDR` | `http://{instance}-bcce-cms.<ns>.svc.cluster.local:6070/cms/v1/fsIntegration/operationInfo` | Translation callback |
| `FSREST_FILEREQUESTCALLBACKADDR` | `http://{instance}-bcce-cms.<ns>.svc.cluster.local:6070/cms/v1/uploadfiles/download` | File-request callback |
| `FSREST_MESSAGEPOSTADDR` | `http://{instance}-bcce-cms.<ns>.svc.cluster.local:6070/cms/v1/intercom/post` | Message-post to bcce-cms |
| `FSREST_LOG_FILE` | `/bcce-logs/fsrest.log` — rendered **only** when `global.logging.fluentbit.enabled` is true (BCCE-6563, BCCE-6564) | File the image's console formatter also appends to, for the fluent-bit sidecar. Needs an fsrest image built with BCCE-6563; older images ignore it |
| `JAVA_OPTS` | unset (rendered only when `javaOpts` non-empty) | JVM options |
| `TZ` | unset (rendered only when `timezone`/`global.timezone` set) | Container timezone |

Extra env vars can be appended verbatim via `env: []` (name/value or name/valueFrom).

---

## Service Configuration

| Field | Value |
|-------|-------|
| Type | `ClusterIP` (default) / `NodePort` (external access) |
| Port | 8080 |
| TargetPort | 8080 |
| NodePort | 30100 (external access only) |
| Protocol | TCP |

---

## Health Probes

### Readiness Probe
```yaml
tcpSocket:
  port: 8080
initialDelaySeconds: 60
periodSeconds: 10
timeoutSeconds: 5
failureThreshold: 3
```

### Liveness Probe
```yaml
tcpSocket:
  port: 8080
initialDelaySeconds: 60
periodSeconds: 60
timeoutSeconds: 5
failureThreshold: 3
```

Both probes are TCP socket checks on the container port and can be disabled via
`healthcheck.readinessProbe.enabled` / `healthcheck.livenessProbe.enabled`.

---

## Security Context

```yaml
podSecurityContext:
  runAsUser: 1100
  runAsGroup: 2000
  runAsNonRoot: true
  fsGroup: 2000
  fsGroupChangePolicy: OnRootMismatch
  seccompProfile:
    type: RuntimeDefault

# Container-level: hardening only, no identity. Applied to the fsrest container
# and to both init containers — these three are container-only fields that are
# NOT inherited from the pod, so each container must carry them itself.
securityContext:
  allowPrivilegeEscalation: false
  capabilities:
    drop:
    - ALL
  readOnlyRootFilesystem: false
```

*BCCE-6027 (P1-T19). `securityContext` was `{}` ("container-level, opt-in"), which left
the `fsrest` container the only workload in the chart with no container securityContext
at all — `{}` does not mean "inherit the pod's", it means unset, and these three fields
have no pod-level equivalent to inherit. `runAsNonRoot: true` was likewise absent at pod
level and is now set.*

**The `fluent-bit` sidecar (CP log shipping only, BCCE-6563)** carries its own container
securityContext from the shared `bcceCommon.fluentbitSidecar` helper — the one documented
exception to "no identity at container level", because it runs a different image (upstream
fluent-bit, uid 1000) inside this 1100 pod:

```yaml
securityContext:
  allowPrivilegeEscalation: false
  capabilities:
    drop:
      - ALL
  readOnlyRootFilesystem: true   # deliberately true: fluent-bit writes nothing to its root
  runAsNonRoot: true
  runAsUser: 1000
```

`seccompProfile: RuntimeDefault` and `fsGroup: 2000` reach it from `podSecurityContext`, so it
can read `fsrest.log` on the shared `bcce-logs` emptyDir (mounted read-only in the sidecar).
It adds no volume type beyond `emptyDir` and `configMap`.

UID 1100 / GID 2000 match the legacy script. `fsGroup` **deliberately diverges** from the
script's 3000 (BCCE-6027 / S-4, see [PARITY.md](../PARITY.md)): fsrest shares the EDI store
with `bcce-is`, whose image creates exactly `1100:2000` (`groupadd bcceGroup --gid 2000`,
`useradd bcceUser --uid 1100 --gid 2000`), so the store is owned `1100:2000` and gid 3000 is
defined by no image in the fleet. On a PVC, `fsGroup: 3000` would chgrp the volume to a
third gid nothing runs as.

`fsGroupChangePolicy: OnRootMismatch` is load-bearing, not a nicety. With the default
(`Always`) the kubelet recursively chowns the whole EDI store on every pod start.

---

## Resource Requirements

**Default Values**:
```yaml
resources:
  requests:
    memory: 1024Mi
    ephemeral-storage: 2Gi
  limits:
    ephemeral-storage: 5Gi
```

CPU / memory limits are optional overrides (commented out in the legacy script by
default); add them under `resources.limits` if required.

---

## Integration with Other BCCE Components

| Component | Service Name | Port | Purpose |
|-----------|--------------|------|---------|
| BCCE IS | `{instance}-fsrest` (consumer) | 8080 | bcce-is calls fsrest for ForesightREST processing |
| BCCE CMS | `{instance}-bcce-cms` | 6070 | Validation / translation / file-request callbacks + message-post + wait-for-CMS |

**Service Discovery**: fsrest and its peers use ClusterIP service names for
inter-component communication.

---

## Validation and Troubleshooting

### 1. Check All Resources Created

```bash
kubectl get all,configmaps,sa,role,rolebinding \
  -l app.kubernetes.io/name=fsrest -n bcce
```

> In a namespace holding two BCCE instances this lists both. Since BCCE-6250 every
> fsrest object also carries `app.kubernetes.io/instance: {instance}` (and
> `app.kubernetes.io/part-of: bcce`), so scope it to one instance with
> `-l app.kubernetes.io/name=fsrest,app.kubernetes.io/instance={instance}`. Before
> BCCE-6250 only the pod labels and the selectors carried the instance, and the
> `{instance}-` name prefix was the only way to tell two instances apart. (The
> previous `-l run=fsrest` was narrower still: only the Deployment and Service ever
> carried `run:`, so it silently missed the ConfigMap, ServiceAccount, Role and
> RoleBinding this command claims to list.)

**Expected Resources**:
- 1 Deployment
- 1 Service
- 1 ServiceAccount
- 1 Role
- 1 RoleBinding
- 2 ConfigMaps (the second is `{instance}-fsrest-fluentbit`, BCCE-6563; rendered whatever the
  switch says since BCCE-6564 D18)
- (optional) 1 Registry Secret
- **0 PVCs** — fsrest creates none; in `pvc` mode it references bcce-is's shared EDI claim

### 2. Verify Rollout

```bash
kubectl rollout status deployment/{instance}-fsrest -n bcce
kubectl get pods -l app.kubernetes.io/name=fsrest,app.kubernetes.io/instance={instance} -n bcce
```

### 3. Verify EDI Directory Environment Variables

```bash
kubectl exec deployment/{instance}-fsrest -n bcce -- env | grep FSREST_
```

**Expected**: the five `FSREST_*DIR` keys plus `FSREST_LOGLEVEL` and the four
callback addresses — and `FSREST_LOG_FILE=/bcce-logs/fsrest.log` when CP log shipping is
on (BCCE-6563).

### 4. Verify the EDI Mount

```bash
kubectl exec deployment/{instance}-fsrest -n bcce -- ls -la /mnt/bcce/fsrest-data
```

**Expected**: `datafiles`, `guidelines`, `maps`, `jobs`, `controlfiles`
sub-directories (created by the container on startup).

### 5. Common Issues

#### Issue: Pod stuck in Init
**Cause**: bcce-cms not reachable
**Solution**: verify the CMS service is up; check `wait-for-cms` init-container logs:
```bash
kubectl logs <pod> -c wait-for-cms -n bcce
```

#### Issue: EDI files not shared with bcce-is
**Cause**: fsrest and bcce-is are backed by DIFFERENT stores. Since BCCE-6027 the chart shares
them by construction, and P3-T1 deleted the per-side `fsrest.storage.*` / `bcce-is.storage.*`
tier that was the only supported way to pull one side away — a values file that still carries
it is now **refused at render time** rather than silently obeyed.
**Solution**: delete the per-side override the render names, and set the store once, globally —
`global.storage.edi.hostPath.path` (hostPath) or `global.storage.edi.pvc.existingClaimName` (pvc).
Note that `bcce-is.storage.pvc.*` shaped the **`data`** store, not the EDI one, so setting it
here never helped even before it was removed.

---

## Summary

This chart creates an fsrest deployment with:
- Single-mount EDI data volume (hostPath or PVC) with five derived sub-directories
- Derived in-cluster callbacks to bcce-cms (all four endpoints)
- Init-container ordering (wait-for-CMS)
- Log shipping, gated on `global.logging.fluentbit.enabled` (BCCE-6563, BCCE-6564): the shared
  `fluent-bit` sidecar, its `bcce-logs` emptyDir + config volume, and `FSREST_LOG_FILE` (the
  config ConfigMap itself renders always, BCCE-6564 D18)
- Least-privilege RBAC (ServiceAccount, Role, RoleBinding)
- ConfigMap checksum-driven rolling updates
- Non-root security context (UID 1100, GID 2000, FSGroup 2000, `runAsNonRoot: true`, `fsGroupChangePolicy: OnRootMismatch`, `seccompProfile: RuntimeDefault`), plus `allowPrivilegeEscalation: false` / `capabilities.drop: [ALL]` / `readOnlyRootFilesystem: false` on every container and init container. *(An earlier revision noted that pod-level `runAsNonRoot: true` was missing here and in `bcce-is`, "tracked separately from BCCE-6027 S-19/S-25". Both are now set — BCCE-6027 / P1-T19 — because deleting the container-level copy from `wait-for-cms` would otherwise have removed the assertion rather than relocating it.)*

**For more information**: https://docs.tibco.com/products/tibco-businessconnect-container-edition
