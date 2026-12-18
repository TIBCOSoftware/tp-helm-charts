{{/*
  Copyright (c) 2023-2026. Cloud Software Group, Inc.
  This file is subject to the license terms contained
  in the license file that is distributed with this file.
*/}}

{{/*
Expand the name of the chart.
*/}}
{{- define "tibco-cp-ai-agent-ui.name" -}}
{{- default .Chart.Name .Values.nameOverride | trunc 63 | trimSuffix "-" }}
{{- end }}

{{/*
Create a default fully qualified app name.
We truncate at 63 chars because some Kubernetes name fields are limited to this (by the DNS naming spec).
*/}}
{{- define "tibco-cp-ai-agent-ui.fullname" -}}
{{- if .Values.fullnameOverride }}
{{- .Values.fullnameOverride | trunc 63 | trimSuffix "-" }}
{{- else }}
{{- $name := default .Chart.Name .Values.nameOverride }}
{{- if contains $name .Release.Name }}
{{- .Release.Name | trunc 63 | trimSuffix "-" }}
{{- else }}
{{- printf "%s-%s" .Release.Name $name | trunc 63 | trimSuffix "-" }}
{{- end }}
{{- end }}
{{- end }}

{{/*
Create chart name and version as used by the chart label.
*/}}
{{- define "tibco-cp-ai-agent-ui.chart" -}}
{{- printf "%s-%s" .Chart.Name .Chart.Version | replace "+" "_" | trunc 63 | trimSuffix "-" }}
{{- end }}

{{/*
Common labels
*/}}
{{- define "tibco-cp-ai-agent-ui.labels" -}}
helm.sh/chart: {{ include "tibco-cp-ai-agent-ui.chart" . }}
{{ include "tibco-cp-ai-agent-ui.selectorLabels" . }}
{{- if .Chart.AppVersion }}
app.kubernetes.io/version: {{ .Chart.AppVersion | quote }}
{{- end }}
platform.tibco.com/controlplane-instance-id: {{ .Values.global.tibco.controlPlaneInstanceId }}
app.kubernetes.io/managed-by: {{ .Release.Service }}
{{- end }}

{{/*
Selector labels
*/}}
{{- define "tibco-cp-ai-agent-ui.selectorLabels" -}}
app.kubernetes.io/name: {{ include "tibco-cp-ai-agent-ui.name" . }}
app.kubernetes.io/instance: {{ .Release.Name }}
{{- end }}

{{- define "tp-control-plane-dnsdomain-configmap" }}tp-cp-core-dnsdomains{{ end -}}

{{/* A fixed short name for the application */}}
{{- define "tibco-cp-ai-agent-ui.consts.appName" }}tibco-cp-ai-agent-ui{{ end -}}

{{/* Service account configured for control plane */}}
{{- define "tibco-cp-ai-agent-ui.service-account-name" }}
{{- if .Values.serviceAccount }}
  {{- .Values.serviceAccount }}
{{- else }}
  {{- default "" .Values.global.tibco.serviceAccount }}
{{- end }}
{{- end }}

{{/* Image pull secret for the control plane (Control Plane
     contract): prefer an explicit CP secret name global.tibco.containerRegistry.secret,
     then a local .Values.imagePullSecret override, then the platform-created
     tibco-container-registry-credentials. global.tibco.* is the CP path
     (global.cp.* is the DP/capability path). Nil-safe via dig.

     The last branch is unconditional on purpose: a control plane can create
     tibco-container-registry-credentials without passing registry credentials
     down, and with no imagePullSecrets a private registry rejects every pull. */}}
{{- define "tibco-cp-ai-agent-ui.container-registry.secret" -}}
{{- $secret := dig "tibco" "containerRegistry" "secret" "" .Values.global -}}
{{- if $secret -}}
{{- $secret -}}
{{- else if .Values.imagePullSecret -}}
{{- .Values.imagePullSecret -}}
{{- else -}}
{{- "tibco-container-registry-credentials" -}}
{{- end -}}
{{- end }}

{{- define "tibco-cp-ai-agent-ui.image.registry" }}
  {{- .Values.global.tibco.containerRegistry.url }}
{{- end -}}

{{/* Set repository based on the registry url */}}
{{- define "tibco-cp-ai-agent-ui.image.repository" -}}
  {{- .Values.global.tibco.containerRegistry.repository }}
{{- end -}}

{{/* Control plane OTEL collector for fluentbit log collection */}}
{{- define "tibco-cp-ai-agent-ui.cp-otel-services" -}}
  {{- "otel-services."}}{{ .Release.Namespace }}{{".svc.cluster.local" }}
{{- end -}}

{{/* Check if fluentbit logging sidecar is enabled (nil-safe for --reuse-values) */}}
{{- define "tibco-cp-ai-agent-ui.fluentbit.enabled" -}}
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
