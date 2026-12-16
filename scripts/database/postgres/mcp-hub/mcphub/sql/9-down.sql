-- Copyright (c) 2026. Cloud Software Group, Inc.
-- This file is subject to the license terms contained
-- in the license file that is distributed with this file.

-- Rollback of schema version 9 (PCP-25873) — back to version 8. (Written as 8 -> 7; renumbered
-- when tp-helm-charts#11524 merged 8 first. Only the numbers moved.)
--
-- ⚠️ THIS DELIBERATELY DOES NOT DROP CP_SERVERS.AUTH_OWNER, following 3-down.sql through 6-down.sql
-- and for their ordinary reason: a rollback exists to get a CP running again, and the realistic
-- sequence leaves some Hub pods already on the new image. Those pods name the column in every
-- CP_SERVERS write that changes a server's auth, so dropping it under them raises 42703 on that
-- write — editing an MCP server's credential fails, not a cosmetic degradation.
--
-- Retention is also behaviourally safe, in both directions. A Hub image that predates this column
-- never sets it, and its pull — a blanket delete and re-insert that does not name the column —
-- leaves every re-inserted row at NULL, i.e. today's "no claim". A Hub image that knows the column
-- treats a retained 'hub' exactly as a fresh one: the Hub's own AUTH_TYPE survives pulls until the
-- change is pushed, and the push that lands it ends the claim. A retained value only keeps an
-- operator's own un-pushed choice in the Hub until that choice is pushed.
--
-- What this file DOES do is move the version marker back, which is what the upgrade loop keys on:
-- a database at 8 re-runs 9-up.sql on the next upgrade, and its statement is idempotent
-- (`ADD COLUMN IF NOT EXISTS`), so re-applying over a retained column is a no-op.
--
-- ⚠️ Nothing in CI reads this body, and on this tree nothing checks that the file exists either:
-- migration-invariants.bats has no down-file test (tp-helm-charts#11242 adds one for mcphub). Its
-- correctness rests on review and on the real-environment run recorded on tp-helm-charts#11251.

BEGIN;

-- UPDATE, never INSERT — see the note in 9-up.sql.
UPDATE SCHEMA_VERSION SET VERSION = 8;

COMMIT;
