-- Copyright (c) 2026. Cloud Software Group, Inc.
-- This file is subject to the license terms contained
-- in the license file that is distributed with this file.

-- Rollback of schema version 12 (PCP-25748) — back to version 11.
--
-- ⚠️ THIS DELIBERATELY DOES NOT DROP THE COLUMNS OR THE TABLE, following 3-down.sql … 6-down.sql. A rollback exists
-- to get a CP running again, and the realistic sequence leaves some Hub pods already on the new image. Dropping a
-- column or a table they name would raise 42703 or 42P01 on the next write: every CP_SERVERS write names its
-- columns explicitly, so that is a failed POST or PUT of ANY MCP server, not a cosmetic degradation.
--
-- ⚠️ THE REASON SPECIFIC TO CP_SERVERS.CREDENTIAL_SECRET_NAME. It is a RECORDED IDENTITY: any cleanup of the Secret
-- it names keys on this stored value (pm ruling 2026-10-25, class C27), never on a naming convention. Dropping the
-- column would leave a cleanup nothing to key on but a convention, which can name a Secret the operator never made.
-- Retention costs one nullable TEXT column.
--
-- ⇒ IF THESE OBJECTS MUST GENUINELY BE REMOVED — a schema audit, not a rollback — that is its own forward
-- migration, and it must first list the Secrets the stored names refer to.
--
-- ⚠️ AND NOTHING HERE WILL STOP YOU. Down files are outside the sha256 pin set, and migration-invariants.bats checks
-- only that this FILE EXISTS (see 6-down.sql, which records both gaps). A later edit that adds a DROP would become
-- rollback-LIVE silently. This file's correctness rests on review.
--
-- What this file DOES do is move the version marker back, which is what the upgrade loop keys on: a database at 11
-- re-runs 12-up.sql on the next upgrade, and every statement there is idempotent (`ADD COLUMN IF NOT EXISTS`,
-- `CREATE TABLE IF NOT EXISTS`, drop-then-create triggers), so re-applying over retained objects is a no-op.

BEGIN;

-- See the note in 4-up.sql: UPDATE, never INSERT — postgres-helper.bash reads this with a bare
-- single-value SELECT and whitespace-strips the result, so a second row breaks the version gate.
UPDATE SCHEMA_VERSION SET VERSION = 11;

COMMIT;
