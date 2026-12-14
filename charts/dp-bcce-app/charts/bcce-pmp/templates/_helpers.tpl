{{- define "bcce-pmp.name" -}}
{{- default .Chart.Name .Values.nameOverride | trunc 63 | trimSuffix "-" }}
{{- end }}

{{- define "bcce-pmp.fullname" -}}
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

{{- define "bcce-pmp.labels" -}}
{{- include "bcceCommon.objectLabels" . -}}
{{- end }}

{{- define "bcce-pmp.selectorLabels" -}}
{{- $global := .Values.global | default dict -}}
app.kubernetes.io/name: {{ include "bcce-pmp.name" . }}
app.kubernetes.io/instance: {{ default .Release.Name $global.instanceName }}
{{- end }}

{{/*
Delegates to bcceCommon: on cp the pod runs as the shared Data Plane service account and
this chart creates no RBAC; standalone behaviour is unchanged. The fullname is resolved
HERE and handed over — the library cannot reach this chart's fullnameOverride/nameOverride
(BCCE-4742).
*/}}
{{- define "bcce-pmp.serviceAccountName" -}}
{{- include "bcceCommon.serviceAccountName" (dict "context" . "fullname" (include "bcce-pmp.fullname" .)) -}}
{{- end }}

{{- define "bcce-pmp.annotations" -}}
{{- include "bcceCommon.mergeAnnotations" . -}}
{{- end }}

{{- define "bcce-pmp.namespace" -}}
{{- include "bcceCommon.namespace" . -}}
{{- end }}

{{/* BCCE-6027: bcce-pmp.image removed — deployment.yaml calls bcceCommon.image directly. */}}

{{- define "bcce-pmp.privateKeySecretName" -}}
{{- if .Values.ssl.privateKey.existingSecret }}
{{- .Values.ssl.privateKey.existingSecret }}
{{- else }}
{{- .Values.ssl.privateKey.secretName }}
{{- end }}
{{- end }}

{{- define "bcce-pmp.certificateSecretName" -}}
{{- if .Values.ssl.certificate.existingSecret }}
{{- .Values.ssl.certificate.existingSecret }}
{{- else }}
{{- .Values.ssl.certificate.secretName }}
{{- end }}
{{- end }}

{{- define "bcce-pmp.checksumConfig" -}}
{{- include (print $.Template.BasePath "/configmap.yaml") . | sha256sum }}
{{- end }}

{{- define "bcce-pmp.checksumSecretLog4j2" -}}
{{- /* BCCE-6564 D23: hash the log4j2 Secret this pod MOUNTS -- the -fluentbit twin with the
       switch on, the plain one with it off. A toggle still rolls the pod (its secretName changes). */}}
{{- include (print $.Template.BasePath (ternary "/secret-log4j2-fluentbit.yaml" "/secret-log4j2.yaml" (eq (include "bcceCommon.fluentbitEnabled" .) "true"))) . | sha256sum }}
{{- end }}

{{- define "bcce-pmp.checksumSecretPrivateKey" -}}
{{- include (print $.Template.BasePath "/secret-private-key.yaml") . | sha256sum }}
{{- end }}

{{- define "bcce-pmp.checksumSecretCertificate" -}}
{{- include (print $.Template.BasePath "/secret-certificate.yaml") . | sha256sum }}
{{- end }}

{{/*
Checksum for the fluent-bit config ConfigMap (BCCE-5972)
Same idiom as the secrets above. Only called from the deployment under the sidecar's own
gate. Since BCCE-6564 D18 the ConfigMap renders whatever the switch says; with the switch off no
pod mounts it, so its hash must not roll any pod -- which is why the annotation stays gated.
*/}}
{{- define "bcce-pmp.checksumConfigMapFluentbit" -}}
{{- include (print $.Template.BasePath "/fluentbit-configmap.yaml") . | sha256sum }}
{{- end }}
