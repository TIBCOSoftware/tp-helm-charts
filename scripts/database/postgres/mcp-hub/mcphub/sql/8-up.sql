-- Copyright (c) 2026. Cloud Software Group, Inc.
-- This file is subject to the license terms contained
-- in the license file that is distributed with this file.

-- Schema version 8 (PCP-24764, PCP-27166) — the GATEWAYS side of the unified engine driver (tp-ai-gateway):
--   * GATEWAYS.APPLY_SEQ — the send counter (ID-K5): each send's transaction increments it under the row
--     lock, by compare-and-set. It orders a gateway's sends and the ids of its ledger rows.
--   * GATEWAYS.GATE_MARK_SEQ and GATE_MARK_REVISION (PCP-27166, PCP-27101-H0) — the generation gate's base pointer:
--     the mark the gateway holds, as last verified against this Hub's ledger. Schema only (see below).
-- Additive only: no existing row changes, apart from APPLY_SEQ starting at 0 on every gateway.
-- Spec: tp-mcp-hub docs/plan/PCP-24764-plan.md, section 10 item 2 and D4 (@518ce4210); for the gate mark, workspace-tibco
-- working/architecture/2026-10-25-pcp27101-generation-gate.md (@e466adaed), sections 1a, 2 and 5.
--
-- ⚠️ WHY 8 — main's next free number (main ends at 7-up.sql), claimed for this file (manager-hub, 2026-10-25). A number
-- goes to whichever migration PAIR is mergeable first: the migration together with its core-cp-scripts rebuild and
-- cpScripts.tag re-pin (the pm's rule). This file depends on CONTENT only: GATEWAYS, which 1-up.sql creates. If another
-- pair lands first, this file takes main's next number again: both file names, the SCHEMA_VERSION line in each,
-- metadata.bash and version-map.yaml's value move together. Any other number leaves a gap, and the upgrade loop, which
-- runs every version in turn, stops the db-setup Job at the missing file.
--
-- The ledger's own three columns, GATEWAY_SNAPSHOTS.EFFECTIVE_HASH, ERROR and DETAIL, are NOT in this file. Their table
-- comes from a migration that is not on main yet (tibco/tp-helm-charts#11242), and an ALTER on a missing table fails
-- the whole file. They are a separate migration, which follows that table.
--
-- ⚠️ NO GATEWAYS.EDIT_GEN. The plan also listed it here (D12 A2). The pm ruled on 2026-10-24 that it is
-- the same concept as HC-SYNC's config_rev, which HC-SYNC's own migration adds; this file does not add it.
--
-- ─────────────────────────────────────────────────────────────────────────────────────────
-- APPLY_SEQ — BIGINT NOT NULL DEFAULT 0. BIGINT, because SQLite's INTEGER is 64-bit and a ledger id pads
-- the counter to 12 digits; the driver reads it through Number(…) and refuses a value that is not a safe
-- non-negative integer. `ADD COLUMN … NOT NULL DEFAULT 0` fills every existing row with 0: a gateway that
-- has never been sent to starts its count there. (On PostgreSQL 11 and later this is a catalog-only change,
-- with no table rewrite.)
--
-- ⚠️ NO CHECK CONSTRAINT on APPLY_SEQ: the Hub validates its own values at its own boundary (the driver's
-- refusal above). The gate mark's pair CHECK below is a different kind of rule, and the one exception.
--
-- No new index: the Hub reads and locks a gateway row by its primary key.
--
-- GATE_MARK_SEQ, GATE_MARK_REVISION — the generation gate's base pointer B (PCP-27166, PCP-27101-H0): the mark the
-- gateway holds, as last verified against this Hub's ledger, as the send's APPLY_SEQ and its ledger REVISION
-- (`rev-<16 hex>`). NULL means none. SCHEMA ONLY: nothing reads or writes them
-- until 27101-H1, which writes B under the row lock by compare-and-set.
--   * BIGINT and TEXT, NULLABLE, NO DEFAULT: the types of what they point at, and NULL is the honest "no mark verified
--     yet" for every existing gateway (manager-aigw ruling, 2026-10-25).
--   * THE ONE CHECK IN THIS FILE (manager-aigw ruling, 2026-10-25): B is ONE value held in two columns, so it is never
--     half-set. That is not a vocabulary or a shape the Hub validates at its own boundary (the rule above): half a
--     pointer has no meaning anywhere, and a gate that read one would compare against nothing. The SQLite mirror carries
--     the same CHECK. Every existing row has both NULL, so adding it rejects nothing.
--   * NOT `GATEWAYS.APPLIED_CONFIG_REVISION`: that has two writers, the gateway's own `hello` among them (the design,
--     section 1a), so a gate based on it would pass after a restore.
--
-- SQLITE MIRROR: tp-mcp-hub backend/src/sqlite-schema-gateway-snapshots.ts (tibco/tp-mcp-hub#1659, merged 2026-10-25).
-- schema-parity lists the three as PENDING_PG_COLUMNS (backend/tests/schema-parity.test.ts) until this file
-- is on main; each entry fails the moment its column lands, so the PCP-24764 lane removes the three then.
--
-- ⚠️ A DATABASE DRIVEN TO THIS FILE'S VERSION BY AN IMAGE THAT LACKS THIS FILE WILL NOT SELF-REPAIR.
-- The trap 2- to 6-up.sql each document: upgradeDBSchema early-returns on "already at the required
-- version", so a later image carrying this file never runs it. The repair is the chart flag
-- `rerunCurrentUpgrade: true` on mcp-hub-webserver for one upgrade, not manual SQL. Everything below is
-- idempotent (`ADD COLUMN IF NOT EXISTS`, and the constraint skipped by its SQLSTATE), so the rerun is safe on a
-- database that already has it.
--
-- ⚠️ AND version-map.yaml's mcphub VALUE MUST MOVE TO THIS FILE'S NUMBER IN THIS SAME CHANGE, or the db-setup Job
-- resolves the previous target, finds the database already there, early-returns, and none of this arrives.
--
-- ⚠️ A CP GETS THIS ONLY WITH A RE-PINNED core-cp-scripts IMAGE built from a tree that holds it: the Job
-- and the Hub's version check both run that image's copy (mcp-hub-webserver values.yaml,
-- commonImages.cpScripts.tag). The rebuild (from main, after this file merges) and the re-pin PR are this migration's
-- PAIR: they land in the same window (the pm's rule, 2026-10-21), held together by manager-hub.
--
-- ATOMICITY: wrapped in an explicit transaction — postgres-helper.bash runs an upgrade file with
-- ON_ERROR_STOP=1 but WITHOUT --single-transaction.
BEGIN;

ALTER TABLE GATEWAYS ADD COLUMN IF NOT EXISTS APPLY_SEQ BIGINT NOT NULL DEFAULT 0;

ALTER TABLE GATEWAYS ADD COLUMN IF NOT EXISTS GATE_MARK_SEQ BIGINT;

ALTER TABLE GATEWAYS ADD COLUMN IF NOT EXISTS GATE_MARK_REVISION TEXT;

-- Idempotent like the rest: a re-run (rerunCurrentUpgrade, or this file after its down file) finds the constraint by its
-- name on GATEWAYS and skips it, caught by its SQLSTATE as 1-up.sql's UNIQUE constraints are.
DO $$ BEGIN
    ALTER TABLE GATEWAYS ADD CONSTRAINT GATEWAYS_GATE_MARK_WHOLE
        CHECK ((GATE_MARK_SEQ IS NULL) = (GATE_MARK_REVISION IS NULL));
EXCEPTION WHEN duplicate_object THEN NULL;
END $$;

-- UPDATE, not INSERT. postgres-helper.bash reads the version with a bare
-- `SELECT VERSION FROM SCHEMA_VERSION` and whitespace-strips the result, so a second row would
-- collapse to "78" at the version gate and break the upgrade loop's arithmetic.
UPDATE SCHEMA_VERSION SET VERSION = 8;

COMMIT;
