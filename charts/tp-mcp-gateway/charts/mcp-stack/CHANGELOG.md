# Changelog

All notable changes to the MCP Stack Helm Chart will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/) and this project **adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html)**.

---

## [Unreleased]

### Security

#### **An image tag and a digest from different builds no longer compose** ([PCP-28528])

- `mcp-stack.image` compares an effective `tag`/`digest` pair to the pair the tp-mcp-gateway parent ships, read from
  the parent's generated `tp-mcp-gateway.imagePins` define (named templates are shared with sub-charts, and the
  parent's definition wins). A shipped digest beside a tag that is not its own was inherited from the defaults (Helm
  merges values key by key) and is dropped: the image renders tag-only, the build the tag names, unpinned. The
  parent's own tag beside a digest it does not ship fails the render, naming the image's values keys and the
  remedies (pin-preserving first).
- **Breaking** (under the parent): a mirror's digest kept beside the chart's own tag now fails; set the mirror's own
  tag beside its digest, or `tag: ""` for digest-only.
- New `templates/_image-pins-fallback.tpl` defines `tp-mcp-gateway.imagePins` as `{}`, so a standalone mcp-stack
  install checks nothing and renders as before. It and the pairing block in `templates/_helpers.tpl` are LOCAL TIBCO
  MODs: re-apply both on an upstream re-vendor.

#### **The tp-mcp-gateway-proxy sidecar never runs in network trust; no extra container beside it** ([PCP-28208])

- `TIBCO_PROXY_TRUST_CP_NETWORK` is no longer rendered: the sidecar's cp-internal listener always verifies Control
  Plane tokens (or answers 503 without `global.cp.dataplaneId`, `global.cp.subscriptionId` and
  `global.cp.resources.serviceaccount.namespace`). A leftover `global.tpMcpGateway.tibcoProxy.trustCPNetwork` is
  ignored and never fails the render.
- **Breaking:** `mcpContextForge.extraContainers` now fails the render while the sidecar or discovery fronts the pod
  (`global.tpMcpGateway.tibcoProxy.enabled` or `global.tpMcpGateway.discovery.enabled`; the parent chart turns
  discovery on by default). The gateway then binds loopback and trusts its loopback callers as the sidecar, and any
  container in the pod shares that loopback. Move such a container to its own pod, or turn both flags off. It also
  fails while `TRUST_PROXY_AUTH` or `TRUST_PROXY_AUTH_DANGEROUSLY` is on (any key case; `true`, `1`, `t`, `y`, `yes`
  or `on`, any case) in `mcpContextForge.config`, `mcpContextForge.secret`, `global.tpMcpGateway.config` or
  `mcpContextForge.extraEnv`, or is an `extraEnv` entry using `valueFrom` (`extraEnvFrom` is not checked).
- The fluent-bit OTel output (`global.tibco.logging.fluentbit.otel.host` / `.port`), rendered raw into fluent-bit's
  config, is validated: no whitespace or line break in the host, a port 1-65535, and no loopback host while the
  sidecar fronts the pod (a best-effort check of the literal, alternate spellings, `*.localhost` names and an IPv6
  zone suffix included; a DNS name that resolves
  to loopback cannot be seen at render time).

#### **A render that cannot see the cluster no longer generates secrets or certificates** ([PCP-27135])

The gateway's five secrets (the empty `mcpContextForge.secret` keys `JWT_SECRET_KEY`,
`AUTH_ENCRYPTION_SECRET`, `PLATFORM_ADMIN_PASSWORD`, `BASIC_AUTH_PASSWORD` and
`DEFAULT_USER_PASSWORD`), the bundled Redis password, the bundled Redis server certificate and the
nginx certificate are generated on the first install and reused on every upgrade, which needs a
render that can see the cluster. A render that cannot (`helm template`, a client-side `--dry-run`, a
GitOps tool that renders with `helm template`) generated new values instead, and applying its output
replaced the installed ones; `AUTH_ENCRYPTION_SECRET` protects what the gateway stores in its
database. Such a render now fails, naming every option still to set, each a Secret you create and
keep (for an installed release, copy the current values into it first):

- `mcpContextForge.existingSecret` (new): a Secret holding the five gateway keys. The chart then
  neither generates nor renders them, and the gateway and its migration Job read them from it.
- `redis.auth.existingSecret` (or `redis.auth.password`), `redis.serverTls.existingSecret` and
  `tls.certificate.existingSecret`, as before.

Naming the Secret the chart generates is refused while that site is on (with the site off, e.g. a
cert-manager Certificate under the default name with `selfSigned.enabled: false`, the name is free).
Diff steps that render without the cluster (the helm-diff plugin, `helmfile diff`/`apply`) stop on
this refusal too. A render that can see the cluster (`helm install`, `helm upgrade`,
`--dry-run=server`) is unchanged, with one new read: a first install reads the release namespace's
`kube-root-ca.crt` ConfigMap (failing that, its `default` ServiceAccount, the release Namespace or the
`default` Namespace) to tell a live cluster from a blind render. An installer that may not read it stops
on Helm's Forbidden error; naming the Secrets avoids the read.

**The gateway's keys come from one source, and an upgrade keeps the values the pods read.** The gateway
and its migration Job read each of the five keys through one explicit `env` entry, from
`<fullname>-gateway-secret` or from the Secret named in `mcpContextForge.existingSecret`, so no config map
or `extraEnvFrom` source can shadow them. The option together with an inline `mcpContextForge.secret`
value refuses, and so does any of the five in `mcpContextForge.config`, the parent's
`global.tpMcpGateway.config` or `mcpContextForge.extraEnv`: remove it from there and set it under
`mcpContextForge.secret` (or in the option's Secret). An upgrade reads, per key, the values the gateway's
pods read now from the live gateway Deployment of either mode, or, with no Deployment (a reinstall), from
the chart's own Secret, else the other mode's. Between the chart's own Secrets the chart writes those
values into the one it uses, so a lite/full switch never brings back keys the other mode's Secret kept.
With a value the operator owns on either side, the chart never copies it, and the render refuses until
the Secret it uses holds the same five values; naming an option whose Secret holds other values refuses
too. A key the pods read no value for, or one shorter than 32 characters, refuses rather than be
generated or replaced (PCP-20165's replacement now applies only with no Deployment). Two chart Secrets
that disagree with no Deployment, a value kubelet computes (`$(`, a `valueFrom` other than `secretKeyRef`
and `configMapKeyRef`), two gateway Deployments that disagree and a `pre-*` `migration.hookPhase` on a
render that changes the source all refuse, each naming a remedy; both live gateway Deployments are
checked for a value the render cannot compute before they are compared. A chart Secret without
`AUTH_ENCRYPTION_SECRET` (with no Deployment) refuses: a new at-rest key would make data stored under the
old one unreadable. Full mode rolls its pods once, on the upgrade that moves the keys to `env`.

**The keys record, on by default since PCP-27253.** `global.tpMcpGateway.experimentalKeysRecord`
(default `true`) turns on ConfigMap `<release>-mcp-gateway-secret-keys-record` (written by every render, no
data, kept on `helm uninstall`, annotation `platform.tibco.com/keys-held-in`), which carries the Secret the
keys are held in across a release with no Deployment. `false` turns it off: no render then reads or writes
it, and a record a render left with it on is ignored. On:
- a reinstall reads the Secret the record names, and a live Deployment that disagrees with the record
  refuses, naming both;
- a record naming a Secret that is gone refuses, with a live Deployment only for a Secret that is not one
  of the chart's two (it can come back with other content: re-create it with the values the data uses, or
  delete the record);
- with no Deployment, a record naming one of the chart's Secrets while the Secret the render uses holds
  other values refuses, naming both, and copies neither over the other;
- a key does not change while the keys move between Secrets: a render that moves them (a lite/full switch)
  refuses a `mcpContextForge.secret` value other than the one the pods read, or than the one the record's
  Secret holds (set that key there first); switch first, then set the new value in a separate upgrade;
- pods that read the keys from both chart Secrets, with no record yet, refuse until the Secret the render
  uses holds the values they read;
- a reinstall that removes `mcpContextForge.existingSecret` while the chart's Secret from before the option
  holds other values refuses (the record names the option's Secret).

**A render after a `helm rollback` never writes older keys over newer ones** ([PCP-27253]). The gateway
Secret (and the lite one) now carries `platform.tibco.com/keys-generation`, an integer the render that
writes it sets: unchanged when it writes the same values and is already the newer of the two chart
Secrets, else one above the greater; none when it holds none of the keys or the render cannot see the
cluster. A rollback re-applies an older revision's Secret with its older number, while the other mode's
kept Secret keeps its newer one, so the next render refuses when the values in use come from one chart
Secret while the other carries a greater number and another value, naming both and the remedies. A
rollback within one mode, with no newer copy left, still brings the older keys back (a known limit).

**With the option named and no Deployment and no record, kept chart Secrets are compared** ([PCP-27253]).
Each is classified as a whole: one holding none of the five keys is not compared (a GitOps reinstall
renders); one holding any carries all five, this mode's first. Two such Secrets must agree on every key,
the carrier must hold `AUTH_ENCRYPTION_SECRET`, and `mcpContextForge.existingSecret`'s Secret must exist and
hold the carrier's values; otherwise the render refuses, naming the remedies.

**A `pre-*` `migration.hookPhase` refuses when its Job would run on other keys** ([PCP-27253]): when the
chart's Secret does not already hold, for a key, the value the gateway is given (a first install, a key
generated or rotated in that render, a render that cannot see the cluster), or that value differs from the
one the gateway ran with (on every live Deployment; a key read from a source the chart cannot compute, such
as a `fieldRef`, counts as possibly rotated). With `mcpContextForge.existingSecret` named the Job reads the
operator's Secret, and the rule does not apply, except that a Secret it names that cannot be found refuses
(the Job would run with none of the keys). Only the phase of the operation counts: `pre-install` on an
install, `pre-upgrade` on an upgrade.

**The nginx certificate is no longer replaced on every upgrade.** With `tls.enabled` and
`tls.certificate.selfSigned.enabled`, `tls-stack.yaml` generated a new certificate on every render, so
every `helm upgrade` replaced it. It is now generated on the first install and reused while it is
valid and its `selfSigned` settings are unchanged: the Secret records both (annotations
`mcp-stack.tibco.com/selfsigned-inputs` and `mcp-stack.tibco.com/not-after`), and an upgrade with half
the lifetime or less left, or after a settings change (its host names, IP addresses, common name or
lifetime), generates a new one. The nginx Deployment
carries a `checksum/nginx-tls-cert` annotation of the certificate, so a renewal restarts nginx on it. A
certificate stored by an older chart carries no record and is regenerated once. It is kept on `helm uninstall`
(`helm.sh/resource-policy: keep`), like the bundled Redis certificate. To rotate it at any time, delete
`<fullname>-nginx-tls-cert`, then upgrade.

#### **Bundled Redis no longer ships a hardcoded default password** ([PCP-25210])

`redis.auth.password` defaulted to the literal `"change-me-redis"`, so any full-mode install
that did not override it ran the bundled in-cluster Redis with a publicly-known credential
(CWE-798/1392). `templates/secret-redis.yaml` now mints a random 32-character password on
first install and reuses whatever is already in the live Secret on every subsequent
`helm upgrade` (via `lookup`, mirroring `secret-redis-tls.yaml`'s PCP-20275 pattern) — it
never regenerates, and never silently rotates a password already in use, including a
previously-stored `change-me-redis`. An install still on that literal is flagged in NOTES.txt
with the manual rotation command; this chart does not auto-rotate a password already in use,
since Redis (single `Recreate` pod) and the gateway (rolling multi-replica Deployment) cannot
be proven to pick up a new value in the same instant. `redis.auth.existingSecret` remains the
documented escape hatch for a `helm template`/GitOps dry-render, which cannot `lookup` an
existing Secret.

Both `deployment-redis.yaml` and `deployment-mcpgateway.yaml` now carry a `checksum/redis-secret`
pod-template annotation (`mcp-stack.redisAuthEffectivePassword` in `_helpers.tpl`), so the two
Deployments always roll together whenever the password changes — they can no longer end up on
two different passwords after one restarts independently of the other. NOTES.txt also warns
when no existing password was found at all (fresh install or a `lookup`-blind client-side
render) and `redis.auth.existingSecret` is unset: under GitOps auto-sync this combination means
a new password, and a restart of both Deployments, on every sync — see the README for the
full consequence and the `existingSecret` mitigation.

**Scope**: CP-orchestrated Data Planes install this chart in lite mode
(`values-cp.yaml` / the Hub's recipe both force `mcp-stack.enabled: false`) and never render
the bundled Redis at all. This affects only a standalone full-mode install of the published
chart.

### Added

#### **The gateway pod rolls when the parent's VS-open waiver is flipped** ([PCP-28396], LOCAL TIBCO MOD)

`templates/deployment-mcpgateway.yaml` adds a `checksum/vs-open-waiver` pod-template annotation while the
parent tp-mcp-gateway chart's `global.tpMcpGateway.auth.vsOpenOverridesGlobalAuth` is `true`. The parent puts
`MCP_VS_OPEN_OVERRIDES_GLOBAL_AUTH` into the data of its `<release>-gateway-cfg-<sha8>` ConfigMap without
changing that ConfigMap's name, so without the annotation a flip would update it in place and running pods
would keep the old setting. Read from `global` only; absent when the value is off and when this chart renders
on its own, so those renders are unchanged. Re-apply on upstream re-sync.

#### **`postgres.backup.preUpgrade.enabled` — a pre-upgrade `pg_dump` on ordinary chart upgrades, opt-in** ([PCP-23832])

The `pg_dump` pre-upgrade Job already existed, but `job-postgres-backup.yaml` gated it on
`targetVersion == "18"`, so it only ever ran as phase 1 of the one-shot PG17 → PG18 **engine-major**
upgrade and **never fired on an ordinary chart upgrade** such as 1.20 ↔ 1.21. New key:

```yaml
postgres:
  backup:
    preUpgrade:
      enabled: false   # default
```

Setting it true opens the backup window on **every** `helm upgrade`, giving that upgrade a restore
point. It requires `minio.enabled=true` (the dump is published to the bundled object store) and the
same `networkPolicies.*.allowUpgradeJobs` permissions the engine-major path needs; both are enforced
by the existing `deployment-postgres.yaml` fail-fasts, which now cover this window too.

**`postgres.backup.preUpgrade.keepDays` (default `7`) bounds the bucket.** Making the dump recurring
makes retention a new problem: the dump filename is timestamped per run, the prefix is flat, and the
restore step reads only the **newest** key — so every older dump is dead weight the object store
keeps forever. Left unbounded, the bundled MinIO PVC grows by one full database dump on every
`helm upgrade` until it fills, at which point the upload fails, `set -e` kills the Job and **the
pre-upgrade hook fails the upgrade** — the same outcome the opt-in default exists to avoid, reached
by a slower route. The sweep runs immediately **before** the upload (so it makes room for the dump
about to be written) and is **non-fatal**: a failed sweep warns and the backup still proceeds,
because the backup is the Job's contract and retention is housekeeping. Set `keepDays: 0` to disable
it and manage retention yourself (e.g. a MinIO lifecycle rule) — the chart will then prune nothing.
Size the MinIO PVC for *(dump size × upgrades within `keepDays`)*, not for a single dump.

**It defaults to FALSE deliberately, and that is a decision rather than caution.** A `pre-upgrade`
hook is not a background job — Helm blocks on it — so a dump that is slow (a large customer
database, a throttled PVC) is not a slow backup but a **stalled upgrade**, and a dump that fails is a
**failed upgrade**. Enabling it per Data Plane needs the size of that database and the sizing of its
MinIO PVC, neither of which the chart knows. Keeping the default false also leaves the default render
byte-identical.

#### **The status ConfigMap now states when NO backup was taken, and why** ([PCP-23832])

`<release>-mcp-stack-postgres-upgrade-status` gains `preUpgradeBackup: "taken" | "skipped"` and, when
skipped, a `preUpgradeBackupReason` in plain words. Both are derived from the same helper the backup
Job gates on, so the ConfigMap cannot claim a dump that did not render.

This is the half of the change most operators will actually observe. "The backup Job did not render"
and "a backup was taken" are indistinguishable from outside the cluster — both look like an upgrade
that completed with no `-postgres-backup` pod — and the most common skip is the **shipped full-mode
default**: with `postgres.external.enabled=true` the chart takes **no** dump, because it neither owns
that database's lifecycle nor is guaranteed the credentials, network path or disk to write a useful
one. That is the explicit `postgres.external.enabled` decision PCP-23832 asked for. **Back an external
PostgreSQL up with your own tooling before upgrading; `helm rollback` will not restore it.**

The ConfigMap's gate was widened to match (it now also renders for the new window, and no longer
excludes external PostgreSQL — excluding it hid the notice from exactly the operators who needed it).
Both triggering conditions are false by default, so **no ConfigMap appears on a default install** and
the default render is unchanged.

### Fixed

#### **A plugin-config change rolls the gateway pods** (PCP-28566, LOCAL TIBCO MOD)

`templates/deployment-mcpgateway.yaml` mounts the plugins ConfigMap at `/app/plugins/config.yaml` with
`subPath`, which never receives an in-place update, and the gateway reads that file once at boot. The pod
template had no checksum of it, so an upgrade that changed only the plugin configuration (for example
OutputLengthGuardPlugin `enforce` -> `disabled`) updated the ConfigMap and left every running pod on the old
config. The pod template now carries `checksum/plugins-config` (the rendered
`configmap-gateway-plugin.yaml`) while `mcpContextForge.pluginConfig.enabled`, as lite mode already does.
First render after upgrade adds the annotation, so it rolls the pods once.

#### **`OBSERVABILITY_ENABLED` follows configuration; `global.otel.enabled` controls only the OTLP export** ([PCP-27711], LOCAL TIBCO MOD)

`OBSERVABILITY_ENABLED` turns the gateway's in-database recording of per-call traces and metrics on or
off. `templates/deployment-mcpgateway.yaml` hard-coded it to `"true"` as an explicit container `env`
entry inside the `global.otel.enabled` block, and an explicit entry beats every `envFrom` source, so a
value set in `mcpContextForge.config` (or in the parent's shared `<release>-gateway-cfg-<sha8>` map)
was rendered into its ConfigMap and then ignored: recording could not be turned off while OTLP export
was on. The entry is removed, and the value comes from `envFrom` like every other setting.

- `values.yaml` defaults the key to `""` (upstream ships `"false"`), meaning "follow
  `global.otel.enabled`". `"auto"` (any case, trimmed) means the same.
- `templates/configmap-gateway.yaml` renders `global.otel.enabled` (`"true"` / `"false"`, read with
  the same `dig` and default as the deployment) when `mcpContextForge.config` leaves the key unset,
  empty or `"auto"`. The parent resolves the same sentinel in its shared map and in lite, so the
  gateway never receives `""` / `"auto"` (pydantic rejects them for its bool field).
  An install that configures nothing therefore records exactly as before.
- **Upgrade note:** `helm upgrade --reuse-values` replays the previous release's coalesced values,
  which carry the old `"false"` default. With the hard-coded entry gone, such an upgrade stops
  recording even with OTLP export on (the parent's NOTES warn). Set the parent's
  `global.tpMcpGateway.config.OBSERVABILITY_ENABLED` to `"auto"` (follow otel) or `"true"` on the
  upgrade to keep it. MCP Hub's recipe pins the shared key to `"auto"` for the gateways it installs,
  which keeps their old behaviour, otel-off gateways included. Any explicit value already in an
  override file now takes effect (before, it was ignored); check override files on upgrade.
- `templates/job-migration.yaml` sets `OBSERVABILITY_ENABLED: "false"` as explicit env (it beats both
  envFrom maps), so the migration Job keeps recording off, as it ran before, whatever the gateway pods
  resolve.
- A null value (Helm 3 keeps one) is UNSET in every path: a null shared key falls through to the
  per-mode map, then to `global.otel.enabled`.
- MCP Hub's recipe emits its `"auto"` pin only for a pinned gateway chart that resolves it
  (`>= 1.23.0-alpha.94`, the first tp-mcp-gateway chart a release-alpha cut can publish with it, held in the
  recipe's `mcpGateway.observabilityAutoMinChartVersion`); an older chart would hand `"auto"` to a FULL otel-off gateway, which
  fails. A `helmChartVersion` that is not GA `X.Y.Z`, numeric `X.Y.Z-alpha.N` or a feature-lane `X.Y.Z-0.<lane>.<N>`
  (empty, `latest`, a range, a branch-tail alpha) gets no pin and never fails the Hub render.
- A change to `mcpContextForge.config` alone rewrites a fixed-name ConfigMap and does not roll the
  pods; the parent's shared map is content-addressed and does.

Guards: `dev/mcp-gateway-render-tests/observability-recording-assert.sh` and the helm-unittest suites
`unittest/{mcp-stack,parent}/observability_recording_test.yaml`.

#### **One backup window, five agreeing gates — the drift that could HANG a pg17 → pg18 upgrade** ([PCP-23832])

Five templates had to agree about "does the pre-upgrade backup Job render?", and each spelled the
condition out by hand: the Job itself, both hook NetworkPolicies, and both `deployment-postgres.yaml`
fail-fasts. **They had already drifted, and the Job's gate was the loose one.** The postgres hook
NetworkPolicy required `.Values.postgres.enabled` and the Job's gate did not — and the NetworkPolicy
was right. The database manifest renders under `$rendersDeployment`, which is `postgres.enabled AND
(not postgres.external.enabled)` (`deployment-postgres.yaml:50`) and says nothing about
`upgrade.enabled`. So on `postgres.enabled=false` + `postgres.upgrade.enabled=true` the backup Job
rendered **with no PostgreSQL pod in the release at all** (measured on `origin/main`: backup Job = 1,
postgres Deployment = 0). It then blocks on `pg_isready` against a database that is never created,
and **the pre-upgrade hook hangs until Helm's timeout**.

The fix unifies on the NetworkPolicy's stricter condition, so that combination now renders **no backup
Job at all** rather than being granted ingress to a database that does not exist.

The condition now lives once, in `mcp-stack.postgres.backupWindowOpen` (`_helpers.tpl`), and all five
sites derive from it. The two fail-fasts were **broadened** by it and deliberately **not narrowed**:
reducing them to the backup window alone would stop demanding MinIO in phase 2 (which needs it to
read the dump back) and stop demanding `allowUpgradeJobs`, which also gates the upgrade-job ingress
rules on the **persistent** policies that the post-upgrade `-postgres-migration-check` Job depends on
— reintroducing PCP-22375's failure one phase later.

Pinned by `dev/mcp-gateway-render-tests/postgres-backup-gate-coherence-assert.sh`, a 10-case render
matrix plus 5 fail-fast cases which asserts the five sites agree on every row. Verified as a real
guard, not a vacuous one: it is **RED against `origin/main`** (the drift case reports
`backup Job=1, want 0`) and green here.

#### **The render-time `lastUpdated` clock removed from the status ConfigMap** ([PCP-23832])

`now` is evaluated at render time, so this one key changed on every `helm upgrade` and every
`helm template`. It made the ConfigMap dirty on every reconcile of every Data Plane, churned
diff-based drift detection against a value carrying no information about the release, and made two
renders of the same chart at the same values byte-different. The release's own metadata already
records when it was deployed.

#### **PostgreSQL 17 → 18 upgrade is air-gap installable — no `apt-get`, no `dl.min.io`, no Docker Hub** ([PCP-23127])

The pg17 → pg18 upgrade path reached the public internet at four points, so it could not complete on
a Data Plane with no egress: the backup Job (`job-postgres-backup.yaml`) and the restore init
container (`deployment-postgres.yaml`) each ran `apt-get update && apt-get install -y wget jq` and
then `wget https://dl.min.io/client/mc/release/linux-<arch>/mc`, and the MinIO server itself was
pulled as `minio/minio` from Docker Hub. All four are gone:

* **The MinIO image now comes from the TIBCO mirror.** `minio.image.repository` is the bare name
  `common-minio` (was `minio/minio`), composed through the same `global.cp.containerRegistry`
  resolver as postgres and redis; `minio/minio=common-minio` is now in the `IMAGE_MAP` of
  `.github/workflows/retag-third-party-image.yaml`. The tag is unchanged — MinIO's `RELEASE.*`
  stamps are already immutable. **Re-mirror before upgrading**: the retag is a point-in-time copy,
  so the tag must exist in the mirror first.
* **`mc` is no longer downloaded at runtime.** The MinIO *server* image already ships the client at
  `/usr/bin/mc`; a new `minio-client-copy` init container runs that same image and does
  `install -m 0755 /usr/bin/mc /opt/minio-client/mc` into a dedicated `minio-client` emptyDir, which
  the backup container and the restore-fetch container mount read-only and execute. It is a separate
  volume from `postgres-initdb` on purpose — the check step deletes every non-dot file in the initdb
  dir on each start and the `postgres:18` entrypoint executes what it finds there. In the postgres
  `Deployment` the container **and** the `minio-client` volume render only on the upgrade path
  (`upgrade.enabled` + `targetVersion: "18"` + `backupCompleted` + `minio.enabled`), so an ordinary
  bundled-PG install keeps the pod template — and therefore the database — it had. The copy also
  carries the same `.needs-restore` short-circuit as the fetch/prepare steps, which skips the ~30 MB
  copy on a healthy restart (it does **not** skip the image pull — kubelet pulls an init container's
  image before running it).
* **`jq` is dropped.** The newest dump is selected with an anchored `sed -n` over `mc ls --json`,
  matching only the exact `postgres-dump-YYYYmmdd-HHMMSS.sql` name the backup Job mints. `sed -n`
  exits 0 on no match, so the deliberate "empty bucket" branch still works under `set -eo pipefail`
  (`grep -o` would exit 1 and turn it into an `Init:Error` retry loop). The previous `jq` read a
  `.time` field `mc` does not emit, so the sort was already filename-descending — behaviour is
  unchanged, not just preserved.
* **`postgres-restore-fetch` no longer runs as root.** Its `runAsUser: 0` / `runAsNonRoot: false`
  carve-out existed only because `apt-get` needs `CHOWN`/`DAC_OVERRIDE`/`FOWNER`/`SETGID`/`SETUID`;
  it now inherits `postgres.containerSecurityContext` like the steps either side of it, and the
  `chown -R`/`chmod -R` handover it used to do is unnecessary because it already owns what it writes.
  Both new `minio-client-copy` containers set an explicit `securityContext` (the backup Job's
  pod-level context sets only `seccompProfile`, so an implicit container there would run as **root**
  with full default capabilities).
* **The `:18` tag gate now includes `backupCompleted`.** The main container's PG18 image was selected
  on `upgrade.enabled AND targetVersion == "18"` while the three restore init containers were gated
  on those **plus** `upgrade.backupCompleted`. Phase 1 of the documented two-step upgrade
  (`enabled=true`, `backupCompleted=false` — the step whose whole purpose is to let the pre-upgrade
  backup Job dump the *current* database) therefore started `postgres:18` against an untouched PG17
  data directory with no restore staged, which the entrypoint refuses outright ("database files are
  incompatible with server") → terminal `CrashLoopBackOff` on the live database, mid-upgrade, before
  the dump reached MinIO. Phase 1 now correctly stays on `postgres.image.tag` (17).
* **The MinIO `Deployment` gains `imagePullSecrets`.** It was the only workload *on the upgrade path*
  with no such block; against the authenticated mirror an anonymous pull `ImagePullBackOff`s. It now
  emits the same `global.imagePullSecrets` block its sibling workloads already declare.
  (`registration-jobs.yaml` still renders four workloads without one — deliberately: those images
  come straight from `testing.registration.image` and are not routed through the mirror.)

> **Operator action after the upgrade completes — two supported end states, and half a step is not
> one of them.** While `postgres.upgrade.enabled=true` (with `minio.enabled=true`), the **postgres
> pod itself** carries an init-time dependency on the MinIO image, because that is where `mc` comes
> from. Do **not** simply set `upgrade.enabled: false`: the tag selection then falls back to
> `postgres.image.tag`, still `"17"`, so the next rollout starts a PostgreSQL 17 binary on a
> PostgreSQL 18 data directory and crash-loops terminally — and the finalize hook has already removed
> `pgdata-pg17-bak`, so there is no in-place way back. Do **not** set `minio.enabled: false` on its
> own either: the chart's fail-fast refuses `upgrade.enabled=true` without MinIO, so every subsequent
> helm operation aborts at render. Choose one:
> **(A)** leave `upgrade.enabled` / `targetVersion` / `backupCompleted` **and** `minio.enabled` in
> place permanently; or **(B)** in **one** pass set `postgres.image.tag: "18"` **and**
> `postgres.upgrade.enabled: false` **and** `minio.enabled: false`, which is the only way the
> database pod stops pulling an object-store image and MinIO stops holding a PVC for a one-off.
> Under (A) a healthy, already-upgraded PG18 pod restart still does **no** work outside the pod —
> the `.needs-restore` skip guard is preserved — but the image pull remains. See "Cleanup After
> Successful Upgrade" in the operator runbook (`docs/docs/manage/postgres-upgrade-process.md`).

> **Air-gap prerequisite:** `common-minio:RELEASE.2025-09-07T16-13-09Z-cpuv1` must be present in the
> mirror alongside `common-postgres:17`/`:18` before either upgrade phase is run.

#### **MinIO Deployment selector de-versioned — `helm upgrade` no longer fails with an immutable-selector error** ([PCP-22409])

The MinIO `Deployment`'s `spec.selector.matchLabels` was emitted via the shared `mcp-stack.labels`
helper, which includes the version-bearing `helm.sh/chart: mcp-stack-<version>` label. Because
`spec.selector` is **immutable**, every chart-version bump changed the selector and made
`helm upgrade` fail with `spec.selector: field is immutable` on any existing MinIO install (MinIO is
enabled for the PostgreSQL major-upgrade backup/restore flow — follow-up to [PCP-22375]).

* The **Deployment** selector is now the version-free `app: <release>-mcp-stack-minio` (mirroring
  `deployment-postgres.yaml`), a label the pod template already carries — so it never changes across
  upgrades. `metadata.labels` and the pod-template labels are **unchanged**: they keep the full
  `mcp-stack.labels` plus `app.kubernetes.io/component: minio` and `app: <fullname>-minio`, so the
  plain `-minio` NetworkPolicy and the PCP-22375 `-minio-upgrade` NetworkPolicy podSelectors still match.
* The MinIO **Service** selector is now **version-free** too (`app: <release>-mcp-stack-minio` +
  `app.kubernetes.io/component: minio`), matching every other Service in the chart. A version-bearing
  Service selector would drop the still-running old MinIO pod from the Service endpoints during a
  version-bump rollout (its `helm.sh/chart` label lags a version behind); the version-free selector
  keeps it in the endpoints throughout.
* The MinIO Deployment now sets **`strategy: Recreate`** (mirroring `deployment-postgres.yaml` /
  `deployment-redis.yaml`). MinIO is a single-writer server on a ReadWriteOnce PVC at `replicas: 1`;
  the default RollingUpdate would surge a second pod that cannot attach the RWO volume →
  Multi-Attach deadlock on every future version-bump upgrade once the selector is stable. `Recreate`
  tears down the old pod before starting the new one.
* **One-time manual migration:** when upgrading from a pre-fix release (mcp-stack chart ≤ 1.0.0-RC-25)
  whose live MinIO Deployment still has the old version-bearing selector, delete it once (the PVC and
  its data are preserved) and re-run the upgrade:
  `kubectl delete deployment <release>-mcp-stack-minio --cascade=foreground` — see the rendered
  `NOTES.txt` upgrade caution.

#### **PostgreSQL major upgrade: backup/migration-check pods are no longer network-fenced during the hook phase** ([PCP-22375])

On a `helm upgrade` the postgres major-version upgrade hooks (`-postgres-backup`,
`helm.sh/hook: pre-upgrade`, hook-weight `-5`; and `-postgres-migration-check`, `post-upgrade`)
run in the Helm hook phase — the main-manifest NetworkPolicies (`networkpolicies.yaml`) are
reconciled only in the main phase, i.e. *after* the pre-upgrade backup Job has already tried to
reach PostgreSQL / MinIO. When upgrading from a release whose persistent postgres/minio NP did
not yet carry the upgrade-job ingress rules, the backup pod was fenced off and the upgrade
stalled. Two changes fix this:

* The persistent postgres and minio NP upgrade-job ingress rules are now gated only on
  `networkPolicies.postgres.allowUpgradeJobs` / `networkPolicies.minio.allowUpgradeJobs`
  (no longer coupled to `postgres.upgrade.enabled`), so the allow-rules exist in the steady
  state and are already present the next time an upgrade is attempted.
* A new pre-upgrade hook template (`networkpolicy-postgres-upgrade.yaml`) emits hook-scoped
  `-postgres-upgrade` / `-minio-upgrade` NetworkPolicies (hook-weight `-10`, so they are
  created before the backup Job at `-5`; delete-policy
  `before-hook-creation,hook-succeeded,hook-failed`, so they are cleaned up after the pre-upgrade
  phase whether it SUCCEEDS or FAILS; if an upgrade is interrupted first (e.g. Helm client crash),
  `before-hook-creation` removes any residual hook NP on the next upgrade so it never accumulates),
  which grant the same
  ingress for the duration of the upgrade hooks. Gated on `postgres.upgrade.enabled`,
  `targetVersion == "18"`, `not backupCompleted` AND the respective `allowUpgradeJobs` flag.
* A fail-fast guard in `deployment-postgres.yaml` now refuses to render when
  `postgres.upgrade.enabled=true` and `networkPolicies.enabled=true` but either
  `networkPolicies.postgres.allowUpgradeJobs` or `networkPolicies.minio.allowUpgradeJobs` is
  `false` — otherwise the backup Job would be silently fenced off and the upgrade would stall.
  Set `networkPolicies.enabled=false` to bypass NetworkPolicy enforcement entirely.

#### **lite→full upgrade: DB-migration Job no longer runs before its dependencies exist** ([PCP-20712])

On a lite→full `helm upgrade`, the `-migration` Job (a Helm hook) fired in the `pre-upgrade` phase —
before the main-manifest phase created the resources it references (the postgres secret and the
gateway `-gateway-secret` / `-gateway-config`). In lite mode the mcp-stack sub-chart is not deployed,
so on the first full-mode upgrade none of those resources pre-existed → the Job pod could not build
its container env → `CreateContainerConfigError`, and the migration had to be run by hand. (A fresh
full-mode install was unaffected — it uses the `post-install` hook, which runs after the main phase.)
Now:

* `migration.hookPhase` is a new value; its default is **`post-install,post-upgrade`**, so the
  migration runs after the main phase has created its deps on both install and upgrade. The Job also
  carries `helm.sh/hook-weight: -5`, so it precedes the other post-upgrade hooks it must beat:
  `registration-jobs` (needs the migrated schema) and `postgres-migration-check`.
* The Job's `envFrom` refs are now `optional`, so a `pre-*` `hookPhase` override cannot
  `CreateContainerConfigError` on a not-yet-created ConfigMap/Secret.
* Override `migration.hookPhase: "pre-install,pre-upgrade"` only when Postgres **and** the gateway
  secret/config are externally managed and already present (e.g. an OCP PGO profile).

> **Caveat:** because the `-migration` Job is now a `post-*` hook on both install and upgrade, a
> manual `helm install --wait` **or** `helm upgrade --wait` of a full-mode release deadlocks (Helm
> waits for Deployment-Ready before `post-*` hooks; the gateway is not Ready until the migration
> runs). The production orchestrator uses neither, so the fresh install and the lite→full upgrade are
> unaffected. For a manual full-mode install/upgrade, omit `--wait`.

#### **External-DB production: gateway no longer crash-loops (exit 137) under a slow PostgreSQL** ([PCP-20499])

In external-DB production mode under a slow external PostgreSQL, the gateway ran its alembic
migration inline in the main container; a multi-minute migration outlived the liveness-probe
window → kubelet SIGKILL (exit 137) → CrashLoopBackOff. Now:

* The app container sets `MCPGATEWAY_SKIP_MIGRATIONS` (from `migration.enabled`) so it skips the
  inline `alembic upgrade head` and only fast-checks schema-at-head; the `-migration` Job is the
  sole migrator.
* The `migration.enabled` startupProbe execs `check_schema_at_head` (was `db_isready.py`) so the
  pod refuses Ready until the schema is migrated.

> **Caveat:** the gateway Deployment now depends on the post-install `-migration` Job, so a
> **manual `helm install --wait`** of a *fresh* full-mode release deadlocks (bundled or external
> PG alike — the dependency is on the post-install Job, not the DB kind; Helm
> waits for Deployment-Ready before post-install hooks). The production orchestrator deploy does
> **not** use `--wait` (unaffected). For a manual full-mode install, omit `--wait`.
> _Superseded by [PCP-20712]: the migration default is now `post-install,post-upgrade`, so a manual
> `helm upgrade --wait` deadlocks too — the earlier "upgrades are safe (`pre-upgrade` runs first)"
> note no longer holds._

### Changed

#### **🔐 Production-Hardened Default Values** ([#3550](https://github.com/IBM/mcp-context-forge/pull/3550))

Aligned `values.yaml` with `config.py` secure defaults and tightened for production deployments.

**Security defaults now match config.py:**
* `ENVIRONMENT`: `development` → `production`
* `PASSWORD_REQUIRE_UPPERCASE/LOWERCASE/SPECIAL`: `false` → `true`
* `REQUIRE_STRONG_SECRETS`: `false` → `true`
* `MCPGATEWAY_GRPC_REFLECTION_ENABLED`: `true` → `false` (exposes service definitions)
* `OTEL_EXPORTER_OTLP_INSECURE`: `true` → removed (commented out; default false)
* `OTEL_TRACES_EXPORTER`: `otlp` → `none` (no collector configured by default)
* `APP_DOMAIN` / `ALLOWED_ORIGINS`: `http://localhost` → `https://gateway.local`
* `pullPolicy`: `Always` → `IfNotPresent`

**New security flags (all explicit deny):**
* `ALLOW_UNAUTHENTICATED_ADMIN: "false"`
* `TRUST_PROXY_AUTH_DANGEROUSLY: "false"`
* `PUBLIC_REGISTRATION_ENABLED: "false"`
* `MCPGATEWAY_STDIO_TRANSPORT_ENABLED: "false"`
* `PLUGINS_CAN_OVERRIDE_RBAC: "false"`
* `FAILED_LOGIN_MIN_RESPONSE_MS: "250"`
* `TOKEN_USAGE_LOGGING_ENABLED: "true"` / `TOKEN_LAST_USED_UPDATE_INTERVAL_MINUTES: "5"`
* `SSRF_BLOCKED_NETWORKS` / `SSRF_BLOCKED_HOSTS` (explicit cloud metadata blocklists)

**Features disabled by default:**
* `LLMCHAT_ENABLED`: `true` → `false` (enable only when LLM providers configured)
* Roots: `DEFAULT_ROOTS/ALLOWED_ROOTS: "[]"`, hidden from UI via `MCPGATEWAY_UI_HIDE_SECTIONS`
* gRPC, OTEL, plugins, session pool sub-settings collapsed behind disabled master switches

**Removed unnecessary settings:**
* `DB_DRIVER` (chart uses PostgreSQL), `DB_SQLITE_BUSY_TIMEOUT`, `DB_QUERY_LOG_*` (7 dev settings)
* `MASKED_AUTH_VALUE`, `PLUGINS_CLI_*`, `TEMPLATES_DIR`/`STATIC_DIR`
* `VALIDATION_*_PATTERN` regex patterns (18 patterns — config.py defaults are secure)
* LLM settings (`GATEWAY_MODEL`, `GATEWAY_TEMPERATURE`, `LLM_*`)

**Collapsed disabled feature sub-settings** (commented out with "uncomment when enabling"):
* Plugins (17), SSO providers (~55), SMTP (9), Session Pool (13), Session Affinity (3)
* Performance Monitoring (7), Security Logging (4), External Log Sinks (5)
* Ed25519 (4), Header Passthrough (2), File Logging (6), gRPC (4)

> **Migration:** If you previously relied on `ENVIRONMENT=development` behavior (relaxed CORS, insecure cookies), set `ENVIRONMENT: development` in your override values file. If you used LLM Chat, add `LLMCHAT_ENABLED: "true"` and the `LLM_*` / `GATEWAY_*` settings to your overrides.

### Added

* `charts/mcp-stack/values-minikube.yaml` — local development overlay for minikube (relaxed SSRF, dev credentials, single replica, `pullPolicy: Never`)

---

## [1.0.0-RC-18]

### Fixed

#### **🔐 URL-encode DATABASE_URL / REDIS_URL credentials at runtime (PCP-21191)**

`DATABASE_URL` (and the bundled-Redis + auth `REDIS_URL`) were assembled via literal
Kubernetes `$(VAR)` env substitution, which does **not** URL-encode. A PostgreSQL or
Redis user/password containing URL-reserved characters (`@ : / # ?`) produced a
malformed DSN — the gateway and the migration Job then failed to connect (host
mis-parsed, port `ValueError`). This widened with the external customer-managed DB
paths (PCP-20620 / PCP-21401), whose credentials are arbitrary.

The credentials are now percent-encoded at container start by a shared shell prelude
(`mcp-stack.databaseUrlEncode` / `mcp-stack.redisUrlEncode`, using the `python3`
already in the image, reading `os.environ` so shell metacharacters are safe). User and
password are encoded and an IPv6 host literal is bracketed (the db name is passed
through — SQLAlchemy 2.x decodes the userinfo but not the URL path, so normal PG
identifiers stay correct). Applied to the gateway container command, its `startupProbe`, and the migration Job;
`DATABASE_URL` is no longer declared as a raw env var. Chart-only change; no image
rebuild. See `tests/dsn-encode-assert.sh`.

**Upgrade / behavior notes:**
* An operator-supplied `DATABASE_URL` (via `mcpContextForge.config`/`envFrom`) is now
  **authoritative** in full mode (the `[ -z "$DATABASE_URL" ]` guard preserves it). The
  stock `values.yaml` sets no such key; a `--reuse-values` upgrade that carried a stray
  `DATABASE_URL` would now take precedence over the derived Postgres URL.
* On the bundled-Redis + auth path `REDIS_URL` is **re-derived (encoded) at runtime**;
  supply a custom Redis URL via `redis.external.url` / `redis.external.existingSecret`.
* **PgBouncer** (`pgbouncer.enabled=true`, off by default) is **not** covered — the
  edoburu image does not URL-decode the DSN, so reserved-char passwords remain
  unsupported there pending a discrete-`DB_*`-env fix.

## [1.0.0-RC2] - 2026-02-28

### Added

#### **🔐 ServiceAccount Support** ([#1718](https://github.com/IBM/mcp-context-forge/pull/1718))
* Optional ServiceAccount configuration for cloud IAM integration (AWS IRSA, GCP Workload Identity)
* `serviceAccount.create` - Create a dedicated ServiceAccount for all pods (default: `false`)
* `serviceAccount.name` - Custom ServiceAccount name (uses release fullname if empty)
* `serviceAccount.annotations` - IAM role annotations for cloud provider integration
* `serviceAccount.automountServiceAccountToken` - Control token mounting (default: `true`)
* Applied to all Deployments and Jobs in the chart
* Disabled by default to maintain backward compatibility

#### **🔧 Extra Environment Variables Support** ([#2047](https://github.com/IBM/mcp-context-forge/issues/2047))
* `extraEnv` - Inject additional environment variables directly into the gateway container
* `extraEnvFrom` - Mount environment variables from existing Secrets or ConfigMaps
* Enables injection of sensitive credentials (SSO secrets, external DB URLs) without modifying templates
* Placed after derived URLs so user values can override `DATABASE_URL`/`REDIS_URL` if needed
* Schema validation catches common mistakes (missing `name`, invalid `secretKeyRef` shape)

### Fixed

* **PgBouncer ServiceAccount** ([#1718](https://github.com/IBM/mcp-context-forge/pull/1718)) - Added missing `serviceAccountName` to pgbouncer deployment for consistency with other components

### Changed

#### **⚡ Metrics Performance Defaults** ([#1799](https://github.com/IBM/mcp-context-forge/issues/1799))
* **Changed default behavior** - Raw metrics now deleted after hourly rollups exist (1 hour retention)
  - `METRICS_DELETE_RAW_AFTER_ROLLUP`: `false` → `true`
  - `METRICS_DELETE_RAW_AFTER_ROLLUP_DAYS` → `METRICS_DELETE_RAW_AFTER_ROLLUP_HOURS` (units now hours)
  - `METRICS_DELETE_RAW_AFTER_ROLLUP_HOURS`: `168` → `1`
  - `METRICS_ROLLUP_LATE_DATA_HOURS`: `4` → `1`
  - `METRICS_CLEANUP_INTERVAL_HOURS`: `24` → `1`
  - `METRICS_RETENTION_DAYS`: `30` → `7`
* **Rationale**: Prevents unbounded table growth under sustained load while preserving analytics in hourly rollups
* **Opt-out**: Set `METRICS_DELETE_RAW_AFTER_ROLLUP=false` to preserve previous behavior
* **External observability**: If using ELK, Datadog, or similar platforms, raw metrics are redundant - the new defaults are optimal

#### **🩹 Upgrade Workaround for Legacy BETA-2 Releases**
* **Scope**: Applies to upgrades starting from a release originally installed with chart/app `1.0.0-BETA-2`
* **Symptom**: `helm upgrade` may fail with immutable selector error on MinIO Deployment (`spec.selector ... field is immutable`)
* **Workaround**: Delete only the MinIO Deployment, then rerun upgrade
  - `kubectl delete deployment -n <namespace> <release>-minio`
  - `helm upgrade <release> charts/mcp-stack -n <namespace> ...`
* **Data safety**: This workaround preserves existing PVCs and recreates the MinIO Deployment with current labels

#### **📦 MinIO Default Disabled by Default**
* `minio.enabled` default changed from `true` to `false`
* **Rationale**: MinIO in this chart is used by PostgreSQL major-upgrade backup/restore flow and is not needed on the regular request path
* **Migration**: Set `minio.enabled=true` when using `postgres.upgrade.enabled=true`
* **Upgrade safety**: If your existing release still needs MinIO, pin `minio.enabled=true` in your values before upgrade to avoid MinIO resources being pruned
* **Validation**: Chart now fails template rendering if `postgres.upgrade.enabled=true` while `minio.enabled=false`

#### **🗄️ PostgreSQL Upgrade Safety Hardening**
* Internal PostgreSQL Deployment now always uses `strategy.type=Recreate` to prevent overlapping old/new DB pods on the same PVC
* Added `postgres.terminationGracePeriodSeconds` (default: `120`) for graceful shutdown window
* Added `postgres.lifecycle.preStop.enabled` (default: `true`) to run a clean `pg_ctl ... stop` before termination
* Added `postgres.persistence.useReadWriteOncePod` (default: `true`) to prefer strict single-pod mount semantics where supported
* **Compatibility**: If your storage class does not support `ReadWriteOncePod`, set `postgres.persistence.useReadWriteOncePod=false` and keep `accessModes: [ReadWriteOnce]`

#### **🔒 Ingress TLS and Redirect Hardening**
* Enabled ingress TLS defaults for:
  - `mcpContextForge.ingress.tls.enabled: true`
  - `mcpFastTimeServer.ingress.tls.enabled: true`
* Ingress templates now auto-generate TLS secret names when unset:
  - Gateway: `<release>-ingress-tls`
  - Fast-time: `<release>-fast-time-ingress-tls`
* For nginx ingress classes with TLS enabled, chart now applies secure defaults unless overridden:
  - `nginx.ingress.kubernetes.io/ssl-redirect: "true"`
  - `nginx.ingress.kubernetes.io/force-ssl-redirect: "true"`
  - `nginx.ingress.kubernetes.io/hsts: "true"`
  - `nginx.ingress.kubernetes.io/hsts-max-age: "31536000"`
  - `nginx.ingress.kubernetes.io/hsts-include-subdomains: "true"`

## [0.9.1] - 2025-12-03

### Added
* **Helm Hook Support for Migration Job** - enable recreation of the migration Job on every deployment
  - helm.sh/hook: pre-install,pre-upgrade — ensures the migration Job runs automatically during installs and upgrades
  - helm.sh/hook-delete-policy: before-hook-creation,hook-succeeded — removes old migration Jobs to prevent immutable field errors
  - Eliminates upgrade failures caused by changes to spec.template in Kubernetes Jobs

### Changed
* **Chart version** - Bumped to 0.9.1 for migration job fix

## [0.9.0] - 2025-11-05

### Added
* **Ed25519 Certificate Signing** - Digital certificate signing and verification using Ed25519 cryptographic signatures:
  - `ENABLE_ED25519_SIGNING` - Enable/disable Ed25519 certificate signing (default: "false")
  - `ED25519_PRIVATE_KEY` - Current Ed25519 private key for signing (base64-encoded)
  - `PREV_ED25519_PRIVATE_KEY` - Previous Ed25519 private key for graceful key rotation (base64-encoded)
  - Built-in key generation utility at `mcpgateway/utils/generate_keys.py`
  - Zero-downtime key rotation support with automatic fallback verification
  - Complete documentation with Kubernetes examples and External Secrets integration
  - Ensures certificate authenticity and prevents tampering using RFC 8032 algorithm

### Changed
* **Chart version** - Bumped to 0.9.0 for Ed25519 certificate signing support

## [0.6.1] - 2025-09-01

### Added
* **Enhanced Authentication Configuration** - Comprehensive email-based authentication support with new environment variables:
  - Email authentication: `EMAIL_AUTH_ENABLED`, `PLATFORM_ADMIN_EMAIL/PASSWORD/FULL_NAME`
  - Password policies: `PASSWORD_MIN_LENGTH`, `PASSWORD_REQUIRE_*` settings
  - Account lockout: `MAX_FAILED_LOGIN_ATTEMPTS`, `ACCOUNT_LOCKOUT_DURATION_MINUTES`
  - Argon2id hashing: `ARGON2ID_TIME_COST/MEMORY_COST/PARALLELISM`
* **SSO Integration** - Single Sign-On support for multiple providers:
  - GitHub OAuth: `SSO_GITHUB_*` configuration options
  - Google OAuth: `SSO_GOOGLE_*` configuration options
  - IBM Security Verify: `SSO_IBM_VERIFY_*` configuration options
  - Okta OIDC: `SSO_OKTA_*` configuration options
  - SSO policies: `SSO_AUTO_CREATE_USERS`, `SSO_TRUSTED_DOMAINS`, `SSO_REQUIRE_ADMIN_APPROVAL`
* **A2A (Agent-to-Agent) Features** - Complete A2A agent configuration:
  - `MCPGATEWAY_A2A_ENABLED/MAX_AGENTS/DEFAULT_TIMEOUT/MAX_RETRIES/METRICS_ENABLED`
* **Personal Teams Management** - Team collaboration features:
  - `AUTO_CREATE_PERSONAL_TEAMS`, `PERSONAL_TEAM_PREFIX`
  - `MAX_TEAMS_PER_USER/MEMBERS_PER_TEAM`, `INVITATION_EXPIRY_DAYS`
* **Enhanced Logging Configuration** - Extended logging capabilities:
  - File logging: `LOG_TO_FILE/FILEMODE/FILE/FOLDER`
  - Rotation: `LOG_ROTATION_ENABLED/MAX_SIZE_MB/BACKUP_COUNT`
  - Buffer management: `LOG_BUFFER_SIZE_MB`
* **OpenTelemetry Observability** - Comprehensive tracing and metrics:
  - OTLP configuration: `OTEL_EXPORTER_OTLP_ENDPOINT/PROTOCOL/HEADERS`
  - Alternative backends: `OTEL_EXPORTER_JAEGER/ZIPKIN_ENDPOINT`
  - Performance tuning: `OTEL_BSP_*` batch span processor settings
* **Well-Known URI Support** - RFC compliance for discovery:
  - `WELL_KNOWN_ENABLED/ROBOTS_TXT/SECURITY_TXT/CUSTOM_FILES/CACHE_MAX_AGE`
* **Plugin Framework Configuration** - Plugin system support:
  - `PLUGINS_ENABLED/CONFIG_FILE/CLI_COMPLETION/CLI_MARKUP_MODE`
* **Enhanced Security Features** - Additional security configurations:
  - MCP client auth: `MCP_CLIENT_AUTH_ENABLED/TRUST_PROXY_AUTH/PROXY_USER_HEADER`
  - OAuth settings: `OAUTH_REQUEST_TIMEOUT/MAX_RETRIES`
  - Header passthrough: `ENABLE_HEADER_PASSTHROUGH/DEFAULT_PASSTHROUGH_HEADERS`
  - JWT enhancements: `JWT_AUDIENCE/ISSUER`, `REQUIRE_TOKEN_EXPIRATION`
* **Additional Configuration** - Miscellaneous enhancements:
  - SSE keepalive: `SSE_KEEPALIVE_ENABLED/INTERVAL`
  - Tool routing: `GATEWAY_TOOL_NAME_SEPARATOR`
  - Health checks: `GATEWAY_VALIDATION_TIMEOUT`
  - HTTP retry: `RETRY_MAX_ATTEMPTS/BASE_DELAY/MAX_DELAY/JITTER_MAX`
  - Bulk import: `MCPGATEWAY_BULK_IMPORT_ENABLED/MAX_TOOLS/RATE_LIMIT`

### Changed
* **Chart version** - Bumped to 0.6.1 to reflect extensive configuration additions
* **Configuration organization** - Improved categorization and documentation of environment variables

## [0.3.0] - 2025-07-08 (pending)

### Added
* **values.schema.json** - Complete JSON schema validation for all chart values with proper validation rules, descriptions, and type checking
* **NetworkPolicy support** - Optional network policies for pod-to-pod communication restrictions
* **ServiceMonitor CRD** - Optional Prometheus ServiceMonitor for metrics collection
* **Pod Security Standards** - Enhanced security contexts following Kubernetes Pod Security Standards
* **Multi-architecture support** - Chart now supports ARM64 and AMD64 architectures
* **Backup and restore** - Optional backup job for PostgreSQL data with configurable retention

### Changed
* **Improved resource management** - Better default resource requests/limits based on production usage patterns
* **Enhanced probe configuration** - More flexible health check configuration with support for custom headers and paths
* **Streamlined template structure** - Consolidated related templates and improved template helper functions
* **Better secret management** - Support for external secret management systems (External Secrets Operator)

### Fixed
* **Ingress path handling** - Fixed path routing issues when deploying under subpaths
* **PVC storage class** - Resolved issues with dynamic storage class provisioning
* **Secret references** - Fixed circular dependency issues in secret template generation


## [0.2.1] - 2025-07-03 (pending)

### Added
* **Horizontal Pod Autoscaler** - Full HPA support for mcpgateway with CPU and memory metrics
* **Fast Time Server** - Optional high-performance Go-based time server deployment
* **Advanced ingress configuration** - Support for multiple ingress controllers and path-based routing
* **Migration job** - Automated database migration job using Alembic with proper startup dependencies
* **Comprehensive health checks** - Detailed readiness and liveness probes for all components

### Changed
* **Enhanced NOTES.txt** - Comprehensive post-installation guidance with troubleshooting commands
* **Improved resource defaults** - Better resource allocation based on component requirements
* **Simplified configuration** - Consolidated environment variable management via ConfigMaps and Secrets

### Fixed
* **Service selector consistency** - Fixed label selectors across all service templates
* **Template rendering** - Resolved issues with conditional template rendering
* **Secret name generation** - Fixed helper template for PostgreSQL secret name resolution


## [0.2.0] - 2025-06-24

### Added
* **Complete Helm chart** - Full-featured Helm chart for MCP Stack deployment
* **Multi-service architecture** - Deploy MCP Gateway, PostgreSQL, Redis, PgAdmin, and Redis Commander
* **Configurable deployments** - Comprehensive values.yaml with ~100 configuration options
* **Template helpers** - Reusable template functions for consistent naming and labeling
* **Ingress support** - NGINX ingress controller support with SSL termination
* **Persistent storage** - PostgreSQL persistent volume claims with configurable storage classes
* **Resource management** - CPU and memory limits/requests for all components
* **Health monitoring** - Readiness and liveness probes for reliable deployments

### Infrastructure
* **Container registry** - Chart packages published to GitHub Container Registry
* **Documentation** - Comprehensive README with installation and configuration guide
* **Template validation** - Helm lint and template testing in CI/CD pipeline
* **Multi-environment support** - Development, staging, and production value configurations

### Components
* **MCP Gateway** - FastAPI-based gateway with configurable replicas and scaling
* **PostgreSQL 17** - Production-ready database with backup and recovery options
* **Redis** - In-memory cache for sessions and temporary data
* **PgAdmin** - Web-based PostgreSQL administration interface
* **Redis Commander** - Web-based Redis management interface
* **Migration Jobs** - Automated database schema migrations with Alembic

### Security
* **RBAC support** - Kubernetes role-based access control configuration
* **Secret management** - Secure handling of passwords, JWT keys, and connection strings
* **Network policies** - Optional pod-to-pod communication restrictions
* **Security contexts** - Non-root containers with proper security settings

### Configuration
* **Environment-specific values** - Separate configuration for different deployment environments
* **External dependencies** - Support for external PostgreSQL and Redis instances
* **Scaling configuration** - Horizontal pod autoscaling and resource optimization
* **Monitoring integration** - Prometheus metrics and health check endpoints

### Changed
* **Naming convention** - Consistent resource naming using Helm template helpers
* **Label management** - Standardized Kubernetes labels across all resources
* **Documentation structure** - Improved README with troubleshooting and best practices

### Fixed
* **Template consistency** - Resolved naming conflicts and selector mismatches
* **Resource dependencies** - Fixed startup order and dependency management
* **Configuration validation** - Proper validation of required and optional values

---

## Release Notes

### Upgrading from 0.1.x to 0.2.x

**Breaking Changes:**
- Chart structure completely redesigned
- New values.yaml format with nested configuration
- Resource naming convention changed to use template helpers
- Ingress configuration restructured

**Migration Steps:**
1. Export existing configuration: `helm get values <release-name> > old-values.yaml`
2. Update values to new format (see README.md for examples)
3. Test upgrade in non-production environment
4. Perform rolling upgrade: `helm upgrade <release-name> mcp-stack -f new-values.yaml`

### Compatibility Matrix

| Chart Version | App Version | Kubernetes | Helm |
|---------------|-------------|------------|------|
| 0.3.x         | 0.3.x       | 1.23+      | 3.8+ |
| 0.2.x         | 0.2.x       | 1.21+      | 3.7+ |
| 0.1.x         | 0.1.x       | 1.19+      | 3.5+ |

### Support Policy

- **Current version (0.3.x)**: Full support with new features and bug fixes
- **Previous version (0.2.x)**: Security updates and critical bug fixes only
- **Older versions (0.1.x)**: Best effort support, upgrade recommended

---

### Release Links

* **Chart Repository**: [OCI Registry](https://github.com/IBM/mcp-context-forge/pkgs/container/mcp-context-forge%2Fmcp-stack)
* **Documentation**: [Helm Deployment Guide](https://ibm.github.io/mcp-context-forge/deployment/helm/)
* **Source Code**: [GitHub Repository](https://github.com/IBM/mcp-context-forge/tree/main/charts/mcp-stack)
* **Issue Tracker**: [GitHub Issues](https://github.com/IBM/mcp-context-forge/issues)
