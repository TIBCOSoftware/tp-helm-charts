{{/*
  Copyright (c) 2023-2026. Cloud Software Group, Inc.
  This file is subject to the license terms contained
  in the license file that is distributed with this file.
*/}}

{{/* A fixed short name for the application. Can be different than the chart name */}}
{{- define "tp-cp-o11y.consts.appName" }}o11y-service{{ end -}}

{{- define "tp-cp-o11y-mcp-server.consts.appName" }}tp-o11y-mcp-server{{ end -}}

{{- define "tp-cp-o11y.fullname" }}o11y-service{{ end -}}

{{- define "tp-cp-o11y-dnsdomain-configmap" }}tp-cp-core-dnsdomains{{ end -}}

{{/*
    ===========================================================================
    SECTION: labels
    ===========================================================================
*/}}

{{/* Create chart name and version as used by the chart label. */}}
{{- define "tp-cp-o11y.shared.labels.chartLabelValue" -}}
{{- printf "%s-%s" .Chart.Name .Chart.Version | replace "+" "_" | trunc 63 | trimSuffix "-" -}}
{{- end -}}

{{/*
Create chart name and version as used by the chart label.
*/}}
{{- define "tp-cp-o11y.chart" -}}
{{- printf "%s-%s" .Chart.Name .Chart.Version | replace "+" "_" | trunc 63 | trimSuffix "-" }}
{{- end }}

{{- define "tp-cp-o11y.serviceAccountName" -}}
{{- if .Values.serviceAccount.create }}
{{- default (include "tp-cp-o11y.fullname" .) .Values.serviceAccount.name }}
{{- else }}
{{- tpl .Values.global.o11yservice.serviceAccount . }}
{{- end }}
{{- end }}

{{/**/}}
{{/*Common labels*/}}
{{/**/}}
{{/*{{- define "tp-cp-o11y.labels" -}}*/}}
{{/*helm.sh/chart: {{ include "tp-cp-o11y.chart" . }}*/}}
{{/*{{ include "tp-cp-o11y.shared.labels.selector" . }}*/}}
{{/*{{- if .Chart.AppVersion }}*/}}
{{/*app.kubernetes.io/version: {{ .Chart.AppVersion | quote }}*/}}
{{/*{{- end }}*/}}
{{/*app.kubernetes.io/managed-by: {{ .Release.Service }}*/}}
{{/*{{- end }}*/}}

{{/*
Selector labels used by the resources in this chart
*/}}
{{- define "tp-cp-o11y.shared.labels.selector" -}}
app.kubernetes.io/name: {{ include "tp-cp-o11y.consts.appName" . }}
app.kubernetes.io/instance: {{ .Release.Name }}
app.kubernetes.io/part-of: "o11y"
{{- end -}}

{{/*
Standard labels added to all resources created by this chart.
Includes labels used as selectors (i.e. template "labels.selector")
*/}}
{{- define "tp-cp-o11y.shared.labels.standard" -}}
{{ include  "tp-cp-o11y.shared.labels.selector" . }}
app.cloud.tibco.com/created-by: {{ include "tp-cp-o11y.consts.appName" . }}
helm.sh/chart: {{ include "tp-cp-o11y.shared.labels.chartLabelValue" . }}
app.kubernetes.io/version: {{ .Chart.AppVersion }}
{{- end -}}

{{- define "tp-cp-o11y.image.registry" }}
   {{- default "" .Values.global.tibco.containerRegistry.url }}
{{- end -}}

{{/* set repository based on the registry url. We will have different repo for each one. */}}
{{- define "tp-cp-o11y.image.repository" -}}
  {{- default "" .Values.global.tibco.containerRegistry.repository }}
{{- end -}}

{{- define "tp-cp-o11y.consts.cp.db.configuration" }}provider-cp-database-config{{ end -}}

{{/* Service account configured for control plane. fail if service account not exist */}}
{{- define "tp-cp-o11y.service-account-name" }}
{{- if .Values.serviceAccount }}
  {{- .Values.serviceAccount }}
{{- else }}
  {{- if empty .Values.global.tibco.serviceAccount -}}
    {{- "control-plane-sa" }}
  {{- else -}}
    {{- .Values.global.tibco.serviceAccount | quote }}
  {{- end }}
{{- end }}
{{- end }}

{{/* Image pull secret configured for control plane. default value empty */}}
{{- define "tp-cp-o11y.container-registry.secret" -}}
{{- if .Values.global.tibco.containerRegistry.secret -}}
{{- .Values.global.tibco.containerRegistry.secret -}}
{{- else if .Values.imagePullSecret -}}
{{- .Values.imagePullSecret -}}
{{- else if and .Values.global.tibco.containerRegistry.username .Values.global.tibco.containerRegistry.password -}}
{{- "tibco-container-registry-credentials" -}}
{{- end -}}
{{- end }}

{{/* Control plane instance Id. default value local */}}
{{- define "tp-cp-o11y.cp-instance-id" }}
  {{- default "" .Values.global.tibco.controlPlaneInstanceId }}
{{- end }}

{{/* Control plane OTEL service. default value otel-services */}}
{{- define "tp-cp-o11y.otel.services" -}}
   {{- "otel-services."}}{{ .Release.Namespace }}{{".svc.cluster.local" }}
{{- end }}

{{- define "tp-cp-o11y.cp-dp-url" -}}
  {{- if (include "tp-cp-o11y.isSingleNamespace" .) }}
    {{- "dp-%s."}}{{ .Release.Namespace }}{{".svc.cluster.local" -}}
  {{- else }}
    {{- "dp-%s."}}{{include "tp-cp-o11y.cp-instance-id" .}}{{"-tibco-sub-%s.svc.cluster.local" -}}
  {{- end -}}
{{ end -}}

{{- define "tp-cp-o11y.isSingleNamespace" }}
  {{- $isSubscriptionSingleNamespace := "" -}}
    {{- if .Values.global.tibco.useSingleNamespace -}}
        {{- $isSubscriptionSingleNamespace = "1" -}}
    {{- end -}}
  {{ $isSubscriptionSingleNamespace }}
{{- end }}

{{- define "tp-cp-o11y.CPCustomerEnv" }}
  {{- $isCPCustomerEnv := "false" -}}
    {{- if .Values.global.tibco.useSingleNamespace  -}}
        {{- $isCPCustomerEnv = "true" -}}
    {{- end -}}
  {{ $isCPCustomerEnv }}
{{- end }}

{{/* PVC configured for control plane. Fail if the pvc not exist */}}
{{- define "tp-cp-o11y.pvc-name" }}
{{- if empty .Values.global.external.storage.pvcName -}}
{{- "control-plane-pvc" }}
{{- else -}}
{{- .Values.global.external.storage.pvcName }}
{{- end }}
{{- end }}

{{/* Control plane enable or disable resource constraints */}}
{{- define "tp-cp-o11y.enableResourceConstraints" -}}
{{- default "false" .Values.global.tibco.enableResourceConstraints | quote }}
{{- end }}

{{/*
Expand the name of the chart.
*/}}
{{- define "tp-cp-o11y.name" -}}
{{- .Chart.Name | trunc 63 | trimSuffix "-" }}
{{- end }}

{{- define "tp-cp-o11y.component" -}}o11y-service{{- end }}

{{- define "tp-cp-o11y.part-of" -}}
{{- "tibco-platform" }}
{{- end }}

{{- define "tp-cp-o11y.team" -}}
{{- "cic-compute" }}
{{- end }}

{{/* A fixed short name for the application. Can be different than the chart name */}}
{{- define "tp-cp-o11y.appName" }}o11y-service{{ end -}}

{{/*
================================================================
                  SECTION LABELS
================================================================
*/}}

{{/*
Common labels
*/}}
{{- define "tp-cp-o11y.labels" -}}
helm.sh/chart: {{ include "tp-cp-o11y.chart" . }}
{{ include "tp-cp-o11y.selectorLabels" . }}
{{- if .Chart.AppVersion }}
app.kubernetes.io/version: {{ .Chart.AppVersion | quote }}
app.cloud.tibco.com/created-by: {{ include "tp-cp-o11y.team" .}}
platform.tibco.com/component: {{ include "tp-cp-o11y.component" . }}
platform.tibco.com/controlplane-instance-id: {{ include "tp-cp-o11y.cp-instance-id" . }}
{{- end }}
{{- end }}

{{/*
Selector labels
*/}}
{{- define "tp-cp-o11y.selectorLabels" -}}
app.kubernetes.io/name: {{ include "tp-cp-o11y.name" . }}
app.kubernetes.io/component: {{ include "tp-cp-o11y.component" . }}
app.kubernetes.io/instance: {{ .Release.Name }}
app.kubernetes.io/part-of: {{ include "tp-cp-o11y.part-of" . }}
app.kubernetes.io/managed-by: {{ .Release.Service }}
{{- end }}

{{/*
PCP-26412: Hawk quickquery listener (internal port) and its ingress NetworkPolicy.
The NetworkPolicy is the port's only trust boundary until PCP-26427, so every helper here fails
CLOSED: missing values (e.g. helm upgrade --reuse-values from a release that predates these keys)
fall back to the safe defaults, and an empty list never renders a rule without ports or sources.
Everything quickquery (port, env, NetworkPolicy, default-ingress opt-out label) renders only while
the gate is on, so the default render equals main (toggle off == master).
Rollout order: verify CNI enforcement -> gate on -> provider o11y. Rollback: provider querynode -> gate off.
*/}}

{{/* Fixed, not a value: the internal quickquery / PromQL listener. Since the drop-in (PCP-23735) no CP
client is pointed at it by the chart; the CP infra services reach o11y-service through qn-gateway. */}}
{{- define "tp-cp-o11y.hawkQuickQuery.port" }}7821{{ end -}}

{{- define "tp-cp-o11y.hawkQuickQuery.networkPolicyValues" -}}
{{- $hq := .Values.hawkQuickQuery | default dict -}}
{{- $hq.networkPolicy | default dict | toJson -}}
{{- end -}}

{{/* "true" unless explicitly disabled. */}}
{{- define "tp-cp-o11y.hawkQuickQuery.networkPolicyEnabled" -}}
{{- $np := include "tp-cp-o11y.hawkQuickQuery.networkPolicyValues" . | fromJson -}}
{{- if hasKey $np "enabled" }}{{ ne (toString $np.enabled) "false" }}{{ else }}true{{ end -}}
{{- end -}}

{{/* Pod ports other than the quickquery port, as a JSON list: the main port is always included. */}}
{{- define "tp-cp-o11y.hawkQuickQuery.openPorts" -}}
{{- $np := include "tp-cp-o11y.hawkQuickQuery.networkPolicyValues" . | fromJson -}}
{{- $ports := list (toString .Values.service.targetPort) -}}
{{- range ($np.otherPorts | default (list 8000 2020)) }}{{ $ports = append $ports (toString .) }}{{ end -}}
{{- range $ports -}}
{{- /* Canonical decimal only: a named port resolves by name, and a leading zero renders as YAML 1.1 octal. */ -}}
{{- if or (not (regexMatch "^[1-9][0-9]{0,4}$" .)) (gt (atoi .) 65535) -}}
{{- fail (printf "service.targetPort and hawkQuickQuery.networkPolicy.otherPorts must be numeric ports 1-65535 without leading zeros, got %q (a named or octal-looking port could resolve to the quickquery port)" .) -}}
{{- end -}}
{{- end -}}
{{- if has (include "tp-cp-o11y.hawkQuickQuery.port" .) $ports -}}
{{- fail "the quickquery port must not be in service.targetPort or hawkQuickQuery.networkPolicy.otherPorts" -}}
{{- end -}}
{{- /* PCP-28411: the querynode gateway ports have their own, narrower rules. */ -}}
{{- if or (has "9681" $ports) (has "9682" $ports) -}}
{{- fail "the querynode gateway ports 9681/9682 must not be in service.targetPort or hawkQuickQuery.networkPolicy.otherPorts" -}}
{{- end -}}
{{- $ports | uniq | toJson -}}
{{- end -}}

{{/* app.kubernetes.io/name values admitted to the quickquery port, as a JSON list (never empty). */}}
{{- define "tp-cp-o11y.hawkQuickQuery.clients" -}}
{{- $np := include "tp-cp-o11y.hawkQuickQuery.networkPolicyValues" . | fromJson -}}
{{- $np.clients | default (list "tp-cp-bw-webserver" "tp-cp-be-webserver" "tp-cp-orchestrator" "tp-cp-web-server") | toJson -}}
{{- end -}}

{{/*
Server gate (HAWK_QUICKQUERY_GATE): "on" or "off". An unquoted YAML 1.1 on/off arrives as a
boolean and is mapped back. Refuses an open gate without the NetworkPolicy, and refuses
global.tibco.metricsProvider=o11y with the gate closed (every client call would fail).
*/}}
{{- define "tp-cp-o11y.hawkQuickQuery.gate" -}}
{{- $hq := .Values.hawkQuickQuery | default dict -}}
{{- $raw := $hq.gate -}}
{{- $gate := "off" -}}
{{- if kindIs "bool" $raw }}{{ $gate = ternary "on" "off" $raw }}{{ else if not (kindIs "invalid" $raw) }}{{ $gate = $raw | toString | lower }}{{ end -}}
{{- if not (has $gate (list "on" "off")) -}}
{{- fail (printf "hawkQuickQuery.gate must be \"on\" or \"off\", got %q" $gate) -}}
{{- end -}}
{{- /* Port checks only while the gate is on: with it off the ports render nowhere, and a release
that never opted in (e.g. a named service.targetPort) must upgrade exactly as on main (Copilot, #11510). */ -}}
{{- if eq $gate "on" }}{{ $_ := include "tp-cp-o11y.hawkQuickQuery.openPorts" . }}{{ end -}}
{{- if and (eq $gate "on") (ne (include "tp-cp-o11y.hawkQuickQuery.networkPolicyEnabled" .) "true") -}}
{{- fail "hawkQuickQuery.gate=on requires hawkQuickQuery.networkPolicy.enabled=true (PCP-26412 release blocker)" -}}
{{- end -}}
{{- /* PCP-23735: metricsProvider=o11y no longer needs this gate: the infra services keep master's DSL
and reach o11y-service through the querynode gateway (qnGateway), not the :7821 PromQL route. */ -}}
{{- $gate -}}
{{- end -}}

{{/* "true" while the gate is on (runs every gate guard, so include it even when the answer is unused). */}}
{{- define "tp-cp-o11y.hawkQuickQuery.enabled" -}}
{{- eq (include "tp-cp-o11y.hawkQuickQuery.gate" .) "on" -}}
{{- end -}}

{{/* PCP-28411: "true" while o11y-service carries its own ingress policy (networkpolicy-quickquery.yaml)
and opts out of the namespace-wide default ingress: the :7821 quickquery gate or the querynode gateway
(:9681/:9682) is on. Must agree with tibco-cp-base "tibco-cp-base.defaultIngressSplit". */}}
{{- define "tp-cp-o11y.ingressPolicy.enabled" -}}
{{- or (eq (include "tp-cp-o11y.hawkQuickQuery.enabled" .) "true") (eq (include "tp-cp-o11y.qnGateway.enabled" .) "true") -}}
{{- end -}}

{{/*
PCP-27125 / PCP-28411: querynode gateway, served in-process by o11y-service (qn-gateway.yaml holds the
routes ConfigMap and the :9681 Service; deployment.yaml the env and ports). Everything renders only while
global.tibco.metricsProviderCapabilities is non-empty or metricsProvider=o11y; tibco-cp-base validates the
list (tibco-cp-base.metricsProviderCapabilities) and fails the render on anything but bw5.
*/}}
{{- define "tp-cp-o11y.qnGateway.appName" }}qn-gateway{{ end -}}

{{- define "tp-cp-o11y.qnGateway.capabilities" -}}
{{- $raw := dig "tibco" "metricsProviderCapabilities" (list) .Values.global -}}
{{- $out := list -}}
{{- if kindIs "slice" $raw }}{{ range $raw }}{{ $out = append $out (. | toString | trim | lower) }}{{ end }}{{ end -}}
{{- $out | uniq | toJson -}}
{{- end -}}

{{/* PCP-23735: "true" while global.tibco.metricsProvider is o11y (tibco-cp-base / tp-cp-core validate
the value). The CP infra services then reach o11y-service through the gateway with master's DSL. */}}
{{- define "tp-cp-o11y.qnGateway.infra" -}}
{{- eq (dig "tibco" "metricsProvider" "querynode" .Values.global | toString | lower) "o11y" -}}
{{- end -}}

{{/* Must agree with tp-cp-core "tpcontrol-plane.consts.queryNodeHost" (which points the key at the gateway). */}}
{{- define "tp-cp-o11y.qnGateway.enabled" -}}
{{- or (gt (len (include "tp-cp-o11y.qnGateway.capabilities" . | fromJsonArray)) 0) (eq (include "tp-cp-o11y.qnGateway.infra" .) "true") -}}
{{- end -}}

{{- define "tp-cp-o11y.qnGateway.values" -}}
{{- .Values.qnGateway | default dict | toJson -}}
{{- end -}}

{{/*
The route table: one serve rule per listed capability, everything else relays (fail-safe == master).
bw5 also serves the shared Hawk tables (TRA statecode / microagent state filtered by domain only),
but only for bw-webserver's own requests: that is how BW5 asks for them (certified table, PCP-27099).
qnGateway.routes replaces the rendered table.
*/}}
{{- define "tp-cp-o11y.qnGateway.routes" -}}
{{- $gw := include "tp-cp-o11y.qnGateway.values" . | fromJson -}}
{{- if $gw.routes -}}
{{- if not (kindIs "string" $gw.routes) -}}
{{- fail "tp-cp-o11y.qnGateway.routes must be a string holding a complete routes.yaml (use a YAML block scalar: routes: |)" -}}
{{- end -}}
{{- $gw.routes -}}
{{- else -}}
default: relay
{{- $caps := include "tp-cp-o11y.qnGateway.capabilities" . | fromJsonArray }}
rules:
{{- if eq (include "tp-cp-o11y.qnGateway.infra" .) "true" }}
- name: infra-serve
  capabilities: [infra]
  action: serve
- name: hawk-domain-serve
  capabilities: [hawk-domain]
  callers: [cp-orchestrator, cp-cronjobs]
  action: serve
{{- end }}
{{- if has "bw5" $caps }}
- name: bw5-serve
  capabilities: [bw5]
  action: serve
- name: bw5-shared-serve
  capabilities: [hawk-shared]
  callers: [bw-webserver]
  action: serve
{{- end }}
{{- end }}
{{- end -}}

{{/* app.kubernetes.io/name values admitted to :9681, as a JSON list (never empty). */}}
{{- define "tp-cp-o11y.qnGateway.clients" -}}
{{- $gw := include "tp-cp-o11y.qnGateway.values" . | fromJson -}}
{{- $np := $gw.networkPolicy | default dict -}}
{{- $np.clients | default (list "tp-cp-bw-webserver" "tp-cp-be-webserver" "tp-cp-web-server" "tp-cp-orchestrator" "msg-webserver" "tp-cp-bc-webserver" "tp-cp-bpm-webserver" "tp-cp-sb-webserver") | toJson -}}
{{- end -}}

{{/* app.kubernetes.io/name values admitted to the admin port :9682, as a JSON list (never empty). */}}
{{- define "tp-cp-o11y.qnGateway.adminClients" -}}
{{- $gw := include "tp-cp-o11y.qnGateway.values" . | fromJson -}}
{{- $np := $gw.networkPolicy | default dict -}}
{{- $np.adminClients | default (list "tp-cp-prometheus") | toJson -}}
{{- end -}}

{{- define "tp-cp-o11y.qnGateway.labels.selector" -}}
app.kubernetes.io/name: {{ include "tp-cp-o11y.qnGateway.appName" . }}
app.kubernetes.io/instance: {{ .Release.Name }}
app.kubernetes.io/part-of: "o11y"
{{- end -}}

{{- define "tp-cp-o11y.qnGateway.labels.standard" -}}
{{ include "tp-cp-o11y.qnGateway.labels.selector" . }}
app.cloud.tibco.com/created-by: {{ include "tp-cp-o11y.consts.appName" . }}
helm.sh/chart: {{ include "tp-cp-o11y.shared.labels.chartLabelValue" . }}
app.kubernetes.io/version: {{ .Chart.AppVersion }}
{{- end -}}

{{/* The real querynode the gateway relays to (tibco-cp-hawk's headless Service, same namespace). */}}
{{- define "tp-cp-o11y.qnGateway.querynodeServiceName" }}querynode.{{ .Release.Namespace }}.svc.cluster.local{{ end -}}
