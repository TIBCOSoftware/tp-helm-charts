{{/*
Chart name and version for labels.
*/}}
{{- define "tp-mcp-gateway.chart" -}}
{{- printf "%s-%s" .Chart.Name .Chart.Version | replace "+" "_" | trunc 63 | trimSuffix "-" }}
{{- end }}

{{/*
The gateway chart is a stateless passthrough for path isolation. A Data Plane can host >1
MCP Gateway, but per-instance PATH isolation is owned entirely by the caller (the MCP Hub) — the chart
no longer derives any per-instance path suffix from global.cp.instanceId. The COMPLETE per-instance
paths are composed by the Hub from its own stable gateway id and passed in verbatim via
haproxy.pathPrefix / publicApi.pathPrefix, which the chart renders as-is. This
keeps path/routing rendering CP-independent so it is identical whether deployed by the Hub (CP-managed)
or standalone (operator-supplied values).
Discovery (PCP-20569, Option B): there is NO dedicated discovery Ingress and NO :8080 discovery
Service anymore. The MCP discovery sidecar is routed entirely IN-POD by the tp-mcp-gateway-proxy sidecar:
the proxy fronts the gateway on :81 (cp-internal) and path-routes the <subPath> prefix (default
"_discovery", relative to the single gateway haproxy.pathPrefix) to the in-pod discovery upstream
(http://127.0.0.1:8080). Because the proxy is the inbound front, discovery.enabled now IMPLIES the
:81 front (the haproxy ingress + Service select :81 when EITHER tibcoProxy.enabled OR
discovery.enabled). The leading-slash sub-path is rendered by tp-mcp-gateway.discoverySubPath below
and injected into the proxy as DISCOVERY_PATH_PREFIX. discovery.pathPrefix is retained as a no-op
back-compat key (no longer read).
Note: global.cp.instanceId is STILL consumed elsewhere in the chart (e.g. the
platform.tibco.com/capability-instance-id metadata label below); it is simply no longer part of
path/routing rendering.
*/}}

{{/*
Common labels — superset, used in metadata.labels.
Spec: https://tibco.atlassian.net/wiki/spaces/TCP/pages/396158725/Monitoring+and+k8s+metadata
*/}}
{{- define "tp-mcp-gateway.labels" -}}
helm.sh/chart: {{ include "tp-mcp-gateway.chart" . }}
{{ include "tp-mcp-gateway.selectorLabels" . }}
{{- if .Chart.AppVersion }}
app.kubernetes.io/version: {{ .Chart.AppVersion | quote }}
{{- end }}
app.kubernetes.io/managed-by: {{ .Release.Service }}
{{- end }}

{{/*
Selector labels — stable identity, used in selectors and pod template.
Required by the Confluence spec for monitor-agent discovery and CP
capability health lookup. Do not drift from these names/values.
*/}}
{{- define "tp-mcp-gateway.selectorLabels" -}}
app.kubernetes.io/name: tp-mcp-gateway
app.kubernetes.io/instance: {{ .Release.Name }}
app.kubernetes.io/part-of: "mcp-hub"
platform.tibco.com/workload-type: "capability-service"
{{- /* PCP-24484: emitted ONLY when the orchestrator actually injected them, i.e. only on a
     DATA PLANE. These two are DP identities; the placement is decided by whoever initiates the
     install, and this chart has three (DP via orchestrator/recipe, standalone/dial-home, and
     in-CP). Unconditionally they render EMPTY on the two non-DP placements and land in
     spec.selector -- which is IMMUTABLE -- so the next `helm upgrade` patches an immutable
     field and fails, taking the whole release with it, not just the gateway.
     Measured on ins-syan-122a12, which carries one of each:
       DP-installed  dataplane-id="daq1no03pk9g00fdliog"  capability-instance-id="daq1t383pk9g00fdlj2g"
       dial-home     dataplane-id=""                      capability-instance-id=""
     So the guard is a NO-OP on a Data Plane -- the values are there, the labels still emit,
     the selector is unchanged -- and it is exactly the non-DP installs that are broken today.
     ⚠️ An EXISTING non-DP install already has the empty keys baked into its immutable selector;
     it must be re-created, not upgraded. New installs are correct from the first render. */}}
{{- if (((.Values.global).cp).dataplaneId) }}
platform.tibco.com/dataplane-id: {{ .Values.global.cp.dataplaneId }}
{{- end }}
{{- if (((.Values.global).cp).instanceId) }}
platform.tibco.com/capability-instance-id: {{ .Values.global.cp.instanceId }}
{{- end }}
{{- end }}

{{/*
o11y-service ConfigMap name — same as bwprovisioner.
*/}}
{{- define "tp-mcp-gateway.o11yservice.configmap" }}o11y-service{{ end -}}

{{/*
CP proxy domain — used by tp-mcp-gateway-proxy sidecar to reach cp-proxy.
*/}}
{{- define "tp-mcp-gateway.cp.domain" }}cp-proxy.{{ .Values.global.cp.resources.serviceaccount.namespace }}.svc.cluster.local{{ end -}}

{{/*
Gateway service name — differs between lite and full mode. In full mode this is the value
service-mcp.yaml renders for the Service: {{ include "mcp-stack.fullname" . }}-mcpgateway, which
for the (deterministic, release-scoped) mcp-stack.fullname is always <release>-mcp-stack-mcpgateway.
We emit that literal here rather than calling `include "mcp-stack.fullname"` directly, because the
subchart's named templates are NOT loaded when the dependency is excluded (lite.enabled=false AND
mcp-stack.enabled=false), and the cross-chart include would then fail with a confusing "no template"
error. Lockstep with the rendered Service is enforced by tests/fullname-collision-assert.sh, which
asserts serviceName == the rendered Service name across all inputs. mcp-stack.fullname ignores both
fullnameOverride and nameOverride, so the backend never diverges from the Service (PCP-20591).
*/}}
{{- define "tp-mcp-gateway.serviceName" -}}
{{- if .Values.lite.enabled -}}
{{ .Release.Name }}-mcp-gateway
{{- else -}}
{{ .Release.Name }}-mcp-stack-mcpgateway
{{- end -}}
{{- end }}

{{/*
Public OAuth audience base — a BARE ORIGIN (scheme://host), no path, no trailing slash.
Used as APP_DOMAIN, the inbound-OAuth audience trust anchor (PCP-20050). The gateway itself
appends APP_ROOT_PATH + /servers/<id>/mcp, so this MUST stay a bare origin (also the contract
the email/admin/CSRF URL builders rely on — embedding the path here would double-prefix them).
Host precedence: explicit publicApi.appDomain override -> ingress.fqdn -> Gateway API host.
Returns "" when none resolve, so callers omit APP_DOMAIN and the gateway keeps its own default.
*/}}
{{- define "tp-mcp-gateway.appDomain" -}}
{{- if and .Values.publicApi .Values.publicApi.appDomain -}}
{{- .Values.publicApi.appDomain | trimSuffix "/" -}}
{{- else -}}
{{- $r := .Values.global.cp.resources -}}
{{- $host := "" -}}
{{- if and $r $r.ingress $r.ingress.fqdn -}}
{{- $host = $r.ingress.fqdn -}}
{{- else if and $r $r.gatewayapi $r.gatewayapi.gatewayHostOrDomainName -}}
{{- $host = $r.gatewayapi.gatewayHostOrDomainName -}}
{{- end -}}
{{- if $host -}}
{{- printf "https://%s" $host -}}
{{- end -}}
{{- end -}}
{{- end }}

{{/*
>>> LOCAL TIBCO MODIFICATION (PCP-20593) <<<
Parent-chart twin of the subchart's mcp-stack.storageClassName helper.

A subchart-defined template is NOT callable from the parent chart, so the LITE
PVC (templates/lite-pvc.yaml) re-declares the identical resolution here. KEEP IN
SYNC with mcp-stack.storageClassName in
charts/tp-mcp-gateway/charts/mcp-stack/templates/_helpers.tpl — same
precedence and same "-" sentinel.

Precedence:
  (1) the passed `local` value (lite.storage.className), if non-empty;
  (2) else the orchestrator-injected global.cp.resources.storage.storageClassName
      (full deep-guarded chain so a standalone render without global cannot panic);
  (3) else output NOTHING — the caller omits the key (cluster DEFAULT StorageClass).
"-" SENTINEL: when the EFFECTIVE value resolves to "-" this returns the two-char
literal `""` so the caller emits `storageClassName: ""` (no dynamic provisioning),
never the Helm-rejected bare `storageClassName: -`. Mirrors common.storage.class.

NOTE (Hub recipe path): lite.storage.className is set to ${STORAGE_CLASS_NAME},
so the local value still WINS there — this only adds a global fallback for the
empty-local case; no regression to the recipe path.
*/}}
{{- define "tp-mcp-gateway.storageClassName" -}}
{{- $local := .local -}}
{{- $ctx := .ctx -}}
{{- $effective := "" -}}
{{- if $local -}}
{{- $effective = $local -}}
{{- else if and $ctx.Values.global $ctx.Values.global.cp $ctx.Values.global.cp.resources $ctx.Values.global.cp.resources.storage $ctx.Values.global.cp.resources.storage.storageClassName -}}
{{- $effective = $ctx.Values.global.cp.resources.storage.storageClassName -}}
{{- end -}}
{{- $effective = trimAll " " (toString $effective) -}}
{{- if eq $effective "-" -}}
{{- printf "%s" "\"\"" -}}
{{- else -}}
{{- $effective -}}
{{- end -}}
{{- end }}

{{/*
Normalized public path prefix — "" or "/clean-segment" (single leading slash, no trailing slash).
trimAll collapses "", "/", and trailing-slash inputs uniformly so APP_ROOT_PATH, OAUTH_REDIRECT_URI,
and the public ingress/route paths render without double slashes regardless of how the operator or
recipe formats publicApi.pathPrefix (PCP-20050).

PCP-25403: VALIDATED, for the same reason PCP-25553 validates wellKnownPrefix below — this value is
concatenated into PUBLIC route paths, so a malformed one does not merely look wrong, it publishes a
route nobody asked for. Two concrete failures, both MEASURED by rendering the chart and parsing the
result with yq rather than reasoned about:

  publicApi.pathPrefix: " #"       (a space and a hash)
      gateway-public.yaml renders the LINE  `value: / #/servers`
      ...which a YAML parser reads as       PathPrefix => /
      i.e. the catch-all. The ` #` opens a YAML comment and swallows the rest of the line, so the
      restriction silently becomes "publish everything". The regex tier is NOT immune either:
      `value: ^/ #/servers/[^/]+/(mcp|sse|message)/?$` parses as `^/`, which matches every path.
      ⇒ This defeated the allowlist on BOTH tiers, and it defeated the PCP-25379 allowlist that was
      already shipped before this guard existed. It is not specific to one controller: the same
      unquoted interpolation is in ingress-nginx.yaml, ingress-traefik.yaml and
      ingress-haproxy-public.yaml, which is why the guard belongs HERE, in the one helper they all
      call, rather than in whichever template is being edited this week.

  publicApi.pathPrefix: "tenant//x"
      trimAll only strips the OUTER slashes, so this renders `value: /tenant//x/servers`. Gateway
      API requires a PathPrefix value to "not contain consecutive `/` characters", so the route is
      rejected and ALL traffic on it drops — the opposite failure, equally silent at render time.

Accepts one or more URL-safe path segments separated by single slashes. That admits every value the
product actually produces, including the multi-segment shape measured on a live DP (`/mcp/hub`,
PCP-23774).

Why validate here rather than quote at the call sites: quoting stops the first failure but not the
second (a quoted `"/tenant//x/servers"` is still a spec-invalid PathPrefix), and it has to be
remembered by every template that interpolates this value — six do. Validating the input closes
both failures at the source and cannot be forgotten. Quoting was tried on top of this and REVERTED:
once the input is constrained to URL-safe segments no YAML metacharacter can reach the scalar, so
it protected nothing, while changing the rendered bytes enough to break assertions in a file two
sibling PRs were editing at the same time. If you add a template that interpolates a DIFFERENT,
unvalidated value into a route path, give that value its own guard here — do not reach for quoting
as the general answer.
*/}}
{{- define "tp-mcp-gateway.pathPrefix" -}}
{{- $p := .Values.publicApi.pathPrefix | default "" | trimAll "/" -}}
{{- if $p -}}
{{- /* Each segment is URL-safe AND contains at least one NON-DOT character, which is how a
       dot-segment ("." / "..") is excluded without a lookahead — Helm's regexMatch is RE2 and
       has none. `..` was accepted by the first version of this guard: "." is a legitimate
       character inside a segment (`.well-known`), so a character-class-only rule cannot tell
       `a.b` from `..`. Found by running the guard against `../admin`, not by reading it. It
       matters because $pp is not only a route path — it also lands in APP_ROOT_PATH and
       OAUTH_REDIRECT_URI, and the Hub carries its own dot-segment guard (assertSafeGatewayTail)
       for the same reason on the paths it composes. */ -}}
{{- $seg := "[A-Za-z0-9._~-]*[A-Za-z0-9_~-][A-Za-z0-9._~-]*" -}}
{{- if not (regexMatch (printf "^%s(/%s)*$" $seg $seg) $p) -}}
{{- fail (printf "publicApi.pathPrefix must be one or more URL-safe path segments separated by single slashes, with no dot-segment (e.g. \"mcp-gateway\" or \"mcp/hub\") - got %q. It is concatenated into the PUBLIC ingress and Gateway API route paths, so a value containing whitespace, a '#', an empty segment or a '..' either publishes an unintended catch-all route or renders a path the Gateway API spec rejects (PCP-25403)." .Values.publicApi.pathPrefix) -}}
{{- end -}}
{{- printf "/%s" $p -}}
{{- end -}}
{{- end }}

{{/*
PCP-25403: the two PUBLIC-EDGE identifiers, validated.

`global.cp.resources.ingress.fqdn` and `.ingressClassName` are operator-settable and are
interpolated into the rendered document by every public-edge template — ingress-traefik.yaml,
ingress-nginx.yaml and ingress-haproxy-public.yaml. Measured by rendering a multi-line payload
into each: the value ESCAPES its YAML scalar in all three.

⚠️ THE MEASUREMENT THAT MATTERS, because the first reading of it said the opposite. Those renders
FAIL — but with

    error converting YAML to JSON: yaml: line 28: mapping values are not allowed in this context

which is a PARSE ERROR, not a guard. The value escaped; that particular payload's indentation
merely produced garbage. A payload indented for the surrounding context escapes into VALID YAML
and is not refused at all. A parse error is not a control, and scoring one as "refused" is how a
sweep hands back a false all-clear.

Validated rather than quoted because quoting does not reach everywhere this lands: in
ingress-traefik.yaml the fqdn sits inside a backtick-delimited Traefik rule expression
(``Host(`<fqdn>`)``), where YAML quoting does nothing. Constraining the input covers every
consumer at once — including the two templates owned by sibling tickets, which therefore need no
edit and produce no cross-PR conflict.

Charsets are deliberately permissive enough not to reject a real install:
  fqdn            an optional `*.` wildcard, then letters/digits/dots/hyphens starting and ending
                  alphanumeric. Accepts UPPERCASE (hostnames are case-insensitive and the chart
                  does not normalise them) and punycode IDNs (`xn--…`, which is ASCII on the wire).
                  Rejects whitespace, newlines, quotes and backticks.
  ingressClassName  DNS-1123 SUBDOMAIN, not label: an IngressClass is a Kubernetes object and its
                  name may contain dots. Using the stricter label form would reject a legitimate
                  class like `example.com/ingress`. Lowercase-only is not a restriction — a
                  Kubernetes object name cannot be uppercase.
Both are skipped when empty: an unset value is how the chart disables that edge.
*/}}
{{- define "tp-mcp-gateway.assertPublicEdgeIdentifiers" -}}
{{- $r := .Values.global.cp.resources -}}
{{- $ing := (($r).ingress) -}}
{{- $gw := (($r).gatewayapi) -}}
{{- /* Only when a public edge is actually enabled. A junk value on an edge nobody turned on is
       not worth failing an install over, and this keeps the guard off every unrelated render. */ -}}
{{- if or (not (empty (($ing).ingressController))) (not (empty (($gw).gatewayAPIControllerName))) -}}
{{- $fqdn := (($ing).fqdn) | default "" -}}
{{- if and $fqdn (not (regexMatch "^(\\*\\.)?[A-Za-z0-9]([A-Za-z0-9.-]*[A-Za-z0-9])?$" $fqdn)) -}}
{{- fail (printf "global.cp.resources.ingress.fqdn must be a hostname - letters, digits, dots and hyphens, optionally prefixed with '*.' - got [%v]. It is interpolated into the public ingress and route objects, and a value containing a newline escapes the YAML it lands in and can inject arbitrary structure, including an unrestricted route (PCP-25403)." $fqdn) -}}
{{- end -}}
{{- $cls := (($ing).ingressClassName) | default "" -}}
{{- if and $cls (not (regexMatch "^[a-z0-9]([-a-z0-9.]*[a-z0-9])?$" $cls)) -}}
{{- fail (printf "global.cp.resources.ingress.ingressClassName must be a DNS-1123 subdomain - lowercase letters, digits, dots and hyphens, starting and ending alphanumeric - got [%v]. It is interpolated into the public ingress objects, and a value containing a newline escapes the YAML it lands in (PCP-25403)." $cls) -}}
{{- end -}}
{{- end -}}
{{- end }}

{{/*
PCP-25553: the RFC 9728 well-known base path, VALIDATED rather than trusted.

`publicApi.wellKnownPrefix` is a PROTOCOL constant — RFC 9728 §3.1 registers exactly
`/.well-known/oauth-protected-resource` — and values.yaml has always said "do NOT override
per-deployment". But that was a COMMENT, and a comment is not a constraint. It matters far more
than it looks, because the public ingress allowlist concatenates this value with $pp in BOTH
orders. In the path-first order (added by PCP-25553, so the gateway's own advertised URL is
routed) the operator-settable half lands in the SUFFIX position — which is exactly where the
gateway's real routes live. Rendered with pathPrefix=tenant:

    wellKnownPrefix: /        ->  PathPrefix(`/tenant/`)       the blanket prefix route
                                                               PCP-25379 deliberately DELETED
    wellKnownPrefix: /admin   ->  PathPrefix(`/tenant/admin`)  the admin console, straight out
                                                               to the public internet

The well-known-FIRST rule is accidentally immune to the same typo (it renders `//tenant` and
`/admin/tenant`, neither of which is an application route), which is precisely why this was
invisible until the path-first rule existed. One mistyped value would silently re-open the
exposure PCP-25379 closed at the edge — the SAME shape of failure as PCP-25379 itself, which
existed because the gateway's auth posture was ASSUMED rather than enforced. So enforce it:
fail the render loudly instead of emitting a public route nobody asked for.

Accepts only a well-known URI path (RFC 8615 registry shape). No repo values file overrides
this key, so the guard costs nothing today and closes the hole permanently.
*/}}
{{- define "tp-mcp-gateway.wellKnownPrefix" -}}
{{- $wk := .Values.publicApi.wellKnownPrefix | default "" -}}
{{- if not (regexMatch "^/\\.well-known/[A-Za-z0-9][A-Za-z0-9._-]*$" $wk) -}}
{{- fail (printf "publicApi.wellKnownPrefix must be a /.well-known/<segment> path (RFC 8615) - got %q. It is a protocol constant, not a deployment knob: the public ingress allowlist concatenates it with publicApi.pathPrefix, so an arbitrary value renders an unintended public route (PCP-25553)." $wk) -}}
{{- end -}}
{{- $wk -}}
{{- end }}

{{/*
PRIVATE (CP->DP, via dp-proxy) route path — PCP-21876 / PCP-18809 per-DP custom routing.

Every other migrated DP chart concatenates `routeResources.pathPrefix` with a tail that is a
literal in its own template (`/infra/provisioner-agent/`, `/o11y/<id>/o11y-service/`, ...). This
chart cannot: a Data Plane may host MORE THAN ONE gateway, so the MCP Hub owns each gateway's
stable id, composes the COMPLETE per-instance CP->DP path, and passes it verbatim in
haproxy.pathPrefix (MCP_GATEWAY_PRIVATE_PATH in the recipe). The chart is a dumb passthrough.

So instead of appending a known tail to the prefix, this helper RE-ANCHORS the Hub-composed path:
it strips the default routing prefix off the front and puts the configured one in its place.

    haproxy.pathPrefix        = /tibco/agent/integration/mcp-gateway/<gwId>
    routeResources.pathPrefix = /acme/edge
    ->                          /acme/edge/integration/mcp-gateway/<gwId>

A path that does NOT begin with the default prefix is already fully qualified — an
operator-supplied or standalone value, or a Hub that has already applied the DP's prefix itself —
and is returned verbatim, so this can never mangle a hand-set path or double-apply a prefix.

With routeResources.pathPrefix at its /tibco/agent default the output equals haproxy.pathPrefix
exactly, which is what keeps the default render byte-identical to the pre-PCP-18809 chart.

Returns the path with NO trailing slash; each controller block appends what it needs ("/" for a
Prefix match, "/(.*)" for an nginx regex match).
*/}}
{{- define "tp-mcp-gateway.privateRoutePath" -}}
{{- $default := "/tibco/agent" -}}
{{- $full := .Values.haproxy.pathPrefix | default "" | trimSuffix "/" -}}
{{- $prefix := ((((.Values.global).cp).routeResources).pathPrefix | default $default) | trimSuffix "/" -}}
{{- if hasPrefix $default $full -}}
{{- printf "%s%s" $prefix (trimPrefix $default $full) -}}
{{- else -}}
{{- $full -}}
{{- end -}}
{{- end }}

{{/*
Backend Service port for the PRIVATE CP->DP route.

Mirrors the selection already made inline in haproxy-ingress.yaml: route to the
tp-mcp-gateway-proxy front (:81, cp-internal) whenever the proxy sidecar is present. PCP-20569
(Option B) made discovery in-pod behind that same sidecar, so discovery.enabled ALSO implies :81.
Factored out here so the five controller variants in private-route.yaml cannot drift from the
default route's choice.
*/}}
{{- define "tp-mcp-gateway.privateRoutePort" -}}
{{- if (or .Values.tibcoProxy.enabled .Values.discovery.enabled) -}}81{{- else -}}80{{- end -}}
{{- end }}

{{/*
PCP-25915 — "true" when this LITE install has a CP->DP route, i.e. something that legitimately calls
the tp-mcp-gateway-proxy's cp-internal listener; "" when it has none. Every private route (the
bundled haproxy-ingress.yaml and the five controller variants in private-route.yaml, PCP-21876 /
PCP-25655) renders only under haproxy.enabled, so that one value decides it. KEEP IN SYNC: a new
private route must render under haproxy.enabled too, or this helper must learn its condition.

Without a route the cp-internal Service port and its containerPort are not rendered at all, and the
listener is switched off (TIBCO_PROXY_CP_INTERNAL_ENABLED=false): nothing legitimate can reach it
there, so the right amount of listener is none. That covers the standalone and CP-platform profiles
(values-standalone.yaml, values-cp-platform.yaml) and the tibco-cp-mcp-hub platform gateway. The
switch is honoured by tibco-proxy images that include tp-mcp-gateway#470; an older image ignores it
and still listens on the pod IP.

LITE ONLY. The mcp-stack sub-chart cannot read haproxy.enabled, so FULL mode still publishes the
cp-internal port without a route (templates/NOTES.txt says so).
*/}}
{{- define "tp-mcp-gateway.cpInternalRouted" -}}
{{- if .Values.haproxy.enabled -}}true{{- end -}}
{{- end }}

{{/*
PCP-26712: `spec.port.targetPort` for the PRIVATE OpenShift Route (private-route.yaml,
routeResources ingressController "openshiftRouter").

privateRoutePort above is a Service port NUMBER, which is what an Ingress backend takes. A Route's
targetPort is not: the OpenShift router keeps an endpoint when
`endpoint.PortName == targetPort || endpoint.Port == targetPort` (openshift/router
pkg/router/template/template_helper.go, endpointsForAlias, no fallback), and an Endpoints port
carries the SERVICE port's NAME and the POD port's NUMBER (plugin.go, createRouterEndpoints). Since
PCP-23986 the Service's port 81 targets the container port named `cp-internal` (8881), so the
number 81 matches no endpoint and the router answers 503 for every CP->DP request. Measured on the
upstream OpenShift router 4.18 (PCP-26712): `81` got no server line and a 503; `cp-internal` and
`8881` both reached the gateway with a 200.

So this names the same Service port privateRoutePort picks, the way the router can see it,
mirroring the two Service templates exactly:
  lite (lite-service.yaml)    proxy or discovery on -> the port NAMED `cp-internal` (Service port 81)
                              both off              -> the port is unnamed, so the POD port 4444
  full (mcp-stack service-mcp.yaml) global.tpMcpGateway.{tibcoProxy,discovery} on -> `cp-internal`
                              both off              -> the port NAMED `http`
KEEP IN SYNC with both Service templates; dev/mcp-gateway-render-tests/route-resources-assert.sh (H)
resolves the rendered Route through the rendered Service and Deployment rather than trusting this.
*/}}
{{- define "tp-mcp-gateway.privateRouteTargetPort" -}}
{{- if .Values.lite.enabled -}}
{{- if (or .Values.tibcoProxy.enabled .Values.discovery.enabled) -}}cp-internal{{- else -}}4444{{- end -}}
{{- else -}}
{{- $g := .Values.global | default dict -}}
{{- if (or (dig "tpMcpGateway" "tibcoProxy" "enabled" false $g) (dig "tpMcpGateway" "discovery" "enabled" true $g)) -}}cp-internal{{- else -}}http{{- end -}}
{{- end -}}
{{- end }}

{{/*
PCP-26618: `spec.port.targetPort` for the PUBLIC OpenShift Routes (templates/route-openshift-public.yaml).

A Route's targetPort is NOT a Service port number. The OpenShift router keeps an endpoint when
`endpoint.PortName == targetPort || endpoint.Port == targetPort` (openshift/router
pkg/router/template/template_helper.go, endpointsForAlias), and an Endpoints port carries the
SERVICE port's NAME and the POD port's NUMBER (plugin.go, createRouterEndpoints). Nothing matches the
Service port number. The Ingress templates can say `port: number: 80` because an Ingress backend IS
a Service port; a Route that says `80` here matches no endpoint once the proxy listens on 8880
(PCP-23986), and the router answers 503.

So this names the Service's external port 80 the way the router can see it, mirroring the two
Service templates exactly:
  lite (lite-service.yaml)    proxy or discovery on -> the port NAMED `external` (pod 8880 by default)
                              both off              -> the port is unnamed, so the POD port 4444
  full (mcp-stack service-mcp.yaml) global.tpMcpGateway.{tibcoProxy,discovery} on -> `external`
                              both off              -> the port NAMED `http`
Never `cp-internal`: that listener trusts the platform identity headers the external one strips.
KEEP IN SYNC with both Service templates; dev/mcp-gateway-render-tests/openshift-public-route-assert.sh
(C) resolves the rendered Route through the rendered Service and Deployment rather than trusting this.
*/}}
{{- define "tp-mcp-gateway.publicRouteTargetPort" -}}
{{- if .Values.lite.enabled -}}
{{- if (or .Values.tibcoProxy.enabled .Values.discovery.enabled) -}}external{{- else -}}4444{{- end -}}
{{- else -}}
{{- $g := .Values.global | default dict -}}
{{- if (or (dig "tpMcpGateway" "tibcoProxy" "enabled" false $g) (dig "tpMcpGateway" "discovery" "enabled" true $g)) -}}external{{- else -}}http{{- end -}}
{{- end -}}
{{- end }}

{{/*
PCP-27732: global.tpMcpGateway.tibcoProxy.extAllowlist, normalised to "auto" or "off". Called with the GLOBAL
map itself (`.Values.global | default dict`), not a chart root, so the parent and the mcp-stack sub-chart (through
tp-mcp-gateway.openshiftFullServersEdge) read it the same way.

Absent, null or "" reads as "auto": a `helm upgrade --reuse-values` carries the OLD release's values, which
predate the key, and must behave like the shipped default. YAML 1.1 reads an unquoted `off` as the boolean
false (and `on` as true), so false/true are accepted as off/auto rather than failing a values file that wrote
`extAllowlist: off`. Anything else fails the render BY NAME: a typo here must not silently pick a posture.
Validated in every mode by templates/ports-validation.yaml.
*/}}
{{- define "tp-mcp-gateway.extAllowlist" -}}
{{- $v := dig "tpMcpGateway" "tibcoProxy" "extAllowlist" "auto" (. | default dict) -}}
{{- if or (kindIs "invalid" $v) (eq (toString $v) "") (eq (toString $v) "auto") (eq (toString $v) "true") -}}auto
{{- else if or (eq (toString $v) "off") (eq (toString $v) "false") -}}off
{{- else -}}
{{- fail (printf "global.tpMcpGateway.tibcoProxy.extAllowlist must be \"auto\" or \"off\", got %q. auto (the default) publishes a FULL gateway's MCP transports on an OpenShift-router Data Plane through the tp-mcp-gateway-proxy's filtered ext-public listener; off keeps the PCP-26950 posture (no <pathPrefix>/servers Route on FULL) (PCP-27732)." (toString $v)) -}}
{{- end -}}
{{- end }}

{{/*
PCP-27711: the OBSERVABILITY_ENABLED value (the gateway's in-DB recording of traces and metrics) a configured
value resolves to. Absent, null, "" or "auto" (any case, trimmed) is the "follow otel" sentinel and resolves to
"true" / "false" from global.otel.enabled, read with the same dig and default as the FULL gateway's OTEL block
(charts/mcp-stack/templates/deployment-mcpgateway.yaml). That is exactly what both modes ran while they
hard-coded "true" under global.otel.enabled, so a sentinel keeps an install's old behaviour. Anything else is
returned as written (the gateway parses it). The gateway never receives the sentinel itself: pydantic rejects ""
and "auto" for its bool field.
Called with (dict "value" <configured value or nil> "global" <global map>). Used by lite-deployment.yaml and the
shared gateway-config-configmap.yaml. ONE null rule for every caller: a null value is UNSET. The callers pass the
shared value only when it is non-null (the gateway-cfg map renders no key for a null one, lite and NOTES fall
through to the per-mode map), so nil reaches this helper only as "nothing configured anywhere" and follows otel. KEEP IN SYNC with the duplicated expression in
charts/mcp-stack/templates/configmap-gateway.yaml: the sub-chart also renders standalone, where no parent
template exists to include.
*/}}
{{- define "tp-mcp-gateway.observabilityEnabled" -}}
{{- $v := .value -}}
{{- if or (kindIs "invalid" $v) (has (lower (trim (toString $v))) (list "" "auto")) -}}
{{- if dig "otel" "enabled" false (.global | default dict) -}}true{{- else -}}false{{- end -}}
{{- else -}}
{{- toString $v -}}
{{- end -}}
{{- end }}

{{/*
PCP-28396: "true" when the named waiver global.tpMcpGateway.auth.vsOpenOverridesGlobalAuth is on, else "false".
Accepts true / false / "true" / "false" (and null or absent, read as false); anything else refuses to render,
because a value such as "yes" would otherwise be silently off here while it reads as on to a person.
Called with the global map. KEEP IN SYNC with the toString == "true" test behind the checksum/vs-open-waiver
annotation in charts/mcp-stack/templates/deployment-mcpgateway.yaml (the sub-chart also renders standalone, so it
cannot include this); this helper fails the render before that test could disagree.
*/}}
{{- define "tp-mcp-gateway.vsOpenWaiverNamed" -}}
{{- $v := dig "tpMcpGateway" "auth" "vsOpenOverridesGlobalAuth" false (. | default dict) -}}
{{- if kindIs "invalid" $v -}}{{- $v = false -}}{{- end -}}
{{- if not (has (toString $v) (list "true" "false")) -}}
{{- fail (printf "global.tpMcpGateway.auth.vsOpenOverridesGlobalAuth must be true or false, got %q (%s). true lets every open Virtual Server serve callers without a token (PCP-28396)." (toString $v) (kindOf $v)) -}}
{{- end -}}
{{- toString $v -}}
{{- end }}

{{/*
PCP-28396: "true" when the value is what the gateway's pydantic settings read as true: any of true/1/yes/on/t/y,
any letter case, surrounding whitespace trimmed (toString first, so a YAML bool or int is read as written), else
"false". The ONE copy of that test in this chart; every caller compares the result with eq ... "true". The vendored
mcp-stack sub-chart's own templates keep their strict (toString x) == "true" checks: those are not this test.
*/}}
{{- define "tp-mcp-gateway.pydanticTrue" -}}
{{- if has (lower (trim (toString .))) (list "true" "1" "yes" "on" "t" "y") -}}true{{- else -}}false{{- end -}}
{{- end }}

{{/*
PCP-28396: the EFFECTIVE shared gateway map: global.tpMcpGateway.config plus MCP_VS_OPEN_OVERRIDES_GLOBAL_AUTH: "true"
when the named waiver is on (tp-mcp-gateway.vsOpenWaiverNamed). It changes the DATA only: the FULL ConfigMap's
NAME keeps hashing the raw map (gateway-config-configmap.yaml), because a release upgraded with --reuse-values
replays the old chart's extraEnvFrom expression, which can only compute that hash. A flip of the named value rolls
the FULL pods through the checksum/vs-open-waiver pod annotation instead (charts/mcp-stack deployment-mcpgateway.yaml).

The raw map may already name the key (MCP Hub's Redeploy toggle writes it), in any letter case:
  * a non-null value that is a pydantic true (true/1/yes/on/t/y, any case, trimmed) agrees: nothing is added,
    the raw entry is kept as written;
  * any other non-null value contradicts the named value: the render refuses;
  * null is UNSET (the rule tp-mcp-gateway.observabilityEnabled documents) and the key is added.

Called with (dict "global" <global map> "out" <dict to fill>): fills "out" (a dict is passed by reference), writes
nothing. Consumers: gateway-config-configmap.yaml (FULL data), lite-deployment.yaml (LITE env),
tp-mcp-gateway.vsOpenOverridesGlobalAuthOn (NOTES).
*/}}
{{- define "tp-mcp-gateway.sharedConfigEffectiveInto" -}}
{{- $g := .global | default dict -}}
{{- $raw := dig "tpMcpGateway" "config" dict $g | default dict -}}
{{- $k := "MCP_VS_OPEN_OVERRIDES_GLOBAL_AUTH" -}}
{{- range $rk, $rv := $raw -}}{{- $_ := set $.out $rk $rv -}}{{- end -}}
{{- if eq (include "tp-mcp-gateway.vsOpenWaiverNamed" $g) "true" -}}
{{- $present := false -}}
{{- range $rk, $rv := $raw -}}
{{- if and (eq (upper $rk) $k) (not (kindIs "invalid" $rv)) -}}
{{- if ne (include "tp-mcp-gateway.pydanticTrue" $rv) "true" -}}
{{- fail (printf "global.tpMcpGateway.auth.vsOpenOverridesGlobalAuth=true lets an open Virtual Server serve callers without a token, and global.tpMcpGateway.config.%s=%q turns that off. Choose one: remove %s from global.tpMcpGateway.config (or set it to \"true\"), or set global.tpMcpGateway.auth.vsOpenOverridesGlobalAuth=false (PCP-28396)." $rk (toString $rv) $rk) -}}
{{- end -}}
{{- $present = true -}}
{{- end -}}
{{- end -}}
{{- if not $present -}}{{- $_ := set $.out $k "true" -}}{{- end -}}
{{- end -}}
{{- end }}

{{/*
PCP-28396: "true" when the gateway would run with MCP_VS_OPEN_OVERRIDES_GLOBAL_AUTH on, from the named value or the
key in global.tpMcpGateway.config (any letter case; a pydantic true, any case), else "false". For NOTES.txt; a key
set only in lite.config or mcp-stack.mcpContextForge.config is not read. Called with the global map.
*/}}
{{- define "tp-mcp-gateway.vsOpenOverridesGlobalAuthOn" -}}
{{- $m := dict -}}
{{- $_ := include "tp-mcp-gateway.sharedConfigEffectiveInto" (dict "global" (. | default dict) "out" $m) -}}
{{- $on := false -}}
{{- range $k, $v := $m -}}
{{- if and (eq (upper $k) "MCP_VS_OPEN_OVERRIDES_GLOBAL_AUTH") (not (kindIs "invalid" $v)) (eq (include "tp-mcp-gateway.pydanticTrue" $v) "true") -}}{{- $on = true -}}{{- end -}}
{{- end -}}
{{- if $on -}}true{{- else -}}false{{- end -}}
{{- end }}

{{/*
PCP-27732: the chart's OWN mcp-stack.mcpContextForge.extraEnvFrom list (values.yaml), as JSON, for
tp-mcp-gateway.fullGatewayExtraEnvFromOpaque to compare against. KEEP IN SYNC with that list, character for
character: the strings are compared BEFORE the sub-chart tpl-renders them. A drift fails toward safety (every
render reads the list as operator-replaced and withholds the FULL OpenShift `<pp>/servers` Route), and
dev/mcp-gateway-render-tests/openshift-full-servers-edge-assert.sh (V1, M) goes red on it.
*/}}
{{- define "tp-mcp-gateway.fullGatewayManagedExtraEnvFrom" -}}
{{- list
      (dict "configMapRef" (dict "name" `{{ .Release.Name }}-oauth` "optional" true))
      (dict "configMapRef" (dict "name" `{{ .Release.Name }}-gateway-cfg-{{ toJson (dig "tpMcpGateway" "config" dict .Values.global) | sha256sum | trunc 8 }}` "optional" true))
    | toJson -}}
{{- end }}

{{/*
PCP-27732: "true" when mcp-stack.mcpContextForge.extraEnvFrom is neither empty nor exactly the chart's own list
(tp-mcp-gateway.fullGatewayManagedExtraEnvFrom), else "false". The list is operator-replaceable (a list value
replaces, it never merges), ORDERED and last-wins, and a render cannot read what an operator-named ConfigMap or
Secret holds: any key it might carry is then unknowable here (tp-mcp-gateway.fullGatewayEnvValue answers
"<unresolvable>" for it unless an explicit extraEnv literal outranks it).
Called with (dict "global" <global map> "ms" <mcp-stack values map>): the parent passes
(index .Values "mcp-stack"), the sub-chart (dict "mcpContextForge" .Values.mcpContextForge) (its .Values is not a plain
map); one definition for both.
*/}}
{{- define "tp-mcp-gateway.fullGatewayExtraEnvFromOpaque" -}}
{{- $l := dig "mcpContextForge" "extraEnvFrom" list (.ms | default dict) | default list -}}
{{- if and $l (ne (toJson $l) (include "tp-mcp-gateway.fullGatewayManagedExtraEnvFrom" .)) -}}true{{- else -}}false{{- end -}}
{{- end }}

{{/*
PCP-27732: the value a FULL gateway pod's env ends up with for one key, resolved in the order the pod applies it
(charts/mcp-stack/templates/deployment-mcpgateway.yaml). envFrom, last-wins: the sub-chart's Secret
(mcp-stack.mcpContextForge.secret, mounted first), its <rel>-mcp-stack-gateway-config (.config), then
mcp-stack.mcpContextForge.extraEnvFrom. When that list is the chart's own, it is <rel>-oauth (passed in as "oauth":
only the parent can compute it, and it never carries an auth key, oauth-configmap.yaml) and then
<rel>-gateway-cfg-<sha8> (global.tpMcpGateway.config, mounted LAST); when it is empty, nothing; when it is anything
else (tp-mcp-gateway.fullGatewayExtraEnvFromOpaque) the envFrom value is "<unresolvable>". Then an explicit
mcp-stack.mcpContextForge.extraEnv entry (the last of that name) wins over every envFrom source: a literal value
is read, a valueFrom is "<unresolvable>", and so is a literal containing "$(": kubelet expands $(VAR) in an env value
(`value: $(ADMIN_OPEN)` is whatever ADMIN_OPEN holds), so the text a render sees is not the value the gateway reads.
Same rule as mcp-stack.keysEffective (contains "$("); the `$$(` escape also contains it and is treated the same,
conservatively. "<unset>" when no source names the key (the application default applies).
Called with (dict "global" <global map> "ms" <mcp-stack values map> "key" "<KEY>" ["oauth" <map>]); one definition
for the parent and the sub-chart (tp-mcp-gateway.fullGatewayExtraEnvFromOpaque says which map each passes).
*/}}
{{- define "tp-mcp-gateway.fullGatewayEnvValue" -}}
{{- $key := .key -}}
{{- $mcf := dig "mcpContextForge" dict (.ms | default dict) | default dict -}}
{{- $layers := list (dig "secret" dict $mcf | default dict) (dig "config" dict $mcf | default dict) -}}
{{- $opaque := eq (include "tp-mcp-gateway.fullGatewayExtraEnvFromOpaque" .) "true" -}}
{{- if and (not $opaque) (dig "extraEnvFrom" list $mcf | default list) -}}
{{- $layers = append $layers (.oauth | default dict) -}}
{{- $layers = append $layers (dig "tpMcpGateway" "config" dict (.global | default dict) | default dict) -}}
{{- end -}}
{{- $out := "<unset>" -}}
{{- /* A null map value is the key REMOVED (`--set k=null`, a values-file `k: null`): Helm 4 deletes it from the coalesced
       values, Helm 3 (<= 3.19, measured) keeps it as nil in the map. Skipping nil gives both the same answer, the one the
       sub-chart's own ConfigMap/Secret means, instead of reading nil as "" (open) on Helm 3 only. */ -}}
{{- range $src := $layers -}}
{{- if and (kindIs "map" $src) (hasKey $src $key) (not (kindIs "invalid" (get $src $key))) -}}{{- $out = toString (get $src $key) -}}{{- end -}}
{{- end -}}
{{- if $opaque -}}{{- $out = "<unresolvable>" -}}{{- end -}}
{{- range $e := (dig "extraEnv" list $mcf | default list) -}}
{{- if and (kindIs "map" $e) (eq (toString (get $e "name")) $key) -}}
{{- if hasKey $e "value" -}}{{- $v := get $e "value" -}}{{- $out = ternary "" (toString $v) (kindIs "invalid" $v) -}}{{- if contains "$(" $out -}}{{- $out = "<unresolvable>" -}}{{- end -}}{{- else -}}{{- $out = "<unresolvable>" -}}{{- end -}}
{{- end -}}
{{- end -}}
{{- /* The FINAL value, from any layer: a ConfigMap/Secret value is read by envFrom unexpanded, but while the edge is open the
       resolved value is also pinned as an explicit env entry (tp-mcp-gateway.openshiftFullServersPinnedAuthEnv), where
       kubelet DOES expand $(VAR). So `$(` anywhere in the resolved text is "<unresolvable>", not just in an extraEnv literal. */ -}}
{{- if contains "$(" $out -}}{{- $out = "<unresolvable>" -}}{{- end -}}
{{- $out -}}
{{- end }}

{{/*
PCP-27732: "true" when the FULL gateway's MCP transports would take a caller WITHOUT a Bearer token, else
"false". The `<pp>/servers` Route publishes those transports to the internet, and the ext-public listener only
filters PATHS: the token check is the gateway's (MCP_REQUIRE_AUTH; with AUTH_REQUIRED=false plus
ALLOW_UNAUTHENTICATED_ADMIN=true a token-less caller is even the platform admin, mcpgateway/middleware/rbac.py).
The chart's defaults are the safe trio (PCP-27654), but an existing 1.22 FULL release shipped "false" / "false" /
"true" and a `helm upgrade --reuse-values` keeps them, so the edge must check the EFFECTIVE posture, never
assume it. Resolved per key by tp-mcp-gateway.fullGatewayEnvValue, then read like the gateway's config.py does:
MCP_REQUIRE_AUTH unset inherits AUTH_REQUIRED, and both default to true; ALLOW_UNAUTHENTICATED_ADMIN defaults
to false; a pydantic true is any of true/1/yes/on/t/y, any case. ANY of the three "<unresolvable>" (an extraEnv
valueFrom or $(VAR) literal, or an operator-replaced extraEnvFrom list that no extraEnv literal outranks) counts as open: a render
that cannot prove the token check must not publish the endpoint. So an operator with their own extraEnvFrom
publishes it by setting all three as literal mcp-stack.mcpContextForge.extraEnv entries.
Called with (dict "global" <global map> "ms" <mcp-stack values map>), from the parent AND the sub-chart.
*/}}
{{- define "tp-mcp-gateway.openshiftFullServersAuthOpen" -}}
{{- $req := include "tp-mcp-gateway.fullGatewayEnvValue" (dict "global" .global "ms" .ms "key" "MCP_REQUIRE_AUTH") -}}
{{- $auth := include "tp-mcp-gateway.fullGatewayEnvValue" (dict "global" .global "ms" .ms "key" "AUTH_REQUIRED") -}}
{{- $adm := include "tp-mcp-gateway.fullGatewayEnvValue" (dict "global" .global "ms" .ms "key" "ALLOW_UNAUTHENTICATED_ADMIN") -}}
{{- $eff := ternary $auth $req (eq $req "<unset>") -}}
{{- $reqOn := or (eq $eff "<unset>") (eq (include "tp-mcp-gateway.pydanticTrue" $eff) "true") -}}
{{- $admOn := eq (include "tp-mcp-gateway.pydanticTrue" $adm) "true" -}}
{{- if or (has "<unresolvable>" (list $req $auth $adm)) (not $reqOn) $admOn -}}true{{- else -}}false{{- end -}}
{{- end }}

{{/*
PCP-27732: "true" when a FULL gateway's tp-mcp-gateway-proxy opens its filtered `ext-public` listener, else
"false". THE single gate for the enforcement half: the mcp-stack sub-chart includes this same template (through
mcp-stack.openshiftFullServersEdge) for the containerPort, the TIBCO_PROXY_EXT_PUBLIC_PORT env, the envFrom of
<release>-proxy-ext-public and the Service port; the parent includes it for that ConfigMap and, through
tp-mcp-gateway.openshiftFullServersRoute (a strict SUBSET of this gate), for the `<pp>/servers` Route. So a
Route can never render without the listener and the allowlist behind it.

All four must hold:
  * global.cp.resources.ingress.ingressController is openshiftRouter (tp-mcp-gateway.canonicalIngressController:
    any spelling, never a raw compare; ingress-controller-case-assert.sh (A));
  * the proxy fronts the pod: global tibcoProxy.enabled OR discovery.enabled, the mcp-stack $proxyFronts
    expression (deployment-mcpgateway.yaml) and tp-mcp-gateway.publicRouteTargetPort's FULL branch. With both off
    the Route would reach the raw gateway on :4444 with no filter at all;
  * extAllowlist is not "off";
  * the gateway's effective auth posture requires a token (tp-mcp-gateway.openshiftFullServersAuthOpen).
The last one is here, on the LISTENER and not only on the Route, for the rollout window: the Service resolves the
named targetPort per pod, so only pods that declare the `ext-public` containerPort are endpoints of the Route.
A pod rendered while the posture was open never declares it, so when the posture is repaired and the Route
appears, the old open pods are never reached through it; only the new pods, rendered with the secure posture, are.
Called with (dict "global" <global map> "ms" <mcp-stack values map>): the parent passes (index .Values
"mcp-stack"), the sub-chart (dict "mcpContextForge" .Values.mcpContextForge) (Helm coalesces the sub-chart's defaults
into both, so they agree).
Lite is not this gate's business; the parent's callers exclude it.
*/}}
{{- define "tp-mcp-gateway.openshiftFullServersEdge" -}}
{{- $g := .global | default dict -}}
{{- $mode := include "tp-mcp-gateway.extAllowlist" $g -}}
{{- $ctl := include "tp-mcp-gateway.canonicalIngressController" (dig "cp" "resources" "ingress" "ingressController" "" $g) -}}
{{- $fronts := or (dig "tpMcpGateway" "tibcoProxy" "enabled" false $g) (dig "tpMcpGateway" "discovery" "enabled" true $g) -}}
{{- if and (eq $ctl "openshiftRouter") $fronts (eq $mode "auto") (ne (include "tp-mcp-gateway.openshiftFullServersAuthOpen" (dict "global" $g "ms" .ms)) "true") -}}true{{- else -}}false{{- end -}}
{{- end }}

{{/*
PCP-27732: while the ext-public edge is open, the auth trio PINNED as explicit env entries on the gateway container,
as a JSON object (key -> value), else "{}". Why: the posture that opened the edge may come from
global.tpMcpGateway.config, i.e. the OPTIONAL, content-addressed <release>-gateway-cfg-<sha8> ConfigMap. A later
upgrade deletes that ConfigMap, and a pod of the outgoing ReplicaSet recreated mid-rollout still declares
`ext-public` but boots with the open fallback (gateway-config-configmap.yaml, THE MIGRATION JOB AND THE PRE-HOOK
WINDOW). An explicit env entry outranks every envFrom source and lives in the pod template itself, so a pod that
declares ext-public can never boot open, whichever ConfigMaps exist.
The values are the RESOLVED ones (tp-mcp-gateway.fullGatewayEnvValue), not a fixed trio, so the gateway runs with
exactly what it ran with before (an operator's MCP_REQUIRE_AUTH=true + AUTH_REQUIRED=false stays that way); an unset
key gets its effective value (MCP_REQUIRE_AUTH inherits AUTH_REQUIRED, both default "true"; ADMIN "false"). The edge
is only open when none of the three is "<unresolvable>". A key the operator already names in
mcp-stack.mcpContextForge.extraEnv is SKIPPED: that entry is a literal (else the edge would be closed) and already
wins over envFrom, and a second entry of one name is a duplicate list key, which server-side apply (Helm 4) rejects.
Same call shape as tp-mcp-gateway.openshiftFullServersEdge.
*/}}
{{- define "tp-mcp-gateway.openshiftFullServersPinnedAuthEnv" -}}
{{- $pin := dict -}}
{{- if eq (include "tp-mcp-gateway.openshiftFullServersEdge" (dict "global" .global "ms" .ms)) "true" -}}
{{- $req := include "tp-mcp-gateway.fullGatewayEnvValue" (dict "global" .global "ms" .ms "key" "MCP_REQUIRE_AUTH") -}}
{{- $auth := include "tp-mcp-gateway.fullGatewayEnvValue" (dict "global" .global "ms" .ms "key" "AUTH_REQUIRED") -}}
{{- $adm := include "tp-mcp-gateway.fullGatewayEnvValue" (dict "global" .global "ms" .ms "key" "ALLOW_UNAUTHENTICATED_ADMIN") -}}
{{- $authEff := ternary "true" $auth (eq $auth "<unset>") -}}
{{- $want := dict "MCP_REQUIRE_AUTH" (ternary $authEff $req (eq $req "<unset>")) "AUTH_REQUIRED" $authEff "ALLOW_UNAUTHENTICATED_ADMIN" (ternary "false" $adm (eq $adm "<unset>")) -}}
{{- $named := dict -}}
{{- range $e := (dig "mcpContextForge" "extraEnv" list (.ms | default dict) | default list) -}}
{{- if kindIs "map" $e -}}{{- $_ := set $named (toString (get $e "name")) true -}}{{- end -}}
{{- end -}}
{{- range $k, $v := $want -}}
{{- if not (hasKey $named $k) -}}{{- $_ := set $pin $k $v -}}{{- end -}}
{{- end -}}
{{- end -}}
{{- $pin | toJson -}}
{{- end }}

{{/*
PCP-27732: a fingerprint of what the ext-public edge was rendered from, for the gateway pod template's
checksum/public-servers-edge annotation (deployment-mcpgateway.yaml): the edge flag, the three EFFECTIVE auth
keys and the env entries pinned from them (tp-mcp-gateway.openshiftFullServersPinnedAuthEnv). Some of them reach
the pod from fixed-name sources (the sub-chart's gateway ConfigMap and Secret) that update in place without rolling
it, so a posture change that keeps the edge on still rolls the pods and none keeps serving the Route on the env it
booted with. Same call shape as tp-mcp-gateway.openshiftFullServersEdge.
*/}}
{{- define "tp-mcp-gateway.openshiftFullServersEdgeFingerprint" -}}
{{- $a := dict "global" .global "ms" .ms -}}
{{- printf "edge=%s;MCP_REQUIRE_AUTH=%s;AUTH_REQUIRED=%s;ALLOW_UNAUTHENTICATED_ADMIN=%s;pinned=%s"
      (include "tp-mcp-gateway.openshiftFullServersEdge" $a)
      (include "tp-mcp-gateway.fullGatewayEnvValue" (dict "global" .global "ms" .ms "key" "MCP_REQUIRE_AUTH"))
      (include "tp-mcp-gateway.fullGatewayEnvValue" (dict "global" .global "ms" .ms "key" "AUTH_REQUIRED"))
      (include "tp-mcp-gateway.fullGatewayEnvValue" (dict "global" .global "ms" .ms "key" "ALLOW_UNAUTHENTICATED_ADMIN"))
      (include "tp-mcp-gateway.openshiftFullServersPinnedAuthEnv" $a) -}}
{{- end }}

{{/*
PCP-27732: the APP_ROOT_PATH a FULL gateway pod actually runs with, by tp-mcp-gateway.fullGatewayEnvValue: the
sub-chart's always-pinned config value, then <release>-oauth (publicApi.pathPrefix, whenever that ConfigMap renders:
oauth-configmap.yaml's own condition), then global.tpMcpGateway.config (mounted LAST), then an explicit
mcp-stack.mcpContextForge.extraEnv entry, which beats them all. "<unresolvable>" for an extraEnv valueFrom or an
operator-replaced extraEnvFrom list. Parent-only (it needs publicApi.pathPrefix, which the sub-chart cannot see).
*/}}
{{- define "tp-mcp-gateway.fullGatewayAppRootPath" -}}
{{- $pp := include "tp-mcp-gateway.pathPrefix" . -}}
{{- $oauth := dict -}}
{{- if or (include "tp-mcp-gateway.appDomain" .) $pp -}}{{- $_ := set $oauth "APP_ROOT_PATH" $pp -}}{{- end -}}
{{- include "tp-mcp-gateway.fullGatewayEnvValue" (dict "global" (.Values.global | default dict) "ms" (index .Values "mcp-stack" | default dict) "key" "APP_ROOT_PATH" "oauth" $oauth) -}}
{{- end }}

{{/*
PCP-27732: "true" when the FULL gateway's effective APP_ROOT_PATH (tp-mcp-gateway.fullGatewayAppRootPath) names
another mount point than publicApi.pathPrefix, or cannot be resolved at render time. The gateway then serves
/servers under a path the `<pp>/servers` Route and the proxy allowlist (both built from pathPrefix) do not name.
Not a render failure: existing installs carrying such an override keep rendering; the FULL servers Route is just
not published, and NOTES.txt says why. Slashes are trimmed on both sides ("/a/" and "a" are one mount point);
"<unset>" is the application default "". Parent-only, so it gates the Route and not the listener: the listener
stays open (an unpublished filter is harmless), and the Route gate stays a subset of the edge gate.
*/}}
{{- define "tp-mcp-gateway.openshiftFullServersAppRootDrift" -}}
{{- $a := include "tp-mcp-gateway.fullGatewayAppRootPath" . -}}
{{- $p := include "tp-mcp-gateway.pathPrefix" . | trimAll "/" -}}
{{- if eq $a "<unresolvable>" -}}true
{{- else if ne (ternary "" $a (eq $a "<unset>") | trimAll "/") $p -}}true
{{- else -}}false{{- end -}}
{{- end }}

{{/*
PCP-27732: "true" when templates/route-openshift-public.yaml renders the FULL gateway's `<pp>/servers` Route
(targetPort `ext-public`). A strict SUBSET of tp-mcp-gateway.openshiftFullServersEdge (which already requires the
secure auth posture): not lite, the full mcp-stack enabled, the edge on, and no APP_ROOT_PATH drift. Like an open
posture, drift withholds the Route rather than failing the render (NOTES.txt says why).
dev/mcp-gateway-render-tests/openshift-full-servers-edge-assert.sh pins "Route => listener + allowlist" over the
whole matrix.
*/}}
{{- define "tp-mcp-gateway.openshiftFullServersRoute" -}}
{{- $ms := index .Values "mcp-stack" | default dict -}}
{{- if and (not .Values.lite.enabled) (dig "enabled" false $ms) (eq (include "tp-mcp-gateway.openshiftFullServersEdge" (dict "global" (.Values.global | default dict) "ms" $ms)) "true") (ne (include "tp-mcp-gateway.openshiftFullServersAppRootDrift" .) "true") -}}true{{- else -}}false{{- end -}}
{{- end }}

{{/*
PCP-26618: the ingressController values that have a PUBLIC template here, space-separated. Each one
must appear in exactly one template's gate: ingress-haproxy-public.yaml, ingress-nginx.yaml,
ingress-traefik.yaml, route-openshift-public.yaml.
*/}}
{{- define "tp-mcp-gateway.publicIngressControllers" -}}haProxy nginx traefik openshiftRouter{{- end }}

{{/*
PCP-26618: values the Control Plane OFFERS for this key that have NO public template here yet. They
render no public entry point — exactly what they rendered before — and are accepted rather than
failed, because failing the render would also take down the private CP->DP route that works for them
today. Each entry is a tracked defect, not a decision: kong -> PCP-26720, alb -> PCP-28255.
The Control Plane's INGRESS resource offers nginx, kong, traefik, openshiftRouter and haProxy
(tp-cp-user-subscriptions testdata/scripts/postgres/tscutd/sql/21-up.sql). alb (AWS Load Balancer
Controller) is handled by the BW / SB capability charts since #11851 (BWCE-12028); until it is listed
here an ALB Data Plane fails this chart's render outright.
*/}}
{{- define "tp-mcp-gateway.publicEdgeGapControllers" -}}kong alb{{- end }}

{{/*
PCP-26618 (pm ruling of 2026-10-21): the ONE place an ingressController value is matched. It serves both
selectors: global.cp.resources.ingress for the public edge, and global.cp.routeResources.ingress for the
private CP->DP route. Every controller gate in this chart compares this helper's result, never the raw value.

It returns the canonical spelling of a known controller, matched CASE-INSENSITIVELY. Any other value is
returned unchanged: an empty value stays empty, and an unknown one stays exactly as given, so the guard below
names what the operator wrote. Matching ignores case because the Control Plane's control-tower registration API
validates the controller case-insensitively but stores the raw spelling (tp-cp-web-server
cp/web-server/routes/cli/api.js:589 vs :2300), and its API schema lists capitalised values ("OpenshiftRouter").
An exact match would give such a Data Plane no public edge, which is the PCP-26618 defect again, or a failed
render. dev/mcp-gateway-render-tests/ingress-controller-case-assert.sh pins two things: every spelling renders
byte-for-byte what the canonical one renders, and no gate compares the raw key.

Usage: include "tp-mcp-gateway.canonicalIngressController" <raw value>
*/}}
{{- define "tp-mcp-gateway.canonicalIngressController" -}}
{{- $raw := toString (. | default "") -}}
{{- $out := $raw -}}
{{- range splitList " " (printf "%s %s" (include "tp-mcp-gateway.publicIngressControllers" $) (include "tp-mcp-gateway.publicEdgeGapControllers" $)) -}}
{{- if eq (lower .) (lower $raw) -}}{{- $out = . -}}{{- end -}}
{{- end -}}
{{- $out -}}
{{- end }}

{{/*
PCP-26618: a non-empty global.cp.resources.ingress.ingressController that is neither handled by a
public template nor a tracked gap fails the render BY NAME. Matching ignores case
(tp-mcp-gateway.canonicalIngressController); the message quotes the value as given.

Before this guard any unhandled value rendered nothing: no public object, no error, no warning. That
is how openshiftRouter shipped — the gateway showed ONLINE (the Hub reaches it over the private CP->DP
route) while every public URL answered the router's 503. An EMPTY value is not refused: no controller
selected means no public Ingress-family edge, by design (Gateway API is the independent selector).
dev/mcp-gateway-render-tests/public-edge-controller-coverage-assert.sh checks every value the Control
Plane offers and every value a sibling chart handles, so the next controller cannot ship silently.
*/}}
{{- define "tp-mcp-gateway.assertPublicEdgeController" -}}
{{- $raw := ((((.Values.global).cp).resources).ingress).ingressController | default "" -}}
{{- $ctrl := include "tp-mcp-gateway.canonicalIngressController" $raw -}}
{{- $public := splitList " " (include "tp-mcp-gateway.publicIngressControllers" .) -}}
{{- $gaps := splitList " " (include "tp-mcp-gateway.publicEdgeGapControllers" .) -}}
{{- if and $ctrl (not (has $ctrl $public)) (not (has $ctrl $gaps)) -}}
{{- fail (printf "global.cp.resources.ingress.ingressController %q is not an ingress controller this chart knows (public route templates: %s; accepted without one: %s; matched case-insensitively). An unknown value would render no public entry point at all while the gateway still reports ONLINE, so the chart refuses to guess (PCP-26618)." $raw (join ", " $public) (join ", " $gaps)) -}}
{{- end -}}
{{- end }}

{{/*
PCP-24954 / PCP-28255: the PRIVATE CP->DP route selector, global.cp.routeResources.ingress.ingressController,
must not be alb unless a Gateway API controller carries the private route instead.

alb is accepted on the PUBLIC selector as a tracked gap (tp-mcp-gateway.publicEdgeGapControllers), but
private-route.yaml has no alb template either, and haproxy-ingress.yaml switches the bundled route off for
any non-empty private selector. So an ALB Data Plane that sets BOTH selectors to alb would render cleanly
with no public edge AND no private route: the Hub could not reach the gateway at all, and nothing would say
so. Before alb was accepted on the public side, that render failed by name; this keeps it failing. A Data
Plane with the public selector on alb and the private one empty (the bundled route) or on a controller with
a private template still renders. Only alb is refused here: other private values without a template
(kong, anything unknown) render no private route today, which predates this and is tracked on PCP-28255.
Runs only where the private routes do (haproxy.enabled). Matched case-insensitively.
*/}}
{{- define "tp-mcp-gateway.assertPrivateRouteController" -}}
{{- if .Values.haproxy.enabled -}}
{{- $rr := (((.Values.global).cp).routeResources) | default dict -}}
{{- $raw := (dig "ingress" "ingressController" "" $rr) | toString -}}
{{- $ctrl := include "tp-mcp-gateway.canonicalIngressController" $raw -}}
{{- if and (eq $ctrl "alb") (empty (dig "gatewayapi" "gatewayAPIControllerName" "" $rr)) -}}
{{- fail (printf "global.cp.routeResources.ingress.ingressController %q has no private CP->DP route template in this chart, and a non-empty value switches the bundled route off, so the Hub could not reach the gateway at all. Leave it empty (bundled HAProxy route), use haProxy, nginx, traefik or openshiftRouter, or set global.cp.routeResources.gatewayapi.gatewayAPIControllerName (PCP-28255)." $raw) -}}
{{- end -}}
{{- end -}}
{{- end }}

{{/*
PCP-25655: does a PRIVATE CP->DP routing object share its proxy with THIS chart's PUBLIC edge?
Returns "shared", "possible" or "not-detected". Used for the platform.tibco.com/private-route-exposure
label on every object private-route.yaml emits, the warning annotation, and the NOTES warning.

Why it matters. The private route carries the WHOLE gateway surface by design (the Hub's admin and
sync calls go through it) and lands on the cp-internal port. Every supported proxy selects a route by
the Host header, not by the address the request arrived on, so when both routes live in one
externally reachable proxy, a client that reaches the public edge and sends the private route's Host
gets that surface. Measured once, on a haproxytech controller (PCP-25655, dev/plan/PCP-25655-plan.md):
/servers, /tools and /admin/servers answered 200 with real data, without credentials.

Decided per selector, from values alone (a render cannot see the running proxy):
  ingress  private Ingress variant (haProxy / nginx / traefik) AND a public Ingress edge selected:
             same non-empty class            -> shared
             BOTH classes empty              -> shared   (both fall to the cluster's default class)
             exactly ONE class empty         -> possible (the empty side takes the default class,
                                                          which may be the other side's class)
             two different non-empty classes -> not-detected
           both selectors openshiftRouter    -> shared   (one cluster router unless sharded, which a
                                                          render cannot see: the conservative answer)
           one side openshiftRouter, the other an Ingress variant: the default router also serves
           plain Ingresses (ingress-to-route), so class openshift-default -> shared, an empty
           class -> possible, any other class -> not-detected
  gwapi    both Gateway API selectors set and attached to the SAME Gateway -> shared. Namespaces are
           compared as the API resolves them: an empty gatewayNamespace means the HTTPRoute's own
           namespace (the public HTTPRoute is in the release namespace; the private one in
           .Values.namespace, defaulting to the same).
"not-detected" is NOT proof of isolation. The chart compares selector VALUES; it cannot see that
two classes are served by one controller, that the private class also serves another capability's
public Ingress, or that an Ingress and a Gateway are implemented by the same proxy.
dev/verify-private-route-exposure-live.sh is the proof.

A shared combination is LEGAL and ordinary, so this never fails the render: it only reports.

Deliberately NOT treated as a mitigation: a source-IP allow-list annotation in
routeResources.ingress.annotations. Measured (PCP-25655): NodePort/LoadBalancer SNAT presents
external traffic with an in-cluster source address, the route's own src-ip-header lets a forged
X-Real-IP header choose the address the allow-list checks, and the real CP->DP hop is a pod IP that
changes on restart.

The bundled default route (haproxy-ingress.yaml) is not classified: its class is
tibco-dp-<dataplaneId>, served by the in-cluster cpdpproxy controller behind the CP->DP tunnel, and
its render is kept byte-identical for the base-parity asserts.

Usage: include "tp-mcp-gateway.privateRouteExposure" (dict "ctx" $ "selector" "ingress"|"gwapi")
*/}}
{{- define "tp-mcp-gateway.privateRouteExposure" -}}
{{- $cp := ((.ctx.Values.global).cp) | default dict -}}
{{- $verdict := "not-detected" -}}
{{- if eq .selector "gwapi" -}}
{{-   $pubGw := (dig "resources" "gatewayapi" dict $cp) -}}
{{-   $privGw := (dig "routeResources" "gatewayapi" dict $cp) -}}
{{-   if and (not (empty $pubGw.gatewayAPIControllerName)) (not (empty $privGw.gatewayAPIControllerName)) -}}
{{-     $pubNs := toString ($pubGw.gatewayNamespace | default .ctx.Release.Namespace) -}}
{{-     $privNs := toString ($privGw.gatewayNamespace | default (.ctx.Values.namespace | default .ctx.Release.Namespace)) -}}
{{-     if and (eq (toString ($pubGw.gatewayName | default "")) (toString ($privGw.gatewayName | default ""))) (eq $pubNs $privNs) -}}
{{-       $verdict = "shared" -}}
{{-     end -}}
{{-   end -}}
{{- else -}}
{{-   $pubIng := (dig "resources" "ingress" dict $cp) -}}
{{-   $privIng := (dig "routeResources" "ingress" dict $cp) -}}
{{-   $pubCtrl := include "tp-mcp-gateway.canonicalIngressController" $pubIng.ingressController -}}
{{-   $privCtrl := include "tp-mcp-gateway.canonicalIngressController" $privIng.ingressController -}}
{{-   $ingressFamily := list "haProxy" "nginx" "traefik" -}}
{{-   if and (has $pubCtrl $ingressFamily) (has $privCtrl $ingressFamily) -}}
{{-     $pubClass := toString ($pubIng.ingressClassName | default "") -}}
{{-     $privClass := toString ($privIng.ingressClassName | default "") -}}
{{-     if eq $pubClass $privClass -}}
{{-       $verdict = "shared" -}}
{{-     else if or (not $pubClass) (not $privClass) -}}
{{-       $verdict = "possible" -}}
{{-     end -}}
{{-   else if and (eq $pubCtrl "openshiftRouter") (eq $privCtrl "openshiftRouter") -}}
{{-     $verdict = "shared" -}}
{{-   else if or (and (eq $pubCtrl "openshiftRouter") (has $privCtrl $ingressFamily)) (and (eq $privCtrl "openshiftRouter") (has $pubCtrl $ingressFamily)) -}}
{{- /* The OpenShift default router also serves plain Ingresses through its ingress-to-route
       controller: those with class openshift-default, and those with no class at all. */ -}}
{{-     $ingCls := toString ((ternary $privIng $pubIng (eq $pubCtrl "openshiftRouter")).ingressClassName | default "") -}}
{{-     if eq $ingCls "openshift-default" -}}
{{-       $verdict = "shared" -}}
{{-     else if not $ingCls -}}
{{-       $verdict = "possible" -}}
{{-     end -}}
{{-   end -}}
{{- end -}}
{{- $verdict -}}
{{- end }}

{{/*
PCP-25655: the label + warning stamped on every private routing object (private-route.yaml).
The label answers "where did the chart detect sharing?" from the cluster, without reading the chart
(AC4):  kubectl get ingress -A -l 'platform.tibco.com/private-route-exposure in (shared,possible)'
(and httproute / route where those APIs exist — kubectl errors on a kind the cluster does not serve).
The remedy named in the warning follows the selector: an Ingress class needs its own controller (a
second class on the same controller is not separation), an OpenShift Route a separate router shard,
an HTTPRoute a separate internal Gateway.
private-route.yaml drops platform.tibco.com/private-route-warning from routeResources.ingress.annotations
before merging them, so an operator value cannot duplicate the key or silence the warning.
Usage: include "tp-mcp-gateway.privateRouteExposureLabel" (dict "ctx" $ "selector" ...)  -> one label line
       include "tp-mcp-gateway.privateRouteExposureWarning" (dict "ctx" $ "selector" ...) -> annotation line or ""
*/}}
{{- define "tp-mcp-gateway.privateRouteExposureLabel" -}}
platform.tibco.com/private-route-exposure: {{ include "tp-mcp-gateway.privateRouteExposure" . | quote }}
{{- end }}
{{- define "tp-mcp-gateway.privateRouteExposureWarning" -}}
{{- $v := include "tp-mcp-gateway.privateRouteExposure" . -}}
{{- if or (eq $v "shared") (eq $v "possible") -}}
{{- $privCtrl := include "tp-mcp-gateway.canonicalIngressController" (dig "routeResources" "ingress" "ingressController" "" (((.ctx.Values.global).cp) | default dict)) -}}
{{- $remedy := "put routeResources on its own ingress class served by its own controller that is not externally reachable" -}}
{{- if eq .selector "gwapi" -}}
{{-   $remedy = "attach routeResources to a separate Gateway that is not externally reachable" -}}
{{- else if eq $privCtrl "openshiftRouter" -}}
{{-   $remedy = "serve the private Route from a separate router shard (IngressController with a route or namespace selector) that is not externally reachable" -}}
{{- end -}}
{{- $what := "shares its proxy with the public edge" -}}
{{- if eq $v "possible" -}}{{- $what = "may share its proxy with the public edge (one ingressClassName is empty, so it takes the cluster default)" -}}{{- end -}}
platform.tibco.com/private-route-warning: {{ printf "PCP-25655: this private CP->DP route %s; a client reaching the public edge with this route's Host would get the full gateway surface. Fix: %s." $what $remedy | quote }}
{{- end -}}
{{- end }}

{{/*
Discovery in-pod sub-path (PCP-20569, Option B). The tp-mcp-gateway-proxy sidecar path-routes this
LEADING-SLASH sub-path to the in-pod discovery upstream — injected as DISCOVERY_PATH_PREFIX.
Returns "/<clean-segment>" (single leading slash, no trailing slash). The subPath is fully
normalized via trimAll " /" (any surrounding whitespace AND leading/trailing slashes collapsed);
discovery.subPath defaults to "_discovery". A slash-only/whitespace-only subPath ("/", "//", "  ")
is truthy so `default` skips it, yet trimAll collapses it to "" — re-default when the trimmed result
is empty so a spaced/slash-only subPath can't yield a malformed prefix and discovery never overlaps
the gateway root. discovery.pathPrefix is intentionally NOT read here.
NOTE: discovery.subPath is honored only in LITE mode — full mode hardcodes the literal "/_discovery"
in charts/mcp-stack/templates/deployment-mcpgateway.yaml because a sub-chart cannot read the parent's
discovery.subPath. A non-default subPath is therefore lite-only.
*/}}
{{- define "tp-mcp-gateway.discoverySubPath" -}}
{{- $sub := .Values.discovery.subPath | default "_discovery" | trimAll " /" -}}
{{- if not $sub -}}{{- $sub = "_discovery" -}}{{- end -}}
{{- printf "/%s" $sub -}}
{{- end }}

{{- /*
PCP-20569 / PCP-28208: "the tp-mcp-gateway-proxy sidecar fronts the LITE pod": the proxy is on, or discovery is
on (the proxy path-routes discovery in-pod). While it does, the gateway binds loopback and trusts its loopback
callers as the proxy. "true" or "". One definition, read by templates/lite-deployment.yaml ($proxyFronts),
templates/NOTES.txt and the lite fluent-bit guard below. The FULL twin is computed from the global.tpMcpGateway
flags in charts/mcp-stack/templates/deployment-mcpgateway.yaml (a sub-chart cannot include a parent helper).
*/ -}}
{{- define "tp-mcp-gateway.liteProxyFronts" -}}
{{- if or .Values.tibcoProxy.enabled .Values.discovery.enabled -}}true{{- end -}}
{{- end }}

{{- /*
PCP-28208: NOTES.txt's "cp-internal will answer 503" warning. The proxy's cp-internal listener verifies Control
Plane tokens against this gateway's own data plane and subscription, through cp-proxy in the service-account
namespace (CP_DOMAIN); with any of the three values empty it answers 503 instead. Renders the warning (leading
blank line included) when one is empty, else nothing. The CALLER decides whether a listener exists: lite when
routed and fronted by the proxy, full whenever the proxy fronts the pod.
*/ -}}
{{- define "tp-mcp-gateway.cpInternalIdentityWarning" -}}
{{- $g := .Values.global | default dict -}}
{{- $gaps := list -}}
{{- range $k := list "dataplaneId" "subscriptionId" -}}
{{-   if not (dig "cp" $k "" $g) -}}{{- $gaps = append $gaps (printf "global.cp.%s" $k) -}}{{- end -}}
{{- end -}}
{{- if not (dig "cp" "resources" "serviceaccount" "namespace" "" $g) -}}
{{-   $gaps = append $gaps "global.cp.resources.serviceaccount.namespace" -}}
{{- end -}}
{{- if $gaps }}

⚠  cp-internal will answer 503: {{ join ", " $gaps }} {{ if eq (len $gaps) 1 }}is{{ else }}are{{ end }} empty.
   Signal of record: the proxy's [ERROR] cp-internal: startup line, and the Hub showing
   cp-internal not ready.
{{- end -}}
{{- end }}

{{- /*
PCP-28208: fluent-bit is a container in the gateway pod, so it shares the loopback the gateway trusts as the
proxy. Its OTel output host and port render raw into the [OUTPUT] section of its config, so a host carrying a
line break adds a config line (e.g. `Header X-Authenticated-User ...`), and a loopback host while the proxy
fronts the pod points fluent-bit at the gateway itself. Fail on any whitespace in the host, on a port that is
not an integer 1-65535, and on a loopback host while the proxy fronts the pod. Called by both fluent-bit
ConfigMaps with (dict "otel" <global.tibco.logging.fluentbit.otel> "proxyFronts" <bool>).
KEEP IN SYNC with mcp-stack.fluentbit.assertOutput in charts/mcp-stack/templates/_helpers.tpl.
*/ -}}
{{- define "tp-mcp-gateway.fluentbit.assertOutput" -}}
{{- $otel := .otel | default dict -}}
{{- $host := toString (get $otel "host") -}}
{{- $port := toString (get $otel "port") -}}
{{- if not (regexMatch "^[^\\s]+$" $host) -}}
{{-   fail (printf "global.tibco.logging.fluentbit.otel.host must be one host name or address with no whitespace or line break, got %q" $host) -}}
{{- end -}}
{{- if or (not (regexMatch "^[0-9]{1,5}$" $port)) (lt (atoi $port) 1) (gt (atoi $port) 65535) -}}
{{-   fail (printf "global.tibco.logging.fluentbit.otel.port must be an integer 1-65535, got %q" $port) -}}
{{- end -}}
{{- /* Loopback, best effort (review round 1): brackets dropped and lower-cased, then the names glibc maps to
       loopback (localhost, localhost.localdomain, ip6-localhost, ip6-loopback) and any *.localhost name (RFC 6761;
       systemd-resolved and c-ares resolve it to loopback), an IPv6 zone suffix (%lo) dropped first, any 127.* name or address (also
       refuses 127.0.0.1.nip.io-style names), a bare 0 and 0.0.0.0, and IPv6 literals of all zeros with an optional
       final 1 (::, ::1, 0:0:0:0:0:0:0:1) or an IPv4-mapped loopback (::ffff:127.0.0.1, ::ffff:7f00:1). Separately
       (review round 4), EVERY integer, hex or leading-zero IPv4 spelling inet_aton accepts is refused whatever its
       value (2130706433 and 0x7f000001 and 0177.0.0.1 are loopback, but so would 167772165 = 10.0.0.5 be refused):
       the chart does not decode them, so it cannot tell, and says so in its own message. A DNS name that RESOLVES
       to loopback (a wildcard-DNS service, an /etc/hosts alias) cannot be seen at render time. */ -}}
{{- $lh := regexReplaceAll "%.*$" (lower (trimSuffix "]" (trimPrefix "[" $host))) "" -}}
{{- $loop4 := regexMatch "^((.+\\.)?localhost(\\.localdomain)?\\.?|ip6-localhost|ip6-loopback|127\\..*|0|0\\.0\\.0\\.0)$" $lh -}}
{{- $odd4 := regexMatch "^(0x[0-9a-fx.]*|[0-9]+|0[0-7]*(\\.[0-9]+){1,3})$" $lh -}}
{{- $loop6 := and (contains ":" $lh) (regexMatch "^([0:]*1?|[0:]*:ffff:(127\\..*|7f[0-9a-f]{0,2}:.*))$" $lh) -}}
{{- if and .proxyFronts (or $loop4 $loop6) -}}
{{-   fail (printf "global.tibco.logging.fluentbit.otel.host %q is a loopback address, which the gateway trusts as the tp-mcp-gateway-proxy sidecar while the proxy or discovery fronts the pod. Point it at the Data Plane log collector." $host) -}}
{{- end -}}
{{- if and .proxyFronts $odd4 -}}
{{-   fail (printf "global.tibco.logging.fluentbit.otel.host %q is an integer, hex or leading-zero IPv4 spelling, which the chart refuses whatever its value while the proxy or discovery fronts the pod: it does not decode it, so it cannot rule out loopback, which the gateway trusts as the tp-mcp-gateway-proxy sidecar. Write the address in dotted decimal (such as 10.0.0.5) or use a host name." $host) -}}
{{- end -}}
{{- end }}

{{- /* --------------------------------------------------------------------
     Helper: tp-mcp-gateway.fluentbit.enabled   (PCP-22768)
     Nil-safe walk of .Values.global.tibco.logging.fluentbit.enabled — returns
     the string "true" ONLY when every nesting level exists and `enabled` is
     truthy, else the empty string. Used by the lite-deployment template to gate
     the lite-mode fluentbit sidecar. Mirrors mcp-stack.fluentbit.enabled in the
     vendored sub-chart (which gates full mode). Nil-safe so a --reuse-values
     upgrade dropping the nested block cannot error.
     -------------------------------------------------------------------- */}}
{{- define "tp-mcp-gateway.fluentbit.enabled" -}}
{{- if .Values.global -}}
{{- if .Values.global.tibco -}}
{{- if .Values.global.tibco.logging -}}
{{- if .Values.global.tibco.logging.fluentbit -}}
{{- if .Values.global.tibco.logging.fluentbit.enabled -}}
true
{{- end -}}
{{- end -}}
{{- end -}}
{{- end -}}
{{- end -}}
{{- end -}}

{{- /* --------------------------------------------------------------------
     Helpers: tp-mcp-gateway.image.registry / tp-mcp-gateway.image.repository
     (PCP-23125, HARDENED by PCP-23208)
     Container-registry indirection. Originally copied from
     charts/tp-dp-infra-mcp-server/templates/_helpers.tpl:57-69 and adapted ONLY in
     name — the house pattern shared by every DP-installed capability chart
     (bwprovisioner:83-90, tp-dp-apim:82-89, tp-dp-discovery-service:55-62,
     dp-bw-adapter:84-91, o11y-service:104-111, ...).

     >>> THE OLD INSTRUCTION HERE IS WITHDRAWN (PCP-23208). This banner used to read
         "They are ZERO-LOGIC on purpose ... Do not add a branch, a short-circuit or a
         nil-safe traversal here", on the grounds that nil-safety comes from DECLARING
         global.cp.containerRegistry in this chart's values.yaml (and in
         charts/mcp-stack/values.yaml). Do NOT cite that sentence to reject a nil-safe
         traversal. Declaring the key covers an ABSENT key, and it is what makes the ct
         standalone render nil-safe, but it does NOT cover a key delivered
         PRESENT-AND-NULL. That shape is reachable here: charts/mcp-stack/values.yaml
         re-declares the same global and Helm propagates a sub-chart global back UP, so
         a key an operator deleted is re-materialised as null — and a declared-but-null
         leaf renders a NON-EMPTY PLACEHOLDER, not "": the no-value form from a bare
         traversal, the nil form once toString has touched it, which the sibling chart
         records at its _helpers.tpl:126-128. Either way it survives every emptiness
         test downstream and travels into the composed reference. The two
         defines below therefore carry the parenthesised nil-safe traversal plus a
         default and a trimAll of "/". Do not revert them to the bare chain. <<<

     THIS IS THE SIBLING'S OWN HARDENING, NOT A LOCAL INVENTION. The identical change
     landed in charts/tp-dp-infra-mcp-server under PCP-21918, reaching main as PR
     #10490 — diff against #10490, NOT against that ticket's own cited #10367/#10368,
     which went to feature/PCP-9150 and never merged to main. So tp-mcp-gateway and
     tp-dp-infra-mcp-server are now the two HARDENED copies of the house pattern, and
     the siblings listed above are still unhardened. That divergence is intentional and
     PCP-23128 owns closing it; do not "re-align" this pair backwards to restore
     byte-identity with the unhardened copies.

     HOW THEY ARE USED. Call sites compose the EFFECTIVE repository
     <registry>/<repository>/<bare-name> and pass it to "tp-mcp-gateway.image"
     (PCP-23214) as the `repository` key of the image block, so tag and digest
     still travel through that ONE helper:

         $img := merge (dict "repository" <composed>) .Values.lite.image
         image: include "tp-mcp-gateway.image" $img | quote

     Assembling the `image:` string at the call site instead would silently drop
     the digest — it would still render, still lint and still deploy, back on a
     mutable reference, with nothing reporting it. There is exactly ONE
     image-reference path in this chart and this is not a second one.
     `merge` is destination-wins and MUTATES its first argument, hence the fresh
     `dict` as destination: .Values.* is never the destination and so is never
     mutated into the next render in the same pass.

     THE LEADING SLASH WAS A DEFECT, NOT "the expected shape" (PCP-23208). Every
     in-scope image name in values.yaml is a BARE NAME, and the call sites join the
     three parts with an UNCONDITIONAL "/", so with no registry url injected this used
     to emit

         /tibco-platform-docker-prod/tp-mcp-gateway:TAG

     and this banner used to call that "the expected shape, not a defect" on the grounds
     that the sibling charts emitted it too. That was WRONG, and the wrongness is at the
     kubelet rather than in the YAML: a reference whose first path segment is empty is
     not a parseable OCI reference at all, so the container never reaches a pull
     attempt. It is rejected as InvalidImageName — a TERMINAL pod state with no back-off
     and no retry — rather than the visible, self-healing ImagePullBackOff that a
     parseable reference pointing somewhere wrong produces. Three separate caller-side
     workarounds were written to compensate for it (PCP-24482, PCP-25326, and the
     Hub-rendered install command) before the chart itself was fixed. The empty segments
     are now compacted away in "tp-mcp-gateway.image" below, so an absent or empty url,
     an absent or empty repository, or both, degrade to a SHORTER reference instead of a
     malformed one.

     WHAT THE COMPACTION DELIBERATELY DOES NOT DO: it does not invent a registry. With
     no url injected the reference becomes tibco-platform-docker-prod/<name>:TAG, which
     is parseable and resolves to Docker Hub — wrong, but visibly and retryably wrong.
     The one profile that can never receive an injected url supplies its own default
     instead; see values-standalone.yaml. A render-time `fail` on an empty url was
     considered and REJECTED: ct lint renders this chart, and charts/mcp-stack
     standalone, with their own defaults and no globals at all, so an unconditional fail
     reds the required lint-test check. tp-dp-infra-mcp-server walked the same ground
     and recorded the same rejection at its _helpers.tpl:108-130.

     There is NO global.tibco arm. Every DP chart reads global.cp exclusively; the
     one cp-then-tibco chain in the repo (mcp-hub-webserver/_helpers.tpl) governs
     the PULL SECRET only, and that chart's url/repository helpers read
     global.tibco exclusively because it is a CONTROL-PLANE chart. tp-mcp-gateway
     is Data-Plane-installed, so global.cp is the only correct arm. Pinned by
     dev/mcp-gateway-render-tests/container-registry-assert.sh [3]/[4].

     STYLE MODEL is the fluentbit.enabled twin (this file :181-202 and
     charts/mcp-stack/templates/_helpers.tpl:599-620): the same dashed banner on
     BOTH sides and defines that are byte-identical modulo the name prefix. The
     storageClassName twin is NOT — it uses a different comment delimiter on each
     side and its closing `end` carries the right-trim marker in the sub-chart but
     not here (a full-define diff reports 16c16). That divergence is historical,
     not meaningful; do not reproduce it and do not "fix" it there.

     BANNER HYGIENE: keep template delimiters out of this comment. A stray
     comment-close sequence inside a Go-template comment ends it early, and every
     line after it is then parsed as live template actions. The same rule applies
     INSIDE the defines, for a SECOND reason (PCP-23208): image-digest-assert.sh (G)
     extracts a define body by counting `end` actions on the RAW line BEFORE it strips
     comments, so a comment that QUOTES an end action truncates the extraction, leaves
     the drift check comparing two lines of prose, and still reports "identical" over
     real drift. Keep the PCP-23208 comment inside "tp-mcp-gateway.image" on ONE line
     and free of template delimiters, and re-run image-digest-assert.sh --self-test if
     you ever reflow it.

     >>> KEEP IN SYNC (PCP-23125): the two defines below are BYTE-IDENTICAL apart
         from the name prefix with mcp-stack.image.registry /
         mcp-stack.image.repository in
         charts/tp-mcp-gateway/charts/mcp-stack/templates/_helpers.tpl. A
         subchart-defined template is NOT callable from the parent (see the note
         at :111-133 above), so the pair is duplicated on purpose — same
         discipline as the storageClassName and fluentbit.enabled twins. <<<
     -------------------------------------------------------------------- */}}
{{- define "tp-mcp-gateway.image.registry" }}
  {{- (((.Values.global).cp).containerRegistry).url | default "" | trimAll "/" }}
{{- end -}}

{{- define "tp-mcp-gateway.image.repository" -}}
  {{- (((.Values.global).cp).containerRegistry).repository | default "" | trimAll "/" }}
{{- end -}}

{{- /* --------------------------------------------------------------------
     Helper: tp-mcp-gateway.image.bareRepository   (PCP-23125)
     FAIL-FAST guard on the one input the two zero-logic helpers above cannot
     validate for themselves. Takes an image repository value as its dot and
     echoes it back UNCHANGED — unless it ALREADY carries a registry host, in
     which case the render is aborted with an actionable message.

     THE DEFECT IT CATCHES. Every routed call site prepends the composed prefix
     blindly, so a value that is still fully qualified renders

       /tibco-platform-docker-prod/csgprdusw2reposaas.jfrog.io/tibco-platform-docker-dev/tp-mcp-gateway:TAG

     which lints clean, renders clean, and fails only at pull time on a customer
     Data Plane. Two entirely ordinary actions produce it: a hand override
     (--set lite.image.repository=<a qualified ref> copied from a pre-PCP-23125
     values file, or from a runbook) and — silently, with nothing typed at all —
     `helm upgrade --reuse-values` from any release older than PCP-23125, which
     replays the old qualified value over this chart's new bare default. Aborting
     the render is the only outcome that surfaces the second case.

     WHY A FAIL AND NOT A SHORT-CIRCUIT. Detecting the host and skipping the
     prefix would make the chart quietly honour a PER-IMAGE registry: a second,
     undocumented precedence rule underneath the global one, so two Data Planes
     with the same global.cp.containerRegistry could pull from different
     registries with nothing in the rendered YAML explaining why. The house
     pattern has exactly ONE input; this keeps it that way and says so out loud
     instead. Same idiom, and the same reasoning, as the render-time `fail`s in
     templates/mode-validate.yaml and templates/dialhome-validate.yaml, and as
     the malformed-digest / bare-repository `fail`s in tp-mcp-gateway.image below.

     THE RULE IS DOCKER'S OWN, NOT "contains a slash". A reference's first path
     segment is a REGISTRY only when a second segment follows it AND it carries
     a '.' or a ':' or is exactly `localhost`; otherwise it is part of the name.
     Keeping the rule that narrow is load-bearing twice over:
       - `ibm/mcp-context-forge` (namespaced, no host) still RENDERS, so the
         segment-shape rule that image-provenance-assert.sh and
         container-registry-assert.sh both rest on keeps a reachable mutation
         vector. A guard that swallowed every multi-segment value would leave
         that rule permanently unexercised — one piece of decoration guarding
         another.
       - it cannot fire on the third-party images that deliberately keep their
         public registries (ghcr.io/ibm/fast-time-server,
         ghcr.io/modelcontextprotocol/inspector, the monitoring/testing stacks).
         Those are out of scope here — PCP-23128 owns them — and none of them is
         routed through this helper in the first place, so they are unaffected
         twice over. container-registry-assert.sh [6] renders fast-time-server on
         ghcr.io and must stay green; that is the standing proof.

     Pinned by dev/mcp-gateway-render-tests/container-registry-assert.sh [G].

     >>> DIVERGED ON PURPOSE, AND THE DIVERGENCE IS LOCKED (PCP-23127): this is
         NO LONGER byte-identical to mcp-stack.image.bareRepository in
         charts/tp-mcp-gateway/charts/mcp-stack/templates/_helpers.tpl. That twin
         grew a SECOND rejection — ANY multi-segment value, host or not — because
         only the sub-chart routes an image whose legacy default was namespaced
         (minio/minio, which a `helm upgrade --reuse-values` from a pre-PCP-23127
         release replays). No parent value ever carried a namespace, so THIS
         helper keeps the narrower host-only rule deliberately: do NOT "align"
         them. A namespaced name that still renders HERE is the one live vector
         keeping classify()'s `extra-segments` rule reachable from a real render
         rather than only from an oracle, and the guards assert exactly that —
         container-registry-assert.sh [G] g-namespaced renders
         lite.image.repository=library/tp-mcp-gateway and REQUIRES it to succeed.
         RE-VECTOR THAT CONTROL FIRST if this helper is ever widened, onto
         something neither helper sees (e.g. a global.cp.containerRegistry
         .repository that itself carries a path segment); a control that quietly
         starts asserting a helm FAILURE instead of the shape rule is worse than
         no control at all. Everything ELSE about the pair is still KEEP IN SYNC
         (PCP-23125): a subchart-defined template is not callable from the parent,
         so the duplication stays deliberate. <<<
     -------------------------------------------------------------------- */}}
{{- define "tp-mcp-gateway.image.bareRepository" -}}
{{- $repo := . | default "" | toString -}}
{{- $segments := splitList "/" $repo -}}
{{- $head := first $segments -}}
{{- if and (gt (len $segments) 1) (or (contains "." $head) (contains ":" $head) (eq $head "localhost")) -}}
{{- fail (printf "tp-mcp-gateway.image.bareRepository: the image repository %q already carries a registry host (%q). This chart composes <global.cp.containerRegistry.url>/<global.cp.containerRegistry.repository>/<bare name>, so that host would be prefixed a SECOND time and the pod would ask for a repository no registry can serve. Set this value to the bare name %q and point global.cp.containerRegistry.url / .repository at the registry instead. If you did not set it by hand: a helm upgrade --reuse-values from a release older than PCP-23125 replays the old fully-qualified value, so re-set the key explicitly or upgrade without --reuse-values." $repo $head (last $segments)) -}}
{{- end -}}
{{- $repo -}}
{{- end -}}

{{- /* --------------------------------------------------------------------
     Helper: tp-mcp-gateway.image   (PCP-23089)
     Compose a container image reference from a `{repository, tag, digest}`
     value block. Takes the IMAGE BLOCK ITSELF, not the chart context:

         {{ include "tp-mcp-gateway.image" .Values.lite.image }}

     Four cases, following the upstream Helm convention (cert-manager,
     ingress-nginx):

       tag + digest  ->  repo:1.20.0@sha256:091e...   the shipped shape
       tag only      ->  repo:1.20.0                  today's shape, and what
                                                      a chart whose digest is
                                                      still unset renders
       digest only   ->  repo@sha256:091e...
       neither       ->  render-time failure

     WHY `:tag@digest` AND NOT `@digest` ALONE. A bare digest is a complete and
     correct reference — the runtime resolves content by the digest and ignores
     the tag when both are present — but it erases the version from
     `kubectl get pod -o wide`, from dashboards and from support tickets. The
     tag therefore costs nothing at pull time and buys back readability. The
     DEFAULT pair is written by ONE release-alpha.sh run from ONE build, but
     the EFFECTIVE pair is not: Helm merges values key by key, so an override
     of one half keeps the other half's default, and the digest is what is
     actually enforced. The pair is therefore CHECKED, not assumed consistent:
     the PCP-28528 block below compares it to the pair this chart ships
     ("tp-mcp-gateway.imagePins"), drops an inherited digest (R1) and refuses
     this chart's tag beside a foreign digest (R2).

     WHY THE LAST CASE FAILS. Rendering a bare repository makes the runtime
     resolve `:latest` — a silent floating pull into a customer Data Plane.
     Same class of guard as the empty-tag check in dialhome-validate.yaml.
     A malformed digest fails here too, rather than at pull time on the DP.

     KEEP IN SYNC with "mcp-stack.image" in the vendored sub-chart, which is
     this same helper for full mode. Two copies and not one, because the
     sub-chart is ALSO installed standalone (dev/mcp-gateway-render-tests
     section F) and because a disabled sub-chart's templates are not loaded
     into the parent's render — the same reason lite-deployment.yaml and
     deployment-mcpgateway.yaml already carry paired logic.
     -------------------------------------------------------------------- */}}
{{- define "tp-mcp-gateway.image" -}}
{{- /* PCP-23208: compact away EMPTY path segments so an absent or empty registry url or repository cannot render a leading or doubled slash, which the kubelet rejects as InvalidImageName -- a permanently non-converging pod rather than a retryable pull back-off. Keep this line and this comment BYTE-IDENTICAL in both helper copies. */ -}}
{{- $raw := .repository | default "" | toString -}}
{{- if hasSuffix "/" $raw -}}
{{- fail (printf "tp-mcp-gateway.image: the image NAME is empty (composed repository %q) — compacting it away would silently select the repository path as the image, so refusing to render. Set the image repository value to a bare image name." $raw) -}}
{{- end -}}
{{- $repo := splitList "/" $raw | compact | join "/" -}}
{{- /* NEITHER `default` nor `toString` alone is render-neutral, and the order matters:
       `.tag | default "" | toString` turns a legitimate `tag: 0` or `tag: false` into ""
       (Go treats both as empty), while `toString` first turns an ABSENT key into the
       string "<nil>". Guard the nil case explicitly, then stringify — verified to match
       the pre-helper `{{ .tag }}` output for 0, false, 1.20, "", absent and a plain
       string. An unquoted YAML `tag: 1.20` is a float64, and printf "%s" on one emits
       the Go error verb `%!s(float64=1.2)`, which is why the stringify is needed at all. */ -}}
{{- $tag := "" -}}{{- if not (kindIs "invalid" .tag) -}}{{- $tag = toString .tag -}}{{- end -}}
{{- $digest := "" -}}{{- if not (kindIs "invalid" .digest) -}}{{- $digest = toString .digest -}}{{- end -}}
{{- if and $digest (not (regexMatch "^sha256:[0-9a-f]{64}$" $digest)) -}}
{{- fail (printf "tp-mcp-gateway.image: %s has a malformed digest %q — expected sha256: followed by 64 lowercase hex characters" $repo $digest) -}}
{{- end -}}
{{- /* LOCAL TIBCO MOD (PCP-23215) — re-apply on upstream mcp-stack re-vendor.
       `repo:tag@sha256:…` is the CANONICAL OCI form, so a digest placed in the TAG composes a
       genuinely digest-pinned reference. Without this check that is a silent bypass of every
       digest rule above it: postgres.image.digests can be absent, mcp-stack.postgres.assertImageKeys
       sees no `digest` key and stays quiet, and the manifest still ships a pinned container —
       measured, it produced one manifest with a PINNED :17 backup Job beside an UNPINNED :18 main
       container. Worse on the two-major upgrade path, where a tag of `18@sha256:<pg18>` sends the
       backup Job (which must run PG17 binaries against a PG17 data directory) to PG18 bytes,
       because the runtime obeys the digest and ignores the tag.
       Enforced HERE rather than in values.schema.json deliberately: a schema `pattern` fires
       unconditionally and would abort the whole render over a stray tag belonging to a DISABLED
       database, breaking the "dead config must not fail the render" doctrine that
       container-registry-assert.sh:918-931 already fixed once. Every call site that composes a
       postgres image is inside the enable gate, so this check inherits that scoping for free.
       Gated on a non-empty $tag so the digest-only branch below keeps working.
       Pinned by bundled-image-digest-assert.sh. KEEP THIS BYTE-IDENTICAL TO ITS TWIN —
       image-digest-assert.sh (G) byte-compares the two copies, and it normalises helper NAMES
       but not prose, so the wording here must match the other copy exactly. */ -}}
{{- if and $tag (not (regexMatch "^[A-Za-z0-9_][A-Za-z0-9._-]{0,127}$" $tag)) -}}
{{- fail (printf "tp-mcp-gateway.image: %s has a malformed tag %q — an OCI tag is one character of [A-Za-z0-9_] followed by up to 127 of [A-Za-z0-9._-], so it cannot carry a digest or a registry path. To pin content, put the digest in this image block's own digest key where the chart declares one, beside the tag of that digest's own build or an empty tag (digest-only): a digest beside the tag this chart ships for a different build is refused. Most blocks take a singular `digest`; the bundled PostgreSQL takes the per-major map `postgres.image.digests` because it renders at two majors. Not every image block supports one" $repo $tag) -}}
{{- end -}}
{{- /* LOCAL TIBCO MOD (PCP-28528) — re-apply on upstream mcp-stack re-vendor, together with the sub-chart's
       templates/_image-pins-fallback.tpl.
       A TAG AND A DIGEST FROM DIFFERENT BUILDS. Helm merges values key by key, so an override that sets only
       <x>.image.tag keeps this chart's DEFAULT <x>.image.digest, and the runtime, which resolves by the digest,
       runs the default build under the new tag. The helper cannot see which keys were defaulted (and Helm hides
       values.yaml from .Files), so it compares the effective pair to the pair this chart SHIPS: the generated
       "tp-mcp-gateway.imagePins" define (templates/_image-pins.tpl, written by dev/gen-mcp-gateway-image-pins.sh
       from values.yaml, held equal to it by check-mcp-version-sync.sh CHECK 10). Only when BOTH a tag and a
       digest are set:
         R1  the digest equals ANY shipped first-party digest, beside a tag that is not that pin's tag: the digest
             was inherited. Drop it and render tag-only, the build the caller named. Keyed by DIGEST, so a renamed
             or mirrored repository is caught too.
         R2  the tag equals the tag this chart ships for THIS image (keyed by `base $repo`), beside a digest that
             is not the shipped one: a foreign build under this chart's tag. Refuse, naming the remedy.
       Anything else renders as before: an image with no pin (third-party, or a standalone mcp-stack whose
       fallback define is `{}`), tag-only, digest-only (`tag: ""`), or a matching pair.
       KEEP THIS BYTE-IDENTICAL TO ITS TWIN — image-digest-assert.sh (G) byte-compares the two copies. */ -}}
{{- $pins := fromYaml (include "tp-mcp-gateway.imagePins" dict) -}}
{{- if and $tag $digest -}}
{{- range $pinName, $p := $pins -}}
{{- if and (eq $digest (toString $p.digest)) (ne $tag (toString $p.tag)) -}}{{- $digest = "" -}}{{- end -}}
{{- end -}}
{{- end -}}
{{- $pin := get $pins (base $repo) -}}
{{- if and $pin $tag $digest (eq $tag (toString $pin.tag)) (ne $digest (toString $pin.digest)) -}}
{{- $tagRemedy := "set .tag to the build that digest belongs to, or to \"\" to run digest-only (still pinned)" -}}
{{- if not $pin.digestOnly -}}{{- $tagRemedy = "set .tag to the build that digest belongs to (this image requires a tag, so it cannot run digest-only)" -}}{{- end -}}
{{- fail (printf "tp-mcp-gateway.image: %s has tag %q with digest %s, but this chart ships tag %q as digest %s, so the digest belongs to a different build (a stored value replayed from an older release, or a mirror's digest beside this chart's tag). Refusing to render a reference that names two builds. Make the pair ONE build at the tp-mcp-gateway chart values %s, preferring a remedy that keeps the image pinned: (1) %s; (2) or set .digest to %s, the build this tag ships; (3) only as a last resort, set .digest to \"\" (the tag then runs UNPINNED)" $repo $tag $digest $tag (toString $pin.digest) (join ", " $pin.keys) $tagRemedy (toString $pin.digest)) -}}
{{- end -}}
{{- if and $tag $digest -}}{{- printf "%s:%s@%s" $repo $tag $digest -}}
{{- else if $tag -}}{{- printf "%s:%s" $repo $tag -}}
{{- else if $digest -}}{{- printf "%s@%s" $repo $digest -}}
{{- else -}}
{{- fail (printf "tp-mcp-gateway.image: %s has neither .tag nor .digest — refusing to render a bare repository, which the runtime resolves as :latest" $repo) -}}
{{- end -}}
{{- end -}}

{{/*
PCP-23986 — resolve ONE tp-mcp-gateway-proxy listen port.
Args: dict "root" $ "key" "external"|"cpInternal"|"externalPublic" "default" 8880|8881|8882

Reads global.tpMcpGateway.tibcoProxy.ports.<key>, which is the SINGLE authoritative path:
the mcp-stack sub-chart is vendored upstream and must render standalone, so it cannot
depend on a parent value — global.* is the one place both it and the parent can read. There is deliberately no top-level tibcoProxy.ports mirror —
see "tp-mcp-gateway.tibcoProxy.assertNoTopLevelPorts".

KEEP IN SYNC with "mcp-stack.tibcoProxy.port" in charts/mcp-stack/templates/_helpers.tpl.
*/}}
{{- define "tp-mcp-gateway.tibcoProxy.port" -}}
{{- $ports := dig "tpMcpGateway" "tibcoProxy" "ports" dict (.root.Values.global | default dict) -}}
{{- if not (kindIs "map" $ports) -}}
{{-   fail (printf "global.tpMcpGateway.tibcoProxy.ports must be a map with keys external and cpInternal, got %v (%s)" $ports (kindOf $ports)) -}}
{{- end -}}
{{- /* PCP-27732: externalPublic is the FULL-mode ext-public listener (read by mcp-stack only). */ -}}
{{- $unknown := without (keys $ports) "external" "cpInternal" "externalPublic" -}}
{{- if $unknown -}}
{{-   fail (printf "global.tpMcpGateway.tibcoProxy.ports has unknown key(s) %v — only external, cpInternal and externalPublic are read, so anything else is a silent no-op (PCP-23986)" $unknown) -}}
{{- end -}}
{{- $v := get $ports .key -}}
{{- if or (kindIs "invalid" $v) (eq (trim (toString $v)) "") -}}
{{-   $v = .default -}}
{{- end -}}
{{- $p := int $v -}}
{{- if or (ne (trim (toString $v)) (toString $p)) (lt $p 1) (gt $p 65535) -}}
{{-   fail (printf "global.tpMcpGateway.tibcoProxy.ports.%s=%v is not a valid TCP port (1-65535)" .key $v) -}}
{{- end -}}
{{- $p -}}
{{- end -}}

{{/*
PCP-23986 — reject an unusable port pair. Args: dict "ext" N "cp" N "gw" N
⚠️ In LITE the gateway port is a hardcoded containerPort: 4444 (lite-deployment.yaml) —
.Values.mcpContextForge does NOT exist in the parent chart, and referencing it here renders
"nil pointer evaluating interface {}.containerPort". Callers pass the right comparand.
*/}}
{{- define "tp-mcp-gateway.tibcoProxy.assertPorts" -}}
{{- if eq (int .ext) (int .cp) -}}
{{-   fail (printf "tibcoProxy.ports.external and .cpInternal are both %d; the two listeners need distinct ports" (int .ext)) -}}
{{- end -}}
{{- range $name, $taken := dict "the gateway container" (int .gw) "the discovery sidecar" 8080 "fluentbit" 2020 -}}
{{-   if eq (int $.ext) $taken -}}
{{-     fail (printf "tibcoProxy.ports.external=%d collides with %s on the same pod network namespace" $taken $name) -}}
{{-   end -}}
{{-   if eq (int $.cp) $taken -}}
{{-     fail (printf "tibcoProxy.ports.cpInternal=%d collides with %s on the same pod network namespace" $taken $name) -}}
{{-   end -}}
{{- end -}}
{{- end -}}

{{/*
PCP-23986 — fail on a top-level `tibcoProxy.ports`, which is a SILENT NO-OP.

values.yaml documents the tibcoProxy.enabled <-> global.tpMcpGateway.tibcoProxy.enabled
pairing convention, and values-cp.yaml / values-standalone.yaml both set a top-level
tibcoProxy block — so `--set tibcoProxy.ports.external=9000` is the muscle-memory move and
would be silently ignored. Fail with the correct path instead.

This is NOT the rejected divergence guard: that one compared two DEFAULTED keys and so
misfired on ordinary overrides. This fires only on the PRESENCE of a key the chart never
ships, so a default render can never trip it.
*/}}
{{- define "tp-mcp-gateway.tibcoProxy.assertNoTopLevelPorts" -}}
{{- $tp := .Values.tibcoProxy | default dict -}}
{{- if hasKey $tp "ports" -}}
{{-   fail "tibcoProxy.ports is not read by this chart and would be silently ignored. Set global.tpMcpGateway.tibcoProxy.ports.external / .cpInternal instead (PCP-23986)." -}}
{{- end -}}
{{- end -}}

{{- /* PCP-28208: tp-mcp-gateway.tibcoProxy.assertTrustPathReachable (PCP-23986) is gone with trust mode. It
       refused a top-level trustCPNetwork=false next to a global true in full mode; nothing reads either key now,
       and a leftover value must never fail a render (NOTES.txt prints one "ignored" line instead). */}}

{{/*
PCP-26713 — the proxy-trust defaults. ONE literal per list so the values.yaml defaults, the
templates' fallbacks (for an older release's values carried by --reuse-values) and the guard
below cannot drift. KEEP IN SYNC with the same two literals in
charts/mcp-stack/templates/deployment-mcpgateway.yaml (a sub-chart cannot include a parent helper)
and with the tibco-proxy sidecar's own default (tp-mcp-gateway tibco/cmd/tibco-proxy/clientip.go).
*/}}
{{- define "tp-mcp-gateway.tibcoProxy.defaultTrustedProxies" -}}10.0.0.0/8,172.16.0.0/12,192.168.0.0/16,fc00::/7{{- end -}}
{{- define "tp-mcp-gateway.gateway.defaultTrustedProxies" -}}127.0.0.1,::1{{- end -}}

{{/*
PCP-26713 — the gateway's client IP must not be chosen by the client.

A token's ip_restrictions are checked against the client IP the gateway derives from
X-Forwarded-For, so every hop that is allowed to write that header must be named, never "*":
  * the tp-mcp-gateway-proxy sidecar's own list (TIBCO_PROXY_TRUSTED_PROXIES) — lite:
    tibcoProxy.trustedProxies, full: global.tpMcpGateway.tibcoProxy.trustedProxies. "*" or any
    /0 CIDR makes the sidecar refuse to start, so the render refuses first, with the key named.
    "" is legal (trust nothing: the transport peer is the client IP).
  * TIBCO_PROXY_TRUSTED_HOPS — an integer 0..64 (the sidecar's own bounds).
  * the gateway's list when NO sidecar fronts it (TRUSTED_PROXIES + FORWARDED_ALLOW_IPS) —
    global.tpMcpGateway.gatewayTrustedProxies, both modes. "*" / a /0 CIDR trusts every peer;
    "" is ALSO refused here, because the gateway reads an empty TRUSTED_PROXIES as "*".
  * TRUSTED_PROXIES / FORWARDED_ALLOW_IPS anywhere else (lite.config, global.tpMcpGateway.config,
    mcp-stack.mcpContextForge.config / .extraEnv). The deployment templates render both keys as
    explicit env in every branch, so a copy in a config map is outranked (a silent no-op) and a copy
    in extraEnv is a DUPLICATE env name, which makes the Deployment unpatchable (see the HOST note in
    lite-deployment.yaml). Refused with a pointer to the key that IS read.

And the lite-only-key trap (PCP-23986): tibcoProxy.trustedProxies / .trustedHops are read by
LITE only. In full mode an operator narrowing the top-level key while the global one is still the
default would believe they had narrowed the trust while the render still ships the private ranges.
DIRECTIONAL on purpose: it fires only when the top-level key differs from the default AND the global
one does not, so the correct action (setting only the global key) is never refused.
*/}}
{{- define "tp-mcp-gateway.assertTrustedProxies" -}}
{{- $sidecarDefault := include "tp-mcp-gateway.tibcoProxy.defaultTrustedProxies" . -}}
{{- $gwDefault := include "tp-mcp-gateway.gateway.defaultTrustedProxies" . -}}
{{- $g := .Values.global | default dict -}}
{{- $lists := list
      (list "tibcoProxy.trustedProxies" (dig "trustedProxies" $sidecarDefault (.Values.tibcoProxy | default dict)) true)
      (list "global.tpMcpGateway.tibcoProxy.trustedProxies" (dig "tpMcpGateway" "tibcoProxy" "trustedProxies" $sidecarDefault $g) true)
      (list "global.tpMcpGateway.gatewayTrustedProxies" (dig "tpMcpGateway" "gatewayTrustedProxies" $gwDefault $g) false) -}}
{{- range $lists -}}
{{-   $key := index . 0 -}}{{- $v := index . 1 -}}{{- $emptyOk := index . 2 -}}
{{-   if not (kindIs "string" $v) -}}
{{-     fail (printf "%s must be a comma-separated STRING of IPs/CIDRs, got %v (%s) (PCP-26713)" $key $v (kindOf $v)) -}}
{{-   end -}}
{{-   if contains "*" $v -}}
{{-     fail (printf "%s=%q contains \"*\": that trusts X-Forwarded-For from ANY peer, so a caller can choose its own client IP and bypass a token's IP restrictions. List the proxies in front of the gateway (IPs/CIDRs) instead (PCP-26713)." $key $v) -}}
{{-   end -}}
{{-   range $e := splitList "," $v -}}
{{-     if regexMatch "/0+$" (trim $e) -}}
{{-       fail (printf "%s=%q contains the CIDR %q, which matches EVERY address and is the same as \"*\": a caller could choose its own client IP and bypass a token's IP restrictions. Narrow it to the proxies in front of the gateway (PCP-26713)." $key $v (trim $e)) -}}
{{-     end -}}
{{-   end -}}
{{-   if and (not $emptyOk) (eq (trim $v) "") -}}
{{-     fail (printf "%s must not be empty: the gateway reads an empty TRUSTED_PROXIES as \"*\" (trust every peer). Leave the default %q, or list the proxies in front of the gateway (PCP-26713)." $key $gwDefault) -}}
{{-   end -}}
{{- end -}}
{{- range $hk, $h := dict "tibcoProxy.trustedHops" (dig "trustedHops" 1 (.Values.tibcoProxy | default dict)) "global.tpMcpGateway.tibcoProxy.trustedHops" (dig "tpMcpGateway" "tibcoProxy" "trustedHops" 1 $g) -}}
{{-   if or (not (regexMatch "^[0-9]+$" (toString $h))) (gt (atoi (toString $h)) 64) -}}
{{-     fail (printf "%s=%v must be an integer from 0 to 64 (0 = never honour X-Forwarded-For); the tp-mcp-gateway-proxy sidecar refuses anything else (PCP-26713)" $hk $h) -}}
{{-   end -}}
{{- end -}}
{{- $mcpStack := (index .Values "mcp-stack") | default dict -}}
{{- $sources := list
      (list "lite.config" (dig "config" dict (.Values.lite | default dict)))
      (list "global.tpMcpGateway.config" (dig "tpMcpGateway" "config" dict $g))
      (list "mcp-stack.mcpContextForge.config" (dig "mcpContextForge" "config" dict $mcpStack)) -}}
{{- range $sources -}}
{{-   $src := index . 0 -}}{{- $m := index . 1 | default dict -}}
{{-   range $k := list "TRUSTED_PROXIES" "FORWARDED_ALLOW_IPS" -}}
{{-     if hasKey $m $k -}}
{{-       fail (printf "%s.%s is not read: the chart renders %s as an explicit container env in both modes (127.0.0.1,::1 behind the tp-mcp-gateway-proxy sidecar), so this entry would be silently outranked. Set global.tpMcpGateway.gatewayTrustedProxies (used when no sidecar fronts the gateway) or tibcoProxy.trustedProxies / global.tpMcpGateway.tibcoProxy.trustedProxies (the sidecar's list) instead (PCP-26713)." $src $k $k) -}}
{{-     end -}}
{{-   end -}}
{{- end -}}
{{- range $e := (dig "mcpContextForge" "extraEnv" list $mcpStack) | default list -}}
{{-   if and (kindIs "map" $e) (has (toString (get $e "name")) (list "TRUSTED_PROXIES" "FORWARDED_ALLOW_IPS")) -}}
{{-     fail (printf "mcp-stack.mcpContextForge.extraEnv sets %s, which the chart already renders as an explicit container env: a second entry with the same name makes the Deployment unpatchable. Set global.tpMcpGateway.gatewayTrustedProxies (used when no sidecar fronts the gateway) instead (PCP-26713)." (get $e "name")) -}}
{{-   end -}}
{{- end -}}
{{- if dig "enabled" false $mcpStack -}}
{{-   $tp := .Values.tibcoProxy | default dict -}}
{{-   if and (ne (toString (dig "trustedProxies" $sidecarDefault $tp)) $sidecarDefault) (eq (toString (dig "tpMcpGateway" "tibcoProxy" "trustedProxies" $sidecarDefault $g)) $sidecarDefault) -}}
{{-     fail "tibcoProxy.trustedProxies has NO EFFECT in full mode — the mcp-stack sub-chart cannot read a top-level value, so TIBCO_PROXY_TRUSTED_PROXIES would still render the private-range default. Set global.tpMcpGateway.tibcoProxy.trustedProxies instead (PCP-26713)." -}}
{{-   end -}}
{{-   if and (ne (toString (dig "trustedHops" 1 $tp)) "1") (eq (toString (dig "tpMcpGateway" "tibcoProxy" "trustedHops" 1 $g)) "1") -}}
{{-     fail "tibcoProxy.trustedHops has NO EFFECT in full mode — the mcp-stack sub-chart cannot read a top-level value, so TIBCO_PROXY_TRUSTED_HOPS would still render 1. Set global.tpMcpGateway.tibcoProxy.trustedHops instead (PCP-26713)." -}}
{{-   end -}}
{{- end -}}
{{- end -}}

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
{{- define "tp-mcp-gateway.trustedCaCertificates" -}}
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
PCP-27135: can this render see the cluster? `lookup` returns nothing when it cannot (helm template, a
client-side --dry-run, a GitOps tool that renders with helm template), so a value generated there would
replace the installed one when the output is applied. The same four-object probe as
mcp-stack.clusterVisible, which explains the choice of objects and what a Forbidden does. This chart
keeps its own copy because lite mode disables the sub-chart, and Helm does not load a disabled
sub-chart's templates.
*/}}
{{- define "tp-mcp-gateway.clusterVisible" -}}
{{- $ns := .Release.Namespace -}}
{{- if or (lookup "v1" "ConfigMap" $ns "kube-root-ca.crt") (lookup "v1" "ServiceAccount" $ns "default") (lookup "v1" "Namespace" "" $ns) (lookup "v1" "Namespace" "" "default") -}}
true
{{- end -}}
{{- end -}}

{{/*
PCP-27135: the Secret the operator named for lite mode's five generated keys (lite.existingSecret), as
a string, or "" when none is named. The ONE reading of the option: the key guard, lite-secret.yaml and
the lite Deployment all call it, so a value a template reads as false (unset, null, "", false, 0, an
empty map) names nothing everywhere. This chart has no values.schema.json, so each of those reaches the
templates; `default ""` maps them to "".
*/}}
{{- define "tp-mcp-gateway.liteOperatorSecret" -}}
{{- dig "existingSecret" "" (.Values.lite | default dict) | default "" | toString -}}
{{- end -}}

{{/*
PCP-27135: the five lite keys this chart generates when no value is supplied (PCP-20165 SA-16), and the
ones THIS render would generate or reuse: each of the five not set inline under lite.secret, unless
lite.existingSecret names a Secret holding them. A key missing from lite.secret counts as unset: the
gateway reads all five from one Secret (the lite Deployment references each of them), so the chart's
Secret holds all five. Space-separated. lite-secret.yaml mints exactly these and the key guard refuses
for exactly these, so the two cannot disagree.
*/}}
{{- define "tp-mcp-gateway.liteGeneratedKeys" -}}JWT_SECRET_KEY AUTH_ENCRYPTION_SECRET PLATFORM_ADMIN_PASSWORD BASIC_AUTH_PASSWORD DEFAULT_USER_PASSWORD{{- end -}}
{{- define "tp-mcp-gateway.liteKeysToGenerate" -}}
{{- if not (include "tp-mcp-gateway.liteOperatorSecret" .) -}}
{{- $secret := .Values.lite.secret | default dict -}}
{{- $keys := list -}}
{{- range $k := splitList " " (include "tp-mcp-gateway.liteGeneratedKeys" .) -}}
{{- if not (index $secret $k) -}}{{- $keys = append $keys $k -}}{{- end -}}
{{- end -}}
{{- join " " $keys -}}
{{- end -}}
{{- end -}}

{{/*
PCP-27135 (the keys record, C): the value each of the five generated keys has in the gateway container of
a live Deployment, by kubelet precedence. The last explicit `env` entry with that name wins over every
`envFrom` source; among `envFrom` sources the last one holding the key wins, its `prefix` applied. A
reference whose object or key is missing is skipped when it is `optional`, so an earlier value survives,
as in kubelet; a non-optional one goes to `errs`, because those pods cannot start. A key whose WINNING
entry the chart cannot compute goes to `unc`: a literal containing `$(`, which kubelet expands, or a
`valueFrom` other than secretKeyRef / configMapKeyRef. Values come from Secret and ConfigMap `data`.
Returns JSON: found (the Deployment exists), val (key -> value), src (key -> "Secret/<name>",
"ConfigMap/<name>" or "an env literal"), unc (key -> reason), errs (list). Callers print key and object
names only, never a value.
Arg: dict "root" $ "deployment" <name> "container" <name>.
*/}}
{{- define "tp-mcp-gateway.keysEffective" -}}
{{- $ns := .root.Release.Namespace -}}
{{- $keys := splitList " " (include "tp-mcp-gateway.liteGeneratedKeys" .root) -}}
{{- $dep := lookup "apps/v1" "Deployment" $ns .deployment -}}
{{- $val := dict -}}{{- $src := dict -}}{{- $unc := dict -}}{{- $errs := list -}}
{{- $c := dict -}}
{{- range $cc := dig "spec" "template" "spec" "containers" list ($dep | default dict) -}}
{{- if eq (get $cc "name") $.container -}}{{- $c = $cc -}}{{- end -}}
{{- end -}}
{{- range $ef := (get $c "envFrom" | default list) -}}
{{- $kind := "" -}}{{- $ref := dict -}}
{{- if hasKey $ef "secretRef" -}}{{- $kind = "Secret" -}}{{- $ref = get $ef "secretRef" | default dict -}}
{{- else if hasKey $ef "configMapRef" -}}{{- $kind = "ConfigMap" -}}{{- $ref = get $ef "configMapRef" | default dict -}}{{- end -}}
{{- if $kind -}}
{{- $obj := lookup "v1" $kind $ns (get $ref "name" | default "" | toString) -}}
{{- if not $obj -}}
{{- if not (get $ref "optional") -}}{{- $errs = append $errs (printf "its envFrom reads %s %s, which does not exist" $kind (get $ref "name")) -}}{{- end -}}
{{- else -}}
{{- range $k, $v := (get $obj "data" | default dict) -}}
{{- $name := printf "%s%s" (get $ef "prefix" | default "") $k -}}
{{- if has $name $keys -}}
{{- if eq $kind "Secret" -}}{{- $_ := set $val $name (b64dec $v) -}}{{- else -}}{{- $_ := set $val $name (toString $v) -}}{{- end -}}
{{- $_ := set $src $name (printf "%s/%s" $kind (get $ref "name")) -}}
{{- end -}}
{{- end -}}
{{- end -}}
{{- end -}}
{{- end -}}
{{- range $e := (get $c "env" | default list) -}}
{{- $name := get $e "name" | default "" | toString -}}
{{- if has $name $keys -}}
{{- if hasKey $e "valueFrom" -}}
{{- $vf := get $e "valueFrom" | default dict -}}
{{- $kind := "" -}}{{- $ref := dict -}}
{{- if hasKey $vf "secretKeyRef" -}}{{- $kind = "Secret" -}}{{- $ref = get $vf "secretKeyRef" | default dict -}}
{{- else if hasKey $vf "configMapKeyRef" -}}{{- $kind = "ConfigMap" -}}{{- $ref = get $vf "configMapKeyRef" | default dict -}}{{- end -}}
{{- if not $kind -}}
{{- $_ := set $unc $name "is read from a valueFrom other than secretKeyRef or configMapKeyRef" -}}
{{- $_ := set $src $name "an env valueFrom" -}}{{- $_ := unset $val $name -}}
{{- else -}}
{{- $obj := lookup "v1" $kind $ns (get $ref "name" | default "" | toString) -}}
{{- $d := get ($obj | default dict) "data" | default dict -}}
{{- if and $obj (hasKey $d (get $ref "key" | default "" | toString)) -}}
{{- $raw := index $d (get $ref "key" | toString) -}}
{{- if eq $kind "Secret" -}}{{- $_ := set $val $name (b64dec $raw) -}}{{- else -}}{{- $_ := set $val $name (toString $raw) -}}{{- end -}}
{{- $_ := set $src $name (printf "%s/%s" $kind (get $ref "name")) -}}
{{- $_ := unset $unc $name -}}
{{- else if not (get $ref "optional") -}}
{{- $errs = append $errs (printf "its env %s reads key %s of %s %s, which does not exist" $name (get $ref "key") $kind (get $ref "name")) -}}
{{- end -}}
{{- end -}}
{{- else -}}
{{- $lit := get $e "value" | default "" | toString -}}
{{- if contains "$(" $lit -}}{{- $_ := set $unc $name "is a literal with $(...), which kubelet expands" -}}{{- else -}}{{- $_ := unset $unc $name -}}{{- end -}}
{{- $_ := set $val $name $lit -}}{{- $_ := set $src $name "an env literal" -}}
{{- end -}}
{{- end -}}
{{- end -}}
{{- dict "found" (not (empty $dep)) "val" $val "src" $src "unc" $unc "errs" $errs | toJson -}}
{{- end -}}

{{/*
PCP-27135 (the keys record, B): the release's one record of where the gateway's five generated keys are held,
the same object in both modes: ConfigMap <release>-mcp-gateway-secret-keys-record, with no data, kept on
uninstall, whose annotation platform.tibco.com/keys-held-in names the Secret. This chart writes it in lite
mode (lite-keys-record.yaml), mcp-stack's gateway-keys-record.yaml in full mode. The shared shape for the MCP
Hub chart and the AI gateway's apply key (P-KEYS-REC-1, PCP-27154).
*/}}
{{- define "tp-mcp-gateway.keysHeldInAnnotation" -}}platform.tibco.com/keys-held-in{{- end -}}
{{- define "tp-mcp-gateway.keysRecordName" -}}{{ printf "%s-mcp-gateway-secret-keys-record" .Release.Name }}{{- end -}}
{{- /* PCP-27135, PCP-27253: the keys record is on by default (PCP-27253 made it correct across a helm rollback
       and turned it on): global.tpMcpGateway.experimentalKeysRecord, default true; false turns it off. "true"
       when on. A boolean only: the string "false" would read as on. */ -}}
{{- define "tp-mcp-gateway.keysRecordOn" -}}
{{- $v := dig "tpMcpGateway" "experimentalKeysRecord" true (.Values.global | default dict) -}}
{{- if not (kindIs "bool" $v) -}}
{{- fail (printf "tp-mcp-gateway: global.tpMcpGateway.experimentalKeysRecord is a %s; it takes true or false only. The keys record is on by default (PCP-27253): leave it unset, or set false to turn it off." (kindOf $v)) -}}
{{- end -}}
{{- if $v -}}true{{- end -}}
{{- end -}}

{{/*
PCP-27253 (rule A): the keys-generation stamp. Each chart Secret that holds the gateway's generated keys
carries it, written by the render that writes the Secret, so a render can tell which of the two chart Secrets
(lite, full) a render wrote last. A helm rollback re-applies an older revision's Secret with its older stamp (or
none), while the other mode's kept Secret keeps its newer one; content alone cannot order the two. An integer
only: nothing about a value is disclosed. keysGenerationOf: the stamp of a Secret object (a dict, possibly
empty), 0 when absent or not a plain number. The same annotation and reading as mcp-stack.keysGenerationOf.
*/}}
{{- define "tp-mcp-gateway.keysGenerationAnnotation" -}}platform.tibco.com/keys-generation{{- end -}}
{{- define "tp-mcp-gateway.keysGenerationOf" -}}
{{- $v := dig "metadata" "annotations" "platform.tibco.com/keys-generation" "" (. | default dict) | toString -}}
{{- if regexMatch "^[0-9]{1,9}$" $v -}}{{ $v | atoi }}{{- else -}}0{{- end -}}
{{- end -}}

{{/*
PCP-27135: the guard lite-secret.yaml and lite-keys-record.yaml call first. It runs once per render: its
result (the values to write, and the record) is kept on the root context under tpMcpGatewayLiteKeys, where
both templates read it. The same rules as mcp-stack.keyGuard, which documents them in full; the same table
of rows drives both (dev/mcp-gateway-render-tests/unittest).
  1. A lite.existingSecret naming the Secret this chart generates, in lite mode or (for the same
     release) in full mode, is refused: once the chart stops rendering its own Secret, a GitOps prune
     can delete it, and the values with it.
  2. The five generated keys (the keys record: architect design a23ae8e79, P-KEYS-REC-1):
     A. One source per key: the chart's Secret or the Secret named in lite.existingSecret, through one
        explicit env entry each. The option together with an inline value, and a key set in lite.config or
        global.tpMcpGateway.config, refuse.
     B. One record for the release (tp-mcp-gateway.keysRecordName), written by every render, naming a chart
        Secret only once a render has seen it hold the values below (two-phase). On by default since PCP-27253
        (tp-mcp-gateway.keysRecordOn); off, nothing reads or writes it, and C has no R.
     C. P, the values a restart under the previous release would read, per key: from the live gateway
        Deployment (M, tp-mcp-gateway.keysEffective), else from the Secret the record names (R), else from
        the chart's own Secret or the other mode's, own first (R0). M and R must agree; two chart Secrets
        that disagree with neither refuse. Between the chart's own Secrets the chart writes P's values
        (with M or R, a key P lacks or holds shorter than 32 characters refuses; PCP-20165's replacement
        applies only under R0). With an operator's value on either side, the Secret this render uses must
        already hold P's values (the chart never copies them; D2). A value the render cannot compute, a
        Deployment that cannot start, both Deployments disagreeing, and a record whose Secret is gone with
        no Deployment refuse. Under R0 a Secret found without AUTH_ENCRYPTION_SECRET refuses.
     Every refusal names a remedy that works. Nothing is printed but key and object names.
  3. If this render would generate a lite key and cannot see the cluster, it fails naming the option. A
     Deployment, record or generated Secret the chart's own lookup finds (this mode's, or full mode's:
     PCP-22913) proves the render sees the cluster, so an upgrade makes no probe read.
*/}}
{{- define "tp-mcp-gateway.liteKeyGuard" -}}
{{- if not (hasKey . "tpMcpGatewayLiteKeys") -}}
{{- $ns := .Release.Namespace -}}
{{- $op := include "tp-mcp-gateway.liteOperatorSecret" . -}}
{{- $own := printf "%s-mcp-gateway-secret" .Release.Name -}}
{{- $full := printf "%s-mcp-stack-gateway-secret" .Release.Name -}}
{{- $umbrella := "When tibco-cp-mcp-hub installs this chart, each option takes the prefix tp-mcp-gateway." -}}
{{- if and $op (or (eq $op $own) (eq $op $full)) -}}
{{- fail (printf "tp-mcp-gateway: lite.existingSecret names %q, the Secret this chart generates. Name a Secret of your own that holds a copy of the current values: once the chart stops rendering its own Secret, a GitOps prune can delete it, and the values with it." $op) -}}
{{- end -}}
{{- /* 2A: one source per key. */ -}}
{{- $G := splitList " " (include "tp-mcp-gateway.liteGeneratedKeys" .) -}}
{{- $sec := .Values.lite.secret | default dict -}}
{{- $inline := list -}}
{{- range $k := $G -}}{{- if index $sec $k -}}{{- $inline = append $inline $k -}}{{- end -}}{{- end -}}
{{- if and $op $inline -}}
{{- fail (printf "tp-mcp-gateway: lite.existingSecret names %s, and lite.secret also sets %s. The gateway reads each of the five generated keys (%s) from one source only, so choose one: keep lite.existingSecret and put those values in Secret %s, or unset it and set all five under lite.secret. When tibco-cp-mcp-hub installs this chart, the options take the prefix tp-mcp-gateway." $op (join ", " $inline) (join ", " $G) $op) -}}
{{- end -}}
{{- $maps := list (list "global.tpMcpGateway.config" (dig "tpMcpGateway" "config" dict (.Values.global | default dict))) (list "lite.config" (.Values.lite.config | default dict)) -}}
{{- range $m := $maps -}}
{{- range $k := $G -}}
{{- if hasKey (index $m 1) $k -}}
{{- fail (printf "tp-mcp-gateway: %s sets %s, one of the five keys the chart generates and keeps (%s). The gateway reads them from one source only: the chart's Secret (lite.secret) or the Secret named in lite.existingSecret. Remove %s from %s, and set it under lite.secret, or put it with the other four in the Secret named in lite.existingSecret. %s" (index $m 0) $k (join ", " $G) $k (index $m 0) $umbrella) -}}
{{- end -}}
{{- end -}}
{{- end -}}
{{- /* 2C, M: the values the gateway's pods read now, from the live Deployment(s). */ -}}
{{- $depL := printf "%s-mcp-gateway" .Release.Name -}}
{{- $depF := printf "%s-mcp-stack-mcpgateway" .Release.Name -}}
{{- $mL := include "tp-mcp-gateway.keysEffective" (dict "root" . "deployment" $depL "container" "mcpgateway") | fromJson -}}
{{- $mF := include "tp-mcp-gateway.keysEffective" (dict "root" . "deployment" $depF "container" "mcp-context-forge") | fromJson -}}
{{- $live := list -}}
{{- if $mL.found -}}{{- $live = append $live (list $depL $mL) -}}{{- end -}}
{{- if $mF.found -}}{{- $live = append $live (list $depF $mF) -}}{{- end -}}
{{- /* Each live Deployment, before the two are compared: one that cannot start, or whose winning entry for a
       key not set inline holds a value this render cannot compute, stops it (the comparison reads that
       entry's text, not the value kubelet gives the pods). */ -}}
{{- range $d := $live -}}
{{- if (index $d 1).errs -}}
{{- fail (printf "tp-mcp-gateway: the live Deployment %s cannot start as it is: %s. This render reads the gateway's keys from it, so it stops here. Re-create the missing object with the values the pods last ran with (if they never started, with the values the gateway's data was written with), then run it again; a Secret the charts render (%s or %s) also needs the label app.kubernetes.io/managed-by=Helm and the annotations meta.helm.sh/release-name=%s and meta.helm.sh/release-namespace=%s, or Helm refuses to adopt it." (index $d 0) (join "; " (index $d 1).errs) $own $full $.Release.Name $ns) -}}
{{- end -}}
{{- range $k := $G -}}
{{- if and (not (has $k $inline)) (hasKey (index $d 1).unc $k) -}}
{{- fail (printf "tp-mcp-gateway: in the live Deployment %s, the gateway's %s %s, so this render cannot tell the value the pods read. Set %s under lite.secret to the value the pods run with (with lite.existingSecret named, unset it and set all five under lite.secret), or, once the source behind that entry already holds the expanded value, remove the entry from the live Deployment and run it again. When tibco-cp-mcp-hub installs this chart, the options take the prefix tp-mcp-gateway." (index $d 0) $k (index (index $d 1).unc $k) $k) -}}
{{- end -}}
{{- end -}}
{{- end -}}
{{- if eq (len $live) 2 -}}
{{- $differ := list -}}
{{- range $k := $G -}}
{{- if and (not (has $k $inline)) (or (ne (hasKey $mL.val $k) (hasKey $mF.val $k)) (ne (index $mL.val $k | default "" | toString) (index $mF.val $k | default "" | toString))) -}}{{- $differ = append $differ $k -}}{{- end -}}
{{- end -}}
{{- if $differ -}}
{{- fail (printf "tp-mcp-gateway: both gateway Deployments exist (%s and %s, after an incomplete lite/full switch), and their pods read different values for %s, so this render cannot tell which ones the gateway's data uses. Set the source of each of those keys in the Deployment you keep to the values the data was written with, delete the other Deployment, then run it again." $depL $depF (join ", " $differ)) -}}
{{- end -}}
{{- end -}}
{{- $M := dict "found" false "val" (dict) "src" (dict) "unc" (dict) -}}
{{- $mName := "" -}}
{{- if $live -}}{{- $M = index (first $live) 1 -}}{{- $mName = index (first $live) 0 -}}{{- end -}}
{{- /* A visible lite.existingSecret must hold all five keys: the Deployment references each of them. */ -}}
{{- $xObj := dict -}}
{{- if $op -}}
{{- $xObj = lookup "v1" "Secret" $ns $op -}}
{{- if $xObj -}}
{{- $lacks := list -}}
{{- range $k := $G -}}{{- if not (index (dig "data" dict $xObj) $k) -}}{{- $lacks = append $lacks $k -}}{{- end -}}{{- end -}}
{{- if $lacks -}}
{{- fail (printf "tp-mcp-gateway: Secret %s, named in lite.existingSecret, holds no %s. The gateway reads all five generated keys (%s) from it, so a pod would not start. Add them to Secret %s. When tibco-cp-mcp-hub installs this chart, the option is tp-mcp-gateway.lite.existingSecret." $op (join ", " $lacks) (join ", " $G) $op) -}}
{{- end -}}
{{- end -}}
{{- end -}}
{{- /* 2B and 2C, R: the record and the values of the Secret it names. N: the Secret this render uses. With
       the record off (tp-mcp-gateway.keysRecordOn), no record is read: every rule below that needs one
       stays silent, and P comes from the Deployment or the chart's own Secrets. */ -}}
{{- $recOn := eq (include "tp-mcp-gateway.keysRecordOn" .) "true" -}}
{{- $recName := include "tp-mcp-gateway.keysRecordName" . -}}
{{- $rName := "" -}}
{{- if $recOn -}}
{{- $rName = dig "metadata" "annotations" (include "tp-mcp-gateway.keysHeldInAnnotation" .) "" ((lookup "v1" "ConfigMap" $ns $recName) | default dict) | toString -}}
{{- end -}}
{{- $rObj := dict -}}
{{- $R := dict -}}
{{- if $rName -}}
{{- $rObj = lookup "v1" "Secret" $ns $rName -}}
{{- range $k, $v := (dig "data" dict ($rObj | default dict)) -}}{{- if has $k $G -}}{{- $_ := set $R $k (b64dec $v) -}}{{- end -}}{{- end -}}
{{- end -}}
{{- $nName := $op | default $own -}}
{{- $nObj := $xObj -}}
{{- if not $op -}}{{- $nObj = lookup "v1" "Secret" $ns $own -}}{{- end -}}
{{- $N := dict -}}
{{- range $k, $v := (dig "data" dict ($nObj | default dict)) -}}{{- if has $k $G -}}{{- $_ := set $N $k (b64dec $v) -}}{{- end -}}{{- end -}}
{{- /* PCP-27253: both chart Secrets as found (empty when absent), and their keys-generation stamps. */ -}}
{{- $chartObjs := dict $own (lookup "v1" "Secret" $ns $own | default dict) $full (lookup "v1" "Secret" $ns $full | default dict) -}}
{{- $gens := dict $own (include "tp-mcp-gateway.keysGenerationOf" (index $chartObjs $own) | atoi) $full (include "tp-mcp-gateway.keysGenerationOf" (index $chartObjs $full) | atoi) -}}
{{- /* Design addendum 7 (M085): with a Deployment, a record naming a Secret that cannot be found refuses when
       that name is neither of the two chart Secrets (an operator's Secret, or any other name). Such a Secret
       can come back with other content (a restore, an external-secrets controller), and moving the record
       past it would leave M and R nothing to compare from then on. A chart Secret that is gone counts as no
       record in the advance below, unless it is the one this render writes. */ -}}
{{- if and $M.found $rName (not $rObj) (ne $rName $own) (ne $rName $full) -}}
{{- fail (printf "tp-mcp-gateway: ConfigMap %s records Secret %s as holding the gateway's keys, and Secret %s cannot be found. A gateway Deployment exists (%s), but this render cannot compare what its pods read with the recorded values, so it stops rather than move the record past that Secret. Re-create Secret %s with the values the gateway's data uses and run it again (the render then compares them with what the pods read), or, if Secret %s is gone for good, delete ConfigMap %s (kubectl -n %s delete configmap %s) and run it again: the render then records the keys as on a first upgrade. %s" $recName $rName $rName $mName $rName $rName $recName $ns $recName $umbrella) -}}
{{- end -}}
{{- /* M and R both present must agree on every key not set inline. */ -}}
{{- if and $M.found $rName $rObj -}}
{{- $differ := list -}}
{{- range $k := $G -}}
{{- if and (not (has $k $inline)) (or (ne (hasKey $M.val $k) (hasKey $R $k)) (ne (index $M.val $k | default "" | toString) (index $R $k | default "" | toString))) -}}{{- $differ = append $differ $k -}}{{- end -}}
{{- end -}}
{{- if $differ -}}
{{- $from := list -}}
{{- range $k := $differ -}}{{- $from = append $from (printf "%s from %s" $k (index $M.src $k | default "nowhere")) -}}{{- end -}}
{{- fail (printf "tp-mcp-gateway: the gateway's pods (Deployment %s) read values that differ from the ones recorded for this release (ConfigMap %s names Secret %s): %s. That follows a helm rollback to a revision from before the record, a failed upgrade, a hand edit, or a lite/full switch whose render also changed one of these keys inline, and this render cannot tell which values the gateway's data uses. If the data uses the values the pods read now, delete ConfigMap %s (kubectl -n %s delete configmap %s) and run it again. Otherwise set each of those keys, in the object named above, to its value in Secret %s, and run it again; a key read from an env literal can be changed only on the live Deployment, or by a helm rollback to a release that worked. The render may then ask for Secret %s to hold the same values. %s" $mName $recName $rName (join "; " $from) $recName $ns $recName $rName $nName $umbrella) -}}
{{- end -}}
{{- end -}}
{{- /* P and where each key of it comes from (Psrc). */ -}}
{{- $P := dict -}}
{{- $Psrc := dict -}}
{{- $pFrom := "" -}}
{{- if $M.found -}}
{{- $pFrom = "M" -}}
{{- range $k := $G -}}{{- if and (not (has $k $inline)) (hasKey $M.val $k) -}}{{- $_ := set $P $k (index $M.val $k | toString) -}}{{- $_ := set $Psrc $k (index $M.src $k | toString) -}}{{- end -}}{{- end -}}
{{- else if $rName -}}
{{- if not $rObj -}}
{{- /* R4. The second remedy depends on which Secret is gone: another one than this render's (the record
       is then deleted and this render's Secret read), or this render's own (R0 recorded it at once and its
       creation failed: the record is then deleted and the other mode's Secret read). */ -}}
{{- $second := printf " Or, if Secret %s already holds those keys, delete ConfigMap %s (kubectl -n %s delete configmap %s) and run it again; the render may then ask to reconcile the other mode's Secret." $nName $recName $ns $recName -}}
{{- if eq $rName $nName -}}
{{- $second = "" -}}
{{- if not $op -}}{{- $second = printf " Or, if Secret %s is gone for good, delete ConfigMap %s (kubectl -n %s delete configmap %s) and run it again: the render then reads Secret %s, the other mode's, if it exists (if no Secret holds those keys, data stored under them cannot be read)." $rName $recName $ns $recName $full -}}{{- end -}}
{{- end -}}
{{- fail (printf "tp-mcp-gateway: ConfigMap %s records Secret %s as holding the gateway's keys, there is no gateway Deployment to read them from, and Secret %s cannot be found, so this render cannot tell which keys the gateway's data uses. Re-create Secret %s with the keys the data was written with, and run it again; a Secret the charts render (%s or %s) also needs the label app.kubernetes.io/managed-by=Helm and the annotations meta.helm.sh/release-name=%s and meta.helm.sh/release-namespace=%s, or Helm refuses to adopt it.%s %s" $recName $rName $rName $rName $own $full .Release.Name $ns $second $umbrella) -}}
{{- end -}}
{{- /* NEW-A rule 2 (pm ruling, design addendum 2): with no Deployment, the Secret this render writes, when it
       is not the record's and holds other values than the record's Secret on a key not set inline, refuses:
       nothing shows which one the gateway's data uses (a failed upgrade, or a key changed while the keys
       moved), and the render never copies one over the other. Between the chart's own Secrets only: a record
       naming an operator's Secret is R3's (below), whose message names that remedy. */ -}}
{{- if and (not $op) $nObj (ne $nName $rName) (or (eq $rName $own) (eq $rName $full)) -}}
{{- $differ := list -}}
{{- range $k := $G -}}{{- if and (not (has $k $inline)) (or (ne (hasKey $N $k) (hasKey $R $k)) (ne (index $N $k | default "" | toString) (index $R $k | default "" | toString))) -}}{{- $differ = append $differ $k -}}{{- end -}}{{- end -}}
{{- if $differ -}}
{{- fail (printf "tp-mcp-gateway: ConfigMap %s records Secret %s as holding the gateway's keys, there is no gateway Deployment, and Secret %s, which this render uses, holds different values for %s. This render cannot tell which ones the gateway's data uses (after a failed upgrade, or a key changed while the keys moved between Secrets), and it never copies one over the other. Set the Secret that is not in use to the values the data uses, or delete it (if that is Secret %s, delete ConfigMap %s with it: kubectl -n %s delete configmap %s), and run it again. %s" $recName $rName $nName (join ", " $differ) $rName $recName $ns $recName $umbrella) -}}
{{- end -}}
{{- end -}}
{{- $pFrom = "R" -}}
{{- range $k := $G -}}{{- if and (not (has $k $inline)) (hasKey $R $k) -}}{{- $_ := set $P $k (index $R $k) -}}{{- $_ := set $Psrc $k (printf "Secret/%s" $rName) -}}{{- end -}}{{- end -}}
{{- else if not $op -}}
{{- /* R0: no workload and no record: this mode's Secret, else the other mode's (PCP-22913), refusing when
       both exist and disagree. */ -}}
{{- $sibObj := lookup "v1" "Secret" $ns $full -}}
{{- $gen := list -}}
{{- range $k := $G -}}{{- if not (has $k $inline) -}}{{- $gen = append $gen $k -}}{{- end -}}{{- end -}}
{{- if and $nObj $sibObj -}}
{{- $od := dig "data" dict $nObj -}}
{{- $sd := dig "data" dict $sibObj -}}
{{- $differ := list -}}
{{- range $k := $gen -}}{{- if or (ne (hasKey $od $k) (hasKey $sd $k)) (ne (index $od $k | default "" | toString | b64dec) (index $sd $k | default "" | toString | b64dec)) -}}{{- $differ = append $differ $k -}}{{- end -}}{{- end -}}
{{- if $differ -}}
{{- $noRecord := "" -}}
{{- if $recOn -}}{{- $noRecord = printf " and no keys record (ConfigMap %s)" $recName -}}{{- end -}}
{{- fail (printf "tp-mcp-gateway: Secrets %s and %s both exist and hold different values for %s, and there is no gateway Deployment%s to tell which ones the gateway's data uses. Set both to the values the data was written with, or delete the one that is not in use, and run it again. %s" $own $full (join ", " $differ) $noRecord $umbrella) -}}
{{- end -}}
{{- end -}}
{{- $found := $nObj -}}
{{- $foundName := $own -}}
{{- if not $found -}}{{- $found = $sibObj -}}{{- $foundName = $full -}}{{- end -}}
{{- if $found -}}
{{- if and (has "AUTH_ENCRYPTION_SECRET" $gen) (not (index (dig "data" dict $found) "AUTH_ENCRYPTION_SECRET")) -}}
{{- fail (printf "tp-mcp-gateway: Secret %s exists but holds no AUTH_ENCRYPTION_SECRET, the key the gateway's stored data is encrypted with. Generating a new key here would make data stored under the old one unreadable. Name the Secret that holds the gateway's keys in lite.existingSecret, or copy all five keys the gateway uses into Secret %s (or set them in lite.secret) before this upgrade or reinstall. If the release has no data stored under an earlier key (for example a reinstall after its volume was deleted), delete Secret %s and run it again. When tibco-cp-mcp-hub installs this chart, the option is tp-mcp-gateway.lite.existingSecret." $foundName $foundName $foundName) -}}
{{- end -}}
{{- $pFrom = "R0" -}}
{{- range $k := $gen -}}
{{- $v := index (dig "data" dict $found) $k | default "" | toString | b64dec -}}
{{- if ge (len $v) 32 -}}{{- $_ := set $P $k $v -}}{{- $_ := set $Psrc $k (printf "Secret/%s" $foundName) -}}{{- end -}}
{{- end -}}
{{- end -}}
{{- else -}}
{{- /* PCP-27253 D (pm final ruling 2026-10-26): the option named, no gateway Deployment and no record (a
       reinstall, GitOps among them). Each chart Secret is ABSENT, KEYLESS (none of the five keys: the chart
       renders only non-key configuration while the option is named) or KEYED (at least one), as a whole. A
       KEYLESS Secret carries no keys, so it is not compared. A KEYED one carries all five, from this mode's
       Secret first: two KEYED Secrets must agree on every key (a key one side lacks counts), the carrier must
       hold AUTH_ENCRYPTION_SECRET, and the option's Secret must be visible and hold the carrier's values on
       every key the carrier holds (D2: the chart never moves to an operator Secret with other values). */ -}}
{{- $keyed := list -}}
{{- range $n := list $own $full -}}
{{- $d := dig "data" dict (index $chartObjs $n) -}}
{{- $has := false -}}
{{- range $k := $G -}}{{- if hasKey $d $k -}}{{- $has = true -}}{{- end -}}{{- end -}}
{{- if $has -}}{{- $keyed = append $keyed $n -}}{{- end -}}
{{- end -}}
{{- if $keyed -}}
{{- $remedy := printf "Set Secret %s to the values the gateway's data uses; or, if a key the data uses is missing from the kept chart Secret, restore it there; or, if no data uses the kept chart Secret's values, delete that Secret; or unset lite.existingSecret and set all five keys under lite.secret. Then run it again. %s" $op $umbrella -}}
{{- $cName := first $keyed -}}
{{- $cd := dig "data" dict (index $chartObjs $cName) -}}
{{- if eq (len $keyed) 2 -}}
{{- $od := dig "data" dict (index $chartObjs $full) -}}
{{- $differ := list -}}
{{- range $k := $G -}}{{- if or (ne (hasKey $cd $k) (hasKey $od $k)) (ne (index $cd $k | default "" | toString | b64dec) (index $od $k | default "" | toString | b64dec)) -}}{{- $differ = append $differ $k -}}{{- end -}}{{- end -}}
{{- if $differ -}}
{{- fail (printf "tp-mcp-gateway: lite.existingSecret names Secret %s, there is no gateway Deployment and no keys record, and Secrets %s and %s, kept from an earlier install, both hold the gateway's keys and disagree on %s (a key one holds and the other does not counts). This render cannot tell which values the gateway's data uses, so it cannot check Secret %s against them. %s" $op $own $full (join ", " $differ) $op $remedy) -}}
{{- end -}}
{{- end -}}
{{- if not (hasKey $cd "AUTH_ENCRYPTION_SECRET") -}}
{{- fail (printf "tp-mcp-gateway: lite.existingSecret names Secret %s, there is no gateway Deployment and no keys record, and Secret %s, kept from an earlier install, holds some of the gateway's keys but no AUTH_ENCRYPTION_SECRET, the key its stored data is encrypted with, so this render cannot check Secret %s against it. %s" $op $cName $op $remedy) -}}
{{- end -}}
{{- if not $xObj -}}
{{- fail (printf "tp-mcp-gateway: lite.existingSecret names Secret %s, which cannot be found, and Secret %s, kept from an earlier install (there is no gateway Deployment and no keys record), holds the gateway's keys, which its data may be written with. This render cannot compare them, so it stops rather than let the gateway start on other keys. %s" $op $cName $remedy) -}}
{{- end -}}
{{- $xd := dig "data" dict $xObj -}}
{{- $bad := list -}}
{{- range $k := $G -}}{{- if and (hasKey $cd $k) (ne (index $cd $k | toString | b64dec) (index $xd $k | default "" | toString | b64dec)) -}}{{- $bad = append $bad $k -}}{{- end -}}{{- end -}}
{{- if $bad -}}
{{- fail (printf "tp-mcp-gateway: lite.existingSecret names Secret %s, and Secret %s, kept from an earlier install (there is no gateway Deployment and no keys record), holds different values for %s. Moving to an operator Secret with other values would change the gateway's keys, and AUTH_ENCRYPTION_SECRET encrypts its stored data (re-keying is a separate operation). %s" $op $cName (join ", " $bad) $remedy) -}}
{{- end -}}
{{- end -}}
{{- end -}}
{{- /* PCP-27253, rule A: a key whose previous value comes from one chart Secret, while the other chart Secret
       was written by a later render (a greater keys-generation stamp) and holds another value for it, refuses.
       That is the state a helm rollback leaves after a lite/full switch: the rolled-back Secret is back in use
       with older values, and the kept Secret of the other mode holds the newer ones the data may be written
       with. Keeping P would write the older values over the newer. Keys set inline, and keys read from an
       operator's source (R3 and D2 compare those), are outside the rule. */ -}}
{{- if or (eq $pFrom "M") (eq $pFrom "R") -}}
{{- $newer := list -}}
{{- range $k := $G -}}
{{- $s := index $Psrc $k | default "" | toString -}}
{{- $c := trimPrefix "Secret/" $s -}}
{{- if and (not (has $k $inline)) (hasPrefix "Secret/" $s) (or (eq $c $own) (eq $c $full)) -}}
{{- $o := $own -}}{{- if eq $c $own -}}{{- $o = $full -}}{{- end -}}
{{- $od := dig "data" dict (index $chartObjs $o) -}}
{{- if and (gt (index $gens $o) (index $gens $c)) (hasKey $od $k) (ne (index $od $k | toString | b64dec) (index $P $k | toString)) -}}
{{- $newer = append $newer (list $k $c $o) -}}
{{- end -}}
{{- end -}}
{{- end -}}
{{- if $newer -}}
{{- /* Named one pair of Secrets at a time (P's keys normally come from one Secret). */ -}}
{{- $c := index (first $newer) 1 -}}{{- $o := index (first $newer) 2 -}}
{{- $nk := list -}}
{{- range $e := $newer -}}{{- if eq (index $e 1) $c -}}{{- $nk = append $nk (index $e 0) -}}{{- end -}}{{- end -}}
{{- $readFrom := "the pods read it" -}}
{{- if eq $pFrom "R" -}}{{- $readFrom = "the keys record gives it" -}}{{- end -}}
{{- fail (printf "tp-mcp-gateway: Secret %s was written by a later render than Secret %s, and holds another value for %s (%s from Secret %s, keys generation %d; Secret %s is at %d). That is what a helm rollback leaves after a lite/full switch: it re-applies an older revision's Secret, so the older values are back in use, while the gateway's data may be written with the newer ones. This render cannot tell which ones the data uses, and it would write the older ones over the newer. If the data uses the newer values, set each of those keys in Secret %s to its value in Secret %s (or set it under lite.secret), and run it again. If it uses the values in Secret %s, delete Secret %s, or set those keys in it to the same values, and run it again. %s" $o $c (join ", " $nk) $readFrom $c (index $gens $c) $o (index $gens $o) $c $o $c $o $umbrella) -}}
{{- end -}}
{{- end -}}
{{- /* The rules, with M or R: an operator's value on either side (R3, D2), or a copy between the chart's
       own Secrets (R1/R2). Chart-owned means the two key Secrets the charts generate, by name. */ -}}
{{- if or (eq $pFrom "M") (eq $pFrom "R") -}}
{{- $ownedSrc := list (printf "Secret/%s" $own) (printf "Secret/%s" $full) -}}
{{- $opKeys := list -}}
{{- range $k := $G -}}{{- if and (hasKey $Psrc $k) (not (has (index $Psrc $k) $ownedSrc)) -}}{{- $opKeys = append $opKeys $k -}}{{- end -}}{{- end -}}
{{- $prevRead := printf "the gateway's pods (Deployment %s) read" $mName -}}
{{- $prevDiffer := printf "the gateway's pods (Deployment %s) read different values now" $mName -}}
{{- $prevValues := "the values the pods read" -}}
{{- if eq $pFrom "R" -}}
{{- $prevRead = printf "the release's keys record (ConfigMap %s; no gateway Deployment exists) gives" $recName -}}
{{- $prevDiffer = printf "the values recorded for this release (ConfigMap %s names Secret %s, and no gateway Deployment exists) are different" $recName $rName -}}
{{- $prevValues = "the recorded values" -}}
{{- end -}}
{{- if or $op $opKeys -}}
{{- $bad := list -}}
{{- range $k := $G -}}
{{- if not (has $k $inline) -}}
{{- $p := index $P $k | default "" | toString -}}
{{- $n := index $N $k | default "" | toString -}}
{{- if or (not $p) (not $n) (ne $p $n) (and (not $op) (lt (len $n) 32)) -}}{{- $bad = append $bad $k -}}{{- end -}}
{{- end -}}
{{- end -}}
{{- if $bad -}}
{{- $from := list -}}
{{- range $k := $bad -}}{{- $from = append $from (printf "%s from %s" $k (index $Psrc $k | default "nowhere")) -}}{{- end -}}
{{- if $op -}}
{{- fail (printf "tp-mcp-gateway: lite.existingSecret names Secret %s, and %s: %s. Moving to an operator Secret with other values would change the gateway's keys, and AUTH_ENCRYPTION_SECRET encrypts its stored data (re-keying is a separate operation). Copy %s into Secret %s, or revert lite.existingSecret to what it was. When tibco-cp-mcp-hub installs this chart, the option is tp-mcp-gateway.lite.existingSecret." $op $prevDiffer (join "; " $from) $prevValues $op) -}}
{{- else -}}
{{- /* With no Deployment the record's Secret is not proven newer: a failed upgrade can have written the Secret
       this render uses after it (design addendum 3), so that remedy is named too. */ -}}
{{- $alt := "" -}}
{{- if and (eq $pFrom "R") $nObj -}}{{- $alt = printf " If Secret %s holds the values the gateway's data uses (a failed upgrade wrote it), set Secret %s to them instead, and run it again." $nName $rName -}}{{- end -}}
{{- fail (printf "tp-mcp-gateway: %s %s, values the operator owns, and Secret %s, which this render uses, does not hold the same values (at least 32 characters, or this chart replaces them) for %s. The chart never copies an operator's values. Copy them into Secret %s before this upgrade (if it is not part of the release yet: upgrade once with lite.existingSecret naming a Secret that holds those five values, copy them into Secret %s, then unset the option), or name such a Secret in lite.existingSecret, or set the five under lite.secret.%s %s" $prevRead (join "; " $from) $nName (join ", " $bad) $nName $nName $alt $umbrella) -}}
{{- end -}}
{{- end -}}
{{- else -}}
{{- $weak := list -}}
{{- range $k := $G -}}{{- if and (not (has $k $inline)) (lt (len (index $P $k | default "" | toString)) 32) -}}{{- $weak = append $weak $k -}}{{- end -}}{{- end -}}
{{- if $weak -}}
{{- $from := list -}}
{{- range $k := $weak -}}{{- $from = append $from (printf "%s from %s" $k (index $Psrc $k | default "nowhere")) -}}{{- end -}}
{{- fail (printf "tp-mcp-gateway: %s %s, and these are missing or shorter than 32 characters: %s. This chart generates a missing key and replaces one that short (PCP-20165), which would change the gateway's keys, and AUTH_ENCRYPTION_SECRET encrypts its stored data. Set each of them under lite.secret (to its current value; a key the pods read no value for takes the one you set), and keep it set on every later upgrade: a value set there is used as given. Under tibco-cp-mcp-hub that is tp-mcp-gateway.lite.secret.<KEY>." $prevRead (join "; " $from) (join ", " $weak)) -}}
{{- end -}}
{{- end -}}
{{- end -}}
{{- /* 2B, the record this render writes (see mcp-stack.keyGuard): the option's Secret; else the chart's
       Secret once it holds P's values on every key not set inline; until then the Secret they come from. A
       record naming a chart Secret that cannot be found counts as no record here, unless it names the
       Secret this render writes (design addendum 7). */ -}}
{{- $record := $nName -}}
{{- if and $recOn (not $op) (or (eq $pFrom "M") (eq $pFrom "R")) -}}
{{- $same := true -}}
{{- range $k := $G -}}{{- if and (not (has $k $inline)) (or (not (hasKey $N $k)) (ne (index $N $k | toString) (index $P $k | default "" | toString))) -}}{{- $same = false -}}{{- end -}}{{- end -}}
{{- if not $same -}}
{{- if and $rName (or $rObj (eq $rName $nName)) -}}
{{- $record = $rName -}}
{{- else -}}
{{- /* No record yet: the Secret the pods read every key not set inline from (with a value the operator
       owns, R3 has already made the chart's Secret hold them, so only the chart's Secrets get here). Pods
       that read them from both leave no one Secret that holds them all, so nothing is recorded. */ -}}
{{- $srcs := list -}}
{{- $from := list -}}
{{- range $k := $G -}}{{- if and (not (has $k $inline)) (hasKey $Psrc $k) -}}{{- $srcs = append $srcs (index $Psrc $k | toString) -}}{{- $from = append $from (printf "%s from %s" $k (index $Psrc $k)) -}}{{- end -}}{{- end -}}
{{- if gt (len ($srcs | uniq)) 1 -}}
{{- fail (printf "tp-mcp-gateway: the gateway's pods (Deployment %s) read the generated keys from more than one Secret (%s), and this release has no keys record (ConfigMap %s) yet, so no one Secret holds the values they read. Copy those values into Secret %s, the one this render uses, and run it again, or set the five under lite.secret; a Secret %s created by hand also needs the label app.kubernetes.io/managed-by=Helm and the annotations meta.helm.sh/release-name=%s and meta.helm.sh/release-namespace=%s, or Helm refuses to adopt it. %s" $mName (join "; " $from) $recName $nName $nName .Release.Name $ns $umbrella) -}}
{{- end -}}
{{- $record = trimPrefix "Secret/" (first $srcs | default "" | toString) -}}
{{- end -}}
{{- end -}}
{{- end -}}
{{- /* NEW-A rule 1 (pm ruling, design addendum 2): while this render leaves the record on another Secret than
       the one it writes (the keys move between Secrets), a key set inline to another value than the pods read
       (or than the record gives) refuses: a later render could read the older value back from the record's
       Secret. An inline value equal to that one renders. A key counts only when that older value exists and
       can be computed (pm ruling on NEW-E, design addendum 4). The value the record's Secret holds for it is
       the one a later render in that Secret's mode reads (pm rulings on cross-review r7 and NEW-J), so an
       inline value other than that one refuses too, naming that Secret and the key (setting the key there to
       the value the gateway runs with is the remedy, in one step), and so does a record's Secret that cannot
       be read (the "rule 1 unread" branch: unreachable since design addendum 7; fail closed). The charts' own
       Deployments read every key from the record's Secret while the record lags,
       so this refuses only where a Deployment was edited to read a key from elsewhere. */ -}}
{{- if and $inline (ne $record $nName) -}}
{{- $prev := $M.val -}}
{{- if eq $pFrom "R" -}}{{- $prev = $R -}}{{- end -}}
{{- $keptObj := $rObj -}}
{{- if ne $record $rName -}}{{- $keptObj = lookup "v1" "Secret" $ns $record -}}{{- end -}}
{{- $kept := dict -}}
{{- range $k, $v := (dig "data" dict ($keptObj | default dict)) -}}{{- $_ := set $kept $k ($v | toString | b64dec) -}}{{- end -}}
{{- $rot := list -}}
{{- $rotKept := list -}}
{{- $unread := list -}}
{{- range $k := $inline -}}
{{- if and (hasKey $prev $k) (not (hasKey $M.unc $k)) (ne (index $prev $k | toString) (index $sec $k | toString)) -}}
{{- $rot = append $rot $k -}}
{{- else if not $keptObj -}}
{{- $unread = append $unread $k -}}
{{- else if and (hasKey $kept $k) (ne (index $kept $k | toString) (index $sec $k | toString)) -}}
{{- $rotKept = append $rotKept $k -}}
{{- end -}}
{{- end -}}
{{- if $rot -}}
{{- fail (printf "tp-mcp-gateway: lite.secret sets %s to another value than the gateway's pods read now (or than the one recorded for this release), and this render also moves the gateway's keys to Secret %s, while the keys record (ConfigMap %s) stays on Secret %s until a render sees Secret %s hold them. A later render could then read the older value back, so a key does not change while the keys move. Upgrade first with %s unset, or set to its current value (this render copies the values the pods read), then set the new value in a separate upgrade. %s" (join ", " $rot) $nName $recName $record $nName (join ", " $rot) $umbrella) -}}
{{- end -}}
{{- if $unread -}}
{{- fail (printf "tp-mcp-gateway: lite.secret sets %s, and this render moves the gateway's keys to Secret %s, while the keys record (ConfigMap %s) stays on Secret %s, which cannot be read, so this render cannot tell which value of %s a later render in that Secret's mode would read. Re-create Secret %s with the keys the gateway runs with, and run it again. Or delete ConfigMap %s (kubectl -n %s delete configmap %s) and run it again: the render then compares with the Secret the pods read, and if that one holds another value it names the key to set there. %s" (join ", " $unread) $nName $recName $record (join ", " $unread) $record $recName $ns $recName $umbrella) -}}
{{- end -}}
{{- if $rotKept -}}
{{- fail (printf "tp-mcp-gateway: lite.secret sets %s to another value than Secret %s holds, and this render also moves the gateway's keys to Secret %s, while the keys record (ConfigMap %s) stays on Secret %s until a render sees Secret %s hold them. A later render in that Secret's mode would read its value back. Set %s in Secret %s to the value the gateway runs with, set the same value under lite.secret, and run it again. %s" (join ", " $rotKept) $record $nName $recName $record $nName (join ", " $rotKept) $record $umbrella) -}}
{{- end -}}
{{- end -}}
{{- /* 3: a generated value on a render that cannot see the cluster. */ -}}
{{- $keys := include "tp-mcp-gateway.liteKeysToGenerate" . -}}
{{- if and $keys (not $M.found) (not $rName) (not $nObj) (not (lookup "v1" "Secret" $ns $full)) (not (include "tp-mcp-gateway.clusterVisible" .)) -}}
{{- fail (printf "tp-mcp-gateway: this render cannot see the cluster (helm template, a client-side --dry-run, or a GitOps tool that renders with helm template), so it cannot reuse the lite gateway's secrets (%s) an installed release holds, and a value generated here would replace the installed one when the output is applied. Set lite.existingSecret to a Secret you create and keep (for an installed release, copy the current values into it first), or set each of them under lite.secret to a value you keep, or render with access to the cluster: helm install, helm upgrade, or --dry-run=server. When tibco-cp-mcp-hub installs this chart, the option is tp-mcp-gateway.lite.existingSecret." (join ", " (splitList " " $keys))) -}}
{{- end -}}
{{- /* PCP-27253: the keys-generation stamp lite-secret.yaml writes on the lite Secret. The Secret's own stamp
       when it already holds exactly the values this render writes and that stamp is above the full Secret's
       (an upgrade that changes nothing changes nothing); else one above the greater of the two. None when the
       Secret holds none of the keys (the option names a Secret), or when the render cannot see the cluster
       (it cannot read the stamps, and with nothing to generate the guard above has not probed). */ -}}
{{- $gen := "" -}}
{{- if not $op -}}
{{- $seen := or $M.found $rName (index $chartObjs $own) (index $chartObjs $full) -}}
{{- if or $seen (include "tp-mcp-gateway.clusterVisible" .) -}}
{{- $same := not (empty (index $chartObjs $own)) -}}
{{- range $k := $G -}}
{{- $w := "" -}}
{{- if has $k $inline -}}{{- $w = index $sec $k | toString -}}{{- else if hasKey $P $k -}}{{- $w = index $P $k | toString -}}{{- end -}}
{{- if or (not $w) (not (hasKey $N $k)) (ne (index $N $k | toString) $w) -}}{{- $same = false -}}{{- end -}}
{{- end -}}
{{- $gOwn := index $gens $own -}}{{- $gOther := index $gens $full -}}
{{- if and $same (gt $gOwn $gOther) -}}{{- $gen = toString $gOwn -}}{{- else -}}{{- $gen = toString (add1 (max $gOwn $gOther)) -}}{{- end -}}
{{- end -}}
{{- end -}}
{{- $_ := set . "tpMcpGatewayLiteKeys" (dict "P" $P "record" $record "gen" $gen) -}}
{{- end -}}
{{- end -}}

{{- /*
  PCP-27259: the tool-invocation RED metrics switches, resolved ONCE per template from
  global.otel.metrics. Every key falls back to the chart default, because a
  `helm upgrade --reuse-values` (the Hub's upgrade path) replays an older release's values that
  carry no such block, and push must still come on. Returns JSON (read it with fromJson):
    push       OTLP push on      (enabled, default true)   — Data Plane placement only
    scrape     scrape port on    (scrape.enabled, default false) — Data Plane placement only
    port       scrape port       (scrape.port, default 9464)
    endpoint   endpoint override ("" = otel-userapp-metrics from the o11y-service ConfigMap)
    interval   export interval in ms (>= 1000, the gateway's own floor)
    toolId · clientLabel · allowlist   the histogram tool_id opt-in and the client label/allow-list
  "Data Plane placement" = the orchestrator injected global.cp.dataplaneId. A standalone or
  CP-platform gateway has no DP collector, so both paths stay off there.
  Booleans compare as lower-cased strings, so a --set-string "False" reads the same as false.
  >>> KEEP IN SYNC: the body is BYTE-IDENTICAL to the twin define in the other chart
      (tp-mcp-gateway.redMetrics in templates/_helpers.tpl, mcp-stack.redMetrics in
      charts/mcp-stack/templates/_helpers.tpl). A sub-chart define is not callable from the
      parent, and the sub-chart sees only global.*, which is why it reads nothing else.
*/}}
{{- define "tp-mcp-gateway.redMetrics" -}}
{{- $g := .Values.global | default dict -}}
{{- $m := dig "otel" "metrics" dict $g | default dict -}}
{{- $s := dig "scrape" dict $m | default dict -}}
{{- $c := dig "clientLabel" dict $m | default dict -}}
{{- $dp := not (empty (dig "cp" "dataplaneId" "" $g)) -}}
{{- $push := and $dp (ne (lower (toString (dig "enabled" true $m))) "false") -}}
{{- $scrape := and $dp (eq (lower (toString (dig "enabled" false $s))) "true") -}}
{{- /* Each value is validated only while the path that uses it is on, so an inert value never fails an install. */ -}}
{{- $port := int (dig "port" 9464 $s) -}}
{{- if and $scrape (or (lt $port 1) (gt $port 65535)) -}}
{{- fail (printf "global.otel.metrics.scrape.port must be a TCP port (1-65535), got %v (PCP-27259)" (dig "port" 9464 $s)) -}}
{{- end -}}
{{- $interval := int (dig "exportIntervalMs" 60000 $m) -}}
{{- if and $push (lt $interval 1000) -}}
{{- fail (printf "global.otel.metrics.exportIntervalMs must be at least 1000 (ms); the gateway refuses to start below it, got %v (PCP-27259)" (dig "exportIntervalMs" 60000 $m)) -}}
{{- end -}}
{{- toJson (dict
      "push"        $push
      "scrape"      $scrape
      "port"        $port
      "endpoint"    (toString (dig "endpoint" "" $m | default ""))
      "interval"    $interval
      "toolId"      (eq (lower (toString (dig "histogramToolId" false $m))) "true")
      "clientLabel" (eq (lower (toString (dig "enabled" false $c))) "true")
      "allowlist"   (toString (dig "allowlist" "" $c | default ""))) -}}
{{- end -}}
