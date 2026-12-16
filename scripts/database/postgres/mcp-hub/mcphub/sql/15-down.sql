-- Copyright (c) 2026. Cloud Software Group, Inc.
-- This file is subject to the license terms contained
-- in the license file that is distributed with this file.

-- Rollback of schema version 15 (PCP-24764, slice S6) — back to version 14. Both numbers move together with
-- 15-up.sql's if the window's order changes (see its header).
--
-- ⚠️ THIS DELIBERATELY DROPS NOTHING. LLM_PROVIDERS, LLM_MODELS, LLM_CLIENT_KEYS, LLM_KEY_REVOCATIONS and
-- LLM_GATEWAY_POLICIES stay, with their rows and indexes, following 3-down.sql through 8-down.sql, under the pm's
-- rollback rule ("rollback to the immediately previous release must not lose or corrupt data", N-1 only, 2026-10-24).
-- Dropping them would lose every provider connection, model and client key, the revocation history and the policy
-- cards. And the keys could not be put back by anyone: the Hub keeps a client key only as its verifier, so every
-- consumer of a dropped key would need a new one.
--
-- Retention is behaviourally safe. A Hub image that predates schema 15 never names these tables, so at version 14
-- they are five tables nothing reads or writes.
--
-- What this file DOES do is move the version marker back, which is what the upgrade loop keys on: a database at 14
-- re-runs 15-up.sql on the next upgrade, and every statement there is idempotent (`CREATE TABLE IF NOT EXISTS`, with
-- each table's constraints declared inside it, and `CREATE INDEX IF NOT EXISTS`), so re-applying it over the
-- retained tables is a no-op and their rows are in use again as they were.
-- ⇒ Removing a table is its own forward migration.
--
-- ⚠️ ONE CI JOB CHECKS THIS BODY, AND ONLY WHILE 15 IS THE NEWEST MIGRATION: the round trip in
-- dev/tests/mcphub-pg-apply.sh (Database Script Tests, job mcphub-postgres) has postgres-helper.bash run it on a real
-- Postgres with a row in each of the five tables, from the EFS copy as the previous release's rollback finds it, and
-- goes red if anything but the version changes: a table, column, constraint, index or row. It is not a required check:
-- it shows red on the PR, it does not block a merge. Once a later migration lands, that round trip runs the later
-- down file instead (still carrying these rows). Down files are not in the sha256 pin set (migration-invariants.bats, "UP-ONLY, DELIBERATELY"),
-- and tp-mcp-hub's backend/tests/gateway-pair-down-migration.test.ts, which sweeps every down file's body for DROPs,
-- does not look for these five tables. So an edit after that which adds a DROP would become rollback-LIVE silently
-- (postgres-helper.bash copies each down file from the image over the EFS copy a rollback executes); it rests on
-- review.

BEGIN;

-- UPDATE, never INSERT — see the note in 15-up.sql.
UPDATE SCHEMA_VERSION SET VERSION = 14;

COMMIT;
