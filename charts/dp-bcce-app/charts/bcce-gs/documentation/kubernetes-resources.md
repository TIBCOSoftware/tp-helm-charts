# Kubernetes Resources Created by BCCE GS Helm Chart

## Core Resources

All resources follow the naming pattern: `<base>-bcce-gs[-component]`, where `<base>` is
`global.instanceName` when it is set and the Helm release name otherwise. (`fullnameOverride`
replaces the whole name, prefix included.)

## Standard Deployment Mode Resources

### Compute Resources

- **Deployment** (`<base>-bcce-gs`)
  - Manages Gateway Server pods
  - Configured with specified replicas
  - Auto-restarts failed pods
  - Manages rolling updates

### Networking Resources

- **Service** (`<base>-bcce-gs`)
  - Type: NodePort (configurable to ClusterIP or LoadBalancer)
  - Ports:
    - HTTP: 32003
    - HTTPS: 32004
    - HTTPS-CA: 32005
  - Exposes Gateway Server to internal and external clients

### Configuration Resources

- **ConfigMap** (`<base>-bcce-gs-configmap`)
  - Gateway Server configuration properties
  - Service binding ports and names
  - Installation settings
  - ConfigStore settings

### Secret Resources

- **Registry Secret** (`<base>-bcce-gs-registry`) - *if imageCredentials.create=true*
  - Docker registry credentials
  - Kubernetes type: `kubernetes.io/dockercfg`

- **Log4j2 Secret** (`<base>-bcce-gs-log4j2`) - *if secrets.log4j2.create=true*
  - Log4j2 configuration file
  - Twin: `<base>-bcce-gs-log4j2-fluentbit`, the same file plus the `/bcce-logs` appender, same condition (always rendered; mounted instead when the Fluent Bit switch is on, BCCE-6564 D23)
  - Mounted at: `/usr/bcce-gs/log4j/`

- **Customized Properties Secret** (`<base>-bcce-gs-customized`) - *if secrets.customized.create=true*
  - Custom application properties
  - Mounted at: `/usr/bcce-gs/customized/`

- **Config(GS-Token) Secret** (`<base>-bcce-gs-config`) - *always rendered, **by the umbrella***
  - The GS **startup token**. GS reads it once at boot and cannot start without it.
  - Mounted at the path defined by `paths.gsConfigDir` (default `/usr/bcce-gs/gsconfig/`).

  > 🔴 **THIS SECRET IS NOT RENDERED BY THIS SUBCHART (BCCE-5697 / v3).** It is listed here because
  > `bcce-gs` **mounts** it and gates on it, but the template lives at the umbrella —
  > `bcce/templates/secret-gs-token.yaml` — and it is configured under **`global.gsToken.*`**.
  > `bcce-gs.secrets.combined.*` is **retired**, rejected by name at render time
  > (`bcceCommon.assertRemovedSubchartGsToken`, from `bcce/templates/validate-globals.yaml`).
  >
  > It moved because the object is **written by `bcce-cms` in phase 1** and **read by `bcce-gs` in
  > phase 2**, and Helm renders nothing at all from a disabled subchart. Measured, both live: the
  > CP recipe's own config-tier provision (`bcce-gs: enabled: false`) had nowhere for CMS to write
  > — *Create Gateway Service token* returned `secrets "<instance>-bcce-gs-config" not found` —
  > and toggling `bcce-gs` off on an instance holding a real token **pruned the Secret and
  > destroyed the credential in it**, exit 0, `STATUS: deployed`, no warning.

  > ⚠️ **`secrets.combined.create` NO LONGER EXISTS** either, and is rejected by
  > `bcceCommon.assertRemovedValues`. The Secret is rendered **unconditionally, in both install
  > modes**, because letting the template stop rendering is what makes Helm prune the object and
  > destroy a live token.
  >
  > The chart also **no longer ships a token**. Up to and including 1.8.0 it packaged a populated
  > `config/gstoken/`, so installs that did nothing still came up — on a vendor credential that was
  > byte-identical in every deployment since 1.7 GA. Those files are deleted. **There is no default
  > gateway identity.**
  >
  > That is "no **packaged default**," not "no folder at all" (BCCE-6216). An operator-staged,
  > gitignored `config/gstoken/` exists again — at the **umbrella**, not this subchart — ships no
  > content by default, and is read only if the operator puts real files there themselves. See the
  > "Which arm fills it" table below for where it sits in the resolution order.

  - **Which arm fills it — precedence is `existingSecret` > (`cp` ? empty shell : `content.*` > folder) > absent (BCCE-6216):**

    | Condition | What the chart renders |
    |---|---|
    | `global.gsToken.existingSecret` set | Your Secret is mounted. The chart still renders its own object at the derived name — a deliberate, unused orphan. A stray `content` key alongside it is ignored, not an error. |
    | `global.installMode: cp` | An **empty shell** — no `data:` field at all. `bcce-cms` writes the token into it at runtime when you click **Create Gateway Service token** in the AS UI (**System Settings → General → Installation Properties**). No file is offered for download on CP — the token goes straight into this Secret. Any `content` or folder-staged key supplied here is ignored: a chart-owned key on the cp arm is a one-way door. |
    | `global.installMode: standalone`, all three required keys resolve, from any mix of `content.*` and the folder (`global.gsToken.dir`, default `config/gstoken`) | Built from whichever source resolved each key — **`content.<key>` wins per key when both are set, even if `content.<key>` is blank**: the folder is never consulted for a key already present in `content`. |
    | `global.installMode: standalone`, **some** required keys resolve and not others, or any resolved key is **empty** via `content` | The **render fails**, naming which keys are missing or blank. Present-but-empty via `content` is the state in which GS starts and dies inside `ObjectInputStream`. A folder file that is empty or unreadable does **not** trigger this — see the next row. |
    | `global.installMode: standalone`, **no** content at all **and** no folder files resolve (folder missing, `dir: ""`, or every folder file empty/unreadable) | An **empty shell**, same as cp. The install succeeds and the GS pod waits at `Init:0/1` — changed in v3; this used to be a render refusal. A folder file that is empty or unreadable is **indistinguishable from one never staged**: both land in this row, not the fail row above. |

  - **Keys** (these are the file names, and the casing is significant):

    | Key | Required |
    |---|---|
    | `hostKey` | yes |
    | `peerCert` | yes |
    | `intercompProps` | yes |
    | `intercompJMSCert` | only when `gs.intercomp.jms.secure=true` |
    | `jmsOAuth2Cert` | only when JMS uses OAuth2 |

  - **On CP there is nothing to do at install time.** The GS pod sits at `Init:0/1` until the token
    arrives. **That is the normal post-provision state, not a failure**, and the gate **never times
    out** — it waits indefinitely by design. The only route to the diagnosis is the gate's own log:

    ```bash
    kubectl logs <gs-pod> -c gs-token-gate -n <namespace>
    ```

    It names the Secret, the namespace, and exactly which of the three files are still unsatisfied.

  - **standalone — create the Secret from a real export:**
    ```bash
    # from individual files (note: hostKey, not hostkey)
    kubectl create secret generic <base>-bcce-gs-config \
      --from-file=peerCert=<export-dir>/peerCert \
      --from-file=hostKey=<export-dir>/hostKey \
      --from-file=intercompProps=<export-dir>/intercompProps \
      -n <namespace>

    # or from a directory (keys become the filenames)
    kubectl create secret generic <base>-bcce-gs-config --from-file=<export-dir> -n <namespace>
    ```
    Then point `global.gsToken.existingSecret` at it. Only **CMS** can produce these files.

  - **standalone — or hand the files straight to the chart:**
    ```bash
    helm upgrade --install <rel> <chart> \
      --set-file global.gsToken.content.hostKey=<export-dir>/hostKey \
      --set-file global.gsToken.content.peerCert=<export-dir>/peerCert \
      --set-file global.gsToken.content.intercompProps=<export-dir>/intercompProps
    ```
    ⚠️ **From local files only — never from a committed `values.yaml`.** A token in a values file
    re-creates the 1.7-GA git leak above by a different route. Note also that `--set-file` content
    is readable afterwards, in plaintext, via `helm get values` and in the release history: same
    trust boundary as the Secret it produces, but not invisible.

  - Notes:
    - The old `secrets.combined.dir` is **gone from this subchart, with no replacement here** — not
      gone outright (BCCE-6216). It resolved paths with Helm's `.Files.Get`, which is **sandboxed to
      the chart that owns the template**: a `../` escape, an absolute path, or even a trailing slash
      resolved silently to nothing — and that same sandboxing is exactly what made this Secret
      impossible to move while its content came from files rooted in *this* chart. Content arrives
      as values now (`--set-file`, every chart context can read those) — **or**, since the Secret
      moved to the umbrella, as files staged at the umbrella's own folder, `global.gsToken.dir`
      (default `config/gstoken`, i.e. `bcce/config/gstoken/`, not anywhere under `charts/bcce-gs/`).
    - Do **not** mount individual keys with `subPath` — a `subPath` mount is resolved once at
      container start and never reflects a later Secret update.
    - After re-exporting a token to a **running** GS, the mounted files refresh within ~15–60s but
      GS does not re-read them. A `kubectl rollout restart` is required.

- **Encryption Key Secret** (`<base>-bcce-gs-encryption-key`) - *if secrets.encryptionKey.create=true*
  - Encryption key configuration
  - Mounted at: `/usr/bcce-gs/key/`

- **Credentials Secret** (`<base>-bcce-gs-credentials`) - *optional*
  - Application credentials
  - Only created if explicitly enabled

- **Certificate Secret** (`<base>-bcce-gs-certificate`) - *optional*
  - SSL/TLS certificate
  - Only created if explicitly enabled

- **Private Key Secret** (`<base>-bcce-gs-privatekey`) - *optional*
  - SSL/TLS private key
  - Only created if explicitly enabled

- **Host Key Secret** (`<base>-bcce-gs-hostkey`) - *optional*
  - Inter-component host key
  - Only created if explicitly enabled

### RBAC Resources

- **ServiceAccount** (`<base>-bcce-gs`)
  - Identity for pods
  - Enables pod access to Kubernetes API

- **Role** (`<base>-bcce-gs`)
  - Permissions granted to ServiceAccount
  - Allows pods to:
    - Read ConfigMaps
    - Read Secrets
    - Read Pods

- **RoleBinding** (`<base>-bcce-gs`)
  - Binds Role to ServiceAccount
  - Scoped to current namespace

## StatefulSet Mode Resources

### Additional Compute Resources

- **StatefulSet** (`<base>-bcce-gs`) - *replaces Deployment*
  - Manages stateful Gateway Server pods
  - Provides stable pod identities
  - Pod names: `bcce-gs-0`, `bcce-gs-1`, etc.
  - Stable DNS names for pod-to-pod communication

### Additional Networking Resources

- **Headless Service** (`<base>-bcce-gs-headless`)
  - ClusterIP: None (for StatefulSet DNS)
  - Provides stable DNS for each pod
  - Pod DNS names:
    ```
    bcce-gs-0.bcce-gs-headless.<namespace>.svc.cluster.local
    bcce-gs-1.bcce-gs-headless.<namespace>.svc.cluster.local
    ```
  - Used for inter-component JMS communication

- **Envoy Proxy Service** (`<base>-bcce-gs-envoy`)
  - Type: NodePort (configurable)
  - Port 32007: DDTP proxy
  - Port 9901: Envoy admin interface
  - Routes DDTP connections to specific pods

### Additional Configuration Resources

- **Envoy ConfigMap** (`<base>-bcce-gs-envoy-config`)
  - Envoy proxy configuration
  - Defines clustering and routing rules
  - Routes to StatefulSet pods

### Additional Compute Resources

- **Envoy Deployment** (`<base>-bcce-gs-envoy`)
  - Manages Envoy proxy pods
  - Handles DDTP connection routing
  - Can be scaled independently

### Additional Secret Resources

- **Envoy TLS Secret** (`<base>-bcce-gs-envoy-tls`) - *if envoy.tls.create=true*
  - Envoy proxy TLS certificate
  - Type: `kubernetes.io/tls`
  - Mounted at: `/etc/ssl/envoy/`

## Volume Mounts

### Log4j2 Configuration
- Mount: `/usr/bcce-gs/log4j`
- Source: Secret or ConfigMap
- Read-only: No

### Custom Properties
- Mount: `/usr/bcce-gs/customized`
- Source: Secret or ConfigMap
- Read-only: No

### Encryption Key
- Mount: `/usr/bcce-gs/key`
- Source: Secret or ConfigMap
- Read-only: No

### Config Directory
- Mount: `/usr/bcce-gs/gsconfig`
- Source: emptyDir
- Read-only: No
- Purpose: Runtime-generated config files

## Labels and Selectors

All resources are labeled with:

```yaml
labels:
  app.kubernetes.io/name: bcce-gs
  app.kubernetes.io/instance: <global.instanceName, else release-name>
  app.kubernetes.io/version: <chart.appVersion>
  app.kubernetes.io/managed-by: Helm
  helm.sh/chart: bcce-gs-<version>
```

Additional labels if configured:

```yaml
labels:
  app.kubernetes.io/instance-name: <global.instanceName>
  [custom labels from global.labels]
```

`app.kubernetes.io/instance-name` sits on the **metadata** of each gs object only. It is
deliberately **not** in `spec.selector.matchLabels`, in the Service `spec.selector`, or on the
pod template — that field is immutable, and a key that appears only when `global.instanceName`
is set makes `helm upgrade` fail on any release where enabling it does not also rename the
object. Select on `app.kubernetes.io/instance`, which carries the same value:

```
kubectl get pods -l app.kubernetes.io/name=bcce-gs,app.kubernetes.io/instance=<global.instanceName>
```

## Annotations

Applied to all resources:

```yaml
annotations:
  [custom annotations from global.annotations]
```

## Resource Quotas

Default requests and limits (can be customized):

```yaml
resources:
  requests:
    memory: "2Gi"
    cpu: "1000m"
  limits:
    memory: "4Gi"
    cpu: "2000m"
```

Envoy proxy (StatefulSet mode):

```yaml
resources:
  requests:
    memory: "128Mi"
    cpu: "100m"
  limits:
    memory: "256Mi"
    cpu: "200m"
```

## Pod Affinity and Anti-affinity

Default: No affinity rules (configurable via `affinity`, `nodeSelector`, `tolerations`)

Example configuration:

```yaml
nodeSelector:
  kubernetes.io/hostname: worker-1

affinity:
  podAntiAffinity:
    preferredDuringSchedulingIgnoredDuringExecution:
    - weight: 100
      podAffinityTerm:
        labelSelector:
          matchExpressions:
          - key: app.kubernetes.io/name
            operator: In
            values:
            - bcce-gs
        topologyKey: kubernetes.io/hostname

tolerations:
- key: dedicated
  operator: Equal
  value: gateway-servers
  effect: NoSchedule
```

## Verifying Resource Creation

```bash
# List all resources
kubectl get all -n bcce-gs -l app.kubernetes.io/instance=<global.instanceName, else release-name>

# List specific resource types
kubectl get deployment -n bcce-gs
kubectl get service -n bcce-gs
kubectl get configmap -n bcce-gs
kubectl get secret -n bcce-gs | grep bcce-gs
kubectl get serviceaccount -n bcce-gs
kubectl get role -n bcce-gs
kubectl get rolebinding -n bcce-gs

# For StatefulSet mode
kubectl get statefulset -n bcce-gs
kubectl get svc bcce-gs-headless -n bcce-gs
kubectl get deployment bcce-gs-envoy -n bcce-gs
```

## Resource Cleanup

Resources are automatically cleaned up when the Helm release is uninstalled:

```bash
helm uninstall <release-name> -n bcce-gs
```

**Note**: Persistent volumes (if used) are not automatically deleted and must be cleaned up manually to avoid orphaned resources.
