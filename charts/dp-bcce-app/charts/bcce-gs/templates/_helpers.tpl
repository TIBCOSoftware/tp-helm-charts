{{/*
Expand the name of the chart.
*/}}
{{- define "bcce-gs.name" -}}
{{- default .Chart.Name .Values.nameOverride | trunc 63 | trimSuffix "-" }}
{{- end }}

{{/*
Create a default fully qualified app name.
We truncate at 63 chars because some Kubernetes name fields are limited to this (by the DNS naming spec).
If release name contains chart name it will be used as a full name.
*/}}
{{- define "bcce-gs.fullname" -}}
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
Namespace - Delegate to bcceCommon for 3-level precedence
*/}}
{{- define "bcce-gs.namespace" -}}
{{- include "bcceCommon.namespace" . -}}
{{- end }}

{{/*
Common labels - delegates to bcceCommon.objectLabels (BCCE-6250), adding gs's one chart-owned
extra: app.kubernetes.io/instance-name, when global.instanceName is set.

The extra is passed INTO the dictionary rather than appended as a line after the include, so
a user label of the same name cannot be emitted next to it as a duplicate key. This define is
the SOLE emitter of that label in the chart. BCCE-5674 left a duplicate of it in
bcce-gs.selectorLabels; that copy was removed because the helper feeds the immutable
spec.selector. Keep this one -- metadata labels are mutable, so this position carries no
upgrade hazard -- and do not put instance-name back into bcce-gs.selectorLabels.

Takes a chart context ONLY (it reads .Values itself), unlike the other wrappers, which hand
a (dict "context" ... "extra" ...) argument straight through.
*/}}
{{- define "bcce-gs.labels" -}}
{{- $extra := dict -}}
{{- with (.Values.global | default dict).instanceName -}}
{{- $_ := set $extra "app.kubernetes.io/instance-name" . -}}
{{- end -}}
{{- include "bcceCommon.objectLabels" (dict "context" . "extra" $extra) -}}
{{- end }}

{{/*
Selector labels

Two keys, unconditionally. gs used to emit a third — app.kubernetes.io/instance-name, gated
on global.instanceName — and was the only one of the nine subcharts with a conditional
selector. BCCE-5674 made app.kubernetes.io/instance derive from global.instanceName as well,
so the two keys came to carry the identical value; before that commit instance was
.Release.Name and the pair genuinely differed. The third key now buys nothing.

Removing it is not cosmetic. This helper feeds spec.selector.matchLabels, which is IMMUTABLE,
and the key moved with a value. Two populations, and only the first gets any protection:

  - A release predating BCCE-5674. Setting global.instanceName on it usually renames every
    object (bcceCommon.fullname derives from it), so Helm creates-new/deletes-old and never
    patches — which MASKS the hazard. It is not masked when global.instanceName equals the
    release name: no rename, Helm patches, and the upgrade dies. That is a hand-installed
    release, or `--set global.instanceName=<its own release name>`. NOT the CP path — the
    orchestrator always appends the capability-instance-id, so CP gives a release name of
    ${BCCE_NAME}-<xid> against an instanceName of ${BCCE_NAME} and the two are never equal.
  - A release already on a post-BCCE-5674, pre-this-commit chart WITH instanceName set.
    Both charts derive the object name from instanceName, so there is no rename to hide
    behind and NO masking whatever value it holds — equal to the release name or not, the
    patch always fails. (With instanceName unset the selector never carried the key on
    either side, so that upgrade is a no-op and does not roll the pods.)

The failure is non-atomic. Helm patches the gs Service selector first, then the Deployment is
rejected with `spec.selector: field is immutable`, leaving the two incoherent and the release
`failed`. Which way it was moving decides whether that costs an outage: widening the selector
(what reintroducing this key would do) leaves the Service demanding labels the running pods
lack, so the EndpointSlice empties and gs drops off the network; narrowing it leaves the
Service demanding a subset of what the pods already carry, so it keeps matching and gs keeps
serving through the failed upgrade.

The label is not lost: bcce-gs.labels still emits it on every gs object's metadata, where
labels are mutable and carry no upgrade hazard. Only the selector and — necessarily, since
deployment.yaml builds the pod template from this same helper — the pod labels drop it, and
app.kubernetes.io/instance carries the same value in both positions.

Do not reintroduce a conditional key here. Instance-scoped labels belong on object metadata,
in bcce-gs.labels, which is mutable. bcceCommon.podLabels is NOT an alternative home: it is
gated on global.installMode=cp and emits nothing at all in standalone mode.
*/}}
{{- define "bcce-gs.selectorLabels" -}}
{{- $global := .Values.global | default dict -}}
app.kubernetes.io/name: {{ include "bcce-gs.name" . }}
app.kubernetes.io/instance: {{ default .Release.Name $global.instanceName }}
{{- end }}

{{/*
Create the name of the service account to use
Delegates to bcceCommon: on cp the pod runs as the shared Data Plane service account and
this chart creates no RBAC; standalone behaviour is unchanged. The fullname is resolved
HERE and handed over — the library cannot reach this chart's fullnameOverride/nameOverride
(BCCE-4742).
*/}}
{{- define "bcce-gs.serviceAccountName" -}}
{{- include "bcceCommon.serviceAccountName" (dict "context" . "fullname" (include "bcce-gs.fullname" .)) -}}
{{- end }}

{{/*
BCCE-6027: bcce-gs.imageTag removed — a hand-rolled copy of the precedence chain that
nothing called, and whose Chart.AppVersion arm is exactly the silent-wrong-tag fallback
bcceCommon.imageTag now refuses. The orphaned doc comment for a "bcce-gs.image" helper
that never existed went with it. deployment.yaml calls bcceCommon.image.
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
{{- define "bcce-gs.checksumConfig" -}}
{{- include (print $.Template.BasePath "/configmap.yaml") . | sha256sum }}
{{- end }}

{{/*
Checksum for the Log4j2 secret
*/}}
{{- define "bcce-gs.checksumSecretLog4j2" -}}
{{- /* BCCE-6564 D23: hash the log4j2 Secret this pod MOUNTS -- the -fluentbit twin with the
       switch on, the plain one with it off. A toggle still rolls the pod (its secretName changes). */}}
{{- include (print $.Template.BasePath (ternary "/secret-log4j2-fluentbit.yaml" "/secret-log4j2.yaml" (eq (include "bcceCommon.fluentbitEnabled" .) "true"))) . | sha256sum }}
{{- end }}

{{- /*
  [BCCE-5697 / v3, V3] `bcce-gs.checksumSecretBcceGsConfig` WAS DELETED HERE. It read
  `include (print $.Template.BasePath "/secret-bcce-gs-config.yaml")`, and that template no
  longer belongs to this subchart: the GS startup-token Secret is rendered by
  bcce/templates/secret-gs-token.yaml so that it survives `bcce-gs.enabled: false` (measured:
  while it lived here, disabling this subchart PRUNED the Secret and destroyed a live
  gateway credential). $.Template.BasePath resolves to the OWNING chart's template dir, so
  the include would simply not find the file -- a hard render failure, not a silent one.

  Do not reinstate a path-based checksum for it, and do not reach for `.Files` either:
  `.Files` is sandboxed per chart, so from bcce-gs it sees an empty tree and returns the
  sha256 of the empty string SILENTLY while the Secret holds real content -- measured, with
  a mutation control. The replacement is bcceCommon.gsTokenContentChecksum, which hashes
  .Values.global.gsToken.content.*; `global` is merged into every subchart's values, which
  is the boundary `.Files` cannot cross. See the annotation in templates/deployment.yaml.
*/ -}}

{{/*
Checksum for the customized secret
*/}}
{{- define "bcce-gs.checksumSecretCustomized" -}}
{{- include (print $.Template.BasePath "/secret-customized.yaml") . | sha256sum }}
{{- end }}

{{/*
Checksum for the encryption key secret
*/}}
{{- define "bcce-gs.checksumSecretEncryptionKey" -}}
{{- include (print $.Template.BasePath "/secret-encryption-key.yaml") . | sha256sum }}
{{- end }}

{{/*
Checksum for the fluent-bit config ConfigMap (BCCE-5972)
Same idiom as the secrets above. Only called from the deployment under the sidecar's own
gate. Since BCCE-6564 D18 the ConfigMap renders whatever the switch says; with the switch off no
pod mounts it, so its hash must not roll any pod -- which is why the annotation stays gated.
*/}}
{{- define "bcce-gs.checksumConfigMapFluentbit" -}}
{{- include (print $.Template.BasePath "/fluentbit-configmap.yaml") . | sha256sum }}
{{- end }}
