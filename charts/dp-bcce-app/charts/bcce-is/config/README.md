# BCCE IS Configuration Files

This directory contains the default configuration files used to create Kubernetes secrets for the BCCE Interior Server (IS). These files are mounted as volumes in the IS container.

`{instance}` in the secret names below is `global.instanceName`, falling back to the Helm
release name. The two differ in CP mode, where the orchestrator sets a release name that is
not the instance name.

## Configuration Files

### 1. `database.properties`
- **Purpose**: Database connection configuration for IS service
- **Secret Name**: `{instance}-bcce-is-database`
- **Mount Path**: `/usr/bcce-is/database`
- **Volume Name**: `bcce-database`
- **Content**: Database username, password (base64 encoded)

### 2. `log4j2.xml`
- **Purpose**: Logging configuration for the IS service
- **Secret Name**: `{instance}-bcce-is-log4j2`
- **Mount Path**: `/usr/bcce-is/log4j`
- **Volume Name**: `bcce-log4j`
- **Content**: Log4j2 XML configuration with appenders and loggers

### 3. `customized.properties`
- **Purpose**: Custom BCCE properties for thread pools and performance tuning
- **Secret Name**: `{instance}-bcce-is-customized`
- **Mount Path**: `/usr/bcce-is/customized`
- **Volume Name**: `bcce-customized`
- **Content**: Custom BCCE configuration properties

### 4. `encryption_key.properties`
- **Purpose**: Encryption key for BCCE password encryption
- **Secret Name**: `{instance}-bcce-is-encryption-key`
- **Mount Path**: `/usr/bcce-is/key`
- **Volume Name**: `encryption-key`
- **Content**: BC_ENCRYPTION_KEY for password encryption/decryption

## Volume Mount Summary

| Volume Name | Secret Name | Mount Path | Read Only | Configuration File |
|-------------|-------------|------------|-----------|-------------------|
| `bcce-database` | `{instance}-bcce-is-database` | `/usr/bcce-is/database` | ✅ | `database.properties` |
| `bcce-log4j` | `{instance}-bcce-is-log4j2` | `/usr/bcce-is/log4j` | ✅ | `log4j2.xml` |
| `bcce-customized` | `{instance}-bcce-is-customized` | `/usr/bcce-is/customized` | ✅ | `customized.properties` |
| `encryption-key` | `{instance}-bcce-is-encryption-key` | `/usr/bcce-is/key` | ✅ | `encryption_key.properties` |

## Environment Variables

The following environment variables are set in the container to reference these mounted files:

```bash
database.properties=/usr/bcce-is/database/database.properties
log4j2.configurationFile=/usr/bcce-is/log4j/log4j2.xml
customized.property.file=/usr/bcce-is/customized/customized.properties
bc.encryption.key.file=/usr/bcce-is/key/encryption_key.properties
```

## Customization

### Development/Testing
For development or testing environments, you can modify these files directly before deployment:

1. Update database credentials in `database.properties`
2. Adjust logging levels in `log4j2.xml`
3. Add custom BCCE properties in `customized.properties`
4. **WARNING**: Never change `encryption_key.properties` after initial deployment

## Security Considerations

### Sensitive Data
- `database.properties`: Contains database passwords (base64 encoded)
- `encryption_key.properties`: Contains encryption key (DO NOT MODIFY after deployment)

### Encryption Key WARNING
⚠️ **CRITICAL**: The encryption key in `encryption_key.properties` must NEVER be changed after initial deployment.
- Passwords are encrypted and stored in the database using this key
- Changing the key will make existing encrypted passwords unrecoverable
- If you need a new key, you must redeploy BCCE from scratch
- Old CSX files cannot be imported with a different encryption key

## File Formats

### Database Properties (database.properties)
```properties
is_database_username=root
is_database_password=<base64_encoded_password>
```

### Log4j2 Configuration (log4j2.xml)
```xml
<?xml version="1.0" encoding="UTF-8"?>
<Configuration status="WARN">
  <!-- Appenders and loggers configuration -->
</Configuration>
```

### Customized Properties (customized.properties)
```properties
# Custom BCCE properties for performance tuning
bcce.default.core.pool.size=8
bcce.default.max.pool.size=16
```

### Encryption Key (encryption_key.properties)
```properties
BC_ENCRYPTION_KEY=<gzipped_base64_encoded_key>
```

## Usage in Helm Chart

These configuration files are referenced in the `values.yaml` under the `secrets` section:

```yaml
secrets:
  database:
    configFile: "config/database.properties"
  log4j2:
    configFile: "config/log4j2.xml"
  customized:
    configFile: "config/customized.properties"
  encryptionKey:
    configFile: "config/encryption_key.properties"
```

The Helm chart will create Kubernetes secrets from these files and mount them as volumes in the IS container at the specified paths.

## Two log4j2 assets — KEEP THEM IN SYNC (BCCE-5972)

`log4j2.xml` is the asset behind the `<instance>-bcce-is-log4j2` Secret, the one the pod mounts
whenever log shipping is off — the default, and every standalone install. `log4j2-fluentbit.xml` is the
same file plus one appender that writes into the `/bcce-logs` emptyDir the fluent-bit sidecar
tails. The chart renders **both**, always, as `<instance>-bcce-is-log4j2` and
`<instance>-bcce-is-log4j2-fluentbit` (BCCE-6564 D23); the pod mounts the `-fluentbit` one only
when `global.logging.fluentbit.enabled` is true (the Data Plane flag
`global.cp.logging.fluentbit.enabled` is not read), so a switch toggle rewrites neither Secret. **Any edit you make here to `log4j2.xml`
(a log level, a logger, a pattern) must be repeated in `log4j2-fluentbit.xml`, or it will
silently apply only to installs with log shipping off.** Do NOT move the
`/bcce-logs` appender into the base asset: without the sidecar's `/bcce-logs` mount it crashes
the node services and floods the Java ones (measured — see that helper's header).

The two Secrets differ only in name and content: their data key (`log4j2.xml`), the
mount path and the env var are identical, so nothing downstream of the Secret needs to
know which one the pod mounts.
