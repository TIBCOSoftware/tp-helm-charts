-- Copyright (c) 2026. Cloud Software Group, Inc.
-- This file is subject to the license terms contained
-- in the license file that is distributed with this file.

-- Schema version 10 (PCP-25746) — the Hub foundation for tp-ai-gateway (the AI Gateway):
--   * GATEWAYS.CAPABILITIES — what a tp-ai-gateway row has enabled;
--   * GATEWAYS.ENGINE_SCHEMA_VERSION — the snapshot schema the gateway's engine accepts;
--   * GATEWAY_SNAPSHOTS — one row per configuration snapshot the Hub renders for a gateway
--     (Hub HLD §4.3: id, gateway, revision, object-graph hash, rendered hash, status, author,
--     created). It backs diff, rollback and audit ("what was running when").
-- Additive only: no existing row or column changes.
--
-- WHY A NEW FILE (10) — 1-up.sql … 8-up.sql are merged to main (9 is #11251, which merges
-- before this file; migration-invariants.bats invariant 10 keeps this one red until it does),
-- and hub images built from main already bake them. The fold-instead-of-add rule applies only
-- to a migration still on an UNMERGED PR. Editing a merged one would brick every SELF-APPLY
-- install that already ran it (tp-mcp-hub's pg-migrate.ts records each applied migration's
-- sha256 and refuses to start when those bytes change) and would fail silently on a CP install
-- (manageDbSchema sees the version already at target and the edited bytes never arrive).
--
-- ⚠️ NUMBER 10, CLAIMED AT MERGE: 8 (#11524, GATEWAYS.APPLY_SEQ) and 9 (#11251, CP_SERVERS.AUTH_OWNER)
-- are below it on main. This file was written as 8 and renumbered as other migrations took those
-- numbers first; its statements did not change. The upgrade loop runs every version in turn, so
-- 10 needs 9 on main first.
--
-- ─────────────────────────────────────────────────────────────────────────────────────────
-- CAPABILITIES — decision 2026-10-12 (int-project-mgmt ai-gateway/facts/decisions.md): one
-- deployment = ONE Hub gateway row. tp-ai-gateway is three-in-one (MCP, LLM, later API), uses
-- the single pair mcp/B (re-pointed from ContextForge + the IBM Rust data plane), and each row
-- records the capabilities it has enabled, ⊆ {mcp, llm, api}; phase 1 enables llm. Stored as a
-- JSON array of those names, the same TEXT-holds-JSON convention TAGS and INJECTABLE_HEADERS use.
--
-- ⚠️ NULLABLE WITH NO DEFAULT, BREAKING THE GATEWAYS HOUSE STYLE ON PURPOSE. Only an mcp/B row
-- carries a set. Every other product is single-purpose and stores NULL, because its traffic
-- class IS its business type. A default such as '["mcp"]' would be recorded on every row whose
-- writer omits the column — an llm row included — which is the hazard 4-up.sql describes for the
-- pair ("omitting the field records the default product"), one column over. The Hub writes this
-- column only through its pair policy (lib/gateway-pair-write.ts), which refuses an mcp/B create
-- that names no capability, and refuses a capability on any other pair.
--
-- ⚠️ NO CHECK CONSTRAINT, for the reason STATUS below gives: the Hub validates the set at its own
-- boundary against a registry it can evolve (GATEWAY_CAPABILITIES in lib/gateway-kind.ts).
--
-- ─────────────────────────────────────────────────────────────────────────────────────────
-- ENGINE_SCHEMA_VERSION — the snapshot schema version the gateway's ENGINE declares it accepts.
-- It is REPORTED by the gateway, never assumed by the Hub, so it follows 3-up.sql's REPORTED_*
-- rule: NULLABLE, no default, NULL = "has not reported". A default would make "never reported"
-- indistinguishable from "reported exactly the default". The column exists so the Hub can
-- refuse a snapshot schema the binary has not declared (gateway HLD), and that check must
-- treat NULL as "refuse", never as a default version. Nothing reads or writes it yet.
--
-- ─────────────────────────────────────────────────────────────────────────────────────────
-- GATEWAY_SNAPSHOTS, column by column:
--   * GATEWAY_ID → GATEWAYS(ID) ON DELETE CASCADE — the shape SYNC_HISTORY and every other
--     per-gateway table uses. A snapshot of a deleted gateway can be neither diffed nor rolled
--     back, and the audit record of the change itself goes to the audit sink (Elastic first,
--     decision 2026-10-12), not to this table.
--   * REVISION — the same token GATEWAYS.DESIRED_CONFIG_REVISION / APPLIED_CONFIG_REVISION
--     (5-up.sql) carry. The unique (GATEWAY_ID, REVISION) index is what joins a gateway's
--     issued and applied revisions to the snapshot behind them, so one revision can never name
--     two snapshots of the same gateway.
--   * OBJECT_GRAPH_HASH / RENDERED_HASH — hashes only, as the HLD specifies. A rollback that
--     needs the rendered body adds its own column in its own migration.
--   * STATUS NOT NULL DEFAULT 'pending' — 'pending' is the honest state of a snapshot that has
--     been rendered but not yet applied. ⚠️ Deliberately NOT constrained by a CHECK, for the
--     reason 5-up.sql gives for RUNTIME_HEALTH: the Hub validates the vocabulary at its own
--     boundary, and a CHECK here would make a new state a migration in a different repo from
--     the code that needs it.
--   * AUTHOR NOT NULL DEFAULT '' — who made the change. '' = not recorded (SYNC_HISTORY.USER_ID
--     uses the same convention).
--   * CREATED_AT — ISO-8601 TEXT, the SYNC_HISTORY default; plus the house audit columns and
--     triggers.
--
-- ⚠️ TENANT-BEARING. The table carries no SUBSCRIPTION_ID: the tenant is the owning gateway's,
-- reached through GATEWAY_ID. tp-mcp-hub denylists it from the generic /tables reader in CP
-- mode (routes/utm-rest.ts MULTI_TENANT_TABLES) in the same change.
--
-- SQLITE MIRROR: tp-mcp-hub backend/src/sqlite-schema.ts, in the same change (tibco/tp-mcp-hub
-- #1391). schema-parity resolves postgres from HELM_CHARTS_SQL_REF=main, so the hub lists these
-- three objects as PENDING (backend/tests/schema-parity.test.ts) until this file is on main; that
-- entry fails the moment it lands, so it has to be removed then.
--
-- ⚠️ A DATABASE DRIVEN TO VERSION 10 BY AN IMAGE THAT LACKS THIS FILE WILL NOT SELF-REPAIR.
-- The trap 2/3/4/5/6-up.sql each document: upgradeDBSchema early-returns on "already at the
-- required version", so a later image carrying this file never runs it. The repair is the chart
-- flag `rerunCurrentUpgrade: true` on mcp-hub-webserver for one upgrade, not manual SQL.
-- Everything below is idempotent, so the rerun is safe on a database that already has it.
--
-- ⚠️ AND version-map.yaml's mcphub VALUE MUST MOVE 9 → 10 IN THIS SAME CHANGE, or the db-setup
-- Job resolves target=9, sees current=9, early-returns, and none of this arrives.
--
-- ATOMICITY: wrapped in an explicit transaction — postgres-helper.bash runs an upgrade file
-- with ON_ERROR_STOP=1 but WITHOUT --single-transaction.
BEGIN;

ALTER TABLE GATEWAYS ADD COLUMN IF NOT EXISTS CAPABILITIES TEXT;

ALTER TABLE GATEWAYS ADD COLUMN IF NOT EXISTS ENGINE_SCHEMA_VERSION TEXT;

CREATE TABLE IF NOT EXISTS GATEWAY_SNAPSHOTS (
    ID                VARCHAR(255)  NOT NULL,
    GATEWAY_ID        VARCHAR(255)  NOT NULL REFERENCES GATEWAYS(ID) ON DELETE CASCADE,
    REVISION          TEXT          NOT NULL,
    OBJECT_GRAPH_HASH TEXT          NOT NULL,
    RENDERED_HASH     TEXT          NOT NULL,
    STATUS            TEXT          NOT NULL DEFAULT 'pending',
    AUTHOR            TEXT          NOT NULL DEFAULT '',

    CREATED_AT    TEXT          NOT NULL DEFAULT to_char(now() AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS.MS"Z"'),
    CREATED_TIME  BIGINT,
    MODIFIED_TIME BIGINT,
    CREATED_BY    VARCHAR(255),
    MODIFIED_BY   VARCHAR(255),

    CONSTRAINT GATEWAY_SNAPSHOTS_PKEY PRIMARY KEY (ID)
);

CREATE UNIQUE INDEX IF NOT EXISTS IDX_GATEWAY_SNAPSHOTS_GATEWAY_REVISION ON GATEWAY_SNAPSHOTS (GATEWAY_ID, REVISION);
CREATE INDEX IF NOT EXISTS IDX_GATEWAY_SNAPSHOTS_GATEWAY_CREATED ON GATEWAY_SNAPSHOTS (GATEWAY_ID, CREATED_AT);

DROP TRIGGER IF EXISTS SET_CREATED_BY ON GATEWAY_SNAPSHOTS;
CREATE TRIGGER SET_CREATED_BY BEFORE INSERT ON GATEWAY_SNAPSHOTS FOR EACH ROW EXECUTE PROCEDURE TRIGGER_SET_MODIFIER();
DROP TRIGGER IF EXISTS SET_MODIFIED_BY ON GATEWAY_SNAPSHOTS;
CREATE TRIGGER SET_MODIFIED_BY BEFORE UPDATE ON GATEWAY_SNAPSHOTS FOR EACH ROW EXECUTE PROCEDURE TRIGGER_SET_MODIFIER();
DROP TRIGGER IF EXISTS SET_CREATED_TIME ON GATEWAY_SNAPSHOTS;
CREATE TRIGGER SET_CREATED_TIME BEFORE INSERT ON GATEWAY_SNAPSHOTS FOR EACH ROW EXECUTE PROCEDURE TRIGGER_SET_CREATED_TIME();
DROP TRIGGER IF EXISTS SET_MODIFIED_TIME ON GATEWAY_SNAPSHOTS;
CREATE TRIGGER SET_MODIFIED_TIME BEFORE UPDATE ON GATEWAY_SNAPSHOTS FOR EACH ROW EXECUTE PROCEDURE TRIGGER_SET_MODIFIED_TIME();

-- UPDATE, not INSERT. postgres-helper.bash reads the version with a bare
-- `SELECT VERSION FROM SCHEMA_VERSION` and whitespace-strips the result, so a second row would
-- collapse to "910" at the version gate and break the upgrade loop's arithmetic.
UPDATE SCHEMA_VERSION SET VERSION = 10;

COMMIT;
