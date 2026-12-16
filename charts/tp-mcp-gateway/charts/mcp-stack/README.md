# MCP Gateway — mcp-stack sub-chart (TIBCO Platform)

`mcp-stack` is the full-stack sub-chart bundled by the TIBCO Platform MCP Gateway
chart (`tp-mcp-gateway`). It deploys the MCP Gateway application (HTTP / WebSocket
server) together with its backing services: a PostgreSQL database (persistent
storage), a Redis cache (sessions & completions), and optional PgAdmin and
Redis-Commander web UIs.

This sub-chart is not deployed on its own. It is a dependency of the parent
`tp-mcp-gateway` chart, which selects Full mode (this stack) or Lite mode
(single-pod SQLite + in-memory cache). See the parent chart `tp-mcp-gateway` for
deploy modes, and this chart's `values.yaml` / `values.schema.json` for the full
list of configuration values.

> Provenance: `mcp-stack` is vendored from the upstream project
> `github.com/IBM/mcp-context-forge` (chart path `charts/mcp-stack`) and is kept
> in sync with it. TIBCO-local modifications carry in-file markers so upstream
> re-syncs can preserve them.

**GitOps / client-side rendering (ArgoCD, a bare `helm template`, a client-side
`--dry-run`, a diff step such as the helm-diff plugin or `helmfile diff`/`apply` when they
render without the cluster):** the values this chart generates (the gateway's five empty
`mcpContextForge.secret` keys, the bundled Redis password, the bundled Redis server
certificate and the nginx certificate) are generated on the first install and reused via a
live-cluster `lookup` on every `helm upgrade`. A client-side renderer has no cluster to
look up against, so such a render **fails** rather than generate new values that would
replace the installed ones when its output is applied (PCP-27135): `AUTH_ENCRYPTION_SECRET`
protects what the gateway stores in its database. The error names every option still to
set, each a Secret you create and keep (for an installed release, copy the current values
into it first): `mcpContextForge.existingSecret`, `redis.auth.existingSecret` (or
`redis.auth.password`), `redis.serverTls.existingSecret` and
`tls.certificate.existingSecret`. As values of the parent `tp-mcp-gateway` chart, prefix
each with `mcp-stack.`. A render that can see the cluster (`helm install`,
`helm upgrade`, `--dry-run=server`, or a tool that runs Helm install and upgrade against
the cluster, such as Flux's helm-controller) is unchanged, with one new read: a first
install reads the release namespace's `kube-root-ca.crt` ConfigMap (else its `default`
ServiceAccount, the release Namespace, the `default` Namespace) to tell a live cluster from
a render that cannot see one. `lookup` reads only NotFound as empty, so an installer that
may not read it stops on Helm's Forbidden error; naming the Secrets avoids the read,
because nothing is then generated. An upgrade whose generated Secrets exist makes no such
read. (The same probe and Forbidden rule as the MCP Hub chart, PCP-27132.)

**Where the gateway's keys come from (the keys record):** the gateway and its migration Job read
each of the five generated keys through one explicit `env` entry, from `<fullname>-gateway-secret`
or from the Secret named in `mcpContextForge.existingSecret`, never both. So the option together
with an inline value under `mcpContextForge.secret` refuses, and so does any of the five in
`mcpContextForge.config`, the parent's shared `global.tpMcpGateway.config` or
`mcpContextForge.extraEnv`, even with a value equal to the chart's: remove it from there and set it
under `mcpContextForge.secret`, or in the option's Secret. An upgrade keeps the values the gateway's
pods read now, read per key from the live gateway Deployment of either mode (kubelet's precedence:
`env` over `envFrom`, the last `envFrom` source with its `prefix`), or, with no Deployment, from the
chart's own Secret, else the other mode's. The keys record is on by default since
PCP-27253 (`global.tpMcpGateway.experimentalKeysRecord`, default `true`; `false` turns it off, and a record a
render left with it on is then ignored). On, a release with no Deployment reads the Secret named in ConfigMap
`<release>-mcp-gateway-secret-keys-record` instead: every render then writes that record (no data; kept
on `helm uninstall`; annotation `platform.tibco.com/keys-held-in`), and it names a chart Secret only
once a render has seen that Secret hold those values. Between the chart's
own Secrets (an upgrade, a lite/full switch, a reinstall) the chart writes the values into the one it
uses; a key the pods read no value for, or one shorter than 32 characters, refuses (set it under
`mcpContextForge.secret` to its current value and keep it set). With a value the operator owns on
either side (the option's Secret, a config map, an `extraEnvFrom` source, an `env` literal), the
chart never copies it: the Secret the render uses must already hold the same five values, and naming
an option whose Secret holds other values refuses (re-keying is a separate operation). With the record
on, a reinstall that removes the option is checked against the record, which names the option's Secret;
with it off these checks need a live gateway Deployment, and such a reinstall may reuse the Secret the
chart kept from before (a known limit with it off). With the option named and neither a Deployment nor a
record, a kept chart Secret holding any of the five keys carries all five and the option's Secret must
hold its values; one holding none of them is not compared (PCP-27253). A live
Deployment that disagrees with the record (a rollback past the record, a failed upgrade, a hand edit),
a record naming a Secret that is gone with no Deployment (with one, a gone Secret that is not one of
the chart's two), two chart Secrets that disagree with
neither, a value kubelet would compute (`$(` in a literal, a `valueFrom` other than `secretKeyRef` and
`configMapKeyRef`), a `pre-*` `migration.hookPhase` on a render that changes the source, or whose Job would read a
Secret that does not already hold the values the gateway is given, and, after a `helm rollback`, a chart
Secret in use while the other mode's carries a greater `platform.tibco.com/keys-generation` and another
value (PCP-27253) all refuse, each naming a remedy. With neither a Deployment nor a record, a chart Secret without
`AUTH_ENCRYPTION_SECRET` refuses (if the release has no data stored under an earlier key, delete it
first), and only there is a stored value shorter than 32 characters still replaced (PCP-20165). With
the option set, the operator owns that Secret's contents and rotation; the chart's guarantee is about
sources (pending owner acceptance). The parent chart's README has the full rules and the failed-upgrade
recovery.

**The nginx certificate** (`tls.certificate.selfSigned`) is reused while more than half its
lifetime is left and its settings are unchanged; otherwise a render that can see the cluster
generates a new one, and the nginx Deployment's `checksum/nginx-tls-cert` annotation changes
with it, so nginx restarts on the new certificate.

Both `deployment-redis.yaml` and
`deployment-mcpgateway.yaml` carry a `checksum/redis-secret` annotation computed from
the Redis password, so Redis and the gateway always roll together when it changes —
they never end up on two different passwords.
