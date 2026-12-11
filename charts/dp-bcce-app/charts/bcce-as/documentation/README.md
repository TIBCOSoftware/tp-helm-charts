# TIBCO BCCE Admin Server (AS) Chart

## Overview

This Helm chart deploys the TIBCO BusinessConnect Container Edition (BCCE) Admin Server (AS). The Admin Server is the frontend service for BCCE, providing the web UI and REST APIs for managing trading partners, protocols, and transactions. It depends on CMS and AUS.

## Prerequisites

- Kubernetes 1.19+
- Helm 3.x
- BCCE AUS deployed and reachable
- BCCE CMS deployed and reachable

## Configuration

| Parameter | Description |
|-----------|-------------|
| `replicaCount` | Number of replicas |
| `image.repository` | Container image repository |
| `image.tag` | Container image tag |
| `image.pullPolicy` | Image pull policy |
| `as.host` | Admin Server hostname used by other services |
| `as.port` | Container listen port |
| `as.cmsUrl` | CMS service URL (auto-constructed if empty) |
| `ssl.enabled` | Enable SSL for the Admin Server |
| `ssl.certificate.filePath` | SSL certificate file (supply via `--set-file`) |
| `ssl.privateKey.filePath` | SSL private key file (supply via `--set-file`) |
| `ssl.privateKey.passphrase` | Passphrase for an encrypted private key (standalone mode only) |
| `service.type` | Kubernetes service type |
| `service.port` | Service port |
| `resources.limits.cpu` | CPU limit |
| `resources.limits.memory` | Memory limit |
| `resources.requests.cpu` | CPU request |
| `resources.requests.memory` | Memory request |
| `initContainers.waitForAus.enabled` | Wait for AUS readiness before startup |
| `initContainers.waitForCms.enabled` | Wait for CMS readiness before startup |

## SSL Configuration

The Admin Server uses SSL by default (`ssl.enabled: true`). Supply the certificate and private key at install time using `--set-file`:

```bash
helm install bcce-as ./bcce-as \
  --set ssl.enabled=true \
  --set-file ssl.certificate.filePath=/path/to/certificate.pem \
  --set-file ssl.privateKey.filePath=/path/to/private_key.pem \
  --namespace bcce-production
```

To use pre-created Kubernetes secrets instead:

```yaml
ssl:
  enabled: true
  certificate:
    existingSecret: "my-cert-secret"
  privateKey:
    existingSecret: "my-key-secret"
```

If your private key is encrypted, add a `passphrase` key (or your `passphraseKey` override) to the same Secret — the chart cannot write to a Secret you supply.

## Supplying Secret Files

The `log4j2` secret can be provided at install time using Helm's `--set-file` flag. See [OVERRIDABLE_VALUES.md](OVERRIDABLE_VALUES.md) in this folder for examples and usage notes.

## Installation

```bash
helm install bcce-as ./bcce-as \
  --namespace bcce-production \
  --create-namespace \
  -f my-values.yaml
```

## RBAC

The chart creates a ServiceAccount, Role, and RoleBinding to grant least-privilege access to bcce-as pods.

| Resource | Verbs | Purpose |
|----------|-------|---------|
| configmaps | get, list, watch | Read application configuration |
| secrets | get, list, watch | Access SSL certificates and log4j2 config |
| pods | get, list | Discover own pod metadata |
| services | get, list | Service discovery for dependencies |

To disable RBAC resource creation:

```yaml
rbac:
  create: false
```

## Security

Pods run as a non-root user (UID 1000, GID 2000) with privilege escalation disabled and all Linux capabilities dropped. Container security settings are defined in `values.yaml` under `podSecurityContext` and `securityContext`.

## ConfigMap Checksum Rolling Updates

Pod template annotations include SHA256 checksums of the ConfigMap and all Secrets (including SSL secrets when enabled). When configuration changes during `helm upgrade`, the checksum annotations change and Kubernetes performs a rolling restart of affected pods automatically. No additional configuration is required.

## Uninstalling

```bash
helm uninstall bcce-as --namespace bcce-production
```
