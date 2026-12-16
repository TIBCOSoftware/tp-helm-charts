<!-- 
 Copyright (c) 2023-2026. Cloud Software Group, Inc.
 This file is subject to the license terms contained
 in the license file that is distributed with this file. 
-->

Table of Contents
=================
<!-- TOC -->
* [Table of Contents](#table-of-contents)
* [Quickwit as the TIBCO® Control Plane Audit-History Store](#quickwit-as-the-tibco-control-plane-audit-history-store)
  * [Overview](#overview)
  * [Export required variables](#export-required-variables)
  * [Install Quickwit](#install-quickwit)
    * [Create the namespace](#create-the-namespace)
    * [Choose the metastore](#choose-the-metastore)
    * [Deploy Quickwit](#deploy-quickwit)
      * [Option 1: Install with the cp-config-quickwit Helm chart](#option-1-install-with-the-cp-config-quickwit-helm-chart)
      * [Option 2: Install with plain manifests](#option-2-install-with-plain-manifests)
    * [Verify the installation](#verify-the-installation)
  * [Configure TIBCO® Control Plane to use Quickwit](#configure-tibco-control-plane-to-use-quickwit)
  * [Set retention on the audit index](#set-retention-on-the-audit-index)
  * [Security](#security)
  * [Known limitations compared to ElasticSearch](#known-limitations-compared-to-elasticsearch)
  * [High availability, backup and upgrades](#high-availability-backup-and-upgrades)
  * [Scaling out with the upstream Quickwit Helm chart](#scaling-out-with-the-upstream-quickwit-helm-chart)
* [Clean-up](#clean-up)
<!-- TOC -->

# Quickwit as the TIBCO® Control Plane Audit-History Store

The goal of this workshop is to show how to install a self-managed [Quickwit](https://quickwit.io) and use it as the
audit-history store of a self-hosted TIBCO® Control Plane, instead of ElasticSearch/OpenSearch.

> [!IMPORTANT]
> This workshop is NOT meant for production deployments. Quickwit is installed, owned and operated by you;
> TIBCO Control Plane does not ship or manage it. Size, secure, back up and upgrade it according to your own
> compliance requirements.

## Overview

* ElasticSearch remains the default audit-history store. Quickwit is opt-in, selected with
  `global.external.auditserver.mode: quickwit` in the `tibco-cp-base` chart values.
* The Control Plane OpenTelemetry collector writes audit records to Quickwit over OTLP/HTTP, and Control Plane reads
  them back through the Quickwit REST API, both on the same endpoint (default port `7280`).
* Only the audit history moves to Quickwit. The Control Plane service logs still go to your ElasticSearch/OpenSearch
  log server, which the collector requires.
* The audit records land in Quickwit's OTLP logs index `otel-logs-v0_9`, which Quickwit creates automatically when it
  starts with the OTLP endpoint enabled. This index name is specific to Quickwit **0.9.x**, so this workshop pins Quickwit `0.9.3` or a later 0.9.x patch (earlier 0.9.x patches have known
  security issues; see [Security](#security)).
* There is no migration of existing audit history from ElasticSearch, and no dual-write. Switching the mode only
  changes where new audit records are written and read from.

This workshop installs Quickwit as a single node (`quickwit run`) StatefulSet, either with the
`cp-config-quickwit` Helm chart or with plain manifests, which is enough for most Control
Plane audit volumes. For a multi-node deployment see
[Scaling out with the upstream Quickwit Helm chart](#scaling-out-with-the-upstream-quickwit-helm-chart).

Quickwit as the audit-history store needs TIBCO Control Plane **1.23.0 or later** (tibco-cp-base 1.23.0+). Earlier
releases have no `global.external.auditserver.mode` setting and always use ElasticSearch.

## Export required variables

The commands below need `bash` (or `zsh`), `kubectl`, `helm`, `envsubst` (from GNU gettext), `curl` and `jq`, and
access to the cluster that runs the Control Plane. Export the variables in every terminal you use, including the one
that runs `kubectl port-forward`.

> [!NOTE]
> We have used the prefixes `TP_` and `CP_` for the required variables.
> These prefixes stand for "TIBCO PLATFORM" and "Control Plane" respectively.

```bash
## Control Plane details (must match your tibco-cp-base installation)
export CP_INSTANCE_ID="cp1" # Control Plane instance id
export CP_NAMESPACE="${CP_INSTANCE_ID}-ns" # namespace of the tibco-cp-base release

## Helm repo specific details
export TP_TIBCO_HELM_CHART_REPO="https://tibcosoftware.github.io/tp-helm-charts" # location of charts repo url
export TP_QUICKWIT_CHART_VERSION="^1.23.0" # cp-config-quickwit chart version range (Option 1)

## Quickwit specific variables
export TP_QUICKWIT_NAMESPACE="quickwit" # namespace to install Quickwit in
export TP_QUICKWIT_IMAGE="quickwit/quickwit:v0.9.3" # Option 2 only: pin 0.9.3 or a later 0.9.x patch
export TP_QUICKWIT_STORAGE_CLASS="" # required for Option 2 (e.g. gp3, managed-csi, efs-sc); Option 1: "" = cluster default
export TP_QUICKWIT_STORAGE_SIZE="50Gi" # size of the Quickwit data volume
export TP_QUICKWIT_RETENTION_PERIOD="90 days" # how long to keep audit records, see the retention section
```

> [!NOTE]
> The data volume holds the index splits (and the metastore, when you use the file metastore). A single Quickwit
> node is the only writer, so a `ReadWriteOnce` block-storage class (for example `gp3`, `managed-csi`,
> `standard-rwo`) works. A `ReadWriteMany` file-storage class (for example Amazon EFS, Azure Files) lets the pod be
> rescheduled to another availability zone without losing the volume; it improves durability, not query speed.

## Install Quickwit

### Create the namespace

The `tibco-cp-base` default network policy allows Control Plane pods to reach namespaces labelled
`networking.platform.tibco.com/non-cp-ns=enable`. Label the Quickwit namespace so that Control Plane can reach it
when `global.tibco.createNetworkPolicy` is `true`.

```bash
kubectl create namespace ${TP_QUICKWIT_NAMESPACE}
kubectl label namespace ${TP_QUICKWIT_NAMESPACE} networking.platform.tibco.com/non-cp-ns=enable
```

> [!IMPORTANT]
> The same label also allows every pod in that namespace to reach the Control Plane pods. Use a namespace that is
> dedicated to Quickwit and run nothing else in it.

On OpenShift (for example ARO), the default restricted Security Context Constraints reject the fixed user and group
(`1005`) that the Quickwit image runs as. Allow the namespace's `default` service account, which the Quickwit pod
uses, to use the `tp-scc` SCC created in the ARO cluster-setup workshop:

```bash
# OpenShift only
oc adm policy add-scc-to-user tp-scc system:serviceaccount:${TP_QUICKWIT_NAMESPACE}:default
```

### Choose the metastore

The metastore holds the index definitions and the list of splits. Pick one:

| Metastore | When to use | Notes |
|---|---|---|
| File (default) | Single node, simplest | Stored on the data volume next to the splits. Only ONE Quickwit process may use it at a time (no locking). Back up the whole volume. |
| PostgreSQL | You already run PostgreSQL, or plan to scale out | Recommended by Quickwit for anything beyond a single node. The database must exist before Quickwit starts. |

To use the file metastore, skip to [Deploy Quickwit](#deploy-quickwit).

To use PostgreSQL, create a dedicated database and role (you can reuse the PostgreSQL server of the Control Plane, but
do NOT reuse the Control Plane databases or users), then store the connection URI in a secret:

```bash
# replace; URL-encode special characters in the password, add ?sslmode=require if your server enforces TLS
export TP_QUICKWIT_PG_URI="postgres://quickwit:<password>@<postgres-host>:5432/quickwit_metastore"

kubectl -n ${TP_QUICKWIT_NAMESPACE} create secret generic quickwit-metastore \
  --from-literal=QW_METASTORE_URI="${TP_QUICKWIT_PG_URI}"
```

> [!IMPORTANT]
> Quickwit migrates the PostgreSQL metastore schema on startup, and the migration is **one-way**: for example a
> metastore that Quickwit 0.9 has started against can no longer be used by Quickwit 0.8. Always back up the metastore
> database (`pg_dump -Fc`) before you start a new Quickwit version against it.

### Deploy Quickwit

Choose one of the two options. Both deploy the same single-node Quickwit 0.9 with the OTLP endpoint that Control Plane
writes to enabled, a Service `quickwit` on port `7280`, and a data volume `quickwit-data`.

`TP_QUICKWIT_CHART_VERSION="^1.23.0"` installs the newest released `cp-config-quickwit` 1.x chart from 1.23.0 on. A
`^` range does not match pre-release charts: to try a pre-release, set the exact version instead (for example
`1.23.0-alpha.1`).

#### Option 1: Install with the cp-config-quickwit Helm chart

The `cp-config-quickwit` chart (recommended) pins Quickwit `0.9.3`, runs it as a single writer and creates a
NetworkPolicy that admits only the Control Plane namespaces on port `7280`.

```bash
helm upgrade --install --wait --timeout 10m \
  -n ${TP_QUICKWIT_NAMESPACE} cp-config-quickwit cp-config-quickwit \
  --labels layer=1 \
  --repo "${TP_TIBCO_HELM_CHART_REPO}" --version "${TP_QUICKWIT_CHART_VERSION}" -f - <<EOF
networkPolicy:
  # required: only namespaces of this Control Plane instance may reach Quickwit
  controlPlaneInstanceId: "${CP_INSTANCE_ID}"
storage:
  storageClass: "${TP_QUICKWIT_STORAGE_CLASS}" # "" uses the cluster default storage class
  size: "${TP_QUICKWIT_STORAGE_SIZE}"
  # accessModes: [ReadWriteMany] # with a ReadWriteMany storage class (Amazon EFS, Azure Files)
# uncomment to use the PostgreSQL metastore (secret created in the previous section)
# metastore:
#   backend: postgresql
#   postgresql:
#     existingSecret: quickwit-metastore
EOF
```

> [!NOTE]
> The chart keeps the `quickwit-data` PVC when the release is uninstalled (`storage.retainOnDelete: true`), so an
> accidental `helm uninstall` does not delete the audit history. Run `helm show values cp-config-quickwit --repo
> "${TP_TIBCO_HELM_CHART_REPO}"` for all options (image, resources, node placement, extra NetworkPolicy peers).

Continue with [Verify the installation](#verify-the-installation).

#### Option 2: Install with plain manifests

Use this option to run any Quickwit 0.9.x without the chart. The manifest below uses the file metastore; for
PostgreSQL, uncomment the `envFrom` block. Set `TP_QUICKWIT_STORAGE_CLASS` first: with an empty value the PVC
gets `storageClassName: ""`, which disables dynamic provisioning and leaves it `Pending`.

First restrict access, so Quickwit is never reachable unrestricted, not even while it starts (Option 1 creates
this NetworkPolicy itself).

Quickwit has no built-in authentication: anyone who can reach port `7280` can search, ingest and **delete indexes**.
Allow ingress only from the Control Plane namespaces:

```bash
kubectl apply -n ${TP_QUICKWIT_NAMESPACE} -f <(envsubst '${CP_INSTANCE_ID}' << 'EOF'
apiVersion: networking.k8s.io/v1
kind: NetworkPolicy
metadata:
  name: quickwit
spec:
  podSelector:
    matchLabels:
      app.kubernetes.io/name: quickwit
  policyTypes:
    - Ingress
  ingress:
    # Control Plane namespaces (labelled by tibco-cp-base) on the REST/OTLP port only
    - from:
        - namespaceSelector:
            matchLabels:
              platform.tibco.com/controlplane-instance-id: ${CP_INSTANCE_ID}
      ports:
        - port: 7280
          protocol: TCP
EOF
)
```

> [!NOTE]
> A NetworkPolicy is only enforced if your cluster network plugin supports it (for example Calico, Cilium,
> Azure NPM, the Amazon VPC CNI with network policy enabled).

Then deploy Quickwit:

```bash
kubectl apply -n ${TP_QUICKWIT_NAMESPACE} -f <(envsubst '${TP_QUICKWIT_IMAGE}, ${TP_QUICKWIT_STORAGE_CLASS}, ${TP_QUICKWIT_STORAGE_SIZE}' << 'EOF'
apiVersion: v1
kind: ConfigMap
metadata:
  name: quickwit-config
data:
  quickwit.yaml: |
    # node-config SCHEMA version (not the Quickwit version): Quickwit 0.9.x accepts only "0.8"
    version: "0.8"
    node_id: quickwit-node
    listen_address: 0.0.0.0
    data_dir: /quickwit/qwdata
    default_index_root_uri: /quickwit/qwdata/indexes
    rest:
      listen_port: 7280
    indexer:
      enable_otlp_endpoint: true
---
apiVersion: v1
kind: PersistentVolumeClaim
metadata:
  name: quickwit-data
spec:
  accessModes:
    - ReadWriteOnce # use ReadWriteMany with an RWX storage class (EFS, Azure Files)
  storageClassName: "${TP_QUICKWIT_STORAGE_CLASS}"
  resources:
    requests:
      storage: ${TP_QUICKWIT_STORAGE_SIZE}
---
apiVersion: v1
kind: Service
metadata:
  name: quickwit
  labels:
    app.kubernetes.io/name: quickwit
spec:
  type: ClusterIP
  selector:
    app.kubernetes.io/name: quickwit
  ports:
    - name: rest
      port: 7280
      targetPort: rest
---
apiVersion: v1
kind: Service
metadata:
  name: quickwit-headless
  labels:
    app.kubernetes.io/name: quickwit
spec:
  clusterIP: None
  selector:
    app.kubernetes.io/name: quickwit
  ports:
    - name: rest
      port: 7280
      targetPort: rest
---
apiVersion: apps/v1
kind: StatefulSet
metadata:
  name: quickwit
  labels:
    app.kubernetes.io/name: quickwit
spec:
  serviceName: quickwit-headless
  # Single writer: the data volume (and the file metastore) must never be used by two pods.
  replicas: 1
  updateStrategy:
    type: RollingUpdate
  selector:
    matchLabels:
      app.kubernetes.io/name: quickwit
  template:
    metadata:
      labels:
        app.kubernetes.io/name: quickwit
    spec:
      automountServiceAccountToken: false
      securityContext:
        runAsNonRoot: true
        runAsUser: 1005
        runAsGroup: 1005
        fsGroup: 1005
        # avoid re-chowning every split on each restart
        fsGroupChangePolicy: OnRootMismatch
        seccompProfile:
          type: RuntimeDefault
      containers:
        - name: quickwit
          image: ${TP_QUICKWIT_IMAGE}
          command: ["quickwit"]
          args: ["run"]
          env:
            - name: QW_CONFIG
              value: /quickwit/config/quickwit.yaml
            # no usage reports to quickwit.io from your cluster
            - name: QW_DISABLE_TELEMETRY
              value: "1"
          # uncomment to use the PostgreSQL metastore
          # envFrom:
          #   - secretRef:
          #       name: quickwit-metastore
          ports:
            - name: rest
              containerPort: 7280
            - name: grpc
              containerPort: 7281
          startupProbe:
            httpGet:
              path: /health/livez
              port: rest
            periodSeconds: 5
            failureThreshold: 24
          livenessProbe:
            httpGet:
              path: /health/livez
              port: rest
            periodSeconds: 10
          readinessProbe:
            httpGet:
              path: /health/readyz
              port: rest
            periodSeconds: 10
          resources:
            requests:
              cpu: 500m
              memory: 1Gi
            limits:
              cpu: "2"
              memory: 4Gi
          securityContext:
            allowPrivilegeEscalation: false
            capabilities:
              drop:
                - ALL
          volumeMounts:
            - name: config
              mountPath: /quickwit/config
              readOnly: true
            - name: data
              mountPath: /quickwit/qwdata
      volumes:
        - name: config
          configMap:
            name: quickwit-config
        - name: data
          # A standalone PVC (not a volumeClaimTemplate), so the single pod always binds the same volume.
          persistentVolumeClaim:
            claimName: quickwit-data
EOF
)
```

> [!NOTE]
> Set `TP_QUICKWIT_STORAGE_CLASS` before applying: an empty `storageClassName: ""` disables dynamic provisioning and
> leaves the PVC `Pending`. To use the cluster default storage class instead, delete the `storageClassName` line.
> The resources above are a starting point; increase memory first if indexing falls behind or searches time out.
> Quickwit reads `quickwit.yaml` only at startup: after changing the ConfigMap, run
> `kubectl -n ${TP_QUICKWIT_NAMESPACE} rollout restart statefulset/quickwit`.

To keep the index splits in object storage instead of on the data volume (for example Amazon S3), set
`default_index_root_uri: s3://<bucket>/quickwit-indexes` and add a `storage.s3.region` block to `quickwit.yaml`, and
give the pod access to the bucket (IRSA / workload identity, or `AWS_ACCESS_KEY_ID`/`AWS_SECRET_ACCESS_KEY` from a
secret). Use the PostgreSQL metastore in that case. See the
[Quickwit storage configuration](https://quickwit.io/docs/configuration/storage-config).

### Verify the installation

```bash
kubectl -n ${TP_QUICKWIT_NAMESPACE} rollout status statefulset/quickwit --timeout=5m

# in a separate terminal: kubectl -n ${TP_QUICKWIT_NAMESPACE} port-forward svc/quickwit 7280:7280
curl -s -w '\n' http://localhost:7280/api/v1/version
curl -s -w '\n' http://localhost:7280/health/readyz
curl -s http://localhost:7280/api/v1/indexes/otel-logs-v0_9 | jq -r '.index_config.index_id'
```

The version must report `v0.9.x` and the last command must print `otel-logs-v0_9`: Quickwit creates the OTLP logs
index on startup.

## Configure TIBCO® Control Plane to use Quickwit

Add the following to your `tibco-cp-base` values (for example the values file created in your platform workshop,
such as [EKS](../eks/control-plane/README.md#tibco-cp-base-chart-values)) and upgrade the release:

```yaml
otel-collector:
  # the collector writes the audit records; it is required for the audit history in both modes
  enabled: true
global:
  external:
    # the collector also needs your log server (ElasticSearch/OpenSearch) for the Control Plane service logs
    logserver:
      endpoint: "${TP_LOGSERVER_ENDPOINT}"
      index: "${TP_LOGSERVER_INDEX}"
      username: "${TP_LOGSERVER_USERNAME}"
      password: "${TP_LOGSERVER_PASSWORD}"
    auditserver:
      mode: quickwit # es (default) | quickwit
      quickwit:
        # Quickwit REST base URL (http or https), required when mode is quickwit.
        # Format: http://quickwit.<TP_QUICKWIT_NAMESPACE>.svc.cluster.local:7280
        endpoint: "http://quickwit.quickwit.svc.cluster.local:7280"
        # index: "" # optional; leave empty to use otel-logs-v0_9
```

The `${TP_LOGSERVER_*}` placeholders are the log server variables exported in your platform workshop (they expand
when you add this block to the `envsubst` values file there); in a plain values file, put the literal values instead.

| Key | Required | Description |
|---|---|---|
| `otel-collector.enabled` | yes | The Control Plane OpenTelemetry collector writes the audit records. With `mode: quickwit` it sends them to Quickwit over OTLP/HTTP (`<endpoint>/api/v1/otlp`) instead of ElasticSearch. |
| `global.external.logserver.*` | yes, when the collector is enabled | The collector still sends the Control Plane service logs to your ElasticSearch/OpenSearch log server, so `endpoint`, `index`, `username` and `password` are required. Only the audit history moves to Quickwit. |
| `global.external.auditserver.mode` | yes | `es` (default) writes/reads audit history in ElasticSearch. `quickwit` writes/reads it in Quickwit. |
| `global.external.auditserver.quickwit.endpoint` | yes, for `quickwit` | REST base URL of Quickwit: `http://` or `https://`, a host and an optional port, with no credentials, query or fragment. Control Plane uses it for both OTLP writes and searches. |
| `global.external.auditserver.quickwit.index` | no | Override the audit index. Leave it empty with Quickwit 0.9.x. Only needed if you run a Quickwit version whose OTLP logs index has a different name, or route audit records to your own index; such an index must be created by you with the Quickwit OTEL logs doc mapping. It must be a valid Quickwit index id: a letter followed by 2 to 254 letters, digits, `-`, `_` or `.`. |

> [!NOTE]
> You do not need to create or tune the `otel-logs-v0_9` index. Quickwit creates it on startup, and its
> default OTEL mapping stores the fields Control Plane uses to scope audit queries (such as the data plane and app
> ids) as raw, case-sensitive values, which is what Control Plane expects. Do not change its doc mapping.

The chart validates these values and fails the render (instead of deploying a broken configuration), for example
when `mode` is not `es` or `quickwit`, when `mode: quickwit` is set without a valid endpoint or index, or when the
collector is enabled without a log server. Read the error message, fix the values and upgrade again.

> [!IMPORTANT]
> Switching from `es` to `quickwit` does not copy existing audit history. After the switch, the Control Plane audit
> views show only records written to Quickwit. Keep your ElasticSearch audit index for as long as your compliance
> policy requires, or switch back to `mode: es` to view it.

## Set retention on the audit index

Quickwit keeps data forever unless the index has a retention policy. The retention period of audit history is a
compliance decision that you own. Apply it right after the installation, before Control Plane starts writing audit
records.

Quickwit 0.9 updates an index by replacing its whole configuration, so read the current configuration, add the
retention policy and write it back:

```bash
# with the port-forward from the previous section running
export QW="http://localhost:7280"

# a 404 on the first call means the OTLP endpoint is not enabled (indexer.enable_otlp_endpoint in quickwit.yaml)
curl -sSf "${QW}/api/v1/indexes/otel-logs-v0_9" -o otel-logs-v0_9-metadata.json \
  && jq --arg period "${TP_QUICKWIT_RETENTION_PERIOD}" \
      '.index_config + {version: (.index_config.version // .version), retention: {period: $period, schedule: "daily"}}' \
      otel-logs-v0_9-metadata.json > otel-logs-v0_9.json \
  && curl -sSf -X PUT -H 'Content-Type: application/json' \
      --data-binary @otel-logs-v0_9.json "${QW}/api/v1/indexes/otel-logs-v0_9" > /dev/null \
  && echo "retention applied"

# verify
curl -sSf "${QW}/api/v1/indexes/otel-logs-v0_9" | jq '.index_config.retention'
```

> [!NOTE]
> Retention is applied by the Quickwit janitor on its schedule and deletes whole splits whose newest record is older
> than the period, so records can be kept slightly longer than the period, never shorter. Omitting `retention` in a
> later index update REMOVES the policy; always start from the current configuration as shown above.

## Third-party software

Quickwit is third-party open-source software ([quickwit-oss/quickwit](https://github.com/quickwit-oss/quickwit)),
installed from the upstream `quickwit/quickwit` image. It has been released under Apache-2.0 since v0.9.0. Use v0.9.3 or
later; never use 0.8.x or older, which were released under the AGPL-3.0. TIBCO does not build or patch this image.

## Air-gapped / private registry

Mirror the image to your registry yourself, keeping the multi-arch index (for example
`crane copy quickwit/quickwit:v0.9.3 <your-registry>/<project>/quickwit/quickwit:v0.9.3`), and create a pull secret
in `${TP_QUICKWIT_NAMESPACE}`. Then:

* **Option 1 (chart):** add `--set image.registry=<your-registry>/<project>` and
  `--set 'imagePullSecrets={<pull-secret>}'`. The chart also pins the image digest; a copy that keeps the index keeps
  the digest, otherwise add `--set image.digest=` to pull by tag.
* **Option 2 (manifests):** set `TP_QUICKWIT_IMAGE` to the mirrored image and add `imagePullSecrets` to the
  StatefulSet pod spec.

## Security

* **No built-in authentication.** Keep Quickwit inside the cluster, never expose it through an ingress or a
  `LoadBalancer` service, and restrict it with a NetworkPolicy (created by the chart in Option 1, or
  the one applied first in [Option 2](#option-2-install-with-plain-manifests)).
* **Kubernetes access.** `kubectl port-forward` bypasses the NetworkPolicy: anyone allowed to port-forward or exec
  into pods in the Quickwit namespace can search and delete the audit history. Restrict the `pods/portforward` and
  `pods/exec` RBAC permissions in that namespace to the operators who manage Quickwit.
* **Encryption in transit.** Quickwit serves plain HTTP. If your policy requires TLS between Control Plane and
  Quickwit, place a TLS-terminating proxy or a service mesh in front of it and use an `https://` endpoint.
* **Encryption at rest.** Use an encrypted storage class / bucket and an encrypted PostgreSQL instance.
* **Image version.** Run Quickwit v0.9.3 or a later 0.9.x patch; earlier 0.9.x patches have known security issues.
  The chart pins the image by tag and digest.
* **No credentials from the Control Plane.** The Control Plane connects to Quickwit without credentials: the
  endpoint is a plain `http(s)://host:port[/path]` URL, and an endpoint with `user:password@` is refused at install
  time. Access control is the NetworkPolicy plus the Kubernetes RBAC above. A TLS proxy in front of Quickwit
  (see *Encryption in transit*) must therefore not require client credentials from the Control Plane. Proxy authentication is
  not supported in this release.

## Known limitations compared to ElasticSearch

In `quickwit` mode the Control Plane AuditTrail and alert views are served from Quickwit with the same access
scoping as on ElasticSearch: a user sees only the events of their own subscription (and the system events of the
data planes they are entitled to). A filter is never silently dropped in a way that returns more records than
ElasticSearch would. The differences from ElasticSearch are:

| Area | Behavior on Quickwit |
|---|---|
| Application logs (App Log viewer and App Log export) | Not supported: Quickwit stores the Control Plane audit history only. These requests answer HTTP `501 Not Implemented` (`application logs are not supported on the Quickwit log store`). |
| Filters that cannot be translated exactly | Rejected with HTTP `400 Bad Request` (`query not supported by the quickwit audit store: ...`): TransactionLog column filters, exclusion (`is not`, `is empty`), the free-text box with `=`, filters on columns other than data plane, app id, message, level and time, any extra-property filter, two filters of the same kind combined with AND, the AuditSafe free-text box, a message filter containing punctuation other than `-`, `/` and `@` (for example `foo.bar`, `foo_bar`, an IP address or a time), letters outside the Latin, Greek and Cyrillic alphabets (for example CJK), a word over 254 bytes or a multi-word phrase, a "contains" value with a space, any punctuation, an inner `*` or `?` or uppercase letters, search options other than query, size, from, sort, search_after, track_total_hits, _source, collapse and aggregations (for example `post_filter`), and time ranges with numeric bounds, a time zone or two operators on one side. Remove or change the filter. |
| Filters applied more narrowly than on ElasticSearch | These may return FEWER rows, never more: "contains" and the keyword box are whole-token approximations, an OR across columns applies only its first supported alternative, and a one-word "contains" (`~`) matches that whole word: `*disk*` finds `disk` but not `diskless`. |
| Column auto-complete and aggregation-based counts | Not available (Quickwit aggregations are not used); auto-complete lists are empty. |
| Collapsed (one row per transaction) views | Not supported; one row is shown per record. |
| Updating or deleting audit events | Audit events, alerts included, are immutable. The alert update/delete API returns `501 Not Implemented` by design. |
| Alert lookup by id | Supported. Alert ids are lowercase UUIDs; an id that is not lowercase is rejected with HTTP `400 Bad Request`. |
| Sorting on description, extra properties or payload columns | Ignored; results fall back to newest first. |
| Paging depth | `offset + page size` is limited to 10,000 records; refine the time range or filters to go further. |
| Ordering of identical timestamps | Records with identical sort values can move between pages if Quickwit merges splits between page requests. |

<!-- Source: tp-o11y-service known-gaps list and access-scope design; keep in sync. -->


## High availability, backup and upgrades

This workshop installs a single Quickwit node, so audit writes and searches are unavailable while the pod restarts.
Control Plane does not provide HA or backup for Quickwit; plan them as part of your operations:

* **Backup.** Back up the data volume (volume snapshots) and, if used, the PostgreSQL metastore database. Take both
  at the same time so the split list in the metastore matches the splits on storage. With object storage, enable
  bucket versioning.
* **Restore.** Restore the volume (and the metastore database) and start the StatefulSet; Quickwit serves the
  restored splits.
* **Upgrades.** Stay on 0.9.x, at least 0.9.3: the Control Plane default index name `otel-logs-v0_9` belongs to Quickwit 0.9. Back up
  the metastore before every upgrade (the PostgreSQL schema migration is one-way). With Option 1, prefer upgrading to a
  newer `cp-config-quickwit` chart version, which pins the new tag and its digest together. To change only the image,
  set the tag AND the digest: the chart pins the image by digest, so changing the tag alone keeps the old image.

  ```bash
  export TP_QUICKWIT_NEW_TAG="v0.9.x" # replace with the new 0.9.x image tag
  # digest of that tag (multi-arch index), e.g. from: docker buildx imagetools inspect quickwit/quickwit:<tag>
  # or "" to pull by tag only
  export TP_QUICKWIT_NEW_DIGEST="sha256:..."
  # Option 1 (chart)
  helm upgrade -n ${TP_QUICKWIT_NAMESPACE} cp-config-quickwit cp-config-quickwit \
    --repo "${TP_TIBCO_HELM_CHART_REPO}" --version "${TP_QUICKWIT_CHART_VERSION}" \
    --reuse-values --set image.tag="${TP_QUICKWIT_NEW_TAG}" --set image.digest="${TP_QUICKWIT_NEW_DIGEST}"
  # Option 2 (plain manifests)
  kubectl -n ${TP_QUICKWIT_NAMESPACE} set image statefulset/quickwit quickwit="${TP_QUICKWIT_IMAGE%:*}:${TP_QUICKWIT_NEW_TAG}"
  ```

## Scaling out with the upstream Quickwit Helm chart

For larger audit volumes, Quickwit can run as separate indexer, searcher, metastore, control-plane and janitor
components using the [upstream Quickwit Helm chart](https://quickwit.io/docs/deployment/kubernetes/helm)
(`helm repo add quickwit https://helm.quickwit.io`). A multi-node deployment requires object storage for the splits
and the PostgreSQL metastore; the file metastore and a shared data volume are single-writer and must not be used.
Pin the image to Quickwit 0.9.x (v0.9.3 or later), enable the OTLP endpoint on the indexers, and point
`global.external.auditserver.quickwit.endpoint` at the Quickwit service that routes REST requests (search and OTLP
ingest) to the cluster.

# Clean-up

Switch Control Plane back to ElasticSearch first (`global.external.auditserver.mode: es`), then remove Quickwit:

```bash
# Option 1 (chart)
helm uninstall -n ${TP_QUICKWIT_NAMESPACE} cp-config-quickwit
kubectl -n ${TP_QUICKWIT_NAMESPACE} delete secret quickwit-metastore --ignore-not-found
```

```bash
# Option 2 (plain manifests); the NetworkPolicy goes last so Quickwit is never reachable unrestricted
kubectl -n ${TP_QUICKWIT_NAMESPACE} delete statefulset quickwit --wait=true
kubectl -n ${TP_QUICKWIT_NAMESPACE} delete service quickwit quickwit-headless
kubectl -n ${TP_QUICKWIT_NAMESPACE} delete configmap quickwit-config
kubectl -n ${TP_QUICKWIT_NAMESPACE} delete secret quickwit-metastore --ignore-not-found
kubectl -n ${TP_QUICKWIT_NAMESPACE} delete networkpolicy quickwit
```

> [!IMPORTANT]
> Deleting the `quickwit-data` PVC (and dropping the metastore database) permanently deletes the audit history stored
> in Quickwit. Make sure your retention obligations allow it before you run:
> `kubectl -n ${TP_QUICKWIT_NAMESPACE} delete pvc quickwit-data && kubectl delete namespace ${TP_QUICKWIT_NAMESPACE}`
