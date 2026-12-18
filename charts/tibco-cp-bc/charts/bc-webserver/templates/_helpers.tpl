{{/*
Copyright © 2026. Cloud Software Group, Inc.
This file is subject to the license terms contained
in the license file that is distributed with this file.
*/}}

{{/*
   Copyright (c) 2019-2023 Cloud Software Group, Inc.
   All Rights Reserved.

   File       : _helpers.tpl
   Version    : 1.0.0
   Description: Template helpers that can be shared with other charts.

    NOTES:
      - Helpers below are making some assumptions regarding files Chart.yaml and values.yaml. Change carefully!
      - Any change in this file needs to be synchronized with all charts
*/}}

{{/* A fixed short name for the application. Can be different than the chart name */}}
{{- define "bc-webserver.consts.appName" }}tp-cp-bc-webserver{{ end -}}

{{/* A fixed short name for the configmap */}}
{{- define "bc-webserver.consts.configMapName" }}bc-webserver-configmap{{ end -}}

{{/* Component we're a part of. */}}
{{- define "bc-webserver.consts.component" }}cp{{ end -}}

{{/*
    ===========================================================================
    SECTION: possible values for enumeration types in the global variables defined in values.yaml
    ===========================================================================
*/}}

{{- define "tp-control-plane-dnsdomain-configmap" }}tp-cp-core-dnsdomains{{ end -}}
{{- define "bc-webserver.cp-env-configmap" }}cp-env{{ end -}}

{{/*
    ===========================================================================
    SECTION: labels
    ===========================================================================
*/}}

{{/* Create chart name and version as used by the chart label. */}}
{{- define "bc-webserver.shared.labels.chartLabelValue" -}}
{{- printf "%s-%s" .Chart.Name .Chart.Version | replace "+" "_" | trunc 63 | trimSuffix "-" -}}
{{- end -}}

{{/*
Selector labels used by the resources in this chart
*/}}
{{- define "bc-webserver.shared.labels.selector" -}}
app.kubernetes.io/name: {{ include "bc-webserver.consts.appName" . }}
app.kubernetes.io/managed-by: {{ .Release.Service }}
app.kubernetes.io/instance: {{ .Release.Name }}
app.cloud.tibco.com/owner: {{ include "bc-webserver.cp-instance-id" . }}
{{- end -}}

{{/*
Standard labels added to all resources created by this chart.
Includes labels used as selectors (i.e. template "labels.selector")
*/}}
{{- define "bc-webserver.shared.labels.standard" -}}
{{ include  "bc-webserver.shared.labels.selector" . }}
helm.sh/chart: {{ include "bc-webserver.shared.labels.chartLabelValue" . }}
app.kubernetes.io/version: {{ .Chart.AppVersion }}
{{- end -}}

{{/*
    ===========================================================================
    SECTION: general purpose functions
    ===========================================================================
*/}}


{{- define "bc-webserver.image.registry" }}
    {{- default "" .Values.global.tibco.containerRegistry.url }}
{{- end }}

{{/* set repository based on the registry url. We will have different repo for each one. */}}
{{- define "bc-webserver.bcce.image.repository" -}}
  {{- default "" .Values.global.tibco.containerRegistry.repository }}
{{- end -}}

{{/* set repository based on the registry url. We will have different repo for each one. */}}
{{- define "bc-webserver.integration.image.repository" -}}
  {{- default "" .Values.global.tibco.containerRegistry.repository }}
{{- end -}}

{{/* PVC configured for control plane. Fail if the pvc not exist */}}
{{- define "bc-webserver.pvc-name" }}
{{- if empty .Values.global.external.storage.pvcName -}}
{{- "control-plane-pvc" }}
{{- else -}}
{{- .Values.global.external.storage.pvcName }}
{{- end }}
{{- end }}

{{/* Image pull secret configured for control plane. default value empty */}}
{{- define "bc-webserver.container-registry.secret" }}
{{- if .Values.imagePullSecret }}
  {{- .Values.imagePullSecret }}
{{- else }}
  {{- if and .Values.global.tibco.containerRegistry.username .Values.global.tibco.containerRegistry.password }}
     {{- "tibco-container-registry-credentials" }}
  {{- end }}
{{- end }}
{{- end }}

{{/* Control plane instance Id. default value local */}}
{{- define "bc-webserver.cp-instance-id" }}
  {{- default "" .Values.global.tibco.controlPlaneInstanceId }}
{{- end }}

{{/* Service account configured for control plane. fail if service account not exist */}}
{{- define "bc-webserver.service-account-name" }}
{{- if .Values.serviceAccount }}
  {{- .Values.serviceAccount }}
{{- else }}
  {{- default "" .Values.global.tibco.serviceAccount }}
{{- end }}
{{- end }}

{{/* Control plane OTEL service. default value otel-services */}}
{{- define "bc-webserver.cp-otel-services" }}
  {{- "otel-services."}}{{ .Release.Namespace }}{{".svc.cluster.local" }}
{{- end }}

{{/* The EDI switch as "true"/"false": a bool, or exactly the lowercase string "true"/"false" (as --set parses); unset or null = false; anything else fails. Keep identical to bc-recipes.ediEnabled. */}}
{{- define "bc-webserver.ediEnabled" -}}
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
