-- Copyright (c) 2026. Cloud Software Group, Inc.
-- This file is subject to the license terms contained
-- in the license file that is distributed with this file.

-- Rollback of schema version 17 (PCP-27230 T0) — back to version 16.
--
-- ⚠️ THIS DELIBERATELY DROPS NOTHING: the fourteen columns and CP_TOOLS_B_BINDING_WHOLE stay, following
-- 3-down.sql through 14-down.sql and for their reason. A rollback to the previous release must not lose
-- or corrupt data (pm ruling Q4, 2026-10-24), and the realistic sequence leaves some Hub pods already on
-- the new image:
--   * Those pods ask once whether every column is there and cache the answer (tp-mcp-hub
--     lib/b-tool-identity-schema.ts), then name the columns in the capture's writes, the import and the
--     build's reads. Dropping them under those pods raises 42703 there: every capture and every import of
--     a kind-B gateway fails.
--   * The values are observations (which server bound a tool, under which definition and instance, since
--     when it is absent), the operators' pins on their selections, and which servers hold a listing slot.
--     A re-upgrade cannot rebuild a pin: every selected tool would read "changed: review" and need
--     re-selecting. Nor a slot: every server would queue again, in creation order.
-- Retention is behaviourally safe: a Hub image that predates the columns never names them, and every
-- existing row meets the constraint (all five CP_TOOLS columns NULL).
--
-- ⇒ IF THE COLUMNS MUST GENUINELY BE REMOVED — a schema audit, not a rollback — that is its own forward
-- migration, and it should say in its own text which observations and pins it discards.
--
-- What this file DOES do is move the version marker back, which is what the upgrade loop keys on: a
-- database at 16 re-runs 17-up.sql on the next upgrade, and its statements are idempotent
-- (ADD COLUMN IF NOT EXISTS, and the constraint skipped by its SQLSTATE), so re-applying it over the
-- retained columns leaves them and their values as they are.
--
-- ⚠️ NOTHING IN THIS REPO READS THIS BODY: down files are not in the sha256 pin set
-- (migration-invariants.bats, "UP-ONLY, DELIBERATELY"). Its correctness rests on review.

BEGIN;

-- UPDATE, never INSERT — see the note in 17-up.sql.
UPDATE SCHEMA_VERSION SET VERSION = 16;

COMMIT;
