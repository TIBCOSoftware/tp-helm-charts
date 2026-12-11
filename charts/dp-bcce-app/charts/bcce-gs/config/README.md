# Configuration Files for BCCE Gateway Server

This directory contains template configuration files for the BCCE Gateway Server Helm chart.

## Files

- **log4j2.xml** - Log4j2 logging configuration
- **customized.properties** - Custom application properties
- **encryption_key.properties** - Encryption key configuration
- **credentials.properties** (optional) - Application credentials
- **certificate.pem** (optional) - SSL/TLS certificate
- **privatekey.pem** (optional) - SSL/TLS private key
- **hostkey.pem** (optional) - Host key for inter-component communication
- **envoy-cert.pem** (optional, StatefulSet mode only) - Envoy proxy certificate
- **envoy-key.pem** (optional, StatefulSet mode only) - Envoy proxy private key

## Usage

### Creating Secrets from Files

The Helm chart will automatically create Kubernetes Secrets from the files in this directory based on the `values.yaml` configuration:

```yaml
secrets:
  log4j2:
    create: true
    filePath: "config/log4j2.xml"
  customized:
    create: true
    filePath: "config/customized.properties"
  encryptionKey:
    create: true
    filePath: "config/encryption_key.properties"
```

### Required Files

The following files are required:
- **log4j2.xml** - Logging configuration
- **customized.properties** - Custom properties
- **encryption_key.properties** - Encryption key

### Optional Files

The following files are optional and only used if enabled in `values.yaml`:
- **credentials.properties** - Set `secrets.credentials.create: true`
- **certificate.pem** - Set `secrets.certificate.create: true`
- **privatekey.pem** - Set `secrets.privateKey.create: true`
- **hostkey.pem** - Set `secrets.hostKey.create: true`
- **envoy-cert.pem** - Set `envoy.tls.create: true` (StatefulSet mode only)
- **envoy-key.pem** - Set `envoy.tls.create: true` (StatefulSet mode only)

## Configuration Examples

### Standard Deployment

```bash
helm install bcce-gs ./bcce-gs \
  --set image.repository=10.233.7.219:443/bcce-gs \
  --set image.tag=1.7.0.009 \
  -n bcce-gs
```

### StatefulSet Mode (DDTP)

```bash
helm install bcce-gs ./bcce-gs \
  --set image.repository=10.233.7.219:443/bcce-gs \
  --set image.tag=1.7.0.009 \
  --set deployment.useStatefulSet=true \
  --set gateway.ddtp.externalUrl=http://10.233.7.219:30080/ddtp \
  --set gateway.intercomp.installation.prefix=AX.BCCE \
  --set gateway.intercomp.installation.name=BCCE-DDTP \
  --set gateway.intercomp.jms.jndi.url=tcp://ems-server:7222 \
  -n bcce-gs
```

## Security Notes

- **Sensitive Files**: Certificate, private key, and password files should have restricted access
- **gitignore**: Certificate and key files are listed in .gitignore to prevent accidental commits
- **Secret Storage**: Kubernetes Secrets are stored as base64-encoded text in etcd
- **RBAC**: Ensure proper RBAC policies are in place to restrict access to sensitive Secrets

## Updating Configuration

To update configuration files:

1. Edit the file in this directory
2. Restart the pod to pick up changes:
   ```bash
   kubectl rollout restart statefulset/bcce-gs -n bcce-gs
   ```
   or
   ```bash
   kubectl rollout restart deployment/bcce-gs -n bcce-gs
   ```

## Troubleshooting

### Configuration Not Applied

If changes are not reflected:
1. Verify the file was updated in `config/` directory
2. Check the Secret was created: `kubectl get secret bcce-gs-log4j2 -n bcce-gs`
3. Restart the pod: `kubectl delete pod bcce-gs-0 -n bcce-gs`

### Missing File Error

If you get an error about a missing file:
1. Verify all required files exist in this directory
2. Check file permissions: `ls -la config/`
3. Verify Helm values match file paths in `values.yaml`

## Two log4j2 assets — KEEP THEM IN SYNC (BCCE-5972)

`log4j2.xml` is the asset behind the `<instance>-bcce-gs-log4j2` Secret, the one the pod mounts
whenever log shipping is off — the default, and every standalone install. `log4j2-fluentbit.xml` is the
same file plus one appender that writes into the `/bcce-logs` emptyDir the fluent-bit sidecar
tails. The chart renders **both**, always, as `<instance>-bcce-gs-log4j2` and
`<instance>-bcce-gs-log4j2-fluentbit` (BCCE-6564 D23); the pod mounts the `-fluentbit` one only
when `global.logging.fluentbit.enabled` is true (the Data Plane flag
`global.cp.logging.fluentbit.enabled` is not read), so a switch toggle rewrites neither Secret. **Any edit you make here to `log4j2.xml`
(a log level, a logger, a pattern) must be repeated in `log4j2-fluentbit.xml`, or it will
silently apply only to installs with log shipping off.** Do NOT move the
`/bcce-logs` appender into the base asset: without the sidecar's `/bcce-logs` mount it crashes
the node services and floods the Java ones (measured — see that helper's header).

The two Secrets differ only in name and content: their data key (`log4j2.xml`), the
mount path and the env var are identical, so nothing downstream of the Secret needs to
know which one the pod mounts.
