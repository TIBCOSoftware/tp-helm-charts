{{/*
  Copyright (c) 2026. Cloud Software Group, Inc.
  This file is subject to the license terms contained
  in the license file that is distributed with this file.
*/}}

{{/* Base resource name shared by the StatefulSet, Services and Secret. */}}
{{- define "oracledb.fullname" -}}oracle{{- end -}}
{{- define "oracledb.appName" -}}oracle{{- end -}}

{{- define "oracledb.chartLabel" -}}
{{- printf "%s-%s" .Chart.Name .Chart.Version | replace "+" "_" | trunc 63 | trimSuffix "-" -}}
{{- end -}}

{{- define "oracledb.selectorLabels" -}}
app.kubernetes.io/name: {{ include "oracledb.appName" . }}
app.kubernetes.io/instance: {{ .Release.Name }}
app.kubernetes.io/component: database
{{- end -}}

{{- define "oracledb.labels" -}}
{{ include "oracledb.selectorLabels" . }}
app.kubernetes.io/part-of: tibco-control-plane
app.kubernetes.io/managed-by: {{ .Release.Service }}
app.cloud.tibco.com/created-by: cic-compute
helm.sh/chart: {{ include "oracledb.chartLabel" . }}
app.kubernetes.io/version: {{ include "oracledb.appVersion" . | quote }}
{{- end -}}

{{/* The preset selected by database.version. Fails closed on an unknown id.
     Emits YAML; consume it with `include "oracledb.preset" . | fromYaml`. */}}
{{- define "oracledb.preset" -}}
{{- $all := .Values.database.versions | default dict -}}
{{- $id := .Values.database.version | toString -}}
{{- if not (hasKey $all $id) -}}
{{- fail (printf "oracledb: unknown database.version %q. Set database.version to one of: %s (a version selects the image, its lineage, its SID/PDB and its first-boot budget as one coherent set; to run anything else, add a preset under database.versions)." $id (keys $all | sortAlpha | join ", ")) -}}
{{- end -}}
{{- get $all $id | toYaml -}}
{{- end -}}

{{/* Label version: the Oracle release actually deployed, not the chart default. */}}
{{- define "oracledb.appVersion" -}}
{{- $p := include "oracledb.preset" . | fromYaml -}}
{{- $p.appVersion | default .Chart.AppVersion -}}
{{- end -}}

{{/* The image lineages and the runtime facts that belong to each of them. These
     are properties of the image build, not deployment knobs: the admin-password
     env var, the health binary, the image's file ownership, whether the
     database name and memory caps can be chosen at first boot, and where the
     image looks for scripts to run on every start all follow the lineage
     together.
     Resolving them from one table is what keeps them from drifting apart.
     Emits YAML; consume it with `include "oracledb.lineage" . | fromYaml`. */}}
{{- define "oracledb.lineages" -}}
gvenzl:
  # gvenzl/oracle-free and friends: healthcheck.sh is on PATH, the database
  # name is baked into the image and cannot be changed.
  # Its entrypoint (container-entrypoint.sh, read from gvenzl/oracle-free:23-slim
  # @sha256:6d61d267, image version 23.26.3; upstream
  # github.com/gvenzl/oci-oracle-free) runs /container-entrypoint-startdb.d
  # on EVERY start, first boot included - after the first-boot-only
  # initdb.d block, outside its if/else:
  #   run_custom_scripts /container-entrypoint-startdb.d
  # only once `startup;` has run and `healthcheck.sh "${ORACLE_SID}"` has
  # passed, *.sql as sysdba in CDB$ROOT (ORACLE_SID=FREE):
  #   echo "exit" | sqlplus -s / as sysdba @"${f}"
  # The entrypoint is `set -Eeuo pipefail`, so a NON-ZERO sqlplus exit aborts
  # the container start; a SQL error without WHENEVER SQLERROR exits 0 and is
  # only logged. Its healthcheck.sh fails (exit 5) while
  # /opt/oracle/hc-user-startup-scripts exists, and the entrypoint removes
  # that file only after these scripts, so the pod is not Ready before they
  # finish. That entrypoint check covers the CDB only; that FREEPDB1 is
  # already open by then (saved state) is not shown by the entrypoint and is
  # left to the hotload test.
  pwEnvName: ORACLE_PASSWORD
  healthCheckCommand: healthcheck.sh
  supplementalGroups: []
  sidSettable: false
  initMemorySettable: false
  startupScriptsDir: /container-entrypoint-startdb.d
official:
  # oracle/docker-images lineage (EE/SE/Free): no healthcheck.sh, the entrypoint
  # ships checkDBStatus.sh and its own HEALTHCHECK runs "$ORACLE_BASE/$CHECK_DB_FILE".
  # Image files are COPY --chown=oracle:dba and dba is gid 54322; Kubernetes
  # grants no supplementary group from the image, so it is declared here.
  pwEnvName: ORACLE_PWD
  healthCheckCommand: '"${ORACLE_BASE:-/opt/oracle}/${CHECK_DB_FILE:-checkDBStatus.sh}"'
  supplementalGroups:
    - 54322
  sidSettable: true
  # createDB.sh passes INIT_SGA_SIZE/INIT_PGA_SIZE (MB, both or neither) to
  # dbca. runOracle.sh runs scripts/startup after every successful start,
  # first boot included, *.sql through sqlplus "/ as sysdba" - AFTER
  # checkDBStatus.sh passes and "DATABASE IS READY TO USE!" is printed, and
  # checkDBStatus.sh does not wait for it, so the pod can be Ready briefly
  # before the script has run.
  initMemorySettable: true
  startupScriptsDir: /opt/oracle/scripts/startup
{{- end -}}

{{/* Effective image lineage. The lineage follows database.version and nothing
     else, so the lineage-dependent facts below can never contradict the image
     the preset selects. image.variant is an assertion, not an override: a value
     that disagrees with the preset is rejected by oracledb.validate. */}}
{{- define "oracledb.variant" -}}
{{- $p := include "oracledb.preset" . | fromYaml -}}
{{- $p.variant | toString -}}
{{- end -}}

{{/* The lineage facts for the effective variant. Fails closed on a preset that
     names a lineage this chart does not know. */}}
{{- define "oracledb.lineage" -}}
{{- $all := include "oracledb.lineages" . | fromYaml -}}
{{- $v := include "oracledb.variant" . -}}
{{- if not (hasKey $all $v) -}}
{{- fail (printf "oracledb: database.versions.%s declares variant %q, which is not an image lineage this chart knows. Use one of: %s." (.Values.database.version | toString) $v (keys $all | sortAlpha | join ", ")) -}}
{{- end -}}
{{- get $all $v | toYaml -}}
{{- end -}}

{{/* Effective SID / PDB: explicit database.sid/pdb win over the preset. */}}
{{- define "oracledb.sid" -}}
{{- $p := include "oracledb.preset" . | fromYaml -}}
{{- .Values.database.sid | default $p.sid -}}
{{- end -}}
{{- define "oracledb.pdb" -}}
{{- $p := include "oracledb.preset" . | fromYaml -}}
{{- .Values.database.pdb | default $p.pdb -}}
{{- end -}}

{{/* Fully-qualified image: {registry}/{repository}:{tag}, each part taken from
     the selected preset unless explicitly overridden.

     Registry precedence. image.registry always wins. Otherwise it turns on
     whether the caller supplied image.repository, because that is what tells
     the two cases apart:
       - image.repository SET: the caller is naming its own mirror coordinates,
         so global.tibco.containerRegistry.url wins over the preset registry
         (the convention the rest of this umbrella already follows).
       - image.repository EMPTY: the preset registry wins, which is how a preset
         pinned to an image that may not be mirrored (see 19c) keeps going to
         its own registry. An empty preset registry falls through to the global
         one, so a mirrored preset (23ai) follows the umbrella.

     The repository must never carry a registry host of its own WHEN A REGISTRY
     IS ACTUALLY PREPENDED: it is composed as {registry}/{repository}, so a host
     here emits two host segments, Kubernetes reads only the first as the
     registry, and the pull fails at runtime with nothing caught at render time.
     Rejected below instead.

     Two things the guard is careful about, both of which it got wrong before:
       - it only fires when the resolved registry is NON-EMPTY. With no registry
         to prepend, image.repository=docker.io/gvenzl/oracle-free renders
         exactly itself, which is a perfectly good reference; rejecting it meant
         printing a two-host example for a render that would never happen.
       - it parses SEGMENTS and requires a path AFTER the host, rather than
         matching a dot anywhere in the string. A one-component Docker Hub name
         that happens to contain a dot is a repository, not a host. `localhost`
         counts as a host even without a dot - same rule the docker/containerd
         reference parser uses, and the same one
         "tp-mcp-gateway.image.bareRepository" already applies in this repo. */}}
{{- define "oracledb.image" -}}
{{- $p := include "oracledb.preset" . | fromYaml -}}
{{- $repo := .Values.image.repository | default $p.repository | toString -}}
{{- $tag := .Values.image.tag | default $p.tag -}}
{{- $globalReg := .Values.global.tibco.containerRegistry.url -}}
{{- $reg := "" -}}
{{- if .Values.image.repository -}}
{{- $reg = .Values.image.registry | default $globalReg | default $p.registry -}}
{{- else -}}
{{- $reg = .Values.image.registry | default $p.registry | default $globalReg -}}
{{- end -}}
{{- $segments := $repo | splitList "/" -}}
{{- $head := first $segments -}}
{{- $path := rest $segments | join "/" -}}
{{- if and $reg (gt (len $segments) 1) (or (contains "." $head) (contains ":" $head) (eq $head "localhost")) -}}
{{- fail (printf "oracledb: image repository %q already starts with a registry host (%q), and a registry (%q) would be prepended to it. The image is composed as {registry}/{repository}:{tag}, so this renders %q - two host segments, which Kubernetes cannot pull. Move the host into image.registry and leave only the path in image.repository: image.registry=%q, image.repository=%q." $repo $head $reg (printf "%s/%s:%s" $reg $repo $tag) $head $path) -}}
{{- end -}}
{{- if $reg -}}
{{- printf "%s/%s:%s" $reg $repo $tag -}}
{{- else -}}
{{- printf "%s:%s" $repo $tag -}}
{{- end -}}
{{- end -}}

{{/* Admin-password secret name: existingSecret or generated <fullname>-credentials. */}}
{{- define "oracledb.secretName" -}}
{{- if .Values.auth.existingSecret -}}
{{- .Values.auth.existingSecret -}}
{{- else -}}
{{- printf "%s-credentials" (include "oracledb.fullname" .) -}}
{{- end -}}
{{- end -}}

{{/* Effective storage class: subchart value -> global -> cluster default (""). */}}
{{- define "oracledb.storageClass" -}}
{{- .Values.persistence.storageClass | default .Values.global.storageClass -}}
{{- end -}}

{{/* Admin-password env var name; a lineage fact. */}}
{{- define "oracledb.pwEnvName" -}}
{{- $l := include "oracledb.lineage" . | fromYaml -}}
{{- $l.pwEnvName -}}
{{- end -}}

{{/* Health command; a lineage fact (the lineages ship different health
     binaries). An explicit healthCheckCommand wins for a site-built image. */}}
{{- define "oracledb.healthCheckCommand" -}}
{{- $l := include "oracledb.lineage" . | fromYaml -}}
{{- .Values.healthCheckCommand | default $l.healthCheckCommand -}}
{{- end -}}

{{/* Fail closed on a combination that would start a database the Control Plane
     cannot connect to. Renders nothing. */}}
{{- define "oracledb.validate" -}}
{{- $all := .Values.database.versions | default dict -}}
{{- $id := .Values.database.version | toString -}}
{{- $p := include "oracledb.preset" . | fromYaml -}}
{{- $required := list "appVersion" "registry" "repository" "tag" "variant" "sid" "pdb" "emExpress" "resources" "memory" "startupFailureThreshold" "shmSize" "persistenceSize" -}}
{{/* Two tiers, because "present" and "usable" are not the same bar.

     EVERY key must be present and non-null. A key present but NULL is the same
     hole as a key that is absent - it reaches the templates as nil and dies
     there opaquely. `kindIs "invalid"` rather than `empty`, because four of
     these keys have legitimately-empty values and `empty` would reject them:
       registry   ""     a mirrored preset that follows the global registry
       emExpress  false  an image built without the EM Express listener
       resources  {}     a preset that sets no requests/limits of its own
       memory     {}     a preset whose image sizes its own memory
     EVERY OTHER key must additionally be non-empty. `repository: ""` or
     `tag: ""` would otherwise pass this check and then render an image
     reference with a hole in it ("/oracledb:" or "oracle:"), and
     `startupFailureThreshold: 0` renders a startupProbe that fails the pod on
     its first attempt - all of them the opaque downstream death this check
     exists to replace with an actionable error. */}}
{{- $mustHaveValue := list "appVersion" "repository" "tag" "variant" "sid" "pdb" "startupFailureThreshold" "shmSize" "persistenceSize" -}}
{{- range $k := $required -}}
{{- if or (not (hasKey $p $k)) (kindIs "invalid" (get $p $k)) -}}
{{- fail (printf "oracledb: preset database.versions.%s is missing required key %q. A preset carries the full coherent set (%s); add the key or copy an existing preset and change only what differs." $id $k (join ", " $required)) -}}
{{- end -}}
{{- if and (has $k $mustHaveValue) (empty (get $p $k)) -}}
{{- fail (printf "oracledb: preset database.versions.%s sets required key %q to an empty value (%v), which renders an unusable image reference or probe rather than a database. Give it a real value; only registry, emExpress, resources and memory may legitimately be empty in a preset." $id $k (get $p $k)) -}}
{{- end -}}
{{- end -}}
{{- $variant := include "oracledb.variant" . -}}
{{- $lineage := include "oracledb.lineage" . | fromYaml -}}
{{- $declaredVariant := .Values.image.variant | toString -}}
{{- if and $declaredVariant (ne $declaredVariant $variant) -}}
{{- fail (printf "oracledb: image.variant=%q contradicts database.version=%q, which ships the %q image lineage (%s:%s). The lineage fixes the admin-password env var, the health command and the image file ownership, so it must follow database.version: leave image.variant empty (or set it to %q). To run a different lineage, add a preset for it under database.versions and select it with database.version." $declaredVariant $id $variant $p.repository $p.tag $variant) -}}
{{- end -}}
{{/* Only an EXPLICIT sid/pdb/tag is checked below; an empty value follows the
     preset and can never be wrong.

     A value that MATCHES THE SELECTED PRESET is right by definition and is
     never looked up in the other presets. That short-circuit is what keeps this
     check honest once a third preset exists: official Oracle releases reuse
     ORCLCDB/ORCLPDB1 across versions, so adding another preset carrying those
     names would otherwise make `database.sid=ORCLCDB` with `version=19c` - an
     explicit restatement of what 19c already creates - fail because the name
     also appears somewhere else in the table. */}}
{{- $sid := .Values.database.sid | toString -}}
{{- $pdb := .Values.database.pdb | toString -}}
{{- $pinnedTag := .Values.image.tag | toString -}}
{{- range $other, $op := $all -}}
{{- if ne $other $id -}}
{{- if and $sid (ne $sid ($p.sid | toString)) (eq $sid ($op.sid | toString)) -}}
{{- fail (printf "oracledb: database.sid=%q belongs to database.version=%q, but database.version is %q (which creates SID %q). Clear database.sid, or select database.version=%q." $sid $other $id $p.sid $other) -}}
{{- end -}}
{{- if and $pdb (ne $pdb ($p.pdb | toString)) (eq $pdb ($op.pdb | toString)) -}}
{{- fail (printf "oracledb: database.pdb=%q belongs to database.version=%q, but database.version is %q (which creates PDB %q). Clear database.pdb, or select database.version=%q." $pdb $other $id $p.pdb $other) -}}
{{- end -}}
{{- if and $pinnedTag (ne $pinnedTag ($p.tag | toString)) (eq $pinnedTag ($op.tag | toString)) -}}
{{- fail (printf "oracledb: image.tag=%q is the database.version=%q image tag, but database.version is %q (which expects %s:%s). Clear image.tag to follow the version, or select database.version=%q." $pinnedTag $other $id $p.repository $p.tag $other) -}}
{{- end -}}
{{- end -}}
{{- end -}}
{{/* A preset whose tag carries a digest is pinned on purpose: the upstream repository
     is a mutable tag on an account we do not control. The digest lives INSIDE the tag
     string, so any image.tag override replaces it wholesale and silently drops the
     pin -- the render still succeeds and nothing warns. Refuse an override that drops
     it, while still allowing a deliberate one that carries its own digest. */}}
{{- if and $pinnedTag (contains "@sha256:" ($p.tag | toString)) (not (contains "@sha256:" $pinnedTag)) -}}
{{- fail (printf "oracledb: image.tag=%q drops the digest pin that database.version=%q carries (%s). The digest is part of the tag string, so overriding the tag replaces it, and %s is a mutable tag on a repository we do not control. Pin your override explicitly, e.g. image.tag=\"%s\", or clear image.tag to take the preset's." $pinnedTag $id ($p.tag | toString) $p.repository ($p.tag | toString)) -}}
{{- end -}}
{{/* A lineage that bakes the database name into the image ignores ORACLE_SID /
     ORACLE_PDB, so a value that differs from the preset must be rejected rather
     than accepted and then dropped. */}}
{{- if not $lineage.sidSettable -}}
{{- if or (and $sid (ne $sid ($p.sid | toString))) (and $pdb (ne $pdb ($p.pdb | toString))) -}}
{{- fail (printf "oracledb: database.sid/database.pdb cannot be changed on the %q image lineage - the image creates SID %q / PDB %q at build time and ignores both env vars. Clear database.sid and database.pdb, or select a database.version whose lineage lets the database be named at first boot." $variant $p.sid $p.pdb) -}}
{{- end -}}
{{- end -}}
{{- $_ := include "oracledb.memory" . -}}
{{- end -}}

{{/* The preset's memory caps, validated. Emits YAML (sgaTargetMB, pgaTargetMB,
     pgaAggregateLimit, each "" when unset); consume it with
     `include "oracledb.memory" . | fromYaml`.

     The SGA and PGA targets reach the image as INIT_SGA_SIZE / INIT_PGA_SIZE.
     The official createDB.sh EXITS when only one of them is set, failing the
     first boot, so a half pair is refused here. A lineage that takes neither
     env var would ignore them, so the pair is refused there too rather than
     accepted and dropped. pgaAggregateLimit is written into an ALTER SYSTEM
     statement, so it must be a plain size, and it carries a unit because a
     bare number is bytes to Oracle. With a pgaTargetMB set it must be at least
     twice that target, or the ALTER SYSTEM fails with ORA-00093 on every
     start. */}}
{{- define "oracledb.memory" -}}
{{- $p := include "oracledb.preset" . | fromYaml -}}
{{- $l := include "oracledb.lineage" . | fromYaml -}}
{{- $id := .Values.database.version | toString -}}
{{- $m := $p.memory | default dict -}}
{{- $sga := $m.sgaTargetMB | default "" | toString -}}
{{- $pga := $m.pgaTargetMB | default "" | toString -}}
{{- $limit := $m.pgaAggregateLimit | default "" | toString -}}
{{- if or (and $sga (not $pga)) (and $pga (not $sga)) -}}
{{- fail (printf "oracledb: preset database.versions.%s sets only one of memory.sgaTargetMB (%q) and memory.pgaTargetMB (%q). The image's createDB.sh refuses a half pair and exits on first boot; set both, or neither to let the image size the database to the container limit." $id $sga $pga) -}}
{{- end -}}
{{- range $k, $v := dict "sgaTargetMB" $sga "pgaTargetMB" $pga -}}
{{- if and $v (not (regexMatch "^[1-9][0-9]*$" $v)) -}}
{{- fail (printf "oracledb: preset database.versions.%s sets memory.%s to %q; it must be a whole number of megabytes (e.g. 8192)." $id $k $v) -}}
{{- end -}}
{{- end -}}
{{- if and $sga (not $l.initMemorySettable) -}}
{{- fail (printf "oracledb: preset database.versions.%s sets memory.sgaTargetMB/pgaTargetMB, but the %q image lineage takes no INIT_SGA_SIZE/INIT_PGA_SIZE and would ignore them. Remove them (memory: {} lets the image decide)." $id ($p.variant | toString)) -}}
{{- end -}}
{{- if $limit -}}
{{- if not (regexMatch "^[1-9][0-9]*[MG]$" $limit) -}}
{{- fail (printf "oracledb: preset database.versions.%s sets memory.pgaAggregateLimit to %q; it must be a whole number with an M or G suffix, such as 4G or 4096M. Oracle reads a bare number as BYTES." $id $limit) -}}
{{- end -}}
{{- $limitMB := trimSuffix "M" (trimSuffix "G" $limit) | atoi -}}
{{- if hasSuffix "G" $limit -}}{{- $limitMB = mul $limitMB 1024 -}}{{- end -}}
{{- if and $pga (lt $limitMB (mul (atoi $pga) 2)) -}}
{{- fail (printf "oracledb: preset database.versions.%s sets memory.pgaAggregateLimit to %q (%dM), below twice memory.pgaTargetMB (%sM -> %dM). Oracle rejects pga_aggregate_limit < 2 x pga_aggregate_target (ORA-00093); raise the limit or lower the target." $id $limit $limitMB $pga (mul (atoi $pga) 2)) -}}
{{- end -}}
{{- end -}}
sgaTargetMB: {{ $sga | quote }}
pgaTargetMB: {{ $pga | quote }}
pgaAggregateLimit: {{ $limit | quote }}
{{- end -}}

{{/* File name of the every-start script, in the ConfigMap and in the lineage's
     startup directory. Distinctive, so it cannot collide with a file the image
     ships there. */}}
{{- define "oracledb.startupSqlFile" -}}tibco-start-services.sql{{- end -}}

{{/* The every-start SQL script. Runs as "/ as sysdba" in CDB$ROOT. No WHENEVER
     SQLERROR EXIT: a failure here must never stop the container start (on the
     gvenzl lineage a non-zero sqlplus exit aborts it, see above), so each
     service is started in its own block that reports and carries on. Excludes
     SYS$ services and any without a network name (nothing can connect to one).
     Names are compared case-insensitively: the PDB's default service is
     upper-case in dba_services but lower-case in v$active_services, so an exact
     match would always report it as stopped. */}}
{{- define "oracledb.startupSql" -}}
{{- $m := include "oracledb.memory" . | fromYaml -}}
{{- if $m.pgaAggregateLimit -}}
ALTER SYSTEM SET pga_aggregate_limit={{ $m.pgaAggregateLimit }} SCOPE=BOTH;
{{ end -}}
ALTER SESSION SET CONTAINER = {{ include "oracledb.pdb" . }};
SET SERVEROUTPUT ON
DECLARE
  l_started PLS_INTEGER := 0;
BEGIN
  FOR s IN (SELECT d.name FROM dba_services d
             WHERE d.name NOT LIKE 'SYS$%'
               AND d.network_name IS NOT NULL
               AND NOT EXISTS (SELECT 1 FROM v$active_services a WHERE UPPER(a.name) = UPPER(d.name))
             ORDER BY d.name) LOOP
    BEGIN
      DBMS_SERVICE.START_SERVICE(s.name);
      l_started := l_started + 1;
      DBMS_OUTPUT.PUT_LINE('oracledb startup: started service ' || s.name);
    EXCEPTION
      WHEN OTHERS THEN
        DBMS_OUTPUT.PUT_LINE('oracledb startup: could not start service ' || s.name || ': ' || SQLERRM);
    END;
  END LOOP;
  DBMS_OUTPUT.PUT_LINE('oracledb startup: ' || l_started || ' stopped service(s) started');
END;
/
{{- end -}}
