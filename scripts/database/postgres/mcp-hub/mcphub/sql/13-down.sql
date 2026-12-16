-- Copyright (c) 2026. Cloud Software Group, Inc.
-- This file is subject to the license terms contained
-- in the license file that is distributed with this file.

-- Rollback of schema version 13 (PCP-25921; the last file of window B, see 13-up.sql) — back to
-- version 12.
--
-- ⚠️ THIS DELIBERATELY DOES NOT DROP CP_TOOLS.UPSTREAM_NAME, following 3-down.sql through 6-down.sql
-- and for their ordinary reason: a rollback exists to get a CP running again, and the realistic
-- sequence leaves some Hub pods already on the new image. Once those pods have seen the column
-- they name it in every CP_TOOLS write of a gateway read (the Refresh button, a pull, the
-- reconcile after a push), so dropping it under them raises 42703 on that write — tool sync
-- fails, not a cosmetic degradation.
--
-- Retention is also behaviourally safe, in both directions. A Hub image that predates this column
-- never names it, and its refresh and pull upsert only the columns they know, so a retained value
-- stays as it was until a newer image next reads the gateway. A Hub image that knows the column
-- treats a retained value exactly as a fresh one: it is the name the upstream server published,
-- and the next read overwrites it.
--
-- What this file DOES do is move the version marker back, which is what the upgrade loop keys on:
-- a database at 12 re-runs 13-up.sql on the next upgrade, and its statement is idempotent
-- (`ADD COLUMN IF NOT EXISTS`), so re-applying over a retained column is a no-op.
--
-- ⚠️ Nothing in CI reads this body (migration-invariants.bats names the down file in its remedy
-- text but never reads one). Its correctness rests on review and on the real-environment run
-- recorded on the PR that carries it.

BEGIN;

-- UPDATE, never INSERT — see the note in 13-up.sql.
UPDATE SCHEMA_VERSION SET VERSION = 12;

COMMIT;
