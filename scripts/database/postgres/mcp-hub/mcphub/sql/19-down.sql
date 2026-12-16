-- Copyright (c) 2026. Cloud Software Group, Inc.
-- This file is subject to the license terms contained
-- in the license file that is distributed with this file.

-- Rollback of schema version 19 (PCP-27171 S1) — back to version 18.
--
-- ⚠️ THIS DELIBERATELY DROPS NOTHING: AI_GATEWAY_TOKEN_REVOCATIONS stays, following 3-down.sql through 18-down.sql and
-- for their reason. A rollback to the previous release must not lose data (pm ruling Q4, 2026-10-24), and this table's
-- rows are revocations: a re-upgrade cannot rebuild one, and a gateway sent a list without it would accept the revoked
-- token again. Retention is behaviourally safe: a Hub image that predates the table never names it.
--
-- ⇒ IF THE TABLE MUST GENUINELY BE REMOVED — a schema audit, not a rollback — that is its own forward migration, and it
-- should say in its own text which revocations it discards.
--
-- What this file DOES do is move the version marker back, which is what the upgrade loop keys on: a database at 18
-- re-runs 19-up.sql on the next upgrade, and its CREATE TABLE IF NOT EXISTS leaves the retained table and its rows as
-- they are.
--
-- ⚠️ NOTHING IN THIS REPO READS THIS BODY: down files are not in the sha256 pin set
-- (migration-invariants.bats, "UP-ONLY, DELIBERATELY"). Its correctness rests on review.

BEGIN;

-- UPDATE, never INSERT — see the note in 19-up.sql.
UPDATE SCHEMA_VERSION SET VERSION = 18;

COMMIT;
