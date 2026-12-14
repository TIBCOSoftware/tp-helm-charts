{{- /*
  bcceCommon.fluentbit* (BCCE-5683 / 5687) — in-pod fluent-bit LOG SHIPPER for BCCE services.

  Model (the sanctioned emptyDir + sidecar path, mirrors dp-bwce-app / the proven
  fluentbit-config-otel-bcce): the app writes a `formattedlog`-shaped file
  ("<ISO-ts> <LEVEL> <msg>") into a shared emptyDir; an in-pod fluent-bit sidecar tails it,
  parses/normalizes, and OTLP-pushes to the DP `otel-userapp-logs` collector, which routes
  it (via the CP o11y `transform/logs` bcce case -> workload_type=user-app) into the shared
  `tibco-user-app` ES index. That end-to-end path was live-proven for bcce-cms on
  kind-bcce-cp2 on `feature/cpbcce` (BCCE-5687); it has NOT been re-proven on trunk — the
  trunk port (BCCE-5972) is verified at the manifest level only, so every runtime claim in
  this file is inherited, not re-measured here.

  ALL of these EXCEPT the ConfigMap render ONLY when `global.logging.fluentbit.enabled` is true
  (BCCE-6564) — the ONE instance-level switch, in every install mode. The ConfigMap renders
  whatever the switch says (BCCE-6564 D18; why: bcceCommon.fluentbitConfigMap). Missing means
  off; the umbrella declares `false`. On the Control Plane the BCCE recipe writes it from the
  wizard's "Logs Processing" switch. The Data Plane flag the CP orchestrator injects, `global.cp.logging.fluentbit.enabled`,
  is NOT read: BCCE follows BW's app chart, where the per-app value alone decides.
  (fluentbitLogConfigPath does not read the switch at all since BCCE-6564 D23: it reads a
  `variant` parameter. The plain <svc>-log4j2 Secret is byte-identical to pre-feature in both
  states, and its -fluentbit twin renders on every install; the POD picks one by secretName.)
  fsrest's own FSREST_LOG_FILE env
  (BCCE-6563, fsrest/templates/deployment.yaml) reads fluentbitLogDir and sits on the same
  gate, so it renders nothing off the gated path either.

  Named templates (all take the subchart root context `.`, except fluentbitLogConfigPath):
    bcceCommon.fluentbitEnabled      -> "true" when the shipper should render
    bcceCommon.fluentbitLogDir       -> the shared log dir (app writes here, sidecar tails)
    bcceCommon.fluentbitImage        -> resolved common-fluentbit image ref
    bcceCommon.fluentbitAppLogMount  -> volumeMount to add to the APP container (writes logs)
    bcceCommon.fluentbitSidecar      -> the fluent-bit sidecar container
    bcceCommon.fluentbitVolumes      -> the shared emptyDir + config-CM pod volumes
    bcceCommon.fluentbitConfigMap    -> a full ConfigMap manifest with the fluent-bit config
                                        (NOT gated: rendered whatever the switch says, D18)
    bcceCommon.fluentbitLogConfigPath -> (dict "ctx" . "path" <p> "variant" <bool>) chart-asset
                                        path selector for the service's log4j2/log4js config
                                        (NOT gated: reads `variant`, never the switch, D23)

  Per-service work (5684-92) = give the service a file appender that writes a
  `formattedlog`-shaped line into fluentbitLogDir; the config/parser here is service-agnostic.
  fsrest (BCCE-6563) has no log4j2/log4js config to swap: its IMAGE normalises the console
  into that shape (tp-iapp-bc-buildpack fsrest-base logpipe.sh + logfmt.awk) and appends the
  same lines to $FSREST_LOG_FILE, which fsrest's deployment.yaml sets to
  <fluentbitLogDir>/fsrest.log on the gate. So 8 services carry the sidecar, but only 7 of
  them have a log4j2 config to choose: those 7 pods mount their <svc>-log4j2-fluentbit Secret
  instead of <svc>-log4j2 when the switch is on; both Secrets render always (BCCE-6564 D23).

  THE SWITCH IS INSTALL-MODE-NEUTRAL (BCCE-6564). Two consequences, both deliberate:

  1. There is no `global.cp` presence check and no `global.installMode` branch any more. Until
     BCCE-6564 the gate read `global.cp` PRESENCE *and* `global.cp.logging.fluentbit.enabled`;
     that presence check guarded nothing else in the chart (the platform labels moved onto
     global.installMode with BCCE-6250), so it went with the old key.

  2. `global.logging.fluentbit.enabled: true` arms the whole feature in a STANDALONE render
     too: 8 sidecars, 8 `/bcce-logs` emptyDirs, 7 pods switched to their `-log4j2-fluentbit`
     Secret (fsrest has none; it gets FSREST_LOG_FILE); both log4j2 Secrets render on every
     install (D23). That is intended — the key is the one
     a standalone log-shipping story will reuse — but today the sidecar ships only to the Data
     Plane's `otel-userapp-logs` collector, so a standalone install should leave it off.
     Standalone shipping is a separate story. The 8 `-fluentbit` ConfigMaps render in a
     standalone install as well, switch on or off (D18); nothing mounts them while it is off.
*/ -}}

{{- /*
  The ONE gate (BCCE-6564). It reads global.logging.fluentbit.enabled EXCLUSIVELY — one
  instance-level key, so the feature is all eight services or none.

    true            -> on
    false / missing -> off, with no error, in every install mode. The umbrella declares
                       `false`, so a null there keeps that default; the "missing" arm only
                       matters to a render that bypasses the umbrella's values.
    anything else   -> fail. The umbrella schema already types it boolean (the STRING
                       "false" is truthy in a Go template and would silently ENABLE
                       shipping); the kindIs check repeats that here so no path around the
                       schema can turn a string into a sidecar.

  NOT read: global.cp.logging.fluentbit.enabled. The CP orchestrator still writes it on every
  provision and update from the Data Plane's isFluentBitEnabled, and before BCCE-6564 it was
  the only gate — so the wizard's switch could never win against it. BCCE follows BW: BW's
  app chart takes its own fluentBit.enabled and never reads the Data Plane flag.

  Still single-source, as BCCE-5972 argued, but the source moved from the orchestrator's key
  to an instance-level one. There is still NO per-service on/off: a chart-level
  `<subchart>.logging.fluentbit` is now REJECTED by bcceCommon.assertRemovedValues (it used to
  be accepted and silently ignored), and fsrest's closed `logging` schema rejects it too. To
  keep one service out of log shipping, disable that subchart.
*/ -}}
{{- define "bcceCommon.fluentbitEnabled" -}}
{{- $fb := dig "logging" "fluentbit" dict (.Values.global | default dict) | default dict -}}
{{- if hasKey $fb "enabled" -}}
{{- if not (kindIs "bool" $fb.enabled) -}}
{{- fail (printf "BCCE-6564: global.logging.fluentbit.enabled must be a boolean (true or false); got %s %q." (kindOf $fb.enabled) (toString $fb.enabled)) -}}
{{- end -}}
{{- if $fb.enabled -}}true{{- end -}}
{{- end -}}
{{- /* missing => off (BCCE-6564); no install-mode branch */ -}}
{{- end -}}

{{- define "bcceCommon.fluentbitLogDir" -}}/bcce-logs{{- end -}}

{{- /*
  bcceCommon.fluentbitLogConfigPath — chart-asset path selector for a service's log4j2/log4js
  config. Call with a dict: (dict "ctx" . "path" <the asset path> "variant" <bool>).
  Returns <path> unchanged, EXCEPT when "variant" is true AND the chart bundles a "-fluentbit"
  sibling of <path>, in which case it returns that sibling.

  IT DOES NOT READ THE SWITCH (BCCE-6564 D23). Until D23 it returned the sibling whenever the
  switch was on, so a toggle REWROTE the one log4j2 Secret in place, and an old pod that
  restarted or was re-created during the rollout loaded a config that needs a volume its own
  template does not mount (R10: bcce-as/pmp then exit on EACCES mkdir '/bcce-logs'). Now each
  service renders BOTH Secrets, always -- <svc>-log4j2 (variant false) and
  <svc>-log4j2-fluentbit (variant true) -- and the POD picks one by secretName, on the switch.
  A toggle rewrites neither Secret. The one caller is bcceCommon.log4j2SecretBody.

  WHY (BCCE-5972, net-new on the port; the source did not do this and shipped a latent defect).
  The per-service file appender that feeds this shipper writes into /bcce-logs, and /bcce-logs
  is an emptyDir that is mounted ONLY on the gated path (bcceCommon.fluentbitAppLogMount).
  config/log4j2.{xml,json} is a static chart ASSET, not a template, so an appender written into
  it is baked into the log4j2 Secret by .Files.Get in EVERY install mode — including any
  install with global.logging.fluentbit.enabled off, which is the default (BCCE-6564).
  Measured consequences of doing that:
    - Java (log4j-core 2.25.4, non-root UID, root-owned container root): survives, but every
      start emits a 78-line StatusLogger dump with 9 ERRORs.
    - Node (log4js 6.9.1 as vendored by AS/TCM): log4js.configure() THROWS
      "EACCES: permission denied, mkdir '/bcce-logs'". AS/TCM call configure() in an unguarded
      top-level module initializer, so bcce-as and bcce-pmp CrashLoopBackOff on every standalone
      install. Not theoretical — reproduced against the shipped asset.
  Splitting the appender into a second asset, rendered as a second Secret, makes the appender
  and the mount ship together or not at all: the pod mounts the -fluentbit Secret only on the
  same switch (bcceCommon.fluentbitEnabled) that mounts /bcce-logs, and the plain Secret stays
  byte-identical to pre-change in both states. Each service has exactly two call sites, one per
  Secret (its secret-log4j2.yaml, and secret-log4j2-fluentbit.yaml with "variant" true); the
  base and variant assets must be kept in sync by hand — the variant files say so.

  Operator overrides are safe by construction: a --set/--set-file path has no "-fluentbit"
  sibling inside the chart, .Files.Get returns "" for it, and <path> is returned untouched.
  The corollary, worth a release-note line: an operator who supplies `secrets.log4j2.existingSecret`
  bypasses the chart asset altogether, so their log4j2 config — not the -log4j2-fluentbit twin — is what the
  app loads. Unless they add the BcceLogFile appender themselves, the sidecar still renders and
  tails an empty /bcce-logs. Same property as the source commit; not introduced by the split.
*/ -}}
{{- define "bcceCommon.fluentbitLogConfigPath" -}}
{{- $ctx := .ctx -}}
{{- /* BCCE-5972: `default ""` is load-bearing, not defensive noise. Five of the seven call sites
       pass a chart-relative literal, but two pass a VALUE — bcce-cms secrets.log4j2.configFile
       and bcce-gs secrets.log4j2.configFile — and setting a key to null is the documented Helm
       idiom for removing it, so .path can arrive nil. `.Files.Get` tolerates nil; sprig's
       regexReplaceAll below does not, and fails the render with "invalid value; expected
       string". Normalising to "" makes a nil path behave exactly as it does with variant false:
       no variant lookup, empty path returned. */ -}}
{{- $path := .path | default "" -}}
{{- if .variant -}}
{{- $variant := regexReplaceAll "\\.([^./]+)$" $path "-fluentbit.${1}" -}}
{{- if $ctx.Files.Get $variant -}}
{{- $path = $variant -}}
{{- end -}}
{{- end -}}
{{- $path -}}
{{- end -}}

{{- /*
  Image resolution. ONE values block feeds it since BCCE-6564, plus the instance registry:

    global.logging.fluentbit.image.{repository,tag,pullPolicy}
        instance-wide -> all 8 sidecars. Defaults live ONCE, in the umbrella values.yaml
        (common-fluentbit, tag 5.1.5, pullPolicy "" -> global.imagePullPolicy, else
        IfNotPresent). On the Control Plane the BCCE recipe supplies the tag from the
        tibco-cp-bc catalog (catalog/<capabilityVersion>/core.yaml fluentbitImageTag), kept
        equal to the CP bc-webserver's own sidecar tag (BW parity). An EMPTY tag fails the render rather than
        emitting `common-fluentbit:`; the umbrella schema rejects it first.
    global.imageRegistry
        the operator's explicit instance registry -> all 8 sidecars.
    global.cp.containerRegistry.url + "/" + .repository        [BCCE-6322, cp mode only]
        the CP-injected registry -> all 8 sidecars, when global.imageRegistry is unset.

  The per-service <subchart>.logging.fluentbit.image.* / .resources paths that existed until
  BCCE-6564 are GONE: bcceCommon.assertRemovedValues rejects a chart-level `logging.fluentbit`
  by name. There is deliberately no image.registry key in the block either (the schema
  rejects one): the last two rows above are the two tiers of bcceCommon.effectiveImageRegistry,
  which this helper calls, so the sidecar and the app containers cannot disagree about which
  registry an instance pulls from. Resolution order is explicit > cp-injected.

  common-fluentbit is a PLATFORM image; on a real DP it is mirrored into the DP registry and
  the pod's imagePullSecrets (already applied for the app container) cover it. On the Control
  Plane you do not have to point the sidecar anywhere -- the injected registry reaches it on
  its own. Elsewhere, point it with global.imageRegistry.

  ⚠ global.cp.containerRegistry DOES EXIST NOW, AND THIS SIDECAR READS IT (via the resolver).
  The sentence that used to stand here -- "there is NO global.cp.* registry key in this
  chart ... it does not exist anywhere in the chart tree or the umbrella schema" -- was
  CORRECT WHEN WRITTEN (7760ebe86e, 2026-08-23, BCCE-5972) and was made stale three weeks
  later by 21ea7f74e (2026-09-10), which added templates/_helpers.tpl's bcce.oauth2.image.
  As of BCCE-6322 the key is read in three places, all of them the CP orchestrator's
  injected block:
    templates/_helpers.tpl  bcce.oauth2.image            url + repository (OIDC job image)
    bcceCommon.effectiveImageRegistry                    url + repository -- service, helper
                                                         AND fluent-bit images, cp mode only,
                                                         BELOW an explicit global.imageRegistry
    bcceCommon.mergedImagePullSecrets                    secret (the pull credential)
  It is still NOT declared in values.schema.json -- measured: global.cp's declared
  properties are instanceId, dataplaneId, appType, workloadType, tags, capability, logging.
  additionalProperties is unset there, so an injected containerRegistry validates; that is
  permissiveness, not a declaration, and the schema gap is real.

  ⚠ THE SIDECAR READS THE SAME RESOLVER AS THE APP CONTAINERS, AND THAT WAS NOT OPTIONAL.
  BCCE-6322 was scoped to bcceCommon.resolveImage and bcceCommon.helperUtilityImage, with
  this call site listed as "leave it and surface it". MEASURED against the LIVE release
  acme01-db42fo4efm3c73aciuvg in dp2-my-ns (`helm get values -a`, rendered with and without
  the recipe's global.imageRegistry), that scoping was UNSAFE: that release carries
  global.cp.logging.fluentbit.enabled=true (the gate then), so it renders FIVE
  common-fluentbit sidecars, and with the recipe's hardcoded registry removed all five fell
  back to an unqualified `common-fluentbit:<tag>` -- Docker Hub -- while every app and init
  container correctly picked up the injected registry. A render that installs clean and
  ImagePullBackOffs five
  sidecars is the BCCE-5919 failure shape exactly, one tier down. The fixture renders could
  not see it: no fixture in helm-render-tests enables the fluent-bit gate AND supplies a
  registry at the same time.

  So this is a HALF-APPLIED CONVENTION REPAIRED, not extended on a hunch: the paragraph
  above already argued the platform image is mirrored into the DP registry, and the
  measurement turned that from "plausible" into "required".

  THE CONVENTION IS NOW APPLIED WHOLE (BCCE-6322 / C-4). Every site in the chart that
  decides a registry goes through bcceCommon.effectiveImageRegistry. The two that were
  briefly left out are wired as well -- neither reaches a pod spec, so neither was a
  safety issue, but a half-applied convention is the thing that decays:
    templates/_helpers.tpl  bcce.imageRegistry   -- delegates. Note it has ZERO call sites
                                                    in the whole tree: dead scaffolding, the
                                                    same shape as the bcce.imagePullPolicy
                                                    BCCE-6027 deleted. Deleting it is the
                                                    better end state.
    templates/NOTES.txt                          -- display only, and it was printing a BLANK
                                                    registry on every CP install while every
                                                    image in the render carried one. ⚠ NOTES
                                                    is not emitted by `helm template`, so no
                                                    render diff can grade it -- check it with
                                                    `helm install --dry-run=client`.
*/ -}}
{{- define "bcceCommon.fluentbitImage" -}}
{{- /* BCCE-6322: the former `$g := .Values.global` local is gone with the bare
       global.imageRegistry read it existed for; the resolver takes the context.
       BCCE-6564: the block is global.logging.fluentbit.image; the tag has NO helper default
       (the one default is the umbrella's), so an empty tag fails loudly here. */ -}}
{{- $img := dig "logging" "fluentbit" "image" dict (.Values.global | default dict) | default dict -}}
{{- $registry := include "bcceCommon.effectiveImageRegistry" . -}}
{{- $repository := $img.repository | default "common-fluentbit" -}}
{{- $tag := required "BCCE-6564: global.logging.fluentbit.image.tag is empty" ($img.tag | default "" | toString) -}}
{{- if $registry -}}
{{- printf "%s/%s:%s" $registry $repository $tag -}}
{{- else -}}
{{- printf "%s:%s" $repository $tag -}}
{{- end -}}
{{- end -}}

{{- /*
  bcceCommon.fluentbitAppLogMount — the /bcce-logs volumeMount added to the APP container.

  BCCE-5972, RECORDED NOT FIXED — the one place in this feature where render and admission
  disagree. This mountPath is not collision-checked. If an operator's own
  <subchart>.volumeMounts already mounts something at /bcce-logs, the app container ends up
  with the path twice: `helm template` exits 0 and happily emits both, but the API server
  rejects the manifest at admission — measured, gate-on plus a bcce-cas.volumeMounts entry at
  /bcce-logs, `kubectl apply --dry-run=server --validate=strict` exits 1 with
  spec.template.spec.containers[0].volumeMounts[1].mountPath: Invalid value: "/bcce-logs":
  must be unique. Deliberately left alone: it fails loudly at apply rather than silently at
  runtime, and /bcce-logs is a chart-owned path an operator has no reason to reuse. Do not
  "fix" it with a render-time guard without weighing that against the added helper complexity.
*/ -}}
{{- define "bcceCommon.fluentbitAppLogMount" -}}
{{- if eq (include "bcceCommon.fluentbitEnabled" .) "true" -}}
- name: bcce-logs
  mountPath: {{ include "bcceCommon.fluentbitLogDir" . }}
{{- end -}}
{{- end -}}

{{- define "bcceCommon.fluentbitVolumes" -}}
{{- if eq (include "bcceCommon.fluentbitEnabled" .) "true" -}}
- name: bcce-logs
  emptyDir: {}
- name: bcce-fluentbit-config
  configMap:
    name: {{ include "bcceCommon.fullname" . }}-fluentbit
    defaultMode: {{ include "bcceCommon.secretDefaultMode" . }}
{{- end -}}
{{- end -}}

{{- define "bcceCommon.fluentbitSidecar" -}}
{{- if eq (include "bcceCommon.fluentbitEnabled" .) "true" -}}
{{- $g := .Values.global | default dict -}}
{{- /* BCCE-6564: the ONE instance-wide block; no per-service $fb, no helper resources default
       (the umbrella values.yaml declares BW's requests 10m/10Mi, limits 100m/100Mi). */ -}}
{{- $fb := dig "logging" "fluentbit" dict $g | default dict -}}
{{- $pp := ($fb.image | default dict).pullPolicy | default $g.imagePullPolicy | default "IfNotPresent" -}}
- name: fluent-bit
  image: {{ include "bcceCommon.fluentbitImage" . }}
  imagePullPolicy: {{ $pp }}
  env:
    - name: POD_NAMESPACE
      valueFrom: { fieldRef: { fieldPath: metadata.namespace } }
    - name: POD_NAME
      valueFrom: { fieldRef: { fieldPath: metadata.name } }
    - name: POD_ID
      valueFrom: { fieldRef: { fieldPath: metadata.uid } }
    - name: CONTAINER_NAME
      value: {{ .Chart.Name | quote }}
  ports:
    - containerPort: 2020
      protocol: TCP
  livenessProbe:
    httpGet:
      path: /api/v1/uptime
      port: 2020
    initialDelaySeconds: 10
    periodSeconds: 30
  {{- with $fb.resources }}
  resources:
    {{- toYaml . | nindent 4 }}
  {{- end }}
  {{- /* BCCE-6564: no shutdown hook and no cluster-version check here. BW's sleep-before-stop
         on its app sidecar is deferred to a follow-up story, not part of this release. */}}
  {{- /*
    BCCE-6027 (P1-T19) -- THIS IS AN EXCEPTION, DO NOT "TIDY" IT AWAY.
    The fleet rule is identity at POD level, hardening explicit per container, and
    P1-T19 deleted exactly this kind of duplicated identity from wait-for-cms in
    bcce-cas and fsrest. It is deliberately KEPT here, because this sidecar is the
    one case the rule carves out: a container overrides identity ONLY when it runs a
    DIFFERENT IMAGE whose required identity differs from the pod's.

    This sidecar is injected into BCCE pods that run uid 1100, but the image is
    upstream fluent-bit, which is uid 1000. Strip `runAsUser` and it inherits 1100 --
    an identity that image knows nothing about -- and log shipping most likely stops.
    The pod's identity is right for the BCCE service; it is simply not this image's.

    readOnlyRootFilesystem: true is also deliberately UNLIKE the rest of the fleet,
    which is false. That is not drift: fluent-bit needs no writable root (its state
    is the two mounts below), whereas the BCCE services do write to theirs. Correct
    here, and it must not be "harmonised" down to false to match the others.
  */}}
  securityContext:
    allowPrivilegeEscalation: false
    capabilities:
      drop:
        - ALL
    readOnlyRootFilesystem: true
    runAsNonRoot: true
    runAsUser: 1000
  volumeMounts:
    - name: bcce-logs
      mountPath: {{ include "bcceCommon.fluentbitLogDir" . }}
      readOnly: true
    - name: bcce-fluentbit-config
      mountPath: /fluent-bit/etc/
{{- end -}}
{{- end -}}

{{- /*
  Full ConfigMap manifest with the fluent-bit config. Adapted from tp-helm-charts
  bcprovisioner/values.yaml fluentbit.apps.config.* (the proven fluentbit-config-otel-bcce):
    - tail /bcce-logs/*.log (our shared emptyDir), multiline-regex ONLY (plain file, no CRI)
    - formattedlog -> json_decode -> unformattedlog parser chain + update_record.lua
    - nest {log_time,log_level,message,log_type,...} under `log` (verified EMS body shape)
    - OTLP push to otel-userapp-logs:4318 with Logs_body_key $log
  Include from a 1-line service template (templates/fluentbit-configmap.yaml).

  RENDERED WHATEVER THE SWITCH SAYS (BCCE-6564 D18) -- the one fluent-bit object that is NOT on
  bcceCommon.fluentbitEnabled. An Update that turns the switch off rolls every Deployment, and
  until the rollout finishes the OLD pods still mount this ConfigMap. Helm deletes an object that
  left the manifest in the same apply, straight after patching the Deployments, without waiting
  for any rollout (helm v3 pkg/kube/client.go update(): create/patch every target object, then
  delete original.Difference(target)). While this ConfigMap was gated, every old pod logged
  `FailedMount ... configmap "<x>-fluentbit" not found` for the whole rollout (MEASURED, cp2,
  BCCE-6564 L3), and a pod created from the old template inside that window cannot mount it at
  all. Rendered always, the ConfigMap is inert when nothing mounts it. This is BW's shape: the
  bwprovisioner renders fluentbit-config-otel-bwce unconditionally, and dp-bwce-app's
  fluentBit.enabled decides only whether the pod mounts it.
  Two rules keep this safe. Do not break either:
    1. The CONTENT must not depend on the switch, or on anything else a toggle changes. A toggle
       is then a no-op for this object -- Helm sends no patch -- so an old pod's mounted files
       never change under it mid-rollout.
    2. The pod volume stays NON-optional (bcceCommon.fluentbitVolumes). With `optional: true` the
       kubelet EMPTIES the mounted directory of a running pod when the ConfigMap is missing, and a
       sidecar that restarts then has no config and exits -- a quiet crash loop in place of a
       FailedMount event that names the missing object.
  The pod-side checksum/configmap-fluentbit annotation stays ON the gate: with the switch off no
  pod mounts this ConfigMap, so its content must not roll any pod.
  Rendered ungated, it needs global.instanceName via bcceCommon.fullname. A vendored subchart
  rendered with no `global` fails here; the shipped layout cannot render subcharts directly
  (R3-N7).
*/ -}}
{{- define "bcceCommon.fluentbitConfigMap" -}}
apiVersion: v1
kind: ConfigMap
metadata:
  name: {{ include "bcceCommon.fullname" . }}-fluentbit
  namespace: {{ include "bcceCommon.namespace" . }}
  labels:
    {{- include "bcceCommon.objectLabels" . | nindent 4 }}
data:
  fluent-bit.conf: |
    [SERVICE]
        Flush           1
        Daemon          off
        Log_Level       info
        Parsers_File    parsers.conf
        HTTP_Server     On
        HTTP_Listen     0.0.0.0
        HTTP_Port       2020
        Health_Check    On

    @INCLUDE input-tail.conf
    @INCLUDE output-otel.conf
    @INCLUDE filters.conf
  input-tail.conf: |
    [INPUT]
        Name              tail
        Tag               app.*
        Path              /bcce-logs/*.log
        multiline.parser  multiline-regex
        Mem_Buf_Limit     30MB
        Read_From_Head    True
        Buffer_Chunk_Size 1M
        Buffer_Max_Size   20M
        skip_long_lines   Off
  parsers.conf: |
    [MULTILINE_PARSER]
        name          multiline-regex
        type          regex
        key_content   log
        flush_timeout 1000
        rule          "start_state"   "/^(\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2},\d{3})\s+(INFO|WARN|DEBUG|ERROR|FATAL|VERBOSE)\s+.*/"     "cont"
        rule          "cont"          "/^(?!\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2},\d{3}\s+(INFO|WARN|DEBUG|ERROR|FATAL|VERBOSE)\s+).*/"   "cont"

    [PARSER]
        Name        formattedlog
        Format      regex
        Regex       /^(?<log_time>[^ ]*) (?<log_level>INFO|WARN|DEBUG|ERROR|FATAL|VERBOSE) (?<message>.*)/m
        Time_Key    time
        Time_Format %Y-%m-%dT%H:%M:%S.%L
        Time_Keep   On

    [PARSER]
        Name        unformattedlog
        Format      regex
        Regex       /^(?<message>.*)/m
        Time_Keep   On

    [PARSER]
        Name            json_decode
        Format          regex
        Regex           ^(?<log>.*)$
        Time_Keep       On
        Decode_Field_As json log
  filters.conf: |
    [FILTER]
        Name   parser
        Match  app.*
        key_name log
        parser  formattedlog
        parser  json_decode
        parser  unformattedlog

    [FILTER]
        Name   lua
        Match  app.*
        Script update_record.lua
        Call   update_record

    [FILTER]
        Name       nest
        Match      app.*
        Operation  nest
        Wildcard   log_time
        Wildcard   log_level
        Wildcard   message
        Wildcard   log_type
        Wildcard   caller
        Wildcard   trace_id
        Wildcard   span_id
        Nest_under log
  output-otel.conf: |
    [OUTPUT]
        Name                 opentelemetry
        Match                app.*
        Host                 otel-userapp-logs
        Port                 4318
        Log_response_payload True
        Logs_body_key        $log
        Tls                  Off
        Tls.verify           Off
  update_record.lua: |
    function update_record(tag, timestamp, record)
      old_log = record["log"]
      if old_log ~= nil and old_log["@timestamp"] and old_log["level"] and old_log["thread_name"] and old_log["logger_name"] and old_log["message"] then
        old_log["log_time"] = old_log["@timestamp"]
        old_log["log_level"] = old_log["level"]
        old_log["message"] = "[" .. old_log["thread_name"] .. "] " .. old_log["logger_name"] .. " - " .. old_log["message"]
        record = old_log
      end
      msg = record["message"]
      if msg ~= nil then
        trace_id = msg:match("[Tt]race[Ii][Dd]:%s*([%da-zA-Z]+)")
        span_id = msg:match("[Ss]pan[Ii][Dd]:%s*([%da-zA-Z]+)")
        if trace_id then
          record["trace_id"] = trace_id
        end
        if span_id then
          record["span_id"] = span_id
        end
        if msg:find("c%.t%.b%.p%.g%.L") then
          record["log_type"] = "user"
        else
          record["log_type"] = "engine"
        end
        return 1, timestamp, record
      end
      return 1, timestamp, record
    end
{{- end -}}
