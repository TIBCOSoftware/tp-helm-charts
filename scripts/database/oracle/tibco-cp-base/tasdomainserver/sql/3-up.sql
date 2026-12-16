-- Copyright (c) 2023-2026. Cloud Software Group, Inc.
-- This file is subject to the license terms contained
-- in the license file that is distributed with this file.

-- Oracle 19c DDL — combined result of PostgreSQL 1-up.sql through 3-up.sql.
-- Represents the final schema state (last-write-wins across all migrations).
-- Run as the schema owner (e.g. CP1_TASDOMAINSERVERDB) against the PDB.
--
-- =========================================================================
-- TABLES CREATED (8 tables + SCHEMA_VERSION)
-- =========================================================================
--   SCHEMA_VERSION      — migration version stamp
--   TCTA_SUB            — subscription records (seats, capacity, status)
--   TCTA_TSC_USER       — TSC user accounts with role list
--   TCTA_USER           — links TSC users to subscriptions
--   TCTA_USER_HISTORY   — login/logout/terminate session history
--   TCTA_USER_QUOTA     — per-subscription transaction and storage limits
--   TCTA_ERROR_QUEUE    — error message queue per user
--   TCTA_ROLE           — named roles with JSON component-permission list (v2)
--   TCTA_COMPONENT      — component registry
--
-- =========================================================================
-- POSTGRESQL → ORACLE 19c CONVERSION CHANGES
-- =========================================================================
--
-- TYPE MAPPINGS:
--   VARCHAR(n)               → VARCHAR2(n CHAR)
--   TIMESTAMP                → TIMESTAMP  (Oracle supports natively; no tz info in source)
--   INTEGER DEFAULT n        → NUMBER(10,0) DEFAULT n
--   SERIAL PRIMARY KEY       → NUMBER GENERATED ALWAYS AS IDENTITY PRIMARY KEY
--   CURRENT_TIMESTAMP        → SYSTIMESTAMP
--
-- DDL CHANGES:
--   CREATE TABLE IF NOT EXISTS → PL/SQL block around EXECUTE IMMEDIATE that
--     swallows only ORA-00955 (compatible with Oracle 19c+). Not WHENEVER
--     SQLERROR CONTINUE: that would also hide a genuine failure and let the
--     version stamp certify a schema with a missing table. A re-run only ADDS
--     what is missing; it does not alter an existing table's definition.
--
-- SCHEMA CHANGES (migrations 1-3 collapsed):
--   TCTA_ROLE:      PK changed from ROLE_ID VARCHAR(255) to ROLE_NAME VARCHAR(128);
--                   COMPONENT_LIST expanded from VARCHAR(512) to VARCHAR(2048) (v2).
--   TCTA_USER_QUOTA: MAX_DAILY_TXN default changed from 500 to 1000 (v2).
--   TCTA_ROLE seed: USR role COMPONENT_LIST updated — ui.connectors changed from
--                   "NONE" to "RW" and ui.settings from "NONE" to "R" (v3). Final
--                   values are written inline below.
--
-- IDEMPOTENT INSERTS:
--   PostgreSQL: plain INSERT (no conflict guard in source)
--   Oracle:     INSERT ... SELECT ... FROM DUAL WHERE NOT EXISTS (...)
--               to allow safe re-runs.

SET DEFINE OFF

---------------------------------------------------------------------------
-- SCHEMA_VERSION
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
-- TCTA_SUB
---------------------------------------------------------------------------
BEGIN
  EXECUTE IMMEDIATE q'~
CREATE TABLE TCTA_SUB (
    TSC_SUB_ID   VARCHAR2(255 CHAR) NOT NULL,
    SUB_SEATS    VARCHAR2(255 CHAR) NOT NULL,
    SUB_CAPACITY VARCHAR2(255 CHAR) NOT NULL,
    STATUS       VARCHAR2(255 CHAR) DEFAULT NULL,
    CREATE_TS    TIMESTAMP          NOT NULL,
    UPDATE_TS    TIMESTAMP          NOT NULL,
    CONSTRAINT TCTA_SUB_PK PRIMARY KEY (TSC_SUB_ID)
)
~';
EXCEPTION WHEN OTHERS THEN IF SQLCODE != -955 THEN RAISE; END IF;
END;
/

---------------------------------------------------------------------------
-- TCTA_TSC_USER
---------------------------------------------------------------------------
BEGIN
  EXECUTE IMMEDIATE q'~
CREATE TABLE TCTA_TSC_USER (
    TSC_USER_ID VARCHAR2(255 CHAR) NOT NULL,
    FIRST_NAME  VARCHAR2(255 CHAR) DEFAULT NULL,
    LAST_NAME   VARCHAR2(255 CHAR) DEFAULT NULL,
    ROLE_LIST   VARCHAR2(255 CHAR) NOT NULL,
    EMAIL       VARCHAR2(255 CHAR) DEFAULT NULL,
    CREATE_TS   TIMESTAMP          NOT NULL,
    UPDATE_TS   TIMESTAMP          NOT NULL,
    CONSTRAINT TCTA_TSC_USER_PK PRIMARY KEY (TSC_USER_ID)
)
~';
EXCEPTION WHEN OTHERS THEN IF SQLCODE != -955 THEN RAISE; END IF;
END;
/

---------------------------------------------------------------------------
-- TCTA_USER
---------------------------------------------------------------------------
BEGIN
  EXECUTE IMMEDIATE q'~
CREATE TABLE TCTA_USER (
    USER_ID     VARCHAR2(255 CHAR) NOT NULL,
    TSC_SUB_ID  VARCHAR2(255 CHAR) NOT NULL,
    TSC_USER_ID VARCHAR2(255 CHAR) NOT NULL,
    SECRET_ID   VARCHAR2(255 CHAR) DEFAULT NULL,
    CONSTRAINT TCTA_USER_PK       PRIMARY KEY (USER_ID),
    CONSTRAINT FK_SUB_PLAN_ID     FOREIGN KEY (TSC_SUB_ID)  REFERENCES TCTA_SUB (TSC_SUB_ID),
    CONSTRAINT FK_TSC_USER_ID     FOREIGN KEY (TSC_USER_ID) REFERENCES TCTA_TSC_USER (TSC_USER_ID)
)
~';
EXCEPTION WHEN OTHERS THEN IF SQLCODE != -955 THEN RAISE; END IF;
END;
/

---------------------------------------------------------------------------
-- TCTA_USER_HISTORY
-- SERIAL PRIMARY KEY → NUMBER GENERATED ALWAYS AS IDENTITY
---------------------------------------------------------------------------
BEGIN
  EXECUTE IMMEDIATE q'~
CREATE TABLE TCTA_USER_HISTORY (
    ID           NUMBER GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    USER_ID      VARCHAR2(255 CHAR) NOT NULL,
    LOGIN_TS     TIMESTAMP          NOT NULL,
    LOGOUT_TS    TIMESTAMP          NOT NULL,
    TERMINATE_TS TIMESTAMP          NOT NULL
)
~';
EXCEPTION WHEN OTHERS THEN IF SQLCODE != -955 THEN RAISE; END IF;
END;
/

---------------------------------------------------------------------------
-- TCTA_USER_QUOTA
-- MAX_DAILY_TXN default 500 (v1) → 1000 (v2, final)
---------------------------------------------------------------------------
BEGIN
  EXECUTE IMMEDIATE q'~
CREATE TABLE TCTA_USER_QUOTA (
    TSC_SUB_ID    VARCHAR2(255 CHAR) NOT NULL,
    MAX_DAILY_TXN NUMBER(10,0)       DEFAULT 1000,
    MAX_STORAGE   NUMBER(10,0)       DEFAULT 5,
    CREATE_TS     TIMESTAMP          NOT NULL,
    UPDATE_TS     TIMESTAMP          NOT NULL,
    CONSTRAINT TCTA_USER_QUOTA_PK PRIMARY KEY (TSC_SUB_ID)
)
~';
EXCEPTION WHEN OTHERS THEN IF SQLCODE != -955 THEN RAISE; END IF;
END;
/

---------------------------------------------------------------------------
-- TCTA_ERROR_QUEUE
-- SERIAL PRIMARY KEY → NUMBER GENERATED ALWAYS AS IDENTITY
---------------------------------------------------------------------------
BEGIN
  EXECUTE IMMEDIATE q'~
CREATE TABLE TCTA_ERROR_QUEUE (
    ID            NUMBER GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    USER_ID       VARCHAR2(255 CHAR) NOT NULL,
    ERROR_MESSAGE VARCHAR2(512 CHAR) DEFAULT NULL,
    CREATE_TS     TIMESTAMP          NOT NULL,
    UPDATE_TS     TIMESTAMP          NOT NULL
)
~';
EXCEPTION WHEN OTHERS THEN IF SQLCODE != -955 THEN RAISE; END IF;
END;
/

---------------------------------------------------------------------------
-- TCTA_ROLE
-- v1 had PK on ROLE_ID VARCHAR(255); v2 dropped ROLE_ID, changed PK to
-- ROLE_NAME VARCHAR(128) and expanded COMPONENT_LIST to VARCHAR(2048).
-- Final state (v2+) has no ROLE_ID column.
---------------------------------------------------------------------------
BEGIN
  EXECUTE IMMEDIATE q'~
CREATE TABLE TCTA_ROLE (
    ROLE_NAME      VARCHAR2(128 CHAR)  NOT NULL,
    COMPONENT_LIST VARCHAR2(2048 CHAR) DEFAULT NULL,
    CREATE_TS      TIMESTAMP           NOT NULL,
    UPDATE_TS      TIMESTAMP           NOT NULL,
    CONSTRAINT TCTA_ROLE_PK PRIMARY KEY (ROLE_NAME)
)
~';
EXCEPTION WHEN OTHERS THEN IF SQLCODE != -955 THEN RAISE; END IF;
END;
/

---------------------------------------------------------------------------
-- TCTA_COMPONENT
---------------------------------------------------------------------------
BEGIN
  EXECUTE IMMEDIATE q'~
CREATE TABLE TCTA_COMPONENT (
    COMPONENT_ID   VARCHAR2(255 CHAR) NOT NULL,
    COMPONENT_NAME VARCHAR2(255 CHAR) DEFAULT NULL,
    CREATE_TS      TIMESTAMP          NOT NULL,
    UPDATE_TS      TIMESTAMP          NOT NULL,
    CONSTRAINT TCTA_COMPONENT_PK PRIMARY KEY (COMPONENT_ID)
)
~';
EXCEPTION WHEN OTHERS THEN IF SQLCODE != -955 THEN RAISE; END IF;
END;
/

---------------------------------------------------------------------------
-- Seed data — TCTA_ROLE
-- ADM: full RW on all components (from 2-up, unchanged in 3-up).
-- USR: ui.connectors NONE → RW and ui.settings NONE → R in 3-up; final values used here.
---------------------------------------------------------------------------
INSERT INTO TCTA_ROLE (ROLE_NAME, COMPONENT_LIST, CREATE_TS, UPDATE_TS)
SELECT 'ADM',
       '[{"component": "ui.home", "permission": "RW"},{"component": "ui.transactions", "permission": "RW"},{"component": "ui.connectors", "permission": "RW"},{"component": "ui.settings", "permission": "RW"}]',
       SYSTIMESTAMP, SYSTIMESTAMP
FROM DUAL
WHERE NOT EXISTS (SELECT 1 FROM TCTA_ROLE WHERE ROLE_NAME = 'ADM');

INSERT INTO TCTA_ROLE (ROLE_NAME, COMPONENT_LIST, CREATE_TS, UPDATE_TS)
SELECT 'USR',
       '[{"component": "ui.home", "permission": "RW"},{"component": "ui.transactions", "permission": "RW"},{"component": "ui.connectors", "permission": "RW"},{"component": "ui.settings", "permission": "R"}]',
       SYSTIMESTAMP, SYSTIMESTAMP
FROM DUAL
WHERE NOT EXISTS (SELECT 1 FROM TCTA_ROLE WHERE ROLE_NAME = 'USR');

---------------------------------------------------------------------------
-- Stamp schema version
---------------------------------------------------------------------------
MERGE INTO SCHEMA_VERSION T
USING DUAL ON (T.VERSION = 3)
WHEN NOT MATCHED THEN INSERT (VERSION) VALUES (3);

COMMIT;
