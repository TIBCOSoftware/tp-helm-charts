{{- /*
  bcceCommon shared helpers - Centralized global override logic for all BCCE charts
  
  PRECEDENCE RULES:
    CLI overrides (--set) > chart-level values > umbrella global > chart defaults
  
  NAMESPACE & NAMING:
    - bcceCommon.namespace: THE single namespace resolver - global.namespace > Release.Namespace
      (chart-level `namespace` is unsupported and rejected loudly; see the define below)
    - bcceCommon.fullname: uses global.instanceName with Chart.Name suffix (63-char truncate)
    - bcceCommon.siblingFullname: object name of ANOTHER subchart, for cross-service URLs
    - bcceCommon.gsTokenSecretName: the GS startup-token Secret, named from a SIBLING chart

  IMAGE RESOLUTION (supports both app images and helper images):
    - bcceCommon.resolveImage: resolve full image with chart > global precedence
    - bcceCommon.helperImage: convenience helper to resolve named helper images
    - bcceCommon.image: legacy alias for backward compatibility
  
  IMAGE PULL SECRETS (with registry credential handling):
    - bcceCommon.imagePullSecrets: the registry secret + global.imagePullSecrets (dedupe)
    - bcceCommon.registrySecretName: name of the one umbrella-created registry secret
    - bcceCommon.shouldCreateRegistrySecret: boolean check if chart should create secret
    - bcceCommon.registryCredentialsSecret: base64 .dockerconfigjson from credentials
  
  LABELS & ANNOTATIONS (shallow merge):
    - bcceCommon.objectLabels: chart-owned standard/CP set + global.labels + chart.labels, one dictionary
    - bcceCommon.mergeAnnotations: merge global.annotations + chart.annotations (chart wins)
  
  EXTERNAL HOST:
    - bcceCommon.externalHost: legacy helper (deprecated, use effectiveExternalHost)
    - bcceCommon.effectiveExternalHost: service.externalAccess.host > chart.externalHost > global.externalHost
    - bcceCommon.externalAccessEnabled: boolean check for external access enabled
  
  STORAGE & TIMEZONE:
    - bcceCommon.resolvedStorage: merge storage settings (chart > global > defaults)
    - bcceCommon.effectiveTimezone: chart.timezone > global.timezone
  
  ENVIRONMENT & JAVA:
    - bcceCommon.renderEnvWithJavaTZ: render env list with JAVA_OPTS timezone injection
    - bcceCommon.instanceIdentityEnv: the 7-key identity block, same keys in both modes
  
  LICENSE & OTHER:
    - bcceCommon.licenseFileEnabled: THE gate shared by the license Secret's producer and consumer
    - bcceCommon.licenseSecretName: compute license secret name (global-only)
*/ -}}

{{- /*
  ===========================================================================
  THE securityContext RULE FOR EVERY CHART IN THIS UMBRELLA (BCCE-6027/P1-T19)
  ===========================================================================

      IDENTITY at POD level.  HARDENING explicit on EVERY container.

  This split is FORCED BY THE KUBERNETES API, not a style preference. PodSecurityContext
  and container SecurityContext are different types with different field sets:

    Container-ONLY, and NEVER inherited from the pod:
        allowPrivilegeEscalation, capabilities, readOnlyRootFilesystem
    Pod-ONLY:
        fsGroup, fsGroupChangePolicy
    Both, and genuinely inherited by containers that do not set them:
        runAsUser, runAsGroup, runAsNonRoot, seccompProfile

  So "just inherit everything" is not on the menu: a pod literally cannot express
  allowPrivilegeEscalation, and PSA `restricted` requires it explicitly false on every
  container. Equally, restating runAsUser on a container that already inherits the
  right one buys nothing and creates a second place for the two to drift apart.

  CONCRETELY, for a new container or init container:
    * DO set allowPrivilegeEscalation: false, capabilities.drop: [ALL], and
      readOnlyRootFilesystem: false. All three, every time, even if it feels redundant.
      Setting one or two is WORSE than setting none -- it looks deliberate, so the next
      reader assumes the rest were considered and rejected. (readOnlyRootFilesystem is
      false fleet-wide because the BCCE services write to their filesystems; true is a
      separate question and PSA `restricted` does not ask it.)
    * Do NOT set runAsUser / runAsGroup / runAsNonRoot. Let them inherit.
    * Do NOT move the hardening fields up into podSecurityContext to "share" them.
      They are not pod fields; they would silently disappear.

  THE ONE EXCEPTION -- and it is narrow:

      A container overrides identity ONLY when it runs a DIFFERENT IMAGE whose
      required identity differs from the pod's.

  Fleet-wide that is exactly THREE template sites. If you are about to add a fourth,
  you are almost certainly wrong:

    1. wait-for-cms in bcce-as   -- pod is uid 1000 (Node image, correct), but the
                                    container runs bcce-helper-utility, which is
                                    1100:2000 and has NO uid 1000 in /etc/passwd.
    2. wait-for-cms in bcce-pmp  -- same pod/image mismatch, same reason.
    3. the fluent-bit sidecar    -- _fluentbit.tpl; injected into pods running 1100 but
                                    the upstream image is uid 1000. It also keeps
                                    readOnlyRootFilesystem: true, correct for it and
                                    deliberately unlike the fleet's false.

  The identical wait-for-cms in bcce-cas and fsrest does NOT qualify and does NOT
  carry identity: those pods are already 1100/2000, matching the helper image, so
  inheritance yields the same effective identity with nothing to keep in step.
  That asymmetry is the rule working, not drift -- do not "harmonise" it.

  HISTORY, so this is not re-litigated: S-18 was uid 1000 being applied to the
  helper-utility image, which survived only because /app/*.jar is world-readable.
  a5899d80c corrected the value 1000 -> 1100 in all four places; P1-T19 then DELETED
  the duplicate wherever the pod already said the same thing, so the drift is
  unrepresentable rather than merely currently-correct.
*/ -}}

{{- /*
  bcceCommon.namespace

  THE single namespace resolver for every BCCE chart and every object it emits.

      global.namespace  >  .Release.Namespace

  WHY THERE IS NO CHART-LEVEL TIER. A BCCE instance is one set of co-operating
  services that must share a namespace, for three independent reasons - the
  first of which cannot be engineered away:

    1. THE UMBRELLA OWNS SHARED OBJECTS. templates/database-configmap.yaml and
       database-secret.yaml emit ONE ConfigMap and ONE Secret, consumed by
       bcce-cms, bcce-is AND bcce-ps; secret-license.yaml and
       secret-registry.yaml are shared the same way. Kubernetes cannot mount a
       ConfigMap or Secret across namespaces, so three subcharts in three
       namespaces could be served by at most one of them. The alternatives are
       replicating the database credential into every namespace, or abandoning
       the single-secret model - and that model IS the BCCE-4742 Phase-1
       acceptance criterion ("one umbrella-owned DB ConfigMap + Secret, no
       inline credentials"). This is structural; no helper fixes it.
    2. Cross-service discovery resolves siblings in the CALLER's own namespace -
       every URL is built as <sibling>.<caller-namespace>.svc.cluster.local
       (bcce-as/configmap.yaml, bcce-cas, bcce-is, bcce-pmp, bcce-ps, fsrest).
       A per-chart namespace makes each service look for CMS where CMS is not.
    3. A chart's own objects would split across namespaces - Deployment and
       Service resolving one way while its ConfigMap, ServiceAccount, Role,
       RoleBinding and Secrets resolve another. That renders rc=0 and the pod
       cannot start, because none of its mounts exist in its namespace.

  All three were measured on this chart before this helper was consolidated.

  THE UNDERLYING PRINCIPLE: namespace granularity follows DEPLOYMENT
  granularity. A namespace bounds a unit with its own lifecycle, upgrade and
  owner. BCCE subcharts have none of that - they cannot even render standalone
  (bcce-common is a dependency of the umbrella, not of each subchart), and they
  share a config store, an EMS, a database schema and a version set. Giving
  non-independent units independent namespaces pays every cost of separation and
  collects none of the benefits. Independent deployability is the PREREQUISITE;
  namespace separation would be its consequence, not its precursor.

  IF THE NEED IS ISOLATION (e.g. DMZ-facing bcce-gs), a namespace is the wrong
  tool: it scopes RBAC and names, not network. Use a NetworkPolicy with pod
  selectors inside this namespace - and note GS reaches IS via EMS, not direct
  HTTP, so that boundary is already broker-mediated. For harder separation, run
  a second BCCE instance.

  Use global.namespace to place an instance, and global.instanceName to run
  several instances (one namespace per release).

  REVISIT ONLY IF: the CP capability model gains per-service placement, or the
  services gain independent version lifecycles. Both are prerequisites, not
  requests.

  A chart-level `namespace` is therefore REJECTED LOUDLY rather than accepted and
  silently ignored - silent acceptance is the defect class this consolidation removes.

  Parameters: chart context (.)
  Returns: namespace string
*/ -}}
{{- define "bcceCommon.namespace" -}}
{{- if .Values.namespace -}}
{{- fail (printf "BCCE: chart-level `namespace` is not supported (set on subchart %q). All services in a BCCE instance must share one namespace, because cross-service URLs resolve siblings in the caller's own namespace. Use global.namespace to place the instance, and global.instanceName to run more than one." .Chart.Name) -}}
{{- end -}}
{{- if and .Values.global .Values.global.namespace -}}
{{- .Values.global.namespace -}}
{{- else -}}
{{- .Release.Namespace -}}
{{- end -}}
{{- end -}}

{{- /*
  bcceCommon.assertNamespaceMatchesRelease (BCCE-6121)

  Every object this chart renders is placed in global.namespace, via
  bcceCommon.namespace, when that key is set. But `helm upgrade`/`helm
  uninstall`/`helm history`/`helm rollback` all address the RELEASE
  namespace (.Release.Namespace, set by helm's own --namespace/-n flag at
  install time) to find the release record — never global.namespace. If an
  operator sets global.namespace to something other than what they passed
  to --namespace/-n, the render succeeds (rc=0) but the release record and
  the objects it manages end up in two different namespaces: a split that
  is invisible until the next `helm upgrade`/`helm uninstall` fails with
  "release: not found" against the namespace the objects actually live in.

  This is the one guard in validate-globals.yaml whose condition reads
  ONLY .Values.global and .Release — no subchart's resolved view is needed
  — and it is a genuine global-tier check: global.namespace is visible from
  every subchart, so no single subchart owns it, and a chart-scoped guard
  would acquire a silent off-switch the moment that chart's own gate closed
  (see validate-globals.yaml's own header for why that disqualifies hosting
  it anywhere but here).

  Unset global.namespace, or global.namespace equal to .Release.Namespace,
  both pass silently (rc=0, unchanged from today). Only a genuine divergence
  fails, naming both namespaces.

  Parameters: chart context (.)
  Returns: nothing on success; fails the render on divergence
*/ -}}
{{- define "bcceCommon.assertNamespaceMatchesRelease" -}}
{{- $global := .Values.global | default dict -}}
{{- if and $global.namespace (ne $global.namespace .Release.Namespace) -}}
{{- fail (printf "BCCE: global.namespace (%[1]q) does not match the release namespace (%[2]q). Every object this chart renders is placed in global.namespace via bcceCommon.namespace, but `helm upgrade`/`helm uninstall`/`helm history`/`helm rollback` all address the RELEASE namespace (.Release.Namespace, set by helm's own --namespace/-n flag) to find the release record — never global.namespace. Left as-is, the objects live in %[1]q while the release helm can find by name lives in %[2]q, so `helm upgrade ... -n %[1]s` and `helm uninstall ... -n %[1]s` both fail with \"release: not found\". For a FRESH install: drop global.namespace from your values file and pass --namespace/-n %[2]s instead — Helm's own flag places both the release record and (via .Release.Namespace) every object this chart renders, so they can never disagree. For a release that was ALREADY installed with these two disagreeing: changing either value moves every object to a different namespace, and Helm does not move objects — it creates new ones and prunes the old. Any PersistentVolumeClaim this chart created carries `helm.sh/resource-policy: keep` by default (global.storage.retain), so it is left behind in %[1]s with your data in it, and neither an upgrade nor an uninstall/reinstall will bring it across. Migrate or re-bind those volumes before you change either value." $global.namespace .Release.Namespace) -}}
{{- end -}}
{{- end -}}

{{- /*
  bcceCommon.instanceBase (BCCE-6027, register defect S-20)

      global.instanceName  >  .Release.Name

  THE NAME PREFIX EVERY OBJECT IN A BCCE INSTANCE IS BUILT FROM. In the standalone path
  release name and instance name are the same string, so the distinction is invisible. In
  the CP path they are NOT: the recipe sets a release name for Helm's bookkeeping and
  global.instanceName for the instance's identity, and every object is expected to carry
  the latter.

  WHY THIS EXISTS. Two shared Secrets were built from a bare .Release.Name and so did not
  follow. Measured in cp mode before the fix, with the fixture's global.instanceName=test15:
  every Deployment rendered as test15-bcce-*, while the licence Secret stayed t-bcce-license
  and the registry Secret stayed t-registry-secret. `--set global.instanceName=sent123` moved
  all eight Deployments and neither Secret, in BOTH install modes.

  Nothing broke, because in each case the producer and every consumer went through the same
  helper -- so they agreed with each other while disagreeing with the rest of the instance.
  That is precisely why it survived: coherence held, and only the naming convention was
  violated. Two BCCE instances sharing a namespace would still collide on both Secrets.

  This is deliberately NOT the same thing as bcceCommon.fullname. fullname appends the chart
  name to produce a PER-SUBCHART object name; this returns the bare instance prefix, which is
  what the umbrella's own shared, chart-less objects (the two Secrets here, the PVCs in
  BCCE-6027 phase 2) need. Callers that want "<instance>-<chart>" want fullname.

  NOT YET CENTRALISED. The same `default .Release.Name <global>.instanceName` expression is
  open-coded at roughly two dozen further sites -- the nine subchart fullname/label helpers,
  the umbrella's own _helpers.tpl, and five more inside this file (db.configMapName,
  db.secretName, searchConfigMapName, siblingFullname, fullname above). They are left alone
  here on purpose: this commit's mandate is the two Secrets, and a 24-site substitution would
  bury a two-line behaviour change in mechanical noise. They are also not all the SAME
  expression -- bcceCommon.podLabels reverses the operands, and fullname reads
  .Values.global.instanceName without the `default dict` guard used here -- so consolidating
  them is a reconciliation, not a find-and-replace. Worth a follow-up task, not this one.

  Parameters: chart context (.)
  Returns: the instance name prefix (a bare name -- no chart suffix, no namespace)
*/ -}}
{{- define "bcceCommon.instanceBase" -}}
{{- $global := .Values.global | default dict -}}
{{- default .Release.Name $global.instanceName -}}
{{- end -}}

{{- /*
  bcceCommon.umbrellaFullname — base name for objects that belong to the BCCE INSTANCE as a
  whole rather than to any one service: today the OIDC client Secret and the registration /
  de-registration Jobs that manage it.

  Deliberately does NOT carry the stock Helm `contains` test that <chart>.fullname and
  bcceCommon.siblingFullname use. That test makes the rendered name depend on whether the
  operator's instance name happens to contain the substring "bcce" -- which is BCCE-6227:
  the umbrella Job wrote <instance>-bcce-oauth2-client-credentials while bcce-cms mounted
  <instance>-oauth2-client-credentials, so producer and consumer agreed ONLY for
  bcce-prefixed instance names. For any other name the Secret the Job created was not the
  Secret CMS asked for, and because that secretKeyRef is not `optional` the CMS container
  never started -- CreateContainerConfigError, at provision time.

  Always "<instance>-bcce". Identical from the umbrella and from every subchart, because the
  chart name is a literal here rather than .Chart.Name.

  Parameters: chart context (.)
  Returns: "<instanceBase>-bcce"
*/ -}}
{{- define "bcceCommon.umbrellaFullname" -}}
{{- printf "%s-bcce" (include "bcceCommon.instanceBase" .) | trunc 63 | trimSuffix "-" -}}
{{- end -}}

{{- /*
  bcceCommon.oauth2SecretName — THE single derivation of the OIDC client Secret name.

  Both the producer (umbrella templates/oauth2-client-jobs.yaml) and the consumer
  (charts/bcce-cms/templates/deployment.yaml) MUST call this. Two derivations of one fact,
  which is what shipped, is exactly the defect.

  Parameters: chart context (.)
  Returns: "<instanceBase>-bcce-oauth2-client-credentials"
*/ -}}
{{- define "bcceCommon.oauth2SecretName" -}}
{{- printf "%s-oauth2-client-credentials" (include "bcceCommon.umbrellaFullname" .) -}}
{{- end -}}

{{- define "bcceCommon.fullname" -}}
{{- $base := default .Release.Name .Values.global.instanceName -}}
{{- $name := printf "%s-%s" $base .Chart.Name -}}
{{- if gt (len $name) 63 -}}
{{- /* trimSuffix: a 62-char global.instanceName lands the separator on char 63, and a
       trailing "-" is an illegal label value — bcceCommon.podLabels (BCCE-5765)
       feeds this into app-id/app-name, so the API server would reject every Deployment
       while `helm template` still exits 0. All 8 subchart fullname helpers already do
       this; this one did not. */ -}}
{{- $name = (trunc 63 $name | trimSuffix "-") -}}
{{- end -}}
{{- $name -}}
{{- end -}}

{{- /*
  bcceCommon.siblingFullname (BCCE-5965)

  The object name of ANOTHER subchart in this umbrella, derived the way that
  subchart derives its own name — not by pasting "-<chart>" onto the release name.

  VALID TARGETS: the six charts that emit a Service — bcce-as, bcce-cas, bcce-cms,
  bcce-gs, bcce-pmp, fsrest. All six share the standard <chart>.fullname shape, so
  this helper agrees with them exactly except for the two overrides listed below.

    ⚠ It does NOT agree with bcce-ps. bcce-ps.fullname is the odd one out in this
    chart set: no fullnameOverride, no nameOverride, and NO `contains`
    short-circuit — it always pastes "-bcce-ps". So with
    global.instanceName=prod-bcce-ps the real Deployment is "prod-bcce-ps-bcce-ps"
    while this helper returns "prod-bcce-ps". Measured. There is no exposure today
    because bcce-ps emits no Service and is therefore never a cross-service target
    (nor is bcce-is), but do not reach for this helper to name a ps object without
    reconciling the two shapes first.

  Cross-service URLs used to build the target host as
      printf "%s-bcce-cms" (default .Release.Name global.instanceName)
  which is right in the common case and wrong in two the chart itself allows:

    1. <chart>.fullname short-circuits when the base already CONTAINS the chart
       name. global.instanceName=prod-bcce-cms names the Service "prod-bcce-cms",
       while the pasted form says "prod-bcce-cms-bcce-cms". Reproduced here.
    2. <chart>.fullname truncates to 63 and trims a trailing "-". Reproduced here
       so the two derivations cannot drift. global.instanceName is capped at 54 by
       the umbrella schema (54 + 1 + 8 = 63), so this cannot fire under the
       umbrella today; it is the target chart's rule, not ours, so we follow it.

  What it CANNOT reproduce, and why — all four routes measured, not assumed:
    <chart>.fullnameOverride and <chart>.nameOverride live in the TARGET chart's
    values, and nothing hands those to a sibling.
      - a subchart's .Values holds only its own subtree plus .Values.global;
      - a subchart's .Subcharts is empty (only the umbrella's is populated);
      - `include "bcce-cms.fullname" .` from another subchart DOES resolve — the
        template namespace is global — but it runs against the CALLER's .Chart and
        .Values, so from bcce-ps it returns "<base>-bcce-ps". It looks correct and
        is not; that is why this helper takes the chart name as a parameter;
      - Chart.yaml import-values copies only the child's DEFAULT values (a user
        --set is never seen) and silently skips scalar children altogether.
    So setting bcce-cms.fullnameOverride still renames the Service without moving
    the references to it. Closing that needs the name to travel through
    .Values.global, the only map a sibling can read. Tracked on BCCE-5965.

  SCOPE — this helper returns a NAME, not an address. Callers building an FQDN
    still supply the namespace themselves, and every caller supplies its OWN:
    `include "<caller>.namespace" .`, not the target's. So --set
    bcce-ps.namespace=psns yields rel-bcce-cms.psns.svc.cluster.local while CMS is
    in "default". Measured, and identical on the baseline and at all ten of
    BCCE-5679's reference sites, so it is a pre-existing property of the chart set
    rather than anything this helper introduced — but half of the FQDN is still
    pasted from the caller, and the same .Values-scoping that blocks
    fullnameOverride blocks the target's namespace too.

  Parameters: dict "context" <chart context> "chart" "<target subchart name>"
  Returns: the target subchart's object name (a bare name — no namespace, no port)
*/ -}}
{{- define "bcceCommon.siblingFullname" -}}
{{- $ctx := .context -}}
{{- $chart := .chart -}}
{{- $global := $ctx.Values.global | default dict -}}
{{- $base := default $ctx.Release.Name $global.instanceName -}}
{{- if contains $chart $base -}}
{{- $base | trunc 63 | trimSuffix "-" -}}
{{- else -}}
{{- printf "%s-%s" $base $chart | trunc 63 | trimSuffix "-" -}}
{{- end -}}
{{- end -}}

{{- /*
  bcceCommon.serviceAccountName (BCCE-4742)

  THE ServiceAccount A BCCE POD RUNS AS. Two answers, selected by install mode.

    cp   -> global.cp.resources.serviceaccount.serviceAccountName, the SHARED Data Plane
            service account the CP orchestrator injects. On cp this chart creates NO
            ServiceAccount, Role or RoleBinding at all -- every subchart's
            serviceaccount.yaml / role.yaml / rolebinding.yaml is gated off in this mode.
            CP infra owns the runtime grant: ONE `<dataPlaneId>-bcce` Role per capability
            per DATA PLANE (not per instance), bound to this one SA by
            dp-configure-namespace. That is the EMS/BW/flogo pattern -- msg-ems-tp and
            bwprovisioner ship zero RBAC objects for exactly this reason.
    else -> UNCHANGED per-chart behaviour: serviceAccount.name if set, else the calling
            chart's own fullname when serviceAccount.create, else "default".

  WHY `required` AND NOT `| default "default"`. An absent value resolves to the empty
  string, Kubernetes substitutes the namespace `default` ServiceAccount, and the pod
  starts, passes every probe and reports Running -- then 403s on its first Kubernetes API
  call, because nothing binds `default` to the BCCE Role. That is the EXACT silent-403
  class this change exists to remove: eight per-service SAs that no RoleBinding covered,
  surfacing only when CMS updated a gateway token, never at startup, with nothing shown in
  the CP UI. Failing the render is the only outcome here that is not silent.

  WHY THE CALLER PASSES ITS OWN fullname IN, rather than this helper deriving it. The
  standalone arm must stay byte-identical, and the eight <chart>.fullname helpers are NOT
  interchangeable: seven honour fullnameOverride/nameOverride and short-circuit when the
  base already contains the chart name, while bcce-ps.fullname does none of the three and
  always pastes "-bcce-ps". A subchart's .Values holds only its own subtree, so this
  library cannot reach the caller's overrides -- see bcceCommon.siblingFullname above for
  the four routes that were measured and do not work. Re-deriving here would quietly
  rename objects on precisely the inputs the charts still allow, so the caller resolves
  its own name and hands it over.

  Parameters: dict "context" <chart context>
                   "fullname" <the caller's own `include "<chart>.fullname" .`>
  Returns: a ServiceAccount name (bare -- no namespace)
*/ -}}
{{- define "bcceCommon.serviceAccountName" -}}
{{- $ctx := .context -}}
{{- if eq (include "bcceCommon.installMode" $ctx) "cp" -}}
{{- $global := $ctx.Values.global | default dict -}}
{{- $res := ($global.cp | default dict).resources | default dict -}}
{{- required "BCCE: global.cp.resources.serviceaccount.serviceAccountName is empty. In installMode \"cp\" every BCCE pod runs as that shared Data Plane service account, because this chart deliberately creates no ServiceAccount, Role or RoleBinding of its own (BCCE-4742) -- the runtime grant is one `<dataPlaneId>-bcce` Role per Data Plane, owned by dp-configure-namespace and bound to that SA. The CP orchestrator injects the name from the Data Plane the capability instance is provisioned on, so an empty value is a provisioning fault upstream of this chart. It is refused rather than defaulted because the fallback is silent: Kubernetes would place the pods on the namespace `default` ServiceAccount, which no RoleBinding covers, and they would start, pass their probes and report Running while returning 403 on every Kubernetes API call." (($res.serviceaccount | default dict).serviceAccountName) -}}
{{- else -}}
{{- if $ctx.Values.serviceAccount.create -}}
{{- default .fullname $ctx.Values.serviceAccount.name -}}
{{- else -}}
{{- default "default" $ctx.Values.serviceAccount.name -}}
{{- end -}}
{{- end -}}
{{- end -}}

{{- /*
  bcceCommon.gsTokenSecretName (BCCE-5697)

  The name of the GS startup-token Secret, for the subcharts that are NOT bcce-gs.

  bcce-gs names the object itself, in secret-bcce-gs-config.yaml:
      name: {{`{{ include "bcce-gs.fullname" . }}`}}-config
  and bcce-gs.fullname reads bcce-gs's OWN .Values. bcce-cms has to name the same
  object in two places — CMS's env (which Secret to write) and the Role's
  resourceNames (which Secret it may write) — and a sibling subchart cannot read
  another subchart's values. See bcceCommon.siblingFullname above for why
  `include "bcce-gs.fullname" .` from bcce-cms resolves but returns the WRONG name.

  So this is a thin wrapper: siblingFullname + the "-config" suffix, and it exists
  so that suffix lives in ONE place rather than being pasted at each call site.

  IT MUST RESOLVE BYTE-IDENTICALLY TO bcce-gs's OWN DERIVATION. That is the whole
  contract, and it is why there is no second `trunc 63` here: both derivations
  truncate the BASE to 63 and then paste "-config" OUTSIDE the truncation, so a
  long instanceName yields the same over-63 string on both sides. Adding a trunc
  here would silently disagree with bcce-gs at exactly the boundary.

  ⚠ THE COMMENT ABOVE DESCRIBED A SPLIT THAT NO LONGER EXISTS (BCCE-5697 / v3, V4).
  It used to end: "The two derivations differ on one input and only one:
  bcce-gs.nameOverride and bcce-gs.fullnameOverride ... N5 `fail`s the render when
  either is set". There is no second derivation any more. The Secret is named by
  THIS helper and nowhere else — bcce/templates/secret-gs-token.yaml (the object),
  charts/bcce-gs/templates/deployment.yaml (the volume and GS_TOKEN_SECRET),
  charts/bcce-cms/templates/role.yaml (resourceNames) and bcce-cms's
  BCCE_GS_TOKEN_SECRET env all call it. `bcce-gs.fullname` no longer names the
  Secret at all, so nameOverride/fullnameOverride cannot split anything and N5's
  two `fail`s were removed. Guard G17's NAMEINV family renders with BOTH overrides
  set and asserts all four sites still agree, which is what keeps that true.

  IT IS CALLED FROM UMBRELLA CONTEXT AS WELL AS FROM A SUBCHART'S, and that works
  for a stated reason rather than by luck: siblingFullname reads only
  $ctx.Release.Name and $ctx.Values.global.instanceName, both of which exist
  identically at every level. MEASURED byte-identical from both.

  Parameters: any chart context (.) — the umbrella's or a subchart's.
  Returns: a bare object name — no namespace, no key.
*/ -}}
{{- define "bcceCommon.gsTokenSecretName" -}}
{{- printf "%s-config" (include "bcceCommon.siblingFullname" (dict "context" . "chart" "bcce-gs")) -}}
{{- end -}}

{{- /*
  bcceCommon.gsTokenContentChecksum (BCCE-5697 / v3, V0)

  The pod-roll trigger for the GS startup token: a sha256 over the token CONTENT the
  chart itself supplies, so that rotating a standalone token rolls bcce-gs. Read by
  charts/bcce-gs/templates/deployment.yaml's `checksum/gs-token-content` annotation.

  IT REPLACES A DEFINE THAT HASHED THE RENDERED TEMPLATE TEXT, AND THE REPLACEMENT IS
  FORCED, NOT PREFERRED. The outgoing bcce-gs.checksumSecretBcceGsConfig did
  `include (print $.Template.BasePath "/secret-bcce-gs-config.yaml")`, and
  $.Template.BasePath resolves to the OWNING SUBCHART's template directory. Once the
  Secret moved to bcce/templates/ that include cannot find the file from bcce-gs at
  all — a hard render failure, not a silent one.

  WHY VALUES AND NOT .Files, WHICH IS THE WHOLE POINT OF THE v3 REVISION. `.Files` is
  SANDBOXED PER CHART: a define evaluated in bcce-gs's context sees bcce-gs's file tree,
  so a `.Files.Get`-based content hash computed from here returns the sha256 of the
  empty string — e3b0c442… — while the Secret holds real content. MEASURED, with a
  mutation control: rotating hostKey changed the Secret and left that annotation
  invariant. `global` is a DIFFERENT MECHANISM: Helm merges it into EVERY subchart's
  values, so the same define reading .Values.global.gsToken.content.* computes the
  identical hash from umbrella context and from bcce-gs context. That is the boundary
  .Files cannot cross and values cross for free.

  THE THREE ARMS MATCH secret-gs-token.yaml's, EXACTLY, AND THAT IS A CONTRACT.
  It hashes what the CHART puts in the Secret, never what someone merely set:

    existingSecret set   ->  constant. GS mounts the operator's Secret; the chart's own
                             object is an unused orphan and its content is irrelevant.
    installMode == cp    ->  constant. The chart renders an EMPTY SHELL and bcce-cms
                             writes the token straight to the Kubernetes API, outside
                             Helm entirely. Nothing Helm can see changes when the token
                             does, so an invariant checksum is the TRUE statement here.
                             Consequence, unchanged from W4b and documented in W11: on
                             cp a re-export does NOT roll GS -- `kubectl rollout restart
                             deploy/<instance>-bcce-gs` after one.
    otherwise            ->  sha256 of the five content values, keyed by name.

  A THIRD ARM THAT DISAGREED WITH THE SECRET WOULD BE WORSE THAN NO CHECKSUM: it would
  roll the pod on a value the Secret ignores, or fail to roll on one it does not. The
  condition is therefore written identically in both files and G17's CHECKSUM family
  asserts the two agree across four renders rather than leaving it to this comment.

  ⚠ [BCCE-6216] THE SECOND HALF OF THAT SENTENCE IS NO LONGER HYPOTHETICAL. Since
  secret-gs-token.yaml gained a folder source (global.gsToken.dir, read with
  $.Files.Get from the UMBRELLA's sandbox) behind content.* in its resolution order,
  "hashes what the chart puts in the Secret, never what someone merely set" now holds
  for content.* ONLY. A key resolved from the folder is real data the Secret renders,
  and this checksum does not see it — same .Files-sandboxing reason as above, now
  reached a second way, by design rather than by accident. This is a DELIBERATE,
  DOCUMENTED GAP, not the third arm this comment warns against adding: no code path
  here was changed, only the truth of what the existing three arms cover. Rotating a
  folder-sourced key therefore does not roll bcce-gs; see
  charts/bcce-gs/documentation/README.md's rotation section for the operator-facing
  consequence and the mandatory `kubectl rollout restart` remedy.

  KEYED BY NAME (`hostKey=<v>`), not concatenated bare. Two tokens that swap peerCert
  and intercompProps hash differently, which a bare concatenation could not tell apart.

  IT ALWAYS RETURNS 64 HEX CHARACTERS, NEVER "". §3.4 of the design says `""` on the cp
  arm; that cannot be emitted, because an annotation with an empty value parses as YAML
  null and the API server rejects a non-string annotation. sha256sum of the empty
  string is the constant that expresses the same fact and is a legal value.

  Parameters: any chart context (.) — the umbrella's or a subchart's.
  Returns: a 64-character hex sha256.
*/ -}}
{{- define "bcceCommon.gsTokenContentChecksum" -}}
{{- $gsToken := (.Values.global | default dict).gsToken | default dict -}}
{{- $content := $gsToken.content | default dict -}}
{{- $parts := list -}}
{{- if and (not $gsToken.existingSecret) (ne (include "bcceCommon.installMode" .) "cp") -}}
{{- range $key := (list "hostKey" "peerCert" "intercompProps" "intercompJMSCert" "jmsOAuth2Cert") -}}
{{- $parts = append $parts (printf "%s=%s" $key (default "" (index $content $key))) -}}
{{- end -}}
{{- end -}}
{{- join "\n" $parts | sha256sum -}}
{{- end -}}

{{- /*
  bcceCommon.imageTag
  THE single resolver for "which tag does this service run", and the single place
  that enforces one was chosen at all (BCCE-6027).

    image.tag  >  global.imageTag  >  (nothing — hard fail)

  WHY THERE IS NO Chart.AppVersion FALLBACK
  There used to be one, and it was a trap. Real image tags are four-part V-builds
  (1.2.0.001, 1.6.1.004); appVersion is the three-part chart version. So the fallback
  produced a tag that was syntactically valid, plausible-looking, and not a real image
  — bcce-pmp silently resolved to 1.2.0 when its images ship as 1.2.0.001. That fails
  at the kubelet as ImagePullBackOff, long after Helm has reported success, and no
  render-time guard can see it: G7 asserts a tag is non-empty, which an appVersion
  fallback satisfies by construction. Failing here instead keeps the error pre-flight
  and lets it name the two values that fix it.

  This replaces three earlier mechanisms that did the same job inconsistently, and all
  three of which rejected global.imageTag outright:
    - `minLength: 1` + `required: [tag]` in five subchart values.schema.json. A schema
      sees only its own chart's subtree, so it cannot express "either this or the
      global" — it could only ever demand the per-chart value.
    - a `required "image.tag is required" .Values.image.tag` at the top of ALL EIGHT
      service deployment.yaml files, with eight slightly different messages.
    - hand-rolled bcce-gs.imageTag / bcce-ps.imageTag copies of the precedence chain.
  Between them, global.imageTag could never win anywhere. That is the actual reason it
  looked like a dead knob, over and above the YAML-anchor trap that hid it.

  Parameters: chart context (.)
  Returns: the tag string. Fails the render if neither value is set.
*/ -}}
{{- define "bcceCommon.imageTag" -}}
{{- $tag := (.Values.image | default dict).tag | default (.Values.global | default dict).imageTag -}}
{{- if not $tag -}}
{{- fail (printf "BCCE: no image tag resolved for subchart %q. Set global.imageTag once for the whole instance (e.g. --set global.imageTag=1.8.0.001), or %s.image.tag to pin this one service — bcce-pmp and fsrest are versioned independently and normally need the per-service form." .Chart.Name .Chart.Name) -}}
{{- end -}}
{{- $tag -}}
{{- end -}}

{{- /*
  bcceCommon.effectiveImageRegistry
  THE single resolver for "which registry does this instance pull from" (BCCE-6322),
  and the sibling of bcceCommon.imageTag directly above.

    global.imageRegistry                                      explicit, always wins
    > global.cp.containerRegistry.{url}/{repository}          cp mode ONLY
    > ""                                                      unqualified (Docker Hub)

  WHY THE SECOND TIER EXISTS. global.cp.containerRegistry is the PLATFORM CONTRACT:
  the CP orchestrator injects it into every capability release on a Data Plane, BCCE's
  included. Measured on the live release acme01-db42fo4efm3c73aciuvg in dp2-my-ns
  (`helm get values -a`, 2026-10-09):

    global.cp.containerRegistry: {url: csgprdusw2reposaas.jfrog.io,
                                  repository: tibco-platform-docker-dev,
                                  secret: <the DP id>}

  and the same block, byte for byte, on the BW release beside it -- which sets no
  registry of its own at all. BCCE was the only capability whose recipe answered that
  injection by hardcoding its own copy of url + "/" + repository under a different key,
  twice. This helper is what lets the recipe stop doing that.

  WHY THE cp GATE IS LOAD-BEARING AND NOT DEFENSIVE DECORATION. Without it, any
  standalone install that happened to carry a global.cp block would silently acquire a
  registry prefix on every image -- a behaviour change to installs this ticket has no
  business touching. The gate is what makes "standalone renders byte-identically" a
  property of the code rather than of the fixtures we happened to run.

  WHY ONE HELPER AND NOT A FALLBACK AT EACH CALL SITE. The same precedence hand-rolled
  in several places is exactly the shape BCCE-5919/BCCE-6027 was: global.imageRegistry
  reached the service images and not the init-container helper image, because the two
  resolutions were written separately and only one of them learned the rule. Every
  registry decision in this chart goes through this define.

  url WITHOUT repository degrades to url alone rather than emitting "url/", because a
  registry with no repository path (localhost:5000) is a legitimate shape and a trailing
  slash is not.

  Parameters: chart context (.)
  Returns: registry string, possibly empty. Never fails.
*/ -}}
{{- define "bcceCommon.effectiveImageRegistry" -}}
{{- $global := .Values.global | default dict -}}
{{- $explicit := $global.imageRegistry | default "" | toString | trim -}}
{{- if $explicit -}}
{{- $explicit -}}
{{- else if eq (include "bcceCommon.installMode" .) "cp" -}}
{{- $reg := ($global.cp | default dict).containerRegistry | default dict -}}
{{- $url := $reg.url | default "" | toString | trim -}}
{{- $repo := $reg.repository | default "" | toString | trim -}}
{{- if and $url $repo -}}
{{- printf "%s/%s" $url $repo -}}
{{- else -}}
{{- $url -}}
{{- end -}}
{{- end -}}
{{- end -}}

{{- /*
  bcceCommon.image
  THE entry point every subchart's main container uses (BCCE-6027 standardised all
  nine on it; the per-chart <chart>.image delegates it replaced are gone). Delegates
  to bcceCommon.resolveImage so there is exactly one implementation of:
    registry:   image.registry   > bcceCommon.effectiveImageRegistry
                                   (global.imageRegistry > cp-injected > "")
    repository: image.repository > Chart.Name,
                                   + bcceCommon.cmsImageVariantSuffix when that base is
                                   still the unmodified chart name (bcce-cms in cp only)
    tag:        bcceCommon.imageTag (image.tag > global.imageTag, else fail)

  Parameters: chart context (.)
  Returns: full image string "registry/repository:tag"
*/ -}}
{{- define "bcceCommon.image" -}}
{{- include "bcceCommon.resolveImage" (dict "context" . "image" (.Values.image | default dict)) -}}
{{- end -}}

{{- /*
  bcceCommon.imagePullSecrets -- what a pod's imagePullSecrets: should contain.

  Returns an UNINDENTED YAML list, or THE EMPTY STRING when the pod needs no pull secret.
  Call it with `with`, and indent at the call site:

      {{- with include "bcceCommon.imagePullSecrets" . }}
      imagePullSecrets:
        {{- . | nindent 8 }}
      {{- end }}

  WHY EMPTY AND NOT "[]" (BCCE-6027, audit A5). Every call site guards the block, so that a
  pod with no pull secret omits the key entirely. That guard could never fire: the helper
  ended in `toYaml $list | nindent 0`, and toYaml of an EMPTY list is the two-character
  string "[]", which is as truthy as any other non-empty string. All eight Deployments
  therefore emitted the key unconditionally -- at defaults, three whitespace-only lines and
  an empty list, from the two stacked nindent 0 calls. Harmless to Kubernetes, but a guard
  that reads as if it distinguishes two cases and does not is the same shape as the rest of
  this audit, so it is fixed rather than documented.

  Delegates to bcceCommon.mergedImagePullSecrets. It used to lead with a chart-level
  .Values.image.pullSecrets that REPLACED the merged list rather than adding to it; that
  key is rejected by bcceCommon.assertRemovedValues (BCCE-6009), so the branch could never
  be taken and the replace-not-merge hazard it carried is gone with it.
*/ -}}
{{- define "bcceCommon.imagePullSecrets" -}}
{{- include "bcceCommon.mergedImagePullSecrets" . -}}
{{- end -}}

{{- /*
  bcceCommon.registrySecretName -- the name of the one registry Secret.

      global.registryCredentials.existingSecret            a Secret you made yourself
    > global.registryCredentials.secretName                } only when the umbrella
    > "<instance>-registry-secret"                         } is creating one
    > ""                                                   no registry Secret at all

  The fallback is built from bcceCommon.instanceBase, NOT from a bare .Release.Name
  (BCCE-6027, register defect S-20). Only the fallback moved: existingSecret is still
  returned verbatim, and secretName is still an exact override. See that helper for the
  cp-mode measurement.

  THE FIRST TIER IS THE POINT (BCCE-6027, audit A5). existingSecret was documented in
  values.yaml, declared in values.schema.json, and named by assertRemovedValues as THE way
  to point at your own registry Secret -- and read by nothing. This helper looked for it on
  the CHART tier, which BCCE-6009 had removed and which assertRemovedValues rejects, so the
  key could not be set anywhere it was read. Measured before the fix:
  `--set global.registryCredentials.existingSecret=SENT123` reached 0 objects in both
  modes, with create both false and true, via -f and --set alike.

  The `create` arms share bcceCommon.shouldCreateRegistrySecret with the umbrella's
  secret-registry.yaml, so the name this returns and the Secret that actually exists are
  decided by one expression. Without that, supplying existingSecret AND create=true would
  build a Secret nobody names while every pod referenced a different one.

  Returns "" when no registry Secret is in play; bcceCommon.mergedImagePullSecrets treats
  the empty string as "nothing to prepend".
*/ -}}
{{- define "bcceCommon.registrySecretName" -}}
{{- $reg := dig "registryCredentials" dict (.Values.global | default dict) | default dict -}}
{{- $existing := get $reg "existingSecret" | toString | trim -}}
{{- if $existing -}}
  {{- $existing -}}
{{- else if eq (include "bcceCommon.shouldCreateRegistrySecret" .) "true" -}}
  {{- get $reg "secretName" | toString | trim | default (printf "%s-registry-secret" (include "bcceCommon.instanceBase" .)) -}}
{{- end -}}
{{- end -}}

{{- define "bcceCommon.mergedImagePullSecrets" -}}
{{- /*
  Returns the merged imagePullSecrets list, with the instance's registry Secret prepended.
  - Prepends bcceCommon.registrySecretName, if there is one, when not already present
  - Then, in cp mode only, the CP-injected global.cp.containerRegistry.secret (BCCE-6322)
  - Merges with global.imagePullSecrets
  - Deduplicates entries to avoid duplicate secret references
  - Returns YAML-formatted list of {name: "<secret-name>"} objects

  The prepended name is whatever bcceCommon.registrySecretName resolves to -- the Secret
  the umbrella created, OR the one named by global.registryCredentials.existingSecret. It
  was called $createdSecretName, which was only ever true of the first case and read as a
  reason not to look for the second (BCCE-6027, audit A5).

  THE cp TIER (BCCE-6322). global.cp.containerRegistry.secret is the credential for the
  registry bcceCommon.effectiveImageRegistry resolves in that same mode -- registry and
  credential arrive together on one injected block, so reading one and not the other is
  what produced the third hand-rolled copy this ticket removes: the CP recipe carried
  `global.imagePullSecrets: [{name: "${DP_ID}"}]`, and on a live Data Plane that token is
  the SAME string (measured 2026-10-09 on acme01-db42fo4efm3c73aciuvg in dp2-my-ns:
  global.cp.dataplaneId == global.cp.containerRegistry.secret == db2rkkkefm3c73f0c7j0).

  ⚠ IT IS GATED ON installMode, AND IT IS APPENDED AFTER THE REGISTRY SECRET RATHER THAN
  BEFORE IT. The gate keeps standalone renders byte-identical, the same property
  bcceCommon.effectiveImageRegistry's gate buys. The ORDER is deliberate too: putting it
  first would re-order the list for any existing install that sets both, for no gain --
  the kubelet tries every entry, so position carries no meaning, and an unnecessary
  re-order is an unnecessary diff.

  ⚠ This also restores a tier that the 1.7.x chart line already had and trunk does not:
  bcce-1.7.16.tgz's bcceCommon.mergedImagePullSecrets reads
  global.cp.containerRegistry.secret directly (measured -- it renders
  `- name: db2rkkkefm3c73f0c7j0` with no global.imagePullSecrets supplied). The trunk
  rewrite dropped the arm, which is why the CP recipe had to hand-roll it.
*/ -}}
{{- $root := . -}}
{{- $global := dict -}}
{{- if $root.Values.global -}}
  {{- $global = $root.Values.global | default dict -}}
{{- end -}}
{{- $existingPS := $global.imagePullSecrets | default list -}}
{{- $registrySecretName := include "bcceCommon.registrySecretName" $root | trim -}}
{{- $secretNames := dict -}}
{{- $mergedList := list -}}

{{- /* Prepend the instance's registry secret, if there is one */ -}}
{{- if not (empty $registrySecretName) -}}
  {{- $mergedList = append $mergedList (dict "name" $registrySecretName) -}}
  {{- $secretNames = set $secretNames $registrySecretName true -}}
{{- end -}}

{{- /* BCCE-6322: the CP-injected registry credential, cp mode only */ -}}
{{- if eq (include "bcceCommon.installMode" $root) "cp" -}}
  {{- $cpSecret := (($global.cp | default dict).containerRegistry | default dict).secret | default "" | toString | trim -}}
  {{- if and (not (empty $cpSecret)) (not (hasKey $secretNames $cpSecret)) -}}
    {{- $mergedList = append $mergedList (dict "name" $cpSecret) -}}
    {{- $secretNames = set $secretNames $cpSecret true -}}
  {{- end -}}
{{- end -}}

{{- /* Add global.imagePullSecrets (skip duplicates) */ -}}
{{- range $i, $secret := $existingPS -}}
  {{- $secretName := "" -}}
  {{- if kindIs "map" $secret -}}
    {{- $secretName = $secret.name -}}
  {{- else -}}
    {{- $secretName = (printf "%v" $secret) -}}
  {{- end -}}
  {{- if and (not (empty $secretName)) (not (hasKey $secretNames $secretName)) -}}
    {{- $mergedList = append $mergedList (dict "name" $secretName) -}}
    {{- $secretNames = set $secretNames $secretName true -}}
  {{- end -}}
{{- end -}}

{{- /* NOTHING, not "[]", when there is nothing -- see bcceCommon.imagePullSecrets */ -}}
{{- if $mergedList -}}
{{- toYaml $mergedList -}}
{{- end -}}
{{- end -}}

{{- /*
  bcceCommon.objectLabels (BCCE-6250)
  THE metadata.labels of every object this chart renders: each subchart's own objects, the
  objects bcce-common builds on a subchart's behalf (web-UI Ingress, traefik Middlewares,
  fluent-bit ConfigMaps) and the umbrella's own, through bcce.labels. ONE dictionary,
  emitted once, sorted, every value quoted.

  WHAT GOES INTO THE DICTIONARY, in this order:
    1. THE STANDARD SET -- chart-owned, both install modes:
         helm.sh/chart                 <.Chart.Name>-<.Chart.Version>
         app.kubernetes.io/name        .Chart.Name (deliberately NOT nameOverride, see below)
         app.kubernetes.io/instance    global.instanceName, else the release name
                                       (bcceCommon.instanceBase -- the selector's value)
         app.kubernetes.io/version     .Chart.AppVersion, when the chart declares one
         app.kubernetes.io/managed-by  .Release.Service
         app.kubernetes.io/part-of     bcce
       plus bcce.tibco.com/instance when global.instanceName is set.
    2. THE THREE CP OBJECT KEYS -- chart-owned, and ONLY when global.installMode is cp:
         platform.tibco.com/workload-type, capability-instance-id, dataplane-id
       valued from global.cp.* with the same defaults bcceCommon.podLabels uses.
    3. PER-OBJECT EXTRAS from the call site -- chart-owned keys only SOME objects carry:
       app.kubernetes.io/component (bcce-is PVCs, the cms agent route, umbrella objects),
       platform.tibco.com/service-discoverable (the web-UI Ingress) and gs's
       app.kubernetes.io/instance-name. An extra may only ADD a key; one that names a key
       from 1 or 2 is a chart bug, and the render fails saying which.
    4. USER LABELS -- global.labels and the chart's own .Values.labels (<chart>.labels from
       the umbrella; for the umbrella's own objects, its top-level `labels`).

  PRECEDENCE. Chart-owned keys cannot be set from values at all: a user label may only ADD a
  key. One that names a chart-owned key -- anything in 1-3, any name in the $reserved list
  below, or any platform.tibco.com/* key -- FAILS THE RENDER, naming the key and the values
  path to remove it from (BCCE-6247). Between the two user tiers,
  chart-level labels win over global.labels on a shared key (BCCE-6249).
  That is the per-service-beats-global order this chart's schemas and values files document
  wherever they state one, and the order bcceCommon.mergeAnnotations below uses too. RESTART
  SURFACE: a key set at BOTH tiers changes value when that order changes, and the subcharts
  hash their labelled ConfigMaps/Secrets into checksum/* pod annotations, so a changed label
  rolls the pods of every subchart it is set on. Without a key at both tiers the order is
  invisible.

  WHY FAIL, AND WHY A STATIC RESERVED LIST. Dropping the user key instead would be silent
  twice over. An existing release that set one most likely got the USER value until now -- the
  user line came last, kubectl decodes a duplicate key last-wins (measured), and helm's own
  decode is expected to agree -- so a drop would flip it back to the chart value on upgrade
  with nothing said. And a drop is per OBJECT: a user app.kubernetes.io/component would land
  on every object that happens not to own one, and a user platform.tibco.com/* key on every
  standalone object (no CP key is emitted there) -- exactly the mode-dependent label surface
  this helper exists to remove. So the check reads a fixed list as well as this object's own
  keys, and refuses the same input in both install modes, on every object. The house precedent
  is bcce-is pvc.yaml, which already refuses a colliding per-store label by name (BCCE-6027
  D1.1). networking.platform.tibco.com/* is NOT reserved: it is a different prefix, and the
  chart emits it only on pod templates.

  WHY ONE DICTIONARY. The standard set used to have ten producers -- an inline block in four
  subcharts' <chart>.labels, a toYaml block in the umbrella, literal appends after the include
  at five call sites, and NOTHING AT ALL in bcce-as, bcce-cas, bcce-pmp and fsrest. So four
  of the eight subcharts carried no app.kubernetes.io/instance, and
  `-l app.kubernetes.io/instance=<x>` found only part of an install (BCCE-6250); and any user
  key matching one of those literal lines was emitted twice -- a duplicate map key that helm,
  helm lint and kubectl all accept and every strict parser rejects (BCCE-6247). A dictionary
  cannot hold a key twice, so neither defect can come back from here.

  WHY global.installMode AND NOT global.cp PRESENCE. The CP keys used to switch on whether
  global.cp EXISTED, while every CP-only object (Ingress, no RBAC) switches on installMode:
  two switches for one question, and a stray global.cp value in a standalone install put CP
  identity on every object and every pod. installMode is now the one switch, tested the way
  the rest of this file tests it. It cannot fabricate a CP identity: a cp render with no
  global.cp renders no workload at all -- every subchart refuses it (e.g. the cms agent
  route's BCCE-6226 `required`), so the defaults below are reached only on a degenerate
  umbrella-only render that the CP never produces.

  BCCE-5565, unchanged in substance. app.kubernetes.io/name (= the chart name, which is why
  nameOverride does not move it) is what the DP monitor matches against package.json
  services[].name: stable and instance-independent, so multi-instance safe. The
  platform.tibco.com/* keys mark the workload monitorable and scope it to this capability
  instance and dataplane. workload-type honours global.cp.workloadType exactly as
  bcceCommon.podLabels does (BCCE-5565 hardcoded it and BCCE-5765 later made only the pod copy
  overridable), so a workload object and its own pods can never report two different
  workload-types to CP o11y. capability-instance-id falls back to the release name, also as
  podLabels does; bcceCommon.instanceIdentityEnv deliberately does NOT -- see its DELIBERATE
  DIVERGENCE note before "harmonising" the two.

  SELECTOR-SAFE. No selector reads this helper: Deployment spec.selector.matchLabels, Service
  spec.selector and the bcce-ps/fsrest podAffinity terms come from <chart>.selectorLabels or a
  literal, and Deployment pod templates carry <chart>.selectorLabels plus bcceCommon.podLabels.
  Nothing emitted here can reach an immutable field or a pod.

  TWO CALL FORMS: a chart context, or (dict "context" <chart context> "extra" (dict ...)).
  The helper tells them apart by the "context" key, so a <chart>.labels wrapper hands its
  argument straight through and both forms work through it -- except bcce-gs.labels, which
  reads .Values itself to build its instance-name extra and so takes a chart context only.

  SHAPE: one LEADING newline, no trailing one. Callers splice it under an existing `labels:`
  key with `| nindent N`, and fromYaml parses it as-is (bcce-is pvc.yaml reads the key set
  that way). Labels are never empty, so no call site needs a `with`.

  EVERY VALUE IS QUOTED. An all-digit global.instanceName is schema-legal, and an unquoted
  numeric label value decodes as a number, which kubectl and the API server reject. (The
  selectors still emit it unquoted; they are deliberately untouched here.)

  The emit loop at the bottom is matched WHOLE-LINE by mutations/duplicate-name-label, the
  negative control for G8 -- keep that line exactly as it is.
*/ -}}
{{- define "bcceCommon.objectLabels" -}}
{{- $ctx := . -}}
{{- $extra := dict -}}
{{- if hasKey . "context" -}}
  {{- $ctx = .context -}}
  {{- $extra = .extra | default dict -}}
{{- end -}}
{{- $global := $ctx.Values.global | default dict -}}
{{- $own := dict
      "helm.sh/chart" (printf "%s-%s" $ctx.Chart.Name $ctx.Chart.Version | replace "+" "_" | trunc 63 | trimSuffix "-")
      "app.kubernetes.io/name" $ctx.Chart.Name
      "app.kubernetes.io/instance" (include "bcceCommon.instanceBase" $ctx)
      "app.kubernetes.io/managed-by" $ctx.Release.Service
      "app.kubernetes.io/part-of" "bcce" -}}
{{- with $ctx.Chart.AppVersion -}}{{- $_ := set $own "app.kubernetes.io/version" . -}}{{- end -}}
{{- with $global.instanceName -}}{{- $_ := set $own "bcce.tibco.com/instance" . -}}{{- end -}}
{{- if eq (include "bcceCommon.installMode" $ctx) "cp" -}}
  {{- $cp := $global.cp | default dict -}}
  {{- $_ := set $own "platform.tibco.com/workload-type" ($cp.workloadType | default "capability-service") -}}
  {{- $_ := set $own "platform.tibco.com/capability-instance-id" ($cp.instanceId | default $ctx.Release.Name) -}}
  {{- $_ := set $own "platform.tibco.com/dataplane-id" ($cp.dataplaneId | default "") -}}
{{- end -}}
{{- range $k, $v := $extra -}}
  {{- if hasKey $own $k -}}
    {{- fail (printf "BCCE internal (BCCE-6250): bcceCommon.objectLabels was handed extra label %q, which is already a standard or CP label. Extras may only ADD keys." $k) -}}
  {{- end -}}
  {{- $_ := set $own $k $v -}}
{{- end -}}
{{- $g := $global.labels | default dict -}}
{{- $l := $ctx.Values.labels | default dict -}}
{{- $reserved := list "helm.sh/chart" "app.kubernetes.io/name" "app.kubernetes.io/instance" "app.kubernetes.io/version" "app.kubernetes.io/managed-by" "app.kubernetes.io/part-of" "app.kubernetes.io/component" "app.kubernetes.io/instance-name" "bcce.tibco.com/instance" -}}
{{- $chartSrc := ternary "labels" (printf "%s.labels" $ctx.Chart.Name) (eq $ctx.Chart.Name "bcce") -}}
{{- range $src, $user := dict "global.labels" $g $chartSrc $l -}}
  {{- range $k, $_ := $user -}}
    {{- if or (hasKey $own $k) (has $k $reserved) (hasPrefix "platform.tibco.com/" $k) -}}
      {{- fail (printf "BCCE (BCCE-6247): %s sets the label %q, which this chart owns. Chart-owned labels -- helm.sh/chart, app.kubernetes.io/{name,instance,version,managed-by,part-of,component,instance-name}, bcce.tibco.com/instance and every platform.tibco.com/* key -- cannot be overridden: %s may only ADD new keys. Remove %q from %s." $src $k $src $k $src) -}}
    {{- end -}}
  {{- end -}}
{{- end -}}
{{- $m := merge $own $l $g -}}
{{- range $key, $value := $m }}
{{ $key }}: {{ $value | quote }}
{{- end -}}
{{- end -}}

{{- /*
  bcceCommon.podLabels (BCCE-5765, BCCE-6250)
  POD-TEMPLATE labels for TIBCO Platform o11y discovery. Health (CP Monitoring
  Service), resource metrics (DP o11y k8s-metrics collector) and pod logs all read
  these off the POD, not Deployment/Service metadata (which is what objectLabels
  covers). Include on spec.template.metadata.labels; leave spec.selector.matchLabels
  untouched — pod labels are a valid superset of the immutable selector. Since
  BCCE-5670 every subchart's selector is <chart>.selectorLabels, so these sit
  alongside it in the pod template and are never part of the selector.
  Emitted only when global.installMode = cp; global.cp.* supplies the values. The
  same switch as objectLabels' three CP object keys (BCCE-6250): before, both gated
  on global.cp merely EXISTING, so a stray global.cp value on a standalone install
  stamped CP identity on every pod. Standalone product installs stay clean.
    identity (8): app-id, app-type, app-name, app-version, dataplane-id,
                  workload-type, capability-instance-id, tags
    resource (4): app.resources.{limits,requests}.{cpu,memory} — the collector
                  COMPUTES the *_limit/request_utilization_ratio gauges from these.
  app-type / workload-type are value-overridable (global.cp.appType /
  global.cp.workloadType) so a POC can masquerade as an allow-listed app-type
  (e.g. flogo) without a chart change, until the o11y collector learns "bcce".

  CONSTRAINT — these are label VALUES. Every value must match
  [a-zA-Z0-9]([-_.a-zA-Z0-9]*[a-zA-Z0-9])? (<=63 chars); empty is allowed, commas and
  spaces are NOT. Values are passed through verbatim and deliberately NOT sanitised —
  they are identity read by an external system, so rewriting one would publish a false
  identity (same reason dataplane-id is never fabricated).
  The five global.cp.* fields are schema-validated at template time (pattern +
  maxLength in the umbrella values.schema.json), so a bad instanceId/dataplaneId/
  appType/workloadType/tags fails `helm template` and never reaches a cluster.
  TWO paths remain unvalidated by that schema and fail at admission instead:
    - app-version, which is the tag bcceCommon.imageTag resolved (image.tag, else
      global.imageTag; BCCE-6027 removed the .Chart.AppVersion fallback, so this can
      no longer publish a chart version as though it were a build). Sharing that one
      resolver is the point: the label and the image reference cannot disagree. The catch is
      that DOCKER TAG AND LABEL-VALUE GRAMMARS DIFFER, and Docker's is looser:
      [a-zA-Z0-9_][a-zA-Z0-9._-]{0,127} allows 128 chars and permits a leading "_"
      or a trailing "_", "." or "-", every one of which is an illegal label value.
      (Leading "-" and "." cannot arise — Docker forbids them in first position.)
      All five cases verified rejected by a 1.36 API server. The length one is the
      realistic one: a CI tag of branch+timestamp+sha clears 63 characters easily
      and pulls fine — then rejects every Deployment in cp mode.
      Deliberately NOT schema-constrained: it only bites in cp mode (standalone
      emits no app-version), JSON Schema cannot be conditional on mode, and
      constraining it unconditionally would reject tags that are legal and harmless
      in the mode most installs run. A CP-MODE PRECONDITION instead: in cp mode
      image.tag must ALSO satisfy the label-value grammar — <=63 chars, no leading
      or trailing "_", "-" or ".". Owned by the CP recipe (BCCE-5973), which is
      what sets the tag for CP.
    - resources.limits/requests, which are chart values with no pattern.
  Both fail closed and loudly at admission rather than deploying something wrong.
*/ -}}
{{- define "bcceCommon.podLabels" -}}
{{- if eq (include "bcceCommon.installMode" .) "cp" -}}
{{- $g := .Values.global | default dict -}}
{{- $cp := $g.cp | default dict -}}
{{- $ver := include "bcceCommon.imageTag" . -}}
{{- $res := .Values.resources | default dict -}}
{{- $lim := $res.limits | default dict -}}
{{- $req := $res.requests | default dict -}}
platform.tibco.com/app-id: {{ include "bcceCommon.fullname" . | quote }}
platform.tibco.com/app-type: {{ $cp.appType | default "bcce" | quote }}
platform.tibco.com/app-name: {{ include "bcceCommon.fullname" . | quote }}
platform.tibco.com/app-version: {{ $ver | quote }}
platform.tibco.com/dataplane-id: {{ $cp.dataplaneId | default "" | quote }}
platform.tibco.com/workload-type: {{ $cp.workloadType | default "capability-service" | quote }}
platform.tibco.com/capability-instance-id: {{ $cp.instanceId | default .Release.Name | quote }}
platform.tibco.com/tags: {{ $cp.tags | default "" | quote }}
platform.tibco.com/app.resources.limits.cpu: {{ $lim.cpu | default "" | quote }}
platform.tibco.com/app.resources.limits.memory: {{ $lim.memory | default "" | quote }}
platform.tibco.com/app.resources.requests.cpu: {{ $req.cpu | default "" | quote }}
platform.tibco.com/app.resources.requests.memory: {{ $req.memory | default "" | quote }}
{{- end -}}
{{- end -}}

{{- /*
  bcceCommon.instanceIdentityEnv (BCCE-5697)

  The tier-1 identity block: who am I, where am I running, and which install mode
  am I in. Emitted as BARE env-list entries — no `env:` header. THE CALLER SUPPLIES
  THE KEY, the same convention as bcceCommon.mergeAnnotations below:

      env:
        - name: SOMETHING_ELSE
          value: "x"
        {{`{{- include "<THE NAME OF THIS HELPER>" . | nindent 8 }}`}}

  ⚠ THE NAME IS A PLACEHOLDER IN THAT EXAMPLE ON PURPOSE — DO NOT SPELL IT OUT.
  G1's reference scan is a plain text grep for
  `(include|template)[[:space:]]+"bcceCommon\.[^"]+"` over every file inside a
  templates/ tree, and it cannot tell a comment from a call site. (Guard g1's own
  REFERENCED block records walking into exactly this once before: it read a
  sentence ABOUT a symbol as evidence of its presence.) Spelling the real name
  here makes this define read as ALREADY REFERENCED while it still has zero call
  sites — measured, it moved G1's referenced count 103 -> 104 on its own. The cost
  is not cosmetic: W5 is this helper's first real consumer, and if the comment
  already supplies the reference then NREF does not move when W5 lands, so the
  suite cannot tell "W5 wired it up" from "W5 forgot to".

  THE SAME SEVEN KEYS IN BOTH MODES. The CP-only pair is rendered present-but-EMPTY
  on standalone rather than omitted, so application code branches on whether a
  variable is SET, never on whether it EXISTS. Those are different questions in
  every language that reads an environment, and only the first one is stable here.

  SHAPE: no leading and no trailing newline, matching bcceCommon.podLabels
  above. Do not copy the mergeAnnotations / renderEnvWithJavaTZ shape, which emits
  a LEADING newline — spliced with nindent that becomes a stray whitespace-only
  line at every call site.

  NIL-SAFETY — the `dig` is a NODE-level read and it must stay that way. It is
  reading a key the standalone install does not set at all, so all five shapes are
  reachable: global.cp populated, cp empty, cp explicitly null, cp absent, and
  global itself null. Both of the obvious alternatives are measured FATAL, each on
  a different shape, which is why neither is used here:

    .Values.global.cp.instanceId            cp ABSENT ->
        "nil pointer evaluating interface {}.instanceId"
    dig "cp" "instanceId" "" $global        cp explicitly NULL ->
        "error calling dig: interface conversion: interface {} is nil,
         not map[string]interface {}"   (dig walks INTO the nil node)

  The node-level form below survives all five on its own — measured, it returns the
  DEFAULT rather than nil when the node is null, so the field read is safe. The
  trailing `| default dict` is therefore belt-and-braces, not load-bearing; it is
  kept so the empty-dict invariant is stated at the site rather than depending on
  a sprig implementation detail. Do not "simplify" this into either form above.

  ⚠ DELIBERATE DIVERGENCE FROM podLabels AND objectLabels — do not "harmonise" these
  without a decision recorded on the ticket. Both label helpers resolve the same
  global.cp.instanceId with a `.Release.Name` FALLBACK; this block defaults it to
  EMPTY. So in a cp install where the orchestrator sets global.cp but omits
  instanceId, the pod and object LABELS read the release name while
  BCCE_CP_INSTANCE_ID reads "". That is intentional: a label is telemetry and a plausible value costs
  nothing, but this block is read by code that acts on it, and a fabricated
  identity is worse than an absent one. Design §4.4, never-fabricate-an-identity.
*/ -}}
{{- define "bcceCommon.instanceIdentityEnv" -}}
{{- $cp := dig "cp" dict (.Values.global | default dict) | default dict -}}
- name: BCCE_INSTANCE_NAME
  value: {{ include "bcceCommon.instanceBase" . | quote }}
- name: BCCE_RELEASE_NAME
  value: {{ .Release.Name | quote }}
- name: BCCE_NAMESPACE
  valueFrom:
    fieldRef:
      fieldPath: metadata.namespace
- name: BCCE_POD_NAME
  valueFrom:
    fieldRef:
      fieldPath: metadata.name
- name: BCCE_INSTALL_MODE
  value: {{ include "bcceCommon.installMode" . | quote }}
- name: BCCE_CP_INSTANCE_ID
  value: {{ $cp.instanceId | default "" | quote }}
- name: BCCE_CP_DATAPLANE_ID
  value: {{ $cp.dataplaneId | default "" | quote }}
{{- end -}}

{{- /*
  bcceCommon.mergeAnnotations
  Merges global.annotations with a chart's own .Values.annotations (chart wins) and
  returns BARE `key: value` PAIRS — no `annotations:` header. THE CALLER SUPPLIES THE KEY.
  That is deliberate, because the two call sites need different things, and a helper that
  emitted the header could only ever serve one of them:

    1. THE KEY DOES NOT EXIST YET (object metadata, PVC metadata) — wrap in `with`, so the
       key appears only when there is something to put under it:
           {{- with (include "bcceCommon.mergeAnnotations" .) }}
           annotations:
             {{- . | nindent 4 }}
           {{- end }}
    2. THE KEY ALREADY EXISTS (pod templates, which always carry checksum/* annotations) —
       append underneath it, indented to match:
           annotations:
             checksum/config: {{ include "<chart>.checksumConfig" . }}
             {{- include "bcceCommon.mergeAnnotations" . | nindent 8 }}

  `with` IS NOT OPTIONAL IN CASE 1, because annotations are legitimately empty — both
  sources default to `{}` and that is the shipped default. Splice unconditionally there
  and a NON-empty merge puts the pairs where no `annotations:` key exists, so they land as
  siblings of `labels:` under `metadata:` and become illegal `metadata.<key>` fields. That
  fails at ADMISSION, not at render: `helm template` and `helm lint` both pass, then
  `helm install` aborts with BadRequest and installs nothing. BCCE-6027 found exactly that
  latent in bcce-as, bcce-cas, bcce-pmp and fsrest — invisible only because nobody had set
  global.annotations yet. (An EMPTY merge at such a site is harmless by comparison: it
  emits a stray indent-only line, which is legal YAML. Measured: removing those is the
  entire byte-level delta this fix makes to the default render.)

  Case 2 sites write `annotations:` unconditionally, so at the shipped default they render
  the key with nothing under it. That is `annotations: null`, which IS valid — verified
  with `kubeconform -strict` against the cp render's PVCs (72/72 valid). Untidy, not a bug;
  do not "tidy" it into a `with` without checking the checksum entries above it still land.

  Do NOT "fix" this by making the define emit its own `annotations:` header — that would
  nest a second one inside the first at every case-2 site, breaking the six that are right
  to repair the four that were wrong.

  WHY objectLabels ABOVE NEVER HITS THIS: labels are never empty. It always emits the
  chart-owned standard set (plus the three platform.tibco.com/* keys in cp mode), so its
  callers can emit `labels:` unconditionally and never need a `with`. Annotations have no
  such floor, which is the whole of the difference.

  CHART WINS, AND THE MERGE DESTINATION IS A FRESH dict (BCCE-6249). sprig `merge` keeps the
  DESTINATION's value on a shared key, so the chart's own map goes first among the sources
  and an empty dict is the destination. Merging INTO .Values.annotations (or, as this helper
  once did, into .Values.global.annotations) mutates a values map that every later caller
  reads; the fresh dict mutates nothing. RESTART SURFACE: bcce-is and bcce-ps splice this
  onto their POD TEMPLATES, so on those two a key set at both tiers is a pod-template change
  and rolls the pods whenever the winning tier's value changes; everywhere else it lands on
  object metadata (Deployments, the bcce-is PVCs) and restarts nothing.
*/ -}}
{{- define "bcceCommon.mergeAnnotations" -}}
{{- $g := dict -}}
{{- if .Values.global -}}
  {{- $g = .Values.global.annotations | default dict -}}
{{- end -}}
{{- $l := .Values.annotations | default dict -}}
{{- $m := merge (dict) $l $g -}}
{{- range $key, $value := $m }}
{{ $key }}: {{ $value | quote }}
{{- end -}}
{{- end -}}

{{- /*
  bcceCommon.restartAnnotation (BCCE-5717)

  The day-2 RESTART nonce. Emits a single BARE `key: value` pair — no `annotations:`
  header — from the per-subchart scalar .Values.restartedAt. THE CALLER SUPPLIES THE
  KEY, same convention as mergeAnnotations above:

      annotations:
        checksum/config: {{`{{ include "<chart>.checksumConfig" . }}`}}
        {{`{{- with (include "<THE NAME OF THIS HELPER>" .) }}{{- . | nindent 8 }}{{- end }}`}}

  ⚠ THE NAME IS A PLACEHOLDER IN THAT EXAMPLE ON PURPOSE — DO NOT SPELL IT OUT. G1's
  reference scan is a plain text grep over every file inside a templates/ tree and
  cannot tell a comment from a call site; the instanceIdentityEnv docstring above
  records this costing a measured false +1. The same trap applies here.

  WHAT IT IS FOR. A helm upgrade rolls pods only when the POD TEMPLATE changes. Every
  pod template here carries chart-computed checksum/* annotations, so a config change
  already rolls pods as a side effect — but a pure restart renders an identical
  template, helm no-ops, and NOTHING HAPPENS while the caller sees success. This is
  the nonce that can be changed on purpose. It configures nothing; the webserver's
  applyRestart stamps it with an RFC-3339 timestamp strictly greater than the one
  already stored.

  ⚠ POD TEMPLATE ONLY. Five of the eight charts also carry an OBJECT-metadata
  annotations block. An annotation there does not change the pod template and
  therefore does not roll pods — it renders clean, installs clean, and silently never
  restarts anything. Design §3.4 enumerates the eight insertion points for review.

  ⚠ PER-SUBCHART, NOT global. A global nonce would restart all eight services at once,
  which is the opposite of the per-component requirement this helper exists to serve.

  `| quote` IS MANDATORY — MEASURED, with its control. Rendering the same stamp quoted
  and unquoted side by side and parsing the result: quoted yields type=str, unquoted
  yields a YAML 1.1 TIMESTAMP (datetime). Annotation values must be strings, so the
  unquoted form is rejected at ADMISSION — tens of seconds downstream of the click,
  not at render where the caller could read it.

  SHAPE: no leading and no trailing newline, matching bcceCommon.podLabels. Do
  not copy the mergeAnnotations / renderEnvWithJavaTZ shape, which emits a LEADING
  newline — spliced with nindent that becomes a stray whitespace-only line at every
  call site. The `with` wrapper at the call site and the trailing dash on the `if`
  here are BOTH required: measured, the wrapper alone still leaves a stray
  indent-only line whenever the value IS set.
*/ -}}
{{- define "bcceCommon.restartAnnotation" -}}
{{- $v := .Values.restartedAt | default "" -}}
{{- if $v -}}
bcce.tibco.com/restarted-at: {{ $v | quote }}
{{- end -}}
{{- end -}}

{{- define "bcceCommon.helperUtilityImage" -}}
{{- $root := . -}}
{{- /* Check chart-level helperImages first (chart > global > default) */ -}}
{{- $chartHelper := $root.Values.helperImages | default dict -}}
{{- $chartUtility := $chartHelper.helperUtility | default dict -}}
{{- if or $chartUtility.registry $chartUtility.repository $chartUtility.tag -}}
{{- /* Chart-level helperImages found - use them */ -}}
{{- $registry := $chartUtility.registry | default "" -}}
{{- $repository := $chartUtility.repository | default "" -}}
{{- $tag := $chartUtility.tag | default "" -}}
{{- if $registry -}}
{{- printf "%s/%s:%s" $registry $repository $tag -}}
{{- else -}}
{{- /* Registry not set at chart level — fall back to the one registry resolver
       (BCCE-6322: global.imageRegistry > cp-injected global.cp.containerRegistry > "") */ -}}
{{- $globalRegistry := include "bcceCommon.effectiveImageRegistry" $root -}}
{{- if $globalRegistry -}}
{{- printf "%s/%s:%s" $globalRegistry $repository $tag -}}
{{- else -}}
{{- printf "%s:%s" $repository $tag -}}
{{- end -}}
{{- end -}}
{{- else -}}
{{- /* Fall back to global helperImages */ -}}
{{- $global := dict -}}
{{- if $root.Values.global -}}
  {{- $global = $root.Values.global | default dict -}}
{{- end -}}
{{- $helperImages := $global.helperImages | default dict -}}
{{- $helperUtility := $helperImages.helperUtility | default dict -}}
{{- /* BCCE-5919: fall back to global.imageRegistry. This branch used to `default ""`
       because global.helperImages.helperUtility.registry was a YAML ALIAS of
       global.imageRegistry — which resolves at parse time, so it was permanently the
       empty string the file shipped and no -f/--set could move it. The init container
       then rendered bare (bcce-helper-utility:1.8.0 -> Docker Hub) while the service
       images carried the operator's registry: a half-qualified render that installs
       clean and ImagePullBackOffs every init container. The alias is gone; this is
       the real fallback, matching the standard path in bcceCommon.resolveImage.
       BCCE-6322: both now go through bcceCommon.effectiveImageRegistry, so the CP's
       injected registry reaches the init containers and the service containers by the
       SAME expression -- which is the property BCCE-5919 lost by having two. */ -}}
{{- $registry := $helperUtility.registry | default (include "bcceCommon.effectiveImageRegistry" $root) | default "" -}}
{{- $repository := $helperUtility.repository | default "" -}}
{{- $tag := $helperUtility.tag | default "" -}}
{{- if or $repository $tag -}}
{{- /* Global helperImages are configured */ -}}
{{- if $registry -}}
{{- printf "%s/%s:%s" $registry $repository $tag -}}
{{- else -}}
{{- printf "%s:%s" $repository $tag -}}
{{- end -}}
{{- else -}}
{{- /* Use default - busybox:1.35 */ -}}
{{- printf "busybox:1.35" -}}
{{- end -}}
{{- end -}}
{{- end -}}

{{- /*
  bcceCommon.imagePullPolicy  (BCCE-6027, audit A6/A20/A21/A22)

  THE ONE pull-policy resolver. Precedence: local > global.imagePullPolicy > "IfNotPresent".

  WHY IT EXISTS. Before this there was no resolver at all -- four mechanisms and nine
  hand-rolled copies of the rule, and global.imagePullPolicy reached 0 of the 11 init
  containers. Measured, not read: `--set global.imagePullPolicy=Never` rendered 8 Never
  (main containers), 7 Always (hardcoded in bcce-as/cas/cms/is/pmp) and 4 IfNotPresent
  (bcce-ps read the helper tier with no global fallback; fsrest read a chart-level key).
  The comment on global.imagePullPolicy in values.yaml said the value was authoritative;
  it was authoritative for main containers only. An air-gapped or kind install with
  side-loaded images sets Never, and every init container still tries to pull, so the pod
  never reaches the main container the operator did configure correctly.

  WHAT `local` IS, AND WHAT IT IS NOT. It is the ONE legitimate narrower tier for the
  call site, passed in by the caller -- the helper-utility tier below, or a
  protocols[]/supplements[] entry's own pullPolicy. It is NOT a per-service tier:
  chart-level `image.pullPolicy` is hard-rejected by bcceCommon.assertRemovedValues
  (BCCE-6009), because pull policy is a property of the environment, not of one service.
  That is also why the eight main-container call sites pass no local at all, rather than
  keeping the `.Values.image.pullPolicy | default ...` term they used to lead with: the
  guard rejects that key before this helper is ever reached, so the term was dead.

  Parameters: dict "ctx" <chart context> ["local" <string>]
  Returns: Always | IfNotPresent | Never
*/ -}}
{{- define "bcceCommon.imagePullPolicy" -}}
{{- $global := .ctx.Values.global | default dict -}}
{{- .local | default $global.imagePullPolicy | default "IfNotPresent" -}}
{{- end -}}

{{- /*
  bcceCommon.helperUtilityPullPolicy  (BCCE-6027, audit A6/A20/A22)

  The pull policy for the shared helper-utility image, to be called at every site that
  calls bcceCommon.helperUtilityImage -- all eleven init containers in the chart run that
  one image, so the two helpers are a pair and should move together.

  Precedence: global.helperImages.helperUtility.pullPolicy > global.imagePullPolicy >
  "IfNotPresent". The helper tier is kept because the helper utility is the one image an
  operator may legitimately want to pull differently from the services (it is versioned
  and published separately), but it is GLOBAL-only: unlike helperUtilityImage there is no
  chart tier here, matching the note in bcce-ps/values.yaml that the init containers take
  their pull policy from global.helperImages.helperUtility.pullPolicy.

  A20: that key was declared in values.schema.json with an enum and a default but was
  absent from values.yaml and read by bcce-ps alone -- 2 of 11 init containers. It is
  declared in values.yaml and read everywhere as of this commit.

  Parameters: chart context (.)
*/ -}}
{{- define "bcceCommon.helperUtilityPullPolicy" -}}
{{- $global := .Values.global | default dict -}}
{{- $helperUtility := ($global.helperImages | default dict).helperUtility | default dict -}}
{{- include "bcceCommon.imagePullPolicy" (dict "ctx" . "local" ($helperUtility.pullPolicy | default "")) -}}
{{- end -}}

{{- define "bcceCommon.externalHost" -}}
{{- $root := . -}}
{{- $service := $root.Values.service | default dict -}}
{{- $externalAccess := $service.externalAccess | default dict -}}
{{- $chartHost := $externalAccess.host | default "" -}}
{{- if $chartHost -}}
{{- $chartHost -}}
{{- else -}}
{{- $globalHost := "" -}}
{{- if $root.Values.global -}}
  {{- $globalHost = $root.Values.global.externalHost | default "" -}}
{{- end -}}
{{- $globalHost -}}
{{- end -}}
{{- end -}}

{{- define "bcceCommon.externalAccessEnabled" -}}
{{- $root := . -}}
{{- $service := $root.Values.service | default dict -}}
{{- $externalAccess := $service.externalAccess | default dict -}}
{{- $externalAccess.enabled | default false -}}
{{- end -}}

{{- /*
  bcceCommon.licenseFileEnabled

  THE single predicate for "a file-type license Secret exists AND is mounted".

      global.license.enabled  AND  global.license.type == "file"  AND  global.license.filePath

  WHY ONE PREDICATE AND NOT TWO EXPRESSIONS. The producer (the umbrella's
  secret-license.yaml) and the consumer (bcce-is's deployment.yaml) used to gate on
  DIFFERENT conditions - the producer on enabled+type+filePath, the consumer on type alone.
  Two of the four reachable combinations therefore disagreed: setting
  global.license.enabled=false, or clearing global.license.filePath, deleted the Secret
  while leaving the pod's volume still referencing it. Render and install both succeed;
  bcce-is then never starts, stuck in ContainerCreating on FailedMount. Both sides now call
  this helper, so the two cannot drift apart again.

  Returns the STRING "true" or "false", matching bcceCommon.isGlobalLicenseEnabled.
  Compare it with eq - a bare `if` on the output is always truthy, because "false" is a
  non-empty string.
*/ -}}
{{- define "bcceCommon.licenseFileEnabled" -}}
{{- $root := . -}}
{{- $globalLicense := dict -}}
{{- if $root.Values.global -}}
  {{- $globalLicense = $root.Values.global.license | default dict -}}
{{- end -}}
{{- if and $globalLicense.enabled (eq ($globalLicense.type | default "") "file") $globalLicense.filePath -}}
true
{{- else -}}
false
{{- end -}}
{{- end -}}

{{- /*
  bcceCommon.dataPlaneLicenseEnabled -- guard for the CP Data-Plane-shared license fallback
  (BCCE-6103).

  THE GAP THIS CLOSES. Until now `global.license.enabled: true` shipped as the chart DEFAULT
  with `filePath: "config/license.bin"` -- a path never actually bundled (that directory is
  gitignored). bcceCommon.licenseFileEnabled was therefore true out of the box, and
  secret-license.yaml's `.Files.Get` on that path came back empty, so EVERY unconfigured
  install created a real, populated-looking Secret whose content was nothing.
  bcce-is/fsrest mounted it, found no valid license, and hard-failed
  ("does not have entitlement", engine shutdown) -- with no render-time signal at all, since
  the render succeeded.

  THE FIX HAS TWO HALVES. (1) global.license.enabled now defaults to false (see values.yaml),
  so an unconfigured install creates no Secret and claims nothing -- see
  bcceCommon.licenseFileEnabled above, unchanged, now simply false by default. (2) THIS
  predicate adds the half EMS already has (msg-ems-tp/templates/ems.stateful.yaml): a
  DP-shared license Secret (cp-license-file-secret, written by every DP's tp-dp-license-file
  capability whenever an operator uploads a license at the Data Plane level) that an instance
  falls back to when it has no license of its own configured.

  PRECEDENCE (explicit wins, as everywhere else in this chart): an explicit type=url license
  wins; an explicit type=file license (bcceCommon.licenseFileEnabled) wins; only then does the
  DP-shared fallback apply, and only when global.license.useDataPlaneLicense (default true)
  has not been explicitly turned off. global.license.enabled=false is a HARD "no license at
  all" and skips this too, matching "explicit wins" -- an operator who disabled licensing
  should not be surprised by a DP-wide Secret reappearing underneath them.

  WHY NOT bcceCommon.licenseFileEnabled ITSELF. That predicate's producer/consumer contract
  (the long comment above) is specifically about the chart's OWN Secret; folding the DP-shared
  case into it would make "true" ambiguous between two different Secret names. Kept separate,
  mirroring how EMS's own activationSecret/activationSecretKey stay independent of its other
  license inputs.
*/ -}}
{{- define "bcceCommon.dataPlaneLicenseEnabled" -}}
{{- $root := . -}}
{{- $globalLicense := dict -}}
{{- if $root.Values.global -}}
  {{- $globalLicense = $root.Values.global.license | default dict -}}
{{- end -}}
{{- $useDPLicense := true -}}
{{- if and (not (kindIs "invalid" $globalLicense.useDataPlaneLicense)) (ne ($globalLicense.useDataPlaneLicense | toString) "") -}}
  {{- $useDPLicense = $globalLicense.useDataPlaneLicense -}}
{{- end -}}
{{- $ownUrlEnabled := and $globalLicense.enabled (eq ($globalLicense.type | default "") "url") -}}
{{- if and $useDPLicense (ne (include "bcceCommon.licenseFileEnabled" $root) "true") (not $ownUrlEnabled) -}}
true
{{- else -}}
false
{{- end -}}
{{- end -}}

{{- /*
  bcceCommon.licenseSecretName -- the name of the license Secret to mount, if any.

      bcceCommon.licenseFileEnabled       > "bcce-license", prefixed with bcceCommon.instanceBase
      bcceCommon.dataPlaneLicenseEnabled  > global.license.dataPlaneSecretName, default
                                             "cp-license-file-secret" (EMS's own default -- see
                                             bcceCommon.dataPlaneLicenseEnabled)
      neither                             > "" (type=url or licensing disabled: no Secret at all)

  The instance-name prefix was a bare .Release.Name until BCCE-6027 (register defect S-20),
  which left the licence Secret as the one object in a cp-mode instance that did not carry the
  instance name -- t-bcce-license alongside eight test15-bcce-* Deployments. See
  bcceCommon.instanceBase. The DP-shared Secret is NOT prefixed -- it is a fixed, cluster-wide
  name every namespace on the DP already carries, not one this release creates.

  Global-only, like the rest of the license surface (BCCE-6027). The chart-level
  `.Values.license.secretName` term this used to try first was removed with the chart tier:
  the producer and the consumer must agree on the NAME as well as on the existence, and a
  per-chart override of a shared object's name could only ever make them disagree.

  ONE DOCUMENTED RESIDUAL GAP (BCCE-6103). This helper decides "own file" vs "DP-shared" from
  VALUES alone (bcceCommon.licenseFileEnabled), because whether the bundled file actually
  resolves can only be answered by `.Files.Get` -- and `.Files` is scoped to whichever chart
  calls it, with no cross-chart access, so a subchart consumer can never ask the umbrella "did
  your Files.Get succeed". Helm has no cross-template signalling to close that gap. So: an
  operator who explicitly sets enabled=true, type=file, filePath to a real value, but never
  actually bundles/`--set-file`s real content, gets NO Secret (secret-license.yaml, fixed) but
  STILL gets routed to the (now-empty) own name here rather than falling through to the
  DP-shared one -- `optional: true` on the consumer mount keeps this from crashing the pod, but
  it does not activate. This is narrower than the bug this story fixes: it requires an operator
  to explicitly misconfigure file mode, not the unconfigured default. Recorded as a known gap,
  not silently accepted -- an operator in that state should either fix filePath, or clear
  enabled/type so bcceCommon.licenseFileEnabled goes false and the (already-on-by-default)
  DP-shared fallback applies on its own.
*/ -}}
{{- define "bcceCommon.licenseSecretName" -}}
{{- $root := . -}}
{{- $globalLicense := dict -}}
{{- if $root.Values.global -}}
  {{- $globalLicense = $root.Values.global.license | default dict -}}
{{- end -}}
{{- if eq (include "bcceCommon.licenseFileEnabled" $root) "true" -}}
{{- $secretName := $globalLicense.secretName | default "bcce-license" -}}
{{- printf "%s-%s" (include "bcceCommon.instanceBase" $root) $secretName -}}
{{- else if eq (include "bcceCommon.dataPlaneLicenseEnabled" $root) "true" -}}
{{- $globalLicense.dataPlaneSecretName | default "cp-license-file-secret" -}}
{{- end -}}
{{- end -}}

{{- /*
  bcceCommon.licenseSecretKey -- the key inside bcceCommon.licenseSecretName to mount.

  Two DIFFERENT secrets have two DIFFERENT natural key conventions, and conflating them was
  the trap: the chart's OWN Secret keys its content on global.license.fileName (default
  "license.bin"); the DP-shared cp-license-file-secret keys it on whatever filename the
  operator uploaded it under at the Data Plane level, defaulting to "license-file.bin" to
  match EMS's own convention (msg-ems-tp) -- an operator who has already uploaded a
  same-named license for EMS gets it picked up here too, by design, the same way EMS/
  ActiveSpaces already share that one default. global.license.dataPlaneSecretKey overrides it
  for a DP that uploaded BCCE's license under a different name.

  Both branches project to the SAME final mounted filename (see the consumers'
  volumes[].items[].path) so bcce-is/fsrest never need to know which secret backed the mount.
*/ -}}
{{- define "bcceCommon.licenseSecretKey" -}}
{{- $root := . -}}
{{- $globalLicense := dict -}}
{{- if $root.Values.global -}}
  {{- $globalLicense = $root.Values.global.license | default dict -}}
{{- end -}}
{{- if eq (include "bcceCommon.licenseFileEnabled" $root) "true" -}}
{{- $globalLicense.fileName | default "license.bin" -}}
{{- else if eq (include "bcceCommon.dataPlaneLicenseEnabled" $root) "true" -}}
{{- $globalLicense.dataPlaneSecretKey | default "license-file.bin" -}}
{{- end -}}
{{- end -}}

{{- /*
  bcceCommon.resolvedStorage
  Returns a map with the resolved storage settings for the calling chart.

  ONE TIER ONLY: global.storage.*, plus this helper's hardcoded defaults. There is NO
  per-service `<chart>.storage.*` tier, and adding one back is a defect, not a feature
  (BCCE-6027 / P3-T1, defects S-7 and S-9, design D1.2). Both stores this resolver
  computes are SHARED BY DEFINITION — `data` is the bcce-is<->bcce-ps cross-pod filesystem
  handoff and `edi` is the bcce-is<->fsrest one — so there is no correct per-service answer
  to either of them; a value that moves one consumer and not the other can only ever be
  wrong. Every leaf used to read `$root.Values.storage` ahead of the global tier and
  nothing cross-checked the answers, which is exactly how a store got split in silence.
  Carried-forward per-service keys are now REFUSED by bcceCommon.assertRemovedSubchartStorage
  (umbrella-hosted, see below), not ignored.

  Usage in deployment.yaml:
    {{- $storage := include "bcceCommon.resolvedStorage" . | fromYaml }}
    {{- if eq $storage.mode "hostPath" }}
    volumes:
      - name: data
        hostPath:
          path: {{ $storage.hostPath.primary }}
    {{- else if eq $storage.mode "pvc" }}
    volumes:
      - name: data
        persistentVolumeClaim:
          claimName: {{ $storage.pvc.claimName }}
    {{- end }}
  
  TWO ARMS PER STORE, AND `mode` SELECTS AN ARM RATHER THAN A VOCABULARY (BCCE-6027 / P3-T2,
  design D1.1). The INPUT tree is `global.storage.{data,edi}.{hostPath,pvc}`: each of the two
  shared stores carries both arms, spelt identically, and `mode` picks which one is read. It
  used to be `global.storage.{hostPath.{primary,secondary},pvc.*,edi.*}` — one flat hostPath
  node holding BOTH stores' paths under positional names, and a `pvc:` node that was the DATA
  store's pvc arm sitting as a sibling of an `edi:` node that was the EDI store ENTIRE. So the
  `data` store spoke `hostPath.primary` + `pvc.*` while the `edi` store spoke
  `hostPath.secondary` + `edi.*`, and the two stores had no common shape at all: nothing in the
  old spelling let you say "the same thing, for the other store", which is why each mode
  implemented one store deliberately and the other by accident (defects S-1 / S-2), and why
  `edi` was missing `createPVC` outright (S-8) with nobody able to see the hole.

  Retired spellings are REFUSED by bcceCommon.assertRemovedGlobals, not ignored — see there for
  the leaf-by-leaf mapping.

  `hostPath.type` is deliberately NOT a key. `DirectoryOrCreate` is a correctness property of
  this chart, not a knob; the four emitting sites hardcode it.

  THE OUTPUT MAP KEEPS ITS OLD SHAPE, DELIBERATELY, AND IT IS THE ONE PLACE `primary` /
  `secondary` SURVIVE. D1.1 ratifies the INPUT tree; the map this helper RETURNS is internal to
  the chart — no operator can set it, no document names it, and every one of its ten consumers
  is in this repo. Mirroring the rename into it would move ~45 call sites across eight template
  files for zero operator-visible gain, and two of those sites fail SILENTLY when a field goes
  missing rather than erroring: charts/bcce-ps/templates/deployment.yaml gates the P2-T6
  podAffinity on `$storage.pvc.accessModes`, and the three role.yaml files gate namespaced PVC
  RBAC on `$storage.mode` — Helm renders an absent map field as empty, so a missed rename drops
  the affinity or the RBAC and still exits 0. Renaming the internal map is a legitimate
  follow-up; it is not this commit, and it must be done with the byte-diff, not by eye.

  Returns:
    mode: "hostPath" or "pvc"
    retain: true/false
    hostPath:
      primary:   "/mnt/bcce/data"          (from global.storage.data.hostPath.path)
      secondary: "/mnt/bcce/fsrest-data"   (from global.storage.edi.hostPath.path)
    pvc:                                   (the DATA store's pvc arm)
      claimName: "bcce02-data-pvc"  (RESOLVED name: existingClaimName > claimName >
                                     <instanceBase>-data-pvc. SHARED by bcce-is and
                                     bcce-ps as of BCCE-6027 P2-T1 — see the claim-name
                                     comment below. Identical from every chart's
                                     context BY CONSTRUCTION, which is the point)
      existingClaimName: ""  (adopt a pre-existing claim; also suppresses creation)
      createPVC: true/false
      storageClass: ""
      size: "10Gi"
      accessModes: ["ReadWriteMany"]
      volumeMode: "Filesystem"
      annotations: {}   (extra annotations for the claim this chart creates)
      labels: {}        (extra labels for the claim this chart creates)
      selector: {}      (spec.selector, for binding a pre-provisioned PV)
    edi:                                   (the EDI store's pvc arm, same shape)
      ...as pvc, with claimName defaulting to <instanceBase>-edi-pvc
      enabled, mode: global.storage.edi.enabled (default true) and this store's own mode ("emptyDir" when switched off)
*/ -}}
{{- /*
  ==========================================================================
  bcceCommon.cpStorageClass — the CP Storage Resource, as a value SOURCE
  ==========================================================================

  Returns the StorageClass name the operator selected as this instance's CP **Storage
  Resource**, or the empty string when none was selected. Consumed by
  bcceCommon.resolvedStorage as the FALLBACK for both stores' `storageClass`; an explicit
  per-store global.storage.{data,edi}.pvc.storageClass still wins (§12/H2, ground rule 7).

  BCCE-6092 / S7b. Before this, `charts/bcce-tibco-cp-bc`'s package.json could declare the
  STORAGE dependency and the CP would faithfully deliver the chosen class — and NOTHING in
  this chart read it. Measured on the live cp1 CP: with the class injected and nothing else
  set, `profile: singleNode` rendered two claims carrying NO storageClassName at all, so the
  cluster's default class bound instead of the one the operator picked. That failure is
  SILENT. (On `profile: multiNode` it was at least loud — G-A refuses an RWX claim with no
  class named.) This is the BCCE-5872 trap inverted: there the value was dropped in transit,
  here it arrived intact and had no reader.

  THE PATH IS MEASURED, NOT ASSUMED, and it is the generic resource injection every other CP
  resource already uses. Read from a live BCCE capability instance's concrete_recipe on the
  running CP (cp1_tscutdb.v3_capability_instances.concrete_recipe), the orchestrator emits
  the selected resources into `helmChartsCommon` as:

      global.cp.resources.<lower(resourceId)>.<fieldKey>

  observed there as `dbconfig`, `ingress`, `searchconfig` and `serviceaccount`, alongside the
  chart's own `helmCharts[0].values`. STORAGE's metadata (cp1_tscutdb.v3_resources) declares
  exactly ONE field, `storageClassName` (required) — hence the single key below. DBCONFIG
  (BCCE-5707) and SEARCHCONFIG (BCCE-5706) are both live-validated as read from this same
  tree, so the mechanism is proven rather than inferred.

  ⚠ DO NOT GATE THIS ON installMode == "cp". Ground rule 3 — cp mode is a value SOURCE, not a
  behaviour switch. The key simply does not exist outside a CP provision, so the `dig` default
  covers standalone without a branch; adding one would create cp-only behaviour an operator
  cannot reproduce or override, which is the rule BCCE-5706 was built on. It also keeps the
  standalone render byte-identical by construction rather than by luck.
*/ -}}
{{- define "bcceCommon.cpStorageClass" -}}
{{- $cfg := dig "cp" "resources" "storage" dict (.Values.global | default dict) | default dict -}}
{{- get $cfg "storageClassName" | default "" -}}
{{- end -}}

{{- define "bcceCommon.resolvedStorage" -}}
{{- $root := . -}}
{{- $global := dict -}}
{{- if $root.Values.global -}}
  {{- $global = $root.Values.global | default dict -}}
{{- end -}}
{{- $globalStorage := $global.storage | default dict -}}

{{- /* Resolve mode: DELEGATED, single source of truth (BCCE-6092 / S2.1).
       This used to resolve the mode INLINE here, with bcceCommon.storageMode holding a second,
       leaf-for-leaf-identical copy for templates/NOTES.txt — a duplication the old comment here
       acknowledged and deferred ("unifying them is a legitimate follow-up"). BCCE-6092 is where
       that deferral expired: `profile` sits ABOVE `mode`, so two resolvers would no longer merely
       duplicate, they would DISAGREE — this one would resolve profile:ephemeral => emptyDir while
       the other, seeing global.storage.mode unset, still reported the install-mode default. NOTES
       would then tell the operator the opposite of what was deployed, and `helm template` never
       emits NOTES so no render-only guard could catch it. bcceCommon.storageMode is DELETED; both
       callers now come through bcceCommon.effectiveStorageMode below. */ -}}
{{- $mode := include "bcceCommon.effectiveStorageMode" $root -}}

{{- /*
  The two STORES. Each carries both arms — `hostPath:` and `pvc:` — spelt identically, so the
  mode selects which arm is read and never which store is expressible (design D1.1).
*/ -}}
{{- $dataStore := $globalStorage.data | default dict -}}
{{- $ediStore := $globalStorage.edi | default dict -}}

{{- /* Resolve the hostPath arm of each store */ -}}
{{- $primaryPath := ($dataStore.hostPath | default dict).path | default "/mnt/bcce/data" -}}
{{- $secondaryPath := ($ediStore.hostPath | default dict).path | default "/mnt/bcce/fsrest-data" -}}

{{- /* Resolve the pvc arm of the DATA store */ -}}
{{- $globalPvc := $dataStore.pvc | default dict -}}
{{- $existingClaim := $globalPvc.existingClaimName | default "" -}}
{{- /*
  BCCE-6027: the tri-state sentinel must treat an ABSENT key the same as a BLANK one.
  `nil | toString` is the literal string "<nil>", NOT "" (measured, see the probe in the
  commit message), so a bare `ne (X | toString) ""` reads a MISSING key as an explicit
  setting and assigns nil straight through. The output map then carries
  `createPVC: <no value>`, which fromYaml parses back as the truthy STRING "<no value>" —
  a tri-state knob stuck ON, and inverted relative to the `false` it is supposed to mean.
  `kindIs "invalid"` is how Helm reports a missing map key, and it also catches a key
  present with an explicit YAML null.

  Masked today because the one remaining declarer ships the key: the umbrella ships
  `global.storage.data.pvc.createPVC: ""`, so no live path reaches the nil branch. Fixed rather
  than left as a trap for the next template that copies bcce-ps's
  `and (eq $storage.mode "pvc") $storage.pvc.createPVC` gate, and because the plan schedules
  three more tri-state keys that do not exist yet. The mask got THINNER, not thicker, with
  BCCE-6027 / P3-T1: the chart-tier `$chartCreate` arm that used to sit ahead of the global
  one is gone with the rest of the per-service tier, so `global.storage.data.pvc.createPVC` is
  now the only declared source and the nil branch is one deleted values line away.

  THE EDI TWIN OF THIS BLOCK IS BELOW AND IS NEW (BCCE-6027 / P3-T2, defect S-8). Until then
  `$ediCreatePVC` was three lines computed from `$mode` and `$ediExisting` alone, reading no
  createPVC key at either tier — the asymmetry was invisible because the key it should have
  read was never declared anywhere either.
*/ -}}
{{- $globalCreate := $globalPvc.createPVC -}}
{{- $createPVC := false -}}
{{- if and (not (kindIs "invalid" $globalCreate)) (ne ($globalCreate | toString) "") -}}
  {{- $createPVC = $globalCreate -}}
{{- else if and (eq $mode "pvc") (not $existingClaim) -}}
  {{- /* install-mode default: auto-create a release-scoped PVC in pvc mode when no existing claim (BCCE-5669) */ -}}
  {{- $createPVC = true -}}
{{- end -}}

{{- /*
  Generate PVC claim name (BCCE-6027 P2-T1, defect S-1). Derived from
  bcceCommon.instanceBase, NOT `$root.Chart.Name`. The private `data` store is the
  bcce-is<->bcce-ps cross-pod filesystem handoff (PS polls a file, IS deletes it), so it
  must resolve to ONE claim from both charts' own template contexts. `$root.Chart.Name`
  differs between them (bcce-is vs bcce-ps), so the old `<Release.Name>-<Chart.Name>-data`
  form produced two different names for what has to be one PVC -- silently correct in
  hostPath (both resolve to the same node path regardless) and silently broken in pvc mode,
  masked only because both subcharts shipped enabled: false. instanceBase reads only
  `.Release.Name`/`.Values.global.instanceName`, both identical across every chart in the
  release, so bcce-is and bcce-ps now derive the identical name BY CONSTRUCTION rather than
  by convention. bcce-ps no longer creates this claim at all (see its pvc.yaml) -- bcce-is is
  now sole owner, the same relationship fsrest already has to the shared EDI claim.

  THE CHAIN IS `existingClaimName > claimName > derived` (design D1.3), AND THE FIRST TWO ARE
  NOT SYNONYMS (BCCE-6027 / P3-T2). `existingClaimName` says "this claim ALREADY EXISTS": it
  names the claim AND suppresses creation, so the chart mounts something it did not make.
  `claimName` says only "call the claim this instead": the chart still CREATES it, on the same
  createPVC rules as the derived name. They are the `existingSecret` / `secretName` pair the
  rest of this chart already uses for the licence and registry Secrets, and the distinction
  matters because getting it wrong in either direction is data-bearing — treat `claimName` as
  adoption and a fresh install creates nothing; treat `existingClaimName` as a rename and an
  upgrade provisions an empty claim over the top of a live one.
*/ -}}
{{- $claimName := "" -}}
{{- if $existingClaim -}}
  {{- $claimName = $existingClaim -}}
{{- else if $globalPvc.claimName -}}
  {{- $claimName = $globalPvc.claimName -}}
{{- else -}}
  {{- $claimName = printf "%s-data-pvc" (include "bcceCommon.instanceBase" $root) -}}
{{- end -}}

{{- /*
  Resolve the SHARED secondary/EDI store (BCCE-5672). This is a SEPARATE store
  from the `data` store resolved above — a different volume with a different
  consumer pair, NOT a private one contrasted with a shared one. (This sentence
  read "a SEPARATE store from the private per-subchart primary PVC above" until
  BCCE-6027 / C5. There has been no per-subchart primary PVC since P2-T1
  collapsed bcce-is's and bcce-ps's claims into one instance-scoped shared claim,
  and no per-subchart tier at all since P3-T1 deleted it — so the phrase survived
  its subject by two commits, sitting inside the resolver that P3-T1 rewrote.
  BOTH stores are shared; what distinguishes them is who shares them.) It is the
  ONE backing store that bcce-is (its data-secondary / EDI volume) and fsrest both
  mount, so it defaults to ReadWriteMany, where `data` is the bcce-is<->bcce-ps
  pair. bcce-is OWNS/creates it; fsrest references it
  (single-owner, reference-only — see the pvc.yaml files).
  Resolution: an explicit global.storage.edi.pvc.existingClaimName wins, then
  global.storage.edi.pvc.claimName, then the shared instance-scoped name. createPVC
  defaults on in pvc mode when no existing claim (the OWNING template gates who
  actually emits the PVC). Only the pvc ARM is consumed in pvc mode; the same store's
  hostPath arm (global.storage.edi.hostPath.path) is what standalone reads.

  INSTANCE-SCOPED SINCE BCCE-6027 P2-T2 (defect S-23, design D1.3/D2.3). The name
  was `<Release.Name>-bcce-edi-data` — derived from .Release.Name DIRECTLY, so it
  ignored global.instanceName. That made it the LAST object in the chart that did:
  P1-T10 routed the registry and licence Secrets through bcceCommon.instanceBase and
  P2-T1 routed the `data` claim, leaving this one behind. Measured on the cp-all
  render at b5a50951b: 70 of 71 object names tracked global.instanceName and this
  claim was the 1 that did not, which is exactly the finding G11's two-render oracle
  reported and waivers/metadata.txt waived as BCCE-5926.

  WHY THAT MATTERED. instanceName exists so two capability instances can share one
  namespace. With a release-scoped EDI claim, two instances installed under different
  release names got different claims (fine), but two instances distinguished ONLY by
  instanceName got the SAME claim — they silently shared one EDI backing store, which
  is a data-crossing bug between tenants, not merely a naming inconsistency.

  THE `-pvc` SUFFIX, NOT `-data`, MATCHES THE `data` CLAIM'S FORM (design D6). Both
  shared claims now read `<base>-<store>-pvc`; the old `-bcce-edi-data` also carried a
  redundant `bcce-` segment that no other object name in the chart carries.

  THE RENAME IS DATA-BEARING. Helm does not rename a PVC — a changed claim name
  provisions a NEW, EMPTY one and orphans the old. This is why changing
  global.instanceName after first install is unsupported (see the stability note on
  instanceName in values.yaml); no render-time guard polices it (BCCE-6130).

  DEFECT S-8, FIXED HERE (BCCE-6027 / P3-T2). `$ediCreatePVC` was gated on
  `and (eq $mode "pvc") (not $ediExisting)` and nothing else: three lines against the eleven
  its `data` twin above already had, reading no createPVC key at either tier. So the EDI claim
  could be suppressed only by adopting an existing one — there was no way to say "mode is pvc,
  no adoption, and I will provision the claim myself". Measured before the fix, cp render:
  `--set global.storage.edi.createPVC=false` and `=true` BOTH left the PVC count at 2, while
  the data store's `--set global.storage.pvc.createPVC=false` correctly took it 2->1. The
  asymmetry survived this long because the key it should have read was declared in neither
  values.yaml nor values.schema.json, so a sentinel found nothing to be dead: it was documented
  as working in SUPPLEMENTS.md and had no implementation at either end. It now takes the
  IDENTICAL tri-state treatment as `$createPVC`, `kindIs "invalid"` conjunct and all.

  NOTE THE GATE ABOVE IS QUOTED WITHOUT ITS SURROUNDING ACTION DELIMITERS, AND NO COMMENT IN
  THIS FILE MAY CARRY THEM. Helm ignores a template fragment inside a comment; guard G1's block
  splitter counts double-brace opens and `end`s line by line and does NOT. A quoted action here
  leaves the file one level unbalanced, the splitter exits 1, and G1 FATALs having asserted
  nothing — 103 assertions gone, with no render error anywhere to point at it. It is the one
  edit to this file that is invisible to both renders and lethal to the suite.
*/ -}}
{{- $globalEdi := $ediStore.pvc | default dict -}}
{{- $ediExisting := $globalEdi.existingClaimName | default "" -}}
{{- $ediClaimName := "" -}}
{{- if $ediExisting -}}
  {{- $ediClaimName = $ediExisting -}}
{{- else if $globalEdi.claimName -}}
  {{- $ediClaimName = $globalEdi.claimName -}}
{{- else -}}
  {{- $ediClaimName = printf "%s-edi-pvc" (include "bcceCommon.instanceBase" $root) -}}
{{- end -}}
{{- $ediCreateRaw := $globalEdi.createPVC -}}
{{- $ediCreatePVC := false -}}
{{- if and (not (kindIs "invalid" $ediCreateRaw)) (ne ($ediCreateRaw | toString) "") -}}
  {{- $ediCreatePVC = $ediCreateRaw -}}
{{- else if and (eq $mode "pvc") (not $ediExisting) -}}
  {{- $ediCreatePVC = true -}}
{{- end -}}

{{- /* global.storage.edi.enabled false: no EDI store — createPVC forced false (so no claim guard fires), emptyDir scratch, other edi leaves ignored. */ -}}
{{- $ediEnabled := true -}}
{{- if kindIs "bool" $ediStore.enabled -}}
  {{- $ediEnabled = $ediStore.enabled -}}
{{- end -}}
{{- $ediMode := $mode -}}
{{- if not $ediEnabled -}}
  {{- $ediMode = "emptyDir" -}}
  {{- $ediCreatePVC = false -}}
{{- end -}}

{{- /*
  Resolve RETENTION (BCCE-6027 P2-T4, design D5 / D1.1). Tri-state bool, DEFAULT TRUE, emitted
  as `helm.sh/resource-policy: keep` on the claims this chart creates. In pvc mode with dynamic
  provisioning the reclaim policy belongs to the StorageClass and the chart has no lever over it
  at all (D5's reclaim-policy table); this annotation is the ONE mitigation Helm itself offers,
  and it is also the pre-upgrade safety step the claim-adoption migrations depend on.

  GLOBAL TIER ONLY -- WHICH IS NOW TRUE OF EVERY KEY IN THIS RESOLVER, NOT JUST THIS ONE.
  Retention is a property of the INSTANCE's data, not of a service: both claims are created by
  bcce-is on behalf of services that share them, so a per-service answer would be a per-service
  answer to a question that is not per-service. D1.1 places it at `global.storage.retain` and
  nowhere else. The rest of the resolver has since caught up: BCCE-6027 / P3-T1 (design D1.2)
  deleted the per-service tier every other leaf still honoured when this comment was written.
  Consequence that CHANGED with it: a chart-level `storage.retain` -- indeed a chart-level
  `storage` anything -- is now REFUSED by bcceCommon.assertRemovedSubchartStorage rather than
  silently ignored. It is refused by a GUARD and not by a schema, and that division is now
  deliberate rather than incidental. (This paragraph said "no schema in this tree sets
  `additionalProperties: false`, so a deleted declaration alone stops nothing" and pointed at
  P3-T4 as future work; P3-T4 has since landed as 51efa772e and the sentence went stale in the
  very next commit. Eight nodes of the GLOBAL storage tree are closed now, so a misspelt
  `global.storage.*` key is a schema error.) The retired CHART tier is deliberately left OPEN
  in the subchart schemas: Helm validates values against the schema BEFORE rendering, so a
  closed namespace would replace this guard's migration text with "additional properties
  'storage' not allowed", whose obvious remedy is to delete the block -- the data-loss action.
  A declared-but-retired key is what keeps a template guard reachable at all (audit finding
  A7's mode-5 class, inverted on purpose).

  THE TRI-STATE PATTERN IS THE FIXED ONE, AND THE PLAN'S TEXT FOR THIS TASK IS STALE. Plan V2
  §8.2/P2-T4 says to reuse `pvc.createPVC`'s bare `ne (X | toString) ""` and calls it sound. It
  is not: that form is the bug P1-T12 (cd16bb0c8) removed. Measured here on helm v3.21.1, for a
  MISSING key: `nil | toString` is the literal "<nil>", not "", so the bare test takes its
  branch and assigns nil over the default -- `kindIs "invalid"` is the conjunct that tells
  missing from set, exactly as $createPVC above does it.

  BUT DO NOT REPEAT THE CLAIM THAT THE NAIVE FORM BREAKS *THIS* KEY -- IT DOES NOT, AND THE
  COINCIDENCE IS WORTH WRITING DOWN SO NOBODY "SIMPLIFIES" BACK TO IT ON THE STRENGTH OF A GREEN
  RENDER. Traced end to end: the assigned nil serialises into the output map as `retain: <nil>`,
  fromYaml reads that back as the STRING "<nil>" (kindOf == "string"), and a non-empty string is
  TRUTHY -- so the annotation is still emitted, which is exactly what this key's default of true
  wanted. Measured both ways with the declaration deleted from values.yaml: naive and fixed both
  render `helm.sh/resource-policy: keep` on both claims. The naive form is wrong in TYPE (a
  stuck-on tri-state carrying a string) while accidentally right in BEHAVIOUR, purely because
  this key defaults true and the consumer below tests truthiness.

  The fixed form is used anyway, for reasons that do not depend on that luck: it yields a real
  boolean rather than a string that merely behaves like one; it matches the two sibling
  tri-states resolved in this same helper; and the coincidence evaporates the moment the default
  flips to false or a caller writes `eq $storage.retain true` instead of `if $storage.retain`.

  ONE THING THE OUTPUT-MAP ROUND TRIP BUYS FOR FREE, WORTH KNOWING BEFORE ANYONE "OPTIMISES" IT
  AWAY. Because $retain is serialised into the YAML map below and read back with fromYaml, a
  STRING "false" is re-parsed as the BOOLEAN false. So `--set-string
  global.storage.retain=false`, and a values file carrying a quoted `retain: "false"`, both do
  what the operator meant. Its sibling global.storage.preflight.enabled is resolved without that
  round trip and does NOT get this: measured, `--set-string global.storage.preflight.enabled=
  false` leaves all five preflight init containers in place, because a non-empty string is
  truthy. Harmless there (preflight is fail-closed, so the stuck state is the safe one) and not
  fixed here, but it is the same class of key and the difference is only the round trip.
*/ -}}
{{- $retainRaw := $globalStorage.retain -}}
{{- $retain := true -}}
{{- if and (not (kindIs "invalid" $retainRaw)) (ne ($retainRaw | toString) "") -}}
  {{- $retain = $retainRaw -}}
{{- end -}}

{{- /* Build output map */ -}}
mode: {{ $mode | quote }}
retain: {{ $retain }}
hostPath:
  primary: {{ $primaryPath | quote }}
  secondary: {{ $secondaryPath | quote }}
pvc:
  claimName: {{ $claimName | quote }}
  existingClaimName: {{ $existingClaim | quote }}
  createPVC: {{ $createPVC }}
  storageClass: {{ ($globalPvc.storageClass | default (include "bcceCommon.cpStorageClass" $root)) | quote }}
  size: {{ ($globalPvc.size | default "10Gi") | quote }}
  accessModes:
{{- /* BCCE-6027 P2-T1 (S-17): defaults to ReadWriteMany, not ReadWriteOnce -- this is
       now the SAME claim bcce-is and bcce-ps both mount, on potentially different nodes.
       RWO was only ever safe here because the claim was still private to one pod; that
       stopped being true the moment ownership collapsed to one shared claim above. */ -}}
{{- range ($globalPvc.accessModes | default (list (include "bcceCommon.effectiveAccessMode" $root))) }}
    - {{ . | quote }}
{{- end }}
  volumeMode: {{ ($globalPvc.volumeMode | default "Filesystem") | quote }}
  annotations:
{{ toYaml ($globalPvc.annotations | default dict) | indent 4 }}
  labels:
{{ toYaml ($globalPvc.labels | default dict) | indent 4 }}
  selector:
{{ toYaml ($globalPvc.selector | default dict) | indent 4 }}
edi:
  enabled: {{ $ediEnabled }}
  mode: {{ $ediMode | quote }}
  claimName: {{ $ediClaimName | quote }}
  existingClaimName: {{ $ediExisting | quote }}
  createPVC: {{ $ediCreatePVC }}
  storageClass: {{ ($globalEdi.storageClass | default (include "bcceCommon.cpStorageClass" $root)) | quote }}
  size: {{ ($globalEdi.size | default "10Gi") | quote }}
  accessModes:
{{- range ($globalEdi.accessModes | default (list (include "bcceCommon.effectiveAccessMode" $root))) }}
    - {{ . | quote }}
{{- end }}
  volumeMode: {{ ($globalEdi.volumeMode | default "Filesystem") | quote }}
  annotations:
{{ toYaml ($globalEdi.annotations | default dict) | indent 4 }}
  labels:
{{ toYaml ($globalEdi.labels | default dict) | indent 4 }}
  selector:
{{ toYaml ($globalEdi.selector | default dict) | indent 4 }}
{{- end -}}

{{- /*
  ==========================================================================
  INSTALL-MODE RESOLVERS (BCCE-5669)
  ==========================================================================
  These are the effective, mode-gated resolvers consumed by the mode-gated
  sub-tasks (BCCE-5671 service exposure, BCCE-5672 storage). They read the
  install-mode switch `global.installMode` (standalone | cp; default
  standalone) and compute the effective default while ALWAYS letting an
  explicit override win:

    bcceCommon.installMode          -> global.installMode | default "standalone"
    bcceCommon.effectiveStorageMode -> explicit global.storage.mode wins; else
                                       global.storage.profile; else
                                       cp => emptyDir, standalone => hostPath
    bcceCommon.effectiveAccessMode  -> profile singleNode => ReadWriteOnce;
                                       else ReadWriteMany
    bcceCommon.serviceType          -> explicit chart service.type wins; else
                                       cp => ClusterIP, standalone => NodePort

  ⚠ bcceCommon.storageMode was DELETED by BCCE-6092 / S2.1 and replaced by
  bcceCommon.effectiveStorageMode. It was a SECOND, leaf-for-leaf-identical copy
  of the mode resolution that bcceCommon.resolvedStorage also did inline, kept
  alive by one caller (templates/NOTES.txt). Harmless while the two agreed;
  actively wrong the moment `profile` sat above `mode`, because only one of them
  would have learned about it. There is now exactly ONE storage-mode resolver and
  both resolvedStorage and NOTES.txt come through it.

  Defensive against a missing/partial global block (library dep of every
  subchart). BCCE-5669 only ADDED these; the consumers landed after it —
  bcceCommon.serviceType is now read by the bcce-{as,cas,gs,pmp} service.yaml
  templates (BCCE-5671), and resolvedStorage's edi.* block by the bcce-is and
  fsrest pvc/deployment templates (BCCE-5672).
*/ -}}
{{- define "bcceCommon.installMode" -}}
{{- $global := .Values.global | default dict -}}
{{- $global.installMode | default "standalone" -}}
{{- end -}}

{{- /*
  bcceCommon.effectiveStorageMode — THE single storage-mode resolver (BCCE-6092 / S2, S2.1).

  PRECEDENCE, highest first:
    1. explicit global.storage.mode            (the low-level escape; always wins)
    2. global.storage.profile                  (the user-facing choice)
    3. install-mode default                    (cp => emptyDir, standalone => hostPath)

  ⚠ THE cp DEFAULT CHANGED, DELIBERATELY: pvc -> emptyDir. A cp provision that names no
  Storage Resource now gets the `ephemeral` profile and a WORKING instance, instead of a
  render that hard-fails on guard G-A ("shared `data` claim at ReadWriteMany with no
  storageClass named"). That failure is latent today only because the CP recipe ships the
  runtime tier disabled; the moment BCCE-5694 enables it, every cp provision would die at
  helm render. This is the fix for that, not a convenience.

  The standalone default is UNCHANGED at hostPath, on purpose (analysis H1, REJECTED):
  flipping it would silently change the storage shape of every existing standalone install
  on its next upgrade — the chart would stop mounting the node directory and start mounting
  an empty volume, which presents to the user as total data loss.

  Profiles are validated here rather than only in values.schema.json so the failure names
  the supported set; the schema enum is the first line of defence and this is the second.
*/ -}}
{{- define "bcceCommon.effectiveStorageMode" -}}
{{- $global := .Values.global | default dict -}}
{{- $storage := $global.storage | default dict -}}
{{- $profile := $storage.profile | default "" -}}
{{- $installMode := include "bcceCommon.installMode" . -}}
{{- $known := list "ephemeral" "singleNode" "multiNode" "hostPath" -}}
{{- if and (ne $profile "") (not (has $profile $known)) -}}
{{- fail (printf "BCCE: global.storage.profile is %q, which is not a storage profile. Supported: \"ephemeral\" (emptyDir; per-pod, erased on restart, no PVC), \"singleNode\" (pvc at ReadWriteOnce; all store-mounting pods pinned to one node), \"multiNode\" (pvc at ReadWriteMany; the production shape, requires an RWX-capable storageClass), or \"hostPath\" (node directories; STANDALONE ONLY). Leave it unset to take the install-mode default: cp => ephemeral, standalone => hostPath." $profile) -}}
{{- end -}}
{{- if and (eq $profile "hostPath") (eq $installMode "cp") -}}
{{- fail "BCCE: global.storage.profile is \"hostPath\", which is not available on the Control Plane. hostPath needs node directories pre-created with the right ownership on every node a pod might land on, which a CP operator does not control. Use \"ephemeral\" for a trial instance, or \"singleNode\"/\"multiNode\" with a Storage Resource. If what you actually want is node-local disk, that is \"singleNode\" plus a node-local StorageClass (local-path-provisioner, or statically provisioned `local` PVs) registered as the Storage Resource — the chart then sees an ordinary ReadWriteOnce PVC and the scheduler pins the pods to the volume's node for you." -}}
{{- end -}}
{{- if $storage.mode -}}
{{- $storage.mode -}}
{{- else if eq $profile "ephemeral" -}}
emptyDir
{{- else if eq $profile "singleNode" -}}
pvc
{{- else if eq $profile "multiNode" -}}
pvc
{{- else if eq $profile "hostPath" -}}
hostPath
{{- else if eq $installMode "cp" -}}
emptyDir
{{- else -}}
hostPath
{{- end -}}
{{- end -}}

{{- /*
  bcceCommon.effectiveAccessMode — the profile's half of the accessModes decision
  (BCCE-6092 / S2). Returns ONE access mode as a string; the caller wraps it in a list.

  Only `singleNode` differs from the shipped default, so this is deliberately a two-way
  answer and not a per-profile table: ephemeral and hostPath create no claim at all, so the
  value is inert for them, and multiNode wants exactly the existing default. Returning
  ReadWriteMany for the inert cases keeps a mode switch from silently rewriting a claim's
  access mode when an operator sets `mode: pvc` back on top of an ephemeral profile.

  ⚠ THIS IS A DEFAULT, NOT A DERIVATION. Per analysis §12/H2 the per-store keys
  global.storage.{data,edi}.pvc.accessModes are KEPT as advanced overrides and an explicit
  value WINS — which is why the callers spell it `$globalPvc.accessModes | default (list
  (include ...))` rather than overwriting. A mixed pair (data RWX / edi RWO) therefore stays
  settable and renders; G-A is still evaluated per store, and the fsrest podAffinity is
  gated on the `edi` store alone, so the mixed case behaves coherently.
*/ -}}
{{- define "bcceCommon.effectiveAccessMode" -}}
{{- $global := .Values.global | default dict -}}
{{- $storage := $global.storage | default dict -}}
{{- if eq ($storage.profile | default "") "singleNode" -}}
ReadWriteOnce
{{- else -}}
ReadWriteMany
{{- end -}}
{{- end -}}

{{- define "bcceCommon.serviceType" -}}
{{- $service := .Values.service | default dict -}}
{{- if $service.type -}}
{{- $service.type -}}
{{- else if eq (include "bcceCommon.installMode" .) "cp" -}}
ClusterIP
{{- else -}}
NodePort
{{- end -}}
{{- end -}}

{{- /*
  Returns the effective timezone for a chart using chart-level `timezone`
  or falling back to `global.timezone`. Returns empty string if none set.
  Usage: {{ include "bcceCommon.effectiveTimezone" . }}
*/ -}}
{{- define "bcceCommon.effectiveTimezone" -}}
{{- $tz := .Values.timezone | default "" -}}
{{- if eq $tz "" -}}
  {{- $globalTz := "" -}}
  {{- if .Values.global -}}
    {{- $globalTz = .Values.global.timezone | default "" -}}
  {{- end -}}
  {{- $globalTz -}}
{{- else -}}
  {{- $tz -}}
{{- end -}}
{{- end -}}

{{- /*
  bcceCommon.logging.rootLevel / bcceCommon.logging.frameworkLevel (BCCE-4941, R1/R2)

  Global<->per-service resolution for the two log-level switches. Per-service wins when set
  (checked first, the direct guard against the BCCE-6249 shape — an inverted precedence that
  has shipped before); unset/empty-string both collapse to "inherit", matching
  global.namespace's own precedent (tests/namespace_resolution_test.yaml:28-32).

  Usage: {{ include "bcceCommon.logging.rootLevel" . }} from a subchart's own context, or
  {{ include "bcceCommon.logging.rootLevel" (index .Subcharts "<chart>") }} from the umbrella
  (NOTES.txt, R9) — .Subcharts contexts carry the coalesced `global`, so the per-service value
  shown is the TRUE resolved value, not global-blind.
*/ -}}
{{- define "bcceCommon.logging.rootLevel" -}}
{{- $svc := (.Values.logging | default dict).rootLevel | default "" -}}
{{- $glb := ((.Values.global | default dict).logging | default dict).rootLevel | default "" -}}
{{- if ne $svc "" -}}{{ $svc }}{{- else if ne $glb "" -}}{{ $glb }}{{- else -}}INFO{{- end -}}
{{- end -}}

{{- define "bcceCommon.logging.frameworkLevel" -}}
{{- $svc := (.Values.logging | default dict).frameworkLevel | default "" -}}
{{- $glb := ((.Values.global | default dict).logging | default dict).frameworkLevel | default "" -}}
{{- if ne $svc "" -}}{{ $svc }}{{- else if ne $glb "" -}}{{ $glb }}{{- else -}}ERROR{{- end -}}
{{- end -}}

{{- /*
  bcceCommon.log4j2SecretBody (BCCE-4941, R6) — shared Secret-body content for all seven
  log4j services (5 XML: cms/is/gs/ps/cas, 2 JSON: as/pmp).

  Params (all via a dict):
    ctx         - the calling chart's own context (".")
    defaultPath - the chart's own bundled default asset, e.g. "config/log4j2.xml"
    override    - .Values.secrets.log4j2.configFile ("" if unset)
    tplBody     - true for as/pmp (JSON dialect, templated body); default false (XML, token
                  substitution only, never tpl'd as a whole document)
    variant     - true for the -fluentbit twin Secret (secret-log4j2-fluentbit.yaml), false
                  or absent for the plain one (BCCE-6564 D23). The SWITCH IS NOT READ HERE:
                  both Secrets always render, and the Deployment picks one by secretName

  Three branches:
    1. override == "" OR override == defaultPath: ship the chart's own default asset,
       selected by the `variant` parameter: the plain call site (secret-log4j2.yaml) passes
       none, secret-log4j2-fluentbit.yaml passes true (bcceCommon.fluentbitLogConfigPath
       then picks the "-fluentbit" sibling), tpl'd when tplBody is true. The equality check is deliberate: an operator who merely
       re-pins configFile to the chart's own already-shipping default path (several charts'
       own values.yaml comments invite exactly this via --set-file) must still get the
       tpl'd/selected asset, not fall into branch 3 below where tpl is never applied.
    2. (nested in 1) the chart's own default asset is unexpectedly missing (a packaging
       defect, or a typo'd defaultPath): ship a minimal, dialect-correct inline fallback
       rather than an empty Secret.
    3. genuine operator override (anything else): byte-for-byte, NEVER tpl'd, per §3.2's
       invariant — an operator-supplied file has no "-fluentbit" sibling and is used exactly
       as supplied, on both standalone and CP installs (R8, documented not guarded).
*/ -}}
{{- define "bcceCommon.log4j2SecretBody" -}}
{{- $ctx := .ctx -}}
{{- $defaultPath := .defaultPath -}}
{{- $override := .override | default "" -}}
{{- $tplBody := .tplBody | default false -}}
{{- $variant := .variant | default false -}}
{{- if or (eq $override "") (eq $override $defaultPath) -}}
  {{- $raw := $ctx.Files.Get (include "bcceCommon.fluentbitLogConfigPath" (dict "ctx" $ctx "path" $defaultPath "variant" $variant)) -}}
  {{- if eq $raw "" -}}
    {{- if $tplBody -}}
{"categories":{"default":{"appenders":["console"],"level":"{{ include "bcceCommon.logging.rootLevel" $ctx }}"}}}
    {{- else -}}
<?xml version="1.0" encoding="UTF-8"?>
<Configuration status="WARN"><Appenders><Console name="Console" target="SYSTEM_OUT"><PatternLayout pattern="%d{yyyy MMM dd HH:mm:ss:SSS z} [%t] %-5p %c{1}:%L - %msg%n" /></Console></Appenders><Loggers><Root level="${env:BCCE_LOG_LEVEL:-INFO}"><AppenderRef ref="Console" /></Root></Loggers></Configuration>
    {{- end -}}
  {{- else -}}
    {{- if $tplBody -}}{{- tpl $raw $ctx -}}{{- else -}}{{- $raw -}}{{- end -}}
  {{- end -}}
{{- else -}}
  {{- $fromChart := $ctx.Files.Get (include "bcceCommon.fluentbitLogConfigPath" (dict "ctx" $ctx "path" $override "variant" $variant)) -}}
  {{- if $fromChart -}}
    {{- $fromChart -}}
  {{- else -}}
    {{- $override -}}
  {{- end -}}
{{- end -}}
{{- end -}}

{{- /*
  bcceCommon.renderEnvWithJavaTZ
  Renders a list of env entries from `.Values.env` while handling `JAVA_OPTS` specially:
  - Supports both dict format (.Values.env as key-value pairs) and list format (.Values.extraEnv as list of name/value objects)
  - Preserves `valueFrom` entries unchanged.
  - If a `JAVA_OPTS` entry with a literal `value` exists, appends `-Duser.timezone=<tz>` when tz present.
  - If no `JAVA_OPTS` entry exists and an effective timezone exists, creates a `JAVA_OPTS` entry containing only `-Duser.timezone=<tz>`.

  Usage (inside a pod/container `env:` block), unchanged:
    {{ include "bcceCommon.renderEnvWithJavaTZ" . | nindent 12 }}

  BCCE-4941 (D5/R7/§7) extends this with an OPTIONAL second calling form that composes a
  derived JVM flag into the SAME JAVA_OPTS entry this helper already owns, so a caller never
  has to emit a second JAVA_OPTS (a second entry on the same container silently REPLACES this
  one, per the established in-tree rule — see bcceCommon.db.trustStoreJvmOpts's own comment,
  which exists specifically to avoid exactly this by using a different env var name):
    {{ include "bcceCommon.renderEnvWithJavaTZ" (dict "ctx" . "extraJavaOpts" "<flag>") | nindent 12 }}
  Backward compatible: every pre-existing bare `.` call site (cms, is, bcce-ps's own former
  bare call) is unaffected -- $extra stays "" and the composition below reduces to exactly
  today's output. The dict-with-a-"ctx"-key convention matches
  bcceCommon.fluentbitLogConfigPath's own, not a new idiom.

  This implements the "Option B" behavior (robust list-style handling).
*/ -}}
{{- define "bcceCommon.renderEnvWithJavaTZ" -}}
{{- $ctx := . -}}
{{- $extra := "" -}}
{{- if and (kindIs "map" .) (hasKey . "ctx") -}}
{{- $ctx = .ctx -}}
{{- $extra = .extraJavaOpts | default "" -}}
{{- end -}}
{{- $tz := include "bcceCommon.effectiveTimezone" $ctx | trim -}}

{{- /* Convert dict-style env to list format if needed */ -}}
{{- $envList := list -}}
{{- if kindIs "map" ($ctx.Values.env | default nil) }}
  {{- /* Dict format: convert to list */ -}}
  {{- range $key, $value := $ctx.Values.env }}
    {{- $envList = append $envList (dict "name" $key "value" $value) }}
  {{- end }}
{{- else }}
  {{- /* List format or extraEnv */ -}}
  {{- $envList = $ctx.Values.env | default $ctx.Values.extraEnv | default (list) }}
{{- end }}

{{- /* If chart provides javaOpts as scalar, or an extraJavaOpts flag was composed in, and no
       JAVA_OPTS entry already exists in the list, synthesize one. */ -}}
{{- $hasJavaInList := false -}}
{{- range $i, $e := $envList -}}{{- if eq $e.name "JAVA_OPTS" -}}{{- $hasJavaInList = true -}}{{- end -}}{{- end -}}
{{- $baseJavaOpts := $ctx.Values.javaOpts | default "" -}}
{{- if and (not $hasJavaInList) (or (ne $baseJavaOpts "") (ne $extra "")) -}}
  {{- $envList = append $envList (dict "name" "JAVA_OPTS" "value" $baseJavaOpts) -}}
  {{- $hasJavaInList = true -}}
{{- end -}}

{{- /* A JAVA_OPTS entry sourced via valueFrom must be detected BEFORE $finalJavaOpts is
       computed, not just at render time. The helper's own pre-existing contract preserves
       valueFrom unchanged; composing $extra into an opaque ConfigMap/Secret reference is not
       something this template can do, so detecting the shape and failing loudly beats
       silently discarding $extra (the log4j2 config path flag a caller may be relying on). */ -}}
{{- $javaOptsValueFrom := false -}}
{{- if $hasJavaInList -}}
  {{- range $i, $e := $envList -}}{{- if and (eq $e.name "JAVA_OPTS") $e.valueFrom -}}{{- $javaOptsValueFrom = true -}}{{- end -}}{{- end -}}
{{- end -}}
{{- if and $javaOptsValueFrom (ne $extra "") -}}
{{- fail (printf "BCCE: %s declares JAVA_OPTS via valueFrom, but the chart needs to append %q to it (the log4j2 config path flag). A valueFrom-sourced JAVA_OPTS is an opaque reference this template cannot read or modify — compose %q into the ConfigMap/Secret value JAVA_OPTS points at instead, or set JAVA_OPTS as a literal value so the chart can append to it." $ctx.Chart.Name $extra $extra) -}}
{{- end -}}

{{- /* Compute the FINAL JAVA_OPTS value once — base, then $extra, then the TZ suffix, in that
       order — whether the entry was just synthesized above or was already a literal in
       .Values.env/.extraEnv. Computing it once here, instead of in two places, is what stops
       $extra (or the TZ suffix) being applied twice or dropped depending on which branch an
       entry came from. Skipped entirely when the JAVA_OPTS entry is valueFrom-sourced — that
       branch is never used for such an entry (see the render loop below), so a $finalJavaOpts
       computed from its (absent) `.value` would just be wasted work. */ -}}
{{- $finalJavaOpts := "" -}}
{{- if and $hasJavaInList (not $javaOptsValueFrom) -}}
  {{- range $i, $e := $envList -}}{{- if eq $e.name "JAVA_OPTS" -}}{{- $finalJavaOpts = $e.value | default "" -}}{{- end -}}{{- end -}}
  {{- if ne $extra "" -}}{{- $finalJavaOpts = trim (printf "%s %s" $finalJavaOpts $extra) -}}{{- end -}}
  {{- if ne $tz "" -}}{{- $finalJavaOpts = trim (printf "%s -Duser.timezone=%s" $finalJavaOpts $tz) -}}{{- end -}}
{{- end -}}

{{- range $i, $e := $envList }}
- name: {{ $e.name }}
  {{- /* valueFrom is checked BEFORE the computed-value branch, not after — a JAVA_OPTS entry
         with valueFrom must reach the valueFrom arm unconditionally, exactly as it did before
         this helper's extraJavaOpts form ever existed. Only a JAVA_OPTS entry WITHOUT
         valueFrom takes the computed $finalJavaOpts. */ -}}
  {{- if and (eq $e.name "JAVA_OPTS") (not $e.valueFrom) }}
  value: {{ $finalJavaOpts | quote }}
  {{- else if $e.valueFrom }}
  valueFrom:
    {{- toYaml $e.valueFrom | nindent 4 }}
  {{- else if $e.value }}
  value: {{ $e.value | quote }}
  {{- end }}
  {{- /* Known, accepted, harmless byte difference: a JAVA_OPTS entry with an explicit empty
         value: "" used to render with no value:/valueFrom: key at all (both branches were
         falsy); it now renders `value: "-Duser.timezone=<tz>"` (or "" if no tz) via the
         computed path above, since $finalJavaOpts always exists once an entry is present.
         Strictly more informative, never less — an explicit empty string carried no operator
         intent worth preserving. */ -}}
{{- end }}
{{- if and (ne $tz "") (not $hasJavaInList) }}
- name: JAVA_OPTS
  value: {{ printf "-Duser.timezone=%s" $tz | quote }}
{{- end }}
{{- end -}}

{{- define "bcceCommon.registryCredentialsSecret" -}}
{{- /*
  Generates base64-encoded .dockerconfigjson for registry credentials.
  Reads global.registryCredentials. The four chart-level terms that used to lead each
  `default` chain were unreachable (BCCE-6009 removed the tier; assertRemovedValues
  rejects it), so they are gone -- see bcceCommon.registrySecretName above.
  Parameters: chart context (.)
  Returns: base64-encoded JSON suitable for kubernetes.io/dockerconfigjson secret data.
*/ -}}
{{- $global := (index .Values "global" "registryCredentials") | default dict -}}
{{- $registry := (index $global "server") | default "" -}}
{{- $username := (index $global "username") | default "" -}}
{{- $password := (index $global "password") | default "" -}}
{{- $email := (index $global "email") | default "" -}}
{{- printf "{\"auths\":{\"%s\":{\"username\":\"%s\",\"password\":\"%s\",\"email\":\"%s\",\"auth\":\"%s\"}}}" $registry $username $password $email (printf "%s:%s" $username $password | b64enc) | b64enc }}
{{- end -}}

{{- /*
  bcceCommon.shouldCreateRegistrySecret

  THE single predicate for "the chart makes the registry Secret itself".

      global.registryCredentials.create  AND NOT  global.registryCredentials.existingSecret

  WHY ONE PREDICATE AND NOT TWO EXPRESSIONS. The producer (the umbrella's
  secret-registry.yaml) gated on `create` alone, while the consumer
  (bcceCommon.registrySecretName, reached from every pod's imagePullSecrets) resolved the
  name from a tier that no longer exists. So existingSecret did nothing at all: the
  operator names a Secret they made by hand, no pod ever references it, and all eight
  Deployments render `imagePullSecrets: []`. Render and install both succeed; every pod
  then fails to pull from a private registry with ImagePullBackOff. Both sides now call
  this helper, so the gate and the name cannot drift apart again.

  existingSecret OUTRANKS create, exactly as global.database.existingSecret outranks the
  DB Secret's own create-gate (BCCE-5905, bcceCommon.shouldCreateDbSecret below). Naming a
  Secret you already made means the chart must not make a second one. Unlike the DB pair
  there is no ConfigMap half to keep open: a registry credential is one object, so one
  gate covers it.

  Returns "true" or "" (empty = false) -- the registry idiom, which
  bcceCommon.shouldCreateDbSecret was modelled on and which callers test with a bare `if`.
  Deliberately NOT the "true"/"false" of bcceCommon.licenseFileEnabled, which needs `eq` at
  every call site. Both idioms live in this file, so each says which it is next to the
  define.

  BCCE-6027 (audit A5): this predicate used to read the CHART tier throughout. BCCE-6009
  removed that tier and bcceCommon.assertRemovedValues rejects it, so it could never return
  true -- which is what made seven subchart secret-registry.yaml templates unreachable.
  They were deleted in the preceding commit; this one repoints the gate at the live tier
  rather than inventing a second name for the same idea.
*/ -}}
{{- define "bcceCommon.shouldCreateRegistrySecret" -}}
{{- $reg := dig "registryCredentials" dict (.Values.global | default dict) | default dict -}}
{{- $existing := get $reg "existingSecret" | toString | trim -}}
{{- if and (get $reg "create") (not $existing) -}}
true
{{- end -}}
{{- end -}}

{{- /*
  bcceCommon.effectiveNamespace was REMOVED.

  It duplicated bcceCommon.namespace with one extra tier - a chart-level
  `.Values.namespace` override - and the two helpers were used side by side in the
  same chart, so an operator setting a chart-level namespace got a deployment split
  across two namespaces that rendered rc=0 and could not start. There is now exactly
  one resolver: bcceCommon.namespace (see the top of this file).

  Callers should use `include "bcceCommon.namespace" .`, or their chart's local
  `<chart>.namespace` alias, which delegates to it.
*/ -}}

{{- /*
  bcceCommon.cmsImageVariantSuffix (BCCE-6322)

  BCCE ships THREE bcce-cms images that differ ONLY in the search client bundled under
  bcce-cms/lib/ -- measured in the buildpack's bcce-cms-base/build-base-image.sh:

      variant dir   repository       client
      cms.es8       bcce-cms         elasticsearch-7.17.29 RHLC + lucene 8.11.3
      cms.es9       bcce-cms-es9     elasticsearch-java-9.4.3, rest5-client-9.4.3
      cms.os        bcce-cms-os      opensearch-java-2.26.0, opensearch-2.19.4

  SERVICE_NAME stays `bcce-cms` for all three, which is why no label, selector or object
  name follows the repository (measured: across a 48-document all-subcharts render the
  complete diff between repository arms is the one image line).

  In cp the operator picks the engine in the CP Search Resource, so the chart can and must
  pick the matching client. This define is what the CP recipe's hardcoded
  `bcce-cms.image.repository: "bcce-cms-es9"` is replaced by -- that literal was a
  BCCE-5706 local-test pin that became the shipped default, so an operator selecting
  OpenSearch silently received the Elasticsearch client.

  THE TABLE THIS IMPLEMENTS (specification, 2026-10-11):

      installMode  Search Resource   suffix   repository
      cp           none attached     ""       bcce-cms
      cp           Elasticsearch     -es9     bcce-cms-es9
      cp           OpenSearch        -os      bcce-cms-os
      standalone   anything          ""       untouched

  WHY `search.present` AND NOT `search.searchType` -- THE ONE DETAIL THAT MAKES THIS
  CORRECT. bcceCommon.search.searchType's cp arm requires installMode==cp AND
  search.present=="true"; a cp instance with NO Search Resource therefore falls through to
  the STANDALONE arm and returns the chart default. MEASURED on this tree: a cp render with
  global.cp.resources.searchconfig nulled still emits `search_type: "elasticsearch"`. A
  resolver keyed on searchType would hand a no-search instance `bcce-cms-es9`, which the
  specification explicitly forbids -- and it would look right in three of the four cp arms.

  NO SEARCH RESOURCE => `bcce-cms` IS THE CORRECT ANSWER, NOT A LATENT DEFECT. With no
  search backend there is no search client to get wrong, and search is optional (RDBMS
  audit-logging is in progress). Do not "promote" this arm to -es9.

  ELASTICSEARCH ALWAYS MEANS es9: CP offers only Elasticsearch and OpenSearch, so the es8
  variant is unreachable from cp and the else-arm can be -es9 rather than a three-way.

  TWO SHAPES OF THE INPUT, BOTH HANDLED:
   * bcceCommon.search.present returns "true" or THE EMPTY STRING -- its `if` has no `else`
     branch. Tested with `eq ... "true"`, never bare truthiness.
   * CP's engine enum is CAPITALISED on the wire ("Elasticsearch"/"OpenSearch" in
     cp1_tscutdb.v3_resources). `trim | lower` first, exactly as
     bcceCommon.search.searchType's cp arm does; a case-mismatched comparison would fall
     through silently to the -es9 arm.

  WHY A SUFFIX AND NOT A REPOSITORY VALUE. bcceCommon.resolveImage resolves
  `$image.repository | default $root.Chart.Name`, and Chart.Name for this subchart is
  LITERALLY the string `bcce-cms`. MEASURED: emptying the chart default and relaxing
  charts/bcce-cms/values.schema.json renders rc=0 with the value genuinely absent -- and
  the image STILL comes out `bcce-cms`, because the Chart.Name fallback swallows the gap.
  That approach is a no-op that measures as success. A suffix composes AFTER the fallback
  and therefore cannot be swallowed by it, and it needs no schema change because the
  default stays non-empty.

  Parameters: chart context (.) -- the SUBCHART's context, as supplied by
    bcceCommon.resolveImage's $root. Returns "" for every subchart but bcce-cms.
    That Chart.Name test is load-bearing, not defensive: the call-site guard is
    `eq $repoBase $root.Chart.Name`, which is true for EVERY subchart at its own default,
    so without this test every service image would acquire the suffix.
  Returns: "", "-es9" or "-os". Never fails.
*/ -}}
{{- define "bcceCommon.cmsImageVariantSuffix" -}}
{{- if eq .Chart.Name "bcce-cms" -}}
{{- if eq (include "bcceCommon.installMode" .) "cp" -}}
{{- if eq (include "bcceCommon.search.present" .) "true" -}}
{{- $cfg := dig "cp" "resources" "searchconfig" dict (.Values.global | default dict) | default dict -}}
{{- if eq (get $cfg "engine" | default "" | toString | trim | lower) "opensearch" -}}
-os
{{- else -}}
-es9
{{- end -}}
{{- end -}}
{{- end -}}
{{- end -}}
{{- end -}}

{{- /*
  bcceCommon.resolveImage
  Resolves the full container image string with precedence:
  1. chart.image.registry > bcceCommon.effectiveImageRegistry (for registry), which is
     global.imageRegistry > cp-injected global.cp.containerRegistry > "" (BCCE-6322)
  2. tag via bcceCommon.imageTag — chart.image.tag > global.imageTag, else FAIL
     (BCCE-6027: no Chart.AppVersion fallback; see that helper for why)
  3. chart.image.repository (required, defaults to Chart.Name), then — for bcce-cms in cp
     mode ONLY, and only when the base is still the unmodified chart name — plus
     bcceCommon.cmsImageVariantSuffix, which follows the operator's Search Engine choice
     (BCCE-6322). Empty for every other subchart, every other mode, and every
     operator-supplied repository.

  Prefer bcceCommon.image over calling this directly for a main container — it is the
  one entry point all nine subcharts use, and it supplies the dict correctly.

  Parameters: context dict with keys:
    - context: chart context (.)
    - image: chart-level image config (.Values.image)
    - helperName: (optional) if provided, resolve from global.helperImages.<helperName>
  
  Returns: full image string "registry/repository:tag" or "repository:tag" if no registry
  
  Usage:
    {{ include "bcceCommon.resolveImage" (dict "context" . "image" .Values.image) }}
    {{ include "bcceCommon.resolveImage" (dict "context" . "image" .Values.image "helperName" "helperUtility") }}
*/ -}}
{{- define "bcceCommon.resolveImage" -}}
{{- $root := .context -}}
{{- $global := $root.Values.global | default dict -}}
{{- $image := .image | default dict -}}
{{- $helperName := .helperName | default "" -}}
{{- /* BCCE-6322: ONE registry resolver, computed once and used by BOTH arms below.
       It already carries global.imageRegistry as its top tier, so every `default
       $effectiveRegistry` here is a strict superset of the `default
       $global.imageRegistry` it replaced -- the cp-injected tier only ever applies
       where the old expression resolved to the empty string. */ -}}
{{- $effectiveRegistry := include "bcceCommon.effectiveImageRegistry" $root -}}

{{- /* If helperName provided, resolve from chart.helperImages > global.helperImages */ -}}
{{- if ne $helperName "" -}}
  {{- /* Check chart-level helperImages first */ -}}
  {{- $chartHelperImages := $root.Values.helperImages | default dict -}}
  {{- $chartHelperImage := (index $chartHelperImages $helperName) | default dict -}}
  {{- if or $chartHelperImage.registry $chartHelperImage.repository $chartHelperImage.tag -}}
    {{- /* Chart-level helper image found */ -}}
    {{- $registry := $chartHelperImage.registry | default "" -}}
    {{- $repository := $chartHelperImage.repository | default "" -}}
    {{- $tag := $chartHelperImage.tag | default "" -}}
    {{- if $registry -}}
      {{- printf "%s/%s:%s" $registry $repository $tag -}}
    {{- else -}}
      {{- printf "%s:%s" $repository $tag -}}
    {{- end -}}
  {{- else -}}
    {{- /* Fall back to global helperImages */ -}}
    {{- $helperImages := $global.helperImages | default dict -}}
    {{- $helperImage := (index $helperImages $helperName) | default dict -}}
    {{- /* BCCE-5919: same missing global.imageRegistry fallback as
           bcceCommon.helperUtilityImage — see the note there.
           BCCE-6322: that fallback is now bcceCommon.effectiveImageRegistry. */ -}}
    {{- $registry := $helperImage.registry | default $effectiveRegistry | default "" -}}
    {{- $repository := $helperImage.repository | default "" -}}
    {{- $tag := $helperImage.tag | default "" -}}
    {{- if or $repository $tag -}}
      {{- if $registry -}}
        {{- printf "%s/%s:%s" $registry $repository $tag -}}
      {{- else -}}
        {{- printf "%s:%s" $repository $tag -}}
      {{- end -}}
    {{- else -}}
      {{- /* Use default busybox as fallback */ -}}
      {{- printf "busybox:1.35" -}}
    {{- end -}}
  {{- end -}}
{{- else -}}
  {{- /* Standard image resolution from chart or global (BCCE-6322: the global tier
         is bcceCommon.effectiveImageRegistry, not a bare global.imageRegistry read) */ -}}
  {{- $registry := $image.registry | default $effectiveRegistry -}}
  {{- /* BCCE-6322: the CMS search-client variant is a SUFFIX on the resolved base, not a
         repository value -- see bcceCommon.cmsImageVariantSuffix above for why a value
         cannot work here (the Chart.Name fallback on the very next expression swallows it).
         It returns "" for every subchart but bcce-cms and for every mode but cp.

         THE `eq $repoBase $root.Chart.Name` GUARD IS NOT OPTIONAL. Without it a base that
         ALREADY carries a variant double-suffixes to `bcce-cms-es9-es9`, an image that
         exists in no registry -- and the CP recipe shipped exactly that literal until this
         ticket, so the two changes are a coupled pair.

         WHY A NAME TEST AND NOT A PROVENANCE TEST, recorded here so nobody "fixes" it into
         one: MEASURED, Helm CANNOT distinguish a subchart value the operator set explicitly
         from the chart's own default. A three-arm provenance probe found "unset" and
         "explicitly set to the default" identical on every signal available to a template
         (hasKey, .Files, .Release, .Chart) while a control arm differed. So this test does
         conflate "the operator typed bcce-cms" with "nobody said anything" -- and that is
         HARMLESS in this value space: in cp, plain `bcce-cms` is the es8 client, which CP
         does not support, so promoting it is right either way; in standalone the suffix is
         empty, so it is a no-op. The only state it overrides is standalone + opensearch +
         a deliberate `bcce-cms`, which is a broken combination regardless.

         $repoBase is NOT itself stringified -- it is passed to the same printf as before,
         so a non-string value renders exactly as it did. Only the COMPARISON is stringified,
         because `eq` on mismatched types is a render error and this guard must not be able
         to introduce one. */ -}}
  {{- $repoBase := $image.repository | default $root.Chart.Name -}}
  {{- $repository := ternary (printf "%s%s" $repoBase (include "bcceCommon.cmsImageVariantSuffix" $root)) $repoBase (eq ($repoBase | toString) $root.Chart.Name) -}}
  {{- $tag := include "bcceCommon.imageTag" $root -}}
  {{- if and $registry $repository $tag -}}
    {{- printf "%s/%s:%s" $registry $repository $tag -}}
  {{- else if and $repository $tag -}}
    {{- printf "%s:%s" $repository $tag -}}
  {{- else -}}
    {{- printf "%s" $repository -}}
  {{- end -}}
{{- end -}}
{{- end -}}

{{- /*
  bcceCommon.helperImage
  Convenience helper to resolve a specific named helper image from global.helperImages
  
  Parameters: context dict with keys:
    - context: chart context (.)
    - name: helper name (e.g., "helperUtility", "schemaChecker")
  
  Returns: full image string "registry/repository:tag"
  
  Usage:
    {{ include "bcceCommon.helperImage" (dict "context" . "name" "helperUtility") }}
*/ -}}
{{- define "bcceCommon.helperImage" -}}
{{- include "bcceCommon.resolveImage" (dict "context" .context "helperName" .name) -}}
{{- end -}}

{{- /*
  bcceCommon.effectiveExternalHost
  Returns the effective external host with precedence:
  1. chart.service.externalAccess.host
  2. chart.externalHost
  3. global.externalHost
  4. empty string
  
  Parameters: chart context (.)
  Returns: external host string (may be empty)
*/ -}}
{{- define "bcceCommon.effectiveExternalHost" -}}
{{- $root := . -}}
{{- $service := $root.Values.service | default dict -}}
{{- $externalAccess := $service.externalAccess | default dict -}}
{{- $chartHost := .Values.externalHost | default "" -}}
{{- $serviceHost := $externalAccess.host | default "" -}}
{{- if ne $serviceHost "" -}}
  {{- $serviceHost -}}
{{- else if ne $chartHost "" -}}
  {{- $chartHost -}}
{{- else -}}
  {{- $root.Values.global.externalHost | default "" -}}
{{- end -}}
{{- end -}}


{{- /*
  bcceCommon.registrySecret was REMOVED (BCCE-6027, audit A5).

  It rendered a per-subchart dockerconfigjson Secret, gated on
  chart.registryCredentials.create -- a tier BCCE-6009 removed and
  bcceCommon.assertRemovedValues now hard-rejects, so the gate could never open and the
  helper could never emit. Its three callers (bcce-cas, bcce-pmp, fsrest
  templates/secret-registry.yaml) went with it, as did the four subcharts that inlined
  the same manifest behind bcceCommon.shouldCreateRegistrySecret.

  There is exactly one registry Secret THIS CHART CREATES, produced by the umbrella's
  templates/secret-registry.yaml, because a BCCE instance pulls from one registry and so
  needs one credential. Point every pod at it with bcceCommon.registrySecretName, or name
  your own with global.registryCredentials.existingSecret.

  ⚠ "ONE CREDENTIAL" IS ABOUT WHAT THIS CHART CREATES, NOT ABOUT HOW MANY ENTRIES LAND IN
  imagePullSecrets (BCCE-6322). In cp mode bcceCommon.mergedImagePullSecrets also appends
  global.cp.containerRegistry.secret -- a Secret the Data Plane owns and the orchestrator
  injects the NAME of, which this chart neither creates nor could. It is deduped against
  the above, so the common case is still a single entry; a pod carries two only when an
  operator has additionally asked for a chart-created or existing Secret of a different
  name. The invariant that holds is "one registry per instance", which is also why
  bcceCommon.effectiveImageRegistry returns one string.
*/ -}}

{{/*
================================================================================
  ARTIFACT DELIVERY HELPERS  (BCCE-5909 / S-ArtifactDelivery)
  SPLIT PER ARTIFACT KIND IN BCCE-5896 — read this before adding a mode.

  Protocols and supplements are delivered INDEPENDENTLY, each with its own mode:

    global.protocolDeliveryMode     imageVolume | initContainer
    global.supplementDeliveryMode   imageVolume | initContainer | artifactManager

      imageVolume     — Kubernetes image volumes (containerd CRI, k8s >= 1.35). DEFAULT for both.
      initContainer   — init containers + emptyDir (works everywhere, incl. Docker Desktop).
      artifactManager — SUPPLEMENTS ONLY. An init container fetches user-uploaded files from the
                        DP's Artifact Manager over HTTP. See bcceCommon.supplementInitContainers.

  WHY TWO MODES AND SIX HELPERS RATHER THAN ONE MODE AND THREE (BCCE-5896).
  There used to be a single `global.artifactDeliveryMode` and three helpers that each ranged over
  protocols AND supplements. Adding `artifactManager` as a third value on that shared key would
  have broken protocols SILENTLY, because the three helpers disagree about what "not imageVolume"
  means: the volumes helper emits emptyDir for ANY non-imageVolume mode, the init-container helper
  was gated on `eq $mode "initContainer"` and would have emitted NOTHING, and the mounts helper
  mounts regardless. Net effect of the obvious one-line change: every protocol mounts an EMPTY
  DIRECTORY and disappears, with no error and no log line.

  Failing loudly instead was not an answer either. One global mode cannot express "supplements
  from Artifact Manager, protocols from images", which is the ordinary case for any instance that
  both uploads a JDBC driver and selects a protocol — that instance simply could not render.

  Splitting the key dissolves both problems at once: `artifactManager` is not a word the protocol
  vocabulary knows, so the invalid combination cannot be spelt. Keep it that way. If a future mode
  applies to only one kind, add it to that kind's vocabulary alone.

  `global.artifactDeliveryMode` is RETIRED and hard-fails via bcceCommon.assertRemovedGlobals —
  it is not read anywhere below. Setting it is an error, not a silent no-op, because a values file
  carrying it looks exactly as correct as one that does not.

  Each helper accepts a dict parameter naming only the kind it serves:
    dict "ctx" <subchart context> "protocols"   <list>
    dict "ctx" <subchart context> "supplements" <list>
  Callers resolve the lists locally, so a service that uses no protocols passes an empty list and
  gets no spurious volumes.

  CALL ORDER — REWRITTEN BY BCCE-6323, AND THE OLD GUARANTEE IS DELIBERATELY GONE.
  Until BCCE-6323 this header said that every call site emits the protocol helper BEFORE its
  supplement twin, preserving byte-identical output against the pre-split chart. That was true
  and it is no longer the contract, so do not "restore" it.

  In bcce-cms, bcce-is and bcce-ps the two blocks are now emitted at DIFFERENT PLACES:

    supplementInitContainers  FIRST, at the top of initContainers:
    protocolInitContainers    where the combined pair used to be, last

  because check-db-connectivity and check-db-schema read their JDBC driver out of the supplement
  mount, and init containers run in order — so a supplement block emitted last cannot deliver
  anything those probes can see. The helper image no longer bundles a driver (BCCE-6323), which
  turned that ordering from cosmetic into load-bearing. Splitting the pair makes the dependency
  explicit rather than an accident of shared emission; protocols have no such dependency and
  stay put, which keeps their rendered output unchanged.

  The five other subcharts still emit the pair together and in the old order.

  CONSEQUENCE FOR THE RENDER TESTS: baselines for cms/is/ps MOVE on this change. A diff there is
  the expected result, not a regression — assert the new order, do not restore the old one.
================================================================================
*/}}

{{- /*
  bcceCommon.artifactImage -- THE single assembler for a protocol or supplement image
  reference (BCCE-6322 round 6). Sibling of bcceCommon.resolveImage, which does the same
  job for the SERVICE images; this one serves the four ARTIFACT call sites:

    bcceCommon.protocolVolumes          imageVolume   -> image.reference
    bcceCommon.supplementVolumes        imageVolume   -> image.reference
    bcceCommon.protocolInitContainers   initContainer -> image
    bcceCommon.supplementInitContainers initContainer -> image

  WHY IT EXISTS. Until this round an artifact entry carried a pre-composed `.image`, and the
  thing that composed it was the provisioning wizard -- in the browser, BEFORE the orchestrator
  injects global.cp.containerRegistry on the provision POST. So the wizard glued
  <registry>/<repo>:<tag> out of two pieces and an empty string, and wrote the result into the
  recipe. MEASURED on instance estest1 (dp2-my-ns, 2026-10-11): every chart-composed image on
  the pod carried the registry and the one browser-composed image did not --
  `bcce-protocol-ezcomm:1.8.0.007-CP-T01`, Init:ImagePullBackOff. The fix is not to teach the
  wizard the registry; it is to delete the middle assembly step. The recipe now carries `repo`
  and `tag` as separate keys and THIS define is the only place the three pieces meet.

  `.image` IS GONE, NOT DEPRECATED (decision D1). There is no fallback and no escape hatch,
  and the thing that is deliberately given up with it is the PER-ARTIFACT registry override:
  global.imageRegistry is one string for the whole instance, and putting a registry inside
  `repo` composes <cpreg>/<their-registry>/<repo>:<tag>. In cp mode the operator-supplied-bundle
  case is served by supplementDeliveryMode=artifactManager instead, and a foreign registry would
  carry no credential anyway -- cp keys the pull secret to global.cp.containerRegistry.secret
  (bcceCommon.mergedImagePullSecrets). Statements elsewhere in this tree asserted the opposite
  and were rewritten in the SAME commit -- the chart-level `image.registry` fail message below,
  the same sentence repeated in all EIGHT subchart values.yaml files, SUPPLEMENTS.md section 6,
  and the helm-unittest case that grades that fail message verbatim. If you are re-adding a
  per-artifact registry, start there rather than here.

  REGISTRY RESOLUTION IS DELEGATED, NOT REIMPLEMENTED (decision D4): bcceCommon.
  effectiveImageRegistry already holds the precedence (global.imageRegistry > cp-injected
  global.cp.containerRegistry.url[/repository] > ""), and a second copy of a precedence rule is
  the exact shape of BCCE-5919 and BCCE-6027 -- one copy learns about a new tier and the others
  do not.

  THE cp ARM FAILS THE RENDER (decision D2), and that is the point of the round. With no
  registry resolvable, an unqualified `repo:tag` is a plausible-looking image that does not
  exist: helm exits 0, the release reports deployed, and the kubelet ImagePullBackOffs minutes
  later with no line in the render naming the cause. That is the BCCE-6027 precedent (it removed
  a Chart.AppVersion fallback for this reason) and it is literally the defect this round fixes.

  ⚠ D2 IS A PARTIAL GUARD AND MUST NOT BE READ AS CLOSING THE CLASS. bcceCommon.resolveImage
  resolves the SERVICE registry as `$image.registry | default $effectiveRegistry` and does NOT
  fail when that is empty, in cp mode or any other -- MEASURED, a cp render with no registry
  anywhere emits every service image bare at rc=0. So after this round a registry-less cp
  install hard-fails IF the instance selected a protocol or an image-backed supplement, and
  still renders silently ImagePullBackOff-bound service images if it did not. Extending the same
  check to services is a real improvement and a separate one: effectiveImageRegistry's own
  header promises "Never fails", so making it fail is a contract change with its own sweep.

  STANDALONE STAYS PERMISSIVE (decision D3). With nothing resolved it emits `repo:tag`
  unqualified, because Docker Hub or a local daemon is a legitimate standalone source. CP never
  is, which is why the gate is on installMode and not on "did we find a registry".

  Parameters: dict "ctx" <subchart context> "kind" "protocol"|"supplement" "entry" <one entry>
    ctx    -- the SUBCHART context, i.e. the same `.` the calling helper received as .ctx.
              ⚠ Two of the four callers reach the context inline as `.ctx.Values.global` and
              bind no $ctx of their own; they bind one now. Inside the `range` that iterates the
              entries, `.` is the ENTRY, so `.ctx` there is a nil lookup -- pass the bound $ctx
              (or $.ctx, since $ is the define's own argument).
    kind   -- used ONLY in the diagnostics, and it is spelled singular: the messages build
              `global.<kind>s[]` from it.
    entry  -- one element of global.protocols[] / global.supplements[].
  Returns: a fully qualified reference, or `repo:tag` in standalone with no registry.
  FAILS when: id/repo/tag is missing on the entry, or installMode=cp with no resolvable
  registry. It never returns an empty string and never returns a bare repo with no tag.
*/ -}}
{{- define "bcceCommon.artifactImage" -}}
{{- $ctx  := .ctx -}}
{{- $kind := .kind -}}
{{- $e    := .entry | default dict -}}
{{- $id   := required (printf "BCCE: a %s entry in global.%ss[] has no `id`. Every entry needs one -- it names the volume, the init container and the mount subdirectory, so an entry without it cannot be rendered or told apart from its neighbours." $kind $kind) $e.id -}}
{{- $repo := required (printf "BCCE: %s %q has no `repo`. An artifact is named by `repo` + `tag` and the chart composes the registry itself (BCCE-6322); a pre-composed `image` key is no longer read by anything in this chart. The CP catalog supplies `repo` and the provisioning wizard passes it through unglued -- if you are hand-editing a recipe in the wizard's step-3 editor, write the bare repository name, e.g. `repo: %s` with `tag: <build>`, and do NOT put a registry in it (the registry is prefixed here and you would get <registry>/<yours>/<repo>)." $kind $id (ternary (printf "bcce-protocol-%s" $id) "bcce-supplements" (eq $kind "protocol"))) $e.repo -}}
{{- $tag  := required (printf "BCCE: %s %q has no `tag`. An artifact is named by `repo` + `tag` (BCCE-6322); set `tag: <build>` on this entry -- it is the catalog's `imageTag` for the version you selected, e.g. 1.8.0.007-CP-T01, and it is a separate key from `version`, which names the protocol CONTRIBUTION and appears in the mount path." $kind $id) $e.tag -}}
{{- $reg  := include "bcceCommon.effectiveImageRegistry" $ctx -}}
{{- if $reg -}}
{{- printf "%s/%s:%s" $reg $repo $tag -}}
{{- else if eq (include "bcceCommon.installMode" $ctx) "cp" -}}
{{- fail (printf "BCCE (installMode=cp): cannot resolve a container registry for %s %q, so `%s:%s` would be pulled from Docker Hub and ImagePullBackOff. The render is stopped here deliberately rather than emitting a name that does not exist (BCCE-6322 D2, BCCE-6027 precedent). Fix EITHER by setting `global.imageRegistry`, OR by ensuring the orchestrator injected `global.cp.containerRegistry.url` (and `.repository`) -- it does that on the provision POST, so an absent block means this recipe never went through the orchestrator. In standalone mode an unqualified reference is legal and this check does not apply." $kind $id $repo $tag) -}}
{{- else -}}
{{- printf "%s:%s" $repo $tag -}}
{{- end -}}
{{- end -}}

{{/*
bcceCommon.protocolVolumes
One volume per protocol.
imageVolume mode   → image: volumes.
initContainer mode → emptyDir: volumes (populated by bcceCommon.protocolInitContainers).

This helper is where global.protocolDeliveryMode is VALIDATED, for the same reason the combined
helper validated there: it is called by every subchart that can carry protocols, so an invalid
value cannot slip past by virtue of some other helper not running.
*/}}
{{- define "bcceCommon.protocolVolumes" -}}
{{- $ctx := .ctx -}}
{{- $protocols := .protocols | default list -}}
{{- $global := $ctx.Values.global | default dict -}}
{{- $mode := $global.protocolDeliveryMode | default "imageVolume" -}}
{{- if and (ne $mode "imageVolume") (ne $mode "initContainer") -}}
  {{- fail (printf "global.protocolDeliveryMode must be 'imageVolume' or 'initContainer', got: '%s'. Note artifactManager is a SUPPLEMENT-only mode (global.supplementDeliveryMode) — protocols ship as OCI images and have no Artifact Manager arm." $mode) -}}
{{- end -}}
{{- if eq $mode "imageVolume" -}}
{{- range $protocols }}
- name: protocol-{{ required "protocol .id is required" .id }}
  image:
    reference: {{ include "bcceCommon.artifactImage" (dict "ctx" $ctx "kind" "protocol" "entry" .) | quote }}
    pullPolicy: {{ .pullPolicy | default "IfNotPresent" }}
{{- end }}
{{- else }}
{{- range $protocols }}
- name: protocol-{{ required "protocol .id is required" .id }}
  emptyDir: {}
{{- end }}
{{- end }}
{{- end -}}

{{/*
bcceCommon.supplementVolumes
One volume per supplement.
imageVolume mode     → image: volumes.
initContainer mode   → emptyDir, filled by an init container copying out of the supplement image.
artifactManager mode → emptyDir, filled by an init container FETCHING from Artifact Manager.

The last two share the emptyDir branch deliberately: the difference between them is entirely in
WHO FILLS the directory, not in what the pod mounts. Keeping the mount identical across all three
modes is the property that lets bcce-artifacts-lib.sh stay unaware of delivery.
*/}}
{{- define "bcceCommon.supplementVolumes" -}}
{{- $ctx := .ctx -}}
{{- $supplements := .supplements | default list -}}
{{- $global := $ctx.Values.global | default dict -}}
{{- $mode := $global.supplementDeliveryMode | default "imageVolume" -}}
{{- if not (has $mode (list "imageVolume" "initContainer" "artifactManager")) -}}
  {{- fail (printf "global.supplementDeliveryMode must be 'imageVolume', 'initContainer' or 'artifactManager', got: '%s'" $mode) -}}
{{- end -}}
{{- if eq $mode "imageVolume" -}}
{{- range $supplements }}
- name: supplement-{{ required "supplement .id is required" .id }}
  image:
    reference: {{ include "bcceCommon.artifactImage" (dict "ctx" $ctx "kind" "supplement" "entry" .) | quote }}
    pullPolicy: {{ .pullPolicy | default "IfNotPresent" }}
{{- end }}
{{- else }}
{{- range $supplements }}
- name: supplement-{{ required "supplement .id is required" .id }}
  emptyDir: {}
{{- end }}
{{- end }}
{{- end -}}

{{/*
bcceCommon.protocolInitContainers
Emits nothing in imageVolume mode.
In initContainer mode emits one init container per protocol.
Each init container copies the artifact payload from the image into the emptyDir
so the main container finds files at the same path regardless of delivery mode.

The copy is EXEC form — command: ["cp","-r",<src>,<dst>] — deliberately NOT
`sh -c "cp -r ..."`. protocols[].version is written by the CP provisioning wizard
and lands in <src> uninterpreted; under a shell, version: "1.0; <cmd> #" executes
<cmd> in the pod, and `sh -c` reports the LAST command's status, so it can execute
and still exit 0. Nothing upstream stops it: id is self-limiting because it also
becomes a volume name that admission checks against DNS-1123, but version has no
such backstop and no schema pattern.

Two limits, so this is not read as more than it is:
  * It closes command INJECTION only. version: "1.0/../../.." is still a valid
    single argument and still copies the wrong directory. Only a schema pattern
    on version closes that — hazard-7 follow-up ticket, not this commit. Note
    initContainer mode also loses an admission backstop imageVolume mode has:
    Kubernetes rejects ".." in subPath, and this mode emits no subPath.
  * It removes the /bin/sh requirement on artifact images but NOT the cp
    requirement, so a FROM scratch artifact image still will not work here.
*/}}
{{/*
bcceCommon.joinBlocks
Joins pre-rendered YAML blocks with a newline, dropping the empty ones.

Call with a LIST of rendered strings, and pipe the result through nindent:

  {{- include "bcceCommon.joinBlocks" (list (trim (include "A" $a)) (trim (include "B" $b))) | nindent 8 }}

WHY THIS EXISTS. The obvious `printf "%s%s" (include "A" ...) (include "B" ...)`
concatenates with NO separator, which is only safe while every block happens to
render with a trailing newline. protocolInitContainers does not -- it closes on
`{{- end -}}`, whose left-chomp eats the final newline -- so the next block's
`- name:` landed on the same line as `readOnlyRootFilesystem: false`, yielding
`false- name: ...` and the YAML error "mapping values are not allowed in this
context".

That only reproduces when BOTH blocks are non-empty, which is why it stayed
hidden: it needs protocolDeliveryMode=initContainer (forced wherever OCI image
volumes are unavailable -- e.g. Docker Desktop's cri-dockerd, where imageVolume
can never work) TOGETHER WITH supplements present. The imageVolume default used
in CI and on kind leaves the protocol block empty, so concatenation looked fine.

compact drops whichever block is empty, so the one-block and no-block cases emit
exactly what the old printf did. Do not "simplify" this back to printf.
*/}}
{{- define "bcceCommon.joinBlocks" -}}
{{- compact . | join "\n" -}}
{{- end -}}

{{- define "bcceCommon.protocolInitContainers" -}}
{{- $protocols := .protocols | default list -}}
{{- $ctx := .ctx -}}
{{- $global := .ctx.Values.global | default dict -}}
{{- $mode := $global.protocolDeliveryMode | default "imageVolume" -}}
{{- if eq $mode "initContainer" -}}
{{- range $protocols }}
- name: init-protocol-{{ required "protocol .id is required" .id }}
  image: {{ include "bcceCommon.artifactImage" (dict "ctx" $ctx "kind" "protocol" "entry" .) | quote }}
  # BCCE-6027 (A6): entry > global.imagePullPolicy > IfNotPresent. The per-entry tier is
  # kept -- an artifact image and the service images are separate build streams, so one can
  # legitimately need Always while the others are IfNotPresent -- but it no longer skips
  # straight to the default when unset, which is what made these containers ignore an
  # air-gapped install's global Never.
  # ⚠ BCCE-6322: the per-entry tier is pullPolicy ONLY. The per-artifact REGISTRY override
  # went with the `.image` key -- every artifact now resolves its registry through
  # bcceCommon.artifactImage, i.e. the same one the services use.
  imagePullPolicy: {{ include "bcceCommon.imagePullPolicy" (dict "ctx" $ctx "local" (.pullPolicy | default "")) }}
  # Copies protocol payload (mirrors subPath: opt/tibco/bcce-protocol/<id> used in
  # imageVolume mode) into the emptyDir so the artifacts lib finds it.
  # VERSION-LESS since buildpack d8c6d5d ("removed the VERSION of the path") — payload
  # now sits directly under <id>. MUST stay in step with the subPath below; if these two
  # ever disagree, one delivery mode silently installs nothing.
  # Exec form, not `sh -c` — .id is caller-supplied. See the helper header.
  command:
    - cp
    - -r
    - {{ printf "/opt/tibco/bcce-protocol/%s/." (required "protocol .id is required" .id) | quote }}
    - {{ printf "/mnt/protocol-%s/" .id | quote }}
  volumeMounts:
    - name: protocol-{{ .id }}
      mountPath: /mnt/protocol-{{ .id }}
  resources:
    requests:
      cpu: 100m
      memory: 64Mi
    limits:
      cpu: 200m
      memory: 128Mi
  {{- /*
    BCCE-6027 (P1-T19): hardening only, no identity. These fields are container-ONLY
    -- a pod cannot express them and a container does not inherit them -- so without
    this block these init containers have no hardening at all, and PSA `restricted`
    requires the first two explicitly on EVERY container.

    This one is easy to miss and was: it renders only under
    global.artifactDeliveryMode=initContainer AND a non-empty protocols list, which no
    render fixture sets, so it is invisible to the default test sweep. A guard that
    only walks the standard fixtures will not cover it.

    NO identity, deliberately, and here that is a stronger statement than elsewhere:
    the artifact image (named by `repo` + `tag` since BCCE-6322) is an arbitrary
    caller-supplied image whose uid this chart cannot know. Inheriting the pod's is
    the only defensible default -- pinning a uid here
    would be a guess, and the wrong guess is a CrashLoop. Hardening is safe precisely
    because it is identity-independent.

    BCCE-6375: the root filesystem is read-only too, and that is identity-independent
    in the same way -- the exec-form `cp` writes only into the mounted emptyDir, so it
    needs no /tmp whatever the artifact image contains.
  */}}
  securityContext:
    allowPrivilegeEscalation: false
    capabilities:
      drop:
        - ALL
    readOnlyRootFilesystem: true
{{- end }}
{{- end }}
{{- end -}}

{{/*
bcceCommon.supplementInitContainers
Emits nothing in imageVolume mode.

initContainer mode   — one init container per supplement, copying the payload out of the
                       supplement OCI image into the emptyDir.
artifactManager mode — one init container per supplement, FETCHING the user's uploaded files
                       from the DP's Artifact Manager into the same emptyDir. See the header
                       on that arm below for the path model and its two hazards.

Both arms land files at the identical mountPath, so bcce-artifacts-lib.sh ingests without
knowing or caring which one ran.
*/}}
{{- define "bcceCommon.supplementInitContainers" -}}
{{- $supplements := .supplements | default list -}}
{{- $ctx := .ctx -}}
{{- $global := .ctx.Values.global | default dict -}}
{{- $mode := $global.supplementDeliveryMode | default "imageVolume" -}}
{{- if eq $mode "initContainer" -}}
{{- range $supplements }}
- name: init-supplement-{{ required "supplement .id is required" .id }}
  image: {{ include "bcceCommon.artifactImage" (dict "ctx" $ctx "kind" "supplement" "entry" .) | quote }}
  # BCCE-6027 (A6): entry > global.imagePullPolicy > IfNotPresent, as above.
  imagePullPolicy: {{ include "bcceCommon.imagePullPolicy" (dict "ctx" $ctx "local" (.pullPolicy | default "")) }}
  # Copies supplement payload (mirrors subPath: opt/tibco/bcce-supplements used in
  # imageVolume mode) into the emptyDir so the artifacts lib finds it.
  # Exec form, for the same reason as the protocol init container above.
  command:
    - cp
    - -r
    - /opt/tibco/bcce-supplements/.
    - {{ printf "/mnt/supplement-%s/" .id | quote }}
  volumeMounts:
    - name: supplement-{{ .id }}
      mountPath: /mnt/supplement-{{ .id }}
  resources:
    requests:
      cpu: 100m
      memory: 64Mi
    limits:
      cpu: 200m
      memory: 128Mi
  {{- /* BCCE-6027 (P1-T19): hardening only, no identity -- see the protocol init container above.
         BCCE-6375: read-only root, no /tmp -- the copy writes only into the mounted emptyDir. */}}
  securityContext:
    allowPrivilegeEscalation: false
    capabilities:
      drop:
        - ALL
    readOnlyRootFilesystem: true
{{- end }}
{{- else if eq $mode "artifactManager" -}}
{{- /*
  ARTIFACT MANAGER ARM (BCCE-5896). Delivers the files a user uploaded through the CP
  provisioning wizard into the same emptyDir the other arms fill, over plain HTTP, at every pod
  start. No new DP-side component: AM is already on the DP because BCCE declares
  dependsOn INTEGRATIONCORE, and the orchestrator auto-provisions it.

  FETCH-THEN-VERIFY, IN THREE PHASES. Every GET is checked against an md5 that came from the
  VALUES, so the pod asserts "present AND matching" rather than merely "present":

    phase 1  GET each file, digest it, compare. A failed fetch OR a mismatch is a MISS.
    phase 2  on any miss, POST /v1/artifacts so AM fetches from the Control Plane.
    phase 3  GET each file again and re-verify. Anything still wrong now fails the pod.

  AM ONLY EVER HOLDS WHAT SOMETHING TOLD IT TO FETCH.
  This arm used to be a straight download, because the wizard published into AM before the
  instance was provisioned. That pre-provision hop is switched off: the pod performs the whole
  delivery itself, which is what makes a supplement survive an AM that was re-created, a DP
  rebuilt from scratch, or a recipe replayed later. Measured shape of the gap it closes: the
  jar was staged on the CP file server, nothing told AM to pull it, AM's BCCE tree was `[]`,
  the GET answered 500 and the pod sat in Init:Error.

  AM'S TWO ENDPOINTS ARE NOT SYMMETRIC, AND THAT ASYMMETRY IS THE WHOLE DESIGN:

    GET  /v1/files?targetPath=…   a pure READ of something AM ALREADY holds.
    POST /v1/artifacts            the TRIGGER — "go to cp-proxy + connection.path +
                                  artifact.path + filename, fetch these, store under
                                  targetPath". The ONLY thing that makes AM pull.

  So the script is: GET every file; if ANY is missing OR does not match its digest, POST to have
  AM fetch them from the Control Plane; GET and re-verify. A second miss fails the pod. The POST
  is re-issued on every pod start that finds a gap, which is deliberate — it is the recovery
  path, not a one-off.

  ⚠️ THE POST BODY CARRIES NAMES ONLY. AM's `files` is a list of bare filenames that it
  concatenates onto its source URL. The digests are OURS — AM neither checks nor stores them —
  so $names below is built from the entries rather than passing `.files` straight through.
  Passing `.files` now would put JSON objects where AM expects strings.

  WHY THE DIGESTS COME FROM THE VALUES (BCCE-5896 t36). `files` entries are {name, md5} pairs,
  not bare names. The md5 is computed by the CP web-server as the upload streams in (formidable
  `hashAlgorithm: 'md5'`, upload-operations.storeUploadedFiles) and the wizard writes it into the
  recipe, so the yardstick arrives from OUTSIDE the fetched set — which is the only place it can
  come from. supplements.json cannot vouch for itself: it is one of the files being fetched, and
  whatever damaged the jar would have damaged the manifest identically.

  It closes two holes `curl -f` structurally cannot see, because in both of them THE GET SUCCEEDS
  and only the bytes are wrong:
    * AM STORED AN ERROR PAGE. The leading-slash trap described below — cp-proxy answers 401, AM
      saves that 14-byte body AS THE ARTIFACT and still replies 200 "artifacts download
      completed". The file is present, readable, and not a jar.
    * STALE BYTES UNDER A REUSED INSTANCE NAME — a hole D-G itself opened. AM's path is keyed on
      the INSTANCE NAME, and phase 2 only runs when phase 1 misses. Delete instance `foo`,
      recreate `foo`, upload a DIFFERENT jar under the SAME filename: phase 1 reads yesterday's
      file, the POST never fires, and the old driver is served silently forever. Before D-G the
      wizard re-published on every provision, so this could not arise.

  A phase-1 mismatch is therefore a MISS, handled exactly like an absent file — it falls through
  to the POST and must not fail the pod, because it is the ordinary stale-bytes case and the
  re-fetch is its remedy. Only a mismatch that SURVIVES the re-fetch is fatal, and it carries a
  different diagnosis (AM holds the wrong bytes) from an absent one (AM holds nothing).

  `md5sum` is in the service image — curl, jq, md5sum, sha256sum, awk and sed were all measured
  present in the live 1.8.0 image. It prints `<hash>  <path>`, so field 1 is the digest; both
  sides are lowercase hex from the same algorithm, so a plain string compare is the whole test.
  No case folding, and no jq in the hot path.

  THE PATH, AND WHY name/version ARE CONSTANTS.

      http://artifactmanager.<ns>.svc.cluster.local:7813/v1/files
        ?targetPath=<dataplaneId>/user/bcce/supplements/<instance>/<id>/current/<file>
                    └── AM's own EFS root is prepended by AM ──┘ └─name─┘ └version┘

  AM ALWAYS pastes `name` and `version` into the stored path — they are AM's requirement, not
  BCCE's, and it offers no way to omit them. Per-instance isolation is already carried by the
  <instance> segment, so the two spare segments have no job left: `name` is pinned to the entry
  id and `version` to the literal `current`. The CP web-server writes exactly the same two
  literals in its own /v1/artifacts payload (routes/files.js, AM_ARTIFACT_VERSION). They are a
  SHARED CONSTANT ACROSS TWO REPOS — change one end and the fetch 404s... except it does not
  404, see `curl -f` below.

  ⚠️ THE POST's targetPath IS NOT THE GET's targetPath. AM appends `name/version` itself, so
  the POST names the parent — <dataplaneId>/user/bcce/supplements/<instance>, with NO
  /<id>/current — and the GET names the leaf. Giving the POST the leaf path stores the files
  two levels deeper than the GET looks, and the symptom is identical to not having POSTed at
  all.

  ⚠️ THE LEADING AND TRAILING SLASH ON THE POST's artifact.path ARE LOAD-BEARING. AM builds its
  source URL by naive concatenation — cp-proxy + connection.path + artifact.path + filename.
  Without the leading slash that reads `…/filesbcce-uploads/…`, cp-proxy answers 401
  `Not logged in`, and AM STORES THAT 14-BYTE ERROR PAGE AS THE ARTIFACT while still replying
  `200 {"message":"artifacts download completed"}`. Both slashes are added here, by the
  printf below: `.stagingPath` arrives docroot-relative and bare from the wizard
  (`bcce-uploads/<subscriptionId>/<dataPlaneId>/<uploadId>`, upload-operations.relativePathFor),
  exactly as the web-server's own publish route received it. Do not "normalise" them away.

  ⚠️ `curl -f` IS LOAD-BEARING, NOT TIDINESS. AM answers a missing file with HTTP 500, not 404
  (measured 2026-09-17), and without -f curl writes the error body to the destination and exits
  0 — which would hand the artifacts lib a "jar" containing an error page and no failure anywhere
  in the chain. With -f a bad fetch is a non-zero exit, which phase 1 uses as its probe result
  and phase 3 turns into a failed pod: it stays in Init with the diagnosis in its log instead of
  starting without its JDBC driver. `-f` and the digest check answer different questions and
  neither replaces the other: `-f` is about the TRANSPORT (did AM serve this at all), the digest
  is about the CONTENT (is what it served the file that was uploaded).

  ⚠️ FILENAMES REACH A SHELL. Unlike the copy arms above, this one needs a loop, so exec form is
  not available. `.files[].name` originates in a user's upload, so it is quoted here AND
  constrained by a `pattern` in values.schema.json to [A-Za-z0-9._-] — no slash, no whitespace,
  no shell metacharacter. Both halves are required: the pattern stops path traversal that quoting
  would happily preserve, and the quoting stops anything the pattern is later relaxed to allow.
  If you widen that pattern, re-read this. `.files[].md5` reaches the shell the same way and is
  quoted the same way, on the same reasoning — its `^[a-f0-9]{32}$` is what makes it inert, not
  the fact that it is "just a hash". The POST body sidesteps the question entirely: it is
  composed as JSON by Helm and handed to the shell inside a QUOTED heredoc, which expands
  nothing, so no value in it can be re-read as shell syntax however it was spelt upstream.

  WHAT THIS STILL DOES NOT COVER — do not read the verification as more than it is:
    * NO CONCURRENCY CONTROL. Several services sharing one supplement id could POST at once.
      That race is UNMEASURED and not reachable on the default CP path — bcce-is and bcce-ps
      ship enabled: false, so only bcce-cms renders a supplement init container today. Recorded
      as open (BCCE-5896 t37); locking added on speculation would be the larger risk.
    * A SURVIVING MISMATCH IS REPORTED, NOT REPAIRED. Phase 3 fails the pod with a diagnosis;
      nothing here deletes AM's copy, fetches around it, or renames the target. Clearing a
      reused instance name's stale artifact is an operator action.
    * THE DIGEST PROVES THE BYTES, NOT THE UPLOAD. It says the pod holds what the wizard staged;
      it says nothing about whether that file was the right jar to upload. md5 is a corruption
      check here, not a security control, and is not being used as one.

  The image is the SERVICE'S OWN — already pulled for the main container, so this costs no extra
  pull, works air-gapped, needs no additional registry or pull secret, and carries curl, jq and
  md5sum (verified present in the published 1.8.0 images). It also means that, unlike the copy arms,
  inheriting the pod identity is exactly right rather than merely the safest guess.
*/ -}}
{{- $ns := include "bcceCommon.namespace" $ctx -}}
{{- $instance := include "bcceCommon.instanceBase" $ctx -}}
{{- $cp := $global.cp | default dict -}}
{{- $dpId := required "BCCE: global.cp.dataplaneId is required when global.supplementDeliveryMode=artifactManager — it is the first segment of the Artifact Manager path and the CP recipe injects it. Outside CP, use imageVolume or initContainer delivery." $cp.dataplaneId -}}
{{- range $supplements }}
{{- $id := required "supplement .id is required" .id -}}
{{- if not .files -}}
{{- fail (printf "BCCE: supplement %q has no `files` list, and global.supplementDeliveryMode=artifactManager delivers by NAME — there is nothing to fetch. List every file the upload contains as a {name, md5} pair, including supplements.json (bcce-artifacts-lib.sh installs nothing without it). An image-backed source (`repo` + `tag`) on this entry is ignored in this mode." $id) -}}
{{- end -}}
{{- if not .stagingPath -}}
{{- fail (printf "BCCE: supplement %q has no `stagingPath`, and global.supplementDeliveryMode=artifactManager needs it to tell Artifact Manager WHERE to fetch from — AM holds nothing until something triggers a fetch, and without this the pod can only read back files AM already has. It is the docroot-relative path of the staged upload on the Control Plane file server (bcce-uploads/<subscriptionId>/<dataPlaneId>/<uploadId>), returned by the wizard's upload and written into global.supplements[] verbatim. Outside CP, use imageVolume or initContainer delivery." $id) -}}
{{- end -}}
{{- /* POST targetPath = the PARENT of the GET path; AM appends name/version itself. See the header. */ -}}
{{- $target := printf "%s/user/bcce/supplements/%s" $dpId $instance -}}
{{- /* AM's `files` is a list of bare NAMES — it concatenates each onto its source URL and has
       no notion of a digest. The md5s are ours alone, so the POST body gets $names, never
       `.files`. This loop is also where a pre-t36 bare-string `files` is caught: `required`
       reports the shape, instead of the template dying on a field lookup into a string. */ -}}
{{- $names := list -}}
{{- range .files -}}
{{- if kindIs "string" . -}}
{{- fail (printf "BCCE: supplement %q lists `files` as bare filenames (%q), the pre-BCCE-5896-t36 shape. Every entry must now be a {name, md5} pair — the init container verifies each fetched file against that digest, because Artifact Manager reports success even when what it stored is a cp-proxy error page or a previous upload of the same name. Re-provision this instance (or re-upload the supplement) from a provisioning wizard new enough to send digests; there is no way to derive them here, and supplements.json cannot supply them because it is itself one of the fetched files." $id .) -}}
{{- end -}}
{{- $names = append $names (required (printf "BCCE: supplement %q has a `files` entry with no `name`." $id) .name) -}}
{{- end -}}
{{- $fetchBody := dict "connection" (dict "path" "/files") "artifacts" (list (dict "name" $id "version" "current" "path" (printf "/%s/" .stagingPath) "targetPath" $target "files" $names)) -}}
- name: init-supplement-{{ $id }}
  image: {{ include "bcceCommon.image" $ctx | quote }}
  imagePullPolicy: {{ include "bcceCommon.imagePullPolicy" (dict "ctx" $ctx "local" "") }}
  command:
    - sh
    - -c
    - |
      set -eu
      dst="/mnt/supplement-{{ $id }}"
      am="http://artifactmanager.{{ $ns }}.svc.cluster.local:7813/v1"
      stored="{{ $target }}/{{ $id }}/current"
      # Set by fetch_one, read after each phase. Initialised because `set -u` would otherwise
      # turn any unforeseen path through the phases into "why: parameter not set".
      why=; why_file=; why_want=; why_got=; why_size=

      # The fetch request, composed as JSON by Helm. Written out here, at the top, so the
      # heredoc delimiter sits at the start of a line; the quoted 'AMFETCH' stops the shell
      # touching any of it. Phase 2 posts this file.
      cat >/tmp/am-fetch.json <<'AMFETCH'
      {{ $fetchBody | toJson }}
      AMFETCH

      # Fetch ONE file and check it is the file that was uploaded. Two ways to come back
      # unhappy, and phase 3 has to tell them apart, so they get distinct statuses:
      #
      #   rc 1  not fetched      — AM holds nothing here, or is not answering.
      #   rc 2  fetched, WRONG   — AM holds something of this name that is not our file.
      #
      # `-f` is what makes rc 1 visible at all: AM answers a missing file with 500, and
      # without it curl would save the error body and exit 0. The digest is what makes rc 2
      # visible: AM reports success either way. `why_*` carries the detail out to phase 3 —
      # plain shell variables, set in the caller's shell because this is a function call and
      # not a subshell.
      fetch_one() {
        f="$1"
        want="$2"
        if ! curl -fsS --retry 3 --retry-connrefused -o "$dst/$f" "$am/files?targetPath=$stored/$f"; then
          why_file="$f"
          why=absent
          return 1
        fi
        # md5sum prints "<hash>  <path>" — field 1 is the digest. Both sides are lowercase
        # hex from the same algorithm, so this compare is the whole test.
        got=$(md5sum "$dst/$f" | awk '{print $1}')
        if [ "$got" != "$want" ]; then
          why_file="$f"
          why=mismatch
          why_want="$want"
          why_got="$got"
          # The size is what tells a stored error page (tens of bytes) from a genuine but
          # WRONG jar (megabytes), which is the one question the phase-3 diagnosis cannot
          # answer for the reader. Recorded here because $dst is overwritten by the retry.
          why_size=$(wc -c < "$dst/$f" | tr -d ' ')
          return 2
        fi
      }

      # One call per file, written out by Helm rather than a list the shell re-splits, so no
      # filename and no digest is ever re-read as shell syntax. `|| return $?` keeps a miss
      # from ending the script under `set -e` — in phase 1 a miss is the normal result, not
      # an error — and preserves 1-vs-2 for the caller.
      fetch_all() {
      {{- range .files }}
        echo "fetching {{ .name }} from Artifact Manager"
        fetch_one {{ .name | squote }} {{ .md5 | squote }} || return $?
      {{- end }}
      }

      # PHASE 1 — does AM already hold them, and are they OURS? On a first pod start it holds
      # nothing. A digest mismatch here is a MISS, not a failure: it is the ordinary
      # stale-bytes case (AM's path is keyed on the instance name, so a recreated instance
      # reads back the previous one's upload) and the re-fetch below is its remedy.
      echo "checking Artifact Manager for the supplement files under $stored"
      if fetch_all; then
        exit 0
      fi
      if [ "$why" = mismatch ]; then
        echo "Artifact Manager holds '$why_file', but not the uploaded bytes (expected md5 $why_want, got $why_got)"
      else
        echo "Artifact Manager does not hold '$why_file' yet"
      fi

      # PHASE 2 — trigger. AM fetches from the Control Plane file server via cp-proxy.
      echo "requesting a fetch from the Control Plane"
      if curl -fsS --retry 3 --retry-connrefused -X POST -H 'Content-Type: application/json' \
           --data-binary @/tmp/am-fetch.json "$am/artifacts"; then
        posted=accepted
      else
        posted=refused
      fi
      echo

      # PHASE 3 — read back what AM now holds, and verify it. This is the authoritative check:
      # AM reports success whether or not it stored anything usable, so neither its 200 nor a
      # successful GET is evidence on its own.
      echo "re-checking Artifact Manager"
      if fetch_all; then
        exit 0
      fi

      echo "ERROR: supplement '{{ $id }}' could not be verified against Artifact Manager after requesting a fetch." >&2
      echo "  artifact manager : $am  (fetch request: $posted)" >&2
      echo "  expected under   : $stored" >&2
      echo "  staged copy at   : cp-proxy /files/{{ .stagingPath }}/" >&2
      echo "  first bad file   : $why_file ($why)" >&2
      if [ "$why" = mismatch ]; then
        # AM SERVED the file, so it is up, reachable, and holds something under this exact
        # path — the fetch is not the problem, its content is. Distinct remedy from either
        # branch below, which is why this test comes first.
        echo "  expected md5     : $why_want" >&2
        echo "  actual md5       : $why_got" >&2
        echo "  stored size      : $why_size bytes" >&2
        echo "CAUSE: Artifact Manager re-fetched, and what it now holds is STILL not the file the" >&2
        echo "  digests describe. AM overwrites on re-fetch (measured), so this is not a stale" >&2
        echo "  leftover and restarting will not help: whatever the Control Plane file server just" >&2
        echo "  served is not the uploaded file. Two things produce that, and the size above tells" >&2
        echo "  them apart:" >&2
        echo "  (a) AM STORED AN ERROR PAGE AS THE ARTIFACT. It builds its source URL by naive" >&2
        echo "      concatenation — cp-proxy + connection.path + artifact.path + filename — so a" >&2
        echo "      path missing its leading slash reads '/filesbcce-uploads/...', cp-proxy" >&2
        echo "      answers 401 'Not logged in', and AM saves those 14 bytes and still reports" >&2
        echo "      'artifacts download completed'. A stored file of a few dozen bytes is this." >&2
        echo "      Note the 14-byte figure is cp-proxy's; other upstream errors differ in size" >&2
        echo "      but are the same fault." >&2
        echo "  (b) THE STAGED COPY IS NOT THE FILE THESE DIGESTS DESCRIBE. stagingPath and the" >&2
        echo "      md5s are written by the wizard in the same pass, so they disagree only if the" >&2
        echo "      recipe was assembled from two different uploads — re-uploading after the" >&2
        echo "      Capability Configuration step is the known way to produce that. A" >&2
        echo "      plausible-sized jar that is simply the wrong one is this." >&2
        echo "REMEDY: the same for both — re-upload the supplement files in the provisioning" >&2
        echo "  wizard and update this instance, which re-stages the files and rewrites BOTH" >&2
        echo "  stagingPath and the digests together. Nothing needs deleting from Artifact" >&2
        echo "  Manager by hand, and a fresh instance name is not required." >&2
      elif [ "$posted" = refused ]; then
        echo "CAUSE: Artifact Manager refused the fetch request or did not answer it, so nothing" >&2
        echo "  was ever pulled. AM is down, not yet provisioned in namespace {{ $ns }}, or not" >&2
        echo "  listening on 7813. Nothing is wrong with the supplement itself." >&2
        echo "REMEDY: check the artifactmanager pod in {{ $ns }}. This init container retries the" >&2
        echo "  whole sequence on every restart, so the pod recovers on its own once AM is back." >&2
      else
        echo "CAUSE: Artifact Manager accepted the request but holds nothing afterwards, so its" >&2
        echo "  own fetch produced no files: either the staged copy is gone from the Control" >&2
        echo "  Plane (it does not outlive the instance, and a recipe replayed later points at" >&2
        echo "  the same dead path), or AM cannot reach cp-proxy. AM is up — this is a source" >&2
        echo "  problem, not an AM problem." >&2
        echo "REMEDY: re-upload the supplement files in the provisioning wizard and update this" >&2
        echo "  instance; that re-stages them and rewrites global.supplements[].stagingPath." >&2
      fi
      exit 1
  volumeMounts:
    - name: supplement-{{ $id }}
      mountPath: /mnt/supplement-{{ $id }}
    {{- /* BCCE-6375: the fetch writes its request body to /tmp/am-fetch.json, and the root
           filesystem is read-only -- /tmp is the pod's init-tmp emptyDir, which every pod
           that includes this helper (cms, is, ps) declares. */}}
    - name: init-tmp
      mountPath: /tmp
  resources:
    requests:
      cpu: 100m
      memory: 64Mi
    limits:
      cpu: 200m
      memory: 128Mi
  {{- /* BCCE-6027 (P1-T19): hardening only, no identity -- see the protocol init container above. */}}
  securityContext:
    allowPrivilegeEscalation: false
    capabilities:
      drop:
        - ALL
    readOnlyRootFilesystem: true
{{- end }}
{{- end }}
{{- end -}}

{{/*
bcceCommon.protocolVolumeMounts
Identical mountPaths in both modes.
In imageVolume mode, subPath is preserved for backward compatibility.
In initContainer mode, no subPath (emptyDir root is already the artifact directory).
Main container mounts are readOnly: true in both modes.
*/}}
{{- define "bcceCommon.protocolVolumeMounts" -}}
{{- $protocols := .protocols | default list -}}
{{- $global := .ctx.Values.global | default dict -}}
{{- $mode := $global.protocolDeliveryMode | default "imageVolume" -}}
{{- range $protocols }}
- name: protocol-{{ required "protocol .id is required" .id }}
  {{- /* mountPath KEEPS <id>-<version>, but only because the directory name is opaque to the
         consumer — identity comes from protocol.json, not the path — so changing it buys
         nothing. It is NOT load-bearing.
         ⚠️ An earlier version of this comment justified it by the HIPAA instream lookup. That
         reasoning is dead: the instream database moved out of the edihipaa image into the EDI
         image, so bcce-artifacts-lib.sh:517 (globs the staging dir for "edihipaa-" and requires
         a Database/ inside) can no longer match whatever mountPath looks like, and
         update_guidelines() returns 0 with "Instream Database not found, skipping" — HIPAA .std
         guidelines silently unresolved. On the 1.8.0 line nothing masks this. Fix belongs in the
         lookup, not here.
         subPath is version-less (buildpack d8c6d5d) and REQUIRES an image from that build or later. */}}
  mountPath: /app/artifacts/protocols/{{ .id }}-{{ required "protocol .version is required" .version }}
  {{- if eq $mode "imageVolume" }}
  subPath: opt/tibco/bcce-protocol/{{ .id }}
  {{- end }}
  readOnly: true
{{- end }}
{{- end -}}

{{/*
bcceCommon.supplementVolumeMounts
Identical mountPaths in all three modes.
In imageVolume mode, subPath is preserved for backward compatibility.
In initContainer and artifactManager modes there is no subPath — the emptyDir root IS the
artifact directory, whether an init container copied into it or fetched into it.
Main container mounts are readOnly: true in every mode.
*/}}
{{- define "bcceCommon.supplementVolumeMounts" -}}
{{- $supplements := .supplements | default list -}}
{{- $global := .ctx.Values.global | default dict -}}
{{- $mode := $global.supplementDeliveryMode | default "imageVolume" -}}
{{- range $supplements }}
- name: supplement-{{ required "supplement .id is required" .id }}
  mountPath: /app/artifacts/supplements/{{ .id }}
  {{- if eq $mode "imageVolume" }}
  subPath: opt/tibco/bcce-supplements
  {{- end }}
  readOnly: true
{{- end }}
{{- end -}}

{{- /*
  ==========================================================================
  CAPABILITY PATH MODEL (BCCE-5872)
  ==========================================================================
  Every browser-facing BCCE UI is reachable, DP-external, at:

      <head>/<instance>/<segment>

    head     = the capability path prefix (see bcceCommon.capabilityPathPrefix)
    instance = global.instanceName | default .Release.Name  (ALWAYS appended)
    segment  = the per-UI leaf (as | pmp | tas | gs)

  bcceCommon.capabilityPathPrefix — the NORMALIZED head. It is REQUIRED with NO
  fallback (BCCE-5872):

      global.cp.capability.pathPrefix          (wizard/user value — FULLY
                                                configurable; wizard default
                                                /tibco/bcce/<dp_id>; the wizard
                                                blocks proceeding if it is empty)

  The head is trimmed of any trailing "/". If pathPrefix is unset/empty/"/", the
  render FAILS (helm required/fail) — there is deliberately NO basePath or
  "/tibco/bcce" default, because exposing UIs at a bare or shared path would
  collide with other apps and with other instances on the same data plane.

  bcceCommon.capabilityInstancePath — "<head>/<instance>". This is the ONLY place
  the <instance> segment is appended, so two instances that share one prefix on
  one DP always get distinct paths (AC#6 by construction). The path-only "//"
  collapse is applied HERE, BEFORE any https://<fqdn> scheme is prepended by
  callers (never collapse the scheme's //).
*/ -}}
{{- define "bcceCommon.capabilityPathPrefix" -}}
{{- $ctx := . -}}
{{- $global := $ctx.Values.global | default dict -}}
{{- $cp := $global.cp | default dict -}}
{{- $capability := $cp.capability | default dict -}}
{{- $head := required "BCCE (installMode=cp): global.cp.capability.pathPrefix is required. Set a Path Prefix in the provisioning wizard (it defaults to /tibco/bcce/<dp_id>). There is deliberately NO fallback — a bare/shared path would collide with other apps and with other instances on the same data plane." $capability.pathPrefix -}}
{{- $head = $head | trimSuffix "/" -}}
{{- if eq $head "" -}}{{- fail "BCCE: global.cp.capability.pathPrefix must not be empty or '/'." -}}{{- end -}}
{{- $head -}}
{{- end -}}

{{- define "bcceCommon.capabilityInstancePath" -}}
{{- $ctx := . -}}
{{- $global := $ctx.Values.global | default dict -}}
{{- $instance := $global.instanceName | default $ctx.Release.Name -}}
{{- printf "%s/%s" (include "bcceCommon.capabilityPathPrefix" $ctx) $instance | replace "//" "/" -}}
{{- end -}}

{{- /*
  ==========================================================================
  CONTROLLER-AGNOSTIC INGRESS SUPPORT (BCCE-5946)
  ==========================================================================
  Phase-1 makes bcceCommon.capabilityIngress agnostic to the DP's ingress
  controller (nginx | traefik). The controller is chosen from the
  orchestrator-injected key global.cp.resources.ingress.ingressController
  (written VERBATIM from the DP's INGRESS resource-instance — same injection
  contract as DBCONFIG, documented further below; orchestrator does NOT
  validate it, so the fail-fast in bcceCommon.ingressControllerName is the ONLY
  controller guard). Phase-2 (BCCE-5947, epic BCCE-5693) adds
  haProxy / kong / openshiftRouter / Gateway API.

  Per-controller knowledge REUSES the dp-bwce-app *pattern* — NOT its files
  (bcce-common is de-vendored, BCCE-5881; build-chart.sh fails on vendored
  copies). Source reference (tp-helm-charts, wip/bcce-cp-v6):
    - traefik companion Middleware + name-convention binding via
      traefik.ingress.kubernetes.io/router.middlewares:
      charts/dp-bwce-app/templates/ingress-traefik.yaml:17,53-66
    - X-Forwarded-Prefix header content (traefik):
      charts/dp-bwce-app/templates/gateway.yaml:66-77 (RequestHeaderModifier).
  dp-bwce-app is single-app / single-path and uses stripPrefix; BCCE is
  multi-service under a shared-host instance subpath with THREE rewrite modes,
  so we use replacePathRegex + a per-service headers middleware (net-new vs BW;
  stripPrefix cannot express `context`).

  bcceCommon.ingressControllerName — nil-safe controller selector + fail-fast.
    Reads the ingress NODE with dict-default `dig` (never dotted leaf access —
    the whole global.cp.resources.ingress block is ABSENT on Gateway-API-only
    DPs, where the orchestrator deletes it, capabilityinstances.go:5221). Two
    DISTINCT failure messages (BCCE-5946 D5/AC-4):
      * ingress block ABSENT -> the DP is Gateway-API (INGRESS/GATEWAYAPI are
        mutually exclusive); BCCE web-UI on the Gateway API is Phase 2
        (BCCE-5947), not "misconfigured".
      * ingressController empty / not in the Phase-1 allow-list (nginx|traefik)
        -> names the value + where to fix it (the DP INGRESS resource-instance).
    Returns the trimmed/lower-cased controller name on success. Input: the
    subchart root context (.).

  bcceCommon.ingressRewrite — shared rewrite math for BOTH controllers so they
    route identically. Given (dict "mode" "prefix" "outer" "ctxPath") it returns
    a YAML dict: nginxRewrite (rewrite-target) + xfp (x-forwarded-prefix) AND
    the traefik replacePathRegex regex/replacement + needsHeaders. The traefik
    regexes are BARE-PREFIX-TOLERANT (spa/context: ^<prefix>(/(.*))?$ -> /$2 so
    `.../seg` with NO trailing slash routes exactly like nginx's Exact bare
    path — BCCE-5946 D4; rewriteonly ^<prefix>(/|$)(.*) already covers bare).

  bcceCommon.traefikMiddleware — emits the companion traefik.io/v1alpha1
    Middleware object(s) for the traefik branch: <base>-rewrite
    (replacePathRegex, always) and, for spa/context, <base>-headers
    (headers.customRequestHeaders.X-Forwarded-Prefix). The Traefik Middleware
    CRD (traefik.io/v1alpha1) MUST be installed on any DP where
    ingressController=traefik (requirements §7 / Open Q B).

  Backend protocol (BCCE-5955, 2026-08-20): CP terminates TLS at the ingress, so
  BCCE web-UI backends run plain HTTP. The chart does NOT do backend-HTTPS on ANY
  controller — there is deliberately NO traefik serversscheme / ServersTransport
  and NO nginx backend-protocol annotation. capabilityIngress FAILS FAST
  (controller-agnostic) if a web-UI backend is configured for HTTPS
  (.Values.ssl.enabled == true, or <chart>.ingress.backendProtocol == HTTPS):
  the fix is ssl.enabled: false (and backendProtocol: HTTP). This also removes the
  traefik.io/serverstransports RBAC the DP capability-installer previously needed.
*/ -}}
{{- define "bcceCommon.ingressControllerName" -}}
{{- $ctx := . -}}
{{- $global := $ctx.Values.global | default dict -}}
{{- /* resolve the ingress NODE (never a leaf — dotted leaf access panics when the block is absent) */ -}}
{{- $resources := dig "cp" "resources" dict $global -}}
{{- if not (hasKey $resources "ingress") -}}
{{- fail "BCCE (installMode=cp): global.cp.resources.ingress is ABSENT, so no ingress controller was injected. This DP is configured for the Gateway API (GATEWAYAPI) — INGRESS and GATEWAYAPI are mutually exclusive, and the orchestrator omits the ingress block on Gateway-API DPs. BCCE web-UI exposure via the Gateway API is Phase 2 (BCCE-5947); it is not supported by this chart yet." -}}
{{- end -}}
{{- $ingressCfg := get $resources "ingress" | default dict -}}
{{- $controller := $ingressCfg.ingressController | default "" | toString | trim | lower -}}
{{- if not (has $controller (list "nginx" "traefik")) -}}
{{- fail (printf "BCCE (installMode=cp): global.cp.resources.ingress.ingressController is %q, which is empty or not in the Phase-1 allow-list (nginx|traefik). Set the controller on the DP's INGRESS resource-instance (Control Plane -> Data Plane -> Resources -> INGRESS) to nginx or traefik. haProxy/kong/openshiftRouter/Gateway API are Phase 2 (BCCE-5947)." $controller) -}}
{{- end -}}
{{- $controller -}}
{{- end -}}

{{- define "bcceCommon.ingressRewrite" -}}
{{- $mode := .mode -}}
{{- $prefix := .prefix -}}
{{- $outer := .outer -}}
{{- $ctxPath := .ctxPath -}}
{{- /* defaults = spa: nginx rewrite /$1 (x-forwarded-prefix = full prefix); traefik bare-tolerant ^prefix(/(.*))?$ -> /$2 + headers */ -}}
{{- $nginxRewrite := "/$1" -}}
{{- $xfp := $prefix -}}
{{- $traefikRegex := printf "^%s(/(.*))?$" $prefix -}}
{{- $traefikReplacement := "/$2" -}}
{{- $needsHeaders := "true" -}}
{{- if eq $mode "context" -}}
{{-   $nginxRewrite = printf "/%s/$1" $ctxPath -}}
{{-   $xfp = $outer -}}
{{-   $traefikReplacement = printf "/%s/$2" $ctxPath -}}
{{- else if eq $mode "rewriteonly" -}}
{{-   $nginxRewrite = "/$2" -}}
{{-   $xfp = $prefix -}}
{{-   $traefikRegex = printf "^%s(/|$)(.*)" $prefix -}}
{{-   $traefikReplacement = "/$2" -}}
{{-   $needsHeaders = "" -}}
{{- end -}}
{{- dict "nginxRewrite" $nginxRewrite "xfp" $xfp "traefikRegex" $traefikRegex "traefikReplacement" $traefikReplacement "needsHeaders" $needsHeaders | toYaml -}}
{{- end -}}

{{- define "bcceCommon.traefikMiddleware" -}}
{{- $ctx := .context -}}
{{- $base := .name -}}
{{- $rw := .rw -}}
{{- $ns := include "bcceCommon.namespace" $ctx -}}
{{- $rewriteName := printf "%s-rewrite" $base | trunc 63 | trimSuffix "-" -}}
---
apiVersion: traefik.io/v1alpha1
kind: Middleware
metadata:
  name: {{ $rewriteName }}
  namespace: {{ $ns }}
  labels:
    {{- include "bcceCommon.objectLabels" $ctx | nindent 4 }}
spec:
  replacePathRegex:
    regex: {{ $rw.traefikRegex | quote }}
    replacement: {{ $rw.traefikReplacement | quote }}
{{- if $rw.needsHeaders }}
{{- $headersName := printf "%s-headers" $base | trunc 63 | trimSuffix "-" }}
---
apiVersion: traefik.io/v1alpha1
kind: Middleware
metadata:
  name: {{ $headersName }}
  namespace: {{ $ns }}
  labels:
    {{- include "bcceCommon.objectLabels" $ctx | nindent 4 }}
spec:
  headers:
    customRequestHeaders:
      X-Forwarded-Prefix: {{ $rw.xfp | quote }}
{{- end }}
{{- end -}}

{{- /*
  ==========================================================================
  CAPABILITY WEB-UI / HTTP INGRESS (BCCE-5757 / BCCE-5755 / BCCE-5872 —
  supersedes the BCCE-5723/5696 subdomain model; BCCE-5946 = controller-agnostic;
  BCCE-5955 = TLS terminated at the ingress, backends HTTP, fail-fast on HTTPS backend)
  ==========================================================================
  bcceCommon.capabilityIngress
  Renders a per-instance, DP-external k8s Ingress that exposes a browser-facing
  web-UI (or HTTP) service on the DP's OWN ingress controller (nginx OR traefik,
  selected by bcceCommon.ingressControllerName — BCCE-5946) under a SHARED
  per-capability host + an INSTANCE-encoding SUBPATH:

      https://<fqdn>/<head>/<instance>/<pathSegment>/...
      e.g. https://localhost.dataplanes.pro/tibco/bcce/test16/as/...

  <head>/<instance> is resolved by bcceCommon.capabilityInstancePath — the head
  (prefix) is FULLY user-configurable via global.cp.capability.pathPrefix (wizard
  default /tibco/bcce/<dp_id>); global.cp.resources.ingress.basePath then
  "/tibco/bcce" are only the empty/unset fallbacks. The host is the injected
  `global.cp.resources.ingress.fqdn` used VERBATIM (NO subdomain prepend) —
  matching the DevHub `/tibco/hub` and BW `/tibco/bw/<id>` convention. Instance
  uniqueness lives in the PATH, not the host, so many instances share one host on
  one DP. This follows the live DP-side routing answer proven on cp2 (see workdir
  memory bcce-5757-dp-routing).

  Three rewrite shapes via `rewriteMode`:
    spa         SPA at host-root internally → rewrite /$1 ; x-forwarded-prefix = full prefix;
                emits TWO paths (regex subtree + Exact bare-prefix) so `.../as` and `.../as/…` both route.
                Requires base-href injection in the SPA (see the subchart deployment) to load assets.
    context     app keeps its OWN fixed context (e.g. auditsafe-ws `/tas`) → rewrite /<contextPath>/$1 ;
                x-forwarded-prefix = OUTER (<head>/<instance>) only; TWO paths (subtree + Exact bare).
    rewriteonly non-SPA path passthrough (e.g. bcce-gs) → rewrite /$2 ; ONE path `<prefix>(/|$)(.*)`.

  Rendered when global.installMode == cp AND ingress.enabled != false.
  AUTO-ENABLED in CP mode: enabled defaults TRUE, so CP installs expose the UI with
  no extra config (users need not set it); set enabled: false to opt a UI out.
  Standalone installs render nothing (installMode gate; existing NodePort behaviour untouched).

  Inputs (dict):
    context     : the subchart root context (.)          [required]
    title       : human title for the Endpoints view      [optional, default Chart.Name]
    description : human description                        [optional]

  Values consumed:
    global.installMode                              (cp | standalone)
    global.instanceName                             instance segment in the path (fullname = <instanceName>-<chart>)
    global.cp.capability.pathPrefix                 configurable path prefix (head); see bcceCommon.capabilityPathPrefix
    global.cp.resources.ingress.fqdn               DP-external ingress host — used VERBATIM as the rule host
    global.cp.resources.ingress.ingressController  CONTROLLER SELECTOR: nginx | traefik (Phase-1). Decoupled
                                                   from ingressClassName. Injected verbatim from the DP INGRESS
                                                   resource-instance; validated ONLY here (fail-fast). The whole
                                                   ingress block is ABSENT on Gateway-API DPs (=> Phase 2).
    global.cp.resources.ingress.ingressClassName   literal spec.ingressClassName, e.g. nginx/traefik (NOT the
                                                   internal tibco-dp-* class; decoupled from the controller)
    global.cp.resources.ingress.resourceInstanceName  optional; stamped as platform.tibco.com/resource-instance-name (FR-5)
    global.cp.resources.ingress.basePath           (NOT consumed — pathPrefix is required with no fallback; see bcceCommon.capabilityPathPrefix)
    global.cp.resources.ingress.tls.secretName     optional pre-existing TLS secret (else central default cert)
    <chart>.ingress.enabled                        default TRUE in CP mode (opt-out via false)
    <chart>.ingress.pathSegment                    per-UI path segment (as|pmp|tas|gs); default Chart.Name
    <chart>.ingress.rewriteMode                    spa | context | rewriteonly (default spa)
    <chart>.ingress.contextPath                    app's fixed context for `context` mode (default = pathSegment)
    <chart>.ingress.backendProtocol                MUST be HTTP (default). HTTPS is REJECTED by the fail-fast
                                                   (BCCE-5955): CP terminates TLS at the ingress; backend is plain HTTP.
    <chart>.ssl.enabled                            MUST be false in CP. true => backend serves TLS => fail-fast (BCCE-5955).
    <chart>.ingress.port                           explicit backend port (else service.port|targetPort|service.ports.http)
    <chart>.ingress.proxyBufferSize                nginx proxy-buffer-size (default 16k)
    <chart>.ingress.proxyBodySize                  nginx client_max_body_size (default 200m; avoids 413 on large imports)
    <chart>.ingress.annotations                    optional extra annotations (merged)

  Discoverability (feeds the instance-page Endpoints view): standard bcceCommon
  labels + platform.tibco.com/service-discoverable + a service-description JSON
  annotation whose serviceURL is https://<fqdn>/<head>/<instance>/<segment>/.

  Usage (from a subchart templates/ingress.yaml):
    {{ include "bcceCommon.capabilityIngress" (dict "context" . "title" "BCCE Admin Server" "description" "BCCE administration console") }}
*/ -}}
{{- define "bcceCommon.capabilityIngress" -}}
{{- $ctx := .context -}}
{{- $global := $ctx.Values.global | default dict -}}
{{- $cp := $global.cp | default dict -}}
{{- $ingressCfg := ($cp.resources | default dict).ingress | default dict -}}
{{- /* per-chart ingress block: read from .Values.ingress */ -}}
{{- $webIngress := $ctx.Values.ingress | default dict -}}
{{- $enabled := $webIngress.enabled -}}
{{- /*
  BCCE-6027: `or (kindIs "invalid" …)` is load-bearing — see the note in
  bcceCommon.resolvedStorage above. An ABSENT `ingress.enabled` is nil, and
  `nil | toString` is "<nil>", not "", so a bare `eq (X | toString) ""` never fires the
  auto-enable below and $enabled stays nil/falsy. That makes a MISSING key
  indistinguishable from an explicit `enabled: false` — measured in cp: baseline 3
  Ingresses, `--set bcce-as.ingress.enabled=null` 2, `--set …=false` 2 — against the
  documented default stated on this very line. Same root defect as the storage
  createPVC sentinel at INVERTED polarity: createPVC fails OPEN, this fails CLOSED,
  silently withholding the Ingress that makes the capability reachable.
  Masked only because all four callers (bcce-as/gs/pmp true, bcce-cms false) declare it.
*/ -}}
{{- if or (kindIs "invalid" $enabled) (eq ($enabled | toString) "") -}}{{- $enabled = true -}}{{- end -}}   {{/* CP-mode default: AUTO-ENABLED (opt-out via enabled: false); standalone never renders (installMode gate below) */}}
{{- if and (eq (include "bcceCommon.installMode" $ctx) "cp") $enabled -}}
{{- /* T1 (BCCE-5946): resolve + validate the controller ONCE (fail-fast is the ONLY controller guard) */ -}}
{{- $controller := include "bcceCommon.ingressControllerName" $ctx -}}
{{- $svcName    := include "bcceCommon.fullname" $ctx -}}
{{- $ingressName := printf "%s-webui" $svcName | trunc 63 | trimSuffix "-" -}}
{{- $fqdn       := $ingressCfg.fqdn | default "" -}}
{{- $class      := $ingressCfg.ingressClassName | default "" -}}
{{- $resInstName := $ingressCfg.resourceInstanceName | default "" -}}
{{- $svc        := $ctx.Values.service | default dict -}}
{{- /* port: caller/value override, else flat service.port|targetPort, else nested service.ports.http (bcce-gs) */ -}}
{{- $port       := $webIngress.port | default $svc.port | default $svc.targetPort | default (($svc.ports | default dict).http) -}}
{{- $segment    := $webIngress.pathSegment | default $ctx.Chart.Name -}}
{{- $mode       := $webIngress.rewriteMode | default "spa" -}}          {{/* spa | context | rewriteonly */}}
{{- $ctxPath    := $webIngress.contextPath | default $segment -}}       {{/* app's own fixed context, e.g. "tas" */}}
{{- /* BCCE-5955: CP terminates TLS at the ingress; BCCE web-UI backends run plain HTTP.
       Fail fast (controller-agnostic) if this web-UI backend is configured for HTTPS —
       backend-HTTPS is no longer supported on ANY controller. Nil-safe: the ssl / ingress
       blocks may be absent (| default dict / default ""). */ -}}
{{- $sslCfg := $ctx.Values.ssl | default dict -}}
{{- $backendProto := $webIngress.backendProtocol | default "" | toString -}}
{{- if or $sslCfg.enabled (eq (upper $backendProto) "HTTPS") -}}
{{- fail (printf "BCCE-5946: %s is configured with an HTTPS backend (ssl.enabled/backendProtocol), but BCCE on CP terminates TLS at the ingress and does not support backend-HTTPS. Set ssl.enabled: false (and backendProtocol: HTTP)." $ctx.Chart.Name) -}}
{{- end -}}
{{- $bodySize   := $webIngress.proxyBodySize   | default "200m" -}}
{{- $bufferSize := $webIngress.proxyBufferSize | default "16k" -}}
{{- $host       := $fqdn -}}                                            {{/* FULL host, used verbatim — NO prepend */}}
{{- $instancePath := include "bcceCommon.capabilityInstancePath" $ctx -}}                    {{/* <head>/<instance> — instance appended here (AC#6) */}}
{{- $prefix     := printf "%s/%s" $instancePath $segment | replace "//" "/" -}}              {{/* <head>/<instance>/<seg> */}}
{{- $outer      := $instancePath -}}                                                          {{/* <head>/<instance> */}}
{{- /* shared rewrite math for both controllers (never run replace on the https:// serviceURL) */ -}}
{{- $rw := include "bcceCommon.ingressRewrite" (dict "mode" $mode "prefix" $prefix "outer" $outer "ctxPath" $ctxPath) | fromYaml -}}
{{- $serviceURL := printf "https://%s%s/" $host $prefix -}}
{{- $title := .title | default $ctx.Chart.Name -}}
{{- $desc  := .description | default (printf "%s web UI" $ctx.Chart.Name) -}}
{{- $tls   := $ingressCfg.tls | default dict -}}
{{- /* traefik: companion Middleware refs in the <ns>-<name>@kubernetescrd form Traefik requires; ns MUST be the
       namespace the Middleware is created in (bcceCommon.namespace) — cross-namespace refs are disabled by default */ -}}
{{- $ns := include "bcceCommon.namespace" $ctx -}}
{{- $mwRefs := printf "%s-%s@kubernetescrd" $ns (printf "%s-rewrite" $ingressName | trunc 63 | trimSuffix "-") -}}
{{- if $rw.needsHeaders -}}
{{- $mwRefs = printf "%s,%s-%s@kubernetescrd" $mwRefs $ns (printf "%s-headers" $ingressName | trunc 63 | trimSuffix "-") -}}
{{- end -}}
apiVersion: networking.k8s.io/v1
kind: Ingress
metadata:
  name: {{ $ingressName }}
  namespace: {{ $ns }}
  labels:
    {{- include "bcceCommon.objectLabels" (dict "context" $ctx "extra" (dict "platform.tibco.com/service-discoverable" "true")) | nindent 4 }}
  annotations:
    {{- /* controller-neutral metadata (FR-5): service-description + controller-name + resource-instance-name */}}
    platform.tibco.com/service-description: {{ printf "{\"services\":[{\"serviceURL\":\"%s\",\"title\":\"%s\",\"description\":\"%s\"}]}" $serviceURL $title $desc | quote }}
    platform.tibco.com/controller-name: {{ $controller | quote }}
    {{- if $resInstName }}
    platform.tibco.com/resource-instance-name: {{ $resInstName | quote }}
    {{- end }}
    {{- if eq $controller "nginx" }}
    {{- /* nginx branch (BCCE-5946 T3): regex rewrite + x-forwarded-prefix + proxy tuning.
           NO backend-protocol (BCCE-5955): CP terminates TLS at the ingress, backend is HTTP. */}}
    nginx.ingress.kubernetes.io/rewrite-target: {{ $rw.nginxRewrite | quote }}
    nginx.ingress.kubernetes.io/use-regex: "true"
    nginx.ingress.kubernetes.io/x-forwarded-prefix: {{ $rw.xfp | quote }}
    nginx.ingress.kubernetes.io/proxy-buffer-size: {{ $bufferSize | quote }}
    {{- if $bodySize }}
    nginx.ingress.kubernetes.io/proxy-body-size: {{ $bodySize | quote }}
    {{- end }}
    {{- else if eq $controller "traefik" }}
    {{- /* traefik branch (BCCE-5946 T4): class-only Ingress + companion Middleware(s); NO nginx.* annotations.
           Backends run plain HTTP (CP terminates TLS at the ingress) — no serversscheme /
           ServersTransport; an HTTPS backend is rejected by the fail-fast above (BCCE-5955). */}}
    traefik.ingress.kubernetes.io/router.middlewares: {{ $mwRefs | quote }}
    {{- end }}
    {{- with $webIngress.annotations }}
    {{- toYaml . | nindent 4 }}
    {{- end }}
spec:
  {{- if $class }}
  ingressClassName: {{ $class }}
  {{- end }}
  rules:
    - host: {{ $host | quote }}
      http:
        paths:
        {{- if eq $controller "traefik" }}
          {{- /* Traefik matches on PathPrefix (bare prefix covers `.../seg` and `.../seg/...`); the companion
                 Middleware's bare-tolerant replacePathRegex performs the per-mode rewrite for all three modes. */}}
          - path: {{ $prefix }}
            pathType: Prefix
            backend:
              service:
                name: {{ $svcName }}
                port:
                  number: {{ $port }}
        {{- else if eq $mode "rewriteonly" }}
          - path: {{ printf "%s(/|$)(.*)" $prefix }}
            pathType: ImplementationSpecific
            backend:
              service:
                name: {{ $svcName }}
                port:
                  number: {{ $port }}
        {{- else }}
          - path: {{ printf "%s/(.*)" $prefix }}
            pathType: ImplementationSpecific
            backend:
              service:
                name: {{ $svcName }}
                port:
                  number: {{ $port }}
          - path: {{ $prefix }}
            pathType: Exact
            backend:
              service:
                name: {{ $svcName }}
                port:
                  number: {{ $port }}
        {{- end }}
  {{- with $tls.secretName }}
  tls:
    - hosts:
        - {{ $host | quote }}
      secretName: {{ . }}
  {{- end }}
{{- if eq $controller "traefik" }}
{{ include "bcceCommon.traefikMiddleware" (dict "context" $ctx "name" $ingressName "rw" $rw) }}
{{- end }}
{{- end -}}
{{- end -}}



{{- /*
  ==========================================================================
  EXTERNAL DATABASE RESOURCE — DBCONFIG (BCCE-5707 / BCCE-5904)
  ==========================================================================
  Resolve the JDBC connection for cms/is/ps from the CP "Database Resource"
  (DBCONFIG) the user selects in the provisioning wizard.

  THE INJECTED CONTRACT (traced in tp-cp-orchestrator, confirmed 2026-08-17)
  ------------------------------------------------------------------------
  On provision the orchestrator writes, for every resource instance whose
  ResourceId matches a declared capabilityResourceDependencies entry:

      global.cp.resources.<lowercase(resourceId)>.<field.Key> = <field.Value>

  (cp-orchestrator/server/handlers/capabilityinstances.go:5182). For BCCE that
  yields a FLAT, one-level block:

      global.cp.resources.dbconfig:
        dbms:             "rdbms"      # constant; unused here
        persistenceType:  postgres | mysql | oracle | mssql
        dbHost: · dbPort: · dbName: · dbUser: · secretDbPassword:
        ssl*:                          # 5 optional keys, may be ABSENT

  Notes that shaped the code below:
   * FLAT ONLY. The nested `rdbms.<persistenceType>[]` form seen on the resource
     INSTANCE never reaches the chart — it rides on Field.Rdbms
     (cp-orchestrator/types/types.go:2366) and drives the wizard dropdown only.
   * The password arrives PLAINTEXT. It is decrypted at the CP before the
     provisioner call (decryptResourceInstanceMetadataSecrets,
     capabilityinstances.go:4970-4982) — usable directly in a Secret stringData.
   * EVERY value is a STRING, including dbPort. The orchestrator marshals via
     yaml.Marshal, which quotes numeric-looking strings, so Helm never float-
     coerces them. Treat dbPort as a string; never do arithmetic on it.
   * Field names are IDENTICAL for all four engines — only persistenceType
     varies. There is deliberately no per-engine key switching here.

  WHY `dig` AND NOT `.Values.global.cp.resources.dbconfig.X`
  ------------------------------------------------------------------------
  dp-bwce-mon and tibco-developer-hub dereference that path directly and only
  survive because their values.yaml ships a full placeholder block. BCCE ships
  none, so dotted access would NIL-POINTER PANIC on every standalone install.
  We resolve the dbconfig NODE (never a leaf — a leaf-level dig descends into
  null and panics) with a dict default, exactly as
  tp-mcp-gateway/charts/mcp-stack/templates/_helpers.tpl:226-248 does. Each
  helper re-digs so it stays self-contained across the vendored copies
  (same rule as the BCCE-5669 resolvers above).

  MODE MODEL (BCCE-5707 D11/D12, re-tiered by BCCE-6029)
  ------------------------------------------------------------------------
  BOTH modes call these helpers. The mode selects the SOURCE, not whether the
  helpers run:
     installMode == cp  -> the injected DBCONFIG is the ONLY source. Absent or
                           partial is a template-time failure; there is NO
                           inline fallback.
     otherwise          -> global.database.{url,driver,username,password} is the
                           ONLY source. A whole JDBC URL and driver class, given
                           explicitly; missing any of the four fails the render.

  There is deliberately NO chart-level tier in either mode: one BCCE instance
  means one database (cms, is and ps must agree, because is/ps block on the
  BC_AS_VERSION_INFO table the CMS bootstrap creates). Leftover per-chart
  database.* keys are rejected by bcceCommon.assertRemovedValues.

  persistenceType and oracleUrlFormat stay cp-only concepts — they exist to
  BUILD a URL out of DBCONFIG's parts, and standalone supplies the URL whole.

  BCCE-5904 added the resolvers; BCCE-5905 (S2) wired the umbrella's
  templates/database-configmap.yaml and templates/database-secret.yaml; S3a-c
  wired cms/is/ps in cp mode; BCCE-6029 extended all of it to standalone.

  Helpers:
    bcceCommon.db.present              pure predicate — any dbconfig field set
    bcceCommon.db.assertComplete       validation; emits nothing, fails loudly
    bcceCommon.db.persistenceType      normalised + validated engine name
    bcceCommon.db.oracleUrlFormat      serviceName (default) | sid   [D14; default flipped by BCCE-4742 D1]
    bcceCommon.db.url                  JDBC URL for the engine
    bcceCommon.db.driver               JDBC driver class
    bcceCommon.db.username             connection user
    bcceCommon.db.password             connection password, plaintext
    bcceCommon.db.configMapName        non-secret object name
    bcceCommon.db.secretName           credential object name
    bcceCommon.shouldCreateDbConfigMap umbrella create-gate, ConfigMap
    bcceCommon.shouldCreateDbSecret    umbrella create-gate, Secret

  TLS, cp-only (BCCE-5896 tiers 1-2, BCCE-6142 tier 3, BCCE-4742 Oracle TCPS):
    bcceCommon.db.springProfile           AuditSafe dialect, derived from persistenceType
    bcceCommon.db.tlsParams               the TLS suffix of a mysql/postgres/mssql URL
                                          (Oracle TLS changes the URL's SHAPE: db.url)
    bcceCommon.db.tlsVerify               is the CA-trust machinery needed: tier 3, or
                                          ANY Oracle TLS  [BCCE-6142, BCCE-4742 D4]
    bcceCommon.db.caCertSecretName        CP Secret holding the CA  [BCCE-6142]
    bcceCommon.db.caCertSecretKey         key inside it             [BCCE-6142]
    bcceCommon.db.trustStorePath          the augmented cacerts copy
    bcceCommon.db.trustStorePassword      its password — NOT a secret
    bcceCommon.db.trustStoreInitContainer builds the augmented copy
    bcceCommon.db.trustStoreVolumes       CA Secret + shared emptyDir
    bcceCommon.db.trustStoreVolumeMount   app container's read-only mount
    bcceCommon.db.trustStoreJvmOpts       BCCE_<SERVICE>_OPTS env entry
    bcceCommon.db.trustStoreProbeEnv      JAVA_TOOL_OPTIONS for the DB probes
*/ -}}

{{- /*
  Pure predicate: has a DBCONFIG been injected at all? Never fails.
  True when ANY of the five required fields carries a value — deliberately
  any-of, so a PARTIAL injection is detected as "present" and then rejected by
  assertComplete, rather than silently ignored (fail closed).
*/ -}}
{{- define "bcceCommon.db.present" -}}
{{- $cfg := dig "cp" "resources" "dbconfig" dict (.Values.global | default dict) | default dict -}}
{{- if or (get $cfg "dbHost") (get $cfg "dbPort") (get $cfg "dbName") (get $cfg "dbUser") (get $cfg "secretDbPassword") -}}
true
{{- end -}}
{{- end -}}

{{- /*
  Validation gate. Emits NOTHING; either passes silently or aborts the render.
  Called by every value-producing helper below, and by each consuming chart's
  guard block (BCCE-6029 — one call, no longer inverted by mode).

  Outside cp it is the standalone counterpart of D11: it replaces the four
  per-chart `required` calls that cms/is/ps each carried, so "you must supply a
  database" still fails loudly instead of degrading to a blank render.
*/ -}}
{{- define "bcceCommon.db.assertComplete" -}}
{{- if ne (include "bcceCommon.installMode" .) "cp" -}}
{{- $gdb := dig "database" dict (.Values.global | default dict) | default dict -}}
{{- $existingSecret := get $gdb "existingSecret" | toString | trim -}}
{{- $required := list "url" "driver" -}}
{{- if not $existingSecret -}}
{{- $required = concat $required (list "username" "password") -}}
{{- end -}}
{{- range $key := $required -}}
{{- if not (get $gdb $key) -}}
{{- fail (printf "BCCE: global.database.%s is required. A BCCE instance cannot run without a database, and all three DB-consuming services (bcce-cms, bcce-is, bcce-ps) read this ONE global block — there is no per-chart database.* tier any more. Set global.database.{url,driver}, e.g. url=jdbc:mysql://db.example.com:3306/bcce, driver=com.mysql.cj.jdbc.Driver, and either global.database.{username,password} or global.database.existingSecret naming a Secret that already publishes DATABASE_USERNAME and DATABASE_PASSWORD." $key) -}}
{{- end -}}
{{- end -}}
{{- else -}}
{{- $cfg := dig "cp" "resources" "dbconfig" dict (.Values.global | default dict) | default dict -}}
{{- $present := include "bcceCommon.db.present" . -}}
{{- if and (eq (include "bcceCommon.installMode" .) "cp") (not $present) -}}
{{- fail "BCCE (installMode=cp): no Database Resource (DBCONFIG) was supplied. A BCCE instance cannot run without a database, so there is deliberately NO inline-values fallback in cp mode. Select a Database Resource on the Resources step of the provisioning wizard." -}}
{{- end -}}
{{- if $present -}}
{{- range $key := (list "persistenceType" "dbHost" "dbPort" "dbName" "dbUser" "secretDbPassword") -}}
{{- if not (get $cfg $key) -}}
{{- fail (printf "BCCE: the selected Database Resource (DBCONFIG) is incomplete — global.cp.resources.dbconfig.%s is missing or empty. All of persistenceType, dbHost, dbPort, dbName, dbUser, secretDbPassword are required; a partial resource is rejected rather than rendered into a broken connection string." $key) -}}
{{- end -}}
{{- end -}}
{{- if hasPrefix "Redacted-" (get $cfg "secretDbPassword" | toString) -}}
{{- fail "BCCE: the Database Resource password arrived REDACTED (Redacted-XXXXXXXX). The CP resource-instances read API masks password fields, so this value reached the chart through a read-back path instead of the orchestrator's decrypted injection. Refusing to write a masked password into a Secret." -}}
{{- end -}}
{{- $_ := include "bcceCommon.db.persistenceType" . -}}
{{- $_ = include "bcceCommon.db.oracleUrlFormat" . -}}
{{- end -}}
{{- end -}}
{{- end -}}

{{- /*
  Normalised engine name, validated against DBCONFIG's OWN vocabulary.
  TRAP: DBCONFIG says `mssql`, NOT `sqlserver` (the retired umbrella helper
  branched on `sqlserver`, matched nothing and emitted an empty URL silently).
  Unknown values fail here rather than falling through to a blank URL.

  Deliberately the ONE db.* helper that stays cp-only after BCCE-6029 made the
  rest mode-aware: it exists to pick a URL SHAPE out of DBCONFIG's parts, and a
  standalone install supplies the whole URL itself, so there is no engine name
  to derive and nothing that would need one. Every caller is cp-gated.
*/ -}}
{{- define "bcceCommon.db.persistenceType" -}}
{{- $cfg := dig "cp" "resources" "dbconfig" dict (.Values.global | default dict) | default dict -}}
{{- $type := get $cfg "persistenceType" | toString | trim | lower -}}
{{- if not $type -}}
{{- fail "BCCE: global.cp.resources.dbconfig.persistenceType is empty. Expected one of: mysql, oracle, mssql, postgres." -}}
{{- end -}}
{{- if not (has $type (list "mysql" "oracle" "mssql" "postgres")) -}}
{{- fail (printf "BCCE: unsupported database persistenceType %q. DBCONFIG's vocabulary is exactly: mysql, oracle, mssql, postgres. Note it is 'mssql' (NOT 'sqlserver') and 'postgres' (NOT 'postgresql')." $type) -}}
{{- end -}}
{{- $type -}}
{{- end -}}

{{- /*
  BCCE-5896 — the AuditSafe dialect, DERIVED instead of hardcoded.

  `spring_profiles_active` decides which ddl/<dialect>/ scripts AuditSafe runs
  at first start (dataserver Application.java:353-357, preparePopulatorJobs)
  and which branch its query layer takes (IServerConstants.DBType, which the
  webserver extends via IWebServerConstants). 1.8.0 folded AuditSafe DS into
  bcce-cms, so both now ride this chart's ConfigMap.

  It shipped as a static "mysql" while the URL and driver came from DBCONFIG,
  so every non-MySQL cp deployment ran MySQL DDL against a database that was
  not MySQL — a partial schema and no seed data, on a pod that goes green.

  KNOWN GAP, NOW CLOSED. BCCE-6029 deferred it, BCCE-6036 deferred it again and
  left a note saying a third arrival should stop punting and own it outright.
  This is that third arrival.

  Resolution order:
    1. an explicit global.database.profile WINS, in both modes — the escape hatch
    2. otherwise derive from DBCONFIG's persistenceType, translating the one
       engine name the two vocabularies spell differently: mssql -> sqlserver
    3. otherwise fail, naming the accepted dialects

  ⚠ DELIBERATELY NOT GATED ON installMode. Ground rule 3 (see
  bcceCommon.cpStorageClass): cp mode is a value SOURCE, not a behaviour switch.
  global.cp.resources.dbconfig does not exist outside a cp provision, so a dig
  default would have covered standalone without a branch.

  🔴 THAT IS NOT WHAT THIS DOES. GROUND RULE 3 IS DELIBERATELY OVERRIDDEN HERE —
  decision by Shiv, 2026-09-21, taken with the rule on the table: THE DERIVATION
  IS TO BE cp-ONLY BEHAVIOUR, so it is gated on bcceCommon.installMode and not on
  the mere presence of the DBCONFIG tree. Recorded as an override, not an
  oversight, so nobody "fixes" it back to a dig in a later tidy-up.

  What the gate buys over a dig, and it is the whole difference: a STANDALONE
  install that happens to carry a global.cp.resources.dbconfig tree does NOT
  derive from it. It fails, exactly as a standalone install with no tree does.
  The dig form would have silently derived there — convenient, but it is cp
  machinery reaching into a mode that is not cp, which is the thing being ruled
  out. Standalone has exactly one way to set the dialect: state it.

  ⚠ postgres passes through UNMAPPED AND UNGUARDED, by decision (Shiv,
  2026-09-21). AuditSafe's DBType enum is mysql|oracle|sqlserver and its ddl/
  tree has no postgres directory, so a postgres value is expected to surface at
  RUNTIME, not at render. That is the intent: QA is to exercise it and report
  the real behaviour rather than have the chart paper over it here. Do not add a
  postgres special case without that report.
*/ -}}
{{- define "bcceCommon.db.springProfile" -}}
{{- $db := dig "database" dict (.Values.global | default dict) | default dict -}}
{{- $explicit := get $db "profile" | toString | trim | lower -}}
{{- if $explicit -}}
{{- $explicit -}}
{{- else if eq (include "bcceCommon.installMode" .) "cp" -}}
{{- $type := include "bcceCommon.db.persistenceType" . -}}
{{- if eq $type "mssql" -}}
{{- print "sqlserver" -}}
{{- else -}}
{{- $type -}}
{{- end -}}
{{- else -}}
{{- fail "BCCE: global.database.profile is required in standalone mode and is empty. Deriving the dialect from a Database Resource is cp-only behaviour by design, so there is nothing to fall back to here — and the shipped \"mysql\" default was removed because it silently ran MySQL DDL against databases that were not MySQL. Set global.database.profile to one of: mysql, oracle, sqlserver, postgres (it must agree with global.database.url and .driver)." -}}
{{- end -}}
{{- end -}}

{{- /*
  D14 — Oracle URL form. DBCONFIG supplies only dbName and does not say whether
  it is a SID or a service name. Umbrella-global (not per-service) because in cp
  mode all three services share one DBCONFIG, so three knobs that must agree is a
  footgun.

  DEFAULT serviceName, NOT sid — BCCE-4742 decision D1 (Shiv, 2026-11-09). The
  default was sid until then. It flipped because a SID cannot reach a pluggable
  database (MEASURED: SID FREEPDB1 -> ORA-12505 "SID ... is not registered", the
  same name as a service reaches the PDB), 19c+/23ai application schemas live in
  PDBs, and nothing upstream (recipe, wizard) sets this key, so the default IS the
  answer for every cp install. sid stays as an explicit override.
  ⚠ UPGRADE: an existing cp Oracle instance that relied on the old default moves
  to the service-name URL on its next render. A URL-only change does not roll the
  pods (no checksum of the database ConfigMap), so the running pods keep the old
  URL until they next restart. Set oracleUrlFormat: sid to keep the old form.
*/ -}}
{{- define "bcceCommon.db.oracleUrlFormat" -}}
{{- $db := dig "database" dict (.Values.global | default dict) | default dict -}}
{{- $format := get $db "oracleUrlFormat" | toString | trim -}}
{{- if not $format -}}
{{- $format = "serviceName" -}}
{{- end -}}
{{- if not (has $format (list "sid" "serviceName")) -}}
{{- fail (printf "BCCE: global.database.oracleUrlFormat must be \"serviceName\" (the default) or \"sid\", got %q. serviceName => jdbc:oracle:thin:@//host:port/NAME (TLS: @tcps://host:port/NAME?ssl_server_dn_match=false); sid => jdbc:oracle:thin:@host:port:NAME (TLS: a TCPS connect descriptor with CONNECT_DATA=(SID=NAME)). A SID cannot reach a pluggable database." $format) -}}
{{- end -}}
{{- $format -}}
{{- end -}}

{{- /*
  JDBC URL. Formats checked against
  helpers/bcce-helper-utility/.../DatabaseChecker.java: detectDatabaseType keys
  on the lowercased URL PREFIX (jdbc:mysql: / jdbc:oracle: / jdbc:sqlserver: /
  jdbc:postgresql:), so these prefixes are load-bearing; extractSchemaFromUrl
  parses the mysql, sqlserver and postgres forms. The Oracle schema check takes
  the table OWNER from the username, so DatabaseChecker never parses an Oracle URL.

  postgres is a SUPPORTED engine: DatabaseChecker has a POSTGRES arm (driver
  org.postgresql.Driver). An older note here said postgres rendered a valid URL
  only so that DatabaseChecker could reject it (D9). That stopped being true
  when DatabaseChecker gained the arm, and the note is gone (BCCE-4742).

  ORACLE — four forms, chosen by sslEnabled and oracleUrlFormat (BCCE-4742 D1/D3):

    plain, serviceName (default)  jdbc:oracle:thin:@//H:P/NAME
    plain, sid                    jdbc:oracle:thin:@H:P:NAME
    TLS,   serviceName            jdbc:oracle:thin:@tcps://H:P/NAME?ssl_server_dn_match=false
    TLS,   sid                    jdbc:oracle:thin:@(DESCRIPTION=(ADDRESS=(PROTOCOL=TCPS)
                                    (HOST=H)(PORT=P))(CONNECT_DATA=(SID=NAME))
                                    (SECURITY=(SSL_SERVER_DN_MATCH=FALSE)))   (one line)

  Oracle TLS changes the URL's SHAPE rather than appending a suffix, which is why it
  lives here and not in bcceCommon.db.tlsParams (whose contract is "the suffix after
  the database name"). The TLS switch is sslEnabled ALONE — the same master-switch
  expression tlsParams and tlsVerify use; see tlsVerify for why
  sslRejectUnauthorized makes no difference to Oracle (D4).

  THE HOST-NAME CHECK IS OFF, AND THE SWITCH LIVES IN THE URL (D3). Same verify-CA
  semantics as the other engines: the chain is verified, the host name is not.
  MEASURED on ojdbc 23.26: the -Doracle.net.ssl_server_dn_match=false system
  property is IGNORED for EZConnect tcps:// URLs, the EZConnect default is ON, and a
  URL setting beats -D. EZConnect cannot express a SID, hence the descriptor for sid.
  Both forms MEASURED working on ojdbc 21.1 and 23.26.3. The trust anchor is the
  BCCE-6142 augmented truststore, NOT a wallet (D2): both drivers honour
  -Djavax.net.ssl.trustStore.

  The URL reaches every consumer VERBATIM: the umbrella ConfigMap quotes it, the
  services and probes read it from env, and nothing interpolates it into a shell
  line — so the descriptor's ( ) = and EZConnect's ? are inert in transit.
*/ -}}
{{- define "bcceCommon.db.url" -}}
{{- include "bcceCommon.db.assertComplete" . -}}
{{- if ne (include "bcceCommon.installMode" .) "cp" -}}
{{- get (dig "database" dict (.Values.global | default dict) | default dict) "url" | toString -}}
{{- else -}}
{{- $cfg := dig "cp" "resources" "dbconfig" dict (.Values.global | default dict) | default dict -}}
{{- $type := include "bcceCommon.db.persistenceType" . -}}
{{- $host := get $cfg "dbHost" | toString | trim -}}
{{- $port := get $cfg "dbPort" | toString | trim -}}
{{- $name := get $cfg "dbName" | toString | trim -}}
{{- $tls := include "bcceCommon.db.tlsParams" . -}}
{{- if eq $type "mysql" -}}
{{- printf "jdbc:mysql://%s:%s/%s%s" $host $port $name $tls -}}
{{- else if eq $type "oracle" -}}
{{- $oraTls := eq (get $cfg "sslEnabled" | toString | trim | lower) "true" -}}
{{- $oraFmt := include "bcceCommon.db.oracleUrlFormat" . -}}
{{- if and $oraTls (eq $oraFmt "serviceName") -}}
{{- printf "jdbc:oracle:thin:@tcps://%s:%s/%s?ssl_server_dn_match=false" $host $port $name -}}
{{- else if $oraTls -}}
{{- printf "jdbc:oracle:thin:@(DESCRIPTION=(ADDRESS=(PROTOCOL=TCPS)(HOST=%s)(PORT=%s))(CONNECT_DATA=(SID=%s))(SECURITY=(SSL_SERVER_DN_MATCH=FALSE)))" $host $port $name -}}
{{- else if eq $oraFmt "serviceName" -}}
{{- printf "jdbc:oracle:thin:@//%s:%s/%s" $host $port $name -}}
{{- else -}}
{{- printf "jdbc:oracle:thin:@%s:%s:%s" $host $port $name -}}
{{- end -}}
{{- else if eq $type "mssql" -}}
{{- printf "jdbc:sqlserver://%s:%s;databaseName=%s%s" $host $port $name $tls -}}
{{- else -}}
{{- printf "jdbc:postgresql://%s:%s/%s%s" $host $port $name $tls -}}
{{- end -}}
{{- end -}}
{{- end -}}

{{- /*
  BCCE-5896 follow-up, COMPLETED BY BCCE-6142 — DATABASE TLS PARAMETERS, cp-only.

  🔴 WHY THIS EXISTS. Until BCCE-5896 the cp URL carried NO TLS parameters at all, and
  for SQL Server that is not a gap but a BREAKAGE: mssql-jdbc defaults `encrypt=true`
  (12.6.1, which the helper image bundled when this was written; and 13.2.1.jre11, the
  catalog's driver, which since BCCE-6323 the operator uploads as a supplement and the
  probe and the services both load -- re-MEASURED for BCCE-4742: a bare URL still
  FAILS), so a bare
  `jdbc:sqlserver://h:p;databaseName=d` is REFUSED against any self-signed server with
  *"the driver could not establish a secure connection ... encrypt is set to true and
  trustServerCertificate is false"*. MEASURED 2026-09-21 in-cluster, app-representative
  (no injected properties), against the local SQL Server 2022:

      bare (what this chart used to render)      FAIL
      encrypt=false                              OK
      encrypt=true;trustServerCertificate=true   OK

  ⚠ AND THE INIT CONTAINER DID NOT CATCH IT. DatabaseChecker hardcodes
  `encrypt=false` + `trustServerCertificate=true` into its own Properties for
  SQLSERVER, so `check-db-connectivity` goes GREEN on a URL the application then
  cannot use. A passing probe was never evidence here. Fixed alongside this.

  THE THREE TIERS, ALL THREE NOW IMPLEMENTED:

    tier 1  sslEnabled unset/false  -> TLS off, stated explicitly, never left implicit
    tier 2  sslEnabled=true         -> encrypted, server certificate NOT verified
    tier 3  + sslRejectUnauthorized -> encrypted AND CA-verified   [BCCE-6142]

  ORACLE HAS NO TIER 2 (BCCE-4742 D4): any Oracle TLS is CA-verified, whatever
  sslRejectUnauthorized says -- see bcceCommon.db.tlsVerify.

  ⚠ TIER 3 IS verify-CA, NOT verify-full — chain validation, no hostname check where
  the driver lets us choose. Decision (Shiv, 2026-09-21): `sslRejectUnauthorized`
  literally means "reject a certificate that does not chain to a trusted CA", and DB
  certificates are routinely issued for a name other than the `dbHost` BCCE connects
  through, so demanding a hostname match would reject connections the operator asked
  to verify and did not ask to pin.

  PER-ENGINE, ALL MEASURED 2026-09-21 — the three drivers do NOT behave alike:

    mysql     `sslMode=VERIFY_CA` needs NO keystore URL parameter. Connector/J reads
              the JVM truststore natively.
    postgres  🔴 `sslmode=verify-ca` ALONE FAILS — *"Could not open SSL root certificate
              file /home/bcceUser/.postgresql/root.crt"*. pgjdbc does not consult the
              JVM truststore by default; it wants a PEM at that fixed path. Adding
              `sslfactory=org.postgresql.ssl.DefaultJavaSSLFactory` is what redirects it
              to the JVM's own trust material. Do NOT drop that parameter.
    mssql     `trustServerCertificate=false` reads the JVM truststore natively, but
              mssql-jdbc ALWAYS validates the hostname as well — there is no chain-only
              mode, and the CP Database Resource has no field for
              `hostNameInCertificate`. ⚠ SO MSSQL VERIFICATION SUCCEEDS ONLY WHEN THE
              CERTIFICATE MATCHES `dbHost`. Implemented anyway, because the alternative
              is refusing a configuration the CP can express; the limitation is stated
              here so the failure is recognisable rather than mysterious. (Stated for
              operators in values.yaml and README.md too, since BCCE-4742.)
    oracle    NOT HERE. Oracle's TLS is a different URL shape (tcps:// or a TCPS connect
              descriptor), built by bcceCommon.db.url -- see the next paragraph.

  Where the trust material itself comes from — the CP CA Secret, the augmented copy of
  the JDK `cacerts`, and the JVM flags that point at it — is
  bcceCommon.db.trustStoreInitContainer and its siblings below. This helper only writes
  the URL half; without that init container tier 3 would ask three drivers to verify
  against a truststore that does not contain the CP's CA.

  ⚠ ORACLE EMITS NOTHING HERE, AND THAT IS NOT A GAP (BCCE-4742). Oracle expresses TLS
  through the URL's SHAPE -- jdbc:oracle:thin:@tcps://... or a TCPS connect descriptor --
  not through a query suffix, so the oracle arm of bcceCommon.db.url builds its TLS URL
  itself and never appends this helper's output. The trust half (the augmented
  truststore below) IS reused for Oracle, unchanged, through bcceCommon.db.tlsVerify.
  Until BCCE-4742 this paragraph said Oracle was out of scope: the helper failed the
  render at tier 3, and at tier 2 db.url silently dropped TLS and rendered a PLAIN URL
  (measured: ORA-17800 "Got minus one from a read call" against a TCPS port, or an
  UNENCRYPTED connection with SSL ticked against a plain one). Both are fixed; the fail
  is removed (D5).

  ⚠ sslEnabled IS THE MASTER SWITCH. sslRejectUnauthorized=true with sslEnabled
  false/unset lands in tier 1 (no TLS) rather than failing. That is deliberate and
  conservative: what the CP sends for the reject field when SSL is OFF is not part of
  the contract we were given, so treating the combination as an error risks refusing to
  render every plaintext instance. The operator's intent to have no TLS is explicit in
  sslEnabled; nothing is silently downgraded, because there is nothing to downgrade.

  ⚠ cp-ONLY BY DESIGN. In standalone the operator supplies the whole
  global.database.url and can already append any parameter they like, so there is
  nothing to derive and nothing to fix. This helper is only ever reached from the cp
  arm of bcceCommon.db.url.

  Vocabularies differ per engine and are NOT interchangeable — mysql `sslMode` is
  camelCase with SCREAMING values, postgres `sslmode` is lowercase both ways, and
  mssql uses `;` separators rather than `?`/`&`.
*/ -}}
{{- define "bcceCommon.db.tlsParams" -}}
{{- $cfg := dig "cp" "resources" "dbconfig" dict (.Values.global | default dict) | default dict -}}
{{- $type := include "bcceCommon.db.persistenceType" . -}}
{{- $on := eq (get $cfg "sslEnabled" | toString | trim | lower) "true" -}}
{{- $verify := eq (get $cfg "sslRejectUnauthorized" | toString | trim | lower) "true" -}}
{{- if eq $type "mysql" -}}
{{- if and $on $verify -}}?sslMode=VERIFY_CA{{- else if $on -}}?sslMode=REQUIRED{{- else -}}?sslMode=DISABLED{{- end -}}
{{- else if eq $type "mssql" -}}
{{- if and $on $verify -}};encrypt=true;trustServerCertificate=false{{- else if $on -}};encrypt=true;trustServerCertificate=true{{- else -}};encrypt=false{{- end -}}
{{- else if eq $type "postgres" -}}
{{- if and $on $verify -}}?sslmode=verify-ca&sslfactory=org.postgresql.ssl.DefaultJavaSSLFactory{{- else if $on -}}?sslmode=require{{- else -}}?sslmode=disable{{- end -}}
{{- end -}}
{{- end -}}

{{- /*
  ============================================================================
  BCCE-6142 — SERVER-CERTIFICATE VERIFICATION (verify-CA) FOR THE DATABASE
  ============================================================================

  One mechanism, three consumers (bcce-cms, bcce-is, bcce-ps — the only charts that open
  a JDBC connection; bcceCommon.db.configMapName has no other caller). Since BCCE-4742 it
  also carries ORACLE TLS (TCPS), unchanged -- see bcceCommon.db.tlsVerify:

    bcceCommon.db.tlsVerify               "true"/"false" — is the trust machinery needed
                                          (tier 3, or any Oracle TLS)
    bcceCommon.db.trustStorePath          absolute path of the AUGMENTED store
    bcceCommon.db.trustStorePassword      its password — NOT a secret, see below
    bcceCommon.db.caCertSecretName        the CP Secret holding the CA
    bcceCommon.db.caCertSecretKey         the key inside it
    bcceCommon.db.trustStoreInitContainer the init container that builds it
    bcceCommon.db.trustStoreVolumes       CA Secret + shared emptyDir
    bcceCommon.db.trustStoreVolumeMount   the read-only mount of the store
    bcceCommon.db.trustStoreJvmOpts       the app container's JVM flags
    bcceCommon.db.trustStoreProbeEnv      the DB probes' JVM flags

  🔴 THE MECHANISM IS AN AUGMENTED COPY OF THE JDK cacerts, NOT AN EXCLUSIVE
  TRUSTSTORE, AND THAT CHOICE IS LOAD-BEARING. `-Djavax.net.ssl.trustStore` REPLACES
  the JVM's default trust material process-wide, so a store containing only the CP's
  database CA would make every other TLS client in the same JVM — licence enforcement,
  AuditSafe/Elasticsearch over https, any outbound webhook — stop trusting public CAs.
  Copying the JDK store first and IMPORTING INTO THE COPY makes trust purely additive.
  MEASURED 2026-09-21 inside bcce-cms-es9:1.8.0.003-CP-T01: 146 trustedCertEntry in the
  image's own cacerts, 148 after importing two CAs, and a TrustManagerFactory built on
  the result reports 146 public + 2 ours.

  🔴 THE INIT CONTAINER MUST SPLIT THE PEM. `keytool -importcert` on a bundle holding
  several certificates imports ONLY THE FIRST and still prints "Certificate was added to
  keystore" — silent partial trust. MEASURED on the same image: naive import of a
  two-certificate bundle yields ONE alias, exit 0. So each certificate is extracted and
  imported under its own alias, and the count is verified afterwards.

  The split is done with awk rather than `csplit -f ... '/BEGIN CERTIFICATE/' '{*}'`
  because csplit's FIRST chunk is everything preceding the first match — and CA bundles
  routinely carry a `subject=`/`issuer=` preamble, which keytool then rejects. The awk
  form emits only the BEGIN..END blocks, so any preamble, trailer or blank line between
  certificates is dropped rather than handed to keytool.

  WHY THE SERVICE'S OWN IMAGE AND NOT bcce-helper-utility (decision D-P): these images
  ship a full Temurin JDK 17 (JAVA_HOME=/usr/lib/jvm/temurin-17), so `keytool` is
  present, and using the same image means the store is built by the same JDK that will
  read it — no format or provider skew between builder and consumer. Verified present in
  the image: keytool, awk, and $JAVA_HOME/lib/security/cacerts (a symlink to the
  distro's /etc/pki/java/cacerts, which `cp` follows).

  ⚠ PATHS AND VOLUME NAMES ARE HELPER-OWNED, NOT per-chart values entries, and that is a
  DELIBERATE DIVERGENCE from the searchMtls precedent in bcce-cms (whose shape — an
  already-existing CP-named Secret, mounted read-only, `items:` built conditionally —
  this otherwise copies). searchMtls needs a values knob because its mount path is read
  by APPLICATION code through elasticsearch.mtls.dir. Nothing in any service reads these
  paths: only the init container above and the JVM flag below, both rendered here. And
  the precedent does not generalise — bcce-is has no `volumeMounts:` map at all, and
  bcce-ps's is documented in its own values.yaml as read by NO template (BCCE-6027
  deleted the storage members of it for exactly that reason). Adding entries there would
  recreate the dead-values problem that ticket had just cleaned up.
*/ -}}

{{- /*
  The trust gate, and the only place the CA Secret fields are validated.

  WHAT "true" MEANS. Not "the operator asked to verify" but "the CA-trust machinery is
  REQUIRED": the db-ca-truststore init container, the two pod volumes, the app's
  BCCE_<SVC>_OPTS and the probes' JAVA_TOOL_OPTIONS all render iff this is "true". That
  is two cases since BCCE-4742:

    mysql / postgres / mssql   sslEnabled=true AND sslRejectUnauthorized=true  (tier 3)
    oracle                     sslEnabled=true, WHATEVER sslRejectUnauthorized says

  🔴 WHY ORACLE IGNORES sslRejectUnauthorized (decision D4, Shiv, 2026-11-09). Oracle JDBC
  has NO encrypt-without-verify mode: MEASURED on ojdbc 21.1 and 23.26.3, every TCPS
  connect without the server's CA in the truststore fails PKIX, and no trust-all property
  exists. So "encrypt but do not verify" cannot be honoured for Oracle, and the two
  choices were to refuse sslRejectUnauthorized=false or to verify anyway. D4 chose to
  verify: the CP form requires the CA Secret name and key whenever SSL is on (including
  at sslRejectUnauthorized=false), so the CA is always available. The consequence is
  STATED, because it is stricter than the other three engines at the same setting: an
  Oracle Database Resource with sslRejectUnauthorized=false still REJECTS a server whose
  certificate does not chain to that CA. The init container prints this at every Oracle
  start (bcceCommon.db.trustStoreInitContainer), and the operator docs say it. The host
  name is NOT checked (ssl_server_dn_match=false in the URL -- bcceCommon.db.url, D3).
  Until BCCE-4742 Oracle returned "false" here and bcceCommon.db.tlsParams failed the
  render at tier 3 instead; that fail is removed (D5).

  cp-only and presence-gated for the same reason every other db.* consumer is: outside a
  cp provision there is no Database Resource, the operator owns the whole JDBC URL, and
  anything they want appended to it they can append themselves.

  THE TWO CA FIELDS ARE REQUIRED AND ARE ENFORCED. The CP makes sslCertSecretName and
  sslCACertSecretKey mandatory whenever sslEnabled is true, so whenever this gate opens
  they are present in a well-formed injection; a missing one means the resource was
  hand-edited or the contract moved, and rendering a Secret volume with an empty
  secretName produces a pod the API server rejects long after helm reported success.
  Oracle gets its own message, because "you asked for a VERIFIED connection" would be
  false for an Oracle resource at sslRejectUnauthorized=false.

  This validates that the two FIELDS are non-empty. Whether the named Secret and key
  EXIST is only knowable at runtime -- see bcceCommon.db.trustStoreVolumes (optional
  volume) and the init container's "missing or empty" check.
*/ -}}
{{- define "bcceCommon.db.tlsVerify" -}}
{{- if and (eq (include "bcceCommon.installMode" .) "cp") (eq (include "bcceCommon.db.present" .) "true") -}}
{{- $cfg := dig "cp" "resources" "dbconfig" dict (.Values.global | default dict) | default dict -}}
{{- $on := eq (get $cfg "sslEnabled" | toString | trim | lower) "true" -}}
{{- $verify := eq (get $cfg "sslRejectUnauthorized" | toString | trim | lower) "true" -}}
{{- $type := include "bcceCommon.db.persistenceType" . -}}
{{- $oracle := eq $type "oracle" -}}
{{- if or (and $on $verify) (and $on $oracle) -}}
{{- range $key := (list "sslCertSecretName" "sslCACertSecretKey") -}}
{{- if not (get $cfg $key | default "" | toString | trim) -}}
{{- if $oracle -}}
{{- fail (printf "BCCE: the selected Oracle Database Resource has SSL on (sslEnabled=true) but global.cp.resources.dbconfig.%s is missing or empty. Oracle JDBC has no encrypt-without-verify mode, so BCCE ALWAYS verifies an Oracle server's certificate chain against the CA named by sslCertSecretName (the Secret, which must already exist in this namespace) and sslCACertSecretKey (the key inside it) -- even when sslRejectUnauthorized=false. Refusing to render rather than mounting a Secret volume with no name." $key) -}}
{{- else -}}
{{- fail (printf "BCCE: the selected Database Resource asks for a VERIFIED TLS connection (sslEnabled=true, sslRejectUnauthorized=true) but global.cp.resources.dbconfig.%s is missing or empty. The CP makes both sslCertSecretName (the Secret holding the CA, which must already exist in this namespace) and sslCACertSecretKey (the key inside it) mandatory whenever SSL is on, so an absent one means the resource is malformed. Refusing to render rather than mounting a Secret volume with no name." $key) -}}
{{- end -}}
{{- end -}}
{{- end -}}
true
{{- else -}}false{{- end -}}
{{- else -}}false{{- end -}}
{{- end -}}

{{- /*
  The augmented store's absolute path — ONE source of truth, and the directory half of
  it is derived from this value (`| dir`) wherever a mount path is needed, so the file
  and its mount can never drift apart.

  It sits under /etc/bcce rather than /usr/bcce-<service>: the same three services carry
  three different application roots, and this is one shared mechanism, not three.
*/ -}}
{{- define "bcceCommon.db.trustStorePath" -}}
/etc/bcce/db-tls/truststore/cacerts
{{- end -}}

{{- /*
  ⚠ THIS IS NOT A SECRET, AND THE VALUE IS THE POINT.

  `changeit` is the JDK's own documented password for `cacerts` — the store this one is a
  COPY of. keytool refuses a store password shorter than six characters, so some value
  must be chosen; keeping the JDK's means the copy opens with the password it already
  had and no `keytool -storepasswd` step is needed.

  A truststore holds PUBLIC certificates only. Nothing in it is confidential, the
  password guards an integrity check rather than confidentiality, and it is rendered in
  clear into the Deployment on purpose so that no reader mistakes it for a credential
  that leaked. Do not "fix" this into a generated value or a Secret reference: that adds
  a rotation problem and protects nothing.
*/ -}}
{{- define "bcceCommon.db.trustStorePassword" -}}
changeit
{{- end -}}

{{- /*
  The init container that builds the augmented store. Emits NOTHING unless
  bcceCommon.db.tlsVerify is "true" (tier 3, or any Oracle TLS), so every non-Oracle
  tier-1 and tier-2 render is byte-identical to before BCCE-6142.

  It runs the service's own image (see D-P above) with an inline `sh -c` script. The
  script is fail-LOUD at four points, because each of them otherwise degrades into a
  running pod that silently does not verify anything:

    JAVA_HOME unset / no cacerts  -> the image is not what this helper assumes
    CA bundle missing or empty    -> the Secret is ABSENT, the named key is ABSENT from
                                     it, or the value is empty. The message names BOTH
                                     the Secret and the key. REACHABLE for the first two
                                     only because the db-ca-cert volume is `optional`
                                     (BCCE-4742, see bcceCommon.db.trustStoreVolumes);
                                     before that the kubelet refused the mount first.
    zero PEM certificates in it   -> the key holds something that is not a certificate
    imported != found in the PEM  -> the partial-trust case keytool reports as success

  ORACLE (BCCE-4742 D4) gets two extra lines in the log after a successful import: that
  the chain is ALWAYS verified even at sslRejectUnauthorized=false (stricter than the
  other engines), and a hint for the most likely operator error -- SSL ticked but dbPort
  left on the listener's plain TCP port. Both are rendered for Oracle only, so every
  non-Oracle render is byte-identical.

  Callers gate their `initContainers:` key on this being non-empty, exactly as they
  already do for bcceCommon.storagePreflightContainers.
*/ -}}
{{- define "bcceCommon.db.trustStoreInitContainer" -}}
{{- if eq (include "bcceCommon.db.tlsVerify" .) "true" -}}
{{- $store := include "bcceCommon.db.trustStorePath" . -}}
{{- $storeDir := $store | dir -}}
{{- $caDir := printf "%s/ca" ($storeDir | dir) -}}
- name: db-ca-truststore
  image: {{ include "bcceCommon.image" . | quote }}
  imagePullPolicy: {{ include "bcceCommon.imagePullPolicy" (dict "ctx" .) }}
  command: ["/bin/sh", "-c"]
  args:
    - |
      set -eu
      src="${JAVA_HOME:-}/lib/security/cacerts"
      if [ -z "${JAVA_HOME:-}" ]; then
        echo "BCCE: JAVA_HOME is not set in this image, so the JDK truststore cannot be located." >&2
        exit 1
      fi
      if [ ! -r "$src" ]; then
        echo "BCCE: no readable JDK truststore at ${src}." >&2
        exit 1
      fi
      if [ ! -s "$BCCE_DB_CA_PEM" ]; then
        echo "BCCE: the database CA bundle at ${BCCE_DB_CA_PEM} is missing or empty. It is projected from Secret {{ include "bcceCommon.db.caCertSecretName" . }} key {{ include "bcceCommon.db.caCertSecretKey" . }}; check that the Secret exists in this namespace and that the key holds the CA certificate." >&2
        exit 1
      fi
      expected=$(grep -c '^-----BEGIN CERTIFICATE-----' "$BCCE_DB_CA_PEM" || true)
      if [ "${expected:-0}" -lt 1 ]; then
        echo "BCCE: ${BCCE_DB_CA_PEM} contains ZERO PEM certificates. The database CA must be PEM-encoded (-----BEGIN CERTIFICATE-----)." >&2
        exit 1
      fi
      cp "$src" "$BCCE_DB_TRUSTSTORE"
      chmod u+w "$BCCE_DB_TRUSTSTORE"
      split=/tmp/bcce-db-ca-split
      mkdir -p "$split"
      awk -v d="$split" '
        /^-----BEGIN CERTIFICATE-----/ { n++; f = d "/ca-" n ".pem"; blk = 1 }
        blk                            { print > f }
        /^-----END CERTIFICATE-----/   { blk = 0; if (f) close(f) }
      ' "$BCCE_DB_CA_PEM"
      i=0
      for f in "$split"/ca-*.pem; do
        i=$((i + 1))
        keytool -importcert -noprompt -trustcacerts \
          -keystore "$BCCE_DB_TRUSTSTORE" -storepass "$BCCE_DB_TRUSTSTORE_PASSWORD" \
          -alias "bcce-db-ca-${i}" -file "$f"
      done
      imported=$(keytool -list -keystore "$BCCE_DB_TRUSTSTORE" -storepass "$BCCE_DB_TRUSTSTORE_PASSWORD" | grep -c '^bcce-db-ca-' || true)
      if [ "${imported:-0}" -ne "$expected" ]; then
        echo "BCCE: imported ${imported} of ${expected} database CA certificate(s). keytool reports success after importing only the FIRST certificate of a bundle, so a shortfall here means the trust is PARTIAL." >&2
        exit 1
      fi
      echo "BCCE: imported ${imported} database CA certificate(s) into ${BCCE_DB_TRUSTSTORE}."
      {{- if eq (include "bcceCommon.db.persistenceType" .) "oracle" }}
      echo "BCCE: Oracle TLS (TCPS) ALWAYS verifies the database server's certificate chain against this CA, even when the Database Resource sets sslRejectUnauthorized=false -- Oracle JDBC has no encrypt-without-verify mode. This is stricter than MySQL, PostgreSQL and SQL Server at the same setting. The certificate's host name is NOT checked (ssl_server_dn_match=false)."
      echo "BCCE: Oracle TCPS needs the listener's TCPS port (commonly 2484), not its plain TCP port (commonly 1521). If check-db-connectivity then fails with ORA-17002 (I/O error: Connection closed), the Database Resource's dbPort is most likely the plain port."
      {{- end }}
  env:
    - name: BCCE_DB_CA_PEM
      value: {{ printf "%s/ca.crt" $caDir | quote }}
    - name: BCCE_DB_TRUSTSTORE
      value: {{ $store | quote }}
    {{- /* Clear on purpose — see bcceCommon.db.trustStorePassword. */}}
    - name: BCCE_DB_TRUSTSTORE_PASSWORD
      value: {{ include "bcceCommon.db.trustStorePassword" . | quote }}
  volumeMounts:
    - name: db-ca-cert
      mountPath: {{ $caDir }}
      readOnly: true
    - name: db-truststore
      mountPath: {{ $storeDir }}
    - name: init-tmp
      mountPath: /tmp
  resources:
    requests:
      cpu: 100m
      memory: 128Mi
    limits:
      cpu: 500m
      memory: 512Mi
  {{- /*
    BCCE-6027 (P1-T19): hardening only, no identity. These fields are container-ONLY --
    a pod cannot express them and a container does not inherit them. Identity is
    deliberately absent: this IS the service's own image, so the pod's 1100/2000 is
    already the right uid and restating it would create a second place to drift.
    BCCE-6375: the root filesystem is read-only. The script splits the CA bundle under
    /tmp, which is the pod's init-tmp emptyDir -- every pod that includes this helper
    (cms, is, ps) declares it.
  */}}
  securityContext:
    allowPrivilegeEscalation: false
    capabilities:
      drop:
        - ALL
    readOnlyRootFilesystem: true
{{- end -}}
{{- end -}}

{{- /*
  The CA Secret's name and key, resolved from the CP Database Resource. Both are
  validated by bcceCommon.db.tlsVerify before anything reads them, so whenever that gate
  is closed (below tier 3 on mysql/postgres/mssql, Oracle without TLS) they are simply
  empty rather than wrong.

  Like searchconfig's sslCertSecretName (design §3.6 Finding 1) this always names an
  ALREADY-EXISTING Secret in the DP namespace — there is no create/existingSecret split,
  because the chart never owns this object.
*/ -}}
{{- define "bcceCommon.db.caCertSecretName" -}}
{{- get (dig "cp" "resources" "dbconfig" dict (.Values.global | default dict) | default dict) "sslCertSecretName" | default "" | toString | trim -}}
{{- end -}}

{{- define "bcceCommon.db.caCertSecretKey" -}}
{{- get (dig "cp" "resources" "dbconfig" dict (.Values.global | default dict) | default dict) "sslCACertSecretKey" | default "" | toString | trim -}}
{{- end -}}

{{- /*
  The two pod volumes: the CP's CA Secret (read-only, projected to a fixed local
  filename) and the emptyDir the init container writes the augmented store into and the
  app container reads it from.

  Projecting the one named key to the fixed name ca.crt keeps the init container's path
  independent of whatever the CP called the key.

  🔴 THE CA SECRET VOLUME IS `optional: true`, AND THAT IS WHAT MAKES THE FAILURE LEGIBLE
  (BCCE-4742 decision D5 / E6). The CP does not check that the Secret it names exists.
  Without `optional`, a missing Secret -- or a Secret without the named key, since
  `items:` names exactly one -- makes the KUBELET refuse the mount before ANY init
  container runs: the pod sits at Init:0/N with a FailedMount event that names only one
  of the two (the Secret, or the key), and the init container's own message, which
  names both, is never reached. An earlier revision of this comment called that "the
  correct, visible failure"; it was neither the failure BCCE-6142 AC6 asked for nor the
  one this chart's init script was written to print.
  With `optional: true` the mount always succeeds -- missing Secret or missing key gives
  an empty directory -- so db-ca-truststore's `-s` check fires, exits 1 and names the
  Secret AND the key, and the pod goes Init:Error / Init:CrashLoopBackOff. It recovers
  by itself once the Secret appears (the kubelet re-syncs Secret volumes and retries the
  failed init container) -- MEASURED on a CP instance (BCCE-6717): the same pod object
  was Running 236 s after the Secret was created, and 0 FailedMount events for a
  missing Secret or a missing key. The pre-`optional` FailedMount behaviour described
  above is standard Kubernetes semantics; it was not re-observed in that testing.
  `optional` does NOT weaken verification: no CA means no import means the init container
  fails, so nothing downstream ever runs on an unaugmented store.
*/ -}}
{{- define "bcceCommon.db.trustStoreVolumes" -}}
{{- if eq (include "bcceCommon.db.tlsVerify" .) "true" -}}
- name: db-ca-cert
  secret:
    secretName: {{ include "bcceCommon.db.caCertSecretName" . }}
    defaultMode: {{ include "bcceCommon.secretDefaultMode" . }}
    optional: true
    items:
      - key: {{ include "bcceCommon.db.caCertSecretKey" . }}
        path: ca.crt
- name: db-truststore
  emptyDir: {}
{{- end -}}
{{- end -}}

{{- /*
  The app container's mount of the augmented store. Read-only: the store is finished by
  the time the app container starts, and a writable mount would let the application
  mutate its own trust anchors.
*/ -}}
{{- define "bcceCommon.db.trustStoreVolumeMount" -}}
{{- if eq (include "bcceCommon.db.tlsVerify" .) "true" -}}
- name: db-truststore
  mountPath: {{ include "bcceCommon.db.trustStorePath" . | dir }}
  readOnly: true
{{- end -}}
{{- end -}}

{{- /*
  The env entry that actually puts the augmented store in front of the JVM.

  🔴 IT IS NOT JAVA_OPTS, AND IT MUST NOT BE. Every one of these three services is
  launched by the Gradle start script at bin/<chart-name>, whose last line is

      printf '%s\n' "$DEFAULT_JVM_OPTS $JAVA_OPTS $BCCE_<SERVICE>_OPTS"

  so the image already offers a SECOND, per-application options variable that is
  appended AFTER JAVA_OPTS. Using it means the chart never has to parse, merge or
  overwrite an operator's JAVA_OPTS — and bcce-cms and bcce-ps both ship one
  (`-Xms512m -Xmx1024m`, `-Xms512m -Xmx2048m ...`) through .Values.env, which a second
  explicit JAVA_OPTS env entry in the same container would silently replace, taking the
  heap settings with it. Being appended last also means these flags win over anything an
  operator happens to put in JAVA_OPTS.

  THE VARIABLE NAME IS DERIVED, AND THE RULE IS GRADLE'S, NOT OURS: the start script's
  optsEnvironmentVar is the application name uppercased with non-alphanumerics replaced
  by underscores, suffixed `_OPTS`. Verified in all three images —
  bcce-cms -> BCCE_CMS_OPTS, bcce-is -> BCCE_IS_OPTS, bcce-ps -> BCCE_PS_OPTS — and the
  application name equals the chart name for all three, which is why .Chart.Name is a
  sound source here and would not be for a chart whose name diverged from its launcher.
*/ -}}
{{- define "bcceCommon.db.trustStoreJvmOpts" -}}
{{- if eq (include "bcceCommon.db.tlsVerify" .) "true" -}}
- name: {{ printf "%s_OPTS" (.Chart.Name | replace "-" "_" | upper) }}
  value: {{ printf "-Djavax.net.ssl.trustStore=%s -Djavax.net.ssl.trustStorePassword=%s" (include "bcceCommon.db.trustStorePath" .) (include "bcceCommon.db.trustStorePassword" .) | quote }}
{{- end -}}
{{- end -}}

{{- /*
  The same flags for the DB PROBE init containers (check-db-connectivity, check-db-schema)
  — and this is NOT an optional extra, it is what stops tier 3 (and, since BCCE-4742,
  any Oracle TLS) bricking the pod.

  🔴 THE PROBES CONNECT WITH THE URL THE CHART RENDERED. They read DATABASE_URL straight
  from the umbrella ConfigMap, so whenever tlsVerify is on they too are asked to verify
  the server certificate — from bcce-helper-utility, a DIFFERENT image whose JDK cacerts
  has never heard of the CP's CA. Without these flags check-db-connectivity fails, the pod never
  reaches its app container, and the feature is unusable. It is also why
  bcceCommon.db.trustStoreInitContainer is ordered AHEAD OF THE PROBES at every call site:
  the probes depend on the store it writes. (It was "FIRST at every call site" until
  BCCE-6323 put artifact delivery ahead of it in bcce-cms/is/ps. Nothing about this
  dependency changed — the supplement container needs no truststore and the truststore
  container needs no JDBC driver — but the ordinal did.)

  Leaving the probes unverified instead was rejected: BCCE-5896 had just finished
  deleting the TLS overrides in DatabaseChecker for the very reason that a probe testing
  a DIFFERENT connection from the application's is a green light in front of a broken
  service.

  JAVA_TOOL_OPTIONS, not JAVA_OPTS, and BCCE-6323 did not change that. The JVM reads
  JAVA_TOOL_OPTIONS itself, so this works whatever starts it: the image ENTRYPOINT, the
  `sh -c` retry loop in check-db-schema, or a bare `java -jar`. Verified in
  bcce-helper-utility:1.8.0-6129.1 — "Picked up JAVA_TOOL_OPTIONS", and
  -XshowSettings:properties confirms both properties are set.

  ⚠ A PRIOR REVISION OF THIS COMMENT justified the choice by "the helper image's ENTRYPOINT is
  `java -jar /app/bcce-helper-utility.jar` with NO WRAPPER SCRIPT to read a JAVA_OPTS variable".
  That sentence is now FALSE — BCCE-6323 made the ENTRYPOINT /app/bcce-helper-utility.sh, which
  assembles the JDBC driver classpath and execs `java -cp`. The conclusion is unaffected and the
  premise is not, which is exactly the shape that survives a change unnoticed. The wrapper
  deliberately does NOT read a JAVA_OPTS-style variable of its own: one JVM-option channel, and
  it is the one the JVM already honours.
*/ -}}
{{- define "bcceCommon.db.trustStoreProbeEnv" -}}
{{- if eq (include "bcceCommon.db.tlsVerify" .) "true" -}}
- name: JAVA_TOOL_OPTIONS
  value: {{ printf "-Djavax.net.ssl.trustStore=%s -Djavax.net.ssl.trustStorePassword=%s" (include "bcceCommon.db.trustStorePath" .) (include "bcceCommon.db.trustStorePassword" .) | quote }}
{{- end -}}
{{- end -}}

{{- /*
  JDBC driver class. Verified against DatabaseChecker.getDriverClassName, which has
  a case for all four engines, postgres included -- the older note here ("NO
  postgres case ... emitted for symmetry under D9") was stale and is gone
  (BCCE-4742). The class must exist in the driver the operator uploads as a
  supplement; DatabaseChecker loads it by name.
*/ -}}
{{- define "bcceCommon.db.driver" -}}
{{- include "bcceCommon.db.assertComplete" . -}}
{{- if ne (include "bcceCommon.installMode" .) "cp" -}}
{{- get (dig "database" dict (.Values.global | default dict) | default dict) "driver" | toString -}}
{{- else -}}
{{- $type := include "bcceCommon.db.persistenceType" . -}}
{{- if eq $type "mysql" -}}
com.mysql.cj.jdbc.Driver
{{- else if eq $type "oracle" -}}
oracle.jdbc.OracleDriver
{{- else if eq $type "mssql" -}}
com.microsoft.sqlserver.jdbc.SQLServerDriver
{{- else -}}
org.postgresql.Driver
{{- end -}}
{{- end -}}
{{- end -}}

{{- /*
  Connection credentials, read straight off the injected resource instance.

  Both arrive DECRYPTED: the CP decrypts password-typed resource-instance fields
  before the provisioner call, so the value reaching the chart is usable as-is in
  a Secret's stringData.

  PLAINTEXT on purpose. The init containers' DATABASE_PASSWORD env has always
  carried the raw password (charts/bcce-cms/templates/deployment.yaml:66), and
  that is the contract these keys feed. The base64 form some services expect
  INSIDE a properties file is a separate, file-only encoding — a consumer that
  needs it calls bcceCommon.db.password and b64enc's at render time, rather than
  a second pre-encoded key being published here. Reconciling the two encodings
  across all services is BCCE-5914.

  Deliberately NOT trimmed: leading/trailing whitespace can be significant in a
  credential.
*/ -}}
{{- define "bcceCommon.db.username" -}}
{{- include "bcceCommon.db.assertComplete" . -}}
{{- if ne (include "bcceCommon.installMode" .) "cp" -}}
{{- get (dig "database" dict (.Values.global | default dict) | default dict) "username" | toString -}}
{{- else -}}
{{- $cfg := dig "cp" "resources" "dbconfig" dict (.Values.global | default dict) | default dict -}}
{{- get $cfg "dbUser" | toString -}}
{{- end -}}
{{- end -}}

{{- define "bcceCommon.db.password" -}}
{{- include "bcceCommon.db.assertComplete" . -}}
{{- if ne (include "bcceCommon.installMode" .) "cp" -}}
{{- get (dig "database" dict (.Values.global | default dict) | default dict) "password" | toString -}}
{{- else -}}
{{- $cfg := dig "cp" "resources" "dbconfig" dict (.Values.global | default dict) | default dict -}}
{{- get $cfg "secretDbPassword" | toString -}}
{{- end -}}
{{- end -}}

{{- /*
  Object-name resolvers for the single umbrella-created ConfigMap + Secret (D1).
  Base follows bcceCommon.fullname's rule (global.instanceName wins over
  Release.Name) so multiple BCCE instances in one namespace do not collide.
  Distinct from each subchart's own `<fullname>-database` secret.

  Suffixes follow the conventions already in the chart tree (BCCE-5905): every
  ConfigMap ends in `-configmap` (e.g. test15-bcce-cms-configmap) and the one
  other umbrella-shared secret ends in `-secret` (<release>-registry-secret).
  So the derived pair is
      <instanceName|releaseName>-database-configmap
      <instanceName|releaseName>-database-secret
*/ -}}
{{- define "bcceCommon.db.configMapName" -}}
{{- $global := .Values.global | default dict -}}
{{- $db := dig "database" dict $global | default dict -}}
{{- $explicit := get $db "configMapName" | toString | trim -}}
{{- if $explicit -}}
{{- $explicit -}}
{{- else -}}
{{- printf "%s-database-configmap" (default .Release.Name $global.instanceName) -}}
{{- end -}}
{{- end -}}

{{- /*
  Credential object name. An operator-supplied global.database.existingSecret
  wins and suppresses creation (see bcceCommon.shouldCreateDbObjects) — the
  umbrella cannot see each subchart's secrets.database.existingSecret, so this
  global key is the umbrella-level escape hatch.
*/ -}}
{{- define "bcceCommon.db.secretName" -}}
{{- $global := .Values.global | default dict -}}
{{- $db := dig "database" dict $global | default dict -}}
{{- $existing := get $db "existingSecret" | toString | trim -}}
{{- $explicit := get $db "secretName" | toString | trim -}}
{{- if $existing -}}
{{- $existing -}}
{{- else if $explicit -}}
{{- $explicit -}}
{{- else -}}
{{- printf "%s-database-secret" (default .Release.Name $global.instanceName) -}}
{{- end -}}
{{- end -}}

{{- /*
  Umbrella create-gates (modelled on bcceCommon.shouldCreateRegistrySecret).
  PURE PREDICATES — never fail, so they are safe to evaluate from an umbrella
  template in standalone where no dbconfig exists. D11's "cp without a DBCONFIG
  is invalid" is enforced by bcceCommon.db.assertComplete at the consuming
  chart's guard, NOT here.
  Both return "true" or "" (empty = false), matching the registry idiom.

  BCCE-6029: the ConfigMap gate now also opens OUTSIDE cp, on global.database.url
  being set — that is what makes the one shared pair exist in standalone too. The
  cp arm is unchanged, so cp output is identical by inspection.

  These two REPLACE BCCE-5904's single `bcceCommon.shouldCreateDbObjects`, which
  gated both objects together and had no consumers yet.

  The split is deliberate (BCCE-5905). global.database.existingSecret is an
  escape hatch for the CREDENTIAL only — it says nothing about the url and
  driver. Gating the ConfigMap on it too would leave the subcharts'
  `envFrom: configMapRef` pointing at an object that does not exist: helm
  template renders that happily and the kubelet then wedges the pod at start
  with CreateContainerConfigError. So existingSecret gates the Secret alone.
*/ -}}
{{- define "bcceCommon.shouldCreateDbConfigMap" -}}
{{- if eq (include "bcceCommon.installMode" .) "cp" -}}
{{- if (include "bcceCommon.db.present" .) -}}
true
{{- end -}}
{{- else -}}
{{- if get (dig "database" dict (.Values.global | default dict) | default dict) "url" -}}
true
{{- end -}}
{{- end -}}
{{- end -}}

{{- define "bcceCommon.shouldCreateDbSecret" -}}
{{- $db := dig "database" dict (.Values.global | default dict) | default dict -}}
{{- $existing := get $db "existingSecret" | toString | trim -}}
{{- if and (eq (include "bcceCommon.shouldCreateDbConfigMap" .) "true") (not $existing) -}}
true
{{- end -}}
{{- end -}}

{{- /*
  ==========================================================================
  SEARCH (ELASTICSEARCH) CONFIG RESOLVERS (BCCE-5706)
  ==========================================================================

  Mode-branched helper family for the CP `SEARCHCONFIG` resource
  (`global.cp.resources.searchconfig.*`), following the same present/
  assertComplete/one-resolver-per-field shape BCCE-5904/5905/6029 established
  for bcceCommon.db.*. UNLIKE DBCONFIG, a search connection is OPTIONAL in
  BOTH modes — there is no "a BCCE instance cannot run without one" rule, so
  cp-mode-without-a-resource-attached is not an error: it falls back to
  reading global.search.* exactly like standalone does, which is also
  byte-identical to this chart's pre-BCCE-5706 behavior (global.elasticsearch.*
  was read directly, with no mode branching at all).

  ==========================================================================
  THE GOVERNING RULE FOR THIS FAMILY (BCCE-5706, 2026-09-09) — READ FIRST
  ==========================================================================

  cp mode is a value SOURCE, not a behaviour SWITCH.

  A cp arm below may change WHERE a value comes from — the CP SEARCHCONFIG
  resource instead of global.search.* — and nothing else. It must never
  hard-code WHAT BCCE does, and it must never impose a constraint standalone
  does not have. A forced literal in a cp arm is unoverridable by anyone,
  ever: not by the wizard's values editor, not by --set, not by the recipe.

  Behavioural defaults FOR CP therefore live in the RECIPE
  (tp-helm-charts .../recipes/bcce/1.8.0/recipe.yaml, under
  helmCharts[0].values[0].content -> global.search.*), where they are visible
  in the concrete recipe and overridable. hostnameVerification and
  validateCertificate are set there today; both used to be forced here.

  The previous revision of this family broke that rule in NINE of these
  helpers (four forced literals, five forced blanks) plus a cp-only
  validation gate. If you are adding a cp arm, it selects a source or it does
  not belong here.

  EXACTLY ONE mode-conditional survives, and it is not a behaviour:
  apiKeyEncoded. In cp the credential arrives as a Secret REFERENCE consumed
  by a discrete secretKeyRef, so the properties-file value-sink is empty by
  construction. That is a difference in DELIVERY MECHANISM, not in behaviour.

  Helpers:
    bcceCommon.search.present              pure predicate — any searchconfig field set
    bcceCommon.search.assertComplete       validation; emits nothing, fails loudly
    bcceCommon.search.searchType           <- cp engine, lowercased (Elasticsearch|OpenSearch)
    bcceCommon.search.host                 <- cp endpoint
    bcceCommon.search.port                 <- cp port
    bcceCommon.search.scheme               http|https, independent of mtlsEnabled
    bcceCommon.search.authMode             basic|apiKey <- cp authType (cp default apiKey)
    bcceCommon.search.username             standalone value; in cp the credential is a Secret
                                            REFERENCE — see basicAuthSecretName
    bcceCommon.search.password             ditto
    bcceCommon.search.apiKeyId             no cp arm — CP has no "id" field (absence, not forcing)
    bcceCommon.search.apiKey               ditto
    bcceCommon.search.apiKeyEncoded        properties-file sink; blank in cp — the ONE
                                            documented mode-conditional, see the rule above
    bcceCommon.search.apiKeySecretName     cp-mode-ONLY — fails if called outside cp mode
    bcceCommon.search.apiKeySecretKey      cp-mode-ONLY — ditto
    bcceCommon.search.basicAuthSecretName  cp-mode-ONLY <- cp basicAuthKey; the Secret holding
                                            username+password (CP PRD §Basic Auth Secret format)
    bcceCommon.search.hostnameVerification no cp arm — recipe-supplied for CP
    bcceCommon.search.mtlsFlagOn           "true"/"false"; BCCE-6147 — standalone-only read of
                                            global.search.mtlsEnabled (flat: unset==false);
                                            always "false" in cp, which never reads this field
    bcceCommon.search.mtlsEnabled          "true"/"false"; standalone: flag-authoritative
                                            (mtlsFlagOn above), fail()s if true + incomplete
                                            client-cert material; cp: still DERIVED — both
                                            client-cert keys present (BCCE-6147, mode split)
    bcceCommon.search.certSecretName       the one Secret bundling CA/client cert material
    bcceCommon.search.caCertSecretKey      usable with or without mtlsEnabled
    bcceCommon.search.mtlsClientPrivateKeySecretKey  mTLS-only
    bcceCommon.search.mtlsClientCertSecretKey        mTLS-only
    bcceCommon.search.validateCertificate  no cp arm — recipe-supplied for CP
    bcceCommon.search.includeSystemTrust   no cp arm at all (CP cannot express it)
    bcceCommon.search.refreshPolicy        no cp arm — native-only write-refresh tuning
                                            knob (WAIT_UNTIL|IMMEDIATE|NONE), never blank
    bcceCommon.search.index                <- cp index, trimmed; ALSO selects the index mode
    bcceCommon.search.fixedIndexMode       DERIVED from index, identically in both modes
    bcceCommon.search.configMapName        umbrella ConfigMap object name
    bcceCommon.shouldCreateSearchConfigMap umbrella create-gate, ConfigMap (no matching
                                            Secret gate — see §2.2 of the design: cp hands
                                            the API key as a reference, not a value, so there
                                            is deliberately no umbrella-owned Secret to create)

  THE INDEX MODE IS DERIVED, NOT CONFIGURED (BCCE-5706, decision 2026-09-09). An index value
  supplied — from EITHER source — selects fixed-index mode and IS the complete index name; a
  blank one selects the legacy per-tenant monthly-rolling index. `global.search.fixedIndexMode`
  is RETIRED and hard-fails via assertRemovedGlobals. This is non-breaking (the shipped defaults
  were already index:"" + fixedIndexMode:false) and it closes a silent bug: an `index` set while
  fixedIndexMode was false used to be discarded without a word. It also makes the invalid state
  — fixed mode with no name — unrepresentable rather than something a fail() has to catch.

  TRAP, called out once here rather than at every call site: mtlsEnabled/validateCertificate
  are BOOLEAN-shaped values threaded through this chart's existing STRING convention (like
  the already-shipped opensearchSslHostVerification: "true"|"false") — a bare Helm `if` guard
  wrapped directly around one of these two helpers' `include` call is truthy on BOTH "true"
  and "false" (a non-empty string is truthy regardless of content), so every caller, including
  assertComplete's own conditional-requiredness pass below, MUST compare
  `eq (include ...) "true"` explicitly. This is the general form of the trap Revision 4/9's
  own R2-B2/R3-N3 notes flagged for the volume-mount idiom specifically.

  NOT SUBJECT TO THAT TRAP, deliberately: fixedIndexMode's own `if (include ...index)` test.
  `index` is a NAME, not a boolean — an index literally called "false" is a valid Elasticsearch
  index name, and treating it as "supplied" is the correct answer, so a plain emptiness test is
  right here where it would be wrong two lines up.

  SECOND TRAP, SPECIFIC TO THE CP'S REAL DATA SHAPE — `| default "" |` BEFORE EVERY `toString`
  IN THIS FAMILY IS LOAD-BEARING, NOT STYLE. An EXPLICIT YAML `null` is not the same as a missing
  key: `get $cfg "k" | toString` yields "" for a missing key but the literal string "<nil>" for a
  key present with a null value — and "<nil>" is TRUTHY. Measured in-tree, not argued.

  That distinction matters here more than anywhere else in the chart, because explicit nulls are
  EXACTLY what the CP sends. The orchestrator walks every field the SEARCHCONFIG metadata
  declares and injects all of them — including the ones the operator's chosen authType/sslEnabled
  left unfilled, which arrive as null rather than absent. Measured on the live `es9-basic`
  resource: authType=basic, with apiKeySecretName, apiKeySecretKey, sslCertSecretName,
  sslCACertSecretKey, sslClientPrivateKeySecretKey and sslClientCertSecretKey ALL explicit null.

  Caught during BCCE-5706's own implementation: mtlsEnabled, derived from the client-cert pair,
  reported "true" for a resource carrying no client certificates at all, because both nulls
  stringified to "<nil>". A bare `if $x` on the RAW value is safe (nil is falsy); the moment it
  is piped through toString it is not. Do not remove these `default ""` steps.
*/ -}}

{{- /*
  bcceCommon.search.mtlsFlagOn (BCCE-6147) — THE single predicate for "does
  global.search.mtlsEnabled say on", called from every site in this chart that needs to
  answer that question. Do not re-derive it locally — that duplication is exactly this
  ticket's root cause (two independent, disagreeing re-implementations of "is mTLS
  present") reappearing one layer down as two disagreeing tests of this one flag.

  Cp NEVER reads this field and always resolves "false" here — PCP-22142 established that
  cp's own `sslEnabled` means "TLS is on, client cert optional", not "mutual TLS", so cp's
  mtlsEnabled stays wholly DERIVED from the client-cert pair, exactly as before this ticket
  (see bcceCommon.search.mtlsEnabled and bcce-cms.searchMtlsEnabled below).

  Standalone resolves "true" ONLY on the literal string "true". Every other shape —
  explicit "false", a bare YAML null (`mtlsEnabled:` with nothing after the colon, which
  stringifies to the truthy literal "<nil>" per the family TRAP note above), or the key
  simply absent — resolves "false". This is FLAT, not tri-state (BCCE-6147 design §3.2,
  human-ratified): the chart's own shipped default (values.yaml, global.search.mtlsEnabled:
  false) already IS a literal "false", so "unset" and "explicit false" are the SAME state
  by design, not two states requiring a hasKey discriminant. Measured consequence an
  implementer must not "fix": mtlsEnabled: null and mtlsEnabled: false behave identically
  everywhere this helper is consulted — if they ever diverge again, this helper has been
  bypassed somewhere.
*/ -}}
{{- define "bcceCommon.search.mtlsFlagOn" -}}
{{- if eq (include "bcceCommon.installMode" .) "cp" -}}
false
{{- else -}}
{{- $gsearch := dig "search" dict (.Values.global | default dict) | default dict -}}
{{- if eq (get $gsearch "mtlsEnabled" | default "" | toString) "true" -}}true{{- else -}}false{{- end -}}
{{- end -}}
{{- end -}}

{{- define "bcceCommon.search.present" -}}
{{- $cfg := dig "cp" "resources" "searchconfig" dict (.Values.global | default dict) | default dict -}}
{{- if or (get $cfg "engine") (get $cfg "endpoint") (get $cfg "port") (get $cfg "apiKeySecretName") (get $cfg "apiKeySecretKey") (get $cfg "index") -}}
true
{{- end -}}
{{- end -}}

{{- /*
  BCCE-6370 — "is the transaction store rdbms?" Emits "true" or "" (same convention as
  search.present; compare with `eq ... "true"`). The single switch every rdbms gate in the
  chart reads, in every subchart.

    standalone  global.search.searchType == rdbms (case/space-insensitive)
    cp          NO Search Resource attached. The resource alone decides in cp: attached means
                its engine (ES/OS), absent means rdbms. global.search.searchType is not read
                here; an explicit rdbms together with an attached resource is rejected by
                bcceCommon.search.assertNotRdbmsWithResource instead.

  NON-ASSERTING on purpose: it never calls search.assertComplete, so bcce-is/bcce-ps can ask
  it without inheriting bcce-cms's search-config validation.
*/ -}}
{{- define "bcceCommon.search.isRdbms" -}}
{{- if eq (include "bcceCommon.installMode" .) "cp" -}}
{{- if ne (include "bcceCommon.search.present" .) "true" -}}
true
{{- end -}}
{{- else -}}
{{- if eq (get (dig "search" dict (.Values.global | default dict) | default dict) "searchType" | default "" | toString | trim | lower) "rdbms" -}}
true
{{- end -}}
{{- end -}}
{{- end -}}

{{- /*
  BCCE-6370 (decision D1) — cp with a Search Resource attached AND an explicit
  global.search.searchType=rdbms is a contradiction: the resource says "index into
  Elasticsearch/OpenSearch", the value says "no index". Fail rather than let either win
  silently. Only an explicit rdbms can be caught — the values.yaml default (elasticsearch) is
  indistinguishable from an operator-set one, and is ignored in cp as every other
  global.search.* key is when a resource is attached. Called from validate-globals.yaml so it
  fires even with bcce-cms disabled.
*/ -}}
{{- define "bcceCommon.search.assertNotRdbmsWithResource" -}}
{{- if and (eq (include "bcceCommon.installMode" .) "cp") (eq (include "bcceCommon.search.present" .) "true") -}}
{{- if eq (get (dig "search" dict (.Values.global | default dict) | default dict) "searchType" | default "" | toString | trim | lower) "rdbms" -}}
{{- fail "BCCE: global.search.searchType=rdbms cannot be combined with an attached Search Resource. In cp mode the transaction store follows the Search Resource: attached means Elasticsearch/OpenSearch, none attached means rdbms. Detach the Search Resource to use rdbms, or remove global.search.searchType=rdbms to use the attached engine." -}}
{{- end -}}
{{- end -}}
{{- end -}}

{{- /*
  Validation gate. Emits NOTHING; either passes silently or aborts the render. Called by
  every value-producing helper below.

  Two independent checks, run in every render regardless of mode or presence:

  1. cp-mode completeness (ONLY when a searchconfig resource is actually attached — unlike
     bcceCommon.db.assertComplete, cp-without-a-resource is NOT an error here, since search
     connectivity is optional in every mode).
  2. the four-state trust/identity model's conditional-requiredness rules (design §3.4),
     against the MODE-RESOLVED values — so the rule holds identically whichever mode
     supplied them. This duplicates each field's own small source-selection instead of
     calling the public resolvers below, which would recurse back into this same
     assertComplete.
*/ -}}
{{- define "bcceCommon.search.assertComplete" -}}
{{- /* BCCE-6370: no search engine in rdbms mode, so nothing to validate — every global.search.* key is ignored. */ -}}
{{- if ne (include "bcceCommon.search.isRdbms" .) "true" -}}
{{- if eq (include "bcceCommon.installMode" .) "cp" -}}
{{- $cfg := dig "cp" "resources" "searchconfig" dict (.Values.global | default dict) | default dict -}}
{{- if eq (include "bcceCommon.search.present" .) "true" -}}
{{- /*
  BCCE-5706 (2026-09-09) — REQUIREDNESS NOW MIRRORS CP'S OWN, CONDITIONED THE WAY CP CONDITIONS
  IT. Measured against the live SEARCHCONFIG metadata (cp1_tscutdb.v3_resources): the CP renders
  the credential fields for the SELECTED authType only, and its PRD states in as many words that
  "the unused fields will be ignored at runtime". The previous revision demanded
  apiKeySecretName/apiKeySecretKey unconditionally, which rejected every basic-auth resource with
  a message claiming it was "incomplete" — it was not; it was a mode we refused to read.

  DROPPED FROM THE UNCONDITIONAL LIST, each for its own reason:
    * index                — CP marks it required:false, and it now SELECTS the index mode
                             rather than being mandatory (see fixedIndexMode).
    * sslRejectUnauthorized — DELETED from the CP contract. Not an oversight: the PRD says
                             certificate trust is enforced by the mandatory CA and "certificate
                             validation is always active — there is no override toggle". A hasKey
                             on a field the CP no longer ships aborted EVERY cp render with a
                             Search Resource attached.
    * sslEnabled           — required:false with a default; absent simply means false.
    * the engine==elasticsearch gate — see the note below.
*/ -}}
{{- range $key := (list "engine" "endpoint" "port" "scheme") -}}
{{- if not (get $cfg $key) -}}
{{- fail (printf "BCCE: the selected Search Resource is incomplete — global.cp.resources.searchconfig.%s is missing or empty. engine, endpoint, port and scheme are required on every Search Resource; a partial resource is rejected rather than rendered into a broken connection." $key) -}}
{{- end -}}
{{- end -}}
{{- /*
  Credential requiredness follows authType, exactly as the CP form does. authType is
  required:false with a CP-side default of apiKey, so an absent value means apiKey.
*/ -}}
{{- $authType := get $cfg "authType" | default "" | toString | trim | default "apiKey" -}}
{{- if eq $authType "basic" -}}
{{- if not (get $cfg "basicAuthKey") -}}
{{- fail "BCCE: the selected Search Resource sets Authentication Type = basic but leaves Basic Auth Secret Name (global.cp.resources.searchconfig.basicAuthKey) empty. That field names the Kubernetes Secret holding the credential, and it must contain exactly the two keys `username` and `password`." -}}
{{- end -}}
{{- else -}}
{{- range $key := (list "apiKeySecretName" "apiKeySecretKey") -}}
{{- if not (get $cfg $key) -}}
{{- fail (printf "BCCE: the selected Search Resource uses Authentication Type = apiKey but global.cp.resources.searchconfig.%s is missing or empty. Both the API Key Secret Name and the API Key Secret Key are required for apiKey auth. Note BCCE needs Elasticsearch's `encoded` form — base64(id:api_key) — as the Secret's value; the CP accepts any string there and does not check it." $key) -}}
{{- end -}}
{{- end -}}
{{- end -}}
{{- /*
  TLS trust requiredness follows sslEnabled, again mirroring the CP form: with SSL on, the CP
  makes the two cert-secret fields mandatory and the two CLIENT-cert fields optional — that is
  the whole point of PCP-22142, so that "TLS without mTLS" can be saved. The previous revision
  mapped sslEnabled straight onto mtlsEnabled and then demanded both client-cert keys, which
  rejected precisely the combination the CP was changed to permit.
*/ -}}
{{- if eq (get $cfg "sslEnabled" | toString) "true" -}}
{{- range $key := (list "sslCertSecretName" "sslCACertSecretKey") -}}
{{- if not (get $cfg $key) -}}
{{- fail (printf "BCCE: the selected Search Resource has SSL Enabled but global.cp.resources.searchconfig.%s is missing or empty. With SSL on, the certificate Secret and the CA certificate key inside it are both required — the CA is what the connection is validated against, and there is no bypass toggle." $key) -}}
{{- end -}}
{{- end -}}
{{- end -}}
{{- /*
  NO ENGINE GATE HERE, DELIBERATELY (BCCE-5706 / C13, 2026-09-09). The previous revision failed
  any cp resource whose engine was not elasticsearch. That was a cp-ONLY constraint with no
  standalone equivalent — standalone has supported searchType=opensearch since BCCE-4769, which
  live-verified an OpenSearch deployment connecting and creating its index over Basic auth.

  The real constraint is narrower and is ALREADY ENFORCED, mode-agnostically, one file over:
  bcce-cms/templates/configmap.yaml fails on searchType=opensearch + authMode=apiKey (BCCE-6043),
  which is the genuinely unsupported combination — OpenSearch has no API-Key authenticator before
  3.7 (measured against a live 2.19.6 cluster; BCCE-6049/6046). OpenSearch + basic falls through
  and works. Reinstating a blanket engine gate here would re-break that for no reason.

  STILL OPEN, tracked as Q4: the engine the operator picks in the CP wizard and the engine client
  compiled into the CMS image (es7/es8/es9/os, chosen at image-build time) can disagree, and Helm
  cannot see the image variant. That is a catalog/image-selection problem, not a values problem,
  and it is deferred until es9 is integrated. Do NOT solve it by adding a cp branch here.
*/ -}}
{{- end -}}
{{- end -}}
{{- $cp := eq (include "bcceCommon.installMode" .) "cp" -}}
{{- $searchCfg := dig "cp" "resources" "searchconfig" dict (.Values.global | default dict) | default dict -}}
{{- $useCp := and $cp (eq (include "bcceCommon.search.present" .) "true") -}}
{{- $gsearch := dig "search" dict (.Values.global | default dict) | default dict -}}
{{- $certSecretName := ternary (get $searchCfg "sslCertSecretName") (get $gsearch "certSecretName") $useCp -}}
{{- $caCertSecretKey := ternary (get $searchCfg "sslCACertSecretKey") (get $gsearch "caCertSecretKey") $useCp -}}
{{- $mtlsClientPrivateKeySecretKey := ternary (get $searchCfg "sslClientPrivateKeySecretKey") (get $gsearch "mtlsClientPrivateKeySecretKey") $useCp -}}
{{- $mtlsClientCertSecretKey := ternary (get $searchCfg "sslClientCertSecretKey") (get $gsearch "mtlsClientCertSecretKey") $useCp -}}
{{- /*
  BCCE-5706 (2026-09-09) — mTLS IS DERIVED FROM THE CLIENT-CERT PAIR, NOT FROM sslEnabled.

  The previous revision read cp's `sslEnabled` AS `mtlsEnabled` and then demanded both
  client-cert keys whenever it was true. CP means something else entirely by that field: with
  SSL on it makes the CA pair mandatory and the CLIENT pair optional, precisely so that TLS
  without mTLS can be saved (PCP-22142). So the old mapping rejected the single most common
  real-world configuration — a private-CA Elasticsearch with no client certificates.

  mTLS is now what it says: present iff BOTH halves of the client identity are supplied. That
  makes "mtlsEnabled=true but a client key missing" unrepresentable, so those two guards are
  gone as tautologies. The HALF-configured case is still an error and is checked directly —
  one client key without the other is a typo, not an intent.

  TLS TRUST (certSecretName + caCertSecretKey) is a separate axis and keeps its own guards
  below; it is driven by sslEnabled in cp, and assertComplete's cp block above already requires
  the pair when sslEnabled is true.
*/ -}}
{{- if and (or $mtlsClientPrivateKeySecretKey $mtlsClientCertSecretKey) (not (and $mtlsClientPrivateKeySecretKey $mtlsClientCertSecretKey)) -}}
{{- fail "BCCE: mutual TLS needs BOTH halves of the client identity — the private key and the certificate — but only one is set. In cp mode these are the Search Resource's SSL Client Private Key Secret Key and SSL Client Public Certificate Secret Key; in standalone they are global.search.mtlsClientPrivateKeySecretKey and global.search.mtlsClientCertSecretKey. Set both to use mTLS, or clear both to use plain TLS; a half-configured mTLS setup is rejected rather than silently ignored." -}}
{{- end -}}
{{- /*
  BCCE-6147 — NARROWED, not removed. Reading B (human-ratified, design §0): standalone
  mtlsEnabled=false/unset must render successfully with the client-cert material present but
  UNUSED, including the degenerate case of both keys set and no certSecretName — that
  combination is no longer "mutual TLS configured", it is "inert material lying around". Skip
  this fail() in exactly that carve-out, using bcceCommon.search.mtlsFlagOn — the SAME
  predicate bcce-cms.searchMtlsEnabled consults below — so this guard and the resolver can
  never disagree about what "off" means (a bare `mtlsEnabled:` null included, per the family
  TRAP note). Cp is untouched: $standaloneMtlsOff is unconditionally false there, so this guard
  keeps firing exactly as before for cp.
*/ -}}
{{- $standaloneMtlsOff := and (ne (include "bcceCommon.installMode" .) "cp") (ne (include "bcceCommon.search.mtlsFlagOn" .) "true") -}}
{{- if and (not $standaloneMtlsOff) $mtlsClientPrivateKeySecretKey $mtlsClientCertSecretKey (not $certSecretName) -}}
{{- fail "BCCE: mutual TLS is configured (both client-certificate keys are set) but the Secret holding that material is not named — set the Search Resource's SSL Certificate Secret Name, or global.search.certSecretName in standalone. The two client keys are key names INSIDE that Secret, so without it there is nothing to read them from." -}}
{{- end -}}
{{- if and $caCertSecretKey (not $certSecretName) -}}
{{- fail "BCCE: global.search.caCertSecretKey is set but global.search.certSecretName (the Secret it lives in) is not — certSecretName is required whenever a CA certificate key or a client-certificate pair is supplied." -}}
{{- end -}}
{{- /*
  BCCE-6140 (design §3/§4.1, D1/D2/H-D2) — the `type=Cert + searchType=elasticsearch` guard
  that used to live here is GONE, not merely narrowed: `global.search.type` is now retired
  outright (any value, any engine, any mode), so it hard-fails unconditionally in
  bcceCommon.assertRemovedGlobals instead — the same home the structurally-identical
  `global.search.fixedIndexMode` retirement already uses, and the right one now that the
  check no longer depends on $resolvedSearchType/$useCp the way the old conditional one did.
*/ -}}
{{- end -}}
{{- end -}}

{{- /*
  C1 — SOURCE-SELECT, not a forced literal. CP's `engine` enum is capitalised
  ("Elasticsearch"/"OpenSearch"); lowercasing maps it onto this chart's own
  elasticsearch|opensearch enum with no translation table.
*/ -}}
{{- define "bcceCommon.search.searchType" -}}
{{- include "bcceCommon.search.assertComplete" . -}}
{{- if eq (include "bcceCommon.search.isRdbms" .) "true" -}}
rdbms
{{- else if and (eq (include "bcceCommon.installMode" .) "cp") (eq (include "bcceCommon.search.present" .) "true") -}}
{{- $cfg := dig "cp" "resources" "searchconfig" dict (.Values.global | default dict) | default dict -}}
{{- get $cfg "engine" | default "" | toString | trim | lower -}}
{{- else -}}
{{- get (dig "search" dict (.Values.global | default dict) | default dict) "searchType" | toString -}}
{{- end -}}
{{- end -}}

{{- define "bcceCommon.search.host" -}}
{{- include "bcceCommon.search.assertComplete" . -}}
{{- if and (eq (include "bcceCommon.installMode" .) "cp") (eq (include "bcceCommon.search.present" .) "true") -}}
{{- $cfg := dig "cp" "resources" "searchconfig" dict (.Values.global | default dict) | default dict -}}
{{- get $cfg "endpoint" | default "" | toString -}}
{{- else -}}
{{- get (dig "search" dict (.Values.global | default dict) | default dict) "host" | toString -}}
{{- end -}}
{{- end -}}

{{- define "bcceCommon.search.port" -}}
{{- include "bcceCommon.search.assertComplete" . -}}
{{- if and (eq (include "bcceCommon.installMode" .) "cp") (eq (include "bcceCommon.search.present" .) "true") -}}
{{- $cfg := dig "cp" "resources" "searchconfig" dict (.Values.global | default dict) | default dict -}}
{{- get $cfg "port" | default "" | toString -}}
{{- else -}}
{{- get (dig "search" dict (.Values.global | default dict) | default dict) "port" | toString -}}
{{- end -}}
{{- end -}}

{{- define "bcceCommon.search.scheme" -}}
{{- include "bcceCommon.search.assertComplete" . -}}
{{- if and (eq (include "bcceCommon.installMode" .) "cp") (eq (include "bcceCommon.search.present" .) "true") -}}
{{- $cfg := dig "cp" "resources" "searchconfig" dict (.Values.global | default dict) | default dict -}}
{{- get $cfg "scheme" | default "" | toString -}}
{{- else -}}
{{- get (dig "search" dict (.Values.global | default dict) | default dict) "scheme" | toString -}}
{{- end -}}
{{- end -}}

{{- /*
  C2 — SOURCE-SELECT. CP's `authType` is required:false with a CP-side default of `apiKey`, so an
  absent value means apiKey; anything the operator did choose is honoured. The old forced literal
  is what made every basic-auth Search Resource unusable.
*/ -}}
{{- define "bcceCommon.search.authMode" -}}
{{- include "bcceCommon.search.assertComplete" . -}}
{{- if and (eq (include "bcceCommon.installMode" .) "cp") (eq (include "bcceCommon.search.present" .) "true") -}}
{{- $cfg := dig "cp" "resources" "searchconfig" dict (.Values.global | default dict) | default dict -}}
{{- get $cfg "authType" | default "" | toString | trim | default "apiKey" -}}
{{- else -}}
{{- get (dig "search" dict (.Values.global | default dict) | default dict) "authMode" | toString -}}
{{- end -}}
{{- end -}}

{{- /*
  C3 — username/password have NO cp arm any more.

  These are the properties-file/Secret VALUE sinks. In cp the basic-auth credential arrives the
  same way the API key does — as a Secret REFERENCE (basicAuthSecretName below), consumed by a
  discrete secretKeyRef — so there is no value for Helm to resolve and these fall through to
  global.search.* in both modes, returning "" in cp because nothing sets them there. That is
  absence, not forcing: an operator who deliberately sets global.search.username in cp is no
  longer silently overruled.
*/ -}}
{{- define "bcceCommon.search.username" -}}
{{- include "bcceCommon.search.assertComplete" . -}}
{{- get (dig "search" dict (.Values.global | default dict) | default dict) "username" | toString -}}
{{- end -}}

{{- define "bcceCommon.search.password" -}}
{{- include "bcceCommon.search.assertComplete" . -}}
{{- get (dig "search" dict (.Values.global | default dict) | default dict) "password" | toString -}}
{{- end -}}

{{- /*
  C12 — CP has no "id"/"key" component fields at all (its API-Key credential is one opaque
  Secret value), so these two simply read global.search.* in both modes. Absence, not forcing.
*/ -}}
{{- define "bcceCommon.search.apiKeyId" -}}
{{- include "bcceCommon.search.assertComplete" . -}}
{{- get (dig "search" dict (.Values.global | default dict) | default dict) "apiKeyId" | toString -}}
{{- end -}}

{{- define "bcceCommon.search.apiKey" -}}
{{- include "bcceCommon.search.assertComplete" . -}}
{{- get (dig "search" dict (.Values.global | default dict) | default dict) "apiKey" | toString -}}
{{- end -}}

{{- /*
  BCCE-5706 §3.1/§3.2 — the one field with two different sinks depending on mode: standalone
  supplies a plain VALUE (this properties-file sink); cp supplies a REFERENCE (Secret name +
  key, resolved by apiKeySecretName/apiKeySecretKey below, consumed via a discrete
  secretKeyRef env var, never through this helper). ALWAYS blank in cp mode, deliberately —
  see the family header above.
*/ -}}
{{- define "bcceCommon.search.apiKeyEncoded" -}}
{{- include "bcceCommon.search.assertComplete" . -}}
{{- if eq (include "bcceCommon.installMode" .) "cp" -}}
{{- else -}}
{{- get (dig "search" dict (.Values.global | default dict) | default dict) "apiKeyEncoded" | toString -}}
{{- end -}}
{{- end -}}

{{- /*
  R8-N1 (design Round 8) — cp-mode-ONLY resolvers for CP's own (Secret name, key) pointer.
  Deliberately the two bcceCommon.search.* helpers that stay cp-only, same convention as
  bcceCommon.db.persistenceType: apiKeyEncoded is a plain value in standalone, never a Secret
  reference, so there is nothing for a standalone arm to return — calling either of these
  from a standalone code path is a caller bug, not a value to degrade gracefully to "".
*/ -}}
{{- define "bcceCommon.search.apiKeySecretName" -}}
{{- include "bcceCommon.search.assertComplete" . -}}
{{- if ne (include "bcceCommon.installMode" .) "cp" -}}
{{- fail "BCCE: bcceCommon.search.apiKeySecretName is a cp-mode-only resolver (design §3.1) — apiKeyEncoded is a plain value in standalone mode, not a Secret reference. This helper must only be called from a cp-mode branch." -}}
{{- else -}}
{{- $cfg := dig "cp" "resources" "searchconfig" dict (.Values.global | default dict) | default dict -}}
{{- get $cfg "apiKeySecretName" | default "" | toString -}}
{{- end -}}
{{- end -}}

{{- define "bcceCommon.search.apiKeySecretKey" -}}
{{- include "bcceCommon.search.assertComplete" . -}}
{{- if ne (include "bcceCommon.installMode" .) "cp" -}}
{{- fail "BCCE: bcceCommon.search.apiKeySecretKey is a cp-mode-only resolver (design §3.1) — apiKeyEncoded is a plain value in standalone mode, not a Secret reference. This helper must only be called from a cp-mode branch." -}}
{{- else -}}
{{- $cfg := dig "cp" "resources" "searchconfig" dict (.Values.global | default dict) | default dict -}}
{{- get $cfg "apiKeySecretKey" | default "" | toString -}}
{{- end -}}
{{- end -}}

{{- /*
  C3 (BCCE-5706, 2026-09-09) — cp-mode-ONLY, the basic-auth twin of apiKeySecretName.

  CP's `basicAuthKey` field names a Kubernetes Secret; per the CP PRD (§Basic Auth Secret format)
  that Secret "must contain exactly two keys: `username` and `password`", and the capability is
  responsible for reading them. Those two key names are FIXED BY THE CP CONTRACT — unlike the API
  key, where CP also hands us the key name — so consumers hard-code them rather than resolving a
  second field that does not exist.

  cp-only for the same reason as apiKeySecretName: in standalone, username/password are plain
  values, not a Secret reference, so there is nothing here to degrade gracefully to.
*/ -}}
{{- define "bcceCommon.search.basicAuthSecretName" -}}
{{- include "bcceCommon.search.assertComplete" . -}}
{{- if ne (include "bcceCommon.installMode" .) "cp" -}}
{{- fail "BCCE: bcceCommon.search.basicAuthSecretName is a cp-mode-only resolver — in standalone mode global.search.username/password are plain values, not a Secret reference. This helper must only be called from a cp-mode branch." -}}
{{- else -}}
{{- $cfg := dig "cp" "resources" "searchconfig" dict (.Values.global | default dict) | default dict -}}
{{- get $cfg "basicAuthKey" | default "" | toString -}}
{{- end -}}
{{- end -}}

{{- /*
  C4 — NO cp arm. This is a BEHAVIOUR, and CP has no field for it, so the old forced "false" was
  a decision hard-coded where nobody could override it. The CP-side default now lives in the
  RECIPE (global.search.hostnameVerification), which renders the same value while remaining
  visible in the concrete recipe and overridable by the wizard's values editor.

  Hardened (BCCE-6140, design §7.2 N2/§9.3) — this used to be a bare `get ... | toString`,
  which emits a genuinely EMPTY string whenever the key is absent from merged values (e.g.
  `helm upgrade --reuse-values` against a pre-BCCE-5706 release, whose stored values have no
  global.search tree at all). §6.1's SearchSslSupport.verifyHostnames(cfg) seam moves the
  Java-side value to real boolean semantics, which RE-CREATES the exact live crash-loop defect
  (2026-09-02) `includeSystemTrust` had — "Invalid boolean value []", because Spring's
  ${prop:default} only covers an unresolvable property, not one resolving to "". Same "always
  emit a literal true/false, never blank" discipline as mtlsEnabled/validateCertificate/
  includeSystemTrust below. Default direction matches this field's own default-false semantics
  (H-D1(b): the chart-wide default stays "false") — only an explicit "true" turns it on.
*/ -}}
{{- define "bcceCommon.search.hostnameVerification" -}}
{{- include "bcceCommon.search.assertComplete" . -}}
{{- $raw := get (dig "search" dict (.Values.global | default dict) | default dict) "hostnameVerification" -}}
{{- if eq ($raw | toString) "true" -}}true{{- else -}}false{{- end -}}
{{- end -}}

{{- /*
  C6 — MODE-SPLIT (BCCE-6147), not identical across modes as this comment used to claim.

  Cp: unchanged, still DERIVED from whether a complete client identity was supplied. This used
  to read cp's `sslEnabled` and call the answer "mtls". It is not: CP's SSL Enabled turns on
  TLS and makes the CA pair mandatory, while leaving the CLIENT-certificate pair optional
  (PCP-22142, so TLS-without-mTLS can be saved). Treating the two as one rejected the ordinary
  private-CA-no-client-cert setup outright. mTLS means what the name says — both halves of the
  client identity are present. The half-configured case is caught in assertComplete, so by the
  time this renders the pair is either complete or absent.

  Standalone: `global.search.mtlsEnabled` IS authoritative again (bcceCommon.search.mtlsFlagOn,
  flat — see that helper's own comment), reversing BCCE-5706's "the flag no longer selects
  anything" decision for this mode only. true + incomplete client-cert material fails loudly
  here (the same requiredness restored-and-rescoped-to-standalone that predates BCCE-5706);
  false, or the field left unset, renders successfully with mTLS off and any configured
  client-cert material simply unused — this is Reading B (BCCE-6147 design §0), the direct
  repair of "a security-relevant setting is silently inverted".

  This helper is dead at render time (zero `include` call sites chart-wide — the live
  implementation is bcce-cms.searchMtlsEnabled, which has create-mode-aware inputs this one
  lacks) but is kept in lockstep with it for API-consistency, since it is documented in this
  family's own public header table above. Emits a canonical "true"/"false" string, never blank:
  callers must still compare `eq (include ...) "true"`, per the family header's TRAP note.
*/ -}}
{{- define "bcceCommon.search.mtlsEnabled" -}}
{{- include "bcceCommon.search.assertComplete" . -}}
{{- $cp := and (eq (include "bcceCommon.installMode" .) "cp") (eq (include "bcceCommon.search.present" .) "true") -}}
{{- $cfg := dig "cp" "resources" "searchconfig" dict (.Values.global | default dict) | default dict -}}
{{- $gsearch := dig "search" dict (.Values.global | default dict) | default dict -}}
{{- $key := ternary (get $cfg "sslClientPrivateKeySecretKey") (get $gsearch "mtlsClientPrivateKeySecretKey") $cp -}}
{{- $crt := ternary (get $cfg "sslClientCertSecretKey") (get $gsearch "mtlsClientCertSecretKey") $cp -}}
{{- $derived := and ($key | default "" | toString | trim) ($crt | default "" | toString | trim) -}}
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

{{- define "bcceCommon.search.certSecretName" -}}
{{- include "bcceCommon.search.assertComplete" . -}}
{{- if and (eq (include "bcceCommon.installMode" .) "cp") (eq (include "bcceCommon.search.present" .) "true") -}}
{{- $cfg := dig "cp" "resources" "searchconfig" dict (.Values.global | default dict) | default dict -}}
{{- get $cfg "sslCertSecretName" | default "" | toString -}}
{{- else -}}
{{- get (dig "search" dict (.Values.global | default dict) | default dict) "certSecretName" | toString -}}
{{- end -}}
{{- end -}}

{{- define "bcceCommon.search.caCertSecretKey" -}}
{{- include "bcceCommon.search.assertComplete" . -}}
{{- if and (eq (include "bcceCommon.installMode" .) "cp") (eq (include "bcceCommon.search.present" .) "true") -}}
{{- $cfg := dig "cp" "resources" "searchconfig" dict (.Values.global | default dict) | default dict -}}
{{- get $cfg "sslCACertSecretKey" | default "" | toString -}}
{{- else -}}
{{- get (dig "search" dict (.Values.global | default dict) | default dict) "caCertSecretKey" | toString -}}
{{- end -}}
{{- end -}}

{{- define "bcceCommon.search.mtlsClientPrivateKeySecretKey" -}}
{{- include "bcceCommon.search.assertComplete" . -}}
{{- if and (eq (include "bcceCommon.installMode" .) "cp") (eq (include "bcceCommon.search.present" .) "true") -}}
{{- $cfg := dig "cp" "resources" "searchconfig" dict (.Values.global | default dict) | default dict -}}
{{- get $cfg "sslClientPrivateKeySecretKey" | default "" | toString -}}
{{- else -}}
{{- get (dig "search" dict (.Values.global | default dict) | default dict) "mtlsClientPrivateKeySecretKey" | toString -}}
{{- end -}}
{{- end -}}

{{- define "bcceCommon.search.mtlsClientCertSecretKey" -}}
{{- include "bcceCommon.search.assertComplete" . -}}
{{- if and (eq (include "bcceCommon.installMode" .) "cp") (eq (include "bcceCommon.search.present" .) "true") -}}
{{- $cfg := dig "cp" "resources" "searchconfig" dict (.Values.global | default dict) | default dict -}}
{{- get $cfg "sslClientCertSecretKey" | default "" | toString -}}
{{- else -}}
{{- get (dig "search" dict (.Values.global | default dict) | default dict) "mtlsClientCertSecretKey" | toString -}}
{{- end -}}
{{- end -}}

{{- /*
  C5 — NO cp arm. Its source field, `sslRejectUnauthorized`, WAS DELETED FROM THE CP CONTRACT.

  Deliberately, per the CP PRD: trust is enforced by the CA the CP now makes mandatory whenever
  SSL is on, and "certificate validation is always active — there is no override toggle". The old
  cp arm read a key that no longer exists, and assertComplete's hasKey on it aborted every cp
  render with a Search Resource attached — the single blocking defect this ticket exists to clear.

  The CP-side value now comes from the RECIPE (global.search.validateCertificate: true), which
  states the PRD's semantic in a place an operator can see and, if they must, override.
  Same bool/string normalisation as mtlsEnabled above; never blank.
*/ -}}
{{- define "bcceCommon.search.validateCertificate" -}}
{{- include "bcceCommon.search.assertComplete" . -}}
{{- $raw := get (dig "search" dict (.Values.global | default dict) | default dict) "validateCertificate" -}}
{{- if eq ($raw | toString) "true" -}}true{{- else -}}false{{- end -}}
{{- end -}}

{{- /*
  Native-only (design §3.7/§4.3) — CP cannot express a preference, so this deliberately has
  NO cp branch at all: it reads global.search.includeSystemTrust in every mode, unlike every
  other field above. Human gate (2026-09-02) decided the values.yaml default is "true"
  (additive), against this design's own "false" (exclusive) recommendation.

  Hardened (live-verified defect, 2026-09-02): this used to be a bare `get ... | toString`,
  which emits a genuinely EMPTY string whenever the key is absent from the merged values (e.g.
  `helm upgrade --reuse-values` against a pre-BCCE-5706 release, whose stored values have no
  global.search tree at all to inherit this chart's own default from). ElasticSearchConfig's
  Spring binding then crash-looped CMS on "Invalid boolean value []" — Spring's ${prop:default}
  only covers an unresolvable property, not one that resolves to "". Same "always emit a
  literal true/false, never blank" discipline as mtlsEnabled/validateCertificate above, just
  with the default direction flipped to match this field's own default-true semantics: only an
  explicit "false" turns it off.
*/ -}}
{{- define "bcceCommon.search.includeSystemTrust" -}}
{{- include "bcceCommon.search.assertComplete" . -}}
{{- $raw := get (dig "search" dict (.Values.global | default dict) | default dict) "includeSystemTrust" -}}
{{- if eq ($raw | toString) "false" -}}false{{- else -}}true{{- end -}}
{{- end -}}

{{- /*
  Native-only write-tuning knob (BCCE-6306) — refresh policy for AuditSafe transaction writes.
  Like includeSystemTrust, CP's SEARCHCONFIG resource has no equivalent field, so this reads
  global.search.refreshPolicy in EVERY install mode with no cp branch. ALWAYS emits a non-blank
  literal (default WAIT_UNTIL): the DAO's Spring binding is @Value("${search.refresh.policy:...:
  WAIT_UNTIL}"), and Spring's ${prop:default} only covers an UNRESOLVED property, not one that
  resolves to "" — a blank here would make getRefreshPolicy() log an "Invalid ... value ''" WARN
  on every boot before falling back. Same "never emit blank" discipline as includeSystemTrust /
  validateCertificate / mtlsEnabled above. An UNRECOGNISED non-blank value is passed through
  verbatim and normalised in the DAO (fallback to WAIT_UNTIL + WARN there), not validated here.
*/ -}}
{{- define "bcceCommon.search.refreshPolicy" -}}
{{- include "bcceCommon.search.assertComplete" . -}}
{{- $raw := get (dig "search" dict (.Values.global | default dict) | default dict) "refreshPolicy" | default "" | toString | trim -}}
{{- if $raw -}}{{- $raw -}}{{- else -}}WAIT_UNTIL{{- end -}}
{{- end -}}

{{- /*
  C8 — SOURCE-SELECT, plus a `trim`. The trim is load-bearing now that this value also SELECTS
  the index mode (see fixedIndexMode below): CP's `index` field ships `regex: ""` and no
  validation, so a field containing only spaces would otherwise choose fixed-index mode and then
  hand the backend an unusable name.
*/ -}}
{{- define "bcceCommon.search.index" -}}
{{- include "bcceCommon.search.assertComplete" . -}}
{{- if and (eq (include "bcceCommon.installMode" .) "cp") (eq (include "bcceCommon.search.present" .) "true") -}}
{{- $cfg := dig "cp" "resources" "searchconfig" dict (.Values.global | default dict) | default dict -}}
{{- get $cfg "index" | default "" | toString | trim -}}
{{- else -}}
{{- get (dig "search" dict (.Values.global | default dict) | default dict) "index" | default "" | toString | trim -}}
{{- end -}}
{{- end -}}

{{- /*
  C8 — DERIVED FROM THE INDEX, IDENTICALLY IN BOTH MODES (decision 2026-09-09).

  An index supplied, from either source, means fixed-index mode and IS the complete index name.
  A blank one means the legacy per-tenant monthly-rolling index. There is no switch: the retired
  `global.search.fixedIndexMode` hard-fails via assertRemovedGlobals.

  Why derived rather than configured:
    * It makes the invalid state — fixed mode with no name — UNREPRESENTABLE, instead of
      something a fail() has to catch after the fact.
    * It fixes a silent bug in the other direction: an `index` set while the old flag was false
      was discarded without a word, because getIndexName() ignores it entirely in rolling mode.
    * It is non-breaking. The shipped defaults were already index:"" + fixedIndexMode:false, so
      a values file that touched neither renders exactly as before.

  NOT subject to the boolean-string trap in the family header: `index` is a NAME. An index called
  "false" is a legal Elasticsearch index name and IS a supplied value, so a plain emptiness test
  is the correct test here.
*/ -}}
{{- define "bcceCommon.search.fixedIndexMode" -}}
{{- include "bcceCommon.search.assertComplete" . -}}
{{- if (include "bcceCommon.search.index" .) -}}true{{- else -}}false{{- end -}}
{{- end -}}

{{- /*
  Umbrella-shared ConfigMap object name (design §5). Non-secret half only — there is
  deliberately NO matching bcceCommon.search.secretName / shouldCreateSearchSecret: §2.2 of
  the design decided against an umbrella-owned Secret for the credential, because cp hands
  the API key as a reference (Secret name + key), not a value Helm could safely copy.
*/ -}}
{{- define "bcceCommon.search.configMapName" -}}
{{- $global := .Values.global | default dict -}}
{{- printf "%s-search-configmap" (default .Release.Name $global.instanceName) -}}
{{- end -}}

{{- define "bcceCommon.shouldCreateSearchConfigMap" -}}
{{- if eq (include "bcceCommon.search.isRdbms" .) "true" -}}
{{- /* BCCE-6370: rdbms — no search engine to describe, even if a stray global.search.host is set. */ -}}
{{- else if eq (include "bcceCommon.installMode" .) "cp" -}}
{{- if (include "bcceCommon.search.present" .) -}}
true
{{- end -}}
{{- else -}}
{{- if get (dig "search" dict (.Values.global | default dict) | default dict) "host" -}}
true
{{- end -}}
{{- end -}}
{{- end -}}

{{- /*
  bcceCommon.assertRemovedValues

  Rejects chart-level values that BCCE-6009 and BCCE-6029 moved to a single
  global tier, so an operator carrying one in an existing values file gets a
  message naming the replacement instead of silence. BCCE-6564 added the
  chart-level `logging.fluentbit` block (the Fluent Bit sidecar's per-service
  image/resources overrides, and the per-service `enabled` that never worked):
  the sidecar is now ONE instance-wide setting at global.logging.fluentbit.

  Silent acceptance is the defect class this work removes: nothing sets
  additionalProperties:false, so Helm accepts an unknown key and the template simply
  never reads it. Same shape as the chart-level `namespace` guard from BCCE-6010.

  Call once per chart, from that chart's deployment.yaml. Only charts whose keys have
  actually been migrated need the call; adding it to a chart that still declares the
  key would fail every render.

  Parameters: chart context (.)
*/ -}}
{{- define "bcceCommon.assertRemovedValues" -}}
{{- if hasKey (.Values.logging | default dict) "fluentbit" -}}
{{- fail (printf "BCCE-6564: chart-level `logging.fluentbit` is not supported (set on subchart %q). The Fluent Bit sidecar is ONE instance-wide setting: use global.logging.fluentbit.{enabled,image,resources}." .Chart.Name) -}}
{{- end -}}
{{- $img := .Values.image | default dict -}}
{{- if index $img "pullPolicy" -}}
{{- fail (printf "BCCE: chart-level `image.pullPolicy` is not supported (set on subchart %q). Pull policy is a property of the environment, not of one service, and a chart-level value silently shadowed the global. Use global.imagePullPolicy." .Chart.Name) -}}
{{- end -}}
{{- /*
  BCCE-6027 (A22): the same shadow BCCE-6009 removed from image.pullPolicy, surviving under
  a second key name. fsrest shipped `initContainers.imagePullPolicy: IfNotPresent` -- a
  non-empty chart-level value that made global.imagePullPolicy unreachable for its two init
  containers, and it was unguarded because the guard set was written against the key BCCE-6009
  retired rather than against the concept. hasKey and not `index` truthiness, per the
  database.* note below: a leftover `initContainers.imagePullPolicy: ""` is exactly the stale
  key this exists to catch.
*/ -}}
{{- if hasKey (.Values.initContainers | default dict) "imagePullPolicy" -}}
{{- fail (printf "BCCE: chart-level `initContainers.imagePullPolicy` is not supported (set on subchart %q). Every init container in a BCCE instance runs the one shared helper-utility image, so its pull policy is an instance-wide setting; a chart-level value shadowed the global and left this service pulling when the rest of the install was told not to. Use global.imagePullPolicy, or global.helperImages.helperUtility.pullPolicy to give the helper image alone a different policy." .Chart.Name) -}}
{{- end -}}
{{- if index $img "pullSecrets" -}}
{{- fail (printf "BCCE: chart-level `image.pullSecrets` is not supported (set on subchart %q). It REPLACED global.imagePullSecrets rather than merging with it, and discarded the secret registryCredentials.create had generated. Use global.imagePullSecrets." .Chart.Name) -}}
{{- end -}}
{{- if .Values.helperImages -}}
{{- fail (printf "BCCE: chart-level `helperImages` is not supported (set on subchart %q). The helper utility is one shared image for the instance, and a partial chart-level override either aborted the render or emitted an empty repository. Use global.helperImages.helperUtility.{registry,repository,tag}." .Chart.Name) -}}
{{- end -}}
{{- if index $img "registry" -}}
{{- fail (printf "BCCE: chart-level `image.registry` is not supported (set on subchart %q). A BCCE instance pulls services, protocols, supplements and the helper utility from ONE registry — global.imageRegistry, or in cp mode the orchestrator-injected global.cp.containerRegistry. BCCE-6322 removed the per-artifact registry override with the `image` key it rode on: a protocol or supplement is now named by `repo` + `tag` and the chart prefixes the registry itself, so there is no per-entry registry to set and putting one in `repo` would double-prefix it. If a supplement must come from somewhere else, upload it instead (global.supplementDeliveryMode=artifactManager) — a foreign registry would carry no pull credential here anyway, since cp keys the pull secret to global.cp.containerRegistry.secret." .Chart.Name) -}}
{{- end -}}
{{- if .Values.imagePullSecrets -}}
{{- fail (printf "BCCE: chart-level `imagePullSecrets` is not supported (set on subchart %q). It was read by nothing anywhere in the chart tree — setting it had no effect. Use global.imagePullSecrets." .Chart.Name) -}}
{{- end -}}
{{- if .Values.registryCredentials -}}
{{- fail (printf "BCCE: chart-level `registryCredentials` is not supported (set on subchart %q). One registry means one credential: the chart tier created a near-duplicate dockerconfigjson Secret per service holding the same password. Use global.registryCredentials, or global.registryCredentials.existingSecret to point at your own." .Chart.Name) -}}
{{- end -}}
{{- $db := .Values.database | default dict -}}
{{- /*
  All seven database.* guards below use hasKey, not `index` truthiness. Discovered via
  BCCE-6036: `index $db "password"` reads a leftover `database.password: ""` as absent
  (empty string is falsy), so the guard silently waved through exactly the stale key it
  exists to catch — proven in-tree, not argued: `--set bcce-cms.database.password=""`
  exited 0 under the old truthiness check. The same hole applies to url="" and to a
  driver/username left as an empty string. hasKey checks presence, not truthiness, so a
  blank-but-set leftover still fails loudly. Do not "simplify" these back to `index`.
*/ -}}
{{- if hasKey $db "url" -}}
{{- fail (printf "BCCE: chart-level `database.url` is not supported (set on subchart %q). One BCCE instance means ONE database: bcce-is and bcce-ps block on the BC_AS_VERSION_INFO table that the bcce-cms bootstrap creates, so three independently-settable urls could only ever be wrong. Use global.database.url." .Chart.Name) -}}
{{- end -}}
{{- if hasKey $db "driver" -}}
{{- fail (printf "BCCE: chart-level `database.driver` is not supported (set on subchart %q). It names the driver class for the one instance-wide database, so it moved to the same tier as the url. Use global.database.driver." .Chart.Name) -}}
{{- end -}}
{{- if hasKey $db "username" -}}
{{- fail (printf "BCCE: chart-level `database.username` is not supported (set on subchart %q). The credential for the one instance-wide database now lives in the single umbrella-created Secret. Use global.database.username." .Chart.Name) -}}
{{- end -}}
{{- if hasKey $db "password" -}}
{{- fail (printf "BCCE: chart-level `database.password` is not supported (set on subchart %q). The credential for the one instance-wide database now lives in the single umbrella-created Secret. Use global.database.password, or global.database.existingSecret to supply your own Secret." .Chart.Name) -}}
{{- end -}}
{{- if hasKey $db "profile" -}}
{{- fail (printf "BCCE: chart-level `database.profile` is not supported (set on subchart %q). The dialect describes the one instance-wide database, not one service's view of it, and it is read identically in standalone and cp. Use global.database.profile." .Chart.Name) -}}
{{- end -}}
{{- if hasKey $db "showSql" -}}
{{- fail (printf "BCCE: chart-level `database.showSql` is not supported (set on subchart %q). SQL echo is a property of the one instance-wide database connection and moved to the same tier as the dialect. Use global.database.showSql." .Chart.Name) -}}
{{- end -}}
{{- if hasKey $db "hikariPoolSize" -}}
{{- fail (printf "BCCE: chart-level `database.hikariPoolSize` is not supported (set on subchart %q). The pool sizes connections to the one instance-wide database and moved to the same tier as the dialect. Use global.database.hikariPoolSize." .Chart.Name) -}}
{{- end -}}
{{- /*
  hasKey, not `index` truthiness — same reasoning as the seven database.* guards above. An empty
  leftover `secrets.database: {}` is a falsy map, so `index` reads it as absent and waves it
  through. hasKey checks presence, not truthiness.
*/ -}}
{{- if hasKey (.Values.secrets | default dict) "database" -}}
{{- fail (printf "BCCE: chart-level `secrets.database` is not supported (set on subchart %q). It backed a per-chart database.properties file that the service loaded AFTER its environment and applied over it, so it silently outranked the shared credential. The file, its volume and its Secret are all retired. Use global.database.{username,password}, or global.database.existingSecret." .Chart.Name) -}}
{{- end -}}
{{- /*
  BCCE-6140 (design §4.1/D1, BC-3) — `secrets.truststore.*` (bcce-cms's own JKS-truststore
  create/existingSecret block) is retired outright along with the JKS mechanism it backed —
  PEM is the only trust mechanism on both engines now. hasKey on the whole subtree, same
  discipline as `secrets.database` immediately above: a carried-forward
  `secrets.truststore: {create: false, existingSecret: ""}` leftover is exactly the
  blank-but-set shape truthiness would wave through.
*/ -}}
{{- if hasKey (.Values.secrets | default dict) "truststore" -}}
{{- fail (printf "BCCE: chart-level `secrets.truststore` is not supported (set on subchart %q). RETIRED (BCCE-6140, design §4.1/D1) along with JKS itself — PEM is the only trust mechanism on both engines now. Convert your JKS with `keytool -exportcert -alias <alias> -keystore truststore.jks -storepass <pw> -rfc -file ca.crt` and supply it via global.search.caCertSecretKey (reference mode, unchanged) or bcce-cms.secrets.searchCert.create + --set-file (new create mode, design §5.3)." .Chart.Name) -}}
{{- end -}}
{{- /*
  BCCE-6042: chart-level elasticsearch.* guards, same hasKey discipline as the
  database.* guards above — an empty-string leftover (elasticsearch.password: "")
  must still fail loudly, which `index`/truthiness would silently wave through.
  bcce-cms is the sole real consumer, but assertRemovedValues is one shared
  define called by all eight subcharts, so these also correctly catch a stray
  elasticsearch.* on any other subchart.

  BCCE-5706: the redirect target renamed global.elasticsearch.* -> global.search.* (the
  chart-level KEY BEING REJECTED here is unchanged — it is still `elasticsearch.*`, since
  that is what an operator might carry forward from an old values file; only the pointer to
  where the value now lives moved). `keystore` is retired outright (no destination at all).
  `opensearchSslHostVerification` was renamed to `hostnameVerification` at the values tier.

  BCCE-6140 (design D1/D2/H-D2) — CORRECTION to the paragraph above, which is now wrong and
  left here so nobody re-introduces it. `keystorePassword`/`type` are themselves now RETIRED
  OUTRIGHT too, not "kept, live, and OpenSearch-only" — PEM is the only trust mechanism on
  BOTH engines (D1), so the OpenSearch-only JKS/ESType mechanism these two fed no longer
  exists anywhere for either to reach. Their two messages below now say that instead of
  pointing at a dead-but-still-declared global field (global.search.type/keystorePassword
  themselves hard-fail on any value too — bcceCommon.assertRemovedGlobals).
*/ -}}
{{- $es := .Values.elasticsearch | default dict -}}
{{- if hasKey $es "host" -}}
{{- fail (printf "BCCE: chart-level `elasticsearch.host` is not supported (set on subchart %q). bcce-cms is the sole consumer of search connectivity today, but the connection tier moved to the same global tier as database for consistency, to leave room for Phase 4's CP Search resource, and to fix a latent bug: the old chart default lived behind a YAML anchor/alias that silently discarded any -f/--set override (BCCE-5988). Use global.search.host." .Chart.Name) -}}
{{- end -}}
{{- if hasKey $es "port" -}}
{{- fail (printf "BCCE: chart-level `elasticsearch.port` is not supported (set on subchart %q). Use global.search.port." .Chart.Name) -}}
{{- end -}}
{{- if hasKey $es "schema" -}}
{{- fail (printf "BCCE: chart-level `elasticsearch.schema` is not supported (set on subchart %q). Renamed as well as re-tiered — use global.search.scheme (http|https). Note: the wire-level ConfigMap key stays elasticsearch_schema; only this values-tier name changed." .Chart.Name) -}}
{{- end -}}
{{- if hasKey $es "searchType" -}}
{{- fail (printf "BCCE: chart-level `elasticsearch.searchType` is not supported (set on subchart %q). Use global.search.searchType." .Chart.Name) -}}
{{- end -}}
{{- if hasKey $es "username" -}}
{{- fail (printf "BCCE: chart-level `elasticsearch.username` is not supported (set on subchart %q). Use global.search.username." .Chart.Name) -}}
{{- end -}}
{{- if hasKey $es "password" -}}
{{- fail (printf "BCCE: chart-level `elasticsearch.password` is not supported (set on subchart %q). Use global.search.password (plain text — see BCCE-5989/5992)." .Chart.Name) -}}
{{- end -}}
{{- if hasKey $es "keystore" -}}
{{- fail (printf "BCCE: chart-level `elasticsearch.keystore` is not supported (set on subchart %q). Retired outright (BCCE-5706, design §3.3) — it was never wired to anything reaching the running JVM (the keystore path always resolved to properties.ini's hardcoded default regardless of this value). Use global.search.caCertSecretKey to name a trust anchor via the new PEM-based mTLS mechanism, or global.search.mtlsEnabled for full mutual TLS." .Chart.Name) -}}
{{- end -}}
{{- if hasKey $es "keystorePassword" -}}
{{- fail (printf "BCCE: chart-level `elasticsearch.keystorePassword` is not supported (set on subchart %q). RETIRED OUTRIGHT (BCCE-6140, design D1/H-D2) — global.search.keystorePassword, its intended destination, is itself retired: PEM is the only trust mechanism on both engines now, and the OpenSearch-only JKS load this password unlocked is deleted. Convert your JKS with `keytool -exportcert -alias <alias> -keystore truststore.jks -storepass <pw> -rfc -file ca.crt` and use global.search.caCertSecretKey instead." .Chart.Name) -}}
{{- end -}}
{{- if hasKey $es "type" -}}
{{- fail (printf "BCCE: chart-level `elasticsearch.type` is not supported (set on subchart %q). RETIRED OUTRIGHT (BCCE-6140, design D2) — global.search.type, its intended destination, is itself retired: PEM is the only trust mechanism on both engines now, and the OpenSearchClient ESType switch (Cert/noCert/credential) this key drove is deleted. See global.search.type's own retirement message (bcceCommon.assertRemovedGlobals) for the per-arm migration." .Chart.Name) -}}
{{- end -}}
{{- if hasKey $es "opensearchSslHostVerification" -}}
{{- fail (printf "BCCE: chart-level `elasticsearch.opensearchSslHostVerification` is not supported (set on subchart %q). RENAMED (BCCE-5706, design §3.5/§4.3, values tier only — the wire-level opensearch_ssl_host_verification/elasticsearch_ssl_host_verification ConfigMap keys stay frozen). Use global.search.hostnameVerification." .Chart.Name) -}}
{{- end -}}
{{- /*
  BCCE-6027 (S-6): fsrest's three EDI-path knobs are retired. These are the only keys this
  work removes that DID reach the render — measured 6 hits each in both install modes — so
  failing loudly matters more here than for a key that was already inert.

  They are retired rather than re-defaulted because the container mount path is a CONTRACT
  with bcce-is, not a preference: bcce-is sends fsrest absolute canonical paths resolved in
  its own filesystem, so any value other than bcce-is's own mount silently breaks EDI while
  rendering and installing perfectly. There is no "correct" value for an operator to supply.

  hasKey, same discipline as the database.* guards: every one of these defaulted to "" (or a
  map of ""), so a carried-forward values file overwhelmingly holds blank-but-set leftovers
  that `index` truthiness would wave straight through.

  Guarded chart-wide, not fsrest-only, and that is safe: no other subchart declares
  storage.mountPath, and .Values.fsrest exists only on fsrest.
*/ -}}
{{- if hasKey (.Values.storage | default dict) "mountPath" -}}
{{- fail (printf "BCCE: chart-level `storage.mountPath` is not supported (set on subchart %q). fsrest's EDI volume is mounted at the hardcoded /mnt/bcce/fsrest-data, IDENTICAL to the path bcce-is mounts the same store at, because bcce-is hands fsrest absolute canonical paths resolved in its own filesystem — a different mount path here breaks EDI translation while rendering perfectly. Sharing the backing store is not enough; the container paths must match. Remove this key. To move the STORE itself use global.storage.edi.hostPath.path (hostPath arm) or global.storage.edi.pvc.* (pvc arm), which move bcce-is and fsrest together." .Chart.Name) -}}
{{- end -}}
{{- $fsr := .Values.fsrest | default dict -}}
{{- if hasKey $fsr "ediMountPath" -}}
{{- fail (printf "BCCE: chart-level `fsrest.ediMountPath` is not supported (set on subchart %q). It defaulted to /tmp, which overlaid the shared EDI store onto the container's own /tmp and left every absolute path bcce-is sends unresolvable. The mount path is now the hardcoded /mnt/bcce/fsrest-data, matching bcce-is. Remove this key; use global.storage.edi.hostPath.path or global.storage.edi.pvc.* to move the backing store." .Chart.Name) -}}
{{- end -}}
{{- if hasKey $fsr "dirs" -}}
{{- fail (printf "BCCE: chart-level `fsrest.dirs` is not supported (set on subchart %q). The five FSREST_*DIR keys are fixed sub-directories of the EDI mount (datafiles/guidelines/maps/jobs/controlfiles); overriding one pointed a directory outside the store bcce-is shares, which is the same defect as an overridable mount path. Remove this key — the init container creates exactly this set." .Chart.Name) -}}
{{- end -}}
{{- /*
  BCCE-6027 (S-13): fsrest's `storage.pvc` tier is retired — one map over five leaves
  (existingClaimName, createPVC, storageClass, size, accessModes), guarded as a map for the
  same reason `fsrest.dirs` above is: the whole tier goes, so five checks would only produce
  five ways to say one thing.

  THESE KEYS WERE ALWAYS DEAD, which is what makes them different from the S-6 trio above.
  charts/fsrest/templates/pvc.yaml is comment-only and emits nothing in EITHER mode, by
  design: bcce-is is the SINGLE OWNER of the shared EDI claim and fsrest merely references
  it, so exactly one PVC manifest exists per store. Measured at 0623ea975 before the
  deletion: `--set fsrest.storage.pvc.existingClaimName=SENT-DEAD-789` reached 0 rendered
  objects in cp mode, exit 0. Deleting the declaration does NOT close that silence on its
  own — Helm accepts unknown `--set` paths and fsrest has no values.schema.json at all — so
  the guard, not the deletion, is what turns the silence into a message.

  WHY THIS ONE IS CHART-SCOPED — A REASON THAT HAS SINCE EXPIRED, LEFT IN PLACE ON PURPOSE.
  When it was written, `storage.pvc` was dead on fsrest and live on bcce-is and bcce-ps, both
  of which declared the block in their own values.yaml, so a chart-wide `hasKey` here would
  have failed their DEFAULT render. BCCE-6027 / P3-T1 deleted the per-service tier from all
  three charts, so that is no longer true and this could now be chart-wide — but the WHOLE-TIER
  check that supersedes it is umbrella-hosted (bcceCommon.assertRemovedSubchartStorage), which
  is strictly better than chart-wide: measured, a chart-scoped guard is silent for a chart that
  ships `enabled: false`, and bcce-is, bcce-ps and fsrest are all three of them. This entry
  survives only because its MESSAGE is more specific than the tier message — it names the five
  leaves and the EFS/Azure/GKE recipe they were sold as. Migrating the ~30 other chart-scoped
  retirements to the umbrella is a real and separate change (design DEC-7): noted, not done.

  ONE SENTENCE OF THIS MESSAGE WAS FACTUALLY FALSE FROM P2-T1 ONWARD AND IS NOW FIXED. It ended
  "storage.pvc is still live on bcce-is and bcce-ps, where it sizes their private primary
  claims". There are no private primary claims: P2-T1 collapsed the two per-service claims into
  ONE shared `data` claim, bcce-ps/templates/pvc.yaml emits nothing, and BOTH PVCs in a cp
  render carry `app.kubernetes.io/name: bcce-is`. The sentence outlived its truth by two
  commits inside a live fail() an operator reads at the worst possible moment.

  KEY SPELLING — READ BEFORE EDITING THE MESSAGE. The escape is
  `global.storage.edi.pvc.existingClaimName`, WITH the `.pvc.` segment, since BCCE-6027 / P3-T2
  landed the D1.1 tree: both stores now carry a `hostPath:` and a `pvc:` arm under their own
  node. Anything in this file or in plan V2 that spells it `global.storage.edi.existingClaimName`
  — the pre-P3-T2 form — is describing a key that is now REFUSED by
  bcceCommon.assertRemovedGlobals, not one that is silently ignored.

  hasKey, not `index` truthiness — same discipline as the database.* guards above. Every leaf
  defaulted to "" or [], so a carried-forward values file holds precisely the blank-but-set
  leftovers truthiness waves through.
*/ -}}
{{- /*
  BCCE-6027 / C5 (design D1.4, defect S-14): bcce-is's `volumeMounts.hostPath` is retired —
  the last un-deleted row of the dead-surface sweep P1-T6 (27938bac7) otherwise finished.

  GATED ON .Chart.Name, WHICH IS NOT OPTIONAL HERE and is the difference between this entry
  and its chart-wide neighbours above. `volumeMounts` is a LIVE, shipped key on five other
  subcharts — bcce-cms and bcce-ps declare rich maps their deployments read leaf by leaf,
  bcce-as, bcce-cas and bcce-pmp declare a list each renders with `with .Values.volumeMounts`.
  A chart-wide `hasKey .Values "volumeMounts"` would fail all five on their own defaults. Only
  bcce-is's `hostPath` sub-map is dead, so only bcce-is's is named. The nested key is checked,
  not the parent, for the same reason.

  MEASURED DEAD BEFORE DELETION, both modes and all three leaves: `--set
  bcce-is.volumeMounts.hostPath.path=/SENT123`, `.enabled=false` and `.enabled=true` each gave
  0 sentinel hits and a byte-identical render against standalone-all and cp-all. Nothing in
  bcce-is/templates, bcce-common/templates or the umbrella reads bcce-is's .Values.volumeMounts
  at all — deployment.yaml spells its mounts out inline.

  THE MESSAGE POINTS AT THE GLOBAL STORE, NOT AT A PER-CHART SUBSTITUTE, because there is no
  per-chart substitute and offering one would re-create defect S-9. The hostPath this key
  purported to control is the shared `data` store's, and a bcce-is-only answer to it moves one
  side of the bcce-is<->bcce-ps handoff and strands the other.

  CHART-SCOPED, SO MUTE WHILE bcce-is SHIPS enabled: false — measured, rc=0 at the shipped
  defaults and rc=1 with the all-subcharts fixture, the same silent off-switch C2 hosted
  assertRemovedSubchartStorage at the umbrella to avoid. Accepted here per design DEC-7: one
  dead leaf on one chart is not a tier across three, and the ~30 existing chart-scoped entries
  in this helper all carry the identical limitation. Migrating them is its own change.

  hasKey, not `index` truthiness — the BCCE-6036 discipline used by every entry below the
  image block. `enabled: true` would survive truthiness anyway, but `path` carried a
  placeholder string and a carried-forward file may well hold a blanked one.
*/ -}}
{{- /*
  BCCE-6027 / C5 follow-up (design D1.4, defect S-14) — the SAME defect class as bcce-is's
  `volumeMounts.hostPath` above, on a different chart, found by C5's verifier rather than by a
  plan row.

  P1-T6 (`27938bac7`) deleted three dead keys from bcce-ps — `volumeMounts.storage`,
  `volumeMounts.data` and the whole `volumes.storage` block — and shipped NO retirement guard for
  any of them. Measured at C5 (`a610dd017`): `--set bcce-ps.volumeMounts.storage.enabled=true`,
  `--set bcce-ps.volumeMounts.data.enabled=true` and `--set bcce-ps.volumes.storage.enabled=true`
  are each **rc=0 and silent** in both modes, so a carried-forward 1.7.x values file keeps them and
  is told nothing. That is the same silence the whole retirement discipline exists to end, and it
  has been open since P1-T6.

  CHART-SCOPED, and for the same reason bcce-is's is. `volumeMounts` is LIVE on five other
  subcharts and `volumes` is a legitimate key name generally, so a chart-wide `hasKey` would red
  their default renders. Per DEC-7 the existing chart-scoped entries stay where they are; this
  joins them rather than moving to the umbrella. Consequence, stated rather than discovered later:
  like every chart-scoped entry it is silent while bcce-ps ships `enabled: false`, so it fires on
  the `-all` fixtures and at Phase 2 of a two-phase deploy, not at a default Phase 1 install.

  `hasKey` at the PARENT map, not the leaf — `volumeMounts.storage` and `volumeMounts.data` were
  whole blocks, so guarding the parent catches a carried-forward file that kept any child, and
  catches a blanked one too.
*/ -}}
{{- if eq .Chart.Name "bcce-ps" -}}
{{- $vm := .Values.volumeMounts | default dict -}}
{{- if or (hasKey $vm "storage") (hasKey $vm "data") -}}
{{- fail "BCCE: `bcce-ps.volumeMounts.storage` and `bcce-ps.volumeMounts.data` are not supported — both were deleted by BCCE-6027 P1-T6 as dead surface, having never been read by any template in this chart or the umbrella. charts/bcce-ps/templates/deployment.yaml spells its volumeMounts: and volumes: out inline, so setting these reached zero rendered objects in either mode while presenting themselves as bcce-ps's storage knobs. There is no per-service replacement, deliberately: the volume they named is the SHARED `data` store, which bcce-ps and bcce-is both mount as one cross-pod filesystem handoff — bcce-ps writes the files bcce-is deletes — so moving it for one service alone would strand the other with nothing reporting an error (defect S-9, which is why the whole per-service storage tier was removed). Set it once, globally: global.storage.mode selects the arm (hostPath | pvc), and global.storage.data.hostPath.path is the `data` store's node path (default /mnt/bcce/data). Remove these keys." -}}
{{- end -}}
{{- if hasKey (.Values.volumes | default dict) "storage" -}}
{{- fail "BCCE: `bcce-ps.volumes.storage` is not supported — the block was deleted by BCCE-6027 P1-T6 as dead surface. Nothing read it: charts/bcce-ps/templates/deployment.yaml declares its volumes inline, and the `data-primary` volume it appeared to configure is resolved by bcceCommon.resolvedStorage from the GLOBAL tier, not from this key. Setting it reached zero rendered objects in either mode. Its replacement is global.storage.mode plus global.storage.data.hostPath.path (hostPath arm) or global.storage.data.pvc.* (pvc arm), which move bcce-ps and bcce-is together — a per-service answer can only de-sync a store the two share by definition. Remove this key." -}}
{{- end -}}
{{- end -}}
{{- if eq .Chart.Name "bcce-is" -}}
{{- if hasKey (.Values.volumeMounts | default dict) "hostPath" -}}
{{- fail "BCCE: `bcce-is.volumeMounts.hostPath` is not supported — its two keys (enabled, path) were never read by any template, in this chart or anywhere in the umbrella. charts/bcce-is/templates/deployment.yaml spells its volumeMounts: and volumes: out inline, including the data-primary and data-secondary storage volumes this block never knew about, so setting these reached zero rendered objects in either mode while presenting itself as bcce-is's hostPath knob. There is no per-service replacement, deliberately: the hostPath it named is the SHARED `data` store, which bcce-is and bcce-ps both mount as one cross-pod filesystem handoff, so moving it for one service alone would strand the other on the old volume with nothing reporting an error (defect S-9). Set it once, globally: global.storage.mode selects the arm (hostPath | pvc), global.storage.data.hostPath.path is the `data` store's node path (default /mnt/bcce/data) and global.storage.edi.hostPath.path is the EDI store's (default /mnt/bcce/fsrest-data). Remove this key." -}}
{{- end -}}
{{- end -}}
{{- if eq .Chart.Name "fsrest" -}}
{{- if hasKey (.Values.storage | default dict) "pvc" -}}
{{- fail "BCCE: `fsrest.storage.pvc` is not supported — none of its five keys (existingClaimName, createPVC, storageClass, size, accessModes) was ever read. fsrest creates no PersistentVolumeClaim in any mode: charts/fsrest/templates/pvc.yaml emits nothing by design, because bcce-is is the single owner of the shared EDI claim that both services mount. Setting these reached zero rendered objects while five documents presented them as the EFS / Azure Files / GKE recipe. To reuse a pre-provisioned RWX file share set global.storage.edi.pvc.existingClaimName, which points bcce-is and fsrest at the same claim. To auto-create the shared claim instead, set global.storage.edi.pvc.storageClass to a ReadWriteMany class and let bcce-is create it. The identically named bcce-is.storage.pvc.* and bcce-ps.storage.pvc.* are gone too, along with the rest of the per-service tier (BCCE-6027 / P3-T1): there are no private primary claims for them to size — there is ONE shared `data` claim, created by bcce-is, and global.storage.data.pvc.* is what shapes it." -}}
{{- end -}}
{{- end -}}
{{- /*
  BCCE-6027: the chart-level license tier is retired. ONE guard on the whole map rather than
  seven per-field ones, because nothing under it survives — the destination for every field is
  the identically-named key under global.license.

  hasKey, same discipline as the database.* and elasticsearch.* guards above, and it matters
  more here than anywhere else: EVERY field of the retired tier defaulted to the empty string
  (`license.enabled: ""`, `type: ""`, `filePath: ""`, `fileName: ""`, `serverUrl: ""`,
  `secretName: ""`), so an operator's carried-forward values file is overwhelmingly likely to
  hold exactly the blank-but-set leftovers that `index` truthiness waves through.
*/ -}}
{{- if hasKey .Values "license" -}}
{{- fail (printf "BCCE: chart-level `license` is not supported (set on subchart %q). Licensing is a property of the BCCE INSTANCE, not of one service: the umbrella emits ONE Secret and every service that needs activation mounts it. The chart tier could not opt out (the umbrella resolved `or chart.enabled global.enabled`, so enabled=false did nothing against a global tier that was on) and could opt out for everyone (the umbrella read bcce-is.license.type to decide whether to emit the SHARED Secret). Use global.license.{enabled,type,filePath,fileName,mountPath,serverUrl,secretName}." .Chart.Name) -}}
{{- end -}}
{{- /*
  BCCE-5697 (W1): `secrets.combined.create` is retired. It used to gate whether the GS
  startup-token Secret rendered at all; the Secret now renders UNCONDITIONALLY in both
  install modes, because a template that stops rendering is exactly what makes Helm prune
  the object and destroy a live token. So "do not create it" is no longer a reachable state
  and the key has no meaning left.

  hasKey, not `index` truthiness — and here that is not a formality. This key's retired
  value is a BOOLEAN whose interesting leftover is `create: false`, which is falsy: an
  `index` check would wave through the precise value an operator is most likely to be
  carrying forward, and silently ignore it. Same defect class as BCCE-6036's
  `database.password: ""`.

  ⚠ IT IS NOT THE PRIMARY CATCH FOR THIS TIER ANY MORE, AND MUST NOT BE MISTAKEN FOR ONE
  (BCCE-5697 / v3). The WHOLE `bcce-gs.secrets.combined` tier is retired, and the guard for
  it is bcceCommon.assertRemovedSubchartGsToken, hosted at the umbrella. It has to be: this
  define is called from the nine subchart deployment.yaml files, and a disabled subchart
  renders NOTHING including its guards — the CP recipe ships `bcce-gs: enabled: false`, so
  this entry is SILENT in the supported configuration. It survives because its scope is
  different, not narrower: it is chart-WIDE, so it also catches a stray `secrets.combined.
  create` on one of the other eight subcharts, which the bcce-gs-scoped umbrella guard by
  construction cannot see. Whichever fires first, both name the same destination.
*/ -}}
{{- if hasKey (dig "combined" dict (.Values.secrets | default dict) | default dict) "create" -}}
{{- fail (printf "BCCE: `secrets.combined.create` is not supported (set on subchart %q). The GS startup-token Secret is now always rendered, by the UMBRELLA (bcce/templates/secret-gs-token.yaml) — on cp as an EMPTY SHELL that bcce-cms fills at runtime, on standalone from global.gsToken.content.* — because a Secret that stops rendering gets pruned by Helm on the next upgrade, destroying a live token. Remove this key; the whole `secrets.combined` tier went with it. To supply your own Secret instead, set global.gsToken.existingSecret; to supply the token content, use --set-file global.gsToken.content.{hostKey,peerCert,intercompProps} from local files." .Chart.Name) -}}
{{- end -}}
{{- /*
  BCCE-6131: `javaOptions` (plural-sounding but singular-object key) is retired. The
  umbrella carried a `bcce-is.javaOptions`/`bcce-ps.javaOptions` override that NO
  template ever read -- the live key every chart's deployment.yaml and
  bcceCommon.renderEnvWithJavaTZ actually consumes is `javaOpts` (singular). That dead
  key is almost certainly why bcce-is was still running fully-ergonomic heap sizing
  when QA hit the OOM this ticket exists to fix: someone had already tried to set a
  heap cap at the umbrella level, and it silently did nothing.

  hasKey, not `index .Values "javaOptions"` truthiness -- same BCCE-6036 discipline as
  the database.* guards above. A carried-forward `javaOptions: ""` is exactly the
  shape of stale key this must catch, and `index` truthiness would wave it through
  unchallenged (empty string is falsy).

  Chart-scoped like every other entry in this define, so it protects all eight
  charts' deployment.yaml (each already calls bcceCommon.assertRemovedValues at line
  1) with this one clause -- no additional wiring needed.
*/ -}}
{{- if hasKey .Values "javaOptions" -}}
{{- fail (printf "BCCE: chart-level `javaOptions` is not supported (set on subchart %q). No template reads this key -- the umbrella carried it for bcce-is and bcce-ps as a dead override that silently did nothing (BCCE-6131). Use `javaOpts` (singular), which bcceCommon.renderEnvWithJavaTZ actually consumes." .Chart.Name) -}}
{{- end -}}
{{- /*
  BCCE-4941 (R6): `secrets.log4j2.keys` (the whole node, holding only one leaf, `config`) is
  retired on cms and ps -- the canonical shape converges every one of the seven log4j
  services' Secret-body data key onto `secrets.log4j2.key` (singular), which is now the ONLY
  value read anywhere (the hardcoded `secrets.log4j2.keys.config` read at
  bcce-cms/templates/deployment.yaml:486 is what silently broke CMS's own path env var,
  per the design's B2). Chart-wide, not scoped to cms/ps specifically: no other subchart
  ever declared a `secrets.log4j2.keys` node, so this is safe everywhere and also catches a
  stray carried-forward value on any of the other five.

  hasKey, not `index` truthiness -- same BCCE-6036 discipline as the database.* guards
  above. The node's only leaf (`config`) defaulted to a non-empty string on both charts that
  had it, so truthiness would likely still have caught today's shipped values, but hasKey is
  what this file's own convention requires for every retirement, not just the provably
  falsy ones.
*/ -}}
{{- if hasKey (.Values.secrets | default dict) "log4j2" -}}
{{- if hasKey .Values.secrets.log4j2 "keys" -}}
{{- fail (printf "BCCE: chart-level `secrets.log4j2.keys` is not supported (set on subchart %q). The whole node — it held only one leaf, `config` — is retired (BCCE-4941 / R6): the Secret's own data key now converges on `secrets.log4j2.key` (singular) across all seven log4j services. Use secrets.log4j2.key." .Chart.Name) -}}
{{- end -}}
{{- end -}}
{{- /*
  BCCE-4941 (R7.1): `paths.log4j2` is retired on bcce-is and bcce-gs -- it was a second,
  independently-settable declaration of the log4j2 mount/config path (on bcce-is the
  container mount was a bare literal in the template, not even a value; on bcce-gs this key
  drove only the configurationFile env while a SEPARATE paths.log4j2Dir, below, drove the
  mount and secret_path env), agreeing with the new canonical secrets.log4j2.mountPath +
  .key only by coincidence. Chart-wide, not scoped: no other subchart declares a top-level
  `paths` block carrying this key, so this is safe everywhere.

  N3 (design review): retiring this key means ALSO deleting it from bcce-is's and
  bcce-gs's own shipped values.yaml defaults in the SAME commit -- this guard reads
  COALESCED values, so a chart's own default would trip its own guard if the key were
  merely added here without also being deleted from values.yaml.
*/ -}}
{{- if hasKey (.Values.paths | default dict) "log4j2" -}}
{{- fail (printf "BCCE: chart-level `paths.log4j2` is not supported (set on subchart %q). It was a second, independently-settable declaration of the log4j2 config path, agreeing with the container mount (or, on bcce-gs, with paths.log4j2Dir) only by coincidence (BCCE-4941 / R7.1). Use secrets.log4j2.mountPath + secrets.log4j2.key." .Chart.Name) -}}
{{- end -}}
{{- /*
  BCCE-4941 (R7.1): `paths.log4j2Dir` is retired on bcce-gs -- see the note above. Two
  independent hasKey checks because these are two leaves of the same `paths` map, each
  retired independently and each naming the same replacement.
*/ -}}
{{- if hasKey (.Values.paths | default dict) "log4j2Dir" -}}
{{- fail (printf "BCCE: chart-level `paths.log4j2Dir` is not supported (set on subchart %q). It drove the container mount and the secret_path env independently of paths.log4j2 (which drove only the configurationFile env), agreeing with each other only by coincidence (BCCE-4941 / R7.1). Use secrets.log4j2.mountPath + secrets.log4j2.key." .Chart.Name) -}}
{{- end -}}
{{- /*
  BCCE-4941 (R6): `secrets.log4j2.filePath` is retired on bcce-gs -- renamed to
  `secrets.log4j2.configFile`, converging on the same leaf name as the other six log4j
  services (this is a content-override rename, unrelated to the mountPath/key
  retirements above). Chart-wide: no other subchart ever declared this leaf under
  secrets.log4j2 (they all already used `configFile`), so this is safe everywhere.
*/ -}}
{{- if hasKey (.Values.secrets | default dict) "log4j2" -}}
{{- if hasKey .Values.secrets.log4j2 "filePath" -}}
{{- fail (printf "BCCE: chart-level `secrets.log4j2.filePath` is not supported (set on subchart %q). Renamed to `secrets.log4j2.configFile` (BCCE-4941 / R6), converging on the same leaf name the other six log4j services already used. Use secrets.log4j2.configFile." .Chart.Name) -}}
{{- end -}}
{{- end -}}
{{- end -}}

{{- /*
  bcceCommon.assertRemovedGlobals — the GLOBAL-tier twin of assertRemovedValues.

  WHY A SECOND HELPER RATHER THAN MORE ENTRIES IN THE FIRST ONE (BCCE-6027, design D1.6).
  assertRemovedValues is chart-scoped by construction: it reads `.Values.<key>`, names
  `.Chart.Name` in its message, and is called from all nine subchart deployments. A `global.*`
  key is visible from all nine, so it does not belong there. Three reasons, in ascending order
  of how much they matter:

    1. It MISATTRIBUTES. The message would blame a subchart for a key the operator set in the
       global block, sending them to read the wrong half of their values file.
    2. It is ORDER-DEPENDENT. Which subchart gets named depends on Helm's template load order,
       so the text changes for reasons unrelated to the mistake — and changes again when a
       subchart is enabled or disabled.
    3. It would have a SILENT OFF-SWITCH. A chart-scoped guard only runs for charts that
       actually render. Tying a global-key check to "some subchart happens to be enabled"
       means a values file can carry the retired key and render green.

  Note for anyone re-reading design D1.6: its stated reason — that a global check in the
  chart-scoped helper "produces nine identical failures" — does NOT reproduce. Measured with a
  scratch probe: Helm aborts on the FIRST fail(), so exactly one message is printed, naming
  whichever subchart rendered first (fsrest, as it happens). The design's conclusion is right;
  that particular justification for it is not. Reason 3 above is the one that actually bites.

  CALL THIS EXACTLY ONCE, FROM AN UMBRELLA TEMPLATE. Its call site is
  bcce/templates/validate-globals.yaml, which exists only to run it. Do NOT add it to a
  subchart, and do NOT fold it into a conditionally-rendered umbrella template: every other
  file in bcce/templates/ is gated (shouldCreateRegistrySecret, licenseFileEnabled, a cp-only
  DBCONFIG...), so a guard hosted in one would quietly stop running whenever that gate closed
  — a guard that does not run is worse than no guard, because the render still goes green.

  hasKey, not `index` truthiness — the BCCE-6036 discipline. Every key retired here defaulted
  to the empty string, so a carried-forward values file holds exactly the blank-but-set
  leftovers truthiness waves straight through.

  Parameters: root context (.)
*/ -}}
{{- define "bcceCommon.assertRemovedGlobals" -}}
{{- $global := .Values.global | default dict -}}
{{- /*
  BCCE-6027 (S-11 / audit A9). global.storageClass was INERT: its only reader was the umbrella
  helper `bcce.storageClass`, which had zero callers, and it was absent from values.schema.json
  so a typo was silent too. Measured before removal: `--set global.storageClass=SENT123` reached
  0 objects in BOTH install modes.

  This is worth a loud failure rather than a quiet deletion precisely BECAUSE it did nothing.
  An operator who set it believed they had chosen a StorageClass for the instance and had not,
  so their PVCs silently inherited the cluster default — and for the EDI store, whose whole
  point is ReadWriteMany, inheriting an RWO default is how you get a PVC that sits Pending
  forever. Deleting the key without a guard would leave that operator's values file looking
  exactly as correct as it does today.
*/ -}}
{{- if hasKey $global "storageClass" -}}
{{- fail "BCCE: `global.storageClass` is not supported — it never was. It had exactly one reader (the umbrella helper `bcce.storageClass`), that helper had zero callers, and the key was absent from values.schema.json, so setting it reached no rendered object in either install mode. If you are carrying it forward you are not selecting a StorageClass, you are silently taking the cluster default. Set the class on the store that needs it: global.storage.data.pvc.storageClass for the shared data store, and global.storage.edi.pvc.storageClass for the EDI store — the EDI store needs a ReadWriteMany class, and inheriting an RWO cluster default leaves its PVC Pending." -}}
{{- end -}}
{{- /*
  BCCE-6027 / P3-T2 (design D1.1). THE STORAGE TREE MOVED TO TWO ARMS PER STORE, and every
  spelling it left behind is retired here.

  WHAT CHANGED AND WHY IT HAD TO. The old tree was `global.storage.{hostPath,pvc,edi}`:
  ONE `hostPath:` node holding BOTH stores' node paths under the positional names `primary`
  and `secondary`, a `pvc:` node that was the DATA store's pvc arm sitting as a sibling of the
  other store rather than inside its own, and an `edi:` node that was the EDI store ENTIRE.
  So the two shared stores had no common shape: `data` spoke `hostPath.primary` + `pvc.*`,
  `edi` spoke `hostPath.secondary` + `edi.*`, and there was no way to write "the same thing,
  for the other store". `mode` selected a VOCABULARY rather than an arm, which is why each
  mode implemented one store deliberately and the other by accident (S-1 / S-2) and why the
  EDI store simply had no `createPVC` (S-8) with nothing in the shape to make the hole visible.

  IT IS RETIRED LOUDLY RATHER THAN MAPPED FORWARD, and for one of these keys that is the whole
  point. `global.storage.edi.createPVC` was DOCUMENTED IN SUPPLEMENTS.md AND IMPLEMENTED
  NOWHERE — measured before P3-T2, setting it to true or to false both left the cp render's
  PVC count at 2. Its replacement WORKS. Silently forwarding a values file that carries
  `edi.createPVC: false` would take a claim that has been rendering for two releases and stop
  rendering it, on an upgrade, with no message: "the key finally does what you asked" is still
  an unannounced deletion of a claim. Every other key here is a straight rename, but they
  travel together so an operator fixes the file once.

  ONE MESSAGE, NOT ELEVEN. Helm aborts on the first fail(), so eleven separate `hasKey`
  branches would mean eleven renders to migrate one values file. The offenders are collected
  and reported together.

  hasKey, never truthiness: every one of these leaves shipped "" or [], which is exactly what
  a carried-forward values file holds.
*/ -}}
{{- $storage := $global.storage | default dict -}}
{{- $moved := list -}}
{{- if hasKey $storage "hostPath" -}}
{{- $moved = append $moved "global.storage.hostPath.primary       -> global.storage.data.hostPath.path\n    global.storage.hostPath.secondary     -> global.storage.edi.hostPath.path\n      (one node held BOTH stores' node paths under positional names; each path is now the hostPath ARM of the store it belongs to)" -}}
{{- end -}}
{{- if hasKey $storage "pvc" -}}
{{- $moved = append $moved "global.storage.pvc.<leaf>             -> global.storage.data.pvc.<leaf>\n      (existingClaimName, createPVC, storageClass, size, accessModes -- this node was the DATA store's pvc arm sitting one level too high, as a sibling of the other store)" -}}
{{- end -}}
{{- $ediNode := $storage.edi | default dict -}}
{{- range $leaf := (list "existingClaimName" "storageClass" "size" "accessModes") -}}
{{- if hasKey $ediNode $leaf -}}
{{- $moved = append $moved (printf "%-37s -> global.storage.edi.pvc.%s" (printf "global.storage.edi.%s" $leaf) $leaf) -}}
{{- end -}}
{{- end -}}
{{- if hasKey $ediNode "createPVC" -}}
{{- $moved = append $moved "global.storage.edi.createPVC          -> global.storage.edi.pvc.createPVC\n      *** READ THIS ONE BEFORE YOU COPY THE VALUE ACROSS. The old key was declared in neither values.yaml nor values.schema.json and READ BY NOTHING: setting it true or false both left the EDI claim rendering (defect S-8). The new key WORKS. If you are carrying `false`, moving it verbatim will stop the chart creating a claim it has been creating all along -- on an upgrade that means the pods come up on whatever the claim name resolves to, or Pending. Copy `false` across only if you provision that claim yourself. ***" -}}
{{- end -}}
{{- if $moved -}}
{{- fail (printf "BCCE: these `global.storage` keys were retired in 1.8.0 (BCCE-6027, design D1.1). The tree is now TWO STORES with TWO ARMS EACH -- global.storage.{data,edi}.{hostPath,pvc}.<leaf> -- so `mode` selects an ARM and both stores are spelt identically; previously `data` spoke hostPath.primary+pvc.* while `edi` spoke hostPath.secondary+edi.*, which is why each mode implemented one store correctly and the other by accident. Rename, and keep the values:\n\n    %s\n\nUnchanged: global.storage.mode, .retain and .preflight.* stay exactly where they are. New on both stores and worth knowing before you migrate: claimName (name the claim the chart CREATES -- not a synonym for existingClaimName, which ADOPTS one and suppresses creation), volumeMode, annotations, labels and selector." (join "\n\n    " $moved)) -}}
{{- end -}}
{{- /*
  BCCE-5706 (C17, 2026-09-09). `global.search.fixedIndexMode` is RETIRED — the index mode is now
  DERIVED from whether `global.search.index` (or, in cp, the Search Resource's Index field) holds
  a value. Supplied -> one fixed index of exactly that name; blank -> the legacy per-tenant
  monthly-rolling index.

  hasKey, NOT truthiness, and this key is the textbook case for it: `fixedIndexMode: false` is
  precisely the shape a carried-forward values file holds, and `index $gsearch "fixedIndexMode"`
  reads a literal `false` as absent. That exact hole shipped once already on the database.* guards
  (BCCE-6036) and was re-found by measurement, not by review. Do not "simplify" this to `index`.

  IT IS WORTH A LOUD FAILURE EVEN THOUGH THE DEFAULT IS BYTE-NEUTRAL. `fixedIndexMode: false` +
  `index: something` used to mean "rolling, and the index name I set is silently thrown away";
  under the derived rule the same file means "one fixed index called something". Migrating that
  values file quietly would move an operator's Audit Trail to a different index on upgrade with
  no message. An operator carrying ONLY `fixedIndexMode: false` and no index has nothing to
  change but the deletion of the key -- which the message says.

  HOSTED HERE, NOT IN assertRemovedValues: `global.*` is visible from all nine subcharts, so no
  subchart owns it, and assertRemovedValues only runs for charts that actually render -- which
  would give this guard a silent off-switch. Same reasoning validate-globals.yaml's own header
  gives for global.storageClass above.
*/ -}}
{{- /*
  BCCE-5896. `global.artifactDeliveryMode` is RETIRED — it SPLIT into one key per artifact kind:
  global.protocolDeliveryMode and global.supplementDeliveryMode.

  WHY IT SPLIT rather than growing a third value: only supplements gained the new
  `artifactManager` mode, and one shared key cannot express "supplements from Artifact Manager,
  protocols from images" — the ordinary case for an instance that uploads a JDBC driver AND
  selects a protocol. The full reasoning, including the silent protocol-disappearance the obvious
  one-line change would have caused, is on the ARTIFACT DELIVERY HELPERS header.

  WORTH A LOUD FAILURE EVEN THOUGH THE OLD DEFAULT WAS `imageVolume`, WHICH IS ALSO THE NEW
  DEFAULT FOR BOTH KEYS. An operator carrying `artifactDeliveryMode: imageVolume` loses nothing by
  deleting it, and for them this message is noise. But the operator this guard exists for is the
  one carrying `initContainer` — on Docker Desktop, or any cluster below k8s 1.35. Ignoring their
  key would silently move BOTH their protocols and their supplements back to image volumes, which
  that cluster cannot mount, and the first symptom is pods that will not start for a reason
  nothing connects to a values file they did not change.

  hasKey, not truthiness — BCCE-6036 discipline, consistent with the rest of this guard.
*/ -}}
{{- if hasKey $global "artifactDeliveryMode" -}}
{{- fail (printf "BCCE: `global.artifactDeliveryMode` was retired in BCCE-5896 — it is now ONE KEY PER ARTIFACT KIND, because supplements gained an Artifact Manager delivery mode that protocols do not have. Replace your `artifactDeliveryMode: %s` with BOTH of:\n\n    global.protocolDeliveryMode:   %s      # imageVolume | initContainer\n    global.supplementDeliveryMode: %s      # imageVolume | initContainer | artifactManager\n\nCopying your existing value into both keys reproduces your current behaviour EXACTLY — this is a rename, not a behaviour change, and nothing else in the artifact tree moved. Set them differently only when you want them to differ: `artifactManager` is valid on the supplement key alone and delivers files a user uploaded through the CP provisioning wizard, which requires global.cp.dataplaneId and a `files` list on each supplement entry." (get $global "artifactDeliveryMode" | toString) (get $global "artifactDeliveryMode" | toString) (get $global "artifactDeliveryMode" | toString)) -}}
{{- end -}}
{{- $gsearch := $global.search | default dict -}}
{{- if hasKey $gsearch "fixedIndexMode" -}}
{{- fail (printf "BCCE: `global.search.fixedIndexMode` was retired in BCCE-5706 — the index mode is now DERIVED from `global.search.index` (in cp mode, from the Search Resource's Index field), identically in both install modes. Delete the key. What to expect once you do, given your current `index: %q`:\n\n  * index NON-EMPTY  -> fixed-index mode: that value IS the complete, final index name. No tenant subId and no monthly-rollover suffix are ever appended.\n  * index EMPTY      -> the legacy rolling index: the hardcoded tcta_transaction_ prefix + tenant subId + monthly rollover. Unchanged from the shipped default.\n\nREAD THIS IF YOU WERE CARRYING fixedIndexMode:false WITH AN INDEX SET. That combination used to be rolling, with your index value silently discarded — getIndexName() ignores it entirely in rolling mode. Deleting the key now makes the value take effect, which moves the Audit Trail to a different index. If you meant rolling, clear `index` as well as deleting `fixedIndexMode`." (get $gsearch "index" | toString)) -}}
{{- end -}}
{{- /*
  BCCE-6140 (design §3/§4.1, D1/D2/H-D2). `global.search.type` and `global.search.keystorePassword`
  are RETIRED OUTRIGHT, not merely narrowed to OpenSearch as BCCE-5706 left them (their old
  "kept, OpenSearch-only" messages — bcceCommon.assertRemovedValues, `elasticsearch.type`/
  `elasticsearch.keystorePassword` — are corrected accordingly). PEM is now the only trust
  mechanism on BOTH engines (D1), and the ESType switch `type` drove (OpenSearchClient's
  Cert/noCert/credential) is deleted along with the JKS load `keystorePassword` fed — so
  there is nowhere on either engine left for either key to reach. Hard fail (H-D2, by
  consistency with `type`), never a silent drop, on ANY value — this SUPERSEDES the narrower
  "type=Cert + searchType=elasticsearch" guard bcceCommon.search.assertComplete used to carry,
  which only ever caught one of type's three arms and let every other value (and all of
  OpenSearch) straight through. Hosted HERE, not in assertComplete, for the same reason
  fixedIndexMode above is: this is now a plain "key retired" check with no dependency on
  $resolvedSearchType/$useCp/mode, so it belongs with its structurally-identical sibling,
  runs unconditionally rather than only when bcce-cms's own templates touch a search
  helper, and is decidable without a Search Resource being present. hasKey, not truthiness —
  the BCCE-6036 discipline this whole helper is built on: a carried-forward `type: ""` or
  `keystorePassword: ""` must still fail loudly.
*/ -}}
{{- if hasKey $gsearch "type" -}}
{{- fail "BCCE: global.search.type is retired (BCCE-6140, design §3/§4.1) — PEM is now the only trust mechanism on BOTH engines, and OpenSearchClient's ESType switch (Cert/noCert/credential) that this key drove is deleted outright. Equivalent migration (design §3.2), trust is like-for-like: type: Cert becomes scheme: https + caCertSecretKey: <key> + validateCertificate: true (convert your JKS with `keytool -exportcert -alias <alias> -keystore truststore.jks -storepass <pw> -rfc -file ca.crt`) — add hostnameVerification: false too if you need to reproduce Cert mode's old unconditional NoopHostnameVerifier exactly (today's chart-wide default is already \"false\", so most deployments need no change here at all). type: noCert becomes validateCertificate: false. type: credential becomes scheme: http with username/password." -}}
{{- end -}}
{{- if hasKey $gsearch "keystorePassword" -}}
{{- fail "BCCE: global.search.keystorePassword is retired (BCCE-6140, design §4.1/H-D2) — it backed OpenSearchClient's JKS truststore load, deleted outright along with global.search.type (D1: PEM is the only trust mechanism on both engines now). Convert the JKS to PEM with `keytool -exportcert -alias <alias> -keystore truststore.jks -storepass <pw> -rfc -file ca.crt` and supply it via global.search.caCertSecretKey (or bcce-cms.secrets.searchCert.caCert in create mode) instead." -}}
{{- end -}}
{{- end -}}

{{- /*
  bcceCommon.assertRemovedSubchartStorage — the per-service `storage` tier, retired
  (BCCE-6027 / P3-T1, defects S-7 and S-9, design D1.2).

  WHAT WAS DELETED. 27 declarations across FOUR files: charts/bcce-is/values.yaml (12 leaves),
  charts/bcce-ps/values.yaml (7), charts/fsrest/values.yaml (6) and — the one that is easy to
  miss — the umbrella's own `fsrest: {storage: {mode, hostPath.secondary}}` block (2), which
  coalesces into fsrest's .Values.storage and would on its own have kept the `hasKey` below
  permanently true for fsrest. The deletion is BYTE-NEUTRAL (every leaf shipped "" or [], so
  absence resolves identically), which is precisely why the scope had to be right: the render
  gives no signal at all if a declaration is left behind.

  WHY THE TIER IS WRONG, NOT MERELY REDUNDANT. Both stores are SHARED BETWEEN PODS by
  definition — `data` is the bcce-is<->bcce-ps cross-pod document handoff (the poller writes
  the file bcce-is unlinks) and `edi` is the bcce-is<->fsrest one (bcce-is hands fsrest
  absolute canonical paths resolved in its own filesystem). A tier that resolves per chart, with
  no cross-check, can therefore only ever de-sync a store. Measured before the deletion, all at
  exit 0 with no error anywhere in the stack:
    * `--set bcce-ps.storage.pvc.existingClaimName=X` (cp) — bcce-ps mounts X, bcce-is keeps and
      creates the real claim; the handoff silently stops.
    * `--set bcce-is.storage.mode=hostPath` (cp) — PVC count 2 -> 0; bcce-is moves to the node
      filesystem while bcce-ps and fsrest go on mounting claims nothing creates.
    * `--set bcce-ps.storage.mode=SENT123` — a Deployment with `data-primary` in volumeMounts
      and no matching entry in `volumes`. helm reports success; the API server rejects the pod.
    * `--set bcce-is.storage.pvc.createPVC=false` (cp) — PVC count 2 -> 1 while BOTH deployments
      still reference the name. This one is invisible even to guard G-E, whose fingerprint is
      the resolved claim NAME and is unchanged by suppressing the claim's creation.

  WHY IT IS UMBRELLA-HOSTED AND NOT AN assertRemovedValues ENTRY — THE MEASUREMENT THAT
  OVERRODE THE PLAN. assertRemovedValues is chart-scoped: it runs only for charts that actually
  render. bcce-is (values.yaml `enabled: false`), bcce-ps (same) and fsrest (same) are all three
  DISABLED in a default install, so all three retirements would have been mute exactly where
  they matter most — an operator carrying a 1.7.x values file forward would get silence until
  the day they enabled the chart. Measured both directions on the sibling entry:
  `--set fsrest.storage.pvc.existingClaimName=X` is rc=1 with the all-subcharts fixture and
  rc=0 at the shipped defaults. Hosting the check here, reading `index .Values "<chart>"` from
  the umbrella, makes it unconditional — the same technique bcceCommon.assertEdiStoreOwner
  already uses, and the same silent-off-switch argument assertRemovedGlobals is built on.
  (The ~30 EXISTING chart-scoped retirements inherit that off-switch too. Migrating them is a
  real change with its own blast radius: noted, not done — design DEC-7.)

  ORDERED IMMEDIATELY AFTER assertRemovedGlobals AND BEFORE G-E/G-F/G-A. Helm aborts on the
  first fail(), and a retired key is the cheaper fix AND may itself be what mis-shaped the
  storage resolution — a carried-forward `bcce-ps.storage.mode` used to surface as G-E's "the
  shared `data` store resolves to TWO DIFFERENT backing stores", which is a true statement about
  a symptom when the operator needs to be told about the key.

  ONE GUARD PER CHART, ON THE WHOLE MAP, not one per leaf — the `license` and `fsrest.storage.pvc`
  precedent. Nothing under the map survives, so 25 leaf checks would only be 25 ways to say one
  thing, and the per-chart split exists solely so the message can name that chart's own
  replacements (bcce-ps has no `edi` store; fsrest has no `pvc` one).

  hasKey, never `index`/truthiness — the BCCE-6036 discipline. Every leaf shipped "" or [], so a
  carried-forward values file holds exactly the blank-but-set leftovers truthiness waves through.
  Note this checks for the MAP, so it catches a values file that carries the block with all its
  leaves still blank — which is what a carried-forward file overwhelmingly looks like.

  KEY SPELLING — READ BEFORE EDITING THESE MESSAGES. The replacements named below are the D1.1
  tree that BCCE-6027 / P3-T2 landed: `global.storage.{data,edi}.{hostPath,pvc}.<leaf>`, two
  arms per store. These three messages were written against the PREVIOUS spellings
  (hostPath.primary/.secondary, pvc.*, edi.*) and moved with the tree in P3-T2's own commit,
  because a retirement message whose replacement key is itself retired sends the operator round
  a second render. Same coupling documented at the `fsrest.storage.pvc` entry above and in
  assertEdiStoreOwner.

  IT ALSO REMOVES AN UNADVERTISED G-A ESCAPE, WHICH IS A DELIBERATE NARROWING. Measured: on the
  bare cp chain, `--set bcce-is.storage.pvc.storageClass=X --set bcce-is.storage.edi.storageClass=Y`
  took assertStorageClassIntent from rc=1 to rc=0, because that guard resolves through a synthetic
  bcce-is context which honoured the per-service tier. It cleared G-A while classing only what
  bcce-is created and telling bcce-ps and fsrest nothing. The documented global escapes are
  unaffected and are the only ones now.

  CALL EXACTLY ONCE, FROM AN UMBRELLA TEMPLATE (bcce/templates/validate-globals.yaml).

  Parameters: root context (.)
*/ -}}
{{- define "bcceCommon.assertRemovedSubchartStorage" -}}
{{- $shared := "Both stores are SHARED BETWEEN PODS by definition -- `data` is the bcce-is<->bcce-ps cross-pod document handoff and `edi` is the bcce-is<->fsrest one -- and this tier resolved INDEPENDENTLY PER CHART with no cross-check, so setting it moved one consumer and left the other mounting a store nothing else was using. Every measured case exited 0 with no error anywhere in the stack." -}}
{{- if hasKey (index .Values "bcce-is" | default dict) "storage" -}}
{{- fail (printf "BCCE: `bcce-is.storage` is not supported -- the per-service storage tier was removed in BCCE-6027. %s Measured on bcce-is specifically: `--set bcce-is.storage.mode=hostPath` in pvc mode took the PersistentVolumeClaim count from 2 to 0 while bcce-ps and fsrest went on mounting claims nothing created, and `--set bcce-is.storage.pvc.createPVC=false` suppressed the shared `data` claim while both deployments still referenced it by name. Set the store ONCE, on the global tier, which moves every consumer together: storage.mode -> global.storage.mode; storage.hostPath.primary -> global.storage.data.hostPath.path; storage.hostPath.secondary -> global.storage.edi.hostPath.path; storage.pvc.{existingClaimName,createPVC,storageClass,size,accessModes} -> global.storage.data.pvc.<same leaf>; storage.edi.{existingClaimName,storageClass,size,accessModes} -> global.storage.edi.pvc.<same leaf>." $shared) -}}
{{- end -}}
{{- if hasKey (index .Values "bcce-ps" | default dict) "storage" -}}
{{- fail (printf "BCCE: `bcce-ps.storage` is not supported -- the per-service storage tier was removed in BCCE-6027. %s bcce-ps mounts one store and it is not its own: /mnt/bcce/data is the store bcce-is shares with it. Three of these keys were dead as well as wrong -- since BCCE-6027 P2-T1 charts/bcce-ps/templates/pvc.yaml emits nothing in every mode (bcce-is is the sole owner of the shared claim), so createPVC, storageClass and size reached zero rendered objects; and accessModes never reached a claim either, only the podAffinity rule and the preflight container's EXPECTED_ACCESS_MODE. Set the store ONCE, on the global tier, which moves bcce-is and bcce-ps together: storage.mode -> global.storage.mode; storage.hostPath.primary -> global.storage.data.hostPath.path; storage.pvc.{existingClaimName,createPVC,storageClass,size,accessModes} -> global.storage.data.pvc.<same leaf>." $shared) -}}
{{- end -}}
{{- if hasKey (index .Values "fsrest" | default dict) "storage" -}}
{{- fail (printf "BCCE: `fsrest.storage` is not supported -- the per-service storage tier was removed in BCCE-6027, finishing what the `storage.mountPath` (S-6) and `storage.pvc.*` (S-13) retirements started. %s fsrest REFERENCES the shared EDI claim that bcce-is owns and creates, so a value set on this side could only ever point the reference somewhere the owner did not: `--set fsrest.storage.edi.existingClaimName=X` gave fsrest that claim while bcce-is went on creating and mounting the real one. Set the store ONCE, on the global tier, which moves bcce-is and fsrest together: storage.mode -> global.storage.mode; storage.hostPath.secondary -> global.storage.edi.hostPath.path; storage.edi.{existingClaimName,storageClass,size,accessModes} -> global.storage.edi.pvc.<same leaf>. The container MOUNT PATH is not on that list and does not become a knob: it is the hardcoded /mnt/bcce/fsrest-data, identical to bcce-is's, because bcce-is hands fsrest absolute canonical paths resolved in its own filesystem." $shared) -}}
{{- end -}}
{{- end -}}

{{- /*
  bcceCommon.assertRemovedSubchartGsToken (BCCE-5697 / v3, V2 -- design S6/V3-1a)

  `bcce-gs.secrets.combined.*` is retired. The GS startup-token Secret is no longer
  bcce-gs's object: it is rendered by bcce/templates/secret-gs-token.yaml and configured
  through `global.gsToken.*`.

  IT IS HOSTED AT THE UMBRELLA FOR THE SAME REASON assertRemovedSubchartStorage IS, AND
  THE REASON IS MEASURED, NOT STYLISTIC. assertRemovedValues -- the natural home for a
  chart-scoped retirement -- is called from all nine subchart deployment.yaml files, and
  a disabled subchart renders NOTHING, including its guards. The CP recipe ships
  `bcce-gs: enabled: false`, so the config-tier provision that §1 of the design calls
  normal and supported is EXACTLY where a carried-forward stale key would be waved
  through. Measured on this tree before the move: same values, same `--set
  bcce-gs.secrets.combined.dir=...` -- GS enabled gave a hard fail; GS disabled gave
  rc=0 with the guard never firing. A guard that cannot fire in the configuration it
  exists for is worse than no guard, because it manufactures confidence.

  hasKey, NOT `index` truthiness -- the same discipline as the database.* guards. Both
  retired leaves defaulted to "" (`existingSecret: ""`, `dir: "config/gstoken"`), so a
  carried-forward values file holds precisely the blank-but-set leftovers truthiness
  waves through.

  ⚠ THE DECLARED DEFAULTS IN charts/bcce-gs/values.yaml HAD TO GO IN THE SAME COMMIT.
  hasKey sees a chart's OWN declared defaults, not just operator input, so leaving the
  `combined:` block in bcce-gs/values.yaml would fire this guard on every render, for
  everyone, immediately. MEASURED (design C6-X1). The values deletion and this guard are
  one change or the chart does not render at all.

  [BCCE-6216] `dir` HAS NO REPLACEMENT KEY AT THE SUBCHART LEVEL, AND THE MESSAGE MUST
  NOT INVENT ONE THERE -- but it is no longer true that content can't arrive by
  .Files.Get at all. A chart still cannot read outside its own sandbox, which is
  exactly why the retired SUBCHART leaf (bcce-gs.secrets.combined.dir) stays retired
  with nothing pointing at bcce-gs's own config/gstoken/: that path is still
  unreadable from here, for the identical reason it always was. What changed is that
  secret-gs-token.yaml now lives at the UMBRELLA, and the umbrella has its OWN sandbox
  (bcce/config/gstoken/) that .Files.Get CAN reach, behind global.gsToken.dir. So the
  message below still names the mechanism (`--set-file`), not a directory, for THIS
  guard's purposes -- the retired key stays retired, full stop -- but do not read that
  as "content can never arrive by .Files.Get again"; it can, just never via a path
  rooted in the subchart this guard is about.

  CALL EXACTLY ONCE, FROM AN UMBRELLA TEMPLATE (bcce/templates/validate-globals.yaml).

  Parameters: root context (.)
*/ -}}
{{- define "bcceCommon.assertRemovedSubchartGsToken" -}}
{{- $gs := index .Values "bcce-gs" | default dict -}}
{{- $combined := (index ($gs.secrets | default dict) "combined") | default dict -}}
{{- if hasKey ($gs.secrets | default dict) "combined" -}}
{{- fail (printf "BCCE: `bcce-gs.secrets.combined` is not supported -- the GS startup-token Secret was moved OUT of the bcce-gs subchart in BCCE-5697 and is now rendered by the umbrella (bcce/templates/secret-gs-token.yaml), so its configuration moved to the global tier with it. It had to move: a subchart renders nothing when it is disabled, and the CP recipe ships `bcce-gs: enabled: false` -- measured, toggling bcce-gs off PRUNED the Secret and DESTROYED a live gateway credential, exit 0, STATUS: deployed, no warning. Re-point the two keys you set: `bcce-gs.secrets.combined.existingSecret` -> `global.gsToken.existingSecret`; `bcce-gs.secrets.combined.dir` -> this subchart-rooted leaf has NO replacement -- a chart cannot .Files.Get outside its own sandbox, which is exactly what made the object unmovable in the first place. The token content is now supplied either as values, one file per key, e.g. `--set-file global.gsToken.content.hostKey=./hostKey --set-file global.gsToken.content.peerCert=./peerCert --set-file global.gsToken.content.intercompProps=./intercompProps` (intercompJMSCert and jmsOAuth2Cert are optional, JMS-over-SSL/OAuth2 only), or staged as files at the UMBRELLA's own folder, `global.gsToken.dir` (default `config/gstoken`, i.e. bcce/config/gstoken/ -- NOT a path under this subchart). Supply either from LOCAL FILES ONLY, never from a committed values.yaml: that re-creates by another route the git leak that shipped three real DMZ credentials from 1.7 GA onward. Keys currently set under this block: %s." (join ", " (keys $combined | sortAlpha))) -}}
{{- end -}}
{{- end -}}

{{- /*
  bcceCommon.assertEdiStoreOwner — guard G-F (BCCE-6027, defect S-5).

  THE DEFECT. In pvc mode the shared EDI store is ONE claim mounted by two subcharts, and
  bcce-is is its SINGLE OWNER: charts/bcce-is/templates/pvc.yaml emits it, and
  charts/fsrest/templates/pvc.yaml deliberately emits nothing so exactly one PVC manifest
  exists per store. That is correct as long as the owner renders. Disable bcce-is, enable
  fsrest, and fsrest goes on MOUNTING a claim that nothing anywhere creates. Measured on
  this tree at 33b7a475a: `--set bcce-is.enabled=false --set fsrest.enabled=true` in cp
  mode renders `claimName: t-bcce-edi-data` with zero PersistentVolumeClaim manifests of
  that name, exit 0. It installs clean too — the pod simply sits Pending forever. This is
  the worst shape a chart defect can take: no render error, no install error, no log line.
  (That claim is called `<instanceBase>-edi-pvc` since BCCE-6027 P2-T2 renamed it; the
  measurement above is quoted as it read at 33b7a475a rather than restated, because it is a
  citation of a past tree. The defect and this guard's condition are unchanged by the rename.)

  WHY IT IS AN UMBRELLA GUARD AND CANNOT LIVE IN charts/fsrest/. Two independent reasons:

    1. Its condition reads a SIBLING's value. A subchart's .Values holds only its own block
       plus `global`; `bcce-is.enabled` is simply not visible from inside fsrest.
    2. A chart-scoped guard only runs for charts that render, so hosting it in fsrest would
       be fine — but hosting the mirror-image check in bcce-is would switch it off with the
       exact `enabled: false` it exists to detect. Same silent-off-switch argument as
       assertRemovedGlobals above.

  IT REUSES THE LIVE RESOLVER RATHER THAN RE-DERIVING IT, AND THE REASON HAS CHANGED WITHOUT
  THE CONCLUSION CHANGING — READ THIS BEFORE "SIMPLIFYING" IT. The original reason was that
  resolvedStorage honoured a PER-SERVICE tier (fsrest.storage.*) which a global-only
  re-implementation here would miss. That tier is DELETED (BCCE-6027 / P3-T1), so a global-only
  re-implementation would now agree with the resolver — today. The guard still asks the resolver,
  because the property that matters is that it CANNOT DRIFT from the thing it protects: the
  moment anyone changes how mode, the claim name or createPVC resolve, a re-implementation here
  goes quietly stale while this call site follows. Re-deriving the resolution inside a guard is
  how a guard ends up describing a chart that no longer exists. So the guard builds a synthetic
  fsrest context — fsrest's coalesced values plus the global block, plus the Release and a Chart
  stub, which is everything resolvedStorage reads — and asks it. It fires on exactly the
  condition the OWNER template gates on: `and (eq mode "pvc") edi.createPVC`, which is true
  precisely when the claim is chart-created rather than adopted.

  KEY SPELLING — READ BEFORE EDITING THE MESSAGE. The escape named below is
  `global.storage.edi.pvc.existingClaimName`, WITH the `.pvc.` segment, since BCCE-6027 /
  P3-T2 landed the D1.1 tree (see $ediExisting in bcceCommon.resolvedStorage). The pre-P3-T2
  form `global.storage.edi.existingClaimName` is now REFUSED by
  bcceCommon.assertRemovedGlobals, so quoting it here would hand the operator a key that
  fails a different guard. The global tier is named rather than the
  per-service one deliberately: it sets both sides of the shared store coherently. That is no
  longer merely a preference — the per-service tier was retired by P3-T1 and there is nothing
  else left to name.

  THE MESSAGE NAMES ONE ESCAPE, AND THAT IS THE HOUSE STYLE (design D2.3: "BCCE: prefix, name
  the mechanism, then the exact key to set"). Plan V2 §8.1/P1-T4 names exactly one escape for
  this guard — the existingClaimName above. Two others exist and are deliberately NOT in the
  message: re-enabling bcce-is is in it only as a trailing clause because it is the direct
  inverse of the condition rather than a key; and `global.storage.mode=hostPath` does clear the
  guard (measured — hostPath resolves no claim at all) but is left out on purpose, because it
  changes the instance's whole storage topology to dodge a claim-ownership problem. Only G-A is
  sanctioned to offer three escapes, and D2.3 says so in its row. Do not grow this one.

  Enabled-ness is read with `kindIs "bool"`, NOT the `ne (... | toString) ""` sentinel
  pattern used for the tri-state storage knobs. Two measurements say so: a MISSING key
  toStrings to "<nil>", not "", so the sentinel pattern reads absence as an explicit
  setting; and Helm's own dependency `condition:` accepts only a real bool at the path,
  ignoring null/non-bool with a warning and leaving the dependency ENABLED. kindIs "bool"
  reproduces that rule exactly, so the guard's idea of "disabled" is Helm's idea of it.
  Defaulting to enabled is also the safe direction — it can only ever cost a missed catch,
  never a false failure on a render that works.

  Switched-off arm (checked first, regardless of bcce-is): refuses fsrest when global.storage.edi.enabled is false; everything above is the ownership arm.

  CALL EXACTLY ONCE, FROM AN UMBRELLA TEMPLATE (bcce/templates/validate-globals.yaml).

  Parameters: root context (.)
*/ -}}
{{- define "bcceCommon.assertEdiStoreOwner" -}}
{{- $global := .Values.global | default dict -}}
{{- $fsrest := index .Values "fsrest" | default dict -}}
{{- $is := index .Values "bcce-is" | default dict -}}
{{- /* Helm's condition: semantics — only a real bool overrides the dependency default (enabled). */ -}}
{{- $fsrestEnabled := true -}}
{{- if kindIs "bool" $fsrest.enabled -}}
  {{- $fsrestEnabled = $fsrest.enabled -}}
{{- end -}}
{{- $isEnabled := true -}}
{{- if kindIs "bool" $is.enabled -}}
  {{- $isEnabled = $is.enabled -}}
{{- end -}}
{{- if $fsrestEnabled -}}
{{- /* Ask the live resolver, through fsrest's eyes, whether the EDI store exists and whether it is a chart-created claim. */ -}}
{{- $fsrestCtx := dict "Values" (merge (deepCopy $fsrest) (dict "global" $global)) "Release" .Release "Chart" (dict "Name" "fsrest") -}}
{{- $storage := include "bcceCommon.resolvedStorage" $fsrestCtx | fromYaml -}}
{{- if not $storage.edi.enabled -}}
{{- fail "BCCE: fsrest is enabled but the shared EDI store is switched off (global.storage.edi.enabled=false). fsrest exists only to serve EDI through that store — bcce-is hands it ABSOLUTE paths inside /mnt/bcce/fsrest-data, which both pods mount — and with the store off bcce-is mounts pod-private scratch there instead, so in pvc mode fsrest would mount a claim nothing creates (Pending forever) and in hostPath mode a node directory bcce-is never writes. Either way the render succeeds and EDI does not work. The switch turns EDI off as a whole: set fsrest.enabled=false as well, and leave the EDI and EDI HIPAA protocols out. To run fsrest, set global.storage.edi.enabled=true (or remove it; true is the default)." -}}
{{- end -}}
{{- if and (not $isEnabled) (eq $storage.mode "pvc") $storage.edi.createPVC -}}
{{- fail (printf "BCCE: fsrest is enabled and bcce-is is disabled, so in pvc mode fsrest mounts the shared EDI claim %q that nothing creates — bcce-is is its single owner (charts/bcce-is/templates/pvc.yaml) and fsrest's own pvc.yaml emits nothing by design. Render and install both succeed and the pod then sits Pending forever. Set global.storage.edi.pvc.existingClaimName to a pre-provisioned ReadWriteMany claim, which points both services at the same store; or re-enable bcce-is." $storage.edi.claimName) -}}
{{- end -}}
{{- end -}}
{{- end -}}

{{- /*
  bcceCommon.assertStorageClassIntent — guard G-A (BCCE-6027, defect S-17).

  THE DEFECT. A StorageClass's access modes are a property of the class itself, not
  something the CSI driver reports back to a render-time tool — `helm template` cannot
  ask "does this class actually support ReadWriteMany?" and get a real answer. So the
  chart's only lever is a DELIBERATE-INTENT gate: if a claim it is about to CREATE is
  going out at ReadWriteMany and no storageClass is named, that is either a considered
  choice to trust the cluster default (which the operator can make explicit with one of
  the three escapes below) or a silent inheritance nobody decided on. BCCE-6027 P2-T1
  made this reachable on the `data` store for the first time: it flipped that store's
  default accessModes from ReadWriteOnce to ReadWriteMany (S-17's other half) precisely
  so bcce-is and bcce-ps can share it, so the same gap that already existed on `edi`
  (BCCE-5672) now exists on `data` too.

  THIS DOES NOT PROVE RWX WORKS. It proves only that naming a class, adopting an
  existing claim, or dropping to ReadWriteOnce was a CHOICE rather than a default nobody
  looked at. A named class can still turn out to be RWO-only at bind time; that failure
  surfaces from the cluster, at apply time, and no render-time check can pre-empt it.

  WHY IT IS AN UMBRELLA GUARD AND CANNOT LIVE IN A SUBCHART. Both `data` and `edi` are
  SHARED, cross-subchart stores by design (data: bcce-is/bcce-ps; edi: bcce-is/fsrest).
  bcce-is is their creator, but evaluating the condition from inside bcce-is's own
  template would only ever see bcce-is's own values tier, not the global tier every
  operator actually sets it through — and, more importantly, a chart-scoped guard only
  runs for a chart that renders, which is the same silent-off-switch argument
  assertRemovedGlobals and assertEdiStoreOwner above are built on.

  IT REUSES THE LIVE RESOLVER, THROUGH bcce-is's EYES, RATHER THAN RE-DERIVING IT.
  bcce-is is the actual creator of BOTH the `data` and the `edi` claims after P2-T1, so
  a synthetic bcce-is context resolved once yields both stores' real create/accessModes/
  storageClass in one call — same technique as assertEdiStoreOwner's $fsrestCtx above,
  aimed at bcce-is instead because bcce-is, not fsrest or bcce-ps, is the chart that
  would actually emit the PVC in question.

  KEY SPELLING — READ BEFORE EDITING EITHER MESSAGE. Since BCCE-6027 / P3-T2 the two stores
  DO share one spelling pattern, and that is the point of the D1.1 tree — the old pair did
  not, which is the trap assertEdiStoreOwner's doc comment was written about:
    * DATA store escapes:  global.storage.data.pvc.storageClass / .existingClaimName /
      .accessModes.
    * EDI store escapes:   global.storage.edi.pvc.storageClass / .existingClaimName /
      .accessModes — the identical leaves, under the other store.
  Both are what bcceCommon.resolvedStorage reads. The pre-P3-T2 spellings (`pvc.*` for the
  data store, bare `edi.<leaf>` for the EDI one) are now REFUSED by
  bcceCommon.assertRemovedGlobals rather than silently ignored, so a message quoting one
  would hand the operator a key that fails a different guard.

  The two stores below remain two straight-line if/fail blocks rather than one parameterised
  loop. That was originally forced — "pvc" and "edi" were not interchangeable substrings of
  one path shape — and is now a choice: the paths would parameterise cleanly, but each
  message names its own consumer pair and its own co-location argument ("bcce-is and bcce-ps"
  versus "bcce-is and fsrest"), which a shared body would have to flatten into "the two
  consumers".

  THE MESSAGE NAMES THREE ESCAPES, AND THAT IS DELIBERATE (design D2.3): this is the one
  guard sanctioned to offer three rather than one, because unlike assertEdiStoreOwner's
  single-cause defect, a render-time class-existence gate has three independent, equally
  valid ways to satisfy it — name a class, adopt an existing claim, or admit the store is
  single-node and drop to ReadWriteOnce. Do not grow this to a fourth, and do not shrink
  assertEdiStoreOwner's one down to match this one's three.

  STILL THREE AFTER BCCE-6092 / S5 — THE PROFILE IS A SPELLING, NOT A FOURTH ESCAPE. S2 put
  global.storage.profile above global.storage.mode, so the messages now name it, but only as
  the instance-wide way to say escape 3: `profile: singleNode` is ReadWriteOnce on BOTH
  stores, where the per-store accessModes key is ReadWriteOnce on one. Same escape, two
  granularities. The count is unchanged and D2.3 still holds.

  ⚠ AND `ephemeral` IS DELIBERATELY NOT OFFERED HERE, THOUGH IT WOULD SILENCE THIS GUARD.
  Measured: profile ephemeral (or mode emptyDir) takes this render rc=1 -> rc=0. It is still
  not an escape from this condition — it does not give the operator the shared RWX store they
  asked for, it removes the store, and the data is then erased on every pod restart. A guard
  must not advertise data loss as a remedy for a configuration warning. The ephemeral decision
  belongs at the profile layer, where its consequences are stated (S6 / NOTES.txt), not in the
  fail text of the guard the operator tripped while trying to configure real storage.

  THE ReadWriteOnce ESCAPE IS NOW HONOURED RATHER THAN MERELY ADVERTISED (BCCE-6092 / S4), AND
  THE MESSAGES HAD TO CHANGE FOR IT. Both previously ended "...if bcce-is and bcce-ps / fsrest
  will always be scheduled on the same node" — framing co-location as a PROMISE THE OPERATOR
  MAKES. For the `data` store that was merely understated (bcce-ps has carried the required
  podAffinity onto bcce-is since before this story). For the `edi` store it was FALSE: fsrest
  emitted no scheduling constraint at all, so an operator who took the escape got a pod that
  could be scheduled away from the claim and hang in ContainerCreating. S4 added the mirrored
  affinity, so both messages now state what the chart DOES instead of what the operator must
  guarantee. Measured, per store, on cp-all: RWX both -> no affinity anywhere; RWO both ->
  affinity on bcce-ps AND fsrest; data RWX / edi RWO -> fsrest only; data RWO / edi RWX ->
  bcce-ps only. The gating is per store, which is what lets the mixed case stay coherent.

  EVERY KEY THE MESSAGES QUOTE WAS RE-VERIFIED AGAINST THE SCHEMA AT S5, AND ALL SIX WERE
  ALREADY CORRECT — the S5 brief anticipated stale spellings after S1/S2 and there were none.
  The check is worth repeating rather than trusting, because eight nodes of the global storage
  tree set additionalProperties: false, so `--set <key>=x` on a wrong spelling is a SCHEMA
  error, not a silent no-op: that makes the schema a real oracle for message text. Beware the
  obvious way to automate it — grepping the render for the word "schema" false-positives on
  BCCE's own database-schema config keys and reports every key as rejected, including the ones
  that work. Match "don't meet the specifications of the schema" instead.

  GATED ON bcce-is BEING ENABLED (kindIs "bool", same discipline as assertEdiStoreOwner).
  bcce-is ships enabled: false by default, and a disabled chart renders NO templates at
  all — including its pvc.yaml, the actual creator of both claims. Measured: without this
  gate, the guard fired against the bare `cp` fixture (bcce-is left at its shipped
  enabled: false) over a claim nothing was ever going to create. kindIs "bool" defaults a
  missing/non-bool value to enabled, matching Helm's own `condition:` semantics.

  CALL EXACTLY ONCE, FROM AN UMBRELLA TEMPLATE (bcce/templates/validate-globals.yaml).

  Parameters: root context (.)
*/ -}}
{{- define "bcceCommon.assertStorageClassIntent" -}}
{{- $global := .Values.global | default dict -}}
{{- $is := index .Values "bcce-is" | default dict -}}
{{- /* Helm's condition: semantics — only a real bool overrides the dependency default (enabled).
       If bcce-is is disabled it renders no pvc.yaml at all, so NOTHING creates either claim
       regardless of what the synthetic resolution below computes — measured: with
       bcce-is.enabled left at its own chart default (false), the bare `cp` fixture used to
       trip this guard on a claim that was never going to be created by anyone. */ -}}
{{- $isEnabled := true -}}
{{- if kindIs "bool" $is.enabled -}}
  {{- $isEnabled = $is.enabled -}}
{{- end -}}
{{- if $isEnabled -}}
{{- $isCtx := dict "Values" (merge (deepCopy $is) (dict "global" $global)) "Release" .Release "Chart" (dict "Name" "bcce-is") -}}
{{- $storage := include "bcceCommon.resolvedStorage" $isCtx | fromYaml -}}
{{- if eq $storage.mode "pvc" -}}
{{- if and $storage.pvc.createPVC (has "ReadWriteMany" $storage.pvc.accessModes) (not $storage.pvc.storageClass) -}}
{{- fail (printf "BCCE: the shared `data` claim %q is about to be created at ReadWriteMany with no storageClass named. ReadWriteMany is what the `multiNode` storage profile selects, and also what an explicit global.storage.mode=pvc gets when no profile narrows it. helm cannot read a StorageClass's own access modes at render time, so this is a deliberate-intent gate, not proof the cluster default actually supports RWX — naming one here does not guarantee it binds, it only proves someone chose it. Name a class with global.storage.data.pvc.storageClass (on the Control Plane, selecting a Storage Resource is what populates it); point at a pre-provisioned RWX claim with global.storage.data.pvc.existingClaimName; or drop back to ReadWriteOnce — either instance-wide with global.storage.profile=singleNode, which sets it on BOTH stores, or for this store alone with global.storage.data.pvc.accessModes=[ReadWriteOnce]. At ReadWriteOnce you do not have to promise that bcce-is and bcce-ps land together: the chart pins them with a required podAffinity on bcce-ps." $storage.pvc.claimName) -}}
{{- end -}}
{{- if and $storage.edi.createPVC (has "ReadWriteMany" $storage.edi.accessModes) (not $storage.edi.storageClass) -}}
{{- fail (printf "BCCE: the shared `edi` claim %q is about to be created at ReadWriteMany with no storageClass named. ReadWriteMany is what the `multiNode` storage profile selects, and also what an explicit global.storage.mode=pvc gets when no profile narrows it. helm cannot read a StorageClass's own access modes at render time, so this is a deliberate-intent gate, not proof the cluster default actually supports RWX — naming one here does not guarantee it binds, it only proves someone chose it. Name a class with global.storage.edi.pvc.storageClass (on the Control Plane, selecting a Storage Resource is what populates it); point at a pre-provisioned RWX claim with global.storage.edi.pvc.existingClaimName; or drop back to ReadWriteOnce — either instance-wide with global.storage.profile=singleNode, which sets it on BOTH stores, or for this store alone with global.storage.edi.pvc.accessModes=[ReadWriteOnce]. At ReadWriteOnce you do not have to promise that bcce-is and fsrest land together: the chart pins them with a required podAffinity on fsrest (BCCE-6092 / S4 — before that this escape was advertised but not honoured, and fsrest could be scheduled away from the claim and hang in ContainerCreating)." $storage.edi.claimName) -}}
{{- end -}}
{{- end -}}
{{- end -}}
{{- end -}}

{{- /*
  bcceCommon.assertSingleReplica — guard G-H (BCCE-6027 / P2-T1, defect S-21;
  RESCOPED to bcce-ps only by BCCE-6092 / S3).

  THE RULE. bcce-ps is inherently single-replica because it POLLS. Two poller pods sweep
  the same inbound directory and both pick up the same document, so every polled document
  is processed TWICE. Nothing reports it — both pods are behaving correctly, every probe
  passes, the store is consistent; the work simply happens twice. Only refusing the replica
  count prevents it.

  ⚠ RESCOPED FROM THREE CHARTS TO ONE. This guard previously refused replicaCount > 1 on
  bcce-is, bcce-ps AND fsrest, reasoning that all three mount a store another pod also
  writes to across a cross-pod filesystem handoff. That over-reached: the PRODUCT rule is
  that only bcce-ps is inherently single-replica; bcce-is and fsrest MAY scale. Scaling
  those two across nodes is precisely what BCCE-6092's multi-node (ReadWriteMany) storage
  profile exists to enable, so the old scope would have made that profile unusable for the
  case it was built for. The handoff concern was real, but it belongs to the ACCESS MODE
  rather than the replica count: under RWX a second bcce-is or fsrest replica is supported,
  and under RWO it is co-location that constrains them (the podAffinity on bcce-ps and, per
  BCCE-6092 / S4, on fsrest). The residual hazard — a ZONE-scoped RWO class letting a second
  bcce-is replica land on another node and fail at attach with `Multi-Attach error` — is
  documentation-only by decision: helm cannot read a StorageClass's provisioner at render
  time, the same limitation G-A states about access modes.

  DELIBERATELY UNQUALIFIED BY MODE OR ACCESS MODE, UNLIKE G-A's ROW — and the rescope makes
  that MORE true, not less. The poller race has nothing to do with how the store is backed:
  two bcce-ps pods double-process under hostPath, emptyDir, RWO and RWX alike.

  STILL A LIST-AND-RANGE OVER ONE NAME, deliberately. The rule is per-chart, so if the
  product rule ever extends to another service the change is one string. Collapsing this to
  a direct lookup would encode "exactly one chart, forever" into the structure.

  WHY IT IS AN UMBRELLA GUARD. Same reason as G-A and assertEdiStoreOwner above: the
  three charts it inspects are siblings, and a chart-scoped version of this check would
  only run for a chart that renders — the exact silent-off-switch this file's own header
  comment warns about.

  GATED ON enabled-ness (kindIs "bool", the same discipline as assertEdiStoreOwner
  above): a chart shipping enabled: false has no runtime pod at all, so its replicaCount
  is inert configuration, not a live risk. Not gating on it would fail a render for a
  disabled chart's leftover `replicaCount: 2` that can never actually run two pods —
  a false failure with no corresponding defect. kindIs "bool" defaults a missing/non-bool
  value to enabled, matching Helm's own `condition:` semantics, so the guard's idea of
  "disabled" cannot diverge from the dependency mechanism's.

  CALL EXACTLY ONCE, FROM AN UMBRELLA TEMPLATE (bcce/templates/validate-globals.yaml).

  Parameters: root context (.)
*/ -}}
{{- define "bcceCommon.assertSingleReplica" -}}
{{- $charts := list "bcce-ps" -}}
{{- range $name := $charts -}}
{{- $c := index $.Values $name | default dict -}}
{{- $enabled := true -}}
{{- if kindIs "bool" $c.enabled -}}
  {{- $enabled = $c.enabled -}}
{{- end -}}
{{- if and $enabled (gt ($c.replicaCount | int) 1) -}}
{{- fail (printf "BCCE: %s.replicaCount is %v, but %s POLLS: two poller pods sweep the same inbound directory and both pick up the same document, so every polled document is processed TWICE. Nothing reports it — both pods are behaving correctly, every probe passes and the store stays consistent; the work simply happens twice. The limit is independent of storage mode and access mode, because it is a property of polling and not of the filesystem, and `strategy: Recreate` does not help — it only closes the rolling-update transient, not two replicas by configuration. NOTE: bcce-is and fsrest are NOT subject to this (BCCE-6092 / S3 rescoped this guard from three charts to one) — scaling those two is exactly what the multi-node ReadWriteMany storage profile exists to enable. Set %s.replicaCount back to 1." $name $c.replicaCount $name $name) -}}
{{- end -}}
{{- end -}}
{{- end -}}

{{- /*
  bcceCommon.assertSharedStoreCoherence — guard G-E (BCCE-6027 / P3-T3, defect S-7, design D2.3).

  THE DEFECT IT WAS WRITTEN FOR, AND WHAT IT GUARDS NOW. Both stores this chart mounts are
  shared BY DEFINITION — `data` is the bcce-is<->bcce-ps cross-pod filesystem handoff and `edi`
  is the bcce-is<->fsrest one. Every leaf of the resolver used to read a SERVICE tier before the
  global one (`$storage := $root.Values.storage` in bcceCommon.resolvedStorage) with nothing
  cross-checking the answers, so a per-service override moved ONE consumer and left the other
  behind: S-7 (the `edi` half) and S-9 (the `data` half). BCCE-6027 / P3-T1 has since deleted
  that tier and the resolver reads global only, so the fingerprints below are now equal BY
  CONSTRUCTION and no supported value can split a store — see the last paragraph for what this
  guard is for after that, which is the reason it was written one commit BEFORE the deletion.

  WHY IT WAS INVISIBLE, WHICH IS THE WHOLE REASON THIS GUARD EXISTS. Measured at 7567bc615 with
  `--set bcce-is.storage.hostPath.primary=/sent/isdata` in standalone: bcce-is's data volume
  backs onto /sent/isdata and bcce-ps's onto /mnt/bcce/data, while BOTH containers mount at
  /mnt/bcce/data. The container paths are IDENTICAL and the backing stores are DIFFERENT.
  Nothing inside either pod can see the difference, both come up green, every readiness probe
  passes, and every document bcce-ps writes lands where bcce-is will never look. There is no
  error anywhere in the stack. Five such vectors were measured, all rc=0 and silent:
  bcce-ps.storage.pvc.existingClaimName, fsrest.storage.edi.existingClaimName,
  bcce-ps.storage.hostPath.primary, fsrest.storage.hostPath.secondary, and
  bcce-ps.storage.mode=hostPath (which splits ACROSS ARMS, pvc on one side and hostPath on the
  other, and takes the cp render's PVC count from 2 to 0 into the bargain).

  THE RUNTIME CHECKER CANNOT BACK-STOP THIS, so a render guard is the only possible detector.
  PATHS is the CONTAINER mount path, not the backing store, so it reads the same on both sides
  of a split -- nothing inside either pod can see the divergence, no matter what runtime checks
  the container runs. The only place the divergence is representable is the rendered
  .spec.template.spec.volumes[], which is exactly what this guard compares.

  WHY A TUPLE AND NOT A SCALAR. There is no single helper yielding one comparable value,
  because `mode` is itself resolved per-chart (resolvedStorage, the $mode line) — so two
  consumers can disagree about which ARM they are in, not merely about a path within one arm.
  The fingerprint is therefore `<arm>:<backing>`, and an unrecognised mode fingerprints as
  `<mode>:<unresolved>` rather than being silently normalised. That last case is not
  hypothetical: `--set bcce-ps.storage.mode=SENT123` renders rc=0 a bcce-ps pod with
  `data-primary` in volumeMounts and NO matching entry in volumes — a PodSpec the API server
  rejects, which helm reports as success.

  TWO STRAIGHT-LINE BLOCKS, NOT A LOOP, for the reason assertStorageClassIntent gives about
  itself: `pvc` is the `data` store's tier name and `edi` is the `edi` store's, and the two are
  not interchangeable substrings of one key path. A loop would have to reconstruct the key
  names by concatenation, which is how the message ends up naming a key that does not exist.

  A STORE WITH FEWER THAN TWO ENABLED CONSUMERS IS SKIPPED. One consumer cannot disagree with
  itself, and firing there would red every default render — bcce-is, bcce-ps and fsrest all
  ship `enabled: false`. It is also what keeps G-E from double-reporting G-F's case: fsrest
  enabled with bcce-is disabled is a single-consumer `edi` store, which is an OWNERSHIP defect
  (nothing creates the claim) and not a COHERENCE one, and assertEdiStoreOwner owns it.

  ORDERED BEFORE G-F AND G-A IN validate-globals.yaml, AND THAT IS LOAD-BEARING. Both
  of those resolve the stores through bcce-is's eyes ALONE, via a single synthetic context. If
  the store is split, their verdict describes bcce-is's half only and can be green while
  bcce-ps or fsrest sits on an entirely different volume. G-E is the only guard in the family
  that reads more than one chart's resolution, so it has to establish that the single-context
  assumption holds before any guard that depends on it reports.

  SINCE P3-T1 THIS IS A REGRESSION GUARD, WHICH WAS ALWAYS THE POINT. Deleting the per-service
  tier made the fingerprints equal by construction, so none of the five vectors above is
  expressible through supported values any more — the retirement guard
  (bcceCommon.assertRemovedSubchartStorage) refuses them by name, one message earlier in the
  include order. What G-E catches now is a REGRESSION IN THE RESOLVER rather than an operator
  mistake: someone reintroducing .Chart.Name into the claim-name derivation (literally what S-1
  was, and what b5a50951b fixed), or re-adding a per-chart tier and honouring it. That makes it
  the standing proof that the deletion achieved what it claims, not a substitute for it. It was
  written and landed one commit BEFORE the deletion for exactly this reason: its five red tests
  existed only while the tier was alive, and a guard whose only evidence is a scratch edit to
  the code it guards cannot become a Phase-4 assertion.

  KEY SPELLINGS IN THE MESSAGES ARE THE D1.1 TREE, MOVED HERE BY BCCE-6027 / P3-T2.
  `global.storage.data.hostPath.path`, `global.storage.data.pvc.*` and
  `global.storage.edi.pvc.*` — two arms per store, both stores spelt identically. Anything
  quoting `global.storage.hostPath.primary`, `global.storage.pvc.*` or bare
  `global.storage.edi.<leaf>` is the pre-P3-T2 tree and is now REFUSED by
  bcceCommon.assertRemovedGlobals.
*/ -}}
{{- define "bcceCommon.assertSharedStoreCoherence" -}}
{{- $global := .Values.global | default dict -}}
{{- /* Resolve each consumer through its OWN context — the same context its own templates use —
       and ask the LIVE resolver; never re-derive. Since P3-T1 the resolver reads only the global
       tier, so these three answers agree by construction and a disagreement means the RESOLVER
       has regressed (a .Chart.Name back in the claim name, a re-added per-chart tier), not that
       an operator set something. Per-chart contexts are still what makes that detectable: a
       global-only re-derivation here could not tell the two cases apart. */ -}}
{{- $views := dict -}}
{{- range $name := (list "bcce-is" "bcce-ps" "fsrest") -}}
{{- $c := index $.Values $name | default dict -}}
{{- /* Helm's condition: semantics — only a real bool overrides the dependency default (enabled). */ -}}
{{- $enabled := true -}}
{{- if kindIs "bool" $c.enabled -}}
  {{- $enabled = $c.enabled -}}
{{- end -}}
{{- if $enabled -}}
{{- $ctx := dict "Values" (merge (deepCopy $c) (dict "global" $global)) "Release" $.Release "Chart" (dict "Name" $name) -}}
{{- $_ := set $views $name (include "bcceCommon.resolvedStorage" $ctx | fromYaml) -}}
{{- end -}}
{{- end -}}

{{- /* ---- the `data` store: bcce-is <-> bcce-ps ---- */ -}}
{{- if and (hasKey $views "bcce-is") (hasKey $views "bcce-ps") -}}
{{- $isV := index $views "bcce-is" -}}
{{- $psV := index $views "bcce-ps" -}}
{{- $isFp := ternary (printf "hostPath:%s" $isV.hostPath.primary) (ternary (printf "pvc:%s" $isV.pvc.claimName) (printf "%s:<unresolved>" $isV.mode) (eq $isV.mode "pvc")) (eq $isV.mode "hostPath") -}}
{{- $psFp := ternary (printf "hostPath:%s" $psV.hostPath.primary) (ternary (printf "pvc:%s" $psV.pvc.claimName) (printf "%s:<unresolved>" $psV.mode) (eq $psV.mode "pvc")) (eq $psV.mode "hostPath") -}}
{{- if ne $isFp $psFp -}}
{{- fail (printf "BCCE: the shared `data` store resolves to TWO DIFFERENT backing stores — bcce-is gets %q and bcce-ps gets %q. That store is a CROSS-POD FILESYSTEM HANDOFF, not two private scratch areas: bcce-ps writes the files bcce-is deletes. Split it and nothing reports an error — both pods start, every readiness probe passes, and both containers still mount at /mnt/bcce/data, so nothing inside either pod can see that they are looking at different volumes; the work simply never moves. Because the store is shared BY DEFINITION, there is no supported way to set it per service — the per-service `<chart>.storage.*` tier that could do this was deleted in BCCE-6027 P3-T1 and is refused by name. So this almost certainly means bcceCommon.resolvedStorage itself has regressed: check that the claim name is still derived from bcceCommon.instanceBase and NOT from .Chart.Name (defect S-1), and that no per-chart tier has been re-added ahead of the global one. The store is set ONCE, globally: global.storage.data.hostPath.path (hostPath mode), or global.storage.data.pvc.existingClaimName / global.storage.data.pvc.storageClass (pvc mode)." $isFp $psFp) -}}
{{- end -}}
{{- end -}}

{{- /* ---- the `edi` store: bcce-is <-> fsrest (fingerprinted on edi.mode) ---- */ -}}
{{- if and (hasKey $views "bcce-is") (hasKey $views "fsrest") -}}
{{- $isV := index $views "bcce-is" -}}
{{- $fsV := index $views "fsrest" -}}
{{- $isFp := ternary (printf "hostPath:%s" $isV.hostPath.secondary) (ternary (printf "pvc:%s" $isV.edi.claimName) (printf "%s:<unresolved>" $isV.edi.mode) (eq $isV.edi.mode "pvc")) (eq $isV.edi.mode "hostPath") -}}
{{- $fsFp := ternary (printf "hostPath:%s" $fsV.hostPath.secondary) (ternary (printf "pvc:%s" $fsV.edi.claimName) (printf "%s:<unresolved>" $fsV.edi.mode) (eq $fsV.edi.mode "pvc")) (eq $fsV.edi.mode "hostPath") -}}
{{- if ne $isFp $fsFp -}}
{{- fail (printf "BCCE: the shared `edi` store resolves to TWO DIFFERENT backing stores — bcce-is gets %q and fsrest gets %q. bcce-is hands fsrest ABSOLUTE canonical paths resolved in its OWN filesystem (design D4; it is why fsrest's mount path is hardcoded to /mnt/bcce/fsrest-data, identical to bcce-is's), so a split `edi` store means fsrest is handed paths that do not exist on the volume it mounted — every EDI translation fails at open() while the chart renders and installs perfectly. Sharing the backing store is the contract; matching the mount path is not enough on its own. There is no supported way to set this store per service — the per-service `<chart>.storage.*` tier that could do this was deleted in BCCE-6027 P3-T1 and is refused by name — so this almost certainly means bcceCommon.resolvedStorage itself has regressed: check that the EDI claim name is still derived from bcceCommon.instanceBase and that no per-chart tier has been re-added ahead of the global one. The store is set ONCE, globally: global.storage.edi.hostPath.path (hostPath mode), or global.storage.edi.pvc.existingClaimName / global.storage.edi.pvc.storageClass (pvc mode)." $isFp $fsFp) -}}
{{- end -}}
{{- end -}}
{{- end -}}

{{- /*
  bcceCommon.assertExclusiveClaimSource — guard G-J (BCCE-6027 / C5, design DEC-10).

  THE DEFECT. A claim this chart mounts has exactly ONE source: either the chart CREATES it
  (createPVC) or the operator ADOPTS one that already exists (existingClaimName). Setting both
  says both at once, and the chart resolves that contradiction by doing the destructive half —
  it emits a full PersistentVolumeClaim manifest CARRYING THE ADOPTED NAME. Measured on the cp
  render at 51efa772e, before this guard:

    --set global.storage.data.pvc.createPVC=true \
    --set global.storage.data.pvc.existingClaimName=adopted-d
      -> rc=0, 2 PVCs, one of them `metadata.name: adopted-d`, spec accessModes
         [ReadWriteMany], volumeMode Filesystem, storageClassName sc-data, 10Gi

  and the identical shape on the `edi` store with `adopted-e`. Neither store said anything.

  WHAT THAT COSTS, IN THE TWO ORDERS IT CAN HAPPEN. If the adopted claim really does exist,
  Helm refuses to take ownership of an object it did not create and the INSTALL fails on
  ownership metadata — loud, recoverable, and the cheap case. The expensive case is the other
  one: if the name is slightly wrong, or the claim has not been created yet, Helm cheerfully
  creates a BRAND NEW EMPTY claim under the name the operator believes holds their data, the
  pods come up green on it, and the store they meant to adopt is never touched. That is the
  same end state reachable from the opposite direction — by never pinning a name at all, which
  is no longer render-guarded now that the claim-adoption-on-rename guard is removed
  (BCCE-6130) and is instead the operator's responsibility per the instanceName-stability note
  (values.yaml). This guard covers only the pinned-name-plus-create-it-too path.

  THERE IS A THIRD COST THAT OUTLIVES THE INSTALL, and it is the reason this is not merely a
  usability nit. Rendering the manifest makes the chart the declared owner of a PVC SPEC it did
  not author. A PVC's accessModes, volumeMode and storageClassName are immutable after binding
  and its size can only grow (and only with allowVolumeExpansion), so the first `helm upgrade`
  where the chart's defaults differ from the adopted claim's reality is rejected by the API
  server on an immutable field. The release becomes un-upgradable, and the values that made it
  so are the two the operator was told were alternatives.

  THE DOCUMENTATION HAS BEEN RIGHT SINCE BEFORE THIS TICKET AND NOTHING ENFORCED IT.
  bcce/values.yaml has read "Create the claim (mutually exclusive with existingClaimName)" on
  the `data` store since 59d288da6, the chart's own import commit. The `edi` store's createPVC
  block defers to it ("blank = install-mode default, as for the data store") and so inherits
  the same promise. A stated exclusivity that no code checks is indistinguishable from a
  supported combination, and this one had been stated for the whole life of the chart.

  IT WAS PRE-EXISTING ON `data` AND BCCE-6027 / P3-T2 MADE IT SYMMETRIC. Before P3-T2 the `edi`
  store had no createPVC key at all (defect S-8: `$ediCreatePVC` was computed from `$mode` and
  `$ediExisting` alone), so the conflict was unexpressible there — one store enforced nothing
  and the other could not be asked the question. Fixing S-8 gave both stores the same five-key
  pvc arm, which is what turned a single-store footgun into a decision worth taking: two
  symmetric stores with one unenforced rule between them.

  WHY IT TESTS THE RESOLVED VALUES RATHER THAN hasKey ON THE RAW ONES. `createPVC` is a
  tri-state whose blank default RESOLVES to true in pvc mode when no existing claim is set —
  so `hasKey` would fire on the shipped values.yaml, which declares `createPVC: ""` on both
  stores. Asking the live resolver instead means the guard sees exactly what the pvc.yaml
  template will see. Measured: with `existingClaimName` set and `createPVC` left blank the
  resolver yields createPVC=false (the else-if branch is `and (eq $mode "pvc") (not
  $existingClaim)`), so the default adoption path is silent and only an EXPLICIT `createPVC:
  true` alongside an adoption trips this. There is no false positive on any shipped path.

  GATED ON `mode == "pvc"`, UNLIKE assertSingleReplica AND FOR THE OPPOSITE REASON. G-H is
  deliberately unqualified by mode because its subject is bcce-ps's POLLING (BCCE-6092 / S3
  rescoped it to that one chart), and two pollers double-process a document in every storage
  mode — the backing store is irrelevant to it. Here the hazard genuinely does not exist in
  the other arm, and that
  was measured rather than assumed: in hostPath mode the whole pvc arm is inert — both stores,
  both keys, all four combinations render 0 PersistentVolumeClaims and are BYTE-IDENTICAL to
  the baseline. Failing there would reject the ordinary one-values-file-per-fleet shape where a
  pvc block is carried alongside a hostPath dev install, over a contradiction that reaches
  nothing.

  GATED ON bcce-is BEING ENABLED (kindIs "bool", the same discipline as assertEdiStoreOwner and
  assertStorageClassIntent). charts/bcce-is/templates/pvc.yaml
  is the ONLY template in the tree that emits a PersistentVolumeClaim — for BOTH stores, since
  P2-T1 made bcce-is their sole owner — and a disabled chart renders none of its templates.
  Measured: with `bcce-is.enabled=false` the conflicting `--set` pair renders 0 PVCs, so there
  is nothing to conflict over.

  ORDERED BEFORE G-A IN validate-globals.yaml, AND THAT ORDER IS LOAD-BEARING. Both can be
  outstanding at once (createPVC true, a name pinned, RWX, no class), and G-A's escapes do NOT
  clear this one — naming a storageClass leaves the chart still creating a claim it was told
  already exists, while dropping `createPVC` clears BOTH, since G-A's own condition opens with
  `$storage.pvc.createPVC`. Report the fix that clears both.

  TWO STRAIGHT-LINE BLOCKS, NOT A LOOP, for the reason assertStorageClassIntent gives about
  itself: each message names its own store's consumer pair and its own adoption story, which a
  shared body would have to flatten.

  THE MESSAGE NAMES ONE FIX PER INTENT RATHER THAN "REMOVE ONE OF THESE". Which key to drop is
  not arbitrary and the operator cannot infer it from the conflict — they are two different
  outcomes, and the wrong choice is the data-losing one. Adopting is the safe default and is
  spelt out first.

  CALL EXACTLY ONCE, FROM AN UMBRELLA TEMPLATE (bcce/templates/validate-globals.yaml). Both
  keys live under `global.storage`, visible from every subchart, and a chart-scoped guard would
  be silent for a chart shipping enabled: false — the standing argument in this file's header.

  Parameters: root context (.)
*/ -}}
{{- define "bcceCommon.assertExclusiveClaimSource" -}}
{{- $global := .Values.global | default dict -}}
{{- $is := index .Values "bcce-is" | default dict -}}
{{- /* Helm's condition: semantics — only a real bool overrides the dependency default (enabled).
       bcce-is is the sole emitter of both claims (charts/bcce-is/templates/pvc.yaml); disabled,
       it renders no pvc.yaml and the contradiction reaches no object. */ -}}
{{- $isEnabled := true -}}
{{- if kindIs "bool" $is.enabled -}}
  {{- $isEnabled = $is.enabled -}}
{{- end -}}
{{- if $isEnabled -}}
{{- $isCtx := dict "Values" (merge (deepCopy $is) (dict "global" $global)) "Release" .Release "Chart" (dict "Name" "bcce-is") -}}
{{- $storage := include "bcceCommon.resolvedStorage" $isCtx | fromYaml -}}
{{- if eq $storage.mode "pvc" -}}
{{- if and $storage.pvc.createPVC $storage.pvc.existingClaimName -}}
{{- fail (printf "BCCE: the shared `data` store sets BOTH global.storage.data.pvc.createPVC=true AND global.storage.data.pvc.existingClaimName=%q. Those are mutually exclusive — values.yaml says so and nothing enforced it until now — and the chart resolves the contradiction the destructive way: it emits a PersistentVolumeClaim named %q. If that claim really exists, this install fails on Helm ownership metadata. If it does not exist yet, or the name is off by a character, Helm CREATES an empty one under the name you believe holds your data, bcce-is and bcce-ps come up green on it, and the store you meant to adopt is never mounted. It also makes this chart the declared owner of a spec it did not author, so the first upgrade whose accessModes/volumeMode/storageClass/size differ from the real claim's is rejected on an immutable field. Decide which you meant: to ADOPT %q, remove global.storage.data.pvc.createPVC and let it default (adoption suppresses creation on its own); to have the chart CREATE the claim under a name of your choosing, remove global.storage.data.pvc.existingClaimName and set global.storage.data.pvc.claimName=%q instead — claimName renames what the chart creates, existingClaimName adopts what it must not." $storage.pvc.existingClaimName $storage.pvc.claimName $storage.pvc.existingClaimName $storage.pvc.existingClaimName) -}}
{{- end -}}
{{- if and $storage.edi.createPVC $storage.edi.existingClaimName -}}
{{- fail (printf "BCCE: the shared `edi` store sets BOTH global.storage.edi.pvc.createPVC=true AND global.storage.edi.pvc.existingClaimName=%q. Those are mutually exclusive (this store's createPVC note defers to the `data` store's, which has said so since before BCCE-6027) and the chart resolves the contradiction the destructive way: it emits a PersistentVolumeClaim named %q. If that claim really exists, this install fails on Helm ownership metadata. If it does not exist yet, or the name is off by a character, Helm CREATES an empty one under the name you believe holds your EDI store, bcce-is and fsrest come up green on it, and every translation runs against an empty guidelines/maps tree. It also makes this chart the declared owner of a spec it did not author, so the first upgrade whose accessModes/volumeMode/storageClass/size differ from the real claim's is rejected on an immutable field. Decide which you meant: to ADOPT %q — the usual case for a pre-provisioned RWX file share — remove global.storage.edi.pvc.createPVC and let it default; to have the chart CREATE the claim under a name of your choosing, remove global.storage.edi.pvc.existingClaimName and set global.storage.edi.pvc.claimName=%q instead." $storage.edi.existingClaimName $storage.edi.claimName $storage.edi.existingClaimName $storage.edi.existingClaimName) -}}
{{- end -}}
{{- end -}}
{{- end -}}
{{- end -}}

{{- /*
  ==========================================================================
  MOUNTED SECRET / CONFIGMAP FILE MODE (BCCE-6027 / P1-T20)
  ==========================================================================
  The single knob for `defaultMode` on every secret and configMap volume in the
  umbrella. Every one of them used to omit it, and an omitted defaultMode is not
  "unset" -- Kubernetes substitutes 0644, so the log4j2 config, the encryption
  key, the DB credentials, the TLS private keys and the licence all landed
  WORLD-READABLE inside the pod.

  That is a real reachable exposure today, not a theoretical one: the optional
  fluent-bit sidecar (_fluentbit.tpl) runs as uid 1000 in these same pods while
  the app containers run as 1100 (or 1000 for as/pmp). A container whose uid
  differs from the file owner falls through to the world bits, so the sidecar can
  read every secret in the pod. 0640 removes the world bit and closes that.

  WHY 0640 AND NOT 0400. Kubernetes owns the files in a secret/configMap volume
  as root:<fsGroup>, and NO container in this chart runs as root -- they run 1100
  or 1000. Under 0400 the only read bit is the owner's, i.e. root's, so every app
  container would lose its own config and crash-loop. The GROUP bit is precisely
  what grants access here, and it is safe to rely on because every pod spec in the
  chart sets fsGroup -- uniformly 2000 since BCCE-6027/P1-T18, which retired the
  legacy 3000 that bcce-as and bcce-pmp still carried (a gid no image in the fleet
  defines). fsGroup is applied as a supplemental group to every container regardless
  of whether the gid exists in the image, so the app can always read its own files
  either way; at 2000 it reads them via its PRIMARY gid instead, which is what every
  image actually creates. Do not "harden" this to 0400.

  WHY THE OCTAL SPELLING, AND THE ONE TRAP IT CARRIES. Measured against a live API
  server: `defaultMode: 0640` is stored as 416 == rw-r-----, because Kubernetes
  parses manifests with YAML 1.1 semantics where a leading 0 means octal. Two
  things follow that are worth knowing before anyone "simplifies" this:

    * A YAML 1.2 parser reads 0640 as DECIMAL 640, and the repo's own yq (go-yaml
      v3) does exactly that -- `yq '...defaultMode'` prints 640, not 416. An
      assertion written against a yq-parsed render must expect 640; one written
      against kubectl/the API server must expect 416. Same bytes, both correct.
    * That divergence cannot ship a wrong mode. 640 decimal is outside the range
      the API server accepts (`must be a number between 0 and 0777 (octal), both
      inclusive`, measured), so anything that re-serialised it as 640 is rejected
      at admission rather than silently mounting the wrong permissions.

  Emitting the decimal 416 instead would be unambiguous but unreadable, and would
  lose the loud-failure property above. 0640 is kept.

  The fluent-bit configMap shares this helper deliberately. Its content is not
  secret, but one knob that is always consistent beats two that must be kept in
  agreement, and nothing outside the pod's own containers has any business reading
  it either.

  Parameters: none (the context argument is ignored; call it as `.` for uniformity)
*/ -}}
{{- define "bcceCommon.secretDefaultMode" -}}
0640
{{- end -}}

{{- /*
  ==========================================================================
  EXPLICIT SERVICE-ACCOUNT TOKEN
  bcceCommon.saToken.volume / bcceCommon.saToken.volumeMount
  ==========================================================================
  Every BCCE pod sets automountServiceAccountToken: false, so Kubernetes does not hand a
  token to a pod that never asks for one. The few pods that really call the kube-apiserver
  mount a short-lived PROJECTED token instead, at the path Kubernetes uses by default
  (/var/run/secrets/kubernetes.io/serviceaccount), so no application change is needed:
    bcce-cms (cp only: both of its API paths run only in cp), the two oauth2 hook Jobs
    (templates/oauth2-client-jobs.yaml), and the storage-preflight init containers
    (bcceCommon.storagePreflightContainers).
  Volume and mount are two defines because they land in two different places in a pod spec.
  The caller must give them the IDENTICAL gate: a mount with no volume is rejected by the API
  server, a volume with no mount is merely wasted.

  RULES THAT ARE EASY TO BREAK
    * Keep the pod-level automountServiceAccountToken: false next to this volume. If automount
      stays on, Kubernetes adds its own token at the same mountPath and rejects the pod. Do not
      rely on the ServiceAccount's own setting: a deployer can bring a ServiceAccount of their own.
    * Mount it only on the containers that call the API. Never on the fluent-bit sidecar.
    * OpenShift is detected with security.openshift.io/v1, NOT route.openshift.io/v1: the Route
      API can exist on clusters that are not OpenShift, where openshift-service-ca.crt is
      missing and the pod hangs in ContainerCreating.
    * defaultMode is bcceCommon.secretDefaultMode (0640, read through the pod's fsGroup), not
      the 0644 that Kubernetes uses for its own token volume. Every pod that mounts this volume
      has an fsGroup (bcce-cms, bcce-is, bcce-ps and fsrest 2000; the oauth2 Jobs 1000). A pod
      whose group does not match cannot read its token.
    * The token expires after 3600 s and the kubelet rotates it on disk. A client must re-read
      the file, never cache it from startup (CMS: KubernetesApiClientFactory; the helper
      image: KubeApi).
    * Pass the ROOT context of the chart (the volume reads .Capabilities); never a dict or a
      with-scoped dot.

  Parameters: none besides the root context (the mount ignores it).
*/ -}}
{{- define "bcceCommon.saToken.volume" -}}
- name: kube-api-access
  projected:
    defaultMode: {{ include "bcceCommon.secretDefaultMode" . }}
    sources:
    - serviceAccountToken:
        expirationSeconds: 3600
        path: token
    - configMap:
        name: kube-root-ca.crt
        items:
        - key: ca.crt
          path: ca.crt
    - downwardAPI:
        items:
        - fieldRef:
            apiVersion: v1
            fieldPath: metadata.namespace
          path: namespace
    {{- if .Capabilities.APIVersions.Has "security.openshift.io/v1" }}
    - configMap:
        name: openshift-service-ca.crt
        items:
        - key: service-ca.crt
          path: service-ca.crt
    {{- end }}
{{- end -}}

{{- define "bcceCommon.saToken.volumeMount" -}}
- name: kube-api-access
  mountPath: /var/run/secrets/kubernetes.io/serviceaccount
  readOnly: true
{{- end -}}

{{- /*
  ==========================================================================
  STORAGE PREFLIGHT (BCCE-6027 / S-3, S-4, design D3.5)
  ==========================================================================
  THE DEFECT CLASS. In hostPath mode a `DirectoryOrCreate` volume is created by
  the kubelet as root:root 0755 while every BCCE service runs 1100:2000, so the
  mount is present and unusable. `fsGroup` does not help -- the kubelet applies
  fsGroup ownership only to volume types it manages, and hostPath is not one of
  them -- so the failure surfaces later, inside the application, as an IOException
  that names neither the uid nor the directory's owner. H0 on bcce180v02 is
  exactly this: /mnt/bcce/{data,fsrest-data} root:root 755.

  WHY A CHECKER AND NOT A `mkdir`. The container this replaces
  (fsrest's `init-edi-dirs`) ran a bare `mkdir -p` and CrashLooped when it failed,
  which conflated diagnosis with fix and emitted no diagnosis at all. StorageChecker
  proves writability by writing (never File.canWrite(), which lies under
  supplemental groups), stats the probe back to catch uid squashing, and prints ONE
  line carrying the effective identity, the directory's real owner and mode, and the
  command that fixes it -- then fails.

  FAIL-CLOSED. Enabled unless global.storage.preflight.enabled is EXPLICITLY false.
  The absent-key case must read as ENABLED: `nil | toString` is the literal
  "<nil>", not "", so the `ne (X | toString) ""` idiom reads a MISSING key as
  explicitly set (measured under BCCE-6027, commit cd16bb0c8). For a fail-closed
  check, getting that backwards silently disables the preflight -- the worst
  possible direction -- so the gate below tests `kindIs "invalid"` FIRST.

  ONE CONTAINER PER STORE, NEVER ONE MERGED LIST. REQUIRE_SUBDIRS is a single flat
  list in the checker's env, so folding several stores into one PATHS would apply
  one store's required subdirectories to all of them. That is precisely how the
  licence cache ends up re-created as a subdirectory of the EDI or data store --
  the colocation BCCE-6027 / S-24 just removed. The per-store split is therefore
  structural, not stylistic, and is visible in the render as separately named
  containers.

  Parameters (dict):
    ctx     - the root context (`$` or `.`)
    stores  - list of dicts, each:
                name          - suffix for the container name (data | edi | license-cache)
                mode          - hostPath | pvc | emptyDir
                path          - the container mount path to check
                volumeName    - the pod volume to mount
                subdirs       - (optional) list of required subdirectory names
                createMissing - (optional) bool, create missing subdirs
                accessModes   - (optional) list, the expected granted access modes (pvc)

  Returns the init-container YAML for every store, or "" when preflight is off.
  Callers gate their `initContainers:` key on the result being non-empty.

  Every container this returns mounts the pod volume kube-api-access (see
  bcceCommon.saToken.volume), so a caller must declare that volume in exactly the cases where
  this returns non-empty: bcce-is, bcce-ps and fsrest do, gated on their preflight variable.
*/ -}}
{{- define "bcceCommon.storagePreflightContainers" -}}
{{- $ctx := .ctx -}}
{{- $global := $ctx.Values.global | default dict -}}
{{- $storage := $global.storage | default dict -}}
{{- $preflight := $storage.preflight | default dict -}}
{{- $enabled := true -}}
{{- if and (not (kindIs "invalid" $preflight.enabled)) (ne ($preflight.enabled | toString) "") -}}
  {{- $enabled = $preflight.enabled -}}
{{- end -}}
{{- if $enabled -}}
{{- $failClosed := true -}}
{{- if and (not (kindIs "invalid" $preflight.failClosed)) (ne ($preflight.failClosed | toString) "") -}}
  {{- $failClosed = $preflight.failClosed -}}
{{- end -}}
{{- $retryInterval := $preflight.retryInterval | default 5 -}}
{{- $timeout := $preflight.timeout | default 60 -}}
{{- range $store := .stores }}
- name: storage-preflight-{{ $store.name }}
  image: {{ include "bcceCommon.helperUtilityImage" $ctx }}
  imagePullPolicy: {{ include "bcceCommon.helperUtilityPullPolicy" $ctx }}
  {{- /* BCCE-6323: `java -jar` is CORRECT HERE, and only because CHECK_TYPE=storage needs no
         JDBC driver. `java -jar` ignores -cp, so this form gets the helper jar and NOTHING
         ELSE. Any check that touches a database must go through the image ENTRYPOINT or call
         /app/bcce-helper-utility.sh explicitly -- that wrapper is what assembles the driver
         classpath from /app/drivers and the mounted supplement bundle. Copying this line into
         a database probe yields a container that cannot load a driver; it self-diagnoses at
         runtime (the AC-5 message says it was launched with `java -jar`), but do not rely on
         that. */}}
  command: ['java', '-jar', '/app/bcce-helper-utility.jar']
  env:
    - name: CHECK_TYPE
      value: "storage"
    - name: STORAGE_MODE
      value: {{ $store.mode | quote }}
    - name: PATHS
      value: {{ $store.path | quote }}
    {{- with $store.subdirs }}
    - name: REQUIRE_SUBDIRS
      value: {{ join "," . | quote }}
    - name: CREATE_MISSING
      value: {{ $store.createMissing | default false | quote }}
    {{- end }}
    {{- if and (eq $store.mode "pvc") $store.accessModes }}
    - name: EXPECTED_ACCESS_MODE
      value: {{ join "," $store.accessModes | quote }}
    {{- end }}
    {{- /* BCCE-6027 P2-T5: names the claim so the checker can ask the API what it actually
           GRANTS, rather than echoing back what was requested. Emitted only in pvc mode --
           in hostPath and emptyDir there is no claim, and CLAIM_NAMES is positionally
           aligned with PATHS, so a stray entry would misalign the pair. */ -}}
    {{- if and (eq $store.mode "pvc") $store.claimName }}
    - name: CLAIM_NAMES
      value: {{ $store.claimName | quote }}
    {{- end }}
    - name: FAIL_CLOSED
      value: {{ $failClosed | quote }}
    - name: RETRY_INTERVAL
      value: {{ $retryInterval | quote }}
    - name: TIMEOUT
      value: {{ $timeout | quote }}
  volumeMounts:
    - name: {{ $store.volumeName }}
      mountPath: {{ $store.path }}
    - name: init-tmp
      mountPath: /tmp
    {{- /* the API token KubeApi reads the claim with (pvc stores only, but mounted on
           every container so the pod spec does not depend on the storage mode). The caller MUST
           declare the kube-api-access volume whenever this helper returns non-empty. */}}
    {{- include "bcceCommon.saToken.volumeMount" $ctx | nindent 4 }}
  {{- with $preflight.resources }}
  resources:
    {{- toYaml . | nindent 4 }}
  {{- end }}
  {{- /*
    BCCE-6027 (P1-T19): hardening only, no identity. allowPrivilegeEscalation,
    capabilities and readOnlyRootFilesystem are container-ONLY fields -- a pod
    cannot express them and they are not inherited -- so every container carries
    them explicitly. Identity is deliberately absent: these pods are 1100/2000 and
    bcce-helper-utility is 1100:2000, so inheritance yields the right uid and
    restating it would only create a second place for the two to drift.

    BCCE-6375: the root filesystem is read-only. The checker writes only into the
    MOUNTED store; the JVM's own temp files go to /tmp, the pod's init-tmp emptyDir --
    every pod that includes this helper (is, ps, fsrest) declares it.
  */}}
  securityContext:
    allowPrivilegeEscalation: false
    capabilities:
      drop:
      - ALL
    readOnlyRootFilesystem: true
{{- end }}
{{- end -}}
{{- end -}}

{{- /*
  bcceCommon.ediSubdirs -- THE canonical set of sub-directories fsrest expects
  inside the shared EDI store. SIX names, and the count matters: the five
  FSREST_*DIR ConfigMap keys cover only five of them.

  IT LIVES IN bcce-common, NOT IN fsrest, FOR A CONCRETE REASON: bcce-is mounts the
  same EDI store and must require the same set, and fsrest ships `condition:
  fsrest.enabled`. A disabled subchart's templates are never loaded, so a
  `fsrest.*` define is simply ABSENT when fsrest is off and a bcce-is template
  calling it would fail to render. The library chart is the only place both
  consumers can read from in every configuration.

  CORRECTING A CLAIM THAT WAS IN THE TREE. fsrest/templates/deployment.yaml said of
  the deleted init-edi-dirs container that "the five FSREST_*DIR ConfigMap keys are
  derived from the same helper, so this set and those keys cannot drift apart."
  They were not derived from the same helper: init-edi-dirs carried the six names
  as literal strings in its `mkdir -p` while the ConfigMap keys came from five
  separate path helpers -- and they HAD already drifted. `retainjobs` is the drift:
  it is created, and no FSREST_*DIR key names it. Making this list the single
  source and asserting the five against it (fsrest/templates/configmap.yaml) turns
  the claim into a true one instead of restating it.

  Parameters: none (call as `.` for uniformity).
*/ -}}
{{- define "bcceCommon.ediSubdirs" -}}
- controlfiles
- datafiles
- guidelines
- jobs
- maps
- retainjobs
{{- end -}}
