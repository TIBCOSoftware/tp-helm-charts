{{- define "bcce-cas.name" -}}
{{- default .Chart.Name .Values.nameOverride | trunc 63 | trimSuffix "-" }}
{{- end }}

{{- define "bcce-cas.fullname" -}}
{{- if .Values.fullnameOverride }}
{{- .Values.fullnameOverride | trunc 63 | trimSuffix "-" }}
{{- else }}
{{- $global := .Values.global | default dict }}
{{- $base := default .Release.Name $global.instanceName }}
{{- $name := default .Chart.Name .Values.nameOverride }}
{{- if contains $name $base }}
{{- $base | trunc 63 | trimSuffix "-" }}
{{- else }}
{{- printf "%s-%s" $base $name | trunc 63 | trimSuffix "-" }}
{{- end }}
{{- end }}
{{- end }}

{{- define "bcce-cas.labels" -}}
{{- include "bcceCommon.objectLabels" . -}}
{{- end }}

{{- define "bcce-cas.selectorLabels" -}}
{{- $global := .Values.global | default dict -}}
app.kubernetes.io/name: {{ include "bcce-cas.name" . }}
app.kubernetes.io/instance: {{ default .Release.Name $global.instanceName }}
{{- end }}

{{/*
Delegates to bcceCommon: on cp the pod runs as the shared Data Plane service account and
this chart creates no RBAC; standalone behaviour is unchanged. The fullname is resolved
HERE and handed over — the library cannot reach this chart's fullnameOverride/nameOverride
(BCCE-4742).
*/}}
{{- define "bcce-cas.serviceAccountName" -}}
{{- include "bcceCommon.serviceAccountName" (dict "context" . "fullname" (include "bcce-cas.fullname" .)) -}}
{{- end }}

{{- define "bcce-cas.annotations" -}}
{{- include "bcceCommon.mergeAnnotations" . -}}
{{- end }}

{{- define "bcce-cas.namespace" -}}
{{- include "bcceCommon.namespace" . -}}
{{- end }}

{{/* BCCE-6027: bcce-cas.image removed — deployment.yaml calls bcceCommon.image directly. */}}

{{- define "bcce-cas.resolvedTargetPort" -}}
{{- $svcTarget := .Values.service.targetPort | default 0 -}}
{{- if and (int $svcTarget) (gt (int $svcTarget) 0) -}}
{{- $svcTarget -}}
{{- else -}}
{{- .Values.cas.port | default 7070 -}}
{{- end -}}
{{- end }}

{{- define "bcce-cas.checksumConfig" -}}
{{- include (print $.Template.BasePath "/configmap.yaml") . | sha256sum }}
{{- end }}

{{- define "bcce-cas.checksumSecretLog4j2" -}}
{{- /* BCCE-6564 D23: hash the log4j2 Secret this pod MOUNTS -- the -fluentbit twin with the
       switch on, the plain one with it off. A toggle still rolls the pod (its secretName changes). */}}
{{- include (print $.Template.BasePath (ternary "/secret-log4j2-fluentbit.yaml" "/secret-log4j2.yaml" (eq (include "bcceCommon.fluentbitEnabled" .) "true"))) . | sha256sum }}
{{- end }}

{{/*
Checksum for the fluent-bit config ConfigMap (BCCE-5972)
Same idiom as the secrets above. Only called from the deployment under the sidecar's own
gate. Since BCCE-6564 D18 the ConfigMap renders whatever the switch says; with the switch off no
pod mounts it, so its hash must not roll any pod -- which is why the annotation stays gated.
*/}}
{{- define "bcce-cas.checksumConfigMapFluentbit" -}}
{{- include (print $.Template.BasePath "/fluentbit-configmap.yaml") . | sha256sum }}
{{- end }}
