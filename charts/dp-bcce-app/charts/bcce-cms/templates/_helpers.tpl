{{/*
Expand the name of the chart.
*/}}
{{- define "bcce-cms.name" -}}
{{- default .Chart.Name .Values.nameOverride | trunc 63 | trimSuffix "-" }}
{{- end }}

{{/*
Create a default fully qualified app name.
We truncate at 63 chars because some Kubernetes name fields are limited to this (by the DNS naming spec).
If release name contains chart name it will be used as a full name.
*/}}
{{- define "bcce-cms.fullname" -}}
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
Common labels
Delegates to bcceCommon.objectLabels: the chart-owned standard set (plus the CP keys in cp
mode) with global.labels and this chart's own labels added on top (BCCE-6250)
*/}}
{{- define "bcce-cms.labels" -}}
{{- include "bcceCommon.objectLabels" . -}}
{{- end }}

{{/*
Selector labels
*/}}
{{- define "bcce-cms.selectorLabels" -}}
{{- $global := .Values.global | default dict -}}
app.kubernetes.io/name: {{ include "bcce-cms.name" . }}
app.kubernetes.io/instance: {{ default .Release.Name $global.instanceName }}
{{- end }}

{{/*
Create the name of the service account to use
Delegates to bcceCommon: on cp the pod runs as the shared Data Plane service account and
this chart creates no RBAC; standalone behaviour is unchanged. The fullname is resolved
HERE and handed over — the library cannot reach this chart's fullnameOverride/nameOverride
(BCCE-4742).
*/}}
{{- define "bcce-cms.serviceAccountName" -}}
{{- include "bcceCommon.serviceAccountName" (dict "context" . "fullname" (include "bcce-cms.fullname" .)) -}}
{{- end }}

{{/*
Namespace
Delegates to centralized helper from bcceCommon
*/}}
{{- define "bcce-cms.namespace" -}}
{{- include "bcceCommon.namespace" . -}}
{{- end }}

{{/* BCCE-6027: bcce-cms.image removed — deployment.yaml calls bcceCommon.image directly. */}}

{{/* BCCE-4941: bcce-cms.log4j2Config removed — superseded by the shared
     bcceCommon.log4j2SecretBody helper (handles the default asset, the operator-override
     byte-for-byte path, the override==defaultPath trap, and the missing-asset fallback for
     all seven log4j services, not just cms). secret-log4j2.yaml calls it directly. */}}

{{/*
Credentials properties content
*/}}
{{- define "bcce-cms.credentialsProperties" -}}
{{- $fileFromChart := .Files.Get .Values.secrets.credentials.configFile -}}
{{- if $fileFromChart -}}
{{ $fileFromChart }}
{{- else if .Values.secrets.credentials.configFile }}
{{ .Values.secrets.credentials.configFile }}
{{- else -}}
# BCCE CMS Credentials Configuration
# Add your credentials here
{{- end }}
{{- end }}

{{/*
Customized properties content
*/}}
{{- define "bcce-cms.customizedProperties" -}}
{{- $fileFromChart := .Files.Get .Values.secrets.customized.configFile -}}
{{- if $fileFromChart -}}
{{ $fileFromChart }}
{{- else if .Values.secrets.customized.configFile }}
{{ .Values.secrets.customized.configFile }}
{{- else -}}
# BCCE CMS Customized Configuration
# Add your customized properties here
{{- end }}
{{- end }}

{{/*
Encryption key properties content
*/}}
{{- define "bcce-cms.encryptionKeyProperties" -}}
{{- $fileFromChart := .Files.Get .Values.secrets.encryptionKey.configFile -}}
{{- if $fileFromChart -}}
{{ $fileFromChart }}
{{- else if .Values.secrets.encryptionKey.configFile }}
{{ .Values.secrets.encryptionKey.configFile }}
{{- else -}}
# BCCE Encryption Key Configuration
encryption.key=DefaultEncryptionKey123
{{- end }}
{{- end }}

{{/* BCCE-6027: bcce-cms.helperUtilityImage removed — deployment.yaml calls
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
{{- define "bcce-cms.checksumConfig" -}}
{{- include (print $.Template.BasePath "/configmap.yaml") . | sha256sum }}
{{- end }}

{{/*
Checksum for the credentials secret
*/}}
{{- define "bcce-cms.checksumSecretCredentials" -}}
{{- include (print $.Template.BasePath "/secret-credentials.yaml") . | sha256sum }}
{{- end }}

{{/*
Checksum for the Log4j2 secret
*/}}
{{- define "bcce-cms.checksumSecretLog4j2" -}}
{{- /* BCCE-6564 D23: hash the log4j2 Secret this pod MOUNTS -- the -fluentbit twin with the
       switch on, the plain one with it off. A toggle still rolls the pod (its secretName changes). */}}
{{- include (print $.Template.BasePath (ternary "/secret-log4j2-fluentbit.yaml" "/secret-log4j2.yaml" (eq (include "bcceCommon.fluentbitEnabled" .) "true"))) . | sha256sum }}
{{- end }}

{{/*
Checksum for the customized secret
*/}}
{{- define "bcce-cms.checksumSecretCustomized" -}}
{{- include (print $.Template.BasePath "/secret-customized.yaml") . | sha256sum }}
{{- end }}

{{/*
Checksum for the encryption key secret
*/}}
{{- define "bcce-cms.checksumSecretEncryptionKey" -}}
{{- include (print $.Template.BasePath "/secret-encryption-key.yaml") . | sha256sum }}
{{- end }}

{{/*
Checksum for the elasticsearch properties secret
*/}}
{{- define "bcce-cms.checksumSecretElasticsearch" -}}
{{- include (print $.Template.BasePath "/secret-elasticsearch.yaml") . | sha256sum }}
{{- end }}

{{/*
Checksum for the search-cert secret (BCCE-6140 design §5.3, create mode only — RETIRES the
truststore secret's checksum above; D1 removes JKS/truststore outright).
*/}}
{{- define "bcce-cms.checksumSecretSearchCert" -}}
{{- include (print $.Template.BasePath "/secret-search-cert.yaml") . | sha256sum }}
{{- end }}

{{/*
Checksum for the fluent-bit config ConfigMap (BCCE-5972)
Same idiom as the secrets above. Only called from the deployment under the sidecar's own
gate. Since BCCE-6564 D18 the ConfigMap renders whatever the switch says; with the switch off no
pod mounts it, so its hash must not roll any pod -- which is why the annotation stays gated.
*/}}
{{- define "bcce-cms.checksumConfigMapFluentbit" -}}
{{- include (print $.Template.BasePath "/fluentbit-configmap.yaml") . | sha256sum }}
{{- end }}

{{/*
Search (Elasticsearch/OpenSearch) properties content — dynamically generated from values.yaml.
Uses underscore-notation keys to match the Java property names the application reads.
BCCE-6042: source re-tiered from .Values.elasticsearch (chart-local, retired)
to .Values.global.elasticsearch (bcce-cms is the sole consumer either way).
BCCE-5706: re-tiered again to the mode-aware bcceCommon.search.* helpers
(global.elasticsearch -> global.search).
BCCE-6140 (design §4.1/D1) — elasticsearch_keystore_password DROPPED. It was kept here
unchanged by BCCE-5706 "because OpenSearch's own untouched type=Cert path still reads it";
that path (and global.search.keystorePassword itself) is retired outright now, closing the
loop BCCE-5706 left open. elasticsearch_api_key_encoded is NEW (§3.2) — deliberately
blank in cp mode (bcceCommon.search.apiKeyEncoded always is, in cp), because
cp mode delivers that credential via a discrete secretKeyRef env var instead
(deployment.yaml), which outranks this properties file in Spring's own
property-source precedence (system properties > environment > file).

BCCE-6140 (design §2.1/§7.3, P3) — RENAMED from bcce-cms.elasticsearchProperties and its five
keys switched from elasticsearch_* to search_*. Unlike the ConfigMap above, this is NOT a
dual-emit: this properties file is parsed exclusively by
CMSApplication.loadSearchEnvsProperty(), which now looks for search_* first and falls back to
elasticsearch_* — a two-name lookup on the READ side, not two keys on the write side — so a
hand-authored existingSecret predating this ticket (still using elasticsearch_* keys) keeps
working without this helper needing to emit both.
*/}}
{{- define "bcce-cms.searchProperties" -}}
search_username={{ include "bcceCommon.search.username" . }}
search_password={{ include "bcceCommon.search.password" . }}
search_api_key_id={{ include "bcceCommon.search.apiKeyId" . }}
search_api_key={{ include "bcceCommon.search.apiKey" . }}
search_api_key_encoded={{ include "bcceCommon.search.apiKeyEncoded" . }}
{{- end }}

{{/*
Discrete Elasticsearch/OpenSearch credential values (BCCE-5921).
Back the elasticsearch Secret's SEARCH_USERNAME/SEARCH_PASSWORD keys, which
check-search-connectivity references via secretKeyRef — the properties-file
blob above is one opaque value and cannot back a secretKeyRef, so these two
discrete keys exist alongside it for exactly that init container.
BCCE-5706: re-tiered to bcceCommon.search.* (see searchProperties above).
*/}}
{{- define "bcce-cms.searchUsername" -}}
{{- include "bcceCommon.search.username" . -}}
{{- end }}

{{- define "bcce-cms.searchPassword" -}}
{{- include "bcceCommon.search.password" . -}}
{{- end }}

{{/*
BCCE-6043 (R10-7): discrete API-Key credential values, same reason and same
mechanism as searchUsername/searchPassword above — check-search-connectivity
needs SEARCH_API_KEY_ID/SEARCH_API_KEY as their own secretKeyRef-able Secret
keys so the probe can authenticate with authMode=apiKey instead of Basic.
BCCE-5706: re-tiered to bcceCommon.search.*.
*/}}
{{- define "bcce-cms.searchApiKeyId" -}}
{{- include "bcceCommon.search.apiKeyId" . -}}
{{- end }}

{{- define "bcce-cms.searchApiKey" -}}
{{- include "bcceCommon.search.apiKey" . -}}
{{- end }}

{{/*
BCCE-5706 (design §3.6, R6-B1) — discrete apiKeyEncoded credential value, same
mechanism as searchApiKeyId/searchApiKey above, for the STANDALONE path only.
This is never called for the cp-mode arm of the init container's env entry
(deployment.yaml) or the main container's env entry — cp mode routes both
directly at CP's own named Secret via bcceCommon.search.apiKeySecretName/
apiKeySecretKey instead (design §3.1), since bcceCommon.search.apiKeyEncoded
is deliberately always blank in cp mode.
*/}}
{{- define "bcce-cms.searchApiKeyEncoded" -}}
{{- include "bcceCommon.search.apiKeyEncoded" . -}}
{{- end }}

{{/*
Name of the Secret backing elasticsearch.properties (and, since BCCE-5921, the
discrete SEARCH_USERNAME/SEARCH_PASSWORD keys) — an existingSecret wins, else
the chart-created name. Factored out so check-search-connectivity's
secretKeyRef and the volumes/volumeMounts block below can never drift apart.
*/}}
{{- define "bcce-cms.elasticsearchSecretName" -}}
{{- .Values.secrets.elasticsearch.existingSecret | default (printf "%s-elasticsearch" (include "bcce-cms.fullname" .)) -}}
{{- end }}

{{/*
BCCE-5706 (design §3.3/§6) — name of the Secret bundling the mTLS cert material
(CA cert / client private key / client cert), mirroring elasticsearchSecretName's
pattern.

BCCE-6140 (design §5.3, D7) — EXTENDED with a second supply mode. BCCE-5706 left this
reference-only (design §3.6 Finding 1: "this Secret always already exists ... the chart
only ever points at it, never creates it") — true of THAT ticket's scope, but removing JKS
without a create path here would be a net downgrade for standalone/air-gapped installs
(§5.2). Create mode resolves to the chart-created Secret's own name; reference mode
(the original, unchanged behaviour) still delegates to bcceCommon.search.certSecretName.
Create mode is standalone-only and mutually exclusive with certSecretName — both enforced
in secret-search-cert.yaml, not here, so this stays a pure resolver.
*/}}
{{- define "bcce-cms.searchCertSecretName" -}}
{{- if .Values.secrets.searchCert.create -}}
{{- printf "%s-search-cert" (include "bcce-cms.fullname" .) -}}
{{- else -}}
{{- include "bcceCommon.search.certSecretName" . -}}
{{- end -}}
{{- end }}

{{/*
BCCE-6140 (design §5.3) — the three *SecretKey resolvers, create-mode-aware. Each falls
through to the existing bcceCommon.search.* resolver (reference mode, unchanged) UNLESS
create mode is active AND the corresponding --set-file content was actually supplied — an
operator can use create mode for CA-only trust without ever setting clientKey/clientCert,
exactly as reference mode allows today (§3.4's second table row).
*/}}
{{- define "bcce-cms.searchCaCertSecretKey" -}}
{{- if eq (include "bcceCommon.search.isRdbms" .) "true" -}}
{{- else if and .Values.secrets.searchCert.create .Values.secrets.searchCert.caCert -}}
{{- .Values.secrets.searchCert.keys.caCert -}}
{{- else if not .Values.secrets.searchCert.create -}}
{{- include "bcceCommon.search.caCertSecretKey" . -}}
{{- end -}}
{{- end }}

{{- define "bcce-cms.searchMtlsClientPrivateKeySecretKey" -}}
{{- if eq (include "bcceCommon.search.isRdbms" .) "true" -}}
{{- else if and .Values.secrets.searchCert.create .Values.secrets.searchCert.clientKey -}}
{{- .Values.secrets.searchCert.keys.clientKey -}}
{{- else if not .Values.secrets.searchCert.create -}}
{{- include "bcceCommon.search.mtlsClientPrivateKeySecretKey" . -}}
{{- end -}}
{{- end }}

{{- define "bcce-cms.searchMtlsClientCertSecretKey" -}}
{{- if eq (include "bcceCommon.search.isRdbms" .) "true" -}}
{{- else if and .Values.secrets.searchCert.create .Values.secrets.searchCert.clientCert -}}
{{- .Values.secrets.searchCert.keys.clientCert -}}
{{- else if not .Values.secrets.searchCert.create -}}
{{- include "bcceCommon.search.mtlsClientCertSecretKey" . -}}
{{- end -}}
{{- end }}

{{/*
BCCE-6147 — THE live implementation, MODE-SPLIT. Cp is unchanged from BCCE-6140/BCCE-5706:
mTLS is present iff BOTH client-identity keys resolved above are non-blank — wholly DERIVED,
never reading global.search.mtlsEnabled, because PCP-22142 established that cp's own
`sslEnabled` means "TLS is on, client cert optional", not "mutual TLS".

Standalone now makes global.search.mtlsEnabled the SOLE authoritative switch
(bcceCommon.search.mtlsFlagOn — FLAT, not tri-state; see that helper's own comment for why),
reading the create-mode-aware resolvers above instead of raw global.search.* so reference mode
and BCCE-6140's create mode agree identically. true + incomplete material fails loudly at
render (the material-completeness guard this chart lost when BCCE-5706 made the field inert,
restored here rather than in bcceCommon.search.assertComplete — that helper resolves
certSecretName/the client keys from raw global.search.* and runs from two different value
contexts depending on which template triggered it, so it cannot see create mode at all; this
helper already has create-mode-aware resolved values AND runs once per render regardless of
call site). false, or mtlsEnabled left unset (flat: the two are the same state), renders
successfully with mTLS off and any configured client-cert material simply unused — Reading B
(design §0), the direct repair of "a security-relevant setting is silently inverted". Deliberately
NOT re-checked here: certSecretName — reference mode's requirement for it is narrowed-but-still-
owned by bcceCommon.search.assertComplete (`:4341-4343` equivalent); create mode has no
certSecretName to check at all (the chart names its own Secret), so re-checking it here would
reopen the very "guard placed somewhere structurally blind to create mode" defect this design
exists to close.
BCCE-6370 — rdbms: always "false" (no search engine, so no TLS to it); the three *SecretKey
resolvers above resolve blank for the same reason. Every search-mtls mount, volume, env entry
and annotation keyed on these four therefore drops out with no gate of its own.
*/}}
{{- define "bcce-cms.searchMtlsEnabled" -}}
{{- if eq (include "bcceCommon.search.isRdbms" .) "true" -}}
false
{{- else -}}
{{- $key := include "bcce-cms.searchMtlsClientPrivateKeySecretKey" . -}}
{{- $crt := include "bcce-cms.searchMtlsClientCertSecretKey" . -}}
{{- $derived := and $key $crt -}}
{{- if eq (include "bcceCommon.installMode" .) "cp" -}}
{{- if $derived -}}true{{- else -}}false{{- end -}}
{{- else if eq (include "bcceCommon.search.mtlsFlagOn" .) "true" -}}
{{- if not $derived -}}
{{- fail "BCCE: global.search.mtlsEnabled=true but the client-certificate material is incomplete. Reference mode needs both global.search.mtlsClientPrivateKeySecretKey and .mtlsClientCertSecretKey; create mode needs both bcce-cms.secrets.searchCert.clientKey and .clientCert (--set-file). Supply both, or set mtlsEnabled=false to use TLS without a client certificate." -}}
{{- end -}}
true
{{- else -}}
false
{{- end -}}
{{- end -}}
{{- end }}