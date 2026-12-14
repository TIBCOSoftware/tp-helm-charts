# TIBCO BCCE Interior Server (IS) Chart

## Overview

This Helm chart deploys the TIBCO BusinessConnect Container Edition (BCCE) Interior Server (IS). The IS is the core message processing engine that handles EDI document processing, routing, transformation, and integration workflows within the BCCE platform.

## Prerequisites

- Kubernetes 1.19+
- Helm 3.x
- A supported database: MySQL 8.x, PostgreSQL 12+, Oracle 12c+, or SQL Server 2017+
- BCCE AUS deployed and reachable
- BCCE CMS deployed and reachable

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
| `gateway.prefix` | Gateway prefix |
| `gateway.installationName` | Installation name |
| `tas.baseURL` | TAS (Transaction Audit System) base URL (defaults to bcce-cms endpoint) |
| `service.type` | Kubernetes service type |
| `service.port` | Service port |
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
  url: "jdbc:mysql://mysql-server:3306/is_db?useSSL=false&allowPublicKeyRetrieval=true"
  driver: "com.mysql.cj.jdbc.Driver"
  username: "is_user"
  password: "is_password"
```

## Supplying Secret Files

The `log4j2`, `customized`, and `encryptionKey` secrets can be provided at install time using Helm's `--set-file` flag. See [OVERRIDABLE_VALUES.md](OVERRIDABLE_VALUES.md) in this folder for examples and usage notes.

## Installation

```bash
helm install bcce-is ./bcce-is \
  --namespace bcce-production \
  --create-namespace \
  -f my-values.yaml
```

## RBAC

The chart creates a ServiceAccount, Role, and RoleBinding to grant least-privilege access to bcce-is pods.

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
helm uninstall bcce-is --namespace bcce-production
```
