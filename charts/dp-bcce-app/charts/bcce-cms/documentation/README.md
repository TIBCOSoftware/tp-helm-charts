# TIBCO BCCE ConfigStore Management Server (CMS) Chart

## Overview

This Helm chart deploys the TIBCO BusinessConnect Container Edition (BCCE) ConfigStore Management Server (CMS). The CMS service provides centralized configuration management for the BCCE platform, including managing trading partners, protocols, alerts, and system configurations.

## Prerequisites

- Kubernetes 1.19+
- Helm 3.x
- A supported database: MySQL 8.x, PostgreSQL 12+, Oracle 12c+, or SQL Server 2017+
- Authentication Server (AUS) is included in bcce-cms — no separate AUS chart required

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
| `database.showSql` | Enable SQL logging |
| `database.hikariPoolSize` | Connection pool size |
| `cms.server.port` | CMS server port |
| `cms.disableUac` | Disable UAC |
| `cms.swagger.enabled` | Enable Swagger UI |
| `service.type` | Kubernetes service type |
| `service.port` | Service port |
| `resources.limits.cpu` | CPU limit |
| `resources.limits.memory` | Memory limit |
| `resources.requests.cpu` | CPU request |
| `resources.requests.memory` | Memory request |
| `initContainers.waitForAus.enabled` | Wait for AUS readiness before startup |

## Database Setup

Configure the database connection before installing. The `database.url`, `database.driver`, `database.username`, and `database.password` values are mandatory.

```yaml
database:
  url: "jdbc:mysql://mysql-server:3306/cms_db?useSSL=false&allowPublicKeyRetrieval=true"
  driver: "com.mysql.cj.jdbc.Driver"
  username: "cms_user"
  password: "cms_password"
```

## Supplying Secret Files

The `log4j2`, `credentials`, `customized`, and `encryptionKey` secrets can be provided at install time using Helm's `--set-file` flag. See [OVERRIDABLE_VALUES.md](OVERRIDABLE_VALUES.md) in this folder for examples and usage notes.

## Installation

```bash
helm install bcce-cms ./bcce-cms \
  --namespace bcce-production \
  --create-namespace \
  -f my-values.yaml
```

## RBAC

The chart creates a ServiceAccount, Role, and RoleBinding to grant least-privilege access to bcce-cms pods.

| Resource | Verbs | Purpose |
|----------|-------|---------|
| configmaps | get, list, watch | Read application configuration |
| secrets | get, list, watch | Access database, log4j2, credentials, encryption key |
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
helm uninstall bcce-cms --namespace bcce-production
```
