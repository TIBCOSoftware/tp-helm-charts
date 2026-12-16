<!--
 Copyright (c) 2023-2026. Cloud Software Group, Inc.
 This file is subject to the license terms contained
 in the license file that is distributed with this file.
-->

**REMEMBER to update the metadata.bash when adding a new n-up.sql file**

## Oracle IdM schema

`11-up.sql` is a **consolidated CREATE**, not the first step of a migration
chain. It builds the IdM schema in the state the Postgres side reaches after
applying `../../../../postgres/tibco-cp-base/idm/sql/1-up.sql … 11-up.sql`, and
stamps `SCHEMA_VERSION = 11`. Oracle has no installed base, so there is nothing
to migrate through. Every porting decision is documented in the file's own
header — read that before changing a column type.

The next schema change ships as `12-up.sql`, stamps `SCHEMA_VERSION = 12`, and
bumps `PREVIOUS_VERSION` / `CURRENT_VERSION` in `../scripts/metadata.bash` and
`idm` in `../../version-map.yaml` with it. The filename is **derived from the
target version**, not counted from one — the runner resolves the version first
and then applies `sql/<resolved>-up.sql`, so a file named for anything else is
never opened. It **replaces** `11-up.sql` rather than joining it: the runner
applies exactly one baseline per service and refuses a service that ships a
second `*-up.sql`. While Oracle has no installed base that is the whole
mechanism; there is no chain to walk.

**Do not edit `11-up.sql` to add a column** — it is the greenfield baseline, and
editing it would diverge from every database already created from it.

Requires Oracle **12.2 or later** (identifier length). Targets 19c and 23ai, but **19c has never been executed against** - no 19c image is obtainable without an Oracle SSO account, so every run was taken on 23ai. 19c support rests on construction (12.2+ constructs only), which is evidence, not certification.
and 23ai. Run with SQL\*Plus or SQLcl — the file uses `/` to terminate PL/SQL
blocks.

### How this service is wired up

- **Runner** — `scripts/database/oracle-helper.bash`, the Oracle counterpart of
  `postgres-helper.bash`. It unsets the identifiers, sources
  `../scripts/metadata.bash`, and requires `DB_NAME`, `DB_USER` and
  `CURRENT_VERSION` back from it; an empty one aborts the whole schema Job, not
  just this service. Those are the engine-neutral spellings and they are the
  contract: the runner **refuses** a file that still declares
  `ORACLE_SERVICE` / `ORACLE_USER` / `ORACLE_SCHEMA`, and there is no schema
  variable at all — in Oracle a schema *is* a user, so it is derived from
  `DB_USER`. It applies this single `11-up.sql` and refuses a service that ships
  any other `*-up.sql`, so the next change is `12-up.sql` replacing it, not an
  edit to this file.
- **`../../version-map.yaml`** carries `idm: 11` for `1.23.0`.
  Its value **overrides** `CURRENT_VERSION` at run time — the runner sources
  `metadata.bash` and then re-exports `CURRENT_VERSION` from the resolved map
  entry — so the map and `metadata.bash` must be changed together.
