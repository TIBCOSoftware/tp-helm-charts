# TIBCO BCCE Process Server (PS) Chart

## Overview

This Helm chart deploys the TIBCO BusinessConnect Container Edition (BCCE) Process Server (PS). The Process Server handles EDI message polling, processing, and routing through multiple configurable poller engines (email, file, FTP, scheduler, and more).

## Prerequisites

- Kubernetes 1.19+
- Helm 3.x
- A supported database: MySQL 8.x, PostgreSQL 12+, Oracle 12c+, or SQL Server 2017+
- BCCE AUS deployed and reachable
- BCCE CMS deployed and reachable
- Storage for poller working data (mounted at `/mnt/bcce/data`)

## Configuration

| Parameter | Description |
|-----------|-------------|
| `replicaCount` | Number of replicas |
| `image.repository` | Container image repository |
| `image.tag` | Container image tag |
| `image.pullPolicy` | Image pull policy |
| `database.url` | Database JDBC URL (mandatory) |
| `database.driver` | Database driver class (mandatory) |
| `database.username` | Database username (mandatory) |
| `database.password` | Database password (mandatory) |
| `pollers.inbound.email.instances` | Parallel email poller threads |
| `pollers.inbound.email.refreshRate` | Email polling interval (ms) |
| `pollers.inbound.file.instances` | Parallel file poller threads |
| `pollers.inbound.file.refreshRate` | File polling interval (ms) |
| `pollers.inbound.ftp.instances` | Parallel FTP poller threads |
| `pollers.inbound.ftp.refreshRate` | FTP polling interval (ms) |
| `global.storage.mode` | Storage mode: `hostPath` or `pvc`. **Global only** — the store is shared with `bcce-is` |
| `global.storage.data.hostPath.path` | Host node path (hostPath mode). **Global only** |
| `global.storage.data.pvc.storageClass` | StorageClass name (pvc mode). **Global only** |
| `global.storage.data.pvc.size` | PVC size (pvc mode). **Global only** |
| `service.type` | Kubernetes service type |
| `resources.limits.cpu` | CPU limit |
| `resources.limits.memory` | Memory limit |
| `resources.requests.cpu` | CPU request |
| `resources.requests.memory` | Memory request |
| `initContainers.checkDbConnectivity.enabled` | Check database connectivity before startup |
| `initContainers.checkDbSchema.enabled` | Wait for database schema before startup |

## Database Setup

Configure the database connection before installing. The `database.url`, `database.driver`, `database.username`, and `database.password` values are mandatory.

```yaml
database:
  url: "jdbc:mysql://mysql-server:3306/ps_db?useSSL=false&allowPublicKeyRetrieval=true"
  driver: "com.mysql.cj.jdbc.Driver"
  username: "ps_user"
  password: "ps_password"
```

## Storage

The data volume is always mounted at `/mnt/bcce/data` inside the container (fixed in
both storage modes; BCCE-6027 corrected this from `/usr/bcce-ps/data`, a path that
came from the dead `volumeMounts.data` values block and was never mounted). It
doubles as the inbound-FTP staging directory.

> **BCCE-6027 (P1-T14 / S-15).** This paragraph used to call the mount *"private
> per instance"*. It is not private: `/mnt/bcce/data` is the **shared document
> store** `bcce-ps` and `bcce-is` hand documents over. The poller picks a document
> up from it and the separate `bcce-is` pod unlinks it when the transaction
> completes (design decision D-9, confirmed by the product owner) — a cross-pod
> filesystem handoff. The shared RDBMS carries the *coordination* and the
> transaction metadata, not the document file.
>
> Today that works in `hostPath` mode, where both pods land on the same node
> directory, and is **broken in `pvc` mode**, where they get two different RWO
> claims (`<Release>-bcce-ps-data` and `<Release>-bcce-is-data`) — masked only
> because both subcharts ship `enabled: false`. **BCCE-6027 P2-T1** collapses them
> into one `ReadWriteMany` `data` claim. See `kubernetes-resources.md` for the
> full account, including why BCCE-5672 does not authorise the split.

> **BCCE-6027 (P1-T11 / S-24).** This section used to add that a `license-cache/`
> subdirectory *"must exist under the mount root before the pod starts"*. That was
> copy-paste from `bcce-is` and wrong for `bcce-ps` in every particular: `bcce-ps`
> has no licence cache. `PS/src/.../engine/ps/Server.java` never mentions licensing
> (only `PS/build.gradle` links the enforcement jar, for compilation), and this
> chart's Deployment sets no `license.local.cache.dir`, so nothing here would read
> such a directory. The licence cache belongs to `bcce-is`, and P1-T11 moved it off
> this shared container path onto a `bcce-is`-private volume precisely because a JKS
> truststore had no business on a store the poller writes.

> **BCCE-6027 P3-T1.** Both examples below used to be set on this chart
> (`bcce-ps.storage.*`). That tier is **deleted and rejected at render time**: the
> store is shared with `bcce-is`, so a value set on one side moved one pod and left
> the other mounting a volume nothing else was using, at exit 0. Set it on the
> umbrella's `global:` block instead — that moves both consumers together.

**hostPath** (dev/test — single node):
```yaml
global:
  storage:
    mode: hostPath
    hostPath:
      primary: /data/bcce
```

**PersistentVolumeClaim** (recommended for production):
```yaml
global:
  storage:
    mode: pvc
    pvc:
      createPVC: true
      storageClass: fast-ssd
      size: 20Gi
```

## Supplying Secret Files

The `log4j2`, `customized`, and `encryptionKey` secrets can be provided at install time using Helm's `--set-file` flag. See [OVERRIDABLE_VALUES.md](OVERRIDABLE_VALUES.md) in this folder for examples and usage notes.

## Installation

```bash
helm install bcce-ps ./bcce-ps \
  --namespace bcce-production \
  --create-namespace \
  -f my-values.yaml
```

## RBAC

The chart creates a ServiceAccount, Role, and RoleBinding to grant least-privilege access to bcce-ps pods.

| Resource | Verbs | Purpose |
|----------|-------|---------|
| configmaps | get, list, watch | Read application configuration |
| secrets | get, list, watch | Access database, log4j2, customized, encryption key |
| pods | get, list | Discover own pod metadata |
| services | get, list | Service discovery for dependencies |

To disable RBAC resource creation:

```yaml
rbac:
  create: false
```

## Security

Pods run as a non-root user (UID 1100, GID 2000) with privilege escalation disabled and all Linux capabilities dropped. Container security settings are defined in `values.yaml` under `podSecurityContext` and `securityContext`.

## ConfigMap Checksum Rolling Updates

Pod template annotations include SHA256 checksums of the ConfigMap and all Secrets. When configuration changes during `helm upgrade`, the checksum annotations change and Kubernetes performs a rolling restart of affected pods automatically. No additional configuration is required.

## Uninstalling

```bash
helm uninstall bcce-ps --namespace bcce-production
```
