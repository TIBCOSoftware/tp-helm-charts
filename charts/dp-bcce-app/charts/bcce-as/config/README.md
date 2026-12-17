# BCCE AS Configuration Files

This directory contains configuration files that will be mounted into the AS pods as Kubernetes Secrets.

## Configuration Files

### 1. log4j2.json
**Secret**: `bcce-as-common-log4j2-json` (or custom via `secrets.log4j2.name`)  
**Mount Path**: `/usr/bcce-as/log4j/`  
**Environment Variable**: `log4j2_configurationFile=/usr/bcce-as/log4j/log4j2.json`  
**Purpose**: Log4j2 logging configuration in JSON format

Contains logging configuration including:
- Console appender configuration
- Log levels for different packages
- Log pattern formats
- File appenders for persistent logs

### 2. SSL Certificate and Private Key (Optional - when SSL enabled)

**Secrets**:
- `bcce-as-certificate` - SSL/TLS certificate
- `bcce-as-private-key` - SSL/TLS private key

**Mount Paths**:
- `/usr/bcce-as/certificate/` - Contains certificate file
- `/usr/bcce-as/private-key/` - Contains private key file

**Purpose**: Enable HTTPS/SSL support for secure communication

**Required when**: `ssl.enabled: true` in values.yaml

The SSL certificate and private key are used for:
- Enabling HTTPS endpoints
- Securing client-server communication
- TLS/SSL encryption

**Note**: SSL is optional and disabled by default. Enable it in values.yaml and provide your own certificate and private key files.

If the private key is encrypted, its passphrase is stored as an additional data key in the same Secret as the key itself (`ssl.privateKey.passphrase`, keyed by `ssl.privateKey.passphraseKey`). This feature only takes effect in standalone mode (BCCE-5946/5955 blocks HTTPS backends in CP mode). Prefer a values file or `--set-file` over `--set` for a passphrase containing `,` or `=` — Helm's `--set` parser treats both specially.

## Usage

These files are automatically read by the Helm chart during installation and converted to Kubernetes Secrets.

### Default Configuration

By default, the chart creates secrets with bcce-as prefix to avoid conflicts:
- `bcce-as-common-log4j2-json` for Log4j2 configuration
- `bcce-as-certificate` for SSL certificate (when ssl.enabled: true)
- `bcce-as-private-key` for SSL private key (when ssl.enabled: true)

### Custom Configuration

To use custom configuration:

1. **Edit the files in this directory** before installation
2. **Run `helm install`** to apply changes

### Using Existing Secrets

To use existing secrets instead of creating new ones from files:

```yaml
secrets:
  log4j2:
    existingSecret: "my-custom-log4j2-secret"

ssl:
  enabled: true
  certificate:
    existingSecret: "my-custom-certificate-secret"
  privateKey:
    existingSecret: "my-custom-privatekey-secret"
```

### Custom Secret Names

To create secrets with custom names:

```yaml
secrets:
  log4j2:
    name: "bcce-as-custom-log4j2"

ssl:
  enabled: true
  certificate:
    secretName: "bcce-as-custom-certificate"
  privateKey:
    secretName: "bcce-as-custom-private-key"
```

## Security Notes

- All files in this directory will be base64 encoded and stored as Kubernetes Secrets
- Secrets are mounted as volumes in the pod
- Ensure sensitive data (especially SSL certificates and private keys) is properly secured in source control
- Consider using external secret management systems (e.g., HashiCorp Vault, AWS Secrets Manager) for production
- Rotate SSL certificates before expiration
- Use strong encryption for private keys

## Volume Mounts

The secrets are mounted as directories (not individual files):

- `/usr/bcce-as/log4j/` - Contains `log4j2.json`
- `/usr/bcce-as/certificate/` - Contains SSL certificate (when SSL enabled)
- `/usr/bcce-as/private-key/` - Contains SSL private key (when SSL enabled)

This matches the deployment structure used in the original k8s-scripts templates.

## Two log4j2 assets — KEEP THEM IN SYNC (BCCE-5972)

`log4j2.json` is the asset behind the `<instance>-bcce-as-log4j2` Secret, the one the pod mounts
whenever log shipping is off — the default, and every standalone install. `log4j2-fluentbit.json` is the
same file plus one appender that writes into the `/bcce-logs` emptyDir the fluent-bit sidecar
tails. The chart renders **both**, always, as `<instance>-bcce-as-log4j2` and
`<instance>-bcce-as-log4j2-fluentbit` (BCCE-6564 D23); the pod mounts the `-fluentbit` one only
when `global.logging.fluentbit.enabled` is true (the Data Plane flag
`global.cp.logging.fluentbit.enabled` is not read), so a switch toggle rewrites neither Secret. **Any edit you make here to `log4j2.json`
(a log level, a logger, a pattern) must be repeated in `log4j2-fluentbit.json`, or it will
silently apply only to installs with log shipping off.** Do NOT move the
`/bcce-logs` appender into the base asset: without the sidecar's `/bcce-logs` mount it crashes
the node services and floods the Java ones (measured — see that helper's header).

The two Secrets differ only in name and content: their data key (`log4j2.json`), the
mount path and the env var are identical, so nothing downstream of the Secret needs to
know which one the pod mounts.
