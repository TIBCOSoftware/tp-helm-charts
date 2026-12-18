{{/*
Copyright © 2026. Cloud Software Group, Inc.
This file is subject to the license terms contained
in the license file that is distributed with this file.
*/}}

{{/* A fixed short name for the application. Can be different than the chart name */}}
{{- define "mcp-hub-webserver.consts.appName" }}tp-cp-mcp-hub-webserver{{ end -}}

{{- define "tp-control-plane-dnsdomain-configmap" }}tp-cp-core-dnsdomains{{ end -}}
{{- define "mcp-hub-webserver.cp-env-configmap" }}cp-env{{ end -}}


{{/* Create chart name and version as used by the chart label. */}}
{{- define "mcp-hub-webserver.shared.labels.chartLabelValue" -}}
{{- printf "%s-%s" .Chart.Name .Chart.Version | replace "+" "_" | trunc 63 | trimSuffix "-" -}}
{{- end -}}

{{/*
Selector labels used by the resources in this chart.
The owner value is quoted, so an empty id renders an empty string and not a null (PCP-27131): the selector of an
installed Deployment then does not change on upgrade.
*/}}
{{- define "mcp-hub-webserver.shared.labels.selector" -}}
app.kubernetes.io/name: {{ include "mcp-hub-webserver.consts.appName" . }}
app.kubernetes.io/managed-by: {{ .Release.Service }}
app.kubernetes.io/instance: {{ .Release.Name }}
app.cloud.tibco.com/owner: {{ include "mcp-hub-webserver.cp-instance-id" . | quote }}
{{- end -}}

{{/*
Standard labels added to all resources created by this chart.
Includes labels used as selectors (i.e. template "labels.selector")
*/}}
{{- define "mcp-hub-webserver.shared.labels.standard" -}}
{{ include  "mcp-hub-webserver.shared.labels.selector" . }}
helm.sh/chart: {{ include "mcp-hub-webserver.shared.labels.chartLabelValue" . }}
app.kubernetes.io/version: {{ .Chart.AppVersion }}
{{- end -}}


{{- define "mcp-hub-webserver.image.registry" }}
{{- default "" .Values.global.tibco.containerRegistry.url }}
{{- end }}


{{/* set repository based on the registry url. We will have different repo for each one. */}}
{{- define "mcp-hub-webserver.image.repository" -}}
{{- default "" .Values.global.tibco.containerRegistry.repository }}
{{- end -}}

{{/*
mcp-hub-webserver.image   (PCP-23089)
The full webserver image reference: <registry>/<repository>/tp-mcp-hub, then

  tag + digest  ->  ...:1.20.0@sha256:091e...   the shipped shape
  tag only      ->  ...:1.20.0                  today's shape, and what a chart
                                                whose digest is still unset renders
  digest only   ->  ...@sha256:091e...
  neither       ->  render-time failure

The digest is what selects the content; the tag rides along so the version stays
readable. A runtime given both resolves by the digest and ignores the tag.

MCP_HUB_WEBSERVER_IMAGE_TAG is deliberately NOT reused for the digest: it is also
written to the `platform.tibco.com/app-version` LABEL (deployment.yaml) and to an
env var, and a Kubernetes label value admits only alphanumerics, '-', '_' and '.'
— a `@sha256:` suffix would make the Deployment invalid. Hence a second key,
consumed here only.

Mirrors "tp-mcp-gateway.image" / "mcp-stack.image" in the gateway chart.
*/}}
{{- define "mcp-hub-webserver.image" -}}
{{- $repo := printf "%s/%s/tp-mcp-hub" (include "mcp-hub-webserver.image.registry" .) (include "mcp-hub-webserver.image.repository" .) -}}
{{- /* NEITHER `default` nor `toString` alone is render-neutral, and the order matters:
       `.tag | default "" | toString` turns a legitimate `tag: 0` or `tag: false` into ""
       (Go treats both as empty), while `toString` first turns an ABSENT key into the
       string "<nil>". Guard the nil case explicitly, then stringify — verified to match
       the pre-helper `{{ .tag }}` output for 0, false, 1.20, "", absent and a plain
       string. An unquoted YAML `tag: 1.20` is a float64, and printf "%s" on one emits
       the Go error verb `%!s(float64=1.2)`, which is why the stringify is needed at all. */ -}}
{{- $tag := "" -}}{{- if not (kindIs "invalid" .Values.config.MCP_HUB_WEBSERVER_IMAGE_TAG) -}}{{- $tag = toString .Values.config.MCP_HUB_WEBSERVER_IMAGE_TAG -}}{{- end -}}
{{- $digest := "" -}}{{- if not (kindIs "invalid" .Values.config.MCP_HUB_WEBSERVER_IMAGE_DIGEST) -}}{{- $digest = toString .Values.config.MCP_HUB_WEBSERVER_IMAGE_DIGEST -}}{{- end -}}
{{- if and $digest (not (regexMatch "^sha256:[0-9a-f]{64}$" $digest)) -}}
{{- fail (printf "mcp-hub-webserver.image: MCP_HUB_WEBSERVER_IMAGE_DIGEST is malformed (%q) — expected sha256: followed by 64 lowercase hex characters" $digest) -}}
{{- end -}}
{{- if and $tag $digest -}}{{- printf "%s:%s@%s" $repo $tag $digest -}}
{{- else if $tag -}}{{- printf "%s:%s" $repo $tag -}}
{{- else if $digest -}}{{- printf "%s@%s" $repo $digest -}}
{{- else -}}
{{- fail "mcp-hub-webserver.image: neither MCP_HUB_WEBSERVER_IMAGE_TAG nor MCP_HUB_WEBSERVER_IMAGE_DIGEST is set — refusing to render a bare repository, which the runtime resolves as :latest" -}}
{{- end -}}
{{- end -}}

{{/*
mcp-hub-webserver.cpScriptsImage   (PCP-26721)
The core-cp-scripts image reference used by the db-setup Job and the schema-check
initContainer: <registry>/<repository>/<cpScripts.name>, then the same four shapes as
"mcp-hub-webserver.image" above, from global.tibco.commonImages.cpScripts.tag/.digest.

tp-mcp-hub release-alpha's schema gate opens this image BY DIGEST and writes that digest
here beside the tag, so the chart ships the bytes the gate checked: a tag re-pointed
after the gate no longer changes which schema/SQL runs. An empty digest renders the
tag-only shape this chart had before the key existed.
*/}}
{{- define "mcp-hub-webserver.cpScriptsImage" -}}
{{- $cps := .Values.global.tibco.commonImages.cpScripts -}}
{{- $repo := printf "%s/%s/%s" (include "mcp-hub-webserver.image.registry" .) (include "mcp-hub-webserver.image.repository" .) $cps.name -}}
{{- /* Same nil-then-stringify guard as "mcp-hub-webserver.image": an unquoted numeric tag
       (tag: 9904) is a float64 that printf "%s" would mangle. */ -}}
{{- $tag := "" -}}{{- if not (kindIs "invalid" $cps.tag) -}}{{- $tag = toString $cps.tag -}}{{- end -}}
{{- $digest := "" -}}{{- if not (kindIs "invalid" $cps.digest) -}}{{- $digest = toString $cps.digest -}}{{- end -}}
{{- if and $digest (not (regexMatch "^sha256:[0-9a-f]{64}$" $digest)) -}}
{{- fail (printf "mcp-hub-webserver.cpScriptsImage: global.tibco.commonImages.cpScripts.digest is malformed (%q) — expected sha256: followed by 64 lowercase hex characters" $digest) -}}
{{- end -}}
{{- if and $tag $digest -}}{{- printf "%s:%s@%s" $repo $tag $digest -}}
{{- else if $tag -}}{{- printf "%s:%s" $repo $tag -}}
{{- else if $digest -}}{{- printf "%s@%s" $repo $digest -}}
{{- else -}}
{{- fail "mcp-hub-webserver.cpScriptsImage: neither global.tibco.commonImages.cpScripts.tag nor .digest is set — refusing to render a bare repository, which the runtime resolves as :latest" -}}
{{- end -}}
{{- end -}}

{{/* PVC configured for control plane. Fail if the pvc not exist */}}
{{- define "mcp-hub-webserver.pvc-name" }}
{{- if empty .Values.global.external.storage.pvcName -}}
{{- "control-plane-pvc" }}
{{- else -}}
{{- .Values.global.external.storage.pvcName }}
{{- end }}
{{- end }}

{{/* Image pull secret configured for control plane. default value empty.

     PCP-21919 / PCP-9150 -- a customer on a custom container registry hands the Control Plane
     a PRE-EXISTING pull Secret instead of raw credentials, so resolve in this order:
       1. .Values.imagePullSecret                    explicit per-release override (pre-existing
                                                     behaviour; must keep winning)
       2. global.cp.containerRegistry.secret         DATA-PLANE wiring. First because if the CP
                                                     ever injects it too it carries the CUSTOMER's
                                                     Secret while (3) carries the CP-minted one.
       3. global.tibco.containerRegistry.secret      CONTROL-PLANE wiring -- the arm that actually
                                                     fires for this chart today. DO NOT REMOVE.
       4. username + password                        legacy: the Secret the CP mints. UNCHANGED.
       5. none of the above                          empty -> every caller omits the
                                                     imagePullSecrets key entirely.

     Both (2) and (3) are honoured because the two planes are wired differently; measured on a
     live instance, with the per-release evidence, in the PCP-21919 commit body and PR #10098.

     The parenthesised traversal is deliberate, not style: `global.cp` is absent unless the CP
     injects it, and a bare .Values.global.cp.containerRegistry.secret aborts the render with
     "nil pointer evaluating interface {}.containerRegistry" in that case. */}}
{{- define "mcp-hub-webserver.container-registry.secret" }}
{{- if .Values.imagePullSecret }}
  {{- .Values.imagePullSecret }}
{{- else if (((.Values.global).cp).containerRegistry).secret }}
  {{- (((.Values.global).cp).containerRegistry).secret }}
{{- else if (((.Values.global).tibco).containerRegistry).secret }}
  {{- (((.Values.global).tibco).containerRegistry).secret }}
{{- else }}
  {{- if and .Values.global.tibco.containerRegistry.username .Values.global.tibco.containerRegistry.password }}
     {{- "tibco-container-registry-credentials" }}
  {{- end }}
{{- end }}
{{- end }}

{{/* Control plane instance Id, rendered into the selector label app.cloud.tibco.com/owner. It must not be empty
     outside standalone mode (PCP-27131). */}}
{{- define "mcp-hub-webserver.cp-instance-id" }}
{{- default "" .Values.global.tibco.controlPlaneInstanceId }}
{{- end }}

{{/* Service account configured for control plane. fail if service account not exist */}}
{{- define "mcp-hub-webserver.service-account-name" }}
{{- if .Values.serviceAccount }}
  {{- .Values.serviceAccount }}
{{- else if eq .Values.global.tibco.mcpHub.mode "standalone" }}
  {{- /* PCP-20304: standalone has no CP-provisioned `cp1-sa`, so use the namespace
         `default` SA. Referencing a non-existent SA blocks pod creation (PVC then hangs
         Pending). The standalone hub makes no k8s API calls → the default SA suffices.
         CP mode (mode=cp) is unchanged → keeps global.tibco.serviceAccount (cp1-sa). */}}
  {{- "default" }}
{{- else }}
  {{- default "" .Values.global.tibco.serviceAccount }}
{{- end }}
{{- end }}

{{/*
CP OTel collector host — the OTLP log INGRESS the FluentBit sidecar forwards to.
This MUST be the `otel-services` collector (it owns the CP logs pipeline →
Elasticsearch `tibco-cp-logs`), NOT `o11y-service` (the o11y query backend, which
listens on 7820 and has no 4318/OTLP listener). PCP-19635: the prior body
returned `o11y-service.<ns>` while the comment said otel-services, so Hub logs
were POSTed to a port nothing listens on and never reached ES. Verified on a live
CP that otel-services.<ns>.svc.cluster.local:4318 /v1/logs lands docs in
tibco-cp-logs. (Renamed from the misleading `o11y-service-host`.)
*/}}
{{- define "mcp-hub-webserver.otel-collector-host" }}
{{- "otel-services."}}{{ .Release.Namespace }}{{".svc.cluster.local" }}
{{- end }}

{{/* Control plane database configuration configmap name (read by the postgres pre-install Job and PG env vars) */}}
{{- define "mcp-hub-webserver.consts.db.configuration" }}provider-cp-database-config{{ end -}}

{{/* Control plane database master credentials Secret (read by the postgres pre-install Job to create per-app user/db).

     PCP-25576 — the NAME is the operator's, not ours. tibco-cp-base creates this Secret under
     `global.external.db_secret_name` (charts/tibco-cp-base/values.yaml), and a self-setup CP may
     set that to something else. Hardcoding the default meant the pre-install Job below mounted a
     Secret that does not exist on such a CP: the Job's pod never starts — its container sits in
     CreateContainerConfigError on the missing secretKeyRef — and because that Job is a
     `helm.sh/hook: pre-install,pre-upgrade`, helm blocks on it to `--timeout` and the release
     fails to pending-install, with nothing naming the real cause. Same `knob | default` shape as
     tibco-cp-ai-agent's `tibco-cp-ai-agent.consts.db.credentials` (that chart's _helpers.tpl);
     note it defaults to its OWN Secret, `provider-cp-ai-agent-database-credential`, so the two
     charts share the mechanism, not the name. The `default` keeps the render semantically
     unchanged on every CP that leaves the knob unset — this is not a behaviour change there.

     `| quote` is deliberate: this value is operator-supplied, and unquoted it is coerced by YAML
     1.1. A Secret legitimately named `on`, `no` or `12345` is a valid DNS-1123 name but renders
     as a bare boolean/integer, which the API server then refuses ("cannot unmarshal bool into
     Go struct field ... of type string"). Quoting also matches this chart's own idiom — the
     three other value-derived secretKeyRef names in deployment.yaml are all quoted.

     Note the CONFIGMAP above is deliberately NOT given the same treatment: tibco-cp-base exposes
     no `db_config_name`, so `provider-cp-database-config` is a fixed platform name and making it
     configurable here would invent a knob nothing honours. */}}
{{- define "mcp-hub-webserver.consts.db.credentials" -}}
{{- .Values.global.external.db_secret_name | default "provider-cp-database-credentials" | quote -}}
{{- end -}}

{{/* Control plane core env ConfigMap. Holds optional per-app tunables such as
     `<chart>.psqlMaxOpenConnections` etc., referenced via configMapKeyRef +
     optional: true so absent keys leave the env unset (backend then uses its
     hardcoded defaults). Centralized so all CP charts reference the same name. */}}
{{- define "tp-control-plane-env-configmap" }}tp-cp-core-env{{ end -}}

{{/* Control plane base env ConfigMap (created by the tibco-cp-base release).
     Holds platform-wide values such as CP_DNS_DOMAIN (= global.external.dnsDomain,
     wildcard-free). Referenced by configMapKeyRef so the value tracks the rest of
     the control plane. */}}
{{- define "tp-control-plane-base-env-configmap" }}cp-env{{ end -}}

{{/*
PCP-26131: the trusted-CA bundle, global.tibco.mcpHub.trustedCA.certificates, trimmed; empty when
unset. ONE value in the tibco-cp-mcp-hub umbrella feeds the Hub (NODE_EXTRA_CA_CERTS), the in-CP
platform gateway and, through the per-CP recipe, every Data-Plane gateway (TLS_EXTRA_CA_CERTS); each
side ADDS it to its default trust. Fails the render on a value with no PEM certificate (a wrong file)
or with a private key (which must never land in a ConfigMap). A BEGIN marker counts only as a line of its own, as
OpenSSL's PEM reader (Node's and Python's loaders) takes it: behind a comment or indentation it starts
no certificate. The same helper, under each chart's own
prefix, in mcp-hub-webserver, mcp-hub-recipes, tp-mcp-gateway and mcp-stack, because the gateway
chart is also installed on its own and a sub-chart cannot rely on a sibling's templates.
Nil-safe (dig): none of these charts declares global.tibco.mcpHub in its own values.
*/}}
{{- define "mcp-hub-webserver.trustedCaCertificates" -}}
{{- $pem := dig "tibco" "mcpHub" "trustedCA" "certificates" "" (.Values.global | default dict) | toString | trimPrefix "\ufeff" | trim -}}
{{- if $pem -}}
{{- if contains "PRIVATE KEY" $pem -}}
{{- fail "global.tibco.mcpHub.trustedCA.certificates holds a private key; it must hold CA certificates (PEM) only (PCP-26131)" -}}
{{- end -}}
{{- if not (regexMatch `(?m)^-----BEGIN (X509 )?CERTIFICATE-----[ \t\r]*$` $pem) -}}
{{- fail "global.tibco.mcpHub.trustedCA.certificates must hold PEM CA certificate(s) (-----BEGIN CERTIFICATE-----) (PCP-26131)" -}}
{{- end -}}
{{- $pem -}}
{{- end -}}
{{- end -}}

{{/*
PCP-26047: a read-bounds value (backend.readBounds.<key>) as the decimal integer text of its
environment variable, called only behind the key's own value gate. Only a whole number is an
operator's bound; anything else renders 0, which the Hub ignores in favour of its default, so a typo
cannot remove a bound or set a different one.
  * A STRING is read as a decimal number (`atoi`): Sprig's `int64` reads a string with base 0, where a
    leading zero means OCTAL, so "010" rendered 8 and "09" rendered 0. Text that is not a number is 0.
  * An integer (`--set key=5000`) and a whole float64 (a number from a values FILE: `quote` alone
    prints one of a million or more as `1e+06`) go through `int64`.
  * A float64 with a fractional part, a boolean, a list or a map are 0: `int64` would read `true` as 1
    and 1.5 as 1, a bound nobody wrote.
  * PCP-27191: a whole number above 9007199254740991 (2^53 - 1) FAILS the render, in every spelling.
    The Hub reads a bound only as a safe integer (read-bounds.ts `readBound`: Number.isSafeInteger),
    so it would ignore a larger value and keep its default: the operator's raise would do nothing.
    A values-file number past 2^53 is also already rounded by YAML before this helper sees it
    (9007199254740993 arrives as 9007199254740992), so the float64 test is `>= 2^53`.
The standalone chart (tp-mcp-hub charts/mcp-hub) has the same helper, `mcp-hub.readBound`; its
values.schema.json already rejects the kinds this one turns into 0.
*/}}
{{- define "mcp-hub-webserver.readBound" -}}
{{- $tooLarge := "backend.readBounds: %s is larger than 9007199254740991, the largest bound the Hub reads (it would ignore the value and keep its default); set a value of at most 9007199254740991" -}}
{{- if kindIs "string" . -}}
{{- /* `atoi` accepts one leading `+`, so the range check reads that spelling too (PCP-27191). */ -}}
{{- $digits := regexReplaceAll "^[+]?0*" . "" -}}
{{- if and (regexMatch "^[+]?[0-9]+$" .) (or (gt (len $digits) 16) (gt (atoi $digits) 9007199254740991)) -}}
{{- fail (printf $tooLarge .) -}}
{{- end -}}
{{- atoi . -}}
{{- else if or (kindIs "int" .) (kindIs "int64" .) -}}
{{- if gt (int64 .) 9007199254740991 -}}{{- fail (printf $tooLarge (toString .)) -}}{{- end -}}
{{- int64 . -}}
{{- else if kindIs "float64" . -}}
{{- if ge . 9007199254740992.0 -}}
{{- fail (printf $tooLarge (printf "%.0f (a values-file number this large is already rounded)" .)) -}}
{{- else if eq (floor .) . -}}{{- int64 . -}}{{- else -}}0{{- end -}}
{{- else -}}
0
{{- end -}}
{{- end -}}

{{/*
PCP-27132: can this render see the cluster? `lookup` answers only when Helm talks to the API server
(helm install, helm upgrade, --dry-run=server). Under `helm template`, a client-side --dry-run,
`helm lint` and a GitOps tool that renders with `helm template`, every lookup returns nothing, so an
empty Secret lookup cannot tell "no Secret yet" from "cannot see the cluster". This asks for objects
every live cluster keeps, as the AI gateway chart's G19 check does (tp-ai-gateway _validate.tpl,
PCP-24765): the namespace's kube-root-ca.crt ConfigMap, its `default` ServiceAccount, the release
Namespace, and the `default` Namespace (Helm renders before --create-namespace creates the release
namespace). Returns "true" or "".
`or` stops at the first object it finds, so in an existing namespace only the ConfigMap is read. The
order is the permission order: a lookup the installer may not make (403) aborts the install, so the
first object asked for is one a Hub installer can read (this chart renders ConfigMaps in its default
configuration and creates no ServiceAccount). The two Namespace reads need cluster-scope rights and
are reached only when the namespace holds neither object: a namespace that does not exist yet, or
one created a moment before Kubernetes added them, where a namespace-scoped installer stops on the
403 (a retry a moment later passes). An upgrade does not ask at all: refuseBlindMint's `seen`.
THE PROPERTY, AND WHY THE RELEASE NAMESPACE IS READ BEFORE THE `default` ONE (keep this order):
`lookup` reads only NotFound as empty; any other error, Forbidden included, fails the render. So a
"visible" verdict that rests on the `default` Namespace means the release Namespace read returned
NotFound: the render has proved both that it sees the cluster and that the release namespace does not
exist yet (`helm install --create-namespace`, where minting is right: a namespace that does not exist
holds no key). With the `default` Namespace read first, a "visible" verdict would prove nothing about
the release namespace. An installer that may not read what is asked for stops on that read, so "cannot
read" never passes for "absent". Pinned through real RBAC by apply-key-cluster-assert.sh (legs p1, p2,
p4; security-architect read, 2026-10-25).
*/}}
{{- define "mcp-hub-webserver.clusterVisible" -}}
{{- $ns := .Release.Namespace -}}
{{- if or (lookup "v1" "ConfigMap" $ns "kube-root-ca.crt") (lookup "v1" "ServiceAccount" $ns "default") (lookup "v1" "Namespace" "" $ns) (lookup "v1" "Namespace" "" "default") -}}
true
{{- end -}}
{{- end -}}

{{/*
PCP-27132: refuse to generate a value this render cannot reuse. Call it just before a template
would mint one, with (dict "ctx" $ "seen" <bool> "chart" <name> "what" <text> "options" <list>
"where" <text>): the root context; whether the caller's own lookup already FOUND one of the Secrets
it reuses (a found object proves the render can see the cluster, so an upgrade makes no probe read
at all; a cluster-blind lookup never finds anything); the chart named in the message; what an
installed release holds; the existingSecret value paths that name operator Secrets instead; and an
optional note on how to spell them. A caller whose remedy is not "name a Secret" passes "remedy"
(the whole sentence) instead of "options"/"where". A render that can see the cluster passes. A
cluster-blind render fails, naming every option it lists. Used by this chart's secret.yaml and
apply-key-secret.yaml (the apply signing key, whose remedy is the pm's release-note line), and by the
parent chart's platform-gateway-secret.yaml (only rendered alongside this chart). No value skips
the check: tests reach the cluster-blind branch with existingSecret, or with a lookup stub that
lives under dev/.
*/}}
{{- define "mcp-hub-webserver.refuseBlindMint" -}}
{{- if not (or .seen (include "mcp-hub-webserver.clusterVisible" .ctx)) -}}
{{- $remedy := .remedy -}}
{{- if not $remedy -}}
{{- $where := "" -}}
{{- if .where -}}{{- $where = printf " (%s)" .where -}}{{- end -}}
{{- $target := "a Secret" -}}
{{- if gt (len .options) 1 -}}{{- $target = "Secrets" -}}{{- end -}}
{{- $remedy = printf "Set %s%s to %s you create and keep (for an installed release, copy the current values into it first), or render with access to the cluster: helm install, helm upgrade, or --dry-run=server." (join " and " .options) $where $target -}}
{{- end -}}
{{- fail (printf "%s: this render cannot see the cluster (helm template, a client-side --dry-run, or a GitOps tool that renders with helm template), so it cannot reuse %s, and a value generated here would replace the installed one when the output is applied. %s" .chart .what $remedy) -}}
{{- end -}}
{{- end -}}

{{/*
PCP-24764: does this release render the HorizontalPodAutoscaler? The ONE reading of that condition: hpa.yaml renders
on it, and mcp-hub-webserver.maxReplicas counts the HPA's maximum on it, so the count the Hub is told cannot drift
from what the HPA may scale to. Returns "true" or "".

postgres only. sqlite is a single writer against a file on one pod's ReadWriteOnce PVC, so a second replica cannot
open the store at all. oracle is a shared store but runs ONE replica: the Hub's cross-replica gateway lock is
PostgreSQL-only, and on oracle the Hub refuses to start unless MCPHUB_MAX_REPLICAS is exactly 1 (deployment.yaml
pins the Deployment to one replica and renders that env). An allow-list rather than `ne ... "sqlite"` so an
unrecognised engine scales nothing (db-engine-validate.yaml refuses one outright).
*/}}
{{- define "mcp-hub-webserver.hpaRenders" -}}
{{- if and .Values.hpa.enabled (eq .Values.global.tibco.mcpHub.db.type "postgres") }}true{{ end -}}
{{- end -}}

{{/*
Does this release run the Hub as a hard single replica because of its engine? oracle only: the Hub's cross-replica
gateway lock is PostgreSQL-only, so on oracle it refuses to start unless MCPHUB_MAX_REPLICAS is exactly 1.
deployment.yaml reads this ONE condition for all three of its effects -- replicas: 1, the Recreate strategy (so a
rollout never runs an old and a new pod together) and MCPHUB_MAX_REPLICAS="1" -- and mcp-hub-webserver.maxReplicas
returns 1 on it, so the three cannot drift apart. hpaRenders already excludes oracle. Returns "true" or "".
*/}}
{{- define "mcp-hub-webserver.oracleSingleReplica" -}}
{{- if eq .Values.global.tibco.mcpHub.db.type "oracle" }}true{{ end -}}
{{- end -}}

{{/*
PCP-24764: can the Hub's tp-ai-gateway driver run? Only with both flags on: the dispatch flag picks the engine-driver
seat, and the high-performance flag makes an mcp/B gateway available. The same case-insensitive "true" rule as their
env emits in deployment.yaml (the Hub reads each as trimmed, lower-cased "true"). Returns "true" or "".
*/}}
{{- define "mcp-hub-webserver.aiGatewayDriverOn" -}}
{{- if and (eq (lower (toString .Values.backend.enableMcpHighPerformance)) "true") (eq (lower (toString .Values.backend.enableEngineDriverDispatch)) "true") }}true{{ end -}}
{{- end -}}

{{/*
PCP-24764: the most Hub replicas this release can run: max(replicaCount, hpa.maxReplicas) when the HPA renders, else
replicaCount. Rendered as MCPHUB_MAX_REPLICAS with the driver on; the driver runs only when it is exactly 1, until
HC-SYNC PR2b's per-gateway verdict compare-and-set (tibco/tp-mcp-hub#1707, engine_replica_count_unsafe otherwise).
*/}}
{{- define "mcp-hub-webserver.maxReplicas" -}}
{{- if include "mcp-hub-webserver.oracleSingleReplica" . }}1{{ else if include "mcp-hub-webserver.hpaRenders" . }}{{ max (int .Values.replicaCount) (int .Values.hpa.maxReplicas) }}{{ else }}{{ int .Values.replicaCount }}{{ end -}}
{{- end -}}

{{/*
The port is checked as a string: a values-file number arrives as a float64, and YAML can read a leading zero as octal.
*/}}
{{- define "mcp-hub-webserver.dialhomeForwardPort" -}}
{{- $fwd := .Values.dialhomeForward | default dict -}}
{{- if and (eq .Values.global.tibco.mcpHub.db.type "postgres") (eq (lower (toString $fwd.enabled)) "true") -}}
{{- $p := toString $fwd.port -}}
{{- if or (not (regexMatch "^[1-9][0-9]{0,4}$" $p)) (gt (atoi $p) 65535) (eq (atoi $p) (int .Values.backend.port)) -}}
{{- fail (printf "mcp-hub-webserver: dialhomeForward.port %q must be a port number 1-65535 other than backend.port (%v), or set dialhomeForward.enabled=false." $p .Values.backend.port) -}}
{{- end -}}
{{- if .Values.global.tibco.logging.fluentbit.enabled -}}
{{- $fbPort := regexFind "[0-9]+$" (regexFind "HTTP_Port[ \t]+[0-9]+" (include (print $.Template.BasePath "/fluentbit-configmap.yaml") .)) -}}
{{- if eq $p $fbPort -}}
{{- fail (printf "mcp-hub-webserver: dialhomeForward.port %q is the Fluent Bit sidecar's HTTP port in the same pod; choose another port, or set dialhomeForward.enabled=false." $p) -}}
{{- end -}}
{{- end -}}
{{- $p -}}
{{- end -}}
{{- end -}}

{{/*
PCP-24765 (P3): backend.aiGateway.chartVersion, the tp-ai-gateway chart version the Hub's AI gateway (mcp/B) deploys
install (MCPHUB_AI_GATEWAY_CHART_VERSION). Prints the version, or nothing while it is empty or unset: the default
`chartVersion: ""` (also what a release cut leaves while no tp-ai-gateway chart is published), or a null (of the key
or the block), whether or not this Helm drops it. Empty renders nothing, as the standalone Hub chart's `with` does
(tp-mcp-hub charts/mcp-hub); the Hub then refuses AI gateway deploys (ai_gateway_chart_not_configured). A value that
is not empty must be a chart version the Hub accepts, or the render fails, so a malformed value never renders an env
the Hub would refuse. The grammar is the Hub's isChartVersion (tp-mcp-hub backend/src/lib/ai-gateway-chart.ts
@2ac8e82dbb, :182-204): SemVer 2.0.0 without build metadata; three numeric identifiers without leading zeros; then,
optionally, "-" and '.'-separated identifiers of ASCII letters and digits, an all-digit one without a leading zero.
The Hub trims its env first; this chart refuses surrounding whitespace instead (narrower, never wider).
dev/mcp-hub-render-tests/ai-gateway-chart-version-assert.sh holds the chart to an independent port of that function.
*/}}
{{- define "mcp-hub-webserver.aiGatewayChartVersion" -}}
{{- $aigw := (.Values.backend).aiGateway | default dict -}}
{{- if and (hasKey $aigw "chartVersion") (not (kindIs "invalid" $aigw.chartVersion)) -}}
{{- $v := toString $aigw.chartVersion -}}
{{- if ne $v "" -}}
{{- if not (regexMatch "^(0|[1-9][0-9]*)\\.(0|[1-9][0-9]*)\\.(0|[1-9][0-9]*)(-(0|[1-9][0-9]*|[0-9]*[A-Za-z][0-9A-Za-z]*)(\\.(0|[1-9][0-9]*|[0-9]*[A-Za-z][0-9A-Za-z]*))*)?$" $v) -}}
{{- fail (printf "mcp-hub-webserver: backend.aiGateway.chartVersion %q is not a chart version the Hub accepts: SemVer without build metadata (three numeric parts without leading zeros, then optionally - and '.'-separated identifiers of letters and digits), e.g. 1.23.0-alpha.4 (tp-mcp-hub isChartVersion). Pass it as a string (--set-string), or leave it empty." $v) -}}
{{- end -}}
{{- $v -}}
{{- end -}}
{{- end -}}
{{- end -}}

{{/*
global.tibco.is_replica_region, normalised to the string "true" or "false".

USE THIS INSTEAD OF COMPARING THE RAW VALUE. `eq .Values.global.tibco.is_replica_region false`
does not merely mis-evaluate when the orchestrator supplies the value as a STRING -- which a
quoted values entry, a templated recipe value and --set-string all produce -- it ABORTS the whole
render:

  error calling eq: incompatible types for comparison: string and bool

So a single quoted "false" takes out every template in the chart, not just the gate that reads it.
Normalising first makes the comparison total: a bool, a string, or an absent key all answer.

This is the same idiom the webserver Deployment's env block mandates chart-wide for booleans,
and the same one the database gates use for manageDbSchema and the Hub's own db flags -- the
engine knobs were normalised first and this one was left behind, which is precisely how the
inconsistency was spotted.

Usage:  {{- if eq (include "mcp-hub-webserver.is-replica-region" .) "true" }}
*/}}
{{- define "mcp-hub-webserver.is-replica-region" -}}
{{- if eq (lower (toString (dig "tibco" "is_replica_region" "false" (.Values.global | default dict)))) "true" -}}true{{- else -}}false{{- end -}}
{{- end }}

{{/*
  ENGINE RESOLUTION, as a define so that db-engine-validate.yaml, jobs-cleanup.yaml and the
  oracleTls helpers below cannot drift. It lives in this partial rather than in
  db-engine-validate.yaml so that every template that reaches it -- deployment.yaml through the
  oracleTls helpers, jobs.yaml, jobs-cleanup.yaml -- can render on its own, including in a
  helm-unittest suite that lists only that template.

  ⛔ ORDER IS LOAD-BEARING. Do NOT rewrite this as `... | toString | default "postgres"`.
  `toString` on an ABSENT key yields the literal string "<nil>", which is NON-EMPTY, so
  `default` never fires -- and the allow-list in db-engine-validate.yaml would then reject "<nil>" and break
  `helm upgrade` of an already-working postgres Control Plane that simply never set the key.
  Guard the nil case explicitly, THEN stringify.

  This chart already documents this exact trap, for the same reason, in the
  "mcp-hub-webserver.image" helper above: there `.tag | default "" | toString`
  turns a legitimate `tag: 0` into "" while `toString` first turns an absent key into
  "<nil>", so that helper also guards with kindIs "invalid" and stringifies afterwards. Same
  two failure modes, same shape of fix. The stringify itself is not optional either: an
  unquoted YAML value arrives as a bool or a float64 and `eq` against a string would then be
  false for a value the operator plainly wrote.

  `dig` keeps the lookup total: a standalone render, or any caller that trims the global
  tree, must resolve to the shipped default rather than nil-pointer the render.

  The define is prefixed "mcp-hub-webserver." because the define namespace is FLAT across the
  umbrella and every subchart -- an unprefixed name from a leaf chart silently wins inside the
  parent's own templates.
*/}}
{{- define "mcp-hub-webserver.db.engine" -}}
{{- $engine := "postgres" -}}
{{- if not (kindIs "invalid" (dig "tibco" "mcpHub" "db" "type" nil (.Values.global | default dict))) -}}
{{- $engine = toString (dig "tibco" "mcpHub" "db" "type" "postgres" (.Values.global | default dict)) -}}
{{- end -}}
{{- $engine -}}
{{- end -}}

{{/*
global.tibco.mcpHub.db.standalone, normalised to the string "true" or "false".

USE THIS INSTEAD OF READING THE RAW VALUE AS GO TRUTHINESS. `if .Values.global.tibco.mcpHub.db.standalone`
and `if not ...` are correct ONLY while the value arrives as a real YAML bool. A quoted values
entry (`standalone: "false"`), a templated recipe value (every provisioner-expanded value is a
string by the time Helm sees it) and `--set-string` all deliver the STRING "false" instead -- and
Go templates treat every non-empty string as TRUE. So `not "false"` is FALSE: the gate inverts,
in silence, on the one spelling an operator is most likely to reach for when disabling a flag.

That is not theoretical here, it is MEASURED, and it had already produced two gates that answered
the SAME input with OPPOSITE verdicts:

  helm template ... --set global.tibco.mcpHub.db.type=oracle --set-string ...db.standalone=false

  * db-engine-validate.yaml normalises, so it read NON-standalone and refused the install
    (an oracle Hub with no CP engine behind it) -- rc=1.
  * this Deployment read the raw string, called it standalone=TRUE, and dropped the
    check-sql-schema-version initContainer -- the pod would start against a schema nobody
    had verified.

Routing every reader through one define is what makes "two gates, same key" structurally
impossible rather than merely currently-true. It is the idiom the Deployment's own env block
declares chart-wide (`EVERY BOOLEAN gate reads eq (lower (toString .)) "true"`), the one
db-engine-validate.yaml uses for this exact key, and the one jobs.yaml / jobs-cleanup.yaml use
for manageDbSchema and deleteDBOnUninstall.

`dig` keeps the lookup total so a standalone render, or any caller that trims the global tree,
resolves to the shipped default (false) rather than nil-pointering. The define is prefixed
"mcp-hub-webserver." because the define namespace is FLAT across the umbrella and every subchart,
so an unprefixed name from a leaf chart silently wins inside the parent's own templates.

RENDER-NEUTRAL for every boolean input: bool true/false and absent all produce exactly what the
raw reads produced. Only the string spellings change, and they change to the answer the validator
was already giving.

Usage:  {{- if eq (include "mcp-hub-webserver.db.standalone" .) "true" }}
        {{- if ne (include "mcp-hub-webserver.db.standalone" .) "true" }}   (the negated gate)
*/}}
{{- define "mcp-hub-webserver.db.standalone" -}}
{{- if eq (lower (toString (dig "tibco" "mcpHub" "db" "standalone" "false" (.Values.global | default dict)))) "true" -}}true{{- else -}}false{{- end -}}
{{- end }}

{{/*
global.tibco.mcpHub.db.useMasterPdbService, normalised to the string "true" or "false".

Same normalisation contract and rationale as "mcp-hub-webserver.db.standalone" above: a
`--set-string`, quoted, or recipe-templated "false" arrives as the STRING "false", which raw Go
truthiness reads as TRUE. Every boolean read on this key is routed through this one define so two
gates can never answer the same input with opposite verdicts.

PCP-28546: when "true" (the DEFAULT), deployment.yaml points the application container's
ORACLE_SERVICE_NAME at the MASTER PDB service (CP database ConfigMap key DBName) instead of the
per-service alias <controlPlaneInstanceId>_mcphubdb, so a SINGLE-PDB Oracle/RDS Hub survives a
stop-start -- the alias is not restart-persistent and comes back defined-but-stopped (ORA-12514)
until the schema Job re-runs, while the master PDB service is restart-persistent. This matches
orchestrator and user-subscriptions. Set it "false" to keep the per-service alias, the only safe
value on a MULTI-PDB deployment where the service PDB and the master PDB differ (unsupported today:
we ship single-PDB only). db-app-env-assert.sh section (E) guards the default DBName wiring; (E2)
guards the false opt-out arm.

Usage:  {{- if eq (include "mcp-hub-webserver.db.useMasterPdbService" .) "true" }}
*/}}
{{- define "mcp-hub-webserver.db.useMasterPdbService" -}}
{{- if eq (lower (toString (dig "tibco" "mcpHub" "db" "useMasterPdbService" "true" (.Values.global | default dict)))) "false" -}}false{{- else -}}true{{- end -}}
{{- end }}

{{/*
ORACLE DATABASE TLS for the schema runner (oracle-helper.bash in the cpScripts image) and for the
MCP Hub application container.

Same contract as tibco-cp-base's oracleTls helpers, keyed on THIS chart's engine knob
(global.tibco.mcpHub.db.type, via "mcp-hub-webserver.db.engine") and the shared
global.external.db_ssl_mode:

  disable      plain TCP (`@//host:port/service`) -- the default; UNSET means this. An explicitly
               EMPTY value is refused on Oracle (see validate), exactly as tibco-cp-base refuses it.
  verify-full  TCPS with ssl_server_dn_match=on, verified against the CA PEM in the Secret named
               by global.tibco.db_ssl_root_cert_secretname (key db_ssl_root_cert_filename),
               mounted read-only by subPath over the image's system CA bundle. db_port must be
               the TCPS listener. The hostname is verified, so the server certificate's SAN must
               name every host the hub dials from the CP ConfigMap: DBHost, MasterWriterHost and
               LocalReaderHost.

Anything else is refused at render time by "mcp-hub-webserver.db.oracleTls.validate", called from
db-engine-validate.yaml: require/verify-ca/allow/prefer have no walletless SQL*Plus equivalent, so
they would otherwise fail inside the pre-install hook.

`env` + `volumeMount` are the RUNNER pair, wired into the three schema-runner containers: the
db-setup Job (mount + volume -- it already projects DB_SSL_MODE on both engines, and a second env
entry of the same name silently wins), the db-cleanup Job and the check-sql-schema-version
initContainer (env + mount + volume).

`appEnv` + `appVolumeMount` are the APPLICATION pair, for the tp-cp-mcp-hub-server container only,
and they are deliberately NOT the runner pair. The app connects through node-oracledb in thin mode
with no wallet: TCPS, verified against Node's trust store. Node does not read the system CA bundle
the runner mount overlays, so that mount would do nothing here; instead the SAME Secret volume is
mounted as a DIRECTORY at /etc/mcp-hub/oracle-db-ssl (never /etc/mcp-hub/db-ssl, which is the
postgres arm's), and one CA file path is handed out twice: DB_SSL_ROOT_CERT, which the app
validates at boot (a readable PEM file, refused otherwise), and NODE_EXTRA_CA_CERTS, which Node
reads ONCE at process start and adds to its built-in roots for every TLS connection the process
makes. The app refuses to start unless the two name the same file, so they come from one
variable here. DB_SSL_MODE is never emitted on the app without both.

The Secret volume is NOT optional: a missing key under a subPath mount does not leave the system
bundle in place, it fails the container start -- and a hard reference at least names the Secret.
The app's directory mount has no subPath on purpose: the file name comes from the Secret's key
(the volume projects every key, no `items`), and a subPath mount would never see a rotated Secret.

`enabled` prints "true" or nothing, so it is usable directly as an `if` condition. Every mount and
its volume use that SAME condition: a mount whose volume is gated away is an invalid pod spec. The
Deployment's `oracle-db-ca` volume serves both its initContainer and its app container.

THE MODE IS A VALUE OF THIS RELEASE, NOT OF THE CONTROL PLANE, and the two are set independently:
Helm releases share no `global`, so tibco-cp-base's global.external.db_ssl_mode never reaches this
chart. Yet ORACLE_PORT is read from the CP ConfigMap (DBPort), which on a verify-full CP is the
TCPS listener. A hub release that was never given db_ssl_mode therefore renders `disable` and dials
a TCPS port in plain TCP: the runner retries ORA-12547 until it gives up, and nothing names either
setting. The preflight helpers below close that at run time -- see
"mcp-hub-webserver.db.oracleTls.preflight".
*/}}
{{- define "mcp-hub-webserver.db.oracleTls.mode" -}}
{{- toString (dig "external" "db_ssl_mode" "" (.Values.global | default dict)) | default "disable" -}}
{{- end -}}

{{- define "mcp-hub-webserver.db.oracleTls.enabled" -}}
{{- if and (eq (include "mcp-hub-webserver.db.engine" .) "oracle") (eq (include "mcp-hub-webserver.db.oracleTls.mode" .) "verify-full") -}}true{{- end -}}
{{- end -}}

{{- define "mcp-hub-webserver.db.oracleTls.env" -}}
- name: DB_SSL_MODE
  value: "verify-full"
{{- end -}}

{{- define "mcp-hub-webserver.db.oracleTls.volumeMount" -}}
- name: oracle-db-ca
  mountPath: /etc/ssl/certs/ca-certificates.crt
  subPath: {{ default "db_ssl_root.cert" (dig "tibco" "db_ssl_root_cert_filename" "" (.Values.global | default dict)) | quote }}
  readOnly: true
{{- end -}}

{{- define "mcp-hub-webserver.db.oracleTls.appEnv" -}}
{{- $caPath := printf "/etc/mcp-hub/oracle-db-ssl/%s" (default "db_ssl_root.cert" (dig "tibco" "db_ssl_root_cert_filename" "" (.Values.global | default dict))) -}}
{{ include "mcp-hub-webserver.db.oracleTls.env" . }}
- name: DB_SSL_ROOT_CERT
  value: {{ $caPath | quote }}
- name: NODE_EXTRA_CA_CERTS
  value: {{ $caPath | quote }}
{{- end -}}

{{- define "mcp-hub-webserver.db.oracleTls.appVolumeMount" -}}
- name: oracle-db-ca
  mountPath: /etc/mcp-hub/oracle-db-ssl
  readOnly: true
{{- end -}}

{{- define "mcp-hub-webserver.db.oracleTls.volume" -}}
- name: oracle-db-ca
  secret:
    secretName: {{ dig "tibco" "db_ssl_root_cert_secretname" "" (.Values.global | default dict) | quote }}
{{- end -}}

{{- define "mcp-hub-webserver.db.oracleTls.validate" -}}
{{- $mode := include "mcp-hub-webserver.db.oracleTls.mode" . -}}
{{- /* EMPTY IS REFUSED, UNSET IS NOT -- the same rule tibco-cp-base's oracleTls.validate applies.
       `mode` above folds both into "disable", so the raw value is read again to tell them apart:
       `db_ssl_mode: ""` in a values file and `--set-string global.external.db_ssl_mode=` both
       arrive as an empty STRING, while an absent key (or a null) does not. Empty is ambiguous:
       this chart's runners would read it as disable, while the CP's own ConfigMap carries the raw
       "" and the runtime preflight treats that as "unknown". Only included from the oracle arm of
       db-engine-validate.yaml, so postgres keeps rendering an empty value as it always has. */}}
{{- $raw := dig "external" "db_ssl_mode" nil (.Values.global | default dict) -}}
{{- if and (kindIs "string" $raw) (eq $raw "") -}}
{{- fail "global.external.db_ssl_mode is an empty string with global.tibco.mcpHub.db.type=oracle on the tibco-cp-mcp-hub release; set it to disable or verify-full explicitly -- the same value given to tibco-cp-base, whose DBPort the schema runners dial. Empty is ambiguous on this arm: the runners would read it as disable whatever the Control Plane's listener speaks, and tibco-cp-base refuses the same empty value for the same reason." -}}
{{- end -}}
{{- if not (has $mode (list "disable" "verify-full")) -}}
{{- fail (printf "global.external.db_ssl_mode must be one of [disable verify-full] with global.tibco.mcpHub.db.type=oracle; got %q.\n\nThe Oracle schema runner (core-cp-scripts oracle-helper.bash) speaks plain TCP for disable, or TCPS with ssl_server_dn_match=on for verify-full, verified against the CA in the Secret named by global.tibco.db_ssl_root_cert_secretname (key db_ssl_root.cert). require, verify-ca, allow and prefer have no walletless SQL*Plus equivalent and would fail inside the pre-install schema Job and the check-sql-schema-version initContainer. The value is case-sensitive. Set db_port to the TCPS listener when using verify-full." $mode) -}}
{{- end -}}
{{- if and (eq $mode "verify-full") (not (toString (dig "tibco" "db_ssl_root_cert_secretname" "" (.Values.global | default dict)))) -}}
{{- fail "global.tibco.db_ssl_root_cert_secretname is empty; with global.tibco.mcpHub.db.type=oracle and global.external.db_ssl_mode=verify-full it must name a Secret holding the database server's CA PEM under key db_ssl_root.cert (or the key named by global.tibco.db_ssl_root_cert_filename). That PEM is mounted over the system CA bundle of every container that runs the schema runner, where SQL*Plus verifies the TCPS listener's certificate against it, and into the MCP Hub application container, where Node trusts it through NODE_EXTRA_CA_CERTS." -}}
{{- end -}}
{{- end -}}

{{/*
THE RUNTIME TLS-MODE PREFLIGHT for the three Oracle schema runners (the db-setup Job, the
check-sql-schema-version initContainer and the db-cleanup Job). Oracle arm ONLY: on postgres a hub
in plaintext against a verify-full CP works today, and nothing here may change that render.

The two values it compares, as env:
  CONFIG_DB_SSL_MODE    DBSSLMode from the CP database ConfigMap -- tibco-cp-base writes it from
                        ITS global.external.db_ssl_mode, raw. OPTIONAL: an older cp-base has no
                        such key, and on a base-first teardown the ConfigMap is gone; either must
                        leave the variable unset rather than park the pod in
                        CreateContainerConfigError.
  EXPECTED_DB_SSL_MODE  the mode THIS release rendered ("mcp-hub-webserver.db.oracleTls.mode").
Neither is named DB_SSL_MODE: the db-setup Job already projects that on both engines, and a second
entry of the same name silently wins.

ONLY disable AND verify-full ARE ENFORCED -- the two modes the Oracle runner understands. An EMPTY
or unset CONFIG_DB_SSL_MODE SKIPS the check silently. It is detection, not a default: reading
"unknown" as disable would refuse correctly configured hubs on every CP that never wrote the key.
Any OTHER value (require, prefer, verify-ca: an older tibco-cp-base wrote the postgres-style value
raw while its Oracle apps ran plaintext and ignored it) is reported with a WARN and also skipped.
On a mismatch the runner exits 4 -- distinct from the engine preflight's 3 -- before
db-helper.bash is ever called, with a line naming both settings and then the way out, which
depends on where it runs:
  phase "install"  (db-setup Job, initContainer) set this release to the CP's mode and upgrade,
                   in either direction. For verify-full that is the whole hub: the runners and the
                   application container both speak TCPS from the same value.
  phase "cleanup"  (db-cleanup Job, post-delete) nothing is left to upgrade: say what was NOT
                   dropped and that it must be removed by hand.

`preflight` takes a dict, not the root context: (dict "phase" "install") or (dict "phase"
"cleanup"). It is bash, emitted into each runner's script with nindent; quote every variable in it.
*/}}
{{- define "mcp-hub-webserver.db.oracleTls.preflightEnv" -}}
- name: CONFIG_DB_SSL_MODE
  valueFrom:
    configMapKeyRef:
      name: {{ include "mcp-hub-webserver.consts.db.configuration" . }}
      key: DBSSLMode
      optional: true
- name: EXPECTED_DB_SSL_MODE
  value: {{ include "mcp-hub-webserver.db.oracleTls.mode" . | quote }}
{{- end -}}

{{- define "mcp-hub-webserver.db.oracleTls.preflight" -}}
{{- $phase := .phase | default "install" -}}
{{- if not (has $phase (list "install" "cleanup")) -}}
{{- fail (printf "mcp-hub-webserver.db.oracleTls.preflight: phase must be install or cleanup, got %q" $phase) -}}
{{- end -}}
# TLS-MODE PREFLIGHT (exit 4): the CP's DBSSLMode against the mode this release rendered. ORACLE_PORT
# is the CP's DBPort, so the two must agree or this runner dials the listener in the wrong protocol.
# Only disable and verify-full are compared; empty or absent skips, anything else warns and skips.
case "${CONFIG_DB_SSL_MODE:-}" in
  "") ;;
  disable|verify-full)
    if [ "$CONFIG_DB_SSL_MODE" != "$EXPECTED_DB_SSL_MODE" ]; then
      echo "ERROR: the control plane database is configured for db_ssl_mode '$CONFIG_DB_SSL_MODE' (DBSSLMode in the provider-cp-database-config ConfigMap, written from global.external.db_ssl_mode on the tibco-cp-base release; its DBPort is that listener), but this tibco-cp-mcp-hub release rendered '$EXPECTED_DB_SSL_MODE' (global.external.db_ssl_mode on the tibco-cp-mcp-hub release -- Helm releases do not share global values). Plain TCP against a TCPS listener fails as ORA-12547, and TCPS against a plain listener fails its TLS handshake, so this runner stops before connecting."
      {{- if eq $phase "cleanup" }}
      echo "The uninstall cleanup could NOT run because of this mismatch: the MCP Hub Oracle user and schema, and the mcphub-oracle-credential Secret, were left in place. A DBA must drop them manually (or re-run the uninstall cleanup with this release's global.external.db_ssl_mode set to '$CONFIG_DB_SSL_MODE')."
      if [ "${ORACLE_SERVICE_ALIAS_MODE:-manage}" = "manage" ]; then
        echo "The Oracle service alias '${DB_PREFIX}mcphubdb' was left in place too: stop and delete it first (DBMS_SERVICE.STOP_SERVICE, then DBMS_SERVICE.DELETE_SERVICE), before dropping the schema user."
      fi
      {{- else }}
      echo "Fix: set global.external.db_ssl_mode='$CONFIG_DB_SSL_MODE' on the tibco-cp-mcp-hub release and upgrade it."
      {{- end }}
      exit 4
    fi ;;
  *)
    echo "WARN: DBSSLMode in the provider-cp-database-config ConfigMap is '$CONFIG_DB_SSL_MODE', which the Oracle schema runner does not use (it understands only disable and verify-full); skipping the TLS-mode check against this release's '$EXPECTED_DB_SSL_MODE'." ;;
esac
{{- end -}}
