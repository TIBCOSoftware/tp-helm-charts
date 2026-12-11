# BCCE CMS Chart - Overridable Values

This document lists all values that can be overridden from the base `bcce` umbrella chart when deploying the `bcce-cms` (TIBCO BusinessConnect Container Edition - ConfigStore Management Server) subchart.

## Overview

The `bcce-cms` chart can be deployed standalone or as part of the `bcce` umbrella chart. When deployed via the umbrella chart, values can be overridden in the base chart's `values.yaml` under the `bcce-cms:` section.

## Currently Configured Overrides

These values are currently overridden in the base `bcce` chart's `values.yaml`:

### Deployment Control
- `enabled: true` - Deploy the CMS service
- `replicaCount: 1` - Number of CMS pod replicas

### Global Configuration
- `global.imageCredentials.create: false` - Don't create image pull secret (use base chart's secret)

### Image Configuration
- `imageCredentials.create: false` - Don't create chart-specific registry secret

### Dependency Services
- `dependencies.bcceAus.serviceName: ""` - AUS service name override (defaults to dynamic name)

### Database Configuration
- `database.profile: "mysql"` - Spring profile / database dialect: `mysql` | `oracle` | `sqlserver` (must match the driver/url)
- `database.url: "jdbc:mysql://10.233.7.219:3306/cmshelm?useSSL=false&allowPublicKeyRetrieval=true"` - JDBC URL
- `database.driver: "com.mysql.cj.jdbc.Driver"` - Database driver
- `database.username: "root"` - Database username
- `database.password: "dGliY28xMjM="` - Database password (base64 encoded)

### Service Configuration
- `service.type: ClusterIP` - Service type (auto-changes to NodePort when external access enabled)
- `service.port: 6070` - Service port
- `service.targetPort: 6070` - Container target port
- `service.nodePort: 32001` - NodePort (when type is NodePort)

### Resource Limits
- `resources.limits.cpu: "500m"` - CPU limit
- `resources.limits.memory: "2Gi"` - Memory limit
- `resources.requests.cpu: "250m"` - CPU request
- `resources.requests.memory: "512Mi"` - Memory request

## All Available Values

Complete list of all values that can be overridden, organized by category:

### 1. Global Configuration

```yaml
bcce-cms:
  global:
    # Namespace override (defaults to release namespace)
    namespace: "helm-test"
    
    # BCCE instance name for multi-tenant deployments
    instanceName: ""
    
    # Common labels for all resources
    labels: {}
    
    # Common annotations for all resources
    annotations: {}
    
    # Global image tag - applies to all BCCE services if set
    # Priority: Local image.tag > global.imageTag > Chart.AppVersion
    imageTag: ""
    
    # Global image registry - applies to all BCCE services if set
    imageRegistry: ""
    
    # External hostname for accessing BCCE services from outside cluster
    externalHost: ""
    
    # External access configuration for NodePort services
    externalAccess:
      enabled: false
      services:
        bcceCms:
          enabled: false
          nodePort: 32001
    
    # Global image pull secrets configuration
    imageCredentials:
      create: false
      registry: "10.233.7.219:443"
      username: ""
      password: ""
      email: "noreply@example.com"
```

### 2. Image Configuration

```yaml
bcce-cms:
  image:
    repository: "10.233.7.219:443/bcce-cms"
    tag: "1.6.1.004"
    pullPolicy: IfNotPresent
    pullSecrets: []
```

### 3. Image Registry Credentials

```yaml
bcce-cms:
  imageCredentials:
    create: true
    registry: "10.233.7.219:443"
    username: "myuser"
    password: "Tibco@123"
    email: "noreply@example.com"
```

### 4. Replica Count

```yaml
bcce-cms:
  replicaCount: 1
```

### 5. Name Overrides

```yaml
bcce-cms:
  nameOverride: ""
  fullnameOverride: ""
```

### 6. Service Dependencies

```yaml
bcce-cms:
  dependencies:
    # BCCE AUS dependency (disabled — AUS merged into bcce-cms)
    bcceAus:
      installChart: false
      enabled: false
      serviceName: "bcce-cms"
      servicePort: 6070
      healthPath: "/cms/v1/serverInfo/status"
      retryInterval: 5
      image:
        repository: "busybox"
        tag: "1.35"
        pullPolicy: IfNotPresent
      resources:
        limits:
          cpu: 100m
          memory: 128Mi
        requests:
          cpu: 50m
          memory: 64Mi
    
    # Schema initialization dependency
    <!-- Schema initialization support removed -->
      enabled: true
      checkTable: "BC_AS_VERSION_INFO"
      timeout: 600
      retryInterval: 5
      image:
        repository: "<REGISTRY_HOST>:<REGISTRY_PORT>/bcce-helper-utility"
        tag: "1.8.0"
        pullPolicy: IfNotPresent
      resources:
        limits:
          cpu: 100m
          memory: 128Mi
        requests:
          cpu: 50m
          memory: 64Mi
```

### 7. Database Configuration

```yaml
bcce-cms:
  database:
    # JDBC connection
    url: "jdbc:mysql://10.233.7.219:3306/cmshelm?useSSL=false&allowPublicKeyRetrieval=true"
    driver: "com.mysql.cj.jdbc.Driver"
    username: "root"
    password: "dGliY28xMjM="
    
    # Connection settings
    showSql: false
    hikariPoolSize: 10
    connectionTimeout: 30
    maxWaitTime: 300
    
    # Database connectivity check
    connectivity:
      enabled: true
      image: "<REGISTRY_HOST>:<REGISTRY_PORT>/bcce-helper-utility:1.8.0"
      imagePullPolicy: IfNotPresent
      timeout: 30
      retries: 3
      resources:
        limits:
          cpu: 100m
          memory: 128Mi
        requests:
          cpu: 50m
          memory: 64Mi
    
    # Database info for NOTES.txt
    config:
      type: "mysql"
      hostname: "10.233.7.219"
      port: 3306
      databasename: "cmshelm"
```

### 8. Elasticsearch / OpenSearch Configuration

**BCCE-6042: this moved OFF `bcce-cms.elasticsearch.*` onto `global.search.*` in the
umbrella's own `values.yaml`** (renamed again from `global.elasticsearch` by BCCE-5706 —
values tier only). bcce-cms is the sole consumer of search connectivity on 1.8.0, but the
connection tier now matches `global.database` above — set it at the umbrella level, not under
`bcce-cms:`. A leftover `bcce-cms.elasticsearch.*` key now fails the render loudly
(`bcceCommon.assertRemovedValues`) instead of being silently ignored or silently overridden.

> **BCCE-6140 (P3) note on naming.** The values tier below barely changed by this ticket —
> `global.search.*` was already `search`-namespaced by BCCE-5706. What changed underneath it is
> the **wire-level** ConfigMap keys and Java `@Value` property names those fields feed:
> `elasticsearch_*`/`elasticsearch.*` gained a `search_*`/`search.*` twin (dual-emitted, not
> replaced — old names keep working through 1.8.0). That renaming is invisible from this values
> block; it only matters if you read the chart's templates or CMS's own Java directly.

```yaml
global:
  search:
    # Transaction store: elasticsearch | opensearch | rdbms (BCCE-6370). With rdbms every
    # other key in this block is ignored and no search Secret/probe/mTLS volume is rendered;
    # in cp mode rdbms is implied by attaching no Search Resource.
    searchType: "elasticsearch"
    # Elasticsearch/OpenSearch host. Required for elasticsearch/opensearch —
    # check-search-connectivity fails loudly if this is blank.
    host: "10.233.7.219"
    # Port (default: 9200)
    port: "9200"
    # Connection scheme: http | https. RENAMED from the old `schema` field
    # (values-tier only — the underlying ConfigMap key/Java property are frozen
    # as elasticsearch_schema / elasticsearch.schema, because ElasticSearchConfig/
    # OpenSearchConfig bind that property with NO default; BCCE-6140 dual-emits a
    # search_scheme/search.scheme alias alongside it instead of renaming it).
    scheme: "http"
    # Credentials. PLAIN TEXT, end to end (BCCE-5989/5992) — do NOT
    # pre-base64-encode; CMS no longer decodes this value.
    username: "tas"
    password: "tas123"
    # BCCE-6140 (design D1/D2/H-D2) — `keystore`/`keystorePassword`/`type` are all RETIRED
    # OUTRIGHT, not merely OpenSearch-only as BCCE-5706 left them. PEM is now the only trust
    # mechanism on BOTH engines (see caCertSecretKey/mtlsEnabled/validateCertificate/
    # includeSystemTrust below); the JKS load and OpenSearchClient's ESType switch these three
    # drove are deleted, and setting any of the three to any value now hard-fails the render
    # (bcceCommon.assertRemovedGlobals), naming the per-arm migration (see below).
    #
    # Set to "false" to skip SSL host verification (applies to https, both engines now).
    # RENAMED from opensearchSslHostVerification (values tier only — the wire-level
    # opensearch_ssl_host_verification/elasticsearch_ssl_host_verification ConfigMap keys, and
    # now also search_hostname_verification, BCCE-6140, stay dual-emitted). Independent of
    # validateCertificate/mtlsEnabled below — this checks the certificate's HOSTNAME, not
    # whether the chain is trusted.
    hostnameVerification: "false"
    # Index name — AND the switch that selects the index MODE (BCCE-5706/BCCE-6044). Blank
    # (the default) selects the legacy ROLLING index (hardcoded prefix + tenant subId + monthly
    # rollover); a non-blank value selects FIXED mode, where this is the complete, static index
    # name shared across all tenants (no subId/rollover suffix ever appended). There is no
    # separate fixedIndexMode flag any more — see values.yaml's own comment for the full
    # behavior change before setting this.
    index: ""
    # Auth mode for the search client: basic | apiKey. ES9 only (BCCE-6043) —
    # OpenSearch has no API-Key authenticator before version 3.7, so
    # authMode=apiKey with searchType=opensearch fails loudly instead of
    # running an unauthenticated or mis-authenticated client (D4 — OpenSearch is
    # basic-auth only in BCCE, permanently, not a temporary gap).
    authMode: "basic"
    # API-Key credential pair, ES9 only (BCCE-6043). Required when authMode is
    # "apiKey", ignored otherwise. Secret-file-only — no ConfigMap/env-var
    # override path, same treatment as username/password.
    apiKeyId: ""
    apiKey: ""
    # A THIRD, distinctly-named API-Key property (BCCE-5706) — if set, used directly as the
    # header value and apiKeyId/apiKey above are ignored entirely; otherwise the
    # concatenate-and-encode fallback fires. For an operator who already has ES's own combined
    # `encoded` token (returned alongside id/key by POST /_security/api_key).
    apiKeyEncoded: ""
    # BCCE-5706 (extended to OpenSearch by BCCE-6140) — genuine mutual TLS, replacing the
    # legacy JKS mechanism outright on BOTH engines. Gates ONLY the two mtlsClient*SecretKey
    # fields below — the CA cert (caCertSecretKey) is usable with or without this.
    mtlsEnabled: false
    # The one Secret bundling ALL THREE cert-material data keys below (CA cert / client
    # private key / client cert). Required whenever mtlsEnabled=true OR caCertSecretKey is
    # set. Reference mode (below) assumes this Secret ALREADY EXISTS — the chart only ever
    # points at it. See "Supplying search TLS material" below for the alternative, chart-owned
    # create mode.
    certSecretName: ""
    # Data key, within certSecretName, holding the CA certificate (PEM X.509) — the
    # custom/private-CA or self-signed trust anchor. Optional with or without mtlsEnabled —
    # this is what makes "one-way TLS with a custom trust anchor, no client identity" a real,
    # supported state distinct from full mutual TLS. A file with MULTIPLE concatenated PEM
    # certificates (CA rotation, a full chain) is fully supported (BCCE-6140 design §4.2) —
    # every certificate in it is loaded, not just the first.
    caCertSecretKey: ""
    # Data key, within certSecretName, holding the client's PRIVATE KEY. PKCS8 ONLY,
    # UNENCRYPTED, no password field exposed — PKCS1 (openssl genrsa's default output) and
    # encrypted PKCS8 both fail loudly at pod startup naming the expected format. Required
    # together with mtlsClientCertSecretKey below ONLY when mtlsEnabled=true; setting either
    # while mtlsEnabled=false fails loudly at render time rather than being silently ignored.
    mtlsClientPrivateKeySecretKey: ""
    # Data key, within certSecretName, holding the client CERTIFICATE (PEM X.509). Same
    # requiredness rule as mtlsClientPrivateKeySecretKey above.
    mtlsClientCertSecretKey: ""
    # "true" = perform real certificate-chain (PKIX) validation and reject an untrusted
    # certificate; "false" = SKIP CERTIFICATE VALIDATION ENTIRELY — accept any certificate
    # presented (a curl -k equivalent). Independent of hostnameVerification above — this is
    # chain trust, not hostname matching.
    validateCertificate: false
    # Only meaningful when validateCertificate=true AND a CA cert is configured. "true"
    # (additive, the DEFAULT) also trusts the JDK's default CAs alongside the custom one;
    # "false" (exclusive) trusts only the custom CA.
    includeSystemTrust: true
    # Refresh policy for AuditSafe transaction writes (ES7/ES8/ES9/OpenSearch):
    # WAIT_UNTIL (default, read-after-write visibility) | NONE (best throughput) |
    # IMMEDIATE (refresh per write). An invalid value falls back to WAIT_UNTIL.
    refreshPolicy: WAIT_UNTIL
```

**`hostnameVerification` (BCCE-5706/BCCE-6048/BCCE-6140) is a live switch on BOTH engines
now.** It used to be carried forward unrenamed from the retired chart-local block, with a
ConfigMap-key/Spring-property name mismatch that meant the value set here never reached
`ElasticSearchConfig`/`OpenSearchConfig` (BCCE-6048 fixed the mismatch by dual-emitting under
both the frozen key and the one the code actually binds). Default `"false"` — matches the Java
client's long-standing effective behavior. On OpenSearch specifically, `type: Cert` used to
hardcode this off unconditionally (BCCE-6140 D2 retires that switch); every deployment that
does not explicitly set `hostnameVerification: true` migrates to identical behavior.

**`refreshPolicy` (BCCE-6306) tunes AuditSafe transaction-write visibility vs. throughput.**
Native-only (no CP-resource equivalent), read in every install mode. It is dual-emitted into the
`bcce-cms` ConfigMap as `search_refresh_policy`/`elasticsearch_refresh_policy` (BCCE-6140 twin
convention) and bound by the write DAOs via `@Value("${search.refresh.policy:${elasticsearch.refresh.policy:WAIT_UNTIL}}")`.
`WAIT_UNTIL` (default) blocks each write until it is searchable — read-after-write visibility for
the audit trail, bounded by `index.refresh_interval` (~1s); `NONE` gives best throughput (searchable
at the next scheduled refresh); `IMMEDIATE` forces a refresh per write. The chart never emits a blank
value, and CMS falls back to `WAIT_UNTIL` (with a WARN) on any unrecognised value.

**`type` (`noCert`/`Cert`) and `keystorePassword` are RETIRED, BCCE-6140.** PEM is now the only
trust mechanism on both engines (D1) — set `scheme: https` + `caCertSecretKey` +
`validateCertificate: true` for what `type: Cert` used to provide, adding
`hostnameVerification: false` to reproduce its (lax) hostname behavior exactly, or leaving it
on (the new default) to close that gap — see the design's §3.2 for the full per-arm migration
table. Converting an existing JKS truststore to the PEM anchor this now expects:
```bash
keytool -exportcert -alias <alias> -keystore truststore.jks -storepass <pw> -rfc -file ca.crt
```
Setting either field to any value now hard-fails the render, printing this same conversion
command.

**`authMode`, `apiKeyId`, `apiKey`, `apiKeyEncoded` (BCCE-6043/BCCE-5706).** `authMode` selects
the search client's credential mechanism: `basic` (default, unchanged behavior) or `apiKey`
(ES9 only — attaches a static `Authorization: ApiKey <token>` header instead of Basic
credentials). Setting `authMode: apiKey` with `searchType: opensearch` fails loudly, both at
`helm template` time and again at pod startup, rather than silently starting an unauthenticated
or wrongly-authenticated OpenSearch client — OpenSearch has no API-Key authenticator before
version 3.7, BCCE's client library targets the 2.x line, and OpenSearch is basic-auth only in
BCCE **by policy** (BCCE-6140 D4), not a temporary gap. `apiKeyId`/`apiKey` are required when
`authMode` is `apiKey` and are otherwise ignored; like `username`/`password`, they are
Secret-file-only with no ConfigMap/env-var override path. `apiKeyEncoded`, if set, is used
directly as the token and `apiKeyId`/`apiKey` are ignored entirely.

**Genuine mutual TLS and private-CA trust, on BOTH engines now (BCCE-5706, extended to
OpenSearch by BCCE-6140).** `mtlsEnabled`/`certSecretName`/`caCertSecretKey`/
`mtlsClientPrivateKeySecretKey`/`mtlsClientCertSecretKey`/`validateCertificate`/
`includeSystemTrust` replace the legacy JKS keystore mechanism entirely — PEM material only,
parsed in Java by the shared `SearchSslSupport` core, no openssl/keytool dependency in any
image. Before BCCE-6140, OpenSearch had none of this (self-signed and private-CA HTTPS were
simply broken there under Helm); now all four clients (`src/main`, `es8`, `es9`,
`opensearch`) go through the same code.

#### Supplying search TLS material

The Secret named by `certSecretName` is, by default, assumed to **already exist** — the chart
only ever points at it (**reference mode**, both install modes):
```bash
kubectl create secret generic my-search-certs \
  --from-file=ca.crt=./ca.crt \
  --from-file=client.key=./client.key \
  --from-file=client.crt=./client.crt
```
```yaml
global:
  search:
    certSecretName: "my-search-certs"
    caCertSecretKey: "ca.crt"
    mtlsClientPrivateKeySecretKey: "client.key"   # mTLS only
    mtlsClientCertSecretKey: "client.crt"         # mTLS only
```

Standalone installs can alternatively have the chart build this Secret itself from
`--set-file` content (**create mode**, BCCE-6140 design §5.3 — the same convenience the old,
now-retired JKS truststore path used to offer, so removing JKS is not a net downgrade for
air-gapped/standalone installs):
```bash
helm install ... \
  --set global.search.validateCertificate=true \
  --set bcce-cms.secrets.searchCert.create=true \
  --set-file bcce-cms.secrets.searchCert.caCert=./ca.crt \
  --set-file bcce-cms.secrets.searchCert.clientKey=./client.key \
  --set-file bcce-cms.secrets.searchCert.clientCert=./client.crt
```
```yaml
bcce-cms:
  secrets:
    searchCert:
      name: "bcce-cms-search-cert"
      create: false
      caCert: ""
      clientKey: ""
      clientCert: ""
      keys:
        caCert: "caCert"
        clientKey: "clientKey"
        clientCert: "clientCert"
```
Create mode is **standalone-only** — in cp mode a credential is always a Secret *reference*
CP hands you, never a value Helm can write into a new Secret, so `create: true` in cp mode
fails the render. Setting both `certSecretName` and `create: true` also fails the render — one
unambiguous source. When `create: true`, `certSecretName` resolves to the chart-created
Secret's name and the three `*SecretKey` values default to `caCert`/`clientKey`/`clientCert`.

### 9. BCCE Configuration

```yaml
bcce-cms:
  bcce:
    # REST API rate limiting
    rest:
      rateLimit: 3
    
    # Installation configuration
    installation:
      prefix: "BCCE"
      name: "BCCE_Instance"
    
    # Admin settings
    admin:
      pwdExpiredMonth: 6
```

### 10. CMS Service Configuration

```yaml
bcce-cms:
  cms:
    # Server configuration
    server:
      port: 6070
    
    # Features
    disableUac: false
    
    # Swagger UI
    swagger:
      enabled: false
    
    # ConfigStore settings
    configStore:
      dbstore:
        cache:
          disableForQaAutomation: false

    # ForesightREST — the validation engine behind PMP's Self-Validation Tool
    fsRest:
      baseUrl: ""   # blank -> http://{instance}-fsrest.{namespace}.svc.cluster.local:8080/ForesightREST
```

**`cms.fsRest.baseUrl` .** CMS posts a partner's document to ForesightREST and
reads the verdict back, for PMP's Self-Validation Tool. Left blank it derives the fsrest
subchart's in-cluster Service URL, so a stock install needs no override; `{instance}` is
`global.instanceName` falling back to the release name. Set it only for an fsrest outside
the cluster.

It is injected as the env var `fsRestProperties.server.baseUrl` — **the same property
`bcce-is` uses** for EDI validation, derived the same way from the same helper. The two are
deliberately identical; change them together.

Three things that are easy to get wrong here:

- **Not `bcce-cms:6070`.** CMS does not serve `/ForesightREST` — that path returns 403
  (unmapped). fsrest is its own optional subchart listening on 8080, and was **not** folded
  into CMS by the 1.8.0 consolidation. The many `bcce-cms:6070` URLs in `charts/fsrest` are
  fsrest's *callbacks into* CMS, which is the opposite direction. See BCCE-6027.
- **Requires `fsrest.enabled: true`.** The derived URL is deliberately *not* conditional on
  it (a subchart cannot read a sibling's `enabled`), so with fsrest off the call fails at
  connect time rather than with a "not configured" message.
- **Blanking it does not disable it.** Helm's `default` treats `""` as empty and substitutes
  the derived URL, so the rendered env var is never empty. CMS's null-client guard — which
  answers `SERVICE_UNAVAILABLE` instead of timing out — is therefore unreachable from a Helm
  install; it still applies to a non-Helm run where nothing sets the property.

### 11. ConfigMap Configuration

```yaml
bcce-cms:
  configMaps:
    name: "bcce-cms-configmap"
    fromFile: false
  
  configMap:
    enabled: true
    data: {}
```

### 12. Secrets Configuration

```yaml
bcce-cms:
  secrets:
    # Database secret
    database:
      name: "bcce-cms-database"
      create: true
      existingSecret: ""
      configFile: "config/database.properties"
      mountPath: "/usr/bcce-cms/database"
      keys:
        properties: "database.properties"
    
    # Log4j2 configuration
    log4j2:
      name: "bcce-cms-log4j2"
      create: true
      existingSecret: ""
      configFile: "config/log4j2.xml"
      mountPath: "/usr/bcce-cms/log4j"
      key: "log4j2.xml"  # BCCE-4941 (R6): was secrets.log4j2.keys.config, renamed and
                         # converged across all seven log4j services onto this one leaf.
    
    # Credentials
    credentials:
      name: "bcce-cms-credentials"
      create: true
      existingSecret: ""
      configFile: "config/credentials.properties"
      mountPath: "/usr/bcce-cms/credentials"
      keys:
        config: "credentials.properties"
    
    # Customized properties
    customized:
      name: "bcce-cms-customized"
      create: true
      existingSecret: ""
      configFile: "config/customized.properties"
      mountPath: "/usr/bcce-cms/customized"
      keys:
        properties: "customized.properties"
    
    # Encryption key
    encryptionKey:
      name: "bcce-cms-encryption-key"
      create: true
      existingSecret: ""
      configFile: "config/encryption_key.properties"
      mountPath: "/usr/bcce-cms/key"
      keys:
        properties: "encryption_key.properties"

#### Supplying secret files via Helm

For the `credentials`, `customized` and `encryptionKey` secrets you can provide the file contents at install time using Helm's `--set-file` flag. The chart templates will first look for a bundled file via `.Files.Get` and then fall back to the value provided in `--set-file` (available as `.Values.secrets.<name>.configFile`).

Examples:

- Provide a credentials file on install:

  ```bash
  helm install bcce-cms ./bcce-cms --set-file secrets.credentials.configFile=./my-credentials.properties
  ```

- Provide customized properties on install:

  ```bash
  helm install bcce-cms ./bcce-cms --set-file secrets.customized.configFile=./my-customized.properties
  ```

- Provide an encryption key file on install:

  ```bash
  helm install bcce-cms ./bcce-cms --set-file secrets.encryptionKey.configFile=./my-encryption_key.properties
  ```

These examples mirror the same behavior implemented for `log4j2` in the chart. If you prefer to use a shared existing Kubernetes Secret, set `secrets.<name>.create=false` and set `secrets.<name>.existingSecret` to the secret name to avoid creating a new Secret.
  
  secret:
    enabled: true
    data: {}
```

### 13. Volume Mounts

```yaml
bcce-cms:
  volumeMounts:
    database:
      name: "bcce-cms-database"
      mountPath: "/usr/bcce-cms/database"
      readOnly: true
      secretName: "bcce-cms-database"
    
    log4j2:
      name: "bcce-cms-log4j"
      mountPath: "/usr/bcce-cms/log4j"
      readOnly: true
      secretName: "bcce-cms-log4j2"
    
    credentials:
      name: "bcce-cms-credentials"
      mountPath: "/usr/bcce-cms/credentials"
      readOnly: true
      secretName: "bcce-cms-credentials"
    
    customized:
      name: "bcce-cms-customized"
      mountPath: "/usr/bcce-cms/customized"
      readOnly: true
      secretName: "bcce-cms-customized"
    
    encryptionKey:
      name: "bcce-cms-encryption-key"
      mountPath: "/usr/bcce-cms/key"
      readOnly: true
      secretName: "bcce-cms-encryption-key"
```

### 14. Service Configuration

```yaml
bcce-cms:
  service:
    type: ClusterIP
    port: 6070
    targetPort: 6070
    nodePort: 32001
    annotations: {}
```

### 15. Service Account & RBAC

```yaml
bcce-cms:
  serviceAccount:
    create: true
    annotations: {}
    name: ""
  
  rbac:
    create: true
    rules:
      configmaps: true
      secrets: true
      pods: true
      services: true
```

### 16. Resources

```yaml
bcce-cms:
  resources:
    limits:
      cpu: 500m
      memory: 2Gi
    requests:
      cpu: 500m
      memory: 1Gi
```

### 17. Health Checks

```yaml
bcce-cms:
  healthcheck:
    enabled: true
    liveness:
      path: /cms/v1/serverInfo/status
      initialDelaySeconds: 180
      periodSeconds: 60
      timeoutSeconds: 10
      failureThreshold: 3
    readiness:
      path: /cms/v1/serverInfo/status
      initialDelaySeconds: 180
      periodSeconds: 10
      timeoutSeconds: 5
      failureThreshold: 3
```

### 18. Security Context

```yaml
bcce-cms:
  podSecurityContext:
    runAsNonRoot: true
    runAsUser: 1100
    runAsGroup: 2000
    fsGroup: 2000
    seccompProfile:
      type: RuntimeDefault
  
  # container-level: hardening only, no identity
  securityContext:
    allowPrivilegeEscalation: false
    capabilities:
      drop:
      - ALL
    readOnlyRootFilesystem: false
```

The same three hardening fields are applied to the `check-db-connectivity` and
`check-search-connectivity` init containers. Identity is set at pod level only:
`runAsUser`/`runAsGroup`/`runAsNonRoot` are inherited, whereas the three fields above
are container-only in the Kubernetes API and are never inherited — which is why each
container must state them itself.

*BCCE-6027 (P1-T19): the container block previously duplicated `runAsNonRoot: true` and
`runAsUser: 1100` from the pod block; removed as redundant (the pod already supplies
them) and because a duplicate is a second place for the two to drift apart. The init
containers previously had no securityContext at all.*

### 19. Persistence

```yaml
bcce-cms:
  persistence:
    enabled: false
    storageClass: ""
    accessMode: ReadWriteOnce
    size: 8Gi
    annotations: {}
```

### 20. Network Policy

```yaml
bcce-cms:
  networkPolicy:
    enabled: false
    policyTypes:
      - Ingress
      - Egress
    ingress: []
    egress: []
```

### 21. Pod Disruption Budget

```yaml
bcce-cms:
  podDisruptionBudget:
    enabled: false
    minAvailable: 1
```

### 22. Schema Initialization

```yaml
bcce-cms:
  schemaInit:
    enabled: true
    checkTable: "BC_AS_VERSION_INFO"
    job:
      restartPolicy: Never
      backOffLimit: 3
      ttlSecondsAfterFinished: 300
    initContainer:
      image: "<REGISTRY_HOST>:<REGISTRY_PORT>/bcce-helper-utility:1.8.0"
      timeout: 300
    resources:
      limits:
        cpu: 500m
        memory: 1Gi
      requests:
        cpu: 250m
        memory: 512Mi
```

### 23. Environment Variables

```yaml
bcce-cms:
  env:
    JAVA_OPTS: "-Xms512m -Xmx1024m"
    # Database connection is configured via `database.*` values (see Database Configuration)
    # CMS_LOG_LEVEL and CMS_CONFIG_PATH removed from env and documented under application config
```

### 24. Logging Configuration

BCCE-4941: two log-level switches, settable globally (reaching all eight services) or
per-service (this chart wins when set). Both ship as an empty string, not a literal
"INFO"/"ERROR" — see the values.yaml comment for why a literal default would break
precedence detection.

```yaml
bcce-cms:
  logging:
    rootLevel: ""        # effective default: INFO. The Root logger / this service's own code.
    frameworkLevel: ""   # effective default: ERROR. The FOUR controllable third-party
                          # loggers, all of which bcce-cms pins:
                          # org.springframework.transaction, org.springframework.orm.jpa,
                          # org.hibernate, org.hibernate.orm.connections.pooling.
                          #
                          # bcce-cms pins NO Tomcat/JDK loggers — only bcce-gs and bcce-ps
                          # carry org.apache.coyote.http11.Http11Processor and
                          # sun.net.www.protocol.http.HttpURLConnection, and on those two
                          # the entries are INERT: both log through java.util.logging and
                          # no image has an active JUL->Log4j2 bridge. See the note on
                          # global.logging.frameworkLevel in the umbrella values.yaml.

global:
  logging:
    rootLevel: ""
    frameworkLevel: ""
```

Precedence: this chart's own `logging.rootLevel`/`.frameworkLevel`, if set to a non-empty
value, wins over `global.logging.*`. Example — raise this service alone to DEBUG while
leaving every other service at its own default:

```bash
helm upgrade bcce bcce --set bcce-cms.logging.rootLevel=DEBUG
```

Example — raise every service at once:

```bash
helm upgrade bcce bcce --set global.logging.rootLevel=DEBUG
```

## Usage Examples

### Example 1: Override Image Tag

```yaml
# In bcce/values.yaml
bcce-cms:
  image:
    tag: "1.6.1.005"
```

### Example 2: Scale Replicas

```yaml
bcce-cms:
  replicaCount: 3
  
  resources:
    limits:
      cpu: "1000m"
      memory: "4Gi"
    requests:
      cpu: "500m"
      memory: "2Gi"
```

### Example 3: Enable External Access via NodePort

```yaml
bcce-cms:
  global:
    externalAccess:
      enabled: true
      services:
        bcceCms:
          enabled: true
          nodePort: 32001
```

### Example 4: Custom Database Configuration

```yaml
bcce-cms:
  database:
    url: "jdbc:mysql://mysql.example.com:3306/cms?useSSL=true"
    driver: "com.mysql.cj.jdbc.Driver"
    username: "cms_user"
    password: "Y21zX3Bhc3N3b3Jk"
    hikariPoolSize: 20
    connectionTimeout: 60
```

### Example 5: Enable Ingress

```yaml
bcce-cms:
  ingress:
    enabled: true
    className: "nginx"
    annotations:
      cert-manager.io/cluster-issuer: "letsencrypt-prod"
    hosts:
      - host: cms.example.com
        paths:
          - path: /
            pathType: Prefix
    tls:
      - secretName: bcce-cms-tls
        hosts:
          - cms.example.com
```

### Example 6: Adjust Resource Limits

```yaml
bcce-cms:
  resources:
    limits:
      cpu: "2000m"
      memory: "4Gi"
    requests:
      cpu: "1000m"
      memory: "2Gi"
  
  env:
    JAVA_OPTS: "-Xms2g -Xmx3g -XX:MaxMetaspaceSize=512m"
```

### Example 7: Enable Autoscaling

```yaml
bcce-cms:
  autoscaling:
    enabled: true
    minReplicas: 2
    maxReplicas: 10
    targetCPUUtilizationPercentage: 70
    targetMemoryUtilizationPercentage: 80
  
  resources:
    requests:
      cpu: "500m"
      memory: "1Gi"
```

### Example 8: Use Shared Secrets

```yaml
bcce-cms:
  secrets:
    log4j2:
      create: false
      existingSecret: "common-log4j2"
    
    credentials:
      create: false
      existingSecret: "common-credentials"
```

### Example 9: Complete Override in values.yaml

```yaml
# In your custom values file or bcce/values.yaml
bcce-cms:
  enabled: true
  replicaCount: 2
  
  global:
    imageTag: "1.6.1.005"
    imageRegistry: "myregistry.azurecr.io"
    namespace: "production"
    externalAccess:
      enabled: true
      services:
        bcceCms:
          enabled: true
          nodePort: 32001
  
  database:
    url: "jdbc:mysql://prod-mysql:3306/cms?useSSL=true"
    username: "cms_prod"
    password: "cHJvZF9wYXNzd29yZA=="
  
  resources:
    limits:
      cpu: "2000m"
      memory: "4Gi"
    requests:
      cpu: "1000m"
      memory: "2Gi"
  
  autoscaling:
    enabled: true
    minReplicas: 2
    maxReplicas: 8
```

## Notes

1. **Image Tag Priority**: The image tag resolution follows this priority:
   - Local `image.tag` (highest priority)
   - Global `global.imageTag`
   - `Chart.AppVersion` (fallback)

2. **Registry Secret Creation**: When `global.imageCredentials.create` is `true` in the base chart, the subchart should set `imageCredentials.create: false` to avoid creating duplicate secrets.

3. **Service Type Switching**: The service automatically switches to `NodePort` type when:
   - `global.externalAccess.enabled` is `true`, AND
   - `global.externalAccess.services.bcceCms.enabled` is `true`

4. **Dynamic Service Names**: Service names are generated dynamically from `{instance}`,
   which is `global.instanceName` falling back to the release name. The two differ in
   CP mode, where the orchestrator sets a release name that is not the instance name:
   - CMS service: `{instance}-bcce-cms`
   - AUS service reference: now internal to `bcce-cms` (AUS was merged into CMS)

5. **Database Connectivity**: The CMS chart includes an init container that checks database connectivity before starting the main application. Configure timeout and retry settings under `database.connectivity`.

6. **Health Check Delays**: CMS has relatively long initial delays (180 seconds) for both liveness and readiness probes because the service takes time to initialize. Adjust these based on your deployment environment.

7. **Dependent Services**: CMS depends on:
   - **Elasticsearch/OpenSearch**: Audit log search backend (required)
   - **Database**: MySQL/Oracle/SQL Server (required)
   - The chart includes init containers to wait for these dependencies before starting

8. **Schema Initialization**: CMS waits for the schema initialization job to complete before starting. The job creates required database tables. Configure the wait timeout under `dependencies.schemaInit.timeout`.

9. **Shared Secrets**: Multiple secrets can be shared across BCCE services:
   - `log4j2`: Logging configuration
   - `credentials`: Authentication credentials
   - `customized`: Custom properties
   - `encryptionKey`: Encryption keys
   - Set `create: false` and provide `existingSecret` to use shared secrets

10. **Multi-tenant Deployments**: Use different release names for multiple CMS instances:
    ```bash
    helm install tenant1 bcce/ --set bcce-cms.enabled=true
    helm install tenant2 bcce/ --set bcce-cms.enabled=true
    ```
    Each will have unique service names: `tenant1-bcce-cms`, `tenant2-bcce-cms`

11. **Security Context**: The chart runs as non-root user (UID 1100, GID 2000) by default with security best practices applied. Adjust `podSecurityContext` and `securityContext` if your environment requires different settings.

12. **Volume Mounts**: All secrets are mounted as read-only volumes. The paths are configurable under `volumeMounts` and referenced by the application through environment variables.

13. **RBAC**: The chart creates a ServiceAccount, Role, and RoleBinding with least-privilege access. It only has permissions to read ConfigMaps, Secrets, Pods, and Services within its namespace.

14. **REST API Rate Limiting**: Configure `bcce.rest.rateLimit` to control the maximum number of BCCE login calls per second from each pod (default: 3).

15. **Role and Purpose**: 
    - **bcce-cms** is the ConfigStore Management Server component
    - Provides REST APIs for business process management, partner management, and trading partner configuration
    - Manages BCCE configuration store, certificates, and business rules
    - Includes Authentication Server (AUS) functionality; provides TAS audit logging endpoint
    - Critical service for BCCE operations - should be highly available in production

16. **Swagger UI**: The Swagger UI for API documentation is disabled by default (`cms.swagger.enabled: false`). Enable it only in development/test environments, not in production.

17. **Autoscaling**: When enabling HPA, ensure:
    - Metrics server is installed in your cluster
    - Resource requests are properly configured
    - Database can handle increased connections from scaled pods
    - Consider connection pooling (`hikariPoolSize`) when scaling
