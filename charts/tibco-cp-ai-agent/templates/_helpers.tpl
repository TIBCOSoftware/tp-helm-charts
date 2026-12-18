{{/*
  Copyright (c) 2023-2026. Cloud Software Group, Inc.
  This file is subject to the license terms contained
  in the license file that is distributed with this file.
*/}}

{{/*
Expand the name of the chart.
*/}}
{{- define "tibco-cp-ai-agent.name" -}}
{{- default .Chart.Name .Values.nameOverride | trunc 63 | trimSuffix "-" }}
{{- end }}

{{/*
Create a default fully qualified app name.
We truncate at 63 chars because some Kubernetes name fields are limited to this (by the DNS naming spec).
If release name contains chart name it will be used as a full name.
*/}}
{{- define "tibco-cp-ai-agent.fullname" -}}
{{- if .Values.fullnameOverride }}
{{- .Values.fullnameOverride | trunc 63 | trimSuffix "-" }}
{{- else }}
{{- $name := default .Chart.Name .Values.nameOverride }}
{{- if contains $name .Release.Name }}
{{- .Release.Name | trunc 63 | trimSuffix "-" }}
{{- else }}
{{- printf "%s-%s" .Release.Name $name | trunc 63 | trimSuffix "-" }}
{{- end }}
{{- end }}
{{- end }}

{{/*
Create chart name and version as used by the chart label.
*/}}
{{- define "tibco-cp-ai-agent.chart" -}}
{{- printf "%s-%s" .Chart.Name .Chart.Version | replace "+" "_" | trunc 63 | trimSuffix "-" }}
{{- end }}

{{/*
Common labels
*/}}
{{- define "tibco-cp-ai-agent.labels" -}}
helm.sh/chart: {{ include "tibco-cp-ai-agent.chart" . }}
{{ include "tibco-cp-ai-agent.selectorLabels" . }}
{{- if .Chart.AppVersion }}
app.kubernetes.io/version: {{ .Chart.AppVersion | quote }}
{{- end }}
platform.tibco.com/controlplane-instance-id: {{ .Values.global.tibco.controlPlaneInstanceId }}
app.kubernetes.io/managed-by: {{ .Release.Service }}
{{- end }}

{{/*
Selector labels
*/}}
{{- define "tibco-cp-ai-agent.selectorLabels" -}}
app.kubernetes.io/name: {{ include "tibco-cp-ai-agent.name" . }}
app.kubernetes.io/instance: {{ .Release.Name }}
{{- end }}

{{- define "tp-control-plane-dnsdomain-configmap" }}tp-cp-core-dnsdomains{{ end -}}

{{/* Database configuration configmap name for ai-agent */}}
{{- define "tibco-cp-ai-agent.consts.db.configuration" -}}
{{- .Values.global.external.db_config_name | default "provider-cp-ai-agent-database-config" -}}
{{- end -}}

{{/* Database credentials secret name for ai-agent */}}
{{- define "tibco-cp-ai-agent.consts.db.credentials" -}}
{{- .Values.global.external.db_secret_name | default "provider-cp-ai-agent-database-credential" -}}
{{- end -}}

{{/* Create ai-agent DB config/secret only when not reusing base DB configmap */}}
{{- define "tibco-cp-ai-agent.create.db.resources" -}}
{{- if eq (include "tibco-cp-ai-agent.consts.db.configuration" .) "provider-cp-database-config" -}}
false
{{- else -}}
true
{{- end -}}
{{- end -}}

{{/* Create ai-agent DB secret based on DB config reuse mode */}}
{{- define "tibco-cp-ai-agent.create.db.secret" -}}
{{- include "tibco-cp-ai-agent.create.db.resources" . -}}
{{- end -}}

{{/*
  The Control Plane database engine, "postgres" or "oracle".
  Read from global.external.db_type, the one value the Control Plane charts read, so TESSA has
  no engine setting of its own. Absent or empty is "postgres", the shipped default. The nil
  check comes BEFORE toString: toString on an absent key yields the non-empty "<nil>", which
  `default` never replaces. Validated in db-engine-validate.yaml.
*/}}
{{- define "tibco-cp-ai-agent.db.engine" -}}
{{- $engine := "postgres" -}}
{{- $raw := dig "external" "db_type" nil (.Values.global | default dict) -}}
{{- if not (kindIs "invalid" $raw) -}}
{{- $engine = toString $raw | default "postgres" -}}
{{- end -}}
{{- $engine -}}
{{- end -}}

{{/*
  Oracle over TLS (TCPS, verify-full), the same contract tibco-cp-base and
  tibco-cp-mcp-hub follow.

  The mode is a value of THIS release: Helm releases share no `global`, so tibco-cp-base's
  db_ssl_mode never reaches this chart, while ORACLE_PORT comes from the CP ConfigMap (DBPort),
  which on a verify-full CP is the TCPS listener. Only disable and verify-full exist on Oracle;
  db-engine-validate.yaml refuses anything else.

  Schema runners (db-setup Job, db-cleanup Job, check-sql-schema-version initContainer):
  oracle-helper.bash in the cpScripts image selects TCPS from DB_SSL_MODE and trusts the system
  CA bundle, so the CA PEM is mounted over /etc/ssl/certs/ca-certificates.crt by subPath.

  Application container: the agent connects through python-oracledb (thin, no wallet). It reads
  DB_SSL_MODE and the CA file named by DB_SSL_ROOT_CERT, from the db-ssl-cert directory mount the
  Postgres arm already uses.

  `enabled` prints "true" or nothing, so it can be used directly as an `if` condition. Every
  mount and its volume use that same condition.
*/}}
{{- define "tibco-cp-ai-agent.db.oracleTls.mode" -}}
{{- toString (dig "external" "db_ssl_mode" "" (.Values.global | default dict)) | default "disable" -}}
{{- end -}}

{{- define "tibco-cp-ai-agent.db.oracleTls.enabled" -}}
{{- if and (eq (include "tibco-cp-ai-agent.db.engine" .) "oracle") (eq (include "tibco-cp-ai-agent.db.oracleTls.mode" .) "verify-full") -}}true{{- end -}}
{{- end -}}

{{- define "tibco-cp-ai-agent.db.oracleTls.caFile" -}}
{{- default "db_ssl_root.cert" (dig "tibco" "db_ssl_root_cert_filename" "" (.Values.global | default dict)) -}}
{{- end -}}

{{- define "tibco-cp-ai-agent.db.oracleTls.runnerVolumeMount" -}}
- name: oracle-db-ca
  mountPath: /etc/ssl/certs/ca-certificates.crt
  subPath: {{ include "tibco-cp-ai-agent.db.oracleTls.caFile" . | quote }}
  readOnly: true
{{- end -}}

{{- define "tibco-cp-ai-agent.db.oracleTls.volume" -}}
- name: oracle-db-ca
  secret:
    secretName: {{ dig "tibco" "db_ssl_root_cert_secretname" "" (.Values.global | default dict) | quote }}
{{- end -}}

{{- define "tibco-cp-ai-agent.db.oracleTls.appEnv" -}}
- name: DB_SSL_MODE
  value: "verify-full"
- name: DB_SSL_ROOT_CERT
  value: {{ printf "/private/tsc/certificates/%s" (include "tibco-cp-ai-agent.db.oracleTls.caFile" .) | quote }}
{{- end -}}

{{/*
  The runtime TLS-mode preflight for the Oracle schema runners, the same check
  tibco-cp-mcp-hub runs. It compares the CP's DBSSLMode (CONFIG_DB_SSL_MODE, optional: an older
  cp-base has no such key, and the ConfigMap can be gone during an uninstall) with the mode this
  release rendered (EXPECTED_DB_SSL_MODE). On a mismatch the runner exits 4 before db-helper.bash
  is called, with one line naming both settings, instead of retrying ORA-12547 until it gives up.
  Only disable and verify-full are compared; an empty or unset DBSSLMode skips the check, and any
  other value is reported and skipped. `preflight` takes (dict "phase" "install") or
  (dict "phase" "cleanup").
*/}}
{{- define "tibco-cp-ai-agent.db.oracleTls.preflightEnv" -}}
- name: CONFIG_DB_SSL_MODE
  valueFrom:
    configMapKeyRef:
      name: {{ include "tibco-cp-ai-agent.consts.db.configuration" . }}
      key: DBSSLMode
      optional: true
- name: EXPECTED_DB_SSL_MODE
  value: {{ include "tibco-cp-ai-agent.db.oracleTls.mode" . | quote }}
{{- end -}}

{{- define "tibco-cp-ai-agent.db.oracleTls.preflight" -}}
{{- $phase := .phase | default "install" -}}
{{- if not (has $phase (list "install" "cleanup")) -}}
{{- fail (printf "tibco-cp-ai-agent.db.oracleTls.preflight: phase must be install or cleanup, got %q" $phase) -}}
{{- end -}}
case "${CONFIG_DB_SSL_MODE:-}" in
  "") ;;
  disable|verify-full)
    if [ "$CONFIG_DB_SSL_MODE" != "$EXPECTED_DB_SSL_MODE" ]; then
      echo "ERROR: the control plane database uses db_ssl_mode '$CONFIG_DB_SSL_MODE' (DBSSLMode in the control plane database ConfigMap) but this tibco-cp-ai-agent release was rendered with global.external.db_ssl_mode '$EXPECTED_DB_SSL_MODE'; the database port would be dialled in the wrong protocol."
      {{- if eq $phase "cleanup" }}
      echo "The uninstall cleanup did NOT run: the TESSA Oracle user and schema (${DB_PREFIX}aiagentuser) and the aiagent-oracle-credential Secret were left in place and must be removed by hand."
      {{- else }}
      echo "Fix: set global.external.db_ssl_mode='$CONFIG_DB_SSL_MODE' on the tibco-cp-ai-agent release and upgrade it."
      {{- end }}
      exit 4
    fi ;;
  *)
    echo "WARN: DBSSLMode in the control plane database ConfigMap is '$CONFIG_DB_SSL_MODE', which the Oracle schema runner does not use (only disable and verify-full); skipping the TLS-mode check." ;;
esac
{{- end -}}

{{/*
  The chart version oracle-helper.bash resolves against the Oracle version-map.
  The helper demands an EXACT top-level key, so the prerelease part is dropped: every
  1.23.0-alpha.N chart resolves the "1.23.0" entry. A new major.minor.patch line needs its own
  entry in scripts/database/oracle/tibco-cp-ai-agent/version-map.yaml.
*/}}
{{- define "tibco-cp-ai-agent.db.oracleTargetVersion" -}}
{{- $v := semver .Chart.Version -}}
{{- printf "%d.%d.%d" $v.Major $v.Minor $v.Patch -}}
{{- end -}}

{{/* A fixed short name for the application */}}
{{- define "tibco-cp-ai-agent.consts.appName" }}tibco-cp-ai-agent{{ end -}}

{{/* Service account configured for control plane */}}
{{- define "tibco-cp-ai-agent.service-account-name" }}
{{- if .Values.serviceAccount }}
  {{- .Values.serviceAccount }}
{{- else }}
  {{- default "" .Values.global.tibco.serviceAccount }}
{{- end }}
{{- end }}

{{/* Image pull secret for the control plane (Control Plane
     contract): prefer an explicit CP secret name global.tibco.containerRegistry.secret,
     then a local .Values.imagePullSecret override, then the platform-created
     tibco-container-registry-credentials. global.tibco.* is the CP path
     (global.cp.* is the DP/capability path). Nil-safe via dig.

     The last branch is unconditional on purpose: a control plane can create
     tibco-container-registry-credentials without passing registry credentials
     down, and with no imagePullSecrets a private registry rejects every pull. */}}
{{- define "tibco-cp-ai-agent.container-registry.secret" -}}
{{- $secret := dig "tibco" "containerRegistry" "secret" "" .Values.global -}}
{{- if $secret -}}
{{- $secret -}}
{{- else if .Values.imagePullSecret -}}
{{- .Values.imagePullSecret -}}
{{- else -}}
{{- "tibco-container-registry-credentials" -}}
{{- end -}}
{{- end }}

{{- define "tibco-cp-ai-agent.image.registry" }}
  {{- .Values.global.tibco.containerRegistry.url }}
{{- end -}}

{{/* set repository based on the registry url. We will have different repo for each one. */}}
{{- define "tibco-cp-ai-agent.image.repository" -}}
  {{- .Values.global.tibco.containerRegistry.repository }}
{{- end -}}

{{/* Control plane OTEL collector for fluentbit log collection */}}
{{- define "tibco-cp-ai-agent.cp-otel-services" -}}
  {{- "otel-services."}}{{ .Release.Namespace }}{{".svc.cluster.local" }}
{{- end -}}

{{/* Check if fluentbit logging sidecar is enabled (nil-safe for --reuse-values) */}}
{{- define "tibco-cp-ai-agent.fluentbit.enabled" -}}
{{- if .Values.global -}}
{{- if .Values.global.tibco -}}
{{- if .Values.global.tibco.logging -}}
{{- if .Values.global.tibco.logging.fluentbit -}}
{{- if .Values.global.tibco.logging.fluentbit.enabled -}}
true
{{- end -}}
{{- end -}}
{{- end -}}
{{- end -}}
{{- end -}}
{{- end -}}
