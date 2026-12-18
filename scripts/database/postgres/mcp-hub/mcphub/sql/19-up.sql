-- Copyright (c) 2026. Cloud Software Group, Inc.
-- This file is subject to the license terms contained
-- in the license file that is distributed with this file.

-- Schema version 19 (PCP-27171 S1) — AI_GATEWAY_TOKEN_REVOCATIONS, the Hub's durable record of each tp-ai-gateway's
-- token deny-list. A tp-ai-gateway REPLACES its deny-list with each one it accepts (tp-ai-gateway ADR 0025 §9), so the
-- Hub sends the WHOLE list in every 1.3 document, and this table is where that list is kept. New table only: no existing
-- table or column changes.
-- Plan: PCP-27171 S1 (the engineering plan signed 2026-10-30; the Hub half is tibco/tp-mcp-hub#1892).
--
-- Column by column:
--   * GATEWAY_ID — the gateway whose list the row is in.
--   * KIND — 'jti' (one token) or 'sub' (every credential of a subject issued before REVOKED_BEFORE).
--   * VALUE — the `jti` or the subject AS THE TOKEN CARRIES IT, never an id the Hub or the gateway derives (the pm's
--     keyhash ruling, 2026-10-28: a derived id changes when its secret rotates, and the deny then matches nothing).
--     256: the most the gateway takes in one entry (1 to 256 characters).
--   * REVOKED_BEFORE — seconds since the epoch, for 'sub'; NULL for 'jti'.
--   * DROP_AFTER — seconds since the epoch: from this time on a send leaves the entry out (its token has expired);
--     NULL keeps it until it is removed.
--   * REVOKED_AT, REVOKED_BY — when, and by whom.
--
-- THE SHAPE:
--   * A CHILD OF ONE GATEWAY: GATEWAY_ID → GATEWAYS(ID) ON DELETE CASCADE, as the LLM store's tables (15-up.sql). A
--     gateway's delete removes its list.
--   * The key is (GATEWAY_ID, KIND, VALUE): the gateway refuses a `jti` or a `sub` listed twice, and the whole document
--     with it. The key also serves the one read, a gateway's rows.
--   * Times on the wire are whole seconds (BIGINT); REVOKED_AT is TEXT with SYNC_HISTORY's default, as 15-up.sql's.
--   * ⚠️ NO CHECK CONSTRAINT: the Hub validates its own vocabulary at its own boundary (8-up.sql's rule). Its reader
--     refuses a row outside it, and answers no list rather than a list without that row.
--
-- ⚠️ WHY 19, AND WHEN IT MERGES: main's next number (18 is PCP-27232, tibco/tp-helm-charts#11824; 17 is PCP-27230 T0,
-- tibco/tp-helm-charts#11657). The pm's hold of 2026-10-30 ("merges only after the 1.23 cut", schema window C closed
-- at 17) is superseded: the owner named PCP-27171 for main on 2026-11-09, and 1.23 is not cut, so this file reaches 1.23.
-- Numbers are claimed at merge: if another migration lands first, this one takes main's next number, and both file
-- names, the SCHEMA_VERSION line in each, metadata.bash and version-map.yaml's value move together, with the
-- PENDING_PG_TABLES entry in tp-mcp-hub's backend/tests/schema-parity.test.ts. It depends on CONTENT only: GATEWAYS.
--
-- WITHOUT THIS FILE (any Postgres before it) a Hub with token revocation on answers by name, never with a 42P01: its
-- revocation source asks, outside any transaction, whether the table is there, and while none of it is, it answers that
-- the store is not on this database (tp-mcp-hub backend/src/engine-drivers/tp-ai-gateway/production-revocations.ts):
-- no gateway is armed, and an armed one is sent nothing, with the scale-to-0 alert only when what it may be serving
-- carries token revocations. With the switch off nothing reads the table.
--
-- SQLITE MIRROR: tp-mcp-hub backend/src/sqlite-schema-token-revocations.ts (PCP-27171 S1, tibco/tp-mcp-hub#1892): the
-- same table, column for column. ⚠️ THE HUB'S HALF MERGED FIRST: the table carries GATEWAY_ID, so once tp-mcp-hub's pin
-- (.github/helm-charts-sql-ref) reaches this file, its tenant-bearing invariant counts it, and MULTI_TENANT_TABLES
-- already names it. The Hub companion that moves the pin removes the PENDING_PG_TABLES entry in the same change.

BEGIN;

CREATE TABLE IF NOT EXISTS AI_GATEWAY_TOKEN_REVOCATIONS (
    GATEWAY_ID      VARCHAR(255)  NOT NULL REFERENCES GATEWAYS(ID) ON DELETE CASCADE,
    KIND            VARCHAR(3)    NOT NULL,
    VALUE           VARCHAR(256)  NOT NULL,
    REVOKED_BEFORE  BIGINT,
    DROP_AFTER      BIGINT,
    REVOKED_AT      TEXT          NOT NULL DEFAULT to_char(now() AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS.MS"Z"'),
    REVOKED_BY      TEXT          NOT NULL DEFAULT '',

    CONSTRAINT AI_GATEWAY_TOKEN_REVOCATIONS_PKEY PRIMARY KEY (GATEWAY_ID, KIND, VALUE)
);

-- UPDATE, not INSERT. postgres-helper.bash reads the version with a bare
-- `SELECT VERSION FROM SCHEMA_VERSION` and whitespace-strips the result, so a second row would
-- collapse to "1819" at the version gate and break the upgrade loop's arithmetic.
UPDATE SCHEMA_VERSION SET VERSION = 19;

COMMIT;
