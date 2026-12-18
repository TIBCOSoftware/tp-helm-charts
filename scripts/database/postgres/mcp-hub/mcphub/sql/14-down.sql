-- Copyright (c) 2026. Cloud Software Group, Inc.
-- This file is subject to the license terms contained
-- in the license file that is distributed with this file.

-- Rollback of schema version 14 (PCP-26328) — back to version 13.
--
-- ⚠️ THIS DELIBERATELY DROPS NOTHING: CP_GATEWAY_TOMBSTONES stays, following 3-down.sql through
-- 8-down.sql and for their reason. A rollback to the previous release must not lose or corrupt data
-- (pm ruling Q4, 2026-10-24), and the realistic sequence leaves some Hub pods already on the new image:
--   * Those pods probe the table once and cache that it exists (lib/column-capability.ts), then read
--     and write it on virtual-server deletes and on every push. Dropping it under them raises 42P01
--     there: their deletes of a pushed virtual server fail, and so does the record sweep.
--   * The rows are the Hub's only record of which gateway servers each data plane removed. A
--     re-upgrade cannot rebuild them, so a removed server that comes back would no longer be removed
--     again.
-- Retention is behaviourally safe: a Hub image that predates the table never names it.
--
-- ⇒ IF THE TABLE MUST GENUINELY BE REMOVED — a schema audit, not a rollback — that is its own forward
-- migration, and it should say in its own text which records it discards.
--
-- What this file DOES do is move the version marker back, which is what the upgrade loop keys on: a
-- database at 13 re-runs 14-up.sql on the next upgrade, and its statements are idempotent
-- (`CREATE TABLE IF NOT EXISTS`, and `DROP TRIGGER IF EXISTS` before each `CREATE TRIGGER`), so
-- re-applying it over the retained table leaves the table and its rows as they are.
--
-- ⚠️ NOTHING IN THIS REPO READS THIS BODY: down files are not in the sha256 pin set
-- (migration-invariants.bats, "UP-ONLY, DELIBERATELY"). Its correctness rests on review.

BEGIN;

-- UPDATE, never INSERT — see the note in 14-up.sql.
UPDATE SCHEMA_VERSION SET VERSION = 13;

COMMIT;
