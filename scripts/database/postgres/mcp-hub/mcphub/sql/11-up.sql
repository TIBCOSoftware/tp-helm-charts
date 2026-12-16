-- Copyright (c) 2026. Cloud Software Group, Inc.
-- This file is subject to the license terms contained
-- in the license file that is distributed with this file.

-- Schema version 11 (PCP-24764) — the apply ledger's record, on GATEWAY_SNAPSHOTS, kept by the
-- Hub's unified engine driver (tp-ai-gateway):
--   * GATEWAY_SNAPSHOTS.EFFECTIVE_HASH — the gateway's own hash of what it serves, as the apply POST
--     answered and the read-back confirmed. NULL until then.
--   * GATEWAY_SNAPSHOTS.ERROR — the last apply error for the revision: the gateway's sentence or the
--     Hub's refusal. Positions, never values.
--   * GATEWAY_SNAPSHOTS.DETAIL — `detail` v1: identifiers and hashes only, never a document, a value, a
--     credential, a token or a Secret's content. NULL also means "unknown" (a cleared custody record).
-- Additive only: no existing row changes.
-- Spec: tp-mcp-hub docs/plan/PCP-24764-plan.md, section 10 item 2 and D4 (@518ce4210).
--
-- ⚠️ THIS FILE CONTENT-DEPENDS ON THE GATEWAY_SNAPSHOTS TABLE, which tibco/tp-helm-charts#11242 creates (10-up.sql)
-- and main does not have yet. On a database without the table the first ALTER fails (42P01), the transaction rolls
-- back, and the db-setup Job stops at this file with SCHEMA_VERSION unchanged. That failure is the right one, so there
-- is NO table-existence guard here: a guard that skipped the three ALTERs would still move SCHEMA_VERSION past this
-- file, and nothing would ever run it again. The table would then arrive without its ledger columns, which is the
-- silent form of the same failure. So this migration merges only after #11242's table is on main.
--
-- ⚠️ NUMBER 11, WINDOW B'S (2026-10-26): 8 (#11524) is on main; 9 (#11251, CP_SERVERS.AUTH_OWNER) and 10 (#11242, the
-- table) merge before this file, and 12 (#11531) after it. This file was written as a placeholder (17) and renumbered;
-- its statements did not change. The upgrade loop runs every version in turn, so 11 needs 10 on main first
-- (migration-invariants.bats invariant 10 holds the chain contiguous). If the order changes, the pm's standing rule
-- (2026-10-25) applies: a migration takes CURRENT_VERSION + 1 of main when it merges, and both file names, the
-- SCHEMA_VERSION line in each, metadata.bash and version-map.yaml's value move together. Any other number leaves a
-- gap, and the upgrade loop stops the db-setup Job at the missing file.
--
-- The GATEWAYS side of the same ledger (APPLY_SEQ, the send counter, and the generation gate's mark) is its own
-- migration, 8 (tibco/tp-helm-charts#11524, on main), which needs only GATEWAYS and so did not wait for the table.
--
-- ─────────────────────────────────────────────────────────────────────────────────────────
-- EFFECTIVE_HASH, ERROR, DETAIL — NULLABLE WITH NO DEFAULT. Each one is REPORTED or RECORDED by an apply,
-- so 3-up.sql's REPORTED_* rule holds: NULL is "nothing reported yet", and a default would make that
-- indistinguishable from a real value. A snapshot row written before this migration, or by a Hub image
-- that predates it, keeps NULL in all three, which every reader treats as "not confirmed".
--
-- ⚠️ NO LENGTH LIMIT ON DETAIL. Its 1 MiB bound is the Hub's, not the database's: over it the send is
-- refused and recorded, and `detail` is never truncated (plan D4). A CHECK here would turn the Hub's
-- refusal into a failed transaction in a different repo from the code that owns the bound.
--
-- ⚠️ NO CHECK CONSTRAINT on any of the three, for the reason 5-up.sql gives for RUNTIME_HEALTH (and #11242 for the
-- table's STATUS): the Hub validates its own vocabularies and shapes at its own boundary.
--
-- No new index: the ledger reads a gateway's snapshot rows by GATEWAY_ID, which the table's own
-- (GATEWAY_ID, REVISION) and (GATEWAY_ID, CREATED_AT) indexes serve.
--
-- SQLITE MIRROR: tp-mcp-hub backend/src/sqlite-schema-gateway-snapshots.ts (tibco/tp-mcp-hub#1659, merged 2026-10-25).
-- schema-parity lists the three as PENDING_PG_COLUMNS (backend/tests/schema-parity.test.ts) until this file
-- is on main; each entry fails the moment its column lands, so the PCP-24764 lane removes the three then.
--
-- ⚠️ A DATABASE DRIVEN TO THIS FILE'S VERSION BY AN IMAGE THAT LACKS THIS FILE WILL NOT SELF-REPAIR.
-- The trap 2- to 6-up.sql each document: upgradeDBSchema early-returns on "already at the required
-- version", so a later image carrying this file never runs it. The repair is the chart flag
-- `rerunCurrentUpgrade: true` on mcp-hub-webserver for one upgrade, not manual SQL. Everything below is
-- idempotent (`ADD COLUMN IF NOT EXISTS`), so the rerun is safe on a database that already has it.
--
-- ⚠️ AND version-map.yaml's mcphub VALUE MUST MOVE TO THIS FILE'S NUMBER IN THIS SAME CHANGE, or the db-setup Job
-- resolves the previous target, finds the database already there, early-returns, and none of this arrives.
--
-- ⚠️ A CP GETS THIS ONLY WITH A RE-PINNED core-cp-scripts IMAGE built from a tree that holds it: the Job
-- and the Hub's version check both run that image's copy (mcp-hub-webserver values.yaml,
-- commonImages.cpScripts.tag). The re-pin is its own PR: tibco/tp-helm-charts#11501 re-pins to window B's single
-- rebuild, which carries 1..13.
--
-- ATOMICITY: wrapped in an explicit transaction — postgres-helper.bash runs an upgrade file with
-- ON_ERROR_STOP=1 but WITHOUT --single-transaction.
BEGIN;

ALTER TABLE GATEWAY_SNAPSHOTS ADD COLUMN IF NOT EXISTS EFFECTIVE_HASH TEXT;

ALTER TABLE GATEWAY_SNAPSHOTS ADD COLUMN IF NOT EXISTS ERROR TEXT;

ALTER TABLE GATEWAY_SNAPSHOTS ADD COLUMN IF NOT EXISTS DETAIL TEXT;

-- UPDATE, not INSERT. postgres-helper.bash reads the version with a bare
-- `SELECT VERSION FROM SCHEMA_VERSION` and whitespace-strips the result, so a second row would
-- collapse to "1011" at the version gate and break the upgrade loop's arithmetic.
UPDATE SCHEMA_VERSION SET VERSION = 11;

COMMIT;
