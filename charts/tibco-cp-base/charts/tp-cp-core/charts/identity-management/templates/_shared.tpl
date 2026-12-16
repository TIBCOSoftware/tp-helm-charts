{{/*
  Copyright (c) 2023-2026. Cloud Software Group, Inc.
  This file is subject to the license terms contained
  in the license file that is distributed with this file.
*/}}

{{/* Create chart name and version as used by the chart label. */}}
{{- define "tp-identity-management.shared.labels.chartLabelValue" -}}
{{- printf "%s-%s" .Chart.Name .Chart.Version | replace "+" "_" | trunc 63 | trimSuffix "-" -}}
{{- end -}}

{{/* Selector labels used by the resources in this chart */}}
{{- define "tp-identity-management.shared.labels.selector" -}}
app.kubernetes.io/name: {{ include "tp-identity-management.consts.appName" . }}
app.kubernetes.io/component: {{ include "tp-identity-management.consts.component" . }}
app.kubernetes.io/part-of: {{ include "tp-identity-management.consts.team" . }}
app.kubernetes.io/managed-by: {{ .Release.Service }}
app.kubernetes.io/instance: {{ .Release.Name }}
app.cloud.tibco.com/owner: {{ .Values.global.tibco.controlPlaneInstanceId }}
{{- end -}}

{{/*
Standard labels added to all resources created by this chart.
Includes labels used as selectors (i.e. template "labels.selector")
*/}}
{{- define "tp-identity-management.shared.labels.standard" -}}
{{ include  "tp-identity-management.shared.labels.selector" . }}
app.cloud.tibco.com/created-by: {{ include "tp-identity-management.consts.team" . }}
helm.sh/chart: {{ include "tp-identity-management.shared.labels.chartLabelValue" . }}
app.kubernetes.io/version: {{ .Chart.AppVersion }}
{{- end -}}

{{- define "cp-core-configuration.service-account-name" }}
{{- if empty .Values.global.tibco.serviceAccount -}}
   {{- "control-plane-sa" }}
{{- else -}}
   {{- .Values.global.tibco.serviceAccount | quote }}
{{- end }}
{{- end }}

{{/*
JDBC driver delivery (PCP-21610). The chart ships NO JDBC driver and no default driver image: on an
Oracle install the customer provides one through global.tibco.jdbcDriver -- an image (name + tag;
registry/repository default to the CP registry) or a PersistentVolumeClaim -- and it lands on the
classpath at /ext-driver/drivers/*. Without one the render fails, rather than producing a pod that
crash-loops at boot with "Failed to load driver class".
*/}}
{{- define "tp-identity-management.jdbcDriver.source" -}}
{{- $d := .Values.global.tibco.jdbcDriver | default dict -}}
{{- $d.source | default "image" | toString -}}
{{- end -}}

{{- define "tp-identity-management.jdbcDriver.imageReference" -}}
{{- $i := (.Values.global.tibco.jdbcDriver | default dict).image | default dict -}}
{{- $registry := $i.registry | default (include "cp-core-configuration.container-registry" .) -}}
{{- $repository := $i.repository | default (include "cp-core-configuration.image-repository" .) -}}
{{- printf "%s/%s/%s:%s" $registry $repository ($i.name | toString) ($i.tag | toString) -}}
{{- end -}}

{{- define "tp-identity-management.jdbcDriver.validate" -}}
{{- $source := include "tp-identity-management.jdbcDriver.source" . -}}
{{- $d := .Values.global.tibco.jdbcDriver | default dict -}}
{{- $i := $d.image | default dict -}}
{{- $howTo := "Provide one of: (a) an image -- global.tibco.jdbcDriver.image.name and .image.tag (registry/repository default to the CP registry; the image must carry the jars under /drivers/); or (b) a volume -- global.tibco.jdbcDriver.source=pvc and .pvc.claimName (optional .pvc.subPath)." -}}
{{- if not (has $source (list "image" "pvc")) -}}
{{- fail (printf "global.tibco.jdbcDriver.source must be \"image\" or \"pvc\", got %q. %s" $source $howTo) -}}
{{- end -}}
{{- if and (eq $source "pvc") (not ($d.pvc | default dict).claimName) -}}
{{- fail (printf "global.external.db_type=oracle with jdbcDriver.source=pvc needs global.tibco.jdbcDriver.pvc.claimName. %s" $howTo) -}}
{{- end -}}
{{- if and (eq $source "image") (or (not $i.name) (not $i.tag)) -}}
{{- fail (printf "global.external.db_type=oracle needs a JDBC driver, and this chart ships none. %s" $howTo) -}}
{{- end -}}
{{- end -}}
