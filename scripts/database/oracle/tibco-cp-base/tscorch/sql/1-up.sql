-- Copyright (c) 2023-2026. Cloud Software Group, Inc.
-- This file is subject to the license terms contained
-- in the license file that is distributed with this file.

----------------------------------------------------
-- Database (tscorchdb) schema based on tsc 2.51.0
----------------------------------------------------

--
-- Name: TENANT_SUBSCRIPTION_LOCKS
-- IF NOT EXISTS not available in Oracle 19c (added in 23c); use PL/SQL guard.
--

BEGIN
  EXECUTE IMMEDIATE q'[
CREATE TABLE TENANT_SUBSCRIPTION_LOCKS (
    SUBSCRIPTION_ID VARCHAR2(255) NOT NULL,
    TENANT_ID       VARCHAR2(255) NOT NULL,
    REGION          VARCHAR2(255) NOT NULL,
    CONSTRAINT TENANT_SUBSCRIPTION_LOCKS_PKEY PRIMARY KEY (SUBSCRIPTION_ID, TENANT_ID, REGION)
)]';
EXCEPTION WHEN OTHERS THEN IF SQLCODE != -955 THEN RAISE; END IF;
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

---------------------------------------------------------------------------
-- Oracle notification infrastructure
--
-- Replaces PostgreSQL pg_notify. Triggers insert a JSON payload into
-- ORCH_ORACLE_NOTIFICATIONS; the oracleDBNotifier polls that table every 5 s.
--
-- PAYLOAD uses CLOB + IS JSON check constraint: the native JSON column type
-- was introduced in Oracle 21c and is not available in 19c.
---------------------------------------------------------------------------

BEGIN
  EXECUTE IMMEDIATE q'[
CREATE TABLE ORCH_ORACLE_NOTIFICATIONS (
    ID         NUMBER GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    CHANNEL    VARCHAR2(255 CHAR)  NOT NULL,
    PAYLOAD    CLOB                CONSTRAINT ORCH_ORACLE_NOTIF_PAYLOAD_JSON CHECK (PAYLOAD IS JSON),
    CREATED_AT TIMESTAMP(6)        DEFAULT SYS_EXTRACT_UTC(SYSTIMESTAMP) NOT NULL
)]';
EXCEPTION WHEN OTHERS THEN IF SQLCODE != -955 THEN RAISE; END IF;
END;
/

BEGIN
  EXECUTE IMMEDIATE q'[CREATE INDEX IDX_ORCH_ORACLE_NOTIF_CHAN_ID ON ORCH_ORACLE_NOTIFICATIONS (CHANNEL, ID)]';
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
USING DUAL ON (T.VERSION = 1)
WHEN NOT MATCHED THEN INSERT (VERSION) VALUES (1);
COMMIT;
