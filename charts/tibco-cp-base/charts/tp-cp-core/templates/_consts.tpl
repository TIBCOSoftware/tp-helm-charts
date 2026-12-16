{{/*
  Copyright (c) 2023-2026. Cloud Software Group, Inc.
  This file is subject to the license terms contained
  in the license file that is distributed with this file.
*/}}

{{- define "tp-control-plane.consts.appName" }}tp-cp-core{{ end -}}

{{- define "tp-control-plane.consts.component" }}cp{{ end -}}

{{- define "tp-control-plane.consts.team" }}tp-cp{{ end -}}

{{- define "tp-control-plane.consts.namespace" }}{{ .Release.Namespace }}{{ end -}}

{{- define "tpcontrol-plane.consts.cpAdminWebServiceName" }}tp-cp-admin-webserver.{{ include "tp-control-plane.consts.namespace" . }}.svc.cluster.local{{ end -}}
{{- define "tpcontrol-plane.consts.cpWebServiceName" }}tp-cp-web-server.{{ include "tp-control-plane.consts.namespace" . }}.svc.cluster.local{{ end -}}
{{- define "tpcontrol-plane.consts.cpOrchServiceName" }}tp-cp-orchestrator.{{ include "tp-control-plane.consts.namespace" . }}.svc.cluster.local{{ end -}}
{{- define "tpcontrol-plane.consts.cpUserSubServiceName" }}tp-cp-user-subscriptions.{{ include "tp-control-plane.consts.namespace" . }}.svc.cluster.local{{ end -}}
{{- define "tpcontrol-plane.consts.cpEmailServiceName" }}tp-cp-email-service.{{ include "tp-control-plane.consts.namespace" . }}.svc.cluster.local{{ end -}}
{{- define "tpcontrol-plane.consts.cpCronJobServiceName" }}tp-cp-cronjobs.{{ include "tp-control-plane.consts.namespace" . }}.svc.cluster.local{{ end -}}
{{- define "tpcontrol-plane.consts.tpIdmServiceName" }}tp-identity-management.{{ include "tp-control-plane.consts.namespace" . }}.svc.cluster.local{{ end -}}
{{- define "tpcontrol-plane.consts.tpIdpJobServiceName" }}tp-cp-identity-provider.{{ include "tp-control-plane.consts.namespace" . }}.svc.cluster.local{{ end -}}
{{- define "tpcontrol-plane.consts.tpCpPermissionEngineServiceName" }}tp-cp-pengine.{{ include "tp-control-plane.consts.namespace" . }}.svc.cluster.local{{ end -}}
{{- define "tpcontrol-plane.consts.cpMonitoringServiceName" }}tp-cp-orchestrator.{{ include "tp-control-plane.consts.namespace" . }}.svc.cluster.local{{ end -}}
{{- define "tpcontrol-plane.consts.tpCpAlertServiceName" }}compute-services.{{ include "tp-control-plane.consts.namespace" . }}.svc.cluster.local{{ end -}}
{{- define "tpcontrol-plane.consts.tpCpO11yServiceName" }}o11y-service.{{ include "tp-control-plane.consts.namespace" . }}.svc.cluster.local{{ end -}}
{{- define "tpcontrol-plane.consts.tpDpProxy" }}dp-proxy.{{ include "tp-control-plane.consts.namespace" . }}.svc.cluster.local{{ end -}}
{{- define "tpcontrol-plane.consts.tpCpMcpServerServiceName" }}tp-cp-mcp-server.{{ include "tp-control-plane.consts.namespace" . }}.svc.cluster.local{{ end -}}
{{- define "tpcontrol-plane.consts.tpCpMcpAggregatorServiceName" }}tp-cp-mcp-aggregator.{{ include "tp-control-plane.consts.namespace" . }}.svc.cluster.local{{ end -}}
{{- define "tpcontrol-plane.consts.tpCpMcpAggregatorInternalServiceName" }}tp-cp-mcp-aggregator-internal.{{ include "tp-control-plane.consts.namespace" . }}.svc.cluster.local{{ end -}}
{{- define "tpcontrol-plane.consts.tpCpBwMcpServerServiceName" }}tp-cp-bw-mcpserver.{{ include "tp-control-plane.consts.namespace" . }}.svc.cluster.local{{ end -}}
{{- define "tpcontrol-plane.consts.tpCpFlogoMcpServerServiceName" }}tp-cp-flogo-mcpserver.{{ include "tp-control-plane.consts.namespace" . }}.svc.cluster.local{{ end -}}
{{- define "tpcontrol-plane.consts.tpO11yMcpServerServiceName" }}tp-o11y-mcp-server.{{ include "tp-control-plane.consts.namespace" . }}.svc.cluster.local{{ end -}}
{{- define "tpcontrol-plane.consts.tpAiAgentServiceName" }}tp-cp-ai-agent.{{ include "tp-control-plane.consts.namespace" . }}.svc.cluster.local{{ end -}}
{{- define "tpcontrol-plane.consts.provisionerAgentURLFramework" -}}
    {{- if (include "cp-core-configuration.isSingleNamespace" .) }}
        {{- "dp-%s." }}{{ .Release.Namespace }}{{ ".svc.cluster.local" -}}
    {{- else }}
        {{- "dp-%s." }}{{ .Values.global.tibco.controlPlaneInstanceId }}{{ "-tibco-sub-%s.svc.cluster.local" -}}
    {{- end -}}
{{ end -}}
{{- define "tpcontrol-plane.consts.computeServiceName" }}compute-services.{{ include "tp-control-plane.consts.namespace" . }}.svc.cluster.local{{ end -}}
{{/* PCP-26412 / PCP-23735: querynode (default, == main) or o11y. With o11y the CP infra services
(orchestrator, web-server) keep calling TP_CP_QUERYNODE_HOST with master's Hawk DSL; the key points at
the querynode gateway, which answers their queries from o11y-service. No client image change. */}}
{{- define "tpcontrol-plane.consts.metricsProvider" }}
{{- $p := .Values.global.tibco.metricsProvider | default "querynode" | toString | lower }}
{{- if not (has $p (list "querynode" "o11y")) }}
{{- fail (printf "global.tibco.metricsProvider must be querynode or o11y, got %q" $p) }}
{{- end }}
{{- $p }}
{{- end -}}
{{- define "tpcontrol-plane.consts.cpQueryNodeServiceName" }}querynode.{{ include "tp-control-plane.consts.namespace" . }}.svc.cluster.local{{ end -}}
{{/* PCP-27125 / PCP-23735: the querynode gateway (tp-cp-o11y qn-gateway.yaml) takes over
TP_CP_QUERYNODE_HOST while global.tibco.metricsProviderCapabilities is non-empty (validated by
tibco-cp-base) or global.tibco.metricsProvider=o11y; [] + querynode keeps querynode (== main).
Must agree with tp-cp-o11y "tp-cp-o11y.qnGateway.enabled". */}}
{{- define "tpcontrol-plane.consts.qnGatewayServiceName" }}qn-gateway.{{ include "tp-control-plane.consts.namespace" . }}.svc.cluster.local{{ end -}}
{{- define "tpcontrol-plane.consts.queryNodeHost" }}
{{- /* Validate metricsProvider BEFORE the `or`: `or` short-circuits on a non-empty capability list,
which would skip the validator and let e.g. metricsProvider=bogus render. */}}
{{- $provider := include "tpcontrol-plane.consts.metricsProvider" . }}
{{- if or (dig "tibco" "metricsProviderCapabilities" (list) .Values.global) (eq $provider "o11y") }}
{{- include "tpcontrol-plane.consts.qnGatewayServiceName" . }}
{{- else }}
{{- include "tpcontrol-plane.consts.cpQueryNodeServiceName" . }}
{{- end }}
{{- end -}}
{{- define "tpcontrol-plane.consts.tpCpBCCEServiceName" }}tp-cp-bc-webserver.{{ include "tp-control-plane.consts.namespace" . }}.svc.cluster.local{{ end -}}
{{- define "tpcontrol-plane.consts.tpCpSBServiceName" }}tp-cp-sb-webserver.{{ include "tp-control-plane.consts.namespace" . }}.svc.cluster.local{{ end -}}
{{- define "tpcontrol-plane.consts.tpCpBPMServiceName" }}tp-cp-bpm-webserver.{{ include "tp-control-plane.consts.namespace" . }}.svc.cluster.local{{ end -}}
{{- define "tpcontrol-plane.consts.tpCpBWServiceName" }}tp-cp-bw-webserver.{{ include "tp-control-plane.consts.namespace" . }}.svc.cluster.local{{ end -}}
{{- define "tpcontrol-plane.consts.tpCpBW5ServiceName" }}tp-cp-bw5-webserver.{{ include "tp-control-plane.consts.namespace" . }}.svc.cluster.local{{ end -}}
{{- define "tpcontrol-plane.consts.tpCpBW5CEServiceName" }}tp-cp-bw5ce-webserver.{{ include "tp-control-plane.consts.namespace" . }}.svc.cluster.local{{ end -}}
{{- define "tpcontrol-plane.consts.tpCpBW6ServiceName" }}tp-cp-bw6-webserver.{{ include "tp-control-plane.consts.namespace" . }}.svc.cluster.local{{ end -}}
{{- define "tpcontrol-plane.consts.tpCpFLOGOServiceName" }}tp-cp-flogo-webserver.{{ include "tp-control-plane.consts.namespace" . }}.svc.cluster.local{{ end -}}
{{- define "tpcontrol-plane.consts.tpCpBEServiceName" }}tp-cp-be-webserver.{{ include "tp-control-plane.consts.namespace" . }}.svc.cluster.local{{ end -}}
{{- define "tpcontrol-plane.consts.tpCpEMSServiceName" }}msg-webserver.{{ include "tp-control-plane.consts.namespace" . }}.svc.cluster.local{{ end -}}
{{- define "tpcontrol-plane.consts.tpCpMFTServiceName" }}tp-cp-mft-webserver.{{ include "tp-control-plane.consts.namespace" . }}.svc.cluster.local{{ end -}}
{{- define "tpcontrol-plane.consts.docBaseUrl" }}https://docs.tibco.com/go/platform-cp/1.23.0/doc/html{{ end -}}

{{- define "cp-core-configuration.service-account-name" }}
{{- if empty .Values.global.tibco.serviceAccount -}}
   {{- "control-plane-sa" }}
{{- else -}}
   {{- .Values.global.tibco.serviceAccount | quote }}
{{- end }}
{{- end }}

{{- define "cp-core-configuration.pvc-name" }}
{{- if .Values.global.external.storage.pvcName }}
  {{- .Values.global.external.storage.pvcName }}
{{- else }}
{{- "control-plane-pvc" }}
{{- end }}
{{- end }}

{{- define "cp-core-configuration.container-registry.secret" -}}
{{- if .Values.global.tibco.containerRegistry.secret -}}
{{- .Values.global.tibco.containerRegistry.secret -}}
{{- else if and .Values.global.tibco.containerRegistry.username .Values.global.tibco.containerRegistry.password -}}
{{- "tibco-container-registry-credentials" -}}
{{- end -}}
{{- end }}

{{- define "cp-core-configuration.container-registry" }}
  {{- .Values.global.tibco.containerRegistry.url }}
{{- end }}


{{- define "cp-core-configuration.cp-dns-domain" }}
  {{- .Values.global.external.dnsDomain }}
{{- end }}

{{- define "tp-control-plane.consts.env.simplified" -}}
  {{- if hasPrefix "prod" ( (.Values.global.external.environment | lower) ) -}}
    {{- "prod" -}}
  {{- else if eq "staging" ( (.Values.global.external.environment | lower) ) -}}
    {{- "staging" -}}
  {{- else if hasSuffix "qa" ( (.Values.global.external.environment | lower) ) -}}
    {{- "qa" -}}
  {{- else if eq "vagrant" ( (.Values.global.external.environment | lower) ) -}}
    {{- "local" -}}
  {{- else -}}
    {{- "dev" -}}
  {{- end }}
{{- end -}}

{{- define "cp-core-bootstrap.otel.services" -}}
{{- "otel-services" }}
{{- end }}

{{- define "cp-core-configuration.enableLogging" }}
  {{- $isEnableLogging := "" -}}
    {{- if ( .Values.global.tibco.logging.fluentbit.enabled )  -}}
        {{- $isEnableLogging = "1" -}}
    {{- end -}}
  {{ $isEnableLogging }}
{{- end }}


{{- define "cp-core-configuration.isSingleNamespace" }}
  {{- $isSubscriptionSingleNamespace := "" -}}
    {{- if eq true ( .Values.global.tibco.useSingleNamespace ) -}}
        {{- $isSubscriptionSingleNamespace = "1" -}}
    {{- end -}}
  {{ $isSubscriptionSingleNamespace }}
{{- end }}

{{- define "tp-cp-core.consts.cp.db.configuration" }}provider-cp-database-config{{ end -}}

{{/* set repository based on the registry url. We will have different repo for each one. */}}
{{- define "cp-core-configuration.image-repository" -}}
  {{ .Values.global.tibco.containerRegistry.repository }}
{{- end -}}


{{- define "tp-control-plane-ops.consts.appName" }}tp-control-plane-ops{{ end -}}

{{- define "tp-control-plane-ops.consts.component" }}cp-ops{{ end -}}

{{- define "tp-control-plane-ops.consts.team" }}tp-cp{{ end -}}

{{- define "tp-control-plane-ops.consts.namespace" }}{{ .Release.Namespace }}{{ end -}}
{{- define "tp-control-plane-ops.consts.cp-env-configmap" }}cp-env{{ end -}}
