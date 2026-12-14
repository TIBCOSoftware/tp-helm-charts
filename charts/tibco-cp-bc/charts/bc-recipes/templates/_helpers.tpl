{{/*
Copyright © 2025. Cloud Software Group, Inc.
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
{{- define "bc-recipes.name" -}}
{{- .Chart.Name | trunc 63 | trimSuffix "-" }}
{{- end }}

{{/*
Create chart name and version as used by the chart label.
*/}}
{{- define "bc-recipes.chart" -}}
{{- printf "%s-%s" .Chart.Name .Chart.Version | replace "+" "_" | trunc 63 | trimSuffix "-" }}
{{- end }}

{{- define "bc-recipes.component" -}}bc-recipes{{- end }}

{{- define "bc-recipes.part-of" -}}
{{- "tibco-platform" }}
{{- end }}

{{- define "bc-recipes.team" -}}
{{- "tibco-platform-bcce" }}
{{- end }}

{{/* A fixed short name for the application. Can be different than the chart name */}}
{{- define "bc-recipes.appName" }}tp-cp-bc-recipes{{ end -}}

{{/*
================================================================
                  SECTION LABELS
================================================================
*/}}

{{/*
Common labels
*/}}
{{- define "bc-recipes.labels" -}}
helm.sh/chart: {{ include "bc-recipes.chart" . }}
{{ include "bc-recipes.selectorLabels" . }}
{{- if .Chart.AppVersion }}
app.kubernetes.io/version: {{ .Chart.AppVersion | quote }}
app.cloud.tibco.com/created-by: {{ include "bc-recipes.team" .}}
platform.tibco.com/component: {{ include "bc-recipes.component" . }}
platform.tibco.com/controlplane-instance-id: {{ include "bc-recipes.cp-instance-id" . }}
{{- end }}
{{- end }}

{{/*
Selector labels
*/}}
{{- define "bc-recipes.selectorLabels" -}}
app.kubernetes.io/name: {{ include "bc-recipes.name" . }}
app.kubernetes.io/component: {{ include "bc-recipes.component" . }}
app.kubernetes.io/instance: {{ .Release.Name }}
app.kubernetes.io/part-of: {{ include "bc-recipes.part-of" . }}
app.kubernetes.io/managed-by: {{ .Release.Service }}
{{- end }}

{{- define "bc-recipes.image.registry" }}
{{- default "" .Values.global.tibco.containerRegistry.url }}
{{- end }}

{{- define "bc-recipes.image.repository" -}}
{{- default "" .Values.global.tibco.containerRegistry.repository }}
{{- end -}}

{{/* PVC configured for control plane. Fail if the pvc not exist */}}
{{- define "bc-recipes.pvc-name" }}
{{- if empty .Values.global.external.storage.pvcName -}}
{{- "control-plane-pvc" }}
{{- else -}}
{{- .Values.global.external.storage.pvcName }}
{{- end }}
{{- end }}

{{/* Image pull secret configured for control plane. default value empty */}}
{{- define "bc-recipes.container-registry.secret" }}
{{- if .Values.imagePullSecret }}
  {{- .Values.imagePullSecret }}
{{- else }}
  {{- if and .Values.global.tibco.containerRegistry.username .Values.global.tibco.containerRegistry.password }}
     {{- "tibco-container-registry-credentials" }}
  {{- end }}
{{- end }}
{{- end }}

{{/* Control plane instance Id. default value local */}}
{{- define "bc-recipes.cp-instance-id" }}
{{- default "" .Values.global.tibco.controlPlaneInstanceId }}
{{- end }}

{{/* The EDI switch as "true"/"false": a bool, or exactly the lowercase string "true"/"false" (as --set parses); unset or null = false; anything else fails. Keep identical to bc-webserver.ediEnabled. */}}
{{- define "bc-recipes.ediEnabled" -}}
{{- $v := dig "bcce" "edi" "enabled" nil (.Values.global | default dict) -}}
{{- if kindIs "bool" $v -}}
{{- $v -}}
{{- else if kindIs "invalid" $v -}}
false
{{- else if and (kindIs "string" $v) (has $v (list "true" "false")) -}}
{{- $v -}}
{{- else -}}
{{- fail (printf "BCCE: global.bcce.edi.enabled must be true or false (a boolean, or exactly the string \"true\" or \"false\"), got %s %q. Leave it unset for the default, false (EDI off)." (kindOf $v) (toString $v)) -}}
{{- end -}}
{{- end -}}
