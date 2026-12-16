-- Copyright (c) 2026. Cloud Software Group, Inc.
-- This file is subject to the license terms contained
-- in the license file that is distributed with this file.

-- Rollback of schema version 16 (PCP-25898 P2; PCP-27447, see 16-up.sql), back to version 15.
--
-- ⚠️ THIS DELIBERATELY DOES NOT DROP CP_SERVERS.GATEWAY_ENTITY_ID, ITS INDEX, OR
-- CP_SERVERS.HUB_ORIGIN. It follows 3-down.sql through 13-down.sql, for their ordinary reason: a
-- rollback exists to get a CP running again, and the realistic sequence leaves some Hub pods
-- already on the new image. Those pods name the columns when they stamp a peer and when they read
-- a claim, so dropping them under those pods raises 42703 on those statements.
--
-- Retention is also behaviourally safe, in both directions:
--   - A Hub image that predates this column never reads or writes it. Its pull (a blanket delete
--     and re-insert of the data plane's peers that does not name the column) leaves every
--     re-inserted row at NULL, i.e. unrecorded: today's behaviour.
--   - A Hub image that knows the column treats a retained stamp as the claim it is.
--
-- What this file DOES do is move the version marker back, which is what the upgrade loop keys on.
-- A database at 15 re-runs 16-up.sql on the next upgrade. Its statements are idempotent
-- (ADD COLUMN IF NOT EXISTS, CREATE UNIQUE INDEX IF NOT EXISTS), so re-applying over the retained
-- columns is a no-op.
--
-- CI runs this body: dev/tests/mcphub-pg-apply.sh (window C, tibco/tp-helm-charts#11654) round-trips it while 16 is
-- the newest, from the EFS copy as the previous release's rollback finds it, and checks after it that every seeded row
-- is still there with every value (16-retained.sql: the CP_SERVERS row with both columns set).

BEGIN;

-- UPDATE, never INSERT: see the note in 16-up.sql.
UPDATE SCHEMA_VERSION SET VERSION = 15;

COMMIT;
