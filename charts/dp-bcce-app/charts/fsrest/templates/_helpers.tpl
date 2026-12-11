{{- define "fsrest.name" -}}
{{- default .Chart.Name .Values.nameOverride | trunc 63 | trimSuffix "-" }}
{{- end }}

{{- define "fsrest.fullname" -}}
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

{{- define "fsrest.labels" -}}
{{- include "bcceCommon.objectLabels" . -}}
{{- end }}

{{- define "fsrest.selectorLabels" -}}
{{- $global := .Values.global | default dict -}}
app.kubernetes.io/name: {{ include "fsrest.name" . }}
app.kubernetes.io/instance: {{ default .Release.Name $global.instanceName }}
{{- end }}

{{/*
Delegates to bcceCommon: on cp the pod runs as the shared Data Plane service account and
this chart creates no RBAC; standalone behaviour is unchanged. The fullname is resolved
HERE and handed over — the library cannot reach this chart's fullnameOverride/nameOverride
(BCCE-4742).
*/}}
{{- define "fsrest.serviceAccountName" -}}
{{- include "bcceCommon.serviceAccountName" (dict "context" . "fullname" (include "fsrest.fullname" .)) -}}
{{- end }}

{{- define "fsrest.annotations" -}}
{{- include "bcceCommon.mergeAnnotations" . -}}
{{- end }}

{{- define "fsrest.namespace" -}}
{{- include "bcceCommon.namespace" . -}}
{{- end }}

{{/* BCCE-6027: fsrest.image removed — deployment.yaml calls bcceCommon.image directly. */}}

{{- define "fsrest.resolvedTargetPort" -}}
{{- $svcTarget := .Values.service.targetPort | default 0 -}}
{{- if and (int $svcTarget) (gt (int $svcTarget) 0) -}}
{{- $svcTarget -}}
{{- else -}}
{{- .Values.fsrest.port | default 8080 -}}
{{- end -}}
{{- end }}

{{- define "fsrest.checksumConfig" -}}
{{- include (print $.Template.BasePath "/configmap.yaml") . | sha256sum }}
{{- end }}

{{/*
Checksum for the fluent-bit config ConfigMap (BCCE-6563, same helper as bcce-cas's BCCE-5972 one)
Same idiom as fsrest.checksumConfig above. Only called from the deployment under the sidecar's own
gate. Since BCCE-6564 D18 the ConfigMap renders whatever the switch says; with the switch off no
pod mounts it, so its hash must not roll any pod -- which is why the annotation stays gated.
*/}}
{{- define "fsrest.checksumConfigMapFluentbit" -}}
{{- include (print $.Template.BasePath "/fluentbit-configmap.yaml") . | sha256sum }}
{{- end }}

{{- /*
  fsrest.ediMountPath — where the shared EDI volume is mounted in the fsrest
  container. A HARDCODED CONSTANT, and it must stay one (BCCE-6027 / S-6, design D4).

  It is deliberately IDENTICAL to the path bcce-is mounts the same store at
  (`/mnt/bcce/fsrest-data`, bcce-is/templates/deployment.yaml). Sharing the backing
  store is necessary but NOT sufficient: on the XMLTranslator- and EDITranslator-fed
  flows bcce-is assigns `inputFile` from `getCanonicalPath()` and sends that ABSOLUTE
  path to fsrest verbatim (X12Instream, EDIFACTInstream, TRADACOMSInstream), and
  fsrest opens the string as given. A path resolved in bcce-is's filesystem only
  resolves in fsrest's if the two mount the store at the same place. bcce-is also
  does not stage the file itself on the SYNC path — FSRestNFSUtils.putFile is
  commented out at X12Instream:2401 — so it relies entirely on fsrest resolving what
  it was handed.

  Until 1.8.0 this was `storage.mountPath > fsrest.ediMountPath > /tmp`, i.e. the
  shipped default overlaid the shared store onto the container's own /tmp and no
  absolute path from bcce-is could resolve. Those keys are retired and rejected by
  bcceCommon.assertRemovedValues, because an override here silently breaks EDI.

  DO NOT make this configurable. fsrest/PARITY.md recorded "container paths may
  differ, backing store matches" as acceptable; that is wrong and has been corrected.
*/ -}}
{{- define "fsrest.ediMountPath" -}}
/mnt/bcce/fsrest-data
{{- end }}

{{- /*
  EDI data directory helpers — the five FSREST_*DIR ConfigMap keys, each a
  sub-directory of the one mount path above. Not individually overridable: an
  override would point a directory outside the shared store, which is the same
  defect as a configurable mount path (BCCE-6027 / S-6).

  WHAT CREATES THEM (BCCE-6027 / P1-T12). No longer init-edi-dirs — that container
  is gone. The storage-preflight-edi init containers on THIS chart and on bcce-is
  create them, from the canonical SIX-name set bcceCommon.ediSubdirs. Five, not six,
  are exported as keys: `retainjobs` is created and named by no key. That asymmetry
  is real and is why the two sets could drift; configmap.yaml now asserts each of
  the five basenames is a member of the canonical set rather than asserting it in
  prose.
*/ -}}
{{- define "fsrest.dataDir" -}}
{{- printf "%s/datafiles" (include "fsrest.ediMountPath" .) -}}
{{- end }}
{{- define "fsrest.guidelineDir" -}}
{{- printf "%s/guidelines" (include "fsrest.ediMountPath" .) -}}
{{- end }}
{{- define "fsrest.mapDir" -}}
{{- printf "%s/maps" (include "fsrest.ediMountPath" .) -}}
{{- end }}
{{- define "fsrest.jobsDir" -}}
{{- printf "%s/jobs" (include "fsrest.ediMountPath" .) -}}
{{- end }}
{{- define "fsrest.controlDir" -}}
{{- printf "%s/controlfiles" (include "fsrest.ediMountPath" .) -}}
{{- end }}

{{- /*
  Callback base URL. All fsrest callbacks default to {instance}-bcce-cms:6070,
  where {instance} is global.instanceName falling back to .Release.Name — the same
  base bcceCommon.fullname names the CMS Service from. Using .Release.Name here
  breaks CP mode, where the orchestrator sets releaseName != instanceName.
*/ -}}
{{- define "fsrest.cmsBaseUrl" -}}
{{- printf "http://%s-%s.%s.svc.cluster.local:%v" (default .Release.Name (.Values.global | default dict).instanceName) .Values.cms.serviceName (include "fsrest.namespace" .) .Values.cms.port -}}
{{- end }}

{{- define "fsrest.valCallbackAddr" -}}
{{- .Values.fsrest.callbacks.valCallbackAddr | default (printf "%s/cms/v1/fsIntegration/operationInfo" (include "fsrest.cmsBaseUrl" .)) -}}
{{- end }}
{{- define "fsrest.transCallbackAddr" -}}
{{- .Values.fsrest.callbacks.transCallbackAddr | default (printf "%s/cms/v1/fsIntegration/operationInfo" (include "fsrest.cmsBaseUrl" .)) -}}
{{- end }}
{{- define "fsrest.fileRequestCallbackAddr" -}}
{{- .Values.fsrest.callbacks.fileRequestCallbackAddr | default (printf "%s/cms/v1/uploadfiles/download" (include "fsrest.cmsBaseUrl" .)) -}}
{{- end }}
{{- define "fsrest.messagePostAddr" -}}
{{- .Values.fsrest.callbacks.messagePostAddr | default (printf "%s/cms/v1/intercom/post" (include "fsrest.cmsBaseUrl" .)) -}}
{{- end }}


{{- /*
  fsrest.resolvedLogLevel (BCCE-4941, R5.1/§3.3) — fsrest's four-tier log-level resolution.

  Tier 1 (raw escape hatch, wins over everything): fsrest.logLevel, used AS-IS. hasKey +
  printf "%v" rather than `| default ""` / `ne $raw ""`: the schema types this key
  ["string","integer","number"] because a hand-written values file yields an int/float and
  Helm's own --set always produces int64 for a bare integer. `| default ""` eats integer 0
  (sprig's default treats it as empty, so an operator asking for the vendor's OFF-equivalent
  "0" silently got tier 4's "1" instead -- the dangerous direction, more logging than asked
  for); and `ne` refuses to compare an int64/float64 against the string "" outright, aborting
  the render. hasKey checks PRESENCE, not truthiness (bcceCommon.assertRemovedValues' own
  discipline, for the identical reason), and printf "%v" normalises to a string BEFORE any
  comparison ever sees a non-string value. Go's fmt %v on a float64 is equivalent to %g,
  whose default precision is "the smallest number of digits necessary to represent the value
  uniquely", so a whole-number float (3.0) renders "3", not "3.0".

  Tiers 2/3 (named level, translated): per-service logging.rootLevel, else
  global.logging.rootLevel, translated through the vendor's numeric scale below.

  Tier 4 (nothing set anywhere): "1" (Warnings) -- fsrest's own unchanged default.

  AUTHORITATIVE MAPPING (PRD §3.3, TIBCO Foresight(R) REST API User Guide
  TIB_fs-restapi_1.2.0_user-guide.pdf, p.70, "LogLevel"): 0=Errors, 1=Warnings (default),
  2=Recommendations, 3=Informational, 4=undefined, 5=Debug. There is NO level that means OFF
  -- 0 means Errors, which still logs. 2 (Recommendations) and 4 (undefined) are UNREACHABLE
  from any log4j level name -- neither concept exists in the log4j2/log4js vocabulary this
  map translates from. They are reachable ONLY through fsrest.logLevel (tier 1) -- the
  concrete reason that escape hatch is load-bearing, not merely a precaution.

  BCCE-6563 note on what the number MEANS in the code: "0=Errors" is the user guide's word.
  The FsREST code calls level 0 FSParams.LOGLEVEL0_ALWAYS, and every level is a VERBOSITY
  threshold, not a severity -- a message prints when its call level <= this number, and
  level-0 "always" messages include informational ones (the engine banner) as well as
  errors. So the number says how much FsREST prints, never how severe a line is; the
  severity shown in the CP Logs tab comes from the image's console formatter (see the
  FSREST_LOG_FILE comment in deployment.yaml). Nothing here renders differently.
*/ -}}
{{- define "fsrest.resolvedLogLevel" -}}
{{- $raw := "" -}}
{{- if hasKey (.Values.fsrest | default dict) "logLevel" -}}
{{- $raw = printf "%v" .Values.fsrest.logLevel -}}
{{- end -}}
{{- if ne $raw "" -}}
{{- $raw -}}
{{- else -}}
{{- $svc := (.Values.logging | default dict).rootLevel | default "" -}}
{{- $glb := ((.Values.global | default dict).logging | default dict).rootLevel | default "" -}}
{{- $set := "" -}}
{{- if ne $svc "" -}}{{- $set = $svc -}}{{- else if ne $glb "" -}}{{- $set = $glb -}}{{- end -}}
{{- if eq $set "" -}}
{{- "1" -}}
{{- else -}}
{{- /*
  OFF CLAMPS TO "0" (product decision at the gate, superseding this helper's own earlier
  fail-fast design). fsrest's numeric scale floors at 0 = Errors -- there is no silent
  state, so OFF cannot be represented exactly. The design already clamps at the OTHER end
  (TRACE and ALL both collapse to 5, the loudest rung fsrest has), so "nearest rung fsrest
  can manage" was already the governing rule for this map; OFF -> 0 is the identical move
  at the quiet end, not a new exception. Not silent in practice either: R9's umbrella
  NOTES.txt shows the resolved level per service, so an operator who set the global switch
  to OFF sees fsrest sitting at 0 alongside seven services at OFF, at install time.
  Tier 1 (fsrest.logLevel, checked above, before this branch) still short-circuits first --
  an operator who wants a vendor value OFF cannot reach (nothing does; 0 is the floor) has
  no need to anyway, but the raw escape hatch remains available for 2/4, unaffected by this
  clamp.
*/ -}}
{{- $map := dict "ERROR" "0" "FATAL" "0" "WARN" "1" "INFO" "3" "DEBUG" "5" "TRACE" "5" "ALL" "5" "OFF" "0" -}}
{{- $num := index $map (upper $set) -}}
{{- if not $num -}}
{{- fail (printf "BCCE: fsrest.logging.rootLevel/global.logging.rootLevel %q is not a recognised level. Use one of OFF, ERROR, FATAL, WARN, INFO, DEBUG, TRACE, ALL. Or set fsrest.logLevel directly to bypass translation entirely." $set) -}}
{{- end -}}
{{- $num -}}
{{- end -}}
{{- end -}}
{{- end -}}
