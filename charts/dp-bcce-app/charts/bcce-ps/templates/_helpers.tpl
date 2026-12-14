{{/*
Expand the name of the chart.
*/}}
{{- define "bcce-ps.name" -}}
{{- .Chart.Name | trunc 63 | trimSuffix "-" }}
{{- end }}

{{/*
Create a default fully qualified app name.
We truncate at 63 chars because some Kubernetes name fields are limited to this (by the DNS naming spec).
*/}}
{{- define "bcce-ps.fullname" -}}
{{- $global := .Values.global | default dict }}
{{- $base := default .Release.Name $global.instanceName }}
{{- printf "%s-bcce-ps" $base | trunc 63 | trimSuffix "-" }}
{{- end }}

{{/*
Common labels - delegates to bcceCommon.objectLabels (BCCE-6250)
*/}}
{{- define "bcce-ps.labels" -}}
{{- include "bcceCommon.objectLabels" . -}}
{{- end }}

{{/*
Selector labels
*/}}
{{- define "bcce-ps.selectorLabels" -}}
{{- $global := .Values.global | default dict -}}
app.kubernetes.io/name: {{ include "bcce-ps.name" . }}
app.kubernetes.io/instance: {{ default .Release.Name $global.instanceName }}
{{- end }}

{{/*
Create the name of the service account to use
Delegates to bcceCommon: on cp the pod runs as the shared Data Plane service account and
this chart creates no RBAC; standalone behaviour is unchanged. The fullname is resolved
HERE and handed over — the library cannot reach this chart's fullnameOverride/nameOverride
(BCCE-4742), and bcce-ps.fullname honours neither, which is exactly why it is not
re-derived there.
*/}}
{{- define "bcce-ps.serviceAccountName" -}}
{{- include "bcceCommon.serviceAccountName" (dict "context" . "fullname" (include "bcce-ps.fullname" .)) -}}
{{- end }}

{{/*
Common annotations - Delegate to bcceCommon for 3-level precedence
*/}}
{{- define "bcce-ps.annotations" -}}
{{- include "bcceCommon.mergeAnnotations" . }}
{{- end }}

{{/*
Namespace - 3-level precedence: chart > global > release
*/}}
{{- define "bcce-ps.namespace" -}}
{{- include "bcceCommon.namespace" . -}}
{{- end }}

{{/*
BCCE-6027: bcce-ps.imageTag and bcce-ps.image removed. imageTag was a hand-rolled copy of
the precedence chain (including the Chart.AppVersion arm bcceCommon.imageTag now refuses);
image passed bcceCommon.resolveImage a dict keyed root/repository/tag/chartRegistry when
that helper reads context/image/helperName, so `.context` was nil and it would have failed
on first use. Neither had a call site — deployment.yaml uses bcceCommon.image.
*/}}

{{/*
Get the log4j2 secret name
*/}}
{{- define "bcce-ps.log4j2SecretName" -}}
{{- if .Values.secrets.log4j2.existingSecret }}
{{- .Values.secrets.log4j2.existingSecret }}
{{- else }}
{{- printf "%s-%s" (include "bcce-ps.fullname" .) "log4j2" }}
{{- end }}
{{- end }}

{{/*
Get the customized properties secret name
*/}}
{{- define "bcce-ps.customizedSecretName" -}}
{{- if .Values.secrets.customized.existingSecret }}
{{- .Values.secrets.customized.existingSecret }}
{{- else }}
{{- printf "%s-%s" (include "bcce-ps.fullname" .) "customized" }}
{{- end }}
{{- end }}

{{/*
Get the encryption key secret name
*/}}
{{- define "bcce-ps.encryptionKeySecretName" -}}
{{- if .Values.secrets.encryptionKey.existingSecret }}
{{- .Values.secrets.encryptionKey.existingSecret }}
{{- else }}
{{- printf "%s-%s" (include "bcce-ps.fullname" .) "encryption-key" }}
{{- end }}
{{- end }}

{{/*
Get the configmap name
*/}}
{{- define "bcce-ps.configMapName" -}}
{{- printf "%s-%s" (include "bcce-ps.fullname" .) "configmap" }}
{{- end }}

{{/* BCCE-4941: bcce-ps.log4j2Config removed — it hardcoded "config/log4j2.xml" and read no
     value (D3b: ps advertised a configFile key it did not honour). Superseded by the shared
     bcceCommon.log4j2SecretBody helper, which secret-log4j2.yaml now calls directly and which
     genuinely honours secrets.log4j2.configFile. */}}

{{/*
Customized properties content from config file
*/}}
{{- define "bcce-ps.customizedProperties" -}}
{{- .Files.Get "config/customized.properties" -}}
{{- end }}

{{/*
Encryption key properties content from config file
*/}}
{{- define "bcce-ps.encryptionKeyProperties" -}}
{{- .Files.Get "config/encryption_key.properties" -}}
{{- end }}

{{/* BCCE-6027: bcce-ps.helperUtilityImage removed — deployment.yaml calls
     bcceCommon.helperUtilityImage directly. */}}

{{/*
================================================================================
CHECKSUM HELPERS
================================================================================
These helpers compute SHA256 checksums of ConfigMaps and Secrets used by the
Deployment. When the checksum annotation changes, Kubernetes triggers a 
rolling update of the pods.
*/}}

{{/*
Checksum for the main ConfigMap
*/}}
{{- define "bcce-ps.checksumConfig" -}}
{{- include (print $.Template.BasePath "/configmap.yaml") . | sha256sum }}
{{- end }}

{{/*
Checksum for the Log4j2 secret
*/}}
{{- define "bcce-ps.checksumSecretLog4j2" -}}
{{- /* BCCE-6564 D23: hash the log4j2 Secret this pod MOUNTS -- the -fluentbit twin with the
       switch on, the plain one with it off. A toggle still rolls the pod (its secretName changes). */}}
{{- include (print $.Template.BasePath (ternary "/secret-log4j2-fluentbit.yaml" "/secret-log4j2.yaml" (eq (include "bcceCommon.fluentbitEnabled" .) "true"))) . | sha256sum }}
{{- end }}

{{/*
Checksum for the customized secret
*/}}
{{- define "bcce-ps.checksumSecretCustomized" -}}
{{- include (print $.Template.BasePath "/secret-customized.yaml") . | sha256sum }}
{{- end }}

{{/*
Checksum for the encryption key secret
*/}}
{{- define "bcce-ps.checksumSecretEncryptionKey" -}}
{{- include (print $.Template.BasePath "/secret-encryption-key.yaml") . | sha256sum }}
{{- end }}

{{/*
Checksum for the fluent-bit config ConfigMap (BCCE-5972)
Same idiom as the secrets above. Only called from the deployment under the sidecar's own
gate. Since BCCE-6564 D18 the ConfigMap renders whatever the switch says; with the switch off no
pod mounts it, so its hash must not roll any pod -- which is why the annotation stays gated.
*/}}
{{- define "bcce-ps.checksumConfigMapFluentbit" -}}
{{- include (print $.Template.BasePath "/fluentbit-configmap.yaml") . | sha256sum }}
{{- end }}
