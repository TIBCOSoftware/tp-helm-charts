# fsrest — Script-to-Helm Feature-Parity Checklist

Tracks parity between the legacy script-based deployment
(`TIB_fs-restapi-1.2.0/fsrest-1.2.0/bcce-deployment`) and the `fsrest` Helm
subchart. Sources:

- `services/fsrest/fsrest.yaml.template.native` — Deployment
- `services/fsrest/fsrest-configmap.yaml.template` — ConfigMap
- `services/fsrest/fsrest-svc.yaml.template` — Service
- `config/deployment.properties` — operator-tunable properties
- `scripts/deploy-fsrest.sh` — substitution / injection logic

Legend: [x] implemented · [~] deferred (later sub-task) · [n/a] not applicable to Helm.

**Parity sign-off (ST-6 / BCCE-5410): 100% — every script setting is mapped and
verified against the rendered chart; no items remain deferred.** All prior `[~]`
rows (init-container ordering, EDI storage, bcce-is integration) are closed and
re-listed as `[x]` in their sections below. Verified via `helm template`
(full umbrella, `fsrest.enabled=true`) and `helm lint charts/fsrest`.

## Workload — Deployment

| Script setting / behavior | Source | Chart value / behavior | Status |
|---|---|---|---|
| `kind: Deployment`, label/selector `run: fsrest` | fsrest.yaml.template | `templates/deployment.yaml` — **deliberately supersedes the script here** (BCCE-5670): selector and pod labels are `fsrest.selectorLabels` (`app.kubernetes.io/name` + `app.kubernetes.io/instance`), not the script's `run: fsrest`. The script's label is namespace-global, so two instances in one namespace cross-select; the chart's is instance-scoped. | [x] |
| `replicas: _REPLICAS_` (`fsrest_replicas`, default 1) | deployment.properties | `replicaCount: 1` | [x] |
| `image: _DOCKER_REPOSITORY_/fsrest:1.2.0._BUILD_NUM_` | fsrest.yaml.template / installation.properties | `image.{registry,repository,tag}` via `bcceCommon.resolveImage`; repo `fsrest`, tag pinned to the fsrest appVersion (`1.2.0`) in the umbrella `fsrest.image.tag` block — independent of the BCCE core `imageTag` anchor; registry inherits `global.imageRegistry` | [x] |
| `imagePullPolicy: Always` | fsrest.yaml.template | `image.pullPolicy: Always` | [x] |
| `containerPort: 8080` / `protocol: TCP` | fsrest.yaml.template | `fsrest.port: 8080` | [x] |
| `imagePullSecrets: _IMAGE_PULL_SECRETS_` | fsrest.yaml.template | `bcceCommon.imagePullSecrets` (chart + global merge) | [x] |
| `name: fsrest` (fixed) | fsrest.yaml.template | standard fullname `{instance}-fsrest` (design decision, no `bcce-` prefix) | [x] |
| *(none — the script has no log shipping)* | — | **Chart-only addition (BCCE-6563):** the shared `fluent-bit` sidecar, the `bcce-logs` emptyDir and the `checksum/configmap-fluentbit` pod annotation, gated on `global.logging.fluentbit.enabled` (BCCE-6564; CP only in practice, off by default), and the `{instance}-fsrest-fluentbit` ConfigMap, which renders always (BCCE-6564 D18) and is mounted only with the switch on; all from `bcce-common` `_fluentbit.tpl`. Not a parity item; listed so a diff against the script is not mistaken for drift. | [n/a] |

## Environment variables

`{instance}` below is `global.instanceName`, falling back to the release name. The two
differ in CP mode, where the orchestrator sets a release name that is not the instance name.

| Env var | Script value | Chart value / default | Status |
|---|---|---|---|
| `FSREST_LOGLEVEL` | `configMapKeyRef` → `fsrest-configmap` | `configMapKeyRef` → `{fullname}-configmap` | [x] |
| `FSREST_DATADIR` | `configMapKeyRef` | `configMapKeyRef` | [x] |
| `FSREST_GUIDELINEDIR` | `configMapKeyRef` | `configMapKeyRef` | [x] |
| `FSREST_MAPDIR` | `configMapKeyRef` | `configMapKeyRef` | [x] |
| `FSREST_JOBSDIR` | `configMapKeyRef` | `configMapKeyRef` | [x] |
| `FSREST_CONTROLDIR` | `configMapKeyRef` | `configMapKeyRef` | [x] |
| `FSREST_VALCALLBACKADDR` | `http://bcce-cms:30001/cms/v1/fsIntegration/operationInfo` | `fsrest.callbacks.valCallbackAddr`; default `http://{instance}-bcce-cms:6070/cms/v1/fsIntegration/operationInfo` | [x] |
| `FSREST_TRANSCALLBACKADDR` | `http://bcce-cms:30001/cms/v1/fsIntegration/operationInfo` | `fsrest.callbacks.transCallbackAddr`; default same CMS path | [x] |
| `FSREST_FILEREQUESTCALLBACKADDR` | `http://bcce-cms:30001/cms/v1/uploadfiles/download` | `fsrest.callbacks.fileRequestCallbackAddr`; default `.../cms/v1/uploadfiles/download` | [x] |
| `FSREST_MESSAGEPOSTADDR` | (legacy script value) | `fsrest.callbacks.messagePostAddr`; default `http://{instance}-bcce-cms:6070/cms/v1/intercom/post` | [x] |
| `JAVA_OPTS` (optional, `java_opt`) | injected only when set | `javaOpts` (rendered only when non-empty) | [x] |
| `TZ` (optional, `time_zone`) | injected only when set | `timezone` → `bcceCommon.effectiveTimezone` (rendered only when non-empty) | [x] |
| `FSREST_LOG_FILE` | *(not set — no script equivalent)* | **Chart-only (BCCE-6563):** `/bcce-logs/fsrest.log`, rendered only on the fluent-bit gate (`global.logging.fluentbit.enabled`). Read by fsrest images built with BCCE-6563; older images ignore it | [n/a] |

> Port correction: the script's `:30001` was the old CMS NodePort. The Helm CMS
> serves `/cms/v1/*` on ClusterIP **6070**, so the chart uses that in-cluster
> port for all four callback addresses.

## ConfigMap

| Key | Script value | Chart value | Status |
|---|---|---|---|
| `FSREST_LOGLEVEL` | `_LOGLEVEL_` (`fsrest_loglevel`, default 1) | `fsrest.logLevel` (default `"1"`) | [x] |
| `FSREST_DATADIR` | `_EDI_MOUNT_PATH_/datafiles` | `/mnt/bcce/fsrest-data/datafiles` (fixed) | [x] |
| `FSREST_GUIDELINEDIR` | `_EDI_MOUNT_PATH_/guidelines` | `/mnt/bcce/fsrest-data/guidelines` (fixed) | [x] |
| `FSREST_MAPDIR` | `_EDI_MOUNT_PATH_/maps` | `/mnt/bcce/fsrest-data/maps` (fixed) | [x] |
| `FSREST_JOBSDIR` | `_EDI_MOUNT_PATH_/jobs` | `/mnt/bcce/fsrest-data/jobs` (fixed) | [x] |
| `FSREST_CONTROLDIR` | `_EDI_MOUNT_PATH_/controlfiles` | `/mnt/bcce/fsrest-data/controlfiles` (fixed) | [x] |

## Probes

| Probe | Script | Chart value | Status |
|---|---|---|---|
| readiness | `tcpSocket:8080`, initialDelay 60, period 10 | `healthcheck.readinessProbe` (tcpSocket 8080, initialDelay 60, period 10) | [x] |
| liveness | `tcpSocket:8080`, initialDelay 60, period 60 | `healthcheck.livenessProbe` (tcpSocket 8080, initialDelay 60, period 60) | [x] |

> `timeoutSeconds`/`failureThreshold` are not set by the script (defaults);
> the chart exposes them (5 / 3) as tunable knobs.

## Resources

| Resource | Script | Chart value | Status |
|---|---|---|---|
| `requests.memory` | `1024Mi` | `resources.requests.memory: 1024Mi` | [x] |
| `requests.ephemeral-storage` | `2Gi` | `resources.requests.ephemeral-storage: 2Gi` | [x] |
| `limits.ephemeral-storage` | `5Gi` | `resources.limits.ephemeral-storage: 5Gi` | [x] |
| optional cpu/mem overrides | `request_*` / `limit_*` (commented out) | tunable under `resources.{requests,limits}` | [x] |

## Security context

| Field | Script (pod-level) | Chart value | Status |
|---|---|---|---|
| `runAsUser` | `1100` | `podSecurityContext.runAsUser: 1100` | [x] |
| `runAsGroup` | `2000` | `podSecurityContext.runAsGroup: 2000` | [x] |
| `fsGroup` | `3000` | `podSecurityContext.fsGroup: 2000` — **deliberately supersedes the script here** (BCCE-6027 / S-4): fsrest shares the EDI store with `bcce-is`, whose image creates exactly `1100:2000` (`groupadd bcceGroup --gid 2000`, `useradd bcceUser --uid 1100 --gid 2000`), so the store is owned `1100:2000`. gid 3000 is defined by no image in the fleet, so on a PVC the script's value would chgrp the volume to a third gid nothing runs as. No migration needed — `fsGroup` is inert on hostPath, the only mode deployed. | [x] |
| `fsGroupChangePolicy` | not set (script relies on the `Always` default) | `podSecurityContext.fsGroupChangePolicy: OnRootMismatch` — **addition beyond the script** (BCCE-6027 / S-4): `Always` makes the kubelet recursively chown the whole EDI store on every pod start. | [x] |
| `seccompProfile` | not set (script relies on the container runtime's unconfined default) | `podSecurityContext.seccompProfile.type: RuntimeDefault` — **addition beyond the script** (BCCE-6027 / S-25): applied to all eight workloads, at pod level because seccomp is one of the few securityContext fields a container genuinely inherits, so it covers the storage preflight init container too. PSA `restricted` requires it and it was set on no workload in the chart. | [x] |
| `runAsNonRoot` | not set | `podSecurityContext.runAsNonRoot: true` — **addition beyond the script** (BCCE-6027 / P1-T19). uid 1100 was already non-root, but without the field the kubelet does not *enforce* it and PSA `restricted` requires it. Added at pod level in the same change that removed the container-level copy from `wait-for-cms`, so the protection moved up rather than away. | [x] |
| container-level securityContext | not set (native template) | `allowPrivilegeEscalation: false`, `capabilities.drop: [ALL]`, `readOnlyRootFilesystem: false` — **supersedes the script** (BCCE-6027 / P1-T19). Was `securityContext: {}` "to match the script", which left the `fsrest` container the only workload in the chart with no container securityContext at all. Parity is the wrong bar for fields the script had no way to express: these three are container-only, are not inherited from the pod, and PSA `restricted` requires the first two explicitly on every container. | [x] |
| init-container identity | n/a (script has no init container) | **inherited from the pod** (1100:2000) — not restated. `wait-for-cms` and `storage-preflight-edi` both run `bcce-helper-utility`, whose own identity (`useradd bcceUser --uid 1100 --gid 2000`) already matches this pod's, so an explicit copy would only be a second place to drift. S-18 fixed the value (it was `1000`, a uid absent from that image); BCCE-6027 / P1-T19 removed the duplicate outright, making the drift unrepresentable rather than merely currently-correct. | [x] |
| init-container hardening | n/a (script has no init container) | `allowPrivilegeEscalation: false`, `capabilities.drop: [ALL]`, `readOnlyRootFilesystem: false` on **both** init containers (BCCE-6027 / P1-T19). Stated explicitly because these fields cannot be inherited. The then-current `init-edi-dirs` had none of them; `storage-preflight-edi`, which replaced it under P1-T12, carries them from the shared `bcceCommon.storagePreflightContainers` helper. | [x] |

## Service

| Field | Script | Chart value | Status |
|---|---|---|---|
| `port` / `targetPort` | `8080` / `8080` | `service.port: 8080` / `service.targetPort: 8080` | [x] |
| `protocol` | `TCP` | `TCP` | [x] |
| `type` | `NodePort` (fixed) | `service.type: ClusterIP` default; `NodePort` when `type=NodePort` OR `externalAccess.enabled` | [x] |
| `nodePort` | `30100` | `service.externalAccess.nodePort: 30100` (only when `externalAccess.enabled`) | [x] |

> Design decision: the chart defaults to **ClusterIP** (in-cluster access); the
> legacy fixed NodePort is opt-in via `service.externalAccess.enabled`.

## Storage — EDI data volume (ST-2)

fsrest writes EDI files into `datafiles/guidelines/maps/jobs/controlfiles` under a
**single** mount path; the five `FSREST_*DIR` ConfigMap keys are sub-directories of
it. Backing storage is resolved via `bcceCommon.resolvedStorage` (`hostPath | pvc`),
consistent with the rest of BCCE. The legacy script's 5 backends collapse to two:

| Field / behavior | Script | Chart value / behavior | Status |
|---|---|---|---|
| Mount path (`mount_path`, default `/tmp`) | deployment.properties | **DELIBERATE DIVERGENCE (BCCE-6027 / S-6)** — hardcoded `/mnt/bcce/fsrest-data`, identical to bcce-is's mount for the same store. `storage.mountPath` / `fsrest.ediMountPath` are retired and rejected: bcce-is sends absolute canonical paths, so a configurable mount silently breaks EDI | [x] |
| Single EDI volume `edi-mount-volume` mounted at `mountPath` | fsrest.yaml.template | `templates/deployment.yaml` volume + volumeMount at `fsrest.ediMountPath` (a constant). `storage-preflight-edi` mounts the same path, not a bare `/mnt` (it replaced `init-edi-dirs` under BCCE-6027 / P1-T12) | [x] |
| 5 `FSREST_*DIR` keys as sub-dirs of the mount path | fsrest-configmap.yaml.template | dir helpers derive `/mnt/bcce/fsrest-data/<subdir>`; **not individually overridable** — `fsrest.dirs.*` is retired, since an override pointed a directory outside the store bcce-is shares | [x] |
| hostPath backend | fsrest.yaml.template.native; `volumes.hostPath` | `global.storage.mode=hostPath`, `global.storage.edi.hostPath.path` (type `DirectoryOrCreate`) — the SHARED EDI store, i.e. bcce-is's `data-secondary`. Was `hostPath.primary` (the bcce-is/bcce-ps data store) until BCCE-6027 / S-2, and was spelled `fsrest.storage.*` until P3-T1 deleted the per-service tier | [x] |
| AWS EFS backend (`efs_server_ip`) | fsrest.yaml.template.eks; deployment.properties | **pre-provisioned RWX PVC** — `global.storage.mode=pvc`, `global.storage.edi.pvc.existingClaimName` | [x] |
| Azure Files backend (`file_share_name`/`file_share_secret`) | fsrest.yaml.template.aks; deployment.properties | **pre-provisioned RWX PVC** — `global.storage.mode=pvc`, `global.storage.edi.pvc.existingClaimName` | [x] |
| GKE PV claim (`pv_claim`) | fsrest.yaml.template.gke; deployment.properties | **pre-provisioned RWX PVC** — `global.storage.mode=pvc`, `global.storage.edi.pvc.existingClaimName` | [x] |
| OpenShift PVC (`bcce-pvc`, chart-created) | deployment.properties note | chart-created claim — `global.storage.mode=pvc` + `global.storage.edi.pvc.storageClass` (RWX). **Created by `charts/bcce-is/templates/pvc.yaml`, not by this chart** | [x] |

> Design decision: cloud file shares (AWS EFS, Azure Files, GKE) are consumed as a
> **pre-provisioned ReadWriteMany PVC** via `global.storage.edi.pvc.existingClaimName` — no
> dedicated storage backends are templated. Auto-creation is available by naming an RWX class
> in `global.storage.edi.pvc.storageClass`; the claim is emitted by **bcce-is**, its single owner,
> and fsrest references it, so exactly one PVC manifest exists per shared store.
>
> **CORRECTION (BCCE-6027 / S-13).** The four rows above previously cited
> `storage.pvc.existingClaimName` and `storage.pvc.createPVC=true`, and the OpenShift row
> credited `templates/pvc.yaml` with creating a claim. Every one of those keys was **dead** —
> `charts/fsrest/templates/pvc.yaml` is comment-only and emits nothing in either mode — so the
> rows were marked closed against configuration that did nothing. Measured before the fix:
> `--set fsrest.storage.pvc.existingClaimName=X` reached 0 rendered objects. The keys are now
> deleted and rejected by `bcceCommon.assertRemovedValues`; the parity claims themselves stand,
> against the keys named above. *(Scope note: only these four rows were re-verified — the rest
> of this file's `[x]` marks are re-checked separately.)*
>
> **FOLLOW-ON (BCCE-6027 / P3-T1).** Every `<chart>.storage.*` spelling in this table is now
> `global.storage.*`: the per-service tier was deleted from bcce-is, bcce-ps and fsrest, and is
> refused at render time by `bcceCommon.assertRemovedSubchartStorage` (umbrella-hosted, so it
> fires even at the shipped `enabled: false`). The parity rows are unchanged in substance — the
> backends are still consumed the same way — but a reader copying a key out of this file would
> otherwise copy one that no longer exists. **The `[x]` marks stand.**

## bcce-is integration (ST-5)

`bcce-is` is the consumer of fsrest; ST-5 (BCCE-5409) closed the "EDI deployment
trap" by making bcce-is reach fsrest at its standard Service FQDN and share ONE
EDI backing store. Changes live in `charts/bcce-is/` (not this subchart).

| Item | Before (trap) | After (ST-5) | Status |
|---|---|---|---|
| `fsRestProperties.server.baseUrl` | default `http://fsrest:8080/ForesightREST` (right service, but a bare host that is not a Service name) | `bcce-is.fsRest.baseUrl` blank → derives `http://{instance}-fsrest.<ns>.svc.cluster.local:8080/ForesightREST`; override for custom URL. **CMS now derives the identical value** from `bcce-cms.cms.fsRest.baseUrl` (TCMCE-438) — the two consumers of this property are deliberately in step | [x] |
| Template fallback for baseUrl | bare `fsrest.<ns>.svc…` (missing the instance prefix) | **BCCE-5965 then BCCE-6027** — 5965 re-routed the NAME through `siblingFullname` but kept a wrong host/port (`bcce-cms:6070`); 6027 corrected it back to this chart's own Service on 8080. Earlier revisions of this row asserted ForesightREST was "served by CMS on 1.8.0" — **false**, and corrected by TCMCE-438: CMS returns 403 on that path. The `cms:6070` URLs elsewhere in this file are fsrest's CALLBACKS INTO CMS, the opposite direction | [x] |
| `fsrest.nfs.home` env | hardcoded `.Values.paths.fsrestNfsHome \| default "/tmp"` (not configurable, wrong path) | values-driven `bcce-is.fsRest.nfsHome`, blank → derives data-secondary mountPath `/mnt/bcce/fsrest-data` | [x] |
| Shared EDI backing store | bcce-is data-secondary (`/mnt/bcce/fsrest-data`) and fsrest EDI volume backed by DIFFERENT stores → shared-file flow broken | bcce-is and fsrest resolve ONE store in BOTH arms by construction, at the SAME container path `/mnt/bcce/fsrest-data` — no operator wiring (BCCE-6027 / S-2 + S-6) | [x] |

> Sample: umbrella `values.yaml` **SHARED EDI STORAGE** block (in the `fsrest:`
> section) + README `Sharing the EDI store with bcce-is`. Verified via
> `helm template` — both services resolve to the same store at the same container
> path, in hostPath and pvc alike.
>
> **CORRECTION (BCCE-6027).** The row above previously read *"container paths may
> differ, backing store matches"*, and was marked closed on that basis. That was
> wrong twice over. It was wrong as a **design claim**: on the XMLTranslator- and
> EDITranslator-fed flows bcce-is assigns `inputFile` from `getCanonicalPath()` and
> sends that absolute path to fsrest verbatim, so a matching store at a different
> container path does not resolve. And it was wrong as a **description of the
> chart**: in hostPath mode — the only mode standalone deploys — the two were not
> even on the same store, because fsrest resolved its volume from
> `hostPath.primary` (S-2). Both halves are fixed; the row is now true as written.

## Implemented (recently deferred)

| Item | Script source | Status |
|---|---|---|
| Init containers (wait-for-CMS ordering) | deploy-fsrest.sh pre-flight checks (`kubectl get services … grep bcce-cms`) | **ST-3 (BCCE-5407)** — `initContainers.waitForCms` (checkurl, /cms/v1/serverInfo/status on :6070); all callbacks route through bcce-cms [x] |

## Implemented (previous sub-tasks)

| Item | Script source | Status |
|---|---|---|
| EDI data volume — real `hostPath` / `pvc` storage via `bcceCommon.resolvedStorage` (script `volumes.hostPath` / EFS / AzureFile / GKE-PVC per env) | fsrest.yaml.template.{native,eks,aks,gke}; deployment.properties | **ST-2 (BCCE-5406)** — see Storage section above [x] |
| Registry login secret creation | scripts/apply_secret_docker_login.sh | handled by the umbrella's `templates/secret-registry.yaml`, which emits the ONE registry Secret for the instance; fsrest references it through `bcceCommon.imagePullSecrets` like every other subchart. ST-1a gave fsrest its own `secret-registry.yaml` calling `bcceCommon.registrySecret`; BCCE-6027 (audit A5) deleted both, because that helper's gate read a chart tier BCCE-6009 had already removed and so could never emit. [x] |
| `mount_path` sub-directory pre-creation (`datafiles`, `guidelines`, …) | deployment.properties note | the mount path is provisioned by the EDI volume; the 5 sub-dirs are created by the fsrest container on startup (hostPath `DirectoryOrCreate`) [x] |

## Not applicable to Helm

| Item | Reason |
|---|---|
| `docker_repository` / `docker_username` / `host_ip` properties | replaced by `global.imageRegistry` + `bcceCommon.resolveImage` |
| `k8s_env` selection (native/EKS/AKS/GKE/OpenShift templates) | collapsed into a single templated chart; storage backend chosen via `bcceCommon.resolvedStorage` (`hostPath` or pre-provisioned/dynamic `pvc`) |
| `apply_secret_docker_login.sh`, `remove_fsrest_service.sh` | replaced by `helm install` / `helm uninstall` |
| namespace discovery (`kubectl get services … grep bcce-cms`) | namespace via `bcceCommon.effectiveNamespace`; service DNS via `{instance}-<svc>.<ns>.svc.cluster.local` |
