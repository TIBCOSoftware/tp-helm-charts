-- Copyright (c) 2026. Cloud Software Group, Inc.
-- This file is subject to the license terms contained
-- in the license file that is distributed with this file.

-- Schema version 12 (PCP-25748) — what the Hub's MCP section of the tp-ai-gateway driver stores:
--   * CP_SERVERS.CREDENTIAL_SECRET_NAME — the NAME of the Secret that holds a mcp/B server's upstream
--     credential (pm ruling 2026-10-25: a typed column, never the token);
--   * CP_SERVERS.CREDENTIAL_HEADER — the header that Secret's value is sent in, instead of
--     `Authorization: Bearer` (optional);
--   * OAUTH_JWKS_CACHE — the JWKS the Hub fetched for an OAuth issuer on behalf of ONE gateway, with the
--     issuer's max-age, so a snapshot can carry it inline (snapshot v1.1 takes `jwksInline`, never a URL).
-- Additive only: no existing row or column changes.
--
-- WHY A NEW FILE (12) — 1-up.sql … 8-up.sql are merged to main, and hub images built from main already
-- bake them. The fold-instead-of-add rule applies only to a migration still on an UNMERGED PR, and editing a
-- merged one would brick every SELF-APPLY install that already ran it (tp-mcp-hub's pg-migrate.ts records
-- each applied migration's sha256 and refuses to start when those bytes change) and would fail silently on a
-- CP install (manageDbSchema sees the version already at target and the edited bytes never arrive).
--
-- ⚠️ NUMBER 12, CLAIMED AT MERGE. 9 (#11251, CP_SERVERS.AUTH_OWNER), 10 (#11242, GATEWAYS.CAPABILITIES and
-- GATEWAY_SNAPSHOTS) and 11 (#11544, three GATEWAY_SNAPSHOTS columns) merge before it, in the same window. This
-- file was written as 15 and renumbered when that order was set; its statements did not change. The upgrade
-- loop runs every version in turn, so 12 needs 9-11 on main first (migration-invariants.bats invariant 10,
-- which #11242 adds, fails a tree with a hole below its highest number). If this merges out of order it is
-- RENUMBERED, together with the SQLite side's PENDING entries in tp-mcp-hub's schema-parity.test.ts and the
-- version-map.yaml and metadata.bash values below.
--
-- ─────────────────────────────────────────────────────────────────────────────────────────
-- CREDENTIAL_SECRET_NAME — a RECORDED IDENTITY, not a secret and not a convention.
-- A tp-ai-gateway takes an upstream credential only as a reference: a Secret mounted in the operator's MCP
-- secrets directory, named in the snapshot as `{kind: "secret", name}`. The Hub never holds the token of such a
-- server (its stored upstream tokens never reach the data plane), so what it records is the Secret's NAME, in
-- a column of its own. A typed column is what makes the write-time rule checkable at all: "a token given
-- instead of a name" cannot be told from a name in a column that holds either (`abc123` is a valid Secret
-- name), and a rule that cannot fail is no rule.
--
-- ⚠️ ANY CLEANUP OF THAT SECRET KEYS ON THIS STORED NAME (pm ruling 2026-10-25, class C27), NEVER ON A NAMING
-- CONVENTION such as "<server>-token". A convention names a Secret the operator never made, and a cleanup by it
-- could delete one somebody else did. The Hub's renderer sends this value exactly as stored, and leaves a server
-- out, with a named reason, when it is missing; it never derives one.
--
-- ⚠️ NULLABLE WITH NO DEFAULT, deliberately. NULL means "no Secret referenced" (a server with no credential, or
-- one on a gateway that is not a tp-ai-gateway). A default would record a name on every row whose writer said
-- nothing.
--
-- ⚠️ NOT A SECRET COLUMN. The value is a NAME, so it must stay out of tp-mcp-hub's secret-columns.ts (both
-- registries): encrypting it would make it unqueryable and hide from the operator the very name a cleanup keys
-- on. CP_SERVERS.TOKEN and .HEADERS remain the only credential columns.
--
-- CREDENTIAL_HEADER — a header NAME (never a value), nullable with no default, for the same reason. The Hub
-- refuses at write time any name the gateway shows in its trace or refuses (lib/mcp-snapshot/forbidden-headers.ts,
-- 28 names, checked against the gateway's published schema).
--
-- ─────────────────────────────────────────────────────────────────────────────────────────
-- OAUTH_JWKS_CACHE, column by column:
--   * DP_ID → GATEWAYS(ID) ON DELETE CASCADE — the shape SYNC_HISTORY, GATEWAY_SNAPSHOTS and every other
--     per-gateway table uses. ⚠️ A CHILD OF THE GATEWAY, DELIBERATELY, and not a row space shared by issuer:
--     one gateway's failed or poisoned fetch can never reach another gateway's snapshot, a deleted gateway
--     leaves no cache behind, and the Hub's tenancy matrix (tp-mcp-hub lib/scope-clause.ts) classifies it
--     `child` with no new tenant-blind shared table. tp-mcp-hub lists it on MULTI_TENANT_TABLES.
--   * ISSUER_URL — the issuer exactly as a Virtual Server's oauth_config stores it (the snapshot compares it as
--     written). With DP_ID, the primary key: one row per (gateway, issuer).
--   * JWKS_URI — where it was fetched from (the issuer's discovery document).
--   * JWKS — the JWKS as compact JSON text. NULL until a fetch succeeds.
--   * MAX_AGE_SECONDS — the issuer's cache max-age. The Hub clamps it to [5 min, 1 h] (1 h when absent) to get
--     its refresh period; a stored value is the issuer's own, never the clamped one.
--   * FETCHED_AT — when the cached JWKS was fetched successfully (ISO-8601 TEXT). ATTEMPTED_AT — when a fetch was
--     last attempted, successful or not. LAST_ERROR — a CODE (never a response body): NULL after a success, a fetch
--     code after a failure, and `in_flight` from the moment a refresh BEGINS until it records what it found (the Hub
--     records an attempt BEFORE it fetches: tp-mcp-hub lib/oauth-jwks-cache.ts). A refresh that died between the two
--     writes leaves `in_flight`, which counts as a failed attempt. No CHECK constraint holds the codes: the Hub
--     validates what it writes (its closed list of fetch codes, and `in_flight`). A snapshot leaves out a Virtual
--     Server whose JWKS is older than twice the period since FETCHED_AT, or whose last attempt after FETCHED_AT failed
--     or is unresolved and the refresh was due (tp-mcp-hub lib/mcp-snapshot/jwks-state.ts), so a key an issuer has
--     rotated out stops being trusted.
--   * UPDATED_AT — ISO-8601 TEXT, the GATEWAY_SNAPSHOTS.CREATED_AT default; plus the house audit columns and
--     triggers.
--
-- SQLITE MIRROR: tp-mcp-hub backend/src/sqlite-schema-mcp-b.ts, in the same change (tibco/tp-mcp-hub#1678).
-- schema-parity resolves postgres from HELM_CHARTS_SQL_REF=main, so the hub lists these three objects as PENDING
-- (backend/tests/schema-parity.test.ts) until this file is on main; that entry fails the moment it lands, so it
-- has to be removed then. Until it lands the Hub reads and writes the two CP_SERVERS columns only through
-- lib/column-capability.ts, so a Postgres without them behaves as before: a mcp/B server write that needs them is
-- refused with a named code, and nothing else changes.
--
-- ⚠️ A DATABASE DRIVEN TO VERSION 12 BY AN IMAGE THAT LACKS THIS FILE WILL NOT SELF-REPAIR. The trap 2/3/4/5/6-up.sql
-- each document: upgradeDBSchema early-returns on "already at the required version", so a later image carrying
-- this file never runs it. The repair is the chart flag `rerunCurrentUpgrade: true` on mcp-hub-webserver for one
-- upgrade, not manual SQL. Everything below is idempotent, so the rerun is safe on a database that already has it.
--
-- ⚠️ AND version-map.yaml's mcphub VALUE MUST MOVE 11 → 12 IN THIS SAME CHANGE, or the db-setup Job resolves
-- target=11, sees current=11, early-returns, and none of this arrives.
--
-- ATOMICITY: wrapped in an explicit transaction — postgres-helper.bash runs an upgrade file with ON_ERROR_STOP=1
-- but WITHOUT --single-transaction.
BEGIN;

ALTER TABLE CP_SERVERS ADD COLUMN IF NOT EXISTS CREDENTIAL_SECRET_NAME TEXT;

ALTER TABLE CP_SERVERS ADD COLUMN IF NOT EXISTS CREDENTIAL_HEADER TEXT;

CREATE TABLE IF NOT EXISTS OAUTH_JWKS_CACHE (
    DP_ID           VARCHAR(255)  NOT NULL REFERENCES GATEWAYS(ID) ON DELETE CASCADE,
    ISSUER_URL      TEXT          NOT NULL,
    JWKS_URI        TEXT,
    JWKS            TEXT,
    MAX_AGE_SECONDS INTEGER,
    FETCHED_AT      TEXT,
    ATTEMPTED_AT    TEXT,
    LAST_ERROR      TEXT,

    UPDATED_AT    TEXT          NOT NULL DEFAULT to_char(now() AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS.MS"Z"'),
    CREATED_TIME  BIGINT,
    MODIFIED_TIME BIGINT,
    CREATED_BY    VARCHAR(255),
    MODIFIED_BY   VARCHAR(255),

    CONSTRAINT OAUTH_JWKS_CACHE_PKEY PRIMARY KEY (DP_ID, ISSUER_URL)
);

DROP TRIGGER IF EXISTS SET_CREATED_BY ON OAUTH_JWKS_CACHE;
CREATE TRIGGER SET_CREATED_BY BEFORE INSERT ON OAUTH_JWKS_CACHE FOR EACH ROW EXECUTE PROCEDURE TRIGGER_SET_MODIFIER();
DROP TRIGGER IF EXISTS SET_MODIFIED_BY ON OAUTH_JWKS_CACHE;
CREATE TRIGGER SET_MODIFIED_BY BEFORE UPDATE ON OAUTH_JWKS_CACHE FOR EACH ROW EXECUTE PROCEDURE TRIGGER_SET_MODIFIER();
DROP TRIGGER IF EXISTS SET_CREATED_TIME ON OAUTH_JWKS_CACHE;
CREATE TRIGGER SET_CREATED_TIME BEFORE INSERT ON OAUTH_JWKS_CACHE FOR EACH ROW EXECUTE PROCEDURE TRIGGER_SET_CREATED_TIME();
DROP TRIGGER IF EXISTS SET_MODIFIED_TIME ON OAUTH_JWKS_CACHE;
CREATE TRIGGER SET_MODIFIED_TIME BEFORE UPDATE ON OAUTH_JWKS_CACHE FOR EACH ROW EXECUTE PROCEDURE TRIGGER_SET_MODIFIED_TIME();

-- UPDATE, not INSERT. postgres-helper.bash reads the version with a bare
-- `SELECT VERSION FROM SCHEMA_VERSION` and whitespace-strips the result, so a second row would
-- collapse to "1112" at the version gate and break the upgrade loop's arithmetic.
UPDATE SCHEMA_VERSION SET VERSION = 12;

COMMIT;
