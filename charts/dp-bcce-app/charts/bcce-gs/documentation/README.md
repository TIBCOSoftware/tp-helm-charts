# TIBCO BCCE Gateway Server (GS) Chart

## Overview

This Helm chart deploys the TIBCO BusinessConnect Container Edition (BCCE) Gateway Server (GS). The Gateway Server handles inbound and outbound HTTP, HTTPS, and HTTPS-CA protocol communication for BCCE trading partner connections.

## Prerequisites

- Kubernetes 1.19+
- Helm 3.x

## Configuration

| Parameter | Description |
|-----------|-------------|
| `replicaCount` | Number of replicas |
| `image.repository` | Container image repository |
| `image.tag` | Container image tag |
| `image.pullPolicy` | Image pull policy |
| `gateway.installation.prefix` | Gateway installation prefix |
| `gateway.installation.name` | Gateway installation name |
| `gateway.binding.mgmtPort` | Management port |
| `gateway.binding.ddtpPort` | DDTP port |
| `gateway.services` | Enabled services (e.g. `HTTP,HTTPS,HTTPS-CA`) |
| `service.type` | Kubernetes service type |
| `service.ports.http` | HTTP service port |
| `service.ports.https` | HTTPS service port |
| `service.ports.httpsCA` | HTTPS-CA service port |
| `resources.limits.cpu` | CPU limit |
| `resources.limits.memory` | Memory limit |
| `resources.requests.cpu` | CPU request |
| `resources.requests.memory` | Memory request |
| `javaOpts` | JVM options |

## Gateway Installation Config

Set the installation name and prefix to match your BCCE deployment:

```yaml
gateway:
  installation:
    prefix: "AX.BCCE"
    name: "BCCE-CONTAINER"
  binding:
    mgmtPort: 6700
    ddtpPort: 12000
  services: "HTTP,HTTPS,HTTPS-CA"
```

## Gateway Server Certificates

GS reads a **startup token** once at boot and cannot start without it. Mandatory files:

| File | Description |
|------|-------------|
| `hostKey` | Gateway server host key |
| `peerCert` | Peer certificate for gateway authentication |
| `intercompProps` | Inter-component communication properties |

Optional files (include only if applicable):

| File | When needed |
|------|-------------|
| `intercompJMSCert` | JMS connection with SSL/TLS enabled |
| `jmsOAuth2Cert` | JMS connection with OAuth2 authentication |

Only **CMS** can produce these, and you drive it from the **AS** UI: **System Settings → General →
Installation Properties**, in the *Import & Export Configuration Data* section. The button follows the
install mode (BCCE-5697/W10) — on standalone it is **Export GS configuration** and downloads the files;
on CP it is **Create Gateway Service token** and publishes them straight into the Secret below, with no
download offered.

> ⚠️ **The chart no longer ships a token, and earlier versions should not have.** Up to and
> including 1.8.0 this section said to place the files in `config/gstoken/` before
> installation, and the chart shipped a populated `config/gstoken/` so that installs which
> did nothing still came up — on a **vendor credential that was byte-identical in every
> deployment since 1.7 GA**. Those files are deleted (BCCE-5697). There is no default
> gateway identity.

> 🔴 **THE SECRET IS NOT THIS SUBCHART'S OBJECT ANY MORE (BCCE-5697 / v3).** It is rendered by
> the umbrella, at `templates/secret-gs-token.yaml`, and configured under **`global.gsToken.*`**.
> `bcce-gs.secrets.combined.*` is **retired** — setting either leaf now fails the render, naming
> the replacement.
>
> It had to move, and not for neatness. The Secret is **written by `bcce-cms` in phase 1** and
> **read by `bcce-gs` in phase 2**, while Helm renders *nothing at all* from a disabled subchart.
> So while this chart owned it, the container for a phase-1 artefact only existed once the
> phase-2 consumer was switched on — and the CP recipe ships `bcce-gs: enabled: false`. Two
> measured consequences, both real: the supported config-tier provision had nowhere to put a
> token (*Create Gateway Service token* returned `secrets "<instance>-bcce-gs-config" not
> found`), and **toggling `bcce-gs` off on a live instance pruned the Secret and destroyed the
> token in it** — exit 0, `STATUS: deployed`, no warning. At the umbrella there is no subchart
> toggle that can suppress it.
>
> `bcce-gs` still **mounts** it, still gates on it, and the name is unchanged.

**How to supply the token:**

| Install mode | How |
|---|---|
| **Control Plane** (`global.installMode: cp`) | **Nothing to do at install time.** The chart renders the Secret EMPTY and `bcce-cms` writes the token into it when you click **Create Gateway Service token** (System Settings → General → Installation Properties). The GS pod waits at `Init:0/1` until then — that is the normal post-provision state, not a failure. Do **not** set `existingSecret` or any `content` key here. |
| **standalone** | Supply the exported files directly, one per key: `--set-file global.gsToken.content.hostKey=./hostKey --set-file global.gsToken.content.peerCert=./peerCert --set-file global.gsToken.content.intercompProps=./intercompProps` (add `intercompJMSCert` / `jmsOAuth2Cert` only if you use JMS over SSL or OAuth2). |
| **standalone**, folder (BCCE-6216) | Stage the three files at `bcce/config/gstoken/` (umbrella chart root, default `global.gsToken.dir`) and run `helm upgrade`/`install` from that chart directory — no `--set-file` needed. `content.<key>` wins if both are set. Only works installing from a directory you control; `.Files.Get` can't reach outside the package, so this has no effect from a chart-repo/ChartMuseum install. |
| **standalone**, own Secret | Create a Secret from a real export and point `global.gsToken.existingSecret` at it. The chart still renders its own empty object at the derived name — a deliberate, unused orphan; a template that stops rendering is one Helm prunes, and pruning this one destroys a live token. Yours is untouched. |

> ⚠️ **`--set-file` from local files only — never from a committed `values.yaml`.** Putting a
> token in a values file re-creates the 1.7-GA leak above by a different route. Be aware too that
> `--set-file` content is recoverable afterwards, **in plaintext**, from `helm get values` and
> from the release history. That is behind the same namespace-Secret-read trust boundary as the
> token Secret itself, but it is not invisible, and it is worth knowing before you paste a
> gateway credential onto a shared operator's command line.

**`hostKey`, `peerCert` and `intercompProps` are required together.** Supplying **some but not
all** of them, or any of them as an **empty file**, **fails the render** and names what is wrong.
That is the case that matters: the pre-BCCE-5697 chart rendered three present-but-empty keys and
installed a GS that dies inside `ObjectInputStream`, in a DMZ, weeks later, as a keystore that
will not load — and it did so on *every* way of getting the old `dir` wrong.

**Supplying none of them is legal, and this changed in v3.** "No token configured yet" used to be
a render refusal; it now renders the empty Secret and lets the init gate hold GS at `Init:0/1`
with a message naming the Secret and the missing keys. The install succeeds; the gateway waits.

> The old `secrets.combined.dir` mechanism is **gone from this subchart, with no replacement
> here** — not gone outright (BCCE-6216). It read the files with Helm's `.Files.Get`, which is
> **sandboxed to the chart that owns the template** — a `../` escape, an absolute path or a
> trailing slash all resolved silently to nothing, and that same sandboxing is what made the
> Secret impossible to move while the content came from files rooted in *this* chart. Content
> arrives as values now (`--set-file`, every chart context can see those) — **or**, since the
> Secret itself moved to the umbrella, as files staged at the **umbrella's own folder**,
> `global.gsToken.dir` (default `config/gstoken`, i.e. `bcce/config/gstoken/`). That folder is
> not a revival of the old subchart path; `.Files.Get` still cannot reach anywhere under
> `charts/bcce-gs/`, which is exactly why it has to live at the umbrella instead.

### Operating the token

**`Init:0/1` is the normal state before a token exists — it is not a failure.** The gate
**never times out**; it waits indefinitely, by design, rather than crash-looping or starting
GS on material it cannot use. The only route to the diagnosis is the gate's own log, which
names the Secret, the namespace and exactly which files are still unsatisfied:

```bash
kubectl logs <gs-pod> -c gs-token-gate -n <namespace>
```

| Rule | Why |
|---|---|
| 🔴 **Do not set `existingSecret` on `installMode: cp`** | `bcce-cms` writes to the **chart-derived** name (`<base>-bcce-gs-config`) and does not follow `existingSecret`, while GS's volume and gate **do**. Set it on CP and the two silently diverge: CMS writes a token nobody mounts, GS waits forever on a Secret nobody writes. CMS is also only RBAC-authorized on the chart-derived name, so the write would fail even if it looked right. `existingSecret` is for **standalone**. |
| 🔴 **Never `helm upgrade --force`** | `--force` replaces the Secret rather than patching it, destroying a live CMS-written token. The gate then correctly re-blocks the rolled pod — so you lose the token but *not* silently, which is the one mercy here. |
| 🔴 **Never downgrade below the version that introduced this design** | Older charts still carry the packaged content arm at the **same Secret name**. A `helm upgrade` to a pre-BCCE-5697 chart *and* a `helm rollback` to a pre-BCCE-5697 revision each replace a live CMS-written token with packaged vendor bytes **in place** — same uid, `STATUS: deployed`, new pod 1/1 Running on the **wrong identity**, no error anywhere. |
| ⚠️ **Do not mount keys with `subPath`** | A `subPath` mount is resolved once at container start and never reflects a later Secret update. The whole-directory mount is what makes a re-export visible at all. |
| ⚠️ **A re-export does not restart GS** | The mounted files refresh in roughly 15–60s (the kubelet's `..data` symlink swap), but a running GS read its token once at boot. Apply it with `kubectl rollout restart deploy/<gs-deployment>`. |

> 🔴 **A `kubectl rollout restart` is MANDATORY, not a caveat, for folder-sourced rotation**
> (BCCE-6216). `checksum/gs-token-content` rolls `bcce-gs` automatically when `content.*`
> changes, but it cannot see folder-sourced keys at all — same `.Files`-sandboxing reason
> documented in `bcceCommon.gsTokenContentChecksum`'s docstring — so editing the three files
> and running `helm upgrade` changes the Secret but does **not** roll the pod. This is a
> sharper trap than the equivalent CP case: your workflow here **is** `helm upgrade`, which is
> exactly the action the checksum annotation exists to make self-applying, so you have every
> reason to believe the rotation took effect. It did not. The gateway keeps serving the **old**
> credential until something unrelated restarts the pod — unpredictably, possibly much later —
> unless you run the rollout restart yourself, every time you rotate via the folder.

> **Runbook — Secret wedged in `Terminating`.** `update` authorizes the whole object, metadata
> included, so a buggy writer can plant a `metadata.finalizers` entry nobody reconciles. That
> blocks both `helm uninstall` and namespace teardown. Recover by clearing it as an admin:
> `kubectl patch secret <base>-bcce-gs-config -n <ns> -p '{"metadata":{"finalizers":null}}' --type=merge`

#### If you write code that reads the mounted token

A Secret volume is not a plain directory, and two of its properties have already produced bugs:

1. **Re-resolve the path on every read. Never hold an open file descriptor.** The kubelet writes a
   fresh timestamped directory and **atomically flips the `..data` symlink**; every key is a symlink
   through it. An `open()`ed fd keeps the old inode — and therefore the old bytes — forever, so a
   long-lived reader silently serves a stale token after an update and reports success.
2. **`..data` appears in directory listings.** Measured: `dirlist=[..data,hostKey,intercompProps,peerCert,]`.
   Any check that counts entries or globs `*` will pick it up and miscount. Test the three key names
   explicitly.

## Supplying Secret Files

The `log4j2`, `customized`, and `encryptionKey` secrets can be provided at install time using Helm's `--set-file` flag. See [OVERRIDABLE_VALUES.md](OVERRIDABLE_VALUES.md) in this folder for examples and usage notes.

## Installation

```bash
helm install bcce-gs ./bcce-gs \
  --namespace bcce-production \
  --create-namespace \
  -f my-values.yaml
```

## RBAC

The chart creates a ServiceAccount, Role, and RoleBinding to grant least-privilege access to bcce-gs pods.

| Resource | Verbs | Purpose |
|----------|-------|---------|
| configmaps | get, list, watch | Read application configuration |
| secrets | get, list, watch | Access gateway certs, log4j2, customized, encryption key |
| pods | get, list | Discover own pod metadata |
| services | get, list | Service discovery for dependencies |

To disable RBAC resource creation:

```yaml
rbac:
  create: false
```

## Security

Pods run as a non-root user (UID 1100, GID 2000) with privilege escalation disabled, all Linux capabilities dropped, and the `RuntimeDefault` seccomp profile applied. Container security settings are defined in `values.yaml` under `podSecurityContext` and `securityContext`.

This became true only with BCCE-6027 (S-19, closing BCCE-5928). Before it, both blocks were `{}` and this paragraph described a posture the chart did not have — `bcce-gs` was the one workload in the fleet running with no securityContext at all.

## ConfigMap Checksum Rolling Updates

Pod template annotations include SHA256 checksums of the ConfigMap and all Secrets. When configuration changes during `helm upgrade`, the checksum annotations change and Kubernetes performs a rolling restart of affected pods automatically. No additional configuration is required.

## Uninstalling

```bash
helm uninstall bcce-gs --namespace bcce-production
```
