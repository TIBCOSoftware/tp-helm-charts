<!-- 
 Copyright (c) 2023-2026. Cloud Software Group, Inc.
 This file is subject to the license terms contained
 in the license file that is distributed with this file. 
-->

# Database Management Scripts

These scripts provide database management for TIBCO Platform deployments. They handle database initialization and schema upgrades on PostgreSQL and on Oracle.

## Overview

`db-helper.bash` is the entry point. It selects the helper for your database engine from the
`DB_TYPE` environment variable and hands your command straight to it, so the command you type
is the same whichever engine you are on — see [One Command for the Manual
Flow](#one-command-for-the-manual-flow). The `tibco-cp-base` chart's schema-management Job,
its cleanup Job and its schema-version init containers invoke it the same way.

Behind it sit the two engine helpers. `postgres-helper.bash` is the PostgreSQL implementation
and the default; `oracle-helper.bash` is its Oracle counterpart, documented under [Oracle
Support](#oracle-support). Both stay directly callable. Everything between here and
[Oracle Support](#oracle-support) describes the PostgreSQL helper's environment, commands and
behaviour — which is what `db-helper.bash` gives you when `DB_TYPE` is unset or `postgres`.

## Table of Contents

- [Features](#features)
- [One Command for the Manual Flow](#one-command-for-the-manual-flow)
- [Prerequisites](#prerequisites)
- [Environment Variables](#environment-variables)
  - [Required Variables](#required-variables)
  - [Optional Variables](#optional-variables)
- [Command Reference](#command-reference)
- [Usage](#usage)
  - [Upgrade](#upgrade)
  - [Delete](#delete)
  - [Schema Version Checking](#schema-version-checking)
- [Implementation Details](#implementation-details)
  - [Directory Structure](#directory-structure)
  - [Database Service Processing](#database-service-processing)
  - [Database Operations](#database-operations)
- [Security Considerations](#security-considerations)
- [Troubleshooting](#troubleshooting)
- [Oracle Support](#oracle-support)

## Features

- **Database Installation**: Creates database schemas, users, and initial setup
- **Schema Upgrades**: Handles incremental database schema upgrades
- **Database Deletion**: Removes database schemas, users, and associated secrets
- **Credential Management**: Securely manages database credentials and Kubernetes secrets

## One Command for the Manual Flow

When you manage the schemas yourself (`global.tibco.manageDbSchema=false`), run
`db-helper.bash`. **It is the entry point for this flow, on either engine.** It selects the
helper for your database engine from the `DB_TYPE` environment variable and hands your command
and its arguments to that helper unchanged, so you do not have to know which helper your
installation needs.

| `DB_TYPE` | Runs |
|-----------|------|
| unset, empty, or `postgres` | `postgres-helper.bash` (the default, so an existing PostgreSQL installation needs no change) |
| `oracle` | `oracle-helper.bash` |
| any other value | nothing at all — it stops with an error naming the values it accepts |

```bash
# PostgreSQL — DB_TYPE can be left unset
./db-helper.bash upgrade

# Oracle
export DB_TYPE="oracle"
./db-helper.bash upgradeDbSchema <chart-version>
```

> **On Oracle this needs no `SKIP_SERVICES`.** Every service that ships Oracle DDL installs,
> `tasdataserver` included. One known gap remains and it is in an application rather than in a
> schema — see [`tp-cp-o11y` Does Not Reach `Ready` on
> Oracle](#tp-cp-o11y-does-not-reach-ready-on-oracle).

`db-helper.bash` adds no commands of its own and checks none of the engine settings, so the
commands, the environment variables and the output are the selected helper's: see
[Usage](#usage) below for PostgreSQL and [Oracle Support](#oracle-support) for Oracle. **It
normalises no environment either** — you still export the names the selected helper actually
reads: `PGHOST` / `PGPORT` / `PGPASSWORD` for PostgreSQL, `ORACLE_HOST` / `ORACLE_PORT` /
`ORACLE_PASSWORD` for Oracle. The two command sets are not identical — Oracle has no
no-argument `upgrade` — so an unrecognised command is answered by the
selected helper's own usage text, which lists what that engine actually supports.

It must sit in the same directory as the helpers, which is how it is shipped; it finds them
beside itself, not in your current directory. If the helper it selected is missing, or is
present without the execute bit, it says which and stops rather than failing further in.

**The chart uses the same entry point.** In `tibco-cp-base` the schema-management Job, the
cleanup `delete` Job and seven `check-schema-version` init containers invoke
`/opt/tibco/tsc/scripts/db-helper.bash` and project `DB_TYPE` from the Control Plane database
ConfigMap, so what runs in the cluster and what you run by hand resolve to the same helper.

**Calling a helper directly is still supported.** `./postgres-helper.bash upgrade` and
`./oracle-helper.bash upgradeDbSchema <chart-version>` behave exactly as before, and the
PostgreSQL-only call sites listed under [What the Chart Switch Does, and Where It
Stops](#what-the-chart-switch-does-and-where-it-stops) still name `postgres-helper.bash` by its
full path. Prefer `db-helper.bash` anywhere an operator is following instructions.

**Note**: this `DB_TYPE` chooses a schema helper. The MCP Hub chart sets an environment
variable of the same name, from `global.tibco.mcpHub.db.type`, to choose that application's own
backing store. The two are unrelated and are not required to agree.

## Prerequisites

These are the PostgreSQL helper's requirements, which is what `db-helper.bash` selects when
`DB_TYPE` is unset or `postgres`. The Oracle helper's are listed under [Manual
Operations](#manual-operations-managedbschemafalse).

### Software Requirements

- PostgreSQL client tools (`psql`)
- `kubectl` configured with access to your Kubernetes cluster (optional - see "Database Management Without Kubernetes Access" section)
- `openssl` for password generation
- Bash shell environment

### PostgreSQL Requirements

- **PostgreSQL Version**: 14 or higher
- **Master User Privileges**: The `MASTER_PGUSER` must have privileges to:
  - Create databases and users
  - Grant privileges on databases
  - Create schemas and extensions
- **Extensions**: The `uuid-ossp` extension should be available
- **Network Access**: The machine running this script must have network connectivity to:
  - PostgreSQL server (PGHOST:PGPORT)
  - Kubernetes API server (unless using `NO_KUBECTL_ACCESS=true` mode)

### Kubernetes Requirements

- **Namespace**: The Kubernetes namespace specified in `POD_NAMESPACE` must already exist before running the script
- **RBAC Permissions**: If using `kubectl` to manage secrets directly (default mode), you need the following permissions in the target namespace:
  - `secrets`: `get`, `create`, `update`, `delete`
  - Example RBAC role:
    ```yaml
    apiVersion: rbac.authorization.k8s.io/v1
    kind: Role
    metadata:
      name: database-secret-manager
      namespace: <your-namespace>
    rules:
    - apiGroups: [""]
      resources: ["secrets"]
      verbs: ["get", "create", "update", "delete"]
    ```

**Note**: If you don't have `kubectl` access or RBAC permissions, use `NO_KUBECTL_ACCESS=true` mode to generate kubectl commands for your cluster administrator to execute.

## Environment Variables

### Required Variables

| Variable | Description | Example |
|----------|-------------|---------|
| `PGHOST` | PostgreSQL server hostname | `postgres.example.com` |
| `PGPORT` | PostgreSQL server port | `5432` |
| `MASTER_PGUSER` | PostgreSQL master user | `postgres` |
| `MASTER_PGPASSWORD` | PostgreSQL master user password | `your-master-password` |
| `POD_NAMESPACE` | Kubernetes namespace for secrets | `cp-ns` |
| `DB_PREFIX` | Database prefix for object naming (use controlPlaneInstanceId with underscore suffix from tibco-cp-chart) | `cp1_` |

### Optional Variables

| Variable | Default | Description |
|----------|---------|-------------|
| `NO_KUBECTL_ACCESS` | `false` | Generate kubectl commands instead of applying secrets (for users without cluster access) |
| `ENVIRONMENT_TYPE` | unset | Environment type (affects upgrade behavior). Set to `prod` for production to disable re-running current schema version upgrades. Non-prod environments will re-run the current version script on each upgrade |
| `SKIP_SERVICES` | unset | Space-separated list of services to skip during processing. Available services vary by chart (see `Usage` section for details). |
| `DELETE_DB_ON_UNINSTALL` | unset | Set to `true` to enable database deletion. If not set or `false`, delete command will skip actual deletion |
| `PSQL_SCRIPTS_LOCATION` | `$(pwd)/postgres/tibco-cp-base` | Path to SQL scripts directory. For other charts, set to `$(pwd)/postgres/<chart-name>` |

## Command Reference

| Command | Description |
|---------|-------------|
| `upgrade` | Install or upgrade database schema to latest version for all services |
| `delete` | Delete database schemas, users, and secrets for all services (requires DELETE_DB_ON_UNINSTALL=true) |
| `check-schema-version <service_name>` | Check if database schema version matches expected version for a specific service |

## Important Notes

⚠️ **Critical Workflow Requirements:**
- **Before Chart Install/Upgrade**: Always run `upgrade` command first to ensure database schemas are ready
- **After Chart Uninstall**: Only run `delete` command after the chart is completely uninstalled to avoid connection errors
- **Do Not Interrupt**: Allow the script to complete fully. Interrupting during execution may leave databases in an inconsistent state
- **Password Management**: Random passwords are generated only when creating new users. If a user already exists, the script skips password generation. Passwords are stored in Kubernetes secrets (or kubectl command files if `NO_KUBECTL_ACCESS=true`)

### Re-running the CURRENT version's migration (`rerunCurrentUpgrade`)

`upgrade` applies only versions **above** the database's recorded `SCHEMA_VERSION`. When
`PREVIOUS_VERSION == CURRENT_VERSION` it logs *"Database is already at the required version N.
No upgrade needed."* and exits 0 — a green Job that does nothing. That is normally correct, but it
means **a database already at the target version can never be repaired by editing that version's
migration**: the file will not run again.

`RERUN_CURRENT_UPGRADE=true` is the escape hatch. It skips the pre-increment in
`upgradeDBSchema` and re-executes `${CURRENT_VERSION}-up.sql` exactly once. The charts render it
into their schema Job from `global.cp.rerunUpgrade` (`tibco-cp-base`); mcp-hub honours that same
global **and** its own `mcp-hub-webserver.rerunCurrentUpgrade`, either one `true` turning it on.
Each is read from the values of the release being upgraded: `tibco-cp-mcp-hub` is its own release,
so setting `global.cp.rerunUpgrade` on `tibco-cp-base` does not reach it.
Conversely, a values file shared between the two releases that leaves `global.cp.rerunUpgrade`
on now re-runs the mcp-hub migration on every upgrade too.
Set it `true` for **one** upgrade and then set it back to `false` — leaving it on re-runs the
migration on every subsequent upgrade.

On Oracle this is also the one-shot opt-in that **advances an existing schema that is behind the
target** (for mcp-hub, an `mcphub` schema stamped 6 under today's 7): the Oracle tree has no
`N-up.sql` chain, so without the flag the Job refuses with `cannot advance ... from schema
version X to Y`. See the Oracle note at the end of this section. This needs a `core-cp-scripts`
image whose `oracle-helper.bash` carries the behind-target re-apply; mcp-hub's pin does from 9930.
The re-apply only ADDS what is missing: it does not change the type of an existing column. An
`mcphub` schema whose columns differ in TYPE from the baseline (an early `VARCHAR2(4000)` where
the baseline now has `CLOB`) still stamps 7 but keeps the old types, so recreate such a schema
instead of re-applying over it.

**When you need this — a worked example (PCP-24190).** Five columns were added to `mcp-hub`'s
`1-up.sql` as guarded `ADD COLUMN IF NOT EXISTS` statements instead of a new numbered migration.
`1-up.sql` is unreachable on the upgrade path, so the columns reached fresh installs only, and
every `INSERT` naming them failed with `42703` on an upgraded Control Plane. The repair shipped in
`2-up.sql` — but any CP already driven to schema 2 by an earlier image sees `current == target`
and never runs it. Those databases need exactly one upgrade with `rerunCurrentUpgrade: true`.

Preconditions and cautions:

- Everything in a re-run migration must be **idempotent** — it will execute a second time against
  a database that may already have some or all of its effects.
- **Do not** hand-run `1-up.sql` as a substitute. It ends with
  `INSERT INTO SCHEMA_VERSION (VERSION) VALUES (1) ON CONFLICT DO NOTHING;` and `VERSION` is
  `UNIQUE`, so on a database at any version other than 1 that insert does **not** conflict and adds
  a **second row**. Every version read is a bare `SELECT VERSION FROM SCHEMA_VERSION` followed by a
  whitespace strip, so two rows collapse into a concatenated string (`"21"`), breaking the upgrade
  arithmetic and the `check-schema-version` initContainer. Verified.
- The flag re-runs only the **highest** migration, never the chain.
- On Oracle the flag applies the service's one baseline over the existing schema, whether it
  is at the target or behind it — see [Upgrading an Existing Schema](#upgrading-an-existing-schema-rerun_current_upgradetrue-re-applies-the-baseline).

## Generated Files

The script creates the following files:

| File | When Created | Purpose |
|------|--------------|---------|
| `kubectl-create-secret-commands.sh` | `NO_KUBECTL_ACCESS=true` during upgrade (only when new users/passwords are created) | Contains kubectl commands to create secrets (for cluster admin to execute) |
| `kubectl-delete-secret-commands.sh` | `NO_KUBECTL_ACCESS=true` during delete (only when databases/users are actually deleted) | Contains kubectl commands to delete secrets (for cluster admin to execute) |

**Important Notes:**
- The kubectl command files are **only generated when there are actual changes** (new users created or databases deleted)
- On reruns with no changes, these files will not be created/updated
- If `POD_NAMESPACE` is not set, the generated scripts will contain a commented-out `export NAMESPACE` line that users can uncomment and set before running
- Passwords are generated randomly using openssl on first run and stored in Kubernetes secrets (or in the kubectl command files if `NO_KUBECTL_ACCESS=true`)

## Usage

### Primary Use Case

When deploying the `tibco-cp-base` chart with `global.tibco.manageDbSchema=false`, the chart does not manage database schemas. You must run `db-helper.bash` yourself to create, upgrade, and delete databases externally. The commands below are the PostgreSQL ones; for Oracle see [Manual Operations](#manual-operations-managedbschemafalse).

**Key points:**
- Set `DB_PREFIX` to match `global.tibco.controlPlaneInstanceId` with an underscore suffix (e.g., `cp1` → `cp1_`)
- Run upgrade before installing/upgrading the chart
- Run delete after uninstalling the chart
- See environment variables table above for required configuration

**Example chart values:**
```yaml
global:
  tibco:
    manageDbSchema: false
    controlPlaneInstanceId: cp1
```

### Upgrade

Create or upgrade all control-plane databases and users. Run this command before installing or upgrading the associated Helm chart.

```bash
# Set required environment variables
export PGHOST="<postgres-host>"
export PGPORT="5432"
export MASTER_PGUSER="postgres"
export MASTER_PGPASSWORD="<master-password>"
export POD_NAMESPACE="<your-cp-namespace>"
export DB_PREFIX="cp1_"  # controlPlaneInstanceId + underscore

# Create or upgrade all databases and users for the default chart (tibco-cp-base)
./db-helper.bash upgradeDbSchema <chart-version>
```

#### Running for a Specific Chart (e.g., `tibco-cp-hawk`)

By default, the script is configured for the `tibco-cp-base` chart. To target a different chart, export the `PSQL_SCRIPTS_LOCATION` variable.

```bash
# Example: Run upgrade for the tibco-cp-hawk chart
export PSQL_SCRIPTS_LOCATION=$(pwd)/postgres/tibco-cp-hawk
./db-helper.bash upgrade
```

#### Without Kubernetes Access

If you do not have `kubectl` access, set `NO_KUBECTL_ACCESS=true` to generate a `kubectl-create-secret-commands.sh` file instead of directly creating secrets.

```bash
export NO_KUBECTL_ACCESS="true"
export PGHOST="<postgres-host>"
export PGPORT="5432"
export MASTER_PGUSER="postgres"
export MASTER_PGPASSWORD="<master-password>"
export POD_NAMESPACE="<your-cp-namespace>"
export DB_PREFIX="cp1_"

./db-helper.bash upgrade
```

The script will:
- Create databases and users in PostgreSQL
- Generate `kubectl-create-secret-commands.sh` containing all kubectl commands to create secrets

Share the generated file with your cluster administrator to execute on the cluster.

#### Skip Specific Services

You can skip processing specific database services during upgrade by setting the `SKIP_SERVICES` environment variable with a space-separated list of service names.

**Available services vary by chart:**
- **tibco-cp-base**: `defaultidp`, `idm`, `monitoringdb`, `pengine`, `tasdataserver`, `tasdomainserver`, `tscorch`, `tscutd`
- **tibco-cp-hawk**: `rtmon`

To see available services for your chart, list the directories in your `PSQL_SCRIPTS_LOCATION`:
```bash
ls -1 postgres/tibco-cp-base/    # For tibco-cp-base chart
ls -1 postgres/tibco-cp-hawk/    # For tibco-cp-hawk chart
```

```bash
# Example: Skip processing of idm and tscorch services
export SKIP_SERVICES="idm tscorch"
./db-helper.bash upgrade
```

**On Oracle this runs unmodified** — no `SKIP_SERVICES` is required. See [Oracle: What Does Not
Work Yet](#oracle-what-does-not-work-yet) for the one gap that remains.

### Rollback

Revert control-plane databases and users to the previous stable state. Use this when a Helm upgrade fails or rollback to a known good schema is required.

The example below is written against the PostgreSQL helper. Oracle rolls back the same way,
through the same Job and `rollbackDbSchema`, through `N-down.sql` scripts that no Oracle
release ships yet. See [Rollback on Oracle](#rollback-on-oracle).

```bash
# Set required environment variables
export PGHOST="<postgres-host>"
export PGPORT="5432"
export MASTER_PGUSER="postgres"
export MASTER_PGPASSWORD="<master-password>"
export POD_NAMESPACE="<your-cp-namespace>"
export DB_PREFIX="cp1_"  # controlPlaneInstanceId + underscore

# Rollback all databases and users for the default chart (tibco-cp-base)
./postgres-helper.bash rollbackDbSchema  <chart-version>
```

### Delete

When `global.tibco.manageDbSchema=false`, the chart will not delete databases on uninstall. Use this script to clean up after uninstalling the chart.

Run database deletion **after** uninstalling the associated Helm chart. Running delete while the chart is still deployed and databases are in use by pods may cause the operation to fail.

```bash
# 1) Uninstall the chart release (e.g., tibco-cp-base)
helm uninstall tibco-cp-base -n <your-cp-namespace>

# 2) Set required environment variables
export PGHOST="<postgres-host>"
export PGPORT="5432"
export MASTER_PGUSER="postgres"
export MASTER_PGPASSWORD="<master-password>"
export POD_NAMESPACE="<your-cp-namespace>"
export DB_PREFIX="cp1_"

# 3) Run delete command (required to allow deletion)
export DELETE_DB_ON_UNINSTALL="true"
./db-helper.bash delete
```

#### Running for a Specific Chart (e.g., `tibco-cp-hawk`)

To target a different chart, export the `PSQL_SCRIPTS_LOCATION` variable before running the delete command.

```bash
# Example: Run delete for the tibco-cp-hawk chart
export PSQL_SCRIPTS_LOCATION=$(pwd)/postgres/tibco-cp-hawk
export DELETE_DB_ON_UNINSTALL="true"
./db-helper.bash delete
```

#### Without Kubernetes Access

If you do not have `kubectl` access, set `NO_KUBECTL_ACCESS=true` to generate a `kubectl-delete-secret-commands.sh` file instead of directly deleting secrets.

```bash
export NO_KUBECTL_ACCESS="true"
export DELETE_DB_ON_UNINSTALL="true"
./db-helper.bash delete
```

Share the generated file with your cluster administrator to execute on the cluster.

**Safety features:**
- Deletion only proceeds if `DELETE_DB_ON_UNINSTALL=true`
- Supports `NO_KUBECTL_ACCESS=true` mode to generate kubectl commands

### Schema Version Checking

The `check-schema-version` function is useful for checking whether the current schema version in the database matches the expected schema version:

```bash
# Set required environment variables for schema version checking
export DB_PREFIX="cp1_"
export PGHOST="your-postgres-host"
export PGPORT="5432"
export PGPASSWORD="service-user-password" #eg. if checking for idm db, set idm user password.

# Check schema version for a specific service
./db-helper.bash check-schema-version idm

```

This is the same call the `tibco-cp-base` schema-version init containers make — they run
`/opt/tibco/tsc/scripts/db-helper.bash check-schema-version <service>` with `DB_TYPE` projected
from the Control Plane database ConfigMap.

**Available services for schema checking vary by chart:**
- **tibco-cp-base**: `defaultidp`, `idm`, `monitoringdb`, `pengine`, `tasdataserver`, `tasdomainserver`, `tscorch`, `tscutd`
- **tibco-cp-hawk**: `rtmon`

To see available services for your chart, list the directories in your `PSQL_SCRIPTS_LOCATION`:
```bash
ls -1 postgres/tibco-cp-base/    # For tibco-cp-base chart
ls -1 postgres/tibco-cp-hawk/    # For tibco-cp-hawk chart
```


## Implementation Details

### Directory Structure

The script expects the following directory structure for SQL scripts:

```
scripts/database/postgres/
├── tibco-cp-base/              # Default chart (PSQL_SCRIPTS_LOCATION points here by default)
│   ├── idm/
│   │   ├── scripts/
│   │   │   └── metadata.bash
│   │   └── sql/
│   │       ├── 1-up.sql
│   │       ├── 2-up.sql
│   │       └── ...
│   └── service2/
│       └── ...
├── tibco-cp-hawk/ 
│   ├── rtmon/
│   │   ├── scripts/
│   │   │   └── metadata.bash
│   │   └── sql/
│   │       ├── 1-up.sql
│   │       └── ...
```

Each service directory must contain:
- `scripts/metadata.bash`: Defines database connection parameters (PGDATABASE, PGUSER, etc.)
- `sql/`: Contains numbered upgrade scripts (1-up.sql, 2-up.sql, etc.)

### Database Service Processing

The script processes all database services found in `${PSQL_SCRIPTS_LOCATION}/` directory. Each service should have:
- A `scripts/metadata.bash` file containing database configuration
- SQL files for schema creation and upgrades

### Database Operations

#### Installation Process
1. Verifies database connectivity
2. Creates database users if they don't exist
3. Creates databases and schemas
4. Sets up proper permissions and roles
5. Executes initial SQL setup scripts
6. Manages Kubernetes secrets for database credentials (or generates kubectl commands)

#### Upgrade Process
1. Uses saved passwords from previous runs or generates new ones
2. Checks current schema version
3. Executes upgrade scripts sequentially (1-up.sql, 2-up.sql, etc.)
4. Updates schema version tracking
5. Manages Kubernetes secrets (or generates kubectl commands)

## Security Considerations

- Database passwords are automatically generated using `openssl`
- Credentials can be stored as Kubernetes secrets or shared using a script to run on cluster later

## Troubleshooting

### Common Issues

1. **Database Connection Failures**
   - Verify `PGHOST` and `PGPORT` settings
   - Check network connectivity to PostgreSQL
   - Ensure `MASTER_PGUSER` and `MASTER_PGPASSWORD` are correct

2. **Permission Errors**
   - Verify Kubernetes RBAC permissions for secret management (if using kubectl)
   - Check PostgreSQL user permissions
   - For no kubectl access, use `NO_KUBECTL_ACCESS=true`

3. **Script Location Errors**
   - Verify `PSQL_SCRIPTS_LOCATION` points to the correct chart directory (default: `$(pwd)/postgres/tibco-cp-base`)
   - For other charts, set `PSQL_SCRIPTS_LOCATION=$(pwd)/postgres/<chart-name>` eg. `PSQL_SCRIPTS_LOCATION=$(pwd)/postgres/tibco-cp-hawk`
   - Ensure SQL scripts and metadata files exist
   - Check file permissions and accessibility

4. **Delete Fails with "database is being accessed by other users"**
   - Error: `ERROR: database <db_name> is being accessed by other users`
   - Ensure the `tibco-cp-base` chart is fully uninstalled before running delete
   - Verify no pods are still running and accessing the databases
   - Wait for all pods to terminate completely after helm uninstall before running delete

## Oracle Support

`oracle-helper.bash` is the Oracle counterpart of `postgres-helper.bash`. It sources the
PostgreSQL helper and overrides everything that speaks SQL, so that the chart-version to
schema-version machinery cannot drift between the two engines.

⚠️ **The Control Plane core is wired for Oracle end to end; two APPLICATIONS are not.** The
`tp-cp-core` schema-management Job, the cleanup `delete` Job and seven `check-schema-version`
init containers all run `db-helper.bash` and select the Oracle helper from `DB_TYPE`, so the
platform schemas are created, migrated and read back on Oracle rather than only created —
measured against Oracle Free 23ai, the chart-managed Job reaches `Complete 1/1`. What is left
is not a schema problem: `tp-cp-o11y` and `pengine` pass their Oracle version check and then
run application code that only speaks the PostgreSQL wire protocol, so neither reaches `Ready`
on Oracle. Read [Oracle: What Does Not Work Yet](#oracle-what-does-not-work-yet) before you
try it.

Running the Oracle helper **yourself** is a different question, and the answer is different.
Manual execution is a first-class mode — the same mode the PostgreSQL helper is documented for
under [Primary Use Case](#primary-use-case) — and it works today on any machine that has
SQL\*Plus. If you are installing with
`global.tibco.manageDbSchema: false`, that is the path you want; see [Manual
Operations](#manual-operations-managedbschemafalse) below, and reach it through
`DB_TYPE=oracle ./db-helper.bash`.

### Oracle: What Does Not Work Yet

All seven services that ship Oracle DDL install cleanly — `defaultidp`, `idm`, `pengine`,
`tasdataserver`, `tasdomainserver`, `tscorch` and `tscutd` — and the applications that gate on
those schemas read their version back through the Oracle helper rather than `psql`. This was
measured, not inferred: against Oracle Free 23ai the chart-managed schema Job runs to
`Complete 1/1`, and every service reads its schema back at the version the map resolved.
**It does not follow that Oracle is finished.** Four things are still open, and the first three of
them will stop a `helm --wait` install. A green schema Job remains evidence that the schemas exist
at the version the map resolved, and nothing more.

#### `global.external.db_name` Must Be Set to the PDB

On the stock Oracle Free image that is `FREEPDB1`. The shipped default is empty, and with it
empty `MASTER_ORACLE_SERVICE` is empty too, so every connection the runner makes falls back to
the service's own `DB_NAME` — a name
the listener does not answer for before the Job has created it. Measured against Oracle Free
23ai with the schema present and correct, that arm answered `ORA-12514` on all 60 attempts. The
`db_type: oracle` render now refuses an empty `db_name` rather than producing a Job that starts
and then cannot connect.

#### `tp-cp-o11y` Does Not Reach `Ready` on Oracle

This one is in the **application**, not in the schema and not in the chart. The
`tasdataserver` schema `tp-cp-o11y` gates on installs cleanly, and the deployment's init
container reads its version back through the Oracle arm exactly like every other converted
service — that part is green. The `o11y-service` binary then opens its *own* connection with a
driver that only speaks the PostgreSQL wire protocol, and fails:

```
Connection to database type 'postgres' failed. ERROR: 'EOF'
```

Note the message names `postgres` on a Control Plane configured for Oracle: the application is
not reading the engine setting at all. Nothing in this tree or in `tibco-cp-base` can change
that — it needs the driver work on the application side, after which the deployment comes up
with no chart change.

Because `tibco-cp-base` installs `tp-cp-o11y` unconditionally, **a `helm --wait` install
against Oracle will not converge** until then, even though every schema is present and correct.
It is not the only thing that will hold it open: see [`pengine` Does Not Reach `Ready` on
Oracle](#pengine-does-not-reach-ready-on-oracle) below, and `orchestrator` and
`identity-management` behind it. Judge an Oracle install by pod state rather than by the
`--wait` verdict until both drivers land.

`tp-cp-auditsafe` gates on the same `tasdataserver` schema and **does** reach `Ready` on
Oracle — so a failure there is a real misconfiguration to chase, not this known gap.

#### `pengine` Does Not Reach `Ready` on Oracle

Same shape as the item above, same cause. Its Oracle baseline installs and its
init container reads the version back through the Oracle arm, but the application container
sets `POSTGRES_DATABASE_DRIVER` to the literal `postgres` and reads `PGHOST` / `POSTGRES_*`,
so on an Oracle Control Plane the gate passes and the application cannot connect. Routing its
init container is still the right call — the alternative is `psql` against the 1521 listener,
which fails earlier and more obscurely, and the corpus now exists for the gate to resolve
against — but `pengine` is not usable on Oracle until its application gains a driver.

Like `tp-cp-o11y`, it installs by default: `tp-cp-core/Chart.yaml` gates it on
`condition: pengine.enabled`, and no such key exists in either values file — a Helm
`condition` whose path is absent resolves to enabled. So **this also stops a `helm --wait`
install from converging.** Measured: against Oracle Free 23ai the schema Job reaches
`Complete 1/1` and every service reads its version back, and the install then fails on this,
with `tp-cp-pengine` logging `unable to initialize PgAdapter. Error: pgadapter.NewAdapter:
EOF` once per retry for the whole `--wait` window. `orchestrator` and `identity-management`
sit behind it and do not come up either.

#### The Service Aliases Come Back Stopped After a Database Restart

The Job creates and starts each one and re-starts any that a restart left stopped, but Oracle
does not start a non-default service when the PDB re-opens. On the in-cluster `oracledb` chart
(`on-premises-third-party`) a script now starts them on every container start. An external
Oracle database, and a database or PDB restarted inside a running container (`SHUTDOWN`/`STARTUP`,
or `ALTER PLUGGABLE DATABASE … CLOSE` then `OPEN`), still need one of the manual remedies. See [Oracle service aliases](#oracle-service-aliases).

### What the Chart Switch Does, and Where It Stops

`global.external.db_type: oracle` moves every `tibco-cp-base` call site that has an Oracle
counterpart to reach. Charts outside `tibco-cp-base` still target PostgreSQL. In detail:

- **Nine call sites in `tibco-cp-base` move.** The schema-management Job, the
  `jobs-cleanup.yaml` `delete` Job and seven `check-schema-version` init containers — `idm`,
  `defaultidp`, `tscorch`, `tscutd`, `pengine`, and `tasdataserver` in both `tp-cp-o11y` and
  `tp-cp-auditsafe` — invoke `/opt/tibco/tsc/scripts/db-helper.bash` and project `DB_TYPE` from
  the Control Plane database ConfigMap, so the helper that runs and the engine the applications
  were configured with cannot disagree.
- **Seven call sites stay on `postgres-helper.bash`, by full path.** One is in `tibco-cp-base`
  — the `tscscheduler` init container — and that service ships no Oracle DDL, so there is
  nothing for it to move to. The other six are in charts this key does not reach:
  `tibco-cp-hawk`'s `rtmon` init container; `tibco-cp-ai-agent`'s `check-schema-version`,
  `upgrade` and `delete` call sites; and the MCP Hub's `check-schema-version` init container and
  schema-management Job.
- **The Job passes the connection details.** On the Oracle arm it projects `ORACLE_HOST`,
  `ORACLE_PORT`, `MASTER_ORACLE_USER`, `MASTER_ORACLE_PASSWORD` and `MASTER_ORACLE_SERVICE` from
  the same sources the PostgreSQL arm reads — the Control Plane database ConfigMap and
  `global.external.db_secret_name`. The env *names* are all that differ between the arms; see
  [Environment Variables](#environment-variables-1) for the mapping.
- **Each converted container carries a full per-engine environment, not just a different script
  path.** `db-helper.bash` routes on `DB_TYPE` and normalises nothing, so an init container on
  the Oracle arm emits `ORACLE_HOST`, `ORACLE_PORT`, `ORACLE_PASSWORD` and
  `MASTER_ORACLE_SERVICE`, against `PGHOST`, `PGPORT` and `PGPASSWORD` on the PostgreSQL one.
  One spelling per arm and never both: neither helper reads the other's.
- **`MASTER_ORACLE_SERVICE` comes from `global.external.db_name`.** That value is the
  administrative connection target, and it means different things per engine: a master
  *database* (`postgres`) on the PostgreSQL arm, a *service name / PDB* (`FREEPDB1` on the
  stock Oracle Free image) on the Oracle arm. Setting it overrides the runner's default of the
  per-service `DB_NAME`.
- **The `check-schema-version` init containers need it too, and set it.** Every connection
  `oracle-helper.bash` makes goes to `MASTER_ORACLE_SERVICE` — see
  [The Schema DDL Is Applied As the Schema User](#the-schema-ddl-is-applied-as-the-schema-user).
  An init container given only `ORACLE_PASSWORD` and its host and port falls back to `DB_NAME`
  from `metadata.bash`. That is the per-service alias the applications connect through, which
  the schema-management Job creates as a real service alias on the `manage` path — but it does
  not exist before the Job's first run, in a replica region, or under
  `oracle_service_alias_mode: off`, and an alias the listener does not answer for is
  `ORA-12514`: measured on all 60 attempts against a schema that is present and correct, holding
  the pod in `Init` for about three minutes before it fails.
- **The Oracle client is in the image** (see below), so the client preflight passes wherever
  `core-cp-scripts` runs — the Job and the init containers alike.
- **Oracle TLS is walletless TCPS, and only `disable` or `verify-full`.** `DB_SSL_MODE` (from
  `global.external.db_ssl_mode`; unset or empty means `disable`) selects the connect
  identifier: `disable` is the plain-TCP `//host:port/service`, `verify-full` is
  `"tcps://host:port/service?ssl_server_dn_match=on"`, so the server certificate must chain to
  the CA PEM from the Secret named by `global.tibco.db_ssl_root_cert_secretname` (key
  `global.tibco.db_ssl_root_cert_filename`) mounted read-only over
  `/etc/ssl/certs/ca-certificates.crt`, and must name the host. `db_port` must then be the TCPS
  listener. `require`, `verify-ca`, `allow` and `prefer` have no walletless SQL*Plus
  equivalent and are refused before any connection, as is a missing or empty CA bundle under
  `verify-full`. `ORA-29002` (host not in the certificate), `ORA-29024` (untrusted CA) and
  `ORA-28864` (TCPS sent to a plain-TCP port) are configuration errors, so
  `check-schema-version` fails on the first attempt instead of retrying.
  The application containers that use the platform database on this arm
  (identity-management, identity-provider, orchestrator, pengine, user-subscriptions) do
  `verify-full` as well, each against the same CA, scoped to its own database connection.
- **The two runners write different credential secrets, so the templates select the pair per
  engine.** `postgres-helper.bash` writes `<service>-postgres-credential` under the key
  `PGPASSWORD`; `oracle-helper.bash` writes the engine-derived `<service>-oracle-credential`
  under the single key `DB_PASSWORD`. Both the secret name and the key come from one shared
  template helper, `tibco-cp-base.db.credentialRef`, so an init container and its application
  container can never end up on different ones. Two services opt out deliberately:
  `tscscheduler` and `monitoringdb` ship no Oracle corpus, so following the engine would ask
  for a secret no runner ever writes, and they stay pinned to their PostgreSQL names on both
  arms.
- **Mind the name/key asymmetry on the Oracle arm.** The variable is `ORACLE_PASSWORD`; the
  Secret *key* is `DB_PASSWORD`. A `secretKeyRef` naming `ORACLE_PASSWORD` as the key resolves
  to nothing, leaves the variable unset, and `check-schema-version` then falls through to the
  administrative account — a readiness gate that passes on a connection the application itself
  will never make.

> **A routed init container proves the SCHEMA is reachable, not that the application is.**
> Two services above gate on an Oracle schema correctly and then run an application that only
> speaks the PostgreSQL wire protocol. Routing them is still correct — the alternative is
> `psql` against the 1521 listener, which fails earlier and more obscurely, and both now have
> an Oracle corpus for the gate to resolve against — but neither is usable on Oracle until its
> application gains a driver. See [`tp-cp-o11y` Does Not Reach `Ready` on
> Oracle](#tp-cp-o11y-does-not-reach-ready-on-oracle) and [`pengine` Does Not Reach `Ready` on
> Oracle](#pengine-does-not-reach-ready-on-oracle).

Even with those resolved, every statement `oracle-helper.bash` runs is passed to SQL\*Plus, and
the schema-management verbs refuse to start if `sqlplus` is not on `PATH`:

```
******* ERROR: sqlplus not available but required for database operations
******* Install the Oracle Instant Client (SQL*Plus)
```

The `core-cp-scripts` image **does now contain an Oracle client** — Instant Client Basic Light
plus SQL\*Plus, with `sqlplus` on the default `PATH` — so this preflight passes everywhere that
image runs: the schema-management Job, the cleanup Job and the `check-schema-version` init
containers alike.

Two properties of that client are worth knowing, because both are load-bearing for this runner:

- It starts **silently**. `_oracle_exec` treats any `ORA-`/`SP2-` line in the captured output as
  a failed migration, so a client that emitted startup chatter would red every operation. The
  image asserts a zero-byte start under the Job's own read-only, non-root security context.
- `NLS_LANG` is set to `AMERICAN_AMERICA.AL32UTF8` in the image. Unset, the client defaults to
  US7ASCII and silently transliterates non-ASCII characters on the way to the database — no
  error, just altered data. Override it with a pod env entry if your database needs something
  else, and note that Basic Light supports a restricted set of character sets.

That preflight is a statement about the *machine*, not about the runner: it also passes on any
workstation with an Oracle client installed, which is what makes the manual flow below usable.

The per-service Oracle DDL ships beside the map. `scripts/database/oracle/tibco-cp-base/` now
carries `version-map.yaml` plus a tree for `defaultidp`, `idm`, `tasdataserver`,
`tasdomainserver`, `tscorch` and `tscutd` — every service the map names. Each tree is one
consolidated baseline named for the version it stamps (`defaultidp/sql/2-up.sql`,
`idm/sql/10-up.sql`, `tasdataserver/sql/7-up.sql`, `tasdomainserver/sql/3-up.sql`,
`tscorch/sql/1-up.sql`, `tscutd/sql/23-up.sql`), not a migration chain.

### Selecting the Engine

`global.external.db_type` selects which helper every `tibco-cp-base` call site runs, and which
SQL tree the two schema Jobs point it at. Each helper reads its own scripts-location variable,
so those Jobs set one or the other, never both — pointing `PSQL_SCRIPTS_LOCATION` at the Oracle
tree is exactly the confusion `oracle-helper.bash` refuses. The `check-schema-version` init
containers set neither: they read a version out of a schema and need no SQL tree.

| Value | Helper | Scripts-location variable | SQL tree | Connection variables |
|-------|--------|---------------------------|----------|----------------------|
| `postgres` (default) | `postgres-helper.bash` | `PSQL_SCRIPTS_LOCATION` | `/opt/tibco/tsc/scripts/postgres/tibco-cp-base` | `PGHOST`, `PGPORT`, `MASTER_PGUSER`, `MASTER_PGPASSWORD`, `MASTER_PGDATABASE` |
| `oracle` | `oracle-helper.bash` | `ORACLE_SCRIPTS_LOCATION` | `/opt/tibco/tsc/scripts/oracle/tibco-cp-base` | `ORACLE_HOST`, `ORACLE_PORT`, `MASTER_ORACLE_USER`, `MASTER_ORACLE_PASSWORD`, `MASTER_ORACLE_SERVICE` |

```yaml
global:
  external:
    db_type: oracle
```

Leaving the key unset selects PostgreSQL, and the PostgreSQL arm renders what it always
rendered apart from the `db-helper.bash` path in front of the command and the `DB_TYPE` entry
that path needs. Any value other than `postgres` or `oracle` fails the Helm render rather than
falling back to PostgreSQL and pointing a call site at scripts for a database it is not talking
to.

**Note**: `global.external.db_type` is not `global.tibco.mcpHub.db.type`. That key selects the MCP
Hub application's own backing store and is independent of this one; the two may legitimately
differ in the same installation.

### Manual Operations (`manageDbSchema=false`)

This is the Oracle equivalent of [Primary Use Case](#primary-use-case) above, and it is the
Oracle flow that works today. With `global.tibco.manageDbSchema: false` the chart manages no
database schemas, so you create, upgrade and delete them yourself by running the helper from a
machine that has an Oracle client and network access to the listener. `global.external.db_type`
plays no part in *this* flow — it selects the engine for the in-cluster call sites, which here
you are not using for schema management.

**The commands in this section need no `SKIP_SERVICES`** — every service that ships Oracle DDL
installs. `SKIP_SERVICES` remains available if you want to process a subset deliberately; see
[Environment Variables](#environment-variables).

The commands are written as `DB_TYPE=oracle ./db-helper.bash <command>`, which is the entry
point for this flow on either engine; `./oracle-helper.bash <command>` reaches the same script
directly and behaves identically. See [One Command for the Manual
Flow](#one-command-for-the-manual-flow). The environment it needs, described next, is the same
either way — `db-helper.bash` routes and normalises nothing, so these are the names
`oracle-helper.bash` itself reads.

The runner checks five things before it does anything, and they are all satisfiable outside a
cluster:

- **`sqlplus` on `PATH`** — Oracle Instant Client, or any SQL\*Plus.
- **`openssl` on `PATH`** — the only source of a schema user's password. Checked here rather
  than left to fail later: without the gate, a multi-service run dies at the first
  `CREATE USER`, after earlier services have already been created and committed.
- **`DB_PREFIX`** — `global.tibco.controlPlaneInstanceId` with an underscore suffix
  (`cp1` → `cp1_`).
- **`POD_NAMESPACE` and `kubectl`**, *unless* you set `NO_KUBECTL_ACCESS=true` — see below.
- **`ORACLE_SCRIPTS_LOCATION`** naming an `oracle/<chart-group>` tree that ships
  `version-map.yaml`. The runner refuses at startup if the map is not there rather than
  falling back to `PSQL_SCRIPTS_LOCATION`, which on an Oracle installation points at the
  PostgreSQL tree and would resolve every schema version from the wrong engine.

```bash
# Set required environment variables
export ORACLE_HOST="<listener-host>"
export ORACLE_PORT="1521"
export MASTER_ORACLE_USER="system"
export MASTER_ORACLE_PASSWORD="<master-password>"
export POD_NAMESPACE="<your-cp-namespace>"
export DB_PREFIX="cp1_"                              # controlPlaneInstanceId + underscore
export ORACLE_SCRIPTS_LOCATION="$(pwd)/oracle/tibco-cp-base"
export DB_TYPE="oracle"

# Create or advance every Oracle schema to the version mapped for this chart version
./db-helper.bash upgradeDbSchema <chart-version>
```

Run this before installing or upgrading the chart, and `./db-helper.bash delete` (with
`DELETE_DB_ON_UNINSTALL=true`) after uninstalling it — the same order as the PostgreSQL path.
There is no no-argument `upgrade` verb: a target chart version is always required.

#### Without Kubernetes Access

If you have no `kubectl` access, set `NO_KUBECTL_ACCESS=true`. Instead of creating the schema
users' credential secrets itself, the runner appends the commands that would create them to
`kubectl-create-secret-commands.sh`, exactly as `postgres-helper.bash` does; `delete` writes
`kubectl-delete-secret-commands.sh` the same way. Hand the file to whoever does have cluster
access.

```bash
export NO_KUBECTL_ACCESS="true"
export ORACLE_HOST="<listener-host>"
export ORACLE_PORT="1521"
export MASTER_ORACLE_USER="system"
export MASTER_ORACLE_PASSWORD="<master-password>"
export DB_PREFIX="cp1_"
export ORACLE_SCRIPTS_LOCATION="$(pwd)/oracle/tibco-cp-base"
export DB_TYPE="oracle"

./db-helper.bash upgradeDbSchema <chart-version>
```

Three consequences of having no cluster to talk to, all deliberate: `POD_NAMESPACE` is no longer
required; the runner cannot check whether an existing schema user's credential secret is
present, so it warns and continues instead of repairing it (see
[A Missing Credential Secret Is Repaired, Not Skipped](#a-missing-credential-secret-is-repaired-not-skipped));
and **a re-run over schema users an earlier run created needs `ORACLE_PASSWORD`.**

That last one is new, and it is the mode most likely to surprise you. The schema DDL is applied
by a logon **as the schema user** (see
[The Schema DDL Is Applied As the Schema User](#the-schema-ddl-is-applied-as-the-schema-user)),
so the run has to know that user's password. On the run that creates the user it already does.
On any later run it does not, and with no cluster there is no secret to read it back from, so
the run stops with:

```
******* ERROR: no password is available for schema user 'cp1_tscutuser'
```

The password is in the `kubectl-create-secret-commands.sh` the creating run wrote. Export it as
`ORACLE_PASSWORD` and run again. `ORACLE_PASSWORD` is a single value and each service has its
own password, so a re-run covering more than one service needs one invocation per service, with
`SKIP_SERVICES` naming the others.

**Only the services with a tree here are covered.** As noted above,
`scripts/database/oracle/tibco-cp-base/` ships `defaultidp`, `idm`, `tscorch`, `tscutd`,
`tasdataserver` and `tasdomainserver`;
anything else has to come from a tree you point `ORACLE_SCRIPTS_LOCATION` at yourself.
Pointed at a tree holding no per-service directories at all, the run aborts with
`no service directories under <path> - the Oracle corpus is empty` rather than reporting a
completed run over a database it never touched.

### Differences From the PostgreSQL Path

The Oracle runner departs from the PostgreSQL path in six ways. Each departure exists so that a
run cannot report success over a database that is not in the state the report claims.

#### The Schema DDL Is Applied As the Schema User

The PostgreSQL path connects as `MASTER_PGUSER` and writes `SET ROLE ${PGUSER};` into the script
it runs, so the DDL executes as the service user. Oracle has no `SET ROLE` equivalent:
`ALTER SESSION SET CURRENT_SCHEMA` changes where an unqualified name is looked up and nothing
else. The Oracle runner therefore **logs on as the schema user** to apply the baseline and to read
and write that schema's own `SCHEMA_VERSION`. `CREATE USER`, the `GRANT`s, `DROP USER … CASCADE`
and the `ALL_USERS` existence probe stay on the administrative connection, because only an
administrator can issue them.

Applying the DDL through `CURRENT_SCHEMA` as the master account is not merely untidy, it does
not work — measured against Oracle Free 23ai with the real `tscutd` baseline:

- `CREATE MATERIALIZED VIEW` issued by another user requires the **owner** to hold
  `CREATE TABLE` as a *direct* grant. `RESOURCE` does not satisfy that, and the run failed
  `ORA-01031` on the first materialized view with 72 tables and 95 indexes already committed.
- A user-defined type inside `CAST(…)` resolves against the **connected** user, not against
  `CURRENT_SCHEMA`. As `SYSTEM` the baseline's own collection type is looked up as
  `SYSTEM.TSCUTD_TEXT_LIST` and raises `ORA-00904` — 6,000 lines into a 6,453-line file, with
  everything before it committed, leaving four invalid materialized views and an unstamped
  `SCHEMA_VERSION`.

The password for that logon is resolved in this order, and the run **fails** if none of them
yields one rather than falling back to the administrative account:

1. the password this run just set, when it created the user or repaired its credential;
2. `ORACLE_PASSWORD`;
3. the `<service>-oracle-credential` secret (single key `DB_PASSWORD`), read back with
   `kubectl` — the ordinary path for the chart's Job, which needs no operator input at all.

#### Rollback on Oracle

Oracle walks a schema back down **the way PostgreSQL does**, deliberately: the same walk, and
the same behaviour when a down script is missing. There is **one intended difference**, in when
the down scripts reach EFS. PostgreSQL stores each step's down script as that step succeeds, and
all of them again after a successful run. Oracle adds the ones EFS does not hold yet *before* it
touches each service's schema, never replacing an existing copy, and replaces copies only after
a successful run, as before, because Oracle commits each DDL statement as it runs, so a run can
stamp the new version and still fail. **No Oracle release ships a down script yet**, so today
there is nothing to walk: the first version bump after this change is the first that can be
rolled back.

**How it behaves.** When a schema Job finds the schema *ahead of* the version its chart resolves,
which is what `helm rollback` (or a `helm upgrade` to an older chart) does by re-creating the
Job from the older release, it walks the schema back down, one `N-down.sql` at a time, from the
version the schema is at to the version the chart resolves.

**Two things make that work.**

1. **The walk must already be in the older image.** The Job that runs on a rollback is the older
   release's. A release can therefore be rolled back *to* only if it shipped this code. Rolling
   back to a release that predates it is not possible: its Job refuses a downgrade and fails the
   release, leaving the schema untouched.
2. **The older image does not contain the newer release's down script.** So the managed Job
   leaves the down scripts its image carries on EFS (`<EFS_BASE_PATH>/<service>/`), and the walk
   looks in its own tree first and on EFS second. A script EFS does not hold yet is added
   *before* the run touches each service's schema: Oracle commits every DDL statement as it
   runs, so a run that stamps the new version and then fails has still moved the schema, and
   the rollback that follows needs the script all the same. A copy already on EFS is never
   replaced then; it is replaced only after a successful run, as before, so a run that fails
   earlier, or an older image whose walk fails, leaves it as it was. So the early store adds
   only scripts EFS has no copy of: an existing copy with different bytes is named in a warning
   then and replaced only after a successful run, when it is named in a warning again. Something
   at that path that is not a regular file, such as a directory, is never written into or
   replaced; it is named in a warning. A copy that cannot be written is a warning, not a failed
   Job. The manual verbs, `rollbackDbSchema` included, store nothing, as on PostgreSQL:
   the volume is not mounted there, and a rollback has no down scripts of its own to publish.

**Each down script stamps the version itself**, as the PostgreSQL scripts end with their own
`UPDATE schema_version`. Write it in the form the service's own baseline uses:

| The service's baseline stamps by | The down script ends with |
|---|---|
| updating one row (`ON (T.ID = S.ID)`), the form tscutd uses | `UPDATE SCHEMA_VERSION SET VERSION = <N-1> WHERE ID = 1; COMMIT;` |
| appending a row (`ON (T.VERSION = N)`) | `DELETE FROM SCHEMA_VERSION WHERE VERSION = <N>;` then `MERGE INTO SCHEMA_VERSION T USING (SELECT <N-1> AS VERSION FROM DUAL) S ON (T.VERSION = S.VERSION) WHEN NOT MATCHED THEN INSERT (VERSION) VALUES (S.VERSION); COMMIT;` |

**Check for INVALID objects before the stamp, not after.** The `strict` compile check runs only after SQL*Plus exits, so a restored view or trigger that compiles with errors still reaches the script's `UPDATE SCHEMA_VERSION ...; COMMIT;`. The Job then fails, but its retry finds the schema already at the target and reports `No action needed`, a green Job over an INVALID object. End every down script as the re-runnable baselines do: recompile the schema, raise an error while any code object is `INVALID`, and only then stamp.

**An appending service must still end with a row.** A fresh consolidated baseline stamps only its own version, so deleting version `N` does not leave an `N-1` row behind, and an empty `SCHEMA_VERSION` is the state every readiness gate reads as "cannot tell". The append form above therefore re-inserts `N-1` when it is missing, and works whichever way the schema was built.

**Known defect, shared with PostgreSQL on purpose.** A down script that is in neither the image nor
EFS is only a **warning**: the walk skips that version, carries on, and still ends
`Successfully rolled back database to version X` with exit 0, leaving the schema where it was. The
older release's pods then wait on a version the schema never reached. It is reproduced here so the
two engines behave identically; it should be fixed in both at once, and the cases that pin it in
`dev/tests/oracle-helper.bats` (64 and 69) are what will say so.

**Oracle commits every DDL statement as it runs.** There is no `psql --single-transaction`, so a
down script that fails half way leaves what it already did in place, and a retry of the Job runs
it again from the top. Write every statement to be re-runnable: put each `DROP` inside
`EXECUTE IMMEDIATE` and swallow the "does not exist" code, the way the baselines do for
`ORA-00955`:

```sql
BEGIN
EXECUTE IMMEDIATE q'[DROP TABLE SOME_TABLE CASCADE CONSTRAINTS]';
EXCEPTION WHEN OTHERS THEN IF SQLCODE != -942 THEN RAISE; END IF;
END;
/
UPDATE SCHEMA_VERSION SET VERSION = 25 WHERE ID = 1;
COMMIT;
```

**Entry points.**

| | |
|---|---|
| chart-managed Job (`manageDbSchema`) | walks down when the schema is ahead, up when it is behind |
| `rollbackDbSchema <chart-version>` | for `manageDbSchema=false` installs; only ever moves a schema **down**, and never creates a user or a schema |
| `upgradeDbSchema <chart-version>` | only moves a schema up; against a schema that is ahead it refuses and names `rollbackDbSchema` |
| `rollbackDBSchema`, `downgradeDBSchema` | the inherited PostgreSQL names; they refuse rather than do a second, divergent thing |

**What a rollback cannot do.** It restores the *schema*. A down script that drops a table drops its
rows. Where a version's change is additive, prefer a down script that leaves the addition in place
and restores only what an older release cannot tolerate (the convention the PostgreSQL mcp-hub
scripts follow). To undo something a down script cannot, restore from a database backup.

#### Services Without an Oracle Tree Fail Loud

`defaultidp`, `idm`, `tscorch`, `tscutd`, `tasdataserver` and `tasdomainserver` ship Oracle DDL
today. Every other service under
`scripts/database/postgres/` is PostgreSQL-only and has no counterpart directory in the Oracle
tree, so it is not part of an Oracle installation at all.

- `check-schema-version <service>` for a PostgreSQL-only service fails with
  `ERROR: Metadata file not found` and a non-zero status. It never reports a healthy schema.
- A service directory that **is** present in the Oracle tree but ships no
  `sql/<CURRENT_VERSION>-up.sql` is a packaging error and aborts the run. The PostgreSQL path
  prints "skipping table creation" and returns 0 for the same situation, which here would leave
  an empty schema behind a green job.
- A service that ships Oracle SQL but has no entry in the version map also aborts, rather than
  being skipped as unmanaged.
- An Oracle tree holding **no service directories at all** aborts. The service loop would
  otherwise run zero times and report "Completed ... for all eligible services" with status 0 —
  a green job over a database nothing has managed. `delete` is the exception: deleting nothing
  is a legitimate outcome, so it warns and returns 0, but says it deleted nothing rather than
  claiming a completed teardown.
- A service shipping **more than one `*-up.sql`**, or one not named
  `<CURRENT_VERSION>-up.sql`, aborts. See the numbering note below: an Oracle service ships
  exactly ONE file, its consolidated baseline, so a second file has no meaning the runner can
  act on — a lower-numbered one is a superseded baseline that should have been renamed away, a
  higher-numbered one is a step file, which this tree does not have — and nothing in a filename
  distinguishes the two. This is deliberately **not** relaxed to "nothing above
  `CURRENT_VERSION`": under that rule a greenfield install at 24 holding both `23-up.sql` and
  `24-up.sql` would pass and then apply only the step against an empty schema, `ALTER`ing
  tables that do not exist and committing each failure as it went. The next version ships by
  renaming the baseline, not by adding a file beside it.
- Only `ORA-00942` is read as "this schema is greenfield", and only after an explicit
  `ALL_TABLES` probe agrees the `SCHEMA_VERSION` table really is absent — Oracle raises the same
  number for a table the caller may not read. Any other failure to read the version (no
  listener, insufficient privileges, a rejected password, a table present but never stamped)
  aborts that service. Running the baseline over a live schema cannot be undone: Oracle commits
  every DDL statement as it executes.

#### Schema Numbering Differs Per Engine, by Design

The Oracle tree is a single consolidated baseline per service, not a replay chain: ONE
`*-up.sql` per service, numbered like the latest PostgreSQL version, that creates the whole
schema and stamps its final version in one step. There are no step `*-up.sql` files, and a
`*-down.sql` is added when a version is bumped (see
[Rollback on Oracle](#rollback-on-oracle); none ships yet).
An existing schema is moved forward only by applying that same file over it, on a run with
`RERUN_CURRENT_UPGRADE=true` — see [below](#upgrading-an-existing-schema-rerun_current_upgradetrue-re-applies-the-baseline).

> **An Oracle `N-up.sql` stamps schema version N, exactly like a PostgreSQL one — but it is a
> consolidated baseline, not an incremental step.** `oracle/.../tscutd/sql/26-up.sql` creates the
> whole schema and stamps 26 (and, being re-runnable, also brings a 25 schema to 26 when
> applied over it with `RERUN_CURRENT_UPGRADE=true`);
> `postgres/.../tscutd/sql/26-up.sql` moves an existing schema from 25 to 26. Same name, same
> number, different operation — so qualify the engine whenever you name a migration file.

The two engines therefore carry different numbers for the same release, and a mismatch between
`postgres/tibco-cp-base/version-map.yaml` and `oracle/tibco-cp-base/version-map.yaml` is expected
rather than a defect. Comparing the two directly will mislead you.

**Per-chart-version schema divergence is unsupported on Oracle.** `metadata.bash` holds one
`CURRENT_VERSION` and `check-schema-version` reads it without ever consulting the map, so an
image cannot carry one schema version for one chart version and a different one for the next.
A greenfield install refuses when the two disagree, rather than creating the schema at the map's
version and leaving the readiness gate waiting on the declared one. A real Oracle migration
bumps `metadata.bash` **and** the `version-map.yaml` entry together, and re-consolidates: the
baseline is renamed to the new version and the change folded into it, so one file still creates
everything from nothing. Applied over an existing schema with `RERUN_CURRENT_UPGRADE=true`,
that same re-runnable file is what upgrades the installed base.

#### A Missing Credential Secret Is Repaired, Not Skipped

The general note above — "if a user already exists, the script skips password generation" — does
**not** hold on the Oracle path. The credential secret is only ever written when the user is
created, so a run that created the user and then died before writing it would leave every later
run on the "already exists" branch: baseline applied, status 0, and a generated password that
nothing holds. Oracle keeps no recoverable plaintext, so that install is unrecoverable while
looking permanently healthy.

When the user exists, the runner therefore checks for `<service>-oracle-credential` and, on a
**confirmed** not-found, resets the password with `ALTER USER` and writes the secret. It never
rotates a secret that is present, because a running pod may have it mounted. If `kubectl` cannot
answer the question at all the run fails rather than continuing — this needs `get` on `secrets`
in `POD_NAMESPACE`, which is already in the RBAC list above. With `NO_KUBECTL_ACCESS=true` there
is no cluster to ask, so the runner warns that the secret could not be checked and continues.

##### Upgrading From a Runner That Wrote the `ORACLE_PASSWORD` Key

The secret NAME is unchanged — it has always been `<service>-oracle-credential`. What changed
is the KEY inside it: the runner shipped before this one stored the password under
`ORACLE_PASSWORD`, and it is now `DB_PASSWORD`, which is what the `tibco-cp-base` templates
mount on the Oracle arm. The environment VARIABLE the runner reads is still `ORACLE_PASSWORD`;
only the key in the Secret moved. Those two being different names is the trap this section
exists for.

No operator step is required. The credential repair above probes for the `DB_PASSWORD` key
rather than for the secret's name, so a secret carrying only the old `ORACLE_PASSWORD` counts
as unusable: the repair resets that schema user's password with `ALTER USER` and rewrites the
secret with `DB_PASSWORD`. Workloads that had the old secret mounted need the restart the
password reset implies anyway.

> That probe is the whole of the fix. A name-only check — which is what this function used to
> do — finds the old secret, reports it present, and skips the repair; the run then fails
> further on in `_oracle_resolve_service_password` with *secret ... carries no DB_PASSWORD
> key*, after the schema work has already succeeded. If you see that error, the secret predates
> this change: delete it and re-run, and the repair will rewrite it.

#### Upgrading an Existing Schema: `RERUN_CURRENT_UPGRADE=true` Re-applies the Baseline

Each Oracle service ships **one** SQL file, the consolidated baseline
`sql/<CURRENT_VERSION>-up.sql`; there are no step `*-up.sql` files. A fresh install
applies it. An existing schema is moved UP only when the run sets `RERUN_CURRENT_UPGRADE=true`,
and moved DOWN only by the rollback path (see [Rollback on Oracle](#rollback-on-oracle)).
What the runner does, by what `SCHEMA_VERSION` reads:

| Schema reads | No flag | `RERUN_CURRENT_UPGRADE=true` |
|---|---|---|
| no table | greenfield: apply the baseline once | same |
| below `CURRENT_VERSION` | refused: `cannot advance '<service>' from schema version X to Y`, with the hint `(Set RERUN_CURRENT_UPGRADE=true to apply the Y baseline anyway.)`; nothing applied | apply `<CURRENT_VERSION>-up.sql` over the existing schema |
| at `CURRENT_VERSION` | `No action needed` | re-apply the baseline over the schema (as the PostgreSQL runner re-runs its current script) |
| above `CURRENT_VERSION` | the chart-managed Job walks it down through `N-down.sql`, as the PostgreSQL path does; the manual `upgradeDbSchema` refuses — [Rollback on Oracle](#rollback-on-oracle) | same |

The flag path is generic: it is the same for every service and nothing is dropped first, so it
only works for a baseline **written to be re-runnable** (tscutd's `26-up.sql` is). A service whose
baseline is a plain `CREATE` stops at its first `CREATE` with `ORA-00955` and the Job fails there,
after Oracle has committed whatever ran before it — the runner logs that note before applying.

The re-apply runs as the schema user, like the greenfield apply, and is **strict**: a view or
trigger that compiles with errors fails the run (the greenfield path still only logs that
warning). The runner then reads `SCHEMA_VERSION` back and fails unless it equals the target. A
failure says truthfully what a retry will do: if the file did not reach its stamp the schema
still reads its old version, so a plain retry is refused again and a retry with
`RERUN_CURRENT_UPGRADE=true` applies the file again from the top; if the stamp already landed, a
plain retry does nothing and the message says to repair the object and run once with
`RERUN_CURRENT_UPGRADE=true`.

**What makes a baseline re-runnable** (and what the corpus invariants check for the baselines
listed as re-runnable in `migration-invariants.bats`): every `CREATE TABLE` / `INDEX` / `SEQUENCE`
inside a PL/SQL block that swallows `ORA-00955`; constraint and column additions guarded
(`ORA-02261`/`02264`, `ORA-01430`); every view, trigger and function `CREATE OR REPLACE`; every
seed a `MERGE ... WHEN NOT MATCHED` or an `INSERT ... WHERE NOT EXISTS`; a pre-stamp check that
recompiles the schema and refuses to stamp while any code object is `INVALID`; and a single-row
stamp keyed on `ID`, as the last statement before `COMMIT`:

```sql
DELETE FROM SCHEMA_VERSION WHERE ID <> 1;
MERGE INTO SCHEMA_VERSION T
USING (SELECT 1 AS ID, 26 AS VERSION FROM DUAL) S
   ON (T.ID = S.ID)
 WHEN MATCHED THEN UPDATE SET T.VERSION = S.VERSION
 WHEN NOT MATCHED THEN INSERT (ID, VERSION) VALUES (S.ID, S.VERSION);
COMMIT;
```

**The limit.** A re-apply **adds** what is missing and **replaces** views, triggers and
functions. It does not change a table, column, key or row that already exists. A change of that
kind — a column's type, length, nullability or default, a changed key, a data backfill — has to be
written into the baseline as an explicit, guarded in-place block that checks the current state
and does nothing once it has run. tscutd's `V3_RESOURCE_INSTANCES.CAPABILITY_ID` `VARCHAR2` ->
`CLOB IS JSON` conversion is the example: it drops the dependent views first (they are re-created
further down the file), switches the table's enabled triggers off and back on around the copy,
locks the table, re-copies every row, then drops and renames the column.

**Checklist for the next version (tscutd 27):**

1. Rename `oracle/tibco-cp-base/tscutd/sql/26-up.sql` to `27-up.sql` and fold the change into it.
   Keep exactly one `*-up.sql`; never add a step `*-up.sql` file. **Add
   `oracle/tibco-cp-base/tscutd/sql/27-down.sql`** — the script that takes the schema from 27 to 26
   and stamps 26 itself. Without it a rollback of the release that bumps to 27 skips that version
   with a warning (see [Rollback on Oracle](#rollback-on-oracle)). Keep every older `N-down.sql`
   too: a rollback across several versions walks all of them.
2. Write every new statement in the re-runnable shapes above, and any change to an existing
   column, key or row as an explicit, guarded in-place block.
3. Change the stamp's literal to 27, and add every view or trigger the change creates or replaces
   to the pre-stamp `INVALID` check.
4. Bump `CURRENT_VERSION` in `tscutd/scripts/metadata.bash` and `tscutd` in
   `oracle/tibco-cp-base/version-map.yaml` together.
5. Existing installs move to 27 only on a run with `RERUN_CURRENT_UPGRADE=true`.

### Directory Structure

The Oracle tree mirrors the PostgreSQL layout, with a version map at the chart-group root:

```
scripts/database/oracle/
└── tibco-cp-base/
    ├── version-map.yaml        # chart version -> schema version, per service
    ├── defaultidp/
    │   ├── scripts/
    │   │   └── metadata.bash   # DB_NAME, DB_USER, CURRENT_VERSION
    │   │                       #   (schema derived from DB_USER)
    │   └── sql/
    │       └── 2-up.sql        # consolidated baseline, named for the version it stamps;
    │                           #   stamps it itself, last
    ├── idm/
    │   └── ...                 # same shape; sql/10-up.sql
    ├── tscorch/
    │   └── ...                 # same shape; sql/1-up.sql
    ├── tscutd/
    │   └── ...                 # same shape; sql/23-up.sql
    ├── tasdataserver/
    │   └── ...                 # same shape; sql/7-up.sql
    └── tasdomainserver/
        └── ...                 # same shape; sql/3-up.sql
```

Each `metadata.bash` declares exactly two identifiers — `DB_NAME`, the service name the
applications connect through, and `DB_USER`, the account that owns every object the service
creates — plus `PREVIOUS_VERSION` and `CURRENT_VERSION`. **The schema is derived, never
declared.** In Oracle a schema *is* a user, and the baseline is applied while connected as
`DB_USER`, so a schema that could be declared independently would be written in one place and
read back from another. `ORACLE_SERVICE`, `ORACLE_USER`, `ORACLE_SCHEMA` and `DB_SCHEMA` are
retired: a `metadata.bash` declaring any of them aborts the run at the metadata gate, and a
corpus invariant rejects it in CI.

The services processed by an Oracle run are exactly the directories found under
`ORACLE_SCRIPTS_LOCATION`, minus anything named in `SKIP_SERVICES`. If that leaves nothing
because the tree holds no service directories, the run aborts rather than reporting success;
if it leaves nothing because `SKIP_SERVICES` excluded everything, the run says so and returns 0,
since that was asked for.

After applying a baseline the runner **reads `SCHEMA_VERSION` back** and fails unless it equals
the version resolved from the map. `sqlplus` exiting 0 is not evidence the file ran; the baseline
stamps that table last, so the stamped value is.

### The Version Map

`oracle/tibco-cp-base/version-map.yaml` maps a chart version to a schema version per service. It
uses the same format and the same pure-bash reader as its PostgreSQL counterpart: a top-level
`versions:` key, two-space-indented **quoted** chart versions, and four-space `<service>: <integer>`
bodies. The reader is `grep`/`sed`/`awk` over those literal shapes, so the indentation and the
quotes matter.

**Keep the map values in lockstep with `CURRENT_VERSION` in each service's `metadata.bash`.** The
runner sources `metadata.bash` and then re-exports `CURRENT_VERSION` from the resolved map entry,
so **the map value overrides what `metadata.bash` declares**. A map seeded lower than what the SQL
actually stamps does not start a fresh lineage — it makes the version stamped by the baseline
look newer than the target, and routes the very first Oracle install into a rollback, which is
refused. The resolved value also **names the baseline**: the runner applies
`sql/<resolved>-up.sql`, so a map entry with no matching file on disk aborts that service rather
than applying whatever else is there.

The map is keyed on `CHART_APP_VERSION`, which the schema-management job takes from the
**subchart's own** `appVersion` (`tp-cp-core`), not from the parent `tibco-cp-base` chart. Both
directions of drift fail, and on Oracle both of them fail hard:

| Drift | Behaviour |
|-------|-----------|
| Map key **behind** the appVersion | **Hard failure, both engines.** The target must be an exact top-level key, so a missing key aborts the job and blocks the install |
| A service whose only entry is **ahead** of the appVersion | **Hard failure on Oracle.** Resolution keeps only keys `<=` the target, so the lookup returns nothing. `postgres-helper.bash` logs "No version-map entry … skipping" and carries on; `oracle-helper.bash` treats a service directory that resolves no entry as an error, sets a non-zero exit code and **breaks the service loop** — so the Job fails, and every service after that one is never processed at all |

**Ahead is not the harmless direction on Oracle, and it is not silent.** Every service that
ships an Oracle tree needs an entry at or before `tp-cp-core`'s `appVersion`. `tscorch` is the
proof: it shipped a complete Oracle tree mapped only at `1.21.0`, ahead of the current
`1.20.0`, and was unreachable. Listing a key ahead is still worth doing, so the map stays valid
when the appVersion advances — but only as an **addition** to the entry at or before it, never
as a replacement.

The corpus invariant *"every service that ships a baseline resolves a reachable version-map
target"* in `scripts/database/tests/migration-invariants.bats` now enforces exactly that, and
asserts the resolved value equals the service's declared `CURRENT_VERSION` as well — the map
overrides `metadata.bash`, so a wrong value is not a documentation defect, it is the version
the Job migrates to.

### Environment Variables

Oracle-specific variables. `POD_NAMESPACE`, `NO_KUBECTL_ACCESS`, `SKIP_SERVICES` and
`DELETE_DB_ON_UNINSTALL` keep the meanings documented above for PostgreSQL.

The **Set by** column says where the value comes from in each of the two flows: the
`db_type: oracle` arm of the `tp-cp-core` schema-management Job, or your own shell in the
manual flow. Everything the Job does not set, you set.

| Variable | Default | Set by | Description |
|----------|---------|--------|-------------|
| `ORACLE_HOST` | unset (required) | Job (ConfigMap `DBHost`) / you | Listener hostname |
| `ORACLE_PORT` | unset (required) | Job (ConfigMap `DBPort`) / you | Listener port |
| `MASTER_ORACLE_USER` | unset (required) | Job (`db_secret_name` key `USERNAME`) / you | Administrative account. `${VOLUME_LOCATION}/secret-volume/USERNAME` takes precedence over the environment when that file exists |
| `MASTER_ORACLE_PASSWORD` | unset (required) | Job (`db_secret_name` key `PASSWORD`) / you | Administrative password. `${VOLUME_LOCATION}/secret-volume/PASSWORD` takes precedence over the environment when that file exists |
| `MASTER_ORACLE_SERVICE` | the service's own `DB_NAME` | Job (ConfigMap `DBName`) / optional | Service name / PDB for **every** connection the runner makes, administrative or not: the schema user is created through the administrative connection, so that is the one database it is certain to exist in. The Job always sets it, from `global.external.db_name`, which on an Oracle installation must carry a service name rather than a database name — and `global.external.db_name` ships empty, so on Oracle you must set it. The fallback, `DB_NAME` from `metadata.bash`, is the per-service alias the applications connect through, which the schema-management Job now creates as a real service alias on the `manage` path but which does not exist before the Job's first run, in a replica region, or under `oracle_service_alias_mode: off` |
| `ORACLE_PASSWORD` | unset | you | The schema user's own password. Used by `check-schema-version`, and by the schema paths when this run did not itself create the user and the credential secret cannot be read back — which is every re-run under `NO_KUBECTL_ACCESS=true`. One value, so a multi-service re-run in that mode needs one invocation per service. This input keeps its engine-named spelling, as `ORACLE_HOST` and `ORACLE_PORT` do. It is not the same string as the Secret key: the runner writes `<service>-database-credential` with the engine-neutral key `DB_PASSWORD`, because that one is read by consumers and must not carry an engine name |
| `ORACLE_SERVICE_ALIAS_MODE` | `manage` | Job (`global.external.oracle_service_alias_mode`, emitted only when explicitly set) / optional | How the runner treats the per-service Oracle service aliases: `manage` probes, creates and starts them; `verify` issues no service DDL and fails unless the alias is already defined and running; `off` skips them entirely. Anything else fails. See [Oracle service aliases](#oracle-service-aliases) |
| `ORACLE_DROP_USER_ATTEMPTS` | `12` | optional | `delete` only: how many times `DROP USER … CASCADE` is tried while Oracle answers `ORA-01940` (the user still has a connected session). See [Delete on Oracle: connected sessions](#delete-on-oracle-connected-sessions) |
| `ORACLE_DROP_USER_RETRY_INTERVAL` | `5` | optional | `delete` only: seconds between those attempts |
| `ORACLE_SCRIPTS_LOCATION` | `${VOLUME_LOCATION}/oracle/tibco-cp-base` | Job (`/opt/tibco/tsc/scripts/oracle/tibco-cp-base`) / you | Path to the Oracle SQL tree |
| `DB_PREFIX` | unset (required) | Job (`controlPlaneInstanceId` + `_`) / you | Prefix for every schema object name |

The Job derives all of these from values that are already engine-neutral: the ConfigMap keys are
`DBHost` / `DBPort` / `DBName` and the Secret keys are `USERNAME` / `PASSWORD`, the same five
sources the PostgreSQL arm reads as `PGHOST`, `PGPORT`, `MASTER_PGUSER`, `MASTER_PGPASSWORD` and
`MASTER_PGDATABASE`. Only the names change, because each helper shells out to its own client and
those clients read their own native spelling. The Job emits exactly one set — the Oracle arm
carries no `PG*` variable at all.

Note that the Oracle runner does not read `PSQL_SCRIPTS_LOCATION`; `ORACLE_SCRIPTS_LOCATION` is
the equivalent, and it must be set explicitly whenever the Oracle tree is not directly beneath
`VOLUME_LOCATION`. The fallback is deliberately absent rather than an oversight: on an Oracle
installation `PSQL_SCRIPTS_LOCATION` would point at the PostgreSQL tree, so honouring it would
resolve the version map from the wrong corpus.

### Oracle service aliases

Oracle has no "database" in the PostgreSQL sense. The name the applications connect through —
the last segment of `oracle://user:password@host:port/<name>` — is a **service name**, and the
Control Plane charts give each service its own: `<instanceId>_tscorchdb`,
`<instanceId>_tscutdb`, `<instanceId>_defaultidpdb`. Those are not PDB names. The
schema-management Job creates each one as a real service alias against the PDB, with
`DBMS_SERVICE.CREATE_SERVICE` followed by `START_SERVICE`, once the schema user for that
service exists and before its baseline is applied. It is idempotent: the Job probes
`ALL_SERVICES` and `V$ACTIVE_SERVICES` first and issues no service DDL when the alias is
already running, and it reads the state back afterwards rather than trusting that
`START_SERVICE` returning without an error means the listener now answers for the name.

**This runner still does not connect through the alias.** Every connection it makes goes to
`MASTER_ORACLE_SERVICE` (`global.external.db_name`, the PDB). The alias is created *by* a
connection, so the first install cannot depend on it.

`delete` stops and drops each alias it manages, on the `manage` path only.

#### The alias does not survive a database restart

Oracle keeps a service's **definition** in the data dictionary across a restart, but it does
not **start** it: `NONE` is the default for a PDB's `services` clause, and a PDB's default
service is the only one started when the PDB opens. `ALTER PLUGGABLE DATABASE … SAVE STATE`
does not help — `DBA_PDB_SAVED_STATES` records the open mode and has no service column.

So after a database restart, a container restart or a PDB bounce, every alias comes back
**defined but stopped**, and anything connecting through it gets `ORA-12514` — which, once the
applications reach the point of connecting at all, means them.

**The in-cluster `oracledb` chart handles the container-restart case.** On every start of the
database container, once the database is open, the image runs a SQL script the chart
mounts (`tibco-start-services.sql`, as SYSDBA): in the chart's PDB it starts every service in
`DBA_SERVICES` that has a network name, is not `SYS$…`, and is not in `V$ACTIVE_SERVICES`. Each
service is started on its own, so one that fails is logged in the container output and the rest
still start; the container start is never failed by it. It is on by default and is switched off
with `oracledb.serviceAutoStart.enabled: false`. What it does **not** cover:

- **An external Oracle database.** The script is part of the in-cluster chart only.
- **A database or PDB restarted inside a running container** — `SHUTDOWN` then `STARTUP`, or
  `ALTER PLUGGABLE DATABASE … CLOSE` then `OPEN`. The script runs only when the container
  starts, not when the database or the PDB opens.

On 19c there is also a short window at container start: the pod reports Ready once the image's
`checkDBStatus.sh` passes, which can be just before the script has started the services. A
Control Plane pod that connects in that window gets `ORA-12514`, fails one or two init attempts,
and recovers on retry. On 23ai the image's `healthcheck.sh` fails until its startup scripts have
finished, so there is no such window.

For the cases not covered, there are three ways to deal with it, in order of preference:

1. **Have the DBA open the PDB with the services.** Zero extra privilege for the Control
   Plane, and it is the mechanism Oracle intends:
   ```sql
   ALTER PLUGGABLE DATABASE <pdb> OPEN SERVICES = ALL;
   ```
   `SERVICES = ALL EXCEPT (…)` if they want to be selective. **This is the recommended
   production answer.**
2. **Re-run the schema-management Job.** It probes every alias on every run and restarts any
   it finds stopped, saying so in the log as it does. Adequate for a development instance; it
   is not an automatic recovery, because nothing re-runs the Job when the database restarts.
3. **Start them by hand,** connected to the PDB as an account holding `ALTER SYSTEM` and a
   **direct** grant of `EXECUTE ON SYS.DBMS_SERVICE`:
   ```sql
   BEGIN DBMS_SERVICE.START_SERVICE('<instanceId>_tscorchdb'); END;
   /
   ```

An in-database fix that would also cover external databases and PDB bounces — one
`AFTER STARTUP ON PLUGGABLE DATABASE` trigger per Control Plane that starts every alias carrying
the instance prefix — is deliberately **not** in this release. It requires the
`ADMINISTER DATABASE TRIGGER` privilege.

#### If a DBA will not grant the privileges

Set `global.external.oracle_service_alias_mode`, which the Job projects as
`ORACLE_SERVICE_ALIAS_MODE`:

| Mode | Runner behaviour | What the DBA must do | Privileges the Control Plane needs |
|---|---|---|---|
| `manage` (default) | probe → create → start → read back | nothing | `ALTER SYSTEM`; **direct** `EXECUTE ON SYS.DBMS_SERVICE`; `SELECT` on `ALL_SERVICES` and `V$ACTIVE_SERVICES` |
| `verify` | probe only; **fails** unless the alias is defined and running; issues no service DDL | per service, per PDB: `CREATE_SERVICE` + `START_SERVICE`, plus one of the three restart options above | `CREATE SESSION`; `SELECT` on `ALL_SERVICES` and `V$ACTIVE_SERVICES` |
| `off` | skips entirely | owns the alias lifecycle | none |

**Use `verify` on any database managed by Oracle Restart or Clusterware.** Oracle's
`DBMS_SERVICE` documentation states that the package must not be used on such a database at
all; the DBA adds the service with `srvctl add service -db <cdb> -service <alias> -pdb <pdb>`.

`verify` and `off` are also what let a **replica region** install at all. The
schema-management Job does not run in a replica region, so it can never create the aliases
there, while the application pods are still handed `//host:port/<service>` names to connect
through — so `global.external.db_type: oracle` with `global.tibco.is_replica_region: true`
fails the render unless the mode says a database administrator owns the aliases.

To diagnose by hand, connected to the PDB:
```sql
SELECT NAME, NETWORK_NAME, PDB FROM ALL_SERVICES      WHERE UPPER(NAME) = UPPER('<alias>');
SELECT NAME                    FROM V$ACTIVE_SERVICES WHERE UPPER(NAME) = UPPER('<alias>');
```
A row in the first and none in the second is the post-restart state.

**`tnsnames.ora` is not an option.** `oracle-helper.bash` builds a pure EZCONNECT string and no
chart mounts a `TNS_ADMIN` volume — and a client-side alias could not make an unstarted
server-side service answer anyway.

### Command Reference

| Command | Description |
|---------|-------------|
| `manageDbSchema <chart-version>` | Chart-managed: create or advance every Oracle schema to the version mapped for the given chart version, and create and start each service alias |
| `upgradeDbSchema <chart-version>` | Manual forward-only equivalent, for `manageDbSchema=false` installations |
| `rollbackDbSchema <chart-version>` | Walk a schema back down through its `N-down.sql` scripts, for `manageDbSchema=false` installations; only ever moves a schema down — [Rollback on Oracle](#rollback-on-oracle) |
| `delete` | Drop every Oracle schema user, its objects and its secret, and — on the `manage` path — stop and delete its service alias (requires `DELETE_DB_ON_UNINSTALL=true`) |
| `check-schema-version <service>` | Check whether a schema matches the version its image expects |

Unlike the PostgreSQL path, there is no no-argument `upgrade` verb: the Oracle tree has shipped a
version map since its first release, so a target chart version is always required.

#### Delete on Oracle: connected sessions

`DROP USER … CASCADE` fails with `ORA-01940` while any session is still logged on as that user, and
the chart's post-delete hook can start while a pod is still inside its termination grace period.
So `delete` does what the PostgreSQL path does with `pg_terminate_backend`, per schema user:

1. `ALTER USER <user> ACCOUNT LOCK`, so a connection pool cannot log a fresh session back on;
2. ends every session in `V$SESSION` for that user with `ALTER SYSTEM KILL SESSION '<sid>,<serial#>' IMMEDIATE`
   (`ORA-00030` / `ORA-00031` — the session is already ending — are not errors);
3. `DROP USER … CASCADE`, retried up to `ORACLE_DROP_USER_ATTEMPTS` times, `ORACLE_DROP_USER_RETRY_INTERVAL`
   seconds apart, while the answer is `ORA-01940`. Any other error fails at once, as before. A drop that
   still fails after the last attempt unlocks the account again, so nothing is left half-done.

Step 2 needs two privileges on the administrative account beyond `CREATE USER` / `DROP USER` /
`ALTER USER`:

```sql
GRANT SELECT ON SYS.V_$SESSION TO <admin>;   -- or SELECT_CATALOG_ROLE / SELECT ANY DICTIONARY
GRANT ALTER SYSTEM TO <admin>;
```

`ALTER SYSTEM` is already required by the `manage` alias mode (see the table under
[If a DBA will not grant the privileges](#if-a-dba-will-not-grant-the-privileges)). Without them, `delete`
logs a warning naming the missing grants and falls back to step 3 alone: the drop then succeeds once
the sessions close on their own within the retry window, and fails with the same `ORA-01940` as
before if they do not. It never fails where it would have succeeded without this step.

### Tests

| Location | Covers |
|----------|--------|
| `dev/tests/oracle-helper.bats` | Unit specification for the runner: the psql guard, the rollback walk and its refusals, fail-loud behaviour on a missing SQL tree, version-map resolution, the metadata contract and its retired-identifier gate, the service-alias modes, the upgrade of an existing schema by re-applying its baseline (refused without `RERUN_CURRENT_UPGRADE=true`, applied over the schema with it whether behind or at the target, strict compile check, truthful retry messages), and the usage/exit-code contract |
| `scripts/database/tests/` | Corpus invariants over both SQL trees — `CURRENT_VERSION` against the files on disk, version-map keys against each chart's appVersion, version-map body syntax, reachability of every baseline's map target and equality with its declared version, the Oracle `metadata.bash` contract, the Oracle baseline stamp/identity rules, the re-run safety of every Oracle baseline listed as re-runnable in the test file (single-row stamp, guarded DDL and seeds, pre-stamp INVALID check, forward-only), and the pairing of each Oracle `DB_NAME` with the name the charts give the applications |

The corpus invariants are engine-aware: they apply the `N-up.sql` stamping rule only to the
PostgreSQL tree. Not because the numbering differs — it no longer does — but because the rule's
matcher looks for `UPDATE SCHEMA_VERSION SET VERSION = N`, and every Oracle baseline stamps with
a `MERGE`. Widening that arm to the Oracle root would go red on a corpus that is entirely
correct. The Oracle stamp is asserted separately, with a `MERGE`-aware matcher.

