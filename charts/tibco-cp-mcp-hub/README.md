# MCP Hub chart notes

## Hub-issued agent-token signing key

**Enabling agent tokens on a fresh install needs the operator to create the key Secret first.** This chart does not generate the signing key. With `mcp-hub-webserver.backend.aiGatewayAgentTokens=true` and no Secret, the render is refused (the Secret name and key name are required). Chart-minted key custody, with the same guards as the apply key, is a follow-up required before GA.

The Secret must have this exact shape, in the release namespace:

```yaml
apiVersion: v1
kind: Secret
type: Opaque
metadata:
  name: <config.agentTokenKey.existingSecret>   # a DNS-1123 name, e.g. tp-cp-mcp-hub-webserver-agent-token-key
  namespace: <release namespace>
data:
  <config.agentTokenKey.keyName>: <base64 of a PEM ECDSA P-256 (prime256v1) private key>   # e.g. key "current"
  previous: <base64 of the previous PEM P-256 private key>   # optional; only during a rotation
```

Never put key bytes in Helm values: the chart refuses any `config.agentTokenKey` value that looks like private key material.

When `mcp-hub-webserver.backend.aiGatewayAgentTokens=true`, create the P-256 private key on the operator's machine and put it in a Kubernetes Secret in the release namespace. Helm never generates or receives the key bytes; chart values accept only the Secret name, the Secret data key name, an optional non-secret rotation token, and the optional previous-key deadline.

Generate and create the Secret (replace the namespace as needed):

```sh
umask 077
key_dir="$(mktemp -d "${TMPDIR:-/tmp}/mcp-hub-agent-key.XXXXXX")"
chmod 700 "$key_dir"
trap 'shred -u "$key_dir"/*.pem 2>/dev/null || true; rm -rf "$key_dir"' EXIT
openssl genpkey -algorithm EC -pkeyopt ec_paramgen_curve:prime256v1 -out "$key_dir/current.pem"
chmod 600 "$key_dir/current.pem"
kubectl create secret generic tp-cp-mcp-hub-webserver-agent-token-key \
  --namespace cp1-ns \
  --from-file=current="$key_dir/current.pem"
```

The command prints only kubectl's resource status; it does not print Secret YAML or key contents. Do not enable shell tracing (`set -x`) for key-handling commands. The temporary file is mode 0600 in a mode 0700 directory and is shredded on exit where `shred` is available, then removed.

Configure the parent chart values:

```yaml
mcp-hub-webserver:
  backend:
    aiGatewayAgentTokens: true
  config:
    agentTokenKey:
      existingSecret: tp-cp-mcp-hub-webserver-agent-token-key
      keyName: current
      rotation: "initial-1"
```

The chart mounts the named Secret read-only into the webserver container. `keyName` tells the Hub which Secret file is the current key; all Secret data entries are mounted as-is. An optional entry named `previous` is discovered only when present, so a current-only Secret works. The rotation token is recorded only as a pod-template annotation; changing it rolls the Hub after the Secret is updated.

For rotation, preserve the old key as `previous`, generate a new `current` key locally, update the Secret, then bump the non-secret `rotation` value in the Helm values:

```sh
umask 077
key_dir="$(mktemp -d "${TMPDIR:-/tmp}/mcp-hub-agent-key.XXXXXX")"
chmod 700 "$key_dir"
trap 'shred -u "$key_dir"/*.pem 2>/dev/null || true; rm -rf "$key_dir"' EXIT
cp ./agent-token-current.pem "$key_dir/previous.pem"
chmod 600 "$key_dir/previous.pem"
openssl genpkey -algorithm EC -pkeyopt ec_paramgen_curve:prime256v1 -out "$key_dir/current.pem"
chmod 600 "$key_dir/current.pem"
kubectl create secret generic tp-cp-mcp-hub-webserver-agent-token-key \
  --namespace cp1-ns \
  --from-file=current="$key_dir/current.pem" \
  --from-file=previous="$key_dir/previous.pem" \
  --dry-run=client -o yaml | kubectl apply -f -
```

This rotation pipeline keeps the generated Secret document inside the pipe; do not add `tee`, redirect the YAML to a file, or run with shell tracing. The cleanup trap shreds the temporary PEM files where supported and removes the temporary directory.

When `previous` exists, set `config.agentTokenKey.previousNotAfter` to its RFC3339 retirement deadline. The Hub requires this non-secret value, rejects a deadline more than 24 hours ahead, and stops publishing the previous key at the exact deadline. Remove `previous` from the Secret after the overlap. A missing or malformed current key, or a previous key without a valid deadline, makes readiness fail; no key parser detail is returned.

Never put PEM bytes, base64 key data, or private JWK members in Helm values, command-line values, logs, or tickets. Helm renders and release records contain only the Secret reference, the Secret key name, and non-secret rotation/deadline values.

After any Hub database restore, rotate the agent-token signing key through the P7 rotation path before re-enabling the feature. The 900-second token lifetime cap bounds the remaining exposure; the product-level monotonic key epoch is tracked separately.
