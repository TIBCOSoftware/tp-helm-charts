-- Copyright (c) 2026. Cloud Software Group, Inc.
-- This file is subject to the license terms contained
-- in the license file that is distributed with this file.

-- Schema version 9 (PCP-25873) — CP_SERVERS.AUTH_OWNER, the Hub's claim on an operator auth change
-- that the gateway has not confirmed yet.
--
-- WHAT IT IS FOR. An operator's change to a server's auth in the Hub reaches the gateway only when
-- it is pushed. The Hub writes 'hub' here when an operator CHANGES a server's auth (PCP-25536's
-- explicit clear included); while that claim stands, a manual "Pull from Gateway" keeps the Hub's
-- own AUTH_TYPE instead of taking the gateway's, and the push that lands the change ends the claim.
-- NULL = no claim: the pull takes the gateway's value, exactly as before this column existed.
-- Lifecycle: tp-mcp-hub backend/src/lib/server-auth-owner.ts.
--
-- WHY A NEW FILE (9) — 1-up.sql through 8-up.sql are all merged to main. Editing any of them bricks
-- a self-apply install that already ran it (tp-mcp-hub pg-migrate.ts refuses changed bytes) and
-- never reaches an upgraded CP. This file was written as 8; migration numbers are claimed at merge,
-- and tp-helm-charts#11524 (PCP-24764 / PCP-27166, GATEWAYS) merged 8 first, so this one is 9. Only
-- the number moved: the statement below is unchanged, and the two migrations touch different
-- tables. tp-helm-charts#11242 (PCP-25746) adds a migration too and takes main's next free number
-- when it merges.
--
-- ⚠️ NULLABLE, NO DEFAULT, NO BACKFILL. Any non-NULL default would make every existing row claim a
-- change nobody made, and the pull would stop adopting the gateway's value for all of them. '' is
-- no better: the Hub's pull drops a preserved '' (sync/_shared.ts restorePreservedColumns), so it
-- would read as NULL on one path and as a claim on another. And which pre-upgrade rows hold an
-- un-pushed change is exactly the fact the Hub could not record before this column — it cannot be
-- reconstructed here.
--
-- ⚠️ version-map.yaml's mcphub VALUE MUST MOVE 8 -> 9 IN THIS SAME CHANGE (the existing "1.20.0"
-- key; never a new key — see that file). Left at 8, the Job resolves target=8, early-returns, and
-- the column never arrives. The Hub reads it defensively (lib/column-capability.ts), so nothing
-- fails: on that CP a manual pull simply keeps today's behaviour (it takes the gateway's auth),
-- announced only by one WARN naming the missing column. Survivable, and therefore silent — check
-- the bump.
--
-- ⚠️ A CP GETS THIS COLUMN ONLY WITH A RE-PINNED core-cp-scripts IMAGE built from a tree that
-- carries this file (tp-control-plane Secure CI, then commonImages.cpScripts.tag in
-- mcp-hub-webserver values.yaml). Until that pin moves, the Hub runs with the column absent — the
-- degrade above, today's behaviour, no outage.
--
-- ⚠️ A DATABASE DRIVEN TO VERSION 9 BY ANOTHER 9-up.sql WILL NOT RUN THIS ONE. Any dev box that
-- self-applied #11242's 9-up.sql is at 9 with different bytes, and one that self-applied this
-- file's former 8-up.sql is at 8 with bytes main's 8-up.sql does not have: pg-migrate.ts refuses to
-- start on either, and a CP Job early-returns. Such a database must be rebuilt, not patched.
--
-- CP_SERVERS.INJECTABLE_HEADERS — the note 6-down.sql asked the next N-up.sql touching CP_SERVERS to
-- carry, where a DBA is likelier to meet it: NEVER drop that column in a rollback. Removing it is
-- its own forward migration that clears the lists on the gateways first.
--
-- SQLITE MIRROR: tp-mcp-hub backend/src/sqlite-schema.ts (tp-mcp-hub#1404, same ticket). It merged
-- first, under a self-expiring PENDING entry in its schema-parity test (hub CI reads the Postgres
-- SQL from tp-helm-charts main); that entry fails on purpose once this file is on main, and a
-- follow-up hub PR drops it.

BEGIN;

-- 'hub' or NULL. TEXT, not BOOLEAN, for the dual-engine reason 6-up.sql gives: the Hub's query
-- layer normalises nothing between engines, and TEXT is the only type that reads identically on
-- SQLite and Postgres.
ALTER TABLE CP_SERVERS ADD COLUMN IF NOT EXISTS AUTH_OWNER TEXT;

-- UPDATE, never INSERT — postgres-helper.bash reads the version with a bare single-value SELECT
-- and whitespace-strips it, so a second row would collapse to "89" at the version gate.
UPDATE SCHEMA_VERSION SET VERSION = 9;

COMMIT;
