{{/* Chart name. */}}
{{- define "tibco-cp-tesk.name" -}}
{{- default .Chart.Name .Values.nameOverride | trunc 63 | trimSuffix "-" }}
{{- end }}

{{/* Fully qualified app name. */}}
{{- define "tibco-cp-tesk.fullname" -}}
{{- if .Values.fullnameOverride }}
{{- .Values.fullnameOverride | trunc 63 | trimSuffix "-" }}
{{- else }}
{{- printf "%s-%s" .Release.Name (include "tibco-cp-tesk.name" .) | trunc 63 | trimSuffix "-" }}
{{- end }}
{{- end }}

{{- define "tibco-cp-tesk.chart" -}}
{{- printf "%s-%s" .Chart.Name .Chart.Version | replace "+" "_" | trunc 63 | trimSuffix "-" }}
{{- end }}

{{/* Common labels; component is "runtime" or "postgres". */}}
{{- define "tibco-cp-tesk.labels" -}}
helm.sh/chart: {{ include "tibco-cp-tesk.chart" . }}
app.kubernetes.io/name: {{ include "tibco-cp-tesk.name" . }}
{{- /* The chart name (nameOverride), not the release name: the selector is immutable, so it must not change when the chart
     moves between releases (standalone release to a subchart of the AI agent release). */}}
app.kubernetes.io/instance: {{ include "tibco-cp-tesk.name" . }}
{{- if .Chart.AppVersion }}
app.kubernetes.io/version: {{ .Chart.AppVersion | quote }}
{{- end }}
platform.tibco.com/controlplane-instance-id: {{ .Values.global.tibco.controlPlaneInstanceId }}
app.kubernetes.io/managed-by: {{ .Release.Service }}
{{- end }}

{{- define "tibco-cp-tesk.selectorLabels" -}}
app.kubernetes.io/name: {{ include "tibco-cp-tesk.name" . }}
{{- /* The chart name (nameOverride), not the release name: the selector is immutable, so it must not change when the chart
     moves between releases (standalone release to a subchart of the AI agent release). */}}
app.kubernetes.io/instance: {{ include "tibco-cp-tesk.name" . }}
{{- end }}

{{- define "tibco-cp-tesk.postgres.fullname" -}}
{{- printf "%s-postgres" (include "tibco-cp-tesk.fullname" .) | trunc 63 | trimSuffix "-" }}
{{- end }}

{{- define "tibco-cp-tesk.secret.name" -}}
{{- default (printf "%s-secrets" (include "tibco-cp-tesk.fullname" .)) .Values.auth.existingSecret }}
{{- end }}

{{- define "tibco-cp-tesk.service-account-name" -}}
{{- if .Values.serviceAccount }}
  {{- .Values.serviceAccount }}
{{- else }}
  {{- default "" .Values.global.tibco.serviceAccount }}
{{- end }}
{{- end }}

{{- define "tibco-cp-tesk.container-registry.secret" -}}
{{- $secret := dig "tibco" "containerRegistry" "secret" "" .Values.global -}}
{{- if $secret -}}
{{- $secret -}}
{{- else if .Values.imagePullSecret -}}
{{- .Values.imagePullSecret -}}
{{- else -}}
{{- "tibco-container-registry-credentials" -}}
{{- end -}}
{{- end }}

{{/* TESK runtime image: <registry>/<repository>/<name>:<tag> (platform convention). */}}
{{- define "tibco-cp-tesk.image" -}}
{{- $tag := required "image.tag is required (the Secure CI build number of tp-ai-graph-tesk)" .Values.image.tag -}}
{{- printf "%s/%s/%s:%v" .Values.global.tibco.containerRegistry.url .Values.global.tibco.containerRegistry.repository .Values.image.name $tag -}}
{{- end }}

{{/* Database connection env shared by the bootstrap init container and the runtime. */}}
{{- define "tibco-cp-tesk.db.env" -}}
- name: DB_HOST
  value: {{ include "tibco-cp-tesk.postgres.fullname" . | quote }}
- name: DB_PORT
  value: "5432"
- name: DB_NAME
  value: {{ .Values.postgres.database | quote }}
- name: DB_USER
  value: {{ .Values.postgres.user | quote }}
- name: DB_PASSWORD
  valueFrom:
    secretKeyRef:
      name: {{ include "tibco-cp-tesk.secret.name" . }}
      key: TESK_DB_PASSWORD
{{- end }}
