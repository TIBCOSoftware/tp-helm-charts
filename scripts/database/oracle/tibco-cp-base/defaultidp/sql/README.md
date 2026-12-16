<!--
 Copyright (c) 2023-2026. Cloud Software Group, Inc.
 This file is subject to the license terms contained
 in the license file that is distributed with this file.
-->

**REMEMBER to update the metadata.bash when adding a new n-up.sql file — and
name the file for the version it stamps**

## Oracle IdP schema (defaultidp)

`2-up.sql` is a **consolidated CREATE**, not the second step of a migration
chain. It builds the defaultidp schema in the state the Postgres side reaches
after applying `../../../../postgres/tibco-cp-base/defaultidp/sql/1-up.sql`
then `2-up.sql`, and stamps `SCHEMA_VERSION = 2`. Oracle has no installed
base, so there is nothing to migrate through. Every porting decision is
documented in the file's own header — read that before changing a column type.

It is also the only shape the runner accepts: `oracle-helper.bash` refuses a
service directory containing more than one `*-up.sql`, and requires the one it
does contain to be named for the version it stamps.

From here Oracle gets its own incremental chain: the next schema change is
`3-up.sql`, stamps `SCHEMA_VERSION = 3`, and bumps `CURRENT_VERSION` in
`../scripts/metadata.bash` **and** the `defaultidp` entries in
`../../version-map.yaml`. **Do not edit `2-up.sql` to add a column** — it is
the greenfield baseline, and editing it would diverge from every database
already created from it. While Oracle has no installed base that new file
replaces this one, because the runner applies exactly one.

Four numbers must always agree, because the map value overrides
`metadata.bash`, the runner derives the filename from the resolved value, and
it reads `SCHEMA_VERSION` back to confirm what the file stamped:

| Where | Value |
| --- | --- |
| `../../version-map.yaml`, both chart-version blocks | `defaultidp: 2` |
| `../scripts/metadata.bash` | `CURRENT_VERSION=2` |
| the baseline's own filename | `2-up.sql` |
| the `MERGE` at the end of `2-up.sql` | `2` |

Requires Oracle **12.2 or later** — `SCHEMA_VERSION_UNIQUE_CONSTRAINT` is 32
characters, and identifiers longer than 30 bytes need `COMPATIBLE >= 12.2`.
Run with SQL\*Plus or SQLcl — the file uses `/` to terminate PL/SQL blocks.

No `n-down.sql` ships: the Oracle runner refuses every downgrade, and the
Postgres side has no down script for this service either.

### Validation status

Applied **twice in succession** through the same SQL\*Plus preamble
`oracle-helper.bash` builds, and as the schema owner it creates. Clean every
time — exit 0, no `ORA-`/`SP2-` output, every object `VALID`, and
`SCHEMA_VERSION` reading back exactly one row at version 2:

| Engine | Banner |
| --- | --- |
| Oracle 18c XE | `18.0.0.0.0` / `18.4.0.0.0` |
| Oracle 21c XE | `21.0.0.0.0` / `21.3.0.0.0` |
| Oracle AI Database 26ai Free | `23.26.2.0.0` |

Also verified on each: idempotency, `VARCHAR2(128 CHAR)` semantics (a
128-character multibyte key stores as 128 chars / 131 bytes), a 40 KB `CLOB`
round trip, `SCHEMA_VERSION.ID` generated `BY DEFAULT`, and that
`ARCHIVE_DATA_TRIGGER` archives a `NULL`-expiry row but archives neither the
`0001-01-01` sentinel the IdP actually writes nor a real future expiry.

**Oracle 19c has not been executed against.** No 19c container image is
obtainable without an Oracle SSO account and licence acceptance, and there is
no 19c instance in the estate. 18c is the closest reachable analogue — the same
12.2-era family, immediately preceding 19c — so it is run as a deliberate
lower-bound proxy. That is **evidence, not certification**: 19c support here
rests on construction (every construct is 12.2+, and the file avoids
`IF NOT EXISTS`, native `JSON` and native `BOOLEAN`).
