{{/*
Expand the name of the chart.
*/}}
{{- define "bcce.name" -}}
{{- default .Chart.Name .Values.nameOverride | trunc 63 | trimSuffix "-" }}
{{- end }}

{{/*
Create a default fully qualified app name.
*/}}
{{- define "bcce.fullname" -}}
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
Common labels -- the same one dictionary every subchart uses, bcceCommon.objectLabels
(BCCE-6250), here in the umbrella's context: name "bcce", chart "bcce-<version>", and the
three CP object keys in cp mode. It used to be a separate standard block with
global.labels appended by toYaml, which could emit a user key twice (BCCE-6247) and never
carried the CP keys. Hands its argument through, so (dict "context" . "extra" ...) adds a
per-object app.kubernetes.io/component.

Selectors and the hook-Job POD templates keep bcce.selectorLabels below. Those pods must
not carry the platform.tibco.com/* identity: CMS Services & Health and the CP health
monitor list pods by capability-instance-id, and a registration Job is not a service.
*/}}
{{- define "bcce.labels" -}}
{{- include "bcceCommon.objectLabels" . -}}
{{- end }}

{{/*
Selector labels
*/}}
{{- define "bcce.selectorLabels" -}}
{{- $global := .Values.global | default dict -}}
app.kubernetes.io/name: {{ include "bcce.name" . }}
app.kubernetes.io/instance: {{ default .Release.Name $global.instanceName }}
{{- end }}

{{/*
Return the proper image registry.

BCCE-6322 / C-4: delegates to bcceCommon.effectiveImageRegistry rather than reading
global.imageRegistry raw, so the umbrella root cannot disagree with the subcharts about
which registry an instance pulls from. Reachability is not an assumption: ten templates
in this directory already call bcceCommon.* defines, NOTES.txt among them.

⚠ CALLER CHECK, AS INSTRUCTED, AND THE ANSWER IS "NONE". `grep -rn 'bcce\.imageRegistry'`
over the whole chart tree returns ONE line -- this define itself. It has zero call sites,
in this tree and in every commit that has touched this file, so there is no caller that
could have wanted the RAW configured value instead of the effective one, and the change
moves no rendered byte. That is the same dead-scaffolding shape as the `bcce.imagePullPolicy`
BCCE-6027 deleted from this file (see the note directly below). It is delegated rather than
deleted here only because deleting an umbrella define is a contract change this round did
not scope; the convention is at least applied whole in the meantime. Deleting it is the
better end state -- file it.
*/}}
{{- define "bcce.imageRegistry" -}}
{{- include "bcceCommon.effectiveImageRegistry" . }}
{{- end }}

{{- /*
  BCCE-6027 (audit A6): the former `bcce.imagePullPolicy` was REMOVED here.

  It resolved global.imagePullPolicy | default "IfNotPresent" — the right rule — and had
  ZERO call sites, in this tree and in every commit that has touched this file. It arrived
  with the bulk chart import (59d288da6) as scaffolding and was never wired up.

  It went in the same commit that added bcceCommon.imagePullPolicy so the tree never holds
  two resolvers for one concept. It could not have been promoted into that role in any
  case: it is a two-term rule, and the resolver has to express a third, narrower tier for
  the helper-utility image and for protocols[]/supplements[] entries. It is also at the
  wrong layer — a subchart reaching up into an umbrella-defined template only works because
  we never ship a subchart on its own, which is the assumption this stream's placement
  policy exists to stop us leaning on.

  Resolution lives in charts/bcce-common/templates/_helpers.tpl, where every subchart can
  reach it. Do not reinstate a pull-policy resolver at the umbrella level.
*/ -}}

{{/*
Return the namespace.
Delegates to bcceCommon.namespace (BCCE-6121) — the single namespace resolver
every subchart already aliases — instead of a second, hand-rolled copy of the
same precedence chain. Same delegation pattern as bcce.installMode/
bcce.serviceType/bcce.effectiveTimezone below.
*/}}
{{- define "bcce.namespace" -}}
{{- include "bcceCommon.namespace" . -}}
{{- end }}

{{- /*
  BCCE-6027 (S-11): `bcce.storageClass` was REMOVED, together with the global.storageClass
  key it read. It had zero callers anywhere in the chart tree, so the value it resolved was
  never placed on a PVC or anything else — which is exactly why the key it fronted measured
  0 sentinel hits in both install modes. Storage classes are resolved per store, inside
  bcceCommon.resolvedStorage, from global.storage.{pvc,edi}.storageClass.

  Do not reinstate an umbrella-level storage-class resolver: the umbrella cannot see which
  store is being provisioned, and one class for both stores is wrong on its face — the EDI
  store needs ReadWriteMany and the data store may not.
*/ -}}

{{/*
Create the name of the global image pull secret
Delegates to bcceCommon.registrySecretName for consistent computation across all charts.
*/}}
{{- define "bcce.imagePullSecretName" -}}
{{- include "bcceCommon.registrySecretName" . -}}
{{- end }}

{{/*
Return common annotations
*/}}
{{- define "bcce.annotations" -}}
{{- with .Values.global.annotations }}
{{ toYaml . }}
{{- end }}
{{- end }}

{{- /*
  BCCE-5904: the former `bcce.database.jdbcUrl` was REMOVED here, not aliased.
  It was dead code on four counts: zero callers anywhere in the chart tree; it
  read a `global.database` block that does not exist in values.yaml so it always
  returned ""; every dialect it emitted was incomplete (no database name on
  mysql/oracle, no `databaseName=` on sqlserver); and it branched on `sqlserver`,
  which is NOT DBCONFIG's vocabulary (`mssql`) — wired up naively it would have
  matched no branch and emitted an empty URL silently.

  Replaced by the validated `bcceCommon.db.url` / `bcceCommon.db.driver` in
  charts/bcce-common/templates/_helpers.tpl, where every subchart can reach them.
  Do not reinstate a URL builder at the umbrella level.
*/ -}}

{{/*
Return the effective timezone for a chart.
Checks the chart-level `.Values.timezone` first and falls back to
`.Values.global.timezone` when present. Returns empty string if none set.
Usage: {{ include "bcce.effectiveTimezone" . }}
*/}}
{{/* Delegate to bcceCommon.effectiveTimezone for consistent behavior */}}
{{- define "bcce.effectiveTimezone" -}}
{{- include "bcceCommon.effectiveTimezone" . -}}
{{- end -}}

{{/*
Install-mode resolvers (BCCE-5669) — thin umbrella-context aliases that delegate
to the load-bearing bcceCommon.* resolvers (same delegation pattern as
bcce.effectiveTimezone -> bcceCommon.effectiveTimezone and
bcce.imagePullSecretName -> bcceCommon.registrySecretName). Subchart templates
call the bcceCommon.* versions; these give an umbrella-context probe/consumer.
  bcce.installMode  -> standalone | cp (default standalone)
  bcce.serviceType  -> NodePort | ClusterIP (explicit service.type wins)

BCCE-6027: bcce.storageMode removed. Unlike its two siblings it never acquired a
caller, so the umbrella-context probe it was meant to provide was never taken up.
BCCE-6092 / S2.1: the resolver it used to delegate to, bcceCommon.storageMode, has
itself been DELETED — it was a SECOND copy of the mode resolution that
bcceCommon.resolvedStorage also performed inline, and `global.storage.profile`
sitting above `mode` would have made the two disagree. The single resolver every
storage consumer now calls is bcceCommon.effectiveStorageMode; add an umbrella
alias for it only if an umbrella template genuinely needs one.
*/}}
{{- define "bcce.installMode" -}}
{{- include "bcceCommon.installMode" . -}}
{{- end -}}

{{- define "bcce.serviceType" -}}
{{- include "bcceCommon.serviceType" . -}}
{{- end -}}

{{/*
OIDC client registration helpers (CP mode). Used by templates/oauth2-client-jobs.yaml.
*/}}

{{/*
cp-proxy internal domain the registration job talks to (CP_DOMAIN env).
Prefers the DP service-account namespace injected by the orchestrator, falling
back to the release namespace.
*/}}
{{- define "bcce.cp.domain" -}}
{{- $cp := .Values.global.cp | default dict -}}
{{- $ns := (($cp.resources | default dict).serviceaccount | default dict).namespace | default .Release.Namespace -}}
cp-proxy.{{ $ns }}.svc.cluster.local
{{- end -}}

{{/*
Name of the Secret that will hold the registered OIDC client_id/client_secret.
The BCCE CMS consumer MUST reference this same name -- and does, by calling the SAME
bcceCommon helper rather than re-deriving it (BCCE-6227).

Defaults to "<instance>-bcce-oauth2-client-credentials", unconditionally: NOT via
bcce.fullname, whose stock Helm `contains` test dropped the "-bcce" segment for instance
names that already contained "bcce" and so made the name agree with bcce-cms only for
bcce-prefixed instances.

NOTE: oauth2ClientRegistration.outputSecretName is an umbrella-level value, so a subchart
cannot see it -- if that override is ever actually used it must be promoted to a global,
or bcce-cms will go back to looking for the default name.
*/}}
{{- define "bcce.oauth2.outputSecretName" -}}
{{- .Values.oauth2ClientRegistration.outputSecretName | default (include "bcceCommon.oauth2SecretName" .) -}}
{{- end -}}

{{/*
Short, fixed resource-name prefix for the registration Jobs. Same instance-scoped base as the
Secret above, so Job and Secret names stay in step.
*/}}
{{- define "bcce.oauth2.appName" -}}
{{- printf "%s-oauth2" (include "bcceCommon.umbrellaFullname" .) | trunc 55 | trimSuffix "-" -}}
{{- end -}}

{{/*
infra-oauth-client image, pulled from the CP container registry (shared jfrog).
Mirrors the devhub/bw5 pattern: <cp-registry-url>/<cp-repository>/<name>:<tag>.
*/}}
{{- define "bcce.oauth2.image" -}}
{{- $reg := (.Values.global.cp | default dict).containerRegistry | default dict -}}
{{- $url := required "BCCE (installMode=cp): global.cp.containerRegistry.url is required to pull the infra-oauth-client image for OIDC client registration. It is injected by the CP orchestrator." $reg.url -}}
{{- $repo := required "BCCE (installMode=cp): global.cp.containerRegistry.repository is required to pull the infra-oauth-client image for OIDC client registration. It is injected by the CP orchestrator." $reg.repository -}}
{{- printf "%s/%s/%s:%s" $url $repo .Values.oauth2ClientRegistration.image.name (.Values.oauth2ClientRegistration.image.tag | toString) -}}
{{- end -}}
