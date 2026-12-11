{{/*
Expand the name of the chart.
*/}}
{{- define "bcce-as.name" -}}
{{- default .Chart.Name .Values.nameOverride | trunc 63 | trimSuffix "-" }}
{{- end }}

{{/*
Create a default fully qualified app name.
We truncate at 63 chars because some Kubernetes name fields are limited to this (by the DNS naming spec).
If release name contains chart name it will be used as a full name.
*/}}
{{- define "bcce-as.fullname" -}}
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

{{/*
Common labels - delegates to bcceCommon for consistency
*/}}
{{- define "bcce-as.labels" -}}
{{- include "bcceCommon.objectLabels" . -}}
{{- end }}

{{/*
Selector labels
*/}}
{{- define "bcce-as.selectorLabels" -}}
{{- $global := .Values.global | default dict -}}
app.kubernetes.io/name: {{ include "bcce-as.name" . }}
app.kubernetes.io/instance: {{ default .Release.Name $global.instanceName }}
{{- end }}

{{/*
Create the name of the service account to use
Delegates to bcceCommon: on cp the pod runs as the shared Data Plane service account and
this chart creates no RBAC; standalone behaviour is unchanged. The fullname is resolved
HERE and handed over — the library cannot reach this chart's fullnameOverride/nameOverride
(BCCE-4742).
*/}}
{{- define "bcce-as.serviceAccountName" -}}
{{- include "bcceCommon.serviceAccountName" (dict "context" . "fullname" (include "bcce-as.fullname" .)) -}}
{{- end }}

{{/*
Database connection URL
*/}}
{{- define "bcce-as.databaseUrl" -}}
{{- if .Values.database.url }}
{{- .Values.database.url }}
{{- else }}
{{- $host := .Values.database.config.hostname }}
{{- $port := .Values.database.config.port }}
{{- $dbname := .Values.database.config.databasename }}
{{- $props := "" }}
{{- range $key, $value := .Values.database.config.properties }}
{{- $props = printf "%s&%s=%v" $props $key $value }}
{{- end }}
{{- printf "jdbc:mysql://%s:%v/%s?%s" $host $port $dbname $props | trimSuffix "&" }}
{{- end }}
{{- end }}

{{/*
Common annotations - delegates to bcceCommon for consistency
*/}}
{{- define "bcce-as.annotations" -}}
{{- include "bcceCommon.mergeAnnotations" . -}}
{{- end }}

{{/*
Namespace - delegates to bcceCommon for consistency
*/}}
{{- define "bcce-as.namespace" -}}
{{- include "bcceCommon.namespace" . -}}
{{- end }}

{{/*
BCCE-6027: bcce-as.image and bcce-as.helperUtilityImage removed. They were pass-through
delegates, and having one per chart meant nine call sites to keep in step for a rule that
lives in one place. deployment.yaml calls bcceCommon.image / bcceCommon.helperUtilityImage
directly, as every other subchart now does.
*/}}

{{/* BCCE-4941: bcce-as.log4j2Config removed — it had ZERO include sites (D4a: dead helper,
     secret-log4j2.yaml bypassed it entirely), and its fallback emitted XML for a service
     whose dialect is JSON, so wiring it up naively would have shipped a broken config.
     Superseded by the shared bcceCommon.log4j2SecretBody helper (tplBody=true for this
     chart's JSON dialect), which secret-log4j2.yaml now calls directly. */}}

{{/*
Database properties content
*/}}
{{- define "bcce-as.databaseProperties" -}}
database_username={{ .Values.database.username }}
database_password={{ .Values.database.password }}
{{- end }}

{{/*
Credentials properties content
*/}}
{{- define "bcce-as.credentialsProperties" -}}
{{- $configFile := .Files.Get .Values.secrets.credentials.configFile -}}
{{- if $configFile -}}
{{ $configFile }}
{{- else -}}
# BCCE CMS Credentials Configuration
# Add your credentials here
{{- end }}
{{- end }}

{{/*
Customized properties content
*/}}
{{- define "bcce-as.customizedProperties" -}}
{{- $configFile := .Files.Get .Values.secrets.customized.configFile -}}
{{- if $configFile -}}
{{ $configFile }}
{{- else -}}
# BCCE CMS Customized Configuration
# Add your customized properties here
{{- end }}
{{- end }}

{{/*
Encryption key properties content
*/}}
{{- define "bcce-as.encryptionKeyProperties" -}}
{{- $configFile := .Files.Get .Values.secrets.encryptionKey.configFile -}}
{{- if $configFile -}}
{{ $configFile }}
{{- else -}}
# BCCE Encryption Key Configuration
encryption.key=DefaultEncryptionKey123
{{- end }}
{{- end }}

{{/*
Resolve service targetPort: if .Values.service.targetPort is set use it, otherwise fall back to as.port
*/}}
{{- define "bcce-as.resolvedTargetPort" -}}
{{- $svcTarget := .Values.service.targetPort | default 0 -}}
{{- if and (int $svcTarget) (gt (int $svcTarget) 0) -}}
{{- $svcTarget -}}
{{- else -}}
{{- .Values.as.port | default 8280 -}}
{{- end -}}
{{- end }}

{{/*
Certificate secret name: returns existingSecret if set, otherwise release-scoped name
*/}}
{{- define "bcce-as.certificateSecretName" -}}
{{- if .Values.ssl.certificate.existingSecret }}
{{- .Values.ssl.certificate.existingSecret }}
{{- else }}
{{- printf "%s-certificate" (include "bcce-as.fullname" .) }}
{{- end }}
{{- end }}

{{/*
Private key secret name: returns existingSecret if set, otherwise release-scoped name
*/}}
{{- define "bcce-as.privateKeySecretName" -}}
{{- if .Values.ssl.privateKey.existingSecret }}
{{- .Values.ssl.privateKey.existingSecret }}
{{- else }}
{{- printf "%s-private-key" (include "bcce-as.fullname" .) }}
{{- end }}
{{- end }}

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
{{- define "bcce-as.checksumConfig" -}}
{{- include (print $.Template.BasePath "/configmap.yaml") . | sha256sum }}
{{- end }}

{{/*
Checksum for the Log4j2 secret
*/}}
{{- define "bcce-as.checksumSecretLog4j2" -}}
{{- /* BCCE-6564 D23: hash the log4j2 Secret this pod MOUNTS -- the -fluentbit twin with the
       switch on, the plain one with it off. A toggle still rolls the pod (its secretName changes). */}}
{{- include (print $.Template.BasePath (ternary "/secret-log4j2-fluentbit.yaml" "/secret-log4j2.yaml" (eq (include "bcceCommon.fluentbitEnabled" .) "true"))) . | sha256sum }}
{{- end }}

{{/*
Checksum for the private key secret
*/}}
{{- define "bcce-as.checksumSecretPrivateKey" -}}
{{- include (print $.Template.BasePath "/secret-private-key.yaml") . | sha256sum }}
{{- end }}

{{/*
Checksum for the certificate secret
*/}}
{{- define "bcce-as.checksumSecretCertificate" -}}
{{- include (print $.Template.BasePath "/secret-certificate.yaml") . | sha256sum }}
{{- end }}

{{/*
Checksum for the fluent-bit config ConfigMap (BCCE-5972)
Same idiom as the secrets above. Only called from the deployment under the sidecar's own
gate. Since BCCE-6564 D18 the ConfigMap renders whatever the switch says; with the switch off no
pod mounts it, so its hash must not roll any pod -- which is why the annotation stays gated.
*/}}
{{- define "bcce-as.checksumConfigMapFluentbit" -}}
{{- include (print $.Template.BasePath "/fluentbit-configmap.yaml") . | sha256sum }}
{{- end }}
