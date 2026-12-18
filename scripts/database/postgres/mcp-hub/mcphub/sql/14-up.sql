-- Copyright (c) 2026. Cloud Software Group, Inc.
-- This file is subject to the license terms contained
-- in the license file that is distributed with this file.

-- Schema version 14 (PCP-26328) — CP_GATEWAY_TOMBSTONES: the gateway objects a data plane removed
-- through the Hub. A push removes a gateway server only when a row here says this data plane
-- removed it. Additive only: no existing row or column changes.
--
-- Column by column:
--   * DP_ID — the data plane (GATEWAYS.ID). Deliberately NO foreign key: a record outlives its
--     gateway row.
--   * KIND — 'server' (PCP-26328). 'gateway', 'prompt', 'resource' and 'tool' are reserved for
--     PCP-26345, so that ticket needs no schema version of its own.
--   * GATEWAY_ENTITY_ID — the object's id as the gateway lists it, in the Hub's canonical form for
--     its kind (for 'server', 32 lower-case hex characters). No format CHECK: the form is per kind.
--   * TARGET — a digest of the Hub's own record of the gateway target at removal time. A record
--     applies only to that target.
--   * REASON — why the Hub removed it: 'deleted', 'force' or 'import_removed'; 'fence' marks a
--     record kept only to hold the id back from reuse while a removal of it may still complete, never
--     a removal to act on.
--   * STATE / STATE_CHANGED_AT — 'idle', 'deleting' or 'in_doubt', and when it last changed: the
--     Hub's fence around a DELETE it has sent.
--   * FENCE_UNTIL — until when the id is held back from reuse because a removal of it may still
--     complete; only ever raised. Written by a later Hub release; part of this file so the table ships
--     once, with no second migration.
--   * CREATED_AT — when the record was first written.
--   Timestamps are ISO-8601 TEXT written by the Hub, the convention of this schema and of its SQLite
--   mirror; plus the house audit columns and triggers.
--
-- ⚠️ CHECK CONSTRAINTS ON KIND, REASON AND STATE, unlike the vocabularies 5-up.sql and 10-up.sql
-- leave unconstrained. These values gate the Hub's removals, so a value outside the set must fail
-- the write rather than be stored (the architect's sign-off on this table). A new kind, reason or
-- state is therefore a migration here, in the same change as the Hub code that writes it.
--
-- ⚠️ TENANT-BEARING. The table carries no SUBSCRIPTION_ID: the tenant is the data plane's, reached
-- through DP_ID. tp-mcp-hub denylists it from the generic /tables reader in CP mode
-- (routes/utm-rest.ts MULTI_TENANT_TABLES) in the same change.
--
-- WHY A NEW FILE (14) — 1-up.sql … 8-up.sql are merged and pinned in released-migrations.txt, and 9
-- to 13 are claimed ahead of this file. Editing a merged migration bricks every SELF-APPLY install
-- that already ran it (tp-mcp-hub pg-migrate.ts records each applied file's sha256 and refuses to
-- start when the bytes change) and never reaches an upgraded CP (manageDbSchema sees the version
-- already at target).
--
-- ⚠️ NUMBER 14, CLAIMED AT MERGE: 9 to 13 (window B) are below it. This file was written as 13 and
-- renumbered as the numbers were set; its statements did not change. The upgrade loop runs every
-- version in turn, so 14 needs 9 to 13 on main first. Whichever merges later re-syncs metadata.bash
-- and version-map.yaml with main: keep every paragraph, and take the higher numbers.
--
-- ⚠️ version-map.yaml's mcphub VALUE MOVES TO 14 IN THIS SAME CHANGE (the existing "1.20.0" key;
-- never a new key). Left behind, the Job resolves the old target, early-returns, and the table never
-- arrives. Nothing fails: the Hub probes for the table (lib/column-capability.ts) and, while it is
-- absent, records no removal, so a server that a forced delete left on the gateway, or one that
-- comes back, is not removed by a later push: it is named in the push's warnings instead.
--
-- ⚠️ A CP GETS THIS TABLE ONLY WITH A RE-PINNED core-cp-scripts IMAGE built from a tree that carries
-- this file (tp-control-plane Secure CI, then commonImages.cpScripts.tag in mcp-hub-webserver
-- values.yaml), pinned before or with the Hub image that writes it. Until that pin moves, the Hub
-- runs with the table absent, as above.
--
-- ⚠️ A DATABASE DRIVEN TO VERSION 14 BY AN IMAGE THAT LACKS THIS FILE WILL NOT SELF-REPAIR, the trap
-- the earlier files document: upgradeDBSchema early-returns on "already at the required version".
-- The repair is the chart flag `rerunCurrentUpgrade: true` on mcp-hub-webserver for one upgrade, not
-- manual SQL. Everything below is idempotent, so the rerun is safe on a database that already has it.
--
-- SQLITE MIRROR: tp-mcp-hub backend/src/sqlite-schema-removal-records.ts (tibco/tp-mcp-hub#1651,
-- same ticket). Until this file is on tp-helm-charts main, tp-mcp-hub lists the table in
-- backend/tests/schema-parity.test.ts PENDING_PG_TABLES. That entry fails the moment this file
-- lands, so it is removed then.
--
-- ATOMICITY: wrapped in an explicit transaction, because postgres-helper.bash runs an upgrade file
-- with ON_ERROR_STOP=1 but WITHOUT --single-transaction.

BEGIN;

CREATE TABLE IF NOT EXISTS CP_GATEWAY_TOMBSTONES (
    DP_ID             VARCHAR(255)  NOT NULL,
    KIND              TEXT          NOT NULL CHECK (KIND IN ('server', 'gateway', 'prompt', 'resource', 'tool')),
    GATEWAY_ENTITY_ID VARCHAR(255)  NOT NULL,
    TARGET            TEXT          NOT NULL,
    REASON            TEXT          NOT NULL CHECK (REASON IN ('deleted', 'force', 'import_removed', 'fence')),
    STATE             TEXT          NOT NULL DEFAULT 'idle' CHECK (STATE IN ('idle', 'deleting', 'in_doubt')),
    STATE_CHANGED_AT  TEXT          NOT NULL,
    FENCE_UNTIL       TEXT,
    CREATED_AT        TEXT          NOT NULL,

    CREATED_TIME  BIGINT,
    MODIFIED_TIME BIGINT,
    CREATED_BY    VARCHAR(255),
    MODIFIED_BY   VARCHAR(255),

    CONSTRAINT CP_GATEWAY_TOMBSTONES_PKEY PRIMARY KEY (DP_ID, KIND, GATEWAY_ENTITY_ID)
);

DROP TRIGGER IF EXISTS SET_CREATED_BY ON CP_GATEWAY_TOMBSTONES;
CREATE TRIGGER SET_CREATED_BY BEFORE INSERT ON CP_GATEWAY_TOMBSTONES FOR EACH ROW EXECUTE PROCEDURE TRIGGER_SET_MODIFIER();
DROP TRIGGER IF EXISTS SET_MODIFIED_BY ON CP_GATEWAY_TOMBSTONES;
CREATE TRIGGER SET_MODIFIED_BY BEFORE UPDATE ON CP_GATEWAY_TOMBSTONES FOR EACH ROW EXECUTE PROCEDURE TRIGGER_SET_MODIFIER();
DROP TRIGGER IF EXISTS SET_CREATED_TIME ON CP_GATEWAY_TOMBSTONES;
CREATE TRIGGER SET_CREATED_TIME BEFORE INSERT ON CP_GATEWAY_TOMBSTONES FOR EACH ROW EXECUTE PROCEDURE TRIGGER_SET_CREATED_TIME();
DROP TRIGGER IF EXISTS SET_MODIFIED_TIME ON CP_GATEWAY_TOMBSTONES;
CREATE TRIGGER SET_MODIFIED_TIME BEFORE UPDATE ON CP_GATEWAY_TOMBSTONES FOR EACH ROW EXECUTE PROCEDURE TRIGGER_SET_MODIFIED_TIME();

-- UPDATE, never INSERT — postgres-helper.bash reads the version with a bare single-value SELECT
-- and whitespace-strips it, so a second row would break the version gate.
UPDATE SCHEMA_VERSION SET VERSION = 14;

COMMIT;
