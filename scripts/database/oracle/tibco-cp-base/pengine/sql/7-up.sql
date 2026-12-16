-- Copyright (c) 2023-2026. Cloud Software Group, Inc.
-- This file is subject to the license terms contained
-- in the license file that is distributed with this file.
--
-- Oracle PEngine schema (penginedb) — consolidated CREATE, schema version 7.
-- The file is named for the version it stamps: the runner derives the baseline's
-- filename from the resolved CURRENT_VERSION and applies exactly one.
-- See PCP-24415 (baseline contract) and PCP-26753 (version 7). Full reasoning is
-- in ./README.md; only what you need in order not to break it is repeated here.
--
--   * Equivalent to the Postgres chain scripts/database/postgres/tibco-cp-base/
--     pengine/sql/1-up.sql ... 6-up.sql (the POSTGRES chain), plus the Oracle-only
--     policy-log tables below. The CASBIN_RULE data updates of 1..6 are not ported:
--     this file creates the schema from nothing, and PEngine re-seeds every p row
--     from policy.csv on each pod start. The Postgres 7-up.sql data updates ARE
--     carried (ct-allow-wildcard, BW6 g2 grammar), just before the stamp, because
--     they also rewrite g2 grants that a re-seed never touches.
--
--   * oracle-helper.bash applies exactly one baseline, named for the target
--     version. Version 7 REPLACES 6-up.sql (deleted in the same change); the next
--     Oracle schema change ships as 8-up.sql, stamps 8 and replaces this file --
--     do NOT edit this one to add a column.
--
--   * Version 7 adds PEngine's ordered policy log (PCP-26753): PENGINE_POLICY_HEAD
--     (one row) and PENGINE_POLICY_LOG. Oracle has no LISTEN/NOTIFY, so this is how
--     PEngine replicas learn about each other's policy writes. Postgres never gets
--     these tables. Postgres pengine is ALSO at 7, for a different change: its
--     7-up.sql is a data-only CASBIN_RULE migration, which this file carries too
--     (see above), so "pengine 7" means the same stored policy on both engines.
--     "casbin_rule"'s DDL is unchanged from version 6.
--
--   * UPGRADING FROM 6: a database already stamped 6 cannot advance to 7 (the
--     runner has no upgrade chain and refuses a non-greenfield apply). Scale
--     PEngine to 0, drop the pengine schema user (DROP USER ... CASCADE), then
--     helm upgrade and scale PEngine back to at least 1 -- every g/g2 assignment
--     is lost. The no-data-loss alternative is to apply the 002 block below by
--     hand as the schema user and MERGE SCHEMA_VERSION to 7. Both runbooks are
--     in ./README.md.
--
--   * PAYLOAD is a plain CLOB with NO "IS JSON" check, deliberately. On 23ai an
--     IS JSON check makes the column describe as JSON, and the pure-Go driver
--     PEngine uses (go-ora) then silently truncates every value read back to
--     32768 characters. A log row carries up to ~200 KB of rules, so it would be
--     corrupted with no error anywhere. PEngine validates the payload when it
--     decodes it. Do not "harden" the column with IS JSON or the 21c+ JSON type.
--
--   * The two blocks between the VERBATIM markers are BYTE-IDENTICAL copies of
--     tp-cp-pengine resources/oracle/<name>, comment headers included. Their md5s
--     are recorded here and checked by scripts/database/tests/
--     migration-invariants.bats ("every Oracle verbatim block matches the md5 in
--     its baseline header"); tp-cp-pengine pins the same two values in
--     dbutil/oracle_ddl_test.go. Change the reference file, this copy, this line
--     and the pengine pin together, or not at all:
--
--     VERBATIM-MD5 001-casbin_rule-up.sql 3d96253ee521067a7b045ab2542a8a70
--     VERBATIM-MD5 002-policy-log-up.sql bbfec8362f65e17e9ef90258a46bab58
--
--   * "casbin_rule": keep the identifiers quoted lower-case, and never add an
--     index, primary key or unique constraint -- xorm reconciles indexes on every
--     pod start (ORA-02429 / ORA-01408) and the pod never becomes ready. Keep
--     every width declared BYTE and the seven widths summed at or under 6040:
--     they are one index key.
--
--   * SCHEMA_VERSION is created LAST and stamped after it; the policy-log blocks
--     (including the PENGINE_POLICY_HEAD seed MERGE) and the Postgres-7 data
--     updates come before it. The runner
--     decides greenfield-versus-upgrade from whether that table exists and Oracle
--     auto-commits DDL, so the reverse order leaves a committed but unstamped
--     table, which aborts the schema Job for every Oracle service on every retry.
--     Nothing may follow the COMMIT.
--
--   * The number 7 must match CURRENT_VERSION in ../scripts/metadata.bash and
--     `pengine: 7` under EVERY chart-version key in ../../version-map.yaml, and
--     this file's own name.
--
-- Targets Oracle 12.2+ (19c-safe). Run with SQL*Plus or SQLcl.

WHENEVER SQLERROR EXIT FAILURE
SET DEFINE OFF


-- >>>>> BEGIN VERBATIM tp-cp-pengine resources/oracle/001-casbin_rule-up.sql
--
--  Copyright (c) 2026 Cloud Software Group, Inc.
--  All Rights Reserved.
--
-- PEngine casbin policy store — Oracle schema. See PCP-22530.
--
-- This is the reference DDL for the deployment chart. PEngine does NOT create this
-- table: the casbin xorm-adapter would create it as VARCHAR2(100) NOT NULL, which
-- cannot store PEngine's policies (see below). The shape here is not stylistic —
-- every rule was established by running the adapter against a live Oracle instance:
--
--   * Identifiers MUST be quoted lower-case ("casbin_rule", "v0", ...). xorm quotes
--     its identifiers, so unquoted DDL folds to uppercase and every query then fails
--     with ORA-00942: table or view does not exist.
--
--   * Columns MUST be NULLable. Oracle stores the empty string as NULL, and casbin
--     writes empty strings into the unused v-columns of any rule shorter than six
--     fields (all g/g2 grouping rules). NOT NULL therefore fails with
--     ORA-01400: cannot insert NULL.
--
--   * Columns are sized to fit ONE INDEX KEY, and each declares BYTE explicitly.
--     The adapter (v3.5.0+) tags every column index(IF NOT EXISTS); xorm reads that
--     as an index NAME, so it builds a single composite index over ptype and v0..v5
--     on every pod start. On an 8K block Oracle caps an index key at 6398 bytes, and
--     19c enforces it: wider columns fail with ORA-01450: maximum key length (6398)
--     exceeded (23ai/26ai do not enforce it, so only 19c surfaces this). The widths
--     below sum to 6040 bytes, leaving room for the per-key overhead. BYTE is
--     explicit because under NLS_LENGTH_SEMANTICS=CHAR an AL32UTF8 database would
--     size each column at up to 4 bytes per character and quadruple the key.
--     Space is weighted to the values that run long: v5 holds role metadata JSON
--     (447 bytes is the longest shipped) and v0 a subject that may embed an LDAP
--     group DN. A value wider than its column fails with ORA-12899: value too large.
--     PEngine's unit tests (dbutil/oracle_ddl_test.go) pin both limits.
--
--   * There MUST be NO primary key and NO unique index. The adapter runs xorm's
--     schema sync on every start, which reconciles indexes; a constraint-backed index
--     makes it attempt a DROP and startup fails with
--     ORA-02429 (cannot drop index used for enforcement of unique/primary key), and a
--     unique index on the same columns fails with ORA-01408 (column list already indexed).
--     De-duplication is handled in PEngine instead (filterOutExistingGroupingPolicies)
--     because an Oracle unique index cannot dedupe these rows anyway: their trailing
--     columns are NULL, and NULL != NULL in a unique key.
--
-- Deliberately 19c-safe: no CREATE TABLE IF NOT EXISTS (that is 23ai-only), and an
-- index key that fits 19c's limit (see above).
-- Re-runnable: the anonymous block swallows ORA-00955 (name is already used).
--
-- NOTE: the runtime schema user needs standing DDL privileges, because xorm's sync
-- issues index DDL on every pod start.

BEGIN
  EXECUTE IMMEDIATE '
    CREATE TABLE "casbin_rule" (
      "ptype" VARCHAR2(16 BYTE),
      "v0"    VARCHAR2(1500 BYTE),
      "v1"    VARCHAR2(256 BYTE),
      "v2"    VARCHAR2(1000 BYTE),
      "v3"    VARCHAR2(256 BYTE),
      "v4"    VARCHAR2(512 BYTE),
      "v5"    VARCHAR2(2500 BYTE)
    )';
EXCEPTION
  WHEN OTHERS THEN
    IF SQLCODE != -955 THEN   -- -955 = ORA-00955: name is already used by an existing object
      RAISE;
    END IF;
END;
/
-- <<<<< END VERBATIM tp-cp-pengine resources/oracle/001-casbin_rule-up.sql


-- >>>>> BEGIN VERBATIM tp-cp-pengine resources/oracle/002-policy-log-up.sql
--
--  Copyright (c) 2026 Cloud Software Group, Inc.
--  All Rights Reserved.
--
-- PEngine ordered policy log — Oracle schema. See PCP-26753.
--
-- This is the reference DDL for the deployment chart; the chart's Oracle baseline
-- (pengine/sql/7-up.sql) embeds it verbatim after the "casbin_rule" block and before
-- CREATE TABLE SCHEMA_VERSION, and records its md5 in the header.
--
-- Oracle has no LISTEN/NOTIFY, so replicas learn about policy changes from a log
-- table instead. Every policy write runs in ONE transaction that first locks the
-- single PENGINE_POLICY_HEAD row (SELECT ... FOR UPDATE), changes "casbin_rule",
-- appends PENGINE_POLICY_LOG rows numbered HEAD.LAST_SEQ+1.., and advances the head.
-- Because the head row lock is held until COMMIT, sequence numbers are gap-free and
-- follow commit order, and a reader can never see SEQ n+1 without SEQ n. Each replica
-- applies the log strictly in SEQ order.
--
--   * Identifiers are unquoted (stored upper case) and at most 30 bytes, unlike
--     "casbin_rule", which the xorm adapter needs quoted lower case. The log is read
--     and written only by PEngine's own SQL.
--
--   * PENGINE_POLICY_HEAD holds exactly one row (ID = 1). It is never deleted; log
--     retention deletes only PENGINE_POLICY_LOG rows. LAST_EVENT_ID always equals the
--     EVENT_ID of the log row at LAST_SEQ, so a replica can tell a rewritten history
--     (e.g. after a database restore) from its own position. SEED_* record which
--     policy.csv was last seeded, so replicas of different versions converge.
--
--   * PAYLOAD is a plain CLOB with NO "IS JSON" check. With that check, 23ai describes
--     the column as JSON and the pure-Go driver (go-ora) silently truncates every value
--     read back to 32768 characters; a log row carries up to MAX_RULES_PER_ROW rules
--     (~200 KB), so it would be corrupted without any error. PEngine validates the
--     payload when it decodes it. The native JSON type is 21c+ and not 19c-safe.
--
-- Deliberately 19c-safe: no CREATE TABLE IF NOT EXISTS (that is 23ai-only).
-- Re-runnable: each anonymous block swallows ORA-00955 (name is already used), and
-- the head row is inserted with MERGE.

BEGIN
  EXECUTE IMMEDIATE q'[
    CREATE TABLE PENGINE_POLICY_HEAD (
      ID            NUMBER(1)          DEFAULT 1 NOT NULL,
      LAST_SEQ      NUMBER(19)         DEFAULT 0 NOT NULL,
      LAST_EVENT_ID VARCHAR2(64 CHAR),
      LAST_TXN_ID   VARCHAR2(64 CHAR),
      SEED_HASH     VARCHAR2(64 CHAR),
      SEED_SENDER   VARCHAR2(128 CHAR),
      SEED_AT       TIMESTAMP(6),
      UPDATED_AT    TIMESTAMP(6)       DEFAULT SYS_EXTRACT_UTC(SYSTIMESTAMP) NOT NULL,
      CONSTRAINT PENGINE_POLICY_HEAD_PK PRIMARY KEY (ID),
      CONSTRAINT PENGINE_POLICY_HEAD_ONE_CK CHECK (ID = 1),
      CONSTRAINT PENGINE_POLICY_HEAD_SEQ_CK CHECK (LAST_SEQ >= 0)
    )]';
EXCEPTION
  WHEN OTHERS THEN
    IF SQLCODE != -955 THEN   -- -955 = ORA-00955: name is already used by an existing object
      RAISE;
    END IF;
END;
/

BEGIN
  EXECUTE IMMEDIATE q'[
    CREATE TABLE PENGINE_POLICY_LOG (
      SEQ         NUMBER(19)         NOT NULL,
      EVENT_ID    VARCHAR2(64 CHAR)  NOT NULL,
      TXN_ID      VARCHAR2(64 CHAR)  NOT NULL,
      MSG_VERSION NUMBER(3)          DEFAULT 1 NOT NULL,
      SENDER_ID   VARCHAR2(128 CHAR) NOT NULL,
      OP          VARCHAR2(16 CHAR)  NOT NULL,
      RULE_COUNT  NUMBER(10)         NOT NULL,
      PAYLOAD     CLOB               NOT NULL,
      CREATED_AT  TIMESTAMP(6)       DEFAULT SYS_EXTRACT_UTC(SYSTIMESTAMP) NOT NULL,
      CONSTRAINT PENGINE_POLICY_LOG_PK PRIMARY KEY (SEQ)
    )]';
EXCEPTION
  WHEN OTHERS THEN
    IF SQLCODE != -955 THEN
      RAISE;
    END IF;
END;
/

-- Retention deletes by age (CREATED_AT) while keeping the newest rows.
BEGIN
  EXECUTE IMMEDIATE q'[
    CREATE INDEX PENGINE_POLICY_LOG_CRT_IX ON PENGINE_POLICY_LOG (CREATED_AT)
  ]';
EXCEPTION
  WHEN OTHERS THEN
    IF SQLCODE != -955 THEN
      RAISE;
    END IF;
END;
/

MERGE INTO PENGINE_POLICY_HEAD T
  USING (SELECT 1 AS ID FROM DUAL) S
  ON (T.ID = S.ID)
  WHEN NOT MATCHED THEN
    INSERT (ID, LAST_SEQ) VALUES (1, 0);
-- <<<<< END VERBATIM tp-cp-pengine resources/oracle/002-policy-log-up.sql


-- The DATA changes of the Postgres pengine 7-up.sql, carried at the same version so both engines
-- mean the same thing by "pengine 7". Both are plain UPDATEs that skip rows already carrying the
-- change, so they are safe on every apply:
--   * on a fresh schema "casbin_rule" is empty here (PEngine seeds it at its first start, and the
--     chart's policy.csv already carries the flag), so they update nothing;
--   * re-applied over a live schema (RERUN_CURRENT_UPGRADE=true) they rewrite the stored rows the
--     way the Postgres migration does: PEngine re-seeds the p rows from policy.csv on every start,
--     but the g2 grants are operator data that nothing else rewrites.
-- They sit OUTSIDE the verbatim blocks (those are byte copies of tp-cp-pengine's DDL) and BEFORE
-- SCHEMA_VERSION, so the stamp still certifies a finished apply.

-- ct-allow-wildcard on every Data plane Manager (PLATFORM_OPS) and Capability Manager (DEV_OPS)
-- policy row: PEngine reaches control-tower data planes from an "all data planes" grant only for
-- roles whose rows carry it.
UPDATE "casbin_rule"
   SET "v5" = SUBSTR("v5", 1, LENGTH("v5") - 1) || ';''ct-allow-wildcard'':true}'
 WHERE "ptype" = 'p'
   AND "v0" IN ('PLATFORM_OPS', 'DEV_OPS')
   AND "v5" LIKE '%}'
   AND "v5" NOT LIKE '%''ct-allow-wildcard''%';

-- BW6 g2 grants to the entity grammar. Agent grants first:
--   <dp>|bw6|<agentId>  ->  <dp>|bw6|allentities|<agentId>
-- (exactly one segment after bw6, and not already an entity keyword). Occurrence 1 only, as the
-- Postgres regexp_replace without the 'g' flag.
UPDATE "casbin_rule"
   SET "v2" = REGEXP_REPLACE("v2", '\|bw6\|', '|bw6|allentities|', 1, 1)
 WHERE "ptype" = 'g2'
   AND REGEXP_LIKE("v2", '\|bw6\|[^|]+$')
   AND NOT REGEXP_LIKE("v2", '\|bw6\|(allentities|infra|domain|appspace|apparchive|appnode|application)$');

-- Then all-agents grants:  <dp>|bw6  ->  <dp>|bw6|allentities
UPDATE "casbin_rule"
   SET "v2" = "v2" || '|allentities'
 WHERE "ptype" = 'g2'
   AND REGEXP_LIKE("v2", '\|bw6$');


BEGIN
  EXECUTE IMMEDIATE q'[
CREATE TABLE SCHEMA_VERSION (
    -- Postgres SERIAL -> identity column. BY DEFAULT, not ALWAYS: SERIAL
    -- permits an explicit value and GENERATED ALWAYS rejects one (ORA-32795).
    ID      NUMBER(10) GENERATED BY DEFAULT AS IDENTITY,
    VERSION NUMBER(10) NOT NULL,
    CONSTRAINT SCHEMA_VERSION_PKEY PRIMARY KEY (ID),
    CONSTRAINT SCHEMA_VERSION_UNIQUE_CONSTRAINT UNIQUE (VERSION)
)]';
EXCEPTION WHEN OTHERS THEN IF SQLCODE != -955 THEN RAISE; END IF;
END;
/


-- Stamp the version. Keyed on the single row's identity (ID = 1), not on the
-- version value: keying on the value never matches a row sitting at a different
-- version, so it appends instead of updating (reproduced on 23ai in PCP-23516).
-- COMMIT is explicit — Oracle auto-commits DDL but not DML, and the runner
-- issues no COMMIT of its own. It also commits the PENGINE_POLICY_HEAD seed row.
MERGE INTO SCHEMA_VERSION T
USING (SELECT 1 AS ID, 7 AS VERSION FROM DUAL) S
   ON (T.ID = S.ID)
 WHEN MATCHED THEN
      UPDATE SET T.VERSION = S.VERSION
 WHEN NOT MATCHED THEN
      INSERT (ID, VERSION) VALUES (S.ID, S.VERSION);

COMMIT;
