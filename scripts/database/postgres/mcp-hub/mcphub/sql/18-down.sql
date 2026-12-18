-- Copyright (c) 2026. Cloud Software Group, Inc.
-- This file is subject to the license terms contained
-- in the license file that is distributed with this file.

-- Rollback of schema version 18 (PCP-27232) — back to version 17.
--
-- ⚠️ THE CLEARED CREDENTIAL VALUES ARE NOT RESTORED, BY DESIGN. 18-up.sql removed the stored token, header
-- values and OAuth secrets of AI-gateway (GATEWAY_KIND 'B') servers, and nothing kept a copy: keeping one
-- would defeat the step. This file therefore does nothing to CP_SERVERS. The pm accepted the step as
-- irreversible (PCP-27232, 2026-11-05: the 1.22 preview was not deployable, so no 1.22.0 database holds a
-- real credential there). An operator re-enters each server named in CP_SERVER_CREDENTIAL_CLEARS as a
-- Secret reference, on either version.
--
-- ⚠️ IT ALSO DROPS NOTHING, following 3-down.sql through 17-down.sql and for their reason: a rollback to the
-- previous release must not lose data, and the realistic sequence leaves some Hub pods on the new image.
--   * CP_SERVER_CREDENTIAL_CLEARS stays with its rows: they are the only record of which servers lost a
--     value, and a re-upgrade cannot rebuild it (18-up.sql finds nothing left to clear). A Hub image that
--     predates it never names it.
--   * MCPHUB_CLEAR_B_SERVER_CREDENTIAL_VALUES() stays: no Hub image calls it, and the re-upgrade replaces it
--     with CREATE OR REPLACE.
--
-- What this file DOES do is move the version marker back, which is what the upgrade loop keys on: a
-- database at 17 re-runs 18-up.sql on the next upgrade, and it is idempotent (CREATE TABLE IF NOT EXISTS,
-- triggers dropped and re-created, CREATE OR REPLACE FUNCTION, and a clear that finds no value to clear
-- writes no row), so re-applying it leaves the table, its rows and every server as they are.
--
-- ⚠️ NOTHING IN THIS REPO READS THIS BODY: down files are not in the sha256 pin set
-- (migration-invariants.bats, "UP-ONLY, DELIBERATELY"). Its correctness rests on review.

BEGIN;

-- UPDATE, never INSERT — see the note in 18-up.sql.
UPDATE SCHEMA_VERSION SET VERSION = 17;

COMMIT;
