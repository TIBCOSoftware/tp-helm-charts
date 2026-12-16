<!-- 
 Copyright (c) 2023-2026. Cloud Software Group, Inc.
 This file is subject to the license terms contained
 in the license file that is distributed with this file. 
-->

Table of Contents
=================
<!-- TOC -->
* [Table of Contents](#table-of-contents)
* [TIBCO® Control Plane EKS Workshop](#tibco-control-plane-eks-workshop)
  * [Export required variables](#export-required-variables)
  * [Install External DNS](#install-external-dns)
  * [Create-Configure AWS Resources](#create-configure-aws-resources)
    * [Using AWS CLI](#using-aws-cli)
      * [Create Amazon EFS](#create-amazon-efs)
      * [Create Amazon RDS instance](#create-amazon-rds-instance)
      * [Create Amazon RDS for Oracle instance [OPTIONAL]](#create-amazon-rds-for-oracle-instance-optional)
        * [Prepare the Oracle database for TIBCO Control Plane](#prepare-the-oracle-database-for-tibco-control-plane)
    * [Using Crossplane claims](#using-crossplane-claims)
      * [Pre-requisites to create namespace and service account](#pre-requisites-to-create-namespace-and-service-account)
      * [Install Crossplane claims](#install-crossplane-claims)
      * [Install Crossplane claims for RDS Oracle instance [OPTIONAL]](#install-crossplane-claims-for-rds-oracle-instance-optional)
    * [Verifying AWS Resources creation](#verifying-aws-resources-creation)
    * [Create Storage Class](#create-storage-class)
* [TIBCO® Control Plane Deployment](#tibco-control-plane-deployment)
  * [Configure Route53 records, Certificates](#configure-route53-records-certificates)
  * [Install Additional Ingress Controller [OPTIONAL]](#install-additional-ingress-controller-optional)
    * [Traefik Ingress Controller](#install-traefik-ingress-controller)
  * [Information needed to be set on TIBCO® Control Plane](#information-needed-to-be-set-on-tibco-control-plane)
  * [Export additional variables required for chart values](#export-additional-variables-required-for-chart-values)
  * [Create prerequisite secrets](#create-prerequisite-secrets)
    * [Generate and Create session-keys Secret (Required)](#generate-and-create-session-keys-secret-required)
    * [Generate and Create cporch-encryption-secret (Required)](#generate-and-create-cporch-encryption-secret-required)
  * [tibco-cp-base Chart values](#tibco-cp-base-chart-values)
  * [tibco-cp-base Chart values for Oracle [OPTIONAL]](#tibco-cp-base-chart-values-for-oracle-optional)
    * [Provide the Oracle JDBC driver](#provide-the-oracle-jdbc-driver)
    * [Create the Oracle database Secrets](#create-the-oracle-database-secrets)
    * [Oracle values](#oracle-values)
    * [Expected limitations on Oracle (preview)](#expected-limitations-on-oracle-preview)
  * [Next Steps](#Next-steps)
* [Clean-up](#clean-up)
<!-- TOC -->

# TIBCO® Control Plane EKS Workshop

The goal of this workshop is to provide hands-on experience to prepare Amazon EKS cluster to be used as a TIBCO® Control Plane. In order to deploy TIBCO Control Plane, you need to have a Kubernetes cluster with some necessary tools installed. This workshop will guide you to install the necessary tools.

> [!IMPORTANT]
> This workshop is NOT meant for production deployments.

To perform the steps mentioned in this workshop document, it is assumed you already have an Amazon EKS cluster created and can connect to it.

> [!Note]
> To create Amazon EKS cluster and connect to it using kubeconfig, please refer 
> [steps for EKS cluster creation](../cluster-setup/README.md#amazon-eks-cluster-creation)

## Export required variables

Following variables are required to be set to run the scripts and are referred throughout the document.
Please set/adjust the values of the variables as expected.

> [!NOTE]
> We have used the prefixes `TP_` and `CP_` for the required variables.
> These prefixes stand for "TIBCO PLATFORM" and "Control Plane" respectively.

```bash
## AWS specific values
export AWS_PAGER=""
export AWS_REGION="us-west-2" # aws region to be used for deployments
export TP_CLUSTER_REGION="${AWS_REGION}"
export TP_WAIT_FOR_RESOURCE_AVAILABLE="false"

## Cluster configuration specific variables
export TP_VPC_CIDR="10.180.0.0/16" # vpc cidr for the cluster
export TP_SERVICE_CIDR="172.20.0.0/16" # service IPv4 cidr for the cluster
export TP_CLUSTER_NAME="eks-cluster-${CLUSTER_REGION}" # name of the EKS cluster prvisioned, used for chart deployment
export KUBECONFIG=`pwd`/${TP_CLUSTER_NAME}.yaml # kubeconfig saved as cluster name yaml

## Helm repo specific details
export TP_TIBCO_HELM_CHART_REPO="https://tibcosoftware.github.io/tp-helm-charts" # location of charts repo url

## Domain, Storage related values and Network policy flag
export TP_HOSTED_ZONE_DOMAIN="aws.example.com" # replace with the Top Level Domain (TLD) to be used
export TP_STORAGE_CLASS_EFS=efs-sc # name of efs storge class
export TP_ENABLE_NETWORK_POLICY="true" # set to true to enable network policies

## TIBCO Control Plane RDS specific details
export TP_RDS_AVAILABILITY="public" # public or private
export TP_RDS_USERNAME="TP_rdsadmin" # replace with desired master username
export TP_RDS_MASTER_PASSWORD="TP_DBAdminPassword" # replace with desired master user password
export TP_RDS_INSTANCE_CLASS="db.t3.medium" # replace with desired db instance class
export TP_RDS_PORT="5432" # replace with desired db port

## OPTIONAL: Amazon RDS for Oracle specific details (used only by create-rds.sh with TP_RDS_ENGINE=oracle)
## Uncomment and adjust only the values you want to override; the defaults are shown
# export TP_RDS_ORACLE_EDITION="se2" # se2 (Standard Edition 2, License Included) or ee (Enterprise Edition, Bring Your Own License)
# export TP_RDS_ORACLE_LICENSE_MODEL="" # derived from the edition when empty (license-included or bring-your-own-license)
# export TP_RDS_ORACLE_ENGINE_VERSION="" # newest 19c release update offered in the region when empty
# export TP_RDS_ORACLE_INSTANCE_CLASS="db.m5.large" # replace with desired db instance class
# export TP_RDS_ORACLE_DB_NAME="TPCP" # PDB name; this is the service name the Control Plane connects to
# export TP_RDS_ORACLE_USERNAME="tpadmin" # master username: letters and digits, starting with a letter
# export TP_RDS_ORACLE_MASTER_PASSWORD="" # leave unset to generate one; it is printed once by the script
# export TP_RDS_ORACLE_ALLOCATED_STORAGE="20" # allocated storage in GiB
# export TP_RDS_ORACLE_SSL="false" # set to true to add the SSL option (TCPS listener on port 2484)
# export TP_RDS_ORACLE_INSTANCE_ID="${TP_CLUSTER_NAME}-oracle-db" # RDS db instance identifier, also used by the clean-up; with TLS at most 32 minus the region length (23 in us-west-2)

## Required by external-dns chart
export TP_MAIN_INGRESS_CONTROLLER=alb
export TP_INGRESS_CONTROLLER=traefik # This value can be same as TP_MAIN_INGRESS_CONTROLLER, traefik if you're using traefik

## Required for configuring Logserver for TIBCO Control Plane services
export TP_LOGSERVER_ENDPOINT="" # logserver endpoint
export TP_LOGSERVER_INDEX="" # logserver index to push the logs to
export TP_LOGSERVER_USERNAME="" # logserver username
export TP_LOGSERVER_PASSWORD="" # logserver password
```

> [!NOTE]
> The audit history of the Control Plane is stored in ElasticSearch by default. To store it in a self-managed
> Quickwit instead, see [Quickwit as the TIBCO Control Plane audit-history store](../../quickwit-audit-store/README.md).

## Install External DNS

Before creating ingress on this EKS cluster, we need to install [external-dns](https://github.com/kubernetes-sigs/external-dns/tree/master/charts/external-dns)

> [!NOTE]
> In the chart installation commands starting in this section & continued in next sections, you will see labels added
> in the helm upgrade command i.e. --labels layer=number. Adding labels is supported in helm version v3.13 and above. Label
> numbers are added to identify the dependency of chart installations, so that uninstallation can be done in reverse
> sequence (starting with charts not labelled first).


```bash
# install external-dns
helm upgrade --install --wait --timeout 1h --create-namespace --reuse-values \
  -n external-dns-system external-dns external-dns \
  --labels layer=0 \
  --repo "https://kubernetes-sigs.github.io/external-dns" --version "1.22.0" -f - <<EOF
policy: upsert-only # required since chart 1.22.0; upsert-only preserves prior (implicit) default behavior
serviceAccount:
  create: false
  name: external-dns 
extraArgs:
  # add filter to only sync only public Ingresses with this annotation
  - "--ingress-class=${TP_MAIN_INGRESS_CONTROLLER}"
sources:
  - ingress
  - service
domainFilters:
  - ${TP_HOSTED_ZONE_DOMAIN}
EOF
```

## Create-Configure AWS Resources

### Using AWS CLI

> [!IMPORTANT]
> The AWS CLI path does not create the Control Plane namespace or its service account. Before you
> [create the prerequisite secrets](#create-prerequisite-secrets), create both with the commands in
> [Pre-requisites to create namespace and service account](#pre-requisites-to-create-namespace-and-service-account)
> (namespace `${CP_INSTANCE_ID}-ns` and service account `${CP_INSTANCE_ID}-sa`); skip the crossplane claims themselves.

Change the directory to [../scripts/](../scripts/) to proceed with the next steps.
```bash
cd ../scripts/
```

#### Create Amazon EFS
Before deploying `storage class`; we need to set up AWS EFS. For more information about EFS, please refer:
* workshop to create EFS: [link](https://archive.eksworkshop.com/beginner/190_efs/launching-efs/)
* create EFS in AWS console: [link](https://docs.aws.amazon.com/efs/latest/ug/gs-step-two-create-efs-resources.html)
* create EFS with scripts: [link](https://github.com/kubernetes-sigs/aws-efs-csi-driver/blob/master/docs/efs-create-filesystem.md)

We have provided an [EFS creation script](../scripts/create-efs-control-plane.sh) to create EFS.
```bash
./create-efs-control-plane.sh
```
#### Create Amazon RDS instance

We have provided a [RDS creation script](../scripts/create-rds.sh) to create RDS instance.
```bash
export ${TP_WAIT_FOR_RESOURCE_AVAILABLE}="false" # set to true to wait for resources to be available, before proceeding
./create-rds.sh
```

> [!IMPORTANT]
> Please note that the RDS db instance created above does not enforce SSL, by default. It has to be manually configured.
> To enforce SSL while to connecting to the instance, please follow the steps mentioned under [Requiring an SSL connection to a PostgreSQL DB instance](https://docs.aws.amazon.com/AmazonRDS/latest/UserGuide/PostgreSQL.Concepts.General.SSL.html#PostgreSQL.Concepts.General.SSL.Requiring)

#### Create Amazon RDS for Oracle instance [OPTIONAL]

Follow this section only if you want the TIBCO Control Plane platform schemas on Oracle. Oracle support is a preview:
it provisions the database and schemas (preview), and some Control Plane services are not expected to reach `Ready` on
Oracle yet. Please read [Expected limitations on Oracle (preview)](#expected-limitations-on-oracle-preview) before you
start.

> [!IMPORTANT]
> With the [Oracle values](#oracle-values), every database setting of tibco-cp-base points at Oracle; no tibco-cp-base
> component can be pointed at the PostgreSQL instance. Other Control Plane charts behave differently:
> * tibco-cp-ai-agent uses its own database configuration (`provider-cp-ai-agent-database-config`) and can still use
>   the PostgreSQL instance.
> * tibco-cp-hawk reads the database configuration of tibco-cp-base (`provider-cp-database-config`) by default, so on
>   an Oracle Control Plane it is pointed at Oracle, which it does not support.
> * tibco-cp-mcp-hub in Control Plane mode also reads that configuration, so it must use its Oracle support
>   (`global.tibco.mcpHub.db.type: oracle`) and cannot use the PostgreSQL instance.
>
> Please create the PostgreSQL instance with the previous step first if you install charts that need it.

The same [RDS creation script](../scripts/create-rds.sh) creates the Oracle instance when `TP_RDS_ENGINE=oracle` is set.
It reads only the `TP_RDS_ORACLE_*` variables (see [Export required variables](#export-required-variables)), so the
PostgreSQL settings such as `TP_RDS_PORT` and `TP_RDS_MASTER_PASSWORD` are not used. All resources it creates carry an
`-oracle-` name: the instance `${TP_CLUSTER_NAME}-oracle-db` (unless `TP_RDS_ORACLE_INSTANCE_ID` names it), the subnet
group `${TP_CLUSTER_NAME}-oracle-subnet-group`, the security group `${TP_CLUSTER_NAME}-oracle-rds-sg` and, with SSL, the
option group `${TP_CLUSTER_NAME}-oracle-options`.

```bash
# private availability is recommended for Oracle; the security group allows only the VPC CIDR in either case
TP_RDS_ENGINE=oracle TP_RDS_AVAILABILITY=private TP_WAIT_FOR_RESOURCE_AVAILABLE=true ./create-rds.sh
```

The script validates the inputs, resolves the newest Oracle 19c release update offered in your region (unless
`TP_RDS_ORACLE_ENGINE_VERSION` is set; Spatial Patch Bundle versions are skipped) and checks that the instance class can
be ordered for that version and licence model, all before it creates anything. Creating an Oracle instance usually takes
longer than a PostgreSQL one; with `TP_WAIT_FOR_RESOURCE_AVAILABLE=true` the script waits for it and then prints the
host, port, service name, master user and a values snippet for tibco-cp-base.

About the master password:
* `TP_RDS_ORACLE_MASTER_PASSWORD` must be 8-30 printable ASCII characters without `/`, `"`, `@`, `&`, `'`, `\`,
  `` ` `` or spaces, and must not start with `-`. Like the PostgreSQL password, it is passed to the AWS CLI on the
  command line.
* If you do not set it, the script generates one when it creates the instance and prints it once, right after the
  create request is accepted (before the wait, so a failed or interrupted wait does not lose it). Store it securely and
  do not commit it.

Running the script again is safe: existing resources are reused and only what is missing is added. If the instance
already exists:
* It is used as it is. The script does not resolve the engine version or check the instance class again, and it takes
  the database name, master user and engine from the instance; if `TP_RDS_ORACLE_DB_NAME`, `TP_RDS_ORACLE_USERNAME` or
  `TP_RDS_ORACLE_EDITION` is set to something else, it prints a warning and uses the instance's values. Use the
  service name and master user the script prints.
* No password is generated or printed and the master password is unchanged. Use the one printed at creation, or reset
  it with
  `aws rds modify-db-instance --db-instance-identifier ${TP_RDS_ORACLE_INSTANCE_ID:-${TP_CLUSTER_NAME}-oracle-db} --master-user-password=REPLACE_WITH_NEW_PASSWORD --apply-immediately --region ${TP_CLUSTER_REGION}`.
* If it is stopped or stopping, the script stops at once and prints the `aws rds start-db-instance` command; start the
  instance, wait until it is available and run the script again. Other states from which the instance does not become
  available on its own (for example `deleting` or `storage-full`) also stop the run.

If the script fails after it has created something, it prints the clean-up command for the Oracle resources; see
[Clean-up](#clean-up). It does not print that command when the instance existed before the run, because the clean-up
deletes the instance and its data; it leaves such an instance untouched.

What the script creates, by default:
* **Edition and licence:** Oracle Standard Edition 2 with the License Included model (`TP_RDS_ORACLE_EDITION=se2`): the
  Oracle licence is part of the hourly RDS price, so no licence of your own is needed. Set `TP_RDS_ORACLE_EDITION=ee` for
  Enterprise Edition, which Amazon RDS offers only as Bring Your Own License: you must hold the Oracle licences for it.
  `TP_RDS_ORACLE_LICENSE_MODEL` overrides the licence model derived from the edition.
* **Architecture:** a single-tenant container database (engine `oracle-se2-cdb` or `oracle-ee-cdb`). The PDB named by
  `TP_RDS_ORACLE_DB_NAME` (default `TPCP`) is the service the Control Plane connects to; do not point the Control Plane
  at the container database itself.
* **Character set:** `AL32UTF8`, set explicitly at creation (it cannot be changed afterwards).
* **Storage:** gp3, encrypted at rest with the default RDS KMS key.
* **TLS:** off by default; the database listens on port 1521 with plain TCP.

> [!NOTE]
> In the single-tenant container database the script creates, `TP_RDS_ORACLE_DB_NAME` names the PDB, and the PDB name is
> the service the Control Plane connects to. To check it, connect with `sqlplus` to the PDB,
> `//${TP_RDS_ORACLE_HOST}:1521/${TP_RDS_ORACLE_DB_NAME:-TPCP}`, as shown in
> [Verifying AWS Resources creation](#verifying-aws-resources-creation), and list the PDBs and services:
> ```sql
> SELECT name FROM v$pdbs;
> SELECT name FROM v$services;
> ```
> Set `db_name` in the [Oracle values](#oracle-values) to the service actually listed for the PDB.

> [!NOTE]
> To use TLS, set `TP_RDS_ORACLE_SSL=true`. The script then creates the option group `${TP_CLUSTER_NAME}-oracle-options`
> with the `SSL` option (TCPS listener on port 2484, TLS 1.2) and opens port 2484 in the security group. On the Control
> Plane use `db_port: "2484"` and `db_ssl_mode: verify-full` (on Oracle only `disable` and `verify-full` are accepted),
> and create the Secret holding the RDS CA bundle once the Control Plane namespace exists, as described in
> [Create the Oracle database Secrets](#create-the-oracle-database-secrets).
> Port 1521 (plain TCP) stays open to the VPC CIDR as well, for administration such as `sqlplus`.
> Typical errors: `ORA-28864` (TCPS sent to the plain TCP port) and `ORA-29024` (the CA is not trusted).

> [!IMPORTANT]
> TLS with `db_ssl_mode: verify-full` works when the endpoint host name of the instance is at most 64 characters long.
> RDS issues the server certificate for the endpoint, and a certificate common name holds at most 64 characters. The
> endpoint is `<TP_RDS_ORACLE_INSTANCE_ID>.<12-character id>.<region>.rds.amazonaws.com`, so for TLS the instance
> identifier may be at most 32 characters minus the length of the region name: for example 23 characters in
> `us-west-2`. The default identifier `${TP_CLUSTER_NAME}-oracle-db` is often longer; set a shorter
> `TP_RDS_ORACLE_INSTANCE_ID` in that case. With `TP_RDS_ORACLE_SSL=true` the script checks this before it creates
> anything; for an existing instance with a longer endpoint it stops and prints the `aws rds modify-db-instance` command
> that renames the instance (RDS then issues the certificate for the new endpoint). With a longer endpoint the Java
> services of the Control Plane would still connect, but the server certificate check of the Oracle client in the
> schema-management Job fails with `ORA-29002` (`ORA-29003` with an explicit server certificate DN).

##### Prepare the Oracle database for TIBCO Control Plane

The schema-management Job of tibco-cp-base creates one service alias per Control Plane service
(`oracle_service_alias_mode: "manage"`, the default), and creates one schema user per service. On Amazon RDS for
Oracle the master user can do both without extra grants, although it does not hold `ALTER SYSTEM`, so no preparation
is needed beyond creating the instance.

If the Job fails with `ORA-01031` while it creates or starts a service alias (for example because the master user's
privileges were changed), grant the objects the alias step uses with the `rdsadmin` package, connected to the PDB as
the master user (see [Verifying AWS Resources creation](#verifying-aws-resources-creation) for a way to run `sqlplus`
from the cluster), and run the Job again:

```sql
-- replace TPADMIN with your master username, in upper case
BEGIN
  rdsadmin.rdsadmin_util.grant_sys_object('DBMS_SERVICE', 'TPADMIN', 'EXECUTE');
  rdsadmin.rdsadmin_util.grant_sys_object('ALL_SERVICES', 'TPADMIN', 'SELECT');
  rdsadmin.rdsadmin_util.grant_sys_object('V_$ACTIVE_SERVICES', 'TPADMIN', 'SELECT');
END;
/
```

> [!NOTE]
> The `verify` and `off` alias modes, described in
> [Oracle service aliases](../../../../scripts/database/README.md#oracle-service-aliases), rely on a database
> administrator who creates and starts the aliases. On Amazon RDS no account is more privileged than the master user, so
> keep the `manage` mode there.

### Using Crossplane claims

To use crossplane to create AWS resources, please make sure you have installed crossplane following [the steps under Install Crossplane in cluster-setup document](../cluster-setup/README.md#install-crossplane-optional)

We will be creating [crossplane claims](https://docs.crossplane.io/latest/concepts/claims/) to create AWS resources.

#### Pre-requisites to create namespace and service account

We will be creating a namespace where the crossplane claims are to be installed.
This is the same namespace where the TIBCO Control Plane charts are to be deployed, too.

```bash

export CP_INSTANCE_ID="cp1" # unique id to identify multiple cp installation in same cluster (alphanumeric string of max 5 chars)

kubectl apply -f <(envsubst '${CP_INSTANCE_ID}' <<'EOF'
apiVersion: v1
kind: Namespace
metadata:
 name: ${CP_INSTANCE_ID}-ns
 labels:
  platform.tibco.com/controlplane-instance-id: ${CP_INSTANCE_ID}
EOF
)
```

> [!NOTE]
> If you have are going to use crossplane to create service account, please skip running below `kubectl` command to create service account and skip to [Install crossplane claims](#install-crossplane-claims) section.

Create a service account in the namespace. This service account is used for TIBCO Control Plane deployment.

```bash
kubectl create serviceaccount ${CP_INSTANCE_ID}-sa -n ${CP_INSTANCE_ID}-ns
```

If you are going to use Amazon Simple Email Service (SES) as an email server for TIBCO Control Plane, you need to make
sure that the service account, you created, can assume an AWS Identity and Access Management (IAM) role with necessary actions to send emails. This is managed by [IAM roles for service accounts (IRSA)](https://docs.aws.amazon.com/eks/latest/userguide/iam-roles-for-service-accounts.html)

To use this feature, you need to annotate the service account with the Amazon Resource Name (ARN) of the IAM role that you want the service account to assume.

Following is sample command:

```bash
kubectl annotate serviceaccount ${CP_INSTANCE_ID}-sa -n ${CP_INSTANCE_ID}-ns eks.amazonaws.com/role-arn=<IAM_ROLE_ARN>
```
Replace the <IAM_ROLE_ARN> with the ARN of the IAM Role.

#### Install Crossplane claims

As part of claims, we will create following resources:
  1. Amazon Elastic File System (EFS)
  2. Kubernete storage class using EFS ID created in (1)
  3. Amazon Relational Database Service (RDS) DB cluster of Aurora Postgres
  4. IAM Role and Policy Attachment
  5. Kubernetes service account and annotate it with IAM Role ARN from (4) to enable sending emails (using pre-existing identity)

> [!NOTE]
> This also creates the secrets in the namespace where the chart will be deployed.
> TIBCO Control Plane services can access these resources using the secrets.

> [!IMPORTANT]
> Please note that the RDS DB cluster of Aurora Postgres created using below crossplane claims enforces SSL.


```bash
export CP_RESOURCE_PREFIX="platform" # unique id to add to AWS resources as prefix (alphanumeric string of max 10 chars)

# Create a custom parameter group for the Aurora PostgreSQL DB cluster (required to enforce SSL for the cluster created by the claims below)
aws rds create-db-cluster-parameter-group --db-cluster-parameter-group-name "${CP_RESOURCE_PREFIX}-db-param" --db-parameter-group-family aurora-postgresql16 --description "Custom parameter group for CP RDS cluster"

# Modify the cluster parameter group to enforce SSL connections to the Aurora PostgreSQL DB cluster
aws rds modify-db-cluster-parameter-group --db-cluster-parameter-group-name "${CP_RESOURCE_PREFIX}-db-param" --parameters "ParameterName=rds.force_ssl,ParameterValue=1,ApplyMethod=immediate"

# You can configure the cluster parameter group according to your requirements following [the AWS documentation](https://docs.aws.amazon.com/AmazonRDS/latest/AuroraUserGuide/AuroraPostgreSQL.Reference.ParameterGroups.html)

# Use the following helm command to create crossplane claims for AWS resources
helm upgrade --install --wait --timeout 1h \
  -n ${CP_INSTANCE_ID}-ns crossplane-claims-aws dp-config-aws \
  --render-subchart-notes \
  --labels layer=4 \
  --repo "${TP_TIBCO_HELM_CHART_REPO}" --version "^1.0.0" \
  -f <(envsubst '${CP_INSTANCE_ID}, ${CP_RESOURCE_PREFIX}, ${TP_CLUSTER_NAME}, ${TP_STORAGE_CLASS_EFS}' <<'EOF'
crossplane-components:
  enabled: true
  claims:
    enabled: true
    commonResourcePrefix: "${CP_RESOURCE_PREFIX}"
    commonTags:
      cluster-name: ${TP_CLUSTER_NAME}
      owner: crossplane
    efs:
      create: true
      connectionDetailsSecret: "${CP_INSTANCE_ID}-efs-details"
      mandatoryConfigurationParameters:
        performanceMode: "generalPurpose"
        throughputMode: "elastic"
      additionalConfigurationParameters:
        encrypted: true
        kmsKeyId: ""
      storageClass:
        create: true
        name: "${TP_STORAGE_CLASS_EFS}"
      resourceTags:
        resource-name: efs
        cost-center: shared
    auroraCluster:
      create: true
      connectionDetailsSecret: "${CP_INSTANCE_ID}-aurora-details"
      numberOfInstances: 1
      globalDatabase:
        primaryCluster:
          create: false
        secondaryCluster:
          create: false
      mandatoryConfigurationParameters:
        autoMinorVersionUpgrade: false
        databaseName: "postgres"
        dbInstanceClass: "db.t3.medium"
        dbClusterParameterGroupName: "${CP_RESOURCE_PREFIX}-db-param"
        engine: "aurora-postgresql"
        engineVersion: "16.8"
        engineMode: "provisioned"
        masterUsername: "useradmin"
        port: 5432
        publiclyAccessible: false
      additionalConfigurationParameters:
        applyImmediately: "true"
        storageEncrypted: "true"
        storageType: aurora
      resourceTags:
        resource-name: aurora-cluster
        cost-center: shared
    iam:
      create: true
      connectionDetailsSecret: "${CP_INSTANCE_ID}-iam-details"
      mandatoryConfigurationParameters:
        serviceAccount:
          create: true
          name: ${CP_INSTANCE_ID}-sa
          namespace: ${CP_INSTANCE_ID}-ns
        policy:
          arns:
            - arn:aws:iam::aws:policy/AmazonSESFullAccess
      resourceTags:
        resource-name: iam-role
        cost-center: control-plane
EOF
)
```

#### Install Crossplane claims for RDS Oracle instance [OPTIONAL]

If you want to use Oracle as the database for TIBCO Control Plane, you can create an Amazon RDS for Oracle DB instance using crossplane claims.
As part of this claim, we will create following resources:
  1. Security group `${CP_RESOURCE_PREFIX}-oracle-sg-<composite uid>` which allows the database port (and the SSL port, when SSL is enabled) from the node CIDR of the cluster
  2. DB subnet group
  3. Amazon RDS for Oracle DB instance

The AWS names of the DB instance and the DB subnet group are generated by crossplane from the name of the managed resource (e.g. `platform-oracle-xxxxx-xxxxx`), as for the PostgreSQL instance claim.
The name of the security group is made unique with the uid of the crossplane composite resource, so a new security group is created for every claim.
Refer [Verifying AWS Resources creation](#verifying-aws-resources-creation) to find the generated names.

As the DB cluster parameter group of the Aurora cluster above, the DB parameter group and the option group of the RDS Oracle instance are not created by the claim.
Create them before the claim with the commands below, and pass their names as `dbParameterGroupName` and `optionGroupName` in the claim (otherwise the AWS default groups are used, which cannot be modified and have no SSL option).
The groups are kept when the claim is re-created, and the groups of a new major engine version can be created and configured beforehand for a major version upgrade.
The [clean-up](#clean-up) script deletes the groups set in the claim (it reads their names from the RDS instance managed resource) after the DB instance is deleted; the AWS default groups (`default.*`) are never deleted.
On a re-run after the claim is gone (`TP_ORACLE_CLEANUP_RERUN=true`), it deletes them by the names `${CP_RESOURCE_PREFIX}-oracle-param` and `${CP_RESOURCE_PREFIX}-oracle-option` used below; groups with other names are then not deleted by the script.

> [!NOTE]
> Please make sure the compositions for AWS resources are installed with a dp-config-aws chart version which includes the RDS Oracle instance composition.
> Refer [Install compositions for AWS resources](../cluster-setup/README.md#install-compositions-for-aws-resources) in cluster-setup document.
> The claim below is installed with the dp-config-aws chart version set in `TP_DP_CONFIG_AWS_CHART_VERSION`; it must be a version which contains the RDS Oracle instance composition and claim.
> A version range such as `^1.0.0` does not match prerelease versions, so a prerelease version must be set explicitly.

> [!IMPORTANT]
> TIBCO Control Plane on Oracle needs additional database privileges for the master user (for the Oracle service aliases).
> Please follow [Prepare the Oracle database for TIBCO Control Plane](#prepare-the-oracle-database-for-tibco-control-plane) for the RDS Oracle instance of the claim as well,
> connecting to the `endpoint` and `service_name` of the connection secret below as its `username`.

```bash
export CP_RESOURCE_PREFIX="platform" # same value as used for the claims above

# Create a custom DB parameter group for the RDS Oracle DB instance (the family must match the engine and the major version of the claim below)
aws rds create-db-parameter-group --db-parameter-group-name "${CP_RESOURCE_PREFIX}-oracle-param" --db-parameter-group-family oracle-se2-cdb-19 --description "Custom parameter group for CP RDS Oracle instance"

# Create a custom option group for the RDS Oracle DB instance (the engine and the major version must match the claim below)
aws rds create-option-group --option-group-name "${CP_RESOURCE_PREFIX}-oracle-option" --engine-name oracle-se2-cdb --major-engine-version 19 --option-group-description "Custom option group for CP RDS Oracle instance"

# [OPTIONAL] Only if SSL is enabled in the claim below (oracleInstance.ssl.enabled: true): add the SSL option to the option group, with the same port as oracleInstance.ssl.port
# No security group is set for the option; the claim opens the SSL port in the security group of the DB instance
# aws rds add-option-to-option-group --option-group-name "${CP_RESOURCE_PREFIX}-oracle-option" --options "OptionName=SSL,Port=2484,OptionSettings=[{Name=SQLNET.SSL_VERSION,Value=1.2}]" --apply-immediately

# You can configure the parameter group and the option group according to your requirements following [the AWS documentation](https://docs.aws.amazon.com/AmazonRDS/latest/UserGuide/CHAP_Oracle.html)

# dp-config-aws chart version which contains the RDS Oracle instance composition and claim (set it explicitly for a prerelease version)
export TP_DP_CONFIG_AWS_CHART_VERSION="<dp-config-aws chart version>"

# Use the following helm command to create crossplane claim for RDS Oracle instance
helm upgrade --install --wait --timeout 1h \
  -n ${CP_INSTANCE_ID}-ns crossplane-claims-aws-oracle dp-config-aws \
  --render-subchart-notes \
  --labels layer=4 \
  --repo "${TP_TIBCO_HELM_CHART_REPO}" --version "${TP_DP_CONFIG_AWS_CHART_VERSION}" \
  -f <(envsubst '${CP_INSTANCE_ID}, ${CP_RESOURCE_PREFIX}, ${TP_CLUSTER_NAME}' <<'EOF'
crossplane-components:
  enabled: true
  claims:
    enabled: true
    commonResourcePrefix: "${CP_RESOURCE_PREFIX}"
    commonTags:
      cluster-name: ${TP_CLUSTER_NAME}
      owner: crossplane
    oracleInstance:
      create: true
      connectionDetailsSecret: "${CP_INSTANCE_ID}-oracle-details"
      ssl:
        enabled: false
        port: 2484
      mandatoryConfigurationParameters:
        dbInstanceClass: "db.m5.large"
        dbName: "oracle"
        dbParameterGroupName: "${CP_RESOURCE_PREFIX}-oracle-param"
        optionGroupName: "${CP_RESOURCE_PREFIX}-oracle-option"
        engine: "oracle-se2-cdb"
        engineVersion: "19"
        licenseModel: "license-included"
        characterSetName: "AL32UTF8"
        masterUsername: "oraadmin"
        port: 1521
        publiclyAccessible: false
        enablePerformanceInsights: false
        backupRetentionPeriod: 0
        deletionProtection: false
        skipFinalSnapshotBeforeDeletion: true
      additionalConfigurationParameters:
        allocatedStorage: 20
        applyImmediately: true
        storageEncrypted: true
        storageType: gp3
      resourceTags:
        resource-name: oracle-instance
        cost-center: control-plane
EOF
)
```

The connection secret `${CP_INSTANCE_ID}-oracle-details` is created in `${CP_INSTANCE_ID}-ns` namespace with following keys.
These values are to be used as database inputs for TIBCO Control Plane, following [tibco-cp-base Chart values for Oracle](#tibco-cp-base-chart-values-for-oracle-optional)
(use the values of this secret wherever that section uses the `TP_RDS_ORACLE_*` values of the AWS CLI instance).

| Secret key     | Sample value                                                | Control Plane database input                                    |
|:---------------|:------------------------------------------------------------|:----------------------------------------------------------------|
| endpoint       | platform-oracle-xxxxx-xxxxx.xxxxxxxxxxxx.us-west-2.rds.amazonaws.com | `global.external.db_host`                              |
| port           | 1521                                                        | `global.external.db_port`; the secret's port is always the database port (1521): when using TCPS, set `global.external.db_port` to `oracleInstance.ssl.port` yourself |
| service_name   | ORACLE                                                      | `global.external.db_name` (it is the PDB name: `dbName` of the claim in upper case, as RDS reports it) |
| username       | oraadmin                                                    | `USERNAME` of the [Oracle database Secret](#create-the-oracle-database-secrets) |
| password       | (generated by AWS)                                          | `PASSWORD` of the [Oracle database Secret](#create-the-oracle-database-secrets) |
| db_type        | oracle                                                      | `global.external.db_type`                                       |

> [!NOTE]
> * SSL is optional for the RDS Oracle instance. When `oracleInstance.ssl.enabled` is set to true, the claim opens the SSL port (default 2484) in the security group of the DB instance;
>   the SSL option itself is added to the option group with the optional `aws rds add-option-to-option-group` command above, with the same port.
>   The `port` key in the connection secret stays the database port (1521), use the SSL port to connect over SSL.
>   The SSL option settings (e.g. `SQLNET.SSL_VERSION`, `SQLNET.CIPHER_SUITE`) are managed in the option group with the AWS CLI or console, not in the claim.
>   Setting `oracleInstance.ssl.enabled` to false on an existing claim does not remove the SSL port rule from the security group; please delete the claim and create it again.
>   To remove the SSL option, use `aws rds remove-option-from-option-group --option-group-name "${CP_RESOURCE_PREFIX}-oracle-option" --options SSL --apply-immediately`.
> * Changing the `engine` or the major version in `engineVersion` of an existing instance is not supported. Please delete the claim and create it again.
>   Character set cannot be changed after the instance is created.
> * Only the `oracle-se2-cdb` engine (Standard Edition 2, multitenant) with the `license-included` license model is supported; the license model adds the Oracle license cost to the instance cost.
>   The `oracle-ee`, `oracle-ee-cdb` and `oracle-se2` engines and the `bring-your-own-license` license model are not supported by the claim.
> * Creation of the RDS Oracle instance takes significant time (around 20-40 minutes).

### Verifying AWS Resources creation
After following the steps to create the AWS resources above, you should see the EFS, IAM Role and RDS DB cluster/instance of Aurora Postgres/PostgreSQL in the AWS console.

If you have used crossplane, you can additionally verify the claims and status with below `kubectl` commands
```bash
kubectl get -n ${CP_INSTANCE_ID}-ns TibcoEFSSC 
kubectl get -n ${CP_INSTANCE_ID}-ns TibcoRoleSA
kubectl get -n ${CP_INSTANCE_ID}-ns TibcoAuroraCluster

# If storage class and service account are created using crossplane
kubectl get storageclass
kubectl get serviceaccount -n ${CP_INSTANCE_ID}-ns

# Details for postgreSQL instance connection
kubectl get secret -n ${CP_INSTANCE_ID}-ns ${CP_INSTANCE_ID}-aurora-details -o yaml
```

If you have created the [Amazon RDS for Oracle instance](#create-amazon-rds-for-oracle-instance-optional), verify it and
note its endpoint. The security group allows only the VPC CIDR, so test the connection from inside the cluster, with a
throwaway Oracle Instant Client pod (`sqlplus` prompts for the master password):
```bash
aws rds describe-db-instances --db-instance-identifier ${TP_RDS_ORACLE_INSTANCE_ID:-${TP_CLUSTER_NAME}-oracle-db} \
  --query 'DBInstances[0].[DBInstanceStatus,Engine,EngineVersion,LicenseModel,CharacterSetName,Endpoint.Address,Endpoint.Port]' --output text

## take the endpoint, service (PDB) name and master user from the instance itself, so the commands below match it
## even if the TP_RDS_ORACLE_* variables in this shell differ from the values the instance was created with
export TP_RDS_ORACLE_HOST=$(aws rds describe-db-instances --db-instance-identifier ${TP_RDS_ORACLE_INSTANCE_ID:-${TP_CLUSTER_NAME}-oracle-db} --query 'DBInstances[0].Endpoint.Address' --output text)
export TP_RDS_ORACLE_DB_NAME=$(aws rds describe-db-instances --db-instance-identifier ${TP_RDS_ORACLE_INSTANCE_ID:-${TP_CLUSTER_NAME}-oracle-db} --query 'DBInstances[0].DBName' --output text)
export TP_RDS_ORACLE_USERNAME=$(aws rds describe-db-instances --db-instance-identifier ${TP_RDS_ORACLE_INSTANCE_ID:-${TP_CLUSTER_NAME}-oracle-db} --query 'DBInstances[0].MasterUsername' --output text)

kubectl run oracle-client -n default --rm -it --restart=Never \
  --image=ghcr.io/oracle/oraclelinux9-instantclient:23 -- \
  sqlplus "${TP_RDS_ORACLE_USERNAME:-tpadmin}@//${TP_RDS_ORACLE_HOST}:1521/${TP_RDS_ORACLE_DB_NAME:-TPCP}"
```

If you have created the RDS Oracle instance using crossplane, you can verify the claim, the composed resources and the connection secret with below `kubectl` commands
```bash
kubectl get -n ${CP_INSTANCE_ID}-ns tibcooracleinstance

# Composed resources (security group, DB subnet group and RDS instance) of the claim
# EXTERNAL-NAME is the AWS name of the resource (for the security group, the AWS security group id)
kubectl get securitygroup.ec2.aws.crossplane.io,dbsubnetgroup.database.aws.crossplane.io,rdsinstance.database.aws.crossplane.io \
  -l crossplane.io/claim-name=${CP_RESOURCE_PREFIX}-oracle,crossplane.io/claim-namespace=${CP_INSTANCE_ID}-ns \
  -o custom-columns='KIND:.kind,NAME:.metadata.name,EXTERNAL-NAME:.metadata.annotations.crossplane\.io/external-name,READY:.status.conditions[?(@.type=="Ready")].status'

# Pre-created DB parameter group and option group used by the RDS instance (use the EXTERNAL-NAME of the RDS instance above)
aws rds describe-db-instances --db-instance-identifier "<RDS Oracle DB instance identifier>" \
  --query "DBInstances[0].{ParameterGroups:DBParameterGroups[].[DBParameterGroupName,ParameterApplyStatus],OptionGroups:OptionGroupMemberships[].[OptionGroupName,Status]}"
# Options of the option group (SSL, when added)
aws rds describe-option-groups --option-group-name "${CP_RESOURCE_PREFIX}-oracle-option" --query "OptionGroupsList[0].Options[].[OptionName,Port]" --output text

# Keys of the Oracle instance connection secret (expected: endpoint, port, service_name, username, password, db_type)
kubectl get secret -n ${CP_INSTANCE_ID}-ns ${CP_INSTANCE_ID}-oracle-details -o go-template='{{range $k, $v := .data}}{{$k}}{{"\n"}}{{end}}'
# Decoded values of the Oracle instance connection secret, except the password
kubectl get secret -n ${CP_INSTANCE_ID}-ns ${CP_INSTANCE_ID}-oracle-details -o go-template='{{range $k, $v := .data}}{{if ne $k "password"}}{{$k}}={{$v | base64decode}}{{"\n"}}{{end}}{{end}}'
```

### Create Storage Class
> [!IMPORTANT]
> If you have used crossplane to create storage class, please skip to the section [Install Additional Ingress Controller [OPTIONAL]](#install-additional-ingress-controller-optional).

After running [Create EFS script](#create-efs), you will get an EFS ID output like `fs-052ba079dbc2bffb4`.

```bash
## following variable is required to create the storage class
export TP_EFS_ID="fs-052ba079dbc2bffb4" # replace with the EFS ID created in your installation

kubectl apply -f <(envsubst '${TP_STORAGE_CLASS_EFS}, ${TP_EFS_ID}' <<'EOF'
kind: StorageClass
apiVersion: storage.k8s.io/v1
metadata:
  name: "${TP_STORAGE_CLASS_EFS}"
  annotations:
    storageclass.kubernetes.io/is-default-class: "false"
provisioner: efs.csi.aws.com
mountOptions:
  - soft
  - timeo=300
  - actimeo=1
parameters:
  provisioningMode: "efs-ap"
  fileSystemId: "${TP_EFS_ID}"
  directoryPerms: "700"
EOF
)
```

# TIBCO® Control Plane Deployment

## Configure Route53 records, Certificates
We recommend that you use different Route53 records and certificates for `my` (control plane application) and `tunnel` (hybrid connectivity) domains. You can use wildcard domain names for these control plane application and hybrid connecivity domains.

We recommend that you use different `CP_INSTANCE_ID` to distinguish multiple control plane installations within a cluster.

Please export below variables and values related to domains:
```bash
## Domains
export CP_INSTANCE_ID="cp1" # unique id to identify multiple cp installation in same cluster (alphanumeric string of max 5 chars)
export TP_MY_DOMAIN=${CP_INSTANCE_ID}-my.${TP_HOSTED_ZONE_DOMAIN} # domain to be used
export TP_TUNNEL_DOMAIN=${CP_INSTANCE_ID}-tunnel.${TP_HOSTED_ZONE_DOMAIN} # domain to be used
```
`TP_HOSTED_ZONE_DOMAIN` is exported as part of [Export required variables](#export-required-variables)

You can use the following services to register domain and manage certificates.
* [Amazon Route 53](https://aws.amazon.com/route53/): to manage DNS. You can register your Control Plane domain in Route 53. And, give permission to external-dns to add new record.
* [AWS Certificate Manager (ACM)](https://docs.aws.amazon.com/acm/latest/userguide/acm-overview.html): to manage SSL certificate. You can create wildcard certificates for `*.<TP_MY_DOMAIN>` and `*.<TP_TUNNEL_DOMAIN>` in ACM.
* aws-load-balancer-controller: to create AWS ALB. It will automatically create AWS ALB and add SSL certificate to ALB.
* network-load-balancer service: to create AWS NLB. It will automatically create AWS NLB and add the SSL certificate provided in values.
* external-dns: to create DNS record in Route 53. It will automatically create DNS record for ingress objects and load balancer service..

For this workshop, you will need to
* register a domain name in Route 53. You can follow this [link](https://docs.aws.amazon.com/Route53/latest/DeveloperGuide/domain-register.html) to register a domain name in Route 53.
* create a wildcard certificate in ACM. You can follow this [link](https://docs.aws.amazon.com/acm/latest/userguide/gs-acm-request-public.html) to create a wildcard certificate in ACM.

## Install Additional Ingress Controller [OPTIONAL]

You can additionally install another ingress controller. We have provided the helm chart called `dp-config-aws` that encapsulates the installation of ingress controller. 

It will create the following resources:
* a main ingress object which will be able to create AWS Application Load Balancer (ALB) and act as an ingress controller for TIBCO Control Plane cluster
* annotation for external-dns to create DNS record for the main ingress [external-dns chart is already deployed while installing [Install External DNS](#install-external-dns)]


### Install Traefik Ingress Controller
```bash
helm upgrade --install --wait --timeout 1h --create-namespace \
  -n ingress-system dp-config-aws-traefik dp-config-aws \
  --repo "${TP_TIBCO_HELM_CHART_REPO}" \
  --labels layer=1 \
  --version "^1.0.0" -f - <<EOF
dns:
  domain: "${TP_MY_DOMAIN}"
httpIngress:
  enabled: true
  name: traefik
  backend:
    serviceName: dp-config-aws-traefik
  annotations:
    alb.ingress.kubernetes.io/group.name: "${TP_MY_DOMAIN}"
    # this is to support 1.3 TLS for ALB, Please refer AWS doc: https://aws.amazon.com/about-aws/whats-new/2023/03/application-load-balancer-tls-1-3/
    alb.ingress.kubernetes.io/ssl-policy: "ELBSecurityPolicy-TLS13-1-2-2021-06"
    external-dns.kubernetes.io/hostname: "*.${TP_MY_DOMAIN}"
    # this will be used for external-dns annotation filter
    kubernetes.io/ingress.class: alb
traefik:
  enabled: true
  additionalArguments:
    - '--entryPoints.web.forwardedHeaders.insecure' #You can also use trustedIPs instead of insecure to trust the forwarded headers https://doc.traefik.io/traefik/routing/entrypoints/#forwarded-headers
    - '--serversTransport.insecureSkipVerify=true' #Please refer https://doc.traefik.io/traefik/routing/overview/#transport-configuration
EOF
```

You can optionally use the same ingress controller for tunnel traffic, as well. To do so, you will need to create another ingress object which sends the traffic to traefik service. This means, the helm chart `dp-config-aws` needs to be re-deployed with different release-name. This is to ensure that the ingress for tunnel domain is created. (The alternative to this is using a load balancer service)

```bash
helm upgrade --install --wait --timeout 1h --create-namespace \
  -n ingress-system dp-config-aws-tunnel-traefik dp-config-aws \
  --repo "${TP_TIBCO_HELM_CHART_REPO}" \
  --labels layer=1 \
  --version "^1.0.0" -f - <<EOF
dns:
  domain: "${TP_TUNNEL_DOMAIN}"
httpIngress:
  enabled: true
  name: traefik-tun
  backend:
    serviceName: dp-config-aws-traefik
  annotations:
    # keeping the same group.name ensures only one ALB is created
    alb.ingress.kubernetes.io/group.name: "${TP_MY_DOMAIN}"
    # this is to support 1.3 TLS for ALB, Please refer AWS doc: https://aws.amazon.com/about-aws/whats-new/2023/03/application-load-balancer-tls-1-3/
    alb.ingress.kubernetes.io/ssl-policy: "ELBSecurityPolicy-TLS13-1-2-2021-06"
    external-dns.kubernetes.io/hostname: "*.${TP_TUNNEL_DOMAIN}"
    # this will be used for external-dns annotation filter
    kubernetes.io/ingress.class: alb
# you don't need to deploy the ingress controller again
traefik:
  enabled: false
EOF
```


Use the following command to get the ingress class name.
```bash
$ kubectl get ingressclass
NAME    CONTROLLER             PARAMETERS   AGE
alb     ingress.k8s.aws/alb    <none>       7h12m
traefik   traefik.io/ingress-controller   <none>       7h11m
```

> [!IMPORTANT]
> You will need to provide this ingress class name i.e. traefik to TIBCO Control Plane.

## Information needed to be set on TIBCO® Control Plane

| Name                 | Sample value                                                                     | Notes                                                                     |
|:---------------------|:---------------------------------------------------------------------------------|:--------------------------------------------------------------------------|
| VPC_CIDR             | 10.180.0.0/16                                                                    | from EKS recipe                                                                                 |
| Ingress class name   | alb / traefik                                                                         | used for TIBCO Control Plane                                                 |
| EFS storage class    | efs-sc                                                                           | used for TIBCO Control Plane                                                                   |
| EKS Default storage class    | gp2                                                                           | Not recommended for TIBCO Control Plane                                                                |
| RDS DB instance resource arn (if created using script) | arn:aws:rds:\<TP_CLUSTER_REGION\>:\<AWS_ACCOUNT_ID\>:db:${TP_CLUSTER_NAME}-db   | used for TIBCO Control Plane |
| RDS DB details (if created using crossplane) | Secret `${CP_INSTANCE_ID}-rds-details` in `${CP_INSTANCE_ID}-ns` namespace Refer [Install claims](#install-claims) section  | used for TIBCO Control Plane |
| RDS for Oracle DB details (optional, if created using script) | host `${TP_RDS_ORACLE_INSTANCE_ID:-${TP_CLUSTER_NAME}-oracle-db}.<id>.<TP_CLUSTER_REGION>.rds.amazonaws.com`, port 1521 (2484 with SSL), service name TPCP, user tpadmin | used for TIBCO Control Plane on Oracle, printed by the script |
| Network Policies Details for Control Plane Namespace | [Control Plane Network Policies Document](https://docs.tibco.com/pub/platform-cp/latest/doc/html/Default.htm#Installation/control-plane-network-policies.htm) |

## Export additional variables required for chart values
```bash
## Configuration charts specific details
export TP_MAIN_INGRESS_CONTROLLER=alb
export TP_CONTAINER_REGISTRY_URL="csgprduswrepoedge.jfrog.io" # jfrog edge node url us-west-2 region, replace with container registry url as per your deployment region
export TP_CONTAINER_REGISTRY_USER="" # replace with your container registry username
export TP_CONTAINER_REGISTRY_PASSWORD="" # replace with your container registry password
export TP_MY_DOMAIN_CERT_ARN="" # replace with your TP_MY_DOMAIN certificate arn
export TP_TUNNEL_DOMAIN_CERT_ARN="" # replace with your TP_TUNNEL DOMAIN certificate arn
```

## Create prerequisite secrets

### Generate and Create session-keys Secret (Required)
This secret is a required prerequisite for the tibco-cp-base chart. If this secret is not present in the Control Plane namespace, the router pods will fail to start correctly.
```bash
# Generate session keys and export as environment variables
export TSC_SESSION_KEY=$(openssl rand -base64 48 | tr -dc A-Za-z0-9 | head -c32)
export DOMAIN_SESSION_KEY=$(openssl rand -base64 48 | tr -dc A-Za-z0-9 | head -c32)

# Create the Kubernetes secret required by router pods, default secret name is session-keys
kubectl create secret generic session-keys -n ${CP_INSTANCE_ID}-ns \
  --from-literal=TSC_SESSION_KEY=${TSC_SESSION_KEY} \
  --from-literal=DOMAIN_SESSION_KEY=${DOMAIN_SESSION_KEY}
```

### Generate and Create cporch-encryption-secret (Required)
This secret is a required prerequisite for the tibco-cp-base chart.
```bash
# Generate encryption secret
export CP_ENCRYPTION_SECRET=$(openssl rand -base64 48 | tr -dc A-Za-z0-9 | head -c44)

# Create secret in Control Plane namespace
kubectl create secret -n ${CP_INSTANCE_ID}-ns generic cporch-encryption-secret \
  --from-literal=CP_ENCRYPTION_SECRET=${CP_ENCRYPTION_SECRET}
```

## tibco-cp-base Chart values

Following values can be stored in a file and passed to the tibco-cp-base chart while deploying this chart.

> [!IMPORTANT]
> These values are for example only.

```bash
cat > aws-tibco-cp-base-values.yaml <(envsubst '${TP_ENABLE_NETWORK_POLICY}, ${TP_CONTAINER_REGISTRY_URL}, ${TP_CONTAINER_REGISTRY_USER}, ${TP_CONTAINER_REGISTRY_PASSWORD}, ${CP_INSTANCE_ID}, ${TP_TUNNEL_DOMAIN}, ${TP_MY_DOMAIN}, ${TP_VPC_CIDR}, ${TP_SERVICE_CIDR}, ${TP_STORAGE_CLASS_EFS}, ${TP_INGRESS_CONTROLLER}, ${TP_MY_DOMAIN_CERT_ARN}, ${TP_TUNNEL_DOMAIN_CERT_ARN}, ${TP_LOGSERVER_ENDPOINT}, ${TP_LOGSERVER_INDEX}, ${TP_LOGSERVER_USERNAME}, ${TP_LOGSERVER_PASSWORD}'  << 'EOF'
hybrid-proxy:
  # uncomment the following section (ports and service values), if you want to use a load balancer service for hybrid-proxy
  # ports:
  #   api:
  #     enabled: true
  #     serviceEnabled: false
  #     containerPort: 88
  #     servicePort: 88
  #     protocol: TCP
  #     targetPort: api
  #   tunnel:
  #     enabled: true
  #     serviceEnabled: true
  #     containerPort: 443
  #     servicePort: 443
  #     protocol: TCP
  #     targetPort: tunnel
  # service:
  #   type: LoadBalancer
  #   loadBalancerClass: "service.k8s.aws/nlb"
  #   allocateLoadBalancerNodePorts: false
  #   # annotation for load balancer service
  #   annotations:
  #     external-dns.kubernetes.io/hostname: "*.${TP_TUNNEL_DOMAIN}"
  #     service.beta.kubernetes.io/aws-load-balancer-ssl-cert: "${TP_TUNNEL_DOMAIN_CERT_ARN}"
  #     service.beta.kubernetes.io/aws-load-balancer-attributes: load_balancing.cross_zone.enabled=false
  #     service.beta.kubernetes.io/aws-load-balancer-target-group-attributes: preserve_client_ip.enabled=true
  #     service.beta.kubernetes.io/aws-load-balancer-nlb-target-type: ip
  #     service.beta.kubernetes.io/aws-load-balancer-scheme: internet-facing
  #     service.beta.kubernetes.io/aws-load-balancer-type: external
  #     service.beta.kubernetes.io/aws-load-balancer-ssl-ports: "443"
  #     # optional policy to use TLS 1.3, for `nlb`
  #     service.beta.kubernetes.io/aws-load-balancer-ssl-negotiation-policy: "ELBSecurityPolicy-TLS13-1-2-2021-06"
  # alternatively, uncomment the following section, if you have deployed additional ingress controller (e.g. nginx) and want to use ingress for hybrid-proxy
  # ingress:
  #   enabled: true
  #   ingressClassName: "${TP_INGRESS_CONTROLLER}"
  #   # uncomment annotations from following section, as per your requirements
  #   annotations:
  #   # annotations for `nginx` ingress class
  #   # refer: https://github.com/kubernetes/ingress-nginx/blob/main/docs/user-guide/nginx-configuration/annotations.md to know more about the following annotation
  #   # uncomment the following annotations, if not set globally using controller.config
  #     nginx.ingress.kubernetes.io/proxy-buffer-size: 16k
  #     nginx.ingress.kubernetes.io/proxy-body-size: "150m"
  #   # uncomment following tls section to secure your ingress resource
  #   tls:
  #     - hosts:
  #         - '*.${TP_TUNNEL_DOMAIN}'
  #      # create a secret containing a TLS private key and certificate, and replace the value for secretName below
  #      secretName: hybrid-proxy-tls
  #   hosts:
  #     - host: '*.${TP_TUNNEL_DOMAIN}'
  #       paths:
  #         - path: /
  #           pathType: Prefix
  #           port: 105
router-operator:
  # SecretNames for environment variables TSC_SESSION_KEY and DOMAIN_SESSION_KEY.
  tscSessionKey:
    secretName: session-keys  # default secret name
    key: TSC_SESSION_KEY
  domainSessionKey:
    secretName: session-keys  # default secret name
    key: DOMAIN_SESSION_KEY
  ingress:
    enabled: true
    ingressClassName: "${TP_INGRESS_CONTROLLER}"
    #   # uncomment annotations from following section, as per your requirements
    #   annotations:
    #   # annotations for `nginx` ingress class
    #   # refer: https://github.com/kubernetes/ingress-nginx/blob/main/docs/user-guide/nginx-configuration/annotations.md to know more about the following annotation
    #    # uncomment the following annotations, if not set globally using controller.config
    #    nginx.ingress.kubernetes.io/proxy-buffer-size: 16k
    #    nginx.ingress.kubernetes.io/proxy-body-size: "150m"
    #   # annotation for `alb` ingress class
    #   external-dns.kubernetes.io/hostname: "*.${TP_MY_DOMAIN}"
    #   alb.ingress.kubernetes.io/group.name: "${TP_MY_DOMAIN}"
    #   alb.ingress.kubernetes.io/listen-ports: '[{"HTTPS": 443}]'
    #   alb.ingress.kubernetes.io/backend-protocol: HTTP
    #   alb.ingress.kubernetes.io/scheme: internet-facing
    #   alb.ingress.kubernetes.io/success-codes: 200-399
    #   alb.ingress.kubernetes.io/target-type: ip
    #   alb.ingress.kubernetes.io/healthcheck-port: '88'
    #   alb.ingress.kubernetes.io/healthcheck-path: "/health"
    #   alb.ingress.kubernetes.io/certificate-arn: "${TP_MY_DOMAIN_CERT_ARN}"
    #   # optional policy to use TLS 1.3, for `alb` ingress class
    #   alb.ingress.kubernetes.io/ssl-policy: "ELBSecurityPolicy-TLS13-1-2-2021-06"
    hosts:
    #   # uncomment following tls section to secure your ingress resource
    #   tls:
    #     - hosts:
    #         - '*.${TP_MY_DOMAIN}'
    #      # create a secret containing a TLS private key and certificate, and replace the value for secretName below
    #      secretName: router-tls
      - host: '*.${TP_MY_DOMAIN}'
        paths:
          - path: /
            pathType: Prefix
            port: 100
# uncomment to enable logging
# otel-collector:
  # enabled: true
global:
  tibco:
    createNetworkPolicy: ${TP_ENABLE_NETWORK_POLICY}
    containerRegistry:
      url: "${TP_CONTAINER_REGISTRY_URL}"
      username: "${TP_CONTAINER_REGISTRY_USER}"
      password: "${TP_CONTAINER_REGISTRY_PASSWORD}"
      repository: "tibco-platform-docker-prod"
    controlPlaneInstanceId: "${CP_INSTANCE_ID}"
    serviceAccount: "${CP_INSTANCE_ID}-sa"
    # uncomment to enable logging
    # logging:
    #   fluentbit:
    #     enabled: true
  external:
    clusterInfo:
      nodeCIDR: "${TP_VPC_CIDR}"
      podCIDR: "${TP_VPC_CIDR}"
      serviceCIDR: "${TP_SERVICE_CIDR}"
    dnsTunnelDomain: "${TP_TUNNEL_DOMAIN}"
    dnsDomain: "${TP_MY_DOMAIN}"
    storage:
      storageClassName: "${TP_STORAGE_CLASS_EFS}"
    # uncomment following section if logging is enabled
    # logserver:
    #   endpoint: ${TP_LOGSERVER_ENDPOINT}
    #   index: ${TP_LOGSERVER_INDEX}
    #   username: ${TP_LOGSERVER_USERNAME}
    #   password: ${TP_LOGSERVER_PASSWORD}
EOF
)
```

## tibco-cp-base Chart values for Oracle [OPTIONAL]

Follow this section only if you have created the [Amazon RDS for Oracle instance](#create-amazon-rds-for-oracle-instance-optional).
The values below are additional to the ones above: pass both files to the tibco-cp-base chart, this one last.

> [!IMPORTANT]
> The Oracle values require the first tibco-cp-base release with Oracle support, or later. Earlier releases do not
> support `global.external.db_type: oracle`; please check the `values.yaml` of the chart version you deploy.

### Provide the Oracle JDBC driver

On Oracle, the chart needs an Oracle JDBC driver for the services that do not ship one; the chart ships no driver and the
render fails without one. Set `global.tibco.jdbcDriver` to one of:
* `source: pvc`: a PersistentVolumeClaim already holding the driver jars, mounted read-only. It works on any Kubernetes
  version; multi-replica deployments need a ReadWriteMany/ReadOnlyMany claim. This is the route used below, on the EFS
  storage class.
* `source: image`: a Kubernetes image volume from an image carrying the jars under `/drivers/`, set with
  `global.tibco.jdbcDriver.image.name` and `global.tibco.jdbcDriver.image.tag`. Image volumes need Kubernetes 1.33 or
  later with the `ImageVolume` feature enabled, and a container runtime that supports them. In the Kubernetes versions
  where the feature is beta it is off by default, and Amazon EKS does not let you turn on feature gates, so on EKS use
  `source: pvc` unless your EKS version enables image volumes by default.

```bash
# make sure the Control Plane namespace exists (it is created in the Crossplane steps only); this is a no-op if it does
kubectl apply -f <(envsubst '${CP_INSTANCE_ID}' <<'EOF'
apiVersion: v1
kind: Namespace
metadata:
 name: ${CP_INSTANCE_ID}-ns
 labels:
  platform.tibco.com/controlplane-instance-id: ${CP_INSTANCE_ID}
EOF
)

# create a ReadWriteMany claim on EFS for the driver jars
kubectl apply -f <(envsubst '${CP_INSTANCE_ID}, ${TP_STORAGE_CLASS_EFS}' <<'EOF'
apiVersion: v1
kind: PersistentVolumeClaim
metadata:
  name: oracle-jdbc-driver
  namespace: ${CP_INSTANCE_ID}-ns
spec:
  accessModes:
    - ReadWriteMany
  storageClassName: "${TP_STORAGE_CLASS_EFS}"
  resources:
    requests:
      storage: 1Gi
EOF
)

# copy the Oracle JDBC driver jar to the root of the claim with a temporary pod
# verify the jar against the checksum published by Oracle for that release before you use it
curl -o ojdbc11.jar https://repo1.maven.org/maven2/com/oracle/database/jdbc/ojdbc11/23.5.0.24.07/ojdbc11-23.5.0.24.07.jar
kubectl run oracle-jdbc-loader -n ${CP_INSTANCE_ID}-ns --restart=Never --image=busybox:1.36 \
  --overrides='{"spec":{"containers":[{"name":"oracle-jdbc-loader","image":"busybox:1.36","command":["sleep","3600"],"volumeMounts":[{"name":"drivers","mountPath":"/drivers"}]}],"volumes":[{"name":"drivers","persistentVolumeClaim":{"claimName":"oracle-jdbc-driver"}}]}}'
kubectl wait --for=condition=Ready pod/oracle-jdbc-loader -n ${CP_INSTANCE_ID}-ns --timeout=5m
kubectl cp ojdbc11.jar ${CP_INSTANCE_ID}-ns/oracle-jdbc-loader:/drivers/ojdbc11.jar
kubectl delete pod oracle-jdbc-loader -n ${CP_INSTANCE_ID}-ns
```

### Create the Oracle database Secrets

Create these Secrets in the Control Plane namespace `${CP_INSTANCE_ID}-ns`, like the
[prerequisite secrets](#create-prerequisite-secrets), before you install tibco-cp-base.

The schema-management Job connects to the database as the master user. Store its credentials in a Secret of your own
and point `global.external.db_secret_name` at it (see [Oracle values](#oracle-values)), so the master password is not
written to a values file or kept in the Helm release history. The chart reads the keys `USERNAME` and `PASSWORD` from it.
Use the master user the script printed (`tpadmin` unless you changed it). The commands below work in bash and zsh; the
password is not echoed while you type it, and an empty password creates no Secret.
```bash
# enter the master password: the one set in TP_RDS_ORACLE_MASTER_PASSWORD or the one the script generated
printf 'Oracle master password: '; stty -echo; IFS= read -r TP_RDS_ORACLE_MASTER_PASSWORD; stty echo; echo
if [ -n "${TP_RDS_ORACLE_MASTER_PASSWORD}" ]; then
  kubectl create secret generic oracle-db-credentials -n ${CP_INSTANCE_ID}-ns \
    --from-literal=USERNAME="${TP_RDS_ORACLE_USERNAME:-tpadmin}" \
    --from-literal=PASSWORD="${TP_RDS_ORACLE_MASTER_PASSWORD}"
else
  echo "The password is empty; the Secret was not created"
fi
unset TP_RDS_ORACLE_MASTER_PASSWORD
```

> [!NOTE]
> `--from-literal` passes the password to `kubectl` on its command line, where other users of the same machine can see
> it in the process list while the command runs. On a shared machine, write the password with `printf '%s'` (no
> trailing newline, which would become part of the password) to a file created under `umask 077` instead, use
> `--from-file=PASSWORD=` followed by that file, and delete the file afterwards.
> The Secret is not managed by Helm, so it stays when the chart is uninstalled. If you reset the master password later,
> update the Secret as well.

If you created the instance with `TP_RDS_ORACLE_SSL=true` and want to use TLS (see the TLS notes in
[Create Amazon RDS for Oracle instance](#create-amazon-rds-for-oracle-instance-optional)), also create the Secret
holding the RDS CA bundle. Its name and
key are the chart defaults `global.tibco.db_ssl_root_cert_secretname` (`db-ssl-root-cert`) and
`global.tibco.db_ssl_root_cert_filename` (`db_ssl_root.cert`).
```bash
curl -o global-bundle.pem https://truststore.pki.rds.amazonaws.com/global/global-bundle.pem
kubectl create secret generic db-ssl-root-cert -n ${CP_INSTANCE_ID}-ns --from-file=db_ssl_root.cert=global-bundle.pem
```
In the schema runner containers (the schema-management Job, the clean-up Job and the `check-schema-version` init
containers) this CA bundle is mounted over the system CA bundle. The application containers that connect to the
database mount it at `/private/tsc/certificates` and use it only for the database connection.

### Oracle values

`TP_RDS_ORACLE_HOST`, `TP_RDS_ORACLE_DB_NAME` and `TP_RDS_ORACLE_USERNAME` are exported from the instance in
[Verifying AWS Resources creation](#verifying-aws-resources-creation). The values do
not contain the master password: `db_password` stays empty and `db_secret_name` names the Secret created in
[Create the Oracle database Secrets](#create-the-oracle-database-secrets). Keep `db_username` and `db_password` empty;
when both are set, the chart creates the `db_secret_name` Secret itself from them.

```bash
export TP_RDS_ORACLE_PORT="1521" # 2484 with TP_RDS_ORACLE_SSL=true
export TP_RDS_ORACLE_SSL_MODE="disable" # verify-full with TP_RDS_ORACLE_SSL=true
export TP_RDS_ORACLE_DB_NAME="${TP_RDS_ORACLE_DB_NAME:-TPCP}"

cat > aws-tibco-cp-base-oracle-values.yaml <(envsubst '${TP_RDS_ORACLE_HOST}, ${TP_RDS_ORACLE_PORT}, ${TP_RDS_ORACLE_DB_NAME}, ${TP_RDS_ORACLE_SSL_MODE}' << 'EOF'
global:
  tibco:
    jdbcDriver:
      source: pvc
      pvc:
        claimName: oracle-jdbc-driver
        subPath: ""
    # with db_ssl_mode verify-full, the CA bundle Secret created above (chart defaults)
    # db_ssl_root_cert_secretname: "db-ssl-root-cert"
    # db_ssl_root_cert_filename: "db_ssl_root.cert"
  external:
    db_type: oracle
    db_driver: "" # derived from db_type
    db_host: "${TP_RDS_ORACLE_HOST}"
    db_port: "${TP_RDS_ORACLE_PORT}"
    db_name: "${TP_RDS_ORACLE_DB_NAME}" # the PDB / service name, required on Oracle
    db_secret_name: "oracle-db-credentials" # the master user credentials (keys USERNAME and PASSWORD)
    db_username: "" # read from db_secret_name
    db_password: "" # read from db_secret_name
    db_ssl_mode: "${TP_RDS_ORACLE_SSL_MODE}" # disable or verify-full on Oracle
    oracle_service_alias_mode: "manage" # keep the value quoted
tp-cp-core-finops:
  enabled: false
EOF
)
```

The values snippet that create-rds.sh prints shows the same connection details; take the database credentials from the
Secret as shown here rather than putting the password into a values file.

### Expected limitations on Oracle (preview)

With the values above the chart provisions the database and schemas (preview): the tp-cp-core schema-management Job
creates and migrates the platform schemas on Oracle. It is not yet a drop-in replacement for PostgreSQL:
* `tp-cp-o11y` and `pengine` pass their schema version check but their applications connect with a PostgreSQL-only
  driver, so they do not reach `Ready` on Oracle. `orchestrator` and `identity-management` sit behind them and do not
  come up either, and the services that wait for `identity-management` (for example `cp-cronjobs`, which runs
  tscscheduler) stay in their init containers. A `helm --wait` install therefore does not converge; judge the install by
  the schema Job and the pod states instead.
* tscscheduler (in `cp-cronjobs`) and monitoringdb (in `tp-cp-core-finops`, disabled above) have no Oracle schema.
  Inside tibco-cp-base they cannot be pointed at the PostgreSQL instance either.
* tibco-cp-hawk reads the database configuration of tibco-cp-base and has no Oracle support, so it is not expected to
  work on an Oracle Control Plane.
* The per-service Oracle service aliases do not survive a database restart: every RDS reboot, maintenance window or
  failover leaves them stopped, and the services then fail with `ORA-12514`. Nothing re-runs the schema-management Job
  automatically, so re-run it after each such event to restart them. The Job is not a Helm hook and gets a new name
  (`tp-cp-core-db-schema-management-` followed by a random suffix) on every render, so a `helm upgrade` of the
  tibco-cp-base release with the same chart version and the same values files creates and runs it again. Check it with
  `kubectl get jobs -n ${CP_INSTANCE_ID}-ns`; its log lists every alias it restarts.

Please refer to [Oracle: What Does Not Work Yet](../../../../scripts/database/README.md#oracle-what-does-not-work-yet)
and [Oracle service aliases](../../../../scripts/database/README.md#oracle-service-aliases) for the details.

## Next Steps

Please proceed with deployment of TIBCO Control Plane on your EKS cluster as per [the steps mentioned in the document](https://docs.tibco.com/pub/platform-cp/latest/doc/html/Default.htm#Installation/deploying-control-plane-in-kubernetes.htm)

# Clean-up

Refer to [the steps to delete TIBCO Control Plane](https://docs.tibco.com/pub/platform-cp/latest/doc/html/Default.htm#Installation/uninstalling-tibco-control-plane.htm).

Change the directory to [../scripts/](../scripts/) to proceed with the next steps.
```bash
cd ../scripts/
```

The clean-up script uses `TP_CLUSTER_NAME` and `TP_CLUSTER_REGION` from [Export required variables](#export-required-variables)
and also requires `TP_CROSSPLANE_ENABLED`.
```bash
export TP_CROSSPLANE_ENABLED=false # set to true, if you have used crossplane claims to create AWS resources
```

Set the following variable with value false, if you want to keep the cluster and delete only the helm charts and AWS resources
```bash
export TP_DELETE_CLUSTER=false # default value is "true"
export CP_RESOURCE_PREFIX=platform # required, if you are using crossplane to create AWS resources
# export TP_ORACLE_CLEANUP_RERUN=true # optional (default value is "false"), look up and delete the leftover RDS Oracle resources in AWS by their tags, and the pre-created option group and parameter group, when the RDS Oracle claim is no longer in the cluster
# export TP_ORACLE_FINAL_DB_SNAPSHOT_IDENTIFIER="" # optional, final snapshot of the RDS Oracle instance, used only if the instance is deleted after crossplane is removed
```

> [!IMPORTANT]
> If you have used a common cluster for both TIBCO Control Plane and Data Plane, please check the script and add modifications
> so that common resources are not deleted. (e.g. storage class, EFS, EKS Cluster, crossplane role, etc.)

For the tools charts uninstallation, EFS mount and security groups deletion and cluster deletion, we have provided a helper [clean-up](../scripts/clean-up-control-plane.sh).

> [!IMPORTANT]
> Please make sure the resources to be deleted are in started/scaled-up state (e.g. RDS DB cluster/instance, EKS cluster nodegroups)

If you have created the [Amazon RDS for Oracle instance](#create-amazon-rds-for-oracle-instance-optional), delete it
first. This run deletes only the Oracle instance and its security group, subnet group and option/parameter groups, and
then exits; it does not uninstall charts or delete the cluster, whatever `TP_DELETE_CLUSTER` is set to. An RDS network
interface left in the VPC would block the VPC deletion later. If you created or renamed the instance with a
`TP_RDS_ORACLE_INSTANCE_ID` other than the default `${TP_CLUSTER_NAME}-oracle-db`, pass the same value to this run.
```bash
TP_RDS_ENGINE=oracle ./clean-up-control-plane.sh
## or, with a non-default instance identifier:
# TP_RDS_ENGINE=oracle TP_RDS_ORACLE_INSTANCE_ID=REPLACE_WITH_INSTANCE_ID ./clean-up-control-plane.sh
```

Then run the clean-up for everything else. `TP_RDS_ENGINE` must not be `oracle` for this run, otherwise only the Oracle
pass runs again.
```bash
unset TP_RDS_ENGINE
./clean-up-control-plane.sh
```

> [!NOTE]
> If you have created the RDS Oracle instance using crossplane, the default run of the script (`TP_CROSSPLANE_ENABLED=true`, `TP_RDS_ENGINE` not `oracle`) deletes it;
> the `TP_RDS_ENGINE=oracle` run above is only for the instance created by `create-rds.sh` and does not touch the claim. The script deletes it as follows:
> 1. Before any chart is uninstalled, the script finds the managed resources of the RDS Oracle claim `${CP_RESOURCE_PREFIX}-oracle` by the claim label `crossplane.io/claim-name` and the composite label `crossplane.io/composite`,
>    and reads the AWS names generated by crossplane (DB instance, DB subnet group), the security group id, and the names of the parameter group and option group set in the claim from them; these names are never built from `${CP_RESOURCE_PREFIX}`.
>    If the lookup fails (other than the RDS Oracle resource types not being installed), or more than one RDS instance managed resource matches the claim, the script stops without uninstalling or deleting anything.
>    If the cluster cannot be reached (e.g. it is already deleted on a re-run), the script prints a warning, looks up no claim in the cluster and continues with the rest of the clean-up (see 5. for the leftover RDS Oracle resources).
> 2. If deletion protection is enabled for the RDS Oracle instance (desired in the claim, or still enabled on the instance in AWS), the script stops without deleting anything and prints the command to disable it, e.g.
>    ```bash
>    kubectl patch tibcooracleinstance.database.platform.tibco.com -n ${CP_INSTANCE_ID}-ns ${CP_RESOURCE_PREFIX}-oracle --type merge -p '{"spec":{"parameters":{"deletionProtection":false}}}'
>    ```
>    Re-run the script once the change is applied to the RDS Oracle instance, i.e. when the following command prints `False`
>    (the crossplane provider does not report the deletion protection of the instance in the managed resource, so the script reads it from AWS as well; if it cannot be read, the script stops without deleting anything):
>    ```bash
>    aws rds describe-db-instances --db-instance-identifier "<RDS Oracle DB instance identifier>" --query 'DBInstances[0].DeletionProtection' --output text
>    ```
> 3. After the Control Plane charts (the charts with no `layer` label, e.g. `tibco-cp-base`) are uninstalled, since their uninstallation may still use the database,
>    and before the charts with a `layer` label (claims, compositions, providers, crossplane) are uninstalled, the script deletes the claim and waits (maximum 60 minutes)
>    until crossplane deletes the RDS Oracle instance, so the deletion settings of the claim
>    (`skipFinalSnapshotBeforeDeletion`, `finalDBSnapshotIdentifier`) are honoured; the automated backups of the instance are kept. If the claim cannot be deleted, the script stops.
> 4. After the charts are uninstalled, the script confirms the RDS Oracle instance is deleted in AWS, then deletes the pre-created option group and parameter group set in the claim
>    by their names read in 1. (as the Aurora DB cluster parameter group `${CP_RESOURCE_PREFIX}-db-param`; the AWS default groups `default.*`, or groups not set in the claim, are never deleted), and the DB subnet group and security group which crossplane has not deleted yet
>    (retried while they are still in use; those already deleted, or groups which were never created, are not found and skipped).
>    When a final DB snapshot is taken (`skipFinalSnapshotBeforeDeletion` is not `true`), the snapshot keeps the option group in use; the option group is skipped, and remains until the snapshot is deleted.
>    Likewise, when `backupRetentionPeriod` of the claim is greater than 0, the retained automated backups keep the option group in use; the option group is skipped (not retried), and remains until the automated backups are deleted
>    (`aws rds describe-db-instance-automated-backups --db-instance-identifier "<RDS Oracle DB instance identifier>"`).
>    Any resources which are not deleted (including a security group whose id was not found; it is named `${CP_RESOURCE_PREFIX}-oracle-sg-<composite uid>`) are listed at the end with the command to delete or look them up manually.
> 5. When the claim no longer exists in the cluster (e.g. on a re-run, after crossplane is uninstalled, or when the cluster is already deleted), the script does not look up or delete any RDS Oracle resources in AWS by default, including the pre-created groups; it prints a hint only.
>    Set `TP_ORACLE_CLEANUP_RERUN=true` to look up the leftover RDS Oracle resources in AWS (in the whole account and region) by their tags only.
>    A DB instance or security group is deleted only when it is tagged with `cluster-name` equal to `${TP_CLUSTER_NAME}` (from `commonTags` of the claim)
>    and with `tibco-platform-oracle-claim` equal to `${CP_RESOURCE_PREFIX}-oracle`; the chart adds this tag to both of them (it cannot be set in `commonTags` or `resourceTags`). Both tags must match exactly
>    (e.g. the resources of the prefix `cp1-oracle` never match the prefix `cp1`).
>    Resources tagged for another cluster are never deleted; resources without the `cluster-name` tag are never deleted either, but are listed at the end for manual deletion after verifying their ownership.
>    Resources without the `tibco-platform-oracle-claim` tag are never deleted.
>    The RDS Oracle instance is deleted keeping its automated backups, and without a final snapshot unless `TP_ORACLE_FINAL_DB_SNAPSHOT_IDENTIFIER` is set (then the final snapshot is taken, and the option group remains until the snapshot is deleted).
>    After the DB instance is deleted (or when no tagged DB instance or security group is found), the option group `${CP_RESOURCE_PREFIX}-oracle-option` and the parameter group `${CP_RESOURCE_PREFIX}-oracle-param` are deleted by these names (recommended above; there is no managed resource left to read the names from).
>    They are not deleted, but listed at the end for manual deletion, when a DB instance of the claim which is not owned by this installation (e.g. without the `cluster-name` tag) or more than one owned DB instance is found. Nothing is deleted when the lookup of the DB instances fails.
>    The DB subnet group (`${CP_RESOURCE_PREFIX}-oracle-xxxxx-xxxxx`) is not tagged, so its ownership cannot be verified; it is only listed for manual deletion, also when no tagged resource is found.
>
> Deletion of the RDS Oracle instance takes significant time; you can confirm it is deleted when the following command returns a `DBInstanceNotFound` error,
> using the DB instance identifier printed by the script (or the `EXTERNAL-NAME` of the RDS instance in [Verifying AWS Resources creation](#verifying-aws-resources-creation)).
> ```bash
> aws rds describe-db-instances --db-instance-identifier "<RDS Oracle DB instance identifier>"
> ```