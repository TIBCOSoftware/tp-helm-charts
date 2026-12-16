{{/*
Copyright © 2026. Cloud Software Group, Inc.
This file is subject to the license terms contained
in the license file that is distributed with this file.
*/}}

{{/*
Expand the name of the chart.
*/}}
{{- define "dp-flogo-app.name" -}}
{{- default .Chart.Name .Values.nameOverride | trunc 63 | trimSuffix "-" }}
{{- end }}

{{/*
Create a default fully qualified app name.
We truncate at 63 chars because some Kubernetes name fields are limited to this (by the DNS naming spec).
If release name contains chart name it will be used as a full name.
*/}}
{{- define "dp-flogo-app.fullname" -}}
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
{{- define "dp-flogo-app.chart" -}}
{{- printf "%s-%s" .Chart.Name .Chart.Version | replace "+" "_" | trunc 63 | trimSuffix "-" }}
{{- end }}

{{/*
Common labels
*/}}
{{- define "dp-flogo-app.labels" -}}
helm.sh/chart: {{ include "dp-flogo-app.chart" . }}
{{ include "dp-flogo-app.selectorLabels" . }}
{{- if .Chart.AppVersion }}
app.kubernetes.io/version: {{ .Chart.AppVersion | quote }}
{{- end }}
app.kubernetes.io/managed-by: {{ .Release.Service }}
platform.tibco.com/app-id: {{ .Values.appConfig.appId | quote }}
platform.tibco.com/app-type: flogo
platform.tibco.com/dataplane-id: {{ .Values.dpConfig.dataplaneId | quote }}
platform.tibco.com/workload-type: {{ .Values.appConfig.workloadType | quote }}
{{- end }}

{{/*
Selector labels
*/}}
{{- define "dp-flogo-app.selectorLabels" -}}
app.kubernetes.io/name: {{ include "dp-flogo-app.name" . }}
app.kubernetes.io/instance: {{ .Release.Name }}
platform.tibco.com/name: {{ include "dp-flogo-app.fullname" . }}
{{- end }}

{{/*
Flogo app deployment labels
*/}}
{{- define "dp-flogo-app.flogoapp.deployment.labels" -}}
platform.tibco.com/app-name: {{ include "dp-flogo-app.fullname" . }}
platform.tibco.com/app-version: {{ .Values.appConfig.appVersion | quote }}
platform.tibco.com/build-id: {{ .Values.appConfig.buildId | quote }}
platform.tibco.com/buildtype-version: {{ .Values.appConfig.flogoBuildTypeTag | quote }}
platform.tibco.com/capability-instance-id: {{ .Values.dpConfig.capabilityInstanceId | quote }}
platform.tibco.com/capability-version: {{ .Values.dpConfig.capabilityVersion | quote }}
platform.tibco.com/helm-repo-alias: {{ .Values.dpConfig.helmRepoAlias | quote }}
{{- end }}

{{/*
Flogo app deployment annotations
*/}}
{{- define "dp-flogo-app.flogoapp.deployment.annotations" -}}
platform.tibco.com/connectors: {{ .Values.appConfig.connectors | quote }}
platform.tibco.com/original-app-name: {{ .Values.appConfig.originalAppName | quote }}
{{- if .Values.appConfig.tags }}
platform.tibco.com/tags: {{ .Values.appConfig.tags | quote }}
{{- end }}
{{- end }}

{{/*
Flogo app pod labels
*/}}
{{- define "dp-flogo-app.flogoapp.pod.labels" -}}
app: flogo-app
platform.tibco.com/app-name: {{ include "dp-flogo-app.fullname" . }}
platform.tibco.com/app-version: {{ .Values.appConfig.appVersion | quote }}
platform.tibco.com/capability-instance-id: {{ .Values.dpConfig.capabilityInstanceId | quote }}
platform.tibco.com/app.resources.limits.cpu: {{ (.Values.flogoapp.resources.limits).cpu | default "" | quote }}
platform.tibco.com/app.resources.limits.memory: {{ (.Values.flogoapp.resources.limits).memory | default "" | quote }}
platform.tibco.com/app.resources.requests.cpu: {{ (.Values.flogoapp.resources.requests).cpu | default "" | quote }}
platform.tibco.com/app.resources.requests.memory: {{ (.Values.flogoapp.resources.requests).memory | default "" | quote }}
{{- end }}

{{/*
Flogo app pod annotations
*/}}
{{- define "dp-flogo-app.flogoapp.pod.annotations" -}}
platform.tibco.com/app-logs-regex: '(?P<timestamp>[^ ]*)[ \t](?P<level>DEBUG|INFO|WARN|ERROR|FATAL)[ \t](?P<msg>.*?)(?:[ \t]-[ \t]\[[^\]]*=[^\]]*\])?$'
platform.tibco.com/app-logs-ts-layout: "2006-01-02T15:04:05.000Z"
platform.tibco.com/last-updated: {{ .Values.appConfig.lastUpdated | quote}}
{{- if .Values.appConfig.tags }}
platform.tibco.com/tags: {{ .Values.appConfig.tags | quote }}
{{- end }}
{{- end }}

{{/*
Nullable secret value
*/}}
{{- define "secretValue" -}}
    {{- $value := . }}
    {{- if $value }}
        {{- printf "%s" $value | b64enc }}
    {{- else }}
         {{- printf "%q" "" }}
    {{- end }}
{{- end }}

{{/*
ALB path rule, as in the provisioner: trailing slashes trimmed; unset, "" or only slashes is "/"; any other value, false and 0 too,
needs A-Za-z0-9_.- segments, no "."/".." (ALB normalises URIs), at most 126 characters (the controller adds "/*"). Takes dict "path" and "key"
*/}}
{{- define "dp-flogo-app.albPath" -}}
{{- $raw := "" -}}
{{- if not (kindIs "invalid" .path) }}{{ $raw = toString .path }}{{ end -}}
{{- $trimmed := regexReplaceAll "/+$" $raw "" -}}
{{- if eq $trimmed "" -}}
/
{{- else if or (not (regexMatch "^(/[A-Za-z0-9_.-]+)+$" $trimmed)) (regexMatch "/[.][.]?(/|$)" $trimmed) (gt (len $trimmed) 126) -}}
{{- fail (printf "%s: an AWS ALB path may contain only A-Z a-z 0-9 / _ . -, with no empty, \".\" or \"..\" segment, and at most 126 characters once trailing slashes are removed" .key) -}}
{{- else -}}
{{- $trimmed -}}
{{- end -}}
{{- end }}

{{/*
ALB host rule, the same as the provisioner's: an ALB host condition holds at most 128 characters. Takes dict "host" and "key"
*/}}
{{- define "dp-flogo-app.albHostCheck" -}}
{{- if gt (len (toString (default "" .host))) 128 -}}
{{- fail (printf "%s: an AWS ALB host may be at most 128 characters" .key) -}}
{{- end -}}
{{- end }}

{{/*
ALB values shape: ingress.rules and each rule's paths must be lists of maps, so every ALB message can name its index
*/}}
{{- define "dp-flogo-app.albShapeCheck" -}}
{{- $rules := .Values.ingress.rules -}}
{{- if not (or (kindIs "invalid" $rules) (kindIs "slice" $rules)) -}}
{{- fail "ingress.rules: AWS ALB rules must be a list" -}}
{{- end -}}
{{- range $i, $rule := $rules -}}
{{- if not (kindIs "map" $rule) -}}
{{- fail (printf "ingress.rules[%d]: an AWS ALB rule must be a map" $i) -}}
{{- end -}}
{{- if not (or (kindIs "invalid" $rule.paths) (kindIs "slice" $rule.paths)) -}}
{{- fail (printf "ingress.rules[%d].paths: AWS ALB paths must be a list" $i) -}}
{{- end -}}
{{- range $j, $path := $rule.paths -}}
{{- if not (kindIs "map" $path) -}}
{{- fail (printf "ingress.rules[%d].paths[%d]: an AWS ALB path entry must be a map" $i $j) -}}
{{- end -}}
{{- end -}}
{{- end -}}
{{- end }}

{{/*
FLOGO_SWAGGER_PATH_PREFIX_<target port> per non-root ALB path: ALB strips the prefix and sends no X-Forwarded-Prefix, so the REST
trigger reads its Swagger base path here. A name set in flogoapp.envs wins; "$$" stops a path from expanding $(NAME) in the kubelet
*/}}
{{- define "dp-flogo-app.albSwaggerPathPrefixEnvs" -}}
{{- if and .Values.ingress.enabled (eq .Values.ingress.controllerName "alb") -}}
{{- $userEnvs := dict -}}
{{- range $env := .Values.flogoapp.envs -}}
{{- if kindIs "map" $env }}{{ $_ := set $userEnvs (toString $env.name) true }}{{ end -}}
{{- end -}}
{{- include "dp-flogo-app.albShapeCheck" . -}}
{{- $swaggerPrefixes := dict -}}
{{- range $i, $rule := .Values.ingress.rules -}}
{{- range $j, $path := $rule.paths -}}
{{- $prefix := include "dp-flogo-app.albPath" (dict "path" $path.path "key" (printf "ingress.rules[%d].paths[%d].path" $i $j)) -}}
{{- if and (ne $prefix "/") $path.port -}}
{{- $port := toString $path.port -}}
{{- range $svcPort := $.Values.service.ports -}}
{{- if and $svcPort.targetPort (eq (toString $svcPort.port) (toString $path.port)) }}{{ $port = toString $svcPort.targetPort }}{{ end -}}
{{- end -}}
{{- $name := printf "FLOGO_SWAGGER_PATH_PREFIX_%s" $port -}}
{{- if and (regexMatch "^[1-9][0-9]*$" $port) (not (hasKey $userEnvs $name)) }}{{ $_ := set $swaggerPrefixes $name $prefix }}{{ end -}}
{{- end -}}
{{- end -}}
{{- end -}}
{{- $entries := list -}}
{{- range $name := keys $swaggerPrefixes | sortAlpha -}}
{{- $entries = append $entries (printf "- name: %s\n  value: %s" $name (get $swaggerPrefixes $name | replace "$" "$$" | quote)) -}}
{{- end -}}
{{- join "\n" $entries -}}
{{- end -}}
{{- end }}
