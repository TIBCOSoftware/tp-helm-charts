# BCCE Runtime Supplements — Image Contract

> Jira: **BCCE-5664** (sub-task of **BCCE-5660**) · epic **BCCE-4742** · documents
> the BCCE **1.8.0** chart

**Runtime supplements** are the user-supplied JDBC drivers (MySQL, Oracle, MSSQL)
plus **FESI** that the BCCE service images reference on their classpath but may
ship **absent**. Users package these jars into their own OCI image; BCCE delivers
them into each service at runtime on a dedicated **`supplements`** channel — the
same mechanism, and the same two delivery modes, used for protocols.

**Three services consume the channel: `bcce-cms`, `bcce-is`, `bcce-ps`.** No
other subchart carries it. (`bcce-aus`, `auditsafe-ds` and `auditsafe-ws` did in
1.7.x; 1.8.0 consolidated them away — AUS and AuditSafe-Dataserver into CMS,
AuditSafe-Webserver into AS/PMP.)

> **This layout is version-less.** It supersedes the earlier `<version>`-path
> layout: the in-image payload path is **fixed** and carries **no `<version>`
> subdirectory**, and `global.supplements[]` takes **no `version` field**.
> `VERSION` still names the source tarball; it no longer names a destination
> directory. The **protocols** channel is different and still carries `version` —
> see §5.

The canonical, buildable reference bundle is **`bcce-supplements`** (BCCE-5642),
under `tp-iapp-bc-buildpack/protocol-image-builder/bcce-supplements`. Examples
below are taken from it and were checked against the built image.

---

## 0. Hard precondition — the service image must carry the artifacts lib

> ### 🔴 Read this before anything else in this document
>
> **The chart only mounts the payload. Something inside the service image has to
> ingest it, and not every BCCE service image contains that something.** If it is
> absent, the entire channel is **inert and completely silent**: the volumes mount,
> the pods go Ready, nothing is installed, and **no error or log line is produced
> anywhere**. Everything else in this document will appear to work.
>
> The ingest chain is `CMD` → `scripts/start.sh` → `scripts/artifactshandler.sh` →
> `scripts/bcce-artifacts-lib.sh`. An image whose `CMD` runs the service binary
> directly never enters it.
>
> **Check every service image before relying on the channel:**
> ```bash
> for svc in bcce-cms bcce-is bcce-ps; do
>   docker run --rm --entrypoint sh <registry>/$svc:<tag> \
>     -c "ls /usr/$svc/scripts/artifactshandler.sh" 2>&1 | tail -1
> done
> ```
> A `No such file` means that service will ignore everything you mount. Confirm
> the entrypoint too — it must be the start script, not the binary:
> ```bash
> docker inspect <registry>/bcce-is:<tag> --format '{{json .Config.Cmd}}'
> # want: ["/usr/bcce-is/scripts/start.sh"]
> # inert: ["/usr/bcce-is/bin/bcce-is"]
> ```
>
> **Measured 2026-08-22 — this is not hypothetical.** `bcce-is`, `bcce-cms` and
> `bcce-ps` at tags **`1.8.0` and `1.8.0.002` do not contain the lib** and run the
> binary directly. The CP-buildpack tags (`1.7.1.003-bcce5565`, `-IV`, `-IV.IN`)
> do contain it and run `scripts/start.sh`. **Following this document end to end
> against the 1.8.0 tags produces a fully green install that ingests nothing.**

---

## 1. Delivery modes — one key per artifact kind

Supplements and protocols are delivered **independently**, by two separate keys:

```yaml
global:
  protocolDeliveryMode:   imageVolume   # imageVolume (default) | initContainer
  supplementDeliveryMode: imageVolume   # imageVolume (default) | initContainer | artifactManager
```

Each key applies to all three services at once. `artifactManager` is valid on the
**supplement key only** (§1a) — protocols ship as OCI images and have no Artifact
Manager arm, so the protocol key rejects that value outright.

> ⚠️ **`global.artifactDeliveryMode`, the single key these two replaced, is RETIRED**
> (BCCE-5896) and hard-fails at `helm template` with a migration message naming both
> replacements. Copying your old value into both keys reproduces your previous
> behaviour exactly. It fails loudly rather than mapping forward silently because an
> operator carrying `initContainer` — on Docker Desktop, or any pre-1.35 cluster —
> would otherwise be moved back onto image volumes their cluster cannot mount, and the
> first symptom would be pods that never start, for a reason nothing connects to a
> values file they did not change.

The two image-backed modes behave exactly as they always have:

| | `imageVolume` (**default**) | `initContainer` |
|---|---|---|
| Mechanism | Kubernetes `image` VolumeSource — the kubelet mounts the image's filesystem directly | One init container per artifact `cp -r`s the payload into an `emptyDir` |
| Kubernetes floor | **>= 1.35** (the image VolumeSource; GA and confirmed on 1.36) | none — works on any supported cluster |
| Container runtime | containerd 2.x / CRI-O | any |
| Artifact image must contain `cp` | **no** — the image is never executed, so a `FROM scratch` data-only image works | **yes** — the image becomes the init container's runtime |
| Pod `volumes[]` entry | `image: {reference, pullPolicy}` | `emptyDir: {}` |
| `volumeMounts[].subPath` | emitted | **not** emitted |
| Wrong `protocols[].version` | **`ImageVolumeMountFailed` at container create → `CreateContainerError`, pod never starts** | **`cp` exits 1 → `Init:Error`, pod never Ready** |
| Startup cost | one image pull per artifact, then a mount | one image pull **and** a full copy per artifact, serialised as init containers before the main container starts |

Mount paths are **identical in both modes** — `/app/artifacts/supplements/<id>`
and `/app/artifacts/protocols/<id>-<version>` — so the base image's ingest logic
does not know or care which mode is in use.

**Choosing:** leave both at `imageVolume`. Switch a key to `initContainer` only
when the target cluster cannot provide image volumes — a pre-1.35 Kubernetes, or a
non-containerd runtime such as Docker Desktop with `cri-dockerd`. That constraint is
a property of the cluster, so in practice both keys move together:

```yaml
global:
  protocolDeliveryMode:   initContainer
  supplementDeliveryMode: initContainer
```

## 1a. `artifactManager` — supplements the user uploaded

Set `supplementDeliveryMode: artifactManager` and each supplement entry names
**files** instead of an image, plus the **stagingPath** they were uploaded to. An
init container delivers them into the same `emptyDir` the `initContainer` mode
fills, so ingest is unchanged:

```yaml
global:
  supplementDeliveryMode: artifactManager
  cp:
    dataplaneId: <injected by the CP recipe>       # required in this mode
  supplements:
    - id: supplements
      files:                                        # every file, manifest included
        - name: mysql-connector-j-26.10.0.jar
          md5: 3f1a…                                # 32 lowercase hex, from the upload
        - name: supplements.json
          md5: 9c20…
      # where the wizard staged them on the CP file server; required in this mode
      stagingPath: bcce-uploads/<subscriptionId>/<dataPlaneId>/<uploadId>
```

**The init container does the whole delivery, in three phases.** Artifact Manager only
ever holds what something told it to fetch, and its two endpoints are not symmetric:

| Call | Meaning |
|---|---|
| `GET /v1/files?targetPath=…` | a pure **read** of something AM already holds |
| `POST /v1/artifacts` | the **trigger** — "fetch these from the Control Plane and store them under `targetPath`" |

So the container reads and **verifies** first; only if a file is missing *or does not
match its digest* does it POST; then it reads and verifies again, and anything still
wrong fails the pod. Reading first is what lets a supplement survive an Artifact
Manager that was re-created or a data plane rebuilt from scratch — nothing has to
have been published ahead of provisioning — and verifying is what stops AM's "I have
a file of that name" from being mistaken for "I have your file".

Read back from `http://artifactmanager.<namespace>.svc.cluster.local:7813/v1/files`,
under `<dataplaneId>/user/bcce/supplements/<instance>/<id>/current/<file>`. ⚠️ The
POST names the **parent** of that path — AM appends `<id>/current` itself. Artifact
Manager is present because BCCE declares `dependsOn: INTEGRATIONCORE`, which the
orchestrator auto-provisions; no new DP-side component is involved. The init
container runs the **service's own image** — already pulled for the main container,
so it costs no extra pull and needs no additional registry or pull secret.

Six things to know before using it:

- **`files` entries are `{name, md5}` pairs, and bare filenames are rejected.** The
  digest is not optional and not derivable here: it is computed by the CP web-server
  while the upload streams in and written into the recipe by the wizard, which is the
  only way it can come from *outside* the fetched set. `supplements.json` cannot
  vouch for itself — it is one of the files being fetched. An instance carrying the
  old bare-string shape fails the render with a message saying so; re-provision it,
  or re-upload the supplement, from a wizard new enough to send digests.
- **`files` is also part of the change detector.** The payload lives outside the
  release, so only what appears in these values can roll the pods. Every upload gets
  a fresh random `uploadId` and therefore a new `stagingPath`, and a changed file
  changes its `md5` — so the same filename carrying new bytes now rolls the pods,
  which it did not before. Even when nothing rolls, a pod that restarts re-verifies.
- **`stagingPath` must be bare** — `bcce-uploads/…/<uploadId>`, no leading or trailing
  slash. The chart adds the slashes AM's URL concatenation needs. Get that wrong and
  the Control Plane answers `401`, which AM stores *as the artifact* while still
  reporting success — the case the digest check exists to catch.
- **An image-backed source (`repo` + `tag`) on an entry is ignored in this mode**, not
  rejected. Nothing pulls it.
- **A missing file fails the pod, deliberately.** Artifact Manager answers a missing
  file with HTTP **500**, not 404, and the fetch uses `curl -f` so the init container
  stops rather than writing the error body into a file named like a jar. The failure
  message distinguishes "AM refused the fetch" from "AM accepted it and still has
  nothing", and names the remedy for each.
- **A file of the right name but the wrong bytes also fails the pod**, with its own
  diagnosis and expected-vs-actual digests. Two things produce it: AM stored a fetch
  error page, or **the instance name was reused** — AM's path is keyed on the instance
  name, so an instance deleted and recreated under the same name reads back the
  previous upload. The init container re-fetches once before giving up; clearing a
  stale copy that survives that is an operator action (delete it from AM, or use an
  instance name that has not been used before).

### Ways to get this wrong quietly

- **A typo'd mode *key* renders silently.** `global.protocolDeliverymode`
  (lowercase `m`) renders `rc=0` with the default `imageVolume` behaviour and no
  warning, because `global` does not set `additionalProperties: false`. A wrong mode
  *value* is caught loudly, by the schema and by the template — both keys declare
  their own enum, so `artifactManager` on the protocol key is rejected rather than
  quietly ignored. **Check the key spelling, not just the value.**

- **`initContainers.enabled: false` orphans the mounts in `initContainer` mode.**
  `bcce-is` and `bcce-ps` gate their whole `initContainers:` block on
  `.Values.initContainers.enabled` (default `true`), and the artifact init
  containers sit inside that gate. **This is a per-subchart value** —
  `bcce-is.initContainers.enabled`, `bcce-ps.initContainers.enabled`. A root-level
  `initContainers.enabled: false` sets it on the umbrella, which no subchart
  reads, and changes nothing. `bcce-cms` is not gated that way. Disable it in
  `initContainer` mode and IS and PS still emit their `emptyDir` volumes but not
  the init containers that fill them: the artifact directories mount **empty**,
  the pods start healthy, and the jars are simply absent. Every static gate —
  render, `kubeconform -strict`, Deployment dry-run, bare-Pod dry-run — accepts
  it. Harmless in `imageVolume` mode, where the volumes are self-populating.
  *(Measured with 2 protocols + 1 supplement configured globally: 9 `emptyDir`
  volumes across the three services, but only 3 init containers — CMS's.)*

  **The logs do not say "missing".** The `no protocols found…` branch fires only
  when the directory is *absent*; here the mounts exist and are merely empty, so
  the lib takes the **success** path and reports discovery:
  ```
  [protocols] discovered 2 volume(s): edi-1.6.1,ezcomm-1.7.0
  [protocols] staged edi-1.6.1 unknown
  ◻ edi-1.6.1 — no protocol.json, skipped
  [protocols] SUMMARY discovered=2 applicable=0 installed=0 skipped=2 failed=0 | jars_into_prot=0
  ```
  Grepping for "not found" returns nothing and the channel looks healthy. **The
  only honest tells are `unknown` where a version should be, `installed=0` and
  `jars_into_prot=0`** — check those three, not the absence of an error.

---

## 2. Folder structure (version-less)

The payload lives at the **fixed path** `/opt/tibco/bcce-supplements/` inside the
image — with **no `<version>` subdirectory**. It contains exactly two things:

1. one artifact archive `TIB_bcce-supplements_<x>.tar.gz`, and
2. `supplements.json` (the manifest).

Image-internal tree:

```
/opt/tibco/bcce-supplements/
├── TIB_bcce-supplements_<x>.tar.gz     # e.g. TIB_bcce-supplements_1.7.1.tar.gz
└── supplements.json
```

The tarball wraps a **single top-level directory** (the product name) which
contains a `jars/` folder with the individual driver/FESI jars:

```
TIB_bcce-supplements_<x>.tar.gz
└── bcce-supplements/            # single wrapper dir
    └── jars/
        ├── mysql-connector-j-26.10.0.jar
        ├── ojdbc8-23.26.3.0.0.jar
        ├── mssql-jdbc-13.6.0.jre11.jar
        └── fesi-1.1.5.jar
```

**Where the archive is unpacked.** The mount is **read-only**, so nothing is
extracted there. The service's artifacts lib copies the mounted directory into
its staging area (`$APP_HOME/resources/supplements/<dir>`) and unpacks it there
with `tar xzf --strip-components=1`, which strips the wrapper directory so
`jars/` lands at the **staging** root. The `src` paths in `supplements.json` are
written relative to that root (e.g. `jars/mysql-connector-j-26.10.0.jar`).

*Ground:* `Dockerfile.bcce-supplements` (`mkdir -p /opt/tibco/bcce-supplements`,
`COPY` of the tarball + `supplements.json`, `WORKDIR /opt/tibco/bcce-supplements`);
`build-supplements-image.sh` stages jars under `${staging}/${PRODUCT}/jars` and
runs `tar czf "TIB_${PRODUCT}_${VERSION}.tar.gz" -C "$staging" "${PRODUCT}"`;
`common/bcce-artifacts-lib.sh` `_ingest_supplements` (copy-then-extract into
`$STAGING`). The chart emits `subPath: opt/tibco/bcce-supplements` from
`charts/bcce-common/templates/_helpers.tpl` (`bcceCommon.artifactVolumeMounts`),
in `imageVolume` mode only.

---

## 3. `supplements.json` schema

```jsonc
{
  "id":          "<bundle id>",           // read back by the artifacts lib
  "displayName": "<human-readable name>",
  "description": "<free text>",
  "serviceFiles": {
    "<service>": [
      { "src": "jars/<name>.jar", "dest": "lib" }
    ]
  }
}
```

**`serviceFiles`** is keyed by the **exact service name**. On 1.8.0 there are
**three** consuming keys:

| Service key | Notes                     |
|-------------|---------------------------|
| `bcce-is`   | Interior Server           |
| `bcce-ps`   | Private Server            |
| `bcce-cms`  | Config Management Service |

The key must match the `SERVICE_NAME` the base image sets for itself; the lib
skips any bundle that declares no `serviceFiles` entry for the running service
(`◻ <id> <ver> — not applicable to <svc>, skipped`). **Keys for services that no
longer exist are therefore inert, not fatal** — which matters, because the
shipped canonical bundle still carries all six 1.7.x keys.

Per-entry fields:

- **`src`** — path to the file inside the **extracted** payload, e.g.
  `jars/mysql-connector-j-26.10.0.jar` (after `--strip-components=1`, `jars/` is at
  the staging root).
- **`dest`** — destination directory **relative to the service `APP_HOME`**, e.g.
  `lib`.
- **`op`** *(optional)* — read but **not honoured on the supplements channel**.
  `_install_supplements` always performs a copy. `op: append` is implemented for
  **protocols** only (`_install_protocols`). Do not rely on `append` here.

### The manifest is authoritative for `id` and `version`

The lib does **not** parse the mounted directory name for a version. It iterates
the mounted subdirectories and reads `id` and `version` from the manifest inside
each one (`jq -r '.id // empty'`, `jq -r '.version // .tag // "unknown"'`),
falling back to the directory name for `id` only.

**That is why the supplements path can be version-less at all.** Top-level
`version` / `tag` in `supplements.json` are used for logging and the install
summary; they play no part in mounting, which is driven entirely by the fixed
payload path plus the chart's `subPath`.

Note that the mount directory name comes from the **chart** value
`global.supplements[].id`, while the lib prefers the **manifest** `id`. Nothing
enforces that the two agree — keep them the same.

### Critical rule — jar names must match the classpath

Jar filenames **must exactly match the classpath entries** the base images
reference:

- `mysql-connector-j`
- `ojdbc8`
- `mssql-jdbc`
- `fesi` — **required only by `bcce-is` and `bcce-ps`**; do **not** list `fesi`
  under `bcce-cms`.

> **"Reference-but-omit" is a property of *your* image set, not of every BCCE
> image.** The CP buildpack base images name these jars on the classpath and ship
> them absent — that is the case this channel exists for. Images built from the
> BCCE product tree may already contain them, in which case the supplement copy
> is a harmless overwrite and adding the channel appears to do nothing. Check
> before assuming:
> ```bash
> docker run --rm --entrypoint sh <your-is-image> \
>   -c 'ls /usr/bcce-is/lib | grep -E "mysql-connector-j|ojdbc8|mssql-jdbc|fesi"'
> ```
> Measured against BCCE 1.8.0 product-tree images (`bcce-is`, `bcce-ps`): all
> four jars are **present**. Buildpack-built base images do not ship them — run
> the check above against your own image set rather than assuming either way.

### Canonical `supplements.json` — 1.8.0 shape

```json
{
  "id": "supplements",
  "version": "1.7.1",
  "tag": "1.7.1",
  "type": "GA",
  "displayName": "TIBCO BusinessConnect(TM) Container Edition - Runtime Supplements",
  "description": "Database drivers (MySQL, Oracle, MSSQL) and FESI delivered at runtime.",

  "serviceFiles": {
    "bcce-is": [
      { "src": "jars/mysql-connector-j-26.10.0.jar", "dest": "lib" },
      { "src": "jars/ojdbc8-23.26.3.0.0.jar",      "dest": "lib" },
      { "src": "jars/mssql-jdbc-13.6.0.jre11.jar", "dest": "lib" },
      { "src": "jars/fesi-1.1.5.jar",              "dest": "lib" }
    ],
    "bcce-ps": [
      { "src": "jars/mysql-connector-j-26.10.0.jar", "dest": "lib" },
      { "src": "jars/ojdbc8-23.26.3.0.0.jar",      "dest": "lib" },
      { "src": "jars/mssql-jdbc-13.6.0.jre11.jar", "dest": "lib" },
      { "src": "jars/fesi-1.1.5.jar",              "dest": "lib" }
    ],
    "bcce-cms": [
      { "src": "jars/mysql-connector-j-26.10.0.jar", "dest": "lib" },
      { "src": "jars/ojdbc8-23.26.3.0.0.jar",      "dest": "lib" },
      { "src": "jars/mssql-jdbc-13.6.0.jre11.jar", "dest": "lib" }
    ]
  }
}
```

Only `bcce-is` and `bcce-ps` include `fesi`.

> The bundle shipped today (`bcce-supplements:1.7.1.004`) still declares six
> `serviceFiles` keys — the three above plus `bcce-aus`, `auditsafe-ds` and
> `auditsafe-ws`. The three dead keys are skipped at runtime and cost nothing,
> but the bundle should be trimmed when the buildpack is moved to 1.8.0.

---

## 4. Chart input — `global.supplements[]` and what validates it

Each entry in the umbrella `values.yaml` has these fields:

| Field        | Required | Meaning |
|--------------|---|-------------------------------------------------------------|
| `id`         | **yes** | Bundle id; also the mount subdir under `/app/artifacts/supplements/`. Normally `supplements`. |
| `repo`       | **yes**, with `tag` | **Repository name only** — `bcce-supplements`, no registry host and no tag. BCCE-6322. |
| `tag`        | **yes**, with `repo` | The image tag, e.g. `1.7.1.004`. |
| `pullPolicy` | no | `Never` \| `IfNotPresent` (template default) \| `Always`. |

```yaml
global:
  supplements:
    - id: supplements
      repo: bcce-supplements
      tag: "1.7.1.004"
      pullPolicy: IfNotPresent
```

> **The chart composes the reference — BCCE-6322.** `repo` and `tag` are separate
> keys and the registry is prefixed by the chart, in `bcceCommon.artifactImage`,
> from `global.imageRegistry` or (cp mode) the orchestrator-injected
> `global.cp.containerRegistry`. There is **no pre-composed `image` key** on an
> artifact entry any more, and no per-entry registry override: a registry written
> into `repo` is double-prefixed, which is why `repo` carries a pattern that
> forbids `/`. See §6.

### What the schema validates

`values.schema.json` covers `global.supplements[]` (and `global.protocols[]`):

- Supplements: `required: ["id"]` **plus** `anyOf: [{required:[repo,tag]}, {required:[files]}]`
  — an entry needs a SOURCE, and the image-backed one is the **pair**. **No `version`**,
  and `additionalProperties: false`.
- `id`, `repo`, `tag`: `type: string`, `minLength: 1`. `repo` also carries
  `pattern: ^[a-z0-9][a-z0-9._-]*$`.
- `pullPolicy`: `enum: [Always, IfNotPresent, Never]`.

### What it does **not** validate — read this before trusting a green render

- **No shape constraint on `id`.** No `pattern`, no `maxLength`, no uniqueness.
  `id: EDI_HIPAA`, a duplicate `id`, a 64-character `id`, `id: "édi-café"` and
  `id: ../../etc` all pass schema and `helm template`, and are caught only at
  admission — the value becomes the Kubernetes volume name `supplement-<id>`
  (`protocol-<id>`), which must be an RFC-1123 label. Measured with
  `id: EDI_HIPAA`: `helm template` rc=0, then
  `volumes[N].name: Invalid value: "supplement-EDI_HIPAA"` on every Deployment.
  The index `N` varies by service — the artifact volumes are appended after each
  chart's own volumes, so it is not the same slot in CMS, IS and PS.
- **No shape constraint on `protocols[].version`.** Path traversal via `version`
  is **open**, not fixed. `version: "1.6.1/../../.."` renders `rc=0` and emits
  `subPath: opt/tibco/bcce-protocol/edi/1.6.1/../../..`. In `imageVolume` mode
  Kubernetes rejects it at admission — `subPath: Invalid value: … must not
  contain '..'`. **`initContainer` mode emits no `subPath` at all and therefore
  has no backstop**: it renders, admits, and the init container copies from
  outside the protocol directory (measured: `rc=0`, `/opt/tibco` copied into the
  shared volume). Constrain `version` upstream (the CP wizard: no `/`, no `..`)
  until a schema `pattern` lands.

  > **The leading path component must name a directory that exists.** `cp`
  > resolves every component, including ones a following `..` would cancel, so
  > `version: "1.0/../../.."` does **not** traverse against
  > `bcce-protocol-edi:1.6.1.003` — `1.0/` is not in that image, so it fails with
  > `can't stat` and degrades into §5's hard pod failure. Only a prefix naming a
  > real payload directory (`1.6.1/../../..`) traverses. **Do not read a
  > `can't stat` from an invented version as evidence that traversal is caught** —
  > it means the version was wrong, not that the hazard is closed.
- ~~**`global.artifactDeliveryMode` is not in the schema at all.**~~ **Closed by
  BCCE-5896.** Both replacement keys — `protocolDeliveryMode` and
  `supplementDeliveryMode` — are declared with their own `enum`, so a bad *value* is
  now caught by the schema as well as by the template's `fail`. A typo'd *key* is
  still silent, because `global` remains open (`additionalProperties` unset, and it
  has to stay that way while `global.cp.resources` is undeclared).
- **Per-service overrides bypass the schema entirely.** None of the five subchart
  `values.schema.json` files declares `protocols` or `supplements`, and
  `bcce-cas`, `bcce-pmp`, `bcce-common` and `fsrest` have no schema file at all.
  The identical entry rejected at `global.supplements[0]` renders green at
  `bcce-cms.supplements[0]`, extra keys and all. **Prefer the global list**; treat
  per-service lists as an unvalidated escape hatch.
- **The two reference hazards below were closed by BCCE-6322 — in `cp` mode.** Both
  used to render, pass `kubeconform -strict`, be accepted as **a Deployment and as a
  bare Pod** at `--dry-run=server --validate=strict`, and fail only at the kubelet,
  with **the whole pod never starting** — an artifact volume that cannot be pulled is
  not skipped:
  - an **unsubstituted placeholder** — unreachable now: there is no `<registry>`
    placeholder in an entry to leave unsubstituted, and `repo` rejects `/` outright
    (`pattern: ^[a-z0-9][a-z0-9._-]*$`), so a pasted `<registry>/bcce-supplements`
    fails schema validation rather than the kubelet;
  - an **omitted registry** — in **`cp` mode the render now FAILS** with a message
    naming the entry, rather than emitting `bcce-supplements:1.7.1.004` for Docker Hub
    to reject with `pull access denied`. In **standalone** mode the unqualified
    reference is still emitted deliberately (a local daemon or Docker Hub is a
    legitimate standalone source), so the hazard survives there, unchanged.

  ⚠️ **This closes the artifact path only.** `bcceCommon.resolveImage` still emits
  SERVICE images unqualified at `rc=0` when no registry resolves, in cp mode as well —
  so a registry-less cp install hard-fails only if the instance selected a protocol or
  an image-backed supplement. Set `global.imageRegistry` (or let the orchestrator
  inject `global.cp.containerRegistry`) rather than relying on the artifact check.

### `version` in a supplements entry is now a hard reject

Under the 1.7.x contract a `version` key was accepted and silently ignored. It is
now rejected:

```
Error: values don't meet the specifications of the schema(s) in the following chart(s):
bcce:
- at '/global/supplements/0': additional properties 'version' not allowed
```

This is intentional — fail-loud beats accepted-but-ignored — but it is a
**breaking change to the provisioning contract**, and it applies to **`helm
upgrade` as well as `helm install`**, including a bare `helm upgrade <rel> ./bcce`
with no flags and `--reuse-values`. Any release whose stored values still carry a
1.7.x-shaped supplements entry will fail to upgrade. **It fails clean**: the
release stays at its existing revision with STATUS `deployed`, nothing enters
`pending-upgrade`, and the cluster is not touched. Remediate with either
`--reset-values -f corrected.yaml` or `--reuse-values -f corrected.yaml` (Helm
replaces lists wholesale, so the stale entry does not survive the override).

---

## 5. Protocols keep `version` — and `version` is not the image tag

`global.protocols[]` deliberately **retains** `version`
(`required: ["id","version","repo","tag"]`). The two channels differ because the
protocol payload lives under a versioned directory and the supplement payload
does not.

> ### The single easiest thing to get wrong
>
> **The payload directory version is not the image tag.** `bcce-protocol-edi` is
> tagged **`1.6.1.003`**; its payload lives under **`1.6.1`**. `version:` takes the
> payload version; `tag:` takes the image tag. Since BCCE-6322 they are two
> sibling keys on the entry, which makes the distinction visible instead of buried
> inside a composed reference.
>
> ```yaml
> global:
>   protocols:
>     - id: edi
>       version: "1.6.1"            # payload dir
>       repo: bcce-protocol-edi     # repository name only
>       tag: "1.6.1.003"            # image tag
> ```
>
> Verify against the image itself rather than guessing:
> ```bash
> docker run --rm --entrypoint sh <registry>/bcce-protocol-edi:1.6.1.003 \
>   -c 'ls /opt/tibco/bcce-protocol/edi/'
> # -> 1.6.1
> ```
>
> **A wrong `version` is a hard pod failure in both modes** — they differ only in
> where it surfaces. Neither mode degrades into "mounted but empty", and neither
> reaches the artifacts lib, so there is no log line to find.
>
> In `imageVolume` mode the kubelet cannot resolve the `subPath` inside the image
> and fails the mount at **container create**. The pod stays `Pending` with
> `CreateContainerError` and the container never runs:
> ```
> failed to mount image volume: ImageVolumeMountFailed: failed to ensure image
> subpath "opt/tibco/bcce-protocol/edi/9.9.9" in "...": no such file or directory
> ```
>
> In `initContainer` mode the init container's `cp` cannot stat the source, exits
> 1, and the pod sits at `Init:Error`, never becoming Ready:
> ```
> cp: can't stat '/opt/tibco/bcce-protocol/edi/1.6.1.003/.': No such file or directory
> ```
>
> Verify the payload version against the image before installing.
>
> This is the failure for a version that names **no** payload directory. A
> version whose *leading component* does name a real directory but then escapes
> it (`1.6.1/../../..`) does not fail — it traverses. See §4.

The CP recipe catalog models the two as separate fields for exactly this reason —
`version: "1.6.1"` alongside `imageTag: "1.6.1.003-IV"`. The supplements catalog
entry has an `imageTag` and **no** `version`, matching the version-less contract.

---

## 6. DP-registry requirement

The built supplement image **must be pushed to the registry mapped to the target
Data Plane (DP)**, and must be pullable from the DP's nodes.

**⚠️ REVERSED BY BCCE-6322 — the CHART composes the reference; the wizard never
does.** This section said the opposite until round 6, and the reversal is the point
of that ticket: the wizard composed `<registry>/<repo>:<imageTag>` **in the browser,
before the orchestrator injects the registry on the provision POST**, so it glued two
pieces and an empty string and wrote an unqualified name into the recipe. Measured on
instance `estest1`: every chart-composed image on the pod carried the registry and the
one browser-composed image did not — `Init:ImagePullBackOff`.

During provisioning the recipe catalog supplies `repo` + `imageTag`, and the wizard
now passes them through **unglued** into `global.<protocols|supplements>[].repo` and
`.tag`. `bcceCommon.artifactImage` is the only place the three pieces meet, and it
resolves the registry exactly as the service images do — `global.imageRegistry`, else
(cp mode) the orchestrator-injected `global.cp.containerRegistry.url[/repository]`.
The catalog entry pre-fills the wizard's Image/Tag fields; the operator can override
at provision time.

Three operational consequences:

- **The chart DOES prepend the resolved registry to artifact images.** Setting
  `global.imageRegistry: my-dp-registry.example.com` alongside
  `repo: bcce-supplements` / `tag: "1.7.1.004"` renders
  `reference: "my-dp-registry.example.com/bcce-supplements:1.7.1.004"`. Do **not**
  write a registry into `repo` — it would be double-prefixed, and the schema pattern
  on `repo` rejects the `/` that such a value needs.
- **In `cp` mode a render with no resolvable registry FAILS**, deliberately, naming
  the entry (BCCE-6322 D2). In standalone mode it emits `repo:tag` unqualified, which
  is legal there. The composed reference can hold **two** slashes when the cp registry
  carries a `repository` segment — that is normal, not an error, so nothing should
  split it back apart to recover a repo.
- **Private registries need pull credentials on the pod.** Configure
  `global.imagePullSecrets` / `global.registryCredentials`; the chart stamps them
  onto every pod spec. This applies in both delivery modes — and it is a second
  reason there is no per-artifact registry: in cp mode the pull secret is keyed to
  `global.cp.containerRegistry.secret`, so a foreign registry would carry no
  credential anyway. A bundle from somewhere else is served by
  `global.supplementDeliveryMode: artifactManager` (§1a) instead.

---

## 7. Consumption (chart side)

Each selected bundle is mounted **read-only** at
`/app/artifacts/supplements/<id>`. At startup the service image's ingest logic
(`_ingest_supplements` → `_install_supplements`) reads `supplements.json` and, for
the service it is running as, copies each `src` into `<APP_HOME>/<dest>` per that
service's `serviceFiles`.

> **That ingest logic is a property of the image, not of the chart — and the
> 1.8.0 service images do not have it.** Everything in this section describes what
> happens *if* the image carries `scripts/artifactshandler.sh`. If it does not,
> the mounts are simply ignored, silently. **See §0 and check before relying on
> any of this.**

A **missing** mount is not an error either — the lib logs
`[supplements] no supplements found... [ref:<host>]` and continues. Note that an
**empty but present** mount does *not* take that branch; it reports discovery and
`installed=0` instead (§1). Check the log, not the pod status — and know which of
the two messages you are looking for.

**Override semantics (per service):** a non-empty per-service
`<chart>.supplements` list **wins**; otherwise the service inherits
`global.supplements`. Empty on both means nothing is mounted. Note there is **no
opt-out**: `bcce-is.supplements: []` inherits the global list rather than
disabling the channel for IS. An unwanted bundle is inert — the lib filters on
`serviceFiles.<service>` — but it still costs a pull and a mount.

*Ground:* `charts/bcce-{cms,is,ps}/templates/deployment.yaml` resolve
`$supplements := .Values.supplements | default $global.supplements | default list`
and pass it to the three `bcceCommon.artifact*` helpers in
`charts/bcce-common/templates/_helpers.tpl`.

Both blocks below are the literal `helm template` output for `bcce-is` using the
`check-values.yaml` of §9, with indentation normalised and the template's own
inline comments elided.

### Rendered output — `imageVolume` mode (default)

```yaml
# volumes
- name: supplement-supplements
  image:
    reference: "registry.example.com/bcce-supplements:1.7.1.004"
    pullPolicy: IfNotPresent

# volumeMounts (main container)
- name: supplement-supplements
  mountPath: /app/artifacts/supplements/supplements
  subPath: opt/tibco/bcce-supplements
  readOnly: true
```

### Rendered output — `initContainer` mode

```yaml
# volumes
- name: supplement-supplements
  emptyDir: {}

# initContainers
- name: init-supplement-supplements
  image: "registry.example.com/bcce-supplements:1.7.1.004"
  imagePullPolicy: IfNotPresent
  command:
    - cp
    - -r
    - /opt/tibco/bcce-supplements/.
    - "/mnt/supplement-supplements/"
  volumeMounts:
    - name: supplement-supplements
      mountPath: /mnt/supplement-supplements
  resources:
    requests:
      cpu: 100m
      memory: 64Mi
    limits:
      cpu: 200m
      memory: 128Mi

# volumeMounts (main container) — same mountPath, no subPath
- name: supplement-supplements
  mountPath: /app/artifacts/supplements/supplements
  readOnly: true
```

The copy is **exec form** — `command: ["cp","-r",…]`, deliberately not
`sh -c "cp -r …"`. `protocols[].version` is caller-supplied and lands in the
source path uninterpreted; under a shell, `version: "1.0; <cmd> #"` would execute
`<cmd>` in the pod, and `sh -c` reports the last command's status, so it could
execute and still exit 0. Exec form closes command **injection**. It does **not**
close **traversal** — see §4.

### 7a. The DB probes are a second consumer of this channel

**`bcce-helper-utility` ships with no third-party JDBC driver**, the same way the
`bcce-is` / `bcce-ps` / `bcce-cms` images ship without one (`build/bcce-build.sh`
strips the vendor-bundled jars; "strip-then-customer-download", BCCE-5738). Oracle's
ojdbc is OTN-licensed and was being republished on every helper build.

So the five init containers that talk to the database —
`check-db-connectivity` in all three consuming services and `check-db-schema` in
`bcce-is` / `bcce-ps` — now read **this** channel for their driver:

| install mode | where the driver comes from |
|---|---|
| **standalone** | `/app/drivers/`, staged into the image at build time from the `download_dir` named in `build/config/configuration.properties`. `helpers/build-push-helper.sh` — and `helpers/build-push-helper.ps1`, its PowerShell twin — **fail the build** if that directory holds none of the four jars. |
| **cp** | this channel — `global.supplements[]`, in **all three** delivery modes. The wizard upload covers probe and service in one action. |

Two consequences for anyone reading or changing this document:

**The probes mount the supplement volume, and the delivery containers render
FIRST.** Init containers run in order, so a supplement block emitted last — where
it used to be, beside the protocol block — delivers nothing the probes can see.
`charts/bcce-{cms,is,ps}/templates/deployment.yaml` therefore emit
`bcceCommon.supplementInitContainers` at the **top** of `initContainers:` and
`bcceCommon.protocolInitContainers` where the combined pair used to be. The split
is deliberate and the ARTIFACT DELIVERY HELPERS header in
`charts/bcce-common/templates/_helpers.tpl` records why; do not re-join them.

**The probe unpacks the bundle itself, the same way the service does.** What is
mounted is an *archive*, not jars — `TIB_bcce-supplements_<v>.tar.gz` plus
`supplements.json` (§2). `jars/` exists only after
`tar xzf --strip-components=1`, which `_ingest_supplements` performs in the
service's own writable staging directory — a path no init container can reach. So
`/app/bcce-helper-utility.sh` mirrors that extraction into `/tmp/bcce-drivers/<id>`
(overridable with `BCCE_DRIVER_SCRATCH`), **once per container**, and globs the
result. It deliberately does not narrow the `tar`: a probe that unpacks the bundle
differently from the application is the version-skew false positive BCCE-6142
argued against, one layer down. In `artifactManager` mode, where the upload may be
loose jars rather than a bundle, the wrapper also globs the mount root directly.

If no driver is found the probe **fails** with a message naming the database type,
the driver class, every directory searched and the remedy for the install mode —
not a `ClassNotFoundException` stack trace. An instance with `supplements: []` that
used to pass this probe will now fail it: that is the deletion of a false positive
(the probe was green on its bundled driver in front of a service container that had
none), and it needs a release note rather than a fix.

---

## 8. Build (canonical example)

The canonical BCCE-5642 example lives at
`tp-iapp-bc-buildpack/protocol-image-builder/bcce-supplements`:

- `Dockerfile.bcce-supplements` — minimal `alpine:latest` image; creates
  `/opt/tibco/bcce-supplements`, copies the tarball + `supplements.json` into it.
- `build-supplements-image.sh` — packaging + build driver.
- `supplements.json.base` — template rendered into `supplements.json`
  (`SUPPLEMENTS_VERSION` placeholder → the version).

Build flow (no secrets):

1. Stage the required jars under `<staging>/<product>/jars` (jar names **must**
   match the classpath entries: `mysql-connector-j`, `ojdbc8`, `mssql-jdbc`,
   `fesi`).
2. `tar czf TIB_<product>_<version>.tar.gz -C <staging> <product>` — the wrapper
   dir is what `--strip-components=1` later removes.
3. Render `supplements.json` from `supplements.json.base`.
4. `docker build` the image (payload path fixed at `/opt/tibco/bcce-supplements`).
5. Push to the **DP-mapped registry** (see §6).

> **Do not slim the artifact image to `FROM scratch`.** It is the obvious
> optimisation and it breaks `initContainer` mode: the image becomes the init
> container's runtime and must provide `cp`. Measured against an empty scratch
> image — `exec: "cp": executable file not found in $PATH`, rc=127, where the
> real artifact image returns rc=0. `imageVolume` mode never executes the image,
> so a scratch image works there and only there. Every Dockerfile under
> `protocol-image-builder/` is currently `FROM alpine:latest`; keep a shell
> utility layer.

---

## 9. Verifying a supplements install

**Prerequisites:** Helm 3.x for §9.1; additionally `kubeconform` and a `kubectl`
with cluster access for §9.2.

### 9.1 Render-only — no cluster required

Save the file **outside the chart directory** — anything written into the chart
root is picked up by `helm package` and ships to customers. Save as
`/tmp/check-values.yaml`:

```yaml
# Minimal values: just enough to satisfy values.schema.json for the three
# supplement-consuming services. Not an install profile.
#
# THE DATABASE BLOCK IS GLOBAL AND IT MUST CARRY `profile`. Two separate things make an
# incomplete block unrunnable, and a recipe that cannot be executed is worse than no recipe:
#   * a prior revision set `database:` PER SUBCHART; the chart rejects that outright
#     ("One BCCE instance means ONE database");
#   * `global.database.profile` is REQUIRED in standalone mode (deriving the dialect from a
#     Database Resource is cp-only), and omitting it fails the render at bcce-cms with
#     "global.database.profile is required in standalone mode and is empty".
# Either way every count below produces 0 documents, not a wrong number. `profile` must agree
# with `url` and `driver` — all three say MySQL here.
global:
  imageTag: "1.8.0.000"
  database: { profile: "mysql", url: "jdbc:mysql://db.example:3306/bcce", username: "u", password: "p", driver: "com.mysql.cj.jdbc.Driver" }
  # The chart composes <registry>/<repo>:<tag>, so the registry lives
  # here ONCE and the entry carries no registry at all. Drop this line and the
  # rendered reference below becomes the unqualified "bcce-supplements:1.7.1.004"
  # (standalone mode permits that; cp mode fails the render instead).
  imageRegistry: registry.example.com
  supplements:
    - id: supplements
      repo: bcce-supplements
      tag: "1.7.1.004"
      pullPolicy: IfNotPresent
bcce-as:  { image: { tag: "1.8.0.000" } }
bcce-gs:  { image: { tag: "1.8.0.000" } }
bcce-cms: { image: { tag: "1.8.0.000" } }
bcce-is:
  enabled: true      # REQUIRED — see below; without this it is 2 consuming services, not 3
  image: { tag: "1.8.0.000" }
bcce-ps:
  enabled: true      # REQUIRED — same reason
  image: { tag: "1.8.0.000" }
```

> **Measured on this tree: a default render contains `bcce-as` and `bcce-cms` and
> nothing else.** `bcce-is` and `bcce-ps` — two of the three supplement consumers —
> are among the six subcharts that do not render out of the box, so both
> `enabled: true` lines above are load-bearing: a disabled subchart is skipped
> silently, not reported, and the counts below would quietly be measuring one
> consuming service instead of three. (A prior revision of this note listed
> `bcce-is` as rendering by default; it has not since the runtime tier was turned
> off for Phase 1.)

```bash
helm template rel . -f /tmp/check-values.yaml > /tmp/render.yaml

# Expect 8 — MEASURED. One per consuming service's MAIN container (3), plus one per
# DB probe: check-db-connectivity in all three, check-db-schema in
# bcce-is and bcce-ps. It was 3 before the probes became consumers of this channel.
#   3 => the probes are not mounting it; they will fail with "no JDBC driver" even
#        though the bundle is mounted correctly for the main container
#   5 => one of the two `enabled: true` lines above is missing
#   0 => the channel is not wired at all
grep -c 'mountPath: /app/artifacts/supplements/' /tmp/render.yaml

# imageVolume mode: 3 image volumes, 0 emptyDirs, 0 init containers.
grep -c 'reference:' /tmp/render.yaml

# initContainer mode: the mirror image — 0 references, 3 init-supplement-* containers.
helm template rel . -f /tmp/check-values.yaml \
  --set global.supplementDeliveryMode=initContainer | grep -c 'name: init-supplement-'

# ORDER, not just presence. Delivery must render BEFORE the probes that
# read the driver out of it. Prints the init-container names in render order for
# bcce-is; init-supplement-supplements must come before check-db-connectivity and
# check-db-schema. A `grep -c` cannot see this: all three are present either way.
helm template rel . -f /tmp/check-values.yaml \
  --set global.supplementDeliveryMode=initContainer \
| yq e -N 'select(.kind=="Deployment" and (.metadata.name|test("bcce-is$")))
           | .spec.template.spec.initContainers[].name' -

# the gate (AC 8). Artifact delivery must survive initContainers.enabled=false;
# it is not a preflight check, and the main container mounts what it delivers. With this
# values file the expected output is exactly `init-supplement-supplements` — the probes are
# gone (that is what the switch is for) and delivery is not. An EMPTY result is the
# silent-inert failure: volume declared, mounted, never filled, pod Ready.
# Add a global.protocols[] entry and `init-protocol-<id>` must survive the same way: the
# outer gate carries one term per artifact family, and a supplements-only term passes this
# check while leaving the protocols half broken.
helm template rel . -f /tmp/check-values.yaml \
  --set global.supplementDeliveryMode=initContainer \
  --set global.protocolDeliveryMode=initContainer \
  --set global.storage.preflight.enabled=false \
  --set bcce-is.initContainers.enabled=false \
| yq e -N 'select(.kind=="Deployment" and (.metadata.name|test("bcce-is$")))
           | .spec.template.spec.initContainers[].name' -
```

### 9.2 Against a cluster

`helm template` is not the last gate — it is structurally blind to duplicate YAML
keys and to label/name *values*, which are validated only at admission.

**Re-render with `-n <namespace>` first.** Without it every object renders
`namespace: default`, and `kubectl apply --dry-run=server` then fails on a
namespace mismatch — which reads like a chart error and is not.

```bash
helm template rel . -n bcce -f /tmp/check-values.yaml > /tmp/render.yaml

kubeconform -summary -strict -ignore-missing-schemas /tmp/render.yaml
# expect: Valid: 50, Invalid: 0, Errors: 0

kubectl apply -n bcce --dry-run=server --validate=strict -f /tmp/render.yaml
# expect: every Deployment "created (server dry run)"
```

> **Expect NodePort errors on a cluster that already has a BCCE release.** The
> dry-run returns **rc=1** with e.g.
> `Service "rel-bcce-as" is invalid: spec.ports[0].nodePort: Invalid value: 30000:
> provided port is already allocated`. That is a collision with the standing
> release, **not** a fault in the supplements channel — the Deployments in the same
> run are still accepted. Read the per-object lines, not the exit code. Use a
> throwaway release name and namespace, or an empty cluster, to avoid it.

### 9.3 Minimum viable install

The values above are enough to *render*. An install needs three more, and **all
three fail before the artifact channel is ever reached while looking exactly like
artifact failures**. Every one of them cost a round trip on a real deploy.

```yaml
global:
  # 1. Helper-utility registry. Defaults to global.imageRegistry (""), so the
  #    check-db-connectivity init container renders as a bare
  #    "bcce-helper-utility:1.8.0" and is pulled from Docker Hub -> ErrImagePull.
  helperImages:
    helperUtility:
      registry: "<your-registry>"

  # 2. A real licence. global.license.enabled defaults to true and the chart then
  #    creates the <release>-bcce-license Secret. Setting it to false does NOT
  #    remove the mount — bcce-is still declares a volume pointing at a Secret
  #    that no longer exists, so the pod never initialises. Supply a licence
  #    rather than disabling it:
  #      helm install ... --set-file global.license.filePath=/path/to/bcce.bin
  license:
    enabled: true

  # 3. EDI PVC access mode. Defaults to ReadWriteMany, which stays Pending
  #    forever on a single-node or local-path cluster.
  storage:
    edi:
      accessModes:
        - ReadWriteOnce
```

> **The EDI PVC's access mode is immutable once created**, so `helm upgrade`
> cannot correct it — you must delete the PVC (and therefore its data) and
> reinstall. Get it right on the first install. `ReadWriteMany` is the correct
> value on a multi-node cluster with an RWX StorageClass; override it only where
> you genuinely have one node or a local-path provisioner.

Verified rendering, with `global.storage.mode: pvc` and
`global.storage.edi.pvc.createPVC: true`: default gives
`rel-edi-pvc ['ReadWriteMany']`, the override gives
`rel-edi-pvc ['ReadWriteOnce']`.

> **This paragraph named a key that did not exist until 1.8.0** (BCCE-6027, defect S-8). It
> was written as `global.storage.edi.createPVC`, which was declared in neither `values.yaml`
> nor `values.schema.json` and read by no template: setting it `true` or `false` both left the
> EDI claim rendering. The `data` store's twin worked the whole time. The key above is the real
> one; the old spelling is refused at render time with a message that says so.

> **A Deployment being accepted does not mean its Pod is valid.** Kubernetes
> validates a Deployment's pod template more loosely than a real Pod:
> `image.reference` is enforced `Required` on a bare Pod and **not** on a
> Deployment pod template. A supplements entry with no image source used to render,
> lint, pass `kubeconform -strict`, pass `--dry-run=server --validate=strict`,
> deploy — and then sit at **0/1 with zero pods forever**. The chart now requires
> `id`, `repo` and `tag` at template time (`bcceCommon.artifactImage`, BCCE-6322),
> so that specific input fails to render; the general lesson stands. **The acceptance criterion for any install is "pods
> scheduled and Ready", never "objects accepted".**

---

## 10. Requirements & notes

- **`imageVolume` mode requires Kubernetes >= 1.35** and a containerd 2.x / CRI-O
  runtime. `initContainer` mode has no version floor. **Neither is enforced by the
  chart** — there is no `kubeVersion` in the umbrella `Chart.yaml` or any of the
  nine subcharts, and no `.Capabilities.KubeVersion` check. On a cluster that does
  not serve the `image` VolumeSource the field is pruned server-side and the
  Deployment is rejected for having a volume with no type — a failure that names
  neither `image` nor a version, and that lands at `helm install`. Confirm the
  cluster before choosing `imageVolume`:
  ```bash
  kubectl get --raw /metrics | grep 'kubernetes_feature_enabled{name="ImageVolume"'
  # stage="" means GA;  stage="BETA" / "ALPHA" means gated
  ```
- 🔴 **The service image must carry `scripts/artifactshandler.sh` and start via
  `scripts/start.sh`** — otherwise the channel is inert and silent, whatever the
  chart renders. Not true of the `1.8.0` / `1.8.0.002` service images. **§0.**
- **Three consuming services on 1.8.0:** `bcce-cms`, `bcce-is`, `bcce-ps`.
- All supplement mounts are **read-only**, in both modes.
- **`fesi` is IS/PS only** — do not list it under `bcce-cms`.
- Jar filenames must exactly match the classpath entries the base images
  reference; confirm whether your image set actually ships them absent (§3).
- `version` / `tag` in `supplements.json` are informational; the manifest is
  authoritative for `id`, and mounting is driven by the fixed payload path (plus
  `subPath` in `imageVolume` mode).
- **`global.supplements[]` takes no `version`** — it is a hard schema reject, on
  upgrade as well as install (§4).
- **`global.protocols[].version` is the payload directory version, not the image
  tag** (§5).
- Prefer `global.supplements` over per-service `<chart>.supplements`: the global
  list is schema-validated, the per-service list is not (§4).
- **Do not commit registry credentials** (or tokens) to any shared branch or
  document.
