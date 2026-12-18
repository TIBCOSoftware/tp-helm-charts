-- Copyright (c) 2026. Cloud Software Group, Inc.
-- This file is subject to the license terms contained
-- in the license file that is distributed with this file.

-- Rollback of schema version 8 (PCP-24764, PCP-27166) — back to version 7. Both numbers move together with
-- 8-up.sql's if another migration pair lands first (see its header).
--
-- ⚠️ THIS DELIBERATELY DOES NOT DROP GATEWAYS.APPLY_SEQ, GATE_MARK_SEQ, GATE_MARK_REVISION or their constraint
-- GATEWAYS_GATE_MARK_WHOLE, following 3-down.sql through 7-down.sql, under the pm's rollback rule ("rollback to
-- the immediately previous release must not lose or corrupt data", N-1 only, 2026-10-24). The PCP-24764
-- plan's spec says the down migration drops the ledger's columns; this file deviates from it on purpose (manager-aigw
-- ruling, 2026-10-24), for these reasons:
--   * A rollback exists to get a CP running again, and the realistic sequence leaves some Hub pods already
--     on the new image. Those pods probe the columns and then name them (the ledger's presence probe,
--     engine-drivers/tp-ai-gateway/ledger.ts), so dropping them under those pods raises 42703 there.
--   * Dropping APPLY_SEQ loses the send order: it orders a gateway's sends and the ids of its ledger rows, so a later
--     re-apply of 8-up.sql would restart every gateway's count at 0 while its ledger rows keep the ids the old count
--     gave them.
-- ⇒ Removing a column is its own forward migration.
--
-- Retention is behaviourally safe. A Hub image that predates this schema never names these columns, and
-- APPLY_SEQ has a default, so its inserts into GATEWAYS still succeed. The gate mark's two columns are nullable with
-- no default, so such an insert leaves both NULL, which their constraint accepts.
--
-- What this file DOES do is move the version marker back, which is what the upgrade loop keys on: a
-- database at 7 re-runs 8-up.sql on the next upgrade, and each of its statements is idempotent
-- (`ADD COLUMN IF NOT EXISTS`, and the constraint skipped by its SQLSTATE when present), so re-applying over the
-- retained columns is a no-op.
--
-- ⚠️ NOTHING IN THIS REPO READS THIS BODY: down files are not in the sha256 pin set
-- (migration-invariants.bats, "UP-ONLY, DELIBERATELY"). Its correctness rests on review.

BEGIN;

-- UPDATE, never INSERT — see the note in 8-up.sql.
UPDATE SCHEMA_VERSION SET VERSION = 7;

COMMIT;
