# BCCE PS Configuration Files

Configuration files for the BCCE PS service. Three of them are read off disk with
`.Files.Get` and packaged into Kubernetes Secrets (names below are suffixes — the rendered
name is `<release>-bcce-ps-<suffix>`):

| File | Secret | Read from this file? | Purpose |
|---|---|---|---|
| `log4j2.xml` | `bcce-ps-log4j2` | yes | Log4j2 logging configuration |
| `log4j2-fluentbit.xml` | `bcce-ps-log4j2-fluentbit` | yes — always rendered; the pod mounts it instead of `bcce-ps-log4j2` when the Fluent Bit switch is on (BCCE-6564 D23) — see below | Same, plus the CP log-shipping appender |
| `customized.properties` | `bcce-ps-customized` | yes | Customer property overrides |
| `encryption_key.properties` | `bcce-ps-encryption-key` | yes | Encryption key for data at rest |
| `database.properties` | `bcce-ps-database` | **no** — generated from `database.username`/`database.password` in `values.yaml` | Database connection credentials |

Edit one of the three read files here and re-run `helm upgrade`/`helm install` to apply it;
editing `database.properties` has no effect. To use secrets that already exist in the
cluster instead, set `secrets.<name>.existingSecret` in `values.yaml`.

## Two log4j2 assets — KEEP THEM IN SYNC (BCCE-5972)

`log4j2.xml` is the asset behind the `<instance>-bcce-ps-log4j2` Secret, the one the pod mounts
whenever log shipping is off — the default, and every standalone install. `log4j2-fluentbit.xml` is the
same file plus one appender that writes into the `/bcce-logs` emptyDir the fluent-bit sidecar
tails. The chart renders **both**, always, as `<instance>-bcce-ps-log4j2` and
`<instance>-bcce-ps-log4j2-fluentbit` (BCCE-6564 D23); the pod mounts the `-fluentbit` one only
when `global.logging.fluentbit.enabled` is true (the Data Plane flag
`global.cp.logging.fluentbit.enabled` is not read), so a switch toggle rewrites neither Secret. **Any edit you make here to `log4j2.xml`
(a log level, a logger, a pattern) must be repeated in `log4j2-fluentbit.xml`, or it will
silently apply only to installs with log shipping off.** Do NOT move the
`/bcce-logs` appender into the base asset: without the sidecar's `/bcce-logs` mount it crashes
the node services and floods the Java ones (measured — see that helper's header).

The two Secrets differ only in name and content: their data key (`log4j2.xml`), the
mount path and the env var are identical, so nothing downstream of the Secret needs to
know which one the pod mounts.
