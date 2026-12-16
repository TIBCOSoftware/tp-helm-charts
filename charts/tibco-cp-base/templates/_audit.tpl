{{/*
  Copyright (c) 2023-2026. Cloud Software Group, Inc.
  This file is subject to the license terms contained
  in the license file that is distributed with this file.
*/}}

{{/*
Resolve the audit sinks from global.external.auditserver, independent of
global.external.logserver. Shared by otel-config.yaml and otel-secret.yaml so both
always agree. Returns JSON (use with fromJson):

  mode  es | quickwit (validated; anything else fails the render). dual-write is out
        of this release and fails explicitly.
  es    {endpoint, username, password, index} + esOK
        auditserver.endpoint set -> auditserver's endpoint/username/password, as a
        WHOLE (never mixed with logserver creds). Unset -> inherit logserver as a whole
        (back-compat: audit used to alias logserver; only the index was separate).
  qw    {endpoint, index} + qwOK
        auditserver.quickwit.endpoint (required, http(s) URL): phase 1 is bring-your-own
        Quickwit, the chart ships none. Quickwit has no auth, so there are no credentials.

The two sinks are kept separate so each can feed its own, isolated collector exporter
(the collector routes es|quickwit; a later dual-write could fan out to both). Key contract
for consumers: CP_AUDITSERVER_URL/USERNAME/INDEX/PASSWORD always mean the ES sink;
CP_AUDITSERVER_QUICKWIT_* the Quickwit sink; CP_AUDITSERVER_MODE which are active.
*/}}
{{- define "tibco-cp-base.audit.sinks" -}}
{{- $ext := .Values.global.external -}}
{{- $audit := $ext.auditserver | default dict -}}
{{- $mode := $audit.mode | default "es" -}}
{{- if eq $mode "dual" -}}
{{- fail "global.external.auditserver.mode=dual (write to both ES and Quickwit) is not supported in this release. Use es or quickwit" -}}
{{- end -}}
{{- if not (has $mode (list "es" "quickwit")) -}}
{{- fail (printf "global.external.auditserver.mode must be one of es|quickwit, got %q" $mode) -}}
{{- end -}}
{{- $esSrc := $ext.logserver | default dict -}}
{{- if and (not $audit.endpoint) (or $audit.username $audit.password) -}}
{{- fail "global.external.auditserver.username/password are set without auditserver.endpoint; set the endpoint too (audit and logserver credentials are never mixed)" -}}
{{- end -}}
{{- if $audit.endpoint -}}
{{- if not $audit.username -}}
{{- fail "global.external.auditserver.endpoint is set but auditserver.username is empty (audit credentials are never borrowed from logserver)" -}}
{{- end -}}
{{- $esSrc = $audit -}}
{{- end -}}
{{- $es := dict "endpoint" ($esSrc.endpoint | default "") "username" ($esSrc.username | default "") "password" ($esSrc.password | default "") "index" ($audit.index | default "") -}}
{{- /* Same identity (endpoint AND username equal logserver's) with no audit password ->
     the logserver password is that identity's password, not a mix. platform-provisioner
     recipes always pass auditserver.endpoint/username (= the logserver defaults) with an
     often-empty password, which the chart used to ignore; this keeps them working. */ -}}
{{- $log := $ext.logserver | default dict -}}
{{- if and $audit.endpoint (not $es.password) (eq $es.endpoint ($log.endpoint | default "")) (eq $es.username ($log.username | default "")) -}}
{{- $_ := set $es "password" ($log.password | default "") -}}
{{- end -}}
{{- if and (eq $mode "es") $es.endpoint $es.username (not $es.index) -}}
{{- fail "global.external.auditserver.index is empty but an ES audit endpoint is configured" -}}
{{- end -}}
{{- $esOK := and (eq $mode "es") $es.endpoint $es.username $es.index | empty | not -}}
{{- $qwCfg := $audit.quickwit | default dict -}}
{{- /* Trailing slashes are dropped so consumers can append paths (/api/v1/otlp) safely. */ -}}
{{- $qwEndpoint := regexReplaceAll "/+$" ($qwCfg.endpoint | default "") "" -}}
{{- $qwOK := false -}}
{{- if eq $mode "quickwit" -}}
{{- if not $qwEndpoint -}}
{{- fail "global.external.auditserver.mode=quickwit needs global.external.auditserver.quickwit.endpoint (bring-your-own Quickwit REST URL; the chart does not ship Quickwit)" -}}
{{- end -}}
{{- if not (regexMatch "^https?://([A-Za-z0-9]([A-Za-z0-9.-]*[A-Za-z0-9])?|\\[[0-9A-Fa-f:.]+\\])(:[0-9]{1,5})?(/[^[:space:]?#]*)?$" $qwEndpoint) -}}
{{- /* The rejected value is deliberately NOT echoed: a malformed URL may carry credentials
     that no redaction regex can reliably find, and helm errors land in CI logs. */ -}}
{{- fail "global.external.auditserver.quickwit.endpoint must be an http:// or https:// base URL with a host (hostname or [IPv6]), an optional :port and path, and no user:password@, ?query or #fragment (the value is not shown, in case it contains credentials)" -}}
{{- end -}}
{{- /* A malformed index is only rejected by Quickwit at ingest, where the
     exporter treats it as a permanent error and drops the audit batches; fail the render. */ -}}
{{- with $qwCfg.index -}}
{{- if not (regexMatch "^[a-zA-Z][a-zA-Z0-9_.-]{2,254}$" .) -}}
{{- fail "global.external.auditserver.quickwit.index must be a valid Quickwit index id: a letter, then 2-254 letters, digits, '-', '_' or '.'" -}}
{{- end -}}
{{- end -}}
{{- $qwOK = true -}}
{{- end -}}
{{- dict "mode" $mode "es" $es "esOK" $esOK "qw" (dict "endpoint" $qwEndpoint "index" ($qwCfg.index | default "")) "qwOK" $qwOK | toJson -}}
{{- end -}}
