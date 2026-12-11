# BCCE CMS Configuration Files

This directory contains configuration files that are used to generate Kubernetes Secrets for the BCCE CMS service.

## Files Overview

### database.properties
**Purpose**: Database connection credentials  
**Secret Name**: `bcce-cms-database`  
**Mount Path**: `/usr/bcce-cms/database/database.properties`  
**Content Format**:
```properties
database_username=<username>
database_password=<password>
```
**Notes**: 
- Values are populated from `values.yaml` (database.username and database.password)
- Password in values.yaml is base64 encoded
- Used by: bcce-cms.databaseProperties helper function

### log4j2.xml
**Purpose**: Log4j2 logging configuration  
**Secret Name**: `bcce-cms-log4j2`  
**Mount Path**: `/usr/bcce-cms/log4j/log4j2.xml`  
**Content Format**: XML log4j2 configuration  
**Notes**:
- Controls logging levels, appenders, and loggers
- Default includes console appender with pattern layout
- Loggers for Spring Framework, Hibernate, and application code
- Used by: bcce-cms.log4j2Config helper function

### credentials.properties
**Purpose**: External system credentials and API keys  
**Secret Name**: `bcce-cms-credentials`  
**Mount Path**: `/usr/bcce-cms/credentials/credentials.properties`  
**Content Format**: Java properties file  
**Notes**:
- Contains credentials for integrations with other BCCE services
- Example: AUS service credentials, TAS service credentials
- Used by: bcce-cms.credentialsProperties helper function

### customized.properties
**Purpose**: Custom application properties and overrides  
**Secret Name**: `bcce-cms-customized`  
**Mount Path**: `/usr/bcce-cms/customized/customized.properties`  
**Content Format**: Java properties file  
**Notes**:
- Customer-specific configuration overrides
- Application behavior customization
- Used by: bcce-cms.customizedProperties helper function

### encryption_key.properties
**Purpose**: Encryption key for sensitive data  
**Secret Name**: `bcce-cms-encryption-key`  
**Mount Path**: `/usr/bcce-cms/key/encryption_key.properties`  
**Content Format**: Java properties file with encryption key  
**Notes**:
- Contains encryption key for data at rest
- Critical for security - rotate regularly
- Used by: bcce-cms.encryptionKeyProperties helper function

## Usage

These files are read by Helm during chart installation via the `.Files.Get` function in `_helpers.tpl`:

```yaml
{{- define "bcce-cms.log4j2Config" -}}
{{ .Files.Get "config/log4j2.xml" | default "<default-config>" }}
{{- end }}
```

## Customization

To customize any configuration:

1. Edit the appropriate file in this directory
2. Run `helm upgrade` or `helm install` to apply changes
3. The updated content will be packaged into the corresponding Kubernetes Secret

## Existing Secrets

If you already have these secrets in your Kubernetes cluster, you can reference them instead of creating new ones:

```yaml
secrets:
  database:
    create: false
    existingSecret: "my-existing-database-secret"
  log4j2:
    create: false
    existingSecret: "my-existing-log4j2-secret"
  # ... and so on
```

## Security Best Practices

- **Do not commit sensitive values** to version control
- Use base64 encoding for passwords in `values.yaml`
- Rotate encryption keys regularly
- Limit access to these config files in production
- Consider using external secret management (e.g., HashiCorp Vault, AWS Secrets Manager)

## Secret-to-Volume Mapping

| Secret Name | Volume Name | Mount Path | Config File |
|-------------|-------------|------------|-------------|
| bcce-cms-database | database | /usr/bcce-cms/database | database.properties |
| bcce-cms-log4j2 | log4j | /usr/bcce-cms/log4j | log4j2.xml |
| bcce-cms-credentials | credentials | /usr/bcce-cms/credentials | credentials.properties |
| bcce-cms-customized | customized | /usr/bcce-cms/customized | customized.properties |
| bcce-cms-encryption-key | encryption-key | /usr/bcce-cms/key | encryption_key.properties |

## Two log4j2 assets — KEEP THEM IN SYNC (BCCE-5972)

`log4j2.xml` is the asset behind the `<instance>-bcce-cas-log4j2` Secret, the one the pod mounts
whenever log shipping is off — the default, and every standalone install. `log4j2-fluentbit.xml` is the
same file plus one appender that writes into the `/bcce-logs` emptyDir the fluent-bit sidecar
tails. The chart renders **both**, always, as `<instance>-bcce-cas-log4j2` and
`<instance>-bcce-cas-log4j2-fluentbit` (BCCE-6564 D23); the pod mounts the `-fluentbit` one only
when `global.logging.fluentbit.enabled` is true (the Data Plane flag
`global.cp.logging.fluentbit.enabled` is not read), so a switch toggle rewrites neither Secret. **Any edit you make here to `log4j2.xml`
(a log level, a logger, a pattern) must be repeated in `log4j2-fluentbit.xml`, or it will
silently apply only to installs with log shipping off.** Do NOT move the
`/bcce-logs` appender into the base asset: without the sidecar's `/bcce-logs` mount it crashes
the node services and floods the Java ones (measured — see that helper's header).

The two Secrets differ only in name and content: their data key (`log4j2.xml`), the
mount path and the env var are identical, so nothing downstream of the Secret needs to
know which one the pod mounts.
