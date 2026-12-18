{{/*
  Copyright (c) 2023-2026. Cloud Software Group, Inc.
  This file is subject to the license terms contained
  in the license file that is distributed with this file.
*/}}

{{/*
================================================================
                  SECTION COMMON VARS
================================================================   
*/}}
{{/*
Expand the name of the chart.
*/}}
{{- define "tibco-cp-base.name" -}}
{{- .Chart.Name | trunc 63 | trimSuffix "-" }}
{{- end }}

{{/*
Create chart name and version as used by the chart label.
*/}}
{{- define "tibco-cp-base.chart" -}}
{{- printf "%s-%s" .Chart.Name .Chart.Version | replace "+" "_" | trunc 63 | trimSuffix "-" }}
{{- end }}

{{- define "tibco-cp-base.component" -}}tibco-cp-base{{- end }}

{{- define "tibco-cp-base.part-of" -}}
{{- "tibco-platform" }}
{{- end }}

{{- define "tibco-cp-base.team" -}}
{{- "cic-compute" }}
{{- end }}

{{- define "tibco-cp-base.appName" -}}
{{- "cp-base" }}
{{- end }}

{{- define "tibco-cp-base.cp-instance-id" -}}
{{- .Values.global.tibco.controlPlaneInstanceId }}
{{- end }}

{{/* Use to distinguish cluster level resources and shared resources across multiple control plane instances in a cluster */}}
{{- define "tibco-cp-base.globalResourceName" }}{{ include "tibco-cp-base.appName" . }}-{{ include "tibco-cp-base.cp-instance-id" . }}{{ end -}}

{{- define "tibco-cp-base.serviceAccount" -}}
{{- if empty .Values.global.tibco.serviceAccount -}}
{{- "control-plane-sa" }}
{{- else -}}
{{- .Values.global.tibco.serviceAccount | quote }}
{{- end }}
{{- end }}

{{- define "tibco-cp-base.pvc" -}}
{{- default "control-plane-pvc" .Values.global.external.storage.pvcName }}
{{- end }}

{{- define "tibco-cp-base.env" -}}
{{- "cp-env" }}
{{- end }}

{{- define "tibco-cp-base.otel.config" -}}
{{- "cp-otel-service" }}
{{- end }}

{{- define "tibco-cp-base.otel.secret" -}}
{{- "cp-otel-service" }}
{{- end }}

{{- define "tibco-cp-base.otel.services" -}}
{{- "otel-services" }}
{{- end }}

{{- define "tibco-cp-base.container-registry.secret" -}}
{{- if .Values.global.tibco.containerRegistry.secret -}}
{{- .Values.global.tibco.containerRegistry.secret -}}
{{- else if and .Values.global.tibco.containerRegistry.username .Values.global.tibco.containerRegistry.password -}}
{{- "tibco-container-registry-credentials" -}}
{{- end -}}
{{- end }}

{{- define "tibco-cp-base.imageCredential" }}
{{- with .Values.global.tibco.containerRegistry }}
{{- if .username  }}
{{- if .password }}
{{- printf "{\"auths\":{\"%s\":{\"username\":\"%s\",\"password\":\"%s\",\"auth\":\"%s\"}}}" .url .username .password (printf "%s:%s" .username .password | b64enc) | b64enc }}
{{- end }}
{{- end }}
{{- end }}
{{- end }}

{{/* Node Cidr for the cluster */}}
{{- define "tibco-cp-base.nodeCIDR" }}
{{- .Values.global.external.clusterInfo.nodeCIDR -}}
{{- end }}

{{/* Pod Cidr for the cluster */}}
{{- define "tibco-cp-base.podCIDR" }}
{{- if .Values.global.tibco.createNetworkPolicy }}
{{- if empty .Values.global.external.clusterInfo.podCIDR }}
{{- .Values.global.external.clusterInfo.nodeCIDR }}
{{- else }}
{{- .Values.global.external.clusterInfo.podCIDR }}
{{- end }}
{{- end }}
{{- end }}

{{/* Service Cidr for the cluster */}}
{{- define "tibco-cp-base.serviceCIDR" }}
{{- .Values.global.external.clusterInfo.serviceCIDR }}
{{- end }}


{{/*
================================================================
                  SECTION LABELS
================================================================   
*/}}

{{/*
Common labels
*/}}
{{- define "tibco-cp-base.labels" -}}
helm.sh/chart: {{ include "tibco-cp-base.chart" . }}
{{ include "tibco-cp-base.selectorLabels" . }}
{{- if .Chart.AppVersion }}
app.kubernetes.io/version: {{ .Chart.AppVersion | quote }}
app.cloud.tibco.com/created-by: {{ include "tibco-cp-base.team" .}}
{{- end }}
platform.tibco.com/controlplane-instance-id: {{ include "tibco-cp-base.cp-instance-id" . }}
{{- end }}

{{/*
Selector labels
*/}}
{{- define "tibco-cp-base.selectorLabels" -}}
app.kubernetes.io/name: {{ include "tibco-cp-base.name" . }}
app.kubernetes.io/component: {{ include "tibco-cp-base.component" . }}
app.kubernetes.io/instance: {{ .Release.Name }}
app.kubernetes.io/part-of: {{ include "tibco-cp-base.part-of" . }}
app.kubernetes.io/managed-by: {{ .Release.Service }}
{{- end }}

{{/*
PCP-26412: "true" while the tp-cp-o11y Hawk quickquery gate is on. Mirrors
tp-cp-o11y.hawkQuickQuery.gate, which validates the value and maps a YAML boolean back to on/off;
the o11y pod carries its default-ingress opt-out label under exactly the same condition.
Deliberately NOT conditioned on tp-cp-o11y.enabled: helm ignores a non-bool dependency condition
(enabled: "false" still renders the subchart), so any such check here could disagree with the
subchart and leave the labelled pod under the all-ports "default" ingress (7821 open to every CP
pod). Splitting with o11y disabled is harmless: no pod carries the label, so "default-ingress"
admits exactly what "default" did.
*/}}
{{- define "tibco-cp-base.o11yQuickQueryEnabled" -}}
{{- $o11y := index .Values "tp-cp-o11y" | default dict -}}
{{- $hq := $o11y.hawkQuickQuery | default dict -}}
{{- $gate := "off" -}}
{{- if kindIs "bool" $hq.gate }}{{ $gate = ternary "on" "off" $hq.gate }}{{ else if not (kindIs "invalid" $hq.gate) }}{{ $gate = $hq.gate | toString | lower }}{{ end -}}
{{- eq $gate "on" -}}
{{- end -}}

{{/*
PCP-27125: global.tibco.metricsProviderCapabilities, validated and normalised, as a JSON list.
Valid names: bw5. "be" is refused until o11y-service compiles BE's range / GROUP BY queries: the
gateway would relay most of them anyway, so listing it would claim a cutover that does not happen.
tp-cp-core (TP_CP_QUERYNODE_HOST) and tp-cp-o11y (the gateway) read the raw value: every value they
can see has passed this check (validate-metrics-provider.yaml fails the whole render otherwise).
*/}}
{{- define "tibco-cp-base.metricsProviderCapabilities" -}}
{{- $raw := dig "tibco" "metricsProviderCapabilities" (list) .Values.global -}}
{{- if kindIs "invalid" $raw }}{{ $raw = list }}{{ end -}}
{{- if not (kindIs "slice" $raw) -}}
{{- fail (printf "global.tibco.metricsProviderCapabilities must be a list, e.g. [bw5], got %v" $raw) -}}
{{- end -}}
{{- $out := list -}}
{{- range $raw -}}
{{- $c := . | toString | trim | lower -}}
{{- if eq $c "be" -}}
{{- fail "global.tibco.metricsProviderCapabilities: be is not supported yet (o11y-service does not compile BE's range / GROUP BY queries); BE stays relayed to querynode" -}}
{{- end -}}
{{- if not (has $c (list "bw5")) -}}
{{- fail (printf "global.tibco.metricsProviderCapabilities: unknown capability %q (valid: bw5)" $c) -}}
{{- end -}}
{{- $out = append $out $c -}}
{{- end -}}
{{- $out | uniq | toJson -}}
{{- end -}}

{{/*
PCP-27125: "true" while some pod opts out of the namespace-wide default ingress
(networking.platform.tibco.com/default-ingress=disable): o11y-service with the quickquery gate on or
the querynode gateway on (PCP-28411: served in-process by o11y-service). It carries its own per-port
ingress policy; "default" must then be split so it stops admitting it on every port. Must agree with
tp-cp-o11y "tp-cp-o11y.ingressPolicy.enabled".
*/}}
{{- define "tibco-cp-base.defaultIngressSplit" -}}
{{- or (eq (include "tibco-cp-base.o11yQuickQueryEnabled" .) "true") (eq (include "tibco-cp-base.qnGatewayEnabled" .) "true") -}}
{{- end -}}

{{/*
PCP-27125 / PCP-23735: "true" while the querynode gateway is on (in o11y-service, PCP-28411): a capability is listed in
metricsProviderCapabilities, or global.tibco.metricsProvider=o11y (the infra services reach
o11y-service through the gateway with master's DSL). Must agree with tp-cp-o11y
"tp-cp-o11y.qnGateway.enabled" and tp-cp-core "tpcontrol-plane.consts.queryNodeHost".
*/}}
{{- define "tibco-cp-base.qnGatewayEnabled" -}}
{{- $provider := .Values.global.tibco.metricsProvider | default "querynode" | toString | lower -}}
{{- or (gt (len (include "tibco-cp-base.metricsProviderCapabilities" . | fromJsonArray)) 0) (eq $provider "o11y") -}}
{{- end -}}

{{/* Egress to the Kubernetes API server (the "kubernetes-api" policy). */}}
{{- define "tibco-cp-base.kubernetesApiEgress" -}}
- to:
  - namespaceSelector: {}
    podSelector:
      matchLabels:
        component: kube-apiserver
  - ipBlock:
      cidr: {{ include "tibco-cp-base.nodeCIDR" . }}
  - ipBlock:
      cidr: {{ include "tibco-cp-base.serviceCIDR" . }}
  {{- if ne (include "tibco-cp-base.nodeCIDR" . ) (include "tibco-cp-base.podCIDR" . ) }}
  - ipBlock:
      cidr: {{ include "tibco-cp-base.podCIDR" . }}
  {{- end }}
  {{- if and .Values.global.tibco.networkPolicy.kubeApiServer.CIDR .Values.global.tibco.networkPolicy.kubeApiServer.port }}
  - ipBlock:
      cidr: {{ .Values.global.tibco.networkPolicy.kubeApiServer.CIDR }}
  {{- end }}
  ports:
  - protocol: TCP
    port: 443
  - protocol: TCP
    port: {{ .Values.global.tibco.networkPolicy.kubeApiServer.port | default 6443 }}
{{- end }}

{{/*
The database engine this Control Plane runs against, as "oracle" or "postgres".

Defined once at the umbrella level and called from the subcharts, in the same way as
tibco-cp-base.otel.services. Helm's template namespace is flat, so a per-chart copy of
this expression is not scoped to that chart -- two charts defining the same name silently
resolve to whichever one wins, and the engine is the last thing that should be decided
that way.

dig, because global.external may be absent entirely when a subchart is rendered with a
partial context; the "" floor then feeds default. Note the toString: without it an absent
key reaches default as nil and renders the literal string "<nil>", which is neither engine
and compares equal to neither. toString also has to run BEFORE default, because default
treats false, 0 and the YAML 1.1 booleans as empty -- an unquoted `db_type: no` would
otherwise arrive as false and silently resolve to postgres.

Usage, with the ROOT context:  {{ include "tibco-cp-base.db.engine" . }}
From a helper taking a dict:   {{ include "tibco-cp-base.db.engine" .root }}
*/}}
{{- define "tibco-cp-base.db.engine" -}}
{{- (dig "external" "db_type" "" .Values.global) | toString | default "postgres" -}}
{{- end }}

{{/*
The key the service password is stored under, which differs per engine because the two
schema runners write different Secrets: oracle-helper.bash writes DB_PASSWORD into
<service>-oracle-credential, postgres-helper.bash writes PGPASSWORD into
<service>-postgres-credential. The key therefore has to travel with the Secret name --
mounting the wrong one resolves to nothing, and since these secretKeyRefs are not
optional the pod stops at CreateContainerConfigError.
*/}}
{{- define "tibco-cp-base.db.passwordKey" -}}
{{- if eq (include "tibco-cp-base.db.engine" .) "oracle" -}}DB_PASSWORD{{- else -}}PGPASSWORD{{- end -}}
{{- end }}

{{/*
The secretKeyRef name/key pair for one service's database password.

Both runners name the Secret <service>-<engine>-credential, so the engine substitutes
directly into the name rather than needing a branch; only the key differs, and that is
tibco-cp-base.db.passwordKey.

Usage: {{- include "tibco-cp-base.db.credentialRef" (dict "root" $ "service" "tscorch") | nindent 18 }}
*/}}
{{- define "tibco-cp-base.db.credentialRef" -}}
name: {{ .service }}-{{ include "tibco-cp-base.db.engine" .root }}-credential
key: {{ include "tibco-cp-base.db.passwordKey" .root }}
{{- end }}

{{/*
Oracle TLS for the schema runner (core-cp-scripts oracle-helper.bash).

global.external.db_ssl_mode carries the same contract on the oracle arm as on postgres, but
only two values have a walletless SQL*Plus equivalent: disable (plain TCP, //host:port/svc)
and verify-full (tcps://host:port/svc?ssl_server_dn_match=on, checked against the CA bundle).
There is no wallet, so verify-full trusts exactly one file: the CA PEM from the Secret named
by global.tibco.db_ssl_root_cert_secretname, mounted by subPath OVER the system bundle at
/etc/ssl/certs/ca-certificates.crt. db_port must then be the TCPS listener: TCPS sent to a
plain TCP port is ORA-28864, a host missing from the certificate SAN is ORA-29002 and an
untrusted CA is ORA-29024 -- configuration errors that no retry resolves.

Emitted only into the containers that run db-helper.bash -- the schema-management Job, the
jobs-cleanup delete Job and the check-schema-version init containers -- never into an
application container. Every call site gates the mount and the volume on the SAME
tibco-cp-base.db.oracleTls.enabled, so a pod can never carry one without the other. The
volume is named oracle-db-ca so it cannot collide with the db-ssl-cert-vol the application
pods already declare whenever db_ssl_mode is not disable.

mode normalises the same way the runner's ${DB_SSL_MODE:-disable} does: unset is disable.
toString runs before default for the reason given on tibco-cp-base.db.engine. Nothing else is
normalised -- the comparison is case-sensitive, so Verify-Full is refused. An EXPLICIT empty
string is refused by validate rather than read as disable: the application pods gate their
own TLS on `ne db_ssl_mode "disable"`, which reads empty as TLS-on, so empty would leave the
runner on plain TCP and the applications on TCPS against the same db_port.

Usage, with the ROOT context:
  {{- if include "tibco-cp-base.db.oracleTls.enabled" $ }}
  {{- include "tibco-cp-base.db.oracleTls.volumeMount" $ | nindent 10 }}
  {{- end }}
*/}}
{{- define "tibco-cp-base.db.oracleTls.mode" -}}
{{- (dig "external" "db_ssl_mode" "" .Values.global) | toString | default "disable" -}}
{{- end }}

{{/* "true" on the oracle arm with db_ssl_mode verify-full, otherwise empty. */}}
{{- define "tibco-cp-base.db.oracleTls.enabled" -}}
{{- if and (eq (include "tibco-cp-base.db.engine" .) "oracle") (eq (include "tibco-cp-base.db.oracleTls.mode" .) "verify-full") -}}true{{- end -}}
{{- end }}

{{/*
DB_SSL_MODE for a runner container that does not already project it. NOT for the
schema-management Job, which sets DB_SSL_MODE on both arms itself: a second env entry of the
same name is accepted by the API server and the last one silently wins.
*/}}
{{- define "tibco-cp-base.db.oracleTls.env" -}}
- name: DB_SSL_MODE
  value: "verify-full"
{{- end }}

{{- define "tibco-cp-base.db.oracleTls.volumeMount" -}}
- name: oracle-db-ca
  mountPath: /etc/ssl/certs/ca-certificates.crt
  subPath: {{ (dig "tibco" "db_ssl_root_cert_filename" "" .Values.global) | toString | default "db_ssl_root.cert" }}
  readOnly: true
{{- end }}

{{/*
Not optional: with a subPath mount, a missing Secret or key has to stop the pod at
ContainerCreating rather than hand the runner a bundle that is not the CA it was told to use.
*/}}
{{- define "tibco-cp-base.db.oracleTls.volume" -}}
- name: oracle-db-ca
  secret:
    secretName: {{ (dig "tibco" "db_ssl_root_cert_secretname" "" .Values.global) | toString }}
{{- end }}

{{/*
Render guards, included once from the unconditional oracle block in tp-cp-core's jobs.yaml so
they run on every Oracle install, whether or not the schema-management Job itself renders.
Silent on postgres, where every db_ssl_mode keeps its existing meaning.
*/}}
{{- define "tibco-cp-base.db.oracleTls.validate" -}}
{{- if eq (include "tibco-cp-base.db.engine" .) "oracle" }}
{{- $mode := include "tibco-cp-base.db.oracleTls.mode" . }}
{{- $raw := dig "external" "db_ssl_mode" nil .Values.global }}
{{- if and (kindIs "string" $raw) (eq $raw "") }}
{{- fail "global.external.db_ssl_mode is an empty string with global.external.db_type=oracle; set it to disable or verify-full explicitly. Empty is ambiguous on this arm: the schema runner reads it as disable while the application pods read anything but disable as TLS-on, so the two would dial the same db_port differently." }}
{{- end }}
{{- if not (has $mode (list "disable" "verify-full")) }}
{{- fail (printf "global.external.db_ssl_mode must be one of [disable verify-full] with global.external.db_type=oracle; got %q. The Oracle schema runner connects over plain TCP for disable, or over TCPS with ssl_server_dn_match=on for verify-full, trusting only the CA PEM in the Secret named by global.tibco.db_ssl_root_cert_secretname. require, verify-ca, allow and prefer have no walletless SQL*Plus equivalent and would fail inside the schema-management Job and every check-sql-schema-version init container. The value is case-sensitive. With verify-full, db_port must be the TCPS listener." $mode) }}
{{- end }}
{{- if and (eq $mode "verify-full") (not ((dig "tibco" "db_ssl_root_cert_secretname" "" .Values.global) | toString)) }}
{{- fail "global.tibco.db_ssl_root_cert_secretname is empty; with global.external.db_type=oracle and global.external.db_ssl_mode=verify-full it must name a Secret holding the database CA certificate (PEM) under the key named by global.tibco.db_ssl_root_cert_filename (db_ssl_root.cert by default). That file is mounted over the system CA bundle in every container that runs the schema runner, and is the only certificate SQL*Plus trusts for the TCPS connection." }}
{{- end }}
{{- end }}
{{- end }}
