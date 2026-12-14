{{/*
Expand the name of the chart.
*/}}
{{- define "bcce-is.name" -}}
{{- default .Chart.Name .Values.nameOverride | trunc 63 | trimSuffix "-" }}
{{- end }}

{{/*
Create a default fully qualified app name.
We truncate at 63 chars because some Kubernetes name fields are limited to this (by the DNS naming spec).
If release name contains chart name it will be used as a full name.
*/}}
{{- define "bcce-is.fullname" -}}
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
Common labels - delegates to bcceCommon.objectLabels (BCCE-6250)
*/}}
{{- define "bcce-is.labels" -}}
{{- include "bcceCommon.objectLabels" . -}}
{{- end }}

{{/*
Selector labels
*/}}
{{- define "bcce-is.selectorLabels" -}}
{{- $global := .Values.global | default dict -}}
app.kubernetes.io/name: {{ include "bcce-is.name" . }}
app.kubernetes.io/instance: {{ default .Release.Name $global.instanceName }}
{{- end }}

{{/*
Create the name of the service account to use
Delegates to bcceCommon: on cp the pod runs as the shared Data Plane service account and
this chart creates no RBAC; standalone behaviour is unchanged. The fullname is resolved
HERE and handed over — the library cannot reach this chart's fullnameOverride/nameOverride
(BCCE-4742).
*/}}
{{- define "bcce-is.serviceAccountName" -}}
{{- include "bcceCommon.serviceAccountName" (dict "context" . "fullname" (include "bcce-is.fullname" .)) -}}
{{- end }}

{{/*
Common annotations - Delegate to bcceCommon for 3-level precedence
*/}}
{{- define "bcce-is.annotations" -}}
{{- include "bcceCommon.mergeAnnotations" . }}
{{- end }}

{{/*
Namespace - Delegate to bcceCommon for 3-level precedence
*/}}
{{- define "bcce-is.namespace" -}}
{{- include "bcceCommon.namespace" . -}}
{{- end }}

{{/*
BCCE-6027: bcce-is.image removed. It called bcceCommon.resolveImage with a bare context
instead of the (dict "context" . "image" ...) that helper takes, so `.context` was nil and
it would have failed on the first `.Values` access — dead code that had never been called,
since deployment.yaml uses bcceCommon.image.
*/}}

{{/*
Get the log4j2 secret name
*/}}
{{- define "bcce-is.log4j2SecretName" -}}
{{- if .Values.secrets.log4j2.existingSecret }}
{{- .Values.secrets.log4j2.existingSecret }}
{{- else }}
{{- printf "%s-%s" (include "bcce-is.fullname" .) "log4j2" }}
{{- end }}
{{- end }}

{{/*
Get the customized properties secret name
*/}}
{{- define "bcce-is.customizedSecretName" -}}
{{- if .Values.secrets.customized.existingSecret }}
{{- .Values.secrets.customized.existingSecret }}
{{- else }}
{{- printf "%s-%s" (include "bcce-is.fullname" .) "customized" }}
{{- end }}
{{- end }}

{{/*
Get the encryption key secret name
*/}}
{{- define "bcce-is.encryptionKeySecretName" -}}
{{- if .Values.secrets.encryptionKey.existingSecret }}
{{- .Values.secrets.encryptionKey.existingSecret }}
{{- else }}
{{- printf "%s-%s" (include "bcce-is.fullname" .) "encryption-key" }}
{{- end }}
{{- end }}

{{/*
Get the configmap name
*/}}
{{- define "bcce-is.configMapName" -}}
{{- if .Values.configMaps.existingConfigMap }}
{{- .Values.configMaps.existingConfigMap }}
{{- else }}
{{- printf "%s-%s" (include "bcce-is.fullname" .) "configmap" }}
{{- end }}
{{- end }}

{{/* BCCE-4941: bcce-is.log4j2Config removed — it hardcoded "config/log4j2.xml" and read no
     value (D3a: is ignored any override). Superseded by the shared
     bcceCommon.log4j2SecretBody helper, which secret-log4j2.yaml now calls directly and which
     genuinely honours secrets.log4j2.configFile. */}}

{{/* BCCE-6027: bcce-is.helperUtilityImage removed (unused delegate) — deployment.yaml
     already called bcceCommon.helperUtilityImage directly. */}}

{{/*
Customized properties content from config file
*/}}
{{- define "bcce-is.customizedProperties" -}}
{{- .Files.Get "config/customized.properties" -}}
{{- end }}

{{/*
Encryption key properties content from config file
*/}}
{{- define "bcce-is.encryptionKeyProperties" -}}
{{- .Files.Get "config/encryption_key.properties" -}}
{{- end }}

{{/*
BCCE-6027: bcce-is.volumeMounts and bcce-is.volumes removed. Both were dead —
nothing included either one. templates/deployment.yaml spells its volumeMounts:
and volumes: out inline (including the data-primary / data-secondary storage
volumes these two never knew about), so the pair had drifted into a stale second
description of the pod's mounts that no render consulted. Dead beyond repair,
too: this chart's values.yaml declares volumeMounts.hostPath.{enabled,path} and
nothing else, and no top-level volumes: at all — so both defines would have
nil-pointered on their first line (.Values.volumeMounts.log4j2.name) had anyone
ever called them. Edit deployment.yaml for real mount changes.
*/}}

{{/*
BCCE-6027: bcce-is.schemaCheckerImage removed. A fourth hand-rolled copy of the image
precedence logic, reading global.helperImages.schemaChecker.* — a values path that does
not exist anywhere in the chart, so any call would have nil-pointered. Nothing called it.
A real schema-checker image belongs under global.helperImages and resolves through
bcceCommon.resolveImage with a helperName, like every other helper image.
*/}}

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
{{- define "bcce-is.checksumConfig" -}}
{{- include (print $.Template.BasePath "/configmap.yaml") . | sha256sum }}
{{- end }}

{{/*
Checksum for the Log4j2 secret
*/}}
{{- define "bcce-is.checksumSecretLog4j2" -}}
{{- /* BCCE-6564 D23: hash the log4j2 Secret this pod MOUNTS -- the -fluentbit twin with the
       switch on, the plain one with it off. A toggle still rolls the pod (its secretName changes). */}}
{{- include (print $.Template.BasePath (ternary "/secret-log4j2-fluentbit.yaml" "/secret-log4j2.yaml" (eq (include "bcceCommon.fluentbitEnabled" .) "true"))) . | sha256sum }}
{{- end }}

{{/*
Checksum for the customized secret
*/}}
{{- define "bcce-is.checksumSecretCustomized" -}}
{{- include (print $.Template.BasePath "/secret-customized.yaml") . | sha256sum }}
{{- end }}

{{/*
Checksum for the encryption key secret
*/}}
{{- define "bcce-is.checksumSecretEncryptionKey" -}}
{{- include (print $.Template.BasePath "/secret-encryption-key.yaml") . | sha256sum }}
{{- end }}

{{/*
Checksum for the license secret
*/}}
{{/*
Checksum for the license Secret (BCCE-6027).

UNLIKE ITS SIBLINGS ABOVE, THIS ONE HASHES VALUES AND NOT A TEMPLATE, and it has to. The
license Secret is emitted by the UMBRELLA (bcce/templates/secret-license.yaml), and
$.Template.BasePath resolves to this subchart's own templates/ directory -- a subchart cannot
include a parent's template by path.

It used to include "/secret-license.yaml" relative to that BasePath, i.e. this chart's own
copy, which was deleted with the chart-level license tier. That include was already inert
before the deletion: the subchart copy only rendered when global.license.enabled was false, so
whenever licensing was actually ON the hash was sha256 of the empty string -- a constant, and
a rollout trigger that could never fire.

Hashing the resolved global.license map instead makes the annotation do what its name says:
change the license and the pod rolls.
*/}}
{{- define "bcce-is.checksumSecretLicense" -}}
{{- $globalLicense := dict -}}
{{- if .Values.global -}}
  {{- $globalLicense = index .Values.global "license" | default dict -}}
{{- end -}}
{{- toYaml $globalLicense | sha256sum }}
{{- end }}

{{/*
Checksum for the fluent-bit config ConfigMap (BCCE-5972)
Same idiom as the secrets above. Only called from the deployment under the sidecar's own
gate. Since BCCE-6564 D18 the ConfigMap renders whatever the switch says; with the switch off no
pod mounts it, so its hash must not roll any pod -- which is why the annotation stays gated.
*/}}
{{- define "bcce-is.checksumConfigMapFluentbit" -}}
{{- include (print $.Template.BasePath "/fluentbit-configmap.yaml") . | sha256sum }}
{{- end }}

