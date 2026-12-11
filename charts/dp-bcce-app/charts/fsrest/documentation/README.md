# ForesightREST API Service (fsrest) Chart

## Overview

This Helm chart deploys the TIBCO BusinessConnect Container Edition (BCCE)
ForesightREST API Service (`fsrest`). fsrest is the EDI validation/translation
REST endpoint (image `fsrest:1.2.0.<build>`) that BCCE Interior Server (bcce-is)
calls for ForesightREST processing. It reads and writes EDI files
(`datafiles`, `guidelines`, `maps`, `jobs`, `controlfiles`) under a single
mounted data path and posts results back to bcce-cms.

The chart is a vendored subchart of the `bcce` umbrella chart. It ships
**disabled by default** (`fsrest.enabled: false`, EDI-only) — enable it with
`--set fsrest.enabled=true` or in the umbrella `values.yaml`.

## Prerequisites

- Kubernetes 1.19+
- Helm 3.x
- BCCE CMS deployed and reachable (callbacks + message-post + wait-for-CMS init container)
- An EDI data store — a node-local `hostPath` (single node) or a
  pre-provisioned/dynamic `PersistentVolumeClaim` (multi node / cloud file shares).
  For end-to-end EDI flow this store must be **shared with bcce-is** (see below).

## Configuration

| Parameter | Description |
|-----------|-------------|
| `replicaCount` | Number of fsrest pod replicas (default 1) |
| `image.registry` | Container image registry (inherits `global.imageRegistry`) |
| `image.repository` | Container image repository (default `fsrest`) |
| `image.tag` | Container image tag (mandatory; the umbrella pins `1.2.0`) |
| `image.pullPolicy` | Image pull policy (default `Always`) |
| `fsrest.port` | Container port (default 8080) |
| `fsrest.logLevel` | FSRest server log level, 0-5 (default `"1"`) |
| ~~`fsrest.ediMountPath`~~ | **Retired (BCCE-6027).** The EDI mount is the fixed `/mnt/bcce/fsrest-data`, identical to bcce-is's |
| ~~`fsrest.dirs.*`~~ | **Retired (BCCE-6027).** The five `FSREST_*DIR` keys are fixed sub-directories of that mount |
| `fsrest.callbacks.*` | Callback endpoints (blank = derive in-cluster defaults) |
| `cms.serviceName` / `cms.port` | CMS coordinates for all callback URLs incl. message-post (default `bcce-cms` / `6070`) |
| `service.type` | Service type (default `ClusterIP`) |
| `service.port` / `service.targetPort` | Service / container target port (default 8080) |
| `service.externalAccess.enabled` | Expose the legacy fixed NodePort |
| `service.externalAccess.nodePort` | NodePort when external access is enabled (default 30100) |
| ~~`storage.*`~~ | **Retired in full (BCCE-6027 / P3-T1).** There is no per-service storage tier on this chart, and a carried-forward one is rejected at render time. See the global rows below |
| `global.storage.mode` | EDI backing store: `hostPath` or `pvc` (blank = install-mode default) |
| `global.storage.edi.enabled` | Must stay `true` (the default) while fsrest is enabled; `false` (no EDI store) refuses `fsrest.enabled: true` |
| `global.storage.edi.hostPath.path` | Node-local directory backing the shared EDI store (hostPath mode) — the same store bcce-is mounts as `data-secondary`, so both consumers move together |
| `global.storage.edi.pvc.existingClaimName` | Reuse an existing RWX claim for the shared EDI store |
| `global.storage.edi.pvc.storageClass` | StorageClass for the shared EDI PVC (RWX on a DP; blank = cluster default) |
| `global.storage.edi.pvc.*` | Shared secondary/EDI store (pvc mode): one instance-scoped RWX PVC `<instanceBase>-edi-pvc` shared with bcce-is |
| `initContainers.waitForCms.*` | Wait for bcce-cms before start |
| `resources.*` | Container resource requests/limits |
| `healthcheck.*` | Readiness / liveness probe knobs |
| `serviceAccount.create` / `rbac.create` | RBAC resource creation |

See [OVERRIDABLE_VALUES.md](OVERRIDABLE_VALUES.md) for the full value reference
and umbrella override examples, and [kubernetes-resources.md](kubernetes-resources.md)
for the exact rendered K8s objects.

## Image

fsrest pins its **own** image tag — `fsrest:1.2.0.<build>` — independent of the
BCCE core-services `imageTag` anchor (BCCE 1.7.1). The registry inherits
`global.imageRegistry`; the repository defaults to `fsrest`. Override the tag for
a specific build:

```yaml
fsrest:
  image:
    tag: "1.2.0.123"
```

## EDI Data Storage

fsrest writes EDI files into `datafiles/guidelines/maps/jobs/controlfiles` under
ONE mount path; the five `FSREST_*DIR` ConfigMap keys are sub-directories of it.
Backing storage is resolved via `bcceCommon.resolvedStorage` (`hostPath | pvc`),
consistent with the rest of BCCE. The legacy script's 5 backends collapse to two:

- `hostPath` — node-local directory (single-node / dev).
- `pvc` — a PersistentVolumeClaim. In `pvc` mode fsrest does **not** create a PVC
  of its own; it SHARES bcce-is's secondary/EDI claim (see below). Cloud file
  shares (AWS EFS, Azure Files, GKE / OpenShift) are consumed as a
  **pre-provisioned RWX PVC** via `global.storage.edi.pvc.existingClaimName`.

```yaml
# hostPath (single node / dev) — set it once, globally: it moves bcce-is too,
# which is the point (one EDI store, two consumers).
global:
  storage:
    mode: hostPath
    hostPath:
      secondary: /data/fsrest
```

## Sharing the EDI store with bcce-is (BCCE-5672)

bcce-is drops large EDI files into its `data-secondary` volume (container path
`/mnt/bcce/fsrest-data`, exported to the app as `fsrest.nfs.home`) and fsrest
reads/writes them from its own EDI volume. For the shared-file flow to work,
**both must resolve to the SAME backing store AT THE SAME CONTAINER PATH**
(`/mnt/bcce/fsrest-data`). A matching store alone is not enough: on some flows
bcce-is sends fsrest an absolute path resolved in its own filesystem, which only
resolves in fsrest if the two mount the store identically. Both are now guaranteed
by the chart — there is nothing to configure (BCCE-6027 / S-2 + S-6).

**`pvc` mode (Control Plane default — automatic).** bcce-is's secondary volume
and fsrest resolve to ONE **instance-scoped ReadWriteMany** PVC, distinct from the
shared data PVC:

- default claim name: `<instanceBase>-edi-pvc`, where `instanceBase` is
  `global.instanceName` or the release name (instance-scoped since BCCE-6027
  P2-T2, so multiple BCCE instances in one namespace never collide);
- **bcce-is is the single owner** — it creates the PVC; fsrest only references it,
  so exactly one PVC manifest is emitted for the shared store;
- **requires a Data Plane RWX StorageClass** (EFS / Azure Files / CephFS / NFS
  provisioner) because bcce-is and fsrest may schedule to different nodes. Set it
  via `global.storage.edi.pvc.storageClass` (blank uses the cluster default class).

This is on by default under `global.installMode: cp` (or `global.storage.mode: pvc`).
No per-side wiring is needed — just ensure bcce-is is enabled and an RWX class is
available. To reuse a pre-provisioned RWX file share instead of auto-creating:

```yaml
# Reuse one RWX file share for the shared EDI store (both sides reference it)
global:
  storage:
    mode: pvc                       # or installMode: cp
    edi:
      existingClaimName: bcce-edi-shared
```

Running fsrest **without** bcce-is in `pvc` mode is unusual (fsrest is bcce-is's
EDI companion); if you do, supply `global.storage.edi.pvc.existingClaimName` since no
owner would create the claim. That is the only spelling — the
`fsrest.storage.edi.existingClaimName` alternative this line used to offer was
deleted in BCCE-6027 P3-T1 and is refused.

**`hostPath` mode (standalone default — automatic since BCCE-6027).** Both sides
resolve the EDI volume from `global.storage.edi.hostPath.path`, so they share by
construction and one key moves both:

```yaml
global:
  storage:
    hostPath:
      secondary: /data/bcce-edi     # bcce-is data-secondary AND fsrest, one store
fsrest:
  enabled: true
```

> Before BCCE-6027 these did **not** align: fsrest resolved its EDI volume from
> `hostPath.primary` — the `bcce-is`/`bcce-ps` **data** store — so the two silently
> used different stores and the operator had to point them at one host directory by
> hand (S-2). If you carried that workaround, you must drop the per-side
> `fsrest.storage` override — it is not merely unnecessary now, it is **rejected**
> (BCCE-6027 / P3-T1). `global.storage.edi.hostPath.path` alone is correct.

Leave `bcce-is.fsRest.nfsHome` blank so it derives `/mnt/bcce/fsrest-data`, which is
also where fsrest mounts the store. `fsrest.storage.mountPath` no longer exists and
is rejected if carried forward (BCCE-6027 / S-6).

## Service Dependencies

Two init containers gate startup (both enabled by default), driven by the
`bcce-helper-utility` image:

- `storage-preflight-edi` — `storage` against the shared EDI store at
  `/mnt/bcce/fsrest-data`. Proves it is mounted, is a directory and is writable by the
  pod's own uid (by writing a probe file and statting it back, not by asking
  `File.canWrite()`), and creates the six `bcceCommon.ediSubdirs` sub-directories. Runs
  FIRST and fails closed; opt out with `global.storage.preflight.enabled: false`.
  Replaced `init-edi-dirs` under BCCE-6027 / P1-T12 — see `kubernetes-resources.md`.
- `wait-for-cms` — `checkurl` against `{instance}-bcce-cms:6070/cms/v1/serverInfo/status`,
  where `{instance}` is `global.instanceName` falling back to the release name.

## Installation

Standalone:

```bash
helm install fsrest ./fsrest \
  --namespace bcce \
  --create-namespace \
  --set image.tag=1.2.0.123
```

Via the umbrella chart:

```bash
helm install bcce-release . \
  --namespace bcce \
  --create-namespace \
  --set fsrest.enabled=true \
  -f my-values.yaml
```

## RBAC

The chart creates a ServiceAccount, Role, and RoleBinding to grant
least-privilege access to fsrest pods.

| Resource | Verbs | Purpose |
|----------|-------|---------|
| configmaps | get, list, watch | Read the EDI directory ConfigMap |
| secrets | get, list, watch | Access the registry secret |
| pods | get, list, watch | Discover own pod metadata |
| services | get, list, watch | Service discovery for CMS |

To disable RBAC resource creation:

```yaml
rbac:
  create: false
```

## Security

Pods run as a non-root user (UID 1100, GID 2000, FSGroup 2000) by default. UID/GID
match the legacy script's pod security context; FSGroup deliberately diverges from the
script's 3000 so it matches the `1100:2000` ownership of the EDI store fsrest shares
with `bcce-is` (BCCE-6027 / S-4 — see `../PARITY.md`). `fsGroupChangePolicy` defaults
to `OnRootMismatch`, which avoids a recursive chown of the whole store on every pod
start. Container-level `securityContext` is empty by default and can be opted into via
`securityContext`.

## ConfigMap Checksum Rolling Updates

The pod template includes a SHA256 `checksum/config` annotation of the ConfigMap.
When the EDI directory configuration changes during `helm upgrade`, the checksum
annotation changes and Kubernetes performs a rolling restart automatically. No
additional configuration is required.

## Logs (Real-time / History)

*BCCE-6563.* Two halves, and both are needed for fsrest's lines to reach the instance's
**Logs** tab on the Control Plane:

- **The image** (built by tp-iapp-bc-buildpack with BCCE-6563; the catalog's
  `1.2.0.028-CP-T06` and earlier predate it) normalises fsrest's console into **one format**,
  on **every install** (standalone included):

  ```
  yyyy-MM-ddTHH:mm:ss,SSS LEVEL [comp] message
  ```

  LEVEL is one of `INFO WARN DEBUG ERROR FATAL VERBOSE`. Real-time reads the console; this
  shape is one the CP log service recognises as the start of a record, which FsREST's own
  `LOG: <UTC time> …` lines are not. The same bytes are appended to `$FSREST_LOG_FILE` when
  it is set (rotated at 20 MB to `fsrest.log.1..3`, three kept).
- **The chart**, when `global.logging.fluentbit.enabled` is true (the instance's Fluent Bit
  switch, BCCE-6564), adds the shared `fluent-bit` sidecar, the `bcce-logs` emptyDir and
  `FSREST_LOG_FILE=/bcce-logs/fsrest.log`. The sidecar ships the file to the Data Plane
  collector, which is what History reads. There is no per-service switch. With the gate off the rendered manifests are unchanged, and the
  console is still in the one format.

**What goes into the stream.** FsREST's `LOG:` lines (comp = their leading `XX:` tag, e.g.
`[RA]`, `[TTM]`, else `[fsrest]`; time converted from UTC to container-local); Tomcat's own
lines (comp = thread; `SEVERE`→`ERROR`, `WARNING`→`WARN`, `INFO`/`CONFIG`→`INFO`,
`FINE*`→`DEBUG`), **including Tomcat's `[localhost]` logger**, which used to go only to
`logs/localhost.<date>.log` — the image now also sends it to the console through a generated
copy of `logging.properties` in `/tmp/fsrest-juli/` (the file is still written); and the
Instream engine's `instream.log` as `[instream]`. An operator-set `CATALINA_LOGGING_CONFIG`
(or `LOGGING_CONFIG=-D…`) is left alone and wins.

**How a level is chosen.** FsREST does not put a severity on its `LOG:` lines, and
`fsrest.logLevel` is a verbosity threshold (see `OVERRIDABLE_VALUES.md` §4a), so the image
decides from the text, in this order:

1. **ERROR** when the line contains one of: `ErrorMessage = '` followed by a non-empty value,
   `completed with errors`, `"event_status":"FAILED"`, `Job Rejected`, `Job Creation error`,
   `Exception`, or a letter followed by ` Error: ` (never a bare "Error").
2. **WARN** when it contains `cancelled because`.
3. **INFO** for the engine banners `RA: testInstreamEngine` / `RA: testTranslatorEngine`.
4. **INFO** for every other `LOG:` line, **at every `fsrest.logLevel`**.

Also **ERROR**, regardless of level: an engine-load failure — a line beginning
`$$$$$ iStatus = -` or `$$$$$ tStatus = -` (e.g. `… iVersion = 'Error: Can't find Instream
C++ Library …'`) — and an unprefixed Java throwable header (`java.….SomethingException: …`;
its indented `at …` lines stay with it). The healthy `$$$$$ iStatus = 1 …` lines are not
errors.

**Dumps.** FsREST prints multi-line dumps with no prefix. An indented or blank line stays
with the record above it while that record is still open (see *Whole entries*). An unindented unrecognised line stays with it only if it arrived
in the same second as the previous line — and, at `fsrest.logLevel` 0 or 1, only if the
record above is not a WARN or ERROR, so error records stay clean. Otherwise it starts a
**`DEBUG [fsrest]`** record stamped `<arrival second>,000`.

**Whole entries.** The image writes each entry, its first line and every line that belongs
to it, to the console and to `fsrest.log` in one go once the entry is complete: when the
next entry starts, or after about half a second with no new line. An entry therefore shows
in Real-time up to about a second after FsREST printed its last line. A line that belongs to
an entry already written (FsREST paused in the middle of a dump) starts a new entry with
the same level and component, so the log shipper never receives a line without its
timestamp and level. Without this, the Fluent Bit sidecar, which sends what it has every
second, cut slowly printed dumps in two, and the Control Plane's log collector rejected the
header-less half together with the rest of its batch (BCCE-6563, measured on a CP data plane).

**Masking.** In callback dumps, a non-empty `secValue` / `secValue2` value is replaced by
`'****'` on the console and in the file alike; empty `''` values are left as they are. Message
text is otherwise never altered.

**Getting the vendor console back.** `env: [{name: FSREST_LOG_FORMAT, value: raw}]` gives
back the vendor console: no formatter, no `fsrest.log`, no masking, and Tomcat's
`[localhost]` logger file-only again. Only the start script's own few lines stay in the new
format, plus one `WARN [start]` line saying raw is on. The sidecar, if rendered, then has nothing to ship.

**Known limits.**

- **Time zone:** times are container-local, written without a zone, and the CP reads them as
  UTC. They are right in Real-time / History only when the pod runs in UTC, which is the
  default; a `timezone` / `global.timezone` other than UTC shifts them by the offset.
- Severity is inferred from text until FsREST emits its own: a genuine warning without a
  known phrase shows as INFO. At level 1 a failed job may print only a WARN
  (`… cancelled because …`); its full detail needs Debug (`fsrest.logLevel: "5"`).
- At level 0 or 1, an ERROR line whose message continues on an unindented next line is
  split: the continuation becomes its own DEBUG record. Dumps of concurrent jobs that arrive
  in the same second can share one record.
- **bcce-as and bcce-pmp** Real-time is a separate defect, not fixed here.

## Uninstalling

```bash
helm uninstall fsrest --namespace bcce
```
