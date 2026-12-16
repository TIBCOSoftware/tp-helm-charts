{{- /* --------------------------------------------------------------------
     Helper: mcp-stack.fullname
     -------------------------------------------------------------------- */}}
{{- /* Always release-scoped: global.fullnameOverride and global.nameOverride are intentionally ignored so (a) multiple gateways co-exist per DP without Helm ownership collisions and (b) this stays in lockstep with tp-mcp-gateway.serviceName under ALL inputs (PCP-20591). */}}
{{- define "mcp-stack.fullname" -}}
{{- printf "%s-mcp-stack" .Release.Name -}}
{{- end }}

{{- /* --------------------------------------------------------------------
     Helper: mcp-stack.labels
     -------------------------------------------------------------------- */}}
{{- define "mcp-stack.labels" -}}
app.kubernetes.io/name: {{ include "mcp-stack.fullname" . }}
helm.sh/chart: {{ .Chart.Name }}-{{ .Chart.Version }}
app.kubernetes.io/managed-by: {{ .Release.Service }}
{{- end }}

{{- /* --------------------------------------------------------------------
     Helper: mcp-stack.capabilityLabels

     >>> LOCAL TIBCO MODIFICATION — NOT PART OF THE UPSTREAM mcp-stack CHART <<<
     (vendored from github.com/IBM/mcp-context-forge). Added for PCP-19047.

     Why: the upstream `mcp-stack.labels` sets app.kubernetes.io/name to the
     release-scoped fullname (e.g. "<release>-mcp-stack"), which the CP
     capability lookup and tp-dp-monitor-agent do NOT recognise. The platform
     spec requires the gateway Service + pods to carry
     app.kubernetes.io/name = tp-mcp-gateway plus the platform.tibco.com/*
     identity labels — exactly what the LITE path emits via
     `tp-mcp-gateway.selectorLabels` in the PARENT chart
     (charts/tp-mcp-gateway/templates/_helpers.tpl).

     A subchart cannot `include` a parent-defined template, so the identical
     label set is re-declared here. dataplane-id / capability-instance-id read
     the shared .Values.global.cp.* (Helm propagates the parent global into
     subcharts — the same channel global.networkPolicy / global.otel already
     use), guarded so the subchart still renders if global is absent.

     This is a DROP-IN REPLACEMENT for `mcp-stack.labels` on the GATEWAY
     resources only: it re-emits helm.sh/chart + managed-by so nothing is lost
     and overrides app.kubernetes.io/name. Applied in service-mcp.yaml and
     deployment-mcpgateway.yaml (metadata + pod template); the new
     app.kubernetes.io/name value is matched by the ServiceMonitor selector in
     servicemonitor-mcpgateway.yaml.

     >>> KEEP IN SYNC with tp-mcp-gateway.selectorLabels in the parent chart. <<<
     One intentional difference from the parent helper: the dataplane-id /
     capability-instance-id reads below are wrapped in `{{ if and .Values.global
     .Values.global.cp }}` because the parent's global block is not guaranteed
     present in this subchart's value scope. That guard is deliberate subchart
     hardening, NOT drift — keep it when syncing label names/values from the parent.

     On every upstream re-sync of mcp-stack: do NOT drop this define and do NOT
     let the merge revert the "PCP-19047 LOCAL MOD" edits in service-mcp.yaml,
     deployment-mcpgateway.yaml, servicemonitor-mcpgateway.yaml and
     hpa-mcpgateway.yaml.
     Spec: https://tibco.atlassian.net/wiki/spaces/TCP/pages/396158725/Monitoring+and+k8s+metadata
     -------------------------------------------------------------------- */}}
{{- define "mcp-stack.capabilityLabels" -}}
app.kubernetes.io/name: tp-mcp-gateway
app.kubernetes.io/instance: {{ .Release.Name }}
app.kubernetes.io/part-of: "mcp-hub"
helm.sh/chart: {{ .Chart.Name }}-{{ .Chart.Version }}
{{- /* app.kubernetes.io/version is intentionally omitted: in this subchart .Chart.AppVersion
       is mcp-stack's (e.g. 1.0.0-RC-3), NOT the gateway's, so emitting it would mislabel the
       gateway with an unrelated version. Upstream mcp-stack.labels also omitted it, and it is
       not one of the Confluence-spec-required capability labels. */}}
app.kubernetes.io/managed-by: {{ .Release.Service }}
platform.tibco.com/workload-type: "capability-service"
{{- /* Always render a quoted string (never bare YAML null) — an unset value would
       otherwise produce `key:` with a null value, which the k8s API rejects for labels. */}}
{{- /* [PCP-20920] the guard must include the LEAF: `and .Values.global .Values.global.cp` alone
       still emits a bare null when cp exists but the leaf is absent (e.g. instanceId set,
       dataplaneId not) — exactly the case the comment above says must never happen. */}}
platform.tibco.com/dataplane-id: {{ if and .Values.global .Values.global.cp .Values.global.cp.dataplaneId }}{{ .Values.global.cp.dataplaneId | quote }}{{ else }}""{{ end }}
platform.tibco.com/capability-instance-id: {{ if and .Values.global .Values.global.cp .Values.global.cp.instanceId }}{{ .Values.global.cp.instanceId | quote }}{{ else }}""{{ end }}
{{- end }}

{{- /* --------------------------------------------------------------------
     Helper: mcp-stack.serviceAccountName

     Returns the ServiceAccount name to use.
     - serviceAccount.create=true : provided name, else the chart fullname
       (this branch is UNCHANGED from upstream).
     - serviceAccount.create=false: 3-tier resolution (PCP-20561) —
         (1) explicit .Values.serviceAccount.name if non-empty, else
         (2) the orchestrator-injected DP ServiceAccount
             (.Values.global.cp.resources.serviceaccount.serviceAccountName),
             else
         (3) "default".

     >>> LOCAL TIBCO MODIFICATION (PCP-20561) — NOT PART OF THE UPSTREAM
         mcp-stack CHART (vendored from github.com/IBM/mcp-context-forge). <<<

     Why: in full DP mode serviceAccount.create is false and upstream falls
     straight back to "default", silently DROPPING the orchestrator-injected
     per-DP ServiceAccount that the LITE path already honours via
     .Values.global.cp.resources.serviceaccount.serviceAccountName
     (see charts/tp-mcp-gateway/templates/lite-deployment.yaml:46-47 and the
     parent values.yaml cp block). Reusing that injected SA is what gives the
     gateway pods their intended DP identity/RBAC.

     CASING IS LOAD-BEARING: the path is lowercase `serviceaccount` then camel
     `serviceAccountName` — verified against the parent values.yaml and
     lite-deployment.yaml. The injected read is fully nil-safe (guarded at every
     level) because this subchart can be rendered standalone where global / global.cp
     is absent — same `if and .Values.global .Values.global.cp ...` hardening style
     already used by mcp-stack.capabilityLabels above for dataplane-id/instance-id.

     >>> KEEP IN SYNC (PCP-20561): on every upstream re-sync of mcp-stack do NOT
         let the merge revert the create=false 3-tier branch back to the bare
         `default "default" .Values.serviceAccount.name`, and do NOT drop the
         companion mcp-stack.useServiceAccount guard below. <<<
     -------------------------------------------------------------------- */}}
{{- define "mcp-stack.serviceAccountName" -}}
{{- if .Values.serviceAccount.create }}
{{- default (include "mcp-stack.fullname" .) .Values.serviceAccount.name }}
{{- else if .Values.serviceAccount.name }}
{{- .Values.serviceAccount.name }}
{{- else if and .Values.global .Values.global.cp .Values.global.cp.resources .Values.global.cp.resources.serviceaccount .Values.global.cp.resources.serviceaccount.serviceAccountName }}
{{- .Values.global.cp.resources.serviceaccount.serviceAccountName }}
{{- else }}
{{- "default" }}
{{- end }}
{{- end }}

{{- /* --------------------------------------------------------------------
     Helper: mcp-stack.useServiceAccount

     >>> LOCAL TIBCO MODIFICATION (PCP-20561) — NOT PART OF THE UPSTREAM
         mcp-stack CHART (vendored from github.com/IBM/mcp-context-forge). <<<

     Single source of truth for the "should a serviceAccountName be rendered?"
     guard. Returns the string "true" when ANY of the following is set, "" (empty)
     otherwise:
       - .Values.serviceAccount.create
       - .Values.serviceAccount.name
       - the SAME nil-safe orchestrator-injected SA term used by
         mcp-stack.serviceAccountName above.

     Consumers gate the field with `{{ if (include "mcp-stack.useServiceAccount" .) }}`.
     The injected read is nil-safe for standalone subchart renders, matching the
     guard style used by mcp-stack.serviceAccountName / mcp-stack.capabilityLabels.

     >>> KEEP IN SYNC (PCP-20561) with mcp-stack.serviceAccountName: the injected-SA
         term here MUST mirror tier (2) of that helper. <<<
     -------------------------------------------------------------------- */}}
{{- define "mcp-stack.useServiceAccount" -}}
{{- if .Values.serviceAccount.create -}}
true
{{- else if .Values.serviceAccount.name -}}
true
{{- else if and .Values.global .Values.global.cp .Values.global.cp.resources .Values.global.cp.resources.serviceaccount .Values.global.cp.resources.serviceaccount.serviceAccountName -}}
true
{{- end -}}
{{- end }}

{{- /* --------------------------------------------------------------------
     Helper: mcp-stack.postgresSecretName
     Returns the Secret name that the Postgres deployment should mount.
     If users set `postgres.existingSecret`, that name is used.
     Otherwise a release-scoped name is returned.
     -------------------------------------------------------------------- */}}
{{- define "mcp-stack.postgresSecretName" -}}
{{- if .Values.postgres.external.enabled }}
{{- .Values.postgres.external.existingSecret | default (printf "%s-postgres-external" (include "mcp-stack.fullname" .)) }}
{{- else if .Values.postgres.existingSecret }}
{{- .Values.postgres.existingSecret }}
{{- else }}
{{- printf "%s-postgres-secret" (include "mcp-stack.fullname" .) }}
{{- end }}
{{- end }}

{{- /* --------------------------------------------------------------------
     PCP-20620: external-PostgreSQL connection resolvers.

     When the gateway is provisioned through the MCP Hub with a CP DBCONFIG
     resource instance selected, the orchestrator decrypts that instance and
     injects its fields at `global.cp.resources.dbconfig.*`
     (dbHost / dbPort / dbName / dbUser / secretDbPassword) — the same path the
     tibco-developer-hub chart consumes. The Hub itself cannot forward the
     connection (the resource-instances API REDACTS the password on read), so
     the chart must read it from the injected global block.

     Precedence (DBCONFIG-first — intentional):
       orchestrator-injected `global.cp.resources.dbconfig.<key>`  (CP DBCONFIG
         selection — authoritative when present)
       → else explicit `postgres.external.<field>`
     `coalesce` returns the first non-empty value, so an injected DBCONFIG value
     WINS over the explicit `postgres.external.*`. This ordering is REQUIRED, not
     a convenience: the parent chart (tp-mcp-gateway/values.yaml) still ships a
     non-blank external DATABASE topology default (`mcpforgedb`), so if the explicit
     value were tried first a CP DBCONFIG selection could never override it (that was
     the original bug, which then applied to the HOST default too). NOTE
     (PCP-21192): the user/password CREDENTIAL defaults are now BLANK (formerly the
     guessable `postgres/postgres`); supply the credential via a CP DBCONFIG, an
     explicit `postgres.external.user`/`password`, or `postgres.external.existingSecret`.
     The external HOST default is now BLANK as well — it used to be the shared-CP
     `postgresql.tibco-ext.svc.cluster.local`, a Control-Plane in-cluster Service name
     that does not resolve from a Data Plane. Nothing here depends on it being
     non-blank; the DBCONFIG-first ordering above is retained for `database`.
     When no DBCONFIG is injected (plain `helm install`, or a manual external PG
     set via `postgres.external.*` / `existingSecret`) the explicit values are
     used unchanged. The lookup uses a DIRECT `dig` per field (NOT a
     toYaml/fromYaml round-trip) so the stored value is returned verbatim, with no
     extra YAML re-typing pass, and is nil-safe when `global.cp.resources.dbconfig`
     is absent or null.

     Numeric-looking values: the orchestrator injects each dbconfig field as the
     decrypted Go STRING via yaml.Marshal (tp-cp-orchestrator utils.AddKeyValueToYaml),
     and Go's YAML marshaller QUOTES a numeric-looking string — so e.g. an
     all-digit password arrives as `secretDbPassword: "12345678"` and Helm parses
     it as a string (no float coercion). Only a MANUAL `helm install` that sets
     `postgres.external.*` to an UNQUOTED number would hit Helm's float64 coercion;
     quote such values. NOTE: a fail-closed guard in secret-postgres.yaml rejects an
     incomplete DBCONFIG injection (host present but missing password/user/db) so a
     CP host can never be silently paired with a mismatched or (post-PCP-21192) blank
     shared-CP credential.
     -------------------------------------------------------------------- */}}
{{- /* Resolve the dbconfig map ONCE at the node level (dig to `dbconfig`, not into
       a leaf): `dict` default + `| default dict` make this nil-safe even when
       `global.cp.resources.dbconfig` is present-but-null (a leaf-level dig would
       descend into null and panic). `get` then reads the stored value verbatim —
       no YAML re-typing. */}}
{{- define "mcp-stack.externalPg.host" -}}
{{- $cfg := dig "cp" "resources" "dbconfig" dict (.Values.global | default dict) | default dict -}}
{{- coalesce (get $cfg "dbHost") .Values.postgres.external.host "" -}}
{{- end -}}

{{- define "mcp-stack.externalPg.port" -}}
{{- $cfg := dig "cp" "resources" "dbconfig" dict (.Values.global | default dict) | default dict -}}
{{- coalesce (get $cfg "dbPort") .Values.postgres.external.port "5432" | toString -}}
{{- end -}}

{{- define "mcp-stack.externalPg.database" -}}
{{- $cfg := dig "cp" "resources" "dbconfig" dict (.Values.global | default dict) | default dict -}}
{{- coalesce (get $cfg "dbName") .Values.postgres.external.database "" -}}
{{- end -}}

{{- define "mcp-stack.externalPg.user" -}}
{{- $cfg := dig "cp" "resources" "dbconfig" dict (.Values.global | default dict) | default dict -}}
{{- coalesce (get $cfg "dbUser") .Values.postgres.external.user "" -}}
{{- end -}}

{{- define "mcp-stack.externalPg.password" -}}
{{- $cfg := dig "cp" "resources" "dbconfig" dict (.Values.global | default dict) | default dict -}}
{{- coalesce (get $cfg "secretDbPassword") .Values.postgres.external.password "" -}}
{{- end -}}

{{- /* --------------------------------------------------------------------
     Helper: mcp-stack.databaseUrlEncode   (LOCAL TIBCO MOD — PCP-21191)
     Emits a POSIX-sh prelude that percent-encodes POSTGRES_USER/POSTGRES_PASSWORD
     and exports a well-formed DATABASE_URL at container start.

     WHY: Kubernetes $(VAR) env substitution is a literal textual replace and does
     NOT URL-encode. A PostgreSQL user/password containing URL-reserved characters
     (@ : / # ? ...) therefore corrupts the DSN (e.g. the '@' in a password splits
     the netloc early, breaking host/port parsing) and the gateway/migration cannot
     connect. This widened with the external customer-managed DB paths (PCP-20620 /
     PCP-21401), whose passwords are arbitrary.

     HOW: python3 is already present in the gateway/migration image (ubi-minimal).
     The encoder reads os.environ DIRECTLY (never shell / $(VAR) interpolation) so a
     password containing shell metacharacters ($, `, ', ", newline) is safe;
     safe="" percent-encodes every reserved char. User + password are encoded and an
     IPv6 host literal is bracketed. The db name is passed through RAW: SQLAlchemy 2.x
     make_url() decodes the userinfo but NOT the path, so encoding the db name would
     make it connect to a literal "%2F"-name; normal PG identifiers are URL-clean.
     SQLAlchemy (postgresql+psycopg) RFC-3986 percent-decodes the userinfo, so libpq
     receives the original raw credential.

     The [ -z "${DATABASE_URL:-}" ] guard preserves an operator-supplied override
     (mcpContextForge.config.DATABASE_URL delivered via envFrom). Fail-closed: a
     python error aborts container start rather than exporting an empty/bad URL.

     KEEP-IN-SYNC on upstream mcp-stack (github.com/IBM/mcp-context-forge) re-sync.
     -------------------------------------------------------------------- */}}
{{- define "mcp-stack.databaseUrlEncode" -}}
if [ -z "${DATABASE_URL:-}" ]; then
  DATABASE_URL="$(python3 -B -c 'import os, urllib.parse as _u; _e = lambda _k: _u.quote(os.environ.get(_k, ""), safe=""); _h = os.environ["POSTGRES_HOST"]; _h = ("[" + _h + "]") if (":" in _h and not _h.startswith("[")) else _h; print("postgresql+psycopg://%s:%s@%s:%s/%s" % (_u.quote(os.environ["POSTGRES_USER"], safe=""), _e("POSTGRES_PASSWORD"), _h, os.environ["POSTGRES_PORT"], os.environ["POSTGRES_DB"]))')" || { echo "FATAL: could not assemble DATABASE_URL (PCP-21191 encoder)" >&2; exit 1; }
  export DATABASE_URL
fi
{{- end -}}

{{- /* --------------------------------------------------------------------
     Helper: mcp-stack.redisUrlEncode   (LOCAL TIBCO MOD — PCP-21191)
     Re-exports REDIS_URL with a percent-encoded password for any auth path that
     assembles it from discrete $(VAR) placeholders — the bundled in-cluster Redis
     WITH auth (redis[s]://:$(REDIS_PASSWORD)@host:port/db) AND, since PCP-20474, the
     effective-external path (redis.external.* or an orchestrator-injected
     global.cp.resources.redisconfig), which shares the same $(VAR) no-encoding flaw
     as DATABASE_URL. Rendered ONLY on those branches by the caller; the
     existingSecret / external.url / no-auth paths keep their existing REDIS_URL env
     value (an external URL is already Hub-encoded — PCP-20560). Scheme
     ("redis" | "rediss") and the logical db index are passed in by the caller (db
     defaults to "0" for the bundled path — byte-identical to before). Reads
     os.environ; fail-closed. KEEP-IN-SYNC on upstream re-sync.
     -------------------------------------------------------------------- */}}
{{- define "mcp-stack.redisUrlEncode" -}}
{{- /* Only re-encode when REDIS_URL is still the chart's canonical UNENCODED value
       (i.e. exactly what the env template assembled from REDIS_PASSWORD/HOST/PORT/db). An
       operator override supplied via mcpContextForge.extraEnv would differ and is left
       untouched — mirroring the DATABASE_URL guard. Fail-closed: REDIS_PASSWORD required.
       The logical db index is passed by the caller (`.db`, default "0" for the bundled path so
       this line is byte-identical to before PCP-20474). */}}
_pcp_canon="{{ .scheme }}://:${REDIS_PASSWORD}@${REDIS_HOST}:${REDIS_PORT}/{{ .db | default "0" }}"
if [ "${REDIS_URL:-}" = "$_pcp_canon" ]; then
  REDIS_URL="$(python3 -B -c 'import os, urllib.parse as _u; print("{{ .scheme }}://:%s@%s:%s/{{ .db | default "0" }}" % (_u.quote(os.environ["REDIS_PASSWORD"], safe=""), os.environ["REDIS_HOST"], os.environ["REDIS_PORT"]))')" || { echo "FATAL: could not assemble REDIS_URL (PCP-21191 encoder)" >&2; exit 1; }
  export REDIS_URL
fi
{{- end -}}

{{- /* --------------------------------------------------------------------
     Helpers: mcp-stack.redisExternal* (PCP-20474)

     >>> LOCAL TIBCO MODIFICATION (PCP-20474) — NOT PART OF THE UPSTREAM
         mcp-stack CHART (vendored from github.com/IBM/mcp-context-forge). <<<

     Why: Redis is now a first-class Control Plane resource (resourceId
     'REDISCONFIG'). When an operator selects a Redis instance in the CP, the
     orchestrator injects the chosen instance at
     global.cp.resources.redisconfig.* — EXACTLY the same global.cp.resources.*
     channel the DBCONFIG injection (mcp-stack.externalPg.* above) and the
     serviceaccount injection already ride. Helm shares only global.* with this
     subchart, so the injected block lands here.

     These helpers BRIDGE that injected block onto the existing redis.external.*
     contract WITHOUT changing the shipped defaults. External activation is driven
     SOLELY by the Hub-set redis.external.enabled toggle (post-B1); the injected
     global.cp.resources.redisconfig.* values are consumed ONLY when that toggle is
     on, where they COALESCE-WIN over the plain redis.external.* host/port/db/password
     and surface the injected redisTls flag. When the block is ABSENT every
     helper falls back to the plain .Values.redis.external.* value, so the
     default render is byte-identical to before this change.

     Frozen field-key contract (lowercased resourceId 'redisconfig'):
       redisHost           -> redis.external.host (+ enabled=true)
       redisPort           -> redis.external.port
       redisDb             -> redis.external.db
       secretRedisPassword -> redis.external.password
       redisTls            -> redis.tls.enabled (+ rediss:// scheme)

     Every read uses the SAME `dig "cp" "resources" "redisconfig" dict (.Values.global
     | default dict) | default dict` node-level resolve as mcp-stack.externalPg.*
     (nil-safe even when global / global.cp.resources.redisconfig is absent or
     present-but-null), since this subchart can render standalone.

     >>> KEEP ON upstream mcp-stack re-sync. The injected-block term MUST mirror
         the global.cp.resources.* path used by the externalPg / serviceaccount
         helpers. <<<
     -------------------------------------------------------------------- */}}
{{- /* True ("true") when an orchestrator-injected redisconfig instance is present (redisHost set). */}}
{{- define "mcp-stack.redisConfigInjected" -}}
{{- $cfg := dig "cp" "resources" "redisconfig" dict (.Values.global | default dict) | default dict -}}
{{- if get $cfg "redisHost" -}}true{{- end -}}
{{- end }}

{{- /* "true" when external Redis is in play. Activation is driven SOLELY by the
       Hub-set redis.external.enabled toggle — NOT by the mere presence of an
       orchestrator-injected redisconfig instance. This mirrors the proven-safe
       Postgres pattern (mcp-stack.externalPg gates on postgres.external.enabled,
       and the injected dbconfig is only a coalesce value-source): a REDISCONFIG
       resource instance may exist on the DP while the user still chose built-in
       Redis, and its presence must NOT silently override that choice. The injected
       global.cp.resources.redisconfig.* values remain COALESCE sources only (see
       redisExternalHost/Port/Db/Password/Tls), consumed once this toggle is on.
       Keep this toggle-driven to prevent an injection-presence regression. */}}
{{- define "mcp-stack.redisExternalEnabled" -}}
{{- if .Values.redis.external.enabled -}}true{{- end -}}
{{- end }}

{{- /* Effective external host: injected redisHost wins, else the chart value. */}}
{{- define "mcp-stack.redisExternalHost" -}}
{{- $cfg := dig "cp" "resources" "redisconfig" dict (.Values.global | default dict) | default dict -}}
{{- coalesce (get $cfg "redisHost") .Values.redis.external.host "" -}}
{{- end }}

{{- /* Effective external port: injected redisPort wins, else the chart value. */}}
{{- define "mcp-stack.redisExternalPort" -}}
{{- $cfg := dig "cp" "resources" "redisconfig" dict (.Values.global | default dict) | default dict -}}
{{- coalesce (get $cfg "redisPort") .Values.redis.external.port "6379" | toString -}}
{{- end }}

{{- /* Effective external db: injected redisDb wins (incl. an explicit 0), else the chart value.
       `coalesce` would drop an injected 0/"0", so dig-then-explicit-presence is used; an injected
       redisDb of 0 / "0" is intentionally honoured. */}}
{{- define "mcp-stack.redisExternalDb" -}}
{{- $cfg := dig "cp" "resources" "redisconfig" dict (.Values.global | default dict) | default dict -}}
{{- $db := get $cfg "redisDb" -}}
{{- /* `get` returns "" for an absent key (not nil), so treat both invalid AND empty-string as
       "not injected" and fall back to .Values.redis.external.db. An injected 0 / "0" is still a
       non-empty value, so it is honoured. */}}
{{- if or (kindIs "invalid" $db) (eq (toString $db) "") -}}{{- .Values.redis.external.db -}}{{- else -}}{{- $db -}}{{- end -}}
{{- end }}

{{- /* Effective external password: injected secretRedisPassword wins, else the chart value. */}}
{{- define "mcp-stack.redisExternalPassword" -}}
{{- $cfg := dig "cp" "resources" "redisconfig" dict (.Values.global | default dict) | default dict -}}
{{- coalesce (get $cfg "secretRedisPassword") .Values.redis.external.password "" | default "" -}}
{{- end }}

{{- /* "true" when client TLS should be on: explicit redis.tls.enabled OR injected redisTls.
       PCP-20474: the orchestrator emits redisTls as a STRING ('true'/'false', default 'false'),
       and a non-empty string is truthy in Go templates — so the string 'false' would force TLS on.
       Compare to the literal 'true' via toString, which makes BOTH a genuine boolean true and the
       string 'true' match while the string 'false' correctly yields redis:// / no REDIS_SSL.
       The injected redisTls term is gated on mcp-stack.redisExternalEnabled (the Hub-set
       redis.external.enabled toggle) — NOT the mere presence of an injected redisconfig — so it
       applies ONLY when external Redis is actually in play. This mirrors the B1 activation fix:
       otherwise a built-in render (redis.external.enabled=false) that happens to carry an injected
       redisconfig with redisTls='true' would flip the BUNDLED REDIS_URL to rediss:// + REDIS_SSL
       against the plaintext bundled Redis and crash. The explicit redis.tls.enabled term is kept
       intact so an operator can still request client TLS directly. */}}
{{- define "mcp-stack.redisExternalTls" -}}
{{- $cfg := dig "cp" "resources" "redisconfig" dict (.Values.global | default dict) | default dict -}}
{{- if or .Values.redis.tls.enabled (and (eq (include "mcp-stack.redisExternalEnabled" .) "true") (eq (toString (get $cfg "redisTls")) "true")) -}}true{{- end -}}
{{- end }}

{{- /* "true" when the new external-redis Secret (password) should render:
       external is effectively enabled, no existingSecret was supplied, and a password is present. */}}
{{- define "mcp-stack.renderExternalRedisSecret" -}}
{{- if and (eq (include "mcp-stack.redisExternalEnabled" .) "true") (not .Values.redis.external.existingSecret) (include "mcp-stack.redisExternalPassword" .) -}}true{{- end -}}
{{- end }}

{{- /* Name of the chart-generated external-redis Secret (mirrors <fullname>-postgres-external). */}}
{{- define "mcp-stack.redisExternalSecretName" -}}
{{- printf "%s-redis-external" (include "mcp-stack.fullname" .) -}}
{{- end }}

{{- /* "true" when the BUNDLED in-cluster Redis (deployment/service/secret/pvc/configmap) should
       render: redis.enabled AND external is NOT in play. Since redisExternalEnabled is driven
       SOLELY by the redis.external.enabled toggle (post-B1), this is equivalent to the legacy
       `and redis.enabled (not redis.external.enabled)` gate — a mere orchestrator-injected
       redisconfig instance does NOT suppress the bundled Redis. Consumers call this helper instead
       of the inline `and ...` so the gate is defined once. */}}
{{- define "mcp-stack.bundledRedisEnabled" -}}
{{- if and .Values.redis.enabled (not (eq (include "mcp-stack.redisExternalEnabled" .) "true")) -}}true{{- end -}}
{{- end }}

{{- /* --------------------------------------------------------------------
     Helper: mcp-stack.redisSecretName
     Returns the Secret name for Redis authentication.
     If users set `redis.auth.existingSecret`, that name is used.
     Otherwise a release-scoped name is returned.
     -------------------------------------------------------------------- */}}
{{- define "mcp-stack.redisSecretName" -}}
{{- /* LOCAL TIBCO MOD (PCP-27135): the option read once, through mcp-stack.redisAuthOperatorSecret */}}
{{- $op := include "mcp-stack.redisAuthOperatorSecret" . }}
{{- if $op }}
{{- $op }}
{{- else }}
{{- printf "%s-redis-secret" (include "mcp-stack.fullname" .) }}
{{- end }}
{{- end }}

{{- /* --------------------------------------------------------------------
     Helper: mcp-stack.redisAuthEffectivePassword
     LOCAL TIBCO MOD (PCP-25210). The effective bundled-Redis auth password,
     factored out so templates/secret-redis.yaml (the Secret itself) and the
     checksum/redis-secret annotation on deployment-redis.yaml /
     deployment-mcpgateway.yaml compute it IDENTICALLY -- so a password change
     rolls both Deployments in the same helm upgrade, rather than one of them
     restarting on its own, unboundedly later, with a stale value.

     Precedence: an explicit .Values.redis.auth.password always wins; else
     reuse whatever is already in the live Secret (lookup); else mint a fresh
     randAlphaNum 32.

     Each `include` call re-executes this template. Under a live helm
     upgrade, `lookup` converges every caller on the SAME existing Secret
     value, so all call sites agree byte-for-byte.
     LOCAL TIBCO MOD (PCP-27159): on a FIRST install there is no Secret to
     find, and each call used to mint its own value: the Secret stored one
     password and the two checksum annotations hashed two others, so the
     first upgrade (lookup now finding the stored one) changed both pod
     templates and replaced the Redis pod and the gateway's, with nothing
     changed. The minted value is now kept on the root context under
     mcpStackRedisMintedPassword (as mcp-stack.keyGuard keeps
     mcpStackGatewayKeys), so every caller in the render gets the same one.
     -------------------------------------------------------------------- */}}
{{- define "mcp-stack.redisAuthEffectivePassword" -}}
{{- $secretName := include "mcp-stack.redisSecretName" . | trim -}}
{{- $pwKey := .Values.redis.auth.passwordKey | default "REDIS_PASSWORD" -}}
{{- $existing := lookup "v1" "Secret" .Release.Namespace $secretName -}}
{{- $prevPw := "" -}}
{{- if and $existing $existing.data (index $existing.data $pwKey) -}}
{{- $prevPw = index $existing.data $pwKey | b64dec -}}
{{- end -}}
{{- $effectivePw := include "mcp-stack.redisAuthSuppliedPassword" . -}}
{{- if not $effectivePw }}{{- $effectivePw = $prevPw }}{{- end -}}
{{- /* PCP-25210 review (fcastill): only mint when THIS chart owns the Secret. With
       existingSecret set, the operator owns it -- a lookup miss under a client-side render
       must NOT mint, or the checksum below mints fresh every sync and both Deployments
       restart on every GitOps reconciliation, exactly what existingSecret is documented to
       avoid. An unresolved lookup then yields a stable empty checksum instead; a live
       upgrade still sees lookup find the operator's real value. */}}
{{- /* LOCAL TIBCO MOD (PCP-27135): a render that cannot see the cluster never reaches this mint: the
       key guard runs right before it (mcp-stack.redisAuthGenerates names the same condition), so it
       refuses first whichever template calls this helper, secret-redis.yaml or a Deployment's
       checksum annotation. */}}
{{- if and (not $effectivePw) (not (include "mcp-stack.redisAuthOperatorSecret" .)) }}{{- include "mcp-stack.keyGuard" . }}
{{- if not (hasKey . "mcpStackRedisMintedPassword") }}{{- $_ := set . "mcpStackRedisMintedPassword" (randAlphaNum 32) }}{{- end }}
{{- $effectivePw = get . "mcpStackRedisMintedPassword" }}{{- end -}}
{{- $effectivePw -}}
{{- end }}

{{- /* --------------------------------------------------------------------
     Helper: mcp-stack.redisTlsSecretName

     LOCAL TIBCO MOD (PCP-20275): single source of truth for the bundled
     Redis server-TLS cert Secret name. EVERY consumer (the secret-redis-tls.yaml
     generator, the Redis Deployment cert mount + probes, the gateway CA mount,
     the redis-exporter + redis-commander CA mounts) references THIS helper —
     genSelfSignedCert is called exactly ONCE (in templates/secret-redis-tls.yaml).
     If serverTls.existingSecret is set, that operator/cert-manager-owned name wins.
     Keep on upstream mcp-stack (github.com/IBM/mcp-context-forge) re-sync.
     -------------------------------------------------------------------- */}}
{{- define "mcp-stack.redisTlsSecretName" -}}
{{- /* LOCAL TIBCO MOD (PCP-27135): the option read once, through mcp-stack.redisTlsOperatorSecret */}}
{{- $op := include "mcp-stack.redisTlsOperatorSecret" . }}
{{- if $op }}
{{- $op }}
{{- else }}
{{- printf "%s-redis-tls" (include "mcp-stack.fullname" .) }}
{{- end }}
{{- end }}

{{- /* --------------------------------------------------------------------
     Helper: mcp-stack.redisTlsAltNames

     LOCAL TIBCO MOD (PCP-20275): DNS SANs for the self-signed Redis server
     cert, derived from the SAME <fullname>-redis Service the gateway dials
     (deployment-mcpgateway.yaml REDIS_HOST default). The bare short name MUST
     be first so it is also used as the cert CommonName. Returns a JSON/Go-style
     string list consumable via `fromJsonArray`. AC-6 asserts the dialed host
     (<fullname>-redis) is present.
     Keep on upstream mcp-stack re-sync.
     -------------------------------------------------------------------- */}}
{{- define "mcp-stack.redisTlsAltNames" -}}
{{- $svc := printf "%s-redis" (include "mcp-stack.fullname" .) -}}
{{- $ns := .Release.Namespace -}}
{{- $names := list
      $svc
      (printf "%s.%s" $svc $ns)
      (printf "%s.%s.svc" $svc $ns)
      (printf "%s.%s.svc.cluster.local" $svc $ns)
      "localhost" -}}
{{- $names | toJson -}}
{{- end }}

{{- /* --------------------------------------------------------------------
     Helper: mcp-stack.bundledRedisServerTls

     LOCAL TIBCO MOD (PCP-20275): single source of truth for the "bundled
     in-cluster Redis serves TLS" predicate. Returns the string "true" or
     "false" (templates can't return a real bool from `include`). Every
     consumer template was duplicating this same `and ...` expression; they
     now call `eq (include "mcp-stack.bundledRedisServerTls" .) "true"` so the
     gate is defined ONCE. The condition is: serverTls is on, the bundled Redis is
     enabled, and neither an external nor an overridden host target is in play.
     LOCAL TIBCO MOD (PCP-20474): also require NOT external
     (mcp-stack.redisExternalEnabled != "true", i.e. the redis.external.enabled
     toggle is off) so an external-Redis render can never leave bundledServerTls
     true and leak the bundled self-signed CA mount onto the EXTERNAL target. Note
     this keys off the redis.external.enabled toggle, NOT the mere presence of an
     injected redisconfig instance (post-B1 injection presence alone does not make
     Redis external). (The deployment fail-fast also rejects serverTls + external
     Redis, so this is belt-and-suspenders.)
     Keep on upstream mcp-stack (github.com/IBM/mcp-context-forge) re-sync.
     -------------------------------------------------------------------- */}}
{{- define "mcp-stack.bundledRedisServerTls" -}}
{{- if and .Values.redis.serverTls.enabled .Values.redis.enabled (not .Values.mcpContextForge.env.redis.host) (not (eq (include "mcp-stack.redisExternalEnabled" .) "true")) -}}true{{- else -}}false{{- end -}}
{{- end -}}

{{- /* --------------------------------------------------------------------
     Helper: mcp-stack.pgadminSecretName
     Returns the Secret name for PgAdmin credentials.
     -------------------------------------------------------------------- */}}
{{- define "mcp-stack.pgadminSecretName" -}}
{{- if .Values.pgadmin.existingSecret }}
{{- .Values.pgadmin.existingSecret }}
{{- else }}
{{- printf "%s-pgadmin" (include "mcp-stack.fullname" .) }}
{{- end }}
{{- end }}

{{- /* --------------------------------------------------------------------
     Helper: mcp-stack.storageClassName

     >>> LOCAL TIBCO MODIFICATION (PCP-20593) — NOT PART OF THE UPSTREAM
         mcp-stack CHART (vendored from github.com/IBM/mcp-context-forge). <<<

     Single source of truth for resolving the storageClassName a PVC should
     request. Call with a dict carrying the per-component override and the root
     context, e.g.:
         {{ include "mcp-stack.storageClassName"
              (dict "local" .Values.postgres.persistence.storageClassName "ctx" $) }}

     Precedence (matches the platform "bind the DP-injected storage class unless
     the component explicitly overrides it" rule):
       (1) the passed `local` value, if non-empty -> use it
           (preserves any per-component persistence.storageClassName override);
       (2) else the orchestrator-injected
           global.cp.resources.storage.storageClassName, if present AND non-empty;
       (3) else output NOTHING — the caller then omits the storageClassName key
           entirely so the PVC binds the cluster's default StorageClass.

     "-" SENTINEL (PCP-20593): the platform uses "-" to mean "force NO dynamic
     provisioning" — i.e. emit `storageClassName: ""` (empty quoted string) so the
     PVC binds a class-less, statically-provisioned PV rather than a default
     StorageClass. A bare `storageClassName: -` is INVALID YAML-for-k8s and Helm
     rejects the render, so when the EFFECTIVE value (after precedence above)
     resolves to "-" this helper returns the two-character literal `""`, which the
     callers emit verbatim as `storageClassName: ""`. This mirrors
     tibco-developer-hub's `common.storage.class` exactly (and langfuse/_storage.tpl,
     on-premises-third-party postgresql, tp-cp-prometheus, tp-cp-alertmanager).
     Note the deliberate semantic split: empty/unset => OMIT the key (cluster
     DEFAULT StorageClass); "-" => EMIT `storageClassName: ""` (no provisioning).
     Callers keep their `{{ if $sc }}storageClassName: {{ $sc }}{{ end }}` form
     unchanged — `""` is a non-empty $sc so the key still renders for the sentinel,
     while a truly empty $sc still omits it.

     CASING / PATH IS LOAD-BEARING: lowercase `resources.storage`, camel
     `storageClassName` — verified against tibco-developer-hub's
     `common.storage.class` and the parent cp block. The global read guards the
     FULL chain (global -> cp -> resources -> storage) so this subchart still
     renders standalone where global / global.cp is absent (a shallow 2-level
     guard would nil-pointer panic on the deeper .resources.storage reads) — same
     depth as common.storage.class in
     charts/tibco-developer-hub/templates/_helpers.tpl, NOT the 2-level guard used
     by mcp-stack.capabilityLabels (whose reads only go one level past global.cp).

     >>> KEEP IN SYNC (PCP-20593): on every upstream re-sync of mcp-stack do NOT
         drop this define, and keep the global path consistent with the parent cp
         block / tibco-developer-hub common.storage.class. <<<
     -------------------------------------------------------------------- */}}
{{- define "mcp-stack.storageClassName" -}}
{{- $local := .local -}}
{{- $ctx := .ctx -}}
{{- $effective := "" -}}
{{- if $local -}}
{{- $effective = $local -}}
{{- else if and $ctx.Values.global $ctx.Values.global.cp $ctx.Values.global.cp.resources $ctx.Values.global.cp.resources.storage $ctx.Values.global.cp.resources.storage.storageClassName -}}
{{- $effective = $ctx.Values.global.cp.resources.storage.storageClassName -}}
{{- end -}}
{{- $effective = trimAll " " (toString $effective) -}}
{{- if eq $effective "-" -}}
{{- printf "%s" "\"\"" -}}
{{- else -}}
{{- $effective -}}
{{- end -}}
{{- end -}}

{{- /* --------------------------------------------------------------------
     Helper: mcp-stack.fluentbit.enabled   (PCP-22768)
     Nil-safe walk of .Values.global.tibco.logging.fluentbit.enabled — returns
     the string "true" ONLY when every nesting level exists and `enabled` is
     truthy, else the empty string. The defensive per-level guard mirrors the
     platform per-service fluentbit gate (tibco-cp-ai-agent) so a --reuse-values
     upgrade that drops the nested block cannot error with a nil-map lookup.
     KEEP IN SYNC with the source chart (tp-mcp-gateway/charts/mcp-stack).
     -------------------------------------------------------------------- */}}
{{- define "mcp-stack.fluentbit.enabled" -}}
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

{{- /*
LOCAL TIBCO MOD (PCP-28208): fluent-bit is a container in the gateway pod, so it shares the loopback the gateway
trusts as the tp-mcp-gateway-proxy sidecar. Its OTel output host and port render raw into the [OUTPUT] section,
so a host carrying a line break adds a config line, and a loopback host while the proxy fronts the pod points
fluent-bit at the gateway itself. Fail on whitespace in the host, a port that is not an integer 1-65535, and a
loopback host while the proxy fronts the pod. Called with (dict "otel" <global.tibco.logging.fluentbit.otel>
"proxyFronts" <bool>). KEEP IN SYNC with tp-mcp-gateway.fluentbit.assertOutput in the parent chart's
templates/_helpers.tpl: a sub-chart cannot include a parent helper, and lite mode does not load this sub-chart,
so each chart keeps its own copy. Keep on upstream re-sync.
*/ -}}
{{- define "mcp-stack.fluentbit.assertOutput" -}}
{{- $otel := .otel | default dict -}}
{{- $host := toString (get $otel "host") -}}
{{- $port := toString (get $otel "port") -}}
{{- if not (regexMatch "^[^\\s]+$" $host) -}}
{{-   fail (printf "global.tibco.logging.fluentbit.otel.host must be one host name or address with no whitespace or line break, got %q" $host) -}}
{{- end -}}
{{- if or (not (regexMatch "^[0-9]{1,5}$" $port)) (lt (atoi $port) 1) (gt (atoi $port) 65535) -}}
{{-   fail (printf "global.tibco.logging.fluentbit.otel.port must be an integer 1-65535, got %q" $port) -}}
{{- end -}}
{{- /* Loopback, best effort (review round 1): brackets dropped and lower-cased, then the names glibc maps to
       loopback (localhost, localhost.localdomain, ip6-localhost, ip6-loopback) and any *.localhost name (RFC 6761;
       systemd-resolved and c-ares resolve it to loopback), an IPv6 zone suffix (%lo) dropped first, any 127.* name or address (also
       refuses 127.0.0.1.nip.io-style names), a bare 0 and 0.0.0.0, and IPv6 literals of all zeros with an optional
       final 1 (::, ::1, 0:0:0:0:0:0:0:1) or an IPv4-mapped loopback (::ffff:127.0.0.1, ::ffff:7f00:1). Separately
       (review round 4), EVERY integer, hex or leading-zero IPv4 spelling inet_aton accepts is refused whatever its
       value (2130706433 and 0x7f000001 and 0177.0.0.1 are loopback, but so would 167772165 = 10.0.0.5 be refused):
       the chart does not decode them, so it cannot tell, and says so in its own message. A DNS name that RESOLVES
       to loopback (a wildcard-DNS service, an /etc/hosts alias) cannot be seen at render time. */ -}}
{{- $lh := regexReplaceAll "%.*$" (lower (trimSuffix "]" (trimPrefix "[" $host))) "" -}}
{{- $loop4 := regexMatch "^((.+\\.)?localhost(\\.localdomain)?\\.?|ip6-localhost|ip6-loopback|127\\..*|0|0\\.0\\.0\\.0)$" $lh -}}
{{- $odd4 := regexMatch "^(0x[0-9a-fx.]*|[0-9]+|0[0-7]*(\\.[0-9]+){1,3})$" $lh -}}
{{- $loop6 := and (contains ":" $lh) (regexMatch "^([0:]*1?|[0:]*:ffff:(127\\..*|7f[0-9a-f]{0,2}:.*))$" $lh) -}}
{{- if and .proxyFronts (or $loop4 $loop6) -}}
{{-   fail (printf "global.tibco.logging.fluentbit.otel.host %q is a loopback address, which the gateway trusts as the tp-mcp-gateway-proxy sidecar while the proxy or discovery fronts the pod. Point it at the Data Plane log collector." $host) -}}
{{- end -}}
{{- if and .proxyFronts $odd4 -}}
{{-   fail (printf "global.tibco.logging.fluentbit.otel.host %q is an integer, hex or leading-zero IPv4 spelling, which the chart refuses whatever its value while the proxy or discovery fronts the pod: it does not decode it, so it cannot rule out loopback, which the gateway trusts as the tp-mcp-gateway-proxy sidecar. Write the address in dotted decimal (such as 10.0.0.5) or use a host name." $host) -}}
{{- end -}}
{{- end }}

{{- /* --------------------------------------------------------------------
     Helper: helpers.renderProbe
     Renders a readiness or liveness probe from a shorthand values block.
     Supports "http", "tcp", and "exec".
     -------------------------------------------------------------------- */}}
{{- define "helpers.renderProbe" -}}
{{- $p := .probe -}}
{{- if eq $p.type "http" }}
httpGet:
  path: {{ $p.path }}
  port: {{ $p.port }}
  {{- if $p.scheme }}scheme: {{ $p.scheme }}{{ end }}
{{- else if eq $p.type "tcp" }}
tcpSocket:
  port: {{ $p.port }}
{{- else if eq $p.type "exec" }}
exec:
  command: {{ toYaml $p.command | nindent 4 }}
{{- end }}
initialDelaySeconds: {{ $p.initialDelaySeconds | default 0 }}
periodSeconds:       {{ $p.periodSeconds       | default 10 }}
timeoutSeconds:      {{ $p.timeoutSeconds      | default 1 }}
successThreshold:    {{ $p.successThreshold    | default 1 }}
failureThreshold:    {{ $p.failureThreshold    | default 3 }}
{{- end }}

{{- /* --------------------------------------------------------------------
     Helpers: mcp-stack.image.registry / mcp-stack.image.repository
     (PCP-23125, HARDENED by PCP-23208)
     Container-registry indirection. Originally copied from
     charts/tp-dp-infra-mcp-server/templates/_helpers.tpl:57-69 and adapted ONLY in
     name — the house pattern shared by every DP-installed capability chart
     (bwprovisioner:83-90, tp-dp-apim:82-89, tp-dp-discovery-service:55-62,
     dp-bw-adapter:84-91, o11y-service:104-111, ...).

     >>> THE OLD INSTRUCTION HERE IS WITHDRAWN (PCP-23208). This banner used to read
         "They are ZERO-LOGIC on purpose ... Do not add a branch, a short-circuit or a
         nil-safe traversal here", on the grounds that nil-safety comes from DECLARING
         global.cp.containerRegistry in THIS chart's values.yaml as well as the
         parent's. Do NOT cite that sentence to reject a nil-safe traversal. Declaring
         the key covers an ABSENT key, and it is what makes the ct standalone render
         nil-safe, but it does NOT cover a key delivered PRESENT-AND-NULL. That shape is
         reachable here: THIS chart's values.yaml:62-65 re-declares the same global and
         Helm propagates a sub-chart global back UP into the parent, so a key an
         operator deleted is re-materialised as null — and a declared-but-null leaf
         renders a NON-EMPTY PLACEHOLDER, not "": the no-value form from a bare
         traversal, the nil form once toString has touched it, which the sibling chart
         records at its _helpers.tpl:126-128. Either way it survives every emptiness
         test downstream and travels into the composed reference. The two
         defines below therefore carry the parenthesised nil-safe traversal plus a
         default and a trimAll of "/". Do not revert them to the bare chain. <<<

     THIS IS THE SIBLING'S OWN HARDENING, NOT A LOCAL INVENTION. The identical change
     landed in charts/tp-dp-infra-mcp-server under PCP-21918, reaching main as PR
     #10490 — diff against #10490, NOT against that ticket's own cited #10367/#10368,
     which went to feature/PCP-9150 and never merged to main. So tp-mcp-gateway and
     tp-dp-infra-mcp-server are now the two HARDENED copies of the house pattern, and
     the siblings listed above are still unhardened. That divergence is intentional and
     PCP-23128 owns closing it; do not "re-align" this pair backwards to restore
     byte-identity with the unhardened copies.

     HOW THEY ARE USED. Call sites compose the EFFECTIVE repository
     <registry>/<repository>/<bare-name> and pass it to "mcp-stack.image"
     (PCP-23214) as the `repository` key of the image block, so tag and digest
     still travel through that ONE helper:

         $img := merge (dict "repository" <composed>) .Values.redis.image
         image: include "mcp-stack.image" $img | quote

     Assembling the `image:` string at the call site instead would silently drop
     the digest — it would still render, still lint and still deploy, back on a
     mutable reference, with nothing reporting it. There is exactly ONE
     image-reference path in this chart and this is not a second one.
     `merge` is destination-wins and MUTATES its first argument, hence the fresh
     `dict` as destination: .Values.* is never the destination and so is never
     mutated into the next render in the same pass.

     THE LEADING SLASH WAS A DEFECT, NOT "the expected shape" (PCP-23208). Every
     in-scope image name in values.yaml is a BARE NAME, and the call sites join the
     three parts with an UNCONDITIONAL "/", so with no registry url injected this used
     to emit

         /tibco-platform-docker-prod/mcp-context-forge:TAG

     and this banner used to call that "the expected shape, not a defect" on the grounds
     that the sibling charts emitted it too. That was WRONG, and the wrongness is at the
     kubelet rather than in the YAML: a reference whose first path segment is empty is
     not a parseable OCI reference at all, so the container never reaches a pull
     attempt. It is rejected as InvalidImageName — a TERMINAL pod state with no back-off
     and no retry — rather than the visible, self-healing ImagePullBackOff that a
     parseable reference pointing somewhere wrong produces. Three separate caller-side
     workarounds were written to compensate for it (PCP-24482, PCP-25326, and the
     Hub-rendered install command) before the chart itself was fixed. The empty segments
     are now compacted away in "mcp-stack.image" below, so an absent or empty url, an
     absent or empty repository, or both, degrade to a SHORTER reference instead of a
     malformed one.

     WHAT THE COMPACTION DELIBERATELY DOES NOT DO: it does not invent a registry. With
     no url injected the reference becomes tibco-platform-docker-prod/<name>:TAG, which
     is parseable and resolves to Docker Hub — wrong, but visibly and retryably wrong.
     The one profile that can never receive an injected url supplies its own default
     instead; see the parent chart's values-standalone.yaml. A render-time `fail` on an
     empty url was considered and REJECTED: ct lint renders the parent chart, and THIS
     sub-chart standalone, with their own defaults and no globals at all, so an
     unconditional fail reds the required lint-test check. tp-dp-infra-mcp-server walked
     the same ground and recorded the same rejection at its _helpers.tpl:108-130.

     There is NO global.tibco arm. Every DP chart reads global.cp exclusively; the
     one cp-then-tibco chain in the repo (mcp-hub-webserver/_helpers.tpl) governs
     the PULL SECRET only, and that chart's url/repository helpers read
     global.tibco exclusively because it is a CONTROL-PLANE chart. tp-mcp-gateway
     is Data-Plane-installed, so global.cp is the only correct arm. Pinned by
     dev/mcp-gateway-render-tests/container-registry-assert.sh [3]/[4].

     STYLE MODEL is the fluentbit.enabled twin (this file :599-620 and
     charts/tp-mcp-gateway/templates/_helpers.tpl:181-202) — the only pre-existing
     twin pair that is byte-identical modulo the name prefix. The storageClassName
     twin is NOT: it uses a different comment delimiter on each side, and its
     closing `end` action carries the right-trim marker here but not in the parent
     (a full-define diff reports 16c16). That divergence is historical, not
     meaningful; do not reproduce it here and do not "fix" it there.

     BANNER HYGIENE: keep template delimiters out of this comment. A stray
     comment-close sequence inside a Go-template comment ends it early, and every
     line after it is then parsed as live template actions. The same rule applies
     INSIDE the defines, for a SECOND reason (PCP-23208): image-digest-assert.sh (G)
     extracts a define body by counting `end` actions on the RAW line BEFORE it strips
     comments, so a comment that QUOTES an end action truncates the extraction, leaves
     the drift check comparing two lines of prose, and still reports "identical" over
     real drift. Keep the PCP-23208 comment inside "mcp-stack.image" on ONE line and
     free of template delimiters, and re-run image-digest-assert.sh --self-test if you
     ever reflow it.

     >>> KEEP IN SYNC (PCP-23125): the two defines below are BYTE-IDENTICAL apart
         from the name prefix with tp-mcp-gateway.image.registry /
         tp-mcp-gateway.image.repository in
         charts/tp-mcp-gateway/templates/_helpers.tpl. A subchart-defined template
         is NOT callable from the parent (see the note at
         charts/tp-mcp-gateway/templates/_helpers.tpl:111-133), so the pair is
         duplicated on purpose — same discipline as the storageClassName and
         fluentbit.enabled twins. <<<

     >>> LOCAL TIBCO MODIFICATION (PCP-23125): re-add on every upstream re-vendor
         of mcp-stack. <<<
     -------------------------------------------------------------------- */}}
{{- define "mcp-stack.image.registry" }}
  {{- (((.Values.global).cp).containerRegistry).url | default "" | trimAll "/" }}
{{- end -}}

{{- define "mcp-stack.image.repository" -}}
  {{- (((.Values.global).cp).containerRegistry).repository | default "" | trimAll "/" }}
{{- end -}}

{{- /* --------------------------------------------------------------------
     Helper: mcp-stack.image.bareRepository   (PCP-23125)
     FAIL-FAST guard on the one input the two zero-logic helpers above cannot
     validate for themselves. Takes an image repository value as its dot and
     echoes it back UNCHANGED — unless it ALREADY carries a registry host, in
     which case the render is aborted with an actionable message.

     THE DEFECT IT CATCHES. Every routed call site prepends the composed prefix
     blindly, so a value that is still fully qualified renders

       /tibco-platform-docker-prod/csgprdusw2reposaas.jfrog.io/tibco-platform-docker-dev/tp-mcp-gateway:TAG

     which lints clean, renders clean, and fails only at pull time on a customer
     Data Plane. Two entirely ordinary actions produce it: a hand override
     (--set mcp-stack.redis.image.repository=<a qualified ref> copied from a
     pre-PCP-23125 values file, or from a runbook) and — silently, with nothing
     typed at all — `helm upgrade --reuse-values` from any release older than
     PCP-23125, which replays the old qualified value over this chart's new bare
     default. That second case reaches the two sidecar `dig` chains in
     templates/deployment-mcpgateway.yaml as well, whose BARE `| default`
     fallbacks only cover the key being ABSENT, not present-and-stale. Aborting
     the render is the only outcome that surfaces it.

     WHY A FAIL AND NOT A SHORT-CIRCUIT. Detecting the host and skipping the
     prefix would make the chart quietly honour a PER-IMAGE registry: a second,
     undocumented precedence rule underneath the global one, so two Data Planes
     with the same global.cp.containerRegistry could pull from different
     registries with nothing in the rendered YAML explaining why. The house
     pattern has exactly ONE input; this keeps it that way and says so out loud
     instead. Same idiom, and the same reasoning, as the render-time `fail`s in
     the parent chart's templates/mode-validate.yaml and dialhome-validate.yaml,
     and as the malformed-digest / bare-repository `fail`s in mcp-stack.image below.

     TWO REJECTIONS, NOT ONE — and the second one is PCP-23127. The original rule
     was Docker's own: a reference's first path segment is a REGISTRY only when a
     second segment follows it AND it carries a '.' or a ':' or is exactly
     `localhost`; otherwise it is part of the NAME. That rule is still applied
     first, because a host is a distinct operator mistake and deserves its own
     message — but on its own it is BLIND to a plain namespaced value like
     `minio/minio`, which is exactly the legacy default PCP-23127 replaced with
     the mirrored `common-minio`. A `helm upgrade --reuse-values` from any
     pre-PCP-23127 release replays it with nothing typed at all, and the routed
     call site then composes

       /tibco-platform-docker-prod/minio/minio:RELEASE.2025-09-07T16-13-09Z-cpuv1

     — a DOUBLE-PREFIXED reference that renders, lints and deploys clean and
     fails only at pull time on a customer Data Plane, which is the same defect
     the host rule exists to stop, arriving through the one shape it let past.
     So a multi-segment value is now rejected whether or not its head looks like
     a host: the resolver composes <registry>/<repository>/<bare name> and the
     TIBCO mirror flattens every upstream namespace into a single name, so a
     legitimate routed value NEVER has a '/' in it.
     image-provenance-assert.sh:222-224 already classifies an injected path
     segment as the `extra-segments` defect; this refuses to render it in the
     first place.

     WHAT THIS DELIBERATELY DOES NOT REACH. The third-party images this sub-chart
     keeps on their public registries (mcpFastTimeServer on ghcr.io, inspector on
     ghcr.io, the monitoring and testing stacks) are out of scope — PCP-23128
     owns them — and none of them is routed through this helper at all, so the
     wider rule cannot fire on them. container-registry-assert.sh [6] renders
     fast-time-server on ghcr.io and must stay green; that is the standing proof.

     >>> CONSEQUENCE FOR THE GUARDS (PCP-23127): `library/redis` — a host-free
         namespaced name — used to be the mutation vector that kept classify()'s
         `extra-segments` rule reachable (container-registry-assert.sh [G]
         guard_silent, and image-provenance-assert.sh (E)). It now ABORTS the
         render like any other multi-segment value, so those controls have to be
         re-vectored onto something this helper never sees — e.g. a
         global.cp.containerRegistry.repository that itself carries a path
         segment. A negative control that quietly starts asserting a helm failure
         instead of the shape rule is worse than no control at all. <<<

     Pinned by dev/mcp-gateway-render-tests/container-registry-assert.sh [G].

     >>> DIVERGED ON PURPOSE, AND THE DIVERGENCE IS LOCKED (PCP-23127): this twin
         is no longer byte-identical to tp-mcp-gateway.image.bareRepository in
         charts/tp-mcp-gateway/templates/_helpers.tpl. Only the sub-chart routes
         an image whose legacy default was namespaced (minio/minio), and no
         parent-chart value ever carried a namespace, so the PARENT KEEPS THE
         NARROWER HOST-ONLY RULE deliberately — do NOT "align" it. A namespaced
         name that still renders through the parent is the one live vector that
         keeps classify()'s `extra-segments` rule reachable from a real render
         rather than only from an oracle, and the guards now assert exactly that:
         container-registry-assert.sh [G] g-namespaced renders
         lite.image.repository=library/tp-mcp-gateway and REQUIRES it to succeed,
         while the same section requires mcp-stack.redis.image.repository=
         library/redis to abort here. Widening the parent turns the first of those
         red. Everything ELSE about the pair is still KEEP IN SYNC (PCP-23125): a
         subchart-defined template is not callable from the parent, so the
         duplication stays deliberate. <<<

     >>> LOCAL TIBCO MODIFICATION (PCP-23125, extended by PCP-23127): re-add on
         every upstream re-vendor of mcp-stack. <<<
     -------------------------------------------------------------------- */}}
{{- define "mcp-stack.image.bareRepository" -}}
{{- $repo := . | default "" | toString -}}
{{- $segments := splitList "/" $repo -}}
{{- $head := first $segments -}}
{{- if and (gt (len $segments) 1) (or (contains "." $head) (contains ":" $head) (eq $head "localhost")) -}}
{{- fail (printf "mcp-stack.image.bareRepository: the image repository %q already carries a registry host (%q). This chart composes <global.cp.containerRegistry.url>/<global.cp.containerRegistry.repository>/<bare name>, so that host would be prefixed a SECOND time and the pod would ask for a repository no registry can serve. Set this value to the bare name %q and point global.cp.containerRegistry.url / .repository at the registry instead. If you did not set it by hand: a helm upgrade --reuse-values from a release older than PCP-23125 replays the old fully-qualified value, so re-set the key explicitly or upgrade without --reuse-values." $repo $head (last $segments)) -}}
{{- end -}}
{{- if gt (len $segments) 1 -}}
{{- fail (printf "mcp-stack.image.bareRepository: the image repository %q carries more than one path segment. This chart composes <global.cp.containerRegistry.url>/<global.cp.containerRegistry.repository>/<bare name>, and the TIBCO mirror flattens every upstream namespace into a SINGLE name, so this would be prefixed into a repository no registry can serve — one that renders, lints and deploys clean and fails only at pull time. Set this value to the bare MIRRORED name and point global.cp.containerRegistry.url / .repository at the registry instead; the mapping lives in .github/workflows/retag-third-party-image.yaml IMAGE_MAP (minio/minio -> common-minio, redis -> common-redis-official, postgres -> common-postgres), so do NOT simply drop the namespace — the upstream name %q is not necessarily the mirrored one. If you did not set it by hand: a helm upgrade --reuse-values from a release older than PCP-23127 replays the old namespaced value (minio/minio), so re-set the key explicitly or upgrade without --reuse-values." $repo (last $segments)) -}}
{{- end -}}
{{- $repo -}}
{{- end -}}

{{- /* --------------------------------------------------------------------
     Helper: mcp-stack.image   (PCP-23089)
     Compose a container image reference from a `{repository, tag, digest}`
     value block. Takes the IMAGE BLOCK ITSELF, not the chart context:

         {{ include "mcp-stack.image" .Values.mcpContextForge.image }}

     Four cases, following the upstream Helm convention (cert-manager,
     ingress-nginx):

       tag + digest  ->  repo:1.20.0@sha256:091e...   the shipped shape
       tag only      ->  repo:1.20.0                  today's shape, and what
                                                      a chart whose digest is
                                                      still unset renders
       digest only   ->  repo@sha256:091e...
       neither       ->  render-time failure

     The digest is what actually selects the content; the tag rides along so
     the version stays visible in `kubectl get pod -o wide`, dashboards and
     support tickets. A runtime given both resolves by the digest and ignores
     the tag, so carrying the tag costs nothing at pull time.

     The last case fails rather than rendering a bare repository, which the
     runtime would resolve as `:latest` — a silent floating pull into a
     customer Data Plane. A malformed digest fails here too, rather than at
     pull time on the DP.

     KEEP IN SYNC with "tp-mcp-gateway.image" in the PARENT chart. Two copies
     and not one: this sub-chart is also installed standalone (see
     dev/mcp-gateway-render-tests section F), and a disabled sub-chart's
     templates are not loaded into the parent's render — the same reason
     deployment-mcpgateway.yaml and lite-deployment.yaml already carry paired
     logic.
     -------------------------------------------------------------------- */}}
{{- define "mcp-stack.image" -}}
{{- /* PCP-23208: compact away EMPTY path segments so an absent or empty registry url or repository cannot render a leading or doubled slash, which the kubelet rejects as InvalidImageName -- a permanently non-converging pod rather than a retryable pull back-off. Keep this line and this comment BYTE-IDENTICAL in both helper copies. */ -}}
{{- $raw := .repository | default "" | toString -}}
{{- if hasSuffix "/" $raw -}}
{{- fail (printf "mcp-stack.image: the image NAME is empty (composed repository %q) — compacting it away would silently select the repository path as the image, so refusing to render. Set the image repository value to a bare image name." $raw) -}}
{{- end -}}
{{- $repo := splitList "/" $raw | compact | join "/" -}}
{{- /* NEITHER `default` nor `toString` alone is render-neutral, and the order matters:
       `.tag | default "" | toString` turns a legitimate `tag: 0` or `tag: false` into ""
       (Go treats both as empty), while `toString` first turns an ABSENT key into the
       string "<nil>". Guard the nil case explicitly, then stringify — verified to match
       the pre-helper `{{ .tag }}` output for 0, false, 1.20, "", absent and a plain
       string. An unquoted YAML `tag: 1.20` is a float64, and printf "%s" on one emits
       the Go error verb `%!s(float64=1.2)`, which is why the stringify is needed at all. */ -}}
{{- $tag := "" -}}{{- if not (kindIs "invalid" .tag) -}}{{- $tag = toString .tag -}}{{- end -}}
{{- $digest := "" -}}{{- if not (kindIs "invalid" .digest) -}}{{- $digest = toString .digest -}}{{- end -}}
{{- if and $digest (not (regexMatch "^sha256:[0-9a-f]{64}$" $digest)) -}}
{{- fail (printf "mcp-stack.image: %s has a malformed digest %q — expected sha256: followed by 64 lowercase hex characters" $repo $digest) -}}
{{- end -}}
{{- /* LOCAL TIBCO MOD (PCP-23215) — re-apply on upstream mcp-stack re-vendor.
       `repo:tag@sha256:…` is the CANONICAL OCI form, so a digest placed in the TAG composes a
       genuinely digest-pinned reference. Without this check that is a silent bypass of every
       digest rule above it: postgres.image.digests can be absent, mcp-stack.postgres.assertImageKeys
       sees no `digest` key and stays quiet, and the manifest still ships a pinned container —
       measured, it produced one manifest with a PINNED :17 backup Job beside an UNPINNED :18 main
       container. Worse on the two-major upgrade path, where a tag of `18@sha256:<pg18>` sends the
       backup Job (which must run PG17 binaries against a PG17 data directory) to PG18 bytes,
       because the runtime obeys the digest and ignores the tag.
       Enforced HERE rather than in values.schema.json deliberately: a schema `pattern` fires
       unconditionally and would abort the whole render over a stray tag belonging to a DISABLED
       database, breaking the "dead config must not fail the render" doctrine that
       container-registry-assert.sh:918-931 already fixed once. Every call site that composes a
       postgres image is inside the enable gate, so this check inherits that scoping for free.
       Gated on a non-empty $tag so the digest-only branch below keeps working.
       Pinned by bundled-image-digest-assert.sh. KEEP THIS BYTE-IDENTICAL TO ITS TWIN —
       image-digest-assert.sh (G) byte-compares the two copies, and it normalises helper NAMES
       but not prose, so the wording here must match the other copy exactly. */ -}}
{{- if and $tag (not (regexMatch "^[A-Za-z0-9_][A-Za-z0-9._-]{0,127}$" $tag)) -}}
{{- fail (printf "mcp-stack.image: %s has a malformed tag %q — an OCI tag is one character of [A-Za-z0-9_] followed by up to 127 of [A-Za-z0-9._-], so it cannot carry a digest or a registry path. To pin content, put the digest in this image block's own digest key where the chart declares one, beside the tag of that digest's own build or an empty tag (digest-only): a digest beside the tag this chart ships for a different build is refused. Most blocks take a singular `digest`; the bundled PostgreSQL takes the per-major map `postgres.image.digests` because it renders at two majors. Not every image block supports one" $repo $tag) -}}
{{- end -}}
{{- /* LOCAL TIBCO MOD (PCP-28528) — re-apply on upstream mcp-stack re-vendor, together with the sub-chart's
       templates/_image-pins-fallback.tpl.
       A TAG AND A DIGEST FROM DIFFERENT BUILDS. Helm merges values key by key, so an override that sets only
       <x>.image.tag keeps this chart's DEFAULT <x>.image.digest, and the runtime, which resolves by the digest,
       runs the default build under the new tag. The helper cannot see which keys were defaulted (and Helm hides
       values.yaml from .Files), so it compares the effective pair to the pair this chart SHIPS: the generated
       "tp-mcp-gateway.imagePins" define (templates/_image-pins.tpl, written by dev/gen-mcp-gateway-image-pins.sh
       from values.yaml, held equal to it by check-mcp-version-sync.sh CHECK 10). Only when BOTH a tag and a
       digest are set:
         R1  the digest equals ANY shipped first-party digest, beside a tag that is not that pin's tag: the digest
             was inherited. Drop it and render tag-only, the build the caller named. Keyed by DIGEST, so a renamed
             or mirrored repository is caught too.
         R2  the tag equals the tag this chart ships for THIS image (keyed by `base $repo`), beside a digest that
             is not the shipped one: a foreign build under this chart's tag. Refuse, naming the remedy.
       Anything else renders as before: an image with no pin (third-party, or a standalone mcp-stack whose
       fallback define is `{}`), tag-only, digest-only (`tag: ""`), or a matching pair.
       KEEP THIS BYTE-IDENTICAL TO ITS TWIN — image-digest-assert.sh (G) byte-compares the two copies. */ -}}
{{- $pins := fromYaml (include "tp-mcp-gateway.imagePins" dict) -}}
{{- if and $tag $digest -}}
{{- range $pinName, $p := $pins -}}
{{- if and (eq $digest (toString $p.digest)) (ne $tag (toString $p.tag)) -}}{{- $digest = "" -}}{{- end -}}
{{- end -}}
{{- end -}}
{{- $pin := get $pins (base $repo) -}}
{{- if and $pin $tag $digest (eq $tag (toString $pin.tag)) (ne $digest (toString $pin.digest)) -}}
{{- $tagRemedy := "set .tag to the build that digest belongs to, or to \"\" to run digest-only (still pinned)" -}}
{{- if not $pin.digestOnly -}}{{- $tagRemedy = "set .tag to the build that digest belongs to (this image requires a tag, so it cannot run digest-only)" -}}{{- end -}}
{{- fail (printf "mcp-stack.image: %s has tag %q with digest %s, but this chart ships tag %q as digest %s, so the digest belongs to a different build (a stored value replayed from an older release, or a mirror's digest beside this chart's tag). Refusing to render a reference that names two builds. Make the pair ONE build at the tp-mcp-gateway chart values %s, preferring a remedy that keeps the image pinned: (1) %s; (2) or set .digest to %s, the build this tag ships; (3) only as a last resort, set .digest to \"\" (the tag then runs UNPINNED)" $repo $tag $digest $tag (toString $pin.digest) (join ", " $pin.keys) $tagRemedy (toString $pin.digest)) -}}
{{- end -}}
{{- if and $tag $digest -}}{{- printf "%s:%s@%s" $repo $tag $digest -}}
{{- else if $tag -}}{{- printf "%s:%s" $repo $tag -}}
{{- else if $digest -}}{{- printf "%s@%s" $repo $digest -}}
{{- else -}}
{{- fail (printf "mcp-stack.image: %s has neither .tag nor .digest — refusing to render a bare repository, which the runtime resolves as :latest" $repo) -}}
{{- end -}}
{{- end -}}

{{- /* --------------------------------------------------------------------
     Helper: mcp-stack.postgres.digestFor   (PCP-23215)
     Resolve the content digest for ONE major of the bundled PostgreSQL image:

         {{ include "mcp-stack.postgres.digestFor" (dict "ctx" . "major" "18") }}

     Returns "" when postgres.image.digests is empty or absent — the shipped
     default, and the reason adding the key moved no render: mcp-stack.image
     treats an empty digest as the tag-only case.

     WHY A MAP AND NOT A `digest`. Every other image block in this chart is one
     block rendered into ONE container at ONE tag, so a single digest names the
     exact bytes of a thing that has one version. postgres.image is not: the
     SAME block is rendered at FIVE build sites and TWO majors — :17 on the
     three postgres-restore-* init containers, which must run PostgreSQL 17
     binaries against the pre-upgrade PG17 data directory, and :18 on the main
     container and the postgres-migration-check Job (see the two-major note at
     the top of deployment-postgres.yaml). A runtime handed a tag AND a digest
     resolves by the DIGEST and ignores the tag, so ONE digest across those
     sites would run one major's binaries under the other major's tag — the
     cross-contamination this whole helper exists to make unrepresentable.
     Keying by major is what makes the pin expressible at all; the singular
     postgres.image.digest stays refused (mcp-stack.postgres.assertImageKeys).

     AND WHY PIN AT ALL, when the tag comes from the TIBCO mirror: because a
     mirror tag is NOT immutable. .github/workflows/retag-third-party-image.yaml
     rewrites `common-postgres:17` in place on every dispatch, so :17 names
     whatever was retagged last. That is a smaller window than Docker Hub's
     (which republishes on every patch release), not a closed one — the digest
     is the only reference here that cannot move under a deployed release.

     THE KEY IS THE TAG THE SITE RENDERS. postgres.image.tag deliberately stays
     a bare MAJOR and the two override sites pin the literal majors "17"/"18",
     so in practice the keys are majors. Helm parses values through JSON, whose
     object keys are always strings, so `digests: {17: …}` in a values file and
     `--set …digests.17=…` both arrive here as the STRING "17" (measured on
     helm 3.19 and 4.0; the exact invocations are in values.yaml).

     ALL-OR-NOTHING, PER RENDER. Once the map is non-empty, every major THIS
     render actually builds must be in it or the render fails naming the one
     that is missing. A half-pinned manifest is the worst outcome on offer: it
     reads as pinned, one container still resolves a mutable tag, and nothing
     between `helm template` and the running pod reports the difference. An
     empty map is honest about being un-pinned; a partial map is not.

     CALL IT ONLY WHERE THE CONTAINER ACTUALLY RENDERS, under the SAME condition
     as the manifest that consumes the result — which is why the three postgres
     templates hoist that condition into a named boolean and share it between
     the lookup and the gate. Asking a plain, non-upgrading install for a :18
     digest (it builds no :18 container) or asking the shipped parent surface
     for any digest at all (postgres.enabled=false + external.enabled=true — the
     bundled database is never deployed) would fail a render over config that
     drives nothing. DEAD CONFIG MUST NOT FAIL THE RENDER: the same doctrine
     container-registry-assert.sh:918-931 already fixed once for
     postgres.image.repository. Pinned from the other side by
     bundled-image-digest-assert.sh (E).

     THE FORMAT IS CHECKED HERE AND NOT IN values.schema.json, and deliberately
     with no `pattern` on the schema node: schema validation is unconditional,
     so a pattern would reject a malformed digest even on the surface where the
     bundled database is switched off — the same dead-config failure again, and
     the one `helm upgrade --reuse-values` walks into by replaying an old map.
     Checking on USE keeps the failure exactly where the bytes matter. A
     malformed value would also be caught by mcp-stack.image; it is caught here
     first so the message can name WHICH entry of the map is wrong.

     >>> LOCAL TIBCO MOD (PCP-23215) — re-apply on upstream mcp-stack
         re-vendor. <<<
     -------------------------------------------------------------------- */}}
{{- define "mcp-stack.postgres.digestFor" -}}
{{- $ctx := .ctx -}}
{{- $major := .major | toString -}}
{{- /* Nil-safe read, same idiom as mcp-stack.image: an ABSENT map is the default, not an error. */ -}}
{{- $digests := ((($ctx.Values).postgres).image).digests -}}
{{- if kindIs "invalid" $digests -}}{{- $digests = dict -}}{{- end -}}
{{- if not (kindIs "map" $digests) -}}
{{- fail (printf "mcp-stack: postgres.image.digests must be a MAP keyed by PostgreSQL major (found %s: %s). A single scalar is exactly the shape this chart cannot honour — the bundled postgres image renders at :17 on the three postgres-restore-* init containers and at :18 on the main container and the postgres-migration-check Job. Write it as digests: {\"17\": sha256:<64 hex>, \"18\": sha256:<64 hex>}, or leave it empty to render tag-only." (kindOf $digests) (toJson $digests)) -}}
{{- end -}}
{{- if gt (len $digests) 0 -}}
{{- $d := "" -}}{{- if not (kindIs "invalid" (index $digests $major)) -}}{{- $d = toString (index $digests $major) -}}{{- end -}}
{{- if not $d -}}
{{- fail (printf "mcp-stack: postgres.image.digests is set but carries no entry for major %q, which THIS render builds (the map has: %s). Pinning the bundled PostgreSQL is ALL-OR-NOTHING per render: the same image block renders at :17 on the three postgres-restore-* init containers, which must run PostgreSQL 17 binaries against the pre-upgrade data directory, and at :18 on the main container and the postgres-migration-check Job. A partly-pinned manifest reads as pinned while one container still resolves a mutable tag, and nothing between `helm template` and the running pod reports the difference. Add the missing entry — --set mcp-stack.postgres.image.digests.%s=sha256:<64 hex>, unquoted key — using the digest of that major IN THE TIBCO MIRROR (a re-push re-serialises the manifest, so the mirror's digest is not necessarily Docker Hub's), or clear the whole map to go back to tag-only. If you did not set this by hand, `helm upgrade --reuse-values` replays the map from an older release." $major (keys $digests | sortAlpha | join ", ") $major) -}}
{{- end -}}
{{- if not (regexMatch "^sha256:[0-9a-f]{64}$" $d) -}}
{{- fail (printf "mcp-stack: postgres.image.digests entry %q is malformed (%q) — expected sha256: followed by 64 lowercase hex characters. Read it from the TIBCO mirror, e.g. `docker buildx imagetools inspect <registry>/<repository>/common-postgres:%s`. The entry is validated HERE, at the site that renders it, rather than by a values.schema.json pattern: the bundled database is off on the shipped parent surface, and an unconditional pattern would fail the whole gateway render for a database that is never deployed." $major $d $major) -}}
{{- end -}}
{{- $d -}}
{{- end -}}
{{- end -}}

{{- /* --------------------------------------------------------------------
     Helper: mcp-stack.postgres.assertImageKeys   (PCP-23215)
     Abort the render when the SINGULAR postgres.image.digest is set, and point
     at the per-major postgres.image.digests map instead. Emits NOTHING when it
     is not set, so it is safe to include anywhere the bundled database renders:

         {{ include "mcp-stack.postgres.assertImageKeys" . }}

     WHY THE SINGULAR KEY IS STILL REFUSED. It is the shape every other image
     block in this chart uses, so it is the shape an operator reaches for first
     — and it is the one shape that cannot be honoured here: ONE value applied
     to a block that renders at TWO majors pins :17 and :18 to the same bytes,
     and the runtime obeys the digest and ignores the tag. Silently ignoring the
     key would be worse than refusing it (the operator believes the database is
     pinned and it is not), and honouring it would be worse still. The map that
     mcp-stack.postgres.digestFor reads is the supported way to say this.

     WHY THE TEMPLATE LAYER. A values.schema.json rejection evaporates under
     --skip-schema-validation, a supported escape hatch and exactly the
     invocation an operator reaches for when a schema is in the way. The
     template guard holds there; bundled-image-digest-assert.sh (F) measures it.

     WHY IT TAKES THE CHART CONTEXT and reads .Values.postgres.image itself,
     rather than taking an image block the way mcp-stack.image does: every build
     site passes an `omit … "digest" "digests"` copy, and a guard handed one of
     those could never fire. Reading the source of truth removes that trap from
     the call sites entirely. The `kindIs "invalid"` read is the same nil-safe
     idiom as mcp-stack.image above — postgres.image declares no `digest` key at
     all (values.yaml, values.schema.json), and an ABSENT key must not error.

     WHERE TO INCLUDE IT: INSIDE the existing
     `if or .Values.postgres.enabled .Values.postgres.upgrade.enabled` gates,
     never at a file's top level, for the dead-config reason spelled out under
     mcp-stack.postgres.digestFor above. Pinned by
     bundled-image-digest-assert.sh (E).

     NOT A REDIS RULE. redis.image.digest is DECLARED, validated by the
     sub-chart schema and honoured by deployment-redis.yaml — one container at
     one tag makes a single digest meaningful there. Do not generalise this
     guard, and do not "harmonise" redis onto a map it has no second major for.

     Deliberately a define of its own and NOT folded into mcp-stack.image:
     that helper is byte-compared against its parent twin tp-mcp-gateway.image
     by image-digest-assert.sh (G), and the parent chart renders no bundled
     postgres. Not added to the parent _helpers.tpl for the same reason.

     Pinned by dev/mcp-gateway-render-tests/bundled-image-digest-assert.sh
     (D) / (F) / (G).

     >>> LOCAL TIBCO MOD (PCP-23215) — re-apply on upstream mcp-stack
         re-vendor. <<<
     -------------------------------------------------------------------- */}}
{{- define "mcp-stack.postgres.assertImageKeys" -}}
{{- /* UNKNOWN KEYS FIRST (PCP-23215). redis.image is closed by additionalProperties:false in
       values.schema.json, but postgres.image is deliberately left OPEN so a stray key belonging to
       a DISABLED database cannot abort the render (the dead-config doctrine). That leaves a hole
       the schema closes for redis and nothing closed for postgres: a MISSPELLED plural key.
       Measured before this check — `--set-string mcp-stack.postgres.image.digets.17=sha256:…`
       rendered `common-postgres:17`, exit 0, un-pinned, with the operator believing otherwise.
       That is the ticket's own failure class one keystroke earlier, and now that `digests` is the
       ONLY supported way to pin the bundled database it is the likeliest way to hit it.
       Checked HERE rather than in the schema for exactly the reason postgres.image stays open:
       this define is included only inside the enable gates, so it inherits that scoping and a
       typo for a database nobody deploys stays inert. Keep this list in step with the
       postgres.image properties in values.schema.json. */ -}}
{{- $known := list "repository" "tag" "pullPolicy" "digest" "digests" -}}
{{- range $k, $v := (.Values.postgres.image | default dict) -}}
{{- if not (has $k $known) -}}
{{- fail (printf "mcp-stack: postgres.image.%s is not a recognised key (known: %s). Nothing reads it, so it would configure nothing while looking like it configured something — most often this is a misspelling of `digests`, the per-major map that is the only supported way to content-pin the bundled PostgreSQL. Correct the key, or remove it. If you did not set it by hand, `helm upgrade --reuse-values` replays it from an older release." $k (join ", " $known)) -}}
{{- end -}}
{{- end -}}
{{- $digest := "" -}}{{- if not (kindIs "invalid" (.Values.postgres.image).digest) -}}{{- $digest = toString (.Values.postgres.image).digest -}}{{- end -}}
{{- if $digest -}}
{{- fail (printf "mcp-stack: postgres.image.digest is not supported — this SINGULAR key cannot serve the bundled database; use the per-major map postgres.image.digests instead and unset this one (found %q). ONE digest cannot serve this image block: it renders at :17 on the three postgres-restore-* init containers, which must run PostgreSQL 17 binaries against the pre-upgrade data directory, and at :18 on the main container and the postgres-migration-check Job. A runtime handed a tag AND a digest resolves by the DIGEST and ignores the tag, so a single value would run one major's binaries under the other major's tag at every site it was not meant for. Move it into the map (keys are unquoted; the map is all-or-nothing, so every major this render builds must be present): --set mcp-stack.postgres.image.digests.17=sha256:<64 hex> --set mcp-stack.postgres.image.digests.18=sha256:<64 hex> --set mcp-stack.postgres.image.digest=. redis.image.digest — one container, one tag — is a singular key and is unaffected. If you did not set this by hand, `helm upgrade --reuse-values` replays it from an older release: re-set it empty, or upgrade without --reuse-values." $digest) -}}
{{- end -}}
{{- end -}}

{{/* --------------------------------------------------------------------
     Helper: mcp-stack.postgres.backupWindowOpen

     ONE name for "the pre-upgrade pg_dump Job actually renders". FIVE
     sites have to agree about that and, before PCP-23832, each spelled
     the condition out by hand:

       * job-postgres-backup.yaml:16          ($rendersBackupJob)
       * networkpolicy-postgres-upgrade.yaml  (the postgres hook NP)
       * networkpolicy-postgres-upgrade.yaml  (the minio hook NP)
       * deployment-postgres.yaml             (the minio.enabled fail-fast)
       * deployment-postgres.yaml             (the allowUpgradeJobs fail-fast)

     They had already drifted, and the drift was in the JOB's favour. The
     postgres hook NP required `.Values.postgres.enabled` and the Job's own
     gate did not — and the NP was the one that was RIGHT. The database
     Deployment renders under `$rendersDeployment`, which is
     `postgres.enabled AND (not external.enabled)` and says nothing about
     `upgrade.enabled` (deployment-postgres.yaml:50). So on
     `postgres.enabled=false` + `upgrade.enabled=true` + external off —
     measured on origin/main — the backup Job rendered while NO PostgreSQL
     pod existed at all: the Job blocks on `pg_isready` against a database
     that is never deployed, and the pre-upgrade hook HANGS until Helm's
     timeout. Unifying on the NP's stricter condition is therefore the fix,
     and it CLOSES the window in that combination rather than opening it.
     The drift cannot come back without editing this define.

     EMITS "true" OR NOTHING — never the string "false". Every non-empty
     string is truthy in Helm, so a "false" here would silently make all
     five consumers unconditionally open. Consume it as
     `if (include "mcp-stack.postgres.backupWindowOpen" .)`.

     The window is open when ALL of:
       * the database is NOT external. An external PostgreSQL is not this
         chart's to dump: the chart neither owns its lifecycle nor is
         guaranteed the credentials, the network path or the disk to write
         a dump anywhere useful. This is the explicit decision PCP-23832
         AC2 asked for, and because `postgres.external.enabled=true` is the
         SHIPPED PARENT DEFAULT for full mode it is the common case, not a
         corner — so it is also stated out loud in the
         -postgres-upgrade-status ConfigMap rather than left as silence;
       * a bundled PostgreSQL is actually deployed by this release —
         `postgres.enabled`, which together with the external check above
         is character for character `$rendersDeployment`
         (deployment-postgres.yaml:50), the gate the database manifest
         itself renders under. Without it the Job waits on a `pg_isready`
         against a database that does not exist: an upgrade hook that hangs
         by construction. Keep these two in step with `$rendersDeployment`
         — NOT with the wider `or postgres.enabled postgres.upgrade.enabled`
         that appears a few lines below it in the same file, which scopes
         the IMAGE-reference locals and is a different question;
       * AND one of the two windows is open:
           - the ONE-SHOT PG17 -> PG18 engine-major window (unchanged, and
             still self-disarming via `backupCompleted`); or
           - the GENERAL window, new in PCP-23832:
             `postgres.backup.preUpgrade.enabled`.

     THE GENERAL WINDOW DEFAULTS TO FALSE, deliberately. PCP-23832 AC2 asks
     for the backup to be "made general" by relaxing the `targetVersion ==
     "18"` pin; it does NOT follow that every Data Plane should start
     running a `pg_dump` on every `helm upgrade`. Defaulting it true would
     put an unbounded dump of a customer database into the pre-upgrade hook
     path of every routine chart bump — where a slow dump is not a slow
     backup but a STALLED UPGRADE — and would do so on Data Planes whose
     MinIO sizing nobody has reviewed. Opt-in keeps the decision with the
     operator who knows the database, and keeps the default render (and
     every incumbent assertion fixture) byte-identical.

     `((.Values.postgres.backup).preUpgrade).enabled` is parenthesised for
     nil-safety on purpose: `helm upgrade --reuse-values` replays the
     PREVIOUS release's coalesced values, which for any release cut before
     this key existed carry no `postgres.backup` map at all. Written as a
     plain dotted path that render dies with "nil pointer evaluating
     interface {}.preUpgrade" — turning a new opt-in key into a hard abort
     of the entire gateway render on every upgrade from an older chart.

     >>> LOCAL TIBCO MOD (PCP-23832) — re-apply on upstream mcp-stack
         re-vendor. <<<
     Pinned from the other side by
     dev/mcp-gateway-render-tests/postgres-backup-gate-coherence-assert.sh.
     -------------------------------------------------------------------- */}}
{{- define "mcp-stack.postgres.backupWindowOpen" -}}
{{- if not .Values.postgres.external.enabled -}}
{{- if .Values.postgres.enabled -}}
{{- $engineMajorWindow := and .Values.postgres.upgrade.enabled (eq (.Values.postgres.upgrade.targetVersion | toString) "18") (not .Values.postgres.upgrade.backupCompleted) -}}
{{- $generalWindow := ((.Values.postgres.backup).preUpgrade).enabled -}}
{{- if or $engineMajorWindow $generalWindow -}}
true
{{- end -}}
{{- end -}}
{{- end -}}
{{- end }}

{{/* --------------------------------------------------------------------
     Helper: mcp-stack.postgres.backupSkipReason

     The other half of PCP-23832 AC2, and — on the shipped full-mode
     default, where `postgres.external.enabled=true` — the ONLY half an
     operator will ever observe. Returns a one-line, human-readable reason
     why no pre-upgrade dump was taken, or NOTHING when the window is open.

     This exists because "the backup Job did not render" and "a backup was
     taken" are indistinguishable from outside the cluster: both look like
     an upgrade that completed with no `-postgres-backup` pod in sight. The
     honest statement of what this ticket ships is "the pre-upgrade backup
     can now be turned on for ordinary upgrades, and the chart now SAYS
     when it is off" — not "Data Planes now get backups". Surfaced via
     configmap-postgres-upgrade-status.yaml.

     Ordered most-specific first; the branches are mutually exclusive by
     construction but the ordering is what makes the message specific
     rather than merely true.

     >>> LOCAL TIBCO MOD (PCP-23832) — re-apply on upstream mcp-stack
         re-vendor. <<<
     -------------------------------------------------------------------- */}}
{{- define "mcp-stack.postgres.backupSkipReason" -}}
{{- if include "mcp-stack.postgres.backupWindowOpen" . -}}
{{- else if .Values.postgres.external.enabled -}}
postgres.external.enabled=true - this chart does not manage the external PostgreSQL and takes NO dump of it. Back the database up with your own tooling before upgrading; a Helm rollback will not restore it.
{{- else if not .Values.postgres.enabled -}}
postgres.enabled=false - this release deploys no bundled PostgreSQL (the database manifest renders under postgres.enabled AND NOT postgres.external.enabled), so there is nothing for the chart to dump. Note that postgres.upgrade.enabled=true does NOT by itself deploy a database: before PCP-23832 that combination emitted a backup Job which then blocked on pg_isready against a database that was never created, hanging the pre-upgrade hook until Helm timed out.
{{- else if and .Values.postgres.upgrade.enabled (eq (.Values.postgres.upgrade.targetVersion | toString) "18") .Values.postgres.upgrade.backupCompleted -}}
postgres.upgrade.backupCompleted=true - the PG17->18 dump was already taken and the pre-upgrade Job has self-disarmed. This is phase 2 of the documented two-step upgrade, not a skipped backup.
{{- else -}}
postgres.backup.preUpgrade.enabled=false - a pre-upgrade dump is taken only for the one-shot PG17->18 engine-major upgrade unless this key is set. Set postgres.backup.preUpgrade.enabled=true to dump the bundled database into MinIO before every chart upgrade.
{{- end -}}
{{- end }}

{{/*
PCP-23986 — resolve ONE tp-mcp-gateway-proxy listen port from
global.tpMcpGateway.tibcoProxy.ports.<key>.

Args: dict "root" $ "key" "external"|"cpInternal"|"externalPublic" "default" 8880|8881|8882

Defaults when the key is ABSENT, NULL, or EMPTY; fails loudly on anything that is not a
usable TCP port. Deliberately NOT `dig ... | default N | int`, which is not validation:
  * `default` treats 0 as empty, so an explicit 0 silently becomes the default;
  * `int` turns "abc" into 0 instead of erroring;
  * a present-but-NULL key (`external:` with no value, or `--set ...=null`, which is
    Helm's documented "remove this key" idiom) renders "<nil>" and would trip a naive
    toString check — hence the kindIs "invalid" guard BEFORE any stringification.

KEEP IN SYNC with "tp-mcp-gateway.tibcoProxy.port" in the parent chart's _helpers.tpl.

Why this is duplicated rather than shared: NOT because a sub-chart cannot see a parent
`define` — Helm renders the whole tree into ONE template namespace, so it can (measured).
The real constraint is that mcp-stack is a VENDORED upstream chart
(github.com/IBM/mcp-context-forge) that must keep rendering STANDALONE, where no parent
template exists at all — `ct lint` enforces exactly that via an additional-command. Reach
for the parent helper here and the standalone render dies with
`no template "tp-mcp-gateway.tibcoProxy.port"`.
Keep on upstream mcp-stack (github.com/IBM/mcp-context-forge) re-sync.
*/}}
{{- define "mcp-stack.tibcoProxy.port" -}}
{{- $ports := dig "tpMcpGateway" "tibcoProxy" "ports" dict (.root.Values.global | default dict) -}}
{{- if not (kindIs "map" $ports) -}}
{{-   fail (printf "global.tpMcpGateway.tibcoProxy.ports must be a map with keys external and cpInternal, got %v (%s)" $ports (kindOf $ports)) -}}
{{- end -}}
{{- /* PCP-27732: externalPublic is the FULL-mode ext-public listener (read by mcp-stack only). */ -}}
{{- $unknown := without (keys $ports) "external" "cpInternal" "externalPublic" -}}
{{- if $unknown -}}
{{-   fail (printf "global.tpMcpGateway.tibcoProxy.ports has unknown key(s) %v — only external, cpInternal and externalPublic are read, so anything else is a silent no-op (PCP-23986)" $unknown) -}}
{{- end -}}
{{- $v := get $ports .key -}}
{{- if or (kindIs "invalid" $v) (eq (trim (toString $v)) "") -}}
{{-   $v = .default -}}
{{- end -}}
{{- $p := int $v -}}
{{- if or (ne (trim (toString $v)) (toString $p)) (lt $p 1) (gt $p 65535) -}}
{{-   fail (printf "global.tpMcpGateway.tibcoProxy.ports.%s=%v is not a valid TCP port (1-65535)" .key $v) -}}
{{- end -}}
{{- $p -}}
{{- end -}}

{{/*
PCP-23986 — reject a port pair that cannot work. Args: dict "ext" N "cp" N "gw" N
The two proxy ports must differ from each other and from every other listener sharing this
pod's network namespace: the gateway (a VALUE, mcpContextForge.containerPort — an operator
can move it), discovery 8080, fluentbit 2020.
*/}}
{{- define "mcp-stack.tibcoProxy.assertPorts" -}}
{{- if eq (int .ext) (int .cp) -}}
{{-   fail (printf "tibcoProxy.ports.external and .cpInternal are both %d; the two listeners need distinct ports" (int .ext)) -}}
{{- end -}}
{{- range $name, $taken := dict "the gateway (mcpContextForge.containerPort)" (int .gw) "the discovery sidecar" 8080 "fluentbit" 2020 -}}
{{-   if eq (int $.ext) $taken -}}
{{-     fail (printf "tibcoProxy.ports.external=%d collides with %s on the same pod network namespace" $taken $name) -}}
{{-   end -}}
{{-   if eq (int $.cp) $taken -}}
{{-     fail (printf "tibcoProxy.ports.cpInternal=%d collides with %s on the same pod network namespace" $taken $name) -}}
{{-   end -}}
{{- end -}}
{{- /* LOCAL TIBCO MOD (PCP-27732): the optional third listener, ext-public, passed as "pub" only while it is
       opened (mcp-stack.openshiftFullServersEdge). Distinct from both proxy ports and the same three neighbours. */ -}}
{{- if hasKey . "pub" -}}
{{-   range $name, $taken := dict "tibcoProxy.ports.external" (int .ext) "tibcoProxy.ports.cpInternal" (int .cp) "the gateway (mcpContextForge.containerPort)" (int .gw) "the discovery sidecar" 8080 "fluentbit" 2020 -}}
{{-     if eq (int $.pub) $taken -}}
{{-       fail (printf "tibcoProxy.ports.externalPublic=%d collides with %s on the same pod network namespace (PCP-27732)" $taken $name) -}}
{{-     end -}}
{{-   end -}}
{{- end -}}
{{- end -}}

{{/*
LOCAL TIBCO MOD (PCP-27732) — re-apply on upstream mcp-stack re-vendor.
"true" when the tp-mcp-gateway-proxy sidecar opens its filtered `ext-public` listener (a FULL gateway's MCP
transports behind an OpenShift router), else "false". Used by deployment-mcpgateway.yaml (containerPort, env,
envFrom) and service-mcp.yaml (the ext-public Service port), so the two cannot disagree.

NOT a copy of the gate: it INCLUDES the parent's tp-mcp-gateway.openshiftFullServersEdge, the one template the
parent's `<pp>/servers` Route and <release>-proxy-ext-public ConfigMap are gated on too. A copy here could drift
from the parent and render the Route with no filter behind it; named templates are one namespace across a parent
and its sub-charts, so the include resolves (unlike the duplicated mcp-stack.tibcoProxy.port, see its header).

The include runs ONLY when this chart renders as the tp-mcp-gateway sub-chart (.Template.BasePath ends in
/charts/mcp-stack/templates). Rendered STANDALONE (the ct lint additional-command, mcp-stack-standalone-guard.sh)
no parent template exists and an include would abort the render; standalone has no OpenShift public edge either,
so the answer there is "false" and the render is byte-identical to before.

The parent's gate also requires the gateway's effective auth posture (tp-mcp-gateway.openshiftFullServersAuthOpen),
so it is called with this chart's own mcpContextForge as "ms" (the parent passes (index .Values "mcp-stack"), the same map
after Helm's coalescing): a pod rendered under an open posture never declares the ext-public port.
*/}}
{{- define "mcp-stack.openshiftFullServersEdge" -}}
{{- if hasSuffix "/charts/mcp-stack/templates" .Template.BasePath -}}
{{- include "tp-mcp-gateway.openshiftFullServersEdge" (dict "global" (.Values.global | default dict) "ms" (dict "mcpContextForge" (.Values.mcpContextForge | default dict))) -}}
{{- else -}}false{{- end -}}
{{- end -}}

{{/*
LOCAL TIBCO MOD (PCP-27732) — re-apply on upstream mcp-stack re-vendor.
The parent's tp-mcp-gateway.openshiftFullServersEdgeFingerprint while the ext-public edge is open, else "" (and
always "" standalone, for the reason above). deployment-mcpgateway.yaml hashes it into the pod template's
checksum/public-servers-edge annotation only when non-empty, so every other render is byte-identical.
*/}}
{{- define "mcp-stack.openshiftFullServersEdgeFingerprint" -}}
{{- if eq (include "mcp-stack.openshiftFullServersEdge" .) "true" -}}
{{- include "tp-mcp-gateway.openshiftFullServersEdgeFingerprint" (dict "global" (.Values.global | default dict) "ms" (dict "mcpContextForge" (.Values.mcpContextForge | default dict))) -}}
{{- end -}}
{{- end -}}

{{/*
LOCAL TIBCO MOD (PCP-27732) — re-apply on upstream mcp-stack re-vendor.
The parent's tp-mcp-gateway.openshiftFullServersPinnedAuthEnv (a JSON object; "{}" while the edge is closed and
always standalone). deployment-mcpgateway.yaml renders each entry as an explicit env entry on the gateway container,
so a pod that declares ext-public can never boot with an open auth posture, whichever ConfigMaps exist.
*/}}
{{- define "mcp-stack.openshiftFullServersPinnedAuthEnv" -}}
{{- if eq (include "mcp-stack.openshiftFullServersEdge" .) "true" -}}
{{- include "tp-mcp-gateway.openshiftFullServersPinnedAuthEnv" (dict "global" (.Values.global | default dict) "ms" (dict "mcpContextForge" (.Values.mcpContextForge | default dict))) -}}
{{- else -}}{}{{- end -}}
{{- end -}}

{{/*
PCP-26131: the trusted-CA bundle, global.tibco.mcpHub.trustedCA.certificates, trimmed; empty when
unset. ONE value in the tibco-cp-mcp-hub umbrella feeds the Hub (NODE_EXTRA_CA_CERTS), the in-CP
platform gateway and, through the per-CP recipe, every Data-Plane gateway (TLS_EXTRA_CA_CERTS); each
side ADDS it to its default trust. Fails the render on a value with no PEM certificate (a wrong file)
or with a private key (which must never land in a ConfigMap). A BEGIN marker counts only as a line of its own, as
OpenSSL's PEM reader (Node's and Python's loaders) takes it: behind a comment or indentation it starts
no certificate. The same helper, under each chart's own
prefix, in mcp-hub-webserver, mcp-hub-recipes, tp-mcp-gateway and mcp-stack, because the gateway
chart is also installed on its own and a sub-chart cannot rely on a sibling's templates.
Nil-safe (dig): none of these charts declares global.tibco.mcpHub in its own values.
*/}}
{{- define "mcp-stack.trustedCaCertificates" -}}
{{- $pem := dig "tibco" "mcpHub" "trustedCA" "certificates" "" (.Values.global | default dict) | toString | trimPrefix "\ufeff" | trim -}}
{{- if $pem -}}
{{- if contains "PRIVATE KEY" $pem -}}
{{- fail "global.tibco.mcpHub.trustedCA.certificates holds a private key; it must hold CA certificates (PEM) only (PCP-26131)" -}}
{{- end -}}
{{- if not (regexMatch `(?m)^-----BEGIN (X509 )?CERTIFICATE-----[ \t\r]*$` $pem) -}}
{{- fail "global.tibco.mcpHub.trustedCA.certificates must hold PEM CA certificate(s) (-----BEGIN CERTIFICATE-----) (PCP-26131)" -}}
{{- end -}}
{{- $pem -}}
{{- end -}}
{{- end -}}

{{/*
LOCAL TIBCO MOD (PCP-27135): can this render see the cluster? `lookup` returns nothing when it cannot
(helm template, a client-side --dry-run, a GitOps tool that renders with helm template), so a value
generated there would replace the installed one when the output is applied. Asks for objects every live
cluster keeps: the release namespace's kube-root-ca.crt ConfigMap, its default ServiceAccount, the
release Namespace, the default Namespace (Helm renders before --create-namespace creates the release
namespace). `or` stops at the first object found. `lookup` reads only NotFound as empty: any other
error, Forbidden included, aborts the render, so a render that finds none of this chart's generated
Secrets (a first install, or an upgrade after the last one was deleted) needs `get` on that ConfigMap;
an installer that may not read it names the Secrets instead. The same probe as the Hub charts and the
parent tp-mcp-gateway chart; this chart keeps its own copy because it is also rendered on its own.
*/}}
{{- define "mcp-stack.clusterVisible" -}}
{{- $ns := .Release.Namespace -}}
{{- if or (lookup "v1" "ConfigMap" $ns "kube-root-ca.crt") (lookup "v1" "ServiceAccount" $ns "default") (lookup "v1" "Namespace" "" $ns) (lookup "v1" "Namespace" "" "default") -}}
true
{{- end -}}
{{- end -}}

{{/*
LOCAL TIBCO MOD (PCP-27135): the Secret the operator named for the gateway's five generated keys
(mcpContextForge.existingSecret), as a string, or "" when none is named. The ONE reading of the option:
the key guard, secret-gateway.yaml, the gateway Deployment, the migration Job and NOTES all call it, so a
value a template reads as false (unset, null, "", false, 0, an empty map) names nothing everywhere.
`default ""` is what maps those to "" (PCP-27132 review round 2); dig: a removed (null) map is not a nil
pointer.
*/}}
{{- define "mcp-stack.gatewayOperatorSecret" -}}
{{- dig "existingSecret" "" (.Values.mcpContextForge | default dict) | default "" | toString -}}
{{- end -}}

{{/*
LOCAL TIBCO MOD (PCP-27135): the five gateway keys this chart generates when no value is supplied
(PCP-20165 SA-16), and the ones THIS render would generate or reuse: each of the five not set inline
under mcpContextForge.secret, unless mcpContextForge.existingSecret names a Secret holding them. A key
missing from mcpContextForge.secret counts as unset: the gateway and the migration Job reference all five
from one Secret, so the chart's Secret holds all five. Space-separated. secret-gateway.yaml mints exactly
these and the key guard refuses for exactly these, so the two cannot disagree.
*/}}
{{- define "mcp-stack.gatewayGeneratedKeys" -}}JWT_SECRET_KEY AUTH_ENCRYPTION_SECRET PLATFORM_ADMIN_PASSWORD BASIC_AUTH_PASSWORD DEFAULT_USER_PASSWORD{{- end -}}
{{- define "mcp-stack.gatewayKeysToGenerate" -}}
{{- if not (include "mcp-stack.gatewayOperatorSecret" .) -}}
{{- $secret := .Values.mcpContextForge.secret | default dict -}}
{{- $keys := list -}}
{{- range $k := splitList " " (include "mcp-stack.gatewayGeneratedKeys" .) -}}
{{- if not (index $secret $k) -}}{{- $keys = append $keys $k -}}{{- end -}}
{{- end -}}
{{- join " " $keys -}}
{{- end -}}
{{- end -}}

{{/*
LOCAL TIBCO MOD (PCP-27135, the keys record, C): the value each of the five generated keys has in the
gateway container of a live Deployment, by kubelet precedence. The same algorithm as the parent chart's
tp-mcp-gateway.keysEffective, kept here because a standalone mcp-stack has no parent. The last explicit
`env` entry with that name wins over every `envFrom` source; among `envFrom` sources the last one holding
the key wins, its `prefix` applied. A reference whose object or key is missing is skipped when it is
`optional`, so an earlier value survives, as in kubelet; a non-optional one goes to `errs`, because those
pods cannot start. A key whose WINNING entry the chart cannot compute goes to `unc`: a literal containing
`$(`, which kubelet expands, or a `valueFrom` other than secretKeyRef / configMapKeyRef. Values come from
Secret and ConfigMap `data`. Returns JSON: found (the Deployment exists), val (key -> value), src (key ->
"Secret/<name>", "ConfigMap/<name>" or "an env literal"), unc (key -> reason), errs (list). Callers print
key and object names only, never a value.
Arg: dict "root" $ "deployment" <name> "container" <name>.
*/}}
{{- define "mcp-stack.keysEffective" -}}
{{- $ns := .root.Release.Namespace -}}
{{- $keys := splitList " " (include "mcp-stack.gatewayGeneratedKeys" .root) -}}
{{- $dep := lookup "apps/v1" "Deployment" $ns .deployment -}}
{{- $val := dict -}}{{- $src := dict -}}{{- $unc := dict -}}{{- $errs := list -}}
{{- $c := dict -}}
{{- range $cc := dig "spec" "template" "spec" "containers" list ($dep | default dict) -}}
{{- if eq (get $cc "name") $.container -}}{{- $c = $cc -}}{{- end -}}
{{- end -}}
{{- range $ef := (get $c "envFrom" | default list) -}}
{{- $kind := "" -}}{{- $ref := dict -}}
{{- if hasKey $ef "secretRef" -}}{{- $kind = "Secret" -}}{{- $ref = get $ef "secretRef" | default dict -}}
{{- else if hasKey $ef "configMapRef" -}}{{- $kind = "ConfigMap" -}}{{- $ref = get $ef "configMapRef" | default dict -}}{{- end -}}
{{- if $kind -}}
{{- $obj := lookup "v1" $kind $ns (get $ref "name" | default "" | toString) -}}
{{- if not $obj -}}
{{- if not (get $ref "optional") -}}{{- $errs = append $errs (printf "its envFrom reads %s %s, which does not exist" $kind (get $ref "name")) -}}{{- end -}}
{{- else -}}
{{- range $k, $v := (get $obj "data" | default dict) -}}
{{- $name := printf "%s%s" (get $ef "prefix" | default "") $k -}}
{{- if has $name $keys -}}
{{- if eq $kind "Secret" -}}{{- $_ := set $val $name (b64dec $v) -}}{{- else -}}{{- $_ := set $val $name (toString $v) -}}{{- end -}}
{{- $_ := set $src $name (printf "%s/%s" $kind (get $ref "name")) -}}
{{- end -}}
{{- end -}}
{{- end -}}
{{- end -}}
{{- end -}}
{{- range $e := (get $c "env" | default list) -}}
{{- $name := get $e "name" | default "" | toString -}}
{{- if has $name $keys -}}
{{- if hasKey $e "valueFrom" -}}
{{- $vf := get $e "valueFrom" | default dict -}}
{{- $kind := "" -}}{{- $ref := dict -}}
{{- if hasKey $vf "secretKeyRef" -}}{{- $kind = "Secret" -}}{{- $ref = get $vf "secretKeyRef" | default dict -}}
{{- else if hasKey $vf "configMapKeyRef" -}}{{- $kind = "ConfigMap" -}}{{- $ref = get $vf "configMapKeyRef" | default dict -}}{{- end -}}
{{- if not $kind -}}
{{- $_ := set $unc $name "is read from a valueFrom other than secretKeyRef or configMapKeyRef" -}}
{{- $_ := set $src $name "an env valueFrom" -}}{{- $_ := unset $val $name -}}
{{- else -}}
{{- $obj := lookup "v1" $kind $ns (get $ref "name" | default "" | toString) -}}
{{- $d := get ($obj | default dict) "data" | default dict -}}
{{- if and $obj (hasKey $d (get $ref "key" | default "" | toString)) -}}
{{- $raw := index $d (get $ref "key" | toString) -}}
{{- if eq $kind "Secret" -}}{{- $_ := set $val $name (b64dec $raw) -}}{{- else -}}{{- $_ := set $val $name (toString $raw) -}}{{- end -}}
{{- $_ := set $src $name (printf "%s/%s" $kind (get $ref "name")) -}}
{{- $_ := unset $unc $name -}}
{{- else if not (get $ref "optional") -}}
{{- $errs = append $errs (printf "its env %s reads key %s of %s %s, which does not exist" $name (get $ref "key") $kind (get $ref "name")) -}}
{{- end -}}
{{- end -}}
{{- else -}}
{{- $lit := get $e "value" | default "" | toString -}}
{{- if contains "$(" $lit -}}{{- $_ := set $unc $name "is a literal with $(...), which kubelet expands" -}}{{- else -}}{{- $_ := unset $unc $name -}}{{- end -}}
{{- $_ := set $val $name $lit -}}{{- $_ := set $src $name "an env literal" -}}
{{- end -}}
{{- end -}}
{{- end -}}
{{- dict "found" (not (empty $dep)) "val" $val "src" $src "unc" $unc "errs" $errs | toJson -}}
{{- end -}}

{{/*
LOCAL TIBCO MOD (PCP-27135): the other operator options, each read ONCE (same `default ""` rule as
mcp-stack.gatewayOperatorSecret; values.schema.json also types each as a string), and the condition
under which each site generates, which its template and the key guard both use.
  - bundled Redis password (secret-redis.yaml via mcp-stack.redisAuthEffectivePassword): bundled Redis
    with auth on, no redis.auth.existingSecret and no redis.auth.password;
  - bundled Redis server certificate (secret-redis-tls.yaml): bundled server TLS without
    redis.serverTls.existingSecret;
  - nginx certificate (tls-stack.yaml): tls.enabled and selfSigned.enabled without
    tls.certificate.existingSecret.
*/}}
{{- define "mcp-stack.redisAuthOperatorSecret" -}}
{{- dig "auth" "existingSecret" "" (.Values.redis | default dict) | default "" | toString -}}
{{- end -}}
{{- define "mcp-stack.redisAuthSuppliedPassword" -}}
{{- dig "auth" "password" "" (.Values.redis | default dict) | default "" | toString -}}
{{- end -}}
{{- define "mcp-stack.redisAuthGenerates" -}}
{{- if and (eq (include "mcp-stack.bundledRedisEnabled" .) "true") (dig "auth" "enabled" false (.Values.redis | default dict)) (not (include "mcp-stack.redisAuthOperatorSecret" .)) (not (include "mcp-stack.redisAuthSuppliedPassword" .)) -}}
true
{{- end -}}
{{- end -}}
{{- define "mcp-stack.redisTlsOperatorSecret" -}}
{{- dig "serverTls" "existingSecret" "" (.Values.redis | default dict) | default "" | toString -}}
{{- end -}}
{{- define "mcp-stack.redisTlsGenerates" -}}
{{- if and (eq (include "mcp-stack.bundledRedisServerTls" .) "true") (not (include "mcp-stack.redisTlsOperatorSecret" .)) -}}
true
{{- end -}}
{{- end -}}
{{- define "mcp-stack.nginxTlsOperatorSecret" -}}
{{- dig "certificate" "existingSecret" "" (.Values.tls | default dict) | default "" | toString -}}
{{- end -}}
{{- define "mcp-stack.nginxTlsGenerates" -}}
{{- $tls := .Values.tls | default dict -}}
{{- if and (dig "enabled" false $tls) (dig "certificate" "selfSigned" "enabled" false $tls) (not (include "mcp-stack.nginxTlsOperatorSecret" .)) -}}
true
{{- end -}}
{{- end -}}

{{/*
LOCAL TIBCO MOD (PCP-27135, the keys record, B): the release's one record of where the gateway's five generated
keys are held, the same object in both modes: ConfigMap <release>-mcp-gateway-secret-keys-record, with no data,
kept on uninstall, whose annotation platform.tibco.com/keys-held-in names the Secret. This chart writes it in
full mode (gateway-keys-record.yaml), the parent chart's lite-keys-record.yaml in lite mode. The shared shape
for the MCP Hub chart and the AI gateway's apply key (P-KEYS-REC-1, PCP-27154).
*/}}
{{- define "mcp-stack.keysHeldInAnnotation" -}}platform.tibco.com/keys-held-in{{- end -}}
{{- define "mcp-stack.keysRecordName" -}}{{ printf "%s-mcp-gateway-secret-keys-record" .Release.Name }}{{- end -}}
{{- /* PCP-27135, PCP-27253: the keys record is on by default (PCP-27253 made it correct across a helm rollback
       and turned it on): global.tpMcpGateway.experimentalKeysRecord, default true; false turns it off. "true"
       when on. A boolean only: the string "false" would read as on. */ -}}
{{- define "mcp-stack.keysRecordOn" -}}
{{- $v := dig "tpMcpGateway" "experimentalKeysRecord" true (.Values.global | default dict) -}}
{{- if not (kindIs "bool" $v) -}}
{{- fail (printf "mcp-stack: global.tpMcpGateway.experimentalKeysRecord is a %s; it takes true or false only. The keys record is on by default (PCP-27253): leave it unset, or set false to turn it off." (kindOf $v)) -}}
{{- end -}}
{{- if $v -}}true{{- end -}}
{{- end -}}

{{/*
PCP-27253 (rule A): the keys-generation stamp. Each chart Secret that holds the gateway's generated keys
carries it, written by the render that writes the Secret, so a render can tell which of the two chart Secrets
(lite, full) a render wrote last. A helm rollback re-applies an older revision's Secret with its older stamp (or
none), while the other mode's kept Secret keeps its newer one; content alone cannot order the two. An integer
only: nothing about a value is disclosed. keysGenerationOf: the stamp of a Secret object (a dict, possibly
empty), 0 when absent or not a plain number. The same annotation and reading as
tp-mcp-gateway.keysGenerationOf in the parent chart.
*/}}
{{- define "mcp-stack.keysGenerationAnnotation" -}}platform.tibco.com/keys-generation{{- end -}}
{{- define "mcp-stack.keysGenerationOf" -}}
{{- $v := dig "metadata" "annotations" "platform.tibco.com/keys-generation" "" (. | default dict) | toString -}}
{{- if regexMatch "^[0-9]{1,9}$" $v -}}{{ $v | atoi }}{{- else -}}0{{- end -}}
{{- end -}}

{{/*
LOCAL TIBCO MOD (PCP-27135): the guard every template that generates a value calls first, so one
refusal names every option still to set. It runs once per render: its result for the gateway's keys (the
values to write, and the record) is kept on the root context under mcpStackGatewayKeys, where
secret-gateway.yaml and gateway-keys-record.yaml read it.
  1. An existingSecret naming a Secret this chart generates (or the lite-mode Secret of the same
     release) is refused: once the chart stops rendering its own Secret, a GitOps prune can delete it,
     and the values with it. For the Redis password, the Redis server certificate and the nginx
     certificate this applies only while that site is on; with it off the chart never renders that
     Secret.
  2. The gateway's five generated keys (the keys record: architect design a23ae8e79, P-KEYS-REC-1):
     A. One source per key: the chart's Secret, or the Secret named in mcpContextForge.existingSecret,
        through one explicit env entry each. The option together with an inline value, and a key set in
        mcpContextForge.config, global.tpMcpGateway.config or extraEnv, refuse.
     B. One record for the release (mcp-stack.keysRecordName), written by every render. It names a chart
        Secret only once a render has seen that Secret hold the values below (two-phase), so a failed
        upgrade cannot leave the record naming values the gateway never read. On by default since PCP-27253
        (mcp-stack.keysRecordOn); off, nothing reads or writes it, and C has no R.
     C. P, the values a restart under the previous release would read, per key: from the live gateway
        Deployment by kubelet precedence (M, mcp-stack.keysEffective), else from the Secret the record
        names (R), else from the chart's own Secret or the other mode's, own first (R0, the rule before
        the record). A key set inline in this render is the operator's choice and is never compared.
        - M and R must agree, and two chart Secrets that disagree with neither M nor R refuse: the
          render cannot tell which values the gateway's data uses.
        - Moving between the chart's own Secrets, the chart writes P's values into the one it uses.
          With M or R, a key P lacks or holds shorter than 32 characters refuses; PCP-20165's
          replacement of a short value applies only under R0.
        - With an operator's value on either side (mcpContextForge.existingSecret, a config map, an
          extraEnvFrom source, an env literal), the Secret this render uses must already hold P's values:
          the chart never copies an operator's values, and a move to the option with other values
          refuses (D2).
        - A value the render cannot compute (a `$(` literal, a valueFrom outside secretKeyRef and
          configMapKeyRef), a Deployment that cannot start, both Deployments disagreeing, a record whose
          Secret is gone with no Deployment, and a pre-* migration hook on a render that changes the
          source, refuse.
        - Under R0, a Secret found without AUTH_ENCRYPTION_SECRET refuses: minting the at-rest key would
          make data stored under the old one unreadable.
     Every refusal names a remedy that works. Nothing is printed but key and object names.
  3. If there are any values to generate and the render cannot see the cluster, it fails naming them
     all. A Deployment, record or generated Secret the chart's own lookup finds proves the render sees the
     cluster, so an upgrade makes no probe read.
*/}}
{{- define "mcp-stack.keyGuard" -}}
{{- if not (hasKey . "mcpStackGatewayKeys") -}}
{{- $ns := .Release.Namespace -}}
{{- $full := include "mcp-stack.fullname" . -}}
{{- $gwOp := include "mcp-stack.gatewayOperatorSecret" . -}}
{{- $gwOwn := printf "%s-gateway-secret" $full -}}
{{- $gwLite := printf "%s-mcp-gateway-secret" .Release.Name -}}
{{- $redisOwn := printf "%s-redis-secret" $full -}}
{{- $redisTlsOwn := printf "%s-redis-tls" $full -}}
{{- $nginxOwn := printf "%s-nginx-tls-cert" $full -}}
{{- $umbrella := "Under the tp-mcp-gateway chart each option takes the prefix mcp-stack., and under tibco-cp-mcp-hub the prefix tp-mcp-gateway.mcp-stack." -}}
{{- if and $gwOp (or (eq $gwOp $gwOwn) (eq $gwOp $gwLite)) -}}
{{- fail (printf "mcp-stack: mcpContextForge.existingSecret names %q, the Secret this chart generates. Name a Secret of your own that holds a copy of the current values: once the chart stops rendering its own Secret, a GitOps prune can delete it, and the values with it." $gwOp) -}}
{{- end -}}
{{- /* Each own-name check applies only while its site is on (the chart would render that Secret if the
       option were unset): with the site off the chart never renders it, so the name is free, e.g. a
       cert-manager Certificate under the default name with selfSigned off. */ -}}
{{- $tlsv := .Values.tls | default dict -}}
{{- $redisAuthOn := and (eq (include "mcp-stack.bundledRedisEnabled" .) "true") (dig "auth" "enabled" false (.Values.redis | default dict)) -}}
{{- $redisTlsOn := eq (include "mcp-stack.bundledRedisServerTls" .) "true" -}}
{{- $nginxOn := and (dig "enabled" false $tlsv) (dig "certificate" "selfSigned" "enabled" false $tlsv) -}}
{{- range $c := list (list "redis.auth.existingSecret" (include "mcp-stack.redisAuthOperatorSecret" .) $redisOwn "password" $redisAuthOn) (list "redis.serverTls.existingSecret" (include "mcp-stack.redisTlsOperatorSecret" .) $redisTlsOwn "certificate" $redisTlsOn) (list "tls.certificate.existingSecret" (include "mcp-stack.nginxTlsOperatorSecret" .) $nginxOwn "certificate" $nginxOn) -}}
{{- if and (index $c 4) (index $c 1) (eq (index $c 1) (index $c 2)) -}}
{{- fail (printf "mcp-stack: %s names %q, the Secret this chart generates. Name a Secret of your own that holds a copy of the current %s: once the chart stops rendering its own Secret, a GitOps prune can delete it, and the %s with it." (index $c 0) (index $c 1) (index $c 3) (index $c 3)) -}}
{{- end -}}
{{- end -}}
{{- /* 2A: one source per key. */ -}}
{{- $G := splitList " " (include "mcp-stack.gatewayGeneratedKeys" .) -}}
{{- $gsec := .Values.mcpContextForge.secret | default dict -}}
{{- $inline := list -}}
{{- range $k := $G -}}{{- if index $gsec $k -}}{{- $inline = append $inline $k -}}{{- end -}}{{- end -}}
{{- if and $gwOp $inline -}}
{{- fail (printf "mcp-stack: mcpContextForge.existingSecret names %s, and mcpContextForge.secret also sets %s. The gateway reads each of the five generated keys (%s) from one source only, so choose one: keep the option and put those values in Secret %s, or unset it and set all five under mcpContextForge.secret. %s" $gwOp (join ", " $inline) (join ", " $G) $gwOp $umbrella) -}}
{{- end -}}
{{- $maps := list (list "global.tpMcpGateway.config" (dig "tpMcpGateway" "config" dict (.Values.global | default dict))) (list "mcpContextForge.config" (.Values.mcpContextForge.config | default dict)) -}}
{{- range $m := $maps -}}
{{- range $k := $G -}}
{{- if hasKey (index $m 1) $k -}}
{{- fail (printf "mcp-stack: %s sets %s, one of the five keys the chart generates and keeps (%s). The gateway reads them from one source only: the chart's Secret (mcpContextForge.secret) or the Secret named in mcpContextForge.existingSecret. Remove %s from %s, and set it under mcpContextForge.secret, or put it with the other four in the Secret named in mcpContextForge.existingSecret. %s" (index $m 0) $k (join ", " $G) $k (index $m 0) $umbrella) -}}
{{- end -}}
{{- end -}}
{{- end -}}
{{- range $e := (.Values.mcpContextForge.extraEnv | default list) -}}
{{- if has (get $e "name" | default "" | toString) $G -}}
{{- fail (printf "mcp-stack: mcpContextForge.extraEnv sets %s, one of the five keys the chart generates and keeps (%s). The gateway reads them from one source only, and a second env entry with the same name would also stop the Deployment from being patched. Remove it from extraEnv, and set it under mcpContextForge.secret, or put it with the other four in the Secret named in mcpContextForge.existingSecret. %s" (get $e "name") (join ", " $G) $umbrella) -}}
{{- end -}}
{{- end -}}
{{- /* 2C, M: the values the gateway's pods read now, from the live Deployment(s). */ -}}
{{- $depF := printf "%s-mcpgateway" $full -}}
{{- $depL := printf "%s-mcp-gateway" .Release.Name -}}
{{- $mF := include "mcp-stack.keysEffective" (dict "root" . "deployment" $depF "container" "mcp-context-forge") | fromJson -}}
{{- $mL := include "mcp-stack.keysEffective" (dict "root" . "deployment" $depL "container" "mcpgateway") | fromJson -}}
{{- $live := list -}}
{{- if $mF.found -}}{{- $live = append $live (list $depF $mF) -}}{{- end -}}
{{- if $mL.found -}}{{- $live = append $live (list $depL $mL) -}}{{- end -}}
{{- /* Each live Deployment, before the two are compared: one that cannot start, or whose winning entry for a
       key not set inline holds a value this render cannot compute, stops it (the comparison reads that
       entry's text, not the value kubelet gives the pods). */ -}}
{{- range $d := $live -}}
{{- if (index $d 1).errs -}}
{{- fail (printf "mcp-stack: the live Deployment %s cannot start as it is: %s. This render reads the gateway's keys from it, so it stops here. Re-create the missing object with the values the pods last ran with (if they never started, with the values the gateway's data was written with), then run it again; a Secret the charts render (%s or %s) also needs the label app.kubernetes.io/managed-by=Helm and the annotations meta.helm.sh/release-name=%s and meta.helm.sh/release-namespace=%s, or Helm refuses to adopt it." (index $d 0) (join "; " (index $d 1).errs) $gwOwn $gwLite $.Release.Name $ns) -}}
{{- end -}}
{{- range $k := $G -}}
{{- if and (not (has $k $inline)) (hasKey (index $d 1).unc $k) -}}
{{- fail (printf "mcp-stack: in the live Deployment %s, the gateway's %s %s, so this render cannot tell the value the pods read. Set %s under mcpContextForge.secret to the value the pods run with (with mcpContextForge.existingSecret named, unset it and set all five under mcpContextForge.secret), or, once the source behind that entry already holds the expanded value, remove the entry from the live Deployment and run it again. %s" (index $d 0) $k (index (index $d 1).unc $k) $k $umbrella) -}}
{{- end -}}
{{- end -}}
{{- end -}}
{{- if eq (len $live) 2 -}}
{{- $differ := list -}}
{{- range $k := $G -}}
{{- if and (not (has $k $inline)) (or (ne (hasKey $mF.val $k) (hasKey $mL.val $k)) (ne (index $mF.val $k | default "" | toString) (index $mL.val $k | default "" | toString))) -}}{{- $differ = append $differ $k -}}{{- end -}}
{{- end -}}
{{- if $differ -}}
{{- fail (printf "mcp-stack: both gateway Deployments exist (%s and %s, after an incomplete lite/full switch), and their pods read different values for %s, so this render cannot tell which ones the gateway's data uses. Set the source of each of those keys in the Deployment you keep to the values the data was written with, delete the other Deployment, then run it again." $depF $depL (join ", " $differ)) -}}
{{- end -}}
{{- end -}}
{{- $M := dict "found" false "val" (dict) "src" (dict) "unc" (dict) -}}
{{- $mName := "" -}}
{{- if $live -}}{{- $M = index (first $live) 1 -}}{{- $mName = index (first $live) 0 -}}{{- end -}}
{{- /* A visible mcpContextForge.existingSecret must hold all five keys: the gateway and the migration Job
       reference each of them. */ -}}
{{- $xObj := dict -}}
{{- if $gwOp -}}
{{- $xObj = lookup "v1" "Secret" $ns $gwOp -}}
{{- if $xObj -}}
{{- $lacks := list -}}
{{- range $k := $G -}}{{- if not (index (dig "data" dict $xObj) $k) -}}{{- $lacks = append $lacks $k -}}{{- end -}}{{- end -}}
{{- if $lacks -}}
{{- fail (printf "mcp-stack: Secret %s, named in mcpContextForge.existingSecret, holds no %s. The gateway and its migration Job read all five generated keys (%s) from it, so they would not start. Add them to Secret %s. %s" $gwOp (join ", " $lacks) (join ", " $G) $gwOp $umbrella) -}}
{{- end -}}
{{- end -}}
{{- end -}}
{{- /* 2B and 2C, R: the record and the values of the Secret it names. N: the Secret this render uses. With
       the record off (mcp-stack.keysRecordOn), no record is read: every rule below that needs one stays
       silent, and P comes from the Deployment or the chart's own Secrets. */ -}}
{{- $recOn := eq (include "mcp-stack.keysRecordOn" .) "true" -}}
{{- $recName := include "mcp-stack.keysRecordName" . -}}
{{- $rName := "" -}}
{{- if $recOn -}}
{{- $rName = dig "metadata" "annotations" (include "mcp-stack.keysHeldInAnnotation" .) "" ((lookup "v1" "ConfigMap" $ns $recName) | default dict) | toString -}}
{{- end -}}
{{- $rObj := dict -}}
{{- $R := dict -}}
{{- if $rName -}}
{{- $rObj = lookup "v1" "Secret" $ns $rName -}}
{{- range $k, $v := (dig "data" dict ($rObj | default dict)) -}}{{- if has $k $G -}}{{- $_ := set $R $k (b64dec $v) -}}{{- end -}}{{- end -}}
{{- end -}}
{{- $nName := $gwOp | default $gwOwn -}}
{{- $nObj := $xObj -}}
{{- if not $gwOp -}}{{- $nObj = lookup "v1" "Secret" $ns $gwOwn -}}{{- end -}}
{{- $N := dict -}}
{{- range $k, $v := (dig "data" dict ($nObj | default dict)) -}}{{- if has $k $G -}}{{- $_ := set $N $k (b64dec $v) -}}{{- end -}}{{- end -}}
{{- /* PCP-27253: both chart Secrets as found (empty when absent), and their keys-generation stamps. */ -}}
{{- $chartObjs := dict $gwOwn (lookup "v1" "Secret" $ns $gwOwn | default dict) $gwLite (lookup "v1" "Secret" $ns $gwLite | default dict) -}}
{{- $gens := dict $gwOwn (include "mcp-stack.keysGenerationOf" (index $chartObjs $gwOwn) | atoi) $gwLite (include "mcp-stack.keysGenerationOf" (index $chartObjs $gwLite) | atoi) -}}
{{- /* Design addendum 7 (M085): with a Deployment, a record naming a Secret that cannot be found refuses when
       that name is neither of the two chart Secrets (an operator's Secret, or any other name). Such a Secret
       can come back with other content (a restore, an external-secrets controller), and moving the record
       past it would leave M and R nothing to compare from then on. A chart Secret that is gone counts as no
       record in the advance below, unless it is the one this render writes. */ -}}
{{- if and $M.found $rName (not $rObj) (ne $rName $gwOwn) (ne $rName $gwLite) -}}
{{- fail (printf "mcp-stack: ConfigMap %s records Secret %s as holding the gateway's keys, and Secret %s cannot be found. A gateway Deployment exists (%s), but this render cannot compare what its pods read with the recorded values, so it stops rather than move the record past that Secret. Re-create Secret %s with the values the gateway's data uses and run it again (the render then compares them with what the pods read), or, if Secret %s is gone for good, delete ConfigMap %s (kubectl -n %s delete configmap %s) and run it again: the render then records the keys as on a first upgrade. %s" $recName $rName $rName $mName $rName $rName $recName $ns $recName $umbrella) -}}
{{- end -}}
{{- /* M and R both present must agree on every key not set inline: a disagreement follows a rollback to a
       revision from before the record, a failed upgrade, or a hand edit. */ -}}
{{- if and $M.found $rName $rObj -}}
{{- $differ := list -}}
{{- range $k := $G -}}
{{- if and (not (has $k $inline)) (or (ne (hasKey $M.val $k) (hasKey $R $k)) (ne (index $M.val $k | default "" | toString) (index $R $k | default "" | toString))) -}}{{- $differ = append $differ $k -}}{{- end -}}
{{- end -}}
{{- if $differ -}}
{{- $from := list -}}
{{- range $k := $differ -}}{{- $from = append $from (printf "%s from %s" $k (index $M.src $k | default "nowhere")) -}}{{- end -}}
{{- fail (printf "mcp-stack: the gateway's pods (Deployment %s) read values that differ from the ones recorded for this release (ConfigMap %s names Secret %s): %s. That follows a helm rollback to a revision from before the record, a failed upgrade, a hand edit, or a lite/full switch whose render also changed one of these keys inline, and this render cannot tell which values the gateway's data uses. If the data uses the values the pods read now, delete ConfigMap %s (kubectl -n %s delete configmap %s) and run it again. Otherwise set each of those keys, in the object named above, to its value in Secret %s, and run it again; a key read from an env literal can be changed only on the live Deployment, or by a helm rollback to a release that worked. The render may then ask for Secret %s to hold the same values. %s" $mName $recName $rName (join "; " $from) $recName $ns $recName $rName $nName $umbrella) -}}
{{- end -}}
{{- end -}}
{{- /* P and where each key of it comes from (Psrc). */ -}}
{{- $P := dict -}}
{{- $Psrc := dict -}}
{{- $pFrom := "" -}}
{{- if $M.found -}}
{{- $pFrom = "M" -}}
{{- range $k := $G -}}{{- if and (not (has $k $inline)) (hasKey $M.val $k) -}}{{- $_ := set $P $k (index $M.val $k | toString) -}}{{- $_ := set $Psrc $k (index $M.src $k | toString) -}}{{- end -}}{{- end -}}
{{- else if $rName -}}
{{- if not $rObj -}}
{{- /* R4. The second remedy depends on which Secret is gone: another one than this render's (the record
       is then deleted and this render's Secret read), or this render's own (R0 recorded it at once and its
       creation failed: the record is then deleted and the other mode's Secret read). */ -}}
{{- $second := printf " Or, if Secret %s already holds those keys, delete ConfigMap %s (kubectl -n %s delete configmap %s) and run it again; the render may then ask to reconcile the other mode's Secret." $nName $recName $ns $recName -}}
{{- if eq $rName $nName -}}
{{- $second = "" -}}
{{- if not $gwOp -}}{{- $second = printf " Or, if Secret %s is gone for good, delete ConfigMap %s (kubectl -n %s delete configmap %s) and run it again: the render then reads Secret %s, the other mode's, if it exists (if no Secret holds those keys, data stored under them cannot be read)." $rName $recName $ns $recName $gwLite -}}{{- end -}}
{{- end -}}
{{- fail (printf "mcp-stack: ConfigMap %s records Secret %s as holding the gateway's keys, there is no gateway Deployment to read them from, and Secret %s cannot be found, so this render cannot tell which keys the gateway's data uses. Re-create Secret %s with the keys the data was written with, and run it again; a Secret this chart renders (%s or %s) also needs the label app.kubernetes.io/managed-by=Helm and the annotations meta.helm.sh/release-name=%s and meta.helm.sh/release-namespace=%s, or Helm refuses to adopt it.%s %s" $recName $rName $rName $rName $gwOwn $gwLite .Release.Name $ns $second $umbrella) -}}
{{- end -}}
{{- /* NEW-A rule 2 (pm ruling, design addendum 2): with no Deployment, the Secret this render writes, when it
       is not the record's and holds other values than the record's Secret on a key not set inline, refuses:
       nothing shows which one the gateway's data uses (a failed upgrade, or a key changed while the keys
       moved), and the render never copies one over the other. Between the chart's own Secrets only: a record
       naming an operator's Secret is R3's (below), whose message names that remedy. */ -}}
{{- if and (not $gwOp) $nObj (ne $nName $rName) (or (eq $rName $gwOwn) (eq $rName $gwLite)) -}}
{{- $differ := list -}}
{{- range $k := $G -}}{{- if and (not (has $k $inline)) (or (ne (hasKey $N $k) (hasKey $R $k)) (ne (index $N $k | default "" | toString) (index $R $k | default "" | toString))) -}}{{- $differ = append $differ $k -}}{{- end -}}{{- end -}}
{{- if $differ -}}
{{- fail (printf "mcp-stack: ConfigMap %s records Secret %s as holding the gateway's keys, there is no gateway Deployment, and Secret %s, which this render uses, holds different values for %s. This render cannot tell which ones the gateway's data uses (after a failed upgrade, or a key changed while the keys moved between Secrets), and it never copies one over the other. Set the Secret that is not in use to the values the data uses, or delete it (if that is Secret %s, delete ConfigMap %s with it: kubectl -n %s delete configmap %s), and run it again. %s" $recName $rName $nName (join ", " $differ) $rName $recName $ns $recName $umbrella) -}}
{{- end -}}
{{- end -}}
{{- $pFrom = "R" -}}
{{- range $k := $G -}}{{- if and (not (has $k $inline)) (hasKey $R $k) -}}{{- $_ := set $P $k (index $R $k) -}}{{- $_ := set $Psrc $k (printf "Secret/%s" $rName) -}}{{- end -}}{{- end -}}
{{- else if not $gwOp -}}
{{- /* R0: no workload and no record, the rule before the record: this mode's Secret, else the other
       mode's (PCP-22913), refusing when both exist and disagree. */ -}}
{{- $sibObj := lookup "v1" "Secret" $ns $gwLite -}}
{{- $gen := list -}}
{{- range $k := $G -}}{{- if not (has $k $inline) -}}{{- $gen = append $gen $k -}}{{- end -}}{{- end -}}
{{- if and $nObj $sibObj -}}
{{- $od := dig "data" dict $nObj -}}
{{- $sd := dig "data" dict $sibObj -}}
{{- $differ := list -}}
{{- range $k := $gen -}}{{- if or (ne (hasKey $od $k) (hasKey $sd $k)) (ne (index $od $k | default "" | toString | b64dec) (index $sd $k | default "" | toString | b64dec)) -}}{{- $differ = append $differ $k -}}{{- end -}}{{- end -}}
{{- if $differ -}}
{{- $noRecord := "" -}}
{{- if $recOn -}}{{- $noRecord = printf " and no keys record (ConfigMap %s)" $recName -}}{{- end -}}
{{- fail (printf "mcp-stack: Secrets %s and %s both exist and hold different values for %s, and there is no gateway Deployment%s to tell which ones the gateway's data uses. Set both to the values the data was written with, or delete the one that is not in use, and run it again. %s" $gwOwn $gwLite (join ", " $differ) $noRecord $umbrella) -}}
{{- end -}}
{{- end -}}
{{- $found := $nObj -}}
{{- $foundName := $gwOwn -}}
{{- if not $found -}}{{- $found = $sibObj -}}{{- $foundName = $gwLite -}}{{- end -}}
{{- if $found -}}
{{- if and (has "AUTH_ENCRYPTION_SECRET" $gen) (not (index (dig "data" dict $found) "AUTH_ENCRYPTION_SECRET")) -}}
{{- fail (printf "mcp-stack: Secret %s exists but holds no AUTH_ENCRYPTION_SECRET, the key the gateway's stored data is encrypted with. Generating a new key here would make data stored under the old one unreadable. Name the Secret that holds the gateway's keys in mcpContextForge.existingSecret, or copy all five keys the gateway uses into Secret %s (or set them in mcpContextForge.secret) before this upgrade or reinstall. If the release has no data stored under an earlier key (for example a reinstall whose database was removed), delete Secret %s and run it again. %s" $foundName $foundName $foundName $umbrella) -}}
{{- end -}}
{{- $pFrom = "R0" -}}
{{- range $k := $gen -}}
{{- $v := index (dig "data" dict $found) $k | default "" | toString | b64dec -}}
{{- if ge (len $v) 32 -}}{{- $_ := set $P $k $v -}}{{- $_ := set $Psrc $k (printf "Secret/%s" $foundName) -}}{{- end -}}
{{- end -}}
{{- end -}}
{{- else -}}
{{- /* PCP-27253 D (pm final ruling 2026-10-26): the option named, no gateway Deployment and no record (a
       reinstall, GitOps among them). Each chart Secret is ABSENT, KEYLESS (none of the five keys: the chart
       renders only non-key configuration while the option is named) or KEYED (at least one), as a whole. A
       KEYLESS Secret carries no keys, so it is not compared. A KEYED one carries all five, from this mode's
       Secret first: two KEYED Secrets must agree on every key (a key one side lacks counts), the carrier must
       hold AUTH_ENCRYPTION_SECRET, and the option's Secret must be visible and hold the carrier's values on
       every key the carrier holds (D2: the chart never moves to an operator Secret with other values). */ -}}
{{- $keyed := list -}}
{{- range $n := list $gwOwn $gwLite -}}
{{- $d := dig "data" dict (index $chartObjs $n) -}}
{{- $has := false -}}
{{- range $k := $G -}}{{- if hasKey $d $k -}}{{- $has = true -}}{{- end -}}{{- end -}}
{{- if $has -}}{{- $keyed = append $keyed $n -}}{{- end -}}
{{- end -}}
{{- if $keyed -}}
{{- $remedy := printf "Set Secret %s to the values the gateway's data uses; or, if a key the data uses is missing from the kept chart Secret, restore it there; or, if no data uses the kept chart Secret's values, delete that Secret; or unset mcpContextForge.existingSecret and set all five keys under mcpContextForge.secret. Then run it again. %s" $gwOp $umbrella -}}
{{- $cName := first $keyed -}}
{{- $cd := dig "data" dict (index $chartObjs $cName) -}}
{{- if eq (len $keyed) 2 -}}
{{- $od := dig "data" dict (index $chartObjs $gwLite) -}}
{{- $differ := list -}}
{{- range $k := $G -}}{{- if or (ne (hasKey $cd $k) (hasKey $od $k)) (ne (index $cd $k | default "" | toString | b64dec) (index $od $k | default "" | toString | b64dec)) -}}{{- $differ = append $differ $k -}}{{- end -}}{{- end -}}
{{- if $differ -}}
{{- fail (printf "mcp-stack: mcpContextForge.existingSecret names Secret %s, there is no gateway Deployment and no keys record, and Secrets %s and %s, kept from an earlier install, both hold the gateway's keys and disagree on %s (a key one holds and the other does not counts). This render cannot tell which values the gateway's data uses, so it cannot check Secret %s against them. %s" $gwOp $gwOwn $gwLite (join ", " $differ) $gwOp $remedy) -}}
{{- end -}}
{{- end -}}
{{- if not (hasKey $cd "AUTH_ENCRYPTION_SECRET") -}}
{{- fail (printf "mcp-stack: mcpContextForge.existingSecret names Secret %s, there is no gateway Deployment and no keys record, and Secret %s, kept from an earlier install, holds some of the gateway's keys but no AUTH_ENCRYPTION_SECRET, the key its stored data is encrypted with, so this render cannot check Secret %s against it. %s" $gwOp $cName $gwOp $remedy) -}}
{{- end -}}
{{- if not $xObj -}}
{{- fail (printf "mcp-stack: mcpContextForge.existingSecret names Secret %s, which cannot be found, and Secret %s, kept from an earlier install (there is no gateway Deployment and no keys record), holds the gateway's keys, which its data may be written with. This render cannot compare them, so it stops rather than let the gateway start on other keys. %s" $gwOp $cName $remedy) -}}
{{- end -}}
{{- $xd := dig "data" dict $xObj -}}
{{- $bad := list -}}
{{- range $k := $G -}}{{- if and (hasKey $cd $k) (ne (index $cd $k | toString | b64dec) (index $xd $k | default "" | toString | b64dec)) -}}{{- $bad = append $bad $k -}}{{- end -}}{{- end -}}
{{- if $bad -}}
{{- fail (printf "mcp-stack: mcpContextForge.existingSecret names Secret %s, and Secret %s, kept from an earlier install (there is no gateway Deployment and no keys record), holds different values for %s. Moving to an operator Secret with other values would change the gateway's keys, and AUTH_ENCRYPTION_SECRET encrypts its stored data (re-keying is a separate operation). %s" $gwOp $cName (join ", " $bad) $remedy) -}}
{{- end -}}
{{- end -}}
{{- end -}}
{{- /* PCP-27253, rule A: a key whose previous value comes from one chart Secret, while the other chart Secret
       was written by a later render (a greater keys-generation stamp) and holds another value for it, refuses.
       That is the state a helm rollback leaves after a lite/full switch: the rolled-back Secret is back in use
       with older values, and the kept Secret of the other mode holds the newer ones the data may be written
       with. Keeping P would write the older values over the newer. Keys set inline, and keys read from an
       operator's source (R3 and D2 compare those), are outside the rule. */ -}}
{{- if or (eq $pFrom "M") (eq $pFrom "R") -}}
{{- $newer := list -}}
{{- range $k := $G -}}
{{- $s := index $Psrc $k | default "" | toString -}}
{{- $c := trimPrefix "Secret/" $s -}}
{{- if and (not (has $k $inline)) (hasPrefix "Secret/" $s) (or (eq $c $gwOwn) (eq $c $gwLite)) -}}
{{- $o := $gwOwn -}}{{- if eq $c $gwOwn -}}{{- $o = $gwLite -}}{{- end -}}
{{- $od := dig "data" dict (index $chartObjs $o) -}}
{{- if and (gt (index $gens $o) (index $gens $c)) (hasKey $od $k) (ne (index $od $k | toString | b64dec) (index $P $k | toString)) -}}
{{- $newer = append $newer (list $k $c $o) -}}
{{- end -}}
{{- end -}}
{{- end -}}
{{- if $newer -}}
{{- /* Named one pair of Secrets at a time (P's keys normally come from one Secret). */ -}}
{{- $c := index (first $newer) 1 -}}{{- $o := index (first $newer) 2 -}}
{{- $nk := list -}}
{{- range $e := $newer -}}{{- if eq (index $e 1) $c -}}{{- $nk = append $nk (index $e 0) -}}{{- end -}}{{- end -}}
{{- $readFrom := "the pods read it" -}}
{{- if eq $pFrom "R" -}}{{- $readFrom = "the keys record gives it" -}}{{- end -}}
{{- fail (printf "mcp-stack: Secret %s was written by a later render than Secret %s, and holds another value for %s (%s from Secret %s, keys generation %d; Secret %s is at %d). That is what a helm rollback leaves after a lite/full switch: it re-applies an older revision's Secret, so the older values are back in use, while the gateway's data may be written with the newer ones. This render cannot tell which ones the data uses, and it would write the older ones over the newer. If the data uses the newer values, set each of those keys in Secret %s to its value in Secret %s (or set it under mcpContextForge.secret), and run it again. If it uses the values in Secret %s, delete Secret %s, or set those keys in it to the same values, and run it again. %s" $o $c (join ", " $nk) $readFrom $c (index $gens $c) $o (index $gens $o) $c $o $c $o $umbrella) -}}
{{- end -}}
{{- end -}}
{{- /* The rules, with M or R: an operator's value on either side (R3, D2), or a copy between the chart's
       own Secrets (R1/R2). Chart-owned means the two key Secrets the charts generate, by name. */ -}}
{{- if or (eq $pFrom "M") (eq $pFrom "R") -}}
{{- $ownedSrc := list (printf "Secret/%s" $gwOwn) (printf "Secret/%s" $gwLite) -}}
{{- $opKeys := list -}}
{{- range $k := $G -}}{{- if and (hasKey $Psrc $k) (not (has (index $Psrc $k) $ownedSrc)) -}}{{- $opKeys = append $opKeys $k -}}{{- end -}}{{- end -}}
{{- $prevRead := printf "the gateway's pods (Deployment %s) read" $mName -}}
{{- $prevDiffer := printf "the gateway's pods (Deployment %s) read different values now" $mName -}}
{{- $prevValues := "the values the pods read" -}}
{{- if eq $pFrom "R" -}}
{{- $prevRead = printf "the release's keys record (ConfigMap %s; no gateway Deployment exists) gives" $recName -}}
{{- $prevDiffer = printf "the values recorded for this release (ConfigMap %s names Secret %s, and no gateway Deployment exists) are different" $recName $rName -}}
{{- $prevValues = "the recorded values" -}}
{{- end -}}
{{- if or $gwOp $opKeys -}}
{{- $bad := list -}}
{{- range $k := $G -}}
{{- if not (has $k $inline) -}}
{{- $p := index $P $k | default "" | toString -}}
{{- $n := index $N $k | default "" | toString -}}
{{- if or (not $p) (not $n) (ne $p $n) (and (not $gwOp) (lt (len $n) 32)) -}}{{- $bad = append $bad $k -}}{{- end -}}
{{- end -}}
{{- end -}}
{{- if $bad -}}
{{- $from := list -}}
{{- range $k := $bad -}}{{- $from = append $from (printf "%s from %s" $k (index $Psrc $k | default "nowhere")) -}}{{- end -}}
{{- if $gwOp -}}
{{- fail (printf "mcp-stack: mcpContextForge.existingSecret names Secret %s, and %s: %s. Moving to an operator Secret with other values would change the gateway's keys, and AUTH_ENCRYPTION_SECRET encrypts its stored data (re-keying is a separate operation). Copy %s into Secret %s, or revert mcpContextForge.existingSecret to what it was. %s" $gwOp $prevDiffer (join "; " $from) $prevValues $gwOp $umbrella) -}}
{{- else -}}
{{- /* With no Deployment the record's Secret is not proven newer: a failed upgrade can have written the Secret
       this render uses after it (design addendum 3), so that remedy is named too. */ -}}
{{- $alt := "" -}}
{{- if and (eq $pFrom "R") $nObj -}}{{- $alt = printf " If Secret %s holds the values the gateway's data uses (a failed upgrade wrote it), set Secret %s to them instead, and run it again." $nName $rName -}}{{- end -}}
{{- fail (printf "mcp-stack: %s %s, values the operator owns, and Secret %s, which this render uses, does not hold the same values (at least 32 characters, or this chart replaces them) for %s. The chart never copies an operator's values. Copy them into Secret %s before this upgrade (if it is not part of the release yet: upgrade once with mcpContextForge.existingSecret naming a Secret that holds those five values, copy them into Secret %s, then unset the option), or name such a Secret in mcpContextForge.existingSecret, or set the five under mcpContextForge.secret.%s %s" $prevRead (join "; " $from) $nName (join ", " $bad) $nName $nName $alt $umbrella) -}}
{{- end -}}
{{- end -}}
{{- else -}}
{{- $weak := list -}}
{{- range $k := $G -}}{{- if and (not (has $k $inline)) (lt (len (index $P $k | default "" | toString)) 32) -}}{{- $weak = append $weak $k -}}{{- end -}}{{- end -}}
{{- if $weak -}}
{{- $from := list -}}
{{- range $k := $weak -}}{{- $from = append $from (printf "%s from %s" $k (index $Psrc $k | default "nowhere")) -}}{{- end -}}
{{- fail (printf "mcp-stack: %s %s, and these are missing or shorter than 32 characters: %s. This chart generates a missing key and replaces one that short (PCP-20165), which would change the gateway's keys, and AUTH_ENCRYPTION_SECRET encrypts its stored data. Set each of them under mcpContextForge.secret (to its current value; a key the pods read no value for takes the one you set), and keep it set on every later upgrade: a value set there is used as given. Under tibco-cp-mcp-hub that is tp-mcp-gateway.mcp-stack.mcpContextForge.secret.<KEY>." $prevRead (join "; " $from) (join ", " $weak)) -}}
{{- end -}}
{{- end -}}
{{- end -}}
{{- /* A pre-* migration hook runs before the main manifests, so on a render that changes where the keys
       come from it would run against the old source. */ -}}
{{- $hook := .Values.migration.hookPhase | default "post-install,post-upgrade" | toString -}}
{{- /* Only the phase of this operation counts: post-install,pre-upgrade runs the Job before the main manifests
       on an upgrade only, pre-install,post-upgrade on an install only. */ -}}
{{- $phases := splitList "," (nospace $hook) -}}
{{- $preNow := or (and .Release.IsInstall (has "pre-install" $phases)) (and .Release.IsUpgrade (has "pre-upgrade" $phases)) -}}
{{- if and .Values.migration.enabled $preNow -}}
{{- $moved := list -}}
{{- range $k := $G -}}{{- if and (hasKey $Psrc $k) (ne (index $Psrc $k) (printf "Secret/%s" $nName)) -}}{{- $moved = append $moved $k -}}{{- end -}}{{- end -}}
{{- if $moved -}}
{{- fail (printf "mcp-stack: migration.hookPhase is %s, a pre-* phase, and this render changes where the gateway reads %s from (to Secret %s). The migration Job would run before that source is written. Run this upgrade with the default hookPhase (post-install,post-upgrade), then set it back. %s" $hook (join ", " $moved) $nName $umbrella) -}}
{{- end -}}
{{- /* PCP-27253 E (pm ruling 2026-10-26): the Job reads the chart's Secret as it is before this render is
       applied. A key it does not already hold with the value this render gives the gateway (a first install,
       a key generated or rotated here, a render that cannot see the cluster), or whose value differs from the
       one the gateway ran with (any inline rotation, judged on every live Deployment; a key set inline that a
       live Deployment reads from a source this render cannot compute counts, since that value is unknown),
       refuses. With mcpContextForge.existingSecret named the Job and the gateway read the same operator Secret,
       so they cannot differ, unless that Secret cannot be found in a render that sees the cluster: the Job would
       then run with none of the keys. */ -}}
{{- if and $gwOp (not $xObj) (include "mcp-stack.clusterVisible" .) -}}
{{- fail (printf "mcp-stack: migration.hookPhase is %s, a pre-* phase, so the migration Job runs before this render's objects are applied, and Secret %s, named in mcpContextForge.existingSecret, cannot be found: the Job would migrate with none of the gateway's keys. Create Secret %s with the five keys first, or run this install or upgrade with the default hookPhase (post-install,post-upgrade). %s" $hook $gwOp $gwOp $umbrella) -}}
{{- end -}}
{{- if not $gwOp -}}
{{- $stale := list -}}
{{- range $k := $G -}}
{{- $want := "" -}}
{{- if has $k $inline -}}{{- $want = index $gsec $k | toString -}}{{- else if hasKey $P $k -}}{{- $want = index $P $k | toString -}}{{- end -}}
{{- $rot := false -}}
{{- range $d := $live -}}
{{- $m := index $d 1 -}}
{{- if or (hasKey $m.unc $k) (and (hasKey $m.val $k) (ne (index $m.val $k | toString) $want)) -}}{{- $rot = true -}}{{- end -}}
{{- end -}}
{{- if and (not $live) $rName (hasKey $R $k) (ne (index $R $k | toString) $want) -}}{{- $rot = true -}}{{- end -}}
{{- if or (not $want) (ne (index $N $k | default "" | toString) $want) $rot -}}{{- $stale = append $stale $k -}}{{- end -}}
{{- end -}}
{{- if $stale -}}
{{- fail (printf "mcp-stack: migration.hookPhase is %s, a pre-* phase, so the migration Job runs before Secret %s is written, and for %s that Secret does not already hold the value this render gives the gateway, or that value differs from the one the gateway ran with (a first install, a key generated or rotated in this render, or a render that cannot see the cluster). The Job would migrate with other keys than the gateway runs with. Run this install or upgrade with the default hookPhase (post-install,post-upgrade), then set it back; or name a Secret you create beforehand in mcpContextForge.existingSecret. %s" $hook $nName (join ", " $stale) $umbrella) -}}
{{- end -}}
{{- end -}}
{{- end -}}
{{- /* 2B, the record this render writes: the option's Secret; else the chart's Secret once it holds P's
       values on every key not set inline (with neither M nor R it is written now); until then the
       Secret the values come from (two-phase). A record naming a chart Secret that cannot be found counts
       as no record here, unless it names the Secret this render writes (design addendum 7). */ -}}
{{- $record := $nName -}}
{{- if and $recOn (not $gwOp) (or (eq $pFrom "M") (eq $pFrom "R")) -}}
{{- $same := true -}}
{{- range $k := $G -}}{{- if and (not (has $k $inline)) (or (not (hasKey $N $k)) (ne (index $N $k | toString) (index $P $k | default "" | toString))) -}}{{- $same = false -}}{{- end -}}{{- end -}}
{{- if not $same -}}
{{- if and $rName (or $rObj (eq $rName $nName)) -}}
{{- $record = $rName -}}
{{- else -}}
{{- /* No record yet: the Secret the pods read every key not set inline from (with a value the operator
       owns, R3 has already made the chart's Secret hold them, so only the chart's Secrets get here). Pods
       that read them from both leave no one Secret that holds them all, so nothing is recorded. */ -}}
{{- $srcs := list -}}
{{- $from := list -}}
{{- range $k := $G -}}{{- if and (not (has $k $inline)) (hasKey $Psrc $k) -}}{{- $srcs = append $srcs (index $Psrc $k | toString) -}}{{- $from = append $from (printf "%s from %s" $k (index $Psrc $k)) -}}{{- end -}}{{- end -}}
{{- if gt (len ($srcs | uniq)) 1 -}}
{{- fail (printf "mcp-stack: the gateway's pods (Deployment %s) read the generated keys from more than one Secret (%s), and this release has no keys record (ConfigMap %s) yet, so no one Secret holds the values they read. Copy those values into Secret %s, the one this render uses, and run it again, or set the five under mcpContextForge.secret; a Secret %s created by hand also needs the label app.kubernetes.io/managed-by=Helm and the annotations meta.helm.sh/release-name=%s and meta.helm.sh/release-namespace=%s, or Helm refuses to adopt it. %s" $mName (join "; " $from) $recName $nName $nName .Release.Name $ns $umbrella) -}}
{{- end -}}
{{- $record = trimPrefix "Secret/" (first $srcs | default "" | toString) -}}
{{- end -}}
{{- end -}}
{{- end -}}
{{- /* NEW-A rule 1 (pm ruling, design addendum 2): while this render leaves the record on another Secret than
       the one it writes (the keys move between Secrets), a key set inline to another value than the pods read
       (or than the record gives) refuses: a later render could read the older value back from the record's
       Secret. An inline value equal to that one renders. A key counts only when that older value exists and
       can be computed (pm ruling on NEW-E, design addendum 4). The value the record's Secret holds for it is
       the one a later render in that Secret's mode reads (pm rulings on cross-review r7 and NEW-J), so an
       inline value other than that one refuses too, naming that Secret and the key (setting the key there to
       the value the gateway runs with is the remedy, in one step), and so does a record's Secret that cannot
       be read (the "rule 1 unread" branch: unreachable since design addendum 7; fail closed). The charts' own
       Deployments read every key from the record's Secret while the record lags,
       so this refuses only where a Deployment was edited to read a key from elsewhere. */ -}}
{{- if and $inline (ne $record $nName) -}}
{{- $prev := $M.val -}}
{{- if eq $pFrom "R" -}}{{- $prev = $R -}}{{- end -}}
{{- $keptObj := $rObj -}}
{{- if ne $record $rName -}}{{- $keptObj = lookup "v1" "Secret" $ns $record -}}{{- end -}}
{{- $kept := dict -}}
{{- range $k, $v := (dig "data" dict ($keptObj | default dict)) -}}{{- $_ := set $kept $k ($v | toString | b64dec) -}}{{- end -}}
{{- $rot := list -}}
{{- $rotKept := list -}}
{{- $unread := list -}}
{{- range $k := $inline -}}
{{- if and (hasKey $prev $k) (not (hasKey $M.unc $k)) (ne (index $prev $k | toString) (index $gsec $k | toString)) -}}
{{- $rot = append $rot $k -}}
{{- else if not $keptObj -}}
{{- $unread = append $unread $k -}}
{{- else if and (hasKey $kept $k) (ne (index $kept $k | toString) (index $gsec $k | toString)) -}}
{{- $rotKept = append $rotKept $k -}}
{{- end -}}
{{- end -}}
{{- if $rot -}}
{{- fail (printf "mcp-stack: mcpContextForge.secret sets %s to another value than the gateway's pods read now (or than the one recorded for this release), and this render also moves the gateway's keys to Secret %s, while the keys record (ConfigMap %s) stays on Secret %s until a render sees Secret %s hold them. A later render could then read the older value back, so a key does not change while the keys move. Upgrade first with %s unset, or set to its current value (this render copies the values the pods read), then set the new value in a separate upgrade. %s" (join ", " $rot) $nName $recName $record $nName (join ", " $rot) $umbrella) -}}
{{- end -}}
{{- if $unread -}}
{{- fail (printf "mcp-stack: mcpContextForge.secret sets %s, and this render moves the gateway's keys to Secret %s, while the keys record (ConfigMap %s) stays on Secret %s, which cannot be read, so this render cannot tell which value of %s a later render in that Secret's mode would read. Re-create Secret %s with the keys the gateway runs with, and run it again. Or delete ConfigMap %s (kubectl -n %s delete configmap %s) and run it again: the render then compares with the Secret the pods read, and if that one holds another value it names the key to set there. %s" (join ", " $unread) $nName $recName $record (join ", " $unread) $record $recName $ns $recName $umbrella) -}}
{{- end -}}
{{- if $rotKept -}}
{{- fail (printf "mcp-stack: mcpContextForge.secret sets %s to another value than Secret %s holds, and this render also moves the gateway's keys to Secret %s, while the keys record (ConfigMap %s) stays on Secret %s until a render sees Secret %s hold them. A later render in that Secret's mode would read its value back. Set %s in Secret %s to the value the gateway runs with, set the same value under mcpContextForge.secret, and run it again. %s" (join ", " $rotKept) $record $nName $recName $record $nName (join ", " $rotKept) $record $umbrella) -}}
{{- end -}}
{{- end -}}
{{- /* 3: generated values on a render that cannot see the cluster. */ -}}
{{- $options := list -}}
{{- $what := list -}}
{{- $seen := or $M.found (not (empty $rName)) (not (empty $nObj)) -}}
{{- $gwKeys := include "mcp-stack.gatewayKeysToGenerate" . -}}
{{- if $gwKeys -}}
{{- $options = append $options "mcpContextForge.existingSecret" -}}
{{- $what = append $what (printf "the gateway's secrets (%s)" (join ", " (splitList " " $gwKeys))) -}}
{{- if and (not $seen) (lookup "v1" "Secret" $ns $gwLite) -}}{{- $seen = true -}}{{- end -}}
{{- end -}}
{{- if include "mcp-stack.redisAuthGenerates" . -}}
{{- $options = append $options "redis.auth.existingSecret" -}}
{{- $what = append $what "the bundled Redis password" -}}
{{- if and (not $seen) (lookup "v1" "Secret" $ns $redisOwn) -}}{{- $seen = true -}}{{- end -}}
{{- end -}}
{{- if include "mcp-stack.redisTlsGenerates" . -}}
{{- $options = append $options "redis.serverTls.existingSecret" -}}
{{- $what = append $what "the bundled Redis server certificate" -}}
{{- if and (not $seen) (lookup "v1" "Secret" $ns $redisTlsOwn) -}}{{- $seen = true -}}{{- end -}}
{{- end -}}
{{- if include "mcp-stack.nginxTlsGenerates" . -}}
{{- $options = append $options "tls.certificate.existingSecret" -}}
{{- $what = append $what "the nginx TLS certificate" -}}
{{- if and (not $seen) (lookup "v1" "Secret" $ns $nginxOwn) -}}{{- $seen = true -}}{{- end -}}
{{- end -}}
{{- if and $options (not $seen) (not (include "mcp-stack.clusterVisible" .)) -}}
{{- $target := "a Secret" -}}
{{- if gt (len $options) 1 -}}{{- $target = "Secrets" -}}{{- end -}}
{{- fail (printf "mcp-stack: this render cannot see the cluster (helm template, a client-side --dry-run, or a GitOps tool that renders with helm template), so it cannot reuse %s an installed release holds, and a value generated here would replace the installed one when the output is applied. Set %s to %s you create and keep (for an installed release, copy the current values into it first), or render with access to the cluster: helm install, helm upgrade, or --dry-run=server. %s" (join " and " $what) (join " and " $options) $target $umbrella) -}}
{{- end -}}
{{- /* PCP-27253: the keys-generation stamp secret-gateway.yaml writes on the full-mode Secret. The Secret's own
       stamp
       when it already holds exactly the values this render writes and that stamp is above the lite Secret's
       (an upgrade that changes nothing changes nothing); else one above the greater of the two. None when the
       Secret holds none of the keys (the option names a Secret), or when the render cannot see the cluster
       (it cannot read the stamps, and with nothing to generate the guard above has not probed). */ -}}
{{- $gen := "" -}}
{{- if not $gwOp -}}
{{- $seen := or $M.found $rName (index $chartObjs $gwOwn) (index $chartObjs $gwLite) -}}
{{- if or $seen (include "mcp-stack.clusterVisible" .) -}}
{{- $same := not (empty (index $chartObjs $gwOwn)) -}}
{{- range $k := $G -}}
{{- $w := "" -}}
{{- if has $k $inline -}}{{- $w = index $gsec $k | toString -}}{{- else if hasKey $P $k -}}{{- $w = index $P $k | toString -}}{{- end -}}
{{- if or (not $w) (not (hasKey $N $k)) (ne (index $N $k | toString) $w) -}}{{- $same = false -}}{{- end -}}
{{- end -}}
{{- $gOwn := index $gens $gwOwn -}}{{- $gOther := index $gens $gwLite -}}
{{- if and $same (gt $gOwn $gOther) -}}{{- $gen = toString $gOwn -}}{{- else -}}{{- $gen = toString (add1 (max $gOwn $gOther)) -}}{{- end -}}
{{- end -}}
{{- end -}}
{{- $_ := set . "mcpStackGatewayKeys" (dict "P" $P "record" $record "gen" $gen) -}}
{{- end -}}
{{- end -}}

{{- /*
  PCP-27259: the tool-invocation RED metrics switches, resolved ONCE per template from
  global.otel.metrics. Every key falls back to the chart default, because a
  `helm upgrade --reuse-values` (the Hub's upgrade path) replays an older release's values that
  carry no such block, and push must still come on. Returns JSON (read it with fromJson):
    push       OTLP push on      (enabled, default true)   — Data Plane placement only
    scrape     scrape port on    (scrape.enabled, default false) — Data Plane placement only
    port       scrape port       (scrape.port, default 9464)
    endpoint   endpoint override ("" = otel-userapp-metrics from the o11y-service ConfigMap)
    interval   export interval in ms (>= 1000, the gateway's own floor)
    toolId · clientLabel · allowlist   the histogram tool_id opt-in and the client label/allow-list
  "Data Plane placement" = the orchestrator injected global.cp.dataplaneId. A standalone or
  CP-platform gateway has no DP collector, so both paths stay off there.
  Booleans compare as lower-cased strings, so a --set-string "False" reads the same as false.
  >>> KEEP IN SYNC: the body is BYTE-IDENTICAL to the twin define in the other chart
      (tp-mcp-gateway.redMetrics in templates/_helpers.tpl, mcp-stack.redMetrics in
      charts/mcp-stack/templates/_helpers.tpl). A sub-chart define is not callable from the
      parent, and the sub-chart sees only global.*, which is why it reads nothing else.
*/}}
{{- define "mcp-stack.redMetrics" -}}
{{- $g := .Values.global | default dict -}}
{{- $m := dig "otel" "metrics" dict $g | default dict -}}
{{- $s := dig "scrape" dict $m | default dict -}}
{{- $c := dig "clientLabel" dict $m | default dict -}}
{{- $dp := not (empty (dig "cp" "dataplaneId" "" $g)) -}}
{{- $push := and $dp (ne (lower (toString (dig "enabled" true $m))) "false") -}}
{{- $scrape := and $dp (eq (lower (toString (dig "enabled" false $s))) "true") -}}
{{- /* Each value is validated only while the path that uses it is on, so an inert value never fails an install. */ -}}
{{- $port := int (dig "port" 9464 $s) -}}
{{- if and $scrape (or (lt $port 1) (gt $port 65535)) -}}
{{- fail (printf "global.otel.metrics.scrape.port must be a TCP port (1-65535), got %v (PCP-27259)" (dig "port" 9464 $s)) -}}
{{- end -}}
{{- $interval := int (dig "exportIntervalMs" 60000 $m) -}}
{{- if and $push (lt $interval 1000) -}}
{{- fail (printf "global.otel.metrics.exportIntervalMs must be at least 1000 (ms); the gateway refuses to start below it, got %v (PCP-27259)" (dig "exportIntervalMs" 60000 $m)) -}}
{{- end -}}
{{- toJson (dict
      "push"        $push
      "scrape"      $scrape
      "port"        $port
      "endpoint"    (toString (dig "endpoint" "" $m | default ""))
      "interval"    $interval
      "toolId"      (eq (lower (toString (dig "histogramToolId" false $m))) "true")
      "clientLabel" (eq (lower (toString (dig "enabled" false $c))) "true")
      "allowlist"   (toString (dig "allowlist" "" $c | default ""))) -}}
{{- end -}}
