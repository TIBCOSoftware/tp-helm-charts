-- Copyright (c) 2026. Cloud Software Group, Inc.
-- This file is subject to the license terms contained
-- in the license file that is distributed with this file.

-- Schema version 15 (PCP-24764, slice S6) — the LLM store, which the tp-ai-gateway driver's `llm` section renders:
--   * LLM_PROVIDERS — a gateway's provider connections: the type's non-secret settings, and its credential as a
--     REFERENCE in the snapshot's own shape, never a value.
--   * LLM_MODELS — the models (deployments) a provider serves: the public name, the upstream model, the visibility.
--   * LLM_CLIENT_KEYS — a client key as its verifier only (`sha256:` + 64 hex; the key itself is shown once and never
--     stored), with the models it may call and its budgets.
--   * LLM_KEY_REVOCATIONS — every verifier ever revoked on the gateway, unbounded: a revoked verifier is never stored
--     as a key again, and the newest 1,000 travel in each document's `revocations`.
--   * LLM_GATEWAY_POLICIES — the gateway's policy card (versioned JSON); no row is the floor alone.
-- New tables only: no existing table or column changes.
-- Spec: tp-mcp-hub docs/plan/PCP-24764-s6-plan.md, section 5, the table of columns, keys and indexes (@591b77632).
--
-- ⚠️ WHY 15 — window C's number for this change (PCP-25746, which owns the window's numbers, the core-cp-scripts
-- rebuild, the re-pin and the merge order). 9 to 14 are other changes' numbers and merge first
-- (14 is PCP-26328's CP_GATEWAY_TOMBSTONES, tibco/tp-helm-charts#11507; this change held 14 before it and was renumbered). The upgrade loop runs
-- every version in turn, so a tree that holds 15 without them stops the db-setup Job at the first missing file, and
-- tp-mcp-hub's self-apply runner refuses to create the gap (backend/src/pg-migrate.ts, PCP-26153). This file depends
-- on CONTENT only: GATEWAYS, which 1-up.sql creates. If the order changes, it takes its new number: both file names,
-- the SCHEMA_VERSION line in each, metadata.bash and version-map.yaml's value move together, with the five
-- PENDING_PG_TABLES entries in tp-mcp-hub's backend/tests/schema-parity.test.ts.
--
-- ─────────────────────────────────────────────────────────────────────────────────────────
-- THE SHAPE:
--   * EVERY TABLE IS A CHILD OF ONE GATEWAY: GATEWAY_ID → GATEWAYS(ID) ON DELETE CASCADE, the domain model's
--     isolation boundary. A gateway's delete removes its LLM rows. LLM_KEY_REVOCATIONS lives and dies with its
--     gateway: the Hub never deletes from it, so that cascade is the only thing that removes a row.
--   * ⚠️ LLM_MODELS.PROVIDER_ID HAS NO CASCADE, and no ON DELETE clause at all: the default, NO ACTION. The writer
--     refuses to delete a provider a model still names (409 `llm_in_use`), so no model disappears behind an operator.
--     A gateway's delete is not refused by it: that statement's cascades remove the providers and their models
--     together, and a NO ACTION foreign key is checked at the end of the statement.
--   * Ids and references are VARCHAR(255), as in 1-up.sql; JSON is TEXT; the actor columns (CREATED_BY, REVOKED_BY,
--     UPDATED_BY) are TEXT, since an actor id is not the writer's to bound.
--   * ⚠️ EVERY OTHER VARCHAR WIDTH IS THE WRITER'S BOUND. tp-mcp-hub backend/src/lib/llm-store/tables.ts
--     (LLM_COLUMN_WIDTHS) records the same number for each of those nine columns, and the writer accepts no longer
--     value: free text past its width is refused by name, a name is an `ident` (at most 63), a type or a visibility
--     comes from a fixed list, and a verifier is always 71. So Postgres never sees one. Free text is counted in
--     UTF-16 code units, never fewer than the characters VARCHAR(n) counts. Change a width here only together with
--     that map.
--   * Timestamps are TEXT with SYNC_HISTORY's default, `to_char(now() AT TIME ZONE 'UTC', …)`: ISO-8601 UTC with
--     milliseconds, the form the writer's own `toISOString()` writes and the SQLite mirror's default gives, so all
--     three sort as one. ⚠️ THE DEFAULTS ARE LOAD-BEARING: the writer inserts rows without CREATED_AT, UPDATED_AT
--     and REVOKED_AT, so a column without its default would fail every such insert as NOT NULL.
--   * ⚠️ NO CHECK CONSTRAINT: the Hub validates its own vocabulary at its own boundary (8-up.sql's rule). Nothing here
--     holds a provider type, a visibility or a JSON shape; the writer's rules do, before anything is written.
--   * ⚠️ NO HOUSE AUDIT COLUMNS (CREATED_TIME, MODIFIED_TIME, MODIFIED_BY) AND NO SET_* TRIGGERS, unlike 1-up.sql's
--     tables. The spec gives none, and TRIGGER_SET_MODIFIER would be wrong here, not merely redundant: on INSERT it
--     overwrites CREATED_BY from the `cp.userId` setting, while LLM_CLIENT_KEYS.CREATED_BY is the actor the writer
--     records; and it writes MODIFIED_BY, which these tables do not have.
--   * No column can hold a credential value or a client key: CREDENTIAL is a reference, KEY_HASH a verifier.
--
-- WITHOUT THIS FILE (any Postgres before it) a Hub with MCPHUB_ENABLE_LLM_GATEWAY on answers by name, never with a
-- 42P01: the writer and the `llm` section probe all five tables, every column, before they touch one (tp-mcp-hub
-- backend/src/lib/llm-store/presence.ts); a writer operation is refused `llm_store_unavailable` (503) and the section
-- refuses to build. With the flag off nothing reads or writes them at all, so there the tables this file adds stay
-- empty and untouched.
--
-- SQLITE MIRROR: tp-mcp-hub backend/src/sqlite-schema-llm-store.ts (PCP-24764 S6-A, @591b77632): the same five
-- tables, column for column, and the same index names in lower case. schema-parity lists the five as
-- PENDING_PG_TABLES (backend/tests/schema-parity.test.ts) while the SQL the Hub's CI reads lacks them. That SQL is the
-- commit of this repo pinned in tp-mcp-hub's .github/helm-charts-sql-ref (tibco/tp-mcp-hub#1803), not this repo's
-- main, so merging this file changes no Hub CI run. Each entry fails the moment the pin reaches a commit that holds its
-- table: the window's step-3 Hub companion, which moves the pin, removes the five in the same change.
-- ⚠️ THE HUB'S HALF MERGED FIRST. Each table carries GATEWAY_ID, so once the pin reaches this file, the tenant-bearing
-- invariant in tp-mcp-hub's backend/tests/utm-rest.test.ts (PCP-22828, which reads the same pinned SQL) counts it as
-- tenant-bearing and fails unless the Hub's MULTI_TENANT_TABLES names it. S6-A put the five there, so the companion
-- that moves the pin stays green.
--
-- ⚠️ A DATABASE DRIVEN TO THIS FILE'S VERSION BY AN IMAGE THAT LACKS THIS FILE WILL NOT SELF-REPAIR.
-- The trap 2- to 8-up.sql each document: upgradeDBSchema early-returns on "already at the required
-- version", so a later image carrying this file never runs it. The repair is the chart flag
-- `rerunCurrentUpgrade: true` on mcp-hub-webserver for one upgrade, not manual SQL. Everything below is
-- idempotent (`CREATE TABLE IF NOT EXISTS` with each table's constraints declared inside it, and
-- `CREATE INDEX IF NOT EXISTS`), so the rerun is safe on a database that already has them.
--
-- ⚠️ AND version-map.yaml's mcphub VALUE MUST MOVE TO THIS FILE'S NUMBER IN THIS SAME CHANGE, or the db-setup Job
-- resolves the previous target, finds the database already there, early-returns, and none of this arrives.
--
-- ⚠️ A CP GETS THIS ONLY WITH A RE-PINNED core-cp-scripts IMAGE built from a tree that holds it: the Job
-- and the Hub's version check both run that image's copy (mcp-hub-webserver values.yaml,
-- commonImages.cpScripts.tag). The rebuild (from main, after this file merges) and the re-pin PR are this migration's
-- PAIR: they land in the same window (the pm's rule, 2026-10-21), held together by PCP-25746.
--
-- ATOMICITY: wrapped in an explicit transaction — postgres-helper.bash runs an upgrade file with
-- ON_ERROR_STOP=1 but WITHOUT --single-transaction.
BEGIN;

-- A gateway's provider connections: the snapshot's `providers[]`.
CREATE TABLE IF NOT EXISTS LLM_PROVIDERS (
    ID          VARCHAR(255)  NOT NULL,
    GATEWAY_ID  VARCHAR(255)  NOT NULL REFERENCES GATEWAYS(ID) ON DELETE CASCADE,
    -- The snapshot's `providers[].name`, an `ident`; unique per gateway.
    NAME        VARCHAR(63)   NOT NULL,
    -- The provider type, from the gateway's list (the writer checks it).
    PROVIDER    VARCHAR(32)   NOT NULL,
    -- JSON: the type's non-secret fields.
    SETTINGS    TEXT          NOT NULL DEFAULT '{}',
    -- JSON: a REFERENCE in the snapshot's shape (kind `secret` with a name, or kind `gcp`), never a value.
    CREDENTIAL  TEXT          NOT NULL,

    CREATED_AT  TEXT          NOT NULL DEFAULT to_char(now() AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS.MS"Z"'),
    UPDATED_AT  TEXT          NOT NULL DEFAULT to_char(now() AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS.MS"Z"'),

    CONSTRAINT LLM_PROVIDERS_PKEY PRIMARY KEY (ID),
    CONSTRAINT LLM_PROVIDERS_GATEWAY_NAME_UQ UNIQUE (GATEWAY_ID, NAME)
);

-- The models (deployments) a provider serves: the snapshot's `models[]`.
CREATE TABLE IF NOT EXISTS LLM_MODELS (
    ID          VARCHAR(255)  NOT NULL,
    GATEWAY_ID  VARCHAR(255)  NOT NULL REFERENCES GATEWAYS(ID) ON DELETE CASCADE,
    -- NO ACTION, deliberately: see the header.
    PROVIDER_ID VARCHAR(255)  NOT NULL REFERENCES LLM_PROVIDERS(ID),
    -- The public name clients call, an `ident`; unique per gateway.
    NAME        VARCHAR(63)   NOT NULL,
    -- The upstream model; NULL renders none.
    MODEL       VARCHAR(256),
    -- Client keys name public models only.
    VISIBILITY  VARCHAR(16)   NOT NULL DEFAULT 'public',

    CREATED_AT  TEXT          NOT NULL DEFAULT to_char(now() AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS.MS"Z"'),
    UPDATED_AT  TEXT          NOT NULL DEFAULT to_char(now() AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS.MS"Z"'),

    CONSTRAINT LLM_MODELS_PKEY PRIMARY KEY (ID),
    CONSTRAINT LLM_MODELS_GATEWAY_NAME_UQ UNIQUE (GATEWAY_ID, NAME)
);

-- Postgres does not index a referencing column by itself: this serves a provider's models, and the foreign-key check
-- when a provider row is deleted.
CREATE INDEX IF NOT EXISTS IDX_LLM_MODELS_PROVIDER ON LLM_MODELS (PROVIDER_ID);

-- Client keys, as their verifiers: the snapshot's `clientKeys[]`.
CREATE TABLE IF NOT EXISTS LLM_CLIENT_KEYS (
    ID             VARCHAR(255)  NOT NULL,
    GATEWAY_ID     VARCHAR(255)  NOT NULL REFERENCES GATEWAYS(ID) ON DELETE CASCADE,
    -- `sha256:` + 64 hex: the only form of the key the Hub keeps.
    KEY_HASH       VARCHAR(71)   NOT NULL,
    -- The consumer the key identifies.
    SUBJECT        VARCHAR(255)  NOT NULL,
    -- Operator text; not rendered.
    LABEL          VARCHAR(255)  NOT NULL DEFAULT '',
    -- JSON array of the public model names the key may call; never empty.
    ALLOWED_MODELS TEXT          NOT NULL,
    -- JSON array of the key's budgets.
    BUDGETS        TEXT          NOT NULL DEFAULT '[]',
    -- The actor who stored the key.
    CREATED_BY     TEXT          NOT NULL DEFAULT '',

    CREATED_AT     TEXT          NOT NULL DEFAULT to_char(now() AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS.MS"Z"'),
    UPDATED_AT     TEXT          NOT NULL DEFAULT to_char(now() AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS.MS"Z"'),

    CONSTRAINT LLM_CLIENT_KEYS_PKEY PRIMARY KEY (ID),
    CONSTRAINT LLM_CLIENT_KEYS_KEY_HASH_UQ UNIQUE (KEY_HASH)
);

CREATE INDEX IF NOT EXISTS IDX_LLM_CLIENT_KEYS_GATEWAY ON LLM_CLIENT_KEYS (GATEWAY_ID);

-- The revocation history, one row per verifier per gateway, unbounded.
CREATE TABLE IF NOT EXISTS LLM_KEY_REVOCATIONS (
    GATEWAY_ID  VARCHAR(255)  NOT NULL REFERENCES GATEWAYS(ID) ON DELETE CASCADE,
    KEY_HASH    VARCHAR(71)   NOT NULL,
    REVOKED_AT  TEXT          NOT NULL DEFAULT to_char(now() AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS.MS"Z"'),
    -- The actor, or 'gateway' when the gateway revoked the key because a confirmed document omitted it.
    REVOKED_BY  TEXT          NOT NULL DEFAULT '',

    CONSTRAINT LLM_KEY_REVOCATIONS_PKEY PRIMARY KEY (GATEWAY_ID, KEY_HASH)
);

-- The bounded send: each document carries the gateway's newest 1,000, read by REVOKED_AT within the gateway.
CREATE INDEX IF NOT EXISTS IDX_LLM_KEY_REVOCATIONS_RECENT ON LLM_KEY_REVOCATIONS (GATEWAY_ID, REVOKED_AT);

-- The gateway's policy card (the v1 editor). No row: the floor alone.
CREATE TABLE IF NOT EXISTS LLM_GATEWAY_POLICIES (
    GATEWAY_ID  VARCHAR(255)  NOT NULL REFERENCES GATEWAYS(ID) ON DELETE CASCADE,
    -- Versioned JSON.
    POLICY      TEXT          NOT NULL,
    UPDATED_BY  TEXT          NOT NULL DEFAULT '',
    UPDATED_AT  TEXT          NOT NULL DEFAULT to_char(now() AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS.MS"Z"'),

    CONSTRAINT LLM_GATEWAY_POLICIES_PKEY PRIMARY KEY (GATEWAY_ID)
);

-- UPDATE, not INSERT. postgres-helper.bash reads the version with a bare
-- `SELECT VERSION FROM SCHEMA_VERSION` and whitespace-strips the result, so a second row would
-- collapse to "1415" at the version gate and break the upgrade loop's arithmetic.
UPDATE SCHEMA_VERSION SET VERSION = 15;

COMMIT;
