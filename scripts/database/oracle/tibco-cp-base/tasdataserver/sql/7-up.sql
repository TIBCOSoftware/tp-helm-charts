-- Copyright (c) 2023-2026. Cloud Software Group, Inc.
-- This file is subject to the license terms contained
-- in the license file that is distributed with this file.

-- Oracle 19c DDL — combined result of PostgreSQL 1-up.sql through 7-up.sql.
-- Represents the final schema state (last-write-wins across all migrations).
-- Run as the schema owner (e.g. CP1_TASDATASERVERDB) against the PDB.
--
-- =========================================================================
-- TABLES CREATED (23 tables + SCHEMA_VERSION)
-- =========================================================================
--   SCHEMA_VERSION              — migration version stamp
--   TCTA_PROPERTY               — key/value configuration properties
--   TCTA_UI_COLUMN              — UI column visibility/search metadata
--   TCTA_STATUS                 — subscription-scoped event statuses
--   TCTA_STATE                  — subscription-scoped audit event states
--   TCTA_SETTING                — per-subscription property overrides
--   TCTA_COLUMN_VISIBILITY      — per-user column visibility preferences
--   TCTA_SEARCH_HISTORY         — per-user search filter history
--   (TCTA_TRANSACTION / TCTA_TRANSACTION_PAYLOAD — no longer created; see note in body)
--   TCTA_AUDIT_LIMIT            — per-subscription transaction count/size limits
--   TCTA_KEY_STORE              — encrypted blockchain credential storage
--   TCTA_BC_POLLER_INFO         — blockchain poller transaction tracking
--   TCTA_BC_POLLER_LOCK         — blockchain poller distributed lock
--   TCTA_CAPACITY_USAGE_HISTORY — daily capacity and storage usage snapshots
--   TCTA_HISTORY_LOCK           — scheduled task distributed lock
--   TCTA_COLUMN_CONFIGURATION   — per-user saved column/group-by configurations (v4)
--   TCTA_QUERY_HISTORY          — per-user saved query history (v4)
--   TCTA_RETENTION_PERIOD       — per-subscription data retention settings (v5)
--   TCTA_PAYLOAD_CONTROL        — per-subscription payload visibility/encryption (v5)
--   TCTA_ENCRYPTION_KEY         — per-subscription encryption key store (v5)
--   TCTA_SUB_EMAIL              — subscription notification email groups (v6)
--   TCTA_RESEND_EVENTS          — event resend tracking (v6)
--   DASHBOARD_PROFILE           — user dashboard profiles with JSONB config (v7)
--
-- =========================================================================
-- POSTGRESQL → ORACLE 19c CONVERSION CHANGES
-- =========================================================================
--
-- TYPE MAPPINGS:
--   UUID DEFAULT uuid_generate_v4() → VARCHAR2(36 CHAR) DEFAULT GEN_UUID()
--     GEN_UUID() is a helper function defined at the top of this file that
--     uses SYS_GUID() and formats the result as lowercase UUID with hyphens.
--   BOOLEAN                         → NUMBER(1,0)  (FALSE=0, TRUE=1)
--   BYTEA                           → BLOB
--   JSONB                           → CLOB CHECK (col IS JSON)
--   TEXT                            → CLOB
--   BIGINT                          → NUMBER(19,0)
--   SMALLINT                        → NUMBER(5,0)
--   SERIAL PRIMARY KEY              → NUMBER GENERATED ALWAYS AS IDENTITY PRIMARY KEY
--   CHARACTER VARYING(n)            → VARCHAR2(n CHAR)
--   VARCHAR(5000)  (COL_NAMES)      → CLOB  (exceeds Oracle 4000-char VARCHAR2 limit)
--   now()                           → SYSTIMESTAMP
--   TIMESTAMP WITH TIME ZONE        → TIMESTAMP WITH TIME ZONE  (native in Oracle 19c)
--
-- TRIGGER FUNCTIONS:
--   PostgreSQL: CREATE OR REPLACE FUNCTION UPDATE_TIMESTAMP_FOR_CHANGE()
--               RETURNS TRIGGER ... $$ language 'plpgsql'
--               + CREATE TRIGGER ... EXECUTE PROCEDURE UPDATE_TIMESTAMP_FOR_CHANGE()
--   Oracle:     Inline BEFORE UPDATE FOR EACH ROW trigger per table; no separate
--               function needed — :NEW.UPDATE_TS := SYSTIMESTAMP.
--
-- PARTITIONING:
--   None. The only partitioned tables were TCTA_TRANSACTION and
--   TCTA_TRANSACTION_PAYLOAD, which are no longer created here (their auditsafe
--   owner is being decommissioned). Oracle Partitioning is an
--   Enterprise-Edition-only option (ORA-00439 on Standard Edition 2), so omitting
--   these tables lets the schema install on SE2 (RDS SE2 License-Included). All
--   remaining tables are plain (non-partitioned).
--
-- IDEMPOTENT RE-RUNS (safe to apply over an existing schema):
--   Every CREATE TABLE / CREATE INDEX runs in a PL/SQL block that swallows only
--   ORA-00955 (name already in use); any other error aborts. Deliberately NOT
--   WHENEVER SQLERROR CONTINUE, which would also hide a genuine failure and let
--   the version stamp certify a schema with a missing table. Triggers use
--   CREATE OR REPLACE; the version stamp is a MERGE. A re-run only ADDS what is
--   missing: it does not alter an existing table's definition.
--
-- IDEMPOTENT INSERTS:
--   PostgreSQL: INSERT ... ON CONFLICT DO NOTHING
--   Oracle:     INSERT ... SELECT ... FROM DUAL WHERE NOT EXISTS (SELECT 1 FROM ... WHERE key = ?)
--
-- FUNCTION-BASED INDEXES:
--   PostgreSQL: CREATE UNIQUE INDEX ... ON t (lower(col1), lower(col2), col3)
--   Oracle:     CREATE UNIQUE INDEX ... ON t (LOWER(col1), LOWER(col2), col3)  (same syntax)
--
-- BLOB SEED DATA (TCTA_KEY_STORE):
--   PostgreSQL stores BYTEA as the raw bytes of the base64 credential string.
--   Oracle: PL/SQL anonymous blocks use TO_BLOB(UTL_RAW.CAST_TO_RAW(base64_string))
--   to reproduce the same byte content. Blocks also guard with IF NOT EXISTS to
--   allow idempotent re-runs.
--
-- SCHEMA CHANGES (migrations 1-7 collapsed):
--   TCTA_STATUS:      Added IS_ERROR, IS_COMPLETE, NEED_NOTIFY, COLOR (v4);
--                     dropped EMAIL, added BUSINESS_PROCESS, GROUP_NAME (v6);
--                     unique index changed from (STATUS_NAME,SUB_ID) to
--                     (STATUS_NAME,BUSINESS_PROCESS,SUB_ID) in v6.
--   TCTA_COLUMN_VISIBILITY: Added TSC_SUB_ID (v2).
--   TCTA_SEARCH_HISTORY:    Added TSC_SUB_ID (v2).
--   TCTA_AUDIT_LIMIT:       Removed SUBSCRIPTION_ID column (v2).
--   TCTA_TRANSACTION_PAYLOAD: Removed TRANS_ID column (v2); FK links PAYLOAD_ID
--                             to TCTA_TRANSACTION.TRANS_ID (one payload per transaction).
--   TCTA_SUB_EMAIL:     Dropped and recreated in v6 with GROUP_ID PK, GROUP_NAME,
--                       and unique index on (GROUP_NAME, TSC_SUB_ID).
--   TCTA_COLUMN_CONFIGURATION.IS_DEMO: Part of composite PK — declared NOT NULL DEFAULT 0
--                       (Oracle PK columns cannot be NULL; PG allowed nullable PK columns).
--
-- SET DEFINE OFF IS LOAD-BEARING (first line of this file, before any DDL)
--   SQL*Plus treats '&' as a substitution-variable prefix. Without this
--   setting, any '&' in string literals would be treated as a variable
--   prompt, silently corrupting the INSERT or raising ORA-01008.
SET DEFINE OFF

---------------------------------------------------------------------------
-- Helper: UUID generator compatible with PostgreSQL uuid_generate_v4()
-- format (lowercase, with hyphens: xxxxxxxx-xxxx-xxxx-xxxx-xxxxxxxxxxxx)
---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION GEN_UUID RETURN VARCHAR2 IS
BEGIN
    RETURN LOWER(REGEXP_REPLACE(RAWTOHEX(SYS_GUID()),
        '([A-F0-9]{8})([A-F0-9]{4})([A-F0-9]{4})([A-F0-9]{4})([A-F0-9]{12})',
        '\1-\2-\3-\4-\5'));
END GEN_UUID;
/

---------------------------------------------------------------------------
-- SCHEMA_VERSION (PostgreSQL SERIAL → Oracle GENERATED ALWAYS AS IDENTITY)
---------------------------------------------------------------------------
BEGIN
  EXECUTE IMMEDIATE q'~
CREATE TABLE SCHEMA_VERSION (
    ID      NUMBER GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    VERSION NUMBER(10,0) NOT NULL
)
~';
EXCEPTION WHEN OTHERS THEN IF SQLCODE != -955 THEN RAISE; END IF;
END;
/


---------------------------------------------------------------------------
-- TCTA_PROPERTY  (reference table — no timestamp trigger needed)
-- Final state: unchanged from 2-up; properties added via INSERT in 3/6-up.
---------------------------------------------------------------------------
BEGIN
  EXECUTE IMMEDIATE q'~
CREATE TABLE TCTA_PROPERTY (
    PROP_KEY    VARCHAR2(128 CHAR) NOT NULL,
    PROP_TYPE   VARCHAR2(32 CHAR)  NOT NULL,
    PROP_NAME   VARCHAR2(128 CHAR) NOT NULL,
    PROP_DESP   VARCHAR2(512 CHAR) NOT NULL,
    DEFAULT_VAL VARCHAR2(128 CHAR) NOT NULL,
    IS_HIDDEN   NUMBER(1,0)        DEFAULT 0 NOT NULL,
    CONSTRAINT TCTA_PROPERTY_PK PRIMARY KEY (PROP_KEY)
)
~';
EXCEPTION WHEN OTHERS THEN IF SQLCODE != -955 THEN RAISE; END IF;
END;
/


---------------------------------------------------------------------------
-- TCTA_UI_COLUMN
---------------------------------------------------------------------------
BEGIN
  EXECUTE IMMEDIATE q'~
CREATE TABLE TCTA_UI_COLUMN (
    COL_NAME         VARCHAR2(64 CHAR)  NOT NULL,
    IS_SEARCHABLE    NUMBER(1,0)        NOT NULL,
    IS_VISIBLE       NUMBER(1,0)        NOT NULL,
    IS_MAIN_PAGE_COL NUMBER(1,0)        NOT NULL,
    DISPLAY_NAME     VARCHAR2(128 CHAR) NOT NULL,
    CONSTRAINT TCTA_UI_COLUMN_PK PRIMARY KEY (COL_NAME)
)
~';
EXCEPTION WHEN OTHERS THEN IF SQLCODE != -955 THEN RAISE; END IF;
END;
/


---------------------------------------------------------------------------
-- TCTA_STATUS
-- Final state after 6-up: added IS_ERROR, IS_COMPLETE, NEED_NOTIFY, COLOR
-- (from 4-up); dropped EMAIL, added BUSINESS_PROCESS, GROUP_NAME (6-up).
-- Unique index replaced in 6-up: lower(STATUS_NAME), lower(BUSINESS_PROCESS), TSC_SUB_ID.
---------------------------------------------------------------------------
BEGIN
  EXECUTE IMMEDIATE q'~
CREATE TABLE TCTA_STATUS (
    STATUS_ID        VARCHAR2(36 CHAR)  DEFAULT LOWER(SUBSTR(RAWTOHEX(SYS_GUID()),1,8)||'-'||SUBSTR(RAWTOHEX(SYS_GUID()),9,4)||'-'||SUBSTR(RAWTOHEX(SYS_GUID()),13,4)||'-'||SUBSTR(RAWTOHEX(SYS_GUID()),17,4)||'-'||SUBSTR(RAWTOHEX(SYS_GUID()),21)) NOT NULL,
    STATUS_NAME      VARCHAR2(128 CHAR) NOT NULL,
    STATUS_DESP      VARCHAR2(128 CHAR),
    TSC_SUB_ID       VARCHAR2(128 CHAR) NOT NULL,
    CREATE_TS        TIMESTAMP WITH TIME ZONE DEFAULT SYSTIMESTAMP NOT NULL,
    UPDATE_TS        TIMESTAMP WITH TIME ZONE DEFAULT SYSTIMESTAMP NOT NULL,
    IS_ERROR         NUMBER(1,0),
    IS_COMPLETE      NUMBER(1,0),
    NEED_NOTIFY      NUMBER(1,0),
    COLOR            VARCHAR2(16 CHAR),
    BUSINESS_PROCESS VARCHAR2(128 CHAR),
    GROUP_NAME       VARCHAR2(128 CHAR),
    CONSTRAINT TCTA_STATUS_PK PRIMARY KEY (STATUS_ID)
)
~';
EXCEPTION WHEN OTHERS THEN IF SQLCODE != -955 THEN RAISE; END IF;
END;
/


BEGIN
  EXECUTE IMMEDIATE q'[CREATE UNIQUE INDEX UNQ_STATUSNAME_BUS_SUBID
    ON TCTA_STATUS (LOWER(STATUS_NAME), LOWER(BUSINESS_PROCESS), TSC_SUB_ID)]';
EXCEPTION WHEN OTHERS THEN IF SQLCODE != -955 THEN RAISE; END IF;
END;
/
BEGIN
  EXECUTE IMMEDIATE q'[CREATE INDEX TCTA_STATUS_IDX ON TCTA_STATUS (TSC_SUB_ID)]';
EXCEPTION WHEN OTHERS THEN IF SQLCODE != -955 THEN RAISE; END IF;
END;
/

CREATE OR REPLACE TRIGGER TCTA_STATUS_UPDATE_TS
    BEFORE UPDATE ON TCTA_STATUS FOR EACH ROW
BEGIN
    :NEW.UPDATE_TS := SYSTIMESTAMP;
END;
/

---------------------------------------------------------------------------
-- TCTA_STATE
---------------------------------------------------------------------------
BEGIN
  EXECUTE IMMEDIATE q'~
CREATE TABLE TCTA_STATE (
    STATE_ID   VARCHAR2(36 CHAR)  DEFAULT LOWER(SUBSTR(RAWTOHEX(SYS_GUID()),1,8)||'-'||SUBSTR(RAWTOHEX(SYS_GUID()),9,4)||'-'||SUBSTR(RAWTOHEX(SYS_GUID()),13,4)||'-'||SUBSTR(RAWTOHEX(SYS_GUID()),17,4)||'-'||SUBSTR(RAWTOHEX(SYS_GUID()),21)) NOT NULL,
    STATE_NAME VARCHAR2(128 CHAR) NOT NULL,
    STATE_DESP VARCHAR2(128 CHAR),
    TSC_SUB_ID VARCHAR2(128 CHAR) NOT NULL,
    CREATE_TS  TIMESTAMP WITH TIME ZONE DEFAULT SYSTIMESTAMP NOT NULL,
    UPDATE_TS  TIMESTAMP WITH TIME ZONE DEFAULT SYSTIMESTAMP NOT NULL,
    CONSTRAINT TCTA_STATE_PK PRIMARY KEY (STATE_ID)
)
~';
EXCEPTION WHEN OTHERS THEN IF SQLCODE != -955 THEN RAISE; END IF;
END;
/


BEGIN
  EXECUTE IMMEDIATE q'[CREATE UNIQUE INDEX UNQ_STATENAME_SUBID
    ON TCTA_STATE (LOWER(STATE_NAME), TSC_SUB_ID)]';
EXCEPTION WHEN OTHERS THEN IF SQLCODE != -955 THEN RAISE; END IF;
END;
/
BEGIN
  EXECUTE IMMEDIATE q'[CREATE INDEX TCTA_STATE_IDX ON TCTA_STATE (TSC_SUB_ID)]';
EXCEPTION WHEN OTHERS THEN IF SQLCODE != -955 THEN RAISE; END IF;
END;
/

CREATE OR REPLACE TRIGGER TCTA_STATE_UPDATE_TS
    BEFORE UPDATE ON TCTA_STATE FOR EACH ROW
BEGIN
    :NEW.UPDATE_TS := SYSTIMESTAMP;
END;
/

---------------------------------------------------------------------------
-- TCTA_SETTING
---------------------------------------------------------------------------
BEGIN
  EXECUTE IMMEDIATE q'~
CREATE TABLE TCTA_SETTING (
    PROP_ID    VARCHAR2(36 CHAR)  DEFAULT LOWER(SUBSTR(RAWTOHEX(SYS_GUID()),1,8)||'-'||SUBSTR(RAWTOHEX(SYS_GUID()),9,4)||'-'||SUBSTR(RAWTOHEX(SYS_GUID()),13,4)||'-'||SUBSTR(RAWTOHEX(SYS_GUID()),17,4)||'-'||SUBSTR(RAWTOHEX(SYS_GUID()),21)) NOT NULL,
    PROP_KEY   VARCHAR2(128 CHAR) NOT NULL,
    PROP_VALUE VARCHAR2(128 CHAR) NOT NULL,
    TSC_SUB_ID VARCHAR2(128 CHAR) NOT NULL,
    CREATE_TS  TIMESTAMP WITH TIME ZONE DEFAULT SYSTIMESTAMP NOT NULL,
    UPDATE_TS  TIMESTAMP WITH TIME ZONE DEFAULT SYSTIMESTAMP NOT NULL,
    CONSTRAINT TCTA_SETTING_PK PRIMARY KEY (PROP_ID)
)
~';
EXCEPTION WHEN OTHERS THEN IF SQLCODE != -955 THEN RAISE; END IF;
END;
/


BEGIN
  EXECUTE IMMEDIATE q'[CREATE INDEX TCTA_SETTING_IDX ON TCTA_SETTING (TSC_SUB_ID)]';
EXCEPTION WHEN OTHERS THEN IF SQLCODE != -955 THEN RAISE; END IF;
END;
/

CREATE OR REPLACE TRIGGER TCTA_SETTING_UPDATE_TS
    BEFORE UPDATE ON TCTA_SETTING FOR EACH ROW
BEGIN
    :NEW.UPDATE_TS := SYSTIMESTAMP;
END;
/

---------------------------------------------------------------------------
-- TCTA_COLUMN_VISIBILITY
-- 2-up added TSC_SUB_ID column vs 1-up.
---------------------------------------------------------------------------
BEGIN
  EXECUTE IMMEDIATE q'~
CREATE TABLE TCTA_COLUMN_VISIBILITY (
    USER_ID    VARCHAR2(36 CHAR)  NOT NULL,
    COL_NAME   VARCHAR2(64 CHAR)  NOT NULL,
    TSC_SUB_ID VARCHAR2(128 CHAR) NOT NULL,
    IS_VISIBLE NUMBER(1,0)        NOT NULL,
    CREATE_TS  TIMESTAMP WITH TIME ZONE DEFAULT SYSTIMESTAMP NOT NULL,
    UPDATE_TS  TIMESTAMP WITH TIME ZONE DEFAULT SYSTIMESTAMP NOT NULL,
    CONSTRAINT TCTA_COLUMN_VISIBILITY_PK PRIMARY KEY (USER_ID, COL_NAME)
)
~';
EXCEPTION WHEN OTHERS THEN IF SQLCODE != -955 THEN RAISE; END IF;
END;
/


CREATE OR REPLACE TRIGGER TCTA_COLUMN_VISIBILITY_UPDATE_TS
    BEFORE UPDATE ON TCTA_COLUMN_VISIBILITY FOR EACH ROW
BEGIN
    :NEW.UPDATE_TS := SYSTIMESTAMP;
END;
/

---------------------------------------------------------------------------
-- TCTA_SEARCH_HISTORY
-- 2-up added TSC_SUB_ID column vs 1-up.
---------------------------------------------------------------------------
BEGIN
  EXECUTE IMMEDIATE q'~
CREATE TABLE TCTA_SEARCH_HISTORY (
    CRITERIA_ID   VARCHAR2(36 CHAR)  DEFAULT LOWER(SUBSTR(RAWTOHEX(SYS_GUID()),1,8)||'-'||SUBSTR(RAWTOHEX(SYS_GUID()),9,4)||'-'||SUBSTR(RAWTOHEX(SYS_GUID()),13,4)||'-'||SUBSTR(RAWTOHEX(SYS_GUID()),17,4)||'-'||SUBSTR(RAWTOHEX(SYS_GUID()),21)) NOT NULL,
    USER_ID       VARCHAR2(36 CHAR)  NOT NULL,
    TSC_SUB_ID    VARCHAR2(128 CHAR) NOT NULL,
    COL_NAME      VARCHAR2(128 CHAR) NOT NULL,
    COL_OPERATION VARCHAR2(128 CHAR) NOT NULL,
    COL_VALUE     VARCHAR2(128 CHAR) NOT NULL,
    CREATE_TS     TIMESTAMP WITH TIME ZONE DEFAULT SYSTIMESTAMP NOT NULL,
    UPDATE_TS     TIMESTAMP WITH TIME ZONE DEFAULT SYSTIMESTAMP NOT NULL,
    CONSTRAINT TCTA_SEARCH_HISTORY_PK PRIMARY KEY (CRITERIA_ID)
)
~';
EXCEPTION WHEN OTHERS THEN IF SQLCODE != -955 THEN RAISE; END IF;
END;
/


BEGIN
  EXECUTE IMMEDIATE q'[CREATE INDEX TCTA_SEARCH_HISTORY_IDX ON TCTA_SEARCH_HISTORY (USER_ID)]';
EXCEPTION WHEN OTHERS THEN IF SQLCODE != -955 THEN RAISE; END IF;
END;
/

CREATE OR REPLACE TRIGGER TCTA_SEARCH_HISTORY_UPDATE_TS
    BEFORE UPDATE ON TCTA_SEARCH_HISTORY FOR EACH ROW
BEGIN
    :NEW.UPDATE_TS := SYSTIMESTAMP;
END;
/

---------------------------------------------------------------------------
-- TCTA_TRANSACTION / TCTA_TRANSACTION_PAYLOAD are intentionally NOT created.
-- Their only reader/writer (the auditsafe service) is being decommissioned,
-- and the LIST partitioning they used is an Oracle Enterprise-Edition-only
-- feature (ORA-00439 on Standard Edition 2 / RDS SE2 License-Included). On this
-- fresh schema they are omitted entirely; no other object references them.
---------------------------------------------------------------------------

---------------------------------------------------------------------------
-- TCTA_AUDIT_LIMIT
-- 2-up removed SUBSCRIPTION_ID column present in 1-up.
---------------------------------------------------------------------------
BEGIN
  EXECUTE IMMEDIATE q'~
CREATE TABLE TCTA_AUDIT_LIMIT (
    TSC_SUB_ID        VARCHAR2(128 CHAR) NOT NULL,
    TRANSACTION_COUNT NUMBER(19,0)       NOT NULL,
    TRANSACTION_SIZE  NUMBER(19,0)       NOT NULL,
    CREATE_TS         TIMESTAMP WITH TIME ZONE DEFAULT SYSTIMESTAMP NOT NULL,
    UPDATE_TS         TIMESTAMP WITH TIME ZONE DEFAULT SYSTIMESTAMP NOT NULL,
    CONSTRAINT TCTA_AUDIT_LIMIT_PK PRIMARY KEY (TSC_SUB_ID)
)
~';
EXCEPTION WHEN OTHERS THEN IF SQLCODE != -955 THEN RAISE; END IF;
END;
/


CREATE OR REPLACE TRIGGER TCTA_AUDIT_LIMIT_UPDATE_TS
    BEFORE UPDATE ON TCTA_AUDIT_LIMIT FOR EACH ROW
BEGIN
    :NEW.UPDATE_TS := SYSTIMESTAMP;
END;
/

---------------------------------------------------------------------------
-- TCTA_KEY_STORE  (added in 2-up)
-- BYTEA → BLOB
---------------------------------------------------------------------------
BEGIN
  EXECUTE IMMEDIATE q'~
CREATE TABLE TCTA_KEY_STORE (
    CRED_ID      VARCHAR2(128 CHAR) NOT NULL,
    CRED_PW      VARCHAR2(512 CHAR),
    CRED_CONTENT BLOB               NOT NULL,
    CREATE_TS    TIMESTAMP WITH TIME ZONE DEFAULT SYSTIMESTAMP NOT NULL,
    UPDATE_TS    TIMESTAMP WITH TIME ZONE DEFAULT SYSTIMESTAMP NOT NULL,
    CONSTRAINT TCTA_KEY_STORE_PK PRIMARY KEY (CRED_ID)
)
~';
EXCEPTION WHEN OTHERS THEN IF SQLCODE != -955 THEN RAISE; END IF;
END;
/


CREATE OR REPLACE TRIGGER TCTA_KEY_STORE_UPDATE_TS
    BEFORE UPDATE ON TCTA_KEY_STORE FOR EACH ROW
BEGIN
    :NEW.UPDATE_TS := SYSTIMESTAMP;
END;
/

---------------------------------------------------------------------------
-- TCTA_BC_POLLER_INFO  (added in 2-up)
---------------------------------------------------------------------------
BEGIN
  EXECUTE IMMEDIATE q'~
CREATE TABLE TCTA_BC_POLLER_INFO (
    TRANS_ID      VARCHAR2(36 CHAR)  NOT NULL,
    TSC_SUB_ID    VARCHAR2(128 CHAR) NOT NULL,
    USER_TRANS_ID VARCHAR2(128 CHAR) NOT NULL,
    BC_TRANS_HASH VARCHAR2(128 CHAR) NOT NULL,
    CREATE_TS     TIMESTAMP WITH TIME ZONE DEFAULT SYSTIMESTAMP NOT NULL,
    CONSTRAINT TCTA_BC_POLLER_INFO_PK PRIMARY KEY (TRANS_ID)
)
~';
EXCEPTION WHEN OTHERS THEN IF SQLCODE != -955 THEN RAISE; END IF;
END;
/


BEGIN
  EXECUTE IMMEDIATE q'[CREATE INDEX TCTA_BC_POLLER_INFO_IDX ON TCTA_BC_POLLER_INFO (TSC_SUB_ID)]';
EXCEPTION WHEN OTHERS THEN IF SQLCODE != -955 THEN RAISE; END IF;
END;
/

---------------------------------------------------------------------------
-- TCTA_BC_POLLER_LOCK  (added in 2-up)
---------------------------------------------------------------------------
BEGIN
  EXECUTE IMMEDIATE q'~
CREATE TABLE TCTA_BC_POLLER_LOCK (
    TSC_SUB_ID VARCHAR2(128 CHAR) NOT NULL,
    SERVER_ID  VARCHAR2(128 CHAR) NOT NULL,
    UPDATE_TS  TIMESTAMP WITH TIME ZONE DEFAULT SYSTIMESTAMP NOT NULL,
    CONSTRAINT TCTA_BC_POLLER_LOCK_PK PRIMARY KEY (TSC_SUB_ID)
)
~';
EXCEPTION WHEN OTHERS THEN IF SQLCODE != -955 THEN RAISE; END IF;
END;
/


---------------------------------------------------------------------------
-- TCTA_CAPACITY_USAGE_HISTORY  (added in 2-up)
-- BIGINT → NUMBER(19,0)
---------------------------------------------------------------------------
BEGIN
  EXECUTE IMMEDIATE q'~
CREATE TABLE TCTA_CAPACITY_USAGE_HISTORY (
    TSC_SUB_ID           VARCHAR2(128 CHAR) NOT NULL,
    CAPACITY_DAILY_COUNT NUMBER(19,0)       NOT NULL,
    CAPACITY_STORAGE     NUMBER(19,0)       NOT NULL,
    USAGE_DAILY_COUNT    NUMBER(19,0)       NOT NULL,
    USAGE_STORAGE        NUMBER(19,0)       NOT NULL,
    CHECKED_DATE         TIMESTAMP WITH TIME ZONE DEFAULT SYSTIMESTAMP NOT NULL,
    CONSTRAINT TCTA_CAPACITY_USAGE_HIST_PK PRIMARY KEY (TSC_SUB_ID)
)
~';
EXCEPTION WHEN OTHERS THEN IF SQLCODE != -955 THEN RAISE; END IF;
END;
/


---------------------------------------------------------------------------
-- TCTA_HISTORY_LOCK  (added in 2-up)
---------------------------------------------------------------------------
BEGIN
  EXECUTE IMMEDIATE q'~
CREATE TABLE TCTA_HISTORY_LOCK (
    TASK_NAME VARCHAR2(128 CHAR) NOT NULL,
    UPDATE_TS TIMESTAMP WITH TIME ZONE DEFAULT SYSTIMESTAMP NOT NULL,
    CONSTRAINT TCTA_HISTORY_LOCK_PK PRIMARY KEY (TASK_NAME)
)
~';
EXCEPTION WHEN OTHERS THEN IF SQLCODE != -955 THEN RAISE; END IF;
END;
/


---------------------------------------------------------------------------
-- TCTA_COLUMN_CONFIGURATION  (added in 4-up)
-- IS_DEMO is part of the composite PK — must be NOT NULL in Oracle.
-- COL_NAMES: PG had VARCHAR(5000); CLOB used since 5000 chars exceeds
-- Oracle's 4000-char VARCHAR2 limit in standard mode.
---------------------------------------------------------------------------
BEGIN
  EXECUTE IMMEDIATE q'~
CREATE TABLE TCTA_COLUMN_CONFIGURATION (
    USER_ID               VARCHAR2(128 CHAR) NOT NULL,
    CONFIG_NAME           VARCHAR2(128 CHAR) NOT NULL,
    IS_DEMO               NUMBER(1,0)        DEFAULT 0 NOT NULL,
    GROUP_BY              VARCHAR2(128 CHAR) NOT NULL,
    COL_NAMES             CLOB               NOT NULL,
    GROUP_BY_USER_TRANS_ID NUMBER(1,0),
    CREATE_TS             TIMESTAMP WITH TIME ZONE DEFAULT SYSTIMESTAMP NOT NULL,
    UPDATE_TS             TIMESTAMP WITH TIME ZONE DEFAULT SYSTIMESTAMP NOT NULL,
    CONSTRAINT TCTA_COLUMN_CONFIG_PK PRIMARY KEY (USER_ID, CONFIG_NAME, IS_DEMO)
)
~';
EXCEPTION WHEN OTHERS THEN IF SQLCODE != -955 THEN RAISE; END IF;
END;
/


---------------------------------------------------------------------------
-- TCTA_QUERY_HISTORY  (added in 4-up)
-- TEXT → CLOB
---------------------------------------------------------------------------
BEGIN
  EXECUTE IMMEDIATE q'~
CREATE TABLE TCTA_QUERY_HISTORY (
    QUERY_ID     VARCHAR2(36 CHAR)  DEFAULT LOWER(SUBSTR(RAWTOHEX(SYS_GUID()),1,8)||'-'||SUBSTR(RAWTOHEX(SYS_GUID()),9,4)||'-'||SUBSTR(RAWTOHEX(SYS_GUID()),13,4)||'-'||SUBSTR(RAWTOHEX(SYS_GUID()),17,4)||'-'||SUBSTR(RAWTOHEX(SYS_GUID()),21)) NOT NULL,
    QUERY_NAME   VARCHAR2(128 CHAR) NOT NULL,
    QUERY_STRING CLOB               NOT NULL,
    USER_ID      VARCHAR2(128 CHAR) NOT NULL,
    TSC_SUB_ID   VARCHAR2(128 CHAR) NOT NULL,
    IS_DEMO      NUMBER(1,0),
    CREATE_TS    TIMESTAMP WITH TIME ZONE DEFAULT SYSTIMESTAMP NOT NULL,
    UPDATE_TS    TIMESTAMP WITH TIME ZONE DEFAULT SYSTIMESTAMP NOT NULL,
    CONSTRAINT TCTA_QUERY_HISTORY_PK PRIMARY KEY (QUERY_ID)
)
~';
EXCEPTION WHEN OTHERS THEN IF SQLCODE != -955 THEN RAISE; END IF;
END;
/


---------------------------------------------------------------------------
-- TCTA_RETENTION_PERIOD  (added in 5-up)
-- SMALLINT → NUMBER(5,0)
---------------------------------------------------------------------------
BEGIN
  EXECUTE IMMEDIATE q'~
CREATE TABLE TCTA_RETENTION_PERIOD (
    TSC_SUB_ID VARCHAR2(128 CHAR) NOT NULL,
    MONTH      NUMBER(5,0),
    MAX_MONTH  NUMBER(5,0),
    CREATE_TS  TIMESTAMP WITH TIME ZONE DEFAULT SYSTIMESTAMP NOT NULL,
    UPDATE_TS  TIMESTAMP WITH TIME ZONE DEFAULT SYSTIMESTAMP NOT NULL,
    CONSTRAINT TCTA_RETENTION_PERIOD_PK PRIMARY KEY (TSC_SUB_ID)
)
~';
EXCEPTION WHEN OTHERS THEN IF SQLCODE != -955 THEN RAISE; END IF;
END;
/


---------------------------------------------------------------------------
-- TCTA_PAYLOAD_CONTROL  (added in 5-up)
---------------------------------------------------------------------------
BEGIN
  EXECUTE IMMEDIATE q'~
CREATE TABLE TCTA_PAYLOAD_CONTROL (
    TSC_SUB_ID  VARCHAR2(128 CHAR) NOT NULL,
    VISIBLE     NUMBER(1,0),
    ENCRYPT     NUMBER(1,0),
    KEY_ID      VARCHAR2(256 CHAR),
    KEY_NAME    VARCHAR2(128 CHAR),
    KEY_CONTENT VARCHAR2(2000 CHAR),
    CREATE_TS   TIMESTAMP WITH TIME ZONE DEFAULT SYSTIMESTAMP NOT NULL,
    UPDATE_TS   TIMESTAMP WITH TIME ZONE DEFAULT SYSTIMESTAMP NOT NULL,
    CONSTRAINT TCTA_PAYLOAD_CONTROL_PK PRIMARY KEY (TSC_SUB_ID)
)
~';
EXCEPTION WHEN OTHERS THEN IF SQLCODE != -955 THEN RAISE; END IF;
END;
/


---------------------------------------------------------------------------
-- TCTA_ENCRYPTION_KEY  (added in 5-up)
-- DISABLED DEFAULT TRUE → DEFAULT 1
---------------------------------------------------------------------------
BEGIN
  EXECUTE IMMEDIATE q'~
CREATE TABLE TCTA_ENCRYPTION_KEY (
    KEY_ID      VARCHAR2(36 CHAR)  DEFAULT LOWER(SUBSTR(RAWTOHEX(SYS_GUID()),1,8)||'-'||SUBSTR(RAWTOHEX(SYS_GUID()),9,4)||'-'||SUBSTR(RAWTOHEX(SYS_GUID()),13,4)||'-'||SUBSTR(RAWTOHEX(SYS_GUID()),17,4)||'-'||SUBSTR(RAWTOHEX(SYS_GUID()),21)) NOT NULL,
    TSC_SUB_ID  VARCHAR2(128 CHAR) NOT NULL,
    DISABLED    NUMBER(1,0)        DEFAULT 1 NOT NULL,
    KEY_NAME    VARCHAR2(128 CHAR),
    KEY_CONTENT VARCHAR2(2000 CHAR),
    KEY_HASH    VARCHAR2(128 CHAR),
    CREATE_TS   TIMESTAMP WITH TIME ZONE DEFAULT SYSTIMESTAMP NOT NULL,
    UPDATE_TS   TIMESTAMP WITH TIME ZONE DEFAULT SYSTIMESTAMP NOT NULL,
    CONSTRAINT TCTA_ENCRYPTION_KEY_PK PRIMARY KEY (KEY_ID)
)
~';
EXCEPTION WHEN OTHERS THEN IF SQLCODE != -955 THEN RAISE; END IF;
END;
/


---------------------------------------------------------------------------
-- TCTA_SUB_EMAIL  (final version from 6-up — dropped and recreated)
-- 6-up added GROUP_ID PK, GROUP_NAME, and unique index on GROUP_NAME+SUB_ID.
---------------------------------------------------------------------------
BEGIN
  EXECUTE IMMEDIATE q'~
CREATE TABLE TCTA_SUB_EMAIL (
    GROUP_ID   VARCHAR2(128 CHAR) NOT NULL,
    TSC_SUB_ID VARCHAR2(128 CHAR) NOT NULL,
    GROUP_NAME VARCHAR2(128 CHAR),
    EMAIL      VARCHAR2(128 CHAR),
    CREATE_TS  TIMESTAMP WITH TIME ZONE DEFAULT SYSTIMESTAMP NOT NULL,
    UPDATE_TS  TIMESTAMP WITH TIME ZONE DEFAULT SYSTIMESTAMP NOT NULL,
    CONSTRAINT TCTA_SUB_EMAIL_PK PRIMARY KEY (GROUP_ID)
)
~';
EXCEPTION WHEN OTHERS THEN IF SQLCODE != -955 THEN RAISE; END IF;
END;
/


BEGIN
  EXECUTE IMMEDIATE q'[CREATE UNIQUE INDEX UNQ_GROUPNAME_SUBID
    ON TCTA_SUB_EMAIL (LOWER(GROUP_NAME), TSC_SUB_ID)]';
EXCEPTION WHEN OTHERS THEN IF SQLCODE != -955 THEN RAISE; END IF;
END;
/

---------------------------------------------------------------------------
-- TCTA_RESEND_EVENTS  (added in 6-up)
---------------------------------------------------------------------------
BEGIN
  EXECUTE IMMEDIATE q'~
CREATE TABLE TCTA_RESEND_EVENTS (
    TAS_EVENT_ID VARCHAR2(128 CHAR) NOT NULL,
    TSC_SUB_ID   VARCHAR2(128 CHAR) NOT NULL,
    CREATE_TS    TIMESTAMP WITH TIME ZONE DEFAULT SYSTIMESTAMP NOT NULL,
    EXPIRED_TS   TIMESTAMP WITH TIME ZONE DEFAULT SYSTIMESTAMP NOT NULL,
    CONSTRAINT TCTA_RESEND_EVENTS_PK PRIMARY KEY (TAS_EVENT_ID)
)
~';
EXCEPTION WHEN OTHERS THEN IF SQLCODE != -955 THEN RAISE; END IF;
END;
/


---------------------------------------------------------------------------
-- DASHBOARD_PROFILE  (added in 7-up)
-- JSONB → CLOB CHECK (col IS JSON)
-- Unique constraint added inline (PG used ALTER TABLE ADD CONSTRAINT).
---------------------------------------------------------------------------
BEGIN
  EXECUTE IMMEDIATE q'~
CREATE TABLE DASHBOARD_PROFILE (
    DASHBOARD_ID   VARCHAR2(36 CHAR)  DEFAULT LOWER(SUBSTR(RAWTOHEX(SYS_GUID()),1,8)||'-'||SUBSTR(RAWTOHEX(SYS_GUID()),9,4)||'-'||SUBSTR(RAWTOHEX(SYS_GUID()),13,4)||'-'||SUBSTR(RAWTOHEX(SYS_GUID()),17,4)||'-'||SUBSTR(RAWTOHEX(SYS_GUID()),21)) NOT NULL,
    DASHBOARD_NAME VARCHAR2(128 CHAR) NOT NULL,
    SUB_ID         VARCHAR2(128 CHAR) NOT NULL,
    USER_ID        VARCHAR2(128 CHAR) NOT NULL,
    TAGS           VARCHAR2(128 CHAR),
    TEAM           VARCHAR2(128 CHAR),
    DATAPLANE_ID   VARCHAR2(128 CHAR),
    ORIGIN         VARCHAR2(128 CHAR) NOT NULL,
    PROFILE        CLOB CHECK (PROFILE IS JSON),
    CREATE_TS      TIMESTAMP WITH TIME ZONE DEFAULT SYSTIMESTAMP NOT NULL,
    UPDATE_TS      TIMESTAMP WITH TIME ZONE DEFAULT SYSTIMESTAMP NOT NULL,
    EXPIRY_TS      TIMESTAMP WITH TIME ZONE DEFAULT SYSTIMESTAMP NOT NULL,
    CONSTRAINT DASHBOARD_PROFILE_PK  PRIMARY KEY (DASHBOARD_ID),
    CONSTRAINT DASHBOARD_PROFILE_UNQ UNIQUE (DASHBOARD_NAME, SUB_ID, USER_ID)
)
~';
EXCEPTION WHEN OTHERS THEN IF SQLCODE != -955 THEN RAISE; END IF;
END;
/


---------------------------------------------------------------------------
-- Seed data — TCTA_PROPERTY
-- ON CONFLICT DO NOTHING → INSERT ... WHERE NOT EXISTS (idempotent)
---------------------------------------------------------------------------
INSERT INTO TCTA_PROPERTY (PROP_KEY, PROP_TYPE, PROP_NAME, PROP_DESP, DEFAULT_VAL, IS_HIDDEN)
SELECT 'tcta.dataServer.enable.blockChain', 'boolean', 'BlockChain Verification',
       'Enable BlockChain verification means that AuditSafe will generate hash for the transaction and save the hash into BlockChain ledger',
       'false', 0 FROM DUAL
WHERE NOT EXISTS (SELECT 1 FROM TCTA_PROPERTY WHERE PROP_KEY = 'tcta.dataServer.enable.blockChain');

INSERT INTO TCTA_PROPERTY (PROP_KEY, PROP_TYPE, PROP_NAME, PROP_DESP, DEFAULT_VAL, IS_HIDDEN)
SELECT 'tcta.dataServer.enable.payload.encryption', 'boolean', 'Payload Encryption',
       'Whether encrypt Payload of audit data.',
       'true', 1 FROM DUAL
WHERE NOT EXISTS (SELECT 1 FROM TCTA_PROPERTY WHERE PROP_KEY = 'tcta.dataServer.enable.payload.encryption');

INSERT INTO TCTA_PROPERTY (PROP_KEY, PROP_TYPE, PROP_NAME, PROP_DESP, DEFAULT_VAL, IS_HIDDEN)
SELECT 'tcta.dataServer.enable.status.checking', 'boolean', 'Checking Event Status',
       'Turn on to check if field values in the imported messages are a match for values configured in the Event Status list. For more information see the help.',
       'false', 0 FROM DUAL
WHERE NOT EXISTS (SELECT 1 FROM TCTA_PROPERTY WHERE PROP_KEY = 'tcta.dataServer.enable.status.checking');

INSERT INTO TCTA_PROPERTY (PROP_KEY, PROP_TYPE, PROP_NAME, PROP_DESP, DEFAULT_VAL, IS_HIDDEN)
SELECT 'tcta.dataServer.enable.state.checking', 'boolean', 'Checking Audit Event',
       'Turn on to check if field values in the imported messages are a match for values configured in the Audit Event list. For more information see the help.',
       'false', 0 FROM DUAL
WHERE NOT EXISTS (SELECT 1 FROM TCTA_PROPERTY WHERE PROP_KEY = 'tcta.dataServer.enable.state.checking');

INSERT INTO TCTA_PROPERTY (PROP_KEY, PROP_TYPE, PROP_NAME, PROP_DESP, DEFAULT_VAL, IS_HIDDEN)
SELECT 'tcta.dataServer.page.row.number', 'integer', 'Row Number',
       'The number of rows per page.',
       '50', 1 FROM DUAL
WHERE NOT EXISTS (SELECT 1 FROM TCTA_PROPERTY WHERE PROP_KEY = 'tcta.dataServer.page.row.number');

INSERT INTO TCTA_PROPERTY (PROP_KEY, PROP_TYPE, PROP_NAME, PROP_DESP, DEFAULT_VAL, IS_HIDDEN)
SELECT 'tcta.dataServer.blockChain.backup.url', 'string', 'Backup BlockChain URL for Test',
       'The base URL of BlockChain Service for Test',
       'https://auditsafe.blocklayer.sandbox.cloud.tibco.com/v1', 1 FROM DUAL
WHERE NOT EXISTS (SELECT 1 FROM TCTA_PROPERTY WHERE PROP_KEY = 'tcta.dataServer.blockChain.backup.url');

INSERT INTO TCTA_PROPERTY (PROP_KEY, PROP_TYPE, PROP_NAME, PROP_DESP, DEFAULT_VAL, IS_HIDDEN)
SELECT 'tcta.dataServer.blockChain.prod.backup.url', 'string', 'Backup BlockChain URL',
       'The base URL of BlockChain Service',
       'https://auditsafe.blocklayer.cloud.tibco.com/v1', 1 FROM DUAL
WHERE NOT EXISTS (SELECT 1 FROM TCTA_PROPERTY WHERE PROP_KEY = 'tcta.dataServer.blockChain.prod.backup.url');

INSERT INTO TCTA_PROPERTY (PROP_KEY, PROP_TYPE, PROP_NAME, PROP_DESP, DEFAULT_VAL, IS_HIDDEN)
SELECT 'tcta.dataServer.log.level', 'string', 'Log Level of Data Server',
       'The trace log level of data server, value list: OFF, FATAL, ERROR, WARN, INFO, DEBUG, TRACE and ALL. Default value is ERROR',
       'ERROR', 1 FROM DUAL
WHERE NOT EXISTS (SELECT 1 FROM TCTA_PROPERTY WHERE PROP_KEY = 'tcta.dataServer.log.level');

INSERT INTO TCTA_PROPERTY (PROP_KEY, PROP_TYPE, PROP_NAME, PROP_DESP, DEFAULT_VAL, IS_HIDDEN)
SELECT 'tcta.webServer.log.level', 'string', 'Log Level of Web Server',
       'The trace log level of web server, value list: OFF, FATAL, ERROR, WARN, INFO, DEBUG, TRACE and ALL. Default value is ERROR',
       'ERROR', 1 FROM DUAL
WHERE NOT EXISTS (SELECT 1 FROM TCTA_PROPERTY WHERE PROP_KEY = 'tcta.webServer.log.level');

INSERT INTO TCTA_PROPERTY (PROP_KEY, PROP_TYPE, PROP_NAME, PROP_DESP, DEFAULT_VAL, IS_HIDDEN)
SELECT 'tcta.webServer.enable.sampleData', 'boolean', 'Show Sample Data',
       'By enabling this property, user can access sample data.',
       'true', 0 FROM DUAL
WHERE NOT EXISTS (SELECT 1 FROM TCTA_PROPERTY WHERE PROP_KEY = 'tcta.webServer.enable.sampleData');

INSERT INTO TCTA_PROPERTY (PROP_KEY, PROP_TYPE, PROP_NAME, PROP_DESP, DEFAULT_VAL, IS_HIDDEN)
SELECT 'tcta.dataServer.batch.post.maxItems', 'integer', 'Max Items',
       'The number of Items per Batch Request',
       '100', 1 FROM DUAL
WHERE NOT EXISTS (SELECT 1 FROM TCTA_PROPERTY WHERE PROP_KEY = 'tcta.dataServer.batch.post.maxItems');

INSERT INTO TCTA_PROPERTY (PROP_KEY, PROP_TYPE, PROP_NAME, PROP_DESP, DEFAULT_VAL, IS_HIDDEN)
SELECT 'tcta.auditlimit.solution.save.to.db', 'boolean', 'Save Capacity Usage to DB',
       'By enabling this property, daily transaction count and storage usage will be saved in DB.',
       'false', 1 FROM DUAL
WHERE NOT EXISTS (SELECT 1 FROM TCTA_PROPERTY WHERE PROP_KEY = 'tcta.auditlimit.solution.save.to.db');

INSERT INTO TCTA_PROPERTY (PROP_KEY, PROP_TYPE, PROP_NAME, PROP_DESP, DEFAULT_VAL, IS_HIDDEN)
SELECT 'tcta.dataServer.auditlimit.enable.checking', 'boolean', 'Checking Subplan Capacity',
       'By enabling this property, data server will reject posted transaction if capacity usage hit limit of subplan.',
       'false', 1 FROM DUAL
WHERE NOT EXISTS (SELECT 1 FROM TCTA_PROPERTY WHERE PROP_KEY = 'tcta.dataServer.auditlimit.enable.checking');

INSERT INTO TCTA_PROPERTY (PROP_KEY, PROP_TYPE, PROP_NAME, PROP_DESP, DEFAULT_VAL, IS_HIDDEN)
SELECT 'tcta.dataServer.blockchain.enable.async.post', 'boolean', 'Async Transaction to BlochChain',
       'By enabling this property, data server will asynchronized post transaction to BlockChain service.',
       'false', 1 FROM DUAL
WHERE NOT EXISTS (SELECT 1 FROM TCTA_PROPERTY WHERE PROP_KEY = 'tcta.dataServer.blockchain.enable.async.post');

INSERT INTO TCTA_PROPERTY (PROP_KEY, PROP_TYPE, PROP_NAME, PROP_DESP, DEFAULT_VAL, IS_HIDDEN)
SELECT 'tcta.webServer.limit.history.cleanup.interval.inDays', 'integer', 'History clean up interval',
       'The number of days to clean up limit exceed history',
       '30', 1 FROM DUAL
WHERE NOT EXISTS (SELECT 1 FROM TCTA_PROPERTY WHERE PROP_KEY = 'tcta.webServer.limit.history.cleanup.interval.inDays');

INSERT INTO TCTA_PROPERTY (PROP_KEY, PROP_TYPE, PROP_NAME, PROP_DESP, DEFAULT_VAL, IS_HIDDEN)
SELECT 'tcta.dataserver.limit.query.event', 'integer', 'Query Limit',
       'Maximum number of querying events',
       '1000', 0 FROM DUAL
WHERE NOT EXISTS (SELECT 1 FROM TCTA_PROPERTY WHERE PROP_KEY = 'tcta.dataserver.limit.query.event');

INSERT INTO TCTA_PROPERTY (PROP_KEY, PROP_TYPE, PROP_NAME, PROP_DESP, DEFAULT_VAL, IS_HIDDEN)
SELECT 'tcta.webServer.download.file.maxTransactions', 'integer', 'Max Transactions',
       'The number of Transactions per download file Request',
       '10000', 1 FROM DUAL
WHERE NOT EXISTS (SELECT 1 FROM TCTA_PROPERTY WHERE PROP_KEY = 'tcta.webServer.download.file.maxTransactions');

INSERT INTO TCTA_PROPERTY (PROP_KEY, PROP_TYPE, PROP_NAME, PROP_DESP, DEFAULT_VAL, IS_HIDDEN)
SELECT 'tcta.dataServer.enable.events.resending', 'boolean', 'Resending Event Status',
       'By enabling this property, TAS will allow re-sending events. Change of this property needs at most 30 seconds to take effect.',
       'false', 0 FROM DUAL
WHERE NOT EXISTS (SELECT 1 FROM TCTA_PROPERTY WHERE PROP_KEY = 'tcta.dataServer.enable.events.resending');

---------------------------------------------------------------------------
-- Seed data — TCTA_UI_COLUMN
---------------------------------------------------------------------------
INSERT INTO TCTA_UI_COLUMN (COL_NAME, IS_SEARCHABLE, IS_VISIBLE, IS_MAIN_PAGE_COL, DISPLAY_NAME)
SELECT 'service_name', 1, 1, 1, 'Business Process' FROM DUAL
WHERE NOT EXISTS (SELECT 1 FROM TCTA_UI_COLUMN WHERE COL_NAME = 'service_name');

INSERT INTO TCTA_UI_COLUMN (COL_NAME, IS_SEARCHABLE, IS_VISIBLE, IS_MAIN_PAGE_COL, DISPLAY_NAME)
SELECT 'user_trans_id', 1, 1, 1, 'Transaction ID' FROM DUAL
WHERE NOT EXISTS (SELECT 1 FROM TCTA_UI_COLUMN WHERE COL_NAME = 'user_trans_id');

INSERT INTO TCTA_UI_COLUMN (COL_NAME, IS_SEARCHABLE, IS_VISIBLE, IS_MAIN_PAGE_COL, DISPLAY_NAME)
SELECT 'trans_state', 1, 1, 1, 'Audit Event' FROM DUAL
WHERE NOT EXISTS (SELECT 1 FROM TCTA_UI_COLUMN WHERE COL_NAME = 'trans_state');

INSERT INTO TCTA_UI_COLUMN (COL_NAME, IS_SEARCHABLE, IS_VISIBLE, IS_MAIN_PAGE_COL, DISPLAY_NAME)
SELECT 'trans_status', 1, 1, 1, 'Status' FROM DUAL
WHERE NOT EXISTS (SELECT 1 FROM TCTA_UI_COLUMN WHERE COL_NAME = 'trans_status');

INSERT INTO TCTA_UI_COLUMN (COL_NAME, IS_SEARCHABLE, IS_VISIBLE, IS_MAIN_PAGE_COL, DISPLAY_NAME)
SELECT 'trans_source', 1, 1, 1, 'Source' FROM DUAL
WHERE NOT EXISTS (SELECT 1 FROM TCTA_UI_COLUMN WHERE COL_NAME = 'trans_source');

INSERT INTO TCTA_UI_COLUMN (COL_NAME, IS_SEARCHABLE, IS_VISIBLE, IS_MAIN_PAGE_COL, DISPLAY_NAME)
SELECT 'trans_destination', 1, 1, 1, 'Destination' FROM DUAL
WHERE NOT EXISTS (SELECT 1 FROM TCTA_UI_COLUMN WHERE COL_NAME = 'trans_destination');

INSERT INTO TCTA_UI_COLUMN (COL_NAME, IS_SEARCHABLE, IS_VISIBLE, IS_MAIN_PAGE_COL, DISPLAY_NAME)
SELECT 'trans_ts', 1, 1, 1, 'Time' FROM DUAL
WHERE NOT EXISTS (SELECT 1 FROM TCTA_UI_COLUMN WHERE COL_NAME = 'trans_ts');

INSERT INTO TCTA_UI_COLUMN (COL_NAME, IS_SEARCHABLE, IS_VISIBLE, IS_MAIN_PAGE_COL, DISPLAY_NAME)
SELECT 'trans_desp', 0, 0, 0, 'Description' FROM DUAL
WHERE NOT EXISTS (SELECT 1 FROM TCTA_UI_COLUMN WHERE COL_NAME = 'trans_desp');

INSERT INTO TCTA_UI_COLUMN (COL_NAME, IS_SEARCHABLE, IS_VISIBLE, IS_MAIN_PAGE_COL, DISPLAY_NAME)
SELECT 'extra_props', 0, 0, 0, 'Extra Information' FROM DUAL
WHERE NOT EXISTS (SELECT 1 FROM TCTA_UI_COLUMN WHERE COL_NAME = 'extra_props');

---------------------------------------------------------------------------
-- Seed data — TCTA_KEY_STORE (blockchain credentials from 2-up.sql)
-- PG stored these as BYTEA — the Go driver inserts the raw bytes of the
-- base64 string itself (not decoded).  For Oracle BLOB we store the same
-- bytes using UTL_RAW.CAST_TO_RAW() which maps each ASCII char to one byte.
-- PL/SQL blocks are required because the literals exceed 4000 chars.
---------------------------------------------------------------------------
DECLARE
    v_count   NUMBER;
    v_content BLOB;
BEGIN
    SELECT COUNT(*) INTO v_count FROM TCTA_KEY_STORE WHERE CRED_ID = 'tcta.blockchain.client.key.prod';
    IF v_count = 0 THEN
        v_content := TO_BLOB(UTL_RAW.CAST_TO_RAW(
            'OTYgpLTJx6+6QVG8QYTo4eGx6790vwzcYTXKswVmsgCz4K3qtaMz/A5jHW/ARHaO' ||
            'OGsyOC18RPgx+JrCrAWxujo82kn4PVdj916LSH5YFbCXIzuJS3qQyK8DFY/aIqp' ||
            'AqWW80h1CpYzjWgRng0N9YbLIkE7hU0isrRIW/AbTd+RcvXExipAip1lHSRgQ9e/' ||
            'TCpsFLiCkG66l14oAGmqyW/8PnVIbbxMEtnr+rzn0L4owg/BhaiEV1MUzal4hug7' ||
            '7EW3tfoj8BTwEmlahXDtp7xkGo9XcT1AYBNRcNO5k7yvYHDsdORyHZxKLUSH2XBN' ||
            'GdBGl5C8wj7f3VuhuZbFkvMqwkmqoa3U9baRH8JhOiz4m7CGxO2ajgqeZxNpCSEP' ||
            'lDzM/7ntNJsF/B/pBGDMOlx2zhKHsLAVpmNCgh97x6ztlW2zfcKNlRfxqoE1azew' ||
            'FOpJSf4UcqFjidZrWf9beP83hnkDqjtMuZV8j2HIN6Tty1fT5SIiBQ8teefCmwoj' ||
            '0jRJHHe5O/A6S85bETW57chq4xIUGmQZVtV+ZcH+jjFfb6LJ+vWENPCjLi36H97' ||
            'JvXMhRAOU5GHR+0t7T/AId1IUNY7AbsZXJgifM0MjaIKHngpImSVXSsXE+i/co72' ||
            'Uh15wM9hCoOwEJFWI0bH4+Nckm7LI2d+2Uupmo/mWl8edzm4Sn1LBrAuKavj3jC' ||
            '8yDT+QVpwq1x9J/4Jz1nBfa8AvDi0a2oNq2guF8oHwjXijvNvUEeBRGdIXYCIm/' ||
            'h33zik3eTIXoMuTiPc9ncCzLpeHZyoHGoFaN0HJmpnnXeaKyZEnn4oUerTTVZOwm' ||
            'OYchm0rtd8xtOJrgrHaNjBemQ5073ZAFsnDUFfZWfy9HyXnB0wJu3gmGlyURewPN' ||
            '1L1JGvfPNvwi4CpvkboPEzbggyMxuIzDyaSoBAVmDkd8hXm5nIR2RFTa1yjoGzh0' ||
            'SlnH8tO0ZuQvfR27X1n4a3ls1FyvupllU8my8z1746HgU/a9gIqv8rh/2zNb0azA' ||
            'zqcnUt3hcWJSpknPFT24h485jVvWPayoD//vXielJfI82T3bUHnXOlIXHqPLxrtIR' ||
            'KCOe1ec5AE3ijEzbhQqBcqFaL0r5SAKPTuanKkMuuXGeoPI5T4RAO7jT+yqSHZ2g' ||
            'iRZfECuZFc0W7O8SV8TcG50ug6CXBQPl2FJ/ZsWrbE11H9KcFZG0/iXTEjCnopB6' ||
            'DlFYQ9HJN/qYBCdOuDWO4TwTSBoZm+mNpbFWGKyrcyFdIUqopMFJYWOpJrLZfJY6' ||
            '8nGJEqOtjqd3mpd/6p0zTcntz49lC7wuyxtVreJ2Q8YjZtXnVdszFqGeSsQy8L/8' ||
            'CvKYYq5FdrxXIMH/qx6VRyKwRhw9n956dNa6ny9jGmUSiEupc3ll21F28FU+I5GDg' ||
            'iU0+v+4F3iVoPnPnCMR8ykBJRk86gL/2Rf91O/5l/rpfPkuguU1zT1MnjLM7ng5n' ||
            'PwZ9Oe3uKgH0IBf42lX9KDGlTNqmP4R2yPImNuByuQ8XdWmMH1mA/HnWUxJzMEkO' ||
            'LSHXxtfLPi2EJ8uJZWS3VJEavLyWEx8ffUsr4d8/xVnqEVDbIcCFInVidTDEeoxZ' ||
            'amunEaEIgTBpuCN/aU209h65X5tMdgpt1tv0wJ+cRzegPAuFy2DtpM9K/oa5P1AO' ||
            'ha59/UDEubdIFs+nXVFoW9ZjiTfWLAZvtv7ukcAM/z4KCTcp2Gd89p5ve32bphd5' ||
            '7Iz8sylN+wZdKvOFEzdhsXTSOvzHR4jsz8BZjpn7clJVDHINhWmQPlOi5RMHupBG' ||
            '/zgTIVVmwiesgmxFcuAAb/Lr623fGzwrqw0t/WQih5xExNqSosHRsal2Cevu9QhVq' ||
            'RTGVBUYjTN+7e/1yotGLFQTSdevo4TE8GF/pwcy+Il/b3mM+F+Hu+6g+MB4+MiRt' ||
            'cJZA3F6mOm/vr9iveXet8sMztKoiivDVSNN0gp6D49MaPg1mfaQkHfbYyksM42XW' ||
            'rzHLohNivy3PU5TcYAr6qdPnu3DtYbtKwWJ/zt6D1XippkoWjGaPqwg7d+NPKesI0' ||
            'i4vxbNLbOlq8ZcIFEd/EmbZG+OxosKNoMWuMc8pNfr7csrRbRziDuJSyfNygm3N4' ||
            '565nnL0hWhTeTKtOxgGMEYHJ8ehUcAUAQ0Lm+H5oo0xwvJzI2NsXiJYUt3XIejHF' ||
            'U05MKU+61Qzi6GEaRUfHTfcqq3zhqrSm/F580A3dPraVQnr1iUtX8ws5reyJqRSx7' ||
            'yRS+OOGRh87UK96jvin9eUpeZopiQfFmDU2jlzOcShQqN+al27v/NXCijaOOyLdgg' ||
            '/ynSQTKxBGMIVhvjKnt2rYxuDX4N1VyJxlr5G9dv3/QR5i6WwA2Vkj+/mG13WcK2' ||
            'lX3+kzu4OoYLOTqonj85XYGQ31fXmATlKDaOE83jDm+oHyBKwX/CIH007VJx5GMa' ||
            '8ykDLCou0LtIyNX2MTUlJRxn2gTS0CaH+Rfsb9PAKcccaBY74Z6jGFKbW7R0LsVf' ||
            'WCjt7GM7aulScg4A8e67CEMNKxk+3grrC2/qHC3Uay/iDj/nOQqol07kT4YXd9Ck3' ||
            'sSHTYrYcJ2DJu5ks4gkkiIV47t+8Wk8Q3p7QcmtC1PZsz/i6xMszQg0KFbJO+QHl' ||
            'tU2ZnSfSC1flNRoHov7EFYemqaOcZRidF+IfpfrQigo0FEa9aZXE5LJjXXvk+vgBq' ||
            '/gEwNJlwaEiB0AjBM/dSM1W03o+ucU0EJW4wu5yADY7h2ZZn+euxY+nRQcZ+I5wE' ||
            'qIzNKfX9U4DINT6bqiyYSO+FQCAIGivdS8k3vNO0tqEwFoV45fx75pYei76UyzeNK' ||
            'MYz+U9NsYekFRNDKtwJvx52LzScE2Xhf5anN9DqnRmYSyx8Aac0+W9psFyQSDr5r' ||
            'wCmLZ32WlYubotmZTDdaaVi1tNEcpMwydKa08t0ucaQGKYSYWkHJNtRSWbtKUPRy' ||
            'vasU8iWZaSVCP+yeyw08/M2Q5dqZYbeFoZ9IK3GpsH/UjftP0b7EnogkQbM94cJqX' ||
            'w4DcDxQd9n7GJfM8f1zOMeWuRkKtVQzSNAD/T1vX/ml0BuJicjETnoFih+nfsk5d' ||
            'a6N7+quplQ5cIZtGXw0X30NMCe9xEIJOgbI2huZfXu8dfIQt2drOiM59Dp1xrj6fw' ||
            'aakvTva/LgYgtO2fvra8ljj0+YbRjbNXVIfQ3cEC6KdKKSRr/Nm+OHRctUiFcrBoD' ||
            '03XXL2zEp4U+VJrP8AyJkc86FNcUA0wpSn7bSI11daWMDM2E2S+67uoz3oiTgDzV3' ||
            'ULj6tfC+uUWX4rmfaZO+Q2FVTFY5SfDyt4P5Vg5wfOUvXlWSHbfLrAbhMhnFxrCM' ||
            '06MfhVCE0BZliykCtsaMrgTw88ELruOK7q0o1v3gGs+o7ZgRbkSHabUmRvS5iltkA' ||
            '2bOwbdY4Y1z75rupbhLA85AgFAfJ9NvXzelKS5w53tiSlgWk02nERII7ld5vTE5jDs' ||
            'kftEJ1ydyg0EQ+f/njVyXq3m+LPokt++Y1SlxPbQYjrJ3uXTxpvL2TLmBv2Fgo62' ||
            '/C/1e7KhkTIFLMlxEd+tDhBTKXL/LXd6gd47ZWc+URNjs/SXqmBrawbw5wfOYXWzo' ||
            'NvpwVjIPsZrG6J5bwZDAg5vyjaxdZrntK+Eo53uWDpT+GAE0fHpVgM8Jte1/NIoRq' ||
            'nSckjVs6Wr63FMNCyqI1jfiKbNjKlRSWFwaMErTxqow57ocbc5z91CGyVXlJ1FWM8' ||
            '4CI6E2OmujCFvu1wHRPpcHTKpdPVbvphQABX3s96vJ1OmHOf1ytoalNMd3vg8pkuw' ||
            'roYMXFgJoubTktarxjxSEACpSSnZgxx0iqPLEsNFvRChWj17pSydGwJUe7+Xyir36' ||
            'H9XZa1ncYqz7U7IkL9w2xBC2lj1op5/zODoouWp3cTSAyv5TeNx34giFkBi5RLltF' ||
            '71Ygtx3RwWi3dylii32PQCgLz6+5eB8dOLr9AldvhVrb8iwaXc5qUWesWzsO+/A0H' ||
            'P+aIDOGB1WdtCbCdZtFIBTOo='
        ));
        INSERT INTO TCTA_KEY_STORE (CRED_ID, CRED_PW, CRED_CONTENT)
        VALUES ('tcta.blockchain.client.key.prod', 'X/JhxbIWpeWO0f3XIIv+HQ==', v_content);
    END IF;
END;
/

DECLARE
    v_count   NUMBER;
    v_content BLOB;
BEGIN
    SELECT COUNT(*) INTO v_count FROM TCTA_KEY_STORE WHERE CRED_ID = 'tcta.blockchain.server.cert.prod';
    IF v_count = 0 THEN
        v_content := TO_BLOB(UTL_RAW.CAST_TO_RAW(
            '3457/4ezryIoIuIWmbsV+o4Bf45fzMOIzlF01zJv6Pi4rTl05h0zfc+l/TIzMZ4c' ||
            'ttrpRoATm7uYH4ibhb0SrYiLW3J6nFTYUo8XmVjZFZOAECemg1TR/dbKl9ZnP7vt' ||
            'FNsI2g22BxydvKAhA1L9GgxGESODMB/+dBnOSiw+zwZxvF9PF093i/KmtsNZk47J' ||
            'WbGP11Ok4hBLSgKvdP3woCgzIFmOgb5XKPpYGsRMJG+vyqzqNHTJ7p/kY5iXmPWL' ||
            'Un2njk2hPkXyt3x/EX5eKhliS+8hl91+xgFxwKUV6Fdzlp3XIOtKVUNib/m7h/w6' ||
            'UO5LGc7CbGSAWw7IVZ053HVhsWBsebryuM9hLhFP8Gk0R50uunNYEWCRbsScyHp9' ||
            'uwpNehDkQgShyxvJSb18iGAVX7oPnvpwNE/7QTwkzcOhFaL+yCjXMu00miqenKKi' ||
            'XY5Ky4slaQbSlQihSlgoQyfHqWrFVjPp42bgtlzXRzERVxNGt1/9M/LzX3bg21TJ' ||
            '2lbGkTVGHXvOT9was+vM30SPlwZgOD2nfTz6EX03Fc5dp6jVOAYNPKDk/qw9F/GU' ||
            '/qBnXBXSbB3pIgsDgJUjRcz4A52QsqiSfECAxZthQ0KhGuMt1QUONj4pPzsP6KvU' ||
            'xrJc13shNq3cb+5GieXlLcpQx61pGhiFohiNK0NGh9HvGouEgV+ol5knYxvRZsigG' ||
            '+lEmc4mNtRdyixM2ft4BolLAASswbidMbJryV+qLVs2/fx22oa/Wj5VqSx4KyyaicmaO4nPwOxtN1CKEljsbe0SP3oLc3OvifUUzo3MT2os4/27GpjYLLeNTVr/ER76DsVFDSX4A9q/cbaGJu3iE6q48WsXTk4DQ5daLimhLyoM9CyCAhQGzZIVOSMh9drkUqU+F4I39w++MfrfuTuZlbOfrL5PAYVxDmi3V292ochHbjzuh1wsZY8QXBvTQa5UfjMTRpBSZSC+0Bu0aER9T2nF/4mS4WuuJlYXw/IdmyTbogSljdmUbnIOFXK+1OsoSN0QG0f/6Wg2864bdh21Pno6WCrubEcNKwxFWiE8lMlj8XS0aPMVtkQSKkzls5x8HUuIo68H+U+07aFfe+HH+rcbPnVB0xaKxnfL6fFOioZnJVAvX5kOj08pophUqf4s5Cf+nt88dqU7nxzFFYRoOB8n2KZOwAXnkYDdbkqdnFL1W3SFYUsPLtTgLUJfChnUN0atC+bfLR+mATY5GkHlkzVB+d+JSH08FySEwAKDmykBiyE06zkJXfwgJqmam3St7nY1mJLWDwXwl5dvA6y/7NtysGb5diRnUxmzcAUClTTpvw3eC0YJYalAQc2MTedlmUcG9j5oXdkws0LrH+4bfRbVCWT+z2blwJtBIoMMyxJmiLoLlhMeMveyNbO8DhRGWPZicyg0Pw60ZAhPgqQ2p6m5JhSJO9H0JTbWMlVXRVPtiP0UimattpZ1DxE7yrYYPr7kUdhf6o9y2/eS8b9IyWARi5z+oo4VLyFwqM/hnHNq1hV03k/ULXKyFkwH9MYWRnm3I8iWybs5C9mGEbGoBD17+S6euhyRZgizgwnKm6nkDVwn4kNKkLkIGV58XFaDwbsa1HDobwUt+ouRgDalkHYds9dAcKI7/ydj3thE66Y3Kl+QOk/f9BpFMwO4FJmM5xexGfNK5JT7vcTL6nIBK1m7nBGu1NFwZ2s0maWItzOyfxLCfQOfW4L9CV55xSZxY5hoDHXY7bGvieq9GD8eJZ8AVFylTa/ajB+um/wg4JhSd1cqZEIPOvnchR2OSbcgiK9F+lr5d3+1wejXF0kPwD6A17kMi++oB06XL4pB98AIoqxji2yMcWwAZaWcwxwEjsYknsuFGI9+ks+237H7JQoeB0NyCLR7ytOqHj/yY0YtZ+Q3bTN5h9444HRuJD6WvUMJMqg/WDXrzi25yLbd7aKNmBgTMylbi/e/m70i5720ZU9bVqwIXdJPQsbyBvAxtJqNF/BtrT3yiwTZ1GLc6Ec/TlBJdgKjxxQZCASKr0E='
        ));
        INSERT INTO TCTA_KEY_STORE (CRED_ID, CRED_PW, CRED_CONTENT)
        VALUES ('tcta.blockchain.server.cert.prod', NULL, v_content);
    END IF;
END;
/

DECLARE
    v_count   NUMBER;
    v_content BLOB;
BEGIN
    SELECT COUNT(*) INTO v_count FROM TCTA_KEY_STORE WHERE CRED_ID = 'tcta.blockchain.client.key.stage';
    IF v_count = 0 THEN
        v_content := TO_BLOB(UTL_RAW.CAST_TO_RAW(
            'pMYSqWFFdLYFKcedH2FZWUf1S34xPoTlPggApgtMHLQEE6uduo7x6cqXPj18ZzOV' ||
            '2NpoFaihm0QYz7xKbB0pdA8rsypuZGQy41qjJbXwm04xThZPID7jT5BNmDvjRgE5' ||
            'k0jLzSnZ0FYJ5pvCG2ShgMgvsnrMrFoYvD8tt2zSEx7/obm2r/jZVi7Nb3u+kJGh' ||
            'eLrH3FTW1f06Vm19v+ZFHePdYvNdVpIn5M4gC0LjFLrqUezFG7U9O7gwHb2/aKLl' ||
            'xoRXqM/gqC/2X7GSdLABM8xYcWMYEQF7/Kyw3oMHwra7ULk0L5nX6yUDo0AK/hvJ' ||
            'zCIJqNAcKQuETW4dfThPd6XAukhaWClSbifvN7wt9nwsTsWjckxEJNJoGsiCs4La7' ||
            'VP0JBihYHXzyqUyr1jCOgmcY+C4R8Q9kBcCgbzCf6TGaUB4ZrMvxjFUfKCfRltFE' ||
            'SJpzu2kIT3U8zeBrWu49AnLaAjSjWDj7doTs6gc8ZJpxFLtBI25clqtIM0PGwxuiD' ||
            'N/F/afMlsfRv99hSCWqryedWmdfy0M49g5qmVh0zrVFzl3iJa3hXZsKrNvPwyRIL+' ||
            'nd6MU2Gzj+GkbxIkASnKpv+Hl8ys91lmMwpfWzrjw2QWQI7a4Mf6g4CK/TM4UHDn' ||
            'ycXcXMBTTt4cuWD+CpQyW9OsgElEK3a8qd8vmIcbvxVBupe4aQOvCWTKf6DGpomz/' ||
            'DZHWx/qkOJYMVOgBcgEv118E27zz01eyQUtAG37JujgTjyZbt/DUjXTRRoU4+qFKe' ||
            'wHO7iM+CpZyo6DcDxjylW70FvHgdUp9Aw+Cn1iUPs8kDMgQo9i44vqgnUcVxTxaI2' ||
            '2w40koSlCdPS9DTt5IYtyVA2sVjtyWt1LQZiMAKXrc5QSWRslsO4cHvws91HbIVXR' ||
            'EDpb+x77wwVmFER8Nvs/FaeVuxOYqMHSoP3dW9EI1Xen9EA/8BNfhE+digEOb5vE/' ||
            '5uPdyBDQoBD4zqkHItoYCm4ME1c9UzQxT7OcGYzl9lGLuBpz2Ii6okZPzKpCThtyG' ||
            '3OL9lX/jAj1KlQ6IDxb71UYD5lzDB68K4ShHy9sYiMa1Qc3XW8Sv1PNdjl3s0MGiC' ||
            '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'
        ));
        INSERT INTO TCTA_KEY_STORE (CRED_ID, CRED_PW, CRED_CONTENT)
        VALUES ('tcta.blockchain.client.key.stage', 'X/JhxbIWpeWO0f3XIIv+HQ==', v_content);
    END IF;
END;
/

DECLARE
    v_count   NUMBER;
    v_content BLOB;
BEGIN
    SELECT COUNT(*) INTO v_count FROM TCTA_KEY_STORE WHERE CRED_ID = 'tcta.blockchain.server.cert.stage';
    IF v_count = 0 THEN
        v_content := TO_BLOB(UTL_RAW.CAST_TO_RAW(
            'I5OFIK7U24IKjjyIrdQTlmNcjwmDc9q23DgrSEN1Bh92mAnQpELycGt4Df/HFW6u' ||
            'drVP+evd03dovbDdamdttWxS/c1uCVElMucC9N9OBX9W5qQKZpwQVtQh+e7MofDO' ||
            'NbWeK6PlZL9GJHdtP2KzyMFBs1ToOvRDPVod3IyfOyx//mBA2H0IsF0xHFLfAEHVE' ||
            'dc+y8jNLVuCIfGovOOSdV/y/rR/VDTdcpX2NCdDJJtcGPLy5kBRuJzwkHwx54WyL' ||
            '0g5myuGdqQmbIgzLu/ZGk/JaRfgT222pcwbkUiWgUQTxdXjSgiPDO57EPO6E5/0VA' ||
            'dJD6jWqKiIxWNoDghOGq4ARfS/D3j6avnYJ4xvpuea+mB67BnM7no1ZgnjY4K4rTzk' ||
            'n1Ph9FH+H2LzM9gPXROY+xiT/Kynjy2T6tfuoYFBY5heFrE/aR5CGpPAreNoR79pq' ||
            'fQB3GnGE80aQA/kd/KRSkbkIxYESicaOUnmS45kZhWQncdgJBSeb6zTmJnGrO2Wn8' ||
            'kVmwLeJUO4ONxvMxCby6dLJ/+o8uSZwJa0+riI4i6mWUM853kneQQVLC9+DBxWw5E' ||
            '3DMSILjKpuyP1WDmECcBbB2W5SkamU1a58SH4V56qEzj1cG7hVull+RUBpdN5n8xQ' ||
            'c5NYioyGonXUoDYOGp7fDwJ7eNRyZOWYm/662GW/p6pwgNljXnuYJ2e4KJXbbofOjS' ||
            'sNGgrFyj/7CyclLjaJYY7yGxkh5bZW0ASCQICXuwqTp6I58DZ68cuv/x/fE/3xya6s' ||
            'CZQKnINca7NJSdv8Z7cDQIgJJ55QXSfL9rrYLD9X33qY5XFWlFYJESFjNuGNT9sXv' ||
            'XDkxOhs8As1Yx898WylkS4ijEbT/xjpRLDeO3JlyoABnpTejZwmy82KPbiOMyYkcqW' ||
            '+YWf0pBGu81GAaED53cnymj49owGTKfNrXvRFT+9siwp/BOxVynqvCjRZfbRQZD6wK' ||
            'mk2pQFlzR/xC3M1hhFLdrBOjOwfOoT7O7odnp77hJS8T2Gx2vTkWMRngrpOyA+o5V' ||
            'uzVO13C15fn50R61euHizv4plw8ucW2Hs6mVqPke2AZMSCzjvprzBN51+6Say0MgNP' ||
            'LTI4HKdhMbwXVZfOwDbBPSQPQ0W10sJw+D3IN0LFq9MGKhzEga9DI2gnjezdSgsFlY' ||
            'cXu9Rj+mZeySVb5GBeSI2hSINIPaSJu8ovHfivyr3YHWmwmIqdFGELjAtZcWWqxFFD' ||
            'EGNKk4l+MJZEtucXiOi7UCp72djh2nrOVj/aNFuQ9dYzTUULe6OQBlleIbUTePLsZ' ||
            'I8KJzGnsc5iLqIvBAjJWY2AB2cw6lMa+bbxEhLT0aBCzTNKHF9qsB9PDcNx/wcZrm' ||
            '65CYDRx1uC4RdiU9tko9hn3lREAUsPD0BiQegGBHgIW5yDyhLqKs+JA9zXk8Y7QSzG' ||
            '1FWvomciaOQ8RiijbZukV1Gswe0OxkhkpAGU5HamcUsVjjTcGjbRXwehFi7lTdlFH0' ||
            '7ZAd84As/q7+gEg5ksD0truVDlY88y/GbR5AtTJQtSE7XQiDht4q+oGaaoMc8EgFUl' ||
            'JTxppht6l4C2oUvmjgl6PWRPD7SIoPU8WvRUri0zxcFB4c4qrYxdolQxYHGfl/Pb9E' ||
            'S59gMlNSGoHjpbrYaeIDO67PKYbciM7D4PdolisgJHDF+AsC6ed/t9Q/2h4wgmPCcKm' ||
            'jeJuJ6/a0+53g0Mp0h+7MUzLxePbHGu3lk4GR6gEFkAct9oEoRQNFBBDM0w5ylQOm5' ||
            'kwB7nvne9d9INna9YR+RJzdap+ilDjGTrBnpvYa2BXXeMqZCUwX+s7JSamR/MXMfA1' ||
            'CWEnoQ5rmBgwBdA3/xt97l7EVLFOQazI3r9GhXfpaXuiIYMg1utsqtzol4/gbUP1pL' ||
            'zoVf+rLiTxeX6MvYn9chiIrMeftuSnhvf3x3YHGOejpLBEAtzTOuY/Lrw0dGiBawmS' ||
            'LQl0owwyE/701LandOKgB8HDU0er1g0In0rIR6zmu6eBRzk7HgS0OPOI4W8fEM='
        ));
        INSERT INTO TCTA_KEY_STORE (CRED_ID, CRED_PW, CRED_CONTENT)
        VALUES ('tcta.blockchain.server.cert.stage', NULL, v_content);
    END IF;
END;
/

---------------------------------------------------------------------------
-- Seed data — demo subscription states and statuses
---------------------------------------------------------------------------
INSERT INTO TCTA_STATE (STATE_NAME, STATE_DESP, TSC_SUB_ID)
SELECT 'PO RECEIPT', 'Purchase Order received', '01CJSXXD5892QYJVR4R91384TF' FROM DUAL
WHERE NOT EXISTS (SELECT 1 FROM TCTA_STATE WHERE STATE_NAME = 'PO RECEIPT' AND TSC_SUB_ID = '01CJSXXD5892QYJVR4R91384TF');

INSERT INTO TCTA_STATE (STATE_NAME, STATE_DESP, TSC_SUB_ID)
SELECT 'CREDIT CHECK', 'Credit Check is performed', '01CJSXXD5892QYJVR4R91384TF' FROM DUAL
WHERE NOT EXISTS (SELECT 1 FROM TCTA_STATE WHERE STATE_NAME = 'CREDIT CHECK' AND TSC_SUB_ID = '01CJSXXD5892QYJVR4R91384TF');

INSERT INTO TCTA_STATE (STATE_NAME, STATE_DESP, TSC_SUB_ID)
SELECT 'ORDER CREATION', 'Credit Check is passed, wholesale order is placed', '01CJSXXD5892QYJVR4R91384TF' FROM DUAL
WHERE NOT EXISTS (SELECT 1 FROM TCTA_STATE WHERE STATE_NAME = 'ORDER CREATION' AND TSC_SUB_ID = '01CJSXXD5892QYJVR4R91384TF');

INSERT INTO TCTA_STATE (STATE_NAME, STATE_DESP, TSC_SUB_ID)
SELECT 'INVENTORY CHECK', 'Inventory check for the placed order', '01CJSXXD5892QYJVR4R91384TF' FROM DUAL
WHERE NOT EXISTS (SELECT 1 FROM TCTA_STATE WHERE STATE_NAME = 'INVENTORY CHECK' AND TSC_SUB_ID = '01CJSXXD5892QYJVR4R91384TF');

INSERT INTO TCTA_STATE (STATE_NAME, STATE_DESP, TSC_SUB_ID)
SELECT 'DO CREATION', 'Delivery Orders are created', '01CJSXXD5892QYJVR4R91384TF' FROM DUAL
WHERE NOT EXISTS (SELECT 1 FROM TCTA_STATE WHERE STATE_NAME = 'DO CREATION' AND TSC_SUB_ID = '01CJSXXD5892QYJVR4R91384TF');

INSERT INTO TCTA_STATE (STATE_NAME, STATE_DESP, TSC_SUB_ID)
SELECT 'SHIPMENT CREATION', 'Shipments are created', '01CJSXXD5892QYJVR4R91384TF' FROM DUAL
WHERE NOT EXISTS (SELECT 1 FROM TCTA_STATE WHERE STATE_NAME = 'SHIPMENT CREATION' AND TSC_SUB_ID = '01CJSXXD5892QYJVR4R91384TF');

INSERT INTO TCTA_STATE (STATE_NAME, STATE_DESP, TSC_SUB_ID)
SELECT 'DELIVERY', 'Shipments are complete', '01CJSXXD5892QYJVR4R91384TF' FROM DUAL
WHERE NOT EXISTS (SELECT 1 FROM TCTA_STATE WHERE STATE_NAME = 'DELIVERY' AND TSC_SUB_ID = '01CJSXXD5892QYJVR4R91384TF');

INSERT INTO TCTA_STATUS (STATUS_NAME, STATUS_DESP, TSC_SUB_ID)
SELECT 'CREATED', 'PO received', '01CJSXXD5892QYJVR4R91384TF' FROM DUAL
WHERE NOT EXISTS (SELECT 1 FROM TCTA_STATUS WHERE STATUS_NAME = 'CREATED' AND TSC_SUB_ID = '01CJSXXD5892QYJVR4R91384TF');

INSERT INTO TCTA_STATUS (STATUS_NAME, STATUS_DESP, TSC_SUB_ID)
SELECT 'OPENED', 'OPENED', '01CJSXXD5892QYJVR4R91384TF' FROM DUAL
WHERE NOT EXISTS (SELECT 1 FROM TCTA_STATUS WHERE STATUS_NAME = 'OPENED' AND TSC_SUB_ID = '01CJSXXD5892QYJVR4R91384TF');

INSERT INTO TCTA_STATUS (STATUS_NAME, STATUS_DESP, TSC_SUB_ID)
SELECT 'IN PROGRESS', 'processing', '01CJSXXD5892QYJVR4R91384TF' FROM DUAL
WHERE NOT EXISTS (SELECT 1 FROM TCTA_STATUS WHERE STATUS_NAME = 'IN PROGRESS' AND TSC_SUB_ID = '01CJSXXD5892QYJVR4R91384TF');

INSERT INTO TCTA_STATUS (STATUS_NAME, STATUS_DESP, TSC_SUB_ID)
SELECT 'SUCCESS', 'Transaction successfully Completed', '01CJSXXD5892QYJVR4R91384TF' FROM DUAL
WHERE NOT EXISTS (SELECT 1 FROM TCTA_STATUS WHERE STATUS_NAME = 'SUCCESS' AND TSC_SUB_ID = '01CJSXXD5892QYJVR4R91384TF');

INSERT INTO TCTA_STATUS (STATUS_NAME, STATUS_DESP, TSC_SUB_ID)
SELECT 'COMPLETED', 'Transaction Completed', '01CJSXXD5892QYJVR4R91384TF' FROM DUAL
WHERE NOT EXISTS (SELECT 1 FROM TCTA_STATUS WHERE STATUS_NAME = 'COMPLETED' AND TSC_SUB_ID = '01CJSXXD5892QYJVR4R91384TF');

INSERT INTO TCTA_STATUS (STATUS_NAME, STATUS_DESP, TSC_SUB_ID)
SELECT 'FAILED', 'Transaction Rejected', '01CJSXXD5892QYJVR4R91384TF' FROM DUAL
WHERE NOT EXISTS (SELECT 1 FROM TCTA_STATUS WHERE STATUS_NAME = 'FAILED' AND TSC_SUB_ID = '01CJSXXD5892QYJVR4R91384TF');

INSERT INTO TCTA_STATUS (STATUS_NAME, STATUS_DESP, TSC_SUB_ID)
SELECT 'PARTIALLY COMPLETE', 'Portion of the task is complete', '01CJSXXD5892QYJVR4R91384TF' FROM DUAL
WHERE NOT EXISTS (SELECT 1 FROM TCTA_STATUS WHERE STATUS_NAME = 'PARTIALLY COMPLETE' AND TSC_SUB_ID = '01CJSXXD5892QYJVR4R91384TF');

INSERT INTO TCTA_STATUS (STATUS_NAME, STATUS_DESP, TSC_SUB_ID)
SELECT 'PENDING', 'Transaction waiting on previous state to complete successfully', '01CJSXXD5892QYJVR4R91384TF' FROM DUAL
WHERE NOT EXISTS (SELECT 1 FROM TCTA_STATUS WHERE STATUS_NAME = 'PENDING' AND TSC_SUB_ID = '01CJSXXD5892QYJVR4R91384TF');

---------------------------------------------------------------------------
-- Stamp schema version
---------------------------------------------------------------------------
MERGE INTO SCHEMA_VERSION T
USING DUAL ON (T.VERSION = 7)
WHEN NOT MATCHED THEN INSERT (VERSION) VALUES (7);

COMMIT;
