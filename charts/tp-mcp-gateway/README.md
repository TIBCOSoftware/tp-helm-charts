# tp-mcp-gateway

TIBCO Platform MCP Gateway — one per Data Plane, deployed and managed from MCP Hub. It wraps the
vendored ContextForge `mcp-stack` sub-chart (`charts/mcp-stack`).

## Modes

- **Lite** (`lite.enabled: true` **and** `mcp-stack.enabled: false` — the chart defaults to Full,
  and `templates/mode-validate.yaml` rejects a render with both enabled): a single pod with SQLite
  and an in-memory cache. No PostgreSQL, no Redis. This is what MCP Hub's Register Gateway wizard
  deploys by default.
- **Full** (`mcp-stack.enabled: true`, `lite.enabled: false` — the chart default): the gateway with PostgreSQL and Redis, each either
  bundled in the chart ("built-in") or an external service the Data Plane registers as a
  `DBCONFIG` / `REDISCONFIG` resource.

## Public access and the Full mode

On the OpenShift router and on Gateway API controllers other than Istio and NGINX Gateway Fabric, a
Full gateway is not published on the public endpoint; it is reachable on the private path (Control
Plane, in-cluster clients). Use a Lite gateway, or a supported Ingress controller, for public MCP
access. Its OAuth callback and authorize routes and its OAuth discovery routes are still published.

Why: those two edges can only express a path prefix, so they cannot publish a gateway's per-server MCP
endpoints without also publishing its server registry paths, which belong to the private path. A Lite
gateway keeps its public MCP route on those edges as before. On those Gateway API controllers a Full
gateway also refuses `publicApi.gatewayApiAllowlistEnabled=false`, which would publish the whole gateway
prefix; `helm upgrade --reuse-values` carries a previous `false` over, so pass
`--set publicApi.gatewayApiAllowlistEnabled=true` (or drop the key). The edges that can express the exact
per-server path (traefik, nginx, haProxy, and Gateway API on Istio or NGINX Gateway Fabric) publish a Full
gateway's MCP endpoints as before. The guard is `dev/mcp-gateway-render-tests/full-gw-public-edge-assert.sh`
(PCP-26950).

## Authentication in the Full mode

Since 1.23 a Full gateway requires authentication by default, as a Lite gateway does:
`mcp-stack.mcpContextForge.config` sets `AUTH_REQUIRED: "true"`, `MCP_REQUIRE_AUTH: "true"` and
`ALLOW_UNAUTHENTICATED_ADMIN: "false"`, the defaults of the vendored `mcp-stack` sub-chart. A request to the MCP
endpoints or the gateway's REST API without valid credentials is refused with 401 (the health and readiness
endpoints stay open), and a request without credentials is never given administrator access. Earlier releases
set `"false"`, `"false"` and `"true"` in the Full mode. The gateway reads these values when its pods start.

**Gateways that MCP Hub installs.** MCP Hub sets the same values in `global.tpMcpGateway.config` for every
gateway it deploys or upgrades, so a Full gateway installed on an earlier release takes them, and restarts its
pods, when MCP Hub upgrades it. MCP Hub reaches its gateways through the `tp-mcp-gateway-proxy` sidecar, which
authenticates each call and passes it to the gateway as the platform administrator,
`mcp-hub-admin@platform.local`. The gateway accepts that identity only with `MCP_CLIENT_AUTH_ENABLED: "false"`
and `PLATFORM_ADMIN_EMAIL: "mcp-hub-admin@platform.local"`, which MCP Hub also sets. If a Full gateway's chart
values set `MCP_CLIENT_AUTH_ENABLED: "true"` (for example in its chart values in MCP Hub), the gateway refuses
MCP Hub's own calls with 401: pushes, tool listings and token operations fail. To check, look for
`MCP_CLIENT_AUTH_ENABLED` under `global.tpMcpGateway.config` in `helm get values <release> -n <namespace>`, and
read the running value in each gateway pod:
`kubectl exec <pod> -c mcp-context-forge -n <namespace> -- printenv MCP_CLIENT_AUTH_ENABLED`. Remove that value
(or set it to `"false"`) and redeploy the gateway.

**Gateways you install with Helm.** One rule applies to every key this section names: in the Full mode a key in
`global.tpMcpGateway.config` (the shared map) outranks the same key in `mcp-stack.mcpContextForge.config`. So
before you set a key in `mcp-stack.mcpContextForge.config`, check that the release's values do not set it in the
shared map (`helm get values <release> -n <namespace>`); if they do, change or remove it there.

A new install takes the new defaults, so its clients need credentials the gateway accepts (the platform
administrator's generated password is in the release's gateway Secret, see "Where the gateway's keys come from"
below). An upgrade that reuses the release's values (`--reuse-values`, `--reset-then-reuse-values`, or no values
flag) keeps any of the three keys those values set, and `--reuse-values` also keeps the OLD chart's defaults, so
an existing Full gateway upgraded with it keeps `"false"` / `"false"` / `"true"`. To move an existing gateway, set
the three keys explicitly in `mcp-stack.mcpContextForge.config`, together with the values file or reuse flag you
normally pass (an upgrade given only `--set` values and no reuse flag drops the release's other values). An upgrade
that changes the gateway image restarts its pods; after one that changes only values, restart them
(`kubectl rollout restart deployment/<release>-mcp-stack-mcpgateway -n <namespace>`) and read the running values
in each pod.

The `tp-mcp-gateway-proxy` sidecar fronts a Full gateway whenever discovery or `tibcoProxy` is on, which is the
default. If anything other than MCP Hub calls such a gateway on its private Control Plane route, set the two values
MCP Hub sets in `mcp-stack.mcpContextForge.config` (not in the shared map, which also reaches Lite):
`MCP_CLIENT_AUTH_ENABLED: "false"` and `PLATFORM_ADMIN_EMAIL: "mcp-hub-admin@platform.local"`.

**Keeping the old values (not recommended).** With them the gateway accepts requests without credentials and
gives them administrator access. For a gateway you install with Helm, set them in
`mcp-stack.mcpContextForge.config`, which applies to the Full mode only:

```yaml
mcp-stack:
  mcpContextForge:
    config:
      AUTH_REQUIRED: "false"
      MCP_REQUIRE_AUTH: "false"
      ALLOW_UNAUTHENTICATED_ADMIN: "true"
```

For a gateway MCP Hub manages, MCP Hub's own values in `global.tpMcpGateway.config` outrank that block, so the
same three keys go under `global.tpMcpGateway.config` in the gateway's chart values in MCP Hub. That map also
applies to the Lite mode: remove the keys before switching the gateway to Lite.

The guards are `dev/mcp-gateway-render-tests/full-secure-auth-assert.sh` and
`dev/mcp-hub-render-tests/gateway-auth-posture-assert.sh` (PCP-27654).

## Open Virtual Servers on a gateway that requires authentication

With `MCP_REQUIRE_AUTH: "true"` (the default in both modes) every MCP call needs a token, including a call to a
Virtual Server that is configured as open (`require_auth` off, no OAuth). The gateway's opt-in waiver
`MCP_VS_OPEN_OVERRIDES_GLOBAL_AUTH: "true"` changes that: such a Virtual Server then serves callers without a
token, while everything else on the gateway still requires one. The chart sets it from a named value, in both
modes:

```yaml
global:
  tpMcpGateway:
    auth:
      vsOpenOverridesGlobalAuth: true   # default false
```

It takes `true` or `false` (the strings `"true"` and `"false"` are read the same); any other value fails the
render. The chart adds the key to the gateway's settings in both modes. A Lite gateway gets it in its container
environment, so changing it restarts the pod. A Full gateway gets it in the data of `<release>-gateway-cfg-<sha8>`.
That ConfigMap keeps its name, because a release upgraded with `--reuse-values` keeps an earlier chart's
reference to it. Changing the value adds or removes the `checksum/vs-open-waiver` annotation on the gateway pod
template, so the Full pods restart when you turn it on and again when you turn it off, with or without
`--reuse-values`.

Before you turn it on:

- It opens **every** Virtual Server that is not explicitly locked down, not one chosen server. An existing Virtual
  Server left open by default becomes reachable without a token as soon as the waiver is on.
- Behind an Authorization Code (user-delegated OAuth) upstream, the user's upstream identity is bound to an
  anonymous MCP session: anyone who holds that session id acts as that user.
- On a Full gateway with more than one worker, a request that is forwarded to another worker is still refused (a
  gateway defect, PCP-25653), so the waiver does not work reliably there. A Lite gateway runs a single worker.

**Gateways that MCP Hub manages.** MCP Hub does not use the named value. Its Redeploy toggle writes the raw key,
`MCP_VS_OPEN_OVERRIDES_GLOBAL_AUTH`, into `global.tpMcpGateway.config`, and the chart passes it through
unchanged (a change there renames the ConfigMap, which restarts the Full pods). If the named value is `true` while
that raw key, in any letter case, holds a value that does not mean true (`true`, `1`, `yes`, `on`, `t`, `y`, any
case), the render fails and names both; set one of them.

The install notes warn while the waiver is on from the named value or from `global.tpMcpGateway.config`. A key
set only in `lite.config` or `mcp-stack.mcpContextForge.config` is not checked. The guard is
`dev/mcp-gateway-render-tests/vs-open-overrides-assert.sh` (PCP-28396).

## The Control Plane port

The `tp-mcp-gateway-proxy` sidecar has a second listener for the Control Plane (`cp-internal`, Service port 81).
Since 1.23 it ALWAYS verifies the Control Plane token on that port, in both modes, or answers 503 (PCP-28208). The
network-trust mode, in which the sidecar did not check the token there and passed every request to the gateway as
the platform administrator, was removed: the chart no longer renders `TIBCO_PROXY_TRUST_CP_NETWORK`, and the keys
`tibcoProxy.trustCPNetwork` (Lite) and `global.tpMcpGateway.tibcoProxy.trustCPNetwork` (Full) are gone. A value
left over from an earlier release, for example one replayed by `--reuse-values`, is ignored, never fails the
render, and makes `helm install`/`helm upgrade` print one line:
`tibcoProxy.trustCPNetwork is ignored since 1.23.0: trust mode was removed. ...` (naming
`global.tpMcpGateway.tibcoProxy.trustCPNetwork` when only that key is left). Helm prints only the top-level
chart's NOTES, so this chart's line appears on a direct install or upgrade of this chart only. The
`tibco-cp-mcp-hub` chart prints its own line for a leftover on its MCP Hub platform gateway. A gateway that MCP
Hub deploys through the Control Plane provisioner shows no NOTES at all.

Prerequisites for verification: the Data Plane's CP Proxy capability (`cp-proxy` in the namespace of
`global.cp.resources.serviceaccount.namespace`, from which `CP_DOMAIN` is built) and the Data Plane and
subscription ids the orchestrator injects (`global.cp.dataplaneId`, `global.cp.subscriptionId`). Without them the
Control Plane port answers 503 with a named `errorCode` and the rest of the gateway keeps serving; the external
port and the probes are not affected. NOTES warn when a value is empty (`cp-internal will answer 503: ...`). The
signal of record on a running gateway is the sidecar's startup `[ERROR] cp-internal:` log line, and MCP Hub
showing cp-internal as not ready.

Where the port exists: a Full gateway always publishes it while the sidecar or discovery fronts the pod. A Lite
gateway publishes it only with a private Control Plane route (`haproxy.enabled=true`). With no route
(`haproxy.enabled=false`, as in `values-standalone.yaml`, `values-cp-platform.yaml` and the MCP Hub platform
gateway) the chart publishes no Control Plane port and tells the sidecar not to listen on one
(`TIBCO_PROXY_CP_INTERNAL_ENABLED=false`, honoured by sidecar images that include tp-mcp-gateway#470; PCP-25915).

Upgrading:
- Upgrade the Control Plane and the gateway WITHOUT `--reuse-values` (or with `--reset-then-reuse-values`, Helm
  3.14 and later). `--reuse-values` replays the old release's values, including its sidecar image tags and
  digests, so the new chart can run an old sidecar image.
- A sidecar image older than tp-mcp-gateway#470 under this chart cannot start its verifying listener and
  crash-loops: it fails closed, never into trust. The supported floor for the sidecar image is tp-mcp-gateway#660.

`mcp-stack.mcpContextForge.extraContainers` is a breaking change in 1.23 (PCP-28208): the render FAILS when it is
set while the sidecar or discovery fronts the pod, which is the Full default (discovery is on). While the sidecar
fronts the pod the gateway binds loopback and trusts its loopback callers as the sidecar, and any container in
the pod shares that loopback. Move the container to its own pod, or turn off both
`global.tpMcpGateway.tibcoProxy.enabled` and `global.tpMcpGateway.discovery.enabled`. The render also fails while
`TRUST_PROXY_AUTH` or `TRUST_PROXY_AUTH_DANGEROUSLY` is on in `mcp-stack.mcpContextForge.config`,
`mcp-stack.mcpContextForge.secret`, `global.tpMcpGateway.config` or `mcp-stack.mcpContextForge.extraEnv` (the key
in any case; `true`, `1`, `t`, `y`, `yes` or `on` in any case, as the gateway reads it; an `extraEnv` entry that
uses `valueFrom` counts as on, since the chart cannot see its value); `extraEnvFrom` is not checked, so never
carry either key there next to an extra container. Overriding the fluent-bit, discovery or dial-home image
(`global.tibco.logging.fluentbit.image.*` and the sidecar `image.*` keys) while the sidecar fronts the pod gives
that image the sidecar's identity on loopback in the same way: run only first-party images there. For the same reason the
fluent-bit log shipper's `global.tibco.logging.fluentbit.otel.host` must be one host name without whitespace and
not a loopback address while the sidecar fronts the pod (a best-effort check of the literal, `*.localhost` names
and an IPv6 zone suffix such as `::1%lo` included: a DNS name that resolves to loopback cannot be seen at render time), and `.port` an integer 1-65535.
While the sidecar fronts the pod an integer, hex or leading-zero IPv4 spelling (`167772165`, `0x0a000005`, `010.0.0.5`)
is refused whatever its value, since the chart does not decode it: write the address in dotted decimal or use a host name. Do not inject a
service-mesh sidecar (Istio, Linkerd) into the gateway pod either: a mesh that forwards inbound traffic to
`127.0.0.1` makes every caller look in-pod. In Full mode NOTES warn when `mcp-stack.mcpContextForge.extraPodLabels`
requests one (`sidecar.istio.io/inject: "true"`, or best-effort a `linkerd.io/inject: enabled` label) while the
sidecar or discovery fronts the pod. Only the Istio label is detectable at render time: Linkerd injects from the
`linkerd.io/inject` annotation (pod or namespace), and the chart cannot see namespace-level injection of either
mesh, so check the running pod: `kubectl get pod <pod> -o jsonpath='{.spec.containers[*].name}'` must not list `istio-proxy` or
`linkerd-proxy`.

The guard is `dev/mcp-gateway-render-tests/cp-internal-no-trust-assert.sh` (every placement, leftover values,
the `--reuse-values` replay of an earlier alpha, the MCP Hub dial-home shapes, the extraContainers and fluent-bit
guards). Release lines: a hand-authored GA or respin recipe must copy each first-party image's digest from the
promoted images, the sidecars included (CHECK 7 of `dev/check-mcp-version-sync.sh` enforces it on every lane).

## Image tag and digest: one build (1.23, PCP-28528)

Each first-party image (`tp-mcp-gateway`, `tp-mcp-discovery`, `tp-mcp-gateway-proxy`,
`tp-mcp-gateway-dialhome-agent`) ships as a tag AND a digest from one build, and the runtime pulls by the digest.
Helm merges values key by key, so an override that set only `<x>.image.tag` used to keep the chart's default
digest: the pod reported the new tag and ran the default build. The image helpers now compare the effective pair to
the pair this chart ships (`templates/_image-pins.tpl`, generated from `values.yaml` when the chart is
released):

- a tag set alone, beside a digest the chart ships, runs that tag **unpinned** (the inherited digest is dropped);
- **Breaking:** this chart's OWN tag beside a digest it does not ship now **fails the render**, naming every values
  key of the image. Before, it ran the other build under this chart's version. This includes a mirror's digest kept
  beside the chart's tag. Remedies, in order: set the tag to the build the digest belongs to (a mirror's own tag
  name), or to `""` to run digest-only and still pinned (not for `dialHome.image`, which requires a tag); or set
  the matching digest; only as a last resort, clear the digest (the tag then runs unpinned);
- a digest-only override (`tag: ""`), a pair the chart does not ship on either side, and third-party images are
  rendered as given.

Set a tag by hand only together with its digest, in the same command. In Full mode the app
(`mcp-stack.mcpContextForge.image`) and the migration Job (`mcp-stack.migration.image`) are separate blocks of the
same image: an override of the app's tag alone moves the app, and the migration Job keeps the build this chart
ships until `mcp-stack.migration.image` moves too. Move both.

Known issues:
- **KB: for a manual upgrade of a gateway the MCP Hub deployed, never replay stored sidecar tag overrides (`-f` of
  the stored values, `--reuse-values` or `--reset-then-reuse-values`) without their digests.** An explicit OLDER
  tag/digest pair replayed that way, plus a third tag set by hand, still renders the third tag on the old build:
  that digest is not one this chart ships, so the check cannot see it was inherited.
- An older tag of the SAME build beside the shipped digest (an alias, e.g. an alpha tag replayed after a GA retag
  kept the digest) renders tag-only: the same build, but unpinned, and the alias tag may not exist in your registry
  (ImagePullBackOff).
- An MCP Hub upgrade through a recipe whose sidecar digests are empty, over a release that stored this chart's tag
  with an older digest, now fails the render instead of silently running the old build. Redeploy, or upgrade with
  the matching digests.
- A Lite digest-only override (`lite.image.tag: ""`) renders an empty `GATEWAY_VERSION`; prefer the build's real
  tag beside its digest.
- The refusal of this chart's own tag beside a foreign digest applies only to images this chart version ships
  WITH a digest. On a version whose `values.yaml` ships an image tag-only (no digest), that image's own tag beside
  any digest is rendered as given, tag and digest, with no error: the runtime pulls the digest's build.
- The check matches an image by the last path segment of its `repository`. A mirror that keeps the image name
  (`my-registry/mirror/tp-mcp-gateway`) is checked; a mirror that renames the image (`mirror/tp-gw-renamed`) is
  not, and its tag and digest are rendered as given.
- In Full mode, an override of the app's tag alone (`mcp-stack.mcpContextForge.image.tag`) runs the app on the new
  build and the migration Job (`mcp-stack.migration.image`) on the build this chart ships, so the migrations and the
  app come from different builds. Nothing fails at render time. Move both blocks, tag and digest.

## Upgrading a standalone gateway

Since 1.23 `values-standalone.yaml` requires authentication (PCP-25915): it sets `AUTH_REQUIRED: "true"`,
`MCP_REQUIRE_AUTH: "true"` and `ALLOW_UNAUTHENTICATED_ADMIN: "false"` in `lite.config`, where earlier releases set
`"false"`, `"false"` and `"true"`. A request without valid credentials is refused with 401 and is never given
administrator access. The only supported way to run without authentication is `--set lite.insecureLocalDev=true`,
for local development on a gateway nothing else can reach. While the sidecar fronts the pod (this profile) the
gateway ignores `ALLOW_UNAUTHENTICATED_ADMIN` even then (with the gateway image this chart pins, 1.23 or later; an
older image overridden through `lite.image` or replayed by `--reuse-values` does not), so a request without
credentials is not given administrator access; only a pod with neither the sidecar nor discovery gives anonymous administrator access. Keep `lite.secret.PLATFORM_ADMIN_EMAIL` equal to
`tibcoProxy.platformAdminEmail`: that is the identity the sidecar passes, and with authentication required the
gateway refuses an identity it has not bootstrapped with 401 "User not found".

The profile has no private Control Plane route (`haproxy.enabled=false`), so the chart publishes no Control Plane
port and sets `TIBCO_PROXY_CP_INTERNAL_ENABLED=false` on the sidecar. A sidecar image that does not include
tp-mcp-gateway#470 ignores that variable and still listens on the Control Plane port at the pod IP. This chart no
longer sets trust mode, so that listener verifies tokens; such an image cannot build its token validator without a
usable `CP_DOMAIN` (this profile renders `cp-proxy..svc.cluster.local` while
`global.cp.resources.serviceaccount.namespace` is empty) and fails to start, closed (design PCP-26261 §4.6 skew
matrix). Either way no caller is trusted. Move the image forward (step 2 below).

An upgrade can carry BOTH old settings forward. `--reuse-values` keeps the old chart's defaults, including its
`tibcoProxy.image.tag` (a sidecar without tp-mcp-gateway#470) and the old open `lite.config` values.
`--reset-then-reuse-values` takes the new chart's defaults but still reapplies every value stored with the release,
so a proxy image or an auth key that was ever set explicitly (with `--set`, or in a `-f` file such as an older
`values-standalone.yaml`) survives it. Whatever flag you use, these steps are REQUIRED:

1. Inspect the release's computed values: `helm get values <release> -n <namespace> --all`. Without `--all` the
   output omits the old chart defaults that `--reuse-values` carries forward, including the default proxy image.
   Look for `tibcoProxy.image` and for `AUTH_REQUIRED`, `MCP_REQUIRE_AUTH` and `ALLOW_UNAUTHENTICATED_ADMIN` under
   `lite.config` and `global.tpMcpGateway.config`.
2. Set `tibcoProxy.image.tag` and `tibcoProxy.image.digest` to an image that includes tp-mcp-gateway#470 (the new
   chart's own default does), or upgrade without `--reuse-values` so that default applies.
3. Close authentication in BOTH layers. Pass `-f values-standalone.yaml` again, or set the three `lite.config` keys
   explicitly to `"true"` / `"true"` / `"false"`, AND remove any of the three keys from `global.tpMcpGateway.config`
   (or set them to the same values): the chart merges that shared map over `lite.config`, so an open value there
   re-opens authentication whatever the profile says.

Then read the running values in the pod:
`kubectl exec <pod> -c mcpgateway -n <namespace> -- printenv AUTH_REQUIRED ALLOW_UNAUTHENTICATED_ADMIN` and
`kubectl exec <pod> -c tp-mcp-gateway-proxy -n <namespace> -- printenv TIBCO_PROXY_CP_INTERNAL_ENABLED`.

## Rendering without access to the cluster

The gateway's secrets (and, in Full mode, the bundled Redis password, the bundled Redis server
certificate and the nginx certificate) are generated on the first install and reused on every
upgrade, which needs a render that can see the cluster: `helm install`, `helm upgrade`,
`--dry-run=server`. A render that cannot (`helm template`, a client-side `--dry-run`, a GitOps tool
that renders with `helm template`) fails rather than generate new values that would replace the
installed ones when its output is applied (PCP-27135): `AUTH_ENCRYPTION_SECRET` protects what the
gateway stores in its database. The error names every option still to set, each a Secret you create
and keep (for an installed release, copy the current values into it first):

- Lite: `lite.existingSecret`, holding `JWT_SECRET_KEY`, `AUTH_ENCRYPTION_SECRET`,
  `PLATFORM_ADMIN_PASSWORD`, `BASIC_AUTH_PASSWORD` and `DEFAULT_USER_PASSWORD`.
- Full: `mcp-stack.mcpContextForge.existingSecret` (the same five keys), and as the bundled services
  need them `mcp-stack.redis.auth.existingSecret`, `mcp-stack.redis.serverTls.existingSecret` and
  `mcp-stack.tls.certificate.existingSecret` (see `charts/mcp-stack/README.md`).

Never name the Secret the chart generates for a site while that site is on: the render refuses it. The
gateway's keys are always on; the Redis password, the Redis server certificate and the nginx certificate
only while the chart generates them (with `selfSigned.enabled: false`, for example, a cert-manager
Certificate may use the default name).

Diff steps that render without the cluster (the helm-diff plugin, `helmfile diff`/`apply`) stop on the
same refusal. A tool that runs Helm install and upgrade against the cluster (Flux's helm-controller, the
Control Plane's recipe) is not refused. A first install reads the release namespace's `kube-root-ca.crt`
ConfigMap (failing that, its `default` ServiceAccount, the release Namespace or the `default` Namespace)
to tell a live cluster from a blind render. Helm's `lookup` reads only NotFound as empty, so an installer
that may not read it stops on Helm's Forbidden error; naming the Secrets avoids the read, because nothing
is then generated. An upgrade whose generated Secrets exist makes no such read either (the same probe and
Forbidden rule as the MCP Hub chart, PCP-27132).

### Where the gateway's keys come from, and how an upgrade keeps them

The gateway's five generated keys (`JWT_SECRET_KEY`, `AUTH_ENCRYPTION_SECRET`, `PLATFORM_ADMIN_PASSWORD`,
`BASIC_AUTH_PASSWORD`, `DEFAULT_USER_PASSWORD`) reach the gateway from one source each, through one explicit
`env` entry: the chart's own Secret (`<release>-mcp-gateway-secret` in lite mode,
`<release>-mcp-stack-gateway-secret` in full mode) or the Secret named in `lite.existingSecret`
(`mcp-stack.mcpContextForge.existingSecret`), never both. So the render refuses:

- the option together with an inline value for any of the five (`lite.secret`,
  `mcp-stack.mcpContextForge.secret`): choose one;
- any of the five in `lite.config`, `global.tpMcpGateway.config` or `mcp-stack.mcpContextForge.config`, or
  in `mcp-stack.mcpContextForge.extraEnv`, even with a value equal to the chart's. The shared map overrides
  every other setting, but not these five. Remove the key from the map and set it under the mode's `secret`
  map, or put it in the option's Secret with the other four.

**The keys record is on by default** (PCP-27253; `global.tpMcpGateway.experimentalKeysRecord`, default `true`).
`false` turns it off: no render then reads or writes the record below, a record a render left with it on is
ignored, and every rule below that names the record does not apply. The name keeps "experimental" so a value set
while it was off still applies.

An upgrade keeps, per key, the values the gateway's pods read now. The render reads them from the live gateway
Deployment of either mode, the way kubelet resolves the pod's environment: the last `env` entry wins over every
`envFrom` source, and among `envFrom` sources the last one holding the key wins, its `prefix` applied. When no
gateway Deployment exists (a reinstall: MCP Hub's redeploy uninstalls first), it reads the chart's own Secret,
else the other mode's; with the record on, the Secret named in the release's keys record instead: ConfigMap
`<release>-mcp-gateway-secret-keys-record`, which every render then writes, which holds no data, and which
`helm uninstall` keeps (in lite mode with `lite.secretRetainOnUninstall: false`, the MCP Hub recipe's setting,
neither the lite Secret nor the record is kept). Its annotation `platform.tibco.com/keys-held-in` names the
Secret the gateway reads its keys from. Then:

- Between the chart's own Secrets (an upgrade, a lite/full switch, a reinstall), the chart writes those values
  into the Secret it uses, so a switch never brings back keys another mode's Secret kept from an earlier
  period. A key the pods read no value for, or one shorter than 32 characters, refuses rather than be
  generated or replaced: set it under the mode's `secret` map to its current value, and keep it set on later
  upgrades (`tp-mcp-gateway.lite.secret.<KEY>` under tibco-cp-mcp-hub).
- With a value the operator owns on either side (the option's Secret, a config map, an `extraEnvFrom` source,
  an `env` literal), the chart never copies it. The Secret this render uses must already hold the same five
  values, or the render refuses, naming each key and where the pods read it. Copy them into that Secret first
  (if it is not part of the release yet: upgrade once with the option naming a Secret that holds them, copy
  them, then unset the option), or name such a Secret in the option, or set the five inline. With no
  Deployment (the values come from the record's Secret) and the Secret this render uses present, that Secret
  can hold the newer values (a failed upgrade wrote it): then set the record's Secret to them instead. Naming
  an option whose Secret holds other values than the pods read refuses too: re-keying is a separate operation.
  With the record on, a reinstall that removes an existing-Secret option is checked too: the record names the
  option's Secret, and a chart Secret kept from before the option that holds other values refuses. With the
  record off these checks need a live gateway Deployment, so such a reinstall may reuse the Secret the chart
  kept from before (a known limit with the record off). To change the keys, use an upgrade, or delete that
  chart Secret first.
- When the live Deployment and the record disagree (after a `helm rollback` to a revision from before the
  record, a failed upgrade, a hand edit, or a lite/full switch whose render also changed a key inline), the
  render refuses, naming both. If the gateway's data uses the values the pods read now, delete the record
  ConfigMap and run it again; otherwise set each named source to the recorded values. A record naming a
  Secret that no longer exists, with no Deployment, refuses as well: re-create that Secret (a chart Secret
  also needs Helm's ownership label and annotations, which the message names), or delete the record if the
  chart's Secret holds the keys. When the missing Secret is the one the render uses (its creation failed),
  deleting the record makes the render read the other mode's Secret. With a Deployment, a record naming a
  Secret that no longer exists and is not one of the chart's two (an operator's Secret) refuses too, since
  it can come back with other content: re-create it with the values the gateway's data uses (the render then
  compares them with what the pods read), or delete the record if it is gone for good. A chart Secret that
  no longer exists counts as no record there, unless it is the one the render writes.
- With no Deployment, a record naming one of the chart's Secrets, and the Secret this render uses holding
  other values, the render refuses, naming both, and copies neither over the other: it cannot tell which
  values the data uses. Set the Secret that is not in use to the values the data uses, or delete it: with the
  Secret this render uses deleted, the next render writes the recorded values into a new one; the record's
  Secret is deleted together with the record ConfigMap, and the next render then reads its own Secret.
- With no record yet, pods that read the keys from both chart Secrets refuse: no one Secret holds the values
  they read. Copy those values into the Secret this render uses, or set the five inline.
- With neither a Deployment nor a record (with the record off, every release with no gateway Deployment; with it
  on, a release from before the record), the chart's own Secret is used,
  else the other mode's. Two that disagree refuse, and so does one without `AUTH_ENCRYPTION_SECRET`: if the
  release has no data stored under an earlier key (for example a reinstall after its volume was deleted),
  delete that Secret first. Only here is a stored value shorter than 32 characters still replaced (PCP-20165).
- With neither a Deployment nor a record and the option named (a reinstall, GitOps among them), each chart
  Secret kept from an earlier install counts as a whole: one holding none of the five keys (only non-key
  configuration, as the chart renders it while the option is named) is not compared, so the reinstall renders;
  one holding any of them carries all five, this mode's first. Two such Secrets must agree on every key (a key
  only one holds counts as a disagreement), the carrier must hold `AUTH_ENCRYPTION_SECRET`, and the option's
  Secret must exist and hold the carrier's values. Otherwise the render refuses (PCP-27253): set the option's
  Secret to the values the data uses, restore a missing key into the kept chart Secret, delete the kept chart
  Secret if no data uses it, or unset the option and set all five inline.
- A value the render cannot compute refuses: a literal containing `$(` (kubelet expands it), or a `valueFrom`
  other than `secretKeyRef` and `configMapKeyRef`. Set that key inline, or remove the entry from the live
  Deployment once its source holds the expanded value. Two gateway Deployments that disagree (an incomplete
  lite/full switch) refuse, naming both, and so does a Deployment that references a missing object without
  `optional`. Both live Deployments are checked for a value the render cannot compute before they are
  compared.

The record names a chart Secret only once a render has seen that Secret hold the values the pods read; until
then it names the Secret they come from. So a key does not change while the keys move: a render that moves
them to another Secret (a lite/full switch) refuses a key set inline to another value than the pods read,
or than the record's Secret holds, since a later render in that Secret's mode reads it: set that key in
that Secret to the value the gateway runs with. A render that cannot see the cluster reads no record and
compares nothing.
Switch first, then set the new value in a separate upgrade; that second render advances the record. With
`lite.secretRetainOnUninstall: false`, a switch to full mode removes the lite Secret while the record still
names it: run one more upgrade before an uninstall and reinstall, or delete the record ConfigMap first (a
reinstall in between refuses, naming that remedy). A failed
upgrade that switched the pods to a Secret whose write failed leaves the record naming the previous source,
and the next render refuses, naming both: with a Deployment because the pods read other values than the
record's Secret, without one (a reinstall) because the Secret the render uses holds other values than the
record's Secret. Recover by setting the Secret that is not in use to the values the data uses, or deleting
it (the record's Secret together with the record), or by `helm rollback`. The same refusal stops a reinstall into the other mode once the keys changed in
the record's mode, although the record's Secret holds the newer values there: delete the other mode's
Secret first.

With an option set, the operator owns that Secret's contents and its rotation: a change to it reaches the
gateway at the next pod start, with or without a chart action. The chart's guarantee is about sources
(pending owner acceptance): after a successful install or upgrade that could see the cluster, each of the five
keys the pods read equals what a restart under the previous release would have read, unless it was set
inline. A render that cannot see the cluster writes the record for the source its values name and compares
nothing, so there the move to an option holding other values is the operator's to check.

`helm rollback` re-applies a revision as it was rendered, its Secrets and record included, and the chart cannot
refuse it (it is not a render). After a lite/full switch, the other mode's chart Secret is kept, and may hold
newer keys than the revision brings back. Each chart Secret that holds the generated keys carries the annotation
`platform.tibco.com/keys-generation`, an integer the render that writes the Secret sets (unchanged when it writes
the same values and is already the newer of the two; else one above the greater of both; none when the Secret
holds none of the keys, or when the render cannot see the cluster). The next render after the rollback refuses
when the values the gateway uses now come from one chart Secret while the other one carries a greater number
and another value for a key (PCP-27253), naming both: if the data uses the newer values, set those keys in the
older Secret (or inline) to them; if it uses the values in use now, delete the newer Secret or set it to the
same values. A rollback within one mode restores that Secret's older content with no newer copy left to
compare with: a rollback across a rotation brings the older keys back (a known limit).
A pre-* `mcp-stack.migration.hookPhase` runs the migration Job before the main manifests, so the render refuses
unless the Secret the Job reads already holds, for each key, the value the gateway is given, unchanged from the
one it ran with (with the option named the Job reads the operator's Secret, which the operator creates first).

The record and these rules are the shape the MCP Hub chart (PCP-27154) and the AI gateway's apply key share
(P-KEYS-REC-1).

## Database and cache requirements

Which PostgreSQL and Redis versions the chart ships, built-in vs external, and the minimum
versions supported for an external database or Redis are stated in one place, kept in step with
this chart by CI:

**[MCP Hub — Environment requirements](https://github.com/tibco/tp-mcp-hub/blob/main/docs/guides/environment-requirements.md)**

Please link there rather than restating a version in this chart's files.

The bundled images are set in `charts/mcp-stack/values.yaml` (`postgres.image`, `redis.image`,
`minio.image`). For moving a bundled PostgreSQL to a new major version, see the
[PostgreSQL major-upgrade guide](https://github.com/tibco/tp-mcp-gateway/blob/main/docs/docs/manage/postgres-upgrade-process.md).
