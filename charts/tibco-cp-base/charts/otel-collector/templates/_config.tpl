{{/*
  Copyright (c) 2023-2025. Cloud Software Group, Inc.
  This file is subject to the license terms contained
  in the license file that is distributed with this file.
*/}}

{{- define "otel-collector.otelsdkotlp.traces" -}}
traces:
  processors:
    - batch:
        exporter:
          otlp:
            protocol: http/protobuf
            endpoint: {{ default .Values.internalTelemetryViaOTLP.endpoint .Values.internalTelemetryViaOTLP.traces.endpoint }}
            {{- if or .Values.internalTelemetryViaOTLP.headers .Values.internalTelemetryViaOTLP.traces.headers }}
            headers:
              {{- toYaml (default .Values.internalTelemetryViaOTLP.headers .Values.internalTelemetryViaOTLP.traces.headers) | nindent 14 }}
            {{- end }}
{{- end }}

{{- define "otel-collector.otelsdkotlp.metrics" -}}
metrics:
  readers:
    - periodic:
        exporter:
          otlp:
            protocol: http/protobuf
            endpoint: {{ default .Values.internalTelemetryViaOTLP.endpoint .Values.internalTelemetryViaOTLP.metrics.endpoint }}
            {{- if or .Values.internalTelemetryViaOTLP.headers .Values.internalTelemetryViaOTLP.metrics.headers }}
            headers:
              {{- toYaml (default .Values.internalTelemetryViaOTLP.headers .Values.internalTelemetryViaOTLP.metrics.headers) | nindent 14 }}
            {{- end }}
{{- end }}

{{- define "otel-collector.metrics.prometheus" -}}
metrics:
  readers:
    - pull:
        exporter:
          prometheus:
            host: {{ .address._0 | replace "{env!" "{env:" }}
            port: {{ .address._1 }}
            {{- if .Values.config.service.telemetry.resource }}
            with_resource_constant_labels:
              included:
              {{- range (keys .Values.config.service.telemetry.resource | sortAlpha) }}
              - {{ println . }}
              {{- end }}
            {{- end }}
{{- end }}

{{- define "otel-collector.otelsdkotlp.logs" -}}
logs:
  processors:
    - batch:
        exporter:
          otlp:
            protocol: http/protobuf
            endpoint: {{ default .Values.internalTelemetryViaOTLP.endpoint .Values.internalTelemetryViaOTLP.logs.endpoint }}
            {{- if or .Values.internalTelemetryViaOTLP.headers .Values.internalTelemetryViaOTLP.logs.headers }}
            headers:
              {{- toYaml (default .Values.internalTelemetryViaOTLP.headers .Values.internalTelemetryViaOTLP.logs.headers) | nindent 14 }}
            {{- end }}
{{- end }}

{{/*
Route the logs/audit pipeline to the audit store selected by
global.external.auditserver.mode (validated in tibco-cp-base's _audit.tpl).
  es        no change: elasticsearch/audit stays, the config renders byte-identical.
  quickwit  elasticsearch/audit is removed (it would crash-loop the collector without
            CP_AUDITSERVER_URL); logs/audit exports to forward/audit-quickwit instead, and
            a logs/audit-quickwit pipeline applies transform/audit-time and exports to
            otlp_http/quickwit on Quickwit's OTLP/HTTP ingest (<REST base>/api/v1/otlp/v1/logs).
            The ES-only transform/es-bodymap is dropped from logs/audit and
            transform/audit-stamps is added after transform/audit-attrs (see below).
            count/audit -> metrics/audit is untouched and sees the export time, as in es.
The target index is the Quickwit OTLP default unless auditserver.quickwit.index is set.
Any other mode fails the render here, so it can never silently fall back to es (e.g. a
"dual" accepted upstream but not routed). Mutates the passed config dict in place.
*/}}
{{- define "otel-collector.applyAuditStore" -}}
{{- $audit := dig "external" "auditserver" dict (.Values.global | default dict) -}}
{{- $mode := $audit.mode | default "es" -}}
{{- if not (has $mode (list "es" "quickwit")) -}}
{{- fail (printf "global.external.auditserver.mode=%s is not routed by the otel-collector; use es or quickwit" $mode) -}}
{{- end -}}
{{- if eq $mode "quickwit" -}}
{{- range list "processors" "exporters" "connectors" -}}
{{- if not (index $.config .) -}}
{{- $_ := set $.config . dict -}}
{{- end -}}
{{- end -}}
{{- $_ := set .config.processors "transform/audit-stamps" (include "otel-collector.auditStamps" . | fromYaml) -}}
{{- $exporters := .config.exporters -}}
{{- $_ := unset $exporters "elasticsearch/audit" -}}
{{- /* Options set under otel-collector.config.exporters["otlp_http/quickwit"] (e.g. tls.ca_file
     for a private-CA HTTPS Quickwit, sending_queue.queue_size) override these defaults;
     the endpoint and the index header always follow the auditserver contract. */ -}}
{{- $qw := dict
      "sending_queue" (dict "enabled" true)
      "retry_on_failure" (dict "enabled" true "initial_interval" "5s" "max_interval" "30s" "max_elapsed_time" "300s") -}}
{{- $qw = mergeOverwrite $qw (deepCopy (index $exporters "otlp_http/quickwit" | default dict)) -}}
{{- $_ := set $qw "endpoint" "${env:CP_AUDITSERVER_QUICKWIT_URL}/api/v1/otlp" -}}
{{- $_ := unset $qw "logs_endpoint" -}}{{- /* it would take precedence over endpoint */ -}}
{{- /* HTTP header names are case-insensitive: drop every spelling of the reserved one. */ -}}
{{- $headers := dict -}}
{{- range $k, $v := ($qw.headers | default dict) -}}
{{- if ne (lower $k) "qw-otel-logs-index" -}}
{{- $_ := set $headers $k $v -}}
{{- end -}}
{{- end -}}
{{- with dig "quickwit" "index" "" $audit -}}
{{- $_ := set $headers "qw-otel-logs-index" . -}}
{{- end -}}
{{- if $headers -}}
{{- $_ := set $qw "headers" $headers -}}
{{- else -}}
{{- $_ := unset $qw "headers" -}}
{{- end -}}
{{- $_ := set $exporters "otlp_http/quickwit" $qw -}}
{{- with dig "service" "pipelines" "logs/audit" dict .config -}}
{{- $routed := list -}}
{{- range without (.exporters | default list) "forward/audit-quickwit" -}}
{{- $routed = append $routed (ternary "forward/audit-quickwit" . (eq . "elasticsearch/audit")) -}}
{{- end -}}
{{- if not (has "forward/audit-quickwit" $routed) -}}
{{- $routed = prepend $routed "forward/audit-quickwit" -}}
{{- end -}}
{{- $_ := set . "exporters" $routed -}}
{{- $procs := list -}}
{{- range without (.processors | default list) "transform/es-bodymap" "transform/audit-stamps" -}}
{{- $procs = append $procs . -}}
{{- if eq . "transform/audit-attrs" -}}
{{- $procs = append $procs "transform/audit-stamps" -}}
{{- end -}}
{{- end -}}
{{- /* Fail closed: a processors override without transform/audit-attrs must not
     silently drop the tenant stamps, so they then run first. */ -}}
{{- if not (has "transform/audit-stamps" $procs) -}}
{{- $procs = prepend $procs "transform/audit-stamps" -}}
{{- end -}}
{{- $_ := set . "processors" $procs -}}
{{- /* The Quickwit branch exists only alongside logs/audit (which feeds its forward
     connector): with logs/audit disabled (config null override), a dangling forward
     receiver would stop the whole collector from starting. */ -}}
{{- $_ := set $.config.processors "transform/audit-time" (include "otel-collector.auditTime" $ | fromYaml) -}}
{{- $_ := set $.config.connectors "forward/audit-quickwit" dict -}}
{{- $_ := set $.config.service.pipelines "logs/audit-quickwit" (dict
      "receivers" (list "forward/audit-quickwit")
      "processors" (list "transform/audit-time")
      "exporters" (list "otlp_http/quickwit")) -}}
{{- end -}}
{{- end -}}
{{- end }}

{{/*
transform/audit-stamps (quickwit mode only): promote the server-set tenant
stamps to flat, single-valued log attributes (attributes.stamp_*). Quickwit has no nested
type, so body.extra_props[{prop_name, prop_value}] is flattened at index time and a
free-form prop could otherwise satisfy a tenant filter; the otel-logs attributes field is
json + raw tokenizer, unlike body. Rules:
  - stamp_* attributes sent by the producer are deleted first, never trusted;
  - Scope / SubscriptionId / DataPlaneId: exact-case prop_name, scanned at extra_props
    indices 0..3 only (where o11y's collectExtraProps puts these stamps, ahead of any
    free-form prop), first match wins; free-form copies of these names are blocked
    server-side by o11y-service;
  - trans_status / service_name: the top-level body fields (not access-scope fields);
  - a missing stamp leaves the attribute ABSENT; a stamp PRESENT with an empty value is
    written as "__empty__" (ES still counts an empty-valued stamp as present, e.g. for
    the reader's "no SubscriptionId stamp" rule), so the attribute is never "";
  - values are LOWERCASED: raw is case-sensitive, ES matches these stamps through a
    lowercase normalizer, and the reader lowercases its query values, so a negated
    gate (e.g. Scope != SUB) cannot fail open on a mixed-case stamp.
The CP audit body fields (o11y ExportToOtel kvlist) get the same treatment as filter fields:
body.<key> -> attributes.audit_<key> (producer audit_* deleted first, strings only, absent
stays absent, "" -> "__empty__", lowercased; the body keeps the original case for display).
trans_ts / create_ts are promoted verbatim (ISO-8601 Z strings, not lowercased) so the
display/export; the Quickwit record timestamp itself is set from trans_ts by transform/audit-time.
trans_desp (free text) stays body-only. This is the contract the o11y-service Quickwit reader relies on.
Narrowing stamps for the viewer's host/capability-scoped views (App Details sends
AppId, the capability and MCP Hub tabs CapabilityInstanceId / mcp.gatewayId): AppId ->
stamp_app_id, CapabilityInstanceId -> stamp_capability_instance_id, CapabilityName ->
stamp_capability_name, mcp.gatewayId -> stamp_mcp_gateway_id. They are NEVER access gates (the
reader ANDs them beside the access clause), so they follow ES's matching rather than the access
rules: prop_name compared lowercased (ES .normalize = lowercase normalizer), any of indices
0..39, first string match wins (ES would also match a later duplicate: fewer rows, never more).
The window covers o11y's up-to-10 server props plus the MCP Hub audit contract's 24 free-form
props, which o11y appends in random (Go map) order, so mcp.gatewayId can sit anywhere among them.
Same never-trust (deleted with ^stamp_), lowercase and "__empty__" rules as above.
*/}}
{{- define "otel-collector.auditStamps" -}}
{{- $auditBodyKeys := list "trans_id" "user_trans_id" "trans_status" "trans_state" "service_name" "trans_source" "trans_destination" "entry_id" "parent_id" -}}
{{- $auditTimeKeys := list "trans_ts" "create_ts" -}}
{{- $narrowProps := dict "appid" "app_id" "capabilityinstanceid" "capability_instance_id" "capabilityname" "capability_name" "mcp.gatewayid" "mcp_gateway_id" -}}
error_mode: ignore
log_statements:
  - context: log
    statements:
      - delete_matching_keys(attributes, "^stamp_")
      {{- range list "trans_status" "service_name" }}
      - set(attributes["stamp_{{ . }}"], body["{{ . }}"]) where IsMap(body) and IsString(body["{{ . }}"])
      {{- end }}
      {{- range $i := until 4 }}
      {{- range $prop, $key := dict "Scope" "scope" "SubscriptionId" "subscription_id" "DataPlaneId" "dataplane_id" }}
      {{- $ep := printf "body[\"extra_props\"][%d]" $i }}
      - set(attributes["stamp_{{ $key }}"], {{ $ep }}["prop_value"]) where attributes["stamp_{{ $key }}"] == nil and IsMap(body) and IsList(body["extra_props"]) and Len(body["extra_props"]) > {{ $i }} and IsMap({{ $ep }}) and {{ $ep }}["prop_name"] == "{{ $prop }}" and IsString({{ $ep }}["prop_value"])
      {{- end }}
      {{- end }}
      {{- range $i := until 40 }}
      {{- range $name, $key := $narrowProps }}
      {{- $ep := printf "body[\"extra_props\"][%d]" $i }}
      - set(attributes["stamp_{{ $key }}"], {{ $ep }}["prop_value"]) where attributes["stamp_{{ $key }}"] == nil and IsMap(body) and IsList(body["extra_props"]) and Len(body["extra_props"]) > {{ $i }} and IsMap({{ $ep }}) and IsString({{ $ep }}["prop_name"]) and ConvertCase({{ $ep }}["prop_name"], "lower") == "{{ $name }}" and IsString({{ $ep }}["prop_value"])
      {{- end }}
      {{- end }}
      - delete_matching_keys(attributes, "^audit_")
      {{- range concat $auditBodyKeys $auditTimeKeys }}
      - set(attributes["audit_{{ . }}"], body["{{ . }}"]) where IsMap(body) and IsString(body["{{ . }}"])
      {{- end }}
      {{- $flat := list }}
      {{- range concat (list "trans_status" "service_name" "scope" "subscription_id" "dataplane_id") (values $narrowProps | sortAlpha) }}{{ $flat = append $flat (printf "stamp_%s" .) }}{{ end }}
      {{- range $auditBodyKeys }}{{ $flat = append $flat (printf "audit_%s" .) }}{{ end }}
      {{- range $flat }}
      - set(attributes["{{ . }}"], ConvertCase(attributes["{{ . }}"], "lower")) where attributes["{{ . }}"] != nil
      {{- end }}
      {{- range $auditTimeKeys }}{{ $flat = append $flat (printf "audit_%s" .) }}{{ end }}
      {{- range $flat }}
      - set(attributes["{{ . }}"], "__empty__") where attributes["{{ . }}"] == ""
      {{- end }}
{{- end }}

{{/*
transform/audit-time (quickwit mode, logs/audit-quickwit pipeline ONLY): the
record timestamp becomes body.trans_ts (o11y tsLayout 2006-01-02T15:04:05.000Z, UTC) so
Quickwit's timestamp_nanos ranges/sorts on the event, not the export; anything else keeps
the export time (never dropped, never zeroed). It must NOT run where count/audit sees the
records: the connector stamps the audit metric points with the record time, and Prometheus
rejects (HTTP 400, whole batch dropped) samples older than its ingestion window, so a late
event would lose its count. Hence the forward/audit-quickwit split in applyAuditStore.
*/}}
{{- define "otel-collector.auditTime" -}}
error_mode: ignore
log_statements:
  - context: log
    statements:
      - set(time, Time(body["trans_ts"], "%Y-%m-%dT%H:%M:%S.%LZ")) where IsMap(body) and IsString(body["trans_ts"]) and IsMatch(body["trans_ts"], "^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}\\.[0-9]{3}Z$")
{{- end }}

{{- define "otel-collector.baseConfig" -}}
{{- if .Values.alternateConfig }}
{{- .Values.alternateConfig | toYaml }}
{{- else}}
{{- $config := deepCopy .Values.config }}
{{- if .Values.internalTelemetryViaOTLP.traces.enabled }}
{{- $_ := set $config.service "telemetry" (mustMerge $config.service.telemetry (include "otel-collector.otelsdkotlp.traces" . | fromYaml)) }}
{{- end }}
{{- if .Values.internalTelemetryViaOTLP.metrics.enabled }}
{{- $_ := unset $config.receivers "prometheus" }}
{{- if $config.service.pipelines.metrics }}
{{- $_ := set $config.service.pipelines.metrics "receivers" (mustWithout $config.service.pipelines.metrics.receivers "prometheus") }}
{{- end }}
{{- $_ := unset $config.service.telemetry.metrics "readers" }}
{{- $_ := set $config.service "telemetry" (mustMerge $config.service.telemetry (include "otel-collector.otelsdkotlp.metrics" . | fromYaml)) }}
{{- else if .Values.config.service.telemetry.metrics.address }}
{{/* First replace env: with env! so we can split the host with the port and replace it back later */}}
{{- $address:= .Values.config.service.telemetry.metrics.address | replace "{env:" "{env!" | split ":" }}
{{- $_ := unset $config.service.telemetry.metrics "address" }}
{{- $_ := set $config.service "telemetry" (mustMerge (include "otel-collector.metrics.prometheus" (mustMerge (dict "address" $address) .) | fromYaml) $config.service.telemetry ) }}
{{- end }}
{{- if .Values.internalTelemetryViaOTLP.logs.enabled }}
{{- $_ := set $config.service "telemetry" (mustMerge $config.service.telemetry (include "otel-collector.otelsdkotlp.logs" . | fromYaml)) }}
{{- end }}
{{- include "otel-collector.applyAuditStore" (dict "Values" .Values "config" $config) }}
{{- $config | toYaml }}
{{- end }}
{{- end }}

{{/*
Build config file for daemonset OpenTelemetry Collector
*/}}
{{- define "otel-collector.daemonsetConfig" -}}
{{- $values := deepCopy .Values }}
{{- $data := dict "Values" $values | mustMergeOverwrite (deepCopy .) }}
{{- $config := include "otel-collector.baseConfig" $data | fromYaml }}
{{- if .Values.presets.logsCollection.enabled }}
{{- $config = (include "otel-collector.applyLogsCollectionConfig" (dict "Values" $data "config" $config) | fromYaml) }}
{{- end }}
{{- if or .Values.presets.annotationDiscovery.logs.enabled .Values.presets.annotationDiscovery.metrics.enabled }}
{{- $config = (include "otel-collector.applyAnnotationDiscoveryConfig" (dict "Values" $data "config" $config) | fromYaml) }}
{{- end }}
{{- if .Values.presets.hostMetrics.enabled }}
{{- $config = (include "otel-collector.applyHostMetricsConfig" (dict "Values" $data "config" $config) | fromYaml) }}
{{- end }}
{{- if .Values.presets.profiling.enabled }}
{{- $config = (include "otel-collector.applyProfilingConfig" (dict "Values" $data "config" $config) | fromYaml) }}
{{- end }}
{{- if .Values.presets.kubeletMetrics.enabled }}
{{- $config = (include "otel-collector.applyKubeletMetricsConfig" (dict "Values" $data "config" $config) | fromYaml) }}
{{- end }}
{{- if .Values.presets.kubernetesAttributes.enabled }}
{{- $config = (include "otel-collector.applyKubernetesAttributesConfig" (dict "Values" $data "config" $config) | fromYaml) }}
{{- end }}
{{- if .Values.presets.kubernetesObjects.enabled }}
{{- $config = (include "otel-collector.applyKubernetesObjectsConfig" (dict "Values" $data "config" $config) | fromYaml) }}
{{- end }}
{{- if .Values.presets.clusterMetrics.enabled }}
{{- $config = (include "otel-collector.applyClusterMetricsConfig" (dict "Values" $data "config" $config) | fromYaml) }}
{{- end }}
{{- if and .Values.presets.resourceDetection.enabled (or .Values.presets.resourceDetection.env.enabled .Values.presets.resourceDetection.k8snode.enabled .Values.presets.resourceDetection.eks.enabled .Values.presets.resourceDetection.aks.enabled .Values.presets.resourceDetection.gcp.enabled) }}
{{- $config = (include "otel-collector.applyResourceDetectionConfig" (dict "Values" $data "config" $config) | fromYaml) }}
{{- end }}
{{- tpl (toYaml $config) . }}
{{- end }}

{{/*
Build config file for deployment OpenTelemetry Collector
*/}}
{{- define "otel-collector.deploymentConfig" -}}
{{- $values := deepCopy .Values }}
{{- $data := dict "Values" $values | mustMergeOverwrite (deepCopy .) }}
{{- $config := include "otel-collector.baseConfig" $data | fromYaml }}
{{- if .Values.presets.logsCollection.enabled }}
{{- $config = (include "otel-collector.applyLogsCollectionConfig" (dict "Values" $data "config" $config) | fromYaml) }}
{{- end }}
{{- if or .Values.presets.annotationDiscovery.logs.enabled .Values.presets.annotationDiscovery.metrics.enabled }}
{{- $config = (include "otel-collector.applyAnnotationDiscoveryConfig" (dict "Values" $data "config" $config) | fromYaml) }}
{{- end }}
{{- if .Values.presets.hostMetrics.enabled }}
{{- $config = (include "otel-collector.applyHostMetricsConfig" (dict "Values" $data "config" $config) | fromYaml) }}
{{- end }}
{{- if .Values.presets.profiling.enabled }}
{{- $config = (include "otel-collector.applyProfilingConfig" (dict "Values" $data "config" $config) | fromYaml) }}
{{- end }}
{{- if .Values.presets.kubeletMetrics.enabled }}
{{- $config = (include "otel-collector.applyKubeletMetricsConfig" (dict "Values" $data "config" $config) | fromYaml) }}
{{- end }}
{{- if .Values.presets.kubernetesAttributes.enabled }}
{{- $config = (include "otel-collector.applyKubernetesAttributesConfig" (dict "Values" $data "config" $config) | fromYaml) }}
{{- end }}
{{- if .Values.presets.kubernetesEvents.enabled }}
{{- $config = (include "otel-collector.applyKubernetesEventsConfig" (dict "Values" $data "config" $config) | fromYaml) }}
{{- end }}
{{- if .Values.presets.kubernetesObjects.enabled }}
{{- $config = (include "otel-collector.applyKubernetesObjectsConfig" (dict "Values" $data "config" $config) | fromYaml) }}
{{- end }}
{{- if .Values.presets.clusterMetrics.enabled }}
{{- $config = (include "otel-collector.applyClusterMetricsConfig" (dict "Values" $data "config" $config) | fromYaml) }}
{{- end }}
{{- if and .Values.presets.resourceDetection.enabled (or .Values.presets.resourceDetection.env.enabled .Values.presets.resourceDetection.k8snode.enabled .Values.presets.resourceDetection.eks.enabled .Values.presets.resourceDetection.aks.enabled .Values.presets.resourceDetection.gcp.enabled) }}
{{- $config = (include "otel-collector.applyResourceDetectionConfig" (dict "Values" $data "config" $config) | fromYaml) }}
{{- end }}
{{- tpl (toYaml $config) . }}
{{- end }}

{{- define "otel-collector.applyHostMetricsConfig" -}}
{{- $config := mustMergeOverwrite (dict "service" (dict "pipelines" (dict "metrics" (dict "receivers" list)))) (include "otel-collector.hostMetricsConfig" .Values | fromYaml) .config }}
{{- $_ := set $config.service.pipelines.metrics "receivers" (append $config.service.pipelines.metrics.receivers "hostmetrics" | uniq)  }}
{{- $config | toYaml }}
{{- end }}

{{- define "otel-collector.hostMetricsConfig" -}}
receivers:
  hostmetrics:
    root_path: /hostfs
    collection_interval: 10s
    scrapers:
        cpu:
        load:
        memory:
        disk:
        filesystem:
          exclude_mount_points:
            mount_points:
              - /dev/*
              - /proc/*
              - /sys/*
              - /run/k3s/containerd/*
              - /var/lib/docker/*
              - /var/lib/kubelet/*
              - /snap/*
            match_type: regexp
          exclude_fs_types:
            fs_types:
              - autofs
              - binfmt_misc
              - bpf
              - cgroup2
              - configfs
              - debugfs
              - devpts
              - devtmpfs
              - fusectl
              - hugetlbfs
              - iso9660
              - mqueue
              - nsfs
              - overlay
              - proc
              - procfs
              - pstore
              - rpc_pipefs
              - securityfs
              - selinuxfs
              - squashfs
              - sysfs
              - tracefs
            match_type: strict
        network:
{{- end }}

{{- define "otel-collector.applyClusterMetricsConfig" -}}
{{- $vals := .Values.Values -}}
{{- $disableLeaderElection := false -}}
{{- if and (hasKey $vals "presets") (hasKey $vals.presets "clusterMetrics") -}}
  {{- $disableLeaderElection = $vals.presets.clusterMetrics.disableLeaderElection -}}
{{- end -}}
{{- $useLeaderElection := and (eq $vals.mode "daemonset") (not $disableLeaderElection) -}}
{{- $electorName := "k8s_cluster" }}
{{- $ctx := mustMerge (dict "namespace" (include "otel-collector.namespace" .Values) "useLeaderElection" $useLeaderElection "electorName" $electorName) .Values }}
{{- $config := mustMergeOverwrite (dict "service" (dict "pipelines" (dict "metrics" (dict "receivers" list)))) (include "otel-collector.clusterMetricsConfig" $ctx | fromYaml) .config }}
{{- if $useLeaderElection}}
{{- $configExtensions := mustMergeOverwrite (dict "service" (dict "extensions" list)) $config }}
{{- $_ := set $config.service "extensions" (append $configExtensions.service.extensions (printf "k8s_leader_elector/%s" $electorName) | uniq)  }}
{{- end }}
{{- $_ := set $config.service.pipelines.metrics "receivers" (append $config.service.pipelines.metrics.receivers "k8s_cluster" | uniq)  }}
{{- $config | toYaml }}
{{- end }}

{{- define "otel-collector.clusterMetricsConfig" -}}
{{- if .useLeaderElection}}
{{- include "otel-collector.leaderElectionConfig" (dict "name" .electorName "leaseName" "k8s.cluster.receiver.opentelemetry.io" "leaseNamespace" .namespace)}}
{{- end}}
receivers:
  k8s_cluster:
    {{- if .useLeaderElection}}
    k8s_leader_elector: k8s_leader_elector/{{ .electorName }}
    {{- end}}
    collection_interval: 10s
{{- end }}

{{- define "otel-collector.applyKubeletMetricsConfig" -}}
{{- $config := mustMergeOverwrite (dict "service" (dict "pipelines" (dict "metrics" (dict "receivers" list)))) (include "otel-collector.kubeletMetricsConfig" .Values | fromYaml) .config }}
{{- $_ := set $config.service.pipelines.metrics "receivers" (append $config.service.pipelines.metrics.receivers "kubeletstats" | uniq)  }}
{{- $config | toYaml }}
{{- end }}

{{- define "otel-collector.kubeletMetricsConfig" -}}
receivers:
  kubeletstats:
    collection_interval: 20s
    auth_type: "serviceAccount"
    endpoint: "${env:K8S_NODE_IP}:10250"
{{- end }}

{{- define "otel-collector.applyLogsCollectionConfig" -}}
{{- $config := mustMergeOverwrite (dict "service" (dict "pipelines" (dict "logs" (dict "receivers" list)))) (include "otel-collector.logsCollectionConfig" .Values | fromYaml) .config }}
{{- $_ := set $config.service.pipelines.logs "receivers" (append $config.service.pipelines.logs.receivers "filelog" | uniq)  }}
{{- if .Values.Values.presets.logsCollection.storeCheckpoints}}
{{- $configExtensions := mustMergeOverwrite (dict "service" (dict "extensions" list)) $config }}
{{- $_ := set $config.service "extensions" (append $configExtensions.service.extensions "file_storage" | uniq)  }}
{{- end }}
{{- $config | toYaml }}
{{- end }}

{{- define "otel-collector.logsCollectionConfig" -}}
{{- if .Values.presets.logsCollection.storeCheckpoints }}
extensions:
  file_storage:
    directory: /var/lib/otelcol
{{- end }}
receivers:
  filelog:
    include: [ /var/log/pods/*/*/*.log ]
    {{- if .Values.presets.logsCollection.includeCollectorLogs }}
    exclude: []
    {{- else }}
    # Exclude collector container's logs. The file format is /var/log/pods/<namespace_name>_<pod_name>_<pod_uid>/<container_name>/<run_id>.log
    exclude: [ /var/log/pods/{{ include "otel-collector.namespace" . }}_{{ include "otel-collector.fullname" . }}*_*/{{ include "otel-collector.lowercase_chartname" . }}/*.log ]
    {{- end }}
    start_at: end
    retry_on_failure:
        enabled: true
    {{- if .Values.presets.logsCollection.storeCheckpoints}}
    storage: file_storage
    {{- end }}
    include_file_path: true
    include_file_name: false
    operators:
      # parse container logs
      - type: container
        id: container-parser
        max_log_size: {{ $.Values.presets.logsCollection.maxRecombineLogSize }}
{{- end }}

{{- define "otel-collector.applyAnnotationDiscoveryConfig" -}}
{{- $config := mustMergeOverwrite (include "otel-collector.annotationDiscoveryConfig" .Values | fromYaml) .config }}
{{- $_ := set $config.service "extensions" (append $config.service.extensions "k8s_observer" | uniq) }}
{{- if .Values.Values.presets.annotationDiscovery.logs.enabled }}
{{- $_ := set $config.service.pipelines.logs "receivers" (append $config.service.pipelines.logs.receivers "receiver_creator/logs" | uniq)  }}
{{- end }}
{{- if .Values.Values.presets.annotationDiscovery.metrics.enabled }}
{{- $_ := set $config.service.pipelines.metrics "receivers" (append $config.service.pipelines.metrics.receivers "receiver_creator/metrics" | uniq) }}
{{- end }}
{{- $config | toYaml }}
{{- end }}

{{- define "otel-collector.annotationDiscoveryConfig" -}}
extensions:
  k8s_observer:
    auth_type: serviceAccount
    {{- if eq .Values.mode "daemonset" }}
    node: ${env:K8S_NODE_NAME}
    {{- end }}

receivers:
  {{- if .Values.presets.annotationDiscovery.logs.enabled }}
  receiver_creator/logs:
    watch_observers:
      - k8s_observer
    discovery:
      enabled: true
      default_annotations:
        io.opentelemetry.discovery.logs/enabled: "true"
 {{- end }}
  {{- if .Values.presets.annotationDiscovery.metrics.enabled }}
  receiver_creator/metrics:
    watch_observers:
      - k8s_observer
    discovery:
      enabled: true
  {{- end }}
{{- end }}

{{- define "otel-collector.applyProfilingConfig" -}}
{{- $config := mustMergeOverwrite (dict "service" (dict "pipelines" (dict "profiles" (dict "receivers" list "exporters" list)))) (include "otel-collector.profilingConfig" .Values | fromYaml) .config }}
{{- $_ := set $config.service.pipelines.profiles "receivers" (append $config.service.pipelines.profiles.receivers "profiling" | uniq)  }}
{{- if not $config.service.pipelines.profiles.exporters }}
{{- $_ := set $config.service.pipelines.profiles "exporters" (list "debug") }}
{{- end }}
{{- $config | toYaml }}
{{- end }}

{{- define "otel-collector.profilingConfig" -}}
receivers:
  profiling: {}
exporters:
  debug: {}
{{- end }}

{{- define "otel-collector.applyKubernetesAttributesConfig" -}}
{{- $config := mustMergeOverwrite (include "otel-collector.kubernetesAttributesConfig" .Values | fromYaml) .config }}
{{- if $config.service.pipelines.logs }}
  {{- $config = mustMergeOverwrite (dict "service" (dict "pipelines" (dict "logs" (dict "processors" list)))) $config }}
  {{- if not (has "k8sattributes" $config.service.pipelines.logs.processors) }}
    {{- $_ := set $config.service.pipelines.logs "processors" (prepend $config.service.pipelines.logs.processors "k8sattributes" | uniq)  }}
  {{- end }}
{{- end }}
{{- if and $config.service.pipelines.metrics }}
  {{- $config = mustMergeOverwrite (dict "service" (dict "pipelines" (dict "metrics" (dict "processors" list)))) $config }}
  {{- if not (has "k8sattributes" $config.service.pipelines.metrics.processors) }}
    {{- $_ := set $config.service.pipelines.metrics "processors" (prepend $config.service.pipelines.metrics.processors "k8sattributes" | uniq)  }}
  {{- end }}
{{- end }}
{{- if and $config.service.pipelines.traces }}
  {{- $config = mustMergeOverwrite (dict "service" (dict "pipelines" (dict "traces" (dict "processors" list)))) $config }}
  {{- if not (has "k8sattributes" $config.service.pipelines.traces.processors) }}
    {{- $_ := set $config.service.pipelines.traces "processors" (prepend $config.service.pipelines.traces.processors "k8sattributes" | uniq)  }}
  {{- end }}
{{- end }}
{{- if $config.service.pipelines.profiles }}
  {{- $config = mustMergeOverwrite (dict "service" (dict "pipelines" (dict "profiles" (dict "processors" list)))) $config }}
  {{- if not (has "k8sattributes" $config.service.pipelines.profiles.processors) }}
    {{- $_ := set $config.service.pipelines.profiles "processors" (prepend $config.service.pipelines.profiles.processors "k8sattributes" | uniq)  }}
  {{- end }}
  {{- $podAssoc := $config.processors.k8sattributes.pod_association }}
  {{- $containerIdSource := dict "sources" (list (dict "from" "resource_attribute" "name" "container.id")) }}
  {{- $hasContainerId := false }}
  {{- range $podAssoc }}
    {{- range .sources }}
      {{- if and (eq .from "resource_attribute") (eq .name "container.id") }}
        {{- $hasContainerId = true }}
      {{- end }}
    {{- end }}
  {{- end }}
  {{- if not $hasContainerId }}
    {{- $_ := set $config.processors.k8sattributes "pod_association" (prepend $podAssoc $containerIdSource) }}
  {{- end }}
{{- end }}
{{- $config | toYaml }}
{{- end }}

{{- define "otel-collector.kubernetesAttributesConfig" -}}
processors:
  k8sattributes:
  {{- if eq .Values.mode "daemonset" }}
    filter:
      node_from_env_var: K8S_NODE_NAME
  {{- end }}
    passthrough: false
    pod_association:
    - sources:
      - from: resource_attribute
        name: k8s.pod.ip
    - sources:
      - from: resource_attribute
        name: k8s.pod.uid
    - sources:
      - from: connection
    extract:
      otel_annotations: true
      metadata:
        - k8s.namespace.name
        - k8s.pod.name
        - k8s.pod.uid
        - k8s.node.name
        - k8s.pod.start_time
        - k8s.deployment.name
        - k8s.replicaset.name
        - k8s.replicaset.uid
        - k8s.daemonset.name
        - k8s.daemonset.uid
        - k8s.job.name
        - k8s.job.uid
        - k8s.container.name
        - k8s.cronjob.name
        - k8s.statefulset.name
        - k8s.statefulset.uid
        - container.image.tag
        - container.image.name
        - k8s.cluster.uid
        - service.namespace
        - service.name
        - service.version
        - service.instance.id
      {{- if .Values.presets.kubernetesAttributes.extractAllPodLabels }}
      labels:
        - tag_name: $$1
          key_regex: (.*)
          from: pod
      {{- end }}
      {{- if .Values.presets.kubernetesAttributes.extractAllPodAnnotations }}
      annotations:
        - tag_name: $$1
          key_regex: (.*)
          from: pod
      {{- end }}
{{- end }}

{{/* Build the list of port for service */}}
{{- define "otel-collector.servicePortsConfig" -}}
{{- $ports := deepCopy .Values.ports }}
{{- range $key, $port := $ports }}
{{- if $port.enabled }}
- name: {{ $key }}
  port: {{ $port.servicePort }}
  targetPort: {{ $port.containerPort }}
  protocol: {{ $port.protocol }}
  {{- if $port.appProtocol }}
  appProtocol: {{ $port.appProtocol }}
  {{- end }}
{{- if $port.nodePort }}
  nodePort: {{ $port.nodePort }}
{{- end }}
{{- end }}
{{- end }}
{{- end }}

{{/* Build the list of port for pod */}}
{{- define "otel-collector.podPortsConfig" -}}
{{- $ports := deepCopy .Values.ports }}
{{- range $key, $port := $ports }}
{{- if $port.enabled }}
- name: {{ $key }}
  containerPort: {{ $port.containerPort }}
  protocol: {{ $port.protocol }}
  {{- if and $.isAgent $port.hostPort }}
  hostPort: {{ $port.hostPort }}
  {{- end }}
{{- end }}
{{- end }}
{{- end }}

{{- define "otel-collector.applyKubernetesEventsConfig" -}}
{{- $config := mustMergeOverwrite (dict "service" (dict "pipelines" (dict "logs" (dict "receivers" list)))) (include "otel-collector.kubernetesEventsConfig" .Values | fromYaml) .config }}
{{- $_ := set $config.service.pipelines.logs "receivers" (append $config.service.pipelines.logs.receivers "k8sobjects" | uniq)  }}
{{- $config | toYaml }}
{{- end }}

{{- define "otel-collector.kubernetesEventsConfig" -}}
receivers:
  k8sobjects:
    objects:
      - name: events
        mode: "watch"
        group: "events.k8s.io"
        exclude_watch_type:
          - "DELETED"
{{- end }}

{{- define "otel-collector.applyKubernetesObjectsConfig" -}}
{{- $vals := .Values.Values -}}
{{- $disableLeaderElection := false -}}
{{- if and (hasKey $vals "presets") (hasKey $vals.presets "kubernetesObjects") -}}
  {{- $disableLeaderElection = $vals.presets.kubernetesObjects.disableLeaderElection -}}
{{- end -}}
{{- $useLeaderElection := and (eq $vals.mode "daemonset") (not $disableLeaderElection) -}}
{{- $electorName := "k8s_objects" }}
{{- $ctx := mustMerge (dict "namespace" (include "otel-collector.namespace" .Values) "useLeaderElection" $useLeaderElection "electorName" $electorName) .Values }}
{{- $objectsYaml := include "otel-collector.kubernetesObjectsConfig" $ctx | fromYaml }}
{{- $newObjects := (index $objectsYaml.receivers "k8sobjects").objects }}
{{- $existingObjects := list }}
{{- if .config.receivers }}
{{- if index .config.receivers "k8sobjects" }}
{{- if (index .config.receivers "k8sobjects").objects }}
{{- $existingObjects = (index .config.receivers "k8sobjects").objects }}
{{- end }}
{{- end }}
{{- end }}
{{- $allObjects := concat $newObjects $existingObjects }}
{{- $config := mustMergeOverwrite (dict "service" (dict "pipelines" (dict "logs" (dict "receivers" list)))) $objectsYaml .config }}
{{- $_ := set (index $config.receivers "k8sobjects") "objects" $allObjects }}
{{- if $useLeaderElection }}
{{- $configExtensions := mustMergeOverwrite (dict "service" (dict "extensions" list)) $config }}
{{- $_ := set $config.service "extensions" (append $configExtensions.service.extensions (printf "k8s_leader_elector/%s" $electorName) | uniq) }}
{{- end }}
{{- $_ := set $config.service.pipelines.logs "receivers" (append $config.service.pipelines.logs.receivers "k8sobjects" | uniq) }}
{{- $config | toYaml }}
{{- end }}

{{- define "otel-collector.kubernetesObjectsConfig" -}}
{{- $preset := .Values.presets.kubernetesObjects -}}
{{- if .useLeaderElection }}
{{- include "otel-collector.leaderElectionConfig" (dict "name" .electorName "leaseName" "k8s.objects.receiver.opentelemetry.io" "leaseNamespace" .namespace) }}
{{- end }}
receivers:
  k8sobjects:
    {{- if .useLeaderElection }}
    k8s_leader_elector: k8s_leader_elector/{{ .electorName }}
    {{- end }}
    objects:
{{- if $preset.core.enabled }}
{{- range list "namespaces" "pods" "nodes" "services" "serviceaccounts" }}
      - name: {{ . }}
        mode: pull
{{- if $preset.watch }}
      - name: {{ . }}
        mode: watch
{{- end }}
{{- end }}
{{- range list "deployments" "replicasets" "daemonsets" "statefulsets" }}
      - name: {{ . }}
        mode: pull
        group: apps
{{- if $preset.watch }}
      - name: {{ . }}
        mode: watch
        group: apps
{{- end }}
{{- end }}
{{- range list "jobs" "cronjobs" }}
      - name: {{ . }}
        mode: pull
        group: batch
{{- if $preset.watch }}
      - name: {{ . }}
        mode: watch
        group: batch
{{- end }}
{{- end }}
{{- end }}
{{- if $preset.rbac.enabled }}
{{- range list "roles" "rolebindings" "clusterroles" "clusterrolebindings" }}
      - name: {{ . }}
        mode: pull
        group: rbac.authorization.k8s.io
{{- if $preset.watch }}
      - name: {{ . }}
        mode: watch
        group: rbac.authorization.k8s.io
{{- end }}
{{- end }}
{{- end }}
{{- if $preset.storage.enabled }}
{{- range list "storageclasses" }}
      - name: {{ . }}
        mode: pull
        group: storage.k8s.io
{{- if $preset.watch }}
      - name: {{ . }}
        mode: watch
        group: storage.k8s.io
{{- end }}
{{- end }}
{{- range list "persistentvolumes" "persistentvolumeclaims" }}
      - name: {{ . }}
        mode: pull
{{- if $preset.watch }}
      - name: {{ . }}
        mode: watch
{{- end }}
{{- end }}
{{- end }}
{{- if $preset.networking.enabled }}
{{- range list "ingresses" "networkpolicies" }}
      - name: {{ . }}
        mode: pull
        group: networking.k8s.io
{{- if $preset.watch }}
      - name: {{ . }}
        mode: watch
        group: networking.k8s.io
{{- end }}
{{- end }}
{{- end }}
{{- if $preset.autoscaling.enabled }}
      - name: horizontalpodautoscalers
        mode: pull
        group: autoscaling
{{- if $preset.watch }}
      - name: horizontalpodautoscalers
        mode: watch
        group: autoscaling
{{- end }}
{{- if $preset.autoscaling.vpa.enabled }}
      - name: verticalpodautoscalers
        mode: pull
        group: autoscaling.k8s.io
{{- if $preset.watch }}
      - name: verticalpodautoscalers
        mode: watch
        group: autoscaling.k8s.io
{{- end }}
{{- end }}
{{- end }}
{{- if $preset.policy.enabled }}
      - name: poddisruptionbudgets
        mode: pull
        group: policy
{{- if $preset.watch }}
      - name: poddisruptionbudgets
        mode: watch
        group: policy
{{- end }}
{{- end }}
{{- if $preset.apiExtensions.enabled }}
      - name: customresourcedefinitions
        mode: pull
        group: apiextensions.k8s.io
{{- if $preset.watch }}
      - name: customresourcedefinitions
        mode: watch
        group: apiextensions.k8s.io
{{- end }}
{{- end }}
{{- end }}

{{- define "otel-collector.leaderElectionConfig" -}}
extensions:
  k8s_leader_elector/{{ .name }}:
    auth_type: serviceAccount
    lease_name: {{ .leaseName }}
    lease_namespace: {{ .leaseNamespace }}
{{- end }}

{{- define "otel-collector.applyResourceDetectionConfig" -}}
{{- $config := .config }}
{{- $processors := get $config "processors" | default dict }}
{{- $resourceDetectionProcessor := get $processors "resourcedetection/env" | default dict }}
{{- $detectors := get $resourceDetectionProcessor "detectors" | default list }}
{{- if .Values.Values.presets.resourceDetection.env.enabled }}
{{- $detectors = append $detectors "env" | uniq }}
{{- end }}
{{- if .Values.Values.presets.resourceDetection.k8snode.enabled }}
{{- $detectors = append $detectors "k8snode" | uniq }}
{{- end }}
{{- if .Values.Values.presets.resourceDetection.aks.enabled }}
{{- $aksConfig := include "otel-collector.resourceDetectionAksDetectorConfig" . | fromYaml }}
{{- $resourceDetectionProcessor = mustMergeOverwrite $resourceDetectionProcessor $aksConfig }}
{{- $detectors = append $detectors "aks" | uniq }}
{{- end }}
{{- if .Values.Values.presets.resourceDetection.eks.enabled }}
{{- $eksConfig := include "otel-collector.resourceDetectionEksDetectorConfig" . | fromYaml }}
{{- $resourceDetectionProcessor = mustMergeOverwrite $resourceDetectionProcessor $eksConfig }}
{{- $detectors = append $detectors "eks" | uniq }}
{{- end }}
{{- if .Values.Values.presets.resourceDetection.gcp.enabled }}
{{- $gcpConfig := include "otel-collector.resourceDetectionGcpDetectorConfig" . | fromYaml }}
{{- $resourceDetectionProcessor = mustMergeOverwrite $resourceDetectionProcessor $gcpConfig }}
{{- $detectors = append $detectors "gcp" | uniq }}
{{- end }}
{{- $_ := set $resourceDetectionProcessor "detectors" $detectors }}
{{- $_ := set $processors "resourcedetection/env" $resourceDetectionProcessor }}
{{- $_ := set $config "processors" $processors }}
{{- if $config.service.pipelines.logs }}
  {{- $config = mustMergeOverwrite (dict "service" (dict "pipelines" (dict "logs" (dict "processors" list)))) $config }}
  {{- if not (has "resourcedetection/env" $config.service.pipelines.logs.processors) }}
    {{- $_ := set $config.service.pipelines.logs "processors" (prepend $config.service.pipelines.logs.processors "resourcedetection/env" | uniq) }}
  {{- end }}
{{- end }}
{{- if $config.service.pipelines.metrics }}
  {{- $config = mustMergeOverwrite (dict "service" (dict "pipelines" (dict "metrics" (dict "processors" list)))) $config }}
  {{- if not (has "resourcedetection/env" $config.service.pipelines.metrics.processors) }}
    {{- $_ := set $config.service.pipelines.metrics "processors" (prepend $config.service.pipelines.metrics.processors "resourcedetection/env" | uniq) }}
  {{- end }}
{{- end }}
{{- if $config.service.pipelines.traces }}
  {{- $config = mustMergeOverwrite (dict "service" (dict "pipelines" (dict "traces" (dict "processors" list)))) $config }}
  {{- if not (has "resourcedetection/env" $config.service.pipelines.traces.processors) }}
    {{- $_ := set $config.service.pipelines.traces "processors" (prepend $config.service.pipelines.traces.processors "resourcedetection/env" | uniq) }}
  {{- end }}
{{- end }}
{{- $config | toYaml }}
{{- end }}

{{- define "otel-collector.resourceDetectionEksDetectorConfig" -}}
timeout: 15s
eks:
  resource_attributes:
    k8s.cluster.name:
      enabled: true
{{- end -}}

{{- define "otel-collector.resourceDetectionAksDetectorConfig" -}}
aks:
  resource_attributes:
    k8s.cluster.name:
      enabled: true
{{- end -}}

{{- define "otel-collector.resourceDetectionGcpDetectorConfig" -}}
gcp:
  resource_attributes:
    k8s.cluster.name:
      enabled: true
{{- end -}}
