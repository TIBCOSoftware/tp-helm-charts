<!--
 Copyright (c) 2023-2026. Cloud Software Group, Inc.
 This file is subject to the license terms contained
 in the license file that is distributed with this file.
-->

**REMEMBER to update the metadata.bash when adding a new n-up.sql file — and
name the file for the version it stamps**

## Oracle PEngine schema (pengine)

`7-up.sql` is a **consolidated CREATE**, not the seventh step of a migration
chain. It builds the pengine schema in the state the Postgres side reaches
after applying `../../../../postgres/tibco-cp-base/pengine/sql/1-up.sql …
6-up.sql`, **plus** the Oracle-only ordered policy log (see
[the policy-log tables](#the-policy-log-tables-version-7)), and stamps the
schema version at 7. The runner has no upgrade chain, so there is nothing to
migrate through — an install already stamped 6 needs the
[upgrade runbook](#upgrading-an-install-stamped-6-to-7).

**Version 7 replaced version 6 (PCP-26753, 2026-10).** It adds two tables,
`PENGINE_POLICY_HEAD` and `PENGINE_POLICY_LOG`, and one index; `"casbin_rule"`
and `SCHEMA_VERSION` are unchanged. Postgres never gets the policy-log tables (it
keeps LISTEN/NOTIFY). **Postgres pengine is at 7 as well, for a different change:**
its `7-up.sql` is a data-only `CASBIN_RULE` migration (`'ct-allow-wildcard':true` on
the `PLATFORM_OPS` / `DEV_OPS` policy rows, and BW6 `g2` grants rewritten to the
`|allentities` entity grammar). The Oracle `7-up.sql` carries those same updates just
before the stamp, so "pengine 7" names the same stored policy on both engines and the
two version maps agree.

**Version 6 re-consolidated version 5 (PCP-22530, 2026-10-05).** The only change
is the `"casbin_rule"` column widths, narrowed so the index the casbin
xorm-adapter builds over them fits Oracle 19c's index key limit — see
[the key budget](#the-key-budget). The Oracle runner has no upgrade chain, so a
database already stamped 5 fails the schema Job with "cannot advance … from
schema version 5 to 6"; an existing Oracle install must have its pengine schema
user dropped before it is redeployed. The file's own header repeats only the
handful of rules you can break by editing it; the reasoning behind each of them
is here — read this before changing a column type.

**The filename is derived from the target version, not counted from one.** The
runner resolves `CURRENT_VERSION` first and then applies
`sql/<resolved>-up.sql` (`_oracle_require_service_sql_tree`,
`../../../../oracle-helper.bash:1407`), so a file named anything else is never
opened, and a `*-up.sql` that is *not* the resolved baseline is rejected
outright — a second file is refused rather than applied in sequence. The runner
applies exactly one baseline per service.

From here the next Oracle schema change ships as `8-up.sql`, stamps 8, and
**replaces** this file rather than joining it. **Do not edit `7-up.sql` to add a
column** — it is the greenfield baseline, and editing it would diverge from
every database already created from it. Re-consolidating like that needs no
runner change, but every install already stamped at the old number needs the
upgrade runbook below. No `n-down.sql` ships: the runner refuses every downgrade.

Four things must always agree, because the map value overrides `metadata.bash`,
the runner derives the baseline's filename from the resolved value, and it reads
`SCHEMA_VERSION` back to confirm what the file stamped:

| Where | Value |
| --- | --- |
| `../../version-map.yaml`, **every** chart-version block (today only `1.23.0`) | `pengine: 7` |
| `../scripts/metadata.bash` | `CURRENT_VERSION=7` |
| the baseline's own filename | `7-up.sql` |
| the `MERGE` at the end of `7-up.sql` | `7` |

A service directory that resolves no map entry aborts the schema Job for
**every** Oracle service — not just its own. That direction is now caught
before merge by invariant 9 in `scripts/database/tests/migration-invariants.bats`
("every service that ships a baseline resolves a reachable version-map target"),
which runs the runner's own resolver over each discovered service.

Requires Oracle **12.2 or later** — `SCHEMA_VERSION_UNIQUE_CONSTRAINT` is 32
characters, and identifiers longer than 30 bytes need `COMPATIBLE >= 12.2`. Run
with SQL\*Plus or SQLcl; the file uses `/` to terminate PL/SQL blocks.

### What makes pengine different

Four tables, and only one has a Postgres counterpart. The two policy-log tables
are covered in [their own section](#the-policy-log-tables-version-7). `SCHEMA_VERSION` is the
corpus-standard version table. `"casbin_rule"` is the policy store, which the
Postgres baseline does **not** create because the casbin pg-adapter creates a
usable one; on Oracle the xorm adapter would create it as `VARCHAR2(100) NOT
NULL`, which holds neither the shipped policy (`ORA-12899`) nor the empty
strings casbin writes into unused `v`-columns, which Oracle stores as NULL
(`ORA-01400`). So the chart owns it, or pengine does not start.

Four rules about `"casbin_rule"` are **not** stylistic and must survive every
future edit (the file header repeats them): the identifiers stay **quoted
lower-case**, or
every runtime query fails `ORA-00942`; there is **no index, primary key or
unique constraint** in the DDL, ever, because xorm reconciles indexes on every
pod start; the column widths are **one index key** (below); and the
block is a **byte-identical copy** of
`resources/oracle/001-casbin_rule-up.sql` in `tp-cp-pengine`, comment header
included (md5 `3d96253ee521067a7b045ab2542a8a70`, the reference shape as of
2026-10-05).

**Byte identity is checked, from version 7.** `7-up.sql` embeds both reference
files — `001-casbin_rule-up.sql` and `002-policy-log-up.sql` (md5
`bbfec8362f65e17e9ef90258a46bab58`) — verbatim between
`-- >>>>> BEGIN VERBATIM …` / `-- <<<<< END VERBATIM …` marker lines, and lists
each md5 on a `VERBATIM-MD5 <file> <md5>` header line. The invariant "every
Oracle verbatim block matches the md5 in its baseline header" in
`scripts/database/tests/migration-invariants.bats` extracts each block and
compares it, so a one-sided edit of the copy reds this repository's CI.
`tp-cp-pengine` pins the same two md5s (`dbutil/oracle_ddl_test.go`) plus the key
budget and BYTE semantics. Nothing compares the two repositories directly:
change the reference file, the copy, the header line and the pengine pin in the
same pair of pull requests, and record `md5sum resources/oracle/00{1,2}*.sql` in
both PR bodies.

### The key budget

The DDL creates no index, but the casbin xorm-adapter does, on every pod start.
Since adapter v3.5.0 every field is tagged `index(IF NOT EXISTS)`, and xorm reads
the parenthesised text as an index **name** — so the seven columns share one name
and become **one composite index** over `ptype, v0 … v5` (`IDX_casbin_rule_EXISTS`).
Its key is the sum of the seven declared widths. On an 8K block Oracle caps an
index key at 6398 bytes and **19c enforces it**: at version 5 (`ptype` 100,
`v0`…`v5` 2000 = ~12,100 bytes) the pengine pod failed with `ORA-01450: maximum
key length (6398) exceeded` and never became ready. 23ai/26ai do not enforce the
limit — they accepted a 32,767-byte key in a direct probe — which is why every
earlier 26ai run was clean.

| Column | Holds | Longest shipped | Width |
| --- | --- | --- | --- |
| `ptype` | `p` / `g` / `g2` | 2 | 16 BYTE |
| `v0` | subject — may embed an LDAP group DN | 27 | 1500 BYTE |
| `v1` | role / appliesTo | 12 | 256 BYTE |
| `v2` | resource, e.g. `dp\|ns\|nsId\|instanceId` | 16 | 1000 BYTE |
| `v3` | action | 19 | 256 BYTE |
| `v4` | description | 21 | 512 BYTE |
| `v5` | role metadata JSON | 447 | 2500 BYTE |
| **Sum** | | | **6040** — ~330 bytes under the cap after per-key overhead |

Every width is **explicitly BYTE**: under `NLS_LENGTH_SEMANTICS=CHAR` an AL32UTF8
database sizes a bare `VARCHAR2(n)` at up to 4 bytes per character, which would
quadruple the key. A value wider than its column fails with `ORA-12899` when it
is written; that is the cost of fitting the key, and widening any column means
narrowing another.

**The block order is load-bearing.** `"casbin_rule"` is created first, then the
policy-log tables, index and `PENGINE_POLICY_HEAD` seed `MERGE` (the verbatim
`002` block), then `SCHEMA_VERSION`, and the `MERGE` + `COMMIT` that stamps the
version comes last (that `COMMIT` also commits the head seed row). Oracle auto-commits DDL,
and the runner decides greenfield-versus-upgrade from whether the `SCHEMA_VERSION` **table** exists, so
a partial run that left it present-but-unstamped would make `upgradeDBSchema`
abort rather than retry — breaking the service loop for `defaultidp`, `idm` and
`tscutd` too. With this order a failure leaves at most `"casbin_rule"` and the
policy-log objects behind, which the next run's `ORA-00955` swallows and the
idempotent head `MERGE` accept, so the retry completes.

**The `CASBIN_RULE` data updates of Postgres 1..6 were not ported** (the file header
says so too). The baseline creates the schema from nothing, where the table is empty,
and pengine deletes and re-seeds every `p` row from the mounted `policy.csv` on each pod
start anyway. **The Postgres 7 data updates are the exception, and are carried**: they
also rewrite `g2` grants, which a re-seed never touches. On a fresh schema they update
nothing; re-applied over a live schema with `RERUN_CURRENT_UPGRADE=true` (every statement
in the file is guarded or idempotent) they rewrite the stored rows as the Postgres
migration does, and skip rows that already carry the change.

### The policy-log tables (version 7)

Oracle has no `LISTEN/NOTIFY`, so on Oracle PEngine replicas learn about each
other's policy writes from an **ordered log** (PCP-26753). Postgres keeps
`LISTEN/NOTIFY` and has none of these objects.

| Object | Purpose |
| --- | --- |
| `PENGINE_POLICY_HEAD` | Exactly one row (`ID = 1`, seeded by the `MERGE` in the `002` block, never deleted). `LAST_SEQ` / `LAST_EVENT_ID` / `LAST_TXN_ID` are the newest log position; `SEED_*` record which `policy.csv` was last seeded, so replicas of different versions converge. |
| `PENGINE_POLICY_LOG` | One row per change batch, numbered `SEQ` gap-free in commit order. `PAYLOAD` is the rule batch as JSON text in a plain `CLOB`. |
| `PENGINE_POLICY_LOG_CRT_IX` | Index on `CREATED_AT`, for age-based retention. |

Every policy write runs in **one transaction** that locks the head row
(`SELECT … FOR UPDATE`), changes `"casbin_rule"`, appends log rows numbered
`LAST_SEQ+1…`, and advances the head; each replica applies the log strictly in
`SEQ` order. Identifiers are unquoted (stored upper case) and ≤ 30 bytes; only
PEngine's own SQL touches these tables.

**`PAYLOAD` deliberately has no `IS JSON` check.** With one, 23ai describes the
column as JSON and the pure-Go driver PEngine uses (go-ora) silently truncates
every value it reads back to 32768 characters. A log row carries up to ~200 KB
of rules, so it would be corrupted with no error anywhere. PEngine validates the
payload when it decodes it. Do not add `IS JSON`, and do not switch to the native
`JSON` type (21c+, not 19c-safe).

### Upgrading an install stamped 6 to 7

The runner has no upgrade chain: a database stamped 6 fails the schema Job with
"cannot advance … from schema version 6 to 7". Do this **once** per install,
before (or as part of) the `helm upgrade` that brings the version-7 chart. The
default path re-creates the pengine schema:

1. **Scale PEngine to 0** (`kubectl scale deploy tp-cp-pengine --replicas=0`).
   The HPA stops acting at 0 replicas, so it will not scale it back up.
2. **Confirm no sessions** remain for the schema user:
   `SELECT COUNT(*) FROM v$session WHERE username = UPPER('<prefix>pengineuser');`
   must return 0 (the prefix is `controlPlaneInstanceId` + `_`); otherwise
   `DROP USER` fails with `ORA-01940`.
3. **Drop the schema user** as a DBA: `DROP USER <prefix>pengineuser CASCADE;`
4. **`helm upgrade`** to the version-7 chart. The schema Job re-creates the user
   and applies `7-up.sql` from scratch.
5. **Explicitly scale PEngine back to ≥ 1** — the Deployment declares no
   `replicas` (`replicaCount` is commented out in the pengine values), so
   `helm upgrade` does not rescale it and the HPA does not either.

**Plan the outage as the whole runbook, not as the 180 s probe.** PEngine
serves nothing from step 1 until the first new pod is `Ready`, so the outage is
the sum of: the session check and `DROP USER` (manual, DBA-paced); the
`helm upgrade`, whose schema Job migrates **every** Oracle service in order
before pengine's stamp exists; then, after step 5, the pod's start. On that last
leg the `check-sql-schema-version` init container passes on its first read once
the stamp is there, and the application then has up to the startupProbe budget
(`failureThreshold: 180` × `periodSeconds: 1` = **≤ 180 s per pod**; pods scaled
up together start in parallel). Every permission check made through PEngine
fails for the whole window, so schedule it as a maintenance window.

> **Data loss.** Dropping the user drops `"casbin_rule"`. PEngine re-seeds the
> `p` rows and the default `g` rows from `policy.csv`, but **every user/group
> role assignment (`g` / `g2`) made since install is lost** and has to be
> re-granted.

**No-data-loss alternative (manual, additive).** Instead of steps 3–4: with
PEngine at 0, connect to the PDB (`global.external.db_name`) **as the schema
user** (`<prefix>pengineuser`; its password is key `DB_PASSWORD` of Secret
`pengine-oracle-credential` in the Control Plane namespace) and run the
`002` block of `7-up.sql` verbatim (everything between the `002` `BEGIN
VERBATIM` / `END VERBATIM` markers), then stamp the version and commit — all in
**one SQL\*Plus session that starts with the error-exit directives**, exactly as
the baseline does. SQL\*Plus carries on after an error by default, so without
them a failed `CREATE` or head-row `MERGE` would still be followed by the stamp,
leaving a schema that reads 7 without the tables version 7 needs:

```sql
WHENEVER SQLERROR EXIT FAILURE ROLLBACK
WHENEVER OSERROR EXIT FAILURE ROLLBACK
-- paste the 002 block of 7-up.sql here, then:
MERGE INTO SCHEMA_VERSION T
USING (SELECT 1 AS ID, 7 AS VERSION FROM DUAL) S
   ON (T.ID = S.ID)
 WHEN MATCHED THEN UPDATE SET T.VERSION = S.VERSION
 WHEN NOT MATCHED THEN INSERT (ID, VERSION) VALUES (S.ID, S.VERSION);
COMMIT;
```

Then `helm upgrade` (the Job finds the schema already at 7) and scale back to
≥ 1. `"casbin_rule"` and all its assignments survive.

### Rolling back from 7

`helm rollback` alone **hangs**: the old chart's schema Job and PEngine
init container expect 6 and the database says 7, which the runner refuses as a
downgrade. There are two ways back; prefer the first.

> **Run exactly one PEngine replica while on version 6.** The version-6 image
> has no cross-replica policy notification on Oracle: a grant or revoke made on
> one pod stays invisible to the others until they restart, so a revoked
> permission keeps being allowed. This is the defect version 7 fixes, and rolling
> back brings it back. The chart always renders the PEngine
> HorizontalPodAutoscaler with `maxReplicas` = `replicaCount` + 5 and offers no
> value to cap it, so after the rollback cap it by hand, e.g.
> `kubectl -n <cp-namespace> patch hpa tp-cp-pengine -p '{"spec":{"minReplicas":1,"maxReplicas":1}}'`,
> and check `kubectl -n <cp-namespace> get pods -l app.kubernetes.io/name=tp-cp-pengine`
> shows one pod. Any later `helm upgrade` re-renders the HPA, so repeat this after
> every upgrade until you are back on version 7. If more than one pod ran on
> version 6 at any point, restart them all once a single replica remains.

**No-data-loss rollback (manual).** Version 7 differs from version 6 only by
the two policy-log tables, their constraints and the `CREATED_AT` index; `"casbin_rule"` and
`SCHEMA_VERSION` are identical. Removing those tables and re-stamping 6 by hand
therefore leaves exactly the schema `6-up.sql` created, with every assignment
still in `"casbin_rule"`:

1. **Scale PEngine to 0** and confirm no sessions, as in steps 1–2 above. A
   version-7 pod still running would lose the tables it polls under it.
2. Connect to the PDB **as the schema user** (password as above) and run:

   ```sql
   -- Stop at the first error: otherwise a failed DROP is still followed by the
   -- 6 stamp, and a later re-upgrade pairs a surviving table with a new one.
   WHENEVER SQLERROR EXIT FAILURE ROLLBACK
   WHENEVER OSERROR EXIT FAILURE ROLLBACK
   DROP TABLE PENGINE_POLICY_LOG PURGE;   -- with its PK and PENGINE_POLICY_LOG_CRT_IX
   DROP TABLE PENGINE_POLICY_HEAD PURGE;  -- with its PK and both CHECK constraints
   UPDATE SCHEMA_VERSION SET VERSION = 6 WHERE ID = 1;
   COMMIT;
   ```

3. **Deploy the old chart** (`helm rollback`, or `helm upgrade` to it). Its
   schema Job finds pengine already at 6 ("No action needed") and its init
   container's check passes.
4. **Explicitly scale PEngine back to ≥ 1.**

Why this is safe against the version-6 image (core-pengine 2233, the
`wip/PCP-22530` line): that code contains no reference to either policy-log
table — `git grep -i 'policy_head\|policy_log'` over it returns nothing — and
its xorm adapter syncs only `"casbin_rule"`, so it neither needs the tables nor
notices their absence. It reads the same `p`/`g`/`g2` rows version 7 wrote, and
re-seeds `p` rows from its own `policy.csv` on start as it always did. The
runner and every init container decide only on `SCHEMA_VERSION`, which now
reads 6. Dropping the tables, rather than leaving them behind under a 6 stamp,
keeps the database in a shape the runner actually produces, and makes a later
**re-upgrade** the same additive path as above (run the `002` block, `MERGE`
the stamp to 7): the new head row starts empty, and version 7 seeds and
snapshots `"casbin_rule"` at start, so writes made by version-6 pods are picked
up.

**Destructive rollback.** Scale PEngine to 0, confirm no sessions, `DROP USER
<prefix>pengineuser CASCADE` (same data-loss warning as above: every `g`/`g2`
assignment is lost), then deploy the old chart (whose Job re-creates the schema
at 6) and scale back to ≥ 1. Use it only if the schema is in a state the manual
path cannot repair.

Either way the outage spans the whole procedure, from the scale-to-0 to the
first `Ready` pod, as for the upgrade.

### Operational notes

- **Out-of-band DML on `"casbin_rule"`** (any write not made through PEngine)
  bypasses the policy log, so other replicas never see it. Follow it with a
  rolling restart of PEngine.
- **Prerequisites on the database:** Dead Connection Detection
  (`SQLNET.EXPIRE_TIME=1` on the server) and, where the DBA allows, a Resource
  Manager `MAX_IDLE_BLOCKER_TIME` directive for the pengine user, so a
  partitioned or frozen pod cannot hold the head-row lock and stall every policy
  write.
- **Forgetting the runbook** fails pengine 6 → 7 in the schema Job, and the
  runner then **stops its service loop**: the services after pengine
  (`tasdataserver`, `tasdomainserver`, `tscorch`, `tscutd`) are not migrated in
  that run either. Old PEngine pods keep serving (the rolling update has
  `maxSurge: 1` and waits on the new pod); the `check-sql-schema-version
  pengine` init container holds the new pod in `Init` — it reads 6, expects 7,
  retries 60 × 3 s and fails, and the kubelet restarts it. **Recovery is to do
  the runbook and then run `helm upgrade` again**: the schema Job's name carries
  a random suffix, so every upgrade creates a fresh Job, which then migrates
  pengine and every service after it.
- **`SKIP_SERVICES` is not reachable from the chart.** The schema-management Job
  (`charts/tibco-cp-base/charts/tp-cp-core/templates/jobs.yaml`) sets no
  `SKIP_SERVICES` and has no extra-env value to pass one through, and no chart
  sets it anywhere. It is honoured only when you run the runner yourself, in the
  [manual flow](../../../../README.md#manual-operations-managedbschemafalse):
  from a machine with SQL\*Plus, `openssl` and the master credentials,
  `SKIP_SERVICES=pengine DB_TYPE=oracle ./db-helper.bash upgradeDbSchema
  <chart-version>` (with the environment that section lists) migrates the other
  services while pengine waits for the runbook. The next `helm upgrade` still
  runs the full loop, which is a no-op ("already at version") for every service
  that run brought up to date.
- **Policy rows added through the management API do not survive a re-seed**: a
  `policy.csv` seeding replaces the `p` rows wholesale.

### How this service is wired up

- **Runner** — `../../../../oracle-helper.bash`, the Oracle counterpart of
  `postgres-helper.bash`. It unsets the identifiers, sources
  `../scripts/metadata.bash`, and requires `DB_NAME`, `DB_USER` and
  `CURRENT_VERSION` back from it; an empty one aborts the whole schema Job, not
  just this service. Those are the engine-neutral spellings and they are the
  contract: the runner **refuses** a file that still declares `ORACLE_SERVICE` /
  `ORACLE_USER` / `ORACLE_SCHEMA` / `DB_SCHEMA`, and there is deliberately no
  schema variable at all — in Oracle a schema *is* a user, so it is derived from
  `DB_USER` (`_oracle_schema_name`, `:556`).
- **`../../version-map.yaml`** carries `pengine: 7` under `1.23.0`, as the
  Postgres map does (different changes, same number -- see the top of this file). Its value **overrides** `CURRENT_VERSION` at run time — the runner
  sources `metadata.bash` and then re-exports `CURRENT_VERSION` from the
  resolved map entry (`:1802`) — so the map and `metadata.bash` must be changed
  together.

- **The pod side is engine-aware.** `global.external.db_type`
  (`postgres`|`oracle`) picks the arm of the schema-management Job, and the
  older `global.tibco.dbEngine` is retired and hard-fails the render if set
  (`charts/tibco-cp-base/charts/tp-cp-core/templates/jobs.yaml`). In
  `charts/tibco-cp-base/charts/tp-cp-core/charts/pengine/templates/tp-cp-pengine.yaml`
  the `check-sql-schema-version` init container runs
  `db-helper.bash check-schema-version pengine` with `DB_TYPE` read from the
  same ConfigMap as the application, `ORACLE_HOST` / `ORACLE_PORT` /
  `MASTER_ORACLE_SERVICE` on the Oracle arm, and `ORACLE_PASSWORD` from key
  `DB_PASSWORD` of `pengine-oracle-credential`; the application container gets
  the Oracle connection settings too. The init container connects as the pengine
  schema user and waits (60 × 3 s) until `SCHEMA_VERSION` equals the
  `CURRENT_VERSION` in **this** directory's `metadata.bash`, shipped in the same
  `core-cp-scripts` image the Job runs. PEngine runs on Oracle through this
  chart today (1.23.0-alpha.17.PCP-20413, version 6, on a 23ai Control Plane).
  The other six `check-sql-schema-version` init containers in this chart family
  also route through `db-helper.bash`.

### Known hole: the schema Job can be raced

The `"casbin_rule"` `CREATE` swallows `ORA-00955`, so it accepts **any**
pre-existing table of that name, whatever its shape. If a pengine pod ever
starts before this Job and lets the casbin xorm adapter create its own narrow
`VARCHAR2(100) NOT NULL` version, this file accepts it silently, stamps
`SCHEMA_VERSION`, and the Job goes **green** over a database PEngine can
never use — a crash-looping pod behind a passing install, with no `ORA-` line
anywhere to explain it. Worse, the state is **self-sealing**: the stamp makes the
runner treat the schema as done, so the DDL never runs again and no retry
repairs it. Measured on 18c, 21c and 26ai alike. Earlier revisions carried a PL/SQL shape assertion
(`ORA-20501`…`-20505`) that turned that case into a loud failure; it was removed
on 2026-09-14 to keep this baseline as simple as the reference DDL, and the hole
is the accepted cost of that trade.

**For a pod from this chart the ordering is now real, through the init
container, not a Helm hook** (the schema Job still carries none). The
application container — the only thing that runs the xorm adapter — cannot
start until `check-sql-schema-version pengine` reads `SCHEMA_VERSION` at the
expected version, and this file creates and stamps `SCHEMA_VERSION` only
**after** its `"casbin_rule"` `CREATE`. Before the Job has written
`pengine-oracle-credential` the pod cannot even create its containers (the
`secretKeyRef` is not optional); with a Secret left over from a dropped user the
gate's logon fails `ORA-01017`, which is not retried, and the kubelet restarts
the init container; once the user exists the gate waits on "No SCHEMA_VERSION
table". In every case xorm never reaches the schema first. The hole stays **latent**
for anything that bypasses that gate: a `"casbin_rule"` created by hand, or a
PEngine process run outside this chart against a schema user that exists but is
not yet stamped. Those need a re-introduced shape check, not ordering.

[PCP-23487](https://tibco.atlassian.net/browse/PCP-23487) ("Support Oracle
through Helm charts", under epic
[PCP-20413](https://tibco.atlassian.net/browse/PCP-20413)) owned that ordering
constraint; the engine-aware init-container gate described above is the form it
took.

### Validation status

Each engine was driven through a reproduction of the runner's SQL\*Plus contract
(`WHENEVER SQLERROR`/`OSERROR EXIT FAILURE`, `SET DEFINE OFF`, `CONNECT` as the
schema owner, the file verbatim, `EXIT SUCCESS`). PASS means exit 0 **and** zero
output lines matching `^[[:space:]]*(ORA-|SP2-)`, not merely a zero exit code.

**Neither version 6 nor version 7 has been driven through this matrix.** What
each has been through instead:

- **Version 7:** `7-up.sql` applied end to end on a fresh Oracle 23ai schema
  during PCP-26753 verification (one fresh apply; the re-run, raced-table and
  stray-row columns were not measured). Its policy-log DDL is also exercised by
  `tp-cp-pengine`'s Oracle suite, including multi-pod ordering tests, against
  the reference copy (`resources/oracle/002-policy-log-up.sql`), which the md5
  invariant ties byte-for-byte to the block here. Neither the upgrade nor the
  rollback runbook above has been executed against a live install, and there is
  no 19c run.
- **Version 6:** applied by this chart's schema Job on a 23ai Control Plane
  (1.23.0-alpha.17.PCP-20413), with PEngine passing its init-container gate and
  serving; plus `tp-cp-pengine`'s Oracle suite (below). No 19c run.

**These rows describe version 5, not this file.** Version 6 narrowed the
`"casbin_rule"` columns and has **not** been driven through this SQL\*Plus
matrix. Its shape was exercised instead by `tp-cp-pengine`'s Oracle suite
(`make test-oracle`, 10/10 on 26ai, including the adapter's index sync and three
pod restarts), and the key budget is pinned by arithmetic in
`dbutil/oracle_ddl_test.go`, since 26ai cannot reproduce `ORA-01450`.

**Provenance of these runs.** Every row below was measured while this file was
still named `1-up.sql`, at md5 `91673dd690a1ff036df74efe451a5493`. It is now
`5-up.sql` at md5 `d50ca8969e0a10f0b8fc3a818a2bf3e2` — renamed for the version
it stamps, per PCP-24360's baseline-naming contract. **Only the filename and the
`--` header comments changed; not one executable statement differs**, so the
matrix still describes the shipped SQL. It has **not** been re-executed since
the rename.

| Engine (measured `banner_full`, not the image tag) | Fresh | Re-run | `SCHEMA_VERSION` | Invalid | Indexes | Raced table | Stray row |
| --- | --- | --- | --- | --- | --- | --- | --- |
| `Oracle Database 18c Express Edition Release 18.0.0.0.0` / `18.4.0.0.0` | PASS | PASS | 1 row @ 5 | 0 | 0 | accepted silently | survives, `MAX(VERSION)` = 99 |
| `Oracle Database 21c Express Edition Release 21.0.0.0.0` / `21.3.0.0.0` | PASS | PASS | 1 row @ 5 | 0 | 0 | accepted silently | survives, `MAX(VERSION)` = 99 |
| `Oracle AI Database 26ai Free Release 23.26.3.0.0` (the `23-slim` tag misreports) | PASS | PASS | 1 row @ 5 | 0 | 0 | accepted silently | survives, `MAX(VERSION)` = 99 |
| Oracle 19c | **not executed against** | | | | | | |

Happy-path output is byte-identical on all three: `PL/SQL procedure successfully
completed.` ×2, `1 row merged.`, `Commit complete.` The `"casbin_rule"` shape is
identical too (`ptype` 100, `v0`…`v5` 2000, all nullable, quoted lower-case), and
**the bare `MERGE` is idempotent without the removed `DELETE`** — a re-apply
leaves exactly one row at 5 on every engine.

**The raced table is the cost of removing the shape assertion, and it is worse
than a failed install.** With a narrow xorm-shaped `"casbin_rule"` pre-created,
every engine exits 0 with no `ORA-` line, stamps `SCHEMA_VERSION` at 5, and
leaves the columns at `VARCHAR2(100) NOT NULL`. The `CREATE` swallowed
`ORA-00955` and nothing afterwards looks at the columns. **That state is
self-sealing:** the runner decides greenfield-versus-upgrade from whether
`SCHEMA_VERSION` exists, so once it is stamped the DDL never runs again and no
retry can repair the table. Recovery means manual intervention — there is no
documented procedure, and none was measured. Previously this raised `ORA-20503`
and exited 1 before anything was stamped.

**A stray `SCHEMA_VERSION` row is no longer normalised.** The removed `DELETE ...
WHERE ID <> 1` was the only thing that kept the table single-row. On every
engine: apply, `INSERT INTO SCHEMA_VERSION (ID, VERSION) VALUES (2, 99)`, then
re-apply — the re-apply exits 0, the `MERGE` refreshes `ID = 1` and never touches
row 2, and the table ends with two rows reading `MAX(VERSION)` = 99. Since the
runner verifies the stamp with `SELECT MAX(VERSION)` and rejects anything above
`CURRENT_VERSION`, that aborts the schema Job for **every** Oracle service.
Nothing in this file can produce such a row — it takes manual intervention or a
future `N-up.sql` — but it is worth knowing before anyone edits
`SCHEMA_VERSION` by hand on an Oracle CP.

**Oracle 19c is the stricter target.** No 19c container image is obtainable
without an Oracle SSO account and licence acceptance, and the `oracledb`
subchart from PCP-22526 deploys 23ai only, so this matrix has no 19c row. 18c
XE is the nearest earlier generation and is **evidence, not certification**.

The one 19c unknown this section used to carry is **now confirmed and fixed by
construction**: a full 19c deployment (provisioner run
`generic-runner-gcp-98372901679-1791228737072`) completed schema management on
the Oracle path, then failed pengine pod start with `ORA-01450` on the composite
index xorm builds — the version-5 shape. Version 6 sizes the columns to fit (see
[the key budget](#the-key-budget)). A 19c run against version 6 is still owed.

`NLS_LENGTH_SEMANTICS=CHAR` was once listed as a second unknown, on the belief
that bare `VARCHAR2(2000)` would raise `ORA-00910`. Measured 2026-09-11: the
`CREATE` **succeeds** — Oracle applies the 4000-byte ceiling to the declared
number, not the byte expansion — so at version 5 the columns silently came out
wider than the reference copy's. That divergence was not bounded after all: a
wider column is a wider index key. Version 6 declares every width `BYTE`, so the
database's length semantics no longer change the shape.
