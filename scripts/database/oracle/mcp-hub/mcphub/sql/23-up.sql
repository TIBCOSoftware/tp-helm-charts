-- Copyright (c) 2026. Cloud Software Group, Inc.
-- This file is subject to the license terms contained
-- in the license file that is distributed with this file.
--
-- Schema version 23 -- the consolidated baseline for the state the Postgres chain reaches after
-- postgres/mcp-hub/mcphub/sql/1-up.sql ... 23-up.sql. Renamed 7-up.sql -> 23-up.sql (the Oracle
-- convention: one file per service, named for the version it stamps) with 8..23 folded in:
--
--    8  GATEWAYS APPLY_SEQ, GATE_MARK_SEQ, GATE_MARK_REVISION + CHECK GATEWAYS_GATE_MARK_WHOLE
--    9  CP_SERVERS AUTH_OWNER
--   10  GATEWAYS CAPABILITIES, ENGINE_SCHEMA_VERSION; table GATEWAY_SNAPSHOTS
--   11  GATEWAY_SNAPSHOTS EFFECTIVE_HASH, ERROR, DETAIL
--   12  CP_SERVERS CREDENTIAL_SECRET_NAME, CREDENTIAL_HEADER; table OAUTH_JWKS_CACHE
--   13  CP_TOOLS UPSTREAM_NAME
--   14  table CP_GATEWAY_TOMBSTONES
--   15  tables LLM_PROVIDERS, LLM_MODELS, LLM_CLIENT_KEYS, LLM_KEY_REVOCATIONS, LLM_GATEWAY_POLICIES
--   16  CP_SERVERS GATEWAY_ENTITY_ID (+ partial unique index), HUB_ORIGIN
--   17  CP_TOOLS BOUND_* / ABSENT_SINCE / TOOL_DEF_HASH + CHECK CP_TOOLS_B_BINDING_WHOLE;
--       CP_SERVERS INVENTORY_*; CP_VIRTUAL_SERVERS TOOL_PINS; GATEWAYS CAPTURE_*
--   18  table CP_SERVER_CREDENTIAL_CLEARS (the credential-clearing DATA step is not carried, below)
--   19  table AI_GATEWAY_TOKEN_REVOCATIONS
--   20  GATEWAYS DEPLOY_NOTE (the description -> deploy_note backfill is not carried, below)
--   21  table AI_GATEWAY_AGENT_TOKENS
--   22  drops 19's GATEWAY_ID foreign key -- so the table is simply created without it here
--   23  table AI_GATEWAY_AGENT_KEY_ACKS
--
-- Postgres 21..23 were numbered PROVISIONALLY on main ("re-take the number at merge"). If they are
-- renumbered there, this file's name, its stamp, ../scripts/metadata.bash and ../../version-map.yaml
-- move with them, exactly as the Postgres side's own files do.
--
-- DATA STEPS NOT CARRIED, deliberately, on the same reasoning the version-7 rename used for
-- Postgres 7-up.sql: each one rewrites rows a pre-upgrade Postgres database can hold, and there are
-- none here. A fresh Oracle schema holds no rows when this file runs, and a schema re-applied with
-- RERUN_CURRENT_UPGRADE=true only gains what is missing.
--   * 18-up.sql clears stored credential VALUES on AI-gateway (mcp/B) servers. Its CP_SERVER_
--     CREDENTIAL_CLEARS table IS created here, empty -- the Hub reads it and finds nothing to report.
--   * 20-up.sql moves Hub status texts from GATEWAYS.DESCRIPTION into DEPLOY_NOTE. It ran only in
--     the block that ADDED the column; here the column arrives in CREATE TABLE, so on a fresh schema
--     the backfill has no row and no add, exactly as a Postgres database built at 20 has neither.
--
-- Oracle 19c / 23c DDL — converted from postgres/mcp-hub/mcphub/sql/1-up.sql ... 23-up.sql.
-- Source of truth: the Postgres files.  Keep the two in sync when columns are added.
--
-- ── Oracle spellings of Postgres shapes used by 8..23 ─────────────────────────
--   NOT NULL DEFAULT ''   Oracle stores '' as NULL, so such a column is declared NULLABLE with no
--                         default here (the DESIRED_CONFIG_REVISION precedent below): the Hub's
--                         Oracle client already reads '' and NULL as the same thing, and a NOT NULL
--                         would reject every insert that writes or omits ''. GATEWAYS.DEPLOY_NOTE,
--                         GATEWAY_SNAPSHOTS.AUTHOR, LLM_CLIENT_KEYS.LABEL / CREATED_BY,
--                         LLM_KEY_REVOCATIONS.REVOKED_BY, LLM_GATEWAY_POLICIES.UPDATED_BY and
--                         AI_GATEWAY_TOKEN_REVOCATIONS.REVOKED_BY.
--   (A IS NULL) = (B IS NULL)   Oracle has no boolean comparison in a CHECK; spelled as
--                         (A IS NULL AND B IS NULL) OR (A IS NOT NULL AND B IS NOT NULL).
--   char_length(x)        LENGTH(x) (characters, as on Postgres).
--   COLLATE "C"           dropped: Oracle compares VARCHAR2 binary under the default NLS_COMP.
--   JSONB + jsonb_typeof  VARCHAR2(4000) CHECK (... IS JSON) plus a leading '[' test for "array".
--   TIMESTAMPTZ           TIMESTAMP WITH TIME ZONE.
--   WHERE col IS NOT NULL partial unique index   CASE WHEN ... ELSE NULL END, as the siblings below.
--   ADD CONSTRAINT ... CHECK  →  EXCEPTION WHEN SQLCODE = -2264 (ORA-02264 name already used)
--
-- WHICH NEW TEXT COLUMNS ARE CLOB: only payloads the Hub never compares, sorts or indexes --
-- GATEWAY_SNAPSHOTS.ERROR / DETAIL, OAUTH_JWKS_CACHE.JWKS, CP_VIRTUAL_SERVERS.TOOL_PINS and the
-- LLM_* settings, credential reference, model/budget lists and policy. Everything else that is a
-- key, a filter or an index column stays VARCHAR2 (see the CLOB rule under "Type mapping"). In
-- particular GATEWAYS.DEPLOY_NOTE is VARCHAR2(4000), not CLOB: the Hub clears it with
-- `... WHERE deploy_note = <token>`, which a CLOB would fail with ORA-22848.
--
-- ── Idempotency conventions ──────────────────────────────────────────────────
--   CREATE TABLE/INDEX  →  EXCEPTION WHEN SQLCODE = -955   (ORA-00955 name in use)
--   ALTER TABLE ADD     →  EXCEPTION WHEN SQLCODE = -1430  (ORA-01430 column exists)
--   DROP INDEX          →  EXCEPTION WHEN SQLCODE = -1418  (ORA-01418 index not found)
--   DROP CONSTRAINT     →  EXCEPTION WHEN SQLCODE = -2443  (ORA-02443 constraint not found)
--   ADD CONSTRAINT      →  EXCEPTION WHEN SQLCODE = -2261  (ORA-02261 constraint exists)
--
-- ── Type mapping ─────────────────────────────────────────────────────────────
--   Postgres            Oracle 19c / 23c
--   ─────────────────── ─────────────────────────────────
--   VARCHAR(N)          VARCHAR2(N)
--   TEXT                CLOB for unbounded payloads; VARCHAR2(4000) only for bounded ones
--
--   ⚠️ THE 4000 IS BYTES, NOT CHARACTERS, and that is what made this bite. With
--   NLS_LENGTH_SEMANTICS=BYTE and MAX_STRING_SIZE=STANDARD it is a hard ceiling, and a real
--   MCP server's tool description reached 4981 bytes on a live CP:
--       ORA-12899: value too large for column "<cpid>_MCPHUBUSER"."CP_TOOLS"."DESCRIPTION"
--   which 502'd the Re-sync of that server. The Postgres twin is TEXT and has no such limit, so
--   this is Oracle-only and invisible to a Postgres CI run. A column that can hold a user- or
--   gateway-supplied payload -- descriptions, templates, JSON schemas, headers, oauth/gateway
--   config, resource content -- is CLOB here. Identifier-ish columns (names, urls, tokens,
--   hashes, versions) stay VARCHAR2 because 4000 bytes genuinely bounds them and a LOB costs
--   more to read.
--
--   ⚠️ BUT A COLUMN THE HUB *QUERIES* CANNOT BE A CLOB, however big its payload. Oracle bans a
--   LOB from `=`/`<>`/IN (ORA-22848), from ORDER BY / GROUP BY / DISTINCT / UNION (ORA-00932)
--   and from any index (ORA-02327). Promoting such a column trades a size ceiling that bites
--   rarely for a hard failure on every single read of that path -- a strictly worse bug. So
--   seven otherwise-eligible columns are DELIBERATELY LEFT VARCHAR2(4000):
--
--     cp_virtual_servers.tool_ids / .resource_ids / .prompt_ids
--         Target of the VS-membership compare-and-swap in tp-mcp-hub
--         backend/src/routes/sync-helpers/db.ts (`... WHERE id = $3 AND <col> = $4`, both the
--         scrub and the rename path). A CLOB there makes ORA-22848 roll back every Oracle sync
--         that sweeps or renames a VS-referenced entity. NOTE the column name is interpolated
--         (`${vsArrayCol}`), so a literal grep for `tool_ids =` does NOT find this site.
--
--     cp_servers.description, cp_prompts.description,
--     cp_resources.description, cp_virtual_servers.description
--         Exposed as BOTH a filter and an $order-by field by the /v1 public API
--         (SERVER_/PROMPT_/RESOURCE_/VSERVER_FILTER_FIELDS in routes/public/_shared.ts), so a
--         CLOB would 500 `GET /v1/servers?description=x` and `...?$order-by=description|asc`.
--
--   cp_tools.description -- the column that actually raised the ORA-12899 above -- is NOT in
--   that set: TOOL_FILTER_FIELDS deliberately omits `description`, so nothing compares or sorts
--   it. Before promoting any further column, check it against those whitelists AND against the
--   interpolated-column sites, not just a literal grep.
--
--   DO NOT "FIX" A BOUNDED COLUMN BY WRITING VARCHAR2(4000 CHAR). It is LEGAL -- measured on
--   this database, the CREATE succeeds under MAX_STRING_SIZE=STANDARD -- but it does NOT raise
--   the ceiling: the stored value is still capped at 4000 BYTES. The declaration only changes
--   how the length is counted, so on AL32UTF8 a column declared 4000 CHAR holds as few as 1000
--   four-byte characters and still raises ORA-12899 well before 4000 of them. Flipping
--   MAX_STRING_SIZE=EXTENDED would raise the ceiling but is a one-way, downtime-bearing
--   database-level change that cannot be imposed on a customer. Promote to CLOB instead.
--   (Measured here: NLS_CHARACTERSET=AL32UTF8, NLS_LENGTH_SEMANTICS=BYTE, MAX_STRING_SIZE=STANDARD.)
--
--   ⚠️ NO IN-PLACE REPAIR ARM IS SHIPPED HERE, and the reason is the RUNNER, not SQL.
--   `ALTER TABLE t MODIFY (c CLOB)` does raise ORA-22858 "invalid alteration of datatype" --
--   Oracle has no direct VARCHAR2->CLOB conversion (measured). A migration IS possible via ADD
--   a CLOB column, copy, DROP the original, RENAME, and that CAN preserve the DEFAULT and NOT
--   NULL provided they are re-declared on the new column -- it is not inherently lossy, it just
--   has to be written carefully, and it changes column order.
--
--   It is omitted because it could not execute: this baseline is a consolidated CREATE and
--   oracle-helper.bash has no incremental chain, so the Job early-returns "already at version
--   N" and never re-reads this file. Bumping the version would make that schema FAIL outright rather
--   than repair it. So an existing schema must be RECREATED to pick this up; a repair arm would
--   be dead code that reads as if it worked. If the runner ever gains an incremental chain,
--   this is the migration to write.
--
--   Verified on a live Oracle 19c: CLOB accepts 4981 and 20000 bytes; CLOB DEFAULT '{}' / '[]'
--   both materialise correctly on an insert that omits the column; and the ADD/copy/DROP/RENAME
--   sequence preserves the data.
--   BOOLEAN DEFAULT F   NUMBER(1)  DEFAULT 0
--   BOOLEAN DEFAULT T   NUMBER(1)  DEFAULT 1
--   INTEGER             NUMBER(10)
--   BIGINT              NUMBER(19)
--   SERIAL PRIMARY KEY  NUMBER GENERATED ALWAYS AS IDENTITY … PRIMARY KEY
--
-- ── Timestamp defaults ───────────────────────────────────────────────────────
--   Every *_at column DEFAULT is TO_CHAR(SYS_EXTRACT_UTC(SYSTIMESTAMP), ...FF3"Z"), the
--   Oracle spelling of the Postgres to_char(now() AT TIME ZONE 'UTC', ...MS"Z"): real UTC
--   with milliseconds. NOT SYSDATE -- that is the DB host's OS wall clock, so on a server
--   outside UTC it stores local time labelled 'Z', and its '.000' loses the millisecond
--   ordering Postgres has. Oracle fills a column DEFAULT BEFORE a BEFORE INSERT trigger
--   fires, so the DEFAULT is the value an insert that omits the column actually stores;
--   the triggers' IS NULL branches only catch an explicit NULL. Several LLM_* and
--   revocation tables have no trigger at all, so for them the DEFAULT is the only source.
--   A schema created from an earlier cut of this file keeps its old DEFAULTs until this
--   file is re-applied over it (RERUN_CURRENT_UPGRADE=true), when the block before the
--   SCHEMA_VERSION stamp re-declares them.
--
-- ── Application Context (optional) ──────────────────────────────────────────
--   Equivalent of Postgres current_setting('cp.userId', true).
--   Requires the CREATE ANY CONTEXT system privilege.  If that privilege is not
--   granted, the context block fails silently (EXCEPTION WHEN OTHERS THEN NULL)
--   and the triggers fall back to the Oracle session USER.
--   To set the context at the start of each request call:
--       EXEC cp_ctx_pkg.set_user_id('<application-user-id>');
--
-- ── Oracle 19c vs 23c differences handled ───────────────────────────────────
--   Oracle 23c adds CREATE TABLE IF NOT EXISTS, ALTER TABLE ADD IF NOT EXISTS,
--   and a native BOOLEAN type.  This file uses the PL/SQL-block pattern and
--   NUMBER(1) throughout, which is valid on both versions.
--   No 19c-only or 23c-only syntax is used.

-- ============================================================
-- Application Context (optional — requires CREATE ANY CONTEXT)
-- ============================================================
BEGIN
  EXECUTE IMMEDIATE 'CREATE OR REPLACE CONTEXT cp USING cp_ctx_pkg';
EXCEPTION WHEN OTHERS THEN NULL;   -- silently ignored if privilege not granted
END;
/

CREATE OR REPLACE PACKAGE cp_ctx_pkg AS
  PROCEDURE set_user_id(p_user_id VARCHAR2);
END cp_ctx_pkg;
/

CREATE OR REPLACE PACKAGE BODY cp_ctx_pkg AS
  PROCEDURE set_user_id(p_user_id VARCHAR2) IS
  BEGIN
    DBMS_SESSION.SET_CONTEXT('CP', 'USERID', p_user_id);
  END set_user_id;
END cp_ctx_pkg;
/

-- ============================================================
-- GATEWAYS
-- ============================================================
BEGIN
  EXECUTE IMMEDIATE q'<
    CREATE TABLE gateways (
      id                         VARCHAR2(255)  NOT NULL,
      name                       VARCHAR2(255)  NOT NULL,
      gateway_id                 VARCHAR2(255)  NOT NULL,
      description                VARCHAR2(4000) DEFAULT '',
      mcpgateway_path            VARCHAR2(255)  DEFAULT '/tibco/agent/integration/mcp-gateway/',
      tags                       VARCHAR2(4000) DEFAULT '[]',
      status                     VARCHAR2(64)   DEFAULT 'unknown',
      sync_status                VARCHAR2(64)   DEFAULT 'unknown',
      last_health_check          VARCHAR2(255),
      mcpgateway_version         VARCHAR2(255),
      mcpgateway_url             VARCHAR2(4000) DEFAULT '',
      mcpgateway_token           VARCHAR2(4000) DEFAULT '',
      mcpgateway_deployed        NUMBER(1)      DEFAULT 0,
      connection_mode            VARCHAR2(64)   DEFAULT 'tunnel',
      subscription_id            VARCHAR2(255)  DEFAULT '',
      region                     VARCHAR2(255)  DEFAULT 'global' NOT NULL,
      capability_instance_id     VARCHAR2(255)  DEFAULT '',
      capability_instance_name   VARCHAR2(255)  DEFAULT '',
      dp_namespace               VARCHAR2(255)  DEFAULT '',
      base_helm_values           CLOB           DEFAULT '',
      gateway_release_name       VARCHAR2(255)  DEFAULT '',
      gateway_ingress_host       VARCHAR2(255)  DEFAULT '',
      chart_version              VARCHAR2(64)   DEFAULT '',
      ingress_host               VARCHAR2(255)  DEFAULT '',
      path_prefix                VARCHAR2(255)  DEFAULT '',
      gateway_config             CLOB           DEFAULT '',
      ws_status                  VARCHAR2(255)  DEFAULT 'offline',
      ws_session_id              VARCHAR2(255)  DEFAULT '',
      ws_last_seen               VARCHAR2(255),
      ws_connected_at            VARCHAR2(255),
      bootstrap_token_hash       VARCHAR2(4000) DEFAULT '',
      bootstrap_token_revoked    NUMBER(1)      DEFAULT 0,
      bootstrap_token_expires_at VARCHAR2(255),
      origin                     VARCHAR2(64)   DEFAULT 'cp_dp' NOT NULL,
      dp_id                      VARCHAR2(255),
      created_at    VARCHAR2(50)  DEFAULT TO_CHAR(SYS_EXTRACT_UTC(SYSTIMESTAMP),'YYYY-MM-DD"T"HH24:MI:SS.FF3"Z"') NOT NULL,
      updated_at    VARCHAR2(50)  DEFAULT TO_CHAR(SYS_EXTRACT_UTC(SYSTIMESTAMP),'YYYY-MM-DD"T"HH24:MI:SS.FF3"Z"') NOT NULL,
      created_time  NUMBER(19),
      modified_time NUMBER(19),
      created_by    VARCHAR2(255),
      modified_by   VARCHAR2(255),
      -- 3-up (PCP-24482): what the gateway reported over its dial-home hello frame; NULL = never reported
      reported_chart_version     VARCHAR2(4000),
      reported_agent_version     VARCHAR2(4000),
      reported_gateway_version   VARCHAR2(4000),
      -- 3-up (PCP-24482): where the gateway was installed ('standalone' | 'cp-platform' | '')
      placement                  VARCHAR2(4000) DEFAULT '',
      -- 4-up (PCP-24759): business classification pair — always stored together
      business_type              VARCHAR2(32)   DEFAULT 'mcp' NOT NULL,
      gateway_kind               VARCHAR2(8)    DEFAULT 'A'   NOT NULL,
      -- 5-up (PCP-24759 AC5): runtime health — distinct from liveness status
      runtime_health             VARCHAR2(32)   DEFAULT 'unknown' NOT NULL,
      runtime_health_observed_at VARCHAR2(50),
      runtime_health_error       VARCHAR2(4000),
      -- 5-up (PCP-24759 AC5): desired vs applied config revision
      --
      -- NULLABLE ON ORACLE, where the Postgres twin is NOT NULL DEFAULT ''. That is not a
      -- relaxation, it is the same state spelled the only way Oracle can spell it.
      --
      -- The previous declaration here was NOT NULL with no default, on the reasoning that
      -- "Oracle treats DEFAULT '' as DEFAULT NULL, which would violate NOT NULL" and "the Hub
      -- is the sole writer and always provides this value explicitly". The first half is
      -- correct. The second was an assumption, and it is FALSE: the Hub does NOT send this
      -- column on insert -- on Postgres the DEFAULT '' fills it in, so nobody noticed. On
      -- Oracle every gateway registration therefore died with
      --     ORA-01400: cannot insert NULL into ("<cpid>_MCPHUBUSER"."GATEWAYS"."DESIRED_CONFIG_REVISION")
      -- and the deploy endpoint answered 502 on every attempt. Measured on a live Oracle CP.
      --
      -- A non-empty sentinel default was rejected: '' means "nothing issued yet" (the same
      -- convention PLACEMENT and CHART_VERSION use), so any stand-in value would be a
      -- fabricated revision that readers cannot distinguish from a real one. Oracle cannot
      -- store '' at all -- it IS NULL there -- so the honest encoding of "nothing issued yet"
      -- on this engine is NULL, and the column must therefore permit it.
      --
      -- This is already the engine contract elsewhere in the stack rather than a new idea:
      -- the Hub's Oracle client rewrites `col = ''` to `col IS NULL` and `col <> ''` to
      -- `col IS NOT NULL` precisely so the two engines answer the same question identically,
      -- noting "Oracle VARCHAR2 cannot store empty strings; semantics are equivalent". Every
      -- query asking "has a revision been issued?" therefore behaves the same on both.
      desired_config_revision    VARCHAR2(255),
      applied_config_revision    VARCHAR2(255),
      -- 8-up: the engine driver's send counter, and the generation gate's base pointer (never half-set)
      apply_seq                  NUMBER(19)     DEFAULT 0 NOT NULL,
      gate_mark_seq              NUMBER(19),
      gate_mark_revision         VARCHAR2(255),
      -- 10-up: what a tp-ai-gateway row has enabled (JSON array; NULL on every other product), and the
      -- snapshot schema its engine REPORTED (NULL = not reported)
      capabilities               VARCHAR2(4000),
      engine_schema_version      VARCHAR2(255),
      -- 17-up: the capture ticket (compare-and-set, so NOT NULL DEFAULT 0 like apply_seq), its pace,
      -- and its bounded JSON state
      capture_seq                NUMBER(19)     DEFAULT 0 NOT NULL,
      capture_marked_at          VARCHAR2(50),
      capture_mark_due_at        VARCHAR2(50),
      capture_state              VARCHAR2(4000),
      -- 20-up: the Hub's deploy/failure note, split out of DESCRIPTION. Postgres is NOT NULL DEFAULT '';
      -- nullable here (see the header). VARCHAR2, not CLOB: the Hub filters on it.
      deploy_note                VARCHAR2(4000),
      CONSTRAINT pk_gateways            PRIMARY KEY (id),
      CONSTRAINT uq_gateways_gateway_id UNIQUE (gateway_id),
      CONSTRAINT gateways_gate_mark_whole CHECK (
        (gate_mark_seq IS NULL AND gate_mark_revision IS NULL)
        OR (gate_mark_seq IS NOT NULL AND gate_mark_revision IS NOT NULL))
    )
  >';
EXCEPTION WHEN OTHERS THEN IF SQLCODE = -955 THEN NULL; ELSE RAISE; END IF;
END;
/

-- Idempotent column additions for pre-existing schemas
BEGIN EXECUTE IMMEDIATE 'ALTER TABLE gateways ADD gateway_id               VARCHAR2(255)';                  EXCEPTION WHEN OTHERS THEN IF SQLCODE = -1430 THEN NULL; ELSE RAISE; END IF; END;
/
BEGIN EXECUTE IMMEDIATE q'[ALTER TABLE gateways ADD mcpgateway_url         VARCHAR2(4000) DEFAULT '']';     EXCEPTION WHEN OTHERS THEN IF SQLCODE = -1430 THEN NULL; ELSE RAISE; END IF; END;
/
BEGIN EXECUTE IMMEDIATE q'[ALTER TABLE gateways ADD mcpgateway_token       VARCHAR2(4000) DEFAULT '']';     EXCEPTION WHEN OTHERS THEN IF SQLCODE = -1430 THEN NULL; ELSE RAISE; END IF; END;
/
BEGIN EXECUTE IMMEDIATE 'ALTER TABLE gateways ADD mcpgateway_deployed      NUMBER(1) DEFAULT 0';            EXCEPTION WHEN OTHERS THEN IF SQLCODE = -1430 THEN NULL; ELSE RAISE; END IF; END;
/
BEGIN EXECUTE IMMEDIATE q'[ALTER TABLE gateways ADD connection_mode        VARCHAR2(64) DEFAULT 'tunnel']'; EXCEPTION WHEN OTHERS THEN IF SQLCODE = -1430 THEN NULL; ELSE RAISE; END IF; END;
/
BEGIN EXECUTE IMMEDIATE q'[ALTER TABLE gateways ADD origin                 VARCHAR2(64) DEFAULT 'cp_dp' NOT NULL]'; EXCEPTION WHEN OTHERS THEN IF SQLCODE = -1430 THEN NULL; ELSE RAISE; END IF; END;
/
BEGIN EXECUTE IMMEDIATE 'ALTER TABLE gateways ADD dp_id                    VARCHAR2(255)';                  EXCEPTION WHEN OTHERS THEN IF SQLCODE = -1430 THEN NULL; ELSE RAISE; END IF; END;
/
BEGIN EXECUTE IMMEDIATE q'[ALTER TABLE gateways ADD subscription_id        VARCHAR2(255) DEFAULT '']';      EXCEPTION WHEN OTHERS THEN IF SQLCODE = -1430 THEN NULL; ELSE RAISE; END IF; END;
/
BEGIN EXECUTE IMMEDIATE q'[ALTER TABLE gateways ADD region                 VARCHAR2(255) DEFAULT 'global' NOT NULL]'; EXCEPTION WHEN OTHERS THEN IF SQLCODE = -1430 THEN NULL; ELSE RAISE; END IF; END;
/
BEGIN EXECUTE IMMEDIATE q'[ALTER TABLE gateways ADD capability_instance_id VARCHAR2(255) DEFAULT '']';     EXCEPTION WHEN OTHERS THEN IF SQLCODE = -1430 THEN NULL; ELSE RAISE; END IF; END;
/
BEGIN EXECUTE IMMEDIATE q'[ALTER TABLE gateways ADD capability_instance_name VARCHAR2(255) DEFAULT '']';   EXCEPTION WHEN OTHERS THEN IF SQLCODE = -1430 THEN NULL; ELSE RAISE; END IF; END;
/
BEGIN EXECUTE IMMEDIATE q'[ALTER TABLE gateways ADD gateway_ingress_host   VARCHAR2(255) DEFAULT '']';     EXCEPTION WHEN OTHERS THEN IF SQLCODE = -1430 THEN NULL; ELSE RAISE; END IF; END;
/
BEGIN EXECUTE IMMEDIATE q'[ALTER TABLE gateways ADD chart_version          VARCHAR2(64)  DEFAULT '']';     EXCEPTION WHEN OTHERS THEN IF SQLCODE = -1430 THEN NULL; ELSE RAISE; END IF; END;
/
BEGIN EXECUTE IMMEDIATE q'[ALTER TABLE gateways ADD ingress_host           VARCHAR2(255) DEFAULT '']';     EXCEPTION WHEN OTHERS THEN IF SQLCODE = -1430 THEN NULL; ELSE RAISE; END IF; END;
/
BEGIN EXECUTE IMMEDIATE q'[ALTER TABLE gateways ADD path_prefix            VARCHAR2(255) DEFAULT '']';     EXCEPTION WHEN OTHERS THEN IF SQLCODE = -1430 THEN NULL; ELSE RAISE; END IF; END;
/
BEGIN EXECUTE IMMEDIATE q'[ALTER TABLE gateways ADD gateway_config         CLOB           DEFAULT '']';    EXCEPTION WHEN OTHERS THEN IF SQLCODE = -1430 THEN NULL; ELSE RAISE; END IF; END;
/
BEGIN EXECUTE IMMEDIATE q'[ALTER TABLE gateways ADD ws_status              VARCHAR2(255) DEFAULT 'offline']'; EXCEPTION WHEN OTHERS THEN IF SQLCODE = -1430 THEN NULL; ELSE RAISE; END IF; END;
/
BEGIN EXECUTE IMMEDIATE q'[ALTER TABLE gateways ADD ws_session_id          VARCHAR2(255) DEFAULT '']';     EXCEPTION WHEN OTHERS THEN IF SQLCODE = -1430 THEN NULL; ELSE RAISE; END IF; END;
/
BEGIN EXECUTE IMMEDIATE 'ALTER TABLE gateways ADD ws_last_seen             VARCHAR2(255)';                  EXCEPTION WHEN OTHERS THEN IF SQLCODE = -1430 THEN NULL; ELSE RAISE; END IF; END;
/
BEGIN EXECUTE IMMEDIATE 'ALTER TABLE gateways ADD ws_connected_at          VARCHAR2(255)';                  EXCEPTION WHEN OTHERS THEN IF SQLCODE = -1430 THEN NULL; ELSE RAISE; END IF; END;
/
BEGIN EXECUTE IMMEDIATE q'[ALTER TABLE gateways ADD bootstrap_token_hash   VARCHAR2(4000) DEFAULT '']';    EXCEPTION WHEN OTHERS THEN IF SQLCODE = -1430 THEN NULL; ELSE RAISE; END IF; END;
/
BEGIN EXECUTE IMMEDIATE 'ALTER TABLE gateways ADD bootstrap_token_revoked  NUMBER(1) DEFAULT 0';           EXCEPTION WHEN OTHERS THEN IF SQLCODE = -1430 THEN NULL; ELSE RAISE; END IF; END;
/
BEGIN EXECUTE IMMEDIATE 'ALTER TABLE gateways ADD bootstrap_token_expires_at VARCHAR2(255)';               EXCEPTION WHEN OTHERS THEN IF SQLCODE = -1430 THEN NULL; ELSE RAISE; END IF; END;
/
BEGIN EXECUTE IMMEDIATE q'[ALTER TABLE gateways ADD dp_namespace           VARCHAR2(255) DEFAULT '']';     EXCEPTION WHEN OTHERS THEN IF SQLCODE = -1430 THEN NULL; ELSE RAISE; END IF; END;
/
BEGIN EXECUTE IMMEDIATE q'[ALTER TABLE gateways ADD base_helm_values       CLOB           DEFAULT '']';    EXCEPTION WHEN OTHERS THEN IF SQLCODE = -1430 THEN NULL; ELSE RAISE; END IF; END;
/
BEGIN EXECUTE IMMEDIATE q'[ALTER TABLE gateways ADD gateway_release_name   VARCHAR2(255) DEFAULT '']';     EXCEPTION WHEN OTHERS THEN IF SQLCODE = -1430 THEN NULL; ELSE RAISE; END IF; END;
/
BEGIN EXECUTE IMMEDIATE q'[ALTER TABLE gateways ADD created_at VARCHAR2(50) DEFAULT TO_CHAR(SYS_EXTRACT_UTC(SYSTIMESTAMP),'YYYY-MM-DD"T"HH24:MI:SS.FF3"Z"') NOT NULL]'; EXCEPTION WHEN OTHERS THEN IF SQLCODE = -1430 THEN NULL; ELSE RAISE; END IF; END;
/
BEGIN EXECUTE IMMEDIATE q'[ALTER TABLE gateways ADD updated_at VARCHAR2(50) DEFAULT TO_CHAR(SYS_EXTRACT_UTC(SYSTIMESTAMP),'YYYY-MM-DD"T"HH24:MI:SS.FF3"Z"') NOT NULL]'; EXCEPTION WHEN OTHERS THEN IF SQLCODE = -1430 THEN NULL; ELSE RAISE; END IF; END;
/
-- 3-up (PCP-24482)
BEGIN EXECUTE IMMEDIATE 'ALTER TABLE gateways ADD reported_chart_version     VARCHAR2(4000)';                        EXCEPTION WHEN OTHERS THEN IF SQLCODE = -1430 THEN NULL; ELSE RAISE; END IF; END;
/
BEGIN EXECUTE IMMEDIATE 'ALTER TABLE gateways ADD reported_agent_version     VARCHAR2(4000)';                        EXCEPTION WHEN OTHERS THEN IF SQLCODE = -1430 THEN NULL; ELSE RAISE; END IF; END;
/
BEGIN EXECUTE IMMEDIATE 'ALTER TABLE gateways ADD reported_gateway_version   VARCHAR2(4000)';                        EXCEPTION WHEN OTHERS THEN IF SQLCODE = -1430 THEN NULL; ELSE RAISE; END IF; END;
/
BEGIN EXECUTE IMMEDIATE q'[ALTER TABLE gateways ADD placement                VARCHAR2(4000) DEFAULT '']';            EXCEPTION WHEN OTHERS THEN IF SQLCODE = -1430 THEN NULL; ELSE RAISE; END IF; END;
/
-- 4-up (PCP-24759)
BEGIN EXECUTE IMMEDIATE q'[ALTER TABLE gateways ADD business_type            VARCHAR2(32)   DEFAULT 'mcp' NOT NULL]'; EXCEPTION WHEN OTHERS THEN IF SQLCODE = -1430 THEN NULL; ELSE RAISE; END IF; END;
/
BEGIN EXECUTE IMMEDIATE q'[ALTER TABLE gateways ADD gateway_kind             VARCHAR2(8)    DEFAULT 'A'   NOT NULL]'; EXCEPTION WHEN OTHERS THEN IF SQLCODE = -1430 THEN NULL; ELSE RAISE; END IF; END;
/
-- 5-up (PCP-24759 AC5)
BEGIN EXECUTE IMMEDIATE q'[ALTER TABLE gateways ADD runtime_health           VARCHAR2(32)   DEFAULT 'unknown' NOT NULL]'; EXCEPTION WHEN OTHERS THEN IF SQLCODE = -1430 THEN NULL; ELSE RAISE; END IF; END;
/
BEGIN EXECUTE IMMEDIATE 'ALTER TABLE gateways ADD runtime_health_observed_at VARCHAR2(50)';                          EXCEPTION WHEN OTHERS THEN IF SQLCODE = -1430 THEN NULL; ELSE RAISE; END IF; END;
/
BEGIN EXECUTE IMMEDIATE 'ALTER TABLE gateways ADD runtime_health_error       VARCHAR2(4000)';                        EXCEPTION WHEN OTHERS THEN IF SQLCODE = -1430 THEN NULL; ELSE RAISE; END IF; END;
/
-- Two-step for upgrade path: Oracle cannot add NOT NULL column to a populated table when DEFAULT
-- evaluates to NULL (DEFAULT '' = DEFAULT NULL for VARCHAR2, raising ORA-01758). Add nullable
-- first, then enforce NOT NULL with NOVALIDATE so existing rows (which the Hub will backfill) are
-- not rejected.
BEGIN EXECUTE IMMEDIATE 'ALTER TABLE gateways ADD desired_config_revision    VARCHAR2(255)';                         EXCEPTION WHEN OTHERS THEN IF SQLCODE = -1430 THEN NULL; ELSE RAISE; END IF; END;
/
-- DROPS the NOT NULL this baseline used to add, so a schema already stamped by an earlier
-- revision is repaired rather than left in the state that 502s every gateway registration.
-- MODIFY ... NULL on a column that is already nullable raises ORA-01451, which is swallowed
-- here exactly as the surrounding statements swallow their own already-applied codes, so the
-- file stays re-runnable.
BEGIN EXECUTE IMMEDIATE 'ALTER TABLE gateways MODIFY desired_config_revision NULL';                                  EXCEPTION WHEN OTHERS THEN NULL; END;
/
BEGIN EXECUTE IMMEDIATE 'ALTER TABLE gateways ADD applied_config_revision    VARCHAR2(255)';                         EXCEPTION WHEN OTHERS THEN IF SQLCODE = -1430 THEN NULL; ELSE RAISE; END IF; END;
/
-- 8-up
BEGIN EXECUTE IMMEDIATE 'ALTER TABLE gateways ADD apply_seq                  NUMBER(19) DEFAULT 0 NOT NULL';          EXCEPTION WHEN OTHERS THEN IF SQLCODE = -1430 THEN NULL; ELSE RAISE; END IF; END;
/
BEGIN EXECUTE IMMEDIATE 'ALTER TABLE gateways ADD gate_mark_seq              NUMBER(19)';                            EXCEPTION WHEN OTHERS THEN IF SQLCODE = -1430 THEN NULL; ELSE RAISE; END IF; END;
/
BEGIN EXECUTE IMMEDIATE 'ALTER TABLE gateways ADD gate_mark_revision         VARCHAR2(255)';                         EXCEPTION WHEN OTHERS THEN IF SQLCODE = -1430 THEN NULL; ELSE RAISE; END IF; END;
/
BEGIN
  EXECUTE IMMEDIATE q'[ALTER TABLE gateways ADD CONSTRAINT gateways_gate_mark_whole CHECK (
    (gate_mark_seq IS NULL AND gate_mark_revision IS NULL)
    OR (gate_mark_seq IS NOT NULL AND gate_mark_revision IS NOT NULL))]';
EXCEPTION WHEN OTHERS THEN IF SQLCODE = -2264 THEN NULL; ELSE RAISE; END IF;
END;
/
-- 10-up
BEGIN EXECUTE IMMEDIATE 'ALTER TABLE gateways ADD capabilities               VARCHAR2(4000)';                        EXCEPTION WHEN OTHERS THEN IF SQLCODE = -1430 THEN NULL; ELSE RAISE; END IF; END;
/
BEGIN EXECUTE IMMEDIATE 'ALTER TABLE gateways ADD engine_schema_version      VARCHAR2(255)';                         EXCEPTION WHEN OTHERS THEN IF SQLCODE = -1430 THEN NULL; ELSE RAISE; END IF; END;
/
-- 17-up
BEGIN EXECUTE IMMEDIATE 'ALTER TABLE gateways ADD capture_seq                NUMBER(19) DEFAULT 0 NOT NULL';          EXCEPTION WHEN OTHERS THEN IF SQLCODE = -1430 THEN NULL; ELSE RAISE; END IF; END;
/
BEGIN EXECUTE IMMEDIATE 'ALTER TABLE gateways ADD capture_marked_at          VARCHAR2(50)';                          EXCEPTION WHEN OTHERS THEN IF SQLCODE = -1430 THEN NULL; ELSE RAISE; END IF; END;
/
BEGIN EXECUTE IMMEDIATE 'ALTER TABLE gateways ADD capture_mark_due_at        VARCHAR2(50)';                          EXCEPTION WHEN OTHERS THEN IF SQLCODE = -1430 THEN NULL; ELSE RAISE; END IF; END;
/
BEGIN EXECUTE IMMEDIATE 'ALTER TABLE gateways ADD capture_state              VARCHAR2(4000)';                        EXCEPTION WHEN OTHERS THEN IF SQLCODE = -1430 THEN NULL; ELSE RAISE; END IF; END;
/
-- 20-up (nullable; the backfill is not carried -- see the header)
BEGIN EXECUTE IMMEDIATE 'ALTER TABLE gateways ADD deploy_note                VARCHAR2(4000)';                        EXCEPTION WHEN OTHERS THEN IF SQLCODE = -1430 THEN NULL; ELSE RAISE; END IF; END;
/

BEGIN
  EXECUTE IMMEDIATE 'ALTER TABLE gateways ADD CONSTRAINT uq_gateways_gateway_id UNIQUE (gateway_id)';
EXCEPTION WHEN OTHERS THEN IF SQLCODE = -2261 THEN NULL; ELSE RAISE; END IF;
END;
/

CREATE OR REPLACE TRIGGER trg_gateways_ins
  BEFORE INSERT ON gateways FOR EACH ROW
BEGIN
  :NEW.created_by    := COALESCE(SYS_CONTEXT('CP','USERID'), USER);
  :NEW.modified_by   := COALESCE(SYS_CONTEXT('CP','USERID'), USER);
  :NEW.created_time  := ROUND((CAST(SYS_EXTRACT_UTC(SYSTIMESTAMP) AS DATE) - DATE '1970-01-01') * 86400);
  :NEW.modified_time := :NEW.created_time;
  IF :NEW.created_at IS NULL THEN
    :NEW.created_at  := TO_CHAR(SYS_EXTRACT_UTC(SYSTIMESTAMP), 'YYYY-MM-DD"T"HH24:MI:SS.FF3"Z"');
  END IF;
  IF :NEW.updated_at IS NULL THEN
    :NEW.updated_at  := :NEW.created_at;
  END IF;
END;
/

CREATE OR REPLACE TRIGGER trg_gateways_upd
  BEFORE UPDATE ON gateways FOR EACH ROW
BEGIN
  :NEW.modified_by   := COALESCE(SYS_CONTEXT('CP','USERID'), USER);
  :NEW.modified_time := ROUND((CAST(SYS_EXTRACT_UTC(SYSTIMESTAMP) AS DATE) - DATE '1970-01-01') * 86400);
  :NEW.updated_at    := TO_CHAR(SYS_EXTRACT_UTC(SYSTIMESTAMP), 'YYYY-MM-DD"T"HH24:MI:SS.FF3"Z"');
END;
/

-- Partial-unique indexes (CASE WHEN … ELSE NULL emulates Postgres WHERE predicate;
-- Oracle B-tree never stores an index entry when all key columns are NULL)
BEGIN
  EXECUTE IMMEDIATE q'[
    CREATE UNIQUE INDEX idx_gateways_cpdp_name ON gateways (
      CASE WHEN origin = 'cp_dp' THEN dp_id              ELSE NULL END,
      CASE WHEN origin = 'cp_dp' THEN LOWER(TRIM(name))  ELSE NULL END
    )
  ]';
EXCEPTION WHEN OTHERS THEN IF SQLCODE = -955 THEN NULL; ELSE RAISE; END IF;
END;
/

-- Drop before recreate so an upgraded schema gets the 3-column key (REGION added PCP-22686)
BEGIN EXECUTE IMMEDIATE 'DROP INDEX idx_gateways_direct_name'; EXCEPTION WHEN OTHERS THEN IF SQLCODE = -1418 THEN NULL; ELSE RAISE; END IF; END;
/
BEGIN
  EXECUTE IMMEDIATE q'[
    CREATE UNIQUE INDEX idx_gateways_direct_name ON gateways (
      CASE WHEN origin IN ('direct','dialhome') THEN subscription_id    ELSE NULL END,
      CASE WHEN origin IN ('direct','dialhome') THEN region              ELSE NULL END,
      CASE WHEN origin IN ('direct','dialhome') THEN LOWER(TRIM(name))  ELSE NULL END
    )
  ]';
EXCEPTION WHEN OTHERS THEN IF SQLCODE = -955 THEN NULL; ELSE RAISE; END IF;
END;
/

BEGIN
  EXECUTE IMMEDIATE 'CREATE INDEX idx_gateways_sub_region ON gateways (subscription_id, region)';
EXCEPTION WHEN OTHERS THEN IF SQLCODE = -955 THEN NULL; ELSE RAISE; END IF;
END;
/

-- ============================================================
-- CP_SERVERS
-- ============================================================
BEGIN
  EXECUTE IMMEDIATE q'<
    CREATE TABLE cp_servers (
      id                      VARCHAR2(255)  NOT NULL,
      dp_id                   VARCHAR2(255)  NOT NULL,
      name                    VARCHAR2(255)  NOT NULL,
      url                     VARCHAR2(4000) DEFAULT '',
      transport               VARCHAR2(64)   DEFAULT 'streamable-http',
      auth_type               VARCHAR2(64)   DEFAULT 'none',
      token                   VARCHAR2(4000) DEFAULT '',
      headers                 CLOB           DEFAULT '{}',
      enabled                 NUMBER(1)      DEFAULT 1,
      description             VARCHAR2(4000) DEFAULT '',
      discovery_source        VARCHAR2(4000) DEFAULT '',
      discovery_app_id        VARCHAR2(4000) DEFAULT '',
      discovery_app_type      VARCHAR2(4000) DEFAULT '',
      oauth_config            CLOB           DEFAULT '{}',
      last_pushed_fingerprint VARCHAR2(64),
      push_error              VARCHAR2(4000),
      federation_health       VARCHAR2(255)  DEFAULT '',
      federation_checked_at   VARCHAR2(50),
      -- 6-up (PCP-24963): header-name allow-list; NULL='never declared', '[]'='revoked' — NO DEFAULT
      injectable_headers      CLOB          ,
      -- 9-up: the Hub's claim on an un-pushed operator auth change ('hub' or NULL; no default)
      auth_owner              VARCHAR2(64),
      -- 12-up: the NAME of the Secret holding an mcp/B server's credential, and the header it is sent in
      credential_secret_name  VARCHAR2(255),
      credential_header       VARCHAR2(255),
      -- 16-up: which gateway MCP server (peer) this Hub server is. HUB_ORIGIN is DEFAULT '' on Postgres,
      -- which Oracle stores as NULL, so no default is declared (the CP_TOOLS twin's DEFAULT '' is the same NULL)
      gateway_entity_id       VARCHAR2(255),
      hub_origin              VARCHAR2(255),
      -- 17-up: the server's last listing as the Hub recorded it (state, when, bounded JSON detail) and
      -- when it took a listing slot
      inventory_state         VARCHAR2(255),
      inventory_checked_at    VARCHAR2(50),
      inventory_detail        VARCHAR2(4000),
      inventory_admitted_at   VARCHAR2(50),
      created_at    VARCHAR2(50)  DEFAULT TO_CHAR(SYS_EXTRACT_UTC(SYSTIMESTAMP),'YYYY-MM-DD"T"HH24:MI:SS.FF3"Z"') NOT NULL,
      updated_at    VARCHAR2(50)  DEFAULT TO_CHAR(SYS_EXTRACT_UTC(SYSTIMESTAMP),'YYYY-MM-DD"T"HH24:MI:SS.FF3"Z"') NOT NULL,
      created_time  NUMBER(19),
      modified_time NUMBER(19),
      created_by    VARCHAR2(255),
      modified_by   VARCHAR2(255),
      CONSTRAINT pk_cp_servers     PRIMARY KEY (id),
      CONSTRAINT fk_cp_servers_dp  FOREIGN KEY (dp_id) REFERENCES gateways (id) ON DELETE CASCADE
    )
  >';
EXCEPTION WHEN OTHERS THEN IF SQLCODE = -955 THEN NULL; ELSE RAISE; END IF;
END;
/

BEGIN EXECUTE IMMEDIATE q'[ALTER TABLE cp_servers ADD discovery_source        VARCHAR2(4000) DEFAULT '']'; EXCEPTION WHEN OTHERS THEN IF SQLCODE = -1430 THEN NULL; ELSE RAISE; END IF; END;
/
BEGIN EXECUTE IMMEDIATE q'[ALTER TABLE cp_servers ADD discovery_app_id        VARCHAR2(4000) DEFAULT '']'; EXCEPTION WHEN OTHERS THEN IF SQLCODE = -1430 THEN NULL; ELSE RAISE; END IF; END;
/
BEGIN EXECUTE IMMEDIATE q'[ALTER TABLE cp_servers ADD discovery_app_type      VARCHAR2(4000) DEFAULT '']'; EXCEPTION WHEN OTHERS THEN IF SQLCODE = -1430 THEN NULL; ELSE RAISE; END IF; END;
/
BEGIN EXECUTE IMMEDIATE q'[ALTER TABLE cp_servers ADD oauth_config            CLOB           DEFAULT '{}']'; EXCEPTION WHEN OTHERS THEN IF SQLCODE = -1430 THEN NULL; ELSE RAISE; END IF; END;
/
BEGIN EXECUTE IMMEDIATE 'ALTER TABLE cp_servers ADD last_pushed_fingerprint   VARCHAR2(64)'; EXCEPTION WHEN OTHERS THEN IF SQLCODE = -1430 THEN NULL; ELSE RAISE; END IF; END;
/
BEGIN EXECUTE IMMEDIATE 'ALTER TABLE cp_servers ADD push_error                VARCHAR2(4000)'; EXCEPTION WHEN OTHERS THEN IF SQLCODE = -1430 THEN NULL; ELSE RAISE; END IF; END;
/
BEGIN EXECUTE IMMEDIATE q'[ALTER TABLE cp_servers ADD federation_health       VARCHAR2(255) DEFAULT '']'; EXCEPTION WHEN OTHERS THEN IF SQLCODE = -1430 THEN NULL; ELSE RAISE; END IF; END;
/
BEGIN EXECUTE IMMEDIATE 'ALTER TABLE cp_servers ADD federation_checked_at     VARCHAR2(50)'; EXCEPTION WHEN OTHERS THEN IF SQLCODE = -1430 THEN NULL; ELSE RAISE; END IF; END;
/
-- 6-up (PCP-24963): no DEFAULT — NULL and '[]' carry different semantics to the gateway
BEGIN EXECUTE IMMEDIATE 'ALTER TABLE cp_servers ADD injectable_headers        CLOB          '; EXCEPTION WHEN OTHERS THEN IF SQLCODE = -1430 THEN NULL; ELSE RAISE; END IF; END;
/
-- 9-up
BEGIN EXECUTE IMMEDIATE 'ALTER TABLE cp_servers ADD auth_owner                VARCHAR2(64)';   EXCEPTION WHEN OTHERS THEN IF SQLCODE = -1430 THEN NULL; ELSE RAISE; END IF; END;
/
-- 12-up
BEGIN EXECUTE IMMEDIATE 'ALTER TABLE cp_servers ADD credential_secret_name    VARCHAR2(255)';  EXCEPTION WHEN OTHERS THEN IF SQLCODE = -1430 THEN NULL; ELSE RAISE; END IF; END;
/
BEGIN EXECUTE IMMEDIATE 'ALTER TABLE cp_servers ADD credential_header         VARCHAR2(255)';  EXCEPTION WHEN OTHERS THEN IF SQLCODE = -1430 THEN NULL; ELSE RAISE; END IF; END;
/
-- 16-up
BEGIN EXECUTE IMMEDIATE 'ALTER TABLE cp_servers ADD gateway_entity_id         VARCHAR2(255)';  EXCEPTION WHEN OTHERS THEN IF SQLCODE = -1430 THEN NULL; ELSE RAISE; END IF; END;
/
BEGIN EXECUTE IMMEDIATE 'ALTER TABLE cp_servers ADD hub_origin                VARCHAR2(255)';  EXCEPTION WHEN OTHERS THEN IF SQLCODE = -1430 THEN NULL; ELSE RAISE; END IF; END;
/
-- 17-up
BEGIN EXECUTE IMMEDIATE 'ALTER TABLE cp_servers ADD inventory_state           VARCHAR2(255)';  EXCEPTION WHEN OTHERS THEN IF SQLCODE = -1430 THEN NULL; ELSE RAISE; END IF; END;
/
BEGIN EXECUTE IMMEDIATE 'ALTER TABLE cp_servers ADD inventory_checked_at      VARCHAR2(50)';   EXCEPTION WHEN OTHERS THEN IF SQLCODE = -1430 THEN NULL; ELSE RAISE; END IF; END;
/
BEGIN EXECUTE IMMEDIATE 'ALTER TABLE cp_servers ADD inventory_detail          VARCHAR2(4000)'; EXCEPTION WHEN OTHERS THEN IF SQLCODE = -1430 THEN NULL; ELSE RAISE; END IF; END;
/
BEGIN EXECUTE IMMEDIATE 'ALTER TABLE cp_servers ADD inventory_admitted_at     VARCHAR2(50)';   EXCEPTION WHEN OTHERS THEN IF SQLCODE = -1430 THEN NULL; ELSE RAISE; END IF; END;
/

CREATE OR REPLACE TRIGGER trg_cp_servers_ins
  BEFORE INSERT ON cp_servers FOR EACH ROW
BEGIN
  :NEW.created_by    := COALESCE(SYS_CONTEXT('CP','USERID'), USER);
  :NEW.modified_by   := COALESCE(SYS_CONTEXT('CP','USERID'), USER);
  :NEW.created_time  := ROUND((CAST(SYS_EXTRACT_UTC(SYSTIMESTAMP) AS DATE) - DATE '1970-01-01') * 86400);
  :NEW.modified_time := :NEW.created_time;
  IF :NEW.created_at IS NULL THEN
    :NEW.created_at  := TO_CHAR(SYS_EXTRACT_UTC(SYSTIMESTAMP), 'YYYY-MM-DD"T"HH24:MI:SS.FF3"Z"');
  END IF;
  IF :NEW.updated_at IS NULL THEN
    :NEW.updated_at  := :NEW.created_at;
  END IF;
END;
/

CREATE OR REPLACE TRIGGER trg_cp_servers_upd
  BEFORE UPDATE ON cp_servers FOR EACH ROW
BEGIN
  :NEW.modified_by   := COALESCE(SYS_CONTEXT('CP','USERID'), USER);
  :NEW.modified_time := ROUND((CAST(SYS_EXTRACT_UTC(SYSTIMESTAMP) AS DATE) - DATE '1970-01-01') * 86400);
  :NEW.updated_at    := TO_CHAR(SYS_EXTRACT_UTC(SYSTIMESTAMP), 'YYYY-MM-DD"T"HH24:MI:SS.FF3"Z"');
END;
/

BEGIN
  EXECUTE IMMEDIATE 'CREATE UNIQUE INDEX idx_cp_servers_dp_name ON cp_servers (dp_id, name)';
EXCEPTION WHEN OTHERS THEN IF SQLCODE = -955 THEN NULL; ELSE RAISE; END IF;
END;
/

-- 16-up: Postgres `UNIQUE (DP_ID, GATEWAY_ENTITY_ID) WHERE GATEWAY_ENTITY_ID IS NOT NULL`, spelled as
-- the four sibling *_dp_gw_entity indexes are
BEGIN
  EXECUTE IMMEDIATE q'[
    CREATE UNIQUE INDEX idx_cp_servers_dp_gw_entity ON cp_servers (
      CASE WHEN gateway_entity_id IS NOT NULL THEN dp_id             ELSE NULL END,
      CASE WHEN gateway_entity_id IS NOT NULL THEN gateway_entity_id ELSE NULL END
    )
  ]';
EXCEPTION WHEN OTHERS THEN IF SQLCODE = -955 THEN NULL; ELSE RAISE; END IF;
END;
/

-- ============================================================
-- CP_TOOLS
-- ============================================================
BEGIN
  EXECUTE IMMEDIATE q'<
    CREATE TABLE cp_tools (
      id                      VARCHAR2(255)  NOT NULL,
      dp_id                   VARCHAR2(255)  NOT NULL,
      name                    VARCHAR2(255)  NOT NULL,
      display_name            VARCHAR2(255)  DEFAULT '',
      description             CLOB           DEFAULT '',
      integration_type        VARCHAR2(255)  DEFAULT 'MCP',
      request_type            VARCHAR2(64)   DEFAULT 'streamable-http',
      url                     VARCHAR2(4000) DEFAULT '',
      input_schema            CLOB           DEFAULT '{}',
      output_schema           CLOB           DEFAULT '{}',
      gateway_name            VARCHAR2(255)  DEFAULT '',
      is_active               NUMBER(1)      DEFAULT 1,
      tags                    VARCHAR2(4000) DEFAULT '[]',
      auth_type               VARCHAR2(64)   DEFAULT 'none',
      auth_value              VARCHAR2(4000) DEFAULT '',
      headers                 CLOB           DEFAULT '{}',
      jsonpath_filter         VARCHAR2(512)  DEFAULT '',
      annotations             CLOB           DEFAULT '{}',
      timeout_ms              NUMBER(10)     DEFAULT 60000,
      source                  VARCHAR2(255)  DEFAULT '',
      source_url              VARCHAR2(4000) DEFAULT '',
      wsdl_service_id         VARCHAR2(36),
      soap_action             VARCHAR2(4000),
      operation_qname         VARCHAR2(4000),
      gateway_entity_id       VARCHAR2(255),
      last_pushed_fingerprint VARCHAR2(64),
      protocol_name           VARCHAR2(4000),
      hub_origin              VARCHAR2(255)  DEFAULT '',
      -- 13-up: the name the upstream server publishes, exactly as published
      upstream_name           VARCHAR2(4000),
      -- 17-up: a kind-B tool's owner binding (no FK: a deleted server leaves the row unresolved),
      -- when its owner's listing stopped carrying it, and the gateway's per-tool definition hash
      bound_server_id         VARCHAR2(255),
      bound_fingerprint       VARCHAR2(4000),
      bound_instance_id       VARCHAR2(255),
      absent_since            VARCHAR2(50),
      tool_def_hash           VARCHAR2(4000),
      created_at    VARCHAR2(50)  DEFAULT TO_CHAR(SYS_EXTRACT_UTC(SYSTIMESTAMP),'YYYY-MM-DD"T"HH24:MI:SS.FF3"Z"') NOT NULL,
      updated_at    VARCHAR2(50)  DEFAULT TO_CHAR(SYS_EXTRACT_UTC(SYSTIMESTAMP),'YYYY-MM-DD"T"HH24:MI:SS.FF3"Z"') NOT NULL,
      created_time  NUMBER(19),
      modified_time NUMBER(19),
      created_by    VARCHAR2(255),
      modified_by   VARCHAR2(255),
      CONSTRAINT pk_cp_tools    PRIMARY KEY (id),
      CONSTRAINT fk_cp_tools_dp FOREIGN KEY (dp_id) REFERENCES gateways (id) ON DELETE CASCADE,
      CONSTRAINT cp_tools_b_binding_whole CHECK (
        ((bound_server_id IS NULL AND bound_fingerprint IS NULL AND bound_instance_id IS NULL)
          OR (bound_server_id IS NOT NULL AND bound_fingerprint IS NOT NULL AND bound_instance_id IS NOT NULL))
        AND ((tool_def_hash IS NULL AND bound_server_id IS NULL)
          OR (tool_def_hash IS NOT NULL AND bound_server_id IS NOT NULL))
        AND (absent_since IS NULL OR bound_server_id IS NOT NULL))
    )
  >';
EXCEPTION WHEN OTHERS THEN IF SQLCODE = -955 THEN NULL; ELSE RAISE; END IF;
END;
/

BEGIN EXECUTE IMMEDIATE q'[ALTER TABLE cp_tools ADD auth_type               VARCHAR2(64)   DEFAULT 'none']'; EXCEPTION WHEN OTHERS THEN IF SQLCODE = -1430 THEN NULL; ELSE RAISE; END IF; END;
/
BEGIN EXECUTE IMMEDIATE q'[ALTER TABLE cp_tools ADD auth_value              VARCHAR2(4000) DEFAULT '']';     EXCEPTION WHEN OTHERS THEN IF SQLCODE = -1430 THEN NULL; ELSE RAISE; END IF; END;
/
BEGIN EXECUTE IMMEDIATE q'[ALTER TABLE cp_tools ADD headers                 CLOB           DEFAULT '{}']';   EXCEPTION WHEN OTHERS THEN IF SQLCODE = -1430 THEN NULL; ELSE RAISE; END IF; END;
/
BEGIN EXECUTE IMMEDIATE q'[ALTER TABLE cp_tools ADD jsonpath_filter         VARCHAR2(512)  DEFAULT '']';     EXCEPTION WHEN OTHERS THEN IF SQLCODE = -1430 THEN NULL; ELSE RAISE; END IF; END;
/
BEGIN EXECUTE IMMEDIATE q'[ALTER TABLE cp_tools ADD annotations             CLOB           DEFAULT '{}']';   EXCEPTION WHEN OTHERS THEN IF SQLCODE = -1430 THEN NULL; ELSE RAISE; END IF; END;
/
BEGIN EXECUTE IMMEDIATE 'ALTER TABLE cp_tools ADD timeout_ms                NUMBER(10) DEFAULT 60000';       EXCEPTION WHEN OTHERS THEN IF SQLCODE = -1430 THEN NULL; ELSE RAISE; END IF; END;
/
BEGIN EXECUTE IMMEDIATE q'[ALTER TABLE cp_tools ADD source                  VARCHAR2(255)  DEFAULT '']';     EXCEPTION WHEN OTHERS THEN IF SQLCODE = -1430 THEN NULL; ELSE RAISE; END IF; END;
/
BEGIN EXECUTE IMMEDIATE q'[ALTER TABLE cp_tools ADD source_url              VARCHAR2(4000) DEFAULT '']';     EXCEPTION WHEN OTHERS THEN IF SQLCODE = -1430 THEN NULL; ELSE RAISE; END IF; END;
/
BEGIN EXECUTE IMMEDIATE 'ALTER TABLE cp_tools ADD wsdl_service_id           VARCHAR2(36)';  EXCEPTION WHEN OTHERS THEN IF SQLCODE = -1430 THEN NULL; ELSE RAISE; END IF; END;
/
BEGIN EXECUTE IMMEDIATE 'ALTER TABLE cp_tools ADD soap_action               VARCHAR2(4000)'; EXCEPTION WHEN OTHERS THEN IF SQLCODE = -1430 THEN NULL; ELSE RAISE; END IF; END;
/
BEGIN EXECUTE IMMEDIATE 'ALTER TABLE cp_tools ADD operation_qname           VARCHAR2(4000)'; EXCEPTION WHEN OTHERS THEN IF SQLCODE = -1430 THEN NULL; ELSE RAISE; END IF; END;
/
BEGIN EXECUTE IMMEDIATE 'ALTER TABLE cp_tools ADD gateway_entity_id         VARCHAR2(255)';  EXCEPTION WHEN OTHERS THEN IF SQLCODE = -1430 THEN NULL; ELSE RAISE; END IF; END;
/
BEGIN EXECUTE IMMEDIATE 'ALTER TABLE cp_tools ADD last_pushed_fingerprint   VARCHAR2(64)';   EXCEPTION WHEN OTHERS THEN IF SQLCODE = -1430 THEN NULL; ELSE RAISE; END IF; END;
/
BEGIN EXECUTE IMMEDIATE 'ALTER TABLE cp_tools ADD protocol_name             VARCHAR2(4000)'; EXCEPTION WHEN OTHERS THEN IF SQLCODE = -1430 THEN NULL; ELSE RAISE; END IF; END;
/
BEGIN EXECUTE IMMEDIATE q'[ALTER TABLE cp_tools ADD hub_origin              VARCHAR2(255) DEFAULT '']'; EXCEPTION WHEN OTHERS THEN IF SQLCODE = -1430 THEN NULL; ELSE RAISE; END IF; END;
/
-- 13-up
BEGIN EXECUTE IMMEDIATE 'ALTER TABLE cp_tools ADD upstream_name             VARCHAR2(4000)'; EXCEPTION WHEN OTHERS THEN IF SQLCODE = -1430 THEN NULL; ELSE RAISE; END IF; END;
/
-- 17-up
BEGIN EXECUTE IMMEDIATE 'ALTER TABLE cp_tools ADD bound_server_id           VARCHAR2(255)';  EXCEPTION WHEN OTHERS THEN IF SQLCODE = -1430 THEN NULL; ELSE RAISE; END IF; END;
/
BEGIN EXECUTE IMMEDIATE 'ALTER TABLE cp_tools ADD bound_fingerprint         VARCHAR2(4000)'; EXCEPTION WHEN OTHERS THEN IF SQLCODE = -1430 THEN NULL; ELSE RAISE; END IF; END;
/
BEGIN EXECUTE IMMEDIATE 'ALTER TABLE cp_tools ADD bound_instance_id         VARCHAR2(255)';  EXCEPTION WHEN OTHERS THEN IF SQLCODE = -1430 THEN NULL; ELSE RAISE; END IF; END;
/
BEGIN EXECUTE IMMEDIATE 'ALTER TABLE cp_tools ADD absent_since              VARCHAR2(50)';   EXCEPTION WHEN OTHERS THEN IF SQLCODE = -1430 THEN NULL; ELSE RAISE; END IF; END;
/
BEGIN EXECUTE IMMEDIATE 'ALTER TABLE cp_tools ADD tool_def_hash             VARCHAR2(4000)'; EXCEPTION WHEN OTHERS THEN IF SQLCODE = -1430 THEN NULL; ELSE RAISE; END IF; END;
/
-- The owner and its binding go together: all three BOUND_* set or all NULL, the tool hash held exactly
-- when the row is bound, and only a bound row can be absent. Every pre-existing row has all five NULL.
BEGIN
  EXECUTE IMMEDIATE q'[ALTER TABLE cp_tools ADD CONSTRAINT cp_tools_b_binding_whole CHECK (
    ((bound_server_id IS NULL AND bound_fingerprint IS NULL AND bound_instance_id IS NULL)
      OR (bound_server_id IS NOT NULL AND bound_fingerprint IS NOT NULL AND bound_instance_id IS NOT NULL))
    AND ((tool_def_hash IS NULL AND bound_server_id IS NULL)
      OR (tool_def_hash IS NOT NULL AND bound_server_id IS NOT NULL))
    AND (absent_since IS NULL OR bound_server_id IS NOT NULL))]';
EXCEPTION WHEN OTHERS THEN IF SQLCODE = -2264 THEN NULL; ELSE RAISE; END IF;
END;
/

CREATE OR REPLACE TRIGGER trg_cp_tools_ins
  BEFORE INSERT ON cp_tools FOR EACH ROW
BEGIN
  :NEW.created_by    := COALESCE(SYS_CONTEXT('CP','USERID'), USER);
  :NEW.modified_by   := COALESCE(SYS_CONTEXT('CP','USERID'), USER);
  :NEW.created_time  := ROUND((CAST(SYS_EXTRACT_UTC(SYSTIMESTAMP) AS DATE) - DATE '1970-01-01') * 86400);
  :NEW.modified_time := :NEW.created_time;
  IF :NEW.created_at IS NULL THEN
    :NEW.created_at  := TO_CHAR(SYS_EXTRACT_UTC(SYSTIMESTAMP), 'YYYY-MM-DD"T"HH24:MI:SS.FF3"Z"');
  END IF;
  IF :NEW.updated_at IS NULL THEN
    :NEW.updated_at  := :NEW.created_at;
  END IF;
END;
/

CREATE OR REPLACE TRIGGER trg_cp_tools_upd
  BEFORE UPDATE ON cp_tools FOR EACH ROW
BEGIN
  :NEW.modified_by   := COALESCE(SYS_CONTEXT('CP','USERID'), USER);
  :NEW.modified_time := ROUND((CAST(SYS_EXTRACT_UTC(SYSTIMESTAMP) AS DATE) - DATE '1970-01-01') * 86400);
  :NEW.updated_at    := TO_CHAR(SYS_EXTRACT_UTC(SYSTIMESTAMP), 'YYYY-MM-DD"T"HH24:MI:SS.FF3"Z"');
END;
/

BEGIN
  EXECUTE IMMEDIATE 'CREATE UNIQUE INDEX idx_cp_tools_dp_name ON cp_tools (dp_id, name)';
EXCEPTION WHEN OTHERS THEN IF SQLCODE = -955 THEN NULL; ELSE RAISE; END IF;
END;
/

BEGIN
  EXECUTE IMMEDIATE q'[
    CREATE UNIQUE INDEX idx_cp_tools_dp_gw_entity ON cp_tools (
      CASE WHEN gateway_entity_id IS NOT NULL THEN dp_id             ELSE NULL END,
      CASE WHEN gateway_entity_id IS NOT NULL THEN gateway_entity_id ELSE NULL END
    )
  ]';
EXCEPTION WHEN OTHERS THEN IF SQLCODE = -955 THEN NULL; ELSE RAISE; END IF;
END;
/

BEGIN
  EXECUTE IMMEDIATE 'CREATE INDEX idx_cp_tools_wsdl_service_id ON cp_tools (wsdl_service_id)';
EXCEPTION WHEN OTHERS THEN IF SQLCODE = -955 THEN NULL; ELSE RAISE; END IF;
END;
/

-- ============================================================
-- CP_VIRTUAL_SERVERS
-- ============================================================
BEGIN
  EXECUTE IMMEDIATE q'<
    CREATE TABLE cp_virtual_servers (
      id                      VARCHAR2(255)  NOT NULL,
      dp_id                   VARCHAR2(255)  NOT NULL,
      name                    VARCHAR2(255)  NOT NULL,
      description             VARCHAR2(4000) DEFAULT '',
      tool_ids                VARCHAR2(4000) DEFAULT '[]',
      resource_ids            VARCHAR2(4000) DEFAULT '[]',
      prompt_ids              VARCHAR2(4000) DEFAULT '[]',
      is_active               NUMBER(1)      DEFAULT 1,
      tags                    VARCHAR2(4000) DEFAULT '[]',
      require_auth            NUMBER(1)      DEFAULT 0,
      permissions             CLOB           DEFAULT '[]',
      oauth_config            VARCHAR2(4000) DEFAULT '{}',
      gateway_entity_id       VARCHAR2(255),
      last_pushed_fingerprint VARCHAR2(64),
      push_error              VARCHAR2(4000),
      -- 3-up (PCP-24485): wildcard tool import from a named gateway
      include_all_tools_from  CLOB           DEFAULT '[]',
      -- 17-up: versioned JSON, each selected tool's pin. CLOB: read and written whole, never compared
      -- in SQL (the Virtual Server's members CAS runs on tool_ids, not here)
      tool_pins               CLOB,
      created_at    VARCHAR2(50)  DEFAULT TO_CHAR(SYS_EXTRACT_UTC(SYSTIMESTAMP),'YYYY-MM-DD"T"HH24:MI:SS.FF3"Z"') NOT NULL,
      updated_at    VARCHAR2(50)  DEFAULT TO_CHAR(SYS_EXTRACT_UTC(SYSTIMESTAMP),'YYYY-MM-DD"T"HH24:MI:SS.FF3"Z"') NOT NULL,
      created_time  NUMBER(19),
      modified_time NUMBER(19),
      created_by    VARCHAR2(255),
      modified_by   VARCHAR2(255),
      CONSTRAINT pk_cp_virtual_servers PRIMARY KEY (id),
      CONSTRAINT fk_cp_vs_dp FOREIGN KEY (dp_id) REFERENCES gateways (id) ON DELETE CASCADE
    )
  >';
EXCEPTION WHEN OTHERS THEN IF SQLCODE = -955 THEN NULL; ELSE RAISE; END IF;
END;
/

BEGIN EXECUTE IMMEDIATE 'ALTER TABLE cp_virtual_servers ADD require_auth            NUMBER(1) DEFAULT 0'; EXCEPTION WHEN OTHERS THEN IF SQLCODE = -1430 THEN NULL; ELSE RAISE; END IF; END;
/
BEGIN EXECUTE IMMEDIATE q'<ALTER TABLE cp_virtual_servers ADD permissions           CLOB           DEFAULT '[]'>'; EXCEPTION WHEN OTHERS THEN IF SQLCODE = -1430 THEN NULL; ELSE RAISE; END IF; END;
/
BEGIN EXECUTE IMMEDIATE q'[ALTER TABLE cp_virtual_servers ADD oauth_config          VARCHAR2(4000) DEFAULT '{}']'; EXCEPTION WHEN OTHERS THEN IF SQLCODE = -1430 THEN NULL; ELSE RAISE; END IF; END;
/
BEGIN EXECUTE IMMEDIATE 'ALTER TABLE cp_virtual_servers ADD gateway_entity_id       VARCHAR2(255)'; EXCEPTION WHEN OTHERS THEN IF SQLCODE = -1430 THEN NULL; ELSE RAISE; END IF; END;
/
BEGIN EXECUTE IMMEDIATE 'ALTER TABLE cp_virtual_servers ADD last_pushed_fingerprint VARCHAR2(64)';  EXCEPTION WHEN OTHERS THEN IF SQLCODE = -1430 THEN NULL; ELSE RAISE; END IF; END;
/
BEGIN EXECUTE IMMEDIATE 'ALTER TABLE cp_virtual_servers ADD push_error              VARCHAR2(4000)'; EXCEPTION WHEN OTHERS THEN IF SQLCODE = -1430 THEN NULL; ELSE RAISE; END IF; END;
/
-- 3-up (PCP-24485)
BEGIN EXECUTE IMMEDIATE q'<ALTER TABLE cp_virtual_servers ADD include_all_tools_from CLOB           DEFAULT '[]'>'; EXCEPTION WHEN OTHERS THEN IF SQLCODE = -1430 THEN NULL; ELSE RAISE; END IF; END;
/
-- 17-up
BEGIN EXECUTE IMMEDIATE 'ALTER TABLE cp_virtual_servers ADD tool_pins               CLOB'; EXCEPTION WHEN OTHERS THEN IF SQLCODE = -1430 THEN NULL; ELSE RAISE; END IF; END;
/

CREATE OR REPLACE TRIGGER trg_cp_vs_ins
  BEFORE INSERT ON cp_virtual_servers FOR EACH ROW
BEGIN
  :NEW.created_by    := COALESCE(SYS_CONTEXT('CP','USERID'), USER);
  :NEW.modified_by   := COALESCE(SYS_CONTEXT('CP','USERID'), USER);
  :NEW.created_time  := ROUND((CAST(SYS_EXTRACT_UTC(SYSTIMESTAMP) AS DATE) - DATE '1970-01-01') * 86400);
  :NEW.modified_time := :NEW.created_time;
  IF :NEW.created_at IS NULL THEN
    :NEW.created_at  := TO_CHAR(SYS_EXTRACT_UTC(SYSTIMESTAMP), 'YYYY-MM-DD"T"HH24:MI:SS.FF3"Z"');
  END IF;
  IF :NEW.updated_at IS NULL THEN
    :NEW.updated_at  := :NEW.created_at;
  END IF;
END;
/

CREATE OR REPLACE TRIGGER trg_cp_vs_upd
  BEFORE UPDATE ON cp_virtual_servers FOR EACH ROW
BEGIN
  :NEW.modified_by   := COALESCE(SYS_CONTEXT('CP','USERID'), USER);
  :NEW.modified_time := ROUND((CAST(SYS_EXTRACT_UTC(SYSTIMESTAMP) AS DATE) - DATE '1970-01-01') * 86400);
  :NEW.updated_at    := TO_CHAR(SYS_EXTRACT_UTC(SYSTIMESTAMP), 'YYYY-MM-DD"T"HH24:MI:SS.FF3"Z"');
END;
/

BEGIN
  EXECUTE IMMEDIATE 'CREATE UNIQUE INDEX idx_cp_virtual_servers_dp_name ON cp_virtual_servers (dp_id, name)';
EXCEPTION WHEN OTHERS THEN IF SQLCODE = -955 THEN NULL; ELSE RAISE; END IF;
END;
/

BEGIN
  EXECUTE IMMEDIATE q'[
    CREATE UNIQUE INDEX idx_cp_vs_dp_gw_entity ON cp_virtual_servers (
      CASE WHEN gateway_entity_id IS NOT NULL THEN dp_id             ELSE NULL END,
      CASE WHEN gateway_entity_id IS NOT NULL THEN gateway_entity_id ELSE NULL END
    )
  ]';
EXCEPTION WHEN OTHERS THEN IF SQLCODE = -955 THEN NULL; ELSE RAISE; END IF;
END;
/

-- ============================================================
-- CP_PROMPTS
-- ============================================================
BEGIN
  EXECUTE IMMEDIATE q'<
    CREATE TABLE cp_prompts (
      id                      VARCHAR2(255)  NOT NULL,
      dp_id                   VARCHAR2(255)  NOT NULL,
      name                    VARCHAR2(255)  NOT NULL,
      description             VARCHAR2(4000) DEFAULT '',
      template                CLOB           DEFAULT '',
      input_schema            CLOB           DEFAULT '{}',
      gateway_name            VARCHAR2(255)  DEFAULT '',
      is_active               NUMBER(1)      DEFAULT 1,
      tags                    VARCHAR2(4000) DEFAULT '[]',
      gateway_entity_id       VARCHAR2(255),
      last_pushed_fingerprint VARCHAR2(64),
      hub_origin              VARCHAR2(255)  DEFAULT '',
      created_at    VARCHAR2(50)  DEFAULT TO_CHAR(SYS_EXTRACT_UTC(SYSTIMESTAMP),'YYYY-MM-DD"T"HH24:MI:SS.FF3"Z"') NOT NULL,
      updated_at    VARCHAR2(50)  DEFAULT TO_CHAR(SYS_EXTRACT_UTC(SYSTIMESTAMP),'YYYY-MM-DD"T"HH24:MI:SS.FF3"Z"') NOT NULL,
      created_time  NUMBER(19),
      modified_time NUMBER(19),
      created_by    VARCHAR2(255),
      modified_by   VARCHAR2(255),
      CONSTRAINT pk_cp_prompts    PRIMARY KEY (id),
      CONSTRAINT fk_cp_prompts_dp FOREIGN KEY (dp_id) REFERENCES gateways (id) ON DELETE CASCADE
    )
  >';
EXCEPTION WHEN OTHERS THEN IF SQLCODE = -955 THEN NULL; ELSE RAISE; END IF;
END;
/

BEGIN EXECUTE IMMEDIATE 'ALTER TABLE cp_prompts ADD gateway_entity_id       VARCHAR2(255)'; EXCEPTION WHEN OTHERS THEN IF SQLCODE = -1430 THEN NULL; ELSE RAISE; END IF; END;
/
BEGIN EXECUTE IMMEDIATE 'ALTER TABLE cp_prompts ADD last_pushed_fingerprint  VARCHAR2(64)';  EXCEPTION WHEN OTHERS THEN IF SQLCODE = -1430 THEN NULL; ELSE RAISE; END IF; END;
/
BEGIN EXECUTE IMMEDIATE q'[ALTER TABLE cp_prompts ADD hub_origin            VARCHAR2(255) DEFAULT '']'; EXCEPTION WHEN OTHERS THEN IF SQLCODE = -1430 THEN NULL; ELSE RAISE; END IF; END;
/

CREATE OR REPLACE TRIGGER trg_cp_prompts_ins
  BEFORE INSERT ON cp_prompts FOR EACH ROW
BEGIN
  :NEW.created_by    := COALESCE(SYS_CONTEXT('CP','USERID'), USER);
  :NEW.modified_by   := COALESCE(SYS_CONTEXT('CP','USERID'), USER);
  :NEW.created_time  := ROUND((CAST(SYS_EXTRACT_UTC(SYSTIMESTAMP) AS DATE) - DATE '1970-01-01') * 86400);
  :NEW.modified_time := :NEW.created_time;
  IF :NEW.created_at IS NULL THEN
    :NEW.created_at  := TO_CHAR(SYS_EXTRACT_UTC(SYSTIMESTAMP), 'YYYY-MM-DD"T"HH24:MI:SS.FF3"Z"');
  END IF;
  IF :NEW.updated_at IS NULL THEN
    :NEW.updated_at  := :NEW.created_at;
  END IF;
END;
/

CREATE OR REPLACE TRIGGER trg_cp_prompts_upd
  BEFORE UPDATE ON cp_prompts FOR EACH ROW
BEGIN
  :NEW.modified_by   := COALESCE(SYS_CONTEXT('CP','USERID'), USER);
  :NEW.modified_time := ROUND((CAST(SYS_EXTRACT_UTC(SYSTIMESTAMP) AS DATE) - DATE '1970-01-01') * 86400);
  :NEW.updated_at    := TO_CHAR(SYS_EXTRACT_UTC(SYSTIMESTAMP), 'YYYY-MM-DD"T"HH24:MI:SS.FF3"Z"');
END;
/

BEGIN
  EXECUTE IMMEDIATE 'CREATE UNIQUE INDEX idx_cp_prompts_dp_name ON cp_prompts (dp_id, name)';
EXCEPTION WHEN OTHERS THEN IF SQLCODE = -955 THEN NULL; ELSE RAISE; END IF;
END;
/

BEGIN
  EXECUTE IMMEDIATE q'[
    CREATE UNIQUE INDEX idx_cp_prompts_dp_gw_entity ON cp_prompts (
      CASE WHEN gateway_entity_id IS NOT NULL THEN dp_id             ELSE NULL END,
      CASE WHEN gateway_entity_id IS NOT NULL THEN gateway_entity_id ELSE NULL END
    )
  ]';
EXCEPTION WHEN OTHERS THEN IF SQLCODE = -955 THEN NULL; ELSE RAISE; END IF;
END;
/

-- ============================================================
-- CP_RESOURCES
-- ============================================================
BEGIN
  EXECUTE IMMEDIATE q'<
    CREATE TABLE cp_resources (
      id                      VARCHAR2(255)  NOT NULL,
      dp_id                   VARCHAR2(255)  NOT NULL,
      uri                     VARCHAR2(255)  NOT NULL,
      uri_template            VARCHAR2(4000) DEFAULT '',
      name                    VARCHAR2(255)  NOT NULL,
      description             VARCHAR2(4000) DEFAULT '',
      mime_type               VARCHAR2(128)  DEFAULT 'text/plain',
      content                 CLOB           DEFAULT '',
      "size"                  NUMBER(19),
      gateway_name            VARCHAR2(255)  DEFAULT '',
      is_active               NUMBER(1)      DEFAULT 1,
      tags                    VARCHAR2(4000) DEFAULT '[]',
      gateway_entity_id       VARCHAR2(255),
      last_pushed_fingerprint VARCHAR2(64),
      hub_origin              VARCHAR2(255)  DEFAULT '',
      created_at    VARCHAR2(50)  DEFAULT TO_CHAR(SYS_EXTRACT_UTC(SYSTIMESTAMP),'YYYY-MM-DD"T"HH24:MI:SS.FF3"Z"') NOT NULL,
      updated_at    VARCHAR2(50)  DEFAULT TO_CHAR(SYS_EXTRACT_UTC(SYSTIMESTAMP),'YYYY-MM-DD"T"HH24:MI:SS.FF3"Z"') NOT NULL,
      created_time  NUMBER(19),
      modified_time NUMBER(19),
      created_by    VARCHAR2(255),
      modified_by   VARCHAR2(255),
      CONSTRAINT pk_cp_resources    PRIMARY KEY (id),
      CONSTRAINT fk_cp_resources_dp FOREIGN KEY (dp_id) REFERENCES gateways (id) ON DELETE CASCADE
    )
  >';
EXCEPTION WHEN OTHERS THEN IF SQLCODE = -955 THEN NULL; ELSE RAISE; END IF;
END;
/

BEGIN EXECUTE IMMEDIATE q'[ALTER TABLE cp_resources ADD uri_template           VARCHAR2(4000) DEFAULT '']'; EXCEPTION WHEN OTHERS THEN IF SQLCODE = -1430 THEN NULL; ELSE RAISE; END IF; END;
/
BEGIN EXECUTE IMMEDIATE 'ALTER TABLE cp_resources ADD "size"                   NUMBER(19)';    EXCEPTION WHEN OTHERS THEN IF SQLCODE = -1430 THEN NULL; ELSE RAISE; END IF; END;
/
BEGIN EXECUTE IMMEDIATE 'ALTER TABLE cp_resources ADD gateway_entity_id        VARCHAR2(255)'; EXCEPTION WHEN OTHERS THEN IF SQLCODE = -1430 THEN NULL; ELSE RAISE; END IF; END;
/
BEGIN EXECUTE IMMEDIATE 'ALTER TABLE cp_resources ADD last_pushed_fingerprint  VARCHAR2(64)';  EXCEPTION WHEN OTHERS THEN IF SQLCODE = -1430 THEN NULL; ELSE RAISE; END IF; END;
/
BEGIN EXECUTE IMMEDIATE q'[ALTER TABLE cp_resources ADD hub_origin             VARCHAR2(255) DEFAULT '']'; EXCEPTION WHEN OTHERS THEN IF SQLCODE = -1430 THEN NULL; ELSE RAISE; END IF; END;
/

CREATE OR REPLACE TRIGGER trg_cp_resources_ins
  BEFORE INSERT ON cp_resources FOR EACH ROW
BEGIN
  :NEW.created_by    := COALESCE(SYS_CONTEXT('CP','USERID'), USER);
  :NEW.modified_by   := COALESCE(SYS_CONTEXT('CP','USERID'), USER);
  :NEW.created_time  := ROUND((CAST(SYS_EXTRACT_UTC(SYSTIMESTAMP) AS DATE) - DATE '1970-01-01') * 86400);
  :NEW.modified_time := :NEW.created_time;
  IF :NEW.created_at IS NULL THEN
    :NEW.created_at  := TO_CHAR(SYS_EXTRACT_UTC(SYSTIMESTAMP), 'YYYY-MM-DD"T"HH24:MI:SS.FF3"Z"');
  END IF;
  IF :NEW.updated_at IS NULL THEN
    :NEW.updated_at  := :NEW.created_at;
  END IF;
END;
/

CREATE OR REPLACE TRIGGER trg_cp_resources_upd
  BEFORE UPDATE ON cp_resources FOR EACH ROW
BEGIN
  :NEW.modified_by   := COALESCE(SYS_CONTEXT('CP','USERID'), USER);
  :NEW.modified_time := ROUND((CAST(SYS_EXTRACT_UTC(SYSTIMESTAMP) AS DATE) - DATE '1970-01-01') * 86400);
  :NEW.updated_at    := TO_CHAR(SYS_EXTRACT_UTC(SYSTIMESTAMP), 'YYYY-MM-DD"T"HH24:MI:SS.FF3"Z"');
END;
/

BEGIN
  EXECUTE IMMEDIATE 'CREATE UNIQUE INDEX idx_cp_resources_dp_name ON cp_resources (dp_id, name)';
EXCEPTION WHEN OTHERS THEN IF SQLCODE = -955 THEN NULL; ELSE RAISE; END IF;
END;
/

BEGIN
  EXECUTE IMMEDIATE q'[
    CREATE UNIQUE INDEX idx_cp_resources_dp_gw_entity ON cp_resources (
      CASE WHEN gateway_entity_id IS NOT NULL THEN dp_id             ELSE NULL END,
      CASE WHEN gateway_entity_id IS NOT NULL THEN gateway_entity_id ELSE NULL END
    )
  ]';
EXCEPTION WHEN OTHERS THEN IF SQLCODE = -955 THEN NULL; ELSE RAISE; END IF;
END;
/

-- ============================================================
-- GOVERNANCE_PROFILES
-- ============================================================
BEGIN
  EXECUTE IMMEDIATE q'[
    CREATE TABLE governance_profiles (
      id              VARCHAR2(255)  NOT NULL,
      name            VARCHAR2(255)  NOT NULL,
      description     CLOB           DEFAULT '',
      config          CLOB           DEFAULT '{}',
      built_in        NUMBER(1)      DEFAULT 0,
      subscription_id VARCHAR2(255)  DEFAULT 'default' NOT NULL,
      created_at    VARCHAR2(50)  DEFAULT TO_CHAR(SYS_EXTRACT_UTC(SYSTIMESTAMP),'YYYY-MM-DD"T"HH24:MI:SS.FF3"Z"') NOT NULL,
      updated_at    VARCHAR2(50)  DEFAULT TO_CHAR(SYS_EXTRACT_UTC(SYSTIMESTAMP),'YYYY-MM-DD"T"HH24:MI:SS.FF3"Z"') NOT NULL,
      created_time  NUMBER(19),
      modified_time NUMBER(19),
      created_by    VARCHAR2(255),
      modified_by   VARCHAR2(255),
      CONSTRAINT pk_governance_profiles   PRIMARY KEY (id),
      CONSTRAINT uq_gov_profiles_sub_name UNIQUE (subscription_id, name)
    )
  ]';
EXCEPTION WHEN OTHERS THEN IF SQLCODE = -955 THEN NULL; ELSE RAISE; END IF;
END;
/

BEGIN EXECUTE IMMEDIATE q'[ALTER TABLE governance_profiles ADD subscription_id VARCHAR2(255) DEFAULT 'default' NOT NULL]'; EXCEPTION WHEN OTHERS THEN IF SQLCODE = -1430 THEN NULL; ELSE RAISE; END IF; END;
/
BEGIN EXECUTE IMMEDIATE 'ALTER TABLE governance_profiles DROP CONSTRAINT governance_profiles_name_key'; EXCEPTION WHEN OTHERS THEN IF SQLCODE = -2443 THEN NULL; ELSE RAISE; END IF; END;
/
BEGIN
  EXECUTE IMMEDIATE 'ALTER TABLE governance_profiles ADD CONSTRAINT uq_gov_profiles_sub_name UNIQUE (subscription_id, name)';
EXCEPTION WHEN OTHERS THEN IF SQLCODE = -2261 THEN NULL; ELSE RAISE; END IF;
END;
/

BEGIN
  EXECUTE IMMEDIATE 'CREATE INDEX idx_governance_profiles_subscription_id ON governance_profiles (subscription_id)';
EXCEPTION WHEN OTHERS THEN IF SQLCODE = -955 THEN NULL; ELSE RAISE; END IF;
END;
/

CREATE OR REPLACE TRIGGER trg_governance_profiles_ins
  BEFORE INSERT ON governance_profiles FOR EACH ROW
BEGIN
  :NEW.created_by    := COALESCE(SYS_CONTEXT('CP','USERID'), USER);
  :NEW.modified_by   := COALESCE(SYS_CONTEXT('CP','USERID'), USER);
  :NEW.created_time  := ROUND((CAST(SYS_EXTRACT_UTC(SYSTIMESTAMP) AS DATE) - DATE '1970-01-01') * 86400);
  :NEW.modified_time := :NEW.created_time;
  IF :NEW.created_at IS NULL THEN
    :NEW.created_at  := TO_CHAR(SYS_EXTRACT_UTC(SYSTIMESTAMP), 'YYYY-MM-DD"T"HH24:MI:SS.FF3"Z"');
  END IF;
  IF :NEW.updated_at IS NULL THEN
    :NEW.updated_at  := :NEW.created_at;
  END IF;
END;
/

CREATE OR REPLACE TRIGGER trg_governance_profiles_upd
  BEFORE UPDATE ON governance_profiles FOR EACH ROW
BEGIN
  :NEW.modified_by   := COALESCE(SYS_CONTEXT('CP','USERID'), USER);
  :NEW.modified_time := ROUND((CAST(SYS_EXTRACT_UTC(SYSTIMESTAMP) AS DATE) - DATE '1970-01-01') * 86400);
  :NEW.updated_at    := TO_CHAR(SYS_EXTRACT_UTC(SYSTIMESTAMP), 'YYYY-MM-DD"T"HH24:MI:SS.FF3"Z"');
END;
/

-- Built-in profile seeds — MERGE is the Oracle equivalent of ON CONFLICT DO NOTHING
MERGE INTO governance_profiles t USING (SELECT 'profile-strict' AS id FROM DUAL) s ON (t.id = s.id)
WHEN NOT MATCHED THEN INSERT (id, name, description, config, built_in)
  VALUES ('profile-strict','Strict','Maximum security — PII filter, rate limiting, SQL sanitization all enabled','{"piiFilter":true,"rateLimiting":true,"sqlSanitization":true}',1);

MERGE INTO governance_profiles t USING (SELECT 'profile-standard' AS id FROM DUAL) s ON (t.id = s.id)
WHEN NOT MATCHED THEN INSERT (id, name, description, config, built_in)
  VALUES ('profile-standard','Standard','Balanced — PII filter and rate limiting enabled','{"piiFilter":true,"rateLimiting":true,"sqlSanitization":false}',1);

MERGE INTO governance_profiles t USING (SELECT 'profile-development' AS id FROM DUAL) s ON (t.id = s.id)
WHEN NOT MATCHED THEN INSERT (id, name, description, config, built_in)
  VALUES ('profile-development','Development','Minimal restrictions for dev/test environments','{"piiFilter":false,"rateLimiting":false,"sqlSanitization":false}',1);

-- ============================================================
-- MCP_TOKENS
-- Note: CREATED_AT is epoch seconds (INTEGER) here, matching the Postgres DDL.
--       It is NOT an ISO string like the other tables.
-- ============================================================
BEGIN
  EXECUTE IMMEDIATE q'[
    CREATE TABLE mcp_tokens (
      id              VARCHAR2(255) NOT NULL,
      name            VARCHAR2(255) NOT NULL,
      owner_email     VARCHAR2(255) NOT NULL,
      dp_id           VARCHAR2(255),
      subscription_id VARCHAR2(255) DEFAULT 'default' NOT NULL,
      region          VARCHAR2(255) DEFAULT 'global'  NOT NULL,
      cf_server_id    VARCHAR2(255),
      cf_token_id     VARCHAR2(255),
      permissions     CLOB          ,
      ip_restrictions VARCHAR2(4000),
      created_at      NUMBER(19)   NOT NULL,
      expires_at      NUMBER(19),
      revoked         NUMBER(1)    DEFAULT 0,
      revoked_at      NUMBER(19),
      last_used_at    NUMBER(19),
      created_time  NUMBER(19),
      modified_time NUMBER(19),
      created_by    VARCHAR2(255),
      modified_by   VARCHAR2(255),
      CONSTRAINT pk_mcp_tokens          PRIMARY KEY (id),
      CONSTRAINT uq_mcp_tokens_sub_name UNIQUE (subscription_id, name),
      CONSTRAINT fk_mcp_tokens_dp       FOREIGN KEY (dp_id) REFERENCES gateways (id) ON DELETE SET NULL
    )
  ]';
EXCEPTION WHEN OTHERS THEN IF SQLCODE = -955 THEN NULL; ELSE RAISE; END IF;
END;
/

BEGIN EXECUTE IMMEDIATE 'ALTER TABLE mcp_tokens ADD revoked_at      NUMBER(19)'; EXCEPTION WHEN OTHERS THEN IF SQLCODE = -1430 THEN NULL; ELSE RAISE; END IF; END;
/
BEGIN EXECUTE IMMEDIATE 'ALTER TABLE mcp_tokens ADD last_used_at    NUMBER(19)'; EXCEPTION WHEN OTHERS THEN IF SQLCODE = -1430 THEN NULL; ELSE RAISE; END IF; END;
/
BEGIN EXECUTE IMMEDIATE q'[ALTER TABLE mcp_tokens ADD subscription_id VARCHAR2(255) DEFAULT 'default' NOT NULL]'; EXCEPTION WHEN OTHERS THEN IF SQLCODE = -1430 THEN NULL; ELSE RAISE; END IF; END;
/
BEGIN EXECUTE IMMEDIATE q'[ALTER TABLE mcp_tokens ADD region          VARCHAR2(255) DEFAULT 'global'  NOT NULL]'; EXCEPTION WHEN OTHERS THEN IF SQLCODE = -1430 THEN NULL; ELSE RAISE; END IF; END;
/
BEGIN EXECUTE IMMEDIATE 'ALTER TABLE mcp_tokens DROP CONSTRAINT mcp_tokens_name_uq'; EXCEPTION WHEN OTHERS THEN IF SQLCODE = -2443 THEN NULL; ELSE RAISE; END IF; END;
/
BEGIN
  EXECUTE IMMEDIATE 'ALTER TABLE mcp_tokens ADD CONSTRAINT uq_mcp_tokens_sub_name UNIQUE (subscription_id, name)';
EXCEPTION WHEN OTHERS THEN IF SQLCODE = -2261 THEN NULL; ELSE RAISE; END IF;
END;
/

CREATE OR REPLACE TRIGGER trg_mcp_tokens_ins
  BEFORE INSERT ON mcp_tokens FOR EACH ROW
BEGIN
  :NEW.created_by    := COALESCE(SYS_CONTEXT('CP','USERID'), USER);
  :NEW.modified_by   := COALESCE(SYS_CONTEXT('CP','USERID'), USER);
  :NEW.created_time  := ROUND((CAST(SYS_EXTRACT_UTC(SYSTIMESTAMP) AS DATE) - DATE '1970-01-01') * 86400);
  :NEW.modified_time := :NEW.created_time;
END;
/

CREATE OR REPLACE TRIGGER trg_mcp_tokens_upd
  BEFORE UPDATE ON mcp_tokens FOR EACH ROW
BEGIN
  :NEW.modified_by   := COALESCE(SYS_CONTEXT('CP','USERID'), USER);
  :NEW.modified_time := ROUND((CAST(SYS_EXTRACT_UTC(SYSTIMESTAMP) AS DATE) - DATE '1970-01-01') * 86400);
END;
/

BEGIN
  EXECUTE IMMEDIATE 'CREATE INDEX idx_mcp_tokens_dp_id ON mcp_tokens (dp_id)';
EXCEPTION WHEN OTHERS THEN IF SQLCODE = -955 THEN NULL; ELSE RAISE; END IF;
END;
/

BEGIN
  EXECUTE IMMEDIATE 'CREATE INDEX idx_mcp_tokens_subscription_id ON mcp_tokens (subscription_id)';
EXCEPTION WHEN OTHERS THEN IF SQLCODE = -955 THEN NULL; ELSE RAISE; END IF;
END;
/

-- ============================================================
-- CP_CATALOG_ENTRIES
-- ============================================================
BEGIN
  EXECUTE IMMEDIATE q'[
    CREATE TABLE cp_catalog_entries (
      subscription_id    VARCHAR2(255)  DEFAULT 'default' NOT NULL,
      name               VARCHAR2(255)  NOT NULL,
      version            VARCHAR2(64)   DEFAULT '1.0.0'   NOT NULL,
      server_detail_json CLOB           NOT NULL,
      status             VARCHAR2(64)   DEFAULT 'active'  NOT NULL,
      status_message     VARCHAR2(4000),
      status_changed_at  VARCHAR2(50)   NOT NULL,
      is_latest          NUMBER(1)      DEFAULT 1         NOT NULL,
      published_at       VARCHAR2(50)   NOT NULL,
      updated_at         VARCHAR2(50)   NOT NULL,
      CONSTRAINT pk_cp_catalog_entries PRIMARY KEY (subscription_id, name, version)
    )
  ]';
EXCEPTION WHEN OTHERS THEN IF SQLCODE = -955 THEN NULL; ELSE RAISE; END IF;
END;
/

BEGIN
  EXECUTE IMMEDIATE 'CREATE INDEX idx_catalog_status  ON cp_catalog_entries (subscription_id, status)';
EXCEPTION WHEN OTHERS THEN IF SQLCODE = -955 THEN NULL; ELSE RAISE; END IF;
END;
/

BEGIN
  EXECUTE IMMEDIATE 'CREATE INDEX idx_catalog_updated ON cp_catalog_entries (updated_at)';
EXCEPTION WHEN OTHERS THEN IF SQLCODE = -955 THEN NULL; ELSE RAISE; END IF;
END;
/

-- ============================================================
-- CP_CATALOG_SEED_TOMBSTONES
-- ============================================================
BEGIN
  EXECUTE IMMEDIATE q'[
    CREATE TABLE cp_catalog_seed_tombstones (
      subscription_id VARCHAR2(255) DEFAULT 'default' NOT NULL,
      name            VARCHAR2(255) NOT NULL,
      deleted_at      VARCHAR2(50)  NOT NULL,
      CONSTRAINT pk_cp_catalog_tomb PRIMARY KEY (subscription_id, name)
    )
  ]';
EXCEPTION WHEN OTHERS THEN IF SQLCODE = -955 THEN NULL; ELSE RAISE; END IF;
END;
/

-- ============================================================
-- CP_PLUGIN_ASSIGNMENTS
-- ON UPDATE CASCADE on vs_id is unsupported by Oracle FK constraints.
-- Emulated by trigger trg_cp_vs_id_update defined below (after this table).
-- ============================================================
BEGIN
  EXECUTE IMMEDIATE q'[
    CREATE TABLE cp_plugin_assignments (
      id            VARCHAR2(255)  NOT NULL,
      dp_id         VARCHAR2(255)  NOT NULL,
      vs_id         VARCHAR2(255)  NOT NULL,
      plugin_id     VARCHAR2(255)  NOT NULL,
      hook          VARCHAR2(64)   NOT NULL,
      scope         VARCHAR2(16)   DEFAULT 'vs'      NOT NULL,
      -- Oracle: '' = NULL for VARCHAR2; NOT NULL removed — see idx_cp_plugin_assignments_unique (NVL sentinel)
      tool_name     VARCHAR2(255)  DEFAULT '',
      "mode"        VARCHAR2(32)   DEFAULT 'enforce' NOT NULL,
      priority      NUMBER(10)     DEFAULT 50        NOT NULL,
      config        CLOB           DEFAULT '{}'      NOT NULL,
      on_error      VARCHAR2(16),
      created_at    VARCHAR2(50)   DEFAULT TO_CHAR(SYS_EXTRACT_UTC(SYSTIMESTAMP),'YYYY-MM-DD"T"HH24:MI:SS.FF3"Z"') NOT NULL,
      updated_at    VARCHAR2(50)   DEFAULT TO_CHAR(SYS_EXTRACT_UTC(SYSTIMESTAMP),'YYYY-MM-DD"T"HH24:MI:SS.FF3"Z"') NOT NULL,
      created_time  NUMBER(19),
      modified_time NUMBER(19),
      created_by    VARCHAR2(255),
      modified_by   VARCHAR2(255),
      CONSTRAINT pk_cp_plugin_assignments PRIMARY KEY (id),
      CONSTRAINT chk_cpa_scope CHECK (scope IN ('vs','tool')),
      CONSTRAINT fk_cpa_dp FOREIGN KEY (dp_id) REFERENCES gateways (id) ON DELETE CASCADE,
      CONSTRAINT fk_cpa_vs FOREIGN KEY (vs_id) REFERENCES cp_virtual_servers (id) ON DELETE CASCADE
    )
  ]';
EXCEPTION WHEN OTHERS THEN IF SQLCODE = -955 THEN NULL; ELSE RAISE; END IF;
END;
/

CREATE OR REPLACE TRIGGER trg_cp_plugin_assignments_ins
  BEFORE INSERT ON cp_plugin_assignments FOR EACH ROW
BEGIN
  :NEW.created_by    := COALESCE(SYS_CONTEXT('CP','USERID'), USER);
  :NEW.modified_by   := COALESCE(SYS_CONTEXT('CP','USERID'), USER);
  :NEW.created_time  := ROUND((CAST(SYS_EXTRACT_UTC(SYSTIMESTAMP) AS DATE) - DATE '1970-01-01') * 86400);
  :NEW.modified_time := :NEW.created_time;
  IF :NEW.created_at IS NULL THEN
    :NEW.created_at  := TO_CHAR(SYS_EXTRACT_UTC(SYSTIMESTAMP), 'YYYY-MM-DD"T"HH24:MI:SS.FF3"Z"');
  END IF;
  IF :NEW.updated_at IS NULL THEN
    :NEW.updated_at  := :NEW.created_at;
  END IF;
END;
/

CREATE OR REPLACE TRIGGER trg_cp_plugin_assignments_upd
  BEFORE UPDATE ON cp_plugin_assignments FOR EACH ROW
BEGIN
  :NEW.modified_by   := COALESCE(SYS_CONTEXT('CP','USERID'), USER);
  :NEW.modified_time := ROUND((CAST(SYS_EXTRACT_UTC(SYSTIMESTAMP) AS DATE) - DATE '1970-01-01') * 86400);
  :NEW.updated_at    := TO_CHAR(SYS_EXTRACT_UTC(SYSTIMESTAMP), 'YYYY-MM-DD"T"HH24:MI:SS.FF3"Z"');
END;
/

BEGIN
  EXECUTE IMMEDIATE 'CREATE INDEX idx_cp_plugin_assignments_dp_vs ON cp_plugin_assignments (dp_id, vs_id)';
EXCEPTION WHEN OTHERS THEN IF SQLCODE = -955 THEN NULL; ELSE RAISE; END IF;
END;
/

BEGIN
  -- NVL(tool_name, chr(0)) emulates Postgres `(vs_id, plugin_id, hook, scope, tool_name)` uniqueness:
  -- Oracle B-tree excludes NULLs from indexes, so two NULL tool_names would never collide.
  -- chr(0) is a null-safe sentinel that never appears in real tool names.
  EXECUTE IMMEDIATE q'[
    CREATE UNIQUE INDEX idx_cp_plugin_assignments_unique ON cp_plugin_assignments (
      vs_id, plugin_id, hook, scope, NVL(tool_name, CHR(0))
    )
  ]';
EXCEPTION WHEN OTHERS THEN IF SQLCODE = -955 THEN NULL; ELSE RAISE; END IF;
END;
/

-- ON UPDATE CASCADE emulation: must live AFTER cp_plugin_assignments is created (trigger body
-- references that table — Oracle compiles the trigger immediately and raises ORA-04098 if the
-- referenced table does not yet exist).
CREATE OR REPLACE TRIGGER trg_cp_vs_id_update
  AFTER UPDATE OF id ON cp_virtual_servers
  FOR EACH ROW
  WHEN (OLD.id <> NEW.id)
BEGIN
  UPDATE cp_plugin_assignments SET vs_id = :NEW.id WHERE vs_id = :OLD.id;
END;
/

-- ============================================================
-- SYNC_HISTORY
-- ============================================================
BEGIN
  EXECUTE IMMEDIATE q'[
    CREATE TABLE sync_history (
      id              VARCHAR2(255)  NOT NULL,
      subscription_id VARCHAR2(255)  DEFAULT 'default' NOT NULL,
      gateway_id      VARCHAR2(255)  NOT NULL,
      action          VARCHAR2(32)   NOT NULL,
      status          VARCHAR2(32)   NOT NULL,
      details         CLOB           DEFAULT '{}',
      item_count      NUMBER(10)     DEFAULT 0,
      user_id         VARCHAR2(255)  DEFAULT '',
      created_at    VARCHAR2(50)  DEFAULT TO_CHAR(SYS_EXTRACT_UTC(SYSTIMESTAMP),'YYYY-MM-DD"T"HH24:MI:SS.FF3"Z"') NOT NULL,
      updated_at    VARCHAR2(50)  DEFAULT TO_CHAR(SYS_EXTRACT_UTC(SYSTIMESTAMP),'YYYY-MM-DD"T"HH24:MI:SS.FF3"Z"') NOT NULL,
      created_time  NUMBER(19),
      modified_time NUMBER(19),
      created_by    VARCHAR2(255),
      modified_by   VARCHAR2(255),
      CONSTRAINT pk_sync_history     PRIMARY KEY (id),
      CONSTRAINT fk_sync_history_gw  FOREIGN KEY (gateway_id) REFERENCES gateways (id) ON DELETE CASCADE
    )
  ]';
EXCEPTION WHEN OTHERS THEN IF SQLCODE = -955 THEN NULL; ELSE RAISE; END IF;
END;
/

CREATE OR REPLACE TRIGGER trg_sync_history_ins
  BEFORE INSERT ON sync_history FOR EACH ROW
BEGIN
  :NEW.created_by    := COALESCE(SYS_CONTEXT('CP','USERID'), USER);
  :NEW.modified_by   := COALESCE(SYS_CONTEXT('CP','USERID'), USER);
  :NEW.created_time  := ROUND((CAST(SYS_EXTRACT_UTC(SYSTIMESTAMP) AS DATE) - DATE '1970-01-01') * 86400);
  :NEW.modified_time := :NEW.created_time;
  IF :NEW.created_at IS NULL THEN
    :NEW.created_at  := TO_CHAR(SYS_EXTRACT_UTC(SYSTIMESTAMP), 'YYYY-MM-DD"T"HH24:MI:SS.FF3"Z"');
  END IF;
  IF :NEW.updated_at IS NULL THEN
    :NEW.updated_at  := :NEW.created_at;
  END IF;
END;
/

CREATE OR REPLACE TRIGGER trg_sync_history_upd
  BEFORE UPDATE ON sync_history FOR EACH ROW
BEGIN
  :NEW.modified_by   := COALESCE(SYS_CONTEXT('CP','USERID'), USER);
  :NEW.modified_time := ROUND((CAST(SYS_EXTRACT_UTC(SYSTIMESTAMP) AS DATE) - DATE '1970-01-01') * 86400);
  :NEW.updated_at    := TO_CHAR(SYS_EXTRACT_UTC(SYSTIMESTAMP), 'YYYY-MM-DD"T"HH24:MI:SS.FF3"Z"');
END;
/

BEGIN
  EXECUTE IMMEDIATE 'CREATE INDEX idx_sync_history_dp      ON sync_history (subscription_id, gateway_id)';
EXCEPTION WHEN OTHERS THEN IF SQLCODE = -955 THEN NULL; ELSE RAISE; END IF;
END;
/

BEGIN
  EXECUTE IMMEDIATE 'CREATE INDEX idx_sync_history_created ON sync_history (created_at DESC)';
EXCEPTION WHEN OTHERS THEN IF SQLCODE = -955 THEN NULL; ELSE RAISE; END IF;
END;
/

-- ============================================================
-- MCP_API_KEYS
-- ============================================================
BEGIN
  EXECUTE IMMEDIATE q'<
    CREATE TABLE mcp_api_keys (
      id              VARCHAR2(255)  NOT NULL,
      name            VARCHAR2(255)  NOT NULL,
      key_hash        VARCHAR2(64)   NOT NULL,
      owner_email     VARCHAR2(255)  NOT NULL,
      subscription_id VARCHAR2(255)  DEFAULT '',
      scopes          VARCHAR2(4000) DEFAULT '[]' NOT NULL,
      created_at      VARCHAR2(50)   NOT NULL,
      last_used_at    VARCHAR2(50),
      expires_at      VARCHAR2(50),
      CONSTRAINT pk_mcp_api_keys    PRIMARY KEY (id),
      CONSTRAINT uq_mcp_api_keys_nm UNIQUE (name)
    )
  >';
EXCEPTION WHEN OTHERS THEN IF SQLCODE = -955 THEN NULL; ELSE RAISE; END IF;
END;
/

BEGIN EXECUTE IMMEDIATE q'[ALTER TABLE mcp_api_keys ADD subscription_id VARCHAR2(255) DEFAULT '']'; EXCEPTION WHEN OTHERS THEN IF SQLCODE = -1430 THEN NULL; ELSE RAISE; END IF; END;
/

BEGIN
  EXECUTE IMMEDIATE 'CREATE INDEX idx_mcp_api_keys_key_hash ON mcp_api_keys (key_hash)';
EXCEPTION WHEN OTHERS THEN IF SQLCODE = -955 THEN NULL; ELSE RAISE; END IF;
END;
/

-- ============================================================
-- MCP_ENTITY_RELATIONSHIPS
-- Not present in the Postgres 1-up.sql but required by utm-graph.ts.
-- ============================================================
BEGIN
  EXECUTE IMMEDIATE q'[
    CREATE TABLE mcp_entity_relationships (
      from_entity       VARCHAR2(255) NOT NULL,
      from_entity_type  VARCHAR2(255) NOT NULL,
      to_entity         VARCHAR2(255) NOT NULL,
      to_entity_type    VARCHAR2(255) NOT NULL,
      relationship_type VARCHAR2(255) NOT NULL,
      created_by        VARCHAR2(4000),
      created_at        NUMBER(19),
      modified_by       VARCHAR2(4000),
      modified_at       NUMBER(19),
      CONSTRAINT pk_mcp_entity_rel PRIMARY KEY
        (from_entity, from_entity_type, to_entity, to_entity_type, relationship_type)
    )
  ]';
EXCEPTION WHEN OTHERS THEN IF SQLCODE = -955 THEN NULL; ELSE RAISE; END IF;
END;
/

BEGIN
  EXECUTE IMMEDIATE 'CREATE INDEX idx_mer_from ON mcp_entity_relationships (from_entity, from_entity_type)';
EXCEPTION WHEN OTHERS THEN IF SQLCODE = -955 THEN NULL; ELSE RAISE; END IF;
END;
/

BEGIN
  EXECUTE IMMEDIATE 'CREATE INDEX idx_mer_to ON mcp_entity_relationships (to_entity, to_entity_type)';
EXCEPTION WHEN OTHERS THEN IF SQLCODE = -955 THEN NULL; ELSE RAISE; END IF;
END;
/

-- ============================================================
-- GATEWAY_SNAPSHOTS (10-up; ledger columns 11-up)
-- One row per configuration snapshot the Hub renders for a gateway. Tenant-bearing through
-- GATEWAY_ID. REVISION is the token GATEWAYS.DESIRED_/APPLIED_CONFIG_REVISION carry, so it has
-- their VARCHAR2(255) and is a key column (never CLOB). ERROR and DETAIL are CLOB: the gateway's
-- sentence and a `detail` document bounded by the Hub at 1 MiB, read whole and never compared.
-- ============================================================
BEGIN
  EXECUTE IMMEDIATE q'<
    CREATE TABLE gateway_snapshots (
      id                VARCHAR2(255)  NOT NULL,
      gateway_id        VARCHAR2(255)  NOT NULL,
      revision          VARCHAR2(255)  NOT NULL,
      object_graph_hash VARCHAR2(255)  NOT NULL,
      rendered_hash     VARCHAR2(255)  NOT NULL,
      status            VARCHAR2(64)   DEFAULT 'pending' NOT NULL,
      -- Postgres NOT NULL DEFAULT '' ("not recorded"); nullable here, see the header
      author            VARCHAR2(255),
      -- 11-up: the apply ledger's record; NULL = nothing reported yet
      effective_hash    VARCHAR2(255),
      error             CLOB,
      detail            CLOB,
      created_at    VARCHAR2(50)  DEFAULT TO_CHAR(SYS_EXTRACT_UTC(SYSTIMESTAMP),'YYYY-MM-DD"T"HH24:MI:SS.FF3"Z"') NOT NULL,
      created_time  NUMBER(19),
      modified_time NUMBER(19),
      created_by    VARCHAR2(255),
      modified_by   VARCHAR2(255),
      CONSTRAINT pk_gateway_snapshots    PRIMARY KEY (id),
      CONSTRAINT fk_gateway_snapshots_gw FOREIGN KEY (gateway_id) REFERENCES gateways (id) ON DELETE CASCADE
    )
  >';
EXCEPTION WHEN OTHERS THEN IF SQLCODE = -955 THEN NULL; ELSE RAISE; END IF;
END;
/

BEGIN EXECUTE IMMEDIATE 'ALTER TABLE gateway_snapshots ADD effective_hash VARCHAR2(255)'; EXCEPTION WHEN OTHERS THEN IF SQLCODE = -1430 THEN NULL; ELSE RAISE; END IF; END;
/
BEGIN EXECUTE IMMEDIATE 'ALTER TABLE gateway_snapshots ADD error          CLOB';          EXCEPTION WHEN OTHERS THEN IF SQLCODE = -1430 THEN NULL; ELSE RAISE; END IF; END;
/
BEGIN EXECUTE IMMEDIATE 'ALTER TABLE gateway_snapshots ADD detail         CLOB';          EXCEPTION WHEN OTHERS THEN IF SQLCODE = -1430 THEN NULL; ELSE RAISE; END IF; END;
/

BEGIN
  EXECUTE IMMEDIATE 'CREATE UNIQUE INDEX idx_gateway_snapshots_gateway_revision ON gateway_snapshots (gateway_id, revision)';
EXCEPTION WHEN OTHERS THEN IF SQLCODE = -955 THEN NULL; ELSE RAISE; END IF;
END;
/

BEGIN
  EXECUTE IMMEDIATE 'CREATE INDEX idx_gateway_snapshots_gateway_created ON gateway_snapshots (gateway_id, created_at)';
EXCEPTION WHEN OTHERS THEN IF SQLCODE = -955 THEN NULL; ELSE RAISE; END IF;
END;
/

-- Audit columns only, as the Postgres SET_CREATED_BY / SET_MODIFIED_BY / SET_CREATED_TIME /
-- SET_MODIFIED_TIME triggers on this table do (the MCP_TOKENS shape above)
CREATE OR REPLACE TRIGGER trg_gateway_snapshots_ins
  BEFORE INSERT ON gateway_snapshots FOR EACH ROW
BEGIN
  :NEW.created_by    := COALESCE(SYS_CONTEXT('CP','USERID'), USER);
  :NEW.modified_by   := COALESCE(SYS_CONTEXT('CP','USERID'), USER);
  :NEW.created_time  := ROUND((CAST(SYS_EXTRACT_UTC(SYSTIMESTAMP) AS DATE) - DATE '1970-01-01') * 86400);
  :NEW.modified_time := :NEW.created_time;
END;
/

CREATE OR REPLACE TRIGGER trg_gateway_snapshots_upd
  BEFORE UPDATE ON gateway_snapshots FOR EACH ROW
BEGIN
  :NEW.modified_by   := COALESCE(SYS_CONTEXT('CP','USERID'), USER);
  :NEW.modified_time := ROUND((CAST(SYS_EXTRACT_UTC(SYSTIMESTAMP) AS DATE) - DATE '1970-01-01') * 86400);
END;
/

-- ============================================================
-- OAUTH_JWKS_CACHE (12-up)
-- The JWKS the Hub fetched for an OAuth issuer on behalf of ONE gateway. ISSUER_URL is half the
-- primary key, so it is VARCHAR2 and sized to keep the (DP_ID, ISSUER_URL) key well inside the
-- index key limit; JWKS is the fetched document (CLOB). LAST_ERROR holds a closed error code.
-- ============================================================
BEGIN
  EXECUTE IMMEDIATE q'<
    CREATE TABLE oauth_jwks_cache (
      dp_id           VARCHAR2(255)  NOT NULL,
      issuer_url      VARCHAR2(2000) NOT NULL,
      jwks_uri        VARCHAR2(4000),
      jwks            CLOB,
      max_age_seconds NUMBER(10),
      fetched_at      VARCHAR2(50),
      attempted_at    VARCHAR2(50),
      last_error      VARCHAR2(4000),
      updated_at    VARCHAR2(50)  DEFAULT TO_CHAR(SYS_EXTRACT_UTC(SYSTIMESTAMP),'YYYY-MM-DD"T"HH24:MI:SS.FF3"Z"') NOT NULL,
      created_time  NUMBER(19),
      modified_time NUMBER(19),
      created_by    VARCHAR2(255),
      modified_by   VARCHAR2(255),
      CONSTRAINT pk_oauth_jwks_cache    PRIMARY KEY (dp_id, issuer_url),
      CONSTRAINT fk_oauth_jwks_cache_dp FOREIGN KEY (dp_id) REFERENCES gateways (id) ON DELETE CASCADE
    )
  >';
EXCEPTION WHEN OTHERS THEN IF SQLCODE = -955 THEN NULL; ELSE RAISE; END IF;
END;
/

CREATE OR REPLACE TRIGGER trg_oauth_jwks_cache_ins
  BEFORE INSERT ON oauth_jwks_cache FOR EACH ROW
BEGIN
  :NEW.created_by    := COALESCE(SYS_CONTEXT('CP','USERID'), USER);
  :NEW.modified_by   := COALESCE(SYS_CONTEXT('CP','USERID'), USER);
  :NEW.created_time  := ROUND((CAST(SYS_EXTRACT_UTC(SYSTIMESTAMP) AS DATE) - DATE '1970-01-01') * 86400);
  :NEW.modified_time := :NEW.created_time;
END;
/

CREATE OR REPLACE TRIGGER trg_oauth_jwks_cache_upd
  BEFORE UPDATE ON oauth_jwks_cache FOR EACH ROW
BEGIN
  :NEW.modified_by   := COALESCE(SYS_CONTEXT('CP','USERID'), USER);
  :NEW.modified_time := ROUND((CAST(SYS_EXTRACT_UTC(SYSTIMESTAMP) AS DATE) - DATE '1970-01-01') * 86400);
END;
/

-- ============================================================
-- CP_GATEWAY_TOMBSTONES (14-up)
-- The gateway objects a data plane removed through the Hub. Deliberately NO foreign key on DP_ID:
-- a record outlives its gateway row. The vocabularies are CHECKed, as on Postgres.
-- ============================================================
BEGIN
  EXECUTE IMMEDIATE q'<
    CREATE TABLE cp_gateway_tombstones (
      dp_id             VARCHAR2(255)  NOT NULL,
      kind              VARCHAR2(16)   NOT NULL,
      gateway_entity_id VARCHAR2(255)  NOT NULL,
      target            VARCHAR2(4000) NOT NULL,
      reason            VARCHAR2(32)   NOT NULL,
      state             VARCHAR2(16)   DEFAULT 'idle' NOT NULL,
      state_changed_at  VARCHAR2(50)   NOT NULL,
      fence_until       VARCHAR2(50),
      created_at        VARCHAR2(50)   NOT NULL,
      created_time  NUMBER(19),
      modified_time NUMBER(19),
      created_by    VARCHAR2(255),
      modified_by   VARCHAR2(255),
      CONSTRAINT pk_cp_gateway_tombstones PRIMARY KEY (dp_id, kind, gateway_entity_id),
      CONSTRAINT chk_cpgt_kind   CHECK (kind   IN ('server', 'gateway', 'prompt', 'resource', 'tool')),
      CONSTRAINT chk_cpgt_reason CHECK (reason IN ('deleted', 'force', 'import_removed', 'fence')),
      CONSTRAINT chk_cpgt_state  CHECK (state  IN ('idle', 'deleting', 'in_doubt'))
    )
  >';
EXCEPTION WHEN OTHERS THEN IF SQLCODE = -955 THEN NULL; ELSE RAISE; END IF;
END;
/

CREATE OR REPLACE TRIGGER trg_cp_gateway_tombstones_ins
  BEFORE INSERT ON cp_gateway_tombstones FOR EACH ROW
BEGIN
  :NEW.created_by    := COALESCE(SYS_CONTEXT('CP','USERID'), USER);
  :NEW.modified_by   := COALESCE(SYS_CONTEXT('CP','USERID'), USER);
  :NEW.created_time  := ROUND((CAST(SYS_EXTRACT_UTC(SYSTIMESTAMP) AS DATE) - DATE '1970-01-01') * 86400);
  :NEW.modified_time := :NEW.created_time;
END;
/

CREATE OR REPLACE TRIGGER trg_cp_gateway_tombstones_upd
  BEFORE UPDATE ON cp_gateway_tombstones FOR EACH ROW
BEGIN
  :NEW.modified_by   := COALESCE(SYS_CONTEXT('CP','USERID'), USER);
  :NEW.modified_time := ROUND((CAST(SYS_EXTRACT_UTC(SYSTIMESTAMP) AS DATE) - DATE '1970-01-01') * 86400);
END;
/

-- ============================================================
-- LLM store (15-up): LLM_PROVIDERS, LLM_MODELS, LLM_CLIENT_KEYS, LLM_KEY_REVOCATIONS,
-- LLM_GATEWAY_POLICIES. No audit columns or triggers, as on Postgres. Settings, the credential
-- REFERENCE (never a value), model lists, budgets and the policy are JSON documents the Hub reads
-- whole: CLOB.
-- ============================================================
BEGIN
  EXECUTE IMMEDIATE q'<
    CREATE TABLE llm_providers (
      id          VARCHAR2(255)  NOT NULL,
      gateway_id  VARCHAR2(255)  NOT NULL,
      name        VARCHAR2(63)   NOT NULL,
      provider    VARCHAR2(32)   NOT NULL,
      settings    CLOB           DEFAULT '{}' NOT NULL,
      credential  CLOB           NOT NULL,
      created_at  VARCHAR2(50)   DEFAULT TO_CHAR(SYS_EXTRACT_UTC(SYSTIMESTAMP),'YYYY-MM-DD"T"HH24:MI:SS.FF3"Z"') NOT NULL,
      updated_at  VARCHAR2(50)   DEFAULT TO_CHAR(SYS_EXTRACT_UTC(SYSTIMESTAMP),'YYYY-MM-DD"T"HH24:MI:SS.FF3"Z"') NOT NULL,
      CONSTRAINT pk_llm_providers              PRIMARY KEY (id),
      CONSTRAINT uq_llm_providers_gateway_name UNIQUE (gateway_id, name),
      CONSTRAINT fk_llm_providers_gw FOREIGN KEY (gateway_id) REFERENCES gateways (id) ON DELETE CASCADE
    )
  >';
EXCEPTION WHEN OTHERS THEN IF SQLCODE = -955 THEN NULL; ELSE RAISE; END IF;
END;
/

BEGIN
  EXECUTE IMMEDIATE q'<
    CREATE TABLE llm_models (
      id          VARCHAR2(255)  NOT NULL,
      gateway_id  VARCHAR2(255)  NOT NULL,
      provider_id VARCHAR2(255)  NOT NULL,
      name        VARCHAR2(63)   NOT NULL,
      model       VARCHAR2(256),
      visibility  VARCHAR2(16)   DEFAULT 'public' NOT NULL,
      created_at  VARCHAR2(50)   DEFAULT TO_CHAR(SYS_EXTRACT_UTC(SYSTIMESTAMP),'YYYY-MM-DD"T"HH24:MI:SS.FF3"Z"') NOT NULL,
      updated_at  VARCHAR2(50)   DEFAULT TO_CHAR(SYS_EXTRACT_UTC(SYSTIMESTAMP),'YYYY-MM-DD"T"HH24:MI:SS.FF3"Z"') NOT NULL,
      CONSTRAINT pk_llm_models              PRIMARY KEY (id),
      CONSTRAINT uq_llm_models_gateway_name UNIQUE (gateway_id, name),
      CONSTRAINT fk_llm_models_gw       FOREIGN KEY (gateway_id)  REFERENCES gateways (id) ON DELETE CASCADE,
      CONSTRAINT fk_llm_models_provider FOREIGN KEY (provider_id) REFERENCES llm_providers (id)
    )
  >';
EXCEPTION WHEN OTHERS THEN IF SQLCODE = -955 THEN NULL; ELSE RAISE; END IF;
END;
/

BEGIN
  EXECUTE IMMEDIATE 'CREATE INDEX idx_llm_models_provider ON llm_models (provider_id)';
EXCEPTION WHEN OTHERS THEN IF SQLCODE = -955 THEN NULL; ELSE RAISE; END IF;
END;
/

BEGIN
  EXECUTE IMMEDIATE q'<
    CREATE TABLE llm_client_keys (
      id             VARCHAR2(255)  NOT NULL,
      gateway_id     VARCHAR2(255)  NOT NULL,
      key_hash       VARCHAR2(71)   NOT NULL,
      subject        VARCHAR2(255)  NOT NULL,
      -- LABEL and CREATED_BY are NOT NULL DEFAULT '' on Postgres; nullable here, see the header
      label          VARCHAR2(255),
      allowed_models CLOB           NOT NULL,
      budgets        CLOB           DEFAULT '[]' NOT NULL,
      created_by     VARCHAR2(255),
      created_at     VARCHAR2(50)   DEFAULT TO_CHAR(SYS_EXTRACT_UTC(SYSTIMESTAMP),'YYYY-MM-DD"T"HH24:MI:SS.FF3"Z"') NOT NULL,
      updated_at     VARCHAR2(50)   DEFAULT TO_CHAR(SYS_EXTRACT_UTC(SYSTIMESTAMP),'YYYY-MM-DD"T"HH24:MI:SS.FF3"Z"') NOT NULL,
      CONSTRAINT pk_llm_client_keys          PRIMARY KEY (id),
      CONSTRAINT uq_llm_client_keys_key_hash UNIQUE (key_hash),
      CONSTRAINT fk_llm_client_keys_gw FOREIGN KEY (gateway_id) REFERENCES gateways (id) ON DELETE CASCADE
    )
  >';
EXCEPTION WHEN OTHERS THEN IF SQLCODE = -955 THEN NULL; ELSE RAISE; END IF;
END;
/

BEGIN
  EXECUTE IMMEDIATE 'CREATE INDEX idx_llm_client_keys_gateway ON llm_client_keys (gateway_id)';
EXCEPTION WHEN OTHERS THEN IF SQLCODE = -955 THEN NULL; ELSE RAISE; END IF;
END;
/

BEGIN
  EXECUTE IMMEDIATE q'<
    CREATE TABLE llm_key_revocations (
      gateway_id  VARCHAR2(255)  NOT NULL,
      key_hash    VARCHAR2(71)   NOT NULL,
      revoked_at  VARCHAR2(50)   DEFAULT TO_CHAR(SYS_EXTRACT_UTC(SYSTIMESTAMP),'YYYY-MM-DD"T"HH24:MI:SS.FF3"Z"') NOT NULL,
      revoked_by  VARCHAR2(255),
      CONSTRAINT pk_llm_key_revocations PRIMARY KEY (gateway_id, key_hash),
      CONSTRAINT fk_llm_key_revocations_gw FOREIGN KEY (gateway_id) REFERENCES gateways (id) ON DELETE CASCADE
    )
  >';
EXCEPTION WHEN OTHERS THEN IF SQLCODE = -955 THEN NULL; ELSE RAISE; END IF;
END;
/

BEGIN
  EXECUTE IMMEDIATE 'CREATE INDEX idx_llm_key_revocations_recent ON llm_key_revocations (gateway_id, revoked_at)';
EXCEPTION WHEN OTHERS THEN IF SQLCODE = -955 THEN NULL; ELSE RAISE; END IF;
END;
/

BEGIN
  EXECUTE IMMEDIATE q'<
    CREATE TABLE llm_gateway_policies (
      gateway_id  VARCHAR2(255)  NOT NULL,
      policy      CLOB           NOT NULL,
      updated_by  VARCHAR2(255),
      updated_at  VARCHAR2(50)   DEFAULT TO_CHAR(SYS_EXTRACT_UTC(SYSTIMESTAMP),'YYYY-MM-DD"T"HH24:MI:SS.FF3"Z"') NOT NULL,
      CONSTRAINT pk_llm_gateway_policies PRIMARY KEY (gateway_id),
      CONSTRAINT fk_llm_gateway_policies_gw FOREIGN KEY (gateway_id) REFERENCES gateways (id) ON DELETE CASCADE
    )
  >';
EXCEPTION WHEN OTHERS THEN IF SQLCODE = -955 THEN NULL; ELSE RAISE; END IF;
END;
/

-- ============================================================
-- CP_SERVER_CREDENTIAL_CLEARS (18-up)
-- Which AI-gateway servers had stored credential values cleared, by NAME, so the Hub can tell the
-- operator to re-enter each as a Secret reference. Deliberately NO foreign key, as on Postgres.
-- Created empty: the clearing step itself is not carried (see the header).
-- ============================================================
BEGIN
  EXECUTE IMMEDIATE q'<
    CREATE TABLE cp_server_credential_clears (
      server_id       VARCHAR2(255)  NOT NULL,
      dp_id           VARCHAR2(255)  NOT NULL,
      server_name     VARCHAR2(255)  NOT NULL,
      subscription_id VARCHAR2(255),
      cleared         VARCHAR2(4000) NOT NULL,
      cleared_at      VARCHAR2(50)   NOT NULL,
      acknowledged_at VARCHAR2(50),
      acknowledged_by VARCHAR2(255),
      created_time  NUMBER(19),
      modified_time NUMBER(19),
      created_by    VARCHAR2(255),
      modified_by   VARCHAR2(255),
      CONSTRAINT pk_cp_server_credential_clears PRIMARY KEY (server_id)
    )
  >';
EXCEPTION WHEN OTHERS THEN IF SQLCODE = -955 THEN NULL; ELSE RAISE; END IF;
END;
/

CREATE OR REPLACE TRIGGER trg_cp_server_cred_clears_ins
  BEFORE INSERT ON cp_server_credential_clears FOR EACH ROW
BEGIN
  :NEW.created_by    := COALESCE(SYS_CONTEXT('CP','USERID'), USER);
  :NEW.modified_by   := COALESCE(SYS_CONTEXT('CP','USERID'), USER);
  :NEW.created_time  := ROUND((CAST(SYS_EXTRACT_UTC(SYSTIMESTAMP) AS DATE) - DATE '1970-01-01') * 86400);
  :NEW.modified_time := :NEW.created_time;
END;
/

CREATE OR REPLACE TRIGGER trg_cp_server_cred_clears_upd
  BEFORE UPDATE ON cp_server_credential_clears FOR EACH ROW
BEGIN
  :NEW.modified_by   := COALESCE(SYS_CONTEXT('CP','USERID'), USER);
  :NEW.modified_time := ROUND((CAST(SYS_EXTRACT_UTC(SYSTIMESTAMP) AS DATE) - DATE '1970-01-01') * 86400);
END;
/

-- ============================================================
-- AI_GATEWAY_TOKEN_REVOCATIONS (19-up, as left by 22-up)
-- The Hub's durable record of each tp-ai-gateway's token deny-list. 22-up dropped 19-up's
-- GATEWAY_ID foreign key (a revocation outlives its gateway row), so it is never created here.
-- ============================================================
BEGIN
  EXECUTE IMMEDIATE q'<
    CREATE TABLE ai_gateway_token_revocations (
      gateway_id      VARCHAR2(255)  NOT NULL,
      kind            VARCHAR2(3)    NOT NULL,
      value           VARCHAR2(256)  NOT NULL,
      revoked_before  NUMBER(19),
      drop_after      NUMBER(19),
      revoked_at      VARCHAR2(50)   DEFAULT TO_CHAR(SYS_EXTRACT_UTC(SYSTIMESTAMP),'YYYY-MM-DD"T"HH24:MI:SS.FF3"Z"') NOT NULL,
      revoked_by      VARCHAR2(255),
      CONSTRAINT pk_ai_gateway_token_revocations PRIMARY KEY (gateway_id, kind, value)
    )
  >';
EXCEPTION WHEN OTHERS THEN IF SQLCODE = -955 THEN NULL; ELSE RAISE; END IF;
END;
/

-- ============================================================
-- AI_GATEWAY_AGENT_TOKENS (21-up)
-- Durable metadata for Hub-minted AI Gateway agent tokens: the claims and ownership needed to
-- validate or revoke a jti, never the bearer token or key material. No gateway foreign key:
-- retained mint metadata is a tombstone after the gateway is deleted. Postgres declares JTI
-- COLLATE "C"; Oracle VARCHAR2 already compares binary under the default NLS_COMP.
-- ============================================================
BEGIN
  EXECUTE IMMEDIATE q'<
    CREATE TABLE ai_gateway_agent_tokens (
      jti        VARCHAR2(128)  NOT NULL,
      gateway_id VARCHAR2(255)  NOT NULL,
      vs_id      VARCHAR2(255)  NOT NULL,
      sub        VARCHAR2(512)  NOT NULL,
      kid        VARCHAR2(64)   NOT NULL,
      iat        NUMBER(19)     NOT NULL,
      exp        NUMBER(19)     NOT NULL,
      minted_by  VARCHAR2(255)  NOT NULL,
      CONSTRAINT ai_gateway_agent_tokens_pkey           PRIMARY KEY (jti),
      CONSTRAINT ai_gateway_agent_tokens_jti_length     CHECK (LENGTH(jti)        BETWEEN 1 AND 128),
      CONSTRAINT ai_gateway_agent_tokens_gateway_length CHECK (LENGTH(gateway_id) BETWEEN 1 AND 255),
      CONSTRAINT ai_gateway_agent_tokens_vs_length      CHECK (LENGTH(vs_id)      BETWEEN 1 AND 255),
      CONSTRAINT ai_gateway_agent_tokens_sub_length     CHECK (LENGTH(sub)        BETWEEN 1 AND 512),
      CONSTRAINT ai_gateway_agent_tokens_kid_length     CHECK (LENGTH(kid)        BETWEEN 1 AND 64),
      CONSTRAINT ai_gateway_agent_tokens_minted_by_length CHECK (LENGTH(minted_by) BETWEEN 1 AND 255),
      CONSTRAINT ai_gateway_agent_tokens_exp_after_iat  CHECK (exp > iat)
    )
  >';
EXCEPTION WHEN OTHERS THEN IF SQLCODE = -955 THEN NULL; ELSE RAISE; END IF;
END;
/

BEGIN
  EXECUTE IMMEDIATE 'CREATE INDEX idx_ai_gw_agent_tokens_gw_vs_exp ON ai_gateway_agent_tokens (gateway_id, vs_id, exp)';
EXCEPTION WHEN OTHERS THEN IF SQLCODE = -955 THEN NULL; ELSE RAISE; END IF;
END;
/

-- ============================================================
-- AI_GATEWAY_AGENT_KEY_ACKS (23-up)
-- The signing-key ids each gateway confirmed, with the config revision that carried them.
-- CONFIRMED_KIDS is JSONB on Postgres with a jsonb_typeof = 'array' CHECK: here a VARCHAR2 that must
-- be JSON and start with '['. NOTE for the Hub's Oracle client: this column comes back as a
-- string, where node-postgres hands JSONB back already parsed. CONFIRMED_AT is TIMESTAMPTZ there,
-- TIMESTAMP WITH TIME ZONE here.
-- ============================================================
BEGIN
  EXECUTE IMMEDIATE q'<
    CREATE TABLE ai_gateway_agent_key_acks (
      gateway_id      VARCHAR2(255)  NOT NULL,
      confirmed_kids  VARCHAR2(4000) NOT NULL,
      confirmed_at    TIMESTAMP WITH TIME ZONE NOT NULL,
      config_revision VARCHAR2(255)  NOT NULL,
      CONSTRAINT ai_gateway_agent_key_acks_pkey PRIMARY KEY (gateway_id),
      CONSTRAINT ai_gateway_agent_key_acks_gateway_fkey
        FOREIGN KEY (gateway_id) REFERENCES gateways (id) ON DELETE CASCADE,
      CONSTRAINT ai_gateway_agent_key_acks_kids_array
        CHECK (confirmed_kids IS JSON AND SUBSTR(LTRIM(confirmed_kids), 1, 1) = '['),
      CONSTRAINT ai_gateway_agent_key_acks_gateway_length  CHECK (LENGTH(gateway_id)      BETWEEN 1 AND 255),
      CONSTRAINT ai_gateway_agent_key_acks_revision_length CHECK (LENGTH(config_revision) BETWEEN 1 AND 255)
    )
  >';
EXCEPTION WHEN OTHERS THEN IF SQLCODE = -955 THEN NULL; ELSE RAISE; END IF;
END;
/

-- ============================================================
-- Data migration (PCP-23515 / Postgres 2-up.sql Part B)
-- Correct non-gating plugin bindings that were persisted in the
-- legacy blocking 'enforce' mode.  Seven plugins that can never
-- produce a deny outcome should run in 'transform' mode instead.
-- Idempotent: rows no longer read 'enforce' after the first run.
-- ============================================================

-- Mark affected Data Planes dirty BEFORE rewriting, while rows still read 'enforce'.
UPDATE gateways
   SET sync_status = 'pending'
 WHERE (sync_status IS NULL OR sync_status <> 'error')
   AND id IN (
     SELECT DISTINCT dp_id
       FROM cp_plugin_assignments
      WHERE "mode" = 'enforce'
        AND plugin_id IN (
          'JwtClaimsExtractionPlugin', 'VaultPlugin', 'SafeHTMLSanitizer',
          'LicenseHeaderInjector', 'PrivacyNoticeInjector',
          'CachedToolResultPlugin', 'ResponseCacheByPrompt'
        )
   );

UPDATE cp_plugin_assignments
   SET "mode" = 'transform'
 WHERE "mode" = 'enforce'
   AND plugin_id IN (
     'JwtClaimsExtractionPlugin', 'VaultPlugin', 'SafeHTMLSanitizer',
     'LicenseHeaderInjector', 'PrivacyNoticeInjector',
     'CachedToolResultPlugin', 'ResponseCacheByPrompt'
   );

COMMIT;

--
-- Name: UTC timestamp DEFAULTs on an already-created schema
--
-- CREATE TABLE above is skipped on a schema that already has the table (ORA-00955), so a
-- schema built from an earlier cut of this file keeps the DB-local SYSDATE DEFAULTs it was
-- created with. Re-declare each one here; it reaches such a schema when the file is
-- re-applied with RERUN_CURRENT_UPGRADE=true. MODIFY (col DEFAULT ...) is idempotent -- it
-- leaves NOT NULL and the data alone and only replaces the default for future inserts --
-- so a re-run over a current schema is a no-op in effect. A table or column that is not
-- there (ORA-00942 / ORA-00904) is skipped rather than failing the run.
--

DECLARE
  TYPE t_col IS VARRAY(2) OF VARCHAR2(128);
  TYPE t_cols IS TABLE OF t_col;
  v_cols t_cols := t_cols(
    t_col('gateways', 'created_at'),
    t_col('gateways', 'updated_at'),
    t_col('cp_servers', 'created_at'),
    t_col('cp_servers', 'updated_at'),
    t_col('cp_tools', 'created_at'),
    t_col('cp_tools', 'updated_at'),
    t_col('cp_virtual_servers', 'created_at'),
    t_col('cp_virtual_servers', 'updated_at'),
    t_col('cp_prompts', 'created_at'),
    t_col('cp_prompts', 'updated_at'),
    t_col('cp_resources', 'created_at'),
    t_col('cp_resources', 'updated_at'),
    t_col('governance_profiles', 'created_at'),
    t_col('governance_profiles', 'updated_at'),
    t_col('cp_plugin_assignments', 'created_at'),
    t_col('cp_plugin_assignments', 'updated_at'),
    t_col('sync_history', 'created_at'),
    t_col('sync_history', 'updated_at'),
    t_col('gateway_snapshots', 'created_at'),
    t_col('oauth_jwks_cache', 'updated_at'),
    t_col('llm_providers', 'created_at'),
    t_col('llm_providers', 'updated_at'),
    t_col('llm_models', 'created_at'),
    t_col('llm_models', 'updated_at'),
    t_col('llm_client_keys', 'created_at'),
    t_col('llm_client_keys', 'updated_at'),
    t_col('llm_key_revocations', 'revoked_at'),
    t_col('llm_gateway_policies', 'updated_at'),
    t_col('ai_gateway_token_revocations', 'revoked_at')
  );
BEGIN
  FOR i IN 1 .. v_cols.COUNT LOOP
    BEGIN
      EXECUTE IMMEDIATE 'ALTER TABLE ' || v_cols(i)(1) || ' MODIFY (' || v_cols(i)(2)
        || q'[ DEFAULT TO_CHAR(SYS_EXTRACT_UTC(SYSTIMESTAMP),'YYYY-MM-DD"T"HH24:MI:SS.FF3"Z"'))]';
    EXCEPTION WHEN OTHERS THEN IF SQLCODE NOT IN (-942, -904) THEN RAISE; END IF;
    END;
  END LOOP;
END;
/

--
-- Name: SCHEMA_VERSION
--

BEGIN
  EXECUTE IMMEDIATE q'[
CREATE TABLE SCHEMA_VERSION (
    ID      NUMBER GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    VERSION NUMBER(10) NOT NULL,
    CONSTRAINT SCHEMA_VERSION_UNIQUE UNIQUE (VERSION)
)]';
EXCEPTION WHEN OTHERS THEN IF SQLCODE != -955 THEN RAISE; END IF;
END;
/

--
-- Name: SCHEMA_VERSION stamp
--
-- LAST STATEMENT, deliberately. Oracle commits every DDL as it executes and this
-- runner refuses rollback, so a version stamped before the final object would
-- certify a half-created schema as complete when the runner reads it back.
--

MERGE INTO SCHEMA_VERSION T
USING DUAL ON (T.VERSION = 23)
WHEN NOT MATCHED THEN INSERT (VERSION) VALUES (23);
COMMIT;
