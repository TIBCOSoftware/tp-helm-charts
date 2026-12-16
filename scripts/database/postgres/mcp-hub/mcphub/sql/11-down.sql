-- Copyright (c) 2026. Cloud Software Group, Inc.
-- This file is subject to the license terms contained
-- in the license file that is distributed with this file.

-- Rollback of schema version 11 (PCP-24764) — back to version 10, tibco/tp-helm-charts#11242's. The number moves
-- with 11-up.sql's (see its header).
--
-- ⚠️ THIS DELIBERATELY DOES NOT DROP GATEWAY_SNAPSHOTS.EFFECTIVE_HASH, ERROR OR DETAIL, following 3-down.sql through
-- 10-down.sql, under the pm's rollback rule ("rollback to the immediately previous release must not lose or corrupt
-- data", N-1 only, 2026-10-24). The PCP-24764 plan's spec says the down migration drops the ledger's columns; this
-- file deviates from it on purpose (manager-aigw ruling, 2026-10-24), for these reasons:
--   * A rollback exists to get a CP running again, and the realistic sequence leaves some Hub pods already
--     on the new image. Those pods probe the columns and then name them (the ledger's presence probe,
--     engine-drivers/tp-ai-gateway/ledger.ts), so dropping them under those pods raises 42703 there.
--   * Dropping them destroys the ledger's record: DETAIL holds what a Hub restart needs (the grants of every document
--     that may be serving, and the quarantine list), and EFFECTIVE_HASH what each gateway confirmed it serves. A later
--     re-apply of 11-up.sql would find every one of them gone.
-- ⇒ Removing a column is its own forward migration.
--
-- Retention is behaviourally safe. A Hub image that predates this schema never names these columns, and all three
-- are nullable with no default, so its inserts into GATEWAY_SNAPSHOTS still succeed and leave them NULL.
--
-- What this file DOES do is move the version marker back, which is what the upgrade loop keys on: a
-- database at 10 re-runs 11-up.sql on the next upgrade, and each of its statements is idempotent
-- (`ADD COLUMN IF NOT EXISTS`), so re-applying over the retained columns is a no-op.
--
-- ⚠️ NOTHING IN THIS REPO READS THIS BODY: down files are not in the sha256 pin set
-- (migration-invariants.bats, "UP-ONLY, DELIBERATELY"). Its correctness rests on review.

BEGIN;

-- UPDATE, never INSERT — see the note in 11-up.sql.
UPDATE SCHEMA_VERSION SET VERSION = 10;

COMMIT;
