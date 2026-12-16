-- Copyright (c) 2023-2026. Cloud Software Group, Inc.
-- This file is subject to the license terms contained
-- in the license file that is distributed with this file.

---------------------------------------------------------------------------
-- Oracle USM schema (tscutdb) - CONSOLIDATED CREATE, schema version 26.
--   Oracle 19c edition: JSON stored as CLOB with IS JSON CHECK constraints.
--
-- This single file creates the USM (tscutd) schema in the state the Postgres
-- side reaches after applying scripts/database/postgres/tibco-cp-base/tscutd/
-- sql/1-up.sql ... 26-up.sql in order, and stamps SCHEMA_VERSION = 26.
--
-- WHY CONSOLIDATED AND NOT A 23-FILE REPLAY (PCP-23487)
--   Postgres keeps its incremental n-up chain because live databases must
--   upgrade through it. The Oracle tree keeps ONE file per service instead,
--   named for the version it stamps. A fresh install applies it; an existing
--   Oracle schema behind it is upgraded by applying this same file over it
--   when RERUN_CURRENT_UPGRADE=true (see RE-RUNNABLE below), so it starts at
--   the current version. Replaying the chain would mean writing Oracle code
--   whose only purpose is to undo itself, and here that is most of the
--   chain: V3_VIEW_DATA_PLANE_MONITOR_DETAILS is dropped and recreated NINE
--   times, V3_VIEW_DATA_PLANE_CAPABILITY_INSTANCES nine times,
--   V3_VIEW_APPS_ON_SUBSCRIPTIONS seven; 77 ALTER TABLE statements widen and
--   re-key tables that do not exist yet here; and three tables are created
--   only to be dropped again. The rule applied throughout is LAST STATEMENT
--   WINS. Section 8 lists every statement deliberately not carried over.
--
-- SET DEFINE OFF IS LOAD-BEARING (first line of this file, before any DDL)
--   SQL*Plus treats '&' as a substitution-variable prefix. The seed data
--   contains '&' in ordinary text (for example the EULA strings
--   '<sup>&reg;</sup>'), and without SET DEFINE OFF SQL*Plus would silently
--   prompt for - or blank out - everything from the '&' to the next
--   delimiter, corrupting the row without raising an error.
--
-- FUTURE CHANGES (the checklist for the next version, 27)
--   There are no step files. The next version renames THIS file to
--   27-up.sql and folds its change in, so one file still creates the whole
--   schema from nothing AND upgrades an existing 26 schema when re-applied
--   with RERUN_CURRENT_UPGRADE=true:
--     1. write every new statement in the re-runnable shapes listed under
--        RE-RUNNABLE below (the corpus invariants refuse anything else);
--     2. change the literal in the SCHEMA_VERSION stamp to 27;
--     3. add every view and trigger the change creates or replaces to the
--        pre-stamp INVALID check;
--     4. bump CURRENT_VERSION in ../scripts/metadata.bash and tscutd in
--        ../../version-map.yaml together;
--     5. add 27-down.sql beside this file, taking 27 back to 26 and stamping
--        26 itself (no down script ships for 26: no Oracle release resolves 25).
--   A change a plain re-apply cannot make - an existing column's type,
--   length, nullability or default, a changed key, a data backfill - has to
--   be written as an explicit, guarded in-place block. See LIMIT below.
--
-- TARGET / CLIENT
--   Requires Oracle 19c or later. JSON is stored as CLOB columns with
--   IS JSON CHECK constraints (CHECK (col IS JSON), supported from 12c).
--   All SQL/JSON operators used here -- JSON_VALUE, JSON_TABLE,
--   JSON_EXISTS, JSON_OBJECT, JSON_ARRAYAGG, JSON_SERIALIZE, JSON_EQUAL
--   -- are available from Oracle 12c onward and work identically on CLOB.
--   Must be run with SQL*Plus or SQLcl: PL/SQL blocks are terminated
--   with "/" on its own line, which only those clients understand.
--
-- NOT ATOMIC
--   Oracle commits implicitly on every DDL statement, so - unlike the
--   Postgres path, which runs psql --single-transaction -v ON_ERROR_STOP=1
--   (postgres-helper.bash:484) - a failure part way through this file
--   leaves the objects created so far in place. This file IS re-runnable
--   (see below), so a failed apply OVER AN EXISTING SCHEMA - which still
--   reads its old version - is recovered by retrying the Job with
--   RERUN_CURRENT_UPGRADE=true. A
--   GREENFIELD run that dies after creating SCHEMA_VERSION but before the
--   stamp is different: the runner refuses an empty SCHEMA_VERSION table,
--   because it cannot tell it from a damaged live schema, so that case is
--   inspected by hand. The SCHEMA_VERSION row is deliberately seeded LAST (section 7) so the
--   invariant the Postgres helper's version gate relies on - SCHEMA_VERSION
--   present <=> all objects present - also holds here.
--
-- RE-RUNNABLE (applied over an existing schema to upgrade it)
--   The runner refuses a schema stamped below 26 unless RERUN_CURRENT_UPGRADE=true,
--   which applies this file over it; the same flag re-applies it over a schema
--   already at 26, as on Postgres. Without the flag an existing schema is never
--   touched. Applying it over a schema is safe because:
--   Every CREATE TABLE / CREATE INDEX / CREATE SEQUENCE runs inside an anonymous
--   PL/SQL block that swallows ORA-00955 (name already in use), because Oracle 19c
--   has no IF NOT EXISTS for them. ALTER ... ADD CONSTRAINT swallows ORA-02261 /
--   ORA-02264, the DROP CONSTRAINT of the quota key swallows ORA-02443, and the
--   ADD COLUMN wrappers swallow ORA-01430. Triggers, views and functions use
--   CREATE OR REPLACE, so a re-apply installs THIS version's definition of each.
--   Seed rows use MERGE ... WHEN NOT MATCHED or INSERT ... WHERE NOT EXISTS, so a
--   re-run never duplicates a row and never overwrites one an operator changed
--   (the one MATCHED branch, the license alert rule's RESOURCE_METADATA, is the
--   field spec the Postgres migration also refreshes on every run; the guarded
--   UPDATEs in the tail section rewrite a seeded field spec only while it still
--   lacks the field or value the version added). The
--   SCHEMA_VERSION stamp is a single row keyed on ID, re-stamped in place.
--   LIMIT: a re-apply ADDS what is missing and REPLACES views, triggers and
--   functions. It does not alter a table, column, key or row that already exists
--   unless the file carries an explicit, guarded in-place change for it - the
--   V3_RESOURCE_INSTANCES.CAPABILITY_ID VARCHAR2 -> CLOB IS JSON conversion block
--   is the example (see FUTURE CHANGES).
---------------------------------------------------------------------------


SET DEFINE OFF
---------------------------------------------------------------------------
-- PORTING CONTRACT
--
-- Every Postgres construct that has no direct Oracle equivalent is listed
-- here with the representation chosen and the reason. Notes 1-9 are
-- inherited unchanged from the Oracle idm schema (PCP-23516) and are
-- restated so this file stands alone; notes 10-20 are specific to tscutd.
--
-- 1. BOOLEAN -> NUMBER(1) constrained to 0/1.
--      Columns: V3_DATA_PLANES.EULA, V3_CAPABILITY_INSTANCES.EULA,
--               V3_APPS.EULA, V3_ARCHIVED_*.EULA,
--               V2_ACCOUNT_USER_DETAILS.ALLOW_TIBCO_AUTHENTICATION,
--               V2_ARCHIVED_INVITE_HISTORY.ALLOW_TIBCO_AUTHENTICATION,
--               V2_SERVICE_ACCOUNTS.ACCESS_WEB_UI,
--               V3_FEATURE_INSTANCES.{ENABLED,ACTIVATED,CONFIGURED,EULA},
--               V3_ARCHIVED_CAPABILITY_INSTANCES.CHECKPOINTED_VERSION.
--      Oracle 19c/21c has no BOOLEAN column type (23ai added it). The
--      schema uses NUMBER(1) so it works on Oracle 21c and later.
--      NUMBER(1) was chosen over CHAR(1) 'Y'/'N' because the application
--      binds with setBoolean(), which the Oracle JDBC driver maps to NUMBER
--      1/0, and reads back a nullable Boolean - both work unchanged against
--      NUMBER(1). CHAR(1) would require translating at every call site.
--      Every one of these columns is NULLABLE in Postgres and stays
--      nullable here (CHECK permits NULL - a CHECK only rejects a
--      definitely false result; no explicit CHECK is added here since
--      the JDBC driver guarantees only 0/1 is written).
--
-- 2. json / jsonb -> CLOB with IS JSON CHECK constraint (Oracle 19c).
--      Oracle 12c+ supports IS JSON as a CHECK constraint condition on CLOB
--      columns. This enforces valid JSON at row-insert time without requiring
--      the native JSON column type (introduced in 21c).
--      All JSON SQL operators (JSON_VALUE, JSON_TABLE, JSON_EXISTS,
--      JSON_OBJECT, JSON_ARRAYAGG, JSON_SERIALIZE, JSON_EQUAL) work
--      identically on CLOB columns in Oracle 19c.
--      RETURNING CLOB is used throughout (RETURNING JSON requires the 21c
--      native type). FORMAT JSON is added wherever a CLOB-returning JSON
--      constructor is embedded inside another JSON constructor.
--      Zero Go code changes: UTM ProcessColumnValue handles ORACLE_CLOB
--      with JSON content identically to ORACLE_JSON (both paths call
--      json.Unmarshal).
--      DEFAULT values use string literals (e.g. DEFAULT '{"key":true}'):
--      the IS JSON CHECK validates them at row-insert time.
--
-- 3. TEXT -> CLOB. BYTEA -> BLOB (V2_USERS.ACTIVATION_URL).
--      VARCHAR without a length (V3_MFA.USER_ENTITY_ID, V3_MFA.SECRET,
--      V2_SECRET_HASH.REGION) is unbounded on Postgres; Oracle requires a
--      length, so VARCHAR2(4000 CHAR) is used - the largest value that
--      still indexes and compares as a plain string.
--
-- 4. SERIAL / BIGSERIAL -> NUMBER GENERATED BY DEFAULT AS IDENTITY.
--      Columns: TSCUTDB_AUDIT_V3_EVENTS.EVENT_ID,
--               V2_RESOURCES.ID, SCHEMA_VERSION.ID.
--      BY DEFAULT (not ALWAYS) because the Postgres seed data for
--      V2_RESOURCES inserts explicit ID values (1, 2, 3) and ALWAYS would
--      reject them.
--
-- 5. DATE_PART('EPOCH', CURRENT_TIMESTAMP) and
--    EXTRACT(EPOCH FROM NOW()) defaults ->
--      ROUND((CAST(SYS_EXTRACT_UTC(SYSTIMESTAMP) AS DATE)
--             - DATE '1970-01-01') * 86400)
--      SYS_EXTRACT_UTC is required: SYSTIMESTAMP alone is server-local, and
--      the Postgres original is explicitly UTC (timezone('utc', now())), so
--      a server in a non-UTC zone would otherwise store a skewed epoch.
--
-- 6. TIMESTAMP WITHOUT TIME ZONE -> TIMESTAMP(6). Oracle's bare TIMESTAMP
--      already carries no zone, so this is a direct mapping.
--
-- 7. CREATE ... IF NOT EXISTS -> plain CREATE TABLE / CREATE INDEX.
--      Oracle 19c does not support IF NOT EXISTS for tables or indexes.
--      Fresh-install assumption: no objects pre-exist (see NOT IDEMPOTENT).
--
-- 8. INSERT ... ON CONFLICT DO NOTHING -> MERGE ... WHEN NOT MATCHED THEN
--      INSERT. Oracle has no ON CONFLICT. MERGE against the target's own
--      key is the standard equivalent and, unlike an INSERT wrapped in an
--      exception handler, it does not consume a sequence value or leave a
--      failed-statement entry.
--
-- 9. Constraint naming follows the Postgres originals (*_PKEY, *_FKEY,
--      *_FK0/1/2, *_PK) so that error messages are greppable against the
--      Postgres schema. Where Postgres left a constraint unnamed (an inline
--      PRIMARY KEY or UNIQUE), an explicit name in the same style is given,
--      because Oracle's generated SYS_Cnnnnnn names are useless in a
--      diagnostic.
--
-- 10. TEXT[] / VARCHAR[] -> nested table collection types (section 1).
--      Columns: TAGS on V3_DATA_PLANES, V2_ACCOUNTS, V3_CAPABILITY_INSTANCES,
--               V3_APPS and the three archived twins;
--               RESOURCE_INSTANCE_IDS on V2_SUBSCRIPTIONS,
--               V2_ARCHIVED_SUBSCRIPTIONS, V3_DATA_PLANES,
--               V3_CAPABILITY_INSTANCES, V3_APPS and the archived twins;
--               V3_RESOURCES.HOST_CLOUD_TYPE;
--               V3_RESOURCE_INSTANCES.CAPABILITY_ID; V3_TEAMS.USERS.
--      A nested table is the only representation that keeps the existing
--      JDBC shape - the reader materialises the column with getArray() cast
--      to String[], which works against an Oracle collection column and does
--      not against a delimited string or a JSON array - and the only one
--      where the Postgres array behaviours have exact SQL equivalents:
--        Postgres                     Oracle
--        x = ANY(col)                 x MEMBER OF col
--        col IS NULL / '{}'           col IS EMPTY
--        a @> b (contains)            CARDINALITY(b MULTISET EXCEPT DISTINCT a) = 0
--        unnest(col)                  TABLE(col)
--
-- 11. ORA-02331: Oracle rejects ANY constraint on a nested-table column -
--      NOT NULL included. V3_RESOURCES.HOST_CLOUD_TYPE is
--      "TEXT[] NOT NULL DEFAULT '{aws,azure}'" on Postgres. The DEFAULT is
--      expressible (a collection constructor), the NOT NULL is not, so it is
--      enforced by the trigger V3_RESOURCES_HOST_CLOUD_TYPE_NN in section 5.
--
-- 12. int[] VERSION columns -> VARCHAR2(255 CHAR) or CLOB, depending on
--      whether the column must participate in a PRIMARY KEY or FOREIGN KEY.
--      PostgreSQL stores all of these as int[] ('{1,20,0}'); Oracle stores
--      them as a JSON array string (e.g. '[1,20,0]').
--
--      VARCHAR2(255 CHAR) — participates in PK / FK constraints:
--        V3_CAPABILITY_INSTANCES.VERSION         (part of PK)
--        V3_ARCHIVED_CAPABILITY_INSTANCES.VERSION (mirrors live twin)
--        V3_FEATURE_METADATA.VERSION             (part of PK)
--        V3_FEATURE_INSTANCES.VERSION            (FK → V3_FEATURE_METADATA)
--      Version arrays like [1,20,0] always fit in 255 characters. No IS JSON
--      CHECK is added; the Oracle JDBC driver writes only valid JSON strings
--      through ConvertVersionValue.
--
--      CLOB with IS JSON CHECK — not in any PK / FK (CLOB is ineligible):
--        V3_APPS.APP_VERSION, V3_APPS.CAPABILITY_VERSION
--        V3_ARCHIVED_APPS.APP_VERSION, V3_ARCHIVED_APPS.CAPABILITY_VERSION
--      These retain the CLOB + IS JSON pattern so the IS JSON guard is still
--      enforced at the storage layer.
--
-- 13. The tscutdb_audit SCHEMA -> a TSCUTDB_AUDIT_ name prefix in the single
--      application schema.
--        TSCUTDB_AUDIT.V3_EVENTS               -> TSCUTDB_AUDIT_V3_EVENTS
--        TSCUTDB_AUDIT.V2_EXTERNAL_LDAPS_AUDIT -> TSCUTDB_AUDIT_V2_EXTERNAL_LDAPS_AUDIT
--      (TSCUTDB_AUDIT.V2_CINDEX_UTD_AUDIT, the CIndex CDC audit table, is retired
--      in 26 - see the tail section and section 8.)
--      A schema IS a user in Oracle, so "CREATE SCHEMA tscutdb_audit" would
--      mean CREATE USER - a privilege this script deliberately does not
--      assume (the same constraint that stopped the idm file from using a
--      helper procedure). The Postgres comments describe a least-privilege
--      intent for the split (a scheduler user that may read the audit table
--      but not touch the main schema), but the GRANTs implementing it are
--      commented out there, so nothing is lost today. Restoring it properly
--      is a provisioner change plus an N-up.sql, not an edit to this file.
--
-- 14. PL/pgSQL is LATE-BOUND; PL/SQL is COMPILED AT CREATE TIME.
--      Postgres will happily create a function whose body references an
--      object that does not exist; Oracle will not. Three functions in the
--      chain are dead in exactly that way and are therefore NOT ported:
--        UPDATE_SEAT_USAGE_MODIFIED_TIME() writes
--          V2_ACCOUNTS.SEAT_USAGE_MODIFIED_TIME, a column no statement in the
--          chain ever creates, and its trigger is commented out;
--        V2_SECRET_HASH_INSERT_CREATED_TIME() and
--          VALIDATE_SUBSCRIPTION_ID_ON_INSERT_V2_SECRET_HASH_TRIGGER() both
--          reference V2_SECRET_HASH, which 3-up drops CASCADE.
--      Porting them would produce INVALID objects, so they are listed in
--      section 8 instead.
--
-- 15. Postgres trigger FUNCTIONS -> inline Oracle trigger bodies.
--      Postgres attaches one shared trigger function to many tables and
--      branches on TG_TABLE_NAME / TG_OP. Oracle has no TG_TABLE_NAME and no
--      standalone trigger function, so each trigger carries its own body with
--      the table name as a literal and INSERTING / UPDATING / DELETING in
--      place of TG_OP. This trades brevity for compile-time checking, which
--      is the right way round given note 14.
--
-- 16. to_jsonb(NEW.*) / to_jsonb(OLD.*) -> an explicit JSON_OBJECT(...)
--      column list per audited table.
--      Oracle's :NEW is not an iterable record and there is no generic
--      row-to-JSON function, so the generic Postgres audit payload has to be
--      spelled out once per table. The same applies to the
--      "jsonb_each(OLD) vs jsonb_each(NEW) ... IS DISTINCT FROM" test that
--      decides whether an UPDATE is worth auditing: it becomes an explicit
--      per-column comparison. Both are mechanical but verbose; the payoff is
--      that a column rename now breaks at CREATE time instead of at runtime.
--
-- 17. current_setting('cp.userId', true) ->
--      SYS_CONTEXT('USERENV','CLIENT_IDENTIFIER'), defaulting to
--      'platform-default' exactly as the Postgres coalesce does.
--      CLIENT_IDENTIFIER was chosen over a custom CREATE CONTEXT namespace
--      because it needs no extra privilege, is set from JDBC with
--      DBMS_SESSION.SET_IDENTIFIER (or Connection.setClientInfo), and so
--      keeps this script privilege-free.
--      DIVERGENCE: Postgres has a second session variable,
--      cp.subscriptionId, and Oracle offers only the one identifier slot
--      without a custom context. SUBSCRIPTION_ID therefore falls back to
--      'platform-internal-subscription' in the audit rows unless the caller
--      supplies it another way. Restoring full fidelity needs a
--      CREATE CONTEXT plus a setter package - deliberately out of scope.
--
-- 18. current_query() - RETIRED in 26. Its only consumer was the CIndex CDC
--      audit table's NOT NULL QUERY column, filled with the literal
--      'n/a (oracle)' because a trigger cannot read its own statement text.
--      That table and its triggers are gone (Postgres 26-up drops them), so
--      nothing in this file needs current_query() any more.
--
-- 19. pg_notify -> omitted. The v2_cindex_utd_audit_events channel went away
--      with the CIndex CDC audit table in 26, as on Postgres. The other
--      channels are listed in section 8; utd_notification_channel is ported
--      by polling (section 7b). DBMS_AQ or DBMS_ALERT would need privileges
--      and infrastructure this schema does not own.
--
-- 20. Regular VIEWs are used in place of materialized views.
--      REFRESH COMPLETE ON COMMIT was blocked for all these queries because
--      their defining queries use WITH clauses (CTEs), which Oracle does not
--      allow in ON COMMIT materialized views (ORA-12054). FAST refresh is
--      also ineligible (correlated subqueries, outer joins, nested GROUP BY).
--      Regular VIEWs always reflect current data with no refresh mechanism
--      needed - equivalent to the Postgres path which has a trigger-fired
--      REFRESH MATERIALIZED VIEW CONCURRENTLY on every base-table change.
--      The native JSON type on base table columns is retained: it removes the
--      IS JSON CHECK constraint overhead and allows future ON COMMIT if Oracle
--      lifts the CTE restriction. The Postgres MV-refresh functions and their
--      triggers remain absent (section 8).
--
-- 21. Postgres partial index (22-up)
--      "CREATE INDEX ... ON V3_RESOURCE_INSTANCES (SCOPE, SCOPE_ID)
--       WHERE SCOPE IN ('SUBSCRIPTION','DATAPLANE')
--         AND (RESOURCE_LEVEL <> 'INFRA' OR RESOURCE_ID = 'STORAGE')"
--      Oracle has no partial index. The equivalent is a function-based index
--      whose expression returns NULL for excluded rows, because Oracle does
--      not index an all-NULL key - giving the same "small index over a
--      subset" behaviour. See section 3.
--
-- 22. Postgres regex operator ~ -> REGEXP_LIKE.
--      V2_ACCOUNTS.HOST_PREFIX_VALID_CHECK. Postgres declares it NOT VALID
--      (existing rows unchecked, new rows enforced); the Oracle equivalent is
--      ENABLE NOVALIDATE, which is what is used.
---------------------------------------------------------------------------


---------------------------------------------------------------------------
-- SECTION 2. Tables
--
-- Ordered parents-before-children so every FOREIGN KEY resolves on a single
-- pass. Each table is shown in its FINAL state: the 77 ALTER TABLE
-- statements scattered across the chain are folded in, and the columns and
-- constraints later statements remove are simply absent.
--
-- Two whole-schema notes that apply to many tables below:
--
--   EMPTY STRING IS NULL. Oracle does not distinguish '' from NULL, so a
--   Postgres "NOT NULL DEFAULT ''" cannot be reproduced: the default would
--   violate the constraint on every insert that omits the column. Where that
--   pattern appears the DEFAULT is dropped and the NOT NULL kept, so a caller
--   that relied on the default now fails loudly at insert time instead of
--   silently storing something different. Affected:
--     V3_CAPABILITY_INSTANCES.CAPABILITY_INSTANCE_ID (also in the PK, so it
--       could not be nullable even in principle),
--     V3_ARCHIVED_CAPABILITY_INSTANCES.CAPABILITY_INSTANCE_ID.
--   For the nullable case (V2_SUBSCRIPTIONS.HELM_REPO_PREFERENCE and
--   V2_ARCHIVED_SUBSCRIPTIONS.HELM_REPO_PREFERENCE, "DEFAULT ''") the default
--   simply becomes NULL, which is what Oracle stores anyway.
--
--   "COMMENT" is an Oracle reserved word (ORA-03050) and is quoted wherever
--   it is a column name. Quoting fixes the identifier as uppercase COMMENT,
--   which is what an unquoted CREATE would have folded it to, so every other
--   identifier in this file stays unquoted and still matches.
---------------------------------------------------------------------------


---------------------------------------------------------------------------
-- 2.1  V2_STATUS  (no dependencies - referenced by five other tables)
---------------------------------------------------------------------------
BEGIN
  EXECUTE IMMEDIATE q'[
CREATE TABLE V2_STATUS (
    STATUS       VARCHAR2(255 CHAR) NOT NULL,
    DISPLAY_NAME VARCHAR2(255 CHAR),
    DESCRIPTION  VARCHAR2(255 CHAR),
    CONSTRAINT V2_STATUS_PKEY PRIMARY KEY (STATUS)
)
]';
EXCEPTION WHEN OTHERS THEN IF SQLCODE != -955 THEN RAISE; END IF;
END;
/

---------------------------------------------------------------------------
-- 2.2  V2_ROLES
---------------------------------------------------------------------------
BEGIN
  EXECUTE IMMEDIATE q'[
CREATE TABLE V2_ROLES (
    ROLE_ID      VARCHAR2(255 CHAR) NOT NULL,
    DISPLAY_NAME VARCHAR2(255 CHAR),
    DESCRIPTION  VARCHAR2(255 CHAR),
    CONSTRAINT V2_ROLES_PKEY PRIMARY KEY (ROLE_ID)
)
]';
EXCEPTION WHEN OTHERS THEN IF SQLCODE != -955 THEN RAISE; END IF;
END;
/

---------------------------------------------------------------------------
-- 2.3  V2_EXTERNAL_ACCOUNT_TYPES
---------------------------------------------------------------------------
BEGIN
  EXECUTE IMMEDIATE q'[
CREATE TABLE V2_EXTERNAL_ACCOUNT_TYPES (
    EXTERNAL_ACCOUNT_TYPE VARCHAR2(255 CHAR) NOT NULL,
    DISPLAY_NAME          VARCHAR2(255 CHAR),
    DESCRIPTION           VARCHAR2(255 CHAR),
    CONSTRAINT V2_EXTERNAL_ACCOUNT_TYPES_PKEY PRIMARY KEY (EXTERNAL_ACCOUNT_TYPE)
)
]';
EXCEPTION WHEN OTHERS THEN IF SQLCODE != -955 THEN RAISE; END IF;
END;
/

---------------------------------------------------------------------------
-- 2.4  V2_TENANTS
--      EULA_TEXT's default contains '&' (<sup>&reg;</sup>) - see the
--      SET DEFINE OFF note in the header.
---------------------------------------------------------------------------
BEGIN
  EXECUTE IMMEDIATE q'[
CREATE TABLE V2_TENANTS (
    TENANT_ID             VARCHAR2(255 CHAR) NOT NULL,
    DISPLAY_NAME          VARCHAR2(255 CHAR) NOT NULL,
    DESCRIPTION           VARCHAR2(255 CHAR),
    EULA_LINK             VARCHAR2(255 CHAR) DEFAULT 'https://terms.tibco.com/posts/860956-end-user-license-agreement',
    EULA_TEXT             VARCHAR2(1000 CHAR) DEFAULT 'The TIBCO<sup>&reg;</sup> End User License Agreement and Privacy Policy have been updated. Please acknowledge your acceptance by checking the boxes below and clicking "ACCEPT" to continue.',
    -- contract note 3: TEXT -> CLOB
    SUPPORT_FORM_METADATA CLOB,
    CONSTRAINT V2_TENANTS_PKEY PRIMARY KEY (TENANT_ID)
)
]';
EXCEPTION WHEN OTHERS THEN IF SQLCODE != -955 THEN RAISE; END IF;
END;
/

---------------------------------------------------------------------------
-- 2.5  V2_ACCOUNTS
--      HOST_PREFIX: VARCHAR(16) -> 32 (1-up) -> 63 (7-up). Final is 63.
--      COMMENT added by 4-up. HOST_PREFIX_VALID_CHECK added by 7-up.
--      Note there is NO SEAT_USAGE_MODIFIED_TIME column - see contract
--      note 14; the chain never creates it.
---------------------------------------------------------------------------
BEGIN
  EXECUTE IMMEDIATE q'[
CREATE TABLE V2_ACCOUNTS (
    TSC_ACCOUNT_ID   VARCHAR2(255 CHAR) NOT NULL,
    DISPLAY_NAME     VARCHAR2(255 CHAR),
    DESCRIPTION      VARCHAR2(255 CHAR),
    -- contract note 2: jsonb -> native JSON (23ai)
    ACCOUNT_SETTINGS CLOB DEFAULT '{"syncUser": false, "childLimit": 0, "ownerLimit": 20, "accountType": "REGULAR", "siblingLimit": 0, "syncSubscription": false}' NOT NULL CHECK (ACCOUNT_SETTINGS IS JSON),
    CREATED_TIME     NUMBER(19) DEFAULT 0 NOT NULL,
    MODIFIED_TIME    NUMBER(19) DEFAULT 0 NOT NULL,
    -- contract note 10: TEXT[] -> nested table
    TAGS             CLOB CHECK (TAGS IS JSON),
    HOST_PREFIX      VARCHAR2(63 CHAR),
    PREFIX_ID        VARCHAR2(4 CHAR),
    -- contract note 22 / "COMMENT" is reserved
    "COMMENT"        VARCHAR2(255 CHAR),
    CONSTRAINT V2_ACCOUNTS_PKEY PRIMARY KEY (TSC_ACCOUNT_ID)
)
]';
EXCEPTION WHEN OTHERS THEN IF SQLCODE != -955 THEN RAISE; END IF;
END;
/

-- HOST_PREFIX / PREFIX_ID are "UNIQUE NULL" on Postgres. Under NULLS DISTINCT
-- any number of rows may leave them NULL; Oracle agrees here because each is a
-- SINGLE-column key, and Oracle exempts a row when EVERY key column is NULL -
-- which for a one-column key is the same rule. So a plain unique constraint is
-- correct; the CASE-expression index of contract note 20 (idm) is not needed.
BEGIN
  EXECUTE IMMEDIATE q'~
ALTER TABLE V2_ACCOUNTS ADD CONSTRAINT V2_ACCOUNTS_HOST_PREFIX_KEY UNIQUE (HOST_PREFIX)
~';
EXCEPTION WHEN OTHERS THEN IF SQLCODE NOT IN (-2261, -2264, -955) THEN RAISE; END IF;
END;
/
BEGIN
  EXECUTE IMMEDIATE q'~
ALTER TABLE V2_ACCOUNTS ADD CONSTRAINT V2_ACCOUNTS_PREFIX_ID_KEY UNIQUE (PREFIX_ID)
~';
EXCEPTION WHEN OTHERS THEN IF SQLCODE NOT IN (-2261, -2264, -955) THEN RAISE; END IF;
END;
/

-- 7-up: Postgres declares this NOT VALID (new rows enforced, existing rows not
-- re-checked). ENABLE NOVALIDATE is the exact Oracle equivalent. Contract note 22.
BEGIN
  EXECUTE IMMEDIATE q'~
ALTER TABLE V2_ACCOUNTS ADD CONSTRAINT HOST_PREFIX_VALID_CHECK
      CHECK (REGEXP_LIKE(HOST_PREFIX, '^[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?$')) ENABLE NOVALIDATE
~';
EXCEPTION WHEN OTHERS THEN IF SQLCODE NOT IN (-2264, -2261) THEN RAISE; END IF;
END;
/

---------------------------------------------------------------------------
-- 2.6  V2_USERS
---------------------------------------------------------------------------
BEGIN
  EXECUTE IMMEDIATE q'[
CREATE TABLE V2_USERS (
    USER_ENTITY_ID VARCHAR2(255 CHAR) NOT NULL,
    EMAIL          VARCHAR2(255 CHAR) NOT NULL,
    FIRSTNAME      VARCHAR2(255 CHAR),
    LASTNAME       VARCHAR2(255 CHAR),
    CREATED_DATE   NUMBER(19),
    MODIFIED_DATE  NUMBER(19),
    CREATED_BY     VARCHAR2(255 CHAR),
    MODIFIED_BY    VARCHAR2(255 CHAR),
    -- contract note 3: BYTEA -> CLOB (URL is text, not binary)
    ACTIVATION_URL CLOB,
    CONSTRAINT V2_USERS_PKEY PRIMARY KEY (USER_ENTITY_ID)
)
]';
EXCEPTION WHEN OTHERS THEN IF SQLCODE != -955 THEN RAISE; END IF;
END;
/

---------------------------------------------------------------------------
-- 2.7  V2_ACCOUNT_USER_DETAILS
--      5-up widens TIBCO_AUTHENTICATION_GROUP to TEXT; 17-up adds
--      TEAM_MEMBERSHIP.
---------------------------------------------------------------------------
-- NOTE the q'~...~' delimiter rather than the q'[...]' used elsewhere:
-- TEAM_MEMBERSHIP's DEFAULT '[]' contains the sequence ]' which would close a
-- q'[...]' literal early and silently truncate this CREATE TABLE mid-column.
BEGIN
  EXECUTE IMMEDIATE q'~
CREATE TABLE V2_ACCOUNT_USER_DETAILS (
    TSC_ACCOUNT_ID             VARCHAR2(255 CHAR) NOT NULL,
    USER_ENTITY_ID             VARCHAR2(255 CHAR) NOT NULL,
    EXTERNAL_ID                VARCHAR2(255 CHAR),
    ALLOW_TIBCO_AUTHENTICATION NUMBER(1),
    -- Postgres: VARCHAR(255) widened to TEXT; Oracle: VARCHAR2 to match string semantics
    TIBCO_AUTHENTICATION_GROUP VARCHAR2(4000 CHAR) DEFAULT '{}',
    USER_SETTINGS              CLOB DEFAULT '{"theme": "dark"}' NOT NULL CHECK (USER_SETTINGS IS JSON),
    STATUS                     VARCHAR2(255 CHAR) NOT NULL,
    TIME_STAMP                 NUMBER(19),
    LAST_LOGIN_DATE            NUMBER(19),
    -- 17-up
    TEAM_MEMBERSHIP            CLOB DEFAULT '[]' CHECK (TEAM_MEMBERSHIP IS JSON),
    CONSTRAINT V2_ACCOUNT_USER_DETAILS_PKEY PRIMARY KEY (TSC_ACCOUNT_ID, USER_ENTITY_ID),
    CONSTRAINT ACCOUNT_USER_ROLES_FK3 FOREIGN KEY (STATUS)         REFERENCES V2_STATUS(STATUS),
    CONSTRAINT ACCOUNT_USER_ROLES_FK0 FOREIGN KEY (TSC_ACCOUNT_ID) REFERENCES V2_ACCOUNTS(TSC_ACCOUNT_ID),
    CONSTRAINT ACCOUNT_USER_ROLES_FK2 FOREIGN KEY (USER_ENTITY_ID) REFERENCES V2_USERS(USER_ENTITY_ID)
)
~';
EXCEPTION WHEN OTHERS THEN IF SQLCODE != -955 THEN RAISE; END IF;
END;
/

---------------------------------------------------------------------------
-- 2.8  V2_TENANT_PLANS
---------------------------------------------------------------------------
BEGIN
  EXECUTE IMMEDIATE q'[
CREATE TABLE V2_TENANT_PLANS (
    TENANT_PLAN_ID      VARCHAR2(255 CHAR) NOT NULL,
    TENANT_ID           VARCHAR2(255 CHAR) NOT NULL,
    PLAN_ID             VARCHAR2(255 CHAR) NOT NULL,
    DISPLAY_NAME        VARCHAR2(255 CHAR) NOT NULL,
    CAPABILITIES        VARCHAR2(999 CHAR) NOT NULL,
    GRACE_PERIOD        NUMBER(19) DEFAULT 30 NOT NULL,
    ACCESS_GRACE_PERIOD NUMBER(19),
    CONSTRAINT V2_TENANT_PRODUCT_PLANS_PKEY        PRIMARY KEY (TENANT_PLAN_ID),
    CONSTRAINT V2_TENANT_PLANS_UNIQUE_CONSTRAINT   UNIQUE (TENANT_ID, PLAN_ID),
    CONSTRAINT TENANT_PRODUCT_PLANS FOREIGN KEY (TENANT_ID) REFERENCES V2_TENANTS(TENANT_ID)
)
]';
EXCEPTION WHEN OTHERS THEN IF SQLCODE != -955 THEN RAISE; END IF;
END;
/

---------------------------------------------------------------------------
-- 2.9  V3_DATA_PLANES
--      Created early because V2_SUBSCRIPTIONS' seed order and several later
--      tables reference it. Final state: 1-up columns, minus NAMESPACES
--      (dropped 22-up), plus CONTAINER_REGISTRY_CREDENTIAL (5-up),
--      OAUTH2_CREDENTIAL and CONNECTION_DETAILS (18-up), MONITORING_STATUS
--      (20-up).
---------------------------------------------------------------------------
BEGIN
  EXECUTE IMMEDIATE q'[
CREATE TABLE V3_DATA_PLANES (
    DP_ID                         VARCHAR2(255 CHAR) NOT NULL,
    NAME                          VARCHAR2(255 CHAR) NOT NULL,
    DESCRIPTION                   VARCHAR2(255 CHAR),
    HOST_CLOUD_TYPE               VARCHAR2(255 CHAR) NOT NULL,
    STATUS                        VARCHAR2(255 CHAR) NOT NULL,
    REGISTERED_REGION             VARCHAR2(255 CHAR),
    RUNNING_REGION                VARCHAR2(255 CHAR),
    CREATED_DATE                  NUMBER(19),
    MODIFIED_DATE                 NUMBER(19),
    CREATED_BY                    VARCHAR2(255 CHAR),
    MODIFIED_BY                   VARCHAR2(255 CHAR),
    TAGS                          CLOB CHECK (TAGS IS JSON),
    SUBSCRIPTION_ID               VARCHAR2(255 CHAR) NOT NULL,
    RESOURCE_INSTANCE_IDS         CLOB CHECK (RESOURCE_INSTANCE_IDS IS JSON),
    DP_CONFIG                     CLOB CHECK (DP_CONFIG IS JSON),
    EULA                          NUMBER(1),
    -- 5-up
    CONTAINER_REGISTRY_CREDENTIAL CLOB CHECK (CONTAINER_REGISTRY_CREDENTIAL IS JSON),
    -- 18-up
    OAUTH2_CREDENTIAL             CLOB,
    CONNECTION_DETAILS            CLOB CHECK (CONNECTION_DETAILS IS JSON),
    -- 20-up
    MONITORING_STATUS             VARCHAR2(255 CHAR),
    CONSTRAINT V3_DATA_PLANES_PKEY PRIMARY KEY (DP_ID)
)
]';
EXCEPTION WHEN OTHERS THEN IF SQLCODE != -955 THEN RAISE; END IF;
END;
/

---------------------------------------------------------------------------
-- 2.9a  V3_DATA_PLANES monitoring columns (24-up, 25-up)
---------------------------------------------------------------------------
-- The monitoring columns, as guarded ADDs right after the CREATE rather than in it, so a
-- re-apply over a schema that predates them gains them too. They sit HERE, not with the
-- rest of the monitoring columns further down, because objects created before that point
-- name them: V3_VIEW_DATA_PLANE_CAPABILITY_INSTANCES (4.10) reads CONNECTIVITY_STATUS,
-- and the column-scoped triggers in section 5 test MON_MESSAGE and CONNECTIVITY_STATUS.
BEGIN EXECUTE IMMEDIATE 'ALTER TABLE V3_DATA_PLANES ADD MON_LAST_STATUS_UPDATED NUMBER(19)';
EXCEPTION WHEN OTHERS THEN IF SQLCODE != -1430 THEN RAISE; END IF;
END;
/
BEGIN EXECUTE IMMEDIATE 'ALTER TABLE V3_DATA_PLANES ADD MON_MESSAGE CLOB';
EXCEPTION WHEN OTHERS THEN IF SQLCODE != -1430 THEN RAISE; END IF;
END;
/
-- Connectivity folded from the former MON_DP_CONNECTIVITY_STATUS table.
-- NUMBER(1) DEFAULT 0 = Oracle representation of BOOLEAN DEFAULT false.
BEGIN EXECUTE IMMEDIATE 'ALTER TABLE V3_DATA_PLANES ADD CONNECTIVITY_STATUS NUMBER(1) DEFAULT 0';
EXCEPTION WHEN OTHERS THEN IF SQLCODE != -1430 THEN RAISE; END IF;
END;
/
BEGIN EXECUTE IMMEDIATE 'ALTER TABLE V3_DATA_PLANES ADD CONNECTIVITY_STATUS_LAST_UPDATED NUMBER(19)';
EXCEPTION WHEN OTHERS THEN IF SQLCODE != -1430 THEN RAISE; END IF;
END;
/

---------------------------------------------------------------------------
-- 2.10  V2_SUBSCRIPTIONS
--       1-up adds HELM_REPO_PREFERENCE; 16-up adds the standalone UNIQUE on
--       SUBSCRIPTION_ID. That UNIQUE is load-bearing, not decorative: the
--       table's PK is (SUBSCRIPTION_ID, TENANT_PLAN_ID), so without it the
--       two FKs that reference V2_SUBSCRIPTIONS(SUBSCRIPTION_ID) -
--       V3_DATA_PLANE_LICENSE_ACTIVATIONS.FK_SUBSCRIPTION and
--       V3_FEATURE_INSTANCES_FK1 - would be illegal.
---------------------------------------------------------------------------
BEGIN
  EXECUTE IMMEDIATE q'[
CREATE TABLE V2_SUBSCRIPTIONS (
    SUBSCRIPTION_ID                VARCHAR2(255 CHAR) NOT NULL,
    SUBSCRIPTION_TYPE              VARCHAR2(255 CHAR) NOT NULL,
    TSC_ACCOUNT_ID                 VARCHAR2(255 CHAR) NOT NULL,
    TENANT_PLAN_ID                 VARCHAR2(255 CHAR) NOT NULL,
    -- contract note 3: TEXT -> CLOB
    SEATS                          CLOB NOT NULL,
    STATUS                         VARCHAR2(255 CHAR) NOT NULL,
    BUY_TIME                       NUMBER(19),
    EXPIRY_TIME                    NUMBER(19),
    EXPIRY_NOTIFICATION_TIME       NUMBER(19),
    GRACE_PERIOD_NOTIFICATION_TIME NUMBER(19),
    EXTERNAL_SUBSCRIPTION_ID       VARCHAR2(255 CHAR),
    MODIFIED_TIME                  NUMBER(19),
    CAPABILITIES                   VARCHAR2(999 CHAR) NOT NULL,
    CREATED_BY                     VARCHAR2(255 CHAR) NOT NULL,
    MODIFIED_BY                    VARCHAR2(255 CHAR) NOT NULL,
    CREATED_FOR                    VARCHAR2(255 CHAR) NOT NULL,
    MODIFIED_FOR                   VARCHAR2(255 CHAR) NOT NULL,
    PARENT_SUBSCRIPTION_ID         VARCHAR2(255 CHAR) DEFAULT NULL,
    END_OF_CONTRACT_TIME           NUMBER(19),
    "COMMENT"                      VARCHAR2(255 CHAR),
    SUBSCRIPTION_SOURCE            VARCHAR2(255 CHAR),
    START_OF_CONTRACT_TIME         NUMBER(19),
    RESOURCE_INSTANCE_IDS          CLOB CHECK (RESOURCE_INSTANCE_IDS IS JSON),
    CONTAINER_REGISTRY_CREDENTIAL  CLOB CHECK (CONTAINER_REGISTRY_CREDENTIAL IS JSON),
    -- 1-up: Postgres DEFAULT '' - see the empty-string note above
    HELM_REPO_PREFERENCE           VARCHAR2(255 CHAR),
    CONSTRAINT V2_SUBSCRIPTIONS_PKEY PRIMARY KEY (SUBSCRIPTION_ID, TENANT_PLAN_ID),
    -- 16-up
    CONSTRAINT V2_SUBSCRIPTIONS_SUBSCRIPTION_ID_KEY UNIQUE (SUBSCRIPTION_ID),
    CONSTRAINT SUBSCRIPTIONS_FK0 FOREIGN KEY (SUBSCRIPTION_TYPE) REFERENCES V2_EXTERNAL_ACCOUNT_TYPES(EXTERNAL_ACCOUNT_TYPE),
    CONSTRAINT SUBSCRIPTIONS_FK1 FOREIGN KEY (TSC_ACCOUNT_ID)    REFERENCES V2_ACCOUNTS(TSC_ACCOUNT_ID),
    CONSTRAINT SUBSCRIPTIONS_FK2 FOREIGN KEY (TENANT_PLAN_ID)    REFERENCES V2_TENANT_PLANS(TENANT_PLAN_ID),
    CONSTRAINT SUBSCRIPTIONS_FK3 FOREIGN KEY (STATUS)            REFERENCES V2_STATUS(STATUS)
)
]';
EXCEPTION WHEN OTHERS THEN IF SQLCODE != -955 THEN RAISE; END IF;
END;
/

---------------------------------------------------------------------------
-- 2.11  V2_ACCOUNTS_RESOURCES_QUOTA
---------------------------------------------------------------------------
BEGIN
  EXECUTE IMMEDIATE q'[
CREATE TABLE V2_ACCOUNTS_RESOURCES_QUOTA (
    TSC_ACCOUNT_ID  VARCHAR2(255 CHAR) NOT NULL,
    SUBSCRIPTION_ID VARCHAR2(255 CHAR) NOT NULL,
    TENANT_ID       VARCHAR2(255 CHAR) NOT NULL,
    REGION          VARCHAR2(255 CHAR),
    ID              NUMBER(10) NOT NULL,
    SOFT_LIMIT      NUMBER(10) NOT NULL,
    CREATED_TIME    NUMBER(19) NOT NULL,
    MODIFIED_TIME   NUMBER(19),
    CREATED_BY      VARCHAR2(255 CHAR) NOT NULL,
    MODIFIED_BY     VARCHAR2(255 CHAR),
    CONSTRAINT V2_ACCOUNTS_RESOURCES_QUOTA_PK UNIQUE (TSC_ACCOUNT_ID, SUBSCRIPTION_ID, TENANT_ID, ID, REGION)
)
]';
EXCEPTION WHEN OTHERS THEN IF SQLCODE != -955 THEN RAISE; END IF;
END;
/

-- NULLS DISTINCT divergence (idm contract note 20). REGION is the only
-- nullable column in this key. Postgres exempts a row from the constraint when
-- REGION IS NULL, so several rows may share the other four columns; Oracle
-- would reject the second one with ORA-00001. The unique CONSTRAINT above is
-- therefore replaced by a function-based unique INDEX that collapses EVERY key
-- column to NULL when REGION IS NULL, so Oracle leaves such rows out of the
-- index entirely and enforces nothing for them - reproducing Postgres exactly.
BEGIN
  EXECUTE IMMEDIATE q'~
ALTER TABLE V2_ACCOUNTS_RESOURCES_QUOTA DROP CONSTRAINT V2_ACCOUNTS_RESOURCES_QUOTA_PK
~';
EXCEPTION WHEN OTHERS THEN IF SQLCODE != -2443 THEN RAISE; END IF;
END;
/
BEGIN
  EXECUTE IMMEDIATE q'[
CREATE UNIQUE INDEX V2_ACCOUNTS_RESOURCES_QUOTA_PK ON V2_ACCOUNTS_RESOURCES_QUOTA (
      CASE WHEN REGION IS NULL THEN NULL ELSE TSC_ACCOUNT_ID  END,
      CASE WHEN REGION IS NULL THEN NULL ELSE SUBSCRIPTION_ID END,
      CASE WHEN REGION IS NULL THEN NULL ELSE TENANT_ID       END,
      CASE WHEN REGION IS NULL THEN NULL ELSE ID              END,
      CASE WHEN REGION IS NULL THEN NULL ELSE REGION          END)
]';
EXCEPTION WHEN OTHERS THEN IF SQLCODE != -955 THEN RAISE; END IF;
END;
/

---------------------------------------------------------------------------
-- 2.12  V2_ARCHIVED_INVITE_HISTORY
--       1-up creates this table, DROPs it unconditionally, and recreates it
--       with ALLOW_TIBCO_AUTHENTICATION added. Only the second form exists.
---------------------------------------------------------------------------
BEGIN
  EXECUTE IMMEDIATE q'[
CREATE TABLE V2_ARCHIVED_INVITE_HISTORY (
    INVITE_ID                  VARCHAR2(255 CHAR) NOT NULL,
    STATUS                     VARCHAR2(255 CHAR) NOT NULL,
    SUBSCRIPTION_ID            VARCHAR2(255 CHAR),
    TSC_ACCOUNT_ID             VARCHAR2(255 CHAR) NOT NULL,
    RECEIVER_USER_ENTITY_ID    VARCHAR2(255 CHAR) NOT NULL,
    SENDER_USER_ENTITY_ID      VARCHAR2(255 CHAR) NOT NULL,
    REVOKED_TIME_STAMP         NUMBER(19),
    PERMISSIONS                CLOB NOT NULL CHECK (PERMISSIONS IS JSON),
    CREATED_TIME               NUMBER(19) NOT NULL,
    MODIFIED_TIME              NUMBER(19),
    CREATED_BY                 VARCHAR2(255 CHAR) NOT NULL,
    MODIFIED_BY                VARCHAR2(255 CHAR) NOT NULL,
    ALLOW_TIBCO_AUTHENTICATION NUMBER(1),
    ARCHIVED_TIME_STAMP        NUMBER(19) DEFAULT ROUND((CAST(SYS_EXTRACT_UTC(SYSTIMESTAMP) AS DATE) - DATE '1970-01-01') * 86400),
    CONSTRAINT V2_ARCHIVED_INVITE_HISTORY_PKEY1 PRIMARY KEY (INVITE_ID)
)
]';
EXCEPTION WHEN OTHERS THEN IF SQLCODE != -955 THEN RAISE; END IF;
END;
/

---------------------------------------------------------------------------
-- 2.13  V2_ARCHIVED_RAW_SUBSCRIPTIONS   - DECOMMISSIONED (Postgres 25-up, PCP-10543)
--       The raw-subscription / raw-user feature was removed; this table is no
--       longer created. The guarded DROP in the tail section retires it from
--       any schema an earlier 26-up already created it in.
---------------------------------------------------------------------------

---------------------------------------------------------------------------
-- 2.14  V2_ARCHIVED_RAW_USERS   - DECOMMISSIONED (Postgres 25-up, PCP-10543)
--       The raw-subscription / raw-user feature was removed; this table is no
--       longer created. The guarded DROP in the tail section retires it from
--       any schema an earlier 26-up already created it in.
---------------------------------------------------------------------------

---------------------------------------------------------------------------
-- 2.15  V2_ARCHIVED_SUBSCRIPTION_REQUESTS
---------------------------------------------------------------------------
BEGIN
  EXECUTE IMMEDIATE q'[
CREATE TABLE V2_ARCHIVED_SUBSCRIPTION_REQUESTS (
    TSC_ACCOUNT_ID           VARCHAR2(255 CHAR) NOT NULL,
    REQUESTER_USER_ENTITY_ID VARCHAR2(255 CHAR) NOT NULL,
    SUBSCRIPTION_TYPE        VARCHAR2(255 CHAR) NOT NULL,
    REGION                   VARCHAR2(255 CHAR) NOT NULL,
    STATUS                   VARCHAR2(255 CHAR) NOT NULL,
    CREATED_TIME             NUMBER(19) NOT NULL,
    MODIFIED_TIME            NUMBER(19) NOT NULL,
    TSD_TICKET_URL           CLOB,
    ARCHIVED_TIME_STAMP      NUMBER(19) DEFAULT ROUND((CAST(SYS_EXTRACT_UTC(SYSTIMESTAMP) AS DATE) - DATE '1970-01-01') * 86400)
)
]';
EXCEPTION WHEN OTHERS THEN IF SQLCODE != -955 THEN RAISE; END IF;
END;
/

---------------------------------------------------------------------------
-- 2.16  V2_ARCHIVED_SUBSCRIPTIONS   (1-up adds HELM_REPO_PREFERENCE)
---------------------------------------------------------------------------
BEGIN
  EXECUTE IMMEDIATE q'[
CREATE TABLE V2_ARCHIVED_SUBSCRIPTIONS (
    SUBSCRIPTION_ID                VARCHAR2(255 CHAR) NOT NULL,
    SUBSCRIPTION_TYPE              VARCHAR2(255 CHAR) NOT NULL,
    TSC_ACCOUNT_ID                 VARCHAR2(255 CHAR) NOT NULL,
    TENANT_PLAN_ID                 VARCHAR2(255 CHAR) NOT NULL,
    SEATS                          CLOB NOT NULL,
    STATUS                         VARCHAR2(255 CHAR) NOT NULL,
    BUY_TIME                       NUMBER(19),
    EXPIRY_TIME                    NUMBER(19),
    EXPIRY_NOTIFICATION_TIME       NUMBER(19),
    GRACE_PERIOD_NOTIFICATION_TIME NUMBER(19),
    EXTERNAL_SUBSCRIPTION_ID       VARCHAR2(255 CHAR),
    MODIFIED_TIME                  NUMBER(19) NOT NULL,
    CAPABILITIES                   VARCHAR2(999 CHAR) NOT NULL,
    CREATED_BY                     VARCHAR2(255 CHAR) DEFAULT 'system' NOT NULL,
    MODIFIED_BY                    VARCHAR2(255 CHAR) DEFAULT 'system' NOT NULL,
    CREATED_FOR                    VARCHAR2(255 CHAR) DEFAULT 'system' NOT NULL,
    MODIFIED_FOR                   VARCHAR2(255 CHAR) DEFAULT 'system' NOT NULL,
    PARENT_SUBSCRIPTION_ID         VARCHAR2(255 CHAR) DEFAULT NULL,
    END_OF_CONTRACT_TIME           NUMBER(19),
    "COMMENT"                      VARCHAR2(255 CHAR),
    ARCHIVED_TIME_STAMP            NUMBER(19) DEFAULT ROUND((CAST(SYS_EXTRACT_UTC(SYSTIMESTAMP) AS DATE) - DATE '1970-01-01') * 86400),
    SUBSCRIPTION_SOURCE            VARCHAR2(255 CHAR),
    START_OF_CONTRACT_TIME         NUMBER(19),
    RESOURCE_INSTANCE_IDS          CLOB CHECK (RESOURCE_INSTANCE_IDS IS JSON),
    CONTAINER_REGISTRY_CREDENTIAL  CLOB CHECK (CONTAINER_REGISTRY_CREDENTIAL IS JSON),
    HELM_REPO_PREFERENCE           VARCHAR2(255 CHAR)
)
]';
EXCEPTION WHEN OTHERS THEN IF SQLCODE != -955 THEN RAISE; END IF;
END;
/

---------------------------------------------------------------------------
-- 2.17  V2_EULA_STATUS
---------------------------------------------------------------------------
BEGIN
  EXECUTE IMMEDIATE q'[
CREATE TABLE V2_EULA_STATUS (
    USER_ENTITY_ID VARCHAR2(255 CHAR) NOT NULL,
    TENANT_ID      VARCHAR2(255 CHAR) NOT NULL,
    TIME_STAMP     NUMBER(19) NOT NULL,
    CONSTRAINT V2_EULA_STATUS_PKEY PRIMARY KEY (USER_ENTITY_ID, TENANT_ID),
    CONSTRAINT V2_EULA_STATUS_FK0  FOREIGN KEY (USER_ENTITY_ID) REFERENCES V2_USERS(USER_ENTITY_ID),
    CONSTRAINT V2_EULA_STATUS_FK1  FOREIGN KEY (TENANT_ID)      REFERENCES V2_TENANTS(TENANT_ID)
)
]';
EXCEPTION WHEN OTHERS THEN IF SQLCODE != -955 THEN RAISE; END IF;
END;
/

---------------------------------------------------------------------------
-- 2.18  V2_EXTERNAL_ACCOUNTS
---------------------------------------------------------------------------
BEGIN
  EXECUTE IMMEDIATE q'[
CREATE TABLE V2_EXTERNAL_ACCOUNTS (
    TSC_ACCOUNT_ID        VARCHAR2(255 CHAR) NOT NULL,
    EXTERNAL_ACCOUNT_TYPE VARCHAR2(255 CHAR) NOT NULL,
    EXTERNAL_ACCOUNT_ID   VARCHAR2(255 CHAR) NOT NULL,
    CREATED_TIME          NUMBER(19),
    MODIFIED_TIME         NUMBER(19),
    CREATED_BY            VARCHAR2(255 CHAR),
    MODIFIED_BY           VARCHAR2(255 CHAR),
    "COMMENT"             VARCHAR2(255 CHAR),
    CONSTRAINT V2_EXTERNAL_ACCOUNTS_PKEY PRIMARY KEY (TSC_ACCOUNT_ID, EXTERNAL_ACCOUNT_TYPE),
    CONSTRAINT EXTERNAL_ACCOUNTS_FK0 FOREIGN KEY (TSC_ACCOUNT_ID)        REFERENCES V2_ACCOUNTS(TSC_ACCOUNT_ID),
    CONSTRAINT EXTERNAL_ACCOUNTS_FK1 FOREIGN KEY (EXTERNAL_ACCOUNT_TYPE) REFERENCES V2_EXTERNAL_ACCOUNT_TYPES(EXTERNAL_ACCOUNT_TYPE)
)
]';
EXCEPTION WHEN OTHERS THEN IF SQLCODE != -955 THEN RAISE; END IF;
END;
/

---------------------------------------------------------------------------
-- 2.19  V2_EXTERNAL_LDAPS
---------------------------------------------------------------------------
BEGIN
  EXECUTE IMMEDIATE q'[
CREATE TABLE V2_EXTERNAL_LDAPS (
    TSC_ACCOUNT_ID             VARCHAR2(255 CHAR) NOT NULL,
    STATUS                     VARCHAR2(255 CHAR) NOT NULL,
    LAST_MODIFIED_TIME         NUMBER(19) NOT NULL,
    DOMAIN_NAME                VARCHAR2(255 CHAR) NOT NULL,
    TYPE                       VARCHAR2(5 CHAR) NOT NULL,
    REQUESTER                  VARCHAR2(255 CHAR) NOT NULL,
    ACTOR                      VARCHAR2(255 CHAR),
    DB_OPERATION               VARCHAR2(20 CHAR),
    "COMMENT"                  VARCHAR2(255 CHAR),
    DOMAIN_VERIFICATION_METHOD VARCHAR2(255 CHAR) DEFAULT 'MANUAL',
    DOMAIN_VERIFICATION_CODE   VARCHAR2(255 CHAR),
    LEGALLY_ACCEPTED_BY        VARCHAR2(255 CHAR),
    CONSTRAINT V2_EXTERNAL_LDAPS_PKEY PRIMARY KEY (TSC_ACCOUNT_ID, REQUESTER, TYPE),
    CONSTRAINT EXTERNAL_LDAPS_FK0   FOREIGN KEY (TSC_ACCOUNT_ID)      REFERENCES V2_ACCOUNTS(TSC_ACCOUNT_ID),
    CONSTRAINT V2_EXTERNAL_LDAPS_FK0 FOREIGN KEY (REQUESTER)           REFERENCES V2_USERS(USER_ENTITY_ID),
    CONSTRAINT V2_EXTERNAL_LDAPS_FK1 FOREIGN KEY (LEGALLY_ACCEPTED_BY) REFERENCES V2_USERS(USER_ENTITY_ID)
)
]';
EXCEPTION WHEN OTHERS THEN IF SQLCODE != -955 THEN RAISE; END IF;
END;
/

BEGIN
  EXECUTE IMMEDIATE q'[CREATE INDEX V2_EXTERNAL_LDAPS_LOWER_IDX ON V2_EXTERNAL_LDAPS (LOWER(DOMAIN_NAME))]';
EXCEPTION WHEN OTHERS THEN IF SQLCODE != -955 THEN RAISE; END IF;
END;
/

---------------------------------------------------------------------------
-- 2.20  V2_INVITE_HISTORY
---------------------------------------------------------------------------
BEGIN
  EXECUTE IMMEDIATE q'[
CREATE TABLE V2_INVITE_HISTORY (
    INVITE_ID               VARCHAR2(255 CHAR) NOT NULL,
    STATUS                  VARCHAR2(255 CHAR) NOT NULL,
    SUBSCRIPTION_ID         VARCHAR2(255 CHAR),
    TSC_ACCOUNT_ID          VARCHAR2(255 CHAR) NOT NULL,
    RECEIVER_USER_ENTITY_ID VARCHAR2(255 CHAR) NOT NULL,
    SENDER_USER_ENTITY_ID   VARCHAR2(255 CHAR) NOT NULL,
    REVOKED_TIME_STAMP      NUMBER(19),
    PERMISSIONS             CLOB NOT NULL CHECK (PERMISSIONS IS JSON),
    CREATED_TIME            NUMBER(19) NOT NULL,
    MODIFIED_TIME           NUMBER(19),
    CREATED_BY              VARCHAR2(255 CHAR) NOT NULL,
    MODIFIED_BY             VARCHAR2(255 CHAR) NOT NULL,
    CONSTRAINT V2_INVITE_HISTORY_PKEY PRIMARY KEY (INVITE_ID),
    CONSTRAINT INVITE_HISTORY_FK0 FOREIGN KEY (STATUS)                  REFERENCES V2_STATUS(STATUS),
    CONSTRAINT INVITE_HISTORY_FK1 FOREIGN KEY (TSC_ACCOUNT_ID)          REFERENCES V2_ACCOUNTS(TSC_ACCOUNT_ID),
    CONSTRAINT INVITE_HISTORY_FK2 FOREIGN KEY (RECEIVER_USER_ENTITY_ID) REFERENCES V2_USERS(USER_ENTITY_ID)
)
]';
EXCEPTION WHEN OTHERS THEN IF SQLCODE != -955 THEN RAISE; END IF;
END;
/

---------------------------------------------------------------------------
-- 2.21  V2_PUBLISHED_API_ACCESS
---------------------------------------------------------------------------
BEGIN
  EXECUTE IMMEDIATE q'[
CREATE TABLE V2_PUBLISHED_API_ACCESS (
    TSC_ACCOUNT_ID VARCHAR2(255 CHAR) NOT NULL,
    STATUS         VARCHAR2(255 CHAR) NOT NULL,
    ACTION_TIME    NUMBER(19),
    CONSTRAINT V2_PUBLISHED_API_ACCESS_PKEY PRIMARY KEY (TSC_ACCOUNT_ID),
    CONSTRAINT PUBLISHED_API_ACCESS_FK0 FOREIGN KEY (TSC_ACCOUNT_ID) REFERENCES V2_ACCOUNTS(TSC_ACCOUNT_ID),
    CONSTRAINT PUBLISHED_API_ACCESS_FK1 FOREIGN KEY (STATUS)         REFERENCES V2_STATUS(STATUS)
)
]';
EXCEPTION WHEN OTHERS THEN IF SQLCODE != -955 THEN RAISE; END IF;
END;
/

---------------------------------------------------------------------------
-- 2.22  V2_RAW_SUBSCRIPTIONS   - DECOMMISSIONED (Postgres 25-up, PCP-10543)
--       The raw-subscription / raw-user feature was removed; this table is no
--       longer created. The guarded DROP in the tail section retires it from
--       any schema an earlier 26-up already created it in.
---------------------------------------------------------------------------

---------------------------------------------------------------------------
-- 2.23  V2_RAW_USERS   - DECOMMISSIONED (Postgres 25-up, PCP-10543)
--       The raw-subscription / raw-user feature was removed; this table is no
--       longer created. The guarded DROP in the tail section retires it from
--       any schema an earlier 26-up already created it in.
---------------------------------------------------------------------------

---------------------------------------------------------------------------
-- 2.24  V2_RESOURCES   (SERIAL -> identity, contract note 4)
---------------------------------------------------------------------------
BEGIN
  EXECUTE IMMEDIATE q'[
CREATE TABLE V2_RESOURCES (
    ID            NUMBER(10) GENERATED BY DEFAULT AS IDENTITY NOT NULL,
    TENANT_ID     VARCHAR2(255 CHAR) NOT NULL,
    RESOURCE_NAME VARCHAR2(255 CHAR) NOT NULL,
    SOFT_LIMIT    NUMBER(10) NOT NULL,
    HARD_LIMIT    NUMBER(10) NOT NULL,
    MODIFIED_TIME NUMBER(19),
    MODIFIED_BY   VARCHAR2(255 CHAR),
    SCOPE         VARCHAR2(255 CHAR) NOT NULL,
    CONSTRAINT V2_RESOURCES_PK UNIQUE (ID)
)
]';
EXCEPTION WHEN OTHERS THEN IF SQLCODE != -955 THEN RAISE; END IF;
END;
/

---------------------------------------------------------------------------
-- 2.25  V2_SERVICE_ACCOUNTS
---------------------------------------------------------------------------
BEGIN
  EXECUTE IMMEDIATE q'[
CREATE TABLE V2_SERVICE_ACCOUNTS (
    USER_ENTITY_ID VARCHAR2(255 CHAR) NOT NULL,
    TSC_ACCOUNT_ID VARCHAR2(255 CHAR) NOT NULL,
    ACCESS_WEB_UI  NUMBER(1),
    CREATED_BY     VARCHAR2(255 CHAR),
    MODIFIED_BY    VARCHAR2(255 CHAR),
    CREATED_TIME   NUMBER(19),
    MODIFIED_TIME  NUMBER(19),
    "COMMENT"      VARCHAR2(255 CHAR),
    CONSTRAINT V2_SERVICE_ACCOUNTS_PKEY PRIMARY KEY (USER_ENTITY_ID, TSC_ACCOUNT_ID),
    CONSTRAINT SERVICE_ACCOUNTS_FK0 FOREIGN KEY (USER_ENTITY_ID) REFERENCES V2_USERS(USER_ENTITY_ID),
    CONSTRAINT SERVICE_ACCOUNTS_FK1 FOREIGN KEY (TSC_ACCOUNT_ID) REFERENCES V2_ACCOUNTS(TSC_ACCOUNT_ID)
)
]';
EXCEPTION WHEN OTHERS THEN IF SQLCODE != -955 THEN RAISE; END IF;
END;
/

---------------------------------------------------------------------------
-- 2.26  V2_SUBSCRIPTION_REQUESTS
---------------------------------------------------------------------------
BEGIN
  EXECUTE IMMEDIATE q'[
CREATE TABLE V2_SUBSCRIPTION_REQUESTS (
    TSC_ACCOUNT_ID           VARCHAR2(255 CHAR) NOT NULL,
    REQUESTER_USER_ENTITY_ID VARCHAR2(255 CHAR) NOT NULL,
    SUBSCRIPTION_TYPE        VARCHAR2(255 CHAR) NOT NULL,
    REGION                   VARCHAR2(255 CHAR) NOT NULL,
    STATUS                   VARCHAR2(255 CHAR) NOT NULL,
    CREATED_TIME             NUMBER(19) NOT NULL,
    MODIFIED_TIME            NUMBER(19) NOT NULL,
    TSD_TICKET_URL           CLOB,
    CONSTRAINT V2_SUBSCRIPTION_REQUESTS_PKEY PRIMARY KEY (TSC_ACCOUNT_ID, REGION),
    CONSTRAINT SUBSCRIPTION_REQUESTS_FK0 FOREIGN KEY (SUBSCRIPTION_TYPE)        REFERENCES V2_EXTERNAL_ACCOUNT_TYPES(EXTERNAL_ACCOUNT_TYPE),
    CONSTRAINT SUBSCRIPTION_REQUESTS_FK1 FOREIGN KEY (REQUESTER_USER_ENTITY_ID) REFERENCES V2_USERS(USER_ENTITY_ID),
    CONSTRAINT SUBSCRIPTION_REQUESTS_FK2 FOREIGN KEY (TSC_ACCOUNT_ID)           REFERENCES V2_ACCOUNTS(TSC_ACCOUNT_ID)
)
]';
EXCEPTION WHEN OTHERS THEN IF SQLCODE != -955 THEN RAISE; END IF;
END;
/

---------------------------------------------------------------------------
-- 2.27  V2_TENANT_STATUS
---------------------------------------------------------------------------
BEGIN
  EXECUTE IMMEDIATE q'[
CREATE TABLE V2_TENANT_STATUS (
    TENANT_ID VARCHAR2(255 CHAR) NOT NULL,
    REGION    VARCHAR2(255 CHAR) NOT NULL,
    STATUS    VARCHAR2(255 CHAR) NOT NULL,
    CONSTRAINT V2_TENANT_STATUS_PKEY PRIMARY KEY (TENANT_ID, REGION),
    CONSTRAINT V2_TENANT_STATUS_FK0  FOREIGN KEY (TENANT_ID) REFERENCES V2_TENANTS(TENANT_ID)
)
]';
EXCEPTION WHEN OTHERS THEN IF SQLCODE != -955 THEN RAISE; END IF;
END;
/

---------------------------------------------------------------------------
-- 2.28  V2_TENANTS_ACCESS_SETTINGS
--       Deliberately keyless on Postgres too - a single-row settings table,
--       seeded only "WHERE NOT EXISTS (SELECT * FROM ...)".
---------------------------------------------------------------------------
BEGIN
  EXECUTE IMMEDIATE q'[
CREATE TABLE V2_TENANTS_ACCESS_SETTINGS (
    ACCESS_SETTINGS CLOB NOT NULL CHECK (ACCESS_SETTINGS IS JSON)
)
]';
EXCEPTION WHEN OTHERS THEN IF SQLCODE != -955 THEN RAISE; END IF;
END;
/

---------------------------------------------------------------------------
-- 2.29  V2_WHITELIST_CIDRS
---------------------------------------------------------------------------
BEGIN
  EXECUTE IMMEDIATE q'[
CREATE TABLE V2_WHITELIST_CIDRS (
    SUBSCRIPTION_ID VARCHAR2(255 CHAR) NOT NULL,
    REGION          VARCHAR2(255 CHAR) NOT NULL,
    CIDR_ADDR       CLOB CHECK (CIDR_ADDR IS JSON),
    CREATED_TIME    NUMBER(19) DEFAULT ROUND((CAST(SYS_EXTRACT_UTC(SYSTIMESTAMP) AS DATE) - DATE '1970-01-01') * 86400) NOT NULL,
    MODIFIED_TIME   NUMBER(19),
    CREATED_BY      VARCHAR2(255 CHAR) NOT NULL,
    MODIFIED_BY     VARCHAR2(255 CHAR),
    CONSTRAINT V2_WHITELIST_CIDRS_PK        UNIQUE (SUBSCRIPTION_ID, REGION)
)
]';
EXCEPTION WHEN OTHERS THEN IF SQLCODE != -955 THEN RAISE; END IF;
END;
/

---------------------------------------------------------------------------
-- 2.30  V3_CAPABILITY_METADATA
--       3-up re-keys this to (CAPABILITY_ID, CAPABILITY_TYPE) and DROPS the
--       VERSION and PACKAGE columns outright, so neither appears here.
--       DESCRIPTION is 300, widened by the ALTER later in 1-up.
---------------------------------------------------------------------------
BEGIN
  EXECUTE IMMEDIATE q'[
CREATE TABLE V3_CAPABILITY_METADATA (
    CAPABILITY_ID   VARCHAR2(255 CHAR) NOT NULL,
    DISPLAY_NAME    VARCHAR2(255 CHAR) NOT NULL,
    DESCRIPTION     VARCHAR2(300 CHAR),
    "COMMENT"       VARCHAR2(255 CHAR),
    CAPABILITY_TYPE VARCHAR2(255 CHAR) DEFAULT 'PLATFORM' NOT NULL,
    CREATED_TIME    NUMBER(19),
    MODIFIED_TIME   NUMBER(19),
    CREATED_BY      VARCHAR2(255 CHAR),
    MODIFIED_BY     VARCHAR2(255 CHAR),
    CONSTRAINT V3_CAPABILITY_METADATA_PKEY PRIMARY KEY (CAPABILITY_ID, CAPABILITY_TYPE)
)
]';
EXCEPTION WHEN OTHERS THEN IF SQLCODE != -955 THEN RAISE; END IF;
END;
/

---------------------------------------------------------------------------
-- 2.31  V3_CAPABILITY_INSTANCES
--       Final PK is 21-up's (CAPABILITY_INSTANCE_ID, CAPABILITY_ID, VERSION,
--       DP_ID) - NAMESPACE was in the 1-up PK but 22-up drops the column.
--       FK0 is 3-up's two-column form.
--       VERSION changed to VARCHAR2(255 CHAR) (contract note 12) so it can
--       participate in the PK.
--       CAPABILITY_INSTANCE_ID keeps NOT NULL but LOSES its "DEFAULT ''" -
--       see the empty-string note at the top of section 2.
---------------------------------------------------------------------------
BEGIN
  EXECUTE IMMEDIATE q'[
CREATE TABLE V3_CAPABILITY_INSTANCES (
    CAPABILITY_ID                   VARCHAR2(255 CHAR) NOT NULL,
    DP_ID                           VARCHAR2(255 CHAR) NOT NULL,
    VERSION                         VARCHAR2(255 CHAR) NOT NULL,
    STATUS                          VARCHAR2(255 CHAR) NOT NULL,
    REGION                          VARCHAR2(255 CHAR),
    CREATED_TIME                    NUMBER(19),
    MODIFIED_TIME                   NUMBER(19),
    CREATED_BY                      VARCHAR2(255 CHAR),
    MODIFIED_BY                     VARCHAR2(255 CHAR),
    TAGS                            CLOB CHECK (TAGS IS JSON),
    CAPABILITY_INSTANCE_ID          VARCHAR2(255 CHAR) NOT NULL,
    CAPABILITY_INSTANCE_NAME        VARCHAR2(255 CHAR),
    CAPABILITY_INSTANCE_DESCRIPTION VARCHAR2(255 CHAR),
    CONCRETE_RECIPE                 CLOB DEFAULT '{}' NOT NULL CHECK (CONCRETE_RECIPE IS JSON),
    RESOURCE_INSTANCE_IDS           CLOB CHECK (RESOURCE_INSTANCE_IDS IS JSON),
    EULA                            NUMBER(1),
    CAPABILITY_TYPE                 VARCHAR2(255 CHAR) NOT NULL,
    -- 3-up
    CAPABILITY_INSTANCE_METADATA    CLOB DEFAULT '{}' NOT NULL CHECK (CAPABILITY_INSTANCE_METADATA IS JSON),
    -- 20-up
    MONITORING_STATUS               VARCHAR2(255 CHAR),
    CONSTRAINT V3_CAPABILITY_INSTANCES_PKEY PRIMARY KEY (CAPABILITY_INSTANCE_ID, CAPABILITY_ID, VERSION, DP_ID),
    CONSTRAINT V3_CAPABILITY_INSTANCES_FK0 FOREIGN KEY (CAPABILITY_ID, CAPABILITY_TYPE) REFERENCES V3_CAPABILITY_METADATA(CAPABILITY_ID, CAPABILITY_TYPE),
    CONSTRAINT V3_CAPABILITY_INSTANCES_FK1 FOREIGN KEY (DP_ID) REFERENCES V3_DATA_PLANES(DP_ID)
)
]';
EXCEPTION WHEN OTHERS THEN IF SQLCODE != -955 THEN RAISE; END IF;
END;
/

---------------------------------------------------------------------------
-- 2.31a  V3_CAPABILITY_INSTANCES monitoring columns (24-up)
---------------------------------------------------------------------------
-- Added here for the same reason as 2.9a: the column-scoped triggers in section 5 test MON_MESSAGE.
BEGIN EXECUTE IMMEDIATE 'ALTER TABLE V3_CAPABILITY_INSTANCES ADD MON_LAST_STATUS_UPDATED NUMBER(19)';
EXCEPTION WHEN OTHERS THEN IF SQLCODE != -1430 THEN RAISE; END IF;
END;
/
BEGIN EXECUTE IMMEDIATE 'ALTER TABLE V3_CAPABILITY_INSTANCES ADD MON_MESSAGE CLOB';
EXCEPTION WHEN OTHERS THEN IF SQLCODE != -1430 THEN RAISE; END IF;
END;
/

---------------------------------------------------------------------------
-- 2.32  V3_APPS
--       NAMESPACE dropped by 22-up, which also takes V3_APPS_UNIQUE_NAME
--       with it (the constraint included NAMESPACE), so no UNIQUE here.
---------------------------------------------------------------------------
BEGIN
  EXECUTE IMMEDIATE q'[
CREATE TABLE V3_APPS (
    APP_ID                 VARCHAR2(255 CHAR) NOT NULL,
    APP_NAME               VARCHAR2(255 CHAR) NOT NULL,
    APP_VERSION            CLOB               NOT NULL CHECK (APP_VERSION IS JSON),
    CAPABILITY_INSTANCE_ID VARCHAR2(255 CHAR) NOT NULL,
    CAPABILITY_ID          VARCHAR2(255 CHAR) NOT NULL,
    CAPABILITY_VERSION     CLOB               NOT NULL CHECK (CAPABILITY_VERSION IS JSON),
    DP_ID                  VARCHAR2(255 CHAR) NOT NULL,
    STATE                  VARCHAR2(255 CHAR) NOT NULL,
    TAGS                   CLOB CHECK (TAGS IS JSON),
    CREATED_TIME           NUMBER(19),
    MODIFIED_TIME          NUMBER(19),
    CREATED_BY             VARCHAR2(255 CHAR),
    MODIFIED_BY            VARCHAR2(255 CHAR),
    EULA                   NUMBER(1),
    -- 3-up
    APP_DESCRIPTION        VARCHAR2(255 CHAR),
    -- 4-up
    RESOURCE_INSTANCE_IDS  CLOB CHECK (RESOURCE_INSTANCE_IDS IS JSON),
    -- 7-up
    APP_LINKS              CLOB CHECK (APP_LINKS IS JSON),
    -- 18-up
    DESIRED_REPLICAS       NUMBER(10),
    CONSTRAINT V3_APPS_PKEY PRIMARY KEY (APP_ID, DP_ID, CAPABILITY_INSTANCE_ID)
)
]';
EXCEPTION WHEN OTHERS THEN IF SQLCODE != -955 THEN RAISE; END IF;
END;
/

---------------------------------------------------------------------------
-- 2.32a V3_APPS replica status columns (26-up, PCP-22185)
---------------------------------------------------------------------------
-- The agent-reported replica counts, restarts and failure reason, as guarded ADDs right after
-- the CREATE rather than in it, so a re-apply over a schema that predates them gains them too.
-- They sit HERE because V3_VIEW_APPS_ON_SUBSCRIPTIONS (4.13) selects them.
-- INT DEFAULT 0 -> NUMBER(10) DEFAULT 0, the same mapping as DESIRED_REPLICAS; REASON is
-- VARCHAR(512) -> VARCHAR2(512 CHAR).
BEGIN EXECUTE IMMEDIATE 'ALTER TABLE V3_APPS ADD READY_REPLICAS NUMBER(10) DEFAULT 0';
EXCEPTION WHEN OTHERS THEN IF SQLCODE != -1430 THEN RAISE; END IF;
END;
/
BEGIN EXECUTE IMMEDIATE 'ALTER TABLE V3_APPS ADD AVAILABLE_REPLICAS NUMBER(10) DEFAULT 0';
EXCEPTION WHEN OTHERS THEN IF SQLCODE != -1430 THEN RAISE; END IF;
END;
/
BEGIN EXECUTE IMMEDIATE 'ALTER TABLE V3_APPS ADD UNAVAILABLE_REPLICAS NUMBER(10) DEFAULT 0';
EXCEPTION WHEN OTHERS THEN IF SQLCODE != -1430 THEN RAISE; END IF;
END;
/
BEGIN EXECUTE IMMEDIATE 'ALTER TABLE V3_APPS ADD RESTARTS NUMBER(10) DEFAULT 0';
EXCEPTION WHEN OTHERS THEN IF SQLCODE != -1430 THEN RAISE; END IF;
END;
/
BEGIN EXECUTE IMMEDIATE 'ALTER TABLE V3_APPS ADD REASON VARCHAR2(512 CHAR)';
EXCEPTION WHEN OTHERS THEN IF SQLCODE != -1430 THEN RAISE; END IF;
END;
/

---------------------------------------------------------------------------
-- 2.33  V3_RESOURCES
--       PK moves (RESOURCE_ID) -> (RESOURCE_ID, RESOURCE_LEVEL) in 1-up ->
--       (RESOURCE_ID, RESOURCE_LEVEL, TYPE) in 5-up. Only the last applies.
--       TYPE is nullable in the original CREATE but joining a PRIMARY KEY
--       makes it NOT NULL (Postgres does this implicitly), so it is declared
--       NOT NULL here.
--       HOST_CLOUD_TYPE is dropped and re-added as TEXT[] inside 1-up; its
--       Postgres NOT NULL cannot be expressed on a nested-table column
--       (ORA-02331, contract note 11) and is enforced by a trigger instead.
---------------------------------------------------------------------------
BEGIN
  EXECUTE IMMEDIATE q'~
CREATE TABLE V3_RESOURCES (
    RESOURCE_ID       VARCHAR2(255 CHAR) NOT NULL,
    NAME              VARCHAR2(255 CHAR) NOT NULL,
    DESCRIPTION       VARCHAR2(255 CHAR),
    TYPE              VARCHAR2(255 CHAR) NOT NULL,
    RESOURCE_METADATA CLOB NOT NULL CHECK (RESOURCE_METADATA IS JSON),
    RESOURCE_LEVEL    VARCHAR2(255 CHAR) NOT NULL,
    HOST_CLOUD_TYPE   CLOB DEFAULT '["aws","azure"]' CHECK (HOST_CLOUD_TYPE IS JSON),
    CONSTRAINT V3_RESOURCES_PKEY PRIMARY KEY (RESOURCE_ID, RESOURCE_LEVEL, TYPE)
)
~';
EXCEPTION WHEN OTHERS THEN IF SQLCODE != -955 THEN RAISE; END IF;
END;
/

---------------------------------------------------------------------------
-- 2.34  V3_RESOURCE_SCOPES   (self-referencing PARENT)
---------------------------------------------------------------------------
BEGIN
  EXECUTE IMMEDIATE q'[
CREATE TABLE V3_RESOURCE_SCOPES (
    SCOPE        VARCHAR2(255 CHAR) NOT NULL,
    DISPLAY_NAME VARCHAR2(255 CHAR),
    PARENT       VARCHAR2(255 CHAR),
    CONSTRAINT V3_RESOURCE_SCOPES_PKEY   PRIMARY KEY (SCOPE),
    CONSTRAINT V3_RESOURCE_SCOPES_PARENT FOREIGN KEY (PARENT) REFERENCES V3_RESOURCE_SCOPES(SCOPE)
)
]';
EXCEPTION WHEN OTHERS THEN IF SQLCODE != -955 THEN RAISE; END IF;
END;
/

---------------------------------------------------------------------------
-- 2.35  V3_RESOURCE_INSTANCES
--       *** V3_RESOURCE_INSTANCES_FK0 IS DELIBERATELY ABSENT. ***
--       1-up declares it as FOREIGN KEY (RESOURCE_ID) REFERENCES
--       V3_RESOURCES(RESOURCE_ID), and then, later in the same file,
--       "ALTER TABLE v3_resources DROP CONSTRAINT v3_resources_pkey CASCADE"
--       drops it along with the primary key it depended on. It is never
--       re-added - and it could not be, because the final V3_RESOURCES key
--       is three columns wide, so RESOURCE_ID alone is no longer unique.
--       Recreating it here would reject inserts Postgres accepts today.
--       FK1 (SCOPE) survives and is kept.
--       CREATED_TIME / MODIFIED_TIME really are VARCHAR(255) on Postgres,
--       not epoch numbers like everywhere else; that oddity is preserved.
---------------------------------------------------------------------------
BEGIN
  EXECUTE IMMEDIATE q'[
CREATE TABLE V3_RESOURCE_INSTANCES (
    RESOURCE_INSTANCE_ID          VARCHAR2(255 CHAR) NOT NULL,
    RESOURCE_ID                   VARCHAR2(255 CHAR) NOT NULL,
    RESOURCE_INSTANCE_NAME        VARCHAR2(255 CHAR),
    RESOURCE_INSTANCE_DESCRIPTION VARCHAR2(255 CHAR),
    SCOPE                         VARCHAR2(255 CHAR) NOT NULL,
    SCOPE_ID                      VARCHAR2(255 CHAR) NOT NULL,
    REGION                        VARCHAR2(255 CHAR),
    RESOURCE_INSTANCE_METADATA    CLOB NOT NULL CHECK (RESOURCE_INSTANCE_METADATA IS JSON),
    CREATED_BY                    VARCHAR2(255 CHAR) NOT NULL,
    MODIFIED_BY                   VARCHAR2(255 CHAR) NOT NULL,
    CREATED_TIME                  VARCHAR2(255 CHAR) NOT NULL,
    MODIFIED_TIME                 VARCHAR2(255 CHAR) NOT NULL,
    -- 1-up
    RESOURCE_LEVEL                VARCHAR2(255 CHAR) DEFAULT 'PLATFORM' NOT NULL,
    -- PCP-26815: Postgres stores CAPABILITY_ID as TEXT[] (a JSON array). It MUST be
    -- CLOB IS JSON here (not scalar VARCHAR2) so the UTM read path decodes it back
    -- into an array; a VARCHAR2 is emitted as a JSON string and breaks consumers
    -- expecting []string. Mirrors the sibling TAGS tag column.
    CAPABILITY_ID                 CLOB CHECK (CAPABILITY_ID IS JSON),
    -- 5-up
    RESOURCE_TYPE                 VARCHAR2(255 CHAR),
    -- 20-up
    MONITORING_STATUS             VARCHAR2(255 CHAR),
    CONSTRAINT V3_RESOURCE_INSTANCES_PKEY PRIMARY KEY (RESOURCE_INSTANCE_ID),
    CONSTRAINT V3_RESOURCE_INSTANCES_FK1  FOREIGN KEY (SCOPE) REFERENCES V3_RESOURCE_SCOPES(SCOPE)
)
]';
EXCEPTION WHEN OTHERS THEN IF SQLCODE != -955 THEN RAISE; END IF;
END;
/

-- V3_RESOURCE_INSTANCES.CAPABILITY_ID on a schema created before it became a JSON
-- array column: the CREATE TABLE above is skipped there, so the column is still
-- VARCHAR2. Oracle cannot MODIFY a VARCHAR2 to a CLOB, so it is rebuilt: add a CLOB
-- IS JSON column, copy (the stored values are already JSON-array text), drop the old
-- column, rename. The views that read this table are dropped first - on 19c adding a
-- JSON check recompiles them and fails (ORA-00942 at recursive level) - and every one
-- of them is re-created by CREATE OR REPLACE further down this file. Each step checks
-- the current state, so a run that stopped part way resumes; once the column is a
-- CLOB nothing here runs.
DECLARE
  l_type    VARCHAR2(128);
  l_tmp     NUMBER;
  l_enabled SYS.ODCIVARCHAR2LIST;
  l_bad     NUMBER;
BEGIN
  SELECT MAX(DATA_TYPE) INTO l_type FROM USER_TAB_COLUMNS
   WHERE TABLE_NAME = 'V3_RESOURCE_INSTANCES' AND COLUMN_NAME = 'CAPABILITY_ID';
  SELECT COUNT(*) INTO l_tmp FROM USER_TAB_COLUMNS
   WHERE TABLE_NAME = 'V3_RESOURCE_INSTANCES' AND COLUMN_NAME = 'CAPABILITY_ID_JSON';

  -- Read-only check first: every stored value must already be JSON, or the copy into
  -- the IS JSON column fails AFTER the views below have been dropped. A bad row stops
  -- the file here, with nothing dropped, disabled or changed.
  IF l_type = 'VARCHAR2' THEN
    EXECUTE IMMEDIATE 'SELECT COUNT(*) FROM V3_RESOURCE_INSTANCES'
                   || ' WHERE CAPABILITY_ID IS NOT NULL AND CAPABILITY_ID IS NOT JSON' INTO l_bad;
    IF l_bad > 0 THEN
      RAISE_APPLICATION_ERROR(-20002, 'V3_RESOURCE_INSTANCES has ' || l_bad
        || ' CAPABILITY_ID value(s) that are not JSON; fix them, then re-run. Nothing was changed.');
    END IF;
  END IF;

  -- A service still writing to the table holds row locks; wait for them instead of
  -- failing the DDL below with ORA-00054.
  IF l_type = 'VARCHAR2' OR (l_type IS NULL AND l_tmp = 1) THEN
    EXECUTE IMMEDIATE 'ALTER SESSION SET DDL_LOCK_TIMEOUT = 300';
  END IF;

  IF l_type = 'VARCHAR2' OR (l_type IS NULL AND l_tmp = 1) THEN
    FOR v IN (SELECT DISTINCT NAME FROM USER_DEPENDENCIES
               WHERE REFERENCED_NAME = 'V3_RESOURCE_INSTANCES' AND TYPE = 'VIEW') LOOP
      EXECUTE IMMEDIATE 'DROP VIEW ' || v.NAME;
    END LOOP;
  END IF;

  IF l_type = 'VARCHAR2' THEN
    IF l_tmp = 0 THEN
      EXECUTE IMMEDIATE 'ALTER TABLE V3_RESOURCE_INSTANCES ADD (CAPABILITY_ID_JSON CLOB CHECK (CAPABILITY_ID_JSON IS JSON))';
    END IF;
    -- The copy is not a change to the resource, so it must not stamp MODIFIED_BY /
    -- MODIFIED_TIME or write audit rows: the table's enabled triggers are switched off
    -- for it and only those are switched back on (the audit-trail trigger stays as the
    -- baseline left it). If the run stops in between, the CREATE OR REPLACE TRIGGERs
    -- further down this file re-create them enabled.
    -- The table is locked for the copy. Oracle commits before every DDL, so the lock
    -- does NOT carry over to the DROP: a write committed by a still-running service
    -- in that gap, or while the triggers are switched off, is not covered. Every row
    -- is copied again on each run, so a re-run picks up anything written since an
    -- interrupted attempt. Stop the services that write this table before applying
    -- this file over a live schema.
    SELECT TRIGGER_NAME BULK COLLECT INTO l_enabled FROM USER_TRIGGERS
     WHERE TABLE_NAME = 'V3_RESOURCE_INSTANCES' AND STATUS = 'ENABLED';
    FOR i IN 1 .. l_enabled.COUNT LOOP
      EXECUTE IMMEDIATE 'ALTER TRIGGER "' || l_enabled(i) || '" DISABLE';
    END LOOP;
    EXECUTE IMMEDIATE 'LOCK TABLE V3_RESOURCE_INSTANCES IN EXCLUSIVE MODE';
    EXECUTE IMMEDIATE 'UPDATE V3_RESOURCE_INSTANCES SET CAPABILITY_ID_JSON = CAPABILITY_ID';
    EXECUTE IMMEDIATE 'ALTER TABLE V3_RESOURCE_INSTANCES DROP COLUMN CAPABILITY_ID';
    FOR i IN 1 .. l_enabled.COUNT LOOP
      EXECUTE IMMEDIATE 'ALTER TRIGGER "' || l_enabled(i) || '" ENABLE';
    END LOOP;
    l_type := NULL;
    l_tmp  := 1;
  END IF;

  IF l_type IS NULL AND l_tmp = 1 THEN
    EXECUTE IMMEDIATE 'ALTER TABLE V3_RESOURCE_INSTANCES RENAME COLUMN CAPABILITY_ID_JSON TO CAPABILITY_ID';
  END IF;
END;
/

---------------------------------------------------------------------------
-- 2.36  V3_ARCHIVED_DATA_PLANES   (NAMESPACES dropped by 22-up)
--       Note it does NOT gain CONTAINER_REGISTRY_CREDENTIAL /
--       OAUTH2_CREDENTIAL / CONNECTION_DETAILS / MONITORING_STATUS: the
--       chain adds those to V3_DATA_PLANES only.
---------------------------------------------------------------------------
BEGIN
  EXECUTE IMMEDIATE q'[
CREATE TABLE V3_ARCHIVED_DATA_PLANES (
    DP_ID                 VARCHAR2(255 CHAR) NOT NULL,
    NAME                  VARCHAR2(255 CHAR) NOT NULL,
    DESCRIPTION           VARCHAR2(255 CHAR),
    HOST_CLOUD_TYPE       VARCHAR2(255 CHAR) NOT NULL,
    STATUS                VARCHAR2(255 CHAR) NOT NULL,
    REGISTERED_REGION     VARCHAR2(255 CHAR),
    RUNNING_REGION        VARCHAR2(255 CHAR),
    CREATED_DATE          NUMBER(19),
    MODIFIED_DATE         NUMBER(19),
    CREATED_BY            VARCHAR2(255 CHAR),
    MODIFIED_BY           VARCHAR2(255 CHAR),
    TAGS                  CLOB CHECK (TAGS IS JSON),
    SUBSCRIPTION_ID       VARCHAR2(255 CHAR) NOT NULL,
    RESOURCE_INSTANCE_IDS CLOB CHECK (RESOURCE_INSTANCE_IDS IS JSON),
    DP_CONFIG             CLOB CHECK (DP_CONFIG IS JSON),
    EULA                  NUMBER(1),
    ARCHIVED_TIME_STAMP   NUMBER(19) DEFAULT ROUND((CAST(SYS_EXTRACT_UTC(SYSTIMESTAMP) AS DATE) - DATE '1970-01-01') * 86400),
    CONSTRAINT V3_ARCHIVED_DATA_PLANES_PKEY PRIMARY KEY (DP_ID)
)
]';
EXCEPTION WHEN OTHERS THEN IF SQLCODE != -955 THEN RAISE; END IF;
END;
/

---------------------------------------------------------------------------
-- 2.37  V3_ARCHIVED_CAPABILITY_INSTANCES
--       VERSION changed to VARCHAR2(255 CHAR) to mirror the live
--       V3_CAPABILITY_INSTANCES column type so rows can be copied directly.
---------------------------------------------------------------------------
BEGIN
  EXECUTE IMMEDIATE q'[
CREATE TABLE V3_ARCHIVED_CAPABILITY_INSTANCES (
    CAPABILITY_ID                   VARCHAR2(255 CHAR) NOT NULL,
    DP_ID                           VARCHAR2(255 CHAR) NOT NULL,
    VERSION                         VARCHAR2(255 CHAR) NOT NULL,
    STATUS                          VARCHAR2(255 CHAR) NOT NULL,
    REGION                          VARCHAR2(255 CHAR),
    CREATED_BY                      VARCHAR2(255 CHAR),
    MODIFIED_BY                     VARCHAR2(255 CHAR),
    TAGS                            CLOB CHECK (TAGS IS JSON),
    CAPABILITY_INSTANCE_ID          VARCHAR2(255 CHAR) NOT NULL,
    CAPABILITY_INSTANCE_NAME        VARCHAR2(255 CHAR),
    CAPABILITY_INSTANCE_DESCRIPTION VARCHAR2(255 CHAR),
    CONCRETE_RECIPE                 CLOB DEFAULT '{}' NOT NULL CHECK (CONCRETE_RECIPE IS JSON),
    RESOURCE_INSTANCE_IDS           CLOB CHECK (RESOURCE_INSTANCE_IDS IS JSON),
    EULA                            NUMBER(1),
    CAPABILITY_TYPE                 VARCHAR2(255 CHAR) NOT NULL,
    ARCHIVED_TIME_STAMP             NUMBER(19) DEFAULT ROUND((CAST(SYS_EXTRACT_UTC(SYSTIMESTAMP) AS DATE) - DATE '1970-01-01') * 86400),
    -- 3-up
    CAPABILITY_INSTANCE_METADATA    CLOB DEFAULT '{}' NOT NULL CHECK (CAPABILITY_INSTANCE_METADATA IS JSON),
    -- 14-up
    CHECKPOINTED_VERSION            NUMBER(1) DEFAULT 0
)
]';
EXCEPTION WHEN OTHERS THEN IF SQLCODE != -955 THEN RAISE; END IF;
END;
/

---------------------------------------------------------------------------
-- 2.38  V3_ARCHIVED_APPS   (+ RESOURCE_INSTANCE_IDS 21-up, - NAMESPACE 22-up)
---------------------------------------------------------------------------
BEGIN
  EXECUTE IMMEDIATE q'[
CREATE TABLE V3_ARCHIVED_APPS (
    APP_ID                 VARCHAR2(255 CHAR) NOT NULL,
    APP_NAME               VARCHAR2(255 CHAR) NOT NULL,
    APP_VERSION            CLOB               NOT NULL CHECK (APP_VERSION IS JSON),
    CAPABILITY_INSTANCE_ID VARCHAR2(255 CHAR) NOT NULL,
    CAPABILITY_ID          VARCHAR2(255 CHAR) NOT NULL,
    CAPABILITY_VERSION     CLOB               NOT NULL CHECK (CAPABILITY_VERSION IS JSON),
    DP_ID                  VARCHAR2(255 CHAR) NOT NULL,
    STATE                  VARCHAR2(255 CHAR) NOT NULL,
    TAGS                   CLOB CHECK (TAGS IS JSON),
    CREATED_BY             VARCHAR2(255 CHAR),
    MODIFIED_BY            VARCHAR2(255 CHAR),
    EULA                   NUMBER(1),
    ARCHIVED_TIME_STAMP    NUMBER(19) DEFAULT ROUND((CAST(SYS_EXTRACT_UTC(SYSTIMESTAMP) AS DATE) - DATE '1970-01-01') * 86400),
    -- 21-up
    RESOURCE_INSTANCE_IDS  CLOB CHECK (RESOURCE_INSTANCE_IDS IS JSON),
    CONSTRAINT V3_ARCHIVED_APPS_PKEY       PRIMARY KEY (APP_ID, DP_ID, CAPABILITY_INSTANCE_ID)
)
]';
EXCEPTION WHEN OTHERS THEN IF SQLCODE != -955 THEN RAISE; END IF;
END;
/

---------------------------------------------------------------------------
-- 2.39  V3_TAGS_AUDIT
---------------------------------------------------------------------------
BEGIN
  EXECUTE IMMEDIATE q'[
CREATE TABLE V3_TAGS_AUDIT (
    SUBSCRIPTION_ID VARCHAR2(255 CHAR) NOT NULL,
    TAG_DETAILS     CLOB CHECK (TAG_DETAILS IS JSON),
    CONSTRAINT V3_TAGS_AUDIT_PKEY      PRIMARY KEY (SUBSCRIPTION_ID)
)
]';
EXCEPTION WHEN OTHERS THEN IF SQLCODE != -955 THEN RAISE; END IF;
END;
/

---------------------------------------------------------------------------
-- 2.40  V3_MFA   (unbounded Postgres varchar -> VARCHAR2(4000 CHAR), note 3)
---------------------------------------------------------------------------
BEGIN
  EXECUTE IMMEDIATE q'[
CREATE TABLE V3_MFA (
    USER_ENTITY_ID VARCHAR2(4000 CHAR) NOT NULL,
    SECRET         VARCHAR2(4000 CHAR) NOT NULL,
    RECOVERY_CODES CLOB NOT NULL CHECK (RECOVERY_CODES IS JSON)
)
]';
EXCEPTION WHEN OTHERS THEN IF SQLCODE != -955 THEN RAISE; END IF;
END;
/

---------------------------------------------------------------------------
-- 2.41  V3_ALERT_RULES_TO_RECEIVERS   (10-up; V3_ALERT_RULES_TO_APPS retired in 24-up - see tail migration)
---------------------------------------------------------------------------
BEGIN
  EXECUTE IMMEDIATE q'[
CREATE TABLE V3_ALERT_RULES_TO_RECEIVERS (
    RULE_ID     VARCHAR2(255 CHAR) NOT NULL,
    RECEIVER_ID VARCHAR2(255 CHAR) NOT NULL,
    CONSTRAINT V3_ALERT_RULES_TO_RECEIVERS_PKEY PRIMARY KEY (RULE_ID, RECEIVER_ID),
    CONSTRAINT ALERT_RULES_TO_RECEIVERS_FK0 FOREIGN KEY (RULE_ID)     REFERENCES V3_RESOURCE_INSTANCES(RESOURCE_INSTANCE_ID),
    CONSTRAINT ALERT_RULES_TO_RECEIVERS_FK1 FOREIGN KEY (RECEIVER_ID) REFERENCES V3_RESOURCE_INSTANCES(RESOURCE_INSTANCE_ID)
)
]';
EXCEPTION WHEN OTHERS THEN IF SQLCODE != -955 THEN RAISE; END IF;
END;
/

---------------------------------------------------------------------------
-- 2.42  V3_DATA_PLANE_LICENSE_ACTIVATIONS / V3_LICENSES /
--       V3_NOTIFICATION_JOBS   (16-up)
---------------------------------------------------------------------------
BEGIN
  EXECUTE IMMEDIATE q'[
CREATE TABLE V3_DATA_PLANE_LICENSE_ACTIVATIONS (
    DP_ID           VARCHAR2(255 CHAR) NOT NULL,
    SUBSCRIPTION_ID VARCHAR2(255 CHAR) NOT NULL,
    LICENSE_TYPE    VARCHAR2(255 CHAR) DEFAULT 'NONE' NOT NULL,
    CREATED_BY      VARCHAR2(255 CHAR),
    CREATED_DATE    NUMBER(19),
    MODIFIED_DATE   NUMBER(19),
    MODIFIED_BY     VARCHAR2(255 CHAR),
    CONSTRAINT V3_DP_LICENSE_ACTIVATIONS_PKEY PRIMARY KEY (DP_ID),
    CONSTRAINT FK_DP           FOREIGN KEY (DP_ID)           REFERENCES V3_DATA_PLANES(DP_ID)   ON DELETE CASCADE,
    CONSTRAINT FK_SUBSCRIPTION FOREIGN KEY (SUBSCRIPTION_ID) REFERENCES V2_SUBSCRIPTIONS(SUBSCRIPTION_ID) ON DELETE CASCADE
)
]';
EXCEPTION WHEN OTHERS THEN IF SQLCODE != -955 THEN RAISE; END IF;
END;
/

BEGIN
  EXECUTE IMMEDIATE q'[
CREATE TABLE V3_LICENSES (
    SCOPE         VARCHAR2(16 CHAR)  NOT NULL,
    SCOPE_ID      VARCHAR2(255 CHAR) NOT NULL,
    LICENSE_FILE  CLOB NOT NULL CHECK (LICENSE_FILE IS JSON),
    CREATED_BY    VARCHAR2(255 CHAR),
    CREATED_DATE  NUMBER(19),
    MODIFIED_DATE NUMBER(19),
    MODIFIED_BY   VARCHAR2(255 CHAR),
    CONSTRAINT V3_LICENSES_PKEY      PRIMARY KEY (SCOPE, SCOPE_ID)
)
]';
EXCEPTION WHEN OTHERS THEN IF SQLCODE != -955 THEN RAISE; END IF;
END;
/

-- PROCESSED_AT: Postgres defaults to NOW() (session-local). Every other
-- timestamp in this schema is UTC, so SYS_EXTRACT_UTC is used here too rather
-- than letting the server's zone leak in - see contract note 5.
BEGIN
  EXECUTE IMMEDIATE q'[
CREATE TABLE V3_NOTIFICATION_JOBS (
    JOB_ID       NUMBER(19)         NOT NULL,
    REGION       VARCHAR2(255 CHAR) NOT NULL,
    CHANNEL_ID   VARCHAR2(32 CHAR)  NOT NULL,
    EVENT        VARCHAR2(255 CHAR) NOT NULL,
    OPERATION    VARCHAR2(16 CHAR)  NOT NULL,
    PROCESSED_AT TIMESTAMP(6)       DEFAULT SYS_EXTRACT_UTC(SYSTIMESTAMP) NOT NULL,
    CONSTRAINT V3_NOTIFICATION_JOBS_PKEY PRIMARY KEY (REGION, JOB_ID)
)
]';
EXCEPTION WHEN OTHERS THEN IF SQLCODE != -955 THEN RAISE; END IF;
END;
/

---------------------------------------------------------------------------
-- 2.42a  V3_EXPIRATION_ALERT_NOTIFICATIONS   (26-up, PCP-17392 / PCP-21476)
--        Generic notification-dedup ledger shared by the expiry-alert
--        evaluators (the LicenseExpiryAlertJob and the TokenExpiryAlertJob
--        cronjobs). ALERT_TYPE is the discriminator ('license', 'token', ...)
--        and NOTIFICATION_KEY is the per-type bucket within a rule: for license
--        it is the threshold-days bucket (a configured threshold like 90/30, a
--        day count inside the final week 7..1, 0 for the expiration date
--        itself, or -1 for the single post-lapse notice), for token it is the
--        composite "<tokenName>|<ownerUserId>|<region>" key.
--        The primary key is the dedup key. EXPIRATION_DATE is part of it so a
--        re-uploaded license (or rotated token) with a later expiry gets a
--        fresh keyspace and re-fires, with no explicit delete anywhere.
--        CLAIM_TOKEN is a random value the claiming cronjob run writes with
--        the row, so that when the claim INSERT errors the job can tell "my
--        own insert committed and only the response was lost" (dispatch
--        anyway) from "another run owns the claim" (skip). Nullable: a row
--        without one reads as another run's claim, which is the safe answer.
--        A greenfield schema has no older ledger, so CLAIM_TOKEN is simply
--        part of the CREATE TABLE here.
--        ON DELETE CASCADE: deleting the alert rule resource instance also
--        drops its notification history. The primary key leads with RULE_ID,
--        so the cascade is served by that index.
--        INTEGER -> NUMBER(10), BIGINT -> NUMBER(19), as elsewhere in this file.
---------------------------------------------------------------------------
BEGIN
  EXECUTE IMMEDIATE q'[
CREATE TABLE V3_EXPIRATION_ALERT_NOTIFICATIONS (
    RULE_ID          VARCHAR2(255 CHAR) NOT NULL,
    ALERT_TYPE       VARCHAR2(32 CHAR)  NOT NULL,
    NOTIFICATION_KEY VARCHAR2(512 CHAR) NOT NULL,
    EXPIRATION_DATE  VARCHAR2(32 CHAR)  NOT NULL,
    LAST_SENT_DATE   VARCHAR2(32 CHAR)  NOT NULL,
    CLAIM_TOKEN      VARCHAR2(64 CHAR),
    CREATED_BY       VARCHAR2(255 CHAR),
    CREATED_DATE     NUMBER(19),
    MODIFIED_BY      VARCHAR2(255 CHAR),
    MODIFIED_DATE    NUMBER(19),
    CONSTRAINT V3_EXPIRATION_ALERT_NOTIF_PKEY PRIMARY KEY (RULE_ID, ALERT_TYPE, NOTIFICATION_KEY, EXPIRATION_DATE),
    CONSTRAINT V3_EXPIRATION_ALERT_NOTIF_FK0 FOREIGN KEY (RULE_ID)
        REFERENCES V3_RESOURCE_INSTANCES(RESOURCE_INSTANCE_ID) ON DELETE CASCADE
)
]';
EXCEPTION WHEN OTHERS THEN IF SQLCODE != -955 THEN RAISE; END IF;
END;
/

---------------------------------------------------------------------------
-- 2.43  V3_TEAMS / V3_TEAMS_RELATIONS   (17-up)
---------------------------------------------------------------------------
BEGIN
  EXECUTE IMMEDIATE q'~
CREATE TABLE V3_TEAMS (
    TEAM_ID        NUMBER(10)         NOT NULL,
    TSC_ACCOUNT_ID VARCHAR2(255 CHAR) NOT NULL,
    NAME           VARCHAR2(96 CHAR)  NOT NULL,
    DESCRIPTION    VARCHAR2(255 CHAR),
    USERS          CLOB DEFAULT '[]' CHECK (USERS IS JSON),
    IDP_GROUPS     CLOB DEFAULT '{}' CHECK (IDP_GROUPS IS JSON),
    CONSTRAINT V3_TEAMS_PKEY PRIMARY KEY (TSC_ACCOUNT_ID, TEAM_ID),
    CONSTRAINT V3_TEAMS_FK0  FOREIGN KEY (TSC_ACCOUNT_ID) REFERENCES V2_ACCOUNTS(TSC_ACCOUNT_ID) ON DELETE CASCADE
)
~';
EXCEPTION WHEN OTHERS THEN IF SQLCODE != -955 THEN RAISE; END IF;
END;
/

BEGIN
  EXECUTE IMMEDIATE q'[
CREATE TABLE V3_TEAMS_RELATIONS (
    PARENT_TEAM_ID NUMBER(10)         NOT NULL,
    CHILD_TEAM_ID  NUMBER(10)         NOT NULL,
    TSC_ACCOUNT_ID VARCHAR2(255 CHAR) NOT NULL,
    CONSTRAINT V3_TEAMS_RELATIONS_PKEY PRIMARY KEY (TSC_ACCOUNT_ID, PARENT_TEAM_ID, CHILD_TEAM_ID),
    CONSTRAINT V3_TEAMS_RELATIONS_FK0 FOREIGN KEY (TSC_ACCOUNT_ID, PARENT_TEAM_ID) REFERENCES V3_TEAMS(TSC_ACCOUNT_ID, TEAM_ID) ON DELETE CASCADE,
    CONSTRAINT V3_TEAMS_RELATIONS_FK1 FOREIGN KEY (TSC_ACCOUNT_ID, CHILD_TEAM_ID)  REFERENCES V3_TEAMS(TSC_ACCOUNT_ID, TEAM_ID) ON DELETE CASCADE
)
]';
EXCEPTION WHEN OTHERS THEN IF SQLCODE != -955 THEN RAISE; END IF;
END;
/

---------------------------------------------------------------------------
-- 2.44  V3_EMAIL_CONFIG   (21-up)
---------------------------------------------------------------------------
BEGIN
  EXECUTE IMMEDIATE q'[
CREATE TABLE V3_EMAIL_CONFIG (
    EMAIL_CONFIG_ID VARCHAR2(255 CHAR) NOT NULL,
    EMAIL_TYPE      VARCHAR2(255 CHAR),
    DETAILS         CLOB CHECK (DETAILS IS JSON),
    CREATED_BY      VARCHAR2(255 CHAR),
    MODIFIED_BY     VARCHAR2(255 CHAR),
    CREATED_TIME    VARCHAR2(255 CHAR),
    MODIFIED_TIME   VARCHAR2(255 CHAR),
    CONSTRAINT V3_EMAIL_CONFIG_PKEY         PRIMARY KEY (EMAIL_CONFIG_ID)
)
]';
EXCEPTION WHEN OTHERS THEN IF SQLCODE != -955 THEN RAISE; END IF;
END;
/

---------------------------------------------------------------------------
-- 2.45  V3_FEATURE_METADATA / V3_FEATURE_INSTANCES   (19-up)
--       VERSION changed to VARCHAR2(255 CHAR) (contract note 12) so it
--       can participate in V3_FEATURE_METADATA PK and V3_FEATURE_INSTANCES_FK0.
---------------------------------------------------------------------------
BEGIN
  EXECUTE IMMEDIATE q'[
CREATE TABLE V3_FEATURE_METADATA (
    FEATURE_ID    VARCHAR2(255 CHAR) NOT NULL,
    VERSION       VARCHAR2(255 CHAR) NOT NULL,
    DISPLAY_NAME  VARCHAR2(255 CHAR) NOT NULL,
    DESCRIPTION   VARCHAR2(255 CHAR),
    CREATED_TIME  NUMBER(19),
    MODIFIED_TIME NUMBER(19),
    CREATED_BY    VARCHAR2(255 CHAR),
    MODIFIED_BY   VARCHAR2(255 CHAR),
    CONSTRAINT V3_FEATURE_METADATA_PKEY PRIMARY KEY (FEATURE_ID, VERSION)
)
]';
EXCEPTION WHEN OTHERS THEN IF SQLCODE != -955 THEN RAISE; END IF;
END;
/

BEGIN
  EXECUTE IMMEDIATE q'[
CREATE TABLE V3_FEATURE_INSTANCES (
    FEATURE_INSTANCE_ID          VARCHAR2(255 CHAR) NOT NULL,
    FEATURE_ID                   VARCHAR2(255 CHAR) NOT NULL,
    SUBSCRIPTION_ID              VARCHAR2(255 CHAR) NOT NULL,
    VERSION                      VARCHAR2(255 CHAR) NOT NULL,
    ENABLED                      NUMBER(1),
    ACTIVATED                    NUMBER(1),
    CONFIGURED                   NUMBER(1),
    CREATED_TIME                 NUMBER(19),
    MODIFIED_TIME                NUMBER(19),
    CREATED_BY                   VARCHAR2(255 CHAR),
    MODIFIED_BY                  VARCHAR2(255 CHAR),
    FEATURE_INSTANCE_NAME        VARCHAR2(255 CHAR),
    FEATURE_INSTANCE_DESCRIPTION VARCHAR2(255 CHAR),
    -- 19-up
    EULA                         NUMBER(1),
    CONSTRAINT V3_FEATURE_INSTANCES_PKEY PRIMARY KEY (FEATURE_INSTANCE_ID, FEATURE_ID, SUBSCRIPTION_ID),
    CONSTRAINT V3_FEATURE_INSTANCES_FK0 FOREIGN KEY (FEATURE_ID, VERSION) REFERENCES V3_FEATURE_METADATA(FEATURE_ID, VERSION),
    CONSTRAINT V3_FEATURE_INSTANCES_FK1 FOREIGN KEY (SUBSCRIPTION_ID) REFERENCES V2_SUBSCRIPTIONS(SUBSCRIPTION_ID)
)
]';
EXCEPTION WHEN OTHERS THEN IF SQLCODE != -955 THEN RAISE; END IF;
END;
/

---------------------------------------------------------------------------
-- 2.46  V3_CP_SERVICE_ACCOUNTS   (service-accounts feature; Oracle port of the
--       Postgres 26-up table, added to the Oracle schema under PCP-20413 after
--       the master merge introduced it. AUTHORIZED_USERS is a Postgres TEXT[] ->
--       CLOB IS JSON array so UTM reads it as an array, not a scalar string;
--       "COMMENT" is quoted (Oracle reserved word); CREATED_TIME / MODIFIED_TIME
--       are epoch seconds (NUMBER(19)) stamped by the triggers in section 5,
--       matching V2_SERVICE_ACCOUNTS.)
---------------------------------------------------------------------------
BEGIN
  EXECUTE IMMEDIATE q'[
CREATE TABLE V3_CP_SERVICE_ACCOUNTS (
    SERVICE_ACCOUNT_ID   VARCHAR2(255 CHAR) NOT NULL,
    TSC_ACCOUNT_ID       VARCHAR2(255 CHAR) NOT NULL,
    SERVICE_ACCOUNT_NAME VARCHAR2(255 CHAR) NOT NULL,
    AUTHORIZED_USERS     CLOB CHECK (AUTHORIZED_USERS IS JSON),
    STATE                VARCHAR2(50 CHAR) DEFAULT 'ACTIVE' NOT NULL CHECK (STATE IN ('ACTIVE', 'DISABLED')),
    CREATED_BY           VARCHAR2(255 CHAR),
    MODIFIED_BY          VARCHAR2(255 CHAR),
    CREATED_TIME         NUMBER(19) DEFAULT 0 NOT NULL,
    MODIFIED_TIME        NUMBER(19) DEFAULT 0 NOT NULL,
    "COMMENT"            VARCHAR2(1024 CHAR),
    CONSTRAINT V3_CP_SERVICE_ACCOUNTS_PKEY PRIMARY KEY (SERVICE_ACCOUNT_ID),
    CONSTRAINT V3_CP_SERVICE_ACCOUNTS_FK0  FOREIGN KEY (TSC_ACCOUNT_ID) REFERENCES V2_ACCOUNTS(TSC_ACCOUNT_ID),
    CONSTRAINT V3_CP_SERVICE_ACCOUNTS_UQ0  UNIQUE (TSC_ACCOUNT_ID, SERVICE_ACCOUNT_NAME)
)
]';
EXCEPTION WHEN OTHERS THEN IF SQLCODE != -955 THEN RAISE; END IF;
END;
/

---------------------------------------------------------------------------
-- 2.46a V3_CP_SERVICE_ACCOUNT_REFERENCES   (Oracle port of the Postgres 26-up
--       table. One row per thing that uses a service account; the FK refuses to
--       delete a service account that is still referenced. Oracle has no
--       ON DELETE RESTRICT clause: omitting ON DELETE is the same NO ACTION
--       behaviour. Filled by V3_CP_SA_REFS_ALERT_RULE, section 5.)
---------------------------------------------------------------------------
BEGIN
  EXECUTE IMMEDIATE q'[
CREATE TABLE V3_CP_SERVICE_ACCOUNT_REFERENCES (
    SERVICE_ACCOUNT_ID VARCHAR2(255 CHAR) NOT NULL,
    REFERRER_TYPE      VARCHAR2(64 CHAR)  NOT NULL,
    REFERRER_ID        VARCHAR2(255 CHAR) NOT NULL,
    CONSTRAINT V3_CP_SA_REFS_PKEY PRIMARY KEY (REFERRER_TYPE, REFERRER_ID),
    CONSTRAINT V3_CP_SA_REFS_FK0  FOREIGN KEY (SERVICE_ACCOUNT_ID)
        REFERENCES V3_CP_SERVICE_ACCOUNTS(SERVICE_ACCOUNT_ID)
)
]';
EXCEPTION WHEN OTHERS THEN IF SQLCODE != -955 THEN RAISE; END IF;
END;
/

---------------------------------------------------------------------------
-- 2.47  Audit tables  (contract note 13: the tscutdb_audit SCHEMA becomes a
--       TSCUTDB_AUDIT_ name prefix in this one schema)
---------------------------------------------------------------------------
BEGIN
  EXECUTE IMMEDIATE q'[
CREATE TABLE TSCUTDB_AUDIT_V3_EVENTS (
    EVENT_ID        NUMBER(19) GENERATED BY DEFAULT AS IDENTITY NOT NULL,
    SUBSCRIPTION_ID VARCHAR2(255 CHAR) NOT NULL,
    CREATED_TIME    TIMESTAMP(6) NOT NULL,
    USER_ENTITY_ID  VARCHAR2(255 CHAR) NOT NULL,
    DESCRIPTION     CLOB,
    OBJECT_ID       VARCHAR2(50 CHAR)  NOT NULL,
    OBJECT_TYPE     VARCHAR2(100 CHAR) NOT NULL,
    NEW_DATA        CLOB CHECK (NEW_DATA IS JSON),
    OLD_DATA        CLOB CHECK (OLD_DATA IS JSON),
    MODIFIED_TIME   TIMESTAMP(6) NOT NULL,
    CONSTRAINT TSCUTDB_AUDIT_V3_EVENTS_PKEY PRIMARY KEY (EVENT_ID)
)
]';
EXCEPTION WHEN OTHERS THEN IF SQLCODE != -955 THEN RAISE; END IF;
END;
/

BEGIN
  EXECUTE IMMEDIATE q'[
CREATE TABLE TSCUTDB_AUDIT_V2_EXTERNAL_LDAPS_AUDIT (
    TSC_ACCOUNT_ID             VARCHAR2(255 CHAR) NOT NULL,
    STATUS                     VARCHAR2(255 CHAR) NOT NULL,
    DOMAIN_NAME                VARCHAR2(255 CHAR) NOT NULL,
    TYPE                       VARCHAR2(255 CHAR) NOT NULL,
    REQUESTER                  VARCHAR2(255 CHAR) NOT NULL,
    ACTOR                      VARCHAR2(255 CHAR) NOT NULL,
    ACTION_TIME                NUMBER(19) NOT NULL,
    DB_OPERATION               VARCHAR2(20 CHAR) NOT NULL,
    "COMMENT"                  VARCHAR2(255 CHAR),
    DOMAIN_VERIFICATION_METHOD VARCHAR2(255 CHAR),
    DOMAIN_VERIFICATION_CODE   VARCHAR2(255 CHAR),
    LEGALLY_ACCEPTED_BY        VARCHAR2(255 CHAR)
)
]';
EXCEPTION WHEN OTHERS THEN IF SQLCODE != -955 THEN RAISE; END IF;
END;
/

-- TSCUTDB_AUDIT_V2_CINDEX_UTD_AUDIT - DECOMMISSIONED (Postgres 26-up drops the
-- CIndex CDC audit table, its triggers and its trigger functions). It is no
-- longer created; the guarded DROPs in the tail section retire it, and its six
-- triggers, from any schema an earlier baseline already created them in.

---------------------------------------------------------------------------
-- 2.48  SCHEMA_VERSION   (seeded LAST, in section 8 - see "NOT ATOMIC")
---------------------------------------------------------------------------
BEGIN
  EXECUTE IMMEDIATE q'[
CREATE TABLE SCHEMA_VERSION (
    ID      NUMBER(10) GENERATED BY DEFAULT AS IDENTITY NOT NULL,
    VERSION NUMBER(10) NOT NULL,
    CONSTRAINT SCHEMA_VERSION_PKEY        PRIMARY KEY (ID),
    CONSTRAINT SCHEMA_VERSION_VERSION_KEY UNIQUE (VERSION)
)
]';
EXCEPTION WHEN OTHERS THEN IF SQLCODE != -955 THEN RAISE; END IF;
END;
/

---------------------------------------------------------------------------
-- SECTION 3. Indexes
--
-- Only the indexes the Postgres schema actually ends up with are created.
-- Three groups are deliberately absent - see section 8 for the full list:
--   * the six GIN indexes (no Oracle equivalent below 21c; contract note 2
--     of the README - deferred to a later N-up.sql with measurements),
--   * the unique indexes on materialized views, which existed only to let
--     Postgres REFRESH ... CONCURRENTLY - a mechanism this schema does not
--     use (contract note 20),
--   * indexes Oracle creates implicitly for PRIMARY KEY / UNIQUE.
---------------------------------------------------------------------------

-- 21-up / 22-up plain B-tree lookups. All are "IF NOT EXISTS" on Postgres.
BEGIN
  EXECUTE IMMEDIATE q'[CREATE INDEX IDX_RESOURCE_INSTANCES_NS_SCOPE ON V3_RESOURCE_INSTANCES (RESOURCE_ID, SCOPE, SCOPE_ID)]';
EXCEPTION WHEN OTHERS THEN IF SQLCODE != -955 THEN RAISE; END IF;
END;
/
BEGIN
  EXECUTE IMMEDIATE q'[CREATE INDEX IDX_CAPABILITY_INSTANCES_DP_ID ON V3_CAPABILITY_INSTANCES (DP_ID)]';
EXCEPTION WHEN OTHERS THEN IF SQLCODE != -955 THEN RAISE; END IF;
END;
/
BEGIN
  EXECUTE IMMEDIATE q'[CREATE INDEX IDX_APPS_DP_ID ON V3_APPS (DP_ID)]';
EXCEPTION WHEN OTHERS THEN IF SQLCODE != -955 THEN RAISE; END IF;
END;
/
BEGIN
  EXECUTE IMMEDIATE q'[CREATE INDEX IDX_APPS_CAPABILITY_INSTANCE_ID ON V3_APPS (CAPABILITY_INSTANCE_ID)]';
EXCEPTION WHEN OTHERS THEN IF SQLCODE != -955 THEN RAISE; END IF;
END;
/
BEGIN
  EXECUTE IMMEDIATE q'[CREATE INDEX IDX_DATA_PLANES_SUBSCRIPTION_ID ON V3_DATA_PLANES (SUBSCRIPTION_ID)]';
EXCEPTION WHEN OTHERS THEN IF SQLCODE != -955 THEN RAISE; END IF;
END;
/

-- 22-up PARTIAL index -> function-based index (contract note 21).
-- Postgres:
--   CREATE INDEX ... ON V3_RESOURCE_INSTANCES (SCOPE, SCOPE_ID)
--   WHERE SCOPE IN ('SUBSCRIPTION','DATAPLANE')
--     AND (RESOURCE_LEVEL <> 'INFRA' OR RESOURCE_ID = 'STORAGE');
-- Oracle has no partial index, but it does not store an entry when EVERY
-- indexed expression is NULL. Collapsing both key expressions to NULL for
-- rows the predicate excludes therefore yields an index over exactly the
-- same subset. The optimizer only uses it for queries that repeat the CASE
-- expressions, so the matching predicate must be written the same way.
BEGIN
  EXECUTE IMMEDIATE q'[
CREATE INDEX IDX_RES_INST_SCOPE_LINKED_ENTITIES ON V3_RESOURCE_INSTANCES (
      CASE WHEN SCOPE IN ('SUBSCRIPTION','DATAPLANE')
            AND (RESOURCE_LEVEL <> 'INFRA' OR RESOURCE_ID = 'STORAGE')
           THEN SCOPE END,
      CASE WHEN SCOPE IN ('SUBSCRIPTION','DATAPLANE')
            AND (RESOURCE_LEVEL <> 'INFRA' OR RESOURCE_ID = 'STORAGE')
           THEN SCOPE_ID END)
]';
EXCEPTION WHEN OTHERS THEN IF SQLCODE != -955 THEN RAISE; END IF;
END;
/

-- 26-up: backs the FK check on a service-account delete.
BEGIN
  EXECUTE IMMEDIATE q'[CREATE INDEX V3_CP_SA_REFS_IDX0 ON V3_CP_SERVICE_ACCOUNT_REFERENCES (SERVICE_ACCOUNT_ID)]';
EXCEPTION WHEN OTHERS THEN IF SQLCODE != -955 THEN RAISE; END IF;
END;
/

---------------------------------------------------------------------------
-- SECTION 4. Views (regular Oracle VIEWs — not materialized)
--
-- All views are regular CREATE OR REPLACE VIEWs. They always reflect current
-- data with no refresh mechanism needed (see porting contract note 20 for why
-- materialized views with ON COMMIT are not used here).
-- CREATE OR REPLACE VIEW is natively idempotent — no drop-then-create block needed.
--
-- Recurring translation idioms, established once here:
--
--   json_agg(json_build_object(k,v,...))
--     -> JSON_ARRAYAGG(JSON_OBJECT(KEY 'k' VALUE v, ... RETURNING CLOB)
--                      RETURNING CLOB)
--     RETURNING CLOB is required on BOTH: Oracle's default return type for
--     these operators is VARCHAR2(4000), and several of these aggregates
--     (the data-plane monitor payloads especially) blow past that. Without
--     it the view definition succeeds but query results are truncated.
--
--   ... FILTER (WHERE x IS NOT NULL)   -> ABSENT ON NULL
--     Postgres' aggregate FILTER has no Oracle equivalent, but every use of
--     it here exists purely to drop the NULL row an outer join produces, and
--     ABSENT ON NULL does exactly that.
--
--   COALESCE(json_agg(...), '[]'::JSON)  -> NVL(..., '[]')
--     Oracle's JSON_ARRAYAGG already returns an empty array rather than NULL
--     for an empty group, but the NVL is kept so a group that aggregates
--     only NULLs still yields '[]' rather than NULL, matching Postgres.
--
--   DISTINCT ON (a) ... ORDER BY a, b
--     -> ROW_NUMBER() OVER (PARTITION BY a ORDER BY b) = 1
--     DISTINCT ON is Postgres-only. This is the standard rewrite and is
--     order-equivalent as long as the ORDER BY prefix matches the DISTINCT ON
--     key, which it does in all three uses here.
--
--   col->'fields' @> '[{"key":"isPrimary","value":true}]'::jsonb
--     -> JSON_EXISTS(col, '$.fields[*]?(@.key == "isPrimary" && @.value == true)')
--     Containment against an array of objects becomes a JSON path filter.
--     Both ask "is there an element with these members", so they agree.
--
--   x = ANY(arr)        -> x MEMBER OF arr
--   unnest(arr)         -> TABLE(arr)
--   ARRAY(SELECT ...)   -> CAST(MULTISET(SELECT ...) AS CLOB)
--   ARRAY_AGG(x ORDER BY y)
--     -> CAST(COLLECT(x ORDER BY y) AS CLOB)
---------------------------------------------------------------------------

---------------------------------------------------------------------------
-- 4.1  V3_VIEW_ACCOUNT_ALLOWED_RESOURCE   (from 1-up; the simplest of the 15)
---------------------------------------------------------------------------
CREATE OR REPLACE VIEW V3_VIEW_ACCOUNT_ALLOWED_RESOURCE
AS
-- SUBSCRIPTION_ID is deliberately UNqualified: Oracle raises ORA-25154 if a
-- column named in a USING clause is qualified anywhere in the query, whereas
-- Postgres permits S.SUBSCRIPTION_ID. Applies to every USING join below.
SELECT S.TSC_ACCOUNT_ID,
       SUBSCRIPTION_ID,
       S.TENANT_PLAN_ID,
       DP.DP_ID
FROM   V2_SUBSCRIPTIONS S
       LEFT JOIN V3_DATA_PLANES DP USING (SUBSCRIPTION_ID)
;

---------------------------------------------------------------------------
-- 4.2  V3_VIEW_RESOURCE_SCOPE_HIERARCHY   (from 1-up)
--      Postgres uses a RECURSIVE CTE that accumulates PATH as a TEXT[] via
--      ARRAY_APPEND, which row_to_json serialises as a JSON array.
--      Oracle's CONNECT BY equivalent is SYS_CONNECT_BY_PATH, but that
--      returns a delimited VARCHAR2 string.  JSON_OBJECT(*) serialises
--      VARCHAR2/CLOB as a JSON string, so callers would receive
--      {"path":"/SUBSCRIPTION"} instead of {"path":["SUBSCRIPTION"]},
--      causing Go unmarshal failures ([]string vs string).
--
--      Fix: wrap the path components in JSON_ARRAY(...ABSENT ON NULL).
--      Oracle's JSON_OBJECT(*) embeds the result of SQL/JSON constructor
--      functions as a native JSON value rather than a quoted string, so
--      PATH is serialised as a proper JSON array matching the Postgres
--      TEXT[] behaviour.  ABSENT ON NULL trims trailing NULLs for rows
--      shallower than the maximum hierarchy depth.
---------------------------------------------------------------------------
CREATE OR REPLACE VIEW V3_VIEW_RESOURCE_SCOPE_HIERARCHY
AS
SELECT SCOPE,
       PARENT,
       JSON_ARRAY(
           REGEXP_SUBSTR(SYS_CONNECT_BY_PATH(SCOPE, '|'), '[^|]+', 1, 1),
           REGEXP_SUBSTR(SYS_CONNECT_BY_PATH(SCOPE, '|'), '[^|]+', 1, 2),
           REGEXP_SUBSTR(SYS_CONNECT_BY_PATH(SCOPE, '|'), '[^|]+', 1, 3)
           ABSENT ON NULL
           RETURNING CLOB
       ) AS PATH
FROM   V3_RESOURCE_SCOPES
START WITH PARENT IS NULL
CONNECT BY PRIOR SCOPE = PARENT
;

---------------------------------------------------------------------------
-- 4.3  V3_VIEW_TAGS_DATA_PLANES   (from 4-up)
--      ARRAY(SELECT DISTINCT unnest(tags) ...) -> CAST(MULTISET(...))
---------------------------------------------------------------------------
CREATE OR REPLACE VIEW V3_VIEW_TAGS_DATA_PLANES
AS
WITH at AS (
    SELECT AA.DP_ID,
           JSON_ARRAYAGG(TV RETURNING CLOB) AS APPS_TAGS
    FROM   V3_APPS AA,
           JSON_TABLE(AA.TAGS, '$[*]' COLUMNS (TV VARCHAR2(4000) PATH '$')) JT
    GROUP  BY AA.DP_ID
),
ct AS (
    SELECT CI.DP_ID,
           JSON_ARRAYAGG(TV RETURNING CLOB) AS CAPABILITY_INSTNACES_TAGS
    FROM   V3_CAPABILITY_INSTANCES CI,
           JSON_TABLE(CI.TAGS, '$[*]' COLUMNS (TV VARCHAR2(4000) PATH '$')) JT
    GROUP  BY CI.DP_ID
)
SELECT DP.DP_ID,
       DP.TAGS         AS DP_TAGS,
       DP.SUBSCRIPTION_ID,
       AT.APPS_TAGS,
       CT.CAPABILITY_INSTNACES_TAGS
FROM   V3_DATA_PLANES DP
       LEFT JOIN at AT ON AT.DP_ID = DP.DP_ID
       LEFT JOIN ct CT ON CT.DP_ID = DP.DP_ID
;

---------------------------------------------------------------------------
-- 4.4  V3_VIEW_TAGS_CAPABILITY_INSTANCES   (from 4-up)
--      The APPS_TAGS column name keeps the Postgres spelling, including the
--      CAPABILITY_INSTNACES_TAGS typo above, so the two schemas stay
--      diff-able and any caller written against Postgres keeps working.
---------------------------------------------------------------------------
CREATE OR REPLACE VIEW V3_VIEW_TAGS_CAPABILITY_INSTANCES
AS
WITH at AS (
    SELECT AA.CAPABILITY_INSTANCE_ID,
           JSON_ARRAYAGG(TV RETURNING CLOB) AS APPS_TAGS
    FROM   V3_APPS AA,
           JSON_TABLE(AA.TAGS, '$[*]' COLUMNS (TV VARCHAR2(4000) PATH '$')) JT
    GROUP  BY AA.CAPABILITY_INSTANCE_ID
)
SELECT CI.CAPABILITY_INSTANCE_ID,
       CI.TAGS AS CAPABILITY_INSTANCES_TAGS,
       AT.APPS_TAGS
FROM   V3_CAPABILITY_INSTANCES CI
       LEFT JOIN at AT ON AT.CAPABILITY_INSTANCE_ID = CI.CAPABILITY_INSTANCE_ID
;

---------------------------------------------------------------------------
-- Two more idioms, forced by Oracle and used by 4.5 onward:
--
--   GROUP BY <jsonb column>  ->  no GROUP BY at all.
--     Postgres can GROUP BY a jsonb column and five of these views do
--     (RESOURCE_INSTANCE_METADATA). Oracle CANNOT group by a CLOB - it
--     raises ORA-00932 - so those views are restructured: the row columns
--     are selected ungrouped from the driving table, and the aggregate
--     moves into a correlated scalar subquery keyed by the driving row's
--     primary key. That is equivalent because every column in the original
--     GROUP BY list is functionally dependent on that key, and it is also
--     the cheaper plan.
--
--   metadata->'fields' ->> 'value' WHERE key = 'X'
--     -> JSON_VALUE(col, '$.fields[*]?(@.key == "X").value')
--     A JSON path filter replaces the Postgres lateral-unnest-and-filter.
---------------------------------------------------------------------------

-----------------------------------------------------------------------------
-- 4.7  V3_VIEW_ALERT_RULE_WITH_EMAIL_RECEIVER   (from 20-up, widened by 26-up / PCP-17392)
--      The Postgres DP join uses a lateral unnest of the metadata's fields
--      array to pull out the 'dpId' entry; JSON_VALUE with a path filter
--      does the same in one expression.
--      DP_DETAILS keeps the Postgres "NULL when there are no data planes"
--      behaviour, which the CASE reproduces.
--
--      26-up widens the view to carry LICENSE expiration rules alongside
--      capability rules. A license rule is a V3_RESOURCE_INSTANCES row with
--      RESOURCE_ID = 'ALERT_RULE' and RESOURCE_TYPE = 'expiration_alerts_rule';
--      capability rules leave RESOURCE_TYPE NULL. The view name is unchanged on
--      purpose (it is referenced by name from tp-cp-web-server and the UTM table
--      policy). Three things change:
--
--      1. RESOURCE_TYPE, a new column and the discriminator. Normalised to
--         'expiration_alerts_rule' / 'alerts_rule' rather than projecting the
--         raw column, because capability instances leave it NULL and the UTM
--         filter grammar has no IS NULL operator. Any consumer that must not see
--         license rules filters resource_type.eq.alerts_rule.
--
--      2. A tenant guard on the receiver (ER.SCOPE = 'SUBSCRIPTION' AND
--         ER.SCOPE_ID = AR.SCOPE_ID). V3_ALERT_RULES_TO_RECEIVERS is not
--         row-secured, so without it a tenant could map its own rule to ANY
--         receiver id and read that receiver's email/webhook metadata through
--         a row whose SUBSCRIPTION_ID is honestly its own. ER is an inner join,
--         so a rule whose only receiver is foreign leaves the view entirely.
--
--      3. One data plane join serving both rule types: a capability rule names
--         its data plane in metadata 'dpId'; a license rule uses
--         'licenseScopeId', and only when 'licenseScope' is 'DATAPLANE' (a
--         SUBSCRIPTION-scoped license covers many data planes, which one
--         column on a one-row-per-rule view cannot express, so DP_NAME and
--         DP_DETAILS are NULL on those rows by design). DP.SUBSCRIPTION_ID =
--         AR.SCOPE_ID is the second tenant guard. All of it sits in the ON
--         clause: in WHERE it would turn the LEFT JOIN into an inner join and
--         drop every rule that names no data plane.
--
--      Postgres reads these keys through get_alert_metadata_value(), a LIMIT 1
--      lookup: the FIRST fields[] entry with that key wins, and a duplicate key
--      is not an error. The Oracle GET_ALERT_METADATA_VALUE (section 7a) is the
--      same lookup, but it is created AFTER the views and a view cannot reference
--      a function that does not exist yet. The same first-match result is
--      therefore written inline: JSON_QUERY ... WITH ARRAY WRAPPER collects every
--      matching value in document order, and JSON_VALUE(..., '$[0]') takes the
--      first. A bare JSON_VALUE over the path filter (what 4.7 used before 26-up)
--      is NOT equivalent: it returns NULL when the key appears twice. Checked
--      against GET_ALERT_METADATA_VALUE for single, duplicate, absent, empty,
--      numeric and null values - identical in all of them.
---------------------------------------------------------------------------
CREATE OR REPLACE VIEW V3_VIEW_ALERT_RULE_WITH_EMAIL_RECEIVER
AS
SELECT AR.RESOURCE_INSTANCE_ID          AS RESOURCE_INSTANCE_ID,
       AR.RESOURCE_ID                   AS RESOURCE_ID,
       AR.RESOURCE_INSTANCE_NAME        AS RESOURCE_INSTANCE_NAME,
       AR.RESOURCE_INSTANCE_DESCRIPTION AS RESOURCE_INSTANCE_DESCRIPTION,
       AR.RESOURCE_INSTANCE_METADATA    AS RESOURCE_INSTANCE_METADATA,
       AR.SCOPE                         AS SCOPE,
       AR.REGION                        AS REGION,
       AR.SCOPE_ID                      AS SUBSCRIPTION_ID,
       ER.RESOURCE_INSTANCE_ID          AS EMAIL_RECEIVER_ID,
       ER.RESOURCE_INSTANCE_NAME        AS EMAIL_RECEIVER_NAME,
       ER.RESOURCE_INSTANCE_DESCRIPTION AS EMAIL_RECEIVER_DESCRIPTION,
       ER.RESOURCE_INSTANCE_METADATA    AS EMAIL_RECEIVER_METADATA,
       -- Token arm: a token rule must normalize to 'token_expiration_alerts_rule', not fall to the
       -- 'alerts_rule' ELSE (which would surface it in the capability Alerts list).
       CASE WHEN AR.RESOURCE_TYPE = 'expiration_alerts_rule' THEN 'expiration_alerts_rule'
            WHEN AR.RESOURCE_TYPE = 'token_expiration_alerts_rule' THEN 'token_expiration_alerts_rule'
            ELSE 'alerts_rule'
       END                              AS RESOURCE_TYPE,
       DP.NAME                          AS DP_NAME,
       -- Postgres wraps this in json_agg + GROUP BY, but the DP join is an
       -- equality on DP_ID (a primary key) driven by a scalar JSON_VALUE, so at
       -- most ONE data plane can match per alert rule and the aggregate always
       -- produces a one-element array. JSON_ARRAY over the single joined row is
       -- therefore equivalent - and it removes the GROUP BY entirely, which
       -- matters because Oracle cannot group by RESOURCE_INSTANCE_METADATA
       -- (a CLOB): ORA-22848.
       CASE WHEN DP.DP_ID IS NULL THEN NULL
            ELSE JSON_ARRAY(JSON_OBJECT(KEY 'dp_id'             VALUE DP.DP_ID,
                                        KEY 'name'              VALUE DP.NAME,
                                        KEY 'description'       VALUE DP.DESCRIPTION,
                                        KEY 'registered_region' VALUE DP.REGISTERED_REGION,
                                        KEY 'running_region'    VALUE DP.RUNNING_REGION
                                        RETURNING CLOB) FORMAT JSON
                            RETURNING CLOB)
       END                              AS DP_DETAILS
FROM   V3_RESOURCE_INSTANCES AR
       JOIN V3_ALERT_RULES_TO_RECEIVERS ARR ON AR.RESOURCE_INSTANCE_ID = ARR.RULE_ID
       JOIN V3_RESOURCE_INSTANCES ER        ON ARR.RECEIVER_ID = ER.RESOURCE_INSTANCE_ID
                                           AND ER.SCOPE = 'SUBSCRIPTION'
                                           AND ER.SCOPE_ID = AR.SCOPE_ID
       LEFT JOIN V3_DATA_PLANES DP
              ON DP.DP_ID = COALESCE(
                     JSON_VALUE(JSON_QUERY(AR.RESOURCE_INSTANCE_METADATA,
                                        '$.fields[*]?(@.key == "dpId").value'
                                        WITH ARRAY WRAPPER), '$[0]'),
                     CASE WHEN JSON_VALUE(JSON_QUERY(AR.RESOURCE_INSTANCE_METADATA,
                                        '$.fields[*]?(@.key == "licenseScope").value'
                                        WITH ARRAY WRAPPER), '$[0]') = 'DATAPLANE'
                          THEN JSON_VALUE(JSON_QUERY(AR.RESOURCE_INSTANCE_METADATA,
                                        '$.fields[*]?(@.key == "licenseScopeId").value'
                                        WITH ARRAY WRAPPER), '$[0]')
                     END)
             AND DP.SUBSCRIPTION_ID = AR.SCOPE_ID
WHERE  AR.RESOURCE_ID = 'ALERT_RULE'
  AND  ER.RESOURCE_ID IN ('EMAIL_RECEIVER', 'WEBHOOK_RECEIVER')
;

---------------------------------------------------------------------------
-- 4.8  V3_VIEW_EMAIL_RECEIVER_WITH_ALERT_RULE   (from 20-up, changed by 26-up / PCP-17392)
--
--      The mirror image of 4.7: one row per receiver, with the rules pointing
--      at it aggregated into ALERT_RULE_DETAILS. Its rule side never filtered
--      on RESOURCE_ID, so a license expiration rule linked to a receiver (the
--      cronjob creates an EMAIL_RECEIVER in the customer's subscription and
--      links it to the license rule) would have shown up inside the capability
--      Alerts UI, which cannot render it. The token expiration rule type
--      ('token_expiration_alerts_rule', PCP-21476) is excluded for the same
--      reason. 26-up changes the rule side to:
--
--        AR.RESOURCE_ID = 'ALERT_RULE'
--        AND (AR.RESOURCE_TYPE IS NULL OR AR.RESOURCE_TYPE = 'alerts_rule')
--        AND AR.SCOPE = 'SUBSCRIPTION' AND AR.SCOPE_ID = <receiver>.SCOPE_ID
--
--      The last two are the tenant guard on the rule, the mirror of the receiver
--      guard in 4.7: the mapping table is not row-secured, so a tenant could
--      otherwise POST "your rule -> my receiver" and read the victim's rule name,
--      description and metadata.
--
--      Postgres puts those predicates in the ON clause of a LEFT JOIN, so a
--      receiver whose only mapping fails them keeps its row with
--      ALERT_RULE_DETAILS NULL (and the json_agg FILTER drops the all-NULL rule
--      row). Here the predicates are in the WHERE of the pre-aggregated inline
--      view, so a failing rule never reaches the aggregate, and the outer LEFT
--      JOIN then yields the same NULL. The admit is a positive capability-only
--      test, (RESOURCE_TYPE IS NULL OR = 'alerts_rule'): capability rules carry
--      NULL or 'alerts_rule', so the IS NULL arm is required (an equality alone
--      evaluates to NULL for the NULL rows and would drop all of them), and the
--      license and token expiration types fall out by not matching either arm.
--
--      The guard compares the RULE's scope with the RECEIVER's scope, and the
--      inline view is grouped by receiver and cannot see the outer ER, so it
--      joins the receiver itself (RC). RC is the same row the outer join then
--      matches on RECEIVER_ID, so the result is identical.
---------------------------------------------------------------------------
CREATE OR REPLACE VIEW V3_VIEW_EMAIL_RECEIVER_WITH_ALERT_RULE
AS
SELECT ER.RESOURCE_INSTANCE_ID          AS RESOURCE_INSTANCE_ID,
       ER.RESOURCE_ID                   AS RESOURCE_ID,
       ER.RESOURCE_INSTANCE_NAME        AS RESOURCE_INSTANCE_NAME,
       ER.RESOURCE_INSTANCE_DESCRIPTION AS RESOURCE_INSTANCE_DESCRIPTION,
       ER.RESOURCE_INSTANCE_METADATA    AS RESOURCE_INSTANCE_METADATA,
       ER.SCOPE                         AS SCOPE,
       ER.SCOPE_ID                      AS SUBSCRIPTION_ID,
       ER.REGION                        AS REGION,
       ARD.ALERT_RULE_DETAILS
-- A LEFT JOIN to a pre-aggregated inline view, NOT a correlated scalar
-- subquery. Oracle rejects a BARE scalar subquery in a view's defining query
-- with ORA-22818 (verified: it is accepted when wrapped in NVL, as in 4.5/4.6,
-- and rejected when not). Here the Postgres original
-- yields NULL rather than an empty JSON array when a receiver has no rules
-- (CASE WHEN COUNT(...)=0 THEN NULL), so NVL is not an option - and a LEFT
-- JOIN miss produces exactly that NULL for free.
-- The inner GROUP BY is on RECEIVER_ID, a VARCHAR2: the CLOB metadata is
-- consumed inside JSON_OBJECT, never grouped, so ORA-22848 does not apply.
FROM   V3_RESOURCE_INSTANCES ER
       LEFT JOIN (SELECT ARR.RECEIVER_ID,
                         JSON_ARRAYAGG(JSON_OBJECT(KEY 'alert_rule_id'          VALUE AR.RESOURCE_INSTANCE_ID,
                                                   KEY 'alert_rule_name'        VALUE AR.RESOURCE_INSTANCE_NAME,
                                                   KEY 'alert_rule_description' VALUE AR.RESOURCE_INSTANCE_DESCRIPTION,
                                                   KEY 'alert_rule_metadata'    VALUE JSON_SERIALIZE(AR.RESOURCE_INSTANCE_METADATA RETURNING CLOB) FORMAT JSON,
                                                   KEY 'scope'                  VALUE AR.SCOPE,
                                                   KEY 'region'                 VALUE AR.REGION,
                                                   KEY 'subscription_id'        VALUE AR.SCOPE_ID
                                                   RETURNING CLOB) FORMAT JSON
                                       ABSENT ON NULL RETURNING CLOB) AS ALERT_RULE_DETAILS
                  FROM   V3_ALERT_RULES_TO_RECEIVERS ARR
                         JOIN V3_RESOURCE_INSTANCES AR ON ARR.RULE_ID = AR.RESOURCE_INSTANCE_ID
                         JOIN V3_RESOURCE_INSTANCES RC ON ARR.RECEIVER_ID = RC.RESOURCE_INSTANCE_ID
                  WHERE  AR.RESOURCE_ID = 'ALERT_RULE'
                    -- Capability-only admit: a capability rule carries RESOURCE_TYPE NULL or
                    -- 'alerts_rule'; admit both and exclude the license and token expiration rule
                    -- types so neither surfaces in the capability Alerts/Receivers UI.
                    AND  (AR.RESOURCE_TYPE IS NULL OR AR.RESOURCE_TYPE = 'alerts_rule')
                    AND  AR.SCOPE = 'SUBSCRIPTION'
                    AND  AR.SCOPE_ID = RC.SCOPE_ID
                  GROUP BY ARR.RECEIVER_ID) ARD
              ON ARD.RECEIVER_ID = ER.RESOURCE_INSTANCE_ID
WHERE  ER.RESOURCE_ID IN ('EMAIL_RECEIVER', 'WEBHOOK_RECEIVER')
;

---------------------------------------------------------------------------
-- The remaining views share two more forced rewrites:
--
--   A BARE scalar subquery in a view's defining query raises ORA-22818.
--   Verified empirically: the same subquery is ACCEPTED when wrapped in NVL
--   and REJECTED when not. Where the Postgres original needs
--   NULL (not a default) on no match - the user-name lookups, the alert-rule
--   details - the subquery becomes a LEFT JOIN instead, which produces that
--   NULL naturally.
--
--   CONCAT(U.firstname || ' ', lastname)
--     -> TRIM(U.FIRSTNAME || ' ' || U.LASTNAME)
--     Postgres' || yields NULL if either side is NULL, and CONCAT then drops
--     it, so a NULL firstname gives just the surname. Oracle treats NULL as
--     the empty string in ||, which would leave a leading space; TRIM
--     restores the Postgres result.
---------------------------------------------------------------------------

---------------------------------------------------------------------------
-- 4.9  V3_VIEW_CAPABILITY_INSTANCE_DATA_PLANE   (from 22-up)
--      DISTINCT ON (CAPABILITY_INSTANCE_ID) ORDER BY primary_order
--        -> ROW_NUMBER() OVER (PARTITION BY ... ORDER BY ...) = 1
--      The two user-name lookups become LEFT JOINs (see above).
---------------------------------------------------------------------------
CREATE OR REPLACE VIEW V3_VIEW_CAPABILITY_INSTANCE_DATA_PLANE
AS
WITH ns_ri AS (
    SELECT RI.RESOURCE_INSTANCE_ID,
           RI.RESOURCE_INSTANCE_NAME AS NAMESPACE_NAME,
           CASE WHEN JSON_EXISTS(RI.RESOURCE_INSTANCE_METADATA,
                                 '$.fields[*]?(@.key == "isPrimary" && @.value == true)')
                THEN 0 ELSE 1 END    AS PRIMARY_ORDER
    FROM   V3_RESOURCE_INSTANCES RI
    WHERE  RI.RESOURCE_ID = 'NAMESPACE'
      AND  RI.SCOPE       = 'DATAPLANE'
),
ci_ns AS (
    SELECT CAPABILITY_INSTANCE_ID, NAMESPACE_NAME
    FROM  (SELECT CI.CAPABILITY_INSTANCE_ID,
                  NS.NAMESPACE_NAME,
                  ROW_NUMBER() OVER (PARTITION BY CI.CAPABILITY_INSTANCE_ID
                                     ORDER BY NS.PRIMARY_ORDER) AS RN
           FROM   V3_CAPABILITY_INSTANCES CI
                  JOIN ns_ri NS ON EXISTS (SELECT 1 FROM JSON_TABLE(CI.RESOURCE_INSTANCE_IDS, '$[*]' COLUMNS (v VARCHAR2(255) PATH '$')) JT WHERE JT.v = NS.RESOURCE_INSTANCE_ID))
    WHERE RN = 1
)
SELECT DP.SUBSCRIPTION_ID,
       CI.DP_ID,
       DP.NAME AS DP_NAME,
       CI.CAPABILITY_ID,
       CN.NAMESPACE_NAME AS NAMESPACE,
       CI.VERSION,
       CI.STATUS,
       CI.MONITORING_STATUS,
       CI.REGION,
       CI.CREATED_TIME,
       CI.MODIFIED_TIME,
       TRIM(UM.FIRSTNAME || ' ' || UM.LASTNAME) AS MODIFIED_BY,
       TRIM(UC.FIRSTNAME || ' ' || UC.LASTNAME) AS CREATED_BY,
       CI.TAGS,
       CI.CAPABILITY_INSTANCE_ID,
       CI.CAPABILITY_INSTANCE_NAME,
       CI.CAPABILITY_INSTANCE_DESCRIPTION,
       NVL((SELECT JSON_ARRAYAGG(JSON_OBJECT(KEY 'id'   VALUE RI2.RESOURCE_INSTANCE_ID,
                                             KEY 'name' VALUE RI2.RESOURCE_INSTANCE_NAME
                                             RETURNING CLOB) FORMAT JSON
                                 ABSENT ON NULL RETURNING CLOB)
            FROM   V3_RESOURCE_INSTANCES RI2
            WHERE  EXISTS (SELECT 1 FROM JSON_TABLE(CI.RESOURCE_INSTANCE_IDS, '$[*]' COLUMNS (v VARCHAR2(255) PATH '$')) JT WHERE JT.v = RI2.RESOURCE_INSTANCE_ID)),
           TO_CLOB('[]')) AS RESOURCE_INSTANCES,
       CI.CAPABILITY_TYPE
FROM   V3_CAPABILITY_INSTANCES CI
       LEFT JOIN ci_ns CN          ON CN.CAPABILITY_INSTANCE_ID = CI.CAPABILITY_INSTANCE_ID
       LEFT JOIN V3_DATA_PLANES DP ON DP.DP_ID = CI.DP_ID
       LEFT JOIN V2_USERS UM       ON UM.USER_ENTITY_ID = CI.MODIFIED_BY
       LEFT JOIN V2_USERS UC       ON UC.USER_ENTITY_ID = CI.CREATED_BY
;

---------------------------------------------------------------------------
-- 4.10  V3_VIEW_DATA_PLANE_CAPABILITY_INSTANCES   (from 26-up; shape from 22-up and 24-up)
--       Postgres builds CAPABILITIES / APPS with json_agg(row_to_json(...))
--       over a named-column subselect; the Oracle form is
--       JSON_ARRAYAGG(JSON_OBJECT(...)), which produces the same array of
--       objects with the same key names.
--       NAMESPACES is ARRAY_AGG(... ORDER BY primary_order) on Postgres and
--       becomes CAST(COLLECT(... ORDER BY ...) AS CLOB), keeping
--       the column an array rather than flattening it to JSON.
--       Final Postgres definition is 26-up's, which recreates it with
--       DP.CONNECTIVITY_STATUS (NUMBER(1) 0/1 here, BOOLEAN there) after
--       CONNECTION_DETAILS. 24-up had already added 'tags' and
--       'provisioning_mode' (CAPABILITY_INSTANCE_METADATA.provisioningMode) to
--       each CAPABILITIES element and 'tags' to each APPS element; they are
--       carried here in the Postgres key order. CONNECTIVITY_STATUS is added
--       to V3_DATA_PLANES in 2.9a, before this view, so it exists by now.
---------------------------------------------------------------------------
CREATE OR REPLACE VIEW V3_VIEW_DATA_PLANE_CAPABILITY_INSTANCES
AS
WITH ns_ri AS (
    SELECT RI.RESOURCE_INSTANCE_ID,
           RI.SCOPE_ID               AS DP_ID,
           RI.RESOURCE_INSTANCE_NAME AS NAMESPACE_NAME,
           CASE WHEN JSON_EXISTS(RI.RESOURCE_INSTANCE_METADATA,
                                 '$.fields[*]?(@.key == "isPrimary" && @.value == true)')
                THEN 0 ELSE 1 END    AS PRIMARY_ORDER
    FROM   V3_RESOURCE_INSTANCES RI
    WHERE  RI.RESOURCE_ID = 'NAMESPACE'
      AND  RI.SCOPE       = 'DATAPLANE'
),
dp_ns AS (
    SELECT DP_ID,
           JSON_ARRAYAGG(NAMESPACE_NAME ORDER BY PRIMARY_ORDER RETURNING CLOB) AS NAMESPACES
    FROM   ns_ri
    GROUP  BY DP_ID
),
ci_ns AS (
    SELECT CAPABILITY_INSTANCE_ID, NAMESPACE_NAME
    FROM  (SELECT CI.CAPABILITY_INSTANCE_ID,
                  NS.NAMESPACE_NAME,
                  ROW_NUMBER() OVER (PARTITION BY CI.CAPABILITY_INSTANCE_ID
                                     ORDER BY NS.PRIMARY_ORDER) AS RN
           FROM   V3_CAPABILITY_INSTANCES CI
                  JOIN ns_ri NS ON EXISTS (SELECT 1 FROM JSON_TABLE(CI.RESOURCE_INSTANCE_IDS, '$[*]' COLUMNS (v VARCHAR2(255) PATH '$')) JT WHERE JT.v = NS.RESOURCE_INSTANCE_ID))
    WHERE RN = 1
),
ci_agg AS (
    SELECT CI.DP_ID,
           JSON_SERIALIZE(JSON_ARRAYAGG(JSON_OBJECT(
               KEY 'capability_instance_id'          VALUE CI.CAPABILITY_INSTANCE_ID,
               KEY 'capability_instance_name'        VALUE CI.CAPABILITY_INSTANCE_NAME,
               KEY 'capability_instance_description' VALUE CI.CAPABILITY_INSTANCE_DESCRIPTION,
               KEY 'capability_id'                   VALUE CI.CAPABILITY_ID,
               KEY 'capability_name'                 VALUE CR.DISPLAY_NAME,
               KEY 'capability_type'                 VALUE CI.CAPABILITY_TYPE,
               KEY 'namespace'                       VALUE CN.NAMESPACE_NAME,
               KEY 'version'                         VALUE CI.VERSION FORMAT JSON,
               KEY 'status'                          VALUE CI.STATUS,
               KEY 'region'                          VALUE CI.REGION,
               KEY 'tags'                            VALUE JSON_SERIALIZE(CI.TAGS RETURNING CLOB) FORMAT JSON,
               KEY 'modified_time'                   VALUE CI.MODIFIED_TIME,
               KEY 'monitoring_status'               VALUE CI.MONITORING_STATUS,
               KEY 'provisioning_mode'               VALUE JSON_VALUE(CI.CAPABILITY_INSTANCE_METADATA, '$.provisioningMode')
               RETURNING CLOB) FORMAT JSON RETURNING CLOB) RETURNING CLOB) AS CAPABILITIES
    FROM   V3_CAPABILITY_INSTANCES CI
           LEFT JOIN V3_CAPABILITY_METADATA CR
                  ON CR.CAPABILITY_ID   = CI.CAPABILITY_ID
                 AND CR.CAPABILITY_TYPE = CI.CAPABILITY_TYPE
           LEFT JOIN ci_ns CN ON CN.CAPABILITY_INSTANCE_ID = CI.CAPABILITY_INSTANCE_ID
    GROUP  BY CI.DP_ID
),
app_agg AS (
    SELECT A.DP_ID,
           JSON_SERIALIZE(JSON_ARRAYAGG(JSON_OBJECT(
               KEY 'app_id'                 VALUE A.APP_ID,
               KEY 'app_name'               VALUE A.APP_NAME,
               KEY 'app_version'            VALUE A.APP_VERSION FORMAT JSON,
               KEY 'capability_instance_id' VALUE A.CAPABILITY_INSTANCE_ID,
               KEY 'capability_id'          VALUE A.CAPABILITY_ID,
               KEY 'capability_version'     VALUE A.CAPABILITY_VERSION FORMAT JSON,
               KEY 'state'                  VALUE A.STATE,
               KEY 'tags'                   VALUE JSON_SERIALIZE(A.TAGS RETURNING CLOB) FORMAT JSON,
               KEY 'modified_time'          VALUE A.MODIFIED_TIME
               RETURNING CLOB) FORMAT JSON RETURNING CLOB) RETURNING CLOB) AS APPS
    FROM   V3_APPS A
    GROUP  BY A.DP_ID
)
SELECT DP.SUBSCRIPTION_ID,
       DP.DP_ID,
       DP.NAME,
       DP.DESCRIPTION,
       DP.HOST_CLOUD_TYPE,
       DP.DP_CONFIG,
       DP.STATUS,
       DP.MONITORING_STATUS,
       DP.REGISTERED_REGION,
       DP.RUNNING_REGION,
       DP.CREATED_DATE,
       DP.MODIFIED_DATE,
       DP.TAGS,
       DP.CONTAINER_REGISTRY_CREDENTIAL,
       DP.CONNECTION_DETAILS,
       DP.CONNECTIVITY_STATUS,
       NVL(DN.NAMESPACES, '[]') AS NAMESPACES,
       NVL(CA.CAPABILITIES, TO_CLOB('[]')) AS CAPABILITIES,
       NVL(AA.APPS, TO_CLOB('[]')) AS APPS,
       RI.RESOURCE_INSTANCE_METADATA
FROM   V3_DATA_PLANES DP
       LEFT JOIN dp_ns   DN ON DN.DP_ID = DP.DP_ID
       LEFT JOIN ci_agg  CA ON CA.DP_ID = DP.DP_ID
       LEFT JOIN app_agg AA ON AA.DP_ID = DP.DP_ID
       LEFT JOIN V3_RESOURCE_INSTANCES RI
              ON RI.SCOPE          = 'DATAPLANE'
             AND RI.SCOPE_ID       = DP.DP_ID
             AND RI.RESOURCE_ID    = 'SERVICEACCOUNT'
             AND RI.RESOURCE_LEVEL = 'INFRA'
;

---------------------------------------------------------------------------
-- 4.11  V3_VIEW_DATA_PLANE_MONITOR_DETAILS   (from 23-up; recreated 9x in
--       the chain - this is the last definition)
--       Nested aggregates are embedded with FORMAT JSON so the inner CLOB is
--       spliced in as JSON rather than escaped into a string.
---------------------------------------------------------------------------
CREATE OR REPLACE VIEW V3_VIEW_DATA_PLANE_MONITOR_DETAILS
AS
WITH ns_ri AS (
    SELECT RI.RESOURCE_INSTANCE_ID,
           RI.SCOPE_ID               AS DP_ID,
           RI.RESOURCE_INSTANCE_NAME AS NAMESPACE_NAME,
           CASE WHEN JSON_EXISTS(RI.RESOURCE_INSTANCE_METADATA,
                                 '$.fields[*]?(@.key == "isPrimary" && @.value == true)')
                THEN 0 ELSE 1 END    AS PRIMARY_ORDER
    FROM   V3_RESOURCE_INSTANCES RI
    WHERE  RI.RESOURCE_ID = 'NAMESPACE' AND RI.SCOPE = 'DATAPLANE'
),
dp_ns AS (
    SELECT DP_ID,
           JSON_ARRAYAGG(NAMESPACE_NAME ORDER BY PRIMARY_ORDER RETURNING CLOB) AS NAMESPACES
    FROM   ns_ri GROUP BY DP_ID
),
ci_ns AS (
    SELECT CAPABILITY_INSTANCE_ID, NAMESPACE_NAME
    FROM  (SELECT CI.CAPABILITY_INSTANCE_ID, NS.NAMESPACE_NAME,
                  ROW_NUMBER() OVER (PARTITION BY CI.CAPABILITY_INSTANCE_ID
                                     ORDER BY NS.PRIMARY_ORDER) AS RN
           FROM   V3_CAPABILITY_INSTANCES CI
                  JOIN ns_ri NS ON EXISTS (SELECT 1 FROM JSON_TABLE(CI.RESOURCE_INSTANCE_IDS, '$[*]' COLUMNS (v VARCHAR2(255) PATH '$')) JT WHERE JT.v = NS.RESOURCE_INSTANCE_ID))
    WHERE RN = 1
),
dp_cap AS (
    SELECT CI.DP_ID,
           JSON_ARRAYAGG(JSON_OBJECT(
               KEY 'capability_instance_id'          VALUE CI.CAPABILITY_INSTANCE_ID,
               KEY 'capability_instance_name'        VALUE CI.CAPABILITY_INSTANCE_NAME,
               KEY 'capability_instance_description' VALUE CI.CAPABILITY_INSTANCE_DESCRIPTION,
               KEY 'capability_id'                   VALUE CI.CAPABILITY_ID,
               KEY 'name'                            VALUE CR.DISPLAY_NAME,
               KEY 'capability_type'                 VALUE CI.CAPABILITY_TYPE,
               KEY 'capability_instance_metadata'    VALUE JSON_SERIALIZE(CI.CAPABILITY_INSTANCE_METADATA RETURNING CLOB) FORMAT JSON,
               KEY 'namespace'                       VALUE CN.NAMESPACE_NAME,
               KEY 'version'                         VALUE CI.VERSION FORMAT JSON,
               KEY 'status'                          VALUE CI.STATUS,
               KEY 'region'                          VALUE CI.REGION
               RETURNING CLOB) FORMAT JSON RETURNING CLOB) AS CAPABILITIES
    FROM   V3_CAPABILITY_INSTANCES CI
           LEFT JOIN V3_CAPABILITY_METADATA CR
                  ON CR.CAPABILITY_ID = CI.CAPABILITY_ID AND CR.CAPABILITY_TYPE = CI.CAPABILITY_TYPE
           LEFT JOIN ci_ns CN ON CN.CAPABILITY_INSTANCE_ID = CI.CAPABILITY_INSTANCE_ID
    GROUP  BY CI.DP_ID
),
dp_res AS (
    SELECT SCOPE_ID,
           JSON_ARRAYAGG(JSON_OBJECT(
               KEY 'resource_instance_id'       VALUE RESOURCE_INSTANCE_ID,
               KEY 'resource_id'                VALUE RESOURCE_ID,
               KEY 'resource_instance_metadata' VALUE JSON_SERIALIZE(RESOURCE_INSTANCE_METADATA RETURNING CLOB) FORMAT JSON
               RETURNING CLOB) FORMAT JSON RETURNING CLOB) AS RESOURCE_INSTANCES
    FROM   V3_RESOURCE_INSTANCES
    WHERE  SCOPE = 'DATAPLANE'
      AND  RESOURCE_ID IN ('HAWKDOMAIN','BW6TEAAGENT','BETEAAGENT','MSGSERVER','MFTSERVER')
    GROUP  BY SCOPE_ID
)
SELECT VDP.SUBSCRIPTION_ID,
       JSON_ARRAYAGG(JSON_OBJECT(
           KEY 'dp_id'              VALUE VDP.DP_ID,
           KEY 'name'               VALUE VDP.NAME,
           KEY 'registered_region'  VALUE VDP.REGISTERED_REGION,
           KEY 'running_region'     VALUE VDP.RUNNING_REGION,
           KEY 'dp_config'          VALUE JSON_SERIALIZE(VDP.DP_CONFIG RETURNING CLOB) FORMAT JSON,
           KEY 'dp_status'          VALUE VDP.STATUS,
           KEY 'host_cloud_type'    VALUE VDP.HOST_CLOUD_TYPE,
           KEY 'namespaces'         VALUE NVL(DN.NAMESPACES, '[]') FORMAT JSON,
           KEY 'capabilities'       VALUE NVL(DC.CAPABILITIES, '[]') FORMAT JSON,
           KEY 'resource_instances' VALUE NVL(DR.RESOURCE_INSTANCES, '[]') FORMAT JSON
           RETURNING CLOB) FORMAT JSON RETURNING CLOB) AS DATAPLANES
FROM   V3_DATA_PLANES VDP
       LEFT JOIN dp_ns  DN ON DN.DP_ID    = VDP.DP_ID
       LEFT JOIN dp_cap DC ON DC.DP_ID    = VDP.DP_ID
       LEFT JOIN dp_res DR ON DR.SCOPE_ID = VDP.DP_ID
GROUP  BY VDP.SUBSCRIPTION_ID
;

---------------------------------------------------------------------------
-- 4.12  V4_VIEW_DATA_PLANE_MONITOR_DETAILS   (from 23-up)
--       Same payload shape as 4.11 but one row per data plane, so the outer
--       aggregate is a plain JSON_OBJECT rather than JSON_ARRAYAGG.
---------------------------------------------------------------------------
CREATE OR REPLACE VIEW V4_VIEW_DATA_PLANE_MONITOR_DETAILS
AS
WITH ns_ri AS (
    SELECT RI.RESOURCE_INSTANCE_ID,
           RI.SCOPE_ID               AS DP_ID,
           RI.RESOURCE_INSTANCE_NAME AS NAMESPACE_NAME,
           CASE WHEN JSON_EXISTS(RI.RESOURCE_INSTANCE_METADATA,
                                 '$.fields[*]?(@.key == "isPrimary" && @.value == true)')
                THEN 0 ELSE 1 END    AS PRIMARY_ORDER
    FROM   V3_RESOURCE_INSTANCES RI
    WHERE  RI.RESOURCE_ID = 'NAMESPACE' AND RI.SCOPE = 'DATAPLANE'
),
dp_ns AS (
    SELECT DP_ID,
           JSON_ARRAYAGG(NAMESPACE_NAME ORDER BY PRIMARY_ORDER RETURNING CLOB) AS NAMESPACES
    FROM   ns_ri GROUP BY DP_ID
),
ci_ns AS (
    SELECT CAPABILITY_INSTANCE_ID, NAMESPACE_NAME
    FROM  (SELECT CI.CAPABILITY_INSTANCE_ID, NS.NAMESPACE_NAME,
                  ROW_NUMBER() OVER (PARTITION BY CI.CAPABILITY_INSTANCE_ID
                                     ORDER BY NS.PRIMARY_ORDER) AS RN
           FROM   V3_CAPABILITY_INSTANCES CI
                  JOIN ns_ri NS ON EXISTS (SELECT 1 FROM JSON_TABLE(CI.RESOURCE_INSTANCE_IDS, '$[*]' COLUMNS (v VARCHAR2(255) PATH '$')) JT WHERE JT.v = NS.RESOURCE_INSTANCE_ID))
    WHERE RN = 1
),
dp_cap AS (
    SELECT CI.DP_ID,
           JSON_ARRAYAGG(JSON_OBJECT(
               KEY 'capability_instance_id'          VALUE CI.CAPABILITY_INSTANCE_ID,
               KEY 'capability_instance_name'        VALUE CI.CAPABILITY_INSTANCE_NAME,
               KEY 'capability_instance_description' VALUE CI.CAPABILITY_INSTANCE_DESCRIPTION,
               KEY 'capability_id'                   VALUE CI.CAPABILITY_ID,
               KEY 'name'                            VALUE CR.DISPLAY_NAME,
               KEY 'capability_type'                 VALUE CI.CAPABILITY_TYPE,
               KEY 'capability_instance_metadata'    VALUE JSON_SERIALIZE(CI.CAPABILITY_INSTANCE_METADATA RETURNING CLOB) FORMAT JSON,
               KEY 'namespace'                       VALUE CN.NAMESPACE_NAME,
               KEY 'version'                         VALUE CI.VERSION FORMAT JSON,
               KEY 'status'                          VALUE CI.STATUS,
               KEY 'region'                          VALUE CI.REGION,
               KEY 'tags'                            VALUE JSON_SERIALIZE(CI.TAGS RETURNING CLOB) FORMAT JSON
               RETURNING CLOB) FORMAT JSON RETURNING CLOB) AS CAPABILITIES
    FROM   V3_CAPABILITY_INSTANCES CI
           LEFT JOIN V3_CAPABILITY_METADATA CR
                  ON CR.CAPABILITY_ID = CI.CAPABILITY_ID AND CR.CAPABILITY_TYPE = CI.CAPABILITY_TYPE
           LEFT JOIN ci_ns CN ON CN.CAPABILITY_INSTANCE_ID = CI.CAPABILITY_INSTANCE_ID
    GROUP  BY CI.DP_ID
),
dp_res AS (
    SELECT SCOPE_ID,
           JSON_ARRAYAGG(JSON_OBJECT(
               KEY 'resource_instance_id'       VALUE RESOURCE_INSTANCE_ID,
               KEY 'resource_id'                VALUE RESOURCE_ID,
               KEY 'resource_instance_metadata' VALUE JSON_SERIALIZE(RESOURCE_INSTANCE_METADATA RETURNING CLOB) FORMAT JSON
               RETURNING CLOB) FORMAT JSON RETURNING CLOB) AS RESOURCE_INSTANCES
    FROM   V3_RESOURCE_INSTANCES
    WHERE  SCOPE = 'DATAPLANE'
      AND  RESOURCE_ID IN ('HAWKDOMAIN','BW6TEAAGENT','BETEAAGENT','MSGSERVER','MFTSERVER')
    GROUP  BY SCOPE_ID
)
SELECT VDP.SUBSCRIPTION_ID,
       VDP.DP_ID,
       VDP.REGISTERED_REGION,
       VDP.HOST_CLOUD_TYPE,
       VDP.STATUS AS DP_STATUS,
       JSON_OBJECT(
           KEY 'name'               VALUE VDP.NAME,
           KEY 'running_region'     VALUE VDP.RUNNING_REGION,
           KEY 'dp_config'          VALUE JSON_SERIALIZE(VDP.DP_CONFIG RETURNING CLOB) FORMAT JSON,
           KEY 'namespaces'         VALUE NVL(DN.NAMESPACES, '[]') FORMAT JSON,
           KEY 'capabilities'       VALUE NVL(DC.CAPABILITIES, '[]') FORMAT JSON,
           KEY 'resource_instances' VALUE NVL(DR.RESOURCE_INSTANCES, '[]') FORMAT JSON
           RETURNING CLOB) AS DATAPLANES
FROM   V3_DATA_PLANES VDP
       LEFT JOIN dp_ns  DN ON DN.DP_ID    = VDP.DP_ID
       LEFT JOIN dp_cap DC ON DC.DP_ID    = VDP.DP_ID
       LEFT JOIN dp_res DR ON DR.SCOPE_ID = VDP.DP_ID
;

---------------------------------------------------------------------------
-- 4.13  V3_VIEW_APPS_ON_SUBSCRIPTIONS   (from 21-up; 26-up adds the five replica
--       status columns, PCP-22185)
--       The two namespace columns do NOT come from RESOURCE_INSTANCE_NAME:
--       Postgres digs the 'namespaceName' entry out of the metadata fields
--       array, ordering primaries first and taking one. That becomes a
--       JSON_VALUE path filter plus the ROW_NUMBER rewrite of LIMIT 1.
---------------------------------------------------------------------------
CREATE OR REPLACE VIEW V3_VIEW_APPS_ON_SUBSCRIPTIONS
AS
WITH ns_field AS (
    SELECT RI.RESOURCE_INSTANCE_ID,
           JSON_VALUE(RI.RESOURCE_INSTANCE_METADATA,
                      '$.fields[*]?(@.key == "namespaceName").value') AS NAMESPACE_NAME,
           CASE WHEN JSON_EXISTS(RI.RESOURCE_INSTANCE_METADATA,
                                 '$.fields[*]?(@.key == "isPrimary" && @.value == true)')
                THEN 0 ELSE 1 END AS PRIMARY_ORDER
    FROM   V3_RESOURCE_INSTANCES RI
    WHERE  RI.RESOURCE_ID = 'NAMESPACE'
),
ci_ns AS (
    SELECT CAPABILITY_INSTANCE_ID, NAMESPACE_NAME FROM (
        SELECT CI.CAPABILITY_INSTANCE_ID, NF.NAMESPACE_NAME,
               ROW_NUMBER() OVER (PARTITION BY CI.CAPABILITY_INSTANCE_ID
                                  ORDER BY NF.PRIMARY_ORDER) AS RN
        FROM   V3_CAPABILITY_INSTANCES CI
               JOIN ns_field NF ON EXISTS (SELECT 1 FROM JSON_TABLE(CI.RESOURCE_INSTANCE_IDS, '$[*]' COLUMNS (v VARCHAR2(255) PATH '$')) JT WHERE JT.v = NF.RESOURCE_INSTANCE_ID))
    WHERE RN = 1
),
app_ns AS (
    SELECT APP_ID, NAMESPACE_NAME FROM (
        SELECT A.APP_ID, NF.NAMESPACE_NAME,
               ROW_NUMBER() OVER (PARTITION BY A.APP_ID ORDER BY NF.PRIMARY_ORDER) AS RN
        FROM   V3_APPS A
               JOIN ns_field NF ON EXISTS (SELECT 1 FROM JSON_TABLE(A.RESOURCE_INSTANCE_IDS, '$[*]' COLUMNS (v VARCHAR2(255) PATH '$')) JT WHERE JT.v = NF.RESOURCE_INSTANCE_ID))
    WHERE RN = 1
)
SELECT SUB.SUBSCRIPTION_ID,
       DP.DP_ID,
       DP.NAME              AS DP_NAME,
       DP.DESCRIPTION       AS DP_DESCRIPTION,
       DP.HOST_CLOUD_TYPE,
       DP.STATUS            AS DP_STATUS,
       DP.REGISTERED_REGION,
       DP.RUNNING_REGION,
       DP.TAGS              AS DP_TAGS,
       CI.CAPABILITY_INSTANCE_ID,
       CI.CAPABILITY_INSTANCE_NAME,
       CI.CAPABILITY_ID,
       CI.CAPABILITY_INSTANCE_DESCRIPTION,
       CN.NAMESPACE_NAME    AS CAPABILITY_INSTANCE_NAMESPACE,
       CI.STATUS            AS CAPABILITY_INSTANCE_STATUS,
       CI.TAGS              AS CAPABILITY_INSTANCE_TAGS,
       APPS.CAPABILITY_VERSION AS CAPABILITY_INSTANCE_VERSION,
       APPS.APP_ID,
       APPS.APP_NAME,
       APPS.APP_DESCRIPTION,
       APPS.APP_VERSION,
       APPS.STATE           AS APP_STATE,
       APPS.DESIRED_REPLICAS,
       APPS.READY_REPLICAS,
       APPS.AVAILABLE_REPLICAS,
       APPS.UNAVAILABLE_REPLICAS,
       APPS.RESTARTS,
       APPS.REASON,
       APPS.TAGS            AS APP_TAGS,
       APPS.APP_LINKS,
       APPS.EULA            AS APP_EULA,
       APPS.RESOURCE_INSTANCE_IDS AS APP_RESOURCE_INSTANCE_IDS,
       APPS.CREATED_TIME,
       APPS.MODIFIED_TIME,
       AN.NAMESPACE_NAME    AS APP_NAMESPACE,
       -- PCP-27529: resolve to a user full name, else a service-account name, else NULL.
       -- V3_APPS.MODIFIED_BY/CREATED_BY holds a guid that is a V2_USERS.USER_ENTITY_ID for a
       -- signed-in user or a V3_CP_SERVICE_ACCOUNTS.SERVICE_ACCOUNT_ID for a service-account
       -- caller. NULLIF(TRIM(...), '') collapses a missing user (no join row -> NULL) and an
       -- empty/whitespace name alike to NULL, so COALESCE falls through to the SA name.
       COALESCE(NULLIF(TRIM(UM.FIRSTNAME || ' ' || UM.LASTNAME), ''), SAM.SERVICE_ACCOUNT_NAME) AS MODIFIED_BY,
       COALESCE(NULLIF(TRIM(UC.FIRSTNAME || ' ' || UC.LASTNAME), ''), SAC.SERVICE_ACCOUNT_NAME) AS CREATED_BY
FROM   V2_SUBSCRIPTIONS SUB
       JOIN V3_DATA_PLANES DP          ON SUB.SUBSCRIPTION_ID = DP.SUBSCRIPTION_ID
       JOIN V3_CAPABILITY_INSTANCES CI ON DP.DP_ID = CI.DP_ID
       JOIN V3_APPS APPS               ON CI.CAPABILITY_INSTANCE_ID = APPS.CAPABILITY_INSTANCE_ID
       LEFT JOIN ci_ns CN  ON CN.CAPABILITY_INSTANCE_ID = CI.CAPABILITY_INSTANCE_ID
       LEFT JOIN app_ns AN ON AN.APP_ID = APPS.APP_ID
       LEFT JOIN V2_USERS UM ON UM.USER_ENTITY_ID = APPS.MODIFIED_BY
       LEFT JOIN V2_USERS UC ON UC.USER_ENTITY_ID = APPS.CREATED_BY
       LEFT JOIN V3_CP_SERVICE_ACCOUNTS SAM ON SAM.SERVICE_ACCOUNT_ID = APPS.MODIFIED_BY
       LEFT JOIN V3_CP_SERVICE_ACCOUNTS SAC ON SAC.SERVICE_ACCOUNT_ID = APPS.CREATED_BY
;

---------------------------------------------------------------------------
-- 4.14  V3_VIEW_USER_ACCOUNT_SUBSCRIPTION_DATA_PLANES   (from 21-up)
--       ACCOUNT_SETTINGS -> 'key' becomes JSON_VALUE, which returns the
--       scalar rather than a jsonb node - the useful form for these three
--       numeric/string settings.
--       Postgres' "(SELECT coalesce(v2arq.soft_limit, v2r.soft_limit))" is a
--       scalar subselect over already-joined columns, i.e. just a COALESCE.
--
--       WHY A REGULAR VIEW (NOT MATERIALIZED):
--         Oracle ON COMMIT refresh is ineligible when the defining query produces
--         CLOB columns (ORA-12052), and REFRESH COMPLETE ON COMMIT is never
--         triggered automatically — so a materialized view would always be stale.
--         A regular view executes the query on every access and is always current.
--         UTM table discovery has been updated to also query all_views so that the
--         application finds this object.
---------------------------------------------------------------------------
CREATE OR REPLACE VIEW V3_VIEW_USER_ACCOUNT_SUBSCRIPTION_DATA_PLANES
AS
WITH ns_field AS (
    SELECT RI.SCOPE_ID AS DP_ID,
           JSON_VALUE(RI.RESOURCE_INSTANCE_METADATA,
                      '$.fields[*]?(@.key == "namespaceName").value') AS NAMESPACE_NAME,
           CASE WHEN JSON_EXISTS(RI.RESOURCE_INSTANCE_METADATA,
                                 '$.fields[*]?(@.key == "isPrimary" && @.value == true)')
                THEN 0 ELSE 1 END AS PRIMARY_ORDER
    FROM   V3_RESOURCE_INSTANCES RI
    WHERE  RI.RESOURCE_ID = 'NAMESPACE' AND RI.SCOPE = 'DATAPLANE'
),
dp_ns AS (
    SELECT DP_ID,
           JSON_ARRAYAGG(NAMESPACE_NAME ORDER BY PRIMARY_ORDER RETURNING CLOB) AS NAMESPACES
    FROM   ns_field GROUP BY DP_ID
),
dp_agg AS (
    SELECT DP.SUBSCRIPTION_ID,
           JSON_ARRAYAGG(JSON_OBJECT(
               KEY 'dp_id'                 VALUE DP.DP_ID,
               KEY 'name'                  VALUE DP.NAME,
               KEY 'description'           VALUE DP.DESCRIPTION,
               KEY 'host_cloud_type'       VALUE DP.HOST_CLOUD_TYPE,
               KEY 'status'                VALUE DP.STATUS,
               KEY 'registered_region'     VALUE DP.REGISTERED_REGION,
               KEY 'running_region'        VALUE DP.RUNNING_REGION,
               KEY 'created_date'          VALUE DP.CREATED_DATE,
               KEY 'modified_date'         VALUE DP.MODIFIED_DATE,
               KEY 'created_by'            VALUE DP.CREATED_BY,
               KEY 'modified_by'           VALUE DP.MODIFIED_BY,
               KEY 'namespaces'            VALUE NVL(DN.NAMESPACES, '[]') FORMAT JSON,
               KEY 'dp_config'             VALUE JSON_SERIALIZE(DP.DP_CONFIG RETURNING CLOB) FORMAT JSON,
               KEY 'eula'                  VALUE DP.EULA
               RETURNING CLOB) FORMAT JSON RETURNING CLOB) AS DATA_PLANES
    FROM   V3_DATA_PLANES DP
           LEFT JOIN dp_ns DN ON DN.DP_ID = DP.DP_ID
    GROUP  BY DP.SUBSCRIPTION_ID
),
dp_count AS (
    SELECT SUBSCRIPTION_ID, COUNT(*) AS DP_COUNT
    FROM   V3_DATA_PLANES GROUP BY SUBSCRIPTION_ID
)
SELECT U.EMAIL,
       U.FIRSTNAME,
       U.LASTNAME,
       A.DISPLAY_NAME,
       A.HOST_PREFIX,
       A.CREATED_TIME,
       JSON_VALUE(A.ACCOUNT_SETTINGS, '$.ownerLimit')        AS OWNER_LIMIT,
       JSON_VALUE(A.ACCOUNT_SETTINGS, '$.softLimit')         AS SOFT_LIMIT,
       JSON_VALUE(A.ACCOUNT_SETTINGS, '$.externalAccountId') AS EXTERNAL_ACCOUNT_ID,
       A."COMMENT"                                           AS ACCOUNT_COMMENT,
       S.SUBSCRIPTION_ID,
       S.EXTERNAL_SUBSCRIPTION_ID,
       S.TSC_ACCOUNT_ID,
       S.SUBSCRIPTION_TYPE,
       S.START_OF_CONTRACT_TIME,
       S.END_OF_CONTRACT_TIME,
       S.STATUS,
       NVL(DC.DP_COUNT, 0)                                   AS DP_COUNT,
       COALESCE(V2ARQ.SOFT_LIMIT, V2R.SOFT_LIMIT)            AS DP_SOFT_LIMIT,
       DA.DATA_PLANES,
       FI.FEATURE_ID
FROM   V2_SUBSCRIPTIONS S
       LEFT JOIN dp_agg   DA ON DA.SUBSCRIPTION_ID = S.SUBSCRIPTION_ID
       LEFT JOIN dp_count DC ON DC.SUBSCRIPTION_ID = S.SUBSCRIPTION_ID
       LEFT JOIN V2_USERS U     ON U.USER_ENTITY_ID = S.CREATED_FOR
       LEFT JOIN V2_ACCOUNTS A  ON A.TSC_ACCOUNT_ID = S.TSC_ACCOUNT_ID
       LEFT JOIN V2_RESOURCES V2R ON V2R.RESOURCE_NAME = 'DATA_PLANE_COUNT'
       LEFT JOIN V2_ACCOUNTS_RESOURCES_QUOTA V2ARQ
              ON V2R.ID = V2ARQ.ID AND V2ARQ.TSC_ACCOUNT_ID = S.TSC_ACCOUNT_ID
       LEFT JOIN V3_FEATURE_INSTANCES FI ON FI.SUBSCRIPTION_ID = S.SUBSCRIPTION_ID
;

---------------------------------------------------------------------------
-- 4.15  V3_VIEW_RESOURCE_INSTANCE_LINKED_ENTITIES   (from 22-up)
--       UNION ALL of a SUBSCRIPTION-scoped and a DATAPLANE-scoped branch.
--       Both Postgres branches GROUP BY RESOURCE_INSTANCE_METADATA, which
--       Oracle cannot do (ORA-22848), so each aggregate moves into an
--       NVL-wrapped correlated subquery and the GROUP BY disappears.
--       Postgres' "ri_filtered AS MATERIALIZED" exists only to stop the
--       planner scanning the base table once per UNION branch; Oracle has
--       no need for the hint here because the shared predicate is repeated
--       inline in each branch and IDX_RES_INST_SCOPE_LINKED_ENTITIES
--       (section 3) covers exactly that subset.
---------------------------------------------------------------------------
CREATE OR REPLACE VIEW V3_VIEW_RESOURCE_INSTANCE_LINKED_ENTITIES
AS
SELECT RI.RESOURCE_INSTANCE_ID,
       RI.RESOURCE_ID,
       RI.RESOURCE_INSTANCE_NAME,
       RI.RESOURCE_INSTANCE_DESCRIPTION,
       RI.SCOPE,
       RI.SCOPE_ID,
       RI.SCOPE_ID AS SUBSCRIPTION_ID,
       CAST(NULL AS VARCHAR2(255 CHAR)) AS DP_NAME,
       RI.REGION,
       RI.RESOURCE_INSTANCE_METADATA,
       RI.CREATED_BY,
       RI.MODIFIED_BY,
       RI.CREATED_TIME,
       RI.MODIFIED_TIME,
       RI.RESOURCE_LEVEL,
       RI.CAPABILITY_ID,
       RI.RESOURCE_TYPE,
       NVL((SELECT JSON_ARRAYAGG(JSON_OBJECT(KEY 'id'   VALUE DP.DP_ID,
                                             KEY 'name' VALUE DP.NAME
                                             RETURNING CLOB) FORMAT JSON
                                 ABSENT ON NULL RETURNING CLOB)
            FROM   V3_DATA_PLANES DP
            WHERE  DP.SUBSCRIPTION_ID = RI.SCOPE_ID
              AND  EXISTS (SELECT 1 FROM JSON_TABLE(DP.RESOURCE_INSTANCE_IDS, '$[*]' COLUMNS (v VARCHAR2(255) PATH '$')) JT WHERE JT.v = RI.RESOURCE_INSTANCE_ID)),
           TO_CLOB('[]')) AS LINKED_DATAPLANES,
       TO_CLOB('[]')      AS LINKED_CAPABILITIES
FROM   V3_RESOURCE_INSTANCES RI
WHERE  RI.SCOPE = 'SUBSCRIPTION'
  AND  (RI.RESOURCE_LEVEL <> 'INFRA' OR RI.RESOURCE_ID = 'STORAGE')
UNION ALL
SELECT RI.RESOURCE_INSTANCE_ID,
       RI.RESOURCE_ID,
       RI.RESOURCE_INSTANCE_NAME,
       RI.RESOURCE_INSTANCE_DESCRIPTION,
       RI.SCOPE,
       RI.SCOPE_ID,
       DP.SUBSCRIPTION_ID,
       DP.NAME AS DP_NAME,
       RI.REGION,
       RI.RESOURCE_INSTANCE_METADATA,
       RI.CREATED_BY,
       RI.MODIFIED_BY,
       RI.CREATED_TIME,
       RI.MODIFIED_TIME,
       RI.RESOURCE_LEVEL,
       RI.CAPABILITY_ID,
       RI.RESOURCE_TYPE,
       TO_CLOB('[]')        AS LINKED_DATAPLANES,
       NVL((SELECT JSON_ARRAYAGG(JSON_OBJECT(KEY 'id'         VALUE CI.CAPABILITY_INSTANCE_ID,
                                             KEY 'name'       VALUE CI.CAPABILITY_INSTANCE_NAME,
                                             KEY 'capability' VALUE CI.CAPABILITY_ID
                                             RETURNING CLOB) FORMAT JSON
                                 ABSENT ON NULL RETURNING CLOB)
            FROM   V3_CAPABILITY_INSTANCES CI
            WHERE  CI.DP_ID = RI.SCOPE_ID
              AND  EXISTS (SELECT 1 FROM JSON_TABLE(CI.RESOURCE_INSTANCE_IDS, '$[*]' COLUMNS (v VARCHAR2(255) PATH '$')) JT WHERE JT.v = RI.RESOURCE_INSTANCE_ID)),
           TO_CLOB('[]')) AS LINKED_CAPABILITIES
FROM   V3_RESOURCE_INSTANCES RI
       LEFT JOIN V3_DATA_PLANES DP ON RI.SCOPE_ID = DP.DP_ID
WHERE  RI.SCOPE = 'DATAPLANE'
  AND  (RI.RESOURCE_LEVEL <> 'INFRA' OR RI.RESOURCE_ID = 'STORAGE')
;


---------------------------------------------------------------------------
-- SECTION 5. Sequence and triggers
--
-- Postgres attaches one shared trigger FUNCTION to many tables and branches
-- on TG_TABLE_NAME. Oracle has neither a standalone trigger function nor
-- TG_TABLE_NAME, so each trigger below carries its own body with the table
-- name as a literal and INSERTING/UPDATING/DELETING in place of TG_OP
-- (contract note 15). That is more verbose but compile-checked, which
-- matters given contract note 14.
--
-- TRIGGER NAMES ARE SCHEMA-GLOBAL IN ORACLE, per-table in Postgres. Five
-- names are reused across tables there - SET_CREATED_TIME (12 tables),
-- SET_MODIFIED_TIME (11), SET_CREATED_BY (4), SET_MODIFIED_BY (4) and
-- V3_VALIDATE_RESOURCE_INSTANCE_ID_TRIGGER (3) - so those, and only those,
-- are prefixed with their table name here. Names that were already unique
-- keep the Postgres spelling so the two schemas stay diff-able.
--
-- NOT PORTED (see section 8): the 48 materialized-view refresh triggers,
-- the 6 pg_notify triggers, and the 2 triggers on the dropped V2_SECRET_HASH.
--
-- ALL 11 AUDIT TRIGGERS ARE CREATED DISABLED. That is not an oversight - the
-- Postgres chain disables every one of them (4-up issues
-- ALTER TABLE ... DISABLE TRIGGER for all 11), so a faithful final state has
-- them present but inert. (1-up disabled six more, the CIndex CDC triggers;
-- Postgres 26-up drops those, and so does the tail section here.) They are still written out in full, and still have
-- to compile, so a later ENABLE gets working code rather than a surprise.
---------------------------------------------------------------------------

-- 16-up. Feeds the msgId of the pg_notify payloads. The notifications
-- themselves are not ported (section 8), but the sequence is kept: it is a
-- real schema object, it costs nothing, and an Oracle-side notifier added
-- later will want the same monotonic id.
BEGIN
  EXECUTE IMMEDIATE q'~
CREATE SEQUENCE UTD_NOTIFICATION_MSG_ID_SEQ START WITH 1 INCREMENT BY 1
~';
EXCEPTION WHEN OTHERS THEN IF SQLCODE != -955 THEN RAISE; END IF;
END;
/

CREATE OR REPLACE TRIGGER V3_EVENTS_SET_MODIFIED_TIME
  BEFORE INSERT ON TSCUTDB_AUDIT_V3_EVENTS
  FOR EACH ROW
BEGIN
  IF INSERTING THEN
    :NEW.CREATED_TIME  := SYS_EXTRACT_UTC(SYSTIMESTAMP);
    :NEW.MODIFIED_TIME := SYS_EXTRACT_UTC(SYSTIMESTAMP);
  ELSIF UPDATING THEN
    :NEW.MODIFIED_TIME := SYS_EXTRACT_UTC(SYSTIMESTAMP);
  END IF;
END;
/

CREATE OR REPLACE TRIGGER V2_ACCOUNTS_SET_CREATED_TIME
  BEFORE INSERT ON V2_ACCOUNTS
  FOR EACH ROW
BEGIN
  :NEW.CREATED_TIME  := ROUND((CAST(SYS_EXTRACT_UTC(SYSTIMESTAMP) AS DATE) - DATE '1970-01-01') * 86400);
  :NEW.MODIFIED_TIME := ROUND((CAST(SYS_EXTRACT_UTC(SYSTIMESTAMP) AS DATE) - DATE '1970-01-01') * 86400);
END;
/

CREATE OR REPLACE TRIGGER V3_EVENTS_AUDIT_SET_V2_ACCOUNTS_AUDIT_TRAIL
  AFTER INSERT OR UPDATE OR DELETE ON V2_ACCOUNTS
  FOR EACH ROW
DECLARE
  L_SUB VARCHAR2(255 CHAR);
  L_UID VARCHAR2(255 CHAR);
  L_TAGS CLOB;
  O_L_TAGS CLOB;
BEGIN
  L_UID := NVL(SYS_CONTEXT('USERENV','CLIENT_IDENTIFIER'), 'platform-default');
  L_SUB := NVL(SYS_CONTEXT('USERENV','CLIENT_IDENTIFIER'), 'platform-internal-subscription');
  IF INSERTING OR UPDATING THEN
    SELECT COALESCE(:NEW.TAGS, JSON_ARRAY(RETURNING CLOB)) INTO L_TAGS FROM DUAL;
  END IF;
  IF UPDATING OR DELETING THEN
    SELECT COALESCE(:OLD.TAGS, JSON_ARRAY(RETURNING CLOB)) INTO O_L_TAGS FROM DUAL;
  END IF;
  IF INSERTING THEN
    INSERT INTO TSCUTDB_AUDIT_V3_EVENTS(SUBSCRIPTION_ID, USER_ENTITY_ID, DESCRIPTION,
                                        OBJECT_ID, OBJECT_TYPE, NEW_DATA, CREATED_TIME, MODIFIED_TIME)
    VALUES (L_SUB, L_UID, 'CREATE', :NEW.TSC_ACCOUNT_ID, 'Accounts: Tsc Account Id',
            JSON_OBJECT(
      KEY 'TSC_ACCOUNT_ID' VALUE :NEW.TSC_ACCOUNT_ID,
      KEY 'DISPLAY_NAME' VALUE :NEW.DISPLAY_NAME,
      KEY 'DESCRIPTION' VALUE :NEW.DESCRIPTION,
      KEY 'ACCOUNT_SETTINGS' VALUE :NEW.ACCOUNT_SETTINGS FORMAT JSON,
      KEY 'CREATED_TIME' VALUE :NEW.CREATED_TIME,
      KEY 'MODIFIED_TIME' VALUE :NEW.MODIFIED_TIME,
      KEY 'TAGS' VALUE L_TAGS FORMAT JSON,
      KEY 'HOST_PREFIX' VALUE :NEW.HOST_PREFIX,
      KEY 'PREFIX_ID' VALUE :NEW.PREFIX_ID,
      KEY 'COMMENT' VALUE :NEW."COMMENT"
      RETURNING CLOB),
            SYS_EXTRACT_UTC(SYSTIMESTAMP), SYS_EXTRACT_UTC(SYSTIMESTAMP));
  ELSIF UPDATING THEN
    INSERT INTO TSCUTDB_AUDIT_V3_EVENTS(SUBSCRIPTION_ID, USER_ENTITY_ID, DESCRIPTION,
                                        OBJECT_ID, OBJECT_TYPE, NEW_DATA, OLD_DATA, CREATED_TIME, MODIFIED_TIME)
    VALUES (L_SUB, L_UID, 'UPDATE', :OLD.TSC_ACCOUNT_ID, 'Accounts: Tsc Account Id',
            JSON_OBJECT(
      KEY 'TSC_ACCOUNT_ID' VALUE :NEW.TSC_ACCOUNT_ID,
      KEY 'DISPLAY_NAME' VALUE :NEW.DISPLAY_NAME,
      KEY 'DESCRIPTION' VALUE :NEW.DESCRIPTION,
      KEY 'ACCOUNT_SETTINGS' VALUE :NEW.ACCOUNT_SETTINGS FORMAT JSON,
      KEY 'CREATED_TIME' VALUE :NEW.CREATED_TIME,
      KEY 'MODIFIED_TIME' VALUE :NEW.MODIFIED_TIME,
      KEY 'TAGS' VALUE L_TAGS FORMAT JSON,
      KEY 'HOST_PREFIX' VALUE :NEW.HOST_PREFIX,
      KEY 'PREFIX_ID' VALUE :NEW.PREFIX_ID,
      KEY 'COMMENT' VALUE :NEW."COMMENT"
      RETURNING CLOB),
            JSON_OBJECT(
      KEY 'TSC_ACCOUNT_ID' VALUE :OLD.TSC_ACCOUNT_ID,
      KEY 'DISPLAY_NAME' VALUE :OLD.DISPLAY_NAME,
      KEY 'DESCRIPTION' VALUE :OLD.DESCRIPTION,
      KEY 'ACCOUNT_SETTINGS' VALUE :OLD.ACCOUNT_SETTINGS FORMAT JSON,
      KEY 'CREATED_TIME' VALUE :OLD.CREATED_TIME,
      KEY 'MODIFIED_TIME' VALUE :OLD.MODIFIED_TIME,
      KEY 'TAGS' VALUE O_L_TAGS FORMAT JSON,
      KEY 'HOST_PREFIX' VALUE :OLD.HOST_PREFIX,
      KEY 'PREFIX_ID' VALUE :OLD.PREFIX_ID,
      KEY 'COMMENT' VALUE :OLD."COMMENT"
      RETURNING CLOB),
            SYS_EXTRACT_UTC(SYSTIMESTAMP), SYS_EXTRACT_UTC(SYSTIMESTAMP));
  ELSIF DELETING THEN
    INSERT INTO TSCUTDB_AUDIT_V3_EVENTS(SUBSCRIPTION_ID, USER_ENTITY_ID, DESCRIPTION,
                                        OBJECT_ID, OBJECT_TYPE, OLD_DATA, CREATED_TIME, MODIFIED_TIME)
    VALUES (L_SUB, L_UID, 'DELETE', :OLD.TSC_ACCOUNT_ID, 'Accounts: Tsc Account Id',
            JSON_OBJECT(
      KEY 'TSC_ACCOUNT_ID' VALUE :OLD.TSC_ACCOUNT_ID,
      KEY 'DISPLAY_NAME' VALUE :OLD.DISPLAY_NAME,
      KEY 'DESCRIPTION' VALUE :OLD.DESCRIPTION,
      KEY 'ACCOUNT_SETTINGS' VALUE :OLD.ACCOUNT_SETTINGS FORMAT JSON,
      KEY 'CREATED_TIME' VALUE :OLD.CREATED_TIME,
      KEY 'MODIFIED_TIME' VALUE :OLD.MODIFIED_TIME,
      KEY 'TAGS' VALUE O_L_TAGS FORMAT JSON,
      KEY 'HOST_PREFIX' VALUE :OLD.HOST_PREFIX,
      KEY 'PREFIX_ID' VALUE :OLD.PREFIX_ID,
      KEY 'COMMENT' VALUE :OLD."COMMENT"
      RETURNING CLOB),
            SYS_EXTRACT_UTC(SYSTIMESTAMP), SYS_EXTRACT_UTC(SYSTIMESTAMP));
  END IF;
END;
/
ALTER TRIGGER V3_EVENTS_AUDIT_SET_V2_ACCOUNTS_AUDIT_TRAIL DISABLE;

CREATE OR REPLACE TRIGGER UPDATE_MODIFIED_TIME_OF_V2_ACCOUNTS_RESOURCES_QUOTA
  BEFORE UPDATE ON V2_ACCOUNTS_RESOURCES_QUOTA
  FOR EACH ROW
BEGIN
  :NEW.MODIFIED_TIME := ROUND((CAST(SYS_EXTRACT_UTC(SYSTIMESTAMP) AS DATE) - DATE '1970-01-01') * 86400);
END;
/

CREATE OR REPLACE TRIGGER V3_EVENTS_AUDIT_SET_V2_EULA_STATUS_AUDIT_TRAIL
  AFTER INSERT OR UPDATE OR DELETE ON V2_EULA_STATUS
  FOR EACH ROW
DECLARE
  L_SUB VARCHAR2(255 CHAR);
  L_UID VARCHAR2(255 CHAR);
BEGIN
  L_UID := NVL(SYS_CONTEXT('USERENV','CLIENT_IDENTIFIER'), 'platform-default');
  L_SUB := NVL(SYS_CONTEXT('USERENV','CLIENT_IDENTIFIER'), 'platform-internal-subscription');
  IF INSERTING THEN
    INSERT INTO TSCUTDB_AUDIT_V3_EVENTS(SUBSCRIPTION_ID, USER_ENTITY_ID, DESCRIPTION,
                                        OBJECT_ID, OBJECT_TYPE, NEW_DATA, CREATED_TIME, MODIFIED_TIME)
    VALUES (L_SUB, L_UID, 'CREATE', :NEW.USER_ENTITY_ID, 'EULA Status: User Entity Id',
            JSON_OBJECT(
      KEY 'USER_ENTITY_ID' VALUE :NEW.USER_ENTITY_ID,
      KEY 'TENANT_ID' VALUE :NEW.TENANT_ID,
      KEY 'TIME_STAMP' VALUE :NEW.TIME_STAMP
      RETURNING CLOB),
            SYS_EXTRACT_UTC(SYSTIMESTAMP), SYS_EXTRACT_UTC(SYSTIMESTAMP));
  ELSIF UPDATING THEN
    INSERT INTO TSCUTDB_AUDIT_V3_EVENTS(SUBSCRIPTION_ID, USER_ENTITY_ID, DESCRIPTION,
                                        OBJECT_ID, OBJECT_TYPE, NEW_DATA, OLD_DATA, CREATED_TIME, MODIFIED_TIME)
    VALUES (L_SUB, L_UID, 'UPDATE', :OLD.USER_ENTITY_ID, 'EULA Status: User Entity Id',
            JSON_OBJECT(
      KEY 'USER_ENTITY_ID' VALUE :NEW.USER_ENTITY_ID,
      KEY 'TENANT_ID' VALUE :NEW.TENANT_ID,
      KEY 'TIME_STAMP' VALUE :NEW.TIME_STAMP
      RETURNING CLOB),
            JSON_OBJECT(
      KEY 'USER_ENTITY_ID' VALUE :OLD.USER_ENTITY_ID,
      KEY 'TENANT_ID' VALUE :OLD.TENANT_ID,
      KEY 'TIME_STAMP' VALUE :OLD.TIME_STAMP
      RETURNING CLOB),
            SYS_EXTRACT_UTC(SYSTIMESTAMP), SYS_EXTRACT_UTC(SYSTIMESTAMP));
  ELSIF DELETING THEN
    INSERT INTO TSCUTDB_AUDIT_V3_EVENTS(SUBSCRIPTION_ID, USER_ENTITY_ID, DESCRIPTION,
                                        OBJECT_ID, OBJECT_TYPE, OLD_DATA, CREATED_TIME, MODIFIED_TIME)
    VALUES (L_SUB, L_UID, 'DELETE', :OLD.USER_ENTITY_ID, 'EULA Status: User Entity Id',
            JSON_OBJECT(
      KEY 'USER_ENTITY_ID' VALUE :OLD.USER_ENTITY_ID,
      KEY 'TENANT_ID' VALUE :OLD.TENANT_ID,
      KEY 'TIME_STAMP' VALUE :OLD.TIME_STAMP
      RETURNING CLOB),
            SYS_EXTRACT_UTC(SYSTIMESTAMP), SYS_EXTRACT_UTC(SYSTIMESTAMP));
  END IF;
END;
/
ALTER TRIGGER V3_EVENTS_AUDIT_SET_V2_EULA_STATUS_AUDIT_TRAIL DISABLE;

CREATE OR REPLACE TRIGGER V2_EXTERNAL_ACCOUNTS_SET_CREATED_TIME
  BEFORE INSERT ON V2_EXTERNAL_ACCOUNTS
  FOR EACH ROW
BEGIN
  :NEW.CREATED_TIME  := ROUND((CAST(SYS_EXTRACT_UTC(SYSTIMESTAMP) AS DATE) - DATE '1970-01-01') * 86400);
  :NEW.MODIFIED_TIME := ROUND((CAST(SYS_EXTRACT_UTC(SYSTIMESTAMP) AS DATE) - DATE '1970-01-01') * 86400);
END;
/

CREATE OR REPLACE TRIGGER V2_EXTERNAL_ACCOUNTS_SET_MODIFIED_TIME
  BEFORE UPDATE ON V2_EXTERNAL_ACCOUNTS
  FOR EACH ROW
BEGIN
  :NEW.MODIFIED_TIME := ROUND((CAST(SYS_EXTRACT_UTC(SYSTIMESTAMP) AS DATE) - DATE '1970-01-01') * 86400);
END;
/

CREATE OR REPLACE TRIGGER V3_EVENTS_AUDIT_SET_V2_EXTERNAL_ACCOUNTS_AUDIT_TRAIL
  AFTER INSERT OR UPDATE OR DELETE ON V2_EXTERNAL_ACCOUNTS
  FOR EACH ROW
DECLARE
  L_SUB VARCHAR2(255 CHAR);
  L_UID VARCHAR2(255 CHAR);
BEGIN
  L_UID := NVL(SYS_CONTEXT('USERENV','CLIENT_IDENTIFIER'), 'platform-default');
  L_SUB := NVL(SYS_CONTEXT('USERENV','CLIENT_IDENTIFIER'), 'platform-internal-subscription');
  IF INSERTING THEN
    INSERT INTO TSCUTDB_AUDIT_V3_EVENTS(SUBSCRIPTION_ID, USER_ENTITY_ID, DESCRIPTION,
                                        OBJECT_ID, OBJECT_TYPE, NEW_DATA, CREATED_TIME, MODIFIED_TIME)
    VALUES (L_SUB, L_UID, 'CREATE', :NEW.TSC_ACCOUNT_ID, 'External Accounts: Tsc Account Id',
            JSON_OBJECT(
      KEY 'TSC_ACCOUNT_ID' VALUE :NEW.TSC_ACCOUNT_ID,
      KEY 'EXTERNAL_ACCOUNT_TYPE' VALUE :NEW.EXTERNAL_ACCOUNT_TYPE,
      KEY 'EXTERNAL_ACCOUNT_ID' VALUE :NEW.EXTERNAL_ACCOUNT_ID,
      KEY 'CREATED_TIME' VALUE :NEW.CREATED_TIME,
      KEY 'MODIFIED_TIME' VALUE :NEW.MODIFIED_TIME,
      KEY 'CREATED_BY' VALUE :NEW.CREATED_BY,
      KEY 'MODIFIED_BY' VALUE :NEW.MODIFIED_BY,
      KEY 'COMMENT' VALUE :NEW."COMMENT"
      RETURNING CLOB),
            SYS_EXTRACT_UTC(SYSTIMESTAMP), SYS_EXTRACT_UTC(SYSTIMESTAMP));
  ELSIF UPDATING THEN
    INSERT INTO TSCUTDB_AUDIT_V3_EVENTS(SUBSCRIPTION_ID, USER_ENTITY_ID, DESCRIPTION,
                                        OBJECT_ID, OBJECT_TYPE, NEW_DATA, OLD_DATA, CREATED_TIME, MODIFIED_TIME)
    VALUES (L_SUB, L_UID, 'UPDATE', :OLD.TSC_ACCOUNT_ID, 'External Accounts: Tsc Account Id',
            JSON_OBJECT(
      KEY 'TSC_ACCOUNT_ID' VALUE :NEW.TSC_ACCOUNT_ID,
      KEY 'EXTERNAL_ACCOUNT_TYPE' VALUE :NEW.EXTERNAL_ACCOUNT_TYPE,
      KEY 'EXTERNAL_ACCOUNT_ID' VALUE :NEW.EXTERNAL_ACCOUNT_ID,
      KEY 'CREATED_TIME' VALUE :NEW.CREATED_TIME,
      KEY 'MODIFIED_TIME' VALUE :NEW.MODIFIED_TIME,
      KEY 'CREATED_BY' VALUE :NEW.CREATED_BY,
      KEY 'MODIFIED_BY' VALUE :NEW.MODIFIED_BY,
      KEY 'COMMENT' VALUE :NEW."COMMENT"
      RETURNING CLOB),
            JSON_OBJECT(
      KEY 'TSC_ACCOUNT_ID' VALUE :OLD.TSC_ACCOUNT_ID,
      KEY 'EXTERNAL_ACCOUNT_TYPE' VALUE :OLD.EXTERNAL_ACCOUNT_TYPE,
      KEY 'EXTERNAL_ACCOUNT_ID' VALUE :OLD.EXTERNAL_ACCOUNT_ID,
      KEY 'CREATED_TIME' VALUE :OLD.CREATED_TIME,
      KEY 'MODIFIED_TIME' VALUE :OLD.MODIFIED_TIME,
      KEY 'CREATED_BY' VALUE :OLD.CREATED_BY,
      KEY 'MODIFIED_BY' VALUE :OLD.MODIFIED_BY,
      KEY 'COMMENT' VALUE :OLD."COMMENT"
      RETURNING CLOB),
            SYS_EXTRACT_UTC(SYSTIMESTAMP), SYS_EXTRACT_UTC(SYSTIMESTAMP));
  ELSIF DELETING THEN
    INSERT INTO TSCUTDB_AUDIT_V3_EVENTS(SUBSCRIPTION_ID, USER_ENTITY_ID, DESCRIPTION,
                                        OBJECT_ID, OBJECT_TYPE, OLD_DATA, CREATED_TIME, MODIFIED_TIME)
    VALUES (L_SUB, L_UID, 'DELETE', :OLD.TSC_ACCOUNT_ID, 'External Accounts: Tsc Account Id',
            JSON_OBJECT(
      KEY 'TSC_ACCOUNT_ID' VALUE :OLD.TSC_ACCOUNT_ID,
      KEY 'EXTERNAL_ACCOUNT_TYPE' VALUE :OLD.EXTERNAL_ACCOUNT_TYPE,
      KEY 'EXTERNAL_ACCOUNT_ID' VALUE :OLD.EXTERNAL_ACCOUNT_ID,
      KEY 'CREATED_TIME' VALUE :OLD.CREATED_TIME,
      KEY 'MODIFIED_TIME' VALUE :OLD.MODIFIED_TIME,
      KEY 'CREATED_BY' VALUE :OLD.CREATED_BY,
      KEY 'MODIFIED_BY' VALUE :OLD.MODIFIED_BY,
      KEY 'COMMENT' VALUE :OLD."COMMENT"
      RETURNING CLOB),
            SYS_EXTRACT_UTC(SYSTIMESTAMP), SYS_EXTRACT_UTC(SYSTIMESTAMP));
  END IF;
END;
/
ALTER TRIGGER V3_EVENTS_AUDIT_SET_V2_EXTERNAL_ACCOUNTS_AUDIT_TRAIL DISABLE;

CREATE OR REPLACE TRIGGER AUDIT_TRIGGER_FOR_EXTERNAL_LDAP
  AFTER INSERT OR UPDATE OR DELETE ON V2_EXTERNAL_LDAPS
  FOR EACH ROW
BEGIN
  IF DELETING THEN
    INSERT INTO TSCUTDB_AUDIT_V2_EXTERNAL_LDAPS_AUDIT(
      TSC_ACCOUNT_ID, STATUS, DOMAIN_NAME, TYPE, REQUESTER, ACTOR, ACTION_TIME,
      DB_OPERATION, "COMMENT", DOMAIN_VERIFICATION_METHOD, DOMAIN_VERIFICATION_CODE, LEGALLY_ACCEPTED_BY)
    VALUES (:OLD.TSC_ACCOUNT_ID, :OLD.STATUS, :OLD.DOMAIN_NAME, :OLD.TYPE, :OLD.REQUESTER, :OLD.ACTOR,
            :OLD.LAST_MODIFIED_TIME, 'DELETE', :OLD."COMMENT", :OLD.DOMAIN_VERIFICATION_METHOD,
            :OLD.DOMAIN_VERIFICATION_CODE, :OLD.LEGALLY_ACCEPTED_BY);
  ELSIF :NEW.DB_OPERATION <> 'SOFT_DELETE' THEN
    INSERT INTO TSCUTDB_AUDIT_V2_EXTERNAL_LDAPS_AUDIT(
      TSC_ACCOUNT_ID, STATUS, DOMAIN_NAME, TYPE, REQUESTER, ACTOR, ACTION_TIME,
      DB_OPERATION, "COMMENT", DOMAIN_VERIFICATION_METHOD, DOMAIN_VERIFICATION_CODE, LEGALLY_ACCEPTED_BY)
    VALUES (:NEW.TSC_ACCOUNT_ID, :NEW.STATUS, :NEW.DOMAIN_NAME, :NEW.TYPE, :NEW.REQUESTER, :NEW.ACTOR,
            :NEW.LAST_MODIFIED_TIME, :NEW.DB_OPERATION, :NEW."COMMENT", :NEW.DOMAIN_VERIFICATION_METHOD,
            :NEW.DOMAIN_VERIFICATION_CODE, :NEW.LEGALLY_ACCEPTED_BY);
  END IF;
END;
/

CREATE OR REPLACE TRIGGER V2_INVITE_HISTORY_SET_CREATED_TIME
  BEFORE INSERT ON V2_INVITE_HISTORY
  FOR EACH ROW
BEGIN
  :NEW.CREATED_TIME  := ROUND((CAST(SYS_EXTRACT_UTC(SYSTIMESTAMP) AS DATE) - DATE '1970-01-01') * 86400);
  :NEW.MODIFIED_TIME := ROUND((CAST(SYS_EXTRACT_UTC(SYSTIMESTAMP) AS DATE) - DATE '1970-01-01') * 86400);
END;
/

CREATE OR REPLACE TRIGGER UPDATE_ACTION_TIME
  BEFORE INSERT OR UPDATE ON V2_PUBLISHED_API_ACCESS
  FOR EACH ROW
BEGIN
  :NEW.ACTION_TIME := ROUND((CAST(SYS_EXTRACT_UTC(SYSTIMESTAMP) AS DATE) - DATE '1970-01-01') * 86400);
END;
/

CREATE OR REPLACE TRIGGER UPDATE_MODIFIED_TIME_OF_V2_RESOURCES
  BEFORE UPDATE ON V2_RESOURCES
  FOR EACH ROW
BEGIN
  :NEW.MODIFIED_TIME := ROUND((CAST(SYS_EXTRACT_UTC(SYSTIMESTAMP) AS DATE) - DATE '1970-01-01') * 86400);
END;
/

CREATE OR REPLACE TRIGGER V2_SERVICE_ACCOUNTS_SET_CREATED_TIME
  BEFORE INSERT ON V2_SERVICE_ACCOUNTS
  FOR EACH ROW
BEGIN
  :NEW.CREATED_TIME  := ROUND((CAST(SYS_EXTRACT_UTC(SYSTIMESTAMP) AS DATE) - DATE '1970-01-01') * 86400);
  :NEW.MODIFIED_TIME := ROUND((CAST(SYS_EXTRACT_UTC(SYSTIMESTAMP) AS DATE) - DATE '1970-01-01') * 86400);
END;
/

CREATE OR REPLACE TRIGGER V2_SERVICE_ACCOUNTS_SET_MODIFIED_TIME
  BEFORE UPDATE ON V2_SERVICE_ACCOUNTS
  FOR EACH ROW
BEGIN
  :NEW.MODIFIED_TIME := ROUND((CAST(SYS_EXTRACT_UTC(SYSTIMESTAMP) AS DATE) - DATE '1970-01-01') * 86400);
END;
/

CREATE OR REPLACE TRIGGER V3_CP_SERVICE_ACCOUNTS_SET_CREATED_TIME
  BEFORE INSERT ON V3_CP_SERVICE_ACCOUNTS
  FOR EACH ROW
BEGIN
  :NEW.CREATED_TIME  := ROUND((CAST(SYS_EXTRACT_UTC(SYSTIMESTAMP) AS DATE) - DATE '1970-01-01') * 86400);
  :NEW.MODIFIED_TIME := ROUND((CAST(SYS_EXTRACT_UTC(SYSTIMESTAMP) AS DATE) - DATE '1970-01-01') * 86400);
END;
/

CREATE OR REPLACE TRIGGER V3_CP_SERVICE_ACCOUNTS_SET_MODIFIED_TIME
  BEFORE UPDATE ON V3_CP_SERVICE_ACCOUNTS
  FOR EACH ROW
BEGIN
  :NEW.MODIFIED_TIME := ROUND((CAST(SYS_EXTRACT_UTC(SYSTIMESTAMP) AS DATE) - DATE '1970-01-01') * 86400);
END;
/

-- PCP-24064: enforce that every element of AUTHORIZED_USERS exists in V2_USERS.
-- Oracle cannot FK a JSON-array element, so this BEFORE row trigger parses the array
-- and rejects any guid absent from V2_USERS, matching the Postgres CHECK_AUTHORIZED_USERS
-- trigger (V3_CP_SA_CHECK_AUTHORIZED_USERS_FN); fires on every UPDATE because Oracle
-- forbids a CLOB column in a trigger UPDATE OF clause.
CREATE OR REPLACE TRIGGER V3_CP_SERVICE_ACCOUNTS_CHK_AUTH_USERS
  BEFORE INSERT OR UPDATE ON V3_CP_SERVICE_ACCOUNTS
  FOR EACH ROW
DECLARE
  missing_cnt NUMBER;
BEGIN
  IF :NEW.AUTHORIZED_USERS IS NOT NULL THEN
    FOR r IN (SELECT JT.UID_VAL
                FROM JSON_TABLE(:NEW.AUTHORIZED_USERS, '$[*]'
                       COLUMNS (UID_VAL VARCHAR2(255 CHAR) PATH '$')) JT
               WHERE JT.UID_VAL IS NOT NULL) LOOP
      SELECT COUNT(*) INTO missing_cnt FROM V2_USERS WHERE USER_ENTITY_ID = r.UID_VAL;
      IF missing_cnt = 0 THEN
        RAISE_APPLICATION_ERROR(-20010,
          'authorized_users validation failed: user ' || r.UID_VAL || ' does not exist in V2_USERS');
      END IF;
    END LOOP;
  END IF;
END;
/

-- Keep an alert rule's V3_CP_SERVICE_ACCOUNT_REFERENCES row in step with the 'sa_id' entry of
-- its RESOURCE_INSTANCE_METADATA.fields[], matching the Postgres V3_CP_SA_REFS_ALERT_RULE_FN
-- triggers. Fires on every UPDATE because Oracle forbids a CLOB column in a trigger UPDATE OF
-- clause. Oracle reads '' as NULL, so a blank sa_id adds no row.
CREATE OR REPLACE TRIGGER V3_CP_SA_REFS_ALERT_RULE
  AFTER INSERT OR UPDATE OR DELETE ON V3_RESOURCE_INSTANCES
  FOR EACH ROW
DECLARE
  sa VARCHAR2(255 CHAR);
BEGIN
  IF (UPDATING OR DELETING) AND :OLD.RESOURCE_ID = 'ALERT_RULE' THEN
    DELETE FROM V3_CP_SERVICE_ACCOUNT_REFERENCES
     WHERE REFERRER_TYPE = 'ALERT_RULE'
       AND REFERRER_ID   = :OLD.RESOURCE_INSTANCE_ID;
  END IF;

  IF (INSERTING OR UPDATING) AND :NEW.RESOURCE_ID = 'ALERT_RULE' THEN
    BEGIN
      SELECT TRIM(JT.SA_VAL)
        INTO sa
        FROM JSON_TABLE(:NEW.RESOURCE_INSTANCE_METADATA, '$.fields[*]'
               COLUMNS (KEY_VAL VARCHAR2(255 CHAR) PATH '$.key',
                        SA_VAL  VARCHAR2(255 CHAR) PATH '$.value')) JT
       WHERE JT.KEY_VAL = 'sa_id'
         AND ROWNUM = 1;
    EXCEPTION WHEN NO_DATA_FOUND THEN
      sa := NULL;
    END;

    IF sa IS NOT NULL THEN
      INSERT INTO V3_CP_SERVICE_ACCOUNT_REFERENCES (SERVICE_ACCOUNT_ID, REFERRER_TYPE, REFERRER_ID)
      VALUES (sa, 'ALERT_RULE', :NEW.RESOURCE_INSTANCE_ID);
    END IF;
  END IF;
END;
/

CREATE OR REPLACE TRIGGER CLEANUP_DP_LICENSE_SUB
  AFTER DELETE ON V2_SUBSCRIPTIONS
  FOR EACH ROW
BEGIN
  DELETE FROM V3_LICENSES WHERE SCOPE = 'SUBSCRIPTION' AND SCOPE_ID = :OLD.SUBSCRIPTION_ID;
  -- V3_DATA_PLANE_LICENSE_ACTIVATIONS deleted via ON DELETE CASCADE on FK_SUBSCRIPTION
END;
/

CREATE OR REPLACE TRIGGER CLEANUP_FEATURE_INSTANCES_SUB
  BEFORE DELETE ON V2_SUBSCRIPTIONS
  FOR EACH ROW
BEGIN
  DELETE FROM V3_FEATURE_INSTANCES WHERE SUBSCRIPTION_ID = :OLD.SUBSCRIPTION_ID;
END;
/

CREATE OR REPLACE TRIGGER DELETE_TAG_DETAILS_TRIGGER_BY_SUBSCRIPTIONS
  AFTER DELETE ON V2_SUBSCRIPTIONS
  FOR EACH ROW
BEGIN
  DELETE FROM V3_TAGS_AUDIT WHERE SUBSCRIPTION_ID = :OLD.SUBSCRIPTION_ID;
END;
/

CREATE OR REPLACE TRIGGER V3_EVENTS_AUDIT_SET_V2_SUBSCRIPTIONS_AUDIT_TRAIL
  AFTER INSERT OR UPDATE OR DELETE ON V2_SUBSCRIPTIONS
  FOR EACH ROW
DECLARE
  L_SUB VARCHAR2(255 CHAR);
  L_UID VARCHAR2(255 CHAR);
  L_RESOURCE_INSTANCE_IDS CLOB;
  O_L_RESOURCE_INSTANCE_IDS CLOB;
BEGIN
  L_UID := NVL(SYS_CONTEXT('USERENV','CLIENT_IDENTIFIER'), 'platform-default');
  L_SUB := NVL(SYS_CONTEXT('USERENV','CLIENT_IDENTIFIER'), 'platform-internal-subscription');
  IF INSERTING OR UPDATING THEN
    SELECT COALESCE(:NEW.RESOURCE_INSTANCE_IDS, JSON_ARRAY(RETURNING CLOB)) INTO L_RESOURCE_INSTANCE_IDS FROM DUAL;
  END IF;
  IF UPDATING OR DELETING THEN
    SELECT COALESCE(:OLD.RESOURCE_INSTANCE_IDS, JSON_ARRAY(RETURNING CLOB)) INTO O_L_RESOURCE_INSTANCE_IDS FROM DUAL;
  END IF;
  IF INSERTING THEN
    INSERT INTO TSCUTDB_AUDIT_V3_EVENTS(SUBSCRIPTION_ID, USER_ENTITY_ID, DESCRIPTION,
                                        OBJECT_ID, OBJECT_TYPE, NEW_DATA, CREATED_TIME, MODIFIED_TIME)
    VALUES (L_SUB, L_UID, 'CREATE', :NEW.SUBSCRIPTION_ID, 'Subscriptions: Subscription Id',
            JSON_OBJECT(
      KEY 'SUBSCRIPTION_ID' VALUE :NEW.SUBSCRIPTION_ID,
      KEY 'SUBSCRIPTION_TYPE' VALUE :NEW.SUBSCRIPTION_TYPE,
      KEY 'TSC_ACCOUNT_ID' VALUE :NEW.TSC_ACCOUNT_ID,
      KEY 'TENANT_PLAN_ID' VALUE :NEW.TENANT_PLAN_ID,
      KEY 'SEATS' VALUE :NEW.SEATS FORMAT JSON,
      KEY 'STATUS' VALUE :NEW.STATUS,
      KEY 'BUY_TIME' VALUE :NEW.BUY_TIME,
      KEY 'EXPIRY_TIME' VALUE :NEW.EXPIRY_TIME,
      KEY 'EXPIRY_NOTIFICATION_TIME' VALUE :NEW.EXPIRY_NOTIFICATION_TIME,
      KEY 'GRACE_PERIOD_NOTIFICATION_TIME' VALUE :NEW.GRACE_PERIOD_NOTIFICATION_TIME,
      KEY 'EXTERNAL_SUBSCRIPTION_ID' VALUE :NEW.EXTERNAL_SUBSCRIPTION_ID,
      KEY 'MODIFIED_TIME' VALUE :NEW.MODIFIED_TIME,
      KEY 'CAPABILITIES' VALUE :NEW.CAPABILITIES,
      KEY 'CREATED_BY' VALUE :NEW.CREATED_BY,
      KEY 'MODIFIED_BY' VALUE :NEW.MODIFIED_BY,
      KEY 'CREATED_FOR' VALUE :NEW.CREATED_FOR,
      KEY 'MODIFIED_FOR' VALUE :NEW.MODIFIED_FOR,
      KEY 'PARENT_SUBSCRIPTION_ID' VALUE :NEW.PARENT_SUBSCRIPTION_ID,
      KEY 'END_OF_CONTRACT_TIME' VALUE :NEW.END_OF_CONTRACT_TIME,
      KEY 'COMMENT' VALUE :NEW."COMMENT",
      KEY 'SUBSCRIPTION_SOURCE' VALUE :NEW.SUBSCRIPTION_SOURCE,
      KEY 'START_OF_CONTRACT_TIME' VALUE :NEW.START_OF_CONTRACT_TIME,
      KEY 'RESOURCE_INSTANCE_IDS' VALUE L_RESOURCE_INSTANCE_IDS FORMAT JSON,
      KEY 'CONTAINER_REGISTRY_CREDENTIAL' VALUE :NEW.CONTAINER_REGISTRY_CREDENTIAL FORMAT JSON,
      KEY 'HELM_REPO_PREFERENCE' VALUE :NEW.HELM_REPO_PREFERENCE
      RETURNING CLOB),
            SYS_EXTRACT_UTC(SYSTIMESTAMP), SYS_EXTRACT_UTC(SYSTIMESTAMP));
  ELSIF UPDATING THEN
    INSERT INTO TSCUTDB_AUDIT_V3_EVENTS(SUBSCRIPTION_ID, USER_ENTITY_ID, DESCRIPTION,
                                        OBJECT_ID, OBJECT_TYPE, NEW_DATA, OLD_DATA, CREATED_TIME, MODIFIED_TIME)
    VALUES (L_SUB, L_UID, 'UPDATE', :OLD.SUBSCRIPTION_ID, 'Subscriptions: Subscription Id',
            JSON_OBJECT(
      KEY 'SUBSCRIPTION_ID' VALUE :NEW.SUBSCRIPTION_ID,
      KEY 'SUBSCRIPTION_TYPE' VALUE :NEW.SUBSCRIPTION_TYPE,
      KEY 'TSC_ACCOUNT_ID' VALUE :NEW.TSC_ACCOUNT_ID,
      KEY 'TENANT_PLAN_ID' VALUE :NEW.TENANT_PLAN_ID,
      KEY 'SEATS' VALUE :NEW.SEATS FORMAT JSON,
      KEY 'STATUS' VALUE :NEW.STATUS,
      KEY 'BUY_TIME' VALUE :NEW.BUY_TIME,
      KEY 'EXPIRY_TIME' VALUE :NEW.EXPIRY_TIME,
      KEY 'EXPIRY_NOTIFICATION_TIME' VALUE :NEW.EXPIRY_NOTIFICATION_TIME,
      KEY 'GRACE_PERIOD_NOTIFICATION_TIME' VALUE :NEW.GRACE_PERIOD_NOTIFICATION_TIME,
      KEY 'EXTERNAL_SUBSCRIPTION_ID' VALUE :NEW.EXTERNAL_SUBSCRIPTION_ID,
      KEY 'MODIFIED_TIME' VALUE :NEW.MODIFIED_TIME,
      KEY 'CAPABILITIES' VALUE :NEW.CAPABILITIES,
      KEY 'CREATED_BY' VALUE :NEW.CREATED_BY,
      KEY 'MODIFIED_BY' VALUE :NEW.MODIFIED_BY,
      KEY 'CREATED_FOR' VALUE :NEW.CREATED_FOR,
      KEY 'MODIFIED_FOR' VALUE :NEW.MODIFIED_FOR,
      KEY 'PARENT_SUBSCRIPTION_ID' VALUE :NEW.PARENT_SUBSCRIPTION_ID,
      KEY 'END_OF_CONTRACT_TIME' VALUE :NEW.END_OF_CONTRACT_TIME,
      KEY 'COMMENT' VALUE :NEW."COMMENT",
      KEY 'SUBSCRIPTION_SOURCE' VALUE :NEW.SUBSCRIPTION_SOURCE,
      KEY 'START_OF_CONTRACT_TIME' VALUE :NEW.START_OF_CONTRACT_TIME,
      KEY 'RESOURCE_INSTANCE_IDS' VALUE L_RESOURCE_INSTANCE_IDS FORMAT JSON,
      KEY 'CONTAINER_REGISTRY_CREDENTIAL' VALUE :NEW.CONTAINER_REGISTRY_CREDENTIAL FORMAT JSON,
      KEY 'HELM_REPO_PREFERENCE' VALUE :NEW.HELM_REPO_PREFERENCE
      RETURNING CLOB),
            JSON_OBJECT(
      KEY 'SUBSCRIPTION_ID' VALUE :OLD.SUBSCRIPTION_ID,
      KEY 'SUBSCRIPTION_TYPE' VALUE :OLD.SUBSCRIPTION_TYPE,
      KEY 'TSC_ACCOUNT_ID' VALUE :OLD.TSC_ACCOUNT_ID,
      KEY 'TENANT_PLAN_ID' VALUE :OLD.TENANT_PLAN_ID,
      KEY 'SEATS' VALUE :OLD.SEATS FORMAT JSON,
      KEY 'STATUS' VALUE :OLD.STATUS,
      KEY 'BUY_TIME' VALUE :OLD.BUY_TIME,
      KEY 'EXPIRY_TIME' VALUE :OLD.EXPIRY_TIME,
      KEY 'EXPIRY_NOTIFICATION_TIME' VALUE :OLD.EXPIRY_NOTIFICATION_TIME,
      KEY 'GRACE_PERIOD_NOTIFICATION_TIME' VALUE :OLD.GRACE_PERIOD_NOTIFICATION_TIME,
      KEY 'EXTERNAL_SUBSCRIPTION_ID' VALUE :OLD.EXTERNAL_SUBSCRIPTION_ID,
      KEY 'MODIFIED_TIME' VALUE :OLD.MODIFIED_TIME,
      KEY 'CAPABILITIES' VALUE :OLD.CAPABILITIES,
      KEY 'CREATED_BY' VALUE :OLD.CREATED_BY,
      KEY 'MODIFIED_BY' VALUE :OLD.MODIFIED_BY,
      KEY 'CREATED_FOR' VALUE :OLD.CREATED_FOR,
      KEY 'MODIFIED_FOR' VALUE :OLD.MODIFIED_FOR,
      KEY 'PARENT_SUBSCRIPTION_ID' VALUE :OLD.PARENT_SUBSCRIPTION_ID,
      KEY 'END_OF_CONTRACT_TIME' VALUE :OLD.END_OF_CONTRACT_TIME,
      KEY 'COMMENT' VALUE :OLD."COMMENT",
      KEY 'SUBSCRIPTION_SOURCE' VALUE :OLD.SUBSCRIPTION_SOURCE,
      KEY 'START_OF_CONTRACT_TIME' VALUE :OLD.START_OF_CONTRACT_TIME,
      KEY 'RESOURCE_INSTANCE_IDS' VALUE O_L_RESOURCE_INSTANCE_IDS FORMAT JSON,
      KEY 'CONTAINER_REGISTRY_CREDENTIAL' VALUE :OLD.CONTAINER_REGISTRY_CREDENTIAL FORMAT JSON,
      KEY 'HELM_REPO_PREFERENCE' VALUE :OLD.HELM_REPO_PREFERENCE
      RETURNING CLOB),
            SYS_EXTRACT_UTC(SYSTIMESTAMP), SYS_EXTRACT_UTC(SYSTIMESTAMP));
  ELSIF DELETING THEN
    INSERT INTO TSCUTDB_AUDIT_V3_EVENTS(SUBSCRIPTION_ID, USER_ENTITY_ID, DESCRIPTION,
                                        OBJECT_ID, OBJECT_TYPE, OLD_DATA, CREATED_TIME, MODIFIED_TIME)
    VALUES (L_SUB, L_UID, 'DELETE', :OLD.SUBSCRIPTION_ID, 'Subscriptions: Subscription Id',
            JSON_OBJECT(
      KEY 'SUBSCRIPTION_ID' VALUE :OLD.SUBSCRIPTION_ID,
      KEY 'SUBSCRIPTION_TYPE' VALUE :OLD.SUBSCRIPTION_TYPE,
      KEY 'TSC_ACCOUNT_ID' VALUE :OLD.TSC_ACCOUNT_ID,
      KEY 'TENANT_PLAN_ID' VALUE :OLD.TENANT_PLAN_ID,
      KEY 'SEATS' VALUE :OLD.SEATS FORMAT JSON,
      KEY 'STATUS' VALUE :OLD.STATUS,
      KEY 'BUY_TIME' VALUE :OLD.BUY_TIME,
      KEY 'EXPIRY_TIME' VALUE :OLD.EXPIRY_TIME,
      KEY 'EXPIRY_NOTIFICATION_TIME' VALUE :OLD.EXPIRY_NOTIFICATION_TIME,
      KEY 'GRACE_PERIOD_NOTIFICATION_TIME' VALUE :OLD.GRACE_PERIOD_NOTIFICATION_TIME,
      KEY 'EXTERNAL_SUBSCRIPTION_ID' VALUE :OLD.EXTERNAL_SUBSCRIPTION_ID,
      KEY 'MODIFIED_TIME' VALUE :OLD.MODIFIED_TIME,
      KEY 'CAPABILITIES' VALUE :OLD.CAPABILITIES,
      KEY 'CREATED_BY' VALUE :OLD.CREATED_BY,
      KEY 'MODIFIED_BY' VALUE :OLD.MODIFIED_BY,
      KEY 'CREATED_FOR' VALUE :OLD.CREATED_FOR,
      KEY 'MODIFIED_FOR' VALUE :OLD.MODIFIED_FOR,
      KEY 'PARENT_SUBSCRIPTION_ID' VALUE :OLD.PARENT_SUBSCRIPTION_ID,
      KEY 'END_OF_CONTRACT_TIME' VALUE :OLD.END_OF_CONTRACT_TIME,
      KEY 'COMMENT' VALUE :OLD."COMMENT",
      KEY 'SUBSCRIPTION_SOURCE' VALUE :OLD.SUBSCRIPTION_SOURCE,
      KEY 'START_OF_CONTRACT_TIME' VALUE :OLD.START_OF_CONTRACT_TIME,
      KEY 'RESOURCE_INSTANCE_IDS' VALUE O_L_RESOURCE_INSTANCE_IDS FORMAT JSON,
      KEY 'CONTAINER_REGISTRY_CREDENTIAL' VALUE :OLD.CONTAINER_REGISTRY_CREDENTIAL FORMAT JSON,
      KEY 'HELM_REPO_PREFERENCE' VALUE :OLD.HELM_REPO_PREFERENCE
      RETURNING CLOB),
            SYS_EXTRACT_UTC(SYSTIMESTAMP), SYS_EXTRACT_UTC(SYSTIMESTAMP));
  END IF;
END;
/
ALTER TRIGGER V3_EVENTS_AUDIT_SET_V2_SUBSCRIPTIONS_AUDIT_TRAIL DISABLE;

CREATE OR REPLACE TRIGGER V2_SUBSCRIPTIONS_V3_VALIDATE_RESOURCE_INSTANCE_ID_TRIGGER
  BEFORE INSERT OR UPDATE ON V2_SUBSCRIPTIONS
  FOR EACH ROW
DECLARE
  N NUMBER;
BEGIN
  IF :NEW.RESOURCE_INSTANCE_IDS IS NOT NULL THEN
    SELECT COUNT(*) INTO N
      FROM JSON_TABLE(:NEW.RESOURCE_INSTANCE_IDS, '$[*]' COLUMNS (COLUMN_VALUE VARCHAR2(255) PATH '$')) X
     WHERE X.COLUMN_VALUE IS NOT NULL
       AND NOT EXISTS (SELECT 1 FROM V3_RESOURCE_INSTANCES VRI
                        WHERE VRI.RESOURCE_INSTANCE_ID = X.COLUMN_VALUE);
    IF N > 0 THEN RAISE_APPLICATION_ERROR(-20004, 'INVALID RESOURCE_INSTANCE_ID'); END IF;
  END IF;
END;
/

CREATE OR REPLACE TRIGGER VALIDATE_SUBSCRIPTION_ID_FOR_TSC_ACCOUNT_TRIGGER
  BEFORE INSERT ON V2_SUBSCRIPTIONS
  FOR EACH ROW
DECLARE
  L_SUB VARCHAR2(255 CHAR);
BEGIN
  -- Queries its own table. Legal here only because Oracle exempts a
  -- single-row INSERT ... VALUES from the mutating-table rule (ORA-04091);
  -- a multi-row INSERT ... SELECT into V2_SUBSCRIPTIONS would raise it.
  BEGIN
    SELECT SUBSCRIPTION_ID INTO L_SUB FROM V2_SUBSCRIPTIONS
     WHERE TSC_ACCOUNT_ID = :NEW.TSC_ACCOUNT_ID AND ROWNUM = 1;
  EXCEPTION WHEN NO_DATA_FOUND THEN L_SUB := NULL;
  END;
  IF L_SUB IS NOT NULL AND L_SUB <> :NEW.SUBSCRIPTION_ID THEN
    RAISE_APPLICATION_ERROR(-20002, 'SUBSCRIPTION_ID "' || L_SUB || '" IS ALREADY ASSOCIATED TO TSC_ACCOUNT_ID "' || :NEW.TSC_ACCOUNT_ID || '"');
  END IF;
END;
/

CREATE OR REPLACE TRIGGER V2_SUBSCRIPTION_REQUESTS_SET_CREATED_TIME
  BEFORE INSERT ON V2_SUBSCRIPTION_REQUESTS
  FOR EACH ROW
BEGIN
  :NEW.CREATED_TIME  := ROUND((CAST(SYS_EXTRACT_UTC(SYSTIMESTAMP) AS DATE) - DATE '1970-01-01') * 86400);
  :NEW.MODIFIED_TIME := ROUND((CAST(SYS_EXTRACT_UTC(SYSTIMESTAMP) AS DATE) - DATE '1970-01-01') * 86400);
END;
/

CREATE OR REPLACE TRIGGER V2_SUBSCRIPTION_REQUESTS_SET_MODIFIED_TIME
  BEFORE UPDATE ON V2_SUBSCRIPTION_REQUESTS
  FOR EACH ROW
BEGIN
  :NEW.MODIFIED_TIME := ROUND((CAST(SYS_EXTRACT_UTC(SYSTIMESTAMP) AS DATE) - DATE '1970-01-01') * 86400);
END;
/

CREATE OR REPLACE TRIGGER INSERT_DATES_OF_V2_USERS
  BEFORE INSERT ON V2_USERS
  FOR EACH ROW
BEGIN
  :NEW.CREATED_DATE  := ROUND((CAST(SYS_EXTRACT_UTC(SYSTIMESTAMP) AS DATE) - DATE '1970-01-01') * 86400);
  :NEW.MODIFIED_DATE := ROUND((CAST(SYS_EXTRACT_UTC(SYSTIMESTAMP) AS DATE) - DATE '1970-01-01') * 86400);
END;
/

CREATE OR REPLACE TRIGGER UPDATE_MODIFIED_DATE_OF_V2_USERS
  BEFORE UPDATE ON V2_USERS
  FOR EACH ROW
BEGIN
  :NEW.MODIFIED_DATE := ROUND((CAST(SYS_EXTRACT_UTC(SYSTIMESTAMP) AS DATE) - DATE '1970-01-01') * 86400);
END;
/

CREATE OR REPLACE TRIGGER V3_EVENTS_AUDIT_SET_V2_USERS_AUDIT_TRAIL
  AFTER INSERT OR UPDATE OR DELETE ON V2_USERS
  FOR EACH ROW
DECLARE
  L_SUB VARCHAR2(255 CHAR);
  L_UID VARCHAR2(255 CHAR);
BEGIN
  L_UID := NVL(SYS_CONTEXT('USERENV','CLIENT_IDENTIFIER'), 'platform-default');
  L_SUB := NVL(SYS_CONTEXT('USERENV','CLIENT_IDENTIFIER'), 'platform-internal-subscription');
  IF INSERTING THEN
    INSERT INTO TSCUTDB_AUDIT_V3_EVENTS(SUBSCRIPTION_ID, USER_ENTITY_ID, DESCRIPTION,
                                        OBJECT_ID, OBJECT_TYPE, NEW_DATA, CREATED_TIME, MODIFIED_TIME)
    VALUES (L_SUB, L_UID, 'CREATE', :NEW.USER_ENTITY_ID, 'Users: User Entity Id',
            JSON_OBJECT(
      KEY 'USER_ENTITY_ID' VALUE :NEW.USER_ENTITY_ID,
      KEY 'EMAIL' VALUE :NEW.EMAIL,
      KEY 'FIRSTNAME' VALUE :NEW.FIRSTNAME,
      KEY 'LASTNAME' VALUE :NEW.LASTNAME,
      KEY 'CREATED_DATE' VALUE :NEW.CREATED_DATE,
      KEY 'MODIFIED_DATE' VALUE :NEW.MODIFIED_DATE,
      KEY 'CREATED_BY' VALUE :NEW.CREATED_BY,
      KEY 'MODIFIED_BY' VALUE :NEW.MODIFIED_BY,
      KEY 'ACTIVATION_URL' VALUE :NEW.ACTIVATION_URL
      RETURNING CLOB),
            SYS_EXTRACT_UTC(SYSTIMESTAMP), SYS_EXTRACT_UTC(SYSTIMESTAMP));
  ELSIF UPDATING THEN
    INSERT INTO TSCUTDB_AUDIT_V3_EVENTS(SUBSCRIPTION_ID, USER_ENTITY_ID, DESCRIPTION,
                                        OBJECT_ID, OBJECT_TYPE, NEW_DATA, OLD_DATA, CREATED_TIME, MODIFIED_TIME)
    VALUES (L_SUB, L_UID, 'UPDATE', :OLD.USER_ENTITY_ID, 'Users: User Entity Id',
            JSON_OBJECT(
      KEY 'USER_ENTITY_ID' VALUE :NEW.USER_ENTITY_ID,
      KEY 'EMAIL' VALUE :NEW.EMAIL,
      KEY 'FIRSTNAME' VALUE :NEW.FIRSTNAME,
      KEY 'LASTNAME' VALUE :NEW.LASTNAME,
      KEY 'CREATED_DATE' VALUE :NEW.CREATED_DATE,
      KEY 'MODIFIED_DATE' VALUE :NEW.MODIFIED_DATE,
      KEY 'CREATED_BY' VALUE :NEW.CREATED_BY,
      KEY 'MODIFIED_BY' VALUE :NEW.MODIFIED_BY,
      KEY 'ACTIVATION_URL' VALUE :NEW.ACTIVATION_URL
      RETURNING CLOB),
            JSON_OBJECT(
      KEY 'USER_ENTITY_ID' VALUE :OLD.USER_ENTITY_ID,
      KEY 'EMAIL' VALUE :OLD.EMAIL,
      KEY 'FIRSTNAME' VALUE :OLD.FIRSTNAME,
      KEY 'LASTNAME' VALUE :OLD.LASTNAME,
      KEY 'CREATED_DATE' VALUE :OLD.CREATED_DATE,
      KEY 'MODIFIED_DATE' VALUE :OLD.MODIFIED_DATE,
      KEY 'CREATED_BY' VALUE :OLD.CREATED_BY,
      KEY 'MODIFIED_BY' VALUE :OLD.MODIFIED_BY,
      KEY 'ACTIVATION_URL' VALUE :OLD.ACTIVATION_URL
      RETURNING CLOB),
            SYS_EXTRACT_UTC(SYSTIMESTAMP), SYS_EXTRACT_UTC(SYSTIMESTAMP));
  ELSIF DELETING THEN
    INSERT INTO TSCUTDB_AUDIT_V3_EVENTS(SUBSCRIPTION_ID, USER_ENTITY_ID, DESCRIPTION,
                                        OBJECT_ID, OBJECT_TYPE, OLD_DATA, CREATED_TIME, MODIFIED_TIME)
    VALUES (L_SUB, L_UID, 'DELETE', :OLD.USER_ENTITY_ID, 'Users: User Entity Id',
            JSON_OBJECT(
      KEY 'USER_ENTITY_ID' VALUE :OLD.USER_ENTITY_ID,
      KEY 'EMAIL' VALUE :OLD.EMAIL,
      KEY 'FIRSTNAME' VALUE :OLD.FIRSTNAME,
      KEY 'LASTNAME' VALUE :OLD.LASTNAME,
      KEY 'CREATED_DATE' VALUE :OLD.CREATED_DATE,
      KEY 'MODIFIED_DATE' VALUE :OLD.MODIFIED_DATE,
      KEY 'CREATED_BY' VALUE :OLD.CREATED_BY,
      KEY 'MODIFIED_BY' VALUE :OLD.MODIFIED_BY,
      KEY 'ACTIVATION_URL' VALUE :OLD.ACTIVATION_URL
      RETURNING CLOB),
            SYS_EXTRACT_UTC(SYSTIMESTAMP), SYS_EXTRACT_UTC(SYSTIMESTAMP));
  END IF;
END;
/
ALTER TRIGGER V3_EVENTS_AUDIT_SET_V2_USERS_AUDIT_TRAIL DISABLE;

CREATE OR REPLACE TRIGGER UPDATE_MODIFIED_TIME_OF_V2_WHITELIST_CIDRS
  BEFORE UPDATE ON V2_WHITELIST_CIDRS
  FOR EACH ROW
BEGIN
  :NEW.MODIFIED_TIME := ROUND((CAST(SYS_EXTRACT_UTC(SYSTIMESTAMP) AS DATE) - DATE '1970-01-01') * 86400);
END;
/

CREATE OR REPLACE TRIGGER VALIDATE_SUBSCRIPTION_ID_ON_INSERT_V2_WHITELIST_CIDRS
  BEFORE INSERT ON V2_WHITELIST_CIDRS
  FOR EACH ROW
DECLARE
  N NUMBER;
BEGIN
  SELECT COUNT(*) INTO N FROM V2_SUBSCRIPTIONS WHERE SUBSCRIPTION_ID = :NEW.SUBSCRIPTION_ID;
  IF N = 0 THEN
    RAISE_APPLICATION_ERROR(-20001, 'SUBSCRIPTION_ID "' || :NEW.SUBSCRIPTION_ID || '" DOES NOT EXIST IN V2_SUBSCRIPTIONS');
  END IF;
END;
/

CREATE OR REPLACE TRIGGER POPULATE_TAG_DETAILS_TRIGGER_BY_APPS
  AFTER INSERT OR UPDATE ON V3_APPS
  FOR EACH ROW
DECLARE
  L_SUB     VARCHAR2(255 CHAR);
  L_SCOPE   VARCHAR2(32 CHAR);
  L_DETAILS CLOB;
  L_BY      VARCHAR2(255 CHAR);
  L_TIME    NUMBER(19);
  L_FOUND   NUMBER;
  L_NEW     CLOB;
BEGIN
  BEGIN
    SELECT SUBSCRIPTION_ID INTO L_SUB FROM V3_DATA_PLANES WHERE DP_ID = :NEW.DP_ID;
  EXCEPTION WHEN NO_DATA_FOUND THEN L_SUB := NULL;
  END;
  L_SCOPE := 'app';
  L_BY   := NVL(SYS_CONTEXT('USERENV','CLIENT_IDENTIFIER'), 'platform-default');
  L_TIME := ROUND((CAST(SYS_EXTRACT_UTC(SYSTIMESTAMP) AS DATE) - DATE '1970-01-01') * 86400);
  BEGIN
    SELECT TAG_DETAILS, 1 INTO L_DETAILS, L_FOUND FROM V3_TAGS_AUDIT WHERE SUBSCRIPTION_ID = L_SUB;
  EXCEPTION WHEN NO_DATA_FOUND THEN L_FOUND := 0;
  END;
  IF L_FOUND = 0 THEN
    SELECT JSON_SERIALIZE(JSON_ARRAYAGG(JSON_OBJECT(KEY 'tag' VALUE T.TAG_VALUE,
                                                     KEY 'scope' VALUE L_SCOPE,
                                                     KEY 'created_by' VALUE L_BY,
                                                     KEY 'created_time' VALUE L_TIME
                                                     RETURNING VARCHAR2(32767)) RETURNING CLOB) RETURNING CLOB)
      INTO L_NEW FROM JSON_TABLE(:NEW.TAGS, '$[*]' COLUMNS (TAG_VALUE VARCHAR2(4000) PATH '$')) T;
    IF L_NEW IS NULL THEN L_NEW := TO_CLOB('[]'); END IF;
    INSERT INTO V3_TAGS_AUDIT(SUBSCRIPTION_ID, TAG_DETAILS) VALUES (L_SUB, L_NEW);
  ELSE
    -- append only tags not already recorded, preserving the existing entries
    SELECT JSON_SERIALIZE(JSON_ARRAYAGG(J FORMAT JSON RETURNING CLOB) RETURNING CLOB) INTO L_NEW FROM (
      SELECT E.ENTRY AS J
        FROM JSON_TABLE(L_DETAILS, '$[*]' COLUMNS (ENTRY VARCHAR2(4000) FORMAT JSON PATH '$')) E
      UNION ALL
      SELECT JSON_OBJECT(KEY 'tag' VALUE T.TAG_VALUE, KEY 'scope' VALUE L_SCOPE,
                         KEY 'created_by' VALUE L_BY, KEY 'created_time' VALUE L_TIME
                         RETURNING VARCHAR2(32767))
        FROM JSON_TABLE(:NEW.TAGS, '$[*]' COLUMNS (TAG_VALUE VARCHAR2(4000) PATH '$')) T
       WHERE NOT EXISTS (SELECT 1 FROM JSON_TABLE(L_DETAILS, '$[*]' COLUMNS (TAG_ VARCHAR2(4000) PATH '$.tag')) E
                          WHERE E.TAG_ = T.TAG_VALUE));
    UPDATE V3_TAGS_AUDIT SET TAG_DETAILS = L_NEW WHERE SUBSCRIPTION_ID = L_SUB;
  END IF;
END;
/

CREATE OR REPLACE TRIGGER V3_APPS_SET_CREATED_TIME
  BEFORE INSERT ON V3_APPS
  FOR EACH ROW
BEGIN
  :NEW.CREATED_TIME  := ROUND((CAST(SYS_EXTRACT_UTC(SYSTIMESTAMP) AS DATE) - DATE '1970-01-01') * 86400);
  :NEW.MODIFIED_TIME := ROUND((CAST(SYS_EXTRACT_UTC(SYSTIMESTAMP) AS DATE) - DATE '1970-01-01') * 86400);
END;
/

CREATE OR REPLACE TRIGGER V3_APPS_SET_MODIFIED_TIME
  BEFORE UPDATE ON V3_APPS
  FOR EACH ROW
BEGIN
  :NEW.MODIFIED_TIME := ROUND((CAST(SYS_EXTRACT_UTC(SYSTIMESTAMP) AS DATE) - DATE '1970-01-01') * 86400);
END;
/

CREATE OR REPLACE TRIGGER V3_EVENTS_AUDIT_SET_V3_APPS_AUDIT_TRAIL
  AFTER INSERT OR UPDATE OR DELETE ON V3_APPS
  FOR EACH ROW
DECLARE
  L_SUB VARCHAR2(255 CHAR);
  L_UID VARCHAR2(255 CHAR);
  L_TAGS CLOB;
  L_RESOURCE_INSTANCE_IDS CLOB;
  O_L_TAGS CLOB;
  O_L_RESOURCE_INSTANCE_IDS CLOB;
BEGIN
  L_UID := NVL(SYS_CONTEXT('USERENV','CLIENT_IDENTIFIER'), 'platform-default');
  L_SUB := NVL(SYS_CONTEXT('USERENV','CLIENT_IDENTIFIER'), 'platform-internal-subscription');
  IF INSERTING OR UPDATING THEN
    SELECT COALESCE(:NEW.TAGS, JSON_ARRAY(RETURNING CLOB)) INTO L_TAGS FROM DUAL;
    SELECT COALESCE(:NEW.RESOURCE_INSTANCE_IDS, JSON_ARRAY(RETURNING CLOB)) INTO L_RESOURCE_INSTANCE_IDS FROM DUAL;
  END IF;
  IF UPDATING OR DELETING THEN
    SELECT COALESCE(:OLD.TAGS, JSON_ARRAY(RETURNING CLOB)) INTO O_L_TAGS FROM DUAL;
    SELECT COALESCE(:OLD.RESOURCE_INSTANCE_IDS, JSON_ARRAY(RETURNING CLOB)) INTO O_L_RESOURCE_INSTANCE_IDS FROM DUAL;
  END IF;
  IF INSERTING THEN
    INSERT INTO TSCUTDB_AUDIT_V3_EVENTS(SUBSCRIPTION_ID, USER_ENTITY_ID, DESCRIPTION,
                                        OBJECT_ID, OBJECT_TYPE, NEW_DATA, CREATED_TIME, MODIFIED_TIME)
    VALUES (L_SUB, L_UID, 'CREATE', :NEW.APP_ID, 'Apps: App Id',
            JSON_OBJECT(
      KEY 'APP_ID' VALUE :NEW.APP_ID,
      KEY 'APP_NAME' VALUE :NEW.APP_NAME,
      KEY 'APP_VERSION' VALUE :NEW.APP_VERSION FORMAT JSON,
      KEY 'CAPABILITY_INSTANCE_ID' VALUE :NEW.CAPABILITY_INSTANCE_ID,
      KEY 'CAPABILITY_ID' VALUE :NEW.CAPABILITY_ID,
      KEY 'CAPABILITY_VERSION' VALUE :NEW.CAPABILITY_VERSION FORMAT JSON,
      KEY 'DP_ID' VALUE :NEW.DP_ID,
      KEY 'STATE' VALUE :NEW.STATE,
      KEY 'TAGS' VALUE L_TAGS FORMAT JSON,
      KEY 'CREATED_TIME' VALUE :NEW.CREATED_TIME,
      KEY 'MODIFIED_TIME' VALUE :NEW.MODIFIED_TIME,
      KEY 'CREATED_BY' VALUE :NEW.CREATED_BY,
      KEY 'MODIFIED_BY' VALUE :NEW.MODIFIED_BY,
      KEY 'EULA' VALUE :NEW.EULA,
      KEY 'APP_DESCRIPTION' VALUE :NEW.APP_DESCRIPTION,
      KEY 'RESOURCE_INSTANCE_IDS' VALUE L_RESOURCE_INSTANCE_IDS FORMAT JSON,
      KEY 'APP_LINKS' VALUE :NEW.APP_LINKS FORMAT JSON,
      KEY 'DESIRED_REPLICAS' VALUE :NEW.DESIRED_REPLICAS
      RETURNING CLOB),
            SYS_EXTRACT_UTC(SYSTIMESTAMP), SYS_EXTRACT_UTC(SYSTIMESTAMP));
  ELSIF UPDATING THEN
    INSERT INTO TSCUTDB_AUDIT_V3_EVENTS(SUBSCRIPTION_ID, USER_ENTITY_ID, DESCRIPTION,
                                        OBJECT_ID, OBJECT_TYPE, NEW_DATA, OLD_DATA, CREATED_TIME, MODIFIED_TIME)
    VALUES (L_SUB, L_UID, 'UPDATE', :OLD.APP_ID, 'Apps: App Id',
            JSON_OBJECT(
      KEY 'APP_ID' VALUE :NEW.APP_ID,
      KEY 'APP_NAME' VALUE :NEW.APP_NAME,
      KEY 'APP_VERSION' VALUE :NEW.APP_VERSION FORMAT JSON,
      KEY 'CAPABILITY_INSTANCE_ID' VALUE :NEW.CAPABILITY_INSTANCE_ID,
      KEY 'CAPABILITY_ID' VALUE :NEW.CAPABILITY_ID,
      KEY 'CAPABILITY_VERSION' VALUE :NEW.CAPABILITY_VERSION FORMAT JSON,
      KEY 'DP_ID' VALUE :NEW.DP_ID,
      KEY 'STATE' VALUE :NEW.STATE,
      KEY 'TAGS' VALUE L_TAGS FORMAT JSON,
      KEY 'CREATED_TIME' VALUE :NEW.CREATED_TIME,
      KEY 'MODIFIED_TIME' VALUE :NEW.MODIFIED_TIME,
      KEY 'CREATED_BY' VALUE :NEW.CREATED_BY,
      KEY 'MODIFIED_BY' VALUE :NEW.MODIFIED_BY,
      KEY 'EULA' VALUE :NEW.EULA,
      KEY 'APP_DESCRIPTION' VALUE :NEW.APP_DESCRIPTION,
      KEY 'RESOURCE_INSTANCE_IDS' VALUE L_RESOURCE_INSTANCE_IDS FORMAT JSON,
      KEY 'APP_LINKS' VALUE :NEW.APP_LINKS FORMAT JSON,
      KEY 'DESIRED_REPLICAS' VALUE :NEW.DESIRED_REPLICAS
      RETURNING CLOB),
            JSON_OBJECT(
      KEY 'APP_ID' VALUE :OLD.APP_ID,
      KEY 'APP_NAME' VALUE :OLD.APP_NAME,
      KEY 'APP_VERSION' VALUE :OLD.APP_VERSION FORMAT JSON,
      KEY 'CAPABILITY_INSTANCE_ID' VALUE :OLD.CAPABILITY_INSTANCE_ID,
      KEY 'CAPABILITY_ID' VALUE :OLD.CAPABILITY_ID,
      KEY 'CAPABILITY_VERSION' VALUE :OLD.CAPABILITY_VERSION FORMAT JSON,
      KEY 'DP_ID' VALUE :OLD.DP_ID,
      KEY 'STATE' VALUE :OLD.STATE,
      KEY 'TAGS' VALUE O_L_TAGS FORMAT JSON,
      KEY 'CREATED_TIME' VALUE :OLD.CREATED_TIME,
      KEY 'MODIFIED_TIME' VALUE :OLD.MODIFIED_TIME,
      KEY 'CREATED_BY' VALUE :OLD.CREATED_BY,
      KEY 'MODIFIED_BY' VALUE :OLD.MODIFIED_BY,
      KEY 'EULA' VALUE :OLD.EULA,
      KEY 'APP_DESCRIPTION' VALUE :OLD.APP_DESCRIPTION,
      KEY 'RESOURCE_INSTANCE_IDS' VALUE O_L_RESOURCE_INSTANCE_IDS FORMAT JSON,
      KEY 'APP_LINKS' VALUE :OLD.APP_LINKS FORMAT JSON,
      KEY 'DESIRED_REPLICAS' VALUE :OLD.DESIRED_REPLICAS
      RETURNING CLOB),
            SYS_EXTRACT_UTC(SYSTIMESTAMP), SYS_EXTRACT_UTC(SYSTIMESTAMP));
  ELSIF DELETING THEN
    INSERT INTO TSCUTDB_AUDIT_V3_EVENTS(SUBSCRIPTION_ID, USER_ENTITY_ID, DESCRIPTION,
                                        OBJECT_ID, OBJECT_TYPE, OLD_DATA, CREATED_TIME, MODIFIED_TIME)
    VALUES (L_SUB, L_UID, 'DELETE', :OLD.APP_ID, 'Apps: App Id',
            JSON_OBJECT(
      KEY 'APP_ID' VALUE :OLD.APP_ID,
      KEY 'APP_NAME' VALUE :OLD.APP_NAME,
      KEY 'APP_VERSION' VALUE :OLD.APP_VERSION FORMAT JSON,
      KEY 'CAPABILITY_INSTANCE_ID' VALUE :OLD.CAPABILITY_INSTANCE_ID,
      KEY 'CAPABILITY_ID' VALUE :OLD.CAPABILITY_ID,
      KEY 'CAPABILITY_VERSION' VALUE :OLD.CAPABILITY_VERSION FORMAT JSON,
      KEY 'DP_ID' VALUE :OLD.DP_ID,
      KEY 'STATE' VALUE :OLD.STATE,
      KEY 'TAGS' VALUE O_L_TAGS FORMAT JSON,
      KEY 'CREATED_TIME' VALUE :OLD.CREATED_TIME,
      KEY 'MODIFIED_TIME' VALUE :OLD.MODIFIED_TIME,
      KEY 'CREATED_BY' VALUE :OLD.CREATED_BY,
      KEY 'MODIFIED_BY' VALUE :OLD.MODIFIED_BY,
      KEY 'EULA' VALUE :OLD.EULA,
      KEY 'APP_DESCRIPTION' VALUE :OLD.APP_DESCRIPTION,
      KEY 'RESOURCE_INSTANCE_IDS' VALUE O_L_RESOURCE_INSTANCE_IDS FORMAT JSON,
      KEY 'APP_LINKS' VALUE :OLD.APP_LINKS FORMAT JSON,
      KEY 'DESIRED_REPLICAS' VALUE :OLD.DESIRED_REPLICAS
      RETURNING CLOB),
            SYS_EXTRACT_UTC(SYSTIMESTAMP), SYS_EXTRACT_UTC(SYSTIMESTAMP));
  END IF;
END;
/
ALTER TRIGGER V3_EVENTS_AUDIT_SET_V3_APPS_AUDIT_TRAIL DISABLE;

CREATE OR REPLACE TRIGGER V3_VALIDATE_APP_NAMESPACE_RI_TRIGGER
  BEFORE INSERT OR UPDATE ON V3_APPS
  FOR EACH ROW
DECLARE
  N NUMBER;
BEGIN
  IF :NEW.RESOURCE_INSTANCE_IDS IS NOT NULL THEN
    SELECT COUNT(*) INTO N
      FROM JSON_TABLE(:NEW.RESOURCE_INSTANCE_IDS, '$[*]' COLUMNS (COLUMN_VALUE VARCHAR2(255) PATH '$')) X
      JOIN V3_RESOURCE_INSTANCES RI ON RI.RESOURCE_INSTANCE_ID = X.COLUMN_VALUE
     WHERE RI.RESOURCE_ID = 'NAMESPACE' AND RI.SCOPE = 'DATAPLANE' AND RI.SCOPE_ID = :NEW.DP_ID;
    IF N = 0 THEN
      RAISE_APPLICATION_ERROR(-20006, 'App resource_instance_ids must include at least one namespace resource instance for dataplane "' || :NEW.DP_ID || '"');
    END IF;
  END IF;
END;
/

CREATE OR REPLACE TRIGGER V3_VALIDATE_INGRESS_CONTROLLER_INSTANCE_ID_TRIGGER
  BEFORE INSERT OR UPDATE ON V3_APPS
  FOR EACH ROW
DECLARE
  N NUMBER;
BEGIN
  IF :NEW.RESOURCE_INSTANCE_IDS IS NOT NULL THEN
    SELECT COUNT(*) INTO N
      FROM JSON_TABLE(:NEW.RESOURCE_INSTANCE_IDS, '$[*]' COLUMNS (COLUMN_VALUE VARCHAR2(255) PATH '$')) X
     WHERE X.COLUMN_VALUE IS NOT NULL
       AND NOT EXISTS (SELECT 1 FROM V3_RESOURCE_INSTANCES VRI
                        WHERE VRI.RESOURCE_INSTANCE_ID = X.COLUMN_VALUE);
    IF N > 0 THEN RAISE_APPLICATION_ERROR(-20005, 'INVALID INGRESS_CONTROLLER_RESOURCE_INSTANCE_ID'); END IF;
  END IF;
END;
/

CREATE OR REPLACE TRIGGER V3_SET_CHECKPOINTED_VERSION_TRUE_TRIGGER
  BEFORE INSERT ON V3_ARCHIVED_CAPABILITY_INSTANCES
  FOR EACH ROW
BEGIN
  :NEW.CHECKPOINTED_VERSION := 1;
END;
/

CREATE OR REPLACE TRIGGER POPULATE_TAG_DETAILS_TRIGGER_BY_CAPABILITY_INSTANCES
  AFTER INSERT OR UPDATE ON V3_CAPABILITY_INSTANCES
  FOR EACH ROW
DECLARE
  L_SUB     VARCHAR2(255 CHAR);
  L_SCOPE   VARCHAR2(32 CHAR);
  L_DETAILS CLOB;
  L_BY      VARCHAR2(255 CHAR);
  L_TIME    NUMBER(19);
  L_FOUND   NUMBER;
  L_NEW     CLOB;
BEGIN
  -- Fires on INSERT and on an UPDATE that sets any column but MON_LAST_STATUS_UPDATED, as the
  -- Postgres trigger's UPDATE OF list does. Oracle refuses an UPDATE OF list that
  -- names a LOB column (ORA-25006), and several of these are CLOB, so the same rule is
  -- the first statement instead: the per-minute monitoring timestamp write does nothing.
  IF UPDATING AND NOT (UPDATING('CAPABILITY_ID') OR UPDATING('DP_ID') OR UPDATING('VERSION') OR
          UPDATING('STATUS') OR UPDATING('REGION') OR UPDATING('CREATED_TIME') OR
          UPDATING('MODIFIED_TIME') OR UPDATING('CREATED_BY') OR UPDATING('MODIFIED_BY') OR
          UPDATING('TAGS') OR UPDATING('CAPABILITY_INSTANCE_ID') OR UPDATING('CAPABILITY_INSTANCE_NAME') OR
          UPDATING('CAPABILITY_INSTANCE_DESCRIPTION') OR UPDATING('CONCRETE_RECIPE') OR UPDATING('RESOURCE_INSTANCE_IDS') OR
          UPDATING('EULA') OR UPDATING('CAPABILITY_TYPE') OR UPDATING('CAPABILITY_INSTANCE_METADATA') OR
          UPDATING('MONITORING_STATUS') OR UPDATING('MON_MESSAGE')) THEN
    RETURN;
  END IF;
  BEGIN
    SELECT SUBSCRIPTION_ID INTO L_SUB FROM V3_DATA_PLANES WHERE DP_ID = :NEW.DP_ID;
  EXCEPTION WHEN NO_DATA_FOUND THEN L_SUB := NULL;
  END;
  L_SCOPE := 'capability';
  L_BY   := NVL(SYS_CONTEXT('USERENV','CLIENT_IDENTIFIER'), 'platform-default');
  L_TIME := ROUND((CAST(SYS_EXTRACT_UTC(SYSTIMESTAMP) AS DATE) - DATE '1970-01-01') * 86400);
  BEGIN
    SELECT TAG_DETAILS, 1 INTO L_DETAILS, L_FOUND FROM V3_TAGS_AUDIT WHERE SUBSCRIPTION_ID = L_SUB;
  EXCEPTION WHEN NO_DATA_FOUND THEN L_FOUND := 0;
  END;
  IF L_FOUND = 0 THEN
    SELECT JSON_SERIALIZE(JSON_ARRAYAGG(JSON_OBJECT(KEY 'tag' VALUE T.TAG_VALUE,
                                                     KEY 'scope' VALUE L_SCOPE,
                                                     KEY 'created_by' VALUE L_BY,
                                                     KEY 'created_time' VALUE L_TIME
                                                     RETURNING VARCHAR2(32767)) RETURNING CLOB) RETURNING CLOB)
      INTO L_NEW FROM JSON_TABLE(:NEW.TAGS, '$[*]' COLUMNS (TAG_VALUE VARCHAR2(4000) PATH '$')) T;
    IF L_NEW IS NULL THEN L_NEW := TO_CLOB('[]'); END IF;
    INSERT INTO V3_TAGS_AUDIT(SUBSCRIPTION_ID, TAG_DETAILS) VALUES (L_SUB, L_NEW);
  ELSE
    -- append only tags not already recorded, preserving the existing entries
    SELECT JSON_SERIALIZE(JSON_ARRAYAGG(J FORMAT JSON RETURNING CLOB) RETURNING CLOB) INTO L_NEW FROM (
      SELECT E.ENTRY AS J
        FROM JSON_TABLE(L_DETAILS, '$[*]' COLUMNS (ENTRY VARCHAR2(4000) FORMAT JSON PATH '$')) E
      UNION ALL
      SELECT JSON_OBJECT(KEY 'tag' VALUE T.TAG_VALUE, KEY 'scope' VALUE L_SCOPE,
                         KEY 'created_by' VALUE L_BY, KEY 'created_time' VALUE L_TIME
                         RETURNING VARCHAR2(32767))
        FROM JSON_TABLE(:NEW.TAGS, '$[*]' COLUMNS (TAG_VALUE VARCHAR2(4000) PATH '$')) T
       WHERE NOT EXISTS (SELECT 1 FROM JSON_TABLE(L_DETAILS, '$[*]' COLUMNS (TAG_ VARCHAR2(4000) PATH '$.tag')) E
                          WHERE E.TAG_ = T.TAG_VALUE));
    UPDATE V3_TAGS_AUDIT SET TAG_DETAILS = L_NEW WHERE SUBSCRIPTION_ID = L_SUB;
  END IF;
END;
/

CREATE OR REPLACE TRIGGER V3_CAPABILITY_INSTANCES_SET_CREATED_TIME
  BEFORE INSERT ON V3_CAPABILITY_INSTANCES
  FOR EACH ROW
BEGIN
  :NEW.CREATED_TIME  := ROUND((CAST(SYS_EXTRACT_UTC(SYSTIMESTAMP) AS DATE) - DATE '1970-01-01') * 86400);
  :NEW.MODIFIED_TIME := ROUND((CAST(SYS_EXTRACT_UTC(SYSTIMESTAMP) AS DATE) - DATE '1970-01-01') * 86400);
END;
/

CREATE OR REPLACE TRIGGER V3_CAPABILITY_INSTANCES_SET_MODIFIED_TIME
  BEFORE UPDATE ON V3_CAPABILITY_INSTANCES
  FOR EACH ROW
BEGIN
  :NEW.MODIFIED_TIME := ROUND((CAST(SYS_EXTRACT_UTC(SYSTIMESTAMP) AS DATE) - DATE '1970-01-01') * 86400);
END;
/

CREATE OR REPLACE TRIGGER V3_EVENTS_AUDIT_SET_V3_CAPABILITY_INSTANCES_AUDIT_TRAIL
  AFTER INSERT OR UPDATE OR DELETE ON V3_CAPABILITY_INSTANCES
  FOR EACH ROW
DECLARE
  L_SUB VARCHAR2(255 CHAR);
  L_UID VARCHAR2(255 CHAR);
  L_TAGS CLOB;
  L_RESOURCE_INSTANCE_IDS CLOB;
  O_L_TAGS CLOB;
  O_L_RESOURCE_INSTANCE_IDS CLOB;
BEGIN
  L_UID := NVL(SYS_CONTEXT('USERENV','CLIENT_IDENTIFIER'), 'platform-default');
  L_SUB := NVL(SYS_CONTEXT('USERENV','CLIENT_IDENTIFIER'), 'platform-internal-subscription');
  IF INSERTING OR UPDATING THEN
    SELECT COALESCE(:NEW.TAGS, JSON_ARRAY(RETURNING CLOB)) INTO L_TAGS FROM DUAL;
    SELECT COALESCE(:NEW.RESOURCE_INSTANCE_IDS, JSON_ARRAY(RETURNING CLOB)) INTO L_RESOURCE_INSTANCE_IDS FROM DUAL;
  END IF;
  IF UPDATING OR DELETING THEN
    SELECT COALESCE(:OLD.TAGS, JSON_ARRAY(RETURNING CLOB)) INTO O_L_TAGS FROM DUAL;
    SELECT COALESCE(:OLD.RESOURCE_INSTANCE_IDS, JSON_ARRAY(RETURNING CLOB)) INTO O_L_RESOURCE_INSTANCE_IDS FROM DUAL;
  END IF;
  IF INSERTING THEN
    INSERT INTO TSCUTDB_AUDIT_V3_EVENTS(SUBSCRIPTION_ID, USER_ENTITY_ID, DESCRIPTION,
                                        OBJECT_ID, OBJECT_TYPE, NEW_DATA, CREATED_TIME, MODIFIED_TIME)
    VALUES (L_SUB, L_UID, 'CREATE', :NEW.CAPABILITY_INSTANCE_ID, 'Capability Instances: Capability Instance Id',
            JSON_OBJECT(
      KEY 'CAPABILITY_ID' VALUE :NEW.CAPABILITY_ID,
      KEY 'DP_ID' VALUE :NEW.DP_ID,
      KEY 'VERSION' VALUE :NEW.VERSION FORMAT JSON,
      KEY 'STATUS' VALUE :NEW.STATUS,
      KEY 'REGION' VALUE :NEW.REGION,
      KEY 'CREATED_TIME' VALUE :NEW.CREATED_TIME,
      KEY 'MODIFIED_TIME' VALUE :NEW.MODIFIED_TIME,
      KEY 'CREATED_BY' VALUE :NEW.CREATED_BY,
      KEY 'MODIFIED_BY' VALUE :NEW.MODIFIED_BY,
      KEY 'TAGS' VALUE L_TAGS FORMAT JSON,
      KEY 'CAPABILITY_INSTANCE_ID' VALUE :NEW.CAPABILITY_INSTANCE_ID,
      KEY 'CAPABILITY_INSTANCE_NAME' VALUE :NEW.CAPABILITY_INSTANCE_NAME,
      KEY 'CAPABILITY_INSTANCE_DESCRIPTION' VALUE :NEW.CAPABILITY_INSTANCE_DESCRIPTION,
      KEY 'CONCRETE_RECIPE' VALUE :NEW.CONCRETE_RECIPE FORMAT JSON,
      KEY 'RESOURCE_INSTANCE_IDS' VALUE L_RESOURCE_INSTANCE_IDS FORMAT JSON,
      KEY 'EULA' VALUE :NEW.EULA,
      KEY 'CAPABILITY_TYPE' VALUE :NEW.CAPABILITY_TYPE,
      KEY 'CAPABILITY_INSTANCE_METADATA' VALUE :NEW.CAPABILITY_INSTANCE_METADATA FORMAT JSON,
      KEY 'MONITORING_STATUS' VALUE :NEW.MONITORING_STATUS
      RETURNING CLOB),
            SYS_EXTRACT_UTC(SYSTIMESTAMP), SYS_EXTRACT_UTC(SYSTIMESTAMP));
  ELSIF UPDATING THEN
    INSERT INTO TSCUTDB_AUDIT_V3_EVENTS(SUBSCRIPTION_ID, USER_ENTITY_ID, DESCRIPTION,
                                        OBJECT_ID, OBJECT_TYPE, NEW_DATA, OLD_DATA, CREATED_TIME, MODIFIED_TIME)
    VALUES (L_SUB, L_UID, 'UPDATE', :OLD.CAPABILITY_INSTANCE_ID, 'Capability Instances: Capability Instance Id',
            JSON_OBJECT(
      KEY 'CAPABILITY_ID' VALUE :NEW.CAPABILITY_ID,
      KEY 'DP_ID' VALUE :NEW.DP_ID,
      KEY 'VERSION' VALUE :NEW.VERSION FORMAT JSON,
      KEY 'STATUS' VALUE :NEW.STATUS,
      KEY 'REGION' VALUE :NEW.REGION,
      KEY 'CREATED_TIME' VALUE :NEW.CREATED_TIME,
      KEY 'MODIFIED_TIME' VALUE :NEW.MODIFIED_TIME,
      KEY 'CREATED_BY' VALUE :NEW.CREATED_BY,
      KEY 'MODIFIED_BY' VALUE :NEW.MODIFIED_BY,
      KEY 'TAGS' VALUE L_TAGS FORMAT JSON,
      KEY 'CAPABILITY_INSTANCE_ID' VALUE :NEW.CAPABILITY_INSTANCE_ID,
      KEY 'CAPABILITY_INSTANCE_NAME' VALUE :NEW.CAPABILITY_INSTANCE_NAME,
      KEY 'CAPABILITY_INSTANCE_DESCRIPTION' VALUE :NEW.CAPABILITY_INSTANCE_DESCRIPTION,
      KEY 'CONCRETE_RECIPE' VALUE :NEW.CONCRETE_RECIPE FORMAT JSON,
      KEY 'RESOURCE_INSTANCE_IDS' VALUE L_RESOURCE_INSTANCE_IDS FORMAT JSON,
      KEY 'EULA' VALUE :NEW.EULA,
      KEY 'CAPABILITY_TYPE' VALUE :NEW.CAPABILITY_TYPE,
      KEY 'CAPABILITY_INSTANCE_METADATA' VALUE :NEW.CAPABILITY_INSTANCE_METADATA FORMAT JSON,
      KEY 'MONITORING_STATUS' VALUE :NEW.MONITORING_STATUS
      RETURNING CLOB),
            JSON_OBJECT(
      KEY 'CAPABILITY_ID' VALUE :OLD.CAPABILITY_ID,
      KEY 'DP_ID' VALUE :OLD.DP_ID,
      KEY 'VERSION' VALUE :OLD.VERSION FORMAT JSON,
      KEY 'STATUS' VALUE :OLD.STATUS,
      KEY 'REGION' VALUE :OLD.REGION,
      KEY 'CREATED_TIME' VALUE :OLD.CREATED_TIME,
      KEY 'MODIFIED_TIME' VALUE :OLD.MODIFIED_TIME,
      KEY 'CREATED_BY' VALUE :OLD.CREATED_BY,
      KEY 'MODIFIED_BY' VALUE :OLD.MODIFIED_BY,
      KEY 'TAGS' VALUE O_L_TAGS FORMAT JSON,
      KEY 'CAPABILITY_INSTANCE_ID' VALUE :OLD.CAPABILITY_INSTANCE_ID,
      KEY 'CAPABILITY_INSTANCE_NAME' VALUE :OLD.CAPABILITY_INSTANCE_NAME,
      KEY 'CAPABILITY_INSTANCE_DESCRIPTION' VALUE :OLD.CAPABILITY_INSTANCE_DESCRIPTION,
      KEY 'CONCRETE_RECIPE' VALUE :OLD.CONCRETE_RECIPE FORMAT JSON,
      KEY 'RESOURCE_INSTANCE_IDS' VALUE O_L_RESOURCE_INSTANCE_IDS FORMAT JSON,
      KEY 'EULA' VALUE :OLD.EULA,
      KEY 'CAPABILITY_TYPE' VALUE :OLD.CAPABILITY_TYPE,
      KEY 'CAPABILITY_INSTANCE_METADATA' VALUE :OLD.CAPABILITY_INSTANCE_METADATA FORMAT JSON,
      KEY 'MONITORING_STATUS' VALUE :OLD.MONITORING_STATUS
      RETURNING CLOB),
            SYS_EXTRACT_UTC(SYSTIMESTAMP), SYS_EXTRACT_UTC(SYSTIMESTAMP));
  ELSIF DELETING THEN
    INSERT INTO TSCUTDB_AUDIT_V3_EVENTS(SUBSCRIPTION_ID, USER_ENTITY_ID, DESCRIPTION,
                                        OBJECT_ID, OBJECT_TYPE, OLD_DATA, CREATED_TIME, MODIFIED_TIME)
    VALUES (L_SUB, L_UID, 'DELETE', :OLD.CAPABILITY_INSTANCE_ID, 'Capability Instances: Capability Instance Id',
            JSON_OBJECT(
      KEY 'CAPABILITY_ID' VALUE :OLD.CAPABILITY_ID,
      KEY 'DP_ID' VALUE :OLD.DP_ID,
      KEY 'VERSION' VALUE :OLD.VERSION FORMAT JSON,
      KEY 'STATUS' VALUE :OLD.STATUS,
      KEY 'REGION' VALUE :OLD.REGION,
      KEY 'CREATED_TIME' VALUE :OLD.CREATED_TIME,
      KEY 'MODIFIED_TIME' VALUE :OLD.MODIFIED_TIME,
      KEY 'CREATED_BY' VALUE :OLD.CREATED_BY,
      KEY 'MODIFIED_BY' VALUE :OLD.MODIFIED_BY,
      KEY 'TAGS' VALUE O_L_TAGS FORMAT JSON,
      KEY 'CAPABILITY_INSTANCE_ID' VALUE :OLD.CAPABILITY_INSTANCE_ID,
      KEY 'CAPABILITY_INSTANCE_NAME' VALUE :OLD.CAPABILITY_INSTANCE_NAME,
      KEY 'CAPABILITY_INSTANCE_DESCRIPTION' VALUE :OLD.CAPABILITY_INSTANCE_DESCRIPTION,
      KEY 'CONCRETE_RECIPE' VALUE :OLD.CONCRETE_RECIPE FORMAT JSON,
      KEY 'RESOURCE_INSTANCE_IDS' VALUE O_L_RESOURCE_INSTANCE_IDS FORMAT JSON,
      KEY 'EULA' VALUE :OLD.EULA,
      KEY 'CAPABILITY_TYPE' VALUE :OLD.CAPABILITY_TYPE,
      KEY 'CAPABILITY_INSTANCE_METADATA' VALUE :OLD.CAPABILITY_INSTANCE_METADATA FORMAT JSON,
      KEY 'MONITORING_STATUS' VALUE :OLD.MONITORING_STATUS
      RETURNING CLOB),
            SYS_EXTRACT_UTC(SYSTIMESTAMP), SYS_EXTRACT_UTC(SYSTIMESTAMP));
  END IF;
END;
/
ALTER TRIGGER V3_EVENTS_AUDIT_SET_V3_CAPABILITY_INSTANCES_AUDIT_TRAIL DISABLE;

CREATE OR REPLACE TRIGGER V3_VALIDATE_CAPABILITY_NAMESPACE_RI_TRIGGER
  BEFORE INSERT OR UPDATE ON V3_CAPABILITY_INSTANCES
  FOR EACH ROW
DECLARE
  N NUMBER;
BEGIN
  IF :NEW.RESOURCE_INSTANCE_IDS IS NOT NULL THEN
    SELECT COUNT(*) INTO N
      FROM JSON_TABLE(:NEW.RESOURCE_INSTANCE_IDS, '$[*]' COLUMNS (COLUMN_VALUE VARCHAR2(255) PATH '$')) X
      JOIN V3_RESOURCE_INSTANCES RI ON RI.RESOURCE_INSTANCE_ID = X.COLUMN_VALUE
     WHERE RI.RESOURCE_ID = 'NAMESPACE' AND RI.SCOPE = 'DATAPLANE' AND RI.SCOPE_ID = :NEW.DP_ID;
    IF N = 0 THEN
      RAISE_APPLICATION_ERROR(-20007, 'Capability instance resource_instance_ids must include at least one namespace resource instance for dataplane "' || :NEW.DP_ID || '"');
    END IF;
  END IF;
END;
/

CREATE OR REPLACE TRIGGER V3_CAPABILITY_INSTANCES_V3_VALIDATE_RESOURCE_INSTANCE_ID_TRIGGER
  BEFORE INSERT OR UPDATE ON V3_CAPABILITY_INSTANCES
  FOR EACH ROW
DECLARE
  N NUMBER;
BEGIN
  -- Fires on INSERT and on an UPDATE that sets any column but MON_LAST_STATUS_UPDATED, as the
  -- Postgres trigger's UPDATE OF list does. Oracle refuses an UPDATE OF list that
  -- names a LOB column (ORA-25006), and several of these are CLOB, so the same rule is
  -- the first statement instead: the per-minute monitoring timestamp write does nothing.
  IF UPDATING AND NOT (UPDATING('CAPABILITY_ID') OR UPDATING('DP_ID') OR UPDATING('VERSION') OR
          UPDATING('STATUS') OR UPDATING('REGION') OR UPDATING('CREATED_TIME') OR
          UPDATING('MODIFIED_TIME') OR UPDATING('CREATED_BY') OR UPDATING('MODIFIED_BY') OR
          UPDATING('TAGS') OR UPDATING('CAPABILITY_INSTANCE_ID') OR UPDATING('CAPABILITY_INSTANCE_NAME') OR
          UPDATING('CAPABILITY_INSTANCE_DESCRIPTION') OR UPDATING('CONCRETE_RECIPE') OR UPDATING('RESOURCE_INSTANCE_IDS') OR
          UPDATING('EULA') OR UPDATING('CAPABILITY_TYPE') OR UPDATING('CAPABILITY_INSTANCE_METADATA') OR
          UPDATING('MONITORING_STATUS') OR UPDATING('MON_MESSAGE')) THEN
    RETURN;
  END IF;
  IF :NEW.RESOURCE_INSTANCE_IDS IS NOT NULL THEN
    SELECT COUNT(*) INTO N
      FROM JSON_TABLE(:NEW.RESOURCE_INSTANCE_IDS, '$[*]' COLUMNS (COLUMN_VALUE VARCHAR2(255) PATH '$')) X
     WHERE X.COLUMN_VALUE IS NOT NULL
       AND NOT EXISTS (SELECT 1 FROM V3_RESOURCE_INSTANCES VRI
                        WHERE VRI.RESOURCE_INSTANCE_ID = X.COLUMN_VALUE);
    IF N > 0 THEN RAISE_APPLICATION_ERROR(-20004, 'INVALID RESOURCE_INSTANCE_ID'); END IF;
  END IF;
END;
/

CREATE OR REPLACE TRIGGER V3_CAPABILITY_METADATA_SET_CREATED_BY
  BEFORE INSERT ON V3_CAPABILITY_METADATA
  FOR EACH ROW
BEGIN
  IF INSERTING THEN
    :NEW.CREATED_BY  := NVL(SYS_CONTEXT('USERENV','CLIENT_IDENTIFIER'), 'platform-default');
    :NEW.MODIFIED_BY := NVL(SYS_CONTEXT('USERENV','CLIENT_IDENTIFIER'), 'platform-default');
  ELSIF UPDATING THEN
    :NEW.MODIFIED_BY := NVL(SYS_CONTEXT('USERENV','CLIENT_IDENTIFIER'), 'platform-default');
  END IF;
END;
/

CREATE OR REPLACE TRIGGER V3_CAPABILITY_METADATA_SET_CREATED_TIME
  BEFORE INSERT ON V3_CAPABILITY_METADATA
  FOR EACH ROW
BEGIN
  :NEW.CREATED_TIME  := ROUND((CAST(SYS_EXTRACT_UTC(SYSTIMESTAMP) AS DATE) - DATE '1970-01-01') * 86400);
  :NEW.MODIFIED_TIME := ROUND((CAST(SYS_EXTRACT_UTC(SYSTIMESTAMP) AS DATE) - DATE '1970-01-01') * 86400);
END;
/

CREATE OR REPLACE TRIGGER V3_CAPABILITY_METADATA_SET_MODIFIED_BY
  BEFORE UPDATE ON V3_CAPABILITY_METADATA
  FOR EACH ROW
BEGIN
  IF INSERTING THEN
    :NEW.CREATED_BY  := NVL(SYS_CONTEXT('USERENV','CLIENT_IDENTIFIER'), 'platform-default');
    :NEW.MODIFIED_BY := NVL(SYS_CONTEXT('USERENV','CLIENT_IDENTIFIER'), 'platform-default');
  ELSIF UPDATING THEN
    :NEW.MODIFIED_BY := NVL(SYS_CONTEXT('USERENV','CLIENT_IDENTIFIER'), 'platform-default');
  END IF;
END;
/

CREATE OR REPLACE TRIGGER V3_CAPABILITY_METADATA_SET_MODIFIED_TIME
  BEFORE UPDATE ON V3_CAPABILITY_METADATA
  FOR EACH ROW
BEGIN
  :NEW.MODIFIED_TIME := ROUND((CAST(SYS_EXTRACT_UTC(SYSTIMESTAMP) AS DATE) - DATE '1970-01-01') * 86400);
END;
/

CREATE OR REPLACE TRIGGER CLEANUP_DP_LICENSE_DP
  AFTER DELETE ON V3_DATA_PLANES
  FOR EACH ROW
BEGIN
  DELETE FROM V3_LICENSES WHERE SCOPE = 'DATAPLANE' AND SCOPE_ID = :OLD.DP_ID;
  -- V3_DATA_PLANE_LICENSE_ACTIVATIONS deleted via ON DELETE CASCADE on FK_DP
END;
/

CREATE OR REPLACE TRIGGER INSERT_DATES_OF_V3_DATA_PLANES
  BEFORE INSERT ON V3_DATA_PLANES
  FOR EACH ROW
BEGIN
  :NEW.CREATED_DATE  := ROUND((CAST(SYS_EXTRACT_UTC(SYSTIMESTAMP) AS DATE) - DATE '1970-01-01') * 86400);
  :NEW.MODIFIED_DATE := ROUND((CAST(SYS_EXTRACT_UTC(SYSTIMESTAMP) AS DATE) - DATE '1970-01-01') * 86400);
END;
/

CREATE OR REPLACE TRIGGER POPULATE_TAG_DETAILS_TRIGGER_BY_DATAPLANES
  AFTER INSERT OR UPDATE ON V3_DATA_PLANES
  FOR EACH ROW
DECLARE
  L_SUB     VARCHAR2(255 CHAR);
  L_SCOPE   VARCHAR2(32 CHAR);
  L_DETAILS CLOB;
  L_BY      VARCHAR2(255 CHAR);
  L_TIME    NUMBER(19);
  L_FOUND   NUMBER;
  L_NEW     CLOB;
BEGIN
  -- Fires on INSERT and on an UPDATE that sets any column but MON_LAST_STATUS_UPDATED and
  -- CONNECTIVITY_STATUS_LAST_UPDATED, as the
  -- Postgres trigger's UPDATE OF list does. Oracle refuses an UPDATE OF list that
  -- names a LOB column (ORA-25006), and several of these are CLOB, so the same rule is
  -- the first statement instead: the per-minute monitoring timestamp write does nothing.
  IF UPDATING AND NOT (UPDATING('SUBSCRIPTION_ID') OR UPDATING('DP_ID') OR UPDATING('NAME') OR
          UPDATING('DESCRIPTION') OR UPDATING('HOST_CLOUD_TYPE') OR UPDATING('STATUS') OR
          UPDATING('REGISTERED_REGION') OR UPDATING('RUNNING_REGION') OR UPDATING('CREATED_DATE') OR
          UPDATING('MODIFIED_DATE') OR UPDATING('CREATED_BY') OR UPDATING('MODIFIED_BY') OR
          UPDATING('TAGS') OR UPDATING('RESOURCE_INSTANCE_IDS') OR UPDATING('DP_CONFIG') OR
          UPDATING('EULA') OR UPDATING('CONTAINER_REGISTRY_CREDENTIAL') OR UPDATING('OAUTH2_CREDENTIAL') OR
          UPDATING('CONNECTION_DETAILS') OR UPDATING('MONITORING_STATUS') OR UPDATING('MON_MESSAGE') OR
          UPDATING('CONNECTIVITY_STATUS')) THEN
    RETURN;
  END IF;
  L_SUB := :NEW.SUBSCRIPTION_ID;
  L_SCOPE := 'dp';
  L_BY   := NVL(SYS_CONTEXT('USERENV','CLIENT_IDENTIFIER'), 'platform-default');
  L_TIME := ROUND((CAST(SYS_EXTRACT_UTC(SYSTIMESTAMP) AS DATE) - DATE '1970-01-01') * 86400);
  BEGIN
    SELECT TAG_DETAILS, 1 INTO L_DETAILS, L_FOUND FROM V3_TAGS_AUDIT WHERE SUBSCRIPTION_ID = L_SUB;
  EXCEPTION WHEN NO_DATA_FOUND THEN L_FOUND := 0;
  END;
  IF L_FOUND = 0 THEN
    SELECT JSON_SERIALIZE(JSON_ARRAYAGG(JSON_OBJECT(KEY 'tag' VALUE T.TAG_VALUE,
                                                     KEY 'scope' VALUE L_SCOPE,
                                                     KEY 'created_by' VALUE L_BY,
                                                     KEY 'created_time' VALUE L_TIME
                                                     RETURNING VARCHAR2(32767)) RETURNING CLOB) RETURNING CLOB)
      INTO L_NEW FROM JSON_TABLE(:NEW.TAGS, '$[*]' COLUMNS (TAG_VALUE VARCHAR2(4000) PATH '$')) T;
    IF L_NEW IS NULL THEN L_NEW := TO_CLOB('[]'); END IF;
    INSERT INTO V3_TAGS_AUDIT(SUBSCRIPTION_ID, TAG_DETAILS) VALUES (L_SUB, L_NEW);
  ELSE
    -- append only tags not already recorded, preserving the existing entries
    SELECT JSON_SERIALIZE(JSON_ARRAYAGG(J FORMAT JSON RETURNING CLOB) RETURNING CLOB) INTO L_NEW FROM (
      SELECT E.ENTRY AS J
        FROM JSON_TABLE(L_DETAILS, '$[*]' COLUMNS (ENTRY VARCHAR2(4000) FORMAT JSON PATH '$')) E
      UNION ALL
      SELECT JSON_OBJECT(KEY 'tag' VALUE T.TAG_VALUE, KEY 'scope' VALUE L_SCOPE,
                         KEY 'created_by' VALUE L_BY, KEY 'created_time' VALUE L_TIME
                         RETURNING VARCHAR2(32767))
        FROM JSON_TABLE(:NEW.TAGS, '$[*]' COLUMNS (TAG_VALUE VARCHAR2(4000) PATH '$')) T
       WHERE NOT EXISTS (SELECT 1 FROM JSON_TABLE(L_DETAILS, '$[*]' COLUMNS (TAG_ VARCHAR2(4000) PATH '$.tag')) E
                          WHERE E.TAG_ = T.TAG_VALUE));
    UPDATE V3_TAGS_AUDIT SET TAG_DETAILS = L_NEW WHERE SUBSCRIPTION_ID = L_SUB;
  END IF;
END;
/

CREATE OR REPLACE TRIGGER UPDATE_MODIFIED_DATE_OF_V3_DATA_PLANES
  BEFORE UPDATE ON V3_DATA_PLANES
  FOR EACH ROW
BEGIN
  :NEW.MODIFIED_DATE := ROUND((CAST(SYS_EXTRACT_UTC(SYSTIMESTAMP) AS DATE) - DATE '1970-01-01') * 86400);
END;
/

CREATE OR REPLACE TRIGGER V3_EVENTS_AUDIT_SET_V3_DATA_PLANES_AUDIT_TRAIL
  AFTER INSERT OR UPDATE OR DELETE ON V3_DATA_PLANES
  FOR EACH ROW
DECLARE
  L_SUB VARCHAR2(255 CHAR);
  L_UID VARCHAR2(255 CHAR);
  L_TAGS CLOB;
  L_RESOURCE_INSTANCE_IDS CLOB;
  O_L_TAGS CLOB;
  O_L_RESOURCE_INSTANCE_IDS CLOB;
BEGIN
  L_UID := NVL(SYS_CONTEXT('USERENV','CLIENT_IDENTIFIER'), 'platform-default');
  L_SUB := NVL(SYS_CONTEXT('USERENV','CLIENT_IDENTIFIER'), 'platform-internal-subscription');
  IF INSERTING OR UPDATING THEN
    SELECT COALESCE(:NEW.TAGS, JSON_ARRAY(RETURNING CLOB)) INTO L_TAGS FROM DUAL;
    SELECT COALESCE(:NEW.RESOURCE_INSTANCE_IDS, JSON_ARRAY(RETURNING CLOB)) INTO L_RESOURCE_INSTANCE_IDS FROM DUAL;
  END IF;
  IF UPDATING OR DELETING THEN
    SELECT COALESCE(:OLD.TAGS, JSON_ARRAY(RETURNING CLOB)) INTO O_L_TAGS FROM DUAL;
    SELECT COALESCE(:OLD.RESOURCE_INSTANCE_IDS, JSON_ARRAY(RETURNING CLOB)) INTO O_L_RESOURCE_INSTANCE_IDS FROM DUAL;
  END IF;
  IF INSERTING THEN
    INSERT INTO TSCUTDB_AUDIT_V3_EVENTS(SUBSCRIPTION_ID, USER_ENTITY_ID, DESCRIPTION,
                                        OBJECT_ID, OBJECT_TYPE, NEW_DATA, CREATED_TIME, MODIFIED_TIME)
    VALUES (L_SUB, L_UID, 'CREATE', :NEW.DP_ID, 'Dataplanes: Dp Id',
            JSON_OBJECT(
      KEY 'DP_ID' VALUE :NEW.DP_ID,
      KEY 'NAME' VALUE :NEW.NAME,
      KEY 'DESCRIPTION' VALUE :NEW.DESCRIPTION,
      KEY 'HOST_CLOUD_TYPE' VALUE :NEW.HOST_CLOUD_TYPE FORMAT JSON,
      KEY 'STATUS' VALUE :NEW.STATUS,
      KEY 'REGISTERED_REGION' VALUE :NEW.REGISTERED_REGION,
      KEY 'RUNNING_REGION' VALUE :NEW.RUNNING_REGION,
      KEY 'CREATED_DATE' VALUE :NEW.CREATED_DATE,
      KEY 'MODIFIED_DATE' VALUE :NEW.MODIFIED_DATE,
      KEY 'CREATED_BY' VALUE :NEW.CREATED_BY,
      KEY 'MODIFIED_BY' VALUE :NEW.MODIFIED_BY,
      KEY 'TAGS' VALUE L_TAGS FORMAT JSON,
      KEY 'SUBSCRIPTION_ID' VALUE :NEW.SUBSCRIPTION_ID,
      KEY 'RESOURCE_INSTANCE_IDS' VALUE L_RESOURCE_INSTANCE_IDS FORMAT JSON,
      KEY 'DP_CONFIG' VALUE :NEW.DP_CONFIG FORMAT JSON,
      KEY 'EULA' VALUE :NEW.EULA,
      KEY 'CONTAINER_REGISTRY_CREDENTIAL' VALUE :NEW.CONTAINER_REGISTRY_CREDENTIAL FORMAT JSON,
      KEY 'OAUTH2_CREDENTIAL' VALUE :NEW.OAUTH2_CREDENTIAL FORMAT JSON,
      KEY 'CONNECTION_DETAILS' VALUE :NEW.CONNECTION_DETAILS FORMAT JSON,
      KEY 'MONITORING_STATUS' VALUE :NEW.MONITORING_STATUS
      RETURNING CLOB),
            SYS_EXTRACT_UTC(SYSTIMESTAMP), SYS_EXTRACT_UTC(SYSTIMESTAMP));
  ELSIF UPDATING THEN
    INSERT INTO TSCUTDB_AUDIT_V3_EVENTS(SUBSCRIPTION_ID, USER_ENTITY_ID, DESCRIPTION,
                                        OBJECT_ID, OBJECT_TYPE, NEW_DATA, OLD_DATA, CREATED_TIME, MODIFIED_TIME)
    VALUES (L_SUB, L_UID, 'UPDATE', :OLD.DP_ID, 'Dataplanes: Dp Id',
            JSON_OBJECT(
      KEY 'DP_ID' VALUE :NEW.DP_ID,
      KEY 'NAME' VALUE :NEW.NAME,
      KEY 'DESCRIPTION' VALUE :NEW.DESCRIPTION,
      KEY 'HOST_CLOUD_TYPE' VALUE :NEW.HOST_CLOUD_TYPE FORMAT JSON,
      KEY 'STATUS' VALUE :NEW.STATUS,
      KEY 'REGISTERED_REGION' VALUE :NEW.REGISTERED_REGION,
      KEY 'RUNNING_REGION' VALUE :NEW.RUNNING_REGION,
      KEY 'CREATED_DATE' VALUE :NEW.CREATED_DATE,
      KEY 'MODIFIED_DATE' VALUE :NEW.MODIFIED_DATE,
      KEY 'CREATED_BY' VALUE :NEW.CREATED_BY,
      KEY 'MODIFIED_BY' VALUE :NEW.MODIFIED_BY,
      KEY 'TAGS' VALUE L_TAGS FORMAT JSON,
      KEY 'SUBSCRIPTION_ID' VALUE :NEW.SUBSCRIPTION_ID,
      KEY 'RESOURCE_INSTANCE_IDS' VALUE L_RESOURCE_INSTANCE_IDS FORMAT JSON,
      KEY 'DP_CONFIG' VALUE :NEW.DP_CONFIG FORMAT JSON,
      KEY 'EULA' VALUE :NEW.EULA,
      KEY 'CONTAINER_REGISTRY_CREDENTIAL' VALUE :NEW.CONTAINER_REGISTRY_CREDENTIAL FORMAT JSON,
      KEY 'OAUTH2_CREDENTIAL' VALUE :NEW.OAUTH2_CREDENTIAL FORMAT JSON,
      KEY 'CONNECTION_DETAILS' VALUE :NEW.CONNECTION_DETAILS FORMAT JSON,
      KEY 'MONITORING_STATUS' VALUE :NEW.MONITORING_STATUS
      RETURNING CLOB),
            JSON_OBJECT(
      KEY 'DP_ID' VALUE :OLD.DP_ID,
      KEY 'NAME' VALUE :OLD.NAME,
      KEY 'DESCRIPTION' VALUE :OLD.DESCRIPTION,
      KEY 'HOST_CLOUD_TYPE' VALUE :OLD.HOST_CLOUD_TYPE FORMAT JSON,
      KEY 'STATUS' VALUE :OLD.STATUS,
      KEY 'REGISTERED_REGION' VALUE :OLD.REGISTERED_REGION,
      KEY 'RUNNING_REGION' VALUE :OLD.RUNNING_REGION,
      KEY 'CREATED_DATE' VALUE :OLD.CREATED_DATE,
      KEY 'MODIFIED_DATE' VALUE :OLD.MODIFIED_DATE,
      KEY 'CREATED_BY' VALUE :OLD.CREATED_BY,
      KEY 'MODIFIED_BY' VALUE :OLD.MODIFIED_BY,
      KEY 'TAGS' VALUE O_L_TAGS FORMAT JSON,
      KEY 'SUBSCRIPTION_ID' VALUE :OLD.SUBSCRIPTION_ID,
      KEY 'RESOURCE_INSTANCE_IDS' VALUE O_L_RESOURCE_INSTANCE_IDS FORMAT JSON,
      KEY 'DP_CONFIG' VALUE :OLD.DP_CONFIG FORMAT JSON,
      KEY 'EULA' VALUE :OLD.EULA,
      KEY 'CONTAINER_REGISTRY_CREDENTIAL' VALUE :OLD.CONTAINER_REGISTRY_CREDENTIAL FORMAT JSON,
      KEY 'OAUTH2_CREDENTIAL' VALUE :OLD.OAUTH2_CREDENTIAL FORMAT JSON,
      KEY 'CONNECTION_DETAILS' VALUE :OLD.CONNECTION_DETAILS FORMAT JSON,
      KEY 'MONITORING_STATUS' VALUE :OLD.MONITORING_STATUS
      RETURNING CLOB),
            SYS_EXTRACT_UTC(SYSTIMESTAMP), SYS_EXTRACT_UTC(SYSTIMESTAMP));
  ELSIF DELETING THEN
    INSERT INTO TSCUTDB_AUDIT_V3_EVENTS(SUBSCRIPTION_ID, USER_ENTITY_ID, DESCRIPTION,
                                        OBJECT_ID, OBJECT_TYPE, OLD_DATA, CREATED_TIME, MODIFIED_TIME)
    VALUES (L_SUB, L_UID, 'DELETE', :OLD.DP_ID, 'Dataplanes: Dp Id',
            JSON_OBJECT(
      KEY 'DP_ID' VALUE :OLD.DP_ID,
      KEY 'NAME' VALUE :OLD.NAME,
      KEY 'DESCRIPTION' VALUE :OLD.DESCRIPTION,
      KEY 'HOST_CLOUD_TYPE' VALUE :OLD.HOST_CLOUD_TYPE FORMAT JSON,
      KEY 'STATUS' VALUE :OLD.STATUS,
      KEY 'REGISTERED_REGION' VALUE :OLD.REGISTERED_REGION,
      KEY 'RUNNING_REGION' VALUE :OLD.RUNNING_REGION,
      KEY 'CREATED_DATE' VALUE :OLD.CREATED_DATE,
      KEY 'MODIFIED_DATE' VALUE :OLD.MODIFIED_DATE,
      KEY 'CREATED_BY' VALUE :OLD.CREATED_BY,
      KEY 'MODIFIED_BY' VALUE :OLD.MODIFIED_BY,
      KEY 'TAGS' VALUE O_L_TAGS FORMAT JSON,
      KEY 'SUBSCRIPTION_ID' VALUE :OLD.SUBSCRIPTION_ID,
      KEY 'RESOURCE_INSTANCE_IDS' VALUE O_L_RESOURCE_INSTANCE_IDS FORMAT JSON,
      KEY 'DP_CONFIG' VALUE :OLD.DP_CONFIG FORMAT JSON,
      KEY 'EULA' VALUE :OLD.EULA,
      KEY 'CONTAINER_REGISTRY_CREDENTIAL' VALUE :OLD.CONTAINER_REGISTRY_CREDENTIAL FORMAT JSON,
      KEY 'OAUTH2_CREDENTIAL' VALUE :OLD.OAUTH2_CREDENTIAL FORMAT JSON,
      KEY 'CONNECTION_DETAILS' VALUE :OLD.CONNECTION_DETAILS FORMAT JSON,
      KEY 'MONITORING_STATUS' VALUE :OLD.MONITORING_STATUS
      RETURNING CLOB),
            SYS_EXTRACT_UTC(SYSTIMESTAMP), SYS_EXTRACT_UTC(SYSTIMESTAMP));
  END IF;
END;
/
ALTER TRIGGER V3_EVENTS_AUDIT_SET_V3_DATA_PLANES_AUDIT_TRAIL DISABLE;

CREATE OR REPLACE TRIGGER V3_DATA_PLANES_V3_VALIDATE_RESOURCE_INSTANCE_ID_TRIGGER
  BEFORE INSERT OR UPDATE ON V3_DATA_PLANES
  FOR EACH ROW
DECLARE
  N NUMBER;
BEGIN
  -- Fires on INSERT and on an UPDATE that sets any column but MON_LAST_STATUS_UPDATED and
  -- CONNECTIVITY_STATUS_LAST_UPDATED, as the
  -- Postgres trigger's UPDATE OF list does. Oracle refuses an UPDATE OF list that
  -- names a LOB column (ORA-25006), and several of these are CLOB, so the same rule is
  -- the first statement instead: the per-minute monitoring timestamp write does nothing.
  IF UPDATING AND NOT (UPDATING('SUBSCRIPTION_ID') OR UPDATING('DP_ID') OR UPDATING('NAME') OR
          UPDATING('DESCRIPTION') OR UPDATING('HOST_CLOUD_TYPE') OR UPDATING('STATUS') OR
          UPDATING('REGISTERED_REGION') OR UPDATING('RUNNING_REGION') OR UPDATING('CREATED_DATE') OR
          UPDATING('MODIFIED_DATE') OR UPDATING('CREATED_BY') OR UPDATING('MODIFIED_BY') OR
          UPDATING('TAGS') OR UPDATING('RESOURCE_INSTANCE_IDS') OR UPDATING('DP_CONFIG') OR
          UPDATING('EULA') OR UPDATING('CONTAINER_REGISTRY_CREDENTIAL') OR UPDATING('OAUTH2_CREDENTIAL') OR
          UPDATING('CONNECTION_DETAILS') OR UPDATING('MONITORING_STATUS') OR UPDATING('MON_MESSAGE') OR
          UPDATING('CONNECTIVITY_STATUS')) THEN
    RETURN;
  END IF;
  IF :NEW.RESOURCE_INSTANCE_IDS IS NOT NULL THEN
    SELECT COUNT(*) INTO N
      FROM JSON_TABLE(:NEW.RESOURCE_INSTANCE_IDS, '$[*]' COLUMNS (COLUMN_VALUE VARCHAR2(255) PATH '$')) X
     WHERE X.COLUMN_VALUE IS NOT NULL
       AND NOT EXISTS (SELECT 1 FROM V3_RESOURCE_INSTANCES VRI
                        WHERE VRI.RESOURCE_INSTANCE_ID = X.COLUMN_VALUE);
    IF N > 0 THEN RAISE_APPLICATION_ERROR(-20004, 'INVALID RESOURCE_INSTANCE_ID'); END IF;
  END IF;
END;
/

CREATE OR REPLACE TRIGGER SET_MODIFIED_BY_OF_V3_DATA_PLANE_LICENSE_ACTIVATIONS
  BEFORE INSERT OR UPDATE ON V3_DATA_PLANE_LICENSE_ACTIVATIONS
  FOR EACH ROW
BEGIN
  IF INSERTING THEN
    :NEW.CREATED_BY  := NVL(SYS_CONTEXT('USERENV','CLIENT_IDENTIFIER'), 'platform-default');
    :NEW.MODIFIED_BY := NVL(SYS_CONTEXT('USERENV','CLIENT_IDENTIFIER'), 'platform-default');
  ELSIF UPDATING THEN
    :NEW.MODIFIED_BY := NVL(SYS_CONTEXT('USERENV','CLIENT_IDENTIFIER'), 'platform-default');
  END IF;
END;
/

CREATE OR REPLACE TRIGGER UPDATE_CREATED_DATE_OF_V3_DATA_PLANE_LICENSE_ACTIVATIONS
  BEFORE INSERT ON V3_DATA_PLANE_LICENSE_ACTIVATIONS
  FOR EACH ROW
BEGIN
  :NEW.CREATED_DATE  := ROUND((CAST(SYS_EXTRACT_UTC(SYSTIMESTAMP) AS DATE) - DATE '1970-01-01') * 86400);
  :NEW.MODIFIED_DATE := ROUND((CAST(SYS_EXTRACT_UTC(SYSTIMESTAMP) AS DATE) - DATE '1970-01-01') * 86400);
END;
/

CREATE OR REPLACE TRIGGER UPDATE_MODIFIED_DATE_OF_V3_DATA_PLANE_LICENSE_ACTIVATIONS
  BEFORE UPDATE ON V3_DATA_PLANE_LICENSE_ACTIVATIONS
  FOR EACH ROW
BEGIN
  :NEW.MODIFIED_DATE := ROUND((CAST(SYS_EXTRACT_UTC(SYSTIMESTAMP) AS DATE) - DATE '1970-01-01') * 86400);
END;
/

CREATE OR REPLACE TRIGGER V3_FEATURE_INSTANCES_SET_CREATED_BY
  BEFORE INSERT ON V3_FEATURE_INSTANCES
  FOR EACH ROW
BEGIN
  IF INSERTING THEN
    :NEW.CREATED_BY  := NVL(SYS_CONTEXT('USERENV','CLIENT_IDENTIFIER'), 'platform-default');
    :NEW.MODIFIED_BY := NVL(SYS_CONTEXT('USERENV','CLIENT_IDENTIFIER'), 'platform-default');
  ELSIF UPDATING THEN
    :NEW.MODIFIED_BY := NVL(SYS_CONTEXT('USERENV','CLIENT_IDENTIFIER'), 'platform-default');
  END IF;
END;
/

CREATE OR REPLACE TRIGGER V3_FEATURE_INSTANCES_SET_CREATED_TIME
  BEFORE INSERT ON V3_FEATURE_INSTANCES
  FOR EACH ROW
BEGIN
  :NEW.CREATED_TIME  := ROUND((CAST(SYS_EXTRACT_UTC(SYSTIMESTAMP) AS DATE) - DATE '1970-01-01') * 86400);
  :NEW.MODIFIED_TIME := ROUND((CAST(SYS_EXTRACT_UTC(SYSTIMESTAMP) AS DATE) - DATE '1970-01-01') * 86400);
END;
/

CREATE OR REPLACE TRIGGER V3_FEATURE_INSTANCES_SET_MODIFIED_BY
  BEFORE UPDATE ON V3_FEATURE_INSTANCES
  FOR EACH ROW
BEGIN
  IF INSERTING THEN
    :NEW.CREATED_BY  := NVL(SYS_CONTEXT('USERENV','CLIENT_IDENTIFIER'), 'platform-default');
    :NEW.MODIFIED_BY := NVL(SYS_CONTEXT('USERENV','CLIENT_IDENTIFIER'), 'platform-default');
  ELSIF UPDATING THEN
    :NEW.MODIFIED_BY := NVL(SYS_CONTEXT('USERENV','CLIENT_IDENTIFIER'), 'platform-default');
  END IF;
END;
/

CREATE OR REPLACE TRIGGER V3_FEATURE_INSTANCES_SET_MODIFIED_TIME
  BEFORE UPDATE ON V3_FEATURE_INSTANCES
  FOR EACH ROW
BEGIN
  :NEW.MODIFIED_TIME := ROUND((CAST(SYS_EXTRACT_UTC(SYSTIMESTAMP) AS DATE) - DATE '1970-01-01') * 86400);
END;
/

CREATE OR REPLACE TRIGGER V3_FEATURE_METADATA_SET_CREATED_BY
  BEFORE INSERT ON V3_FEATURE_METADATA
  FOR EACH ROW
BEGIN
  IF INSERTING THEN
    :NEW.CREATED_BY  := NVL(SYS_CONTEXT('USERENV','CLIENT_IDENTIFIER'), 'platform-default');
    :NEW.MODIFIED_BY := NVL(SYS_CONTEXT('USERENV','CLIENT_IDENTIFIER'), 'platform-default');
  ELSIF UPDATING THEN
    :NEW.MODIFIED_BY := NVL(SYS_CONTEXT('USERENV','CLIENT_IDENTIFIER'), 'platform-default');
  END IF;
END;
/

CREATE OR REPLACE TRIGGER V3_FEATURE_METADATA_SET_CREATED_TIME
  BEFORE INSERT ON V3_FEATURE_METADATA
  FOR EACH ROW
BEGIN
  :NEW.CREATED_TIME  := ROUND((CAST(SYS_EXTRACT_UTC(SYSTIMESTAMP) AS DATE) - DATE '1970-01-01') * 86400);
  :NEW.MODIFIED_TIME := ROUND((CAST(SYS_EXTRACT_UTC(SYSTIMESTAMP) AS DATE) - DATE '1970-01-01') * 86400);
END;
/

CREATE OR REPLACE TRIGGER V3_FEATURE_METADATA_SET_MODIFIED_BY
  BEFORE UPDATE ON V3_FEATURE_METADATA
  FOR EACH ROW
BEGIN
  IF INSERTING THEN
    :NEW.CREATED_BY  := NVL(SYS_CONTEXT('USERENV','CLIENT_IDENTIFIER'), 'platform-default');
    :NEW.MODIFIED_BY := NVL(SYS_CONTEXT('USERENV','CLIENT_IDENTIFIER'), 'platform-default');
  ELSIF UPDATING THEN
    :NEW.MODIFIED_BY := NVL(SYS_CONTEXT('USERENV','CLIENT_IDENTIFIER'), 'platform-default');
  END IF;
END;
/

CREATE OR REPLACE TRIGGER V3_FEATURE_METADATA_SET_MODIFIED_TIME
  BEFORE UPDATE ON V3_FEATURE_METADATA
  FOR EACH ROW
BEGIN
  :NEW.MODIFIED_TIME := ROUND((CAST(SYS_EXTRACT_UTC(SYSTIMESTAMP) AS DATE) - DATE '1970-01-01') * 86400);
END;
/

CREATE OR REPLACE TRIGGER SET_MODIFIED_BY_OF_V3_LICENSES
  BEFORE INSERT OR UPDATE ON V3_LICENSES
  FOR EACH ROW
BEGIN
  IF INSERTING THEN
    :NEW.CREATED_BY  := NVL(SYS_CONTEXT('USERENV','CLIENT_IDENTIFIER'), 'platform-default');
    :NEW.MODIFIED_BY := NVL(SYS_CONTEXT('USERENV','CLIENT_IDENTIFIER'), 'platform-default');
  ELSIF UPDATING THEN
    :NEW.MODIFIED_BY := NVL(SYS_CONTEXT('USERENV','CLIENT_IDENTIFIER'), 'platform-default');
  END IF;
END;
/

CREATE OR REPLACE TRIGGER UPDATE_CREATED_DATE_OF_V3_LICENSES
  BEFORE INSERT ON V3_LICENSES
  FOR EACH ROW
BEGIN
  :NEW.CREATED_DATE  := ROUND((CAST(SYS_EXTRACT_UTC(SYSTIMESTAMP) AS DATE) - DATE '1970-01-01') * 86400);
  :NEW.MODIFIED_DATE := ROUND((CAST(SYS_EXTRACT_UTC(SYSTIMESTAMP) AS DATE) - DATE '1970-01-01') * 86400);
END;
/

CREATE OR REPLACE TRIGGER UPDATE_MODIFIED_DATE_OF_V3_LICENSES
  BEFORE UPDATE ON V3_LICENSES
  FOR EACH ROW
BEGIN
  :NEW.MODIFIED_DATE := ROUND((CAST(SYS_EXTRACT_UTC(SYSTIMESTAMP) AS DATE) - DATE '1970-01-01') * 86400);
END;
/

-- V3_EXPIRATION_ALERT_NOTIFICATIONS (26-up, PCP-17392 / PCP-21476): the same three triggers 26-up.sql
-- on Postgres attaches (INSERT_DATES / UPDATE_DATE / TRIGGER_SET_MODIFIER), inlined per note 15.
CREATE OR REPLACE TRIGGER SET_MODIFIED_BY_OF_V3_EXPIRATION_ALERT_NOTIFICATIONS
  BEFORE INSERT OR UPDATE ON V3_EXPIRATION_ALERT_NOTIFICATIONS
  FOR EACH ROW
BEGIN
  IF INSERTING THEN
    :NEW.CREATED_BY  := NVL(SYS_CONTEXT('USERENV','CLIENT_IDENTIFIER'), 'platform-default');
    :NEW.MODIFIED_BY := NVL(SYS_CONTEXT('USERENV','CLIENT_IDENTIFIER'), 'platform-default');
  ELSIF UPDATING THEN
    :NEW.MODIFIED_BY := NVL(SYS_CONTEXT('USERENV','CLIENT_IDENTIFIER'), 'platform-default');
  END IF;
END;
/

CREATE OR REPLACE TRIGGER UPDATE_CREATED_DATE_OF_V3_EXPIRATION_ALERT_NOTIFICATIONS
  BEFORE INSERT ON V3_EXPIRATION_ALERT_NOTIFICATIONS
  FOR EACH ROW
BEGIN
  :NEW.CREATED_DATE  := ROUND((CAST(SYS_EXTRACT_UTC(SYSTIMESTAMP) AS DATE) - DATE '1970-01-01') * 86400);
  :NEW.MODIFIED_DATE := ROUND((CAST(SYS_EXTRACT_UTC(SYSTIMESTAMP) AS DATE) - DATE '1970-01-01') * 86400);
END;
/

CREATE OR REPLACE TRIGGER UPDATE_MODIFIED_DATE_OF_V3_EXPIRATION_ALERT_NOTIFICATIONS
  BEFORE UPDATE ON V3_EXPIRATION_ALERT_NOTIFICATIONS
  FOR EACH ROW
BEGIN
  :NEW.MODIFIED_DATE := ROUND((CAST(SYS_EXTRACT_UTC(SYSTIMESTAMP) AS DATE) - DATE '1970-01-01') * 86400);
END;
/

CREATE OR REPLACE TRIGGER V3_EVENTS_AUDIT_SET_V3_RESOURCES_AUDIT_TRAIL
  AFTER INSERT OR UPDATE OR DELETE ON V3_RESOURCES
  FOR EACH ROW
DECLARE
  L_SUB VARCHAR2(255 CHAR);
  L_UID VARCHAR2(255 CHAR);
  L_HOST_CLOUD_TYPE CLOB;
  O_L_HOST_CLOUD_TYPE CLOB;
BEGIN
  L_UID := NVL(SYS_CONTEXT('USERENV','CLIENT_IDENTIFIER'), 'platform-default');
  L_SUB := NVL(SYS_CONTEXT('USERENV','CLIENT_IDENTIFIER'), 'platform-internal-subscription');
  IF INSERTING OR UPDATING THEN
    SELECT COALESCE(:NEW.HOST_CLOUD_TYPE, JSON_ARRAY(RETURNING CLOB)) INTO L_HOST_CLOUD_TYPE FROM DUAL;
  END IF;
  IF UPDATING OR DELETING THEN
    SELECT COALESCE(:OLD.HOST_CLOUD_TYPE, JSON_ARRAY(RETURNING CLOB)) INTO O_L_HOST_CLOUD_TYPE FROM DUAL;
  END IF;
  IF INSERTING THEN
    INSERT INTO TSCUTDB_AUDIT_V3_EVENTS(SUBSCRIPTION_ID, USER_ENTITY_ID, DESCRIPTION,
                                        OBJECT_ID, OBJECT_TYPE, NEW_DATA, CREATED_TIME, MODIFIED_TIME)
    VALUES (L_SUB, L_UID, 'CREATE', :NEW.RESOURCE_ID, 'Resources: Resource Id',
            JSON_OBJECT(
      KEY 'RESOURCE_ID' VALUE :NEW.RESOURCE_ID,
      KEY 'NAME' VALUE :NEW.NAME,
      KEY 'DESCRIPTION' VALUE :NEW.DESCRIPTION,
      KEY 'TYPE' VALUE :NEW.TYPE,
      KEY 'RESOURCE_METADATA' VALUE :NEW.RESOURCE_METADATA FORMAT JSON,
      KEY 'RESOURCE_LEVEL' VALUE :NEW.RESOURCE_LEVEL,
      KEY 'HOST_CLOUD_TYPE' VALUE L_HOST_CLOUD_TYPE FORMAT JSON
      RETURNING CLOB),
            SYS_EXTRACT_UTC(SYSTIMESTAMP), SYS_EXTRACT_UTC(SYSTIMESTAMP));
  ELSIF UPDATING THEN
    INSERT INTO TSCUTDB_AUDIT_V3_EVENTS(SUBSCRIPTION_ID, USER_ENTITY_ID, DESCRIPTION,
                                        OBJECT_ID, OBJECT_TYPE, NEW_DATA, OLD_DATA, CREATED_TIME, MODIFIED_TIME)
    VALUES (L_SUB, L_UID, 'UPDATE', :OLD.RESOURCE_ID, 'Resources: Resource Id',
            JSON_OBJECT(
      KEY 'RESOURCE_ID' VALUE :NEW.RESOURCE_ID,
      KEY 'NAME' VALUE :NEW.NAME,
      KEY 'DESCRIPTION' VALUE :NEW.DESCRIPTION,
      KEY 'TYPE' VALUE :NEW.TYPE,
      KEY 'RESOURCE_METADATA' VALUE :NEW.RESOURCE_METADATA FORMAT JSON,
      KEY 'RESOURCE_LEVEL' VALUE :NEW.RESOURCE_LEVEL,
      KEY 'HOST_CLOUD_TYPE' VALUE L_HOST_CLOUD_TYPE FORMAT JSON
      RETURNING CLOB),
            JSON_OBJECT(
      KEY 'RESOURCE_ID' VALUE :OLD.RESOURCE_ID,
      KEY 'NAME' VALUE :OLD.NAME,
      KEY 'DESCRIPTION' VALUE :OLD.DESCRIPTION,
      KEY 'TYPE' VALUE :OLD.TYPE,
      KEY 'RESOURCE_METADATA' VALUE :OLD.RESOURCE_METADATA FORMAT JSON,
      KEY 'RESOURCE_LEVEL' VALUE :OLD.RESOURCE_LEVEL,
      KEY 'HOST_CLOUD_TYPE' VALUE O_L_HOST_CLOUD_TYPE FORMAT JSON
      RETURNING CLOB),
            SYS_EXTRACT_UTC(SYSTIMESTAMP), SYS_EXTRACT_UTC(SYSTIMESTAMP));
  ELSIF DELETING THEN
    INSERT INTO TSCUTDB_AUDIT_V3_EVENTS(SUBSCRIPTION_ID, USER_ENTITY_ID, DESCRIPTION,
                                        OBJECT_ID, OBJECT_TYPE, OLD_DATA, CREATED_TIME, MODIFIED_TIME)
    VALUES (L_SUB, L_UID, 'DELETE', :OLD.RESOURCE_ID, 'Resources: Resource Id',
            JSON_OBJECT(
      KEY 'RESOURCE_ID' VALUE :OLD.RESOURCE_ID,
      KEY 'NAME' VALUE :OLD.NAME,
      KEY 'DESCRIPTION' VALUE :OLD.DESCRIPTION,
      KEY 'TYPE' VALUE :OLD.TYPE,
      KEY 'RESOURCE_METADATA' VALUE :OLD.RESOURCE_METADATA FORMAT JSON,
      KEY 'RESOURCE_LEVEL' VALUE :OLD.RESOURCE_LEVEL,
      KEY 'HOST_CLOUD_TYPE' VALUE O_L_HOST_CLOUD_TYPE FORMAT JSON
      RETURNING CLOB),
            SYS_EXTRACT_UTC(SYSTIMESTAMP), SYS_EXTRACT_UTC(SYSTIMESTAMP));
  END IF;
END;
/
ALTER TRIGGER V3_EVENTS_AUDIT_SET_V3_RESOURCES_AUDIT_TRAIL DISABLE;

CREATE OR REPLACE TRIGGER V3_RESOURCE_INSTANCES_SET_CREATED_BY
  BEFORE INSERT ON V3_RESOURCE_INSTANCES
  FOR EACH ROW
BEGIN
  IF INSERTING THEN
    :NEW.CREATED_BY  := NVL(SYS_CONTEXT('USERENV','CLIENT_IDENTIFIER'), 'platform-default');
    :NEW.MODIFIED_BY := NVL(SYS_CONTEXT('USERENV','CLIENT_IDENTIFIER'), 'platform-default');
  ELSIF UPDATING THEN
    :NEW.MODIFIED_BY := NVL(SYS_CONTEXT('USERENV','CLIENT_IDENTIFIER'), 'platform-default');
  END IF;
END;
/

CREATE OR REPLACE TRIGGER V3_RESOURCE_INSTANCES_SET_CREATED_TIME
  BEFORE INSERT ON V3_RESOURCE_INSTANCES
  FOR EACH ROW
BEGIN
  :NEW.CREATED_TIME  := ROUND((CAST(SYS_EXTRACT_UTC(SYSTIMESTAMP) AS DATE) - DATE '1970-01-01') * 86400);
  :NEW.MODIFIED_TIME := ROUND((CAST(SYS_EXTRACT_UTC(SYSTIMESTAMP) AS DATE) - DATE '1970-01-01') * 86400);
END;
/

CREATE OR REPLACE TRIGGER V3_RESOURCE_INSTANCES_SET_MODIFIED_BY
  BEFORE UPDATE ON V3_RESOURCE_INSTANCES
  FOR EACH ROW
BEGIN
  IF INSERTING THEN
    :NEW.CREATED_BY  := NVL(SYS_CONTEXT('USERENV','CLIENT_IDENTIFIER'), 'platform-default');
    :NEW.MODIFIED_BY := NVL(SYS_CONTEXT('USERENV','CLIENT_IDENTIFIER'), 'platform-default');
  ELSIF UPDATING THEN
    :NEW.MODIFIED_BY := NVL(SYS_CONTEXT('USERENV','CLIENT_IDENTIFIER'), 'platform-default');
  END IF;
END;
/

CREATE OR REPLACE TRIGGER V3_RESOURCE_INSTANCES_SET_MODIFIED_TIME
  BEFORE UPDATE ON V3_RESOURCE_INSTANCES
  FOR EACH ROW
BEGIN
  :NEW.MODIFIED_TIME := ROUND((CAST(SYS_EXTRACT_UTC(SYSTIMESTAMP) AS DATE) - DATE '1970-01-01') * 86400);
END;
/

CREATE OR REPLACE TRIGGER V3_EVENTS_AUDIT_SET_V3_RESOURCE_INSTANCES_AUDIT_TRAIL
  AFTER INSERT OR UPDATE OR DELETE ON V3_RESOURCE_INSTANCES
  FOR EACH ROW
DECLARE
  L_SUB VARCHAR2(255 CHAR);
  L_UID VARCHAR2(255 CHAR);
  L_CAPABILITY_ID CLOB;
  O_L_CAPABILITY_ID CLOB;
BEGIN
  L_UID := NVL(SYS_CONTEXT('USERENV','CLIENT_IDENTIFIER'), 'platform-default');
  L_SUB := NVL(SYS_CONTEXT('USERENV','CLIENT_IDENTIFIER'), 'platform-internal-subscription');
  IF INSERTING OR UPDATING THEN
    L_CAPABILITY_ID := COALESCE(:NEW.CAPABILITY_ID, TO_CLOB('[]'));
  END IF;
  IF UPDATING OR DELETING THEN
    O_L_CAPABILITY_ID := COALESCE(:OLD.CAPABILITY_ID, TO_CLOB('[]'));
  END IF;
  IF INSERTING THEN
    INSERT INTO TSCUTDB_AUDIT_V3_EVENTS(SUBSCRIPTION_ID, USER_ENTITY_ID, DESCRIPTION,
                                        OBJECT_ID, OBJECT_TYPE, NEW_DATA, CREATED_TIME, MODIFIED_TIME)
    VALUES (L_SUB, L_UID, 'CREATE', :NEW.RESOURCE_INSTANCE_ID, 'Resounces Instances: Resource Instance Id',
            JSON_OBJECT(
      KEY 'RESOURCE_INSTANCE_ID' VALUE :NEW.RESOURCE_INSTANCE_ID,
      KEY 'RESOURCE_ID' VALUE :NEW.RESOURCE_ID,
      KEY 'RESOURCE_INSTANCE_NAME' VALUE :NEW.RESOURCE_INSTANCE_NAME,
      KEY 'RESOURCE_INSTANCE_DESCRIPTION' VALUE :NEW.RESOURCE_INSTANCE_DESCRIPTION,
      KEY 'SCOPE' VALUE :NEW.SCOPE,
      KEY 'SCOPE_ID' VALUE :NEW.SCOPE_ID,
      KEY 'REGION' VALUE :NEW.REGION,
      KEY 'RESOURCE_INSTANCE_METADATA' VALUE :NEW.RESOURCE_INSTANCE_METADATA FORMAT JSON,
      KEY 'CREATED_BY' VALUE :NEW.CREATED_BY,
      KEY 'MODIFIED_BY' VALUE :NEW.MODIFIED_BY,
      KEY 'CREATED_TIME' VALUE :NEW.CREATED_TIME,
      KEY 'MODIFIED_TIME' VALUE :NEW.MODIFIED_TIME,
      KEY 'RESOURCE_LEVEL' VALUE :NEW.RESOURCE_LEVEL,
      KEY 'CAPABILITY_ID' VALUE L_CAPABILITY_ID FORMAT JSON,
      KEY 'RESOURCE_TYPE' VALUE :NEW.RESOURCE_TYPE,
      KEY 'MONITORING_STATUS' VALUE :NEW.MONITORING_STATUS
      RETURNING CLOB),
            SYS_EXTRACT_UTC(SYSTIMESTAMP), SYS_EXTRACT_UTC(SYSTIMESTAMP));
  ELSIF UPDATING THEN
    INSERT INTO TSCUTDB_AUDIT_V3_EVENTS(SUBSCRIPTION_ID, USER_ENTITY_ID, DESCRIPTION,
                                        OBJECT_ID, OBJECT_TYPE, NEW_DATA, OLD_DATA, CREATED_TIME, MODIFIED_TIME)
    VALUES (L_SUB, L_UID, 'UPDATE', :OLD.RESOURCE_INSTANCE_ID, 'Resounces Instances: Resource Instance Id',
            JSON_OBJECT(
      KEY 'RESOURCE_INSTANCE_ID' VALUE :NEW.RESOURCE_INSTANCE_ID,
      KEY 'RESOURCE_ID' VALUE :NEW.RESOURCE_ID,
      KEY 'RESOURCE_INSTANCE_NAME' VALUE :NEW.RESOURCE_INSTANCE_NAME,
      KEY 'RESOURCE_INSTANCE_DESCRIPTION' VALUE :NEW.RESOURCE_INSTANCE_DESCRIPTION,
      KEY 'SCOPE' VALUE :NEW.SCOPE,
      KEY 'SCOPE_ID' VALUE :NEW.SCOPE_ID,
      KEY 'REGION' VALUE :NEW.REGION,
      KEY 'RESOURCE_INSTANCE_METADATA' VALUE :NEW.RESOURCE_INSTANCE_METADATA FORMAT JSON,
      KEY 'CREATED_BY' VALUE :NEW.CREATED_BY,
      KEY 'MODIFIED_BY' VALUE :NEW.MODIFIED_BY,
      KEY 'CREATED_TIME' VALUE :NEW.CREATED_TIME,
      KEY 'MODIFIED_TIME' VALUE :NEW.MODIFIED_TIME,
      KEY 'RESOURCE_LEVEL' VALUE :NEW.RESOURCE_LEVEL,
      KEY 'CAPABILITY_ID' VALUE L_CAPABILITY_ID FORMAT JSON,
      KEY 'RESOURCE_TYPE' VALUE :NEW.RESOURCE_TYPE,
      KEY 'MONITORING_STATUS' VALUE :NEW.MONITORING_STATUS
      RETURNING CLOB),
            JSON_OBJECT(
      KEY 'RESOURCE_INSTANCE_ID' VALUE :OLD.RESOURCE_INSTANCE_ID,
      KEY 'RESOURCE_ID' VALUE :OLD.RESOURCE_ID,
      KEY 'RESOURCE_INSTANCE_NAME' VALUE :OLD.RESOURCE_INSTANCE_NAME,
      KEY 'RESOURCE_INSTANCE_DESCRIPTION' VALUE :OLD.RESOURCE_INSTANCE_DESCRIPTION,
      KEY 'SCOPE' VALUE :OLD.SCOPE,
      KEY 'SCOPE_ID' VALUE :OLD.SCOPE_ID,
      KEY 'REGION' VALUE :OLD.REGION,
      KEY 'RESOURCE_INSTANCE_METADATA' VALUE :OLD.RESOURCE_INSTANCE_METADATA FORMAT JSON,
      KEY 'CREATED_BY' VALUE :OLD.CREATED_BY,
      KEY 'MODIFIED_BY' VALUE :OLD.MODIFIED_BY,
      KEY 'CREATED_TIME' VALUE :OLD.CREATED_TIME,
      KEY 'MODIFIED_TIME' VALUE :OLD.MODIFIED_TIME,
      KEY 'RESOURCE_LEVEL' VALUE :OLD.RESOURCE_LEVEL,
      KEY 'CAPABILITY_ID' VALUE O_L_CAPABILITY_ID FORMAT JSON,
      KEY 'RESOURCE_TYPE' VALUE :OLD.RESOURCE_TYPE,
      KEY 'MONITORING_STATUS' VALUE :OLD.MONITORING_STATUS
      RETURNING CLOB),
            SYS_EXTRACT_UTC(SYSTIMESTAMP), SYS_EXTRACT_UTC(SYSTIMESTAMP));
  ELSIF DELETING THEN
    INSERT INTO TSCUTDB_AUDIT_V3_EVENTS(SUBSCRIPTION_ID, USER_ENTITY_ID, DESCRIPTION,
                                        OBJECT_ID, OBJECT_TYPE, OLD_DATA, CREATED_TIME, MODIFIED_TIME)
    VALUES (L_SUB, L_UID, 'DELETE', :OLD.RESOURCE_INSTANCE_ID, 'Resounces Instances: Resource Instance Id',
            JSON_OBJECT(
      KEY 'RESOURCE_INSTANCE_ID' VALUE :OLD.RESOURCE_INSTANCE_ID,
      KEY 'RESOURCE_ID' VALUE :OLD.RESOURCE_ID,
      KEY 'RESOURCE_INSTANCE_NAME' VALUE :OLD.RESOURCE_INSTANCE_NAME,
      KEY 'RESOURCE_INSTANCE_DESCRIPTION' VALUE :OLD.RESOURCE_INSTANCE_DESCRIPTION,
      KEY 'SCOPE' VALUE :OLD.SCOPE,
      KEY 'SCOPE_ID' VALUE :OLD.SCOPE_ID,
      KEY 'REGION' VALUE :OLD.REGION,
      KEY 'RESOURCE_INSTANCE_METADATA' VALUE :OLD.RESOURCE_INSTANCE_METADATA FORMAT JSON,
      KEY 'CREATED_BY' VALUE :OLD.CREATED_BY,
      KEY 'MODIFIED_BY' VALUE :OLD.MODIFIED_BY,
      KEY 'CREATED_TIME' VALUE :OLD.CREATED_TIME,
      KEY 'MODIFIED_TIME' VALUE :OLD.MODIFIED_TIME,
      KEY 'RESOURCE_LEVEL' VALUE :OLD.RESOURCE_LEVEL,
      KEY 'CAPABILITY_ID' VALUE O_L_CAPABILITY_ID FORMAT JSON,
      KEY 'RESOURCE_TYPE' VALUE :OLD.RESOURCE_TYPE,
      KEY 'MONITORING_STATUS' VALUE :OLD.MONITORING_STATUS
      RETURNING CLOB),
            SYS_EXTRACT_UTC(SYSTIMESTAMP), SYS_EXTRACT_UTC(SYSTIMESTAMP));
  END IF;
END;
/
ALTER TRIGGER V3_EVENTS_AUDIT_SET_V3_RESOURCE_INSTANCES_AUDIT_TRAIL DISABLE;

CREATE OR REPLACE TRIGGER V3_VALIDATE_RESOURCE_INSTANCE_DELETE_TRIGGER
  BEFORE DELETE ON V3_RESOURCE_INSTANCES
  FOR EACH ROW
DECLARE
  L_REF VARCHAR2(64 CHAR);
BEGIN
  -- Postgres uses arr @> ARRAY[id]; the nested-table equivalent is MEMBER OF.
  BEGIN
    SELECT TBL INTO L_REF FROM (
      SELECT 'V3_DATA_PLANES' AS TBL FROM V3_DATA_PLANES
       WHERE :OLD.SCOPE = 'SUBSCRIPTION' AND JSON_EXISTS(RESOURCE_INSTANCE_IDS, '$[*]?(@ == $rid)' PASSING :OLD.RESOURCE_INSTANCE_ID AS "rid")
      UNION ALL
      SELECT 'V3_CAPABILITY_INSTANCES' FROM V3_CAPABILITY_INSTANCES
       WHERE JSON_EXISTS(RESOURCE_INSTANCE_IDS, '$[*]?(@ == $rid)' PASSING :OLD.RESOURCE_INSTANCE_ID AS "rid")
      UNION ALL
      SELECT 'V3_APPS' FROM V3_APPS
       WHERE JSON_EXISTS(RESOURCE_INSTANCE_IDS, '$[*]?(@ == $rid)' PASSING :OLD.RESOURCE_INSTANCE_ID AS "rid"))
     WHERE ROWNUM = 1;
  EXCEPTION WHEN NO_DATA_FOUND THEN L_REF := NULL;
  END;
  IF L_REF IS NOT NULL THEN
    RAISE_APPLICATION_ERROR(-20008, 'RESOURCE_INSTANCE_ID ' || :OLD.RESOURCE_INSTANCE_ID || ' is still in use by ' || L_REF);
  END IF;
END;
/

CREATE OR REPLACE TRIGGER V3_EVENTS_AUDIT_SET_V3_RESOURCE_SCOPES_AUDIT_TRAIL
  AFTER INSERT OR UPDATE OR DELETE ON V3_RESOURCE_SCOPES
  FOR EACH ROW
DECLARE
  L_SUB VARCHAR2(255 CHAR);
  L_UID VARCHAR2(255 CHAR);
BEGIN
  L_UID := NVL(SYS_CONTEXT('USERENV','CLIENT_IDENTIFIER'), 'platform-default');
  L_SUB := NVL(SYS_CONTEXT('USERENV','CLIENT_IDENTIFIER'), 'platform-internal-subscription');
  -- GET_OBJECT_TYPE has no entry for this table, so OBJECT_TYPE would be
  -- NULL and violate its NOT NULL constraint. Postgres has the same hole;
  -- it never surfaces because this trigger is disabled (see below).
  NULL;
END;
/
ALTER TRIGGER V3_EVENTS_AUDIT_SET_V3_RESOURCE_SCOPES_AUDIT_TRAIL DISABLE;

CREATE OR REPLACE TRIGGER SET_TEAM_ID_TRIGGER
  BEFORE INSERT ON V3_TEAMS
  FOR EACH ROW
DECLARE
  N NUMBER;
BEGIN
  -- Queries its own table; safe under the single-row INSERT ... VALUES
  -- exemption from ORA-04091.
  IF :NEW.TEAM_ID IS NULL THEN
    SELECT NVL(MAX(TEAM_ID), 0) + 1 INTO N FROM V3_TEAMS WHERE TSC_ACCOUNT_ID = :NEW.TSC_ACCOUNT_ID;
    :NEW.TEAM_ID := N;
  END IF;
END;
/

-- The two triggers below are COMPOUND TRIGGERS, not row triggers, because
-- each one reads or writes the very table it fires on. Oracle raises
-- ORA-04091 (mutating table) for that in a row trigger. The single-row
-- INSERT ... VALUES exemption does not rescue either case: the helm-repo
-- check also fires on UPDATE, and the purge issues a DELETE. Collecting in
-- the row section and acting in the AFTER STATEMENT section is the standard
-- fix and is what Postgres effectively gets for free.
CREATE OR REPLACE TRIGGER V3_CHECK_SINGLE_DEFAULT_HELM_REPO_INSTANCE_TRIGGER
  FOR INSERT OR UPDATE ON V3_RESOURCE_INSTANCES
  COMPOUND TRIGGER
  TYPE T_IDS IS TABLE OF VARCHAR2(255 CHAR) INDEX BY PLS_INTEGER;
  G_SCOPES T_IDS;
  G_RIIDS  T_IDS;
BEFORE EACH ROW IS
BEGIN
  IF :NEW.RESOURCE_ID = 'HELMREPO'
     AND JSON_EXISTS(:NEW.RESOURCE_INSTANCE_METADATA, '$?(@.default == true)') THEN
    G_SCOPES(G_SCOPES.COUNT + 1) := :NEW.SCOPE_ID;
    G_RIIDS(G_RIIDS.COUNT + 1)   := :NEW.RESOURCE_INSTANCE_ID;
  END IF;
END BEFORE EACH ROW;
AFTER STATEMENT IS
  N NUMBER;
BEGIN
  FOR I IN 1 .. G_SCOPES.COUNT LOOP
    SELECT COUNT(*) INTO N FROM V3_RESOURCE_INSTANCES
     WHERE SCOPE_ID = G_SCOPES(I)
       AND RESOURCE_INSTANCE_ID <> G_RIIDS(I)
       AND JSON_EXISTS(RESOURCE_INSTANCE_METADATA, '$?(@.default == true)');
    IF N > 0 THEN
      RAISE_APPLICATION_ERROR(-20009,
        'Only one helm repo can have "default" set to true for the same scope_id');
    END IF;
  END LOOP;
  G_SCOPES.DELETE; G_RIIDS.DELETE;
END AFTER STATEMENT;
END;
/

CREATE OR REPLACE TRIGGER V3_NOTIFICATION_JOBS_PURGE_TRIGGER
  FOR INSERT ON V3_NOTIFICATION_JOBS
  COMPOUND TRIGGER
  K_KEEP CONSTANT NUMBER := 1000;
  G_MAX  NUMBER;
AFTER EACH ROW IS
BEGIN
  IF G_MAX IS NULL OR :NEW.JOB_ID > G_MAX THEN G_MAX := :NEW.JOB_ID; END IF;
END AFTER EACH ROW;
AFTER STATEMENT IS
BEGIN
  IF G_MAX IS NOT NULL THEN
    DELETE FROM V3_NOTIFICATION_JOBS WHERE JOB_ID < G_MAX - K_KEEP;
    G_MAX := NULL;
  END IF;
END AFTER STATEMENT;
END;
/

-- V3_RESOURCES.HOST_CLOUD_TYPE is "TEXT[] NOT NULL" on Postgres. Oracle
-- rejects ANY constraint on a nested-table column, NOT NULL included
-- (ORA-02331, contract note 11), so it is enforced here instead.
CREATE OR REPLACE TRIGGER V3_RESOURCES_HOST_CLOUD_TYPE_NN
  BEFORE INSERT OR UPDATE ON V3_RESOURCES
  FOR EACH ROW
BEGIN
  IF :NEW.HOST_CLOUD_TYPE IS NULL THEN
    RAISE_APPLICATION_ERROR(-20010, 'V3_RESOURCES.HOST_CLOUD_TYPE cannot be null');
  END IF;
END;
/

---------------------------------------------------------------------------
-- SECTION 6. Seed data
--
-- These rows are the FINAL state of the Postgres reference tables after the
-- whole 1-up..23-up chain, not a replay of its INSERTs. They were obtained
-- empirically: the 23 files were run against a real PostgreSQL 17 and the
-- resulting rows dumped. That matters because the chain does not just insert
-- - it also UPDATEs seed rows 58 times in V3_RESOURCES and 32 times in
-- V3_CAPABILITY_METADATA, and DELETEs some again, so reducing it by reading
-- the SQL would have been guesswork.
--
-- INSERT ... ON CONFLICT DO NOTHING becomes MERGE (contract note 8).
-- Values longer than Oracle's 4000-byte SQL literal limit are assembled from
-- TO_CLOB() chunks; the largest here is a 7,886-character
-- V3_RESOURCES.RESOURCE_METADATA document.
---------------------------------------------------------------------------


MERGE INTO V2_STATUS T
USING DUAL ON (T.STATUS = 'accepted')
WHEN NOT MATCHED THEN
  INSERT (STATUS, DISPLAY_NAME, DESCRIPTION)
  VALUES ('accepted',
            'ACCEPTED',
            'Status is: accepted');
MERGE INTO V2_STATUS T
USING DUAL ON (T.STATUS = 'active')
WHEN NOT MATCHED THEN
  INSERT (STATUS, DISPLAY_NAME, DESCRIPTION)
  VALUES ('active',
            'ACTIVE',
            'Status is: active');
MERGE INTO V2_STATUS T
USING DUAL ON (T.STATUS = 'amended')
WHEN NOT MATCHED THEN
  INSERT (STATUS, DISPLAY_NAME, DESCRIPTION)
  VALUES ('amended',
            'AMENDED',
            'Status is: amended');
MERGE INTO V2_STATUS T
USING DUAL ON (T.STATUS = 'cancelled')
WHEN NOT MATCHED THEN
  INSERT (STATUS, DISPLAY_NAME, DESCRIPTION)
  VALUES ('cancelled',
            'CANCELLED',
            'Status is: cancelled');
MERGE INTO V2_STATUS T
USING DUAL ON (T.STATUS = 'disabled')
WHEN NOT MATCHED THEN
  INSERT (STATUS, DISPLAY_NAME, DESCRIPTION)
  VALUES ('disabled',
            'DISABLED',
            'Status is: disabled');
MERGE INTO V2_STATUS T
USING DUAL ON (T.STATUS = 'expired')
WHEN NOT MATCHED THEN
  INSERT (STATUS, DISPLAY_NAME, DESCRIPTION)
  VALUES ('expired',
            'EXPIRED',
            'Status is: expired');
MERGE INTO V2_STATUS T
USING DUAL ON (T.STATUS = 'granted')
WHEN NOT MATCHED THEN
  INSERT (STATUS, DISPLAY_NAME, DESCRIPTION)
  VALUES ('granted',
            'GRANTED',
            'Status is: granted');
MERGE INTO V2_STATUS T
USING DUAL ON (T.STATUS = 'invited')
WHEN NOT MATCHED THEN
  INSERT (STATUS, DISPLAY_NAME, DESCRIPTION)
  VALUES ('invited',
            'INVITED',
            'Status is: invited');
MERGE INTO V2_STATUS T
USING DUAL ON (T.STATUS = 'retracted')
WHEN NOT MATCHED THEN
  INSERT (STATUS, DISPLAY_NAME, DESCRIPTION)
  VALUES ('retracted',
            'RETRACTED',
            'Status is: retracted');
MERGE INTO V2_STATUS T
USING DUAL ON (T.STATUS = 'suspended')
WHEN NOT MATCHED THEN
  INSERT (STATUS, DISPLAY_NAME, DESCRIPTION)
  VALUES ('suspended',
            'SUSPENDED',
            'Status is: suspended');

MERGE INTO V2_ROLES T
USING DUAL ON (T.ROLE_ID = 'member')
WHEN NOT MATCHED THEN
  INSERT (ROLE_ID, DISPLAY_NAME, DESCRIPTION)
  VALUES ('member',
            'MEMBER',
            'Member of the Tsc-Account');
MERGE INTO V2_ROLES T
USING DUAL ON (T.ROLE_ID = 'owner')
WHEN NOT MATCHED THEN
  INSERT (ROLE_ID, DISPLAY_NAME, DESCRIPTION)
  VALUES ('owner',
            'OWNER',
            'Owner of the Tsc-Account');

MERGE INTO V2_EXTERNAL_ACCOUNT_TYPES T
USING DUAL ON (T.EXTERNAL_ACCOUNT_TYPE = 'AMP')
WHEN NOT MATCHED THEN
  INSERT (EXTERNAL_ACCOUNT_TYPE, DISPLAY_NAME, DESCRIPTION)
  VALUES ('AMP',
            'Azure Marketplace Subscription',
            'AZURE MARKETPLACE PLAN');
MERGE INTO V2_EXTERNAL_ACCOUNT_TYPES T
USING DUAL ON (T.EXTERNAL_ACCOUNT_TYPE = 'AWSMP')
WHEN NOT MATCHED THEN
  INSERT (EXTERNAL_ACCOUNT_TYPE, DISPLAY_NAME, DESCRIPTION)
  VALUES ('AWSMP',
            'AWS Marketplace Subscription',
            'AWS MARKETPLACE PLAN');
MERGE INTO V2_EXTERNAL_ACCOUNT_TYPES T
USING DUAL ON (T.EXTERNAL_ACCOUNT_TYPE = 'CC')
WHEN NOT MATCHED THEN
  INSERT (EXTERNAL_ACCOUNT_TYPE, DISPLAY_NAME, DESCRIPTION)
  VALUES ('CC',
            'Credit Card Subscription',
            'CREDIT CARD PLAN');
MERGE INTO V2_EXTERNAL_ACCOUNT_TYPES T
USING DUAL ON (T.EXTERNAL_ACCOUNT_TYPE = 'CPASS')
WHEN NOT MATCHED THEN
  INSERT (EXTERNAL_ACCOUNT_TYPE, DISPLAY_NAME, DESCRIPTION)
  VALUES ('CPASS',
            'Cloud Passport Subscription',
            'CPASS PLAN');
MERGE INTO V2_EXTERNAL_ACCOUNT_TYPES T
USING DUAL ON (T.EXTERNAL_ACCOUNT_TYPE = 'PARTNER_NFR')
WHEN NOT MATCHED THEN
  INSERT (EXTERNAL_ACCOUNT_TYPE, DISPLAY_NAME, DESCRIPTION)
  VALUES ('PARTNER_NFR',
            'Partner NFR Subscription',
            'PARTNER NFR PLAN');
MERGE INTO V2_EXTERNAL_ACCOUNT_TYPES T
USING DUAL ON (T.EXTERNAL_ACCOUNT_TYPE = 'PO')
WHEN NOT MATCHED THEN
  INSERT (EXTERNAL_ACCOUNT_TYPE, DISPLAY_NAME, DESCRIPTION)
  VALUES ('PO',
            'Purchase Order',
            'PURCHASE ORDER PLAN');
MERGE INTO V2_EXTERNAL_ACCOUNT_TYPES T
USING DUAL ON (T.EXTERNAL_ACCOUNT_TYPE = 'TIB')
WHEN NOT MATCHED THEN
  INSERT (EXTERNAL_ACCOUNT_TYPE, DISPLAY_NAME, DESCRIPTION)
  VALUES ('TIB',
            'TIBCO(internal) Subscription',
            'INTERNAL USERS PLAN');
MERGE INTO V2_EXTERNAL_ACCOUNT_TYPES T
USING DUAL ON (T.EXTERNAL_ACCOUNT_TYPE = 'TRIAL')
WHEN NOT MATCHED THEN
  INSERT (EXTERNAL_ACCOUNT_TYPE, DISPLAY_NAME, DESCRIPTION)
  VALUES ('TRIAL',
            'Trial Subscription',
            'TRIAL PLAN');

MERGE INTO V2_TENANTS T
USING DUAL ON (T.TENANT_ID = 'ADMIN')
WHEN NOT MATCHED THEN
  INSERT (TENANT_ID, DISPLAY_NAME, DESCRIPTION, EULA_LINK, EULA_TEXT, SUPPORT_FORM_METADATA)
  VALUES ('ADMIN',
            'Admin',
            'TIBCO Cloud<sup>&reg;</sup> Admin',
            'https://www.cloud.com/content/dam/cloud/documents/legal/end-user-agreement.pdf',
            'The TIBCO<sup>&reg;</sup> End User License Agreement and Privacy Policy have been updated. Please acknowledge your acceptance by checking the boxes below and clicking “ACCEPT” to continue.',
            TO_CLOB('{"domain": "Subscriber Cloud","type": "supportform","problemTypes": [{"displayName": "Logging in","value": "Logging in"},{"displayName": "TIBCO Cloud™ - Account","value": "TIBCO Cloud™ - Account"}, {"displayName": "TIBCO Cloud™ - Subscriptions","value": "TIBCO Cloud™ - Subscriptions"},{"displayName": "TIBCO Cloud™ - Organization","value": "TIBCO Cloud™ - Organization"}, {"displayName": "Documentation","value": "Documentation"},  {"displayName": "Billing","value": "Billing"}, {"displayName": "Other","value": "Other"}],"defaultFields": []}'));
MERGE INTO V2_TENANTS T
USING DUAL ON (T.TENANT_ID = 'TP')
WHEN NOT MATCHED THEN
  INSERT (TENANT_ID, DISPLAY_NAME, DESCRIPTION, EULA_LINK, EULA_TEXT, SUPPORT_FORM_METADATA)
  VALUES ('TP',
            'TIBCO Platform',
            'TIBCO Platform<sup>&trade;</sup>',
            'https://www.cloud.com/content/dam/cloud/documents/legal/end-user-agreement.pdf',
            'The TIBCO<sup>&reg;</sup> End User License Agreement and Privacy Policy have been updated. Please acknowledge your acceptance by checking the boxes below and clicking “ACCEPT” to continue.',
            TO_CLOB('{"domain": "TIBCO Platform","type": "supportform","problemTypes": [{"displayName": "Logging in","value": "Logging in"},{"displayName": "TIBCO Platform™ - Account","value": "TIBCO Platform™ - Account"}, {"displayName": "TIBCO Platform™ - Subscriptions","value": "TIBCO Platform™ - Subscriptions"},{"displayName": "TIBCO Platform™ - Organization","value": "TIBCO Platform™ - Organization"}, {"displayName": "Documentation","value": "Documentation"},{"displayName": "Billing","value": "Billing"}, {"displayName": "Other","value": "Other"}],"defaultFields": []}'));
MERGE INTO V2_TENANTS T
USING DUAL ON (T.TENANT_ID = 'TSC')
WHEN NOT MATCHED THEN
  INSERT (TENANT_ID, DISPLAY_NAME, DESCRIPTION, EULA_LINK, EULA_TEXT, SUPPORT_FORM_METADATA)
  VALUES ('TSC',
            'TSC',
            'TIBCO Cloud<sup>&trade;</sup>',
            'https://www.cloud.com/content/dam/cloud/documents/legal/end-user-agreement.pdf',
            'The TIBCO<sup>&reg;</sup> End User License Agreement and Privacy Policy have been updated. Please acknowledge your acceptance by checking the boxes below and clicking “ACCEPT” to continue.',
            TO_CLOB('{"domain": "TIBCO Cloud","type": "supportform","problemTypes": [{"displayName": "Logging in","value": "Logging in"},{"displayName": "TIBCO Cloud™ - Account","value": "TIBCO Cloud™ - Account"}, {"displayName": "TIBCO Cloud™ - Subscriptions","value": "TIBCO Cloud™ - Subscriptions"},{"displayName": "TIBCO Cloud™ - Organization","value": "TIBCO Cloud™ - Organization"}, {"displayName": "Documentation","value": "Documentation"},{"displayName": "Billing","value": "Billing"}, {"displayName": "Other","value": "Other"}],"defaultFields": []}'));

MERGE INTO V2_TENANT_PLANS T
USING DUAL ON (T.TENANT_PLAN_ID = 'peiwdffhfo2jwkdjeu2wdq2lhi42ga00')
WHEN NOT MATCHED THEN
  INSERT (TENANT_PLAN_ID, TENANT_ID, PLAN_ID, DISPLAY_NAME, CAPABILITIES, GRACE_PERIOD, ACCESS_GRACE_PERIOD)
  VALUES ('peiwdffhfo2jwkdjeu2wdq2lhi42ga00',
            'TP',
            'TIB_CLD_TP_PAID_CPASS',
            'TIBCO<sup>&reg;</sup> Platform Base',
            '{"TP":{"cpass":true}}',
            180,
            30);
MERGE INTO V2_TENANT_PLANS T
USING DUAL ON (T.TENANT_PLAN_ID = 'peiwdffhfo2jwkdjeu2wdq2lhi42gn21')
WHEN NOT MATCHED THEN
  INSERT (TENANT_PLAN_ID, TENANT_ID, PLAN_ID, DISPLAY_NAME, CAPABILITIES, GRACE_PERIOD, ACCESS_GRACE_PERIOD)
  VALUES ('peiwdffhfo2jwkdjeu2wdq2lhi42gn21',
            'ADMIN',
            'TIB_CLD_ADMIN_TIB_CLOUDOPS',
            'TIBCO<sup>&reg;</sup> Platform Admin CloudOps Plan',
            '{"ADMIN":{}}',
            0,
            NULL);

-- V2_RESOURCES.ID is an identity column, but the seed supplies explicit ids -
-- which is why it is GENERATED BY DEFAULT, not ALWAYS (contract note 4).
MERGE INTO V2_RESOURCES T
USING DUAL ON (T.ID = 1)
WHEN NOT MATCHED THEN
  INSERT (ID, TENANT_ID, RESOURCE_NAME, SOFT_LIMIT, HARD_LIMIT, MODIFIED_TIME, MODIFIED_BY, SCOPE)
  VALUES (1,
            'TP',
            'ACCOUNT_USERS',
            10000,
            50000,
            1787001074,
            NULL,
            'GLOBAL');
MERGE INTO V2_RESOURCES T
USING DUAL ON (T.ID = 2)
WHEN NOT MATCHED THEN
  INSERT (ID, TENANT_ID, RESOURCE_NAME, SOFT_LIMIT, HARD_LIMIT, MODIFIED_TIME, MODIFIED_BY, SCOPE)
  VALUES (2,
            'TP',
            'PROXY_AGENT_ACCESS_KEYS',
            500,
            1000,
            1787001074,
            NULL,
            'REGIONAL');
MERGE INTO V2_RESOURCES T
USING DUAL ON (T.ID = 3)
WHEN NOT MATCHED THEN
  INSERT (ID, TENANT_ID, RESOURCE_NAME, SOFT_LIMIT, HARD_LIMIT, MODIFIED_TIME, MODIFIED_BY, SCOPE)
  VALUES (3,
            'TP',
            'DATA_PLANE_COUNT',
            10,
            15,
            1787001074,
            NULL,
            'GLOBAL');

-- Postgres seeds this with "WHERE NOT EXISTS (SELECT * FROM ...)" because the
-- table has no key at all; the same guard is used here.
INSERT INTO V2_TENANTS_ACCESS_SETTINGS (ACCESS_SETTINGS)
SELECT '{}' FROM DUAL
WHERE NOT EXISTS (SELECT 1 FROM V2_TENANTS_ACCESS_SETTINGS);

-- 12-up seeds the tp-cp-system-user account. ACTIVATION_URL (BYTEA -> BLOB) is
-- NULL in the source row, so it is omitted here.
MERGE INTO V2_USERS T
USING DUAL ON (T.USER_ENTITY_ID = 'tp-cp-system-user')
WHEN NOT MATCHED THEN
  INSERT (USER_ENTITY_ID, EMAIL, FIRSTNAME, LASTNAME, CREATED_BY, MODIFIED_BY)
  VALUES ('tp-cp-system-user',
            'tp-cp-system-user@cloud.com',
            'System',
            NULL,
            'tp-cp-system-user',
            'tp-cp-system-user');

-- PARENT is a self-referencing FK, so rows are ordered parents-first.
MERGE INTO V3_RESOURCE_SCOPES T
USING DUAL ON (T.SCOPE = 'SUBSCRIPTION')
WHEN NOT MATCHED THEN
  INSERT (SCOPE, DISPLAY_NAME, PARENT)
  VALUES ('SUBSCRIPTION',
            'PER SUBSCRIPTION',
            NULL);
MERGE INTO V3_RESOURCE_SCOPES T
USING DUAL ON (T.SCOPE = 'DATAPLANE')
WHEN NOT MATCHED THEN
  INSERT (SCOPE, DISPLAY_NAME, PARENT)
  VALUES ('DATAPLANE',
            'PER DATAPLANE',
            'SUBSCRIPTION');
MERGE INTO V3_RESOURCE_SCOPES T
USING DUAL ON (T.SCOPE = 'CAPABILITY')
WHEN NOT MATCHED THEN
  INSERT (SCOPE, DISPLAY_NAME, PARENT)
  VALUES ('CAPABILITY',
            'PER CAPABILITY INSTANCE',
            'DATAPLANE');

MERGE INTO V3_RESOURCES T
USING DUAL ON (T.RESOURCE_ID = 'ACTIVATION_SERVER' AND T.RESOURCE_LEVEL = 'PLATFORM' AND T.TYPE = 'activation_server')
WHEN NOT MATCHED THEN
  INSERT (RESOURCE_ID, NAME, DESCRIPTION, TYPE, RESOURCE_METADATA, RESOURCE_LEVEL, HOST_CLOUD_TYPE)
  VALUES ('ACTIVATION_SERVER',
            'ACTIVATION_SERVER Resource',
            'ACTIVATION_SERVER Resource',
            'activation_server',
            TO_CLOB('{"fields": [{"key": "url", "name": "url", "dataType": "string", "required": true}, {"key": "version", "name": "version", "value": "1.0.0", "dataType": "string", "required": false}]}'),
            'PLATFORM',
            '["k8s","control-tower"]');
MERGE INTO V3_RESOURCES T
USING DUAL ON (T.RESOURCE_ID = 'ALERT_RULE' AND T.RESOURCE_LEVEL = 'PLATFORM' AND T.TYPE = 'alerts_rule')
WHEN NOT MATCHED THEN
  INSERT (RESOURCE_ID, NAME, DESCRIPTION, TYPE, RESOURCE_METADATA, RESOURCE_LEVEL, HOST_CLOUD_TYPE)
  VALUES ('ALERT_RULE',
            'ALERT RULE Resource',
            'ALERT RULE Resource',
            'alerts_rule',
            TO_CLOB('{"fields": [{"key": "enabled", "name": "Enabled", "value": true, "dataType": "boolean", "required": true}, {"key": "timeIntervalForSituationToPersist", "name": "Time Interval For Situation To Persist", "value": true, "dataType": "string", "required": true}, {"key": "evaluationInterval", "name": "Evaluation Interval", "dataType": "string", "required": true}, {"key": "thresholdValue", "name": "Threshold Value", "dataType": "string", "required": true}, {"key": "severity", "name": "Severity", "dataType": "string", "required": true}, {"key": "summary", "name": "Summary", "dataType": "string", "required": false}, {"key": "capability", "name": "Capability", "dataType": "string", "required": true}, {"key": "ruleCategory", "name": "Rule Category", "dataType": "string", "required": true}, {"key": "operator", "name": "Operator", "dataType": "string", "required": true}, {"key": "dpId", "name": "Dataplane Id", "dataType": "string", "required": true}, {"key": "description", "name": "Description", "dataType": "string", "required": false}, {"key": "apps", "name": "App Ids", "dataType": "array", "required": false}, {"key": "actions", "name": "Actions", "dataType": "array", "required": false}, {"key": "emailSubjectTemplate", "name": "Email Subject Template", "dataType": "string", "required": false}, {"key": "emailBodyTemplate", "name": "Email Body Template", "dataType": "string", "required": false}, {"key": "sa_id", "name": "Service Account Id", "dataType": "string", "required": false}]}'),
            'PLATFORM',
            '["k8s"]');
-- PCP-21278: custom (PromQL) alert rule variant. Shares RESOURCE_ID 'ALERT_RULE' with
-- the basic rule above; the two rows differ by TYPE, part of the (RESOURCE_ID,
-- RESOURCE_LEVEL, TYPE) key, so they coexist. Email templates are required on the custom
-- variant (PCP-21269: no CP-authored default to fall back to); sa_id is optional
-- (PCP-24730). Converges existing rows via WHEN MATCHED, mirroring expiration_alerts_rule.
-- Postgres '{"k8s"}' (text[]) -> JSON array '["k8s"]'.
MERGE INTO V3_RESOURCES T
USING (SELECT TO_CLOB('{"fields": [{"key": "p8sExpression", "name": "Prometheus Expression", "dataType": "string", "required": true}, {"key": "enabled", "name": "Enabled", "dataType": "boolean", "required": true}, {"key": "timeIntervalForSituationToPersist", "name": "Time Interval For Situation To Persist", "dataType": "string", "required": true}, {"key": "severity", "name": "Severity", "dataType": "string", "required": true}, {"key": "summary", "name": "Summary", "dataType": "string", "required": false}, {"key": "description", "name": "Description", "dataType": "string", "required": false}, {"key": "actions", "name": "Actions", "dataType": "array", "required": false}, {"key": "emailSubjectTemplate", "name": "Email Subject Template", "dataType": "string", "required": true}, {"key": "emailBodyTemplate", "name": "Email Body Template", "dataType": "string", "required": true}, {"key": "sa_id", "name": "Service Account Id", "dataType": "string", "required": false}]}') AS METADATA FROM DUAL) S
ON (T.RESOURCE_ID = 'ALERT_RULE' AND T.RESOURCE_LEVEL = 'PLATFORM' AND T.TYPE = 'alert_rule_custom')
WHEN MATCHED THEN
  UPDATE SET T.RESOURCE_METADATA = S.METADATA
WHEN NOT MATCHED THEN
  INSERT (RESOURCE_ID, NAME, DESCRIPTION, TYPE, RESOURCE_METADATA, RESOURCE_LEVEL, HOST_CLOUD_TYPE)
  VALUES ('ALERT_RULE',
            'ALERT RULE Resource',
            'ALERT RULE Resource',
            'alert_rule_custom',
            S.METADATA,
            'PLATFORM',
            '["k8s"]');
-- PCP-17392 (26-up): ALERT_RULE / expiration_alerts_rule resource type.
-- Shares RESOURCE_ID 'ALERT_RULE' with the capability alert rule above (TYPE 'alerts_rule'); the
-- two rows differ by TYPE, which is part of the (RESOURCE_ID, RESOURCE_LEVEL, TYPE) key.
-- 'capability' is fixed to LICENSEFILE (seeded as an INFRA capability) because EmailAlertSender
-- selects the email template by capability id. The key is 'category', not 'ruleCategory'. No field
-- declares dataType "integer": validateAlertRule asserts field.Value.(int) but encoding/json decodes
-- every number as float64, so an integer field could never pass - 'thresholds' is an array.
-- Postgres uses ON CONFLICT ... DO UPDATE SET RESOURCE_METADATA so re-applying converges on the
-- current field spec; MERGE with a MATCHED branch is the equivalent, and only the metadata is
-- refreshed (NAME/DESCRIPTION are display strings the field spec does not depend on).
-- Postgres '{"k8s"}' (text[]) -> JSON array '["k8s"]', as for every other seed row.
MERGE INTO V3_RESOURCES T
USING (SELECT TO_CLOB('{"fields": [{"key": "enabled", "name": "Enabled", "value": true, "dataType": "boolean", "required": true}, {"key": "licenseScope", "name": "License Scope", "dataType": "string", "required": true}, {"key": "licenseScopeId", "name": "License Scope Id", "dataType": "string", "required": true}, {"key": "thresholds", "name": "Threshold Days", "dataType": "array", "required": true}, {"key": "expirationDate", "name": "Expiration Date", "dataType": "string", "required": false}, {"key": "severity", "name": "Severity", "dataType": "string", "required": true}, {"key": "summary", "name": "Summary", "dataType": "string", "required": false}, {"key": "description", "name": "Description", "dataType": "string", "required": false}, {"key": "category", "name": "Category", "dataType": "string", "required": true}, {"key": "capability", "name": "Capability", "dataType": "string", "required": true}]}') AS METADATA FROM DUAL) S
ON (T.RESOURCE_ID = 'ALERT_RULE' AND T.RESOURCE_LEVEL = 'PLATFORM' AND T.TYPE = 'expiration_alerts_rule')
WHEN MATCHED THEN
  UPDATE SET T.RESOURCE_METADATA = S.METADATA
WHEN NOT MATCHED THEN
  INSERT (RESOURCE_ID, NAME, DESCRIPTION, TYPE, RESOURCE_METADATA, RESOURCE_LEVEL, HOST_CLOUD_TYPE)
  VALUES ('ALERT_RULE',
            'LICENSE ALERT RULE Resource',
            'License expiration alert rule',
            'expiration_alerts_rule',
            S.METADATA,
            'PLATFORM',
            '["k8s"]');
-- PCP-21476 (26-up): ALERT_RULE / token_expiration_alerts_rule resource type (OAuth named token
-- expiry). The third ALERT_RULE TYPE alongside capability 'alerts_rule' and license
-- 'expiration_alerts_rule'; the rows differ by TYPE, part of the (RESOURCE_ID, RESOURCE_LEVEL, TYPE)
-- key. tokenName and ownerUserId are optional on input (the orchestrator pins tokenName per rule and
-- stamps ownerUserId from the caller's JWT when omitted); the numeric fields are stored as strings;
-- no scope field (token alerting is subscription-only). Postgres uses ON CONFLICT ... DO UPDATE SET
-- RESOURCE_METADATA so re-applying converges on the current field spec; the MATCHED branch is the
-- equivalent. Postgres '{"k8s"}' (text[]) -> JSON array '["k8s"]', as for every other seed row.
MERGE INTO V3_RESOURCES T
USING (SELECT TO_CLOB('{"fields": [{"key": "enabled", "name": "Enabled", "value": true, "dataType": "boolean", "required": true}, {"key": "advanceNoticeDays", "name": "Advance Notice Days", "dataType": "string", "required": false}, {"key": "repeatIntervalDays", "name": "Repeat Interval Days", "dataType": "string", "required": false}, {"key": "tokenName", "name": "Token Name", "dataType": "string", "required": false}, {"key": "ownerUserId", "name": "Owner User Id", "dataType": "string", "required": false}, {"key": "severity", "name": "Severity", "dataType": "string", "required": false}, {"key": "summary", "name": "Summary", "dataType": "string", "required": false}, {"key": "description", "name": "Description", "dataType": "string", "required": false}, {"key": "category", "name": "Category", "dataType": "string", "required": false}, {"key": "capability", "name": "Capability", "dataType": "string", "required": false}]}') AS METADATA FROM DUAL) S
ON (T.RESOURCE_ID = 'ALERT_RULE' AND T.RESOURCE_LEVEL = 'PLATFORM' AND T.TYPE = 'token_expiration_alerts_rule')
WHEN MATCHED THEN
  UPDATE SET T.RESOURCE_METADATA = S.METADATA
WHEN NOT MATCHED THEN
  INSERT (RESOURCE_ID, NAME, DESCRIPTION, TYPE, RESOURCE_METADATA, RESOURCE_LEVEL, HOST_CLOUD_TYPE)
  VALUES ('ALERT_RULE',
            'TOKEN ALERT RULE Resource',
            'OAuth named token expiration alert rule',
            'token_expiration_alerts_rule',
            S.METADATA,
            'PLATFORM',
            '["k8s"]');
MERGE INTO V3_RESOURCES T
USING DUAL ON (T.RESOURCE_ID = 'BW6TEAAGENT' AND T.RESOURCE_LEVEL = 'PLATFORM' AND T.TYPE = 'Control Tower')
WHEN NOT MATCHED THEN
  INSERT (RESOURCE_ID, NAME, DESCRIPTION, TYPE, RESOURCE_METADATA, RESOURCE_LEVEL, HOST_CLOUD_TYPE)
  VALUES ('BW6TEAAGENT',
            'BW6 TEA Agent',
            'BW6 TEA Agent',
            'Control Tower',
            TO_CLOB('{"fields": [{"key": "name", "name": "Name", "dataType": "string", "required": true}, {"key": "ip", "name": "IP", "dataType": "string", "required": true}, {"key": "path", "name": "Path", "dataType": "string", "required": true}]}'),
            'PLATFORM',
            '["control-tower"]');
MERGE INTO V3_RESOURCES T
USING DUAL ON (T.RESOURCE_ID = 'DBCONFIG' AND T.RESOURCE_LEVEL = 'PLATFORM' AND T.TYPE = 'Database Resource')
WHEN NOT MATCHED THEN
  INSERT (RESOURCE_ID, NAME, DESCRIPTION, TYPE, RESOURCE_METADATA, RESOURCE_LEVEL, HOST_CLOUD_TYPE)
  VALUES ('DBCONFIG',
            'Database Resource',
            'Database Resource',
            'Database Resource',
            TO_CLOB('{"fields": [{"key": "dbms", "enum": ["rdbms"], "name": "Database Management System", "rdbms": {"key": "persistenceType", "enum": [{"key": "postgres", "name": "PostgreSQL"}, {"key": "mysql", "name": "MySQL"}, {"key": "oracle", "name": "Oracle"}, {"key": "mssql", "name": "MSSQL"}], "name": "Database Type", "mssql": [{"key": "dbUser", "name": "Database Username", "order": 4, "regex": "", "dataType": "string", "required": true, "fieldType": "text", "maxLength": "255"}, {"key": "secretDbPassword", "name": "Database Password", "order": 5, "regex": "", "dataType": "string", "required": true, "fieldType": "password", "maxLength": "255"}, {"key": "dbHost", "name": "Database Host", "order": 1, "regex": "", "dataType": "string", "required": true, "fieldType": "text", "maxLength": "255"}, {"key": "dbPort", "name": "Database Port", "order": 2, "regex": "", "dataType": "string", "required": true, "fieldType": "text", "maxLength": "255"}, {"key": "dbName", "name": "Database Name", "order": 3, "regex": "", "dataType": "string", "required": true, "fieldType": "text", "maxLength": "255"}, {"key": "sslEnabled", "enum": ["false", "true"], "name": "Enable SSL", "order": 6, "default": "false", "dataType": "string", "required": false, "fieldType": "dropdown"}, {"key": "sslCertSecretName", "name": "SSL Cert Secret Name", "order": 7, "regex": "", "dataType": "string", "required": false, "fieldType": "text", "maxLength": "255"}, {"key": "sslCACertSecretKey", "name": "CA Certificate Secret Key", "order": 8, "regex": "", "dataType": "string", "required": false, "fieldType": "text", "maxLength": "255"}, {"key": "sslClientPrivateKeySecretKey", "name": "Client Private Key Secret Key", "order": 9, "regex": "", "dataType": "string", "required": false, "fieldType": "text", "maxLength": "255"}, {"key": "sslClientCertSecretKey", "name": "Client Certificate Secret Key", "order": 10, "regex": "", "dataType": "string", "required": false, "fieldType": "text", "maxLength": "255"}, {"key": "sslRejectUnauthorized", "enum": ["false", "true"], "name": "Reject Unauthorized", "order": 11, "default": "false", "dataType": "string", "required": false, "fieldType": "dropdown"}], "mysql": [{"key": "dbUser", "name": "Database Username", "order": 4, "regex": "", "dataType": "string", "required": true, "fieldType": "text", "maxLength": "255"}, {"key": "secretDbPassword", "name": "Database Password", "order": 5, "regex": "", "dataType": "string", "required": true, "fieldType": "password", "maxLength": "255"}, {"key": "dbHost", "name": "Database Host", "order": 1, "regex": "", "dataType": "string", "required": true, "fieldType": "text", "maxLength": "255"}, {"key": "dbPort", "name": "Database Port", "order": 2, "regex": "", "dataType": "string", "required": true, "fieldType": "text", "maxLength": "255"}, {"key": "dbName", "name": "Database Name", "order": 3, "regex": "", "dataType": "string", "required": true, "fieldType": "text", "maxLength": "255"}, {"key": "sslEnabled", "enum": ["false", "true"], "n') ||
        TO_CLOB('ame": "Enable SSL", "order": 6, "default": "false", "dataType": "string", "required": false, "fieldType": "dropdown"}, {"key": "sslCertSecretName", "name": "SSL Cert Secret Name", "order": 7, "regex": "", "dataType": "string", "required": false, "fieldType": "text", "maxLength": "255"}, {"key": "sslCACertSecretKey", "name": "CA Certificate Secret Key", "order": 8, "regex": "", "dataType": "string", "required": false, "fieldType": "text", "maxLength": "255"}, {"key": "sslClientPrivateKeySecretKey", "name": "Client Private Key Secret Key", "order": 9, "regex": "", "dataType": "string", "required": false, "fieldType": "text", "maxLength": "255"}, {"key": "sslClientCertSecretKey", "name": "Client Certificate Secret Key", "order": 10, "regex": "", "dataType": "string", "required": false, "fieldType": "text", "maxLength": "255"}, {"key": "sslRejectUnauthorized", "enum": ["false", "true"], "name": "Reject Unauthorized", "order": 11, "default": "false", "dataType": "string", "required": false, "fieldType": "dropdown"}], "oracle": [{"key": "dbUser", "name": "Database Username", "order": 4, "regex": "", "dataType": "string", "required": true, "fieldType": "text", "maxLength": "255"}, {"key": "secretDbPassword", "name": "Database Password", "order": 5, "regex": "", "dataType": "string", "required": true, "fieldType": "password", "maxLength": "255"}, {"key": "dbHost", "name": "Database Host", "order": 1, "regex": "", "dataType": "string", "required": true, "fieldType": "text", "maxLength": "255"}, {"key": "dbPort", "name": "Database Port", "order": 2, "regex": "", "dataType": "string", "required": true, "fieldType": "text", "maxLength": "255"}, {"key": "dbName", "name": "Database Name", "order": 3, "regex": "", "dataType": "string", "required": true, "fieldType": "text", "maxLength": "255"}, {"key": "sslEnabled", "enum": ["false", "true"], "name": "Enable SSL", "order": 6, "default": "false", "dataType": "string", "required": false, "fieldType": "dropdown"}, {"key": "sslCertSecretName", "name": "SSL Cert Secret Name", "order": 7, "regex": "", "dataType": "string", "required": false, "fieldType": "text", "maxLength": "255"}, {"key": "sslCACertSecretKey", "name": "CA Certificate Secret Key", "order": 8, "regex": "", "dataType": "string", "required": false, "fieldType": "text", "maxLength": "255"}, {"key": "sslClientPrivateKeySecretKey", "name": "Client Private Key Secret Key", "order": 9, "regex": "", "dataType": "string", "required": false, "fieldType": "text", "maxLength": "255"}, {"key": "sslClientCertSecretKey", "name": "Client Certificate Secret Key", "order": 10, "regex": "", "dataType": "string", "required": false, "fieldType": "text", "maxLength": "255"}, {"key": "sslRejectUnauthorized", "enum": ["false", "true"], "name": "Reject Unauthorized", "order": 11, "default": "false", "dataType": "string", "required": false, "fieldType": "dropdown"}], "dataType": "string", "postgres": [{"key": "dbUser", "name": "Database Username", "order": 4, "regex": "", "da') ||
        TO_CLOB('taType": "string", "required": true, "fieldType": "text", "maxLength": "255"}, {"key": "secretDbPassword", "name": "Database Password", "order": 5, "regex": "", "dataType": "string", "required": true, "fieldType": "password", "maxLength": "255"}, {"key": "dbHost", "name": "Database Host", "order": 1, "regex": "", "dataType": "string", "required": true, "fieldType": "text", "maxLength": "255"}, {"key": "dbPort", "name": "Database Port", "order": 2, "regex": "", "dataType": "string", "required": true, "fieldType": "text", "maxLength": "255"}, {"key": "dbName", "name": "Database Name", "order": 3, "regex": "", "dataType": "string", "required": true, "fieldType": "text", "maxLength": "255"}, {"key": "sslEnabled", "enum": ["false", "true"], "name": "Enable SSL", "order": 6, "default": "false", "dataType": "string", "required": false, "fieldType": "dropdown"}, {"key": "sslCertSecretName", "name": "SSL Cert Secret Name", "order": 7, "regex": "", "dataType": "string", "required": false, "fieldType": "text", "maxLength": "255"}, {"key": "sslCACertSecretKey", "name": "CA Certificate Secret Key", "order": 8, "regex": "", "dataType": "string", "required": false, "fieldType": "text", "maxLength": "255"}, {"key": "sslClientPrivateKeySecretKey", "name": "Client Private Key Secret Key", "order": 9, "regex": "", "dataType": "string", "required": false, "fieldType": "text", "maxLength": "255"}, {"key": "sslClientCertSecretKey", "name": "Client Certificate Secret Key", "order": 10, "regex": "", "dataType": "string", "required": false, "fieldType": "text", "maxLength": "255"}, {"key": "sslRejectUnauthorized", "enum": ["false", "true"], "name": "Reject Unauthorized", "order": 11, "default": "false", "dataType": "string", "required": false, "fieldType": "dropdown"}], "required": true, "fieldType": "dropdown"}, "dataType": "string", "required": true, "fieldType": "dropdown"}]}'),
            'PLATFORM',
            '["aws","azure"]');
MERGE INTO V3_RESOURCES T
USING DUAL ON (T.RESOURCE_ID = 'EMAIL_RECEIVER' AND T.RESOURCE_LEVEL = 'PLATFORM' AND T.TYPE = 'alerts_receiver')
WHEN NOT MATCHED THEN
  INSERT (RESOURCE_ID, NAME, DESCRIPTION, TYPE, RESOURCE_METADATA, RESOURCE_LEVEL, HOST_CLOUD_TYPE)
  VALUES ('EMAIL_RECEIVER',
            'EMAIL RECEIVER Resource',
            'EMAIL RECEIVER Resource',
            'alerts_receiver',
            TO_CLOB('{"fields": [{"key": "enabled", "name": "Enabled", "value": true, "dataType": "boolean", "required": true}, {"key": "email", "name": "Email", "dataType": "array", "required": true}, {"key": "type", "name": "Type", "dataType": "string", "required": true}]}'),
            'PLATFORM',
            '["k8s"]');
MERGE INTO V3_RESOURCES T
USING DUAL ON (T.RESOURCE_ID = 'GATEWAYAPI' AND T.RESOURCE_LEVEL = 'PLATFORM' AND T.TYPE = 'GatewayAPI Controller')
WHEN NOT MATCHED THEN
  INSERT (RESOURCE_ID, NAME, DESCRIPTION, TYPE, RESOURCE_METADATA, RESOURCE_LEVEL, HOST_CLOUD_TYPE)
  VALUES ('GATEWAYAPI',
            'GatewayAPI Controller',
            'GatewayAPI Controller',
            'GatewayAPI Controller',
            TO_CLOB('{"fields": [{"key": "gatewayAPIControllerName", "enum": ["nginx", "GKE", "Istio", "traefik", "other", "NetScaler"], "name": "Gateway API Controller Name", "dataType": "string", "required": true, "fieldType": "dropdown"}, {"key": "gatewayName", "name": "Gateway Name", "regex": "^[a-z0-9]([-a-z0-9]*[a-z0-9])?$", "dataType": "string", "required": true, "maxLength": "63"}, {"key": "gatewayNamespace", "name": "Gateway Namespace", "regex": "^[a-z0-9]([-a-z0-9]*[a-z0-9])?$", "dataType": "string", "required": true, "maxLength": "63"}, {"key": "gatewayHostOrDomainName", "name": "Host/Domain Name", "regex": "^[a-z0-9]([-a-z0-9]*[a-z0-9])?(\\.[a-z0-9]([-a-z0-9]*[a-z0-9])?)*$", "dataType": "string", "required": true, "maxLength": "255"}, {"key": "gatewaySectionName", "name": "Section Name", "regex": "^[a-z0-9]([-a-z0-9]*[a-z0-9])?(\\.[a-z0-9]([-a-z0-9]*[a-z0-9])?)*$", "dataType": "string", "required": false, "maxLength": "253"}]}'),
            'PLATFORM',
            '["k8s","control-tower"]');
MERGE INTO V3_RESOURCES T
USING DUAL ON (T.RESOURCE_ID = 'HAWKDOMAIN' AND T.RESOURCE_LEVEL = 'PLATFORM' AND T.TYPE = 'Control Tower')
WHEN NOT MATCHED THEN
  INSERT (RESOURCE_ID, NAME, DESCRIPTION, TYPE, RESOURCE_METADATA, RESOURCE_LEVEL, HOST_CLOUD_TYPE)
  VALUES ('HAWKDOMAIN',
            'Hawk Domain',
            'Hawk Domain',
            'Control Tower',
            TO_CLOB('{"fields": [{"key": "domainName", "name": "Domain Name", "regex": "^[a-z0-9]([-a-z0-9]*[a-z0-9])?$", "dataType": "string", "required": true}, {"RV": [{"key": "rvService", "name": "RV Service", "dataType": "string", "required": true}, {"key": "rvNetwork", "name": "RV Network", "dataType": "string", "required": false}, {"key": "rvDaemon", "name": "RV Daemon", "dataType": "string", "required": false}], "EMS": [{"key": "emsServerUrl", "name": "EMS Server URL", "dataType": "string", "required": true}, {"key": "emsUserName", "name": "EMS User Name", "regex": "^[a-z0-9]([-a-z0-9]*[a-z0-9])?$", "dataType": "string", "required": true}, {"key": "emsPassword", "name": "EMS Password", "dataType": "string", "required": false}, {"key": "emsSslTrusted", "name": "EMS SSL Trusted", "dataType": "string", "required": false}, {"key": "emsSslPrivateKey", "name": "EMS SSL Private Key", "dataType": "string", "required": false}, {"key": "emsSslIdentity", "name": "EMS SSL Identity", "regex": "^[a-z0-9]([-a-z0-9]*[a-z0-9])?$", "dataType": "string", "required": false}, {"key": "emsSslPassword", "name": "EMS SSL Password", "dataType": "string", "required": false}, {"key": "emsSslVendor", "name": "EMS SSL Vendor", "dataType": "string", "required": false}, {"key": "emsSslExpectedHostname", "name": "EMS Ssl Expected Host Name", "regex": "^[a-z0-9]([-a-z0-9]*[a-z0-9])?$", "dataType": "string", "required": false}, {"key": "emsSslNoVerifyHost", "name": "EMS Ssl No Verify Host", "dataType": "boolean", "required": false}, {"key": "emsSslNoVerifyHostname", "name": "EMS Ssl No Verify Host Name", "dataType": "boolean", "required": false}], "key": "transport", "enum": ["EMS", "RV"], "name": "Transport", "dataType": "string", "required": true, "fieldType": "dropdown"}]}'),
            'PLATFORM',
            '["control-tower"]');
MERGE INTO V3_RESOURCES T
USING DUAL ON (T.RESOURCE_ID = 'HELMREPO' AND T.RESOURCE_LEVEL = 'PLATFORM' AND T.TYPE = 'Custom Helm Repo')
WHEN NOT MATCHED THEN
  INSERT (RESOURCE_ID, NAME, DESCRIPTION, TYPE, RESOURCE_METADATA, RESOURCE_LEVEL, HOST_CLOUD_TYPE)
  VALUES ('HELMREPO',
            'Custom Helm Repo',
            'Custom Helm Repo',
            'Custom Helm Repo',
            TO_CLOB('{"fields": [{"key": "alias", "name": "Repository alias", "order": 1, "regex": "", "value": "test-repo-100", "dataType": "string", "required": true, "fieldType": "text", "maxLength": "255"}, {"key": "url", "name": "Registry URL", "order": 2, "regex": "", "dataType": "string", "required": true, "fieldType": "text", "maxLength": "255"}, {"key": "repo", "name": "Repository", "order": 3, "regex": "", "dataType": "string", "required": true, "fieldType": "text", "maxLength": "255"}, {"key": "username", "name": "Username", "order": 4, "regex": "", "dataType": "string", "required": false, "fieldType": "text", "maxLength": "255"}, {"key": "password", "name": "Password", "order": 5, "regex": "", "dataType": "string", "required": false, "fieldType": "password", "maxLength": "255"}, {"key": "pullLatestCharts", "name": "Provision latest patch version", "order": 6, "regex": "", "dataType": "bool", "required": true, "fieldType": "text", "maxLength": "255"}, {"key": "certificateSecretName", "name": "Custom Certificate Secret Name", "order": 7, "regex": "", "dataType": "string", "required": false, "fieldType": "text", "maxLength": "255"}], "default": false, "readOnly": false}'),
            'PLATFORM',
            '["k8s","control-tower"]');
MERGE INTO V3_RESOURCES T
USING DUAL ON (T.RESOURCE_ID = 'INGRESS' AND T.RESOURCE_LEVEL = 'PLATFORM' AND T.TYPE = 'Ingress Controller')
WHEN NOT MATCHED THEN
  INSERT (RESOURCE_ID, NAME, DESCRIPTION, TYPE, RESOURCE_METADATA, RESOURCE_LEVEL, HOST_CLOUD_TYPE)
  VALUES ('INGRESS',
            'Ingress Controller',
            'Ingress Controller',
            'Ingress Controller',
            TO_CLOB('{"fields": [{"key": "ingressController", "enum": ["nginx", "kong", "traefik", "openshiftRouter", "haProxy", "alb"], "name": "Ingress Controller", "dataType": "string", "required": true, "fieldType": "dropdown"}, {"key": "ingressClassName", "name": "Ingress Class Name", "regex": "^[a-z0-9]([-a-z0-9]*[a-z0-9])?$", "dataType": "string", "required": true, "maxLength": "63"}, {"key": "fqdn", "name": "Default FQDN", "regex": "^[a-z0-9]([-a-z0-9]*[a-z0-9])?(\\.[a-z0-9]([-a-z0-9]*[a-z0-9])?)*$", "dataType": "string", "required": true, "maxLength": "255"}, {"key": "annotations", "name": "Annotations", "dataType": "array", "required": false, "maxLength": "255"}]}'),
            'PLATFORM',
            '["aws","azure","control-tower"]');
MERGE INTO V3_RESOURCES T
USING DUAL ON (T.RESOURCE_ID = 'LOGS_EXP_AS_ES' AND T.RESOURCE_LEVEL = 'PLATFORM' AND T.TYPE = 'logsExporterAuditSafe')
WHEN NOT MATCHED THEN
  INSERT (RESOURCE_ID, NAME, DESCRIPTION, TYPE, RESOURCE_METADATA, RESOURCE_LEVEL, HOST_CLOUD_TYPE)
  VALUES ('LOGS_EXP_AS_ES',
            'Observability LogsServer Exporter AuditSafe Resources',
            'Observability LogsServer Exporter AuditSafe Resources',
            'logsExporterAuditSafe',
            TO_CLOB('{"fields": [{"key": "LogsServer Exporter AuditSafe ElasticSearch", "name": "LogsServer Exporter AuditSafe ElasticSearch", "value": {"elasticSearch": {"name": "logsExporterAuditSafeElasticSearch", "type": "logsServer", "label": "ElasticSearch", "fields": [{"key": "config.exporter.auditSafe.elasticSearch.logIndex", "name": "LogsServer ElasticSearch Exporter AuditSafe Log Index", "dataType": "string", "required": true}, {"key": "config.exporter.auditSafe.enabled", "name": "LogsServer ElasticSearch Exporter AuditSafe Enabled", "value": true, "dataType": "boolean", "required": true}, {"key": "config.exporter.auditSafe.kind", "name": "LogsServer ElasticSearch Exporter AuditSafe kind", "value": "elasticSearch", "dataType": "string", "required": true}, {"key": "config.exporter.auditSafe.elasticSearch.endpoint", "name": "LogsServer ElasticSearch Exporter AuditSafe Endpoint", "dataType": "string", "required": true}, {"key": "config.exporter.auditSafe.elasticSearch.username", "name": "LogsServer ElasticSearch Exporter AuditSafe Username", "dataType": "string", "required": false}, {"key": "secret.exporter.auditSafe.elasticSearch.password", "name": "LogsServer ElasticSearch Exporter AuditSafe Password", "dataType": "string", "required": false}, {"key": "secret.exporter.auditSafe.elasticSearch.headers", "name": "LogsServer ElasticSearch Exporter AuditSafe Headers", "dataType": "map", "required": false}], "allowMultipleInstances": false}}, "dataType": "map", "required": false, "configVersion": "1.3.0"}]}'),
            'PLATFORM',
            '["aws","azure","control-tower"]');
MERGE INTO V3_RESOURCES T
USING DUAL ON (T.RESOURCE_ID = 'LOGS_EXP_SRV_ES' AND T.RESOURCE_LEVEL = 'PLATFORM' AND T.TYPE = 'logsExporterServices')
WHEN NOT MATCHED THEN
  INSERT (RESOURCE_ID, NAME, DESCRIPTION, TYPE, RESOURCE_METADATA, RESOURCE_LEVEL, HOST_CLOUD_TYPE)
  VALUES ('LOGS_EXP_SRV_ES',
            'Observability LogsServer Exporter Services Resources',
            'Observability LogsServer Exporter Services Resources',
            'logsExporterServices',
            TO_CLOB('{"fields": [{"key": "LogsServer Exporter Services ElasticSearch", "name": "LogsServer Exporter Services ElasticSearch", "value": {"elasticSearch": {"name": "logsExporterServicesElasticSearch", "type": "logsServer", "label": "ElasticSearch", "fields": [{"key": "config.exporter.services.elasticSearch.logIndex", "name": "LogsServer ElasticSearch Exporter Services Log Index", "dataType": "string", "required": true}, {"key": "config.exporter.services.enabled", "name": "LogsServer ElasticSearch Exporter Services Enabled", "value": true, "dataType": "boolean", "required": true}, {"key": "config.exporter.services.kind", "name": "LogsServer ElasticSearch Exporter Services kind", "value": "elasticSearch", "dataType": "string", "required": true}, {"key": "config.exporter.services.elasticSearch.endpoint", "name": "LogsServer ElasticSearch Exporter Services Endpoint", "dataType": "string", "required": true}, {"key": "config.exporter.services.elasticSearch.username", "name": "LogsServer LogsServer LogsServer ElasticSearch Exporter Services Username", "dataType": "string", "required": false}, {"key": "secret.exporter.services.elasticSearch.password", "name": "LogsServer ElasticSearch Exporter Services Password", "dataType": "string", "required": false}, {"key": "secret.exporter.services.elasticSearch.headers", "name": "LogsServer ElasticSearch Exporter Services Headers", "dataType": "map", "required": false}], "allowMultipleInstances": false}}, "dataType": "map", "required": false, "configVersion": "1.3.0"}]}'),
            'PLATFORM',
            '["aws","azure","control-tower"]');
MERGE INTO V3_RESOURCES T
USING DUAL ON (T.RESOURCE_ID = 'LOGS_EXP_SRV_KAFKA' AND T.RESOURCE_LEVEL = 'PLATFORM' AND T.TYPE = 'logsExporterServices')
WHEN NOT MATCHED THEN
  INSERT (RESOURCE_ID, NAME, DESCRIPTION, TYPE, RESOURCE_METADATA, RESOURCE_LEVEL, HOST_CLOUD_TYPE)
  VALUES ('LOGS_EXP_SRV_KAFKA',
            'Observability LogsServer Exporter Services Resources',
            'Observability LogsServer Exporter Services Resources',
            'logsExporterServices',
            TO_CLOB('{"fields": [{"key": "LogsServer Exporter Services Kafka", "name": "LogsServer Exporter Services Kafka", "value": {"kafka": {"name": "logsExporterServicesKafka", "type": "logsServer", "label": "Kafka", "fields": [{"key": "config.exporter.services.enabled", "name": "LogsServer Kafka Exporter services Enabled", "value": true, "dataType": "boolean", "required": true}, {"key": "config.exporter.services.kind", "name": "LogsServer Kafka Exporter Services kind", "value": "kafka", "dataType": "string", "required": true}, {"key": "config.exporter.services.kafka.brokers", "name": "LogsServer Kafka Exporter Services brokers", "dataType": "array", "required": true}, {"key": "config.exporter.services.kafka.topic", "name": "LogsServer Kafka Exporter Services Topic", "dataType": "string", "required": true}, {"key": "config.exporter.services.kafka.protocol_version", "name": "LogsServer Kafka Exporter Services Protocol Version", "dataType": "string", "required": true}, {"key": "config.exporter.services.kafka.username", "name": "LogsServer Kafka Exporter Services Protocol Version", "dataType": "string", "required": false}, {"key": "secret.exporter.services.kafka.password", "name": "LogsServer Kafka Exporter Services Password", "dataType": "string", "required": false}], "allowMultipleInstances": false}}, "dataType": "map", "required": false, "configVersion": "1.3.0"}]}'),
            'PLATFORM',
            '["aws","azure","control-tower"]');
MERGE INTO V3_RESOURCES T
USING DUAL ON (T.RESOURCE_ID = 'LOGS_EXP_SRV_OTLP' AND T.RESOURCE_LEVEL = 'PLATFORM' AND T.TYPE = 'logsExporterServices')
WHEN NOT MATCHED THEN
  INSERT (RESOURCE_ID, NAME, DESCRIPTION, TYPE, RESOURCE_METADATA, RESOURCE_LEVEL, HOST_CLOUD_TYPE)
  VALUES ('LOGS_EXP_SRV_OTLP',
            'Observability LogsServer Exporter Services Resources',
            'Observability LogsServer Exporter Services Resources',
            'logsExporterServices',
            TO_CLOB('{"fields": [{"key": "LogsServer Exporter Services OTLP", "name": "LogsServer Exporter Services OTLP", "value": {"otlp": {"name": "logsExporterServicesOtlp", "type": "logsServer", "label": "OTLP", "fields": [{"key": "config.exporter.services.enabled", "name": "LogsServer OTLP Exporter Services Enabled", "value": true, "dataType": "boolean", "required": true}, {"key": "config.exporter.services.kind", "name": "LogsServer OTLP Exporter Services kind", "value": "otlp", "dataType": "string", "required": true}, {"key": "config.exporter.services.otlp.endpoint", "name": "LogsServer OTLP Exporter Services Endpoint", "dataType": "string", "required": true}, {"key": "config.exporter.services.otlp.type", "enum": ["http", "grpc"], "name": "LogsServer OTLP Exporter Services Endpoint Type", "dataType": "string", "required": true}, {"key": "secret.exporter.services.otlp.headers", "name": "LogsServer OTLP Exporter Services Headers", "dataType": "map", "required": false}], "allowMultipleInstances": false}}, "dataType": "map", "required": false, "configVersion": "1.3.0"}]}'),
            'PLATFORM',
            '["aws","azure","control-tower"]');
MERGE INTO V3_RESOURCES T
USING DUAL ON (T.RESOURCE_ID = 'LOGS_EXP_UA_ES' AND T.RESOURCE_LEVEL = 'PLATFORM' AND T.TYPE = 'logsExporterUserApps')
WHEN NOT MATCHED THEN
  INSERT (RESOURCE_ID, NAME, DESCRIPTION, TYPE, RESOURCE_METADATA, RESOURCE_LEVEL, HOST_CLOUD_TYPE)
  VALUES ('LOGS_EXP_UA_ES',
            'Observability LogsServer Exporter UserApps Resources',
            'Observability LogsServer Exporter UserApps Resources',
            'logsExporterUserApps',
            TO_CLOB('{"fields": [{"key": "LogsServer Exporter UserApps ElasticSearch", "name": "LogsServer Exporter UserApps ElasticSearch", "value": {"elasticSearch": {"name": "logsExporterUserAppsElasticSearch", "type": "logsServer", "label": "ElasticSearch", "fields": [{"key": "config.exporter.userApps.elasticSearch.logIndex", "name": "LogsServer ElasticSearch Exporter UserApps Log Index", "dataType": "string", "required": true}, {"key": "config.exporter.userApps.enabled", "name": "LogsServer ElasticSearch Exporter UserApps Enabled", "value": true, "dataType": "boolean", "required": true}, {"key": "config.exporter.userApps.kind", "name": "LogsServer ElasticSearch Exporter UserApps kind", "value": "elasticSearch", "dataType": "string", "required": true}, {"key": "config.exporter.userApps.elasticSearch.endpoint", "name": "LogsServer ElasticSearch Exporter UserApps Endpoint", "dataType": "string", "required": true}, {"key": "config.exporter.userApps.elasticSearch.username", "name": "LogsServer ElasticSearch Exporter UserApps Username", "dataType": "string", "required": false}, {"key": "secret.exporter.userApps.elasticSearch.password", "name": "LogsServer ElasticSearch Exporter UserApps Password", "dataType": "string", "required": false}, {"key": "secret.exporter.userApps.elasticSearch.headers", "name": "LogsServer ElasticSearch Exporter UserApps Headers", "dataType": "map", "required": false}], "allowMultipleInstances": false}}, "dataType": "map", "required": false, "configVersion": "1.3.0"}]}'),
            'PLATFORM',
            '["aws","azure","control-tower"]');
MERGE INTO V3_RESOURCES T
USING DUAL ON (T.RESOURCE_ID = 'LOGS_EXP_UA_KAFKA' AND T.RESOURCE_LEVEL = 'PLATFORM' AND T.TYPE = 'logsExporterUserApps')
WHEN NOT MATCHED THEN
  INSERT (RESOURCE_ID, NAME, DESCRIPTION, TYPE, RESOURCE_METADATA, RESOURCE_LEVEL, HOST_CLOUD_TYPE)
  VALUES ('LOGS_EXP_UA_KAFKA',
            'Observability LogsServer Exporter UserApps Resources',
            'Observability LogsServer Exporter UserApps Resources',
            'logsExporterUserApps',
            TO_CLOB('{"fields": [{"key": "LogsServer Exporter UserApps Kafka", "name": "LogsServer Exporter UserApps Kafka", "value": {"kafka": {"name": "logsExporterUserAppsKafka", "type": "logsServer", "label": "Kafka", "fields": [{"key": "config.exporter.userApps.enabled", "name": "LogsServer Kafka Exporter UserApps Enabled", "value": true, "dataType": "boolean", "required": true}, {"key": "config.exporter.userApps.kind", "name": "LogsServer Kafka Exporter UserApps kind", "value": "kafka", "dataType": "string", "required": true}, {"key": "config.exporter.userApps.kafka.brokers", "name": "LogsServer Kafka Exporter UserApps brokers", "dataType": "array", "required": true}, {"key": "config.exporter.userApps.kafka.topic", "name": "LogsServer Kafka Exporter UserApps Topic", "dataType": "string", "required": true}, {"key": "config.exporter.userApps.kafka.protocol_version", "name": "LogsServer Kafka Exporter UserApps Protocol Version", "dataType": "string", "required": true}, {"key": "config.exporter.userApps.kafka.username", "name": "LogsServer Kafka Exporter UserApps Protocol Version", "dataType": "string", "required": false}, {"key": "secret.exporter.userApps.kafka.password", "name": "LogsServer Kafka Exporter UserApps Password", "dataType": "string", "required": false}], "allowMultipleInstances": false}}, "dataType": "map", "required": false, "configVersion": "1.3.0"}]}'),
            'PLATFORM',
            '["aws","azure","control-tower"]');
MERGE INTO V3_RESOURCES T
USING DUAL ON (T.RESOURCE_ID = 'LOGS_EXP_UA_OTLP' AND T.RESOURCE_LEVEL = 'PLATFORM' AND T.TYPE = 'logsExporterUserApps')
WHEN NOT MATCHED THEN
  INSERT (RESOURCE_ID, NAME, DESCRIPTION, TYPE, RESOURCE_METADATA, RESOURCE_LEVEL, HOST_CLOUD_TYPE)
  VALUES ('LOGS_EXP_UA_OTLP',
            'Observability LogsServer Exporter UserApps Resources',
            'Observability LogsServer Exporter UserApps Resources',
            'logsExporterUserApps',
            TO_CLOB('{"fields": [{"key": "LogsServer Exporter UserApps OTLP", "name": "LogsServer Exporter UserApps OTLP", "value": {"otlp": {"name": "logsExporterUserAppsOtlpgrpc", "type": "logsServer", "label": "OTLP", "fields": [{"key": "config.exporter.userApps.enabled", "name": "LogsServer OTLP Exporter UserApps Enabled", "value": true, "dataType": "boolean", "required": true}, {"key": "config.exporter.userApps.kind", "name": "LogsServer OTLP Exporter UserApps kind", "value": "otlp", "dataType": "string", "required": true}, {"key": "config.exporter.userApps.otlp.endpoint", "name": "LogsServer OTLP Exporter UserApps Endpoint", "dataType": "string", "required": true}, {"key": "config.exporter.userApps.otlp.type", "enum": ["http", "grpc"], "name": "LogsServer OTLP Exporter UserApps Endpoint Type", "dataType": "string", "required": true}, {"key": "secret.exporter.userApps.otlp.headers", "name": "LogsServer OTLP Exporter UserApps Headers", "dataType": "map", "required": false}], "allowMultipleInstances": false}}, "dataType": "map", "required": false, "configVersion": "1.3.0"}]}'),
            'PLATFORM',
            '["aws","azure","control-tower"]');
MERGE INTO V3_RESOURCES T
USING DUAL ON (T.RESOURCE_ID = 'LOGS_PRX_AS_ES' AND T.RESOURCE_LEVEL = 'PLATFORM' AND T.TYPE = 'logsProxyAuditSafe')
WHEN NOT MATCHED THEN
  INSERT (RESOURCE_ID, NAME, DESCRIPTION, TYPE, RESOURCE_METADATA, RESOURCE_LEVEL, HOST_CLOUD_TYPE)
  VALUES ('LOGS_PRX_AS_ES',
            'Observability LogsServer Proxy AuditSafe Resources',
            'Observability LogsServer Proxy AuditSafe Resources',
            'logsProxyAuditSafe',
            TO_CLOB('{"fields": [{"key": "LogsServer Proxy AuditSafe ElasticSearch", "name": "LogsServer Proxy AuditSafe ElasticSearch", "value": {"elasticSearch": {"name": "logsProxyAuditSafeElasticSearch", "type": "logsServer", "label": "ElasticSearch", "fields": [{"key": "config.proxy.auditSafe.elasticSearch.logIndex", "name": "LogsServer ElasticSearch Proxy AuditSafe Log Index", "dataType": "string", "required": true}, {"key": "config.proxy.auditSafe.enabled", "name": "LogsServer ElasticSearch Proxy AuditSafe Enabled", "value": true, "dataType": "boolean", "required": true}, {"key": "config.proxy.auditSafe.kind", "name": "LogsServer ElasticSearch Proxy AuditSafe kind", "value": "elasticSearch", "dataType": "string", "required": true}, {"key": "config.proxy.auditSafe.elasticSearch.endpoint", "name": "LogsServer ElasticSearch Proxy AuditSafe Endpoint", "dataType": "string", "required": true}, {"key": "config.proxy.auditSafe.elasticSearch.username", "name": "LogsServer ElasticSearch Proxy AuditSafe Username", "dataType": "string", "required": false}, {"key": "secret.proxy.auditSafe.elasticSearch.password", "name": "LogsServer ElasticSearch Proxy AuditSafe Password", "dataType": "string", "required": false}, {"key": "secret.proxy.auditSafe.elasticSearch.headers", "name": "LogsServer ElasticSearch Proxy AuditSafe Headers", "dataType": "map", "required": false}], "allowMultipleInstances": false}}, "dataType": "map", "required": false, "configVersion": "1.3.0"}]}'),
            'PLATFORM',
            '["aws","azure","control-tower"]');
MERGE INTO V3_RESOURCES T
USING DUAL ON (T.RESOURCE_ID = 'LOGS_PRX_UA_ES' AND T.RESOURCE_LEVEL = 'PLATFORM' AND T.TYPE = 'logsProxyUserApps')
WHEN NOT MATCHED THEN
  INSERT (RESOURCE_ID, NAME, DESCRIPTION, TYPE, RESOURCE_METADATA, RESOURCE_LEVEL, HOST_CLOUD_TYPE)
  VALUES ('LOGS_PRX_UA_ES',
            'Observability LogsServer Proxy UserApps Resources',
            'Observability LogsServer Exporter Services Resources',
            'logsProxyUserApps',
            TO_CLOB('{"fields": [{"key": "LogsServer Proxy UserApps ElasticSearch", "name": "LogsServer Proxy UserApps", "value": {"elasticSearch": {"name": "logsProxyUserAppsElasticSearch", "type": "logsServer", "label": "ElasticSearch", "fields": [{"key": "config.proxy.userApps.elasticSearch.logIndex", "name": "LogsServer ElasticSearch Exporter Services Log Index", "dataType": "string", "required": true}, {"key": "config.proxy.userApps.enabled", "name": "LogsServer ElasticSearch Proxy UserApps Enabled", "value": true, "dataType": "boolean", "required": true}, {"key": "config.proxy.userApps.kind", "name": "LogsServer ElasticSearch Proxy UserApps kind", "value": "elasticSearch", "dataType": "string", "required": true}, {"key": "config.proxy.userApps.elasticSearch.endpoint", "name": "LogsServer ElasticSearch Proxy UserApps Endpoint", "dataType": "string", "required": true}, {"key": "config.proxy.userApps.elasticSearch.username", "name": "LogsServer ElasticSearch Proxy UserApps Username", "dataType": "string", "required": false}, {"key": "secret.proxy.userApps.elasticSearch.password", "name": "LogsServer ElasticSearch Proxy UserApps Password", "dataType": "string", "required": false}, {"key": "secret.proxy.userApps.elasticSearch.headers", "name": "LogsServer ElasticSearch Proxy UserApps Headers", "dataType": "map", "required": false}], "allowMultipleInstances": false}}, "dataType": "map", "required": false, "configVersion": "1.3.0"}]}'),
            'PLATFORM',
            '["aws","azure","control-tower"]');
MERGE INTO V3_RESOURCES T
USING DUAL ON (T.RESOURCE_ID = 'LOGS_PRX_UA_OS' AND T.RESOURCE_LEVEL = 'PLATFORM' AND T.TYPE = 'logsProxyUserApps')
WHEN NOT MATCHED THEN
  INSERT (RESOURCE_ID, NAME, DESCRIPTION, TYPE, RESOURCE_METADATA, RESOURCE_LEVEL, HOST_CLOUD_TYPE)
  VALUES ('LOGS_PRX_UA_OS',
            'Observability LogsServer Proxy UserApps Resources',
            'Observability LogsServer Exporter Services Resources',
            'logsProxyUserApps',
            TO_CLOB('{"fields": [{"key": "LogsServer Proxy UserApps OpenSearch", "name": "LogsServer Proxy UserApps", "value": {"openSearch": {"name": "logsProxyUserAppsOpenSearch", "type": "logsServer", "label": "OpenSearch", "fields": [{"key": "config.proxy.userApps.openSearch.logIndex", "name": "LogsServer OpenSearch Exporter Services Log Index", "dataType": "string", "required": true}, {"key": "config.proxy.userApps.enabled", "name": "LogsServer OpenSearch Proxy UserApps Enabled", "value": true, "dataType": "boolean", "required": true}, {"key": "config.proxy.userApps.kind", "name": "LogsServer OpenSearch Proxy UserApps kind", "value": "openSearch", "dataType": "string", "required": true}, {"key": "config.proxy.userApps.openSearch.endpoint", "name": "LogsServer OpenSearch Proxy UserApps Endpoint", "dataType": "string", "required": true}, {"key": "config.proxy.userApps.openSearch.username", "name": "LogsServer OpenSearch Proxy UserApps Username", "dataType": "string", "required": false}, {"key": "secret.proxy.userApps.openSearch.password", "name": "LogsServer OpenSearch Proxy UserApps Password", "dataType": "string", "required": false}, {"key": "secret.proxy.userApps.openSearch.headers", "name": "LogsServer OpenSearch Proxy UserApps Headers", "dataType": "map", "required": false}], "allowMultipleInstances": false}}, "dataType": "map", "required": false, "configVersion": "1.3.0"}]}'),
            'PLATFORM',
            '["aws","azure","control-tower"]');
MERGE INTO V3_RESOURCES T
USING DUAL ON (T.RESOURCE_ID = 'METRICS_EXP_KAFKA' AND T.RESOURCE_LEVEL = 'PLATFORM' AND T.TYPE = 'metricsExporter')
WHEN NOT MATCHED THEN
  INSERT (RESOURCE_ID, NAME, DESCRIPTION, TYPE, RESOURCE_METADATA, RESOURCE_LEVEL, HOST_CLOUD_TYPE)
  VALUES ('METRICS_EXP_KAFKA',
            'Observability MetricsServer Exporter Resources',
            'Observability MetricsServer Exporter Resources',
            'metricsExporter',
            TO_CLOB('{"fields": [{"key": "MetricsServer Exporter Kafka", "name": "MetricsServer Exporter Kafka", "value": {"kafka": {"name": "metricsExporterKafka", "type": "metricsServer", "label": "Kafka", "fields": [{"key": "config.exporter.enabled", "name": "MetricsServer Kafka Exporter Enabled", "value": true, "enables": "metricsExporterConfiguration", "dataType": "boolean", "required": true}, {"key": "config.exporter.kind", "name": "MetricsServer Kafka Exporter kind", "value": "kafka", "dataType": "string", "required": true}, {"key": "config.exporter.kafka.brokers", "name": "MetricsServer Kafka Exporter brokers", "dataType": "array", "required": true}, {"key": "config.exporter.kafka.topic", "name": "MetricsServer Kafka Exporter Topic", "dataType": "string", "required": true}, {"key": "config.exporter.kafka.protocol_version", "name": "MetricsServer Kafka Exporter Protocol Version", "dataType": "string", "required": true}, {"key": "config.exporter.kafka.username", "name": "MetricsServer Kafka Exporter Protocol Version", "dataType": "string", "required": false}, {"key": "secret.exporter.kafka.password", "name": "MetricsServer Kafka Exporter Password", "dataType": "string", "required": false}], "allowMultipleInstances": false}}, "dataType": "map", "required": false, "configVersion": "1.3.0"}]}'),
            'PLATFORM',
            '["aws","azure","control-tower"]');
MERGE INTO V3_RESOURCES T
USING DUAL ON (T.RESOURCE_ID = 'METRICS_EXP_OTLP' AND T.RESOURCE_LEVEL = 'PLATFORM' AND T.TYPE = 'metricsExporter')
WHEN NOT MATCHED THEN
  INSERT (RESOURCE_ID, NAME, DESCRIPTION, TYPE, RESOURCE_METADATA, RESOURCE_LEVEL, HOST_CLOUD_TYPE)
  VALUES ('METRICS_EXP_OTLP',
            'Observability MetricsServer Exporter Resources',
            'Observability MetricsServer Exporter Resources',
            'metricsExporter',
            TO_CLOB('{"fields": [{"key": "MetricsServer Exporter OTLP", "name": "MetricsServer Exporter OTLP", "value": {"otlp": {"name": "metricsExporterOTLPGRPC", "type": "metricsServer", "label": "OTLP", "fields": [{"key": "config.exporter.enabled", "name": "MetricsServer OTLP Exporter Enabled", "value": true, "dataType": "boolean", "required": true}, {"key": "config.exporter.kind", "name": "MetricsServer OTLP Exporter kind", "value": "otlp", "dataType": "string", "required": true}, {"key": "config.exporter.otlp.endpoint", "name": "MetricsServer OTLP Exporter Endpoint", "dataType": "string", "required": true}, {"key": "config.exporter.otlp.type", "enum": ["http", "grpc"], "name": "MetricsServer OTLP Exporter Endpoint Type", "dataType": "string", "required": true}, {"key": "secret.exporter.otlp.headers", "name": "MetricsServer OTLP Exporter Headers", "dataType": "map", "required": false}], "allowMultipleInstances": false}}, "dataType": "map", "required": false, "configVersion": "1.3.0"}]}'),
            'PLATFORM',
            '["aws","azure","control-tower"]');
MERGE INTO V3_RESOURCES T
USING DUAL ON (T.RESOURCE_ID = 'METRICS_EXP_PROM' AND T.RESOURCE_LEVEL = 'PLATFORM' AND T.TYPE = 'metricsExporter')
WHEN NOT MATCHED THEN
  INSERT (RESOURCE_ID, NAME, DESCRIPTION, TYPE, RESOURCE_METADATA, RESOURCE_LEVEL, HOST_CLOUD_TYPE)
  VALUES ('METRICS_EXP_PROM',
            'Observability MetricsServer Exporter Resources',
            'Observability MetricsServer Exporter Resources',
            'metricsExporter',
            TO_CLOB('{"fields": [{"key": "MetricsServer Exporter Prometheus", "name": "MetricsServer Exporter Prometheus", "value": {"prometheus": {"name": "metricsExporterPrometheus", "type": "metricsServer", "label": "Prometheus", "fields": [{"key": "config.exporter.enabled", "name": "MetricsServer Exporter Enabled", "value": true, "dataType": "boolean", "required": true}, {"key": "config.exporter.kind", "name": "MetricsServer Prometheus Exporter kind", "value": "prometheus", "dataType": "string", "required": true}, {"key": "config.exporter.readonly", "name": "MetricsServer Exporter Read Only", "value": false, "dataType": "boolean", "required": false}], "allowMultipleInstances": false}}, "dataType": "map", "required": false, "configVersion": "1.5.0"}]}'),
            'PLATFORM',
            '["aws","azure","control-tower"]');
MERGE INTO V3_RESOURCES T
USING DUAL ON (T.RESOURCE_ID = 'METRICS_PRX_PROM' AND T.RESOURCE_LEVEL = 'PLATFORM' AND T.TYPE = 'metricsProxy')
WHEN NOT MATCHED THEN
  INSERT (RESOURCE_ID, NAME, DESCRIPTION, TYPE, RESOURCE_METADATA, RESOURCE_LEVEL, HOST_CLOUD_TYPE)
  VALUES ('METRICS_PRX_PROM',
            'Observability MetricsServer Proxy Resources',
            'Observability MetricsServer Proxy Resources',
            'metricsProxy',
            TO_CLOB('{"fields": [{"key": "MetricsServer Proxy Prometheus", "name": "MetricsServer Proxy Prometheus", "value": {"prometheus": {"name": "metricsProxyPrometheus", "type": "metricsServer", "label": "Prometheus", "fields": [{"key": "config.proxy.kind", "name": "MetricsServer Proxy kind", "value": "prometheus", "dataType": "string", "required": true}, {"key": "config.proxy.enabled", "name": "MetricsServer Proxy Enabled", "value": true, "dataType": "boolean", "required": true}, {"key": "config.proxy.prometheus.endpoint", "name": "MetricsServer Proxy Endpoint", "dataType": "string", "required": true}, {"key": "config.proxy.prometheus.username", "name": "MetricsServer Proxy Username", "dataType": "string", "required": false}, {"key": "secret.proxy.prometheus.password", "name": "MetricsServer Proxy Password", "dataType": "string", "required": false}, {"key": "secret.proxy.prometheus.headers", "name": "MetricsServer Proxy Headers", "dataType": "map", "required": false}, {"key": "config.proxy.readonly", "name": "MetricsServer Proxy Read Only", "value": false, "dataType": "boolean", "required": false}], "allowMultipleInstances": false}}, "dataType": "map", "required": false, "configVersion": "1.5.0"}]}'),
            'PLATFORM',
            '["aws","azure","control-tower"]');
MERGE INTO V3_RESOURCES T
USING DUAL ON (T.RESOURCE_ID = 'MFTSERVER' AND T.RESOURCE_LEVEL = 'PLATFORM' AND T.TYPE = 'Control Tower')
WHEN NOT MATCHED THEN
  INSERT (RESOURCE_ID, NAME, DESCRIPTION, TYPE, RESOURCE_METADATA, RESOURCE_LEVEL, HOST_CLOUD_TYPE)
  VALUES ('MFTSERVER',
            'MFT Server',
            'MFT Server',
            'Control Tower',
            TO_CLOB('{"fields": [{"key": "name", "name": "Name", "dataType": "string", "required": true}, {"key": "url", "name": "URL", "dataType": "string", "required": true}, {"key": "username", "name": "Username", "dataType": "string", "required": true}, {"key": "password", "name": "Password", "dataType": "string", "required": true, "fieldType": "password"}, {"key": "insecureTls", "name": "Skip TLS Verification", "dataType": "boolean", "required": false}, {"key": "description", "name": "Description", "dataType": "string", "required": false}, {"key": "role", "name": "Role", "dataType": "string", "required": false}, {"key": "hostName", "name": "Host Name", "dataType": "string", "required": false}, {"key": "apiVersion", "name": "REST API Version", "dataType": "string", "required": false}, {"key": "systemName", "name": "System Name", "dataType": "string", "required": false}]}'),
            'PLATFORM',
            '["control-tower"]');
MERGE INTO V3_RESOURCES T
USING DUAL ON (T.RESOURCE_ID = 'MSGSERVER' AND T.RESOURCE_LEVEL = 'PLATFORM' AND T.TYPE = 'Control Tower')
WHEN NOT MATCHED THEN
  INSERT (RESOURCE_ID, NAME, DESCRIPTION, TYPE, RESOURCE_METADATA, RESOURCE_LEVEL, HOST_CLOUD_TYPE)
  VALUES ('MSGSERVER',
            'Messaging',
            'Messaging Server Group',
            'Control Tower',
            JSON_OBJECT(),
            'PLATFORM',
            '["control-tower"]');
MERGE INTO V3_RESOURCES T
USING DUAL ON (T.RESOURCE_ID = 'NAMESPACE' AND T.RESOURCE_LEVEL = 'PLATFORM' AND T.TYPE = 'Namespace')
WHEN NOT MATCHED THEN
  INSERT (RESOURCE_ID, NAME, DESCRIPTION, TYPE, RESOURCE_METADATA, RESOURCE_LEVEL, HOST_CLOUD_TYPE)
  VALUES ('NAMESPACE',
            'Kubernetes Namespace',
            'Kubernetes Namespace on a Data Plane',
            'Namespace',
            TO_CLOB('{"fields": [{"key": "namespaceName", "name": "Namespace Name", "dataType": "string", "required": true}, {"key": "isPrimary", "name": "Is Primary", "dataType": "boolean", "required": true}, {"key": "isDiscovered", "name": "Is Discovered", "dataType": "boolean", "required": false}]}'),
            'PLATFORM',
            '["k8s","control-tower"]');
MERGE INTO V3_RESOURCES T
USING DUAL ON (T.RESOURCE_ID = 'O11Y' AND T.RESOURCE_LEVEL = 'PLATFORM' AND T.TYPE = 'Observability')
WHEN NOT MATCHED THEN
  INSERT (RESOURCE_ID, NAME, DESCRIPTION, TYPE, RESOURCE_METADATA, RESOURCE_LEVEL, HOST_CLOUD_TYPE)
  VALUES ('O11Y',
            'Observability Resources',
            'Observability Resources Name',
            'Observability',
            TO_CLOB('{"fields": [{"key": "logsServers", "name": "O11Y logsServers", "value": {"servers": [{"kind": "elasticSearch", "name": "ES-Log-Server", "type": "logsServer", "label": "Elastic Search/OpenSearch", "fields": [{"key": "kind", "name": "logsServer kind", "value": "elasticSearch", "dataType": "string", "required": true}, {"key": "config.proxy.userapp.enabled", "name": "LogsServer Exporter User App Enabled", "value": false, "enables": "logsProxyUserAppConfiguration", "dataType": "boolean", "required": true}, {"key": "config.exporter.userapp.enabled", "name": "LogsServer Exporter User App Enabled", "value": true, "enables": "logsExporterUserAppConfiguration", "dataType": "boolean", "required": true}, {"key": "config.exporter.services.enabled", "name": "LogsServer Exporter Services Enabled", "value": true, "enables": "logsExporterUserAppConfiguration", "dataType": "boolean", "required": true}, {"key": "config.userapp.logindex", "name": "User App Log Index", "dataType": "string", "required": true}, {"key": "config.services.logindex", "name": "Services Log Index", "dataType": "string", "required": true}, {"key": "config.proxy.userapp.logindex.endpoint", "name": "Proxy User App Log Index Endpoint", "dataType": "string", "required": true, "enabledBy": "logsProxyUserAppConfiguration"}, {"key": "config.proxy.userapp.logindex.username", "name": "config.Proxy User App Log Index Username", "dataType": "string", "required": false, "enabledBy": "logsProxyUserAppConfiguration"}, {"key": "config.exporter.userapp.logindex.endpoint", "name": "Exporter User App LogINdex Endpoint", "dataType": "string", "required": true, "enabledBy": "logsExporterUserAppConfiguration"}, {"key": "config.exporter.userapp.logindex.username", "name": "Exporter User App Log Index Username", "dataType": "string", "required": false, "enabledBy": "logsExporterUserAppConfiguration"}, {"key": "config.exporter.services.logindex.username", "name": "Exporter Services Log Index Username", "dataType": "string", "required": false, "enabledBy": "logsExporterServicesConfiguration"}, {"key": "config.exporter.services.logindex.endpoint", "name": "Exporter Services Log Index Endpoint", "dataType": "string", "required": true, "enabledBy": "logsExporterServicesConfiguration"}, {"key": "secret.proxy.userapp.logindex.password", "name": "User App Proxy Password", "dataType": "string", "required": false, "enabledBy": "logsProxyUserAppConfiguration"}, {"key": "secret.exporter.userapp.logindex.password", "name": "Exporter User App Log Index Password", "dataType": "string", "required": false, "enabledBy": "logsExporterUserAppConfiguration"}, {"key": "secret.exporter.services.logindex.password", "name": "Services Exporter Password", "dataType": "string", "required": false, "enabledBy": "logsExporterServicesConfiguration"}, {"key": "secret.exporter.services.headers", "name": "Exporter Services Custom Headers", "dataType": "map", "required": false, "enabledBy": "logsExporterServicesConfiguration"}, {"key": "secret.export') ||
        TO_CLOB('er.userapp.headers", "name": "Exporter User App Custom Headers", "dataType": "map", "required": false, "enabledBy": "logsExporterUserAppConfiguration"}, {"key": "secret.proxy.userapp.headers", "name": "Proxy User App Custom Headers", "dataType": "map", "required": false, "enabledBy": "logsProxyUserAppConfiguration"}]}]}, "dataType": "map", "required": false, "enableFlags": {"logsProxyUserAppConfiguration": true, "logsExporterUserAppConfiguration": true, "logsExporterServicesConfiguration": true}}, {"key": "tracesServers", "name": "O11Y tracesServers", "value": {"servers": [{"kind": "jaeger", "name": "Jaeger-Traces-Server", "type": "tracesServer", "label": "Jaeger", "fields": [{"key": "kind", "name": "tracesServer kind", "value": "jaeger", "dataType": "string", "required": true}, {"key": "enabled", "name": "TracesServer enabled", "value": true, "enables": "tracesServerConfiguration", "dataType": "boolean", "required": true}, {"key": "config.es.endpoint", "name": "Jaeger Endpoint", "dataType": "string", "required": true, "enabledBy": "tracesServerConfiguration"}, {"key": "config.es.username", "name": "Jaeger Username", "dataType": "string", "required": false, "enabledBy": "tracesServerConfiguration"}, {"key": "secret.es.password", "name": "Jaeger Password", "dataType": "string", "required": false, "enabledBy": "tracesServerConfiguration"}, {"key": "secret.es.headers", "name": "Traces Custom Headers", "dataType": "map", "required": false, "enabledBy": "tracesServerConfiguration"}]}]}, "dataType": "map", "required": false, "enableFlags": {"tracesServerConfiguration": true}}, {"key": "metricsServers", "name": "O11Y metricsServers", "value": {"servers": [{"kind": "prometheus", "name": "Prometheus-Metrics-Server", "type": "metricsServer", "label": "Prometheus/VictoriaMetrics", "fields": [{"key": "kind", "name": "metricsServer kind", "value": "prometheus", "dataType": "string", "required": true}, {"key": "config.proxy.enabled", "name": "MetricsServer Proxy Enabled", "value": true, "enables": "metricsProxyConfiguration", "dataType": "boolean", "required": true}, {"key": "config.proxy.endpoint", "name": "Proxy Endpoint", "dataType": "string", "required": true, "enabledBy": "metricsProxyConfiguration"}, {"key": "config.proxy.username", "name": "Proxy Username", "dataType": "string", "required": false, "enabledBy": "metricsProxyConfiguration"}, {"key": "secret.proxy.password", "name": "Proxy Password", "dataType": "string", "required": false, "enabledBy": "metricsProxyConfiguration"}, {"key": "secret.proxy.headers", "name": "Metrics Proxy Custom Headers", "dataType": "map", "required": false, "enabledBy": "metricsProxyConfiguration"}]}]}, "dataType": "map", "required": false, "enableFlags": {"metricsProxyConfiguration": true}}]}'),
            'PLATFORM',
            '["aws","azure"]');
MERGE INTO V3_RESOURCES T
USING DUAL ON (T.RESOURCE_ID = 'O11YV3' AND T.RESOURCE_LEVEL = 'PLATFORM' AND T.TYPE = 'Observability')
WHEN NOT MATCHED THEN
  INSERT (RESOURCE_ID, NAME, DESCRIPTION, TYPE, RESOURCE_METADATA, RESOURCE_LEVEL, HOST_CLOUD_TYPE)
  VALUES ('O11YV3',
            'Observability Resources V3',
            'Observability Resources V3 Name',
            'Observability',
            TO_CLOB('{"fields": [{"key": "O11YV3 Resources", "name": "O11YV3 Resources", "value": {"proxies": {"tracesServer": {"kind": "", "scope": "", "enabled": false, "instanceId": ""}, "metricsServer": {"kind": "", "scope": "", "enabled": false, "instanceId": ""}, "logsServerUserApps": {"kind": "", "scope": "", "enabled": false, "instanceId": ""}, "logsServerAuditSafe": {"kind": "", "scope": "", "enabled": false, "instanceId": ""}}, "exporters": {"tracesServer": {"kind": "", "scope": "", "enabled": false, "instanceId": ""}, "metricsServer": {"kind": "", "scope": "", "enabled": false, "instanceId": ""}, "logsServerServices": {"kind": "", "scope": "", "enabled": false, "instanceId": ""}, "logsServerUserApps": {"kind": "", "scope": "", "enabled": false, "instanceId": ""}, "logsServerAuditSafe": {"kind": "", "scope": "", "enabled": false, "instanceId": ""}, "tracesServerSecondary": {"kind": "", "scope": "", "enabled": false, "instanceId": ""}, "metricsServerSecondary": {"kind": "", "scope": "", "enabled": false, "instanceId": ""}, "logsServerServicesSecondary": {"kind": "", "scope": "", "enabled": false, "instanceId": ""}, "logsServerUserAppsSecondary": {"kind": "", "scope": "", "enabled": false, "instanceId": ""}}}}]}'),
            'PLATFORM',
            '["aws","azure","control-tower"]');
MERGE INTO V3_RESOURCES T
USING DUAL ON (T.RESOURCE_ID = 'REDISCONFIG' AND T.RESOURCE_LEVEL = 'PLATFORM' AND T.TYPE = 'Redis Resource')
WHEN NOT MATCHED THEN
  INSERT (RESOURCE_ID, NAME, DESCRIPTION, TYPE, RESOURCE_METADATA, RESOURCE_LEVEL, HOST_CLOUD_TYPE)
  VALUES ('REDISCONFIG',
            'Redis Resource',
            'Redis Resource',
            'Redis Resource',
            TO_CLOB('{"fields": [{"key": "redisHost", "name": "Redis Host", "order": 1, "regex": "", "dataType": "string", "required": true, "fieldType": "text", "maxLength": "255"}, {"key": "redisPort", "name": "Redis Port", "order": 2, "regex": "", "default": "6379", "dataType": "string", "required": true, "fieldType": "text", "maxLength": "255"}, {"key": "secretRedisPassword", "name": "Redis Password", "order": 3, "regex": "", "dataType": "string", "required": true, "fieldType": "password", "maxLength": "255"}, {"key": "redisDb", "name": "Redis Database", "order": 4, "regex": "", "default": "0", "dataType": "string", "required": false, "fieldType": "text", "maxLength": "255"}, {"key": "redisTls", "enum": ["false", "true"], "name": "Redis TLS", "order": 5, "default": "false", "dataType": "string", "required": false, "fieldType": "dropdown"}]}'),
            'PLATFORM',
            '["aws","azure"]');
MERGE INTO V3_RESOURCES T
USING DUAL ON (T.RESOURCE_ID = 'SEARCHCONFIG' AND T.RESOURCE_LEVEL = 'PLATFORM' AND T.TYPE = 'Search Resource')
WHEN NOT MATCHED THEN
  INSERT (RESOURCE_ID, NAME, DESCRIPTION, TYPE, RESOURCE_METADATA, RESOURCE_LEVEL, HOST_CLOUD_TYPE)
  VALUES ('SEARCHCONFIG',
            'Search Resource',
            'Search Resource',
            'Search Resource',
            TO_CLOB('{"fields": [{"key": "engine", "enum": ["Elasticsearch", "OpenSearch"], "name": "Search Engine", "dataType": "string", "required": true, "fieldType": "dropdown", "OpenSearch": [{"key": "endpoint", "name": "Endpoint", "order": 1, "regex": "", "dataType": "string", "required": true, "fieldType": "text", "maxLength": "255"}, {"key": "port", "name": "Port", "order": 2, "regex": "", "default": "9200", "dataType": "string", "required": true, "fieldType": "text", "maxLength": "255"}, {"key": "scheme", "enum": ["http", "https"], "name": "Scheme", "order": 3, "default": "https", "dataType": "string", "required": true, "fieldType": "dropdown"}, {"key": "apiKeySecretName", "name": "API Key Secret Name", "order": 4, "regex": "", "dataType": "string", "required": true, "fieldType": "text", "maxLength": "255"}, {"key": "apiKeySecretKey", "name": "API Key Secret Key", "order": 5, "regex": "", "dataType": "string", "required": true, "fieldType": "text", "maxLength": "255"}, {"key": "sslEnabled", "enum": ["false", "true"], "name": "SSL Enabled", "order": 6, "default": "false", "dataType": "string", "required": false, "fieldType": "dropdown"}, {"key": "sslCertSecretName", "name": "SSL Certificate Secret Name", "order": 7, "regex": "", "dataType": "string", "required": false, "fieldType": "text", "maxLength": "255"}, {"key": "sslCACertSecretKey", "name": "SSL CA Certificate Secret Key", "order": 8, "regex": "", "dataType": "string", "required": false, "fieldType": "text", "maxLength": "255"}, {"key": "sslClientPrivateKeySecretKey", "name": "SSL Client Private Key Secret Key", "order": 9, "regex": "", "dataType": "string", "required": false, "fieldType": "text", "maxLength": "255"}, {"key": "sslClientCertSecretKey", "name": "SSL Client Certificate Secret Key", "order": 10, "regex": "", "dataType": "string", "required": false, "fieldType": "text", "maxLength": "255"}, {"key": "sslRejectUnauthorized", "enum": ["false", "true"], "name": "SSL Reject Unauthorized", "order": 11, "default": "false", "dataType": "string", "required": false, "fieldType": "dropdown"}, {"key": "index", "name": "Index", "order": 12, "regex": "", "dataType": "string", "required": true, "fieldType": "text", "maxLength": "255"}], "Elasticsearch": [{"key": "endpoint", "name": "Endpoint", "order": 1, "regex": "", "dataType": "string", "required": true, "fieldType": "text", "maxLength": "255"}, {"key": "port", "name": "Port", "order": 2, "regex": "", "default": "9200", "dataType": "string", "required": true, "fieldType": "text", "maxLength": "255"}, {"key": "scheme", "enum": ["http", "https"], "name": "Scheme", "order": 3, "default": "https", "dataType": "string", "required": true, "fieldType": "dropdown"}, {"key": "apiKeySecretName", "name": "API Key Secret Name", "order": 4, "regex": "", "dataType": "string", "required": true, "fieldType": "text", "maxLength": "255"}, {"key": "apiKeySecretKey", "name": "API Key Secret Key", "order": 5, "regex": "", "dataType": "string", "required": true, "fieldType"') ||
        TO_CLOB(': "text", "maxLength": "255"}, {"key": "sslEnabled", "enum": ["false", "true"], "name": "SSL Enabled", "order": 6, "default": "false", "dataType": "string", "required": false, "fieldType": "dropdown"}, {"key": "sslCertSecretName", "name": "SSL Certificate Secret Name", "order": 7, "regex": "", "dataType": "string", "required": false, "fieldType": "text", "maxLength": "255"}, {"key": "sslCACertSecretKey", "name": "SSL CA Certificate Secret Key", "order": 8, "regex": "", "dataType": "string", "required": false, "fieldType": "text", "maxLength": "255"}, {"key": "sslClientPrivateKeySecretKey", "name": "SSL Client Private Key Secret Key", "order": 9, "regex": "", "dataType": "string", "required": false, "fieldType": "text", "maxLength": "255"}, {"key": "sslClientCertSecretKey", "name": "SSL Client Certificate Secret Key", "order": 10, "regex": "", "dataType": "string", "required": false, "fieldType": "text", "maxLength": "255"}, {"key": "sslRejectUnauthorized", "enum": ["false", "true"], "name": "SSL Reject Unauthorized", "order": 11, "default": "false", "dataType": "string", "required": false, "fieldType": "dropdown"}, {"key": "index", "name": "Index", "order": 12, "regex": "", "dataType": "string", "required": true, "fieldType": "text", "maxLength": "255"}]}]}'),
            'PLATFORM',
            '["aws","azure"]');
MERGE INTO V3_RESOURCES T
USING DUAL ON (T.RESOURCE_ID = 'SERVICEACCOUNT' AND T.RESOURCE_LEVEL = 'INFRA' AND T.TYPE = 'Service Account')
WHEN NOT MATCHED THEN
  INSERT (RESOURCE_ID, NAME, DESCRIPTION, TYPE, RESOURCE_METADATA, RESOURCE_LEVEL, HOST_CLOUD_TYPE)
  VALUES ('SERVICEACCOUNT',
            'Infra Service Account',
            'Infra Service Account',
            'Service Account',
            TO_CLOB('{"fields": [{"key": "serviceAccountName", "name": "Service Account", "dataType": "string", "required": true}, {"key": "namespace", "name": "Namespace", "dataType": "string", "required": true}]}'),
            'INFRA',
            '["aws","azure"]');
MERGE INTO V3_RESOURCES T
USING DUAL ON (T.RESOURCE_ID = 'SERVICEACCOUNT' AND T.RESOURCE_LEVEL = 'PLATFORM' AND T.TYPE = 'Service Account')
WHEN NOT MATCHED THEN
  INSERT (RESOURCE_ID, NAME, DESCRIPTION, TYPE, RESOURCE_METADATA, RESOURCE_LEVEL, HOST_CLOUD_TYPE)
  VALUES ('SERVICEACCOUNT',
            'Platform Service Account',
            'Platform Service Account',
            'Service Account',
            TO_CLOB('{"fields": [{"key": "serviceAccountName", "name": "Service Account", "dataType": "string", "required": true}, {"key": "namespace", "name": "Namespace", "dataType": "string", "required": true}]}'),
            'PLATFORM',
            '["aws","azure"]');
MERGE INTO V3_RESOURCES T
USING DUAL ON (T.RESOURCE_ID = 'STORAGE' AND T.RESOURCE_LEVEL = 'INFRA' AND T.TYPE = 'Storage Class')
WHEN NOT MATCHED THEN
  INSERT (RESOURCE_ID, NAME, DESCRIPTION, TYPE, RESOURCE_METADATA, RESOURCE_LEVEL, HOST_CLOUD_TYPE)
  VALUES ('STORAGE',
            'Storage',
            'Storage Class Name',
            'Storage Class',
            TO_CLOB('{"fields": [{"key": "storageClassName", "name": "Storage Class Name", "dataType": "string", "required": true}]}'),
            'INFRA',
            '["aws","azure"]');
MERGE INTO V3_RESOURCES T
USING DUAL ON (T.RESOURCE_ID = 'STORAGE' AND T.RESOURCE_LEVEL = 'PLATFORM' AND T.TYPE = 'Storage Class')
WHEN NOT MATCHED THEN
  INSERT (RESOURCE_ID, NAME, DESCRIPTION, TYPE, RESOURCE_METADATA, RESOURCE_LEVEL, HOST_CLOUD_TYPE)
  VALUES ('STORAGE',
            'Storage',
            'Storage Class Name',
            'Storage Class',
            TO_CLOB('{"fields": [{"key": "storageClassName", "name": "Storage Class Name", "dataType": "string", "required": true}]}'),
            'PLATFORM',
            '["aws","azure"]');
MERGE INTO V3_RESOURCES T
USING DUAL ON (T.RESOURCE_ID = 'TRACES_EXP_ES' AND T.RESOURCE_LEVEL = 'PLATFORM' AND T.TYPE = 'tracesExporter')
WHEN NOT MATCHED THEN
  INSERT (RESOURCE_ID, NAME, DESCRIPTION, TYPE, RESOURCE_METADATA, RESOURCE_LEVEL, HOST_CLOUD_TYPE)
  VALUES ('TRACES_EXP_ES',
            'Observability TracesServer Exporter Resources',
            'Observability TracesServer Exporter Resources',
            'tracesExporter',
            TO_CLOB('{"fields": [{"key": "TracesServer Exporter ElasticSearch", "name": "TracesServer Exporter ElasticSearch", "value": {"elasticSearch": {"name": "tracesExporterElasticSearch", "type": "tracesServer", "label": "ElasticSearch", "fields": [{"key": "config.exporter.kind", "name": "TracesServer kind", "value": "elasticSearch", "dataType": "string", "required": true}, {"key": "config.exporter.enabled", "name": "TracesServer enabled", "value": true, "dataType": "boolean", "required": true}, {"key": "config.exporter.elasticSearch.endpoint", "name": "TracesServer Endpoint", "dataType": "string", "required": true}, {"key": "config.exporter.elasticSearch.username", "name": "TracesServer Username", "dataType": "string", "required": false}, {"key": "secret.exporter.elasticSearch.password", "name": "TracesServer Password", "dataType": "string", "required": false}, {"key": "secret.exporter.elasticSearch.headers", "name": "TracesServer Headers", "dataType": "map", "required": false}], "allowMultipleInstances": false}}, "dataType": "map", "required": false, "configVersion": "1.3.0"}]}'),
            'PLATFORM',
            '["aws","azure","control-tower"]');
MERGE INTO V3_RESOURCES T
USING DUAL ON (T.RESOURCE_ID = 'TRACES_EXP_KAFKA' AND T.RESOURCE_LEVEL = 'PLATFORM' AND T.TYPE = 'tracesExporter')
WHEN NOT MATCHED THEN
  INSERT (RESOURCE_ID, NAME, DESCRIPTION, TYPE, RESOURCE_METADATA, RESOURCE_LEVEL, HOST_CLOUD_TYPE)
  VALUES ('TRACES_EXP_KAFKA',
            'Observability TracesServer Exporter Resources',
            'Observability TracesServer Exporter Resources',
            'tracesExporter',
            TO_CLOB('{"fields": [{"key": "TracesServer Exporter Kafka", "name": "TracesServer Exporter Kafka", "value": {"kafka": {"name": "tracesExporterKafka", "type": "tracesServer", "label": "Kafka", "fields": [{"key": "config.exporter.enabled", "name": "Kafka Exporter Enabled", "value": true, "dataType": "boolean", "required": true}, {"key": "config.exporter.kind", "name": "TracesServer Kafka Exporter kind", "value": "kafka", "dataType": "string", "required": true}, {"key": "config.exporter.kafka.brokers", "name": "TracesServer Kafka Exporter brokers", "dataType": "array", "required": true}, {"key": "config.exporter.kafka.topic", "name": "TracesServer Kafka Exporter Topic", "dataType": "string", "required": true}, {"key": "config.exporter.kafka.protocol_version", "name": "TracesServer Kafka Exporter Protocol Version", "dataType": "string", "required": true}, {"key": "config.exporter.kafka.username", "name": "TracesServer Kafka Exporter Protocol Version", "dataType": "string", "required": false}, {"key": "secret.exporter.kafka.password", "name": "TracesServer Kafka Exporter Password", "dataType": "string", "required": false}], "allowMultipleInstances": false}}, "dataType": "map", "required": false, "configVersion": "1.3.0"}]}'),
            'PLATFORM',
            '["aws","azure","control-tower"]');
MERGE INTO V3_RESOURCES T
USING DUAL ON (T.RESOURCE_ID = 'TRACES_EXP_LS' AND T.RESOURCE_LEVEL = 'PLATFORM' AND T.TYPE = 'tracesExporter')
WHEN NOT MATCHED THEN
  INSERT (RESOURCE_ID, NAME, DESCRIPTION, TYPE, RESOURCE_METADATA, RESOURCE_LEVEL, HOST_CLOUD_TYPE)
  VALUES ('TRACES_EXP_LS',
            'Observability TracesServer Exporter Resources',
            'Observability TracesServer Exporter Resources',
            'tracesExporter',
            TO_CLOB('{"fields": [{"key": "TracesServer Exporter Resource", "name": "TracesServer Exporter Resource", "value": {"localStore": {"name": "tracesExporterLocalStore", "type": "tracesServer", "label": "LocalStore", "fields": [{"key": "config.exporter.kind", "name": "TracesServer kind", "value": "localStore", "dataType": "string", "required": true}, {"key": "config.exporter.enabled", "name": "TracesServer enabled", "value": true, "dataType": "boolean", "required": true}, {"key": "config.exporter.readonly", "name": "TracesServer Exporter Read Only", "value": false, "dataType": "boolean", "required": false}], "allowMultipleInstances": false}}, "dataType": "map", "required": false, "configVersion": "1.5.0"}]}'),
            'PLATFORM',
            '["k8s"]');
MERGE INTO V3_RESOURCES T
USING DUAL ON (T.RESOURCE_ID = 'TRACES_EXP_OTLP' AND T.RESOURCE_LEVEL = 'PLATFORM' AND T.TYPE = 'tracesExporter')
WHEN NOT MATCHED THEN
  INSERT (RESOURCE_ID, NAME, DESCRIPTION, TYPE, RESOURCE_METADATA, RESOURCE_LEVEL, HOST_CLOUD_TYPE)
  VALUES ('TRACES_EXP_OTLP',
            'Observability TracesServer Exporter Resources',
            'Observability TracesServer Exporter Resources',
            'tracesExporter',
            TO_CLOB('{"fields": [{"key": "TracesServer Exporter OTLP", "name": "TracesServer Exporter OTLP", "value": {"otlp": {"name": "tracesExporterOTLPGRPC", "type": "tracesServer", "label": "OTLP", "fields": [{"key": "config.exporter.enabled", "name": "TracesServer OTLP Exporter Enabled", "value": true, "dataType": "boolean", "required": true}, {"key": "config.exporter.kind", "name": "TracesServer OTLP Exporter kind", "value": "otlp", "dataType": "string", "required": true}, {"key": "config.exporter.otlp.endpoint", "name": "TracesServer OTLP Exporter Endpoint", "dataType": "string", "required": true}, {"key": "config.exporter.otlp.type", "enum": ["http", "grpc"], "name": "TracesServer OTLP Exporter Endpoint Type", "dataType": "string", "required": true}, {"key": "secret.exporter.otlp.headers", "name": "TracesServer OTLP Exporter Headers", "dataType": "map", "required": false}], "allowMultipleInstances": false}}, "dataType": "map", "required": false, "configVersion": "1.3.0"}]}'),
            'PLATFORM',
            '["aws","azure","control-tower"]');
MERGE INTO V3_RESOURCES T
USING DUAL ON (T.RESOURCE_ID = 'TRACES_PRX_ES' AND T.RESOURCE_LEVEL = 'PLATFORM' AND T.TYPE = 'tracesProxy')
WHEN NOT MATCHED THEN
  INSERT (RESOURCE_ID, NAME, DESCRIPTION, TYPE, RESOURCE_METADATA, RESOURCE_LEVEL, HOST_CLOUD_TYPE)
  VALUES ('TRACES_PRX_ES',
            'Observability TracesServer Proxy Resources',
            'Observability TracesServer Proxy Resources',
            'tracesProxy',
            TO_CLOB('{"fields": [{"key": "TracesServer Proxy Resource", "name": "TracesServer Proxy Resource", "value": {"elasticSearch": {"name": "tracesProxyElasticSearch", "type": "tracesServer", "label": "ElasticSearch", "fields": [{"key": "config.proxy.enabled", "name": "TracesServer ElasticSearch Proxy Enabled", "value": true, "dataType": "boolean", "required": true}, {"key": "config.proxy.kind", "name": "TracesServer ElasticSearch Proxy kind", "value": "elasticSearch", "dataType": "string", "required": true}, {"key": "config.proxy.elasticSearch.endpoint", "name": "TracesServer ElasticSearch Proxy Endpoint", "dataType": "string", "required": true}, {"key": "config.proxy.elasticSearch.username", "name": "TracesServer ElasticSearch Proxy Username", "dataType": "string", "required": false}, {"key": "secret.proxy.elasticSearch.password", "name": "TracesServer ElasticSearch Proxy Password", "dataType": "string", "required": false}, {"key": "secret.proxy.elasticSearch.headers", "name": "TracesServer ElasticSearch Proxy Headers", "dataType": "map", "required": false}], "allowMultipleInstances": false}}, "dataType": "map", "required": false, "configVersion": "1.3.0"}]}'),
            'PLATFORM',
            '["aws","azure","control-tower"]');
MERGE INTO V3_RESOURCES T
USING DUAL ON (T.RESOURCE_ID = 'TRACES_PRX_LS' AND T.RESOURCE_LEVEL = 'PLATFORM' AND T.TYPE = 'tracesProxy')
WHEN NOT MATCHED THEN
  INSERT (RESOURCE_ID, NAME, DESCRIPTION, TYPE, RESOURCE_METADATA, RESOURCE_LEVEL, HOST_CLOUD_TYPE)
  VALUES ('TRACES_PRX_LS',
            'Observability TracesServer Proxy Resources',
            'Observability TracesServer Proxy Resources',
            'tracesProxy',
            TO_CLOB('{"fields": [{"key": "TracesServer Proxy Resource", "name": "TracesServer Proxy Resource", "value": {"localStore": {"name": "tracesProxyLocalStore", "type": "tracesServer", "label": "LocalStore", "fields": [{"key": "config.proxy.enabled", "name": "TracesServer LocalStore Proxy Enabled", "value": true, "dataType": "boolean", "required": true}, {"key": "config.proxy.kind", "name": "TracesServer LocalStore Proxy kind", "value": "localStore", "dataType": "string", "required": true}, {"key": "config.proxy.readonly", "name": "TracesServer LocalStore Proxy Read Only", "value": false, "dataType": "boolean", "required": false}], "allowMultipleInstances": false}}, "dataType": "map", "required": false, "configVersion": "1.5.0"}]}'),
            'PLATFORM',
            '["k8s"]');
MERGE INTO V3_RESOURCES T
USING DUAL ON (T.RESOURCE_ID = 'TRACES_PRX_OS' AND T.RESOURCE_LEVEL = 'PLATFORM' AND T.TYPE = 'tracesProxy')
WHEN NOT MATCHED THEN
  INSERT (RESOURCE_ID, NAME, DESCRIPTION, TYPE, RESOURCE_METADATA, RESOURCE_LEVEL, HOST_CLOUD_TYPE)
  VALUES ('TRACES_PRX_OS',
            'Observability TracesServer Proxy Resources',
            'Observability TracesServer Proxy Resources',
            'tracesProxy',
            TO_CLOB('{"fields": [{"key": "TracesServer Proxy Resource", "name": "TracesServer Proxy Resource", "value": {"openSearch": {"name": "tracesProxyOpenSearch", "type": "tracesServer", "label": "OpenSearch", "fields": [{"key": "config.proxy.enabled", "name": "TracesServer OpenSearch Proxy Enabled", "value": true, "dataType": "boolean", "required": true}, {"key": "config.proxy.kind", "name": "TracesServer OpenSearch Proxy kind", "value": "elasticSearch", "dataType": "string", "required": true}, {"key": "config.proxy.openSearch.endpoint", "name": "TracesServer OpenSearch Proxy Endpoint", "dataType": "string", "required": true}, {"key": "config.proxy.openSearch.username", "name": "TracesServer OpenSearch Proxy Username", "dataType": "string", "required": false}, {"key": "secret.proxy.openSearch.password", "name": "TracesServer OpenSearch Proxy Password", "dataType": "string", "required": false}, {"key": "secret.proxy.openSearch.headers", "name": "TracesServer OpenSearch Proxy Headers", "dataType": "map", "required": false}], "allowMultipleInstances": false}}, "dataType": "map", "required": false, "configVersion": "1.3.0"}]}'),
            'PLATFORM',
            '["aws","azure","control-tower"]');
MERGE INTO V3_RESOURCES T
USING DUAL ON (T.RESOURCE_ID = 'WEBHOOK_RECEIVER' AND T.RESOURCE_LEVEL = 'PLATFORM' AND T.TYPE = 'alerts_receiver')
WHEN NOT MATCHED THEN
  INSERT (RESOURCE_ID, NAME, DESCRIPTION, TYPE, RESOURCE_METADATA, RESOURCE_LEVEL, HOST_CLOUD_TYPE)
  VALUES ('WEBHOOK_RECEIVER',
            'WEBHOOK RECEIVER Resource',
            'WEBHOOK RECEIVER Resource',
            'alerts_receiver',
            TO_CLOB('{"fields": [{"key": "enabled", "name": "Enabled", "value": true, "dataType": "boolean", "required": true}, {"key": "url", "name": "Webhook URL", "dataType": "string", "required": true}, {"key": "headers", "name": "Custom Headers", "dataType": "object", "required": false}, {"key": "timeout", "name": "Timeout (seconds)", "dataType": "integer", "required": false}, {"key": "max_alerts", "name": "Max Alerts", "dataType": "integer", "required": false}, {"key": "type", "name": "Type", "dataType": "string", "required": true}]}'),
            'PLATFORM',
            '["k8s"]');

-- VERSION and PACKAGE are absent: 3-up drops both columns and re-keys the
-- table to (CAPABILITY_ID, CAPABILITY_TYPE).
MERGE INTO V3_CAPABILITY_METADATA T
USING DUAL ON (T.CAPABILITY_ID = 'APIM' AND T.CAPABILITY_TYPE = 'PLATFORM')
WHEN NOT MATCHED THEN
  INSERT (CAPABILITY_ID, DISPLAY_NAME, DESCRIPTION, "COMMENT", CAPABILITY_TYPE, CREATED_TIME, MODIFIED_TIME, CREATED_BY, MODIFIED_BY)
  VALUES ('APIM',
            'API Manager',
            'Publish and Secure Application APIs with your API Management Solution',
            NULL,
            'PLATFORM',
            1787001072,
            1787001072,
            'platform-default',
            'platform-default');
MERGE INTO V3_CAPABILITY_METADATA T
USING DUAL ON (T.CAPABILITY_ID = 'AS' AND T.CAPABILITY_TYPE = 'PLATFORM')
WHEN NOT MATCHED THEN
  INSERT (CAPABILITY_ID, DISPLAY_NAME, DESCRIPTION, "COMMENT", CAPABILITY_TYPE, CREATED_TIME, MODIFIED_TIME, CREATED_BY, MODIFIED_BY)
  VALUES ('AS',
            'TIBCO ActiveSpaces®',
            'TIBCO ActiveSpaces® is a distributed, in-memory data grid that provides high availability and low latency access to data for real-time applications.',
            NULL,
            'PLATFORM',
            1787001076,
            1787001076,
            'platform-default',
            'platform-default');
MERGE INTO V3_CAPABILITY_METADATA T
USING DUAL ON (T.CAPABILITY_ID = 'BCCE' AND T.CAPABILITY_TYPE = 'PLATFORM')
WHEN NOT MATCHED THEN
  INSERT (CAPABILITY_ID, DISPLAY_NAME, DESCRIPTION, "COMMENT", CAPABILITY_TYPE, CREATED_TIME, MODIFIED_TIME, CREATED_BY, MODIFIED_BY)
  VALUES ('BCCE',
            'BusinessConnect Container Edition',
            'BusinessConnect Container Edition, a containerized runtime for deploying and managing TIBCO BusinessConnect',
            NULL,
            'PLATFORM',
            1787001076,
            1787001076,
            'platform-default',
            'platform-default');
MERGE INTO V3_CAPABILITY_METADATA T
USING DUAL ON (T.CAPABILITY_ID = 'BW5CE' AND T.CAPABILITY_TYPE = 'PLATFORM')
WHEN NOT MATCHED THEN
  INSERT (CAPABILITY_ID, DISPLAY_NAME, DESCRIPTION, "COMMENT", CAPABILITY_TYPE, CREATED_TIME, MODIFIED_TIME, CREATED_BY, MODIFIED_BY)
  VALUES ('BW5CE',
            'TIBCO BusinessWorks™ 5 (Containers)',
            'TIBCO BusinessWorks 5 integration platform enables organizations to rapidly integrate systems and automate processes across hybrid environments.',
            NULL,
            'PLATFORM',
            1787001073,
            1787001073,
            'platform-default',
            'platform-default');
MERGE INTO V3_CAPABILITY_METADATA T
USING DUAL ON (T.CAPABILITY_ID = 'BWADAPTER' AND T.CAPABILITY_TYPE = 'INFRA')
WHEN NOT MATCHED THEN
  INSERT (CAPABILITY_ID, DISPLAY_NAME, DESCRIPTION, "COMMENT", CAPABILITY_TYPE, CREATED_TIME, MODIFIED_TIME, CREATED_BY, MODIFIED_BY)
  VALUES ('BWADAPTER',
            'BW Adapter',
            'BW Adapter',
            NULL,
            'INFRA',
            1787001072,
            1787001072,
            'platform-default',
            'platform-default');
MERGE INTO V3_CAPABILITY_METADATA T
USING DUAL ON (T.CAPABILITY_ID = 'BWCE' AND T.CAPABILITY_TYPE = 'PLATFORM')
WHEN NOT MATCHED THEN
  INSERT (CAPABILITY_ID, DISPLAY_NAME, DESCRIPTION, "COMMENT", CAPABILITY_TYPE, CREATED_TIME, MODIFIED_TIME, CREATED_BY, MODIFIED_BY)
  VALUES ('BWCE',
            'TIBCO BusinessWorks™ 6 (Containers)',
            'TIBCO BusinessWorks 6 integrates enterprise apps and orchestrates web services across hybrid environments.',
            NULL,
            'PLATFORM',
            1787001071,
            1787001073,
            'platform-default',
            'platform-default');
MERGE INTO V3_CAPABILITY_METADATA T
USING DUAL ON (T.CAPABILITY_ID = 'CPPROXY' AND T.CAPABILITY_TYPE = 'INFRA')
WHEN NOT MATCHED THEN
  INSERT (CAPABILITY_ID, DISPLAY_NAME, DESCRIPTION, "COMMENT", CAPABILITY_TYPE, CREATED_TIME, MODIFIED_TIME, CREATED_BY, MODIFIED_BY)
  VALUES ('CPPROXY',
            'CP Proxy',
            'CP Proxy',
            NULL,
            'INFRA',
            1787001071,
            1787001071,
            'platform-default',
            'platform-default');
MERGE INTO V3_CAPABILITY_METADATA T
USING DUAL ON (T.CAPABILITY_ID = 'DI' AND T.CAPABILITY_TYPE = 'PLATFORM')
WHEN NOT MATCHED THEN
  INSERT (CAPABILITY_ID, DISPLAY_NAME, DESCRIPTION, "COMMENT", CAPABILITY_TYPE, CREATED_TIME, MODIFIED_TIME, CREATED_BY, MODIFIED_BY)
  VALUES ('DI',
            'TIBCO Data Integration',
            'TIBCO Data Integration (powered by Apache Beam and Apache Flink) integrates multiple data sources enabling use cases focused around cleansing and restructuring to provide a unified dataset that facilitates Data Replication, Analytics and beyond.',
            NULL,
            'PLATFORM',
            1787001072,
            1787001072,
            'platform-default',
            'platform-default');
MERGE INTO V3_CAPABILITY_METADATA T
USING DUAL ON (T.CAPABILITY_ID = 'EMS' AND T.CAPABILITY_TYPE = 'PLATFORM')
WHEN NOT MATCHED THEN
  INSERT (CAPABILITY_ID, DISPLAY_NAME, DESCRIPTION, "COMMENT", CAPABILITY_TYPE, CREATED_TIME, MODIFIED_TIME, CREATED_BY, MODIFIED_BY)
  VALUES ('EMS',
            'TIBCO Enterprise Message Service™',
            'TIBCO Enterprise Message Service (EMS) allows you to send messages from your applications in a format that conforms to the Jakarta Messaging (JMS) specification. The software also extends the JMS specification with a reliable delivery mode and a no-acknowledge acknowledgement mode.',
            NULL,
            'PLATFORM',
            1787001071,
            1787001072,
            'platform-default',
            'platform-default');
MERGE INTO V3_CAPABILITY_METADATA T
USING DUAL ON (T.CAPABILITY_ID = 'FLOGO' AND T.CAPABILITY_TYPE = 'PLATFORM')
WHEN NOT MATCHED THEN
  INSERT (CAPABILITY_ID, DISPLAY_NAME, DESCRIPTION, "COMMENT", CAPABILITY_TYPE, CREATED_TIME, MODIFIED_TIME, CREATED_BY, MODIFIED_BY)
  VALUES ('FLOGO',
            'TIBCO Flogo®',
            'Flogo supports event-driven integrations, microservices, and APIs. You can run your Flogo app on TIBCO Cloud or deploy it as a function on serverless compute. Flogo apps are based on the Flogo open source project.',
            NULL,
            'PLATFORM',
            1787001071,
            1787001073,
            'platform-default',
            'platform-default');
MERGE INTO V3_CAPABILITY_METADATA T
USING DUAL ON (T.CAPABILITY_ID = 'FTL' AND T.CAPABILITY_TYPE = 'PLATFORM')
WHEN NOT MATCHED THEN
  INSERT (CAPABILITY_ID, DISPLAY_NAME, DESCRIPTION, "COMMENT", CAPABILITY_TYPE, CREATED_TIME, MODIFIED_TIME, CREATED_BY, MODIFIED_BY)
  VALUES ('FTL',
            'TIBCO FTL®',
            'TIBCO FTL® is a lightweight high-performance messaging platform providing reliable, high volume, low latency messaging.',
            NULL,
            'PLATFORM',
            1787001076,
            1787001076,
            'platform-default',
            'platform-default');
MERGE INTO V3_CAPABILITY_METADATA T
USING DUAL ON (T.CAPABILITY_ID = 'HAWKCONSOLE' AND T.CAPABILITY_TYPE = 'INFRA')
WHEN NOT MATCHED THEN
  INSERT (CAPABILITY_ID, DISPLAY_NAME, DESCRIPTION, "COMMENT", CAPABILITY_TYPE, CREATED_TIME, MODIFIED_TIME, CREATED_BY, MODIFIED_BY)
  VALUES ('HAWKCONSOLE',
            'Hawk Console',
            'Hawk Console',
            NULL,
            'INFRA',
            1787001072,
            1787001072,
            'platform-default',
            'platform-default');
MERGE INTO V3_CAPABILITY_METADATA T
USING DUAL ON (T.CAPABILITY_ID = 'INFRAMCPSERVER' AND T.CAPABILITY_TYPE = 'PLATFORM')
WHEN NOT MATCHED THEN
  INSERT (CAPABILITY_ID, DISPLAY_NAME, DESCRIPTION, "COMMENT", CAPABILITY_TYPE, CREATED_TIME, MODIFIED_TIME, CREATED_BY, MODIFIED_BY)
  VALUES ('INFRAMCPSERVER',
            'TIBCO® Platform Infra Model Context Protocol (MCP) Server',
            'A secure, read-only Model Context Protocol (MCP) server for each TIBCO Platform Data Plane that lets TESSA run kubectl and helm commands for real-time, AI-driven troubleshooting, to diagnose and provide root cause analysis without direct cluster access for end users.',
            NULL,
            'PLATFORM',
            1787001076,
            1787001076,
            'platform-default',
            'platform-default');
MERGE INTO V3_CAPABILITY_METADATA T
USING DUAL ON (T.CAPABILITY_ID = 'INTEGRATIONCORE' AND T.CAPABILITY_TYPE = 'INFRA')
WHEN NOT MATCHED THEN
  INSERT (CAPABILITY_ID, DISPLAY_NAME, DESCRIPTION, "COMMENT", CAPABILITY_TYPE, CREATED_TIME, MODIFIED_TIME, CREATED_BY, MODIFIED_BY)
  VALUES ('INTEGRATIONCORE',
            'Integration Core',
            'Integration Core',
            NULL,
            'INFRA',
            1787001071,
            1787001072,
            'platform-default',
            'platform-default');
MERGE INTO V3_CAPABILITY_METADATA T
USING DUAL ON (T.CAPABILITY_ID = 'ISTIO' AND T.CAPABILITY_TYPE = 'PLATFORM')
WHEN NOT MATCHED THEN
  INSERT (CAPABILITY_ID, DISPLAY_NAME, DESCRIPTION, "COMMENT", CAPABILITY_TYPE, CREATED_TIME, MODIFIED_TIME, CREATED_BY, MODIFIED_BY)
  VALUES ('ISTIO',
            'Service Mesh',
            'Deploy Service Mesh to ​simplify the observation, monitoring, and control of microservice traffic.',
            NULL,
            'PLATFORM',
            1787001071,
            1787001071,
            'platform-default',
            'platform-default');
MERGE INTO V3_CAPABILITY_METADATA T
USING DUAL ON (T.CAPABILITY_ID = 'LICENSEFILE' AND T.CAPABILITY_TYPE = 'INFRA')
WHEN NOT MATCHED THEN
  INSERT (CAPABILITY_ID, DISPLAY_NAME, DESCRIPTION, "COMMENT", CAPABILITY_TYPE, CREATED_TIME, MODIFIED_TIME, CREATED_BY, MODIFIED_BY)
  VALUES ('LICENSEFILE',
            'License File Loader',
            'License File capability that enables each data plane to load its corresponding license file',
            NULL,
            'INFRA',
            1787001074,
            1787001074,
            'platform-default',
            'platform-default');
MERGE INTO V3_CAPABILITY_METADATA T
USING DUAL ON (T.CAPABILITY_ID = 'MCPGATEWAY' AND T.CAPABILITY_TYPE = 'PLATFORM')
WHEN NOT MATCHED THEN
  INSERT (CAPABILITY_ID, DISPLAY_NAME, DESCRIPTION, "COMMENT", CAPABILITY_TYPE, CREATED_TIME, MODIFIED_TIME, CREATED_BY, MODIFIED_BY)
  VALUES ('MCPGATEWAY',
            'MCP Gateway',
            'MCP Gateway enables Model Context Protocol (MCP) integration on data planes',
            NULL,
            'PLATFORM',
            1787001076,
            1787001076,
            'platform-default',
            'platform-default');
MERGE INTO V3_CAPABILITY_METADATA T
USING DUAL ON (T.CAPABILITY_ID = 'MFTADAPTER' AND T.CAPABILITY_TYPE = 'INFRA')
WHEN NOT MATCHED THEN
  INSERT (CAPABILITY_ID, DISPLAY_NAME, DESCRIPTION, "COMMENT", CAPABILITY_TYPE, CREATED_TIME, MODIFIED_TIME, CREATED_BY, MODIFIED_BY)
  VALUES ('MFTADAPTER',
            'MFT Adapter',
            'MFT Adapter',
            NULL,
            'INFRA',
            1787001077,
            1787001077,
            'platform-default',
            'platform-default');
MERGE INTO V3_CAPABILITY_METADATA T
USING DUAL ON (T.CAPABILITY_ID = 'MONITORINGAGENT' AND T.CAPABILITY_TYPE = 'INFRA')
WHEN NOT MATCHED THEN
  INSERT (CAPABILITY_ID, DISPLAY_NAME, DESCRIPTION, "COMMENT", CAPABILITY_TYPE, CREATED_TIME, MODIFIED_TIME, CREATED_BY, MODIFIED_BY)
  VALUES ('MONITORINGAGENT',
            'Monitoring Agent',
            'Monitoring Agent',
            NULL,
            'INFRA',
            1787001071,
            1787001071,
            'platform-default',
            'platform-default');
MERGE INTO V3_CAPABILITY_METADATA T
USING DUAL ON (T.CAPABILITY_ID = 'MSGCORE' AND T.CAPABILITY_TYPE = 'INFRA')
WHEN NOT MATCHED THEN
  INSERT (CAPABILITY_ID, DISPLAY_NAME, DESCRIPTION, "COMMENT", CAPABILITY_TYPE, CREATED_TIME, MODIFIED_TIME, CREATED_BY, MODIFIED_BY)
  VALUES ('MSGCORE',
            'Msg Core',
            'Msg Core',
            NULL,
            'INFRA',
            1787001073,
            1787001073,
            'platform-default',
            'platform-default');
MERGE INTO V3_CAPABILITY_METADATA T
USING DUAL ON (T.CAPABILITY_ID = 'O11Y' AND T.CAPABILITY_TYPE = 'INFRA')
WHEN NOT MATCHED THEN
  INSERT (CAPABILITY_ID, DISPLAY_NAME, DESCRIPTION, "COMMENT", CAPABILITY_TYPE, CREATED_TIME, MODIFIED_TIME, CREATED_BY, MODIFIED_BY)
  VALUES ('O11Y',
            'Observability',
            'Default Observability',
            NULL,
            'INFRA',
            1787001071,
            1787001072,
            'platform-default',
            'platform-default');
MERGE INTO V3_CAPABILITY_METADATA T
USING DUAL ON (T.CAPABILITY_ID = 'O11Y' AND T.CAPABILITY_TYPE = 'PLATFORM')
WHEN NOT MATCHED THEN
  INSERT (CAPABILITY_ID, DISPLAY_NAME, DESCRIPTION, "COMMENT", CAPABILITY_TYPE, CREATED_TIME, MODIFIED_TIME, CREATED_BY, MODIFIED_BY)
  VALUES ('O11Y',
            'Observability',
            'Observability With Resources',
            NULL,
            'PLATFORM',
            1787001071,
            1787001072,
            'platform-default',
            'platform-default');
MERGE INTO V3_CAPABILITY_METADATA T
USING DUAL ON (T.CAPABILITY_ID = 'OAUTH2PROXY' AND T.CAPABILITY_TYPE = 'INFRA_SIDECAR')
WHEN NOT MATCHED THEN
  INSERT (CAPABILITY_ID, DISPLAY_NAME, DESCRIPTION, "COMMENT", CAPABILITY_TYPE, CREATED_TIME, MODIFIED_TIME, CREATED_BY, MODIFIED_BY)
  VALUES ('OAUTH2PROXY',
            'OAuth2 Proxy',
            'OAuth2 Proxy infra sidecar',
            NULL,
            'INFRA_SIDECAR',
            1787001071,
            1787001072,
            'platform-default',
            'platform-default');
MERGE INTO V3_CAPABILITY_METADATA T
USING DUAL ON (T.CAPABILITY_ID = 'PULSAR' AND T.CAPABILITY_TYPE = 'PLATFORM')
WHEN NOT MATCHED THEN
  INSERT (CAPABILITY_ID, DISPLAY_NAME, DESCRIPTION, "COMMENT", CAPABILITY_TYPE, CREATED_TIME, MODIFIED_TIME, CREATED_BY, MODIFIED_BY)
  VALUES ('PULSAR',
            'TIBCO® Messaging Quasar - Powered by Apache Pulsar™',
            'TIBCO Messaging Quasar - Powered by Apache Pulsar combines both streaming and queueing in a single open-source project with enterprise class support.',
            NULL,
            'PLATFORM',
            1787001072,
            1787001072,
            'platform-default',
            'platform-default');
MERGE INTO V3_CAPABILITY_METADATA T
USING DUAL ON (T.CAPABILITY_ID = 'SB' AND T.CAPABILITY_TYPE = 'PLATFORM')
WHEN NOT MATCHED THEN
  INSERT (CAPABILITY_ID, DISPLAY_NAME, DESCRIPTION, "COMMENT", CAPABILITY_TYPE, CREATED_TIME, MODIFIED_TIME, CREATED_BY, MODIFIED_BY)
  VALUES ('SB',
            'Spring Boot',
            'Spring Boot, an open-source, Java-based framework used to create stand-alone, production-grade Spring applications.',
            NULL,
            'PLATFORM',
            1787001076,
            1787001076,
            'platform-default',
            'platform-default');
MERGE INTO V3_CAPABILITY_METADATA T
USING DUAL ON (T.CAPABILITY_ID = 'SECRETCONTROLLER' AND T.CAPABILITY_TYPE = 'INFRA')
WHEN NOT MATCHED THEN
  INSERT (CAPABILITY_ID, DISPLAY_NAME, DESCRIPTION, "COMMENT", CAPABILITY_TYPE, CREATED_TIME, MODIFIED_TIME, CREATED_BY, MODIFIED_BY)
  VALUES ('SECRETCONTROLLER',
            'Secret Controller',
            'Secret Controller',
            NULL,
            'INFRA',
            1787001071,
            1787001072,
            'platform-default',
            'platform-default');
MERGE INTO V3_CAPABILITY_METADATA T
USING DUAL ON (T.CAPABILITY_ID = 'TIBCOHUB' AND T.CAPABILITY_TYPE = 'PLATFORM')
WHEN NOT MATCHED THEN
  INSERT (CAPABILITY_ID, DISPLAY_NAME, DESCRIPTION, "COMMENT", CAPABILITY_TYPE, CREATED_TIME, MODIFIED_TIME, CREATED_BY, MODIFIED_BY)
  VALUES ('TIBCOHUB',
            'TIBCO® Developer Hub',
            'TIBCO® Developer Hub is a one-stop shop for developers on TIBCO Platform, where you can find and share documentation and assets with other developers. You can also create new TIBCO assets based on templates.',
            NULL,
            'PLATFORM',
            1787001071,
            1787001072,
            'platform-default',
            'platform-default');

-- VERSION stored as VARCHAR2(255 CHAR); PK is (FEATURE_ID, VERSION).
MERGE INTO V3_FEATURE_METADATA T
USING DUAL ON (T.FEATURE_ID = 'SB')
WHEN NOT MATCHED THEN
  INSERT (FEATURE_ID, VERSION, DISPLAY_NAME, DESCRIPTION, CREATED_TIME, MODIFIED_TIME, CREATED_BY, MODIFIED_BY)
  VALUES ('SB',
            '[1,0,0]',
            'Springboot',
            'Springboot',
            1787001076,
            1787001076,
            'platform-default',
            'platform-default');
MERGE INTO V3_FEATURE_METADATA T
USING DUAL ON (T.FEATURE_ID = 'TESSA')
WHEN NOT MATCHED THEN
  INSERT (FEATURE_ID, VERSION, DISPLAY_NAME, DESCRIPTION, CREATED_TIME, MODIFIED_TIME, CREATED_BY, MODIFIED_BY)
  VALUES ('TESSA',
            '[1,0,0]',
            'TESSA AI Agent',
            'TESSA AI Agent',
            1787001074,
            1787001074,
            'platform-default',
            'platform-default');

---------------------------------------------------------------------------
-- SECTION 7a. Helper functions

-- Oracle equivalent of the PostgreSQL get_children() recursive helper.
-- Returns a JSON array of immediate child teams, each with their own nested children.
CREATE OR REPLACE FUNCTION GET_CHILDREN(
    parent_id         IN NUMBER,
    parent_account_id IN VARCHAR2
) RETURN CLOB AS
    v_arr  JSON_ARRAY_T := JSON_ARRAY_T();
    v_obj  JSON_OBJECT_T;
    v_kids CLOB;
BEGIN
    FOR r IN (
        SELECT c.team_id, c.tsc_account_id, c.name, c.description,
               JSON_SERIALIZE(c.users      RETURNING CLOB) AS users_j,
               JSON_SERIALIZE(c.idp_groups RETURNING CLOB) AS idp_j
        FROM v3_teams c
        JOIN v3_teams_relations rel
          ON rel.child_team_id  = c.team_id
         AND rel.tsc_account_id = c.tsc_account_id
        WHERE rel.parent_team_id = parent_id
          AND rel.tsc_account_id = parent_account_id
    ) LOOP
        v_kids := GET_CHILDREN(r.team_id, r.tsc_account_id);
        v_obj  := JSON_OBJECT_T();
        v_obj.put('team_id',        r.team_id);
        v_obj.put('tsc_account_id', r.tsc_account_id);
        v_obj.put('name',           r.name);
        v_obj.put('description',    r.description);
        v_obj.put('users',          JSON_ELEMENT_T.parse(NVL(r.users_j, '[]')));
        v_obj.put('idp_groups',     JSON_ELEMENT_T.parse(NVL(r.idp_j,   '{}')));
        v_obj.put('teams',          JSON_ELEMENT_T.parse(NVL(v_kids,    '[]')));
        v_arr.append(v_obj);
    END LOOP;
    RETURN v_arr.to_clob();
END GET_CHILDREN;
/

-- Oracle equivalent of the PostgreSQL get_team_hierarchy() function.
-- Returns a single JSON object with team details, nested children, and max descendant depth.
CREATE OR REPLACE FUNCTION GET_TEAM_HIERARCHY(
    p_team_id        IN NUMBER,
    p_tsc_account_id IN VARCHAR2
) RETURN CLOB AS
    v_result JSON_OBJECT_T;
    v_depth  NUMBER := 0;
    v_kids   CLOB;
BEGIN
    WITH traversal(team_id, depth) AS (
        SELECT r.child_team_id, 1
        FROM v3_teams_relations r
        WHERE r.parent_team_id = p_team_id
          AND r.tsc_account_id = p_tsc_account_id
        UNION ALL
        SELECT r.child_team_id, tr.depth + 1
        FROM v3_teams_relations r
        JOIN traversal tr ON r.parent_team_id = tr.team_id
                         AND r.tsc_account_id = p_tsc_account_id
    ) CYCLE team_id SET is_cycle TO 'Y' DEFAULT 'N'
    SELECT NVL(MAX(depth), 0) INTO v_depth FROM traversal WHERE is_cycle = 'N';

    FOR r IN (
        SELECT t.team_id, t.tsc_account_id, t.name, t.description,
               JSON_SERIALIZE(t.users      RETURNING CLOB) AS users_j,
               JSON_SERIALIZE(t.idp_groups RETURNING CLOB) AS idp_j
        FROM v3_teams t
        WHERE t.team_id = p_team_id
          AND t.tsc_account_id = p_tsc_account_id
    ) LOOP
        v_kids   := GET_CHILDREN(r.team_id, r.tsc_account_id);
        v_result := JSON_OBJECT_T();
        v_result.put('team_id',        r.team_id);
        v_result.put('tsc_account_id', r.tsc_account_id);
        v_result.put('name',           r.name);
        v_result.put('description',    r.description);
        v_result.put('depth',          v_depth);
        v_result.put('users',          JSON_ELEMENT_T.parse(NVL(r.users_j, '[]')));
        v_result.put('idp_groups',     JSON_ELEMENT_T.parse(NVL(r.idp_j,   '{}')));
        v_result.put('teams',          JSON_ELEMENT_T.parse(NVL(v_kids,    '[]')));
        RETURN v_result.to_clob();
    END LOOP;
    RETURN 'null';
EXCEPTION
    WHEN NO_DATA_FOUND THEN RETURN 'null';
END GET_TEAM_HIERARCHY;
/

-- Oracle equivalent of the PostgreSQL get_parent_teams() set-returning function.
-- Returns a JSON array of parent-team objects (team_id, name, distance, tsc_account_id)
-- sorted by ascending distance from the target team.
-- Callers expand the array with JSON_TABLE (see oracle_sqls.csv teams.getTeamParents).
CREATE OR REPLACE FUNCTION GET_PARENT_TEAMS(
    target_team_id   IN NUMBER,
    target_account_id IN VARCHAR2
) RETURN CLOB AS
    v_result CLOB := '[]';
BEGIN
    SELECT JSON_ARRAYAGG(
               JSON_OBJECT(
                   'team_id'        VALUE ph.team_id,
                   'name'           VALUE t.name,
                   'distance'       VALUE ph.distance,
                   'tsc_account_id' VALUE ph.tsc_account_id
               )
               ORDER BY ph.distance
               RETURNING CLOB
           )
    INTO v_result
    FROM (
        WITH parent_hierarchy(team_id, distance, tsc_account_id) AS (
            SELECT tr.parent_team_id, 1, tr.tsc_account_id
            FROM v3_teams_relations tr
            WHERE tr.child_team_id = target_team_id
              AND tr.tsc_account_id = target_account_id
            UNION ALL
            SELECT tr.parent_team_id, ph.distance + 1, tr.tsc_account_id
            FROM v3_teams_relations tr
            JOIN parent_hierarchy ph
              ON tr.child_team_id = ph.team_id
             AND tr.tsc_account_id = ph.tsc_account_id
        ) CYCLE team_id, tsc_account_id SET is_cycle TO 'Y' DEFAULT 'N'
        SELECT team_id, MIN(distance) AS distance, tsc_account_id
        FROM parent_hierarchy
        WHERE is_cycle = 'N'
        GROUP BY team_id, tsc_account_id
    ) ph
    JOIN v3_teams t ON t.team_id = ph.team_id AND t.tsc_account_id = ph.tsc_account_id;

    RETURN NVL(v_result, '[]');
END GET_PARENT_TEAMS;
/

-- Oracle equivalent of the PostgreSQL get_team_depth() function.
-- Returns a CLOB JSON object {"team_id": X, "depth": Y} where depth is the
-- maximum descendant depth (0 = leaf, -1 = team not found in account).
-- utm.Query scans each row as string and json.Unmarshal produces a map; the
-- handler reads result.([]interface{})[0].(map[string]interface{})["depth"].(float64).
CREATE OR REPLACE FUNCTION GET_TEAM_DEPTH(
    p_team_id        IN NUMBER,
    p_tsc_account_id IN VARCHAR2
) RETURN CLOB AS
    v_result JSON_OBJECT_T := JSON_OBJECT_T();
    v_depth  NUMBER := 0;
    v_exists NUMBER := 0;
BEGIN
    SELECT COUNT(*) INTO v_exists FROM v3_teams
    WHERE team_id = p_team_id AND tsc_account_id = p_tsc_account_id;

    IF v_exists = 0 THEN
        v_result.put('team_id', p_team_id);
        v_result.put('depth', -1);
        RETURN v_result.to_clob();
    END IF;

    WITH traversal(team_id, depth) AS (
        SELECT r.child_team_id, 1
        FROM v3_teams_relations r
        WHERE r.parent_team_id = p_team_id AND r.tsc_account_id = p_tsc_account_id
        UNION ALL
        SELECT r.child_team_id, tr.depth + 1
        FROM v3_teams_relations r
        JOIN traversal tr ON r.parent_team_id = tr.team_id
                         AND r.tsc_account_id = p_tsc_account_id
    ) CYCLE team_id SET is_cycle TO 'Y' DEFAULT 'N'
    SELECT NVL(MAX(depth), 0) INTO v_depth FROM traversal WHERE is_cycle = 'N';

    v_result.put('team_id', p_team_id);
    v_result.put('depth', v_depth);
    RETURN v_result.to_clob();
END GET_TEAM_DEPTH;
/

-- Oracle equivalent of the PostgreSQL will_cause_cycle() function.
-- Returns VARCHAR2 'true'/'false' (not BOOLEAN — Oracle can't return BOOLEAN
-- in SQL context).  utm.Query scans the row as a string; json.Unmarshal on
-- "true"/"false" yields a Go bool, which the handler reads as
-- cycle.([]interface{})[0].(bool).
-- Logic: descend from p_child_id; if p_parent_id appears, adding it as a
-- parent would create a cycle.
CREATE OR REPLACE FUNCTION WILL_CAUSE_CYCLE(
    p_parent_id  IN NUMBER,
    p_child_id   IN NUMBER,
    p_account_id IN VARCHAR2
) RETURN VARCHAR2 AS
    v_count NUMBER := 0;
BEGIN
    WITH descendants(child_team_id) AS (
        SELECT r.child_team_id
        FROM v3_teams_relations r
        WHERE r.parent_team_id = p_child_id AND r.tsc_account_id = p_account_id
        UNION ALL
        SELECT r.child_team_id
        FROM v3_teams_relations r
        JOIN descendants d ON r.parent_team_id = d.child_team_id
                          AND r.tsc_account_id = p_account_id
    ) CYCLE child_team_id SET is_cycle TO 'Y' DEFAULT 'N'
    SELECT COUNT(*) INTO v_count FROM descendants
    WHERE child_team_id = p_parent_id AND is_cycle = 'N';

    RETURN CASE WHEN v_count > 0 THEN 'true' ELSE 'false' END;
END WILL_CAUSE_CYCLE;
/

-- Oracle equivalent of the PostgreSQL field_equals_2() function (13-up.sql).
-- Searches a JSON column's $.fields array for an element where field[attr_key] = attr_value
-- AND field['value'] = field_value.  Returns FALSE if json_data is NULL or $.fields is not
-- an array.  The dynamic attr_key lookup requires PL/SQL iteration over JSON_ARRAY_T.
-- Called by the UTM oracleFilterFunction as: WHERE field_equals_2(col, :1, :2, :3)
-- Returns NUMBER: 1 = match found, 0 = no match.
-- Oracle 21c: PL/SQL BOOLEAN cannot be used as a return type for functions
-- called from SQL WHERE; NUMBER(1) is the compatible alternative.
-- The Go UTM filter generates: WHERE field_equals_2(...) = 1
CREATE OR REPLACE FUNCTION FIELD_EQUALS_2(
    p_json_data   IN CLOB,
    p_attr_key    IN VARCHAR2,
    p_attr_value  IN VARCHAR2,
    p_field_value IN VARCHAR2
) RETURN NUMBER AS
    v_root JSON_OBJECT_T;
    v_elem JSON_ELEMENT_T;
    v_arr  JSON_ARRAY_T;
    v_item JSON_ELEMENT_T;
    v_obj  JSON_OBJECT_T;
BEGIN
    IF p_json_data IS NULL THEN RETURN 0; END IF;
    v_root := JSON_OBJECT_T.parse(p_json_data);
    IF NOT v_root.has('fields') THEN RETURN 0; END IF;
    v_elem := v_root.get('fields');
    IF NOT v_elem.is_array() THEN RETURN 0; END IF;
    v_arr := TREAT(v_elem AS JSON_ARRAY_T);
    FOR i IN 0 .. v_arr.get_size() - 1 LOOP
        v_item := v_arr.get(i);
        IF v_item.is_object() THEN
            v_obj := TREAT(v_item AS JSON_OBJECT_T);
            IF v_obj.has(p_attr_key) AND v_obj.has('value') THEN
                IF v_obj.get_string(p_attr_key) = p_attr_value
                   AND v_obj.get_string('value') = p_field_value THEN
                    RETURN 1;
                END IF;
            END IF;
        END IF;
    END LOOP;
    RETURN 0;
END FIELD_EQUALS_2;
/

-- Oracle equivalent of the PostgreSQL field_equals() function (11-up.sql / 13-up.sql).
-- Searches a JSON column's $.fields array.
-- MSGSERVER branch: element[target_key] = target_value  (dynamic key lookup)
-- Other resources: element['key'] = target_key AND element['value'] = target_value
-- Returns NUMBER: 1 = match, 0 = no match (NULL json_field or $.fields not an array).
-- Oracle 21c: PL/SQL BOOLEAN cannot be used as a return type in SQL context;
-- NUMBER(1) is used instead for compatibility with Oracle 21c and later.
CREATE OR REPLACE FUNCTION FIELD_EQUALS(
    p_resource_id  IN VARCHAR2,
    p_json_field   IN CLOB,
    p_target_key   IN VARCHAR2,
    p_target_value IN VARCHAR2
) RETURN NUMBER AS
    v_root JSON_OBJECT_T;
    v_elem JSON_ELEMENT_T;
    v_arr  JSON_ARRAY_T;
    v_item JSON_ELEMENT_T;
    v_obj  JSON_OBJECT_T;
BEGIN
    IF p_json_field IS NULL THEN RETURN 0; END IF;
    v_root := JSON_OBJECT_T.parse(p_json_field);
    IF NOT v_root.has('fields') THEN RETURN 0; END IF;
    v_elem := v_root.get('fields');
    IF NOT v_elem.is_array() THEN RETURN 0; END IF;
    v_arr := TREAT(v_elem AS JSON_ARRAY_T);
    FOR i IN 0 .. v_arr.get_size() - 1 LOOP
        v_item := v_arr.get(i);
        IF v_item.is_object() THEN
            v_obj := TREAT(v_item AS JSON_OBJECT_T);
            IF p_resource_id = 'MSGSERVER' THEN
                IF v_obj.has(p_target_key) THEN
                    IF v_obj.get_string(p_target_key) = p_target_value THEN
                        RETURN 1;
                    END IF;
                END IF;
            ELSE
                IF v_obj.has('key') AND v_obj.has('value') THEN
                    IF v_obj.get_string('key') = p_target_key
                       AND v_obj.get_string('value') = p_target_value THEN
                        RETURN 1;
                    END IF;
                END IF;
            END IF;
        END IF;
    END LOOP;
    RETURN 0;
END FIELD_EQUALS;
/

-- Oracle equivalent of the PostgreSQL get_alert_metadata_value() function (10-up.sql).
-- Searches metadata.fields[] for the first element with field['key'] = p_key and
-- returns its field['value'].  Returns NULL if not found or input is NULL.
-- Uses JSON_TABLE with a static path — no PL/SQL loop needed since the key names
-- are fixed ('key' and 'value') and the result is a scalar VARCHAR2.
CREATE OR REPLACE FUNCTION GET_ALERT_METADATA_VALUE(
    p_metadata IN CLOB,
    p_key      IN VARCHAR2
) RETURN VARCHAR2 AS
    v_result VARCHAR2(4000);
BEGIN
    IF p_metadata IS NULL THEN RETURN NULL; END IF;
    SELECT jt.val INTO v_result
    FROM JSON_TABLE(p_metadata, '$.fields[*]'
         COLUMNS (
             jkey VARCHAR2(4000) PATH '$.key',
             val  VARCHAR2(4000) PATH '$.value'
         )) jt
    WHERE jt.jkey = p_key
    FETCH FIRST 1 ROWS ONLY;
    RETURN v_result;
EXCEPTION
    WHEN NO_DATA_FOUND THEN RETURN NULL;
END GET_ALERT_METADATA_VALUE;
/


---------------------------------------------------------------------------
-- SECTION 7b. Oracle notification infrastructure (16-up equivalent)
--
-- Replaces PostgreSQL pg_notify.  Triggers insert a JSON payload into
-- UTD_ORACLE_NOTIFICATIONS; the oracleDBListener polls that table every 5 s.
-- shouldProcessJob continues to use V3_NOTIFICATION_JOBS for cross-replica
-- dedup, exactly as in the PostgreSQL flow.
---------------------------------------------------------------------------

-- Polling table
BEGIN
  EXECUTE IMMEDIATE q'[
CREATE TABLE UTD_ORACLE_NOTIFICATIONS (
        ID         NUMBER GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
        CHANNEL    VARCHAR2(255 CHAR) NOT NULL,
        PAYLOAD    CLOB CHECK (PAYLOAD IS JSON),
        CREATED_AT TIMESTAMP(6)       DEFAULT SYS_EXTRACT_UTC(SYSTIMESTAMP) NOT NULL
    )
]';
EXCEPTION WHEN OTHERS THEN IF SQLCODE != -955 THEN RAISE; END IF;
END;
/

BEGIN
  EXECUTE IMMEDIATE q'[CREATE INDEX IDX_UTD_ORACLE_NOTIF_CHAN_ID ON UTD_ORACLE_NOTIFICATIONS (CHANNEL, ID)]';
EXCEPTION WHEN OTHERS THEN IF SQLCODE != -955 THEN RAISE; END IF;
END;
/

-- Trigger: V3_LICENSES → subscription_license_changed
-- Fires on INSERT, DELETE, or UPDATE of V3_LICENSES.
-- Oracle 19c: LICENSE_FILE is CLOB; CLOB columns cannot appear in UPDATE OF clause (ORA-25006),
-- so the column filter is omitted and the trigger fires on all DML.
-- Uses INSERT...SELECT FROM DUAL so JSON_OBJECT runs in SQL context
-- (PL/SQL does not support JSON as a variable type in Oracle 23ai Free).
CREATE OR REPLACE TRIGGER NOTIFY_SUBSCRIPTION_LICENSE_CHANGE
AFTER INSERT OR DELETE OR UPDATE ON V3_LICENSES
FOR EACH ROW
DECLARE
    v_op VARCHAR2(10);
BEGIN
    v_op := CASE WHEN INSERTING THEN 'INSERT' WHEN UPDATING THEN 'UPDATE' ELSE 'DELETE' END;
    INSERT INTO UTD_ORACLE_NOTIFICATIONS (CHANNEL, PAYLOAD)
    SELECT 'utd_notification_channel',
        JSON_OBJECT(
            'msgId'        VALUE UTD_NOTIFICATION_MSG_ID_SEQ.NEXTVAL,
            'event'        VALUE 'subscription_license_changed',
            'operation'    VALUE v_op,
            'modifiedDate' VALUE COALESCE(:NEW.MODIFIED_DATE, :OLD.MODIFIED_DATE),
            'modifiedBy'   VALUE COALESCE(:NEW.MODIFIED_BY,   :OLD.MODIFIED_BY),
            'data'         VALUE JSON_OBJECT(
                'scope'   VALUE COALESCE(:NEW.SCOPE,    :OLD.SCOPE),
                'scopeId' VALUE COALESCE(:NEW.SCOPE_ID, :OLD.SCOPE_ID)
                NULL ON NULL
            )
            NULL ON NULL
        )
    FROM DUAL;
END;
/

-- Trigger: V3_DATA_PLANE_LICENSE_ACTIVATIONS → dp_license_type_changed
-- Fires on INSERT or UPDATE of LICENSE_TYPE only.
CREATE OR REPLACE TRIGGER NOTIFY_DP_LICENSE_CHANGE
AFTER INSERT OR UPDATE OF LICENSE_TYPE ON V3_DATA_PLANE_LICENSE_ACTIVATIONS
FOR EACH ROW
DECLARE
    v_op VARCHAR2(10);
BEGIN
    v_op := CASE WHEN INSERTING THEN 'INSERT' ELSE 'UPDATE' END;
    INSERT INTO UTD_ORACLE_NOTIFICATIONS (CHANNEL, PAYLOAD)
    SELECT 'utd_notification_channel',
        JSON_OBJECT(
            'msgId'        VALUE UTD_NOTIFICATION_MSG_ID_SEQ.NEXTVAL,
            'event'        VALUE 'dp_license_type_changed',
            'operation'    VALUE v_op,
            'modifiedDate' VALUE COALESCE(:NEW.MODIFIED_DATE, 0),
            'modifiedBy'   VALUE :NEW.MODIFIED_BY,
            'data'         VALUE JSON_OBJECT(
                'dpId'           VALUE :NEW.DP_ID,
                'subscriptionId' VALUE :NEW.SUBSCRIPTION_ID,
                'oldLicenseType' VALUE NVL(:OLD.LICENSE_TYPE, 'NONE'),
                'newLicenseType' VALUE NVL(:NEW.LICENSE_TYPE, 'NONE')
                NULL ON NULL
            )
            NULL ON NULL
        )
    FROM DUAL;
END;
/

-- Triggers: V3_RESOURCE_INSTANCES → dp_namespaces_changed
-- Mirrors the Postgres notify_dp_namespaces_insert / notify_dp_namespaces_delete pair,
-- which fire on INSERT/DELETE of NAMESPACE resource instances (SCOPE=DATAPLANE).
-- The orchestrator's handleNamespacesChangedEvent at line 1271 checks event.Operation
-- against "INSERT"/"DELETE" — firing on v3_data_planes UPDATE would send "UPDATE" and
-- the handler would exit immediately without deploying the license to the new namespace.
CREATE OR REPLACE TRIGGER NOTIFY_DP_NAMESPACES_CHANGE_INSERT
AFTER INSERT ON V3_RESOURCE_INSTANCES
FOR EACH ROW
WHEN (NEW.RESOURCE_ID = 'NAMESPACE' AND NEW.SCOPE = 'DATAPLANE')
DECLARE
    v_sub_id VARCHAR2(255);
    v_ts     NUMBER;
BEGIN
    BEGIN
        SELECT SUBSCRIPTION_ID INTO v_sub_id
        FROM V3_DATA_PLANES WHERE DP_ID = :NEW.SCOPE_ID AND ROWNUM = 1;
    EXCEPTION WHEN NO_DATA_FOUND THEN v_sub_id := '';
    END;
    v_ts := FLOOR((CAST(SYS_EXTRACT_UTC(SYSTIMESTAMP) AS DATE) - DATE '1970-01-01') * 86400);
    INSERT INTO UTD_ORACLE_NOTIFICATIONS (CHANNEL, PAYLOAD)
    SELECT 'utd_notification_channel',
        JSON_OBJECT(
            'msgId'        VALUE UTD_NOTIFICATION_MSG_ID_SEQ.NEXTVAL,
            'event'        VALUE 'dp_namespaces_changed',
            'operation'    VALUE 'INSERT',
            'modifiedDate' VALUE v_ts,
            'modifiedBy'   VALUE COALESCE(:NEW.MODIFIED_BY, :NEW.CREATED_BY),
            'data'         VALUE JSON_OBJECT(
                'dpId'           VALUE :NEW.SCOPE_ID,
                'subscriptionId' VALUE COALESCE(v_sub_id, ''),
                'region'         VALUE :NEW.REGION
                NULL ON NULL
            )
            NULL ON NULL
        )
    FROM DUAL;
END;
/

CREATE OR REPLACE TRIGGER NOTIFY_DP_NAMESPACES_CHANGE_DELETE
AFTER DELETE ON V3_RESOURCE_INSTANCES
FOR EACH ROW
WHEN (OLD.RESOURCE_ID = 'NAMESPACE' AND OLD.SCOPE = 'DATAPLANE')
DECLARE
    v_sub_id VARCHAR2(255);
    v_ts     NUMBER;
BEGIN
    BEGIN
        SELECT SUBSCRIPTION_ID INTO v_sub_id
        FROM V3_DATA_PLANES WHERE DP_ID = :OLD.SCOPE_ID AND ROWNUM = 1;
    EXCEPTION WHEN NO_DATA_FOUND THEN v_sub_id := '';
    END;
    v_ts := FLOOR((CAST(SYS_EXTRACT_UTC(SYSTIMESTAMP) AS DATE) - DATE '1970-01-01') * 86400);
    INSERT INTO UTD_ORACLE_NOTIFICATIONS (CHANNEL, PAYLOAD)
    SELECT 'utd_notification_channel',
        JSON_OBJECT(
            'msgId'        VALUE UTD_NOTIFICATION_MSG_ID_SEQ.NEXTVAL,
            'event'        VALUE 'dp_namespaces_changed',
            'operation'    VALUE 'DELETE',
            'modifiedDate' VALUE v_ts,
            'modifiedBy'   VALUE COALESCE(:OLD.MODIFIED_BY, :OLD.CREATED_BY),
            'data'         VALUE JSON_OBJECT(
                'dpId'           VALUE :OLD.SCOPE_ID,
                'subscriptionId' VALUE COALESCE(v_sub_id, ''),
                'region'         VALUE :OLD.REGION
                NULL ON NULL
            )
            NULL ON NULL
        )
    FROM DUAL;
END;
/

---------------------------------------------------------------------------
-- PCP-24510: Maintenance status table for read-only mode management.
-- Mirrors Postgres 24-up.sql: cp_maintenance_status / archive_cp_maintenance_status.
-- MODIFIED_TIME is a Unix epoch (BIGINT → NUMBER(20)).
-- SEQ uses Oracle 12c+ identity column syntax in place of Postgres BIGSERIAL.
---------------------------------------------------------------------------
-- Database schema changes for CP Database Maintenance Mode
-- System-level table to store CP maintenance mode state (no tenant concept, single row)
BEGIN
  EXECUTE IMMEDIATE q'~
CREATE TABLE CP_MAINTENANCE_STATUS (
    ID                   VARCHAR2(36)  DEFAULT 'platform' NOT NULL,
    STATUS               VARCHAR2(50)  DEFAULT 'ACTIVE' NOT NULL,
    STATUS_DISPLAY_NAME  VARCHAR2(255),
    MODIFIED_BY          VARCHAR2(255),
    MODIFIED_TIME        NUMBER(20),
    MAINTENANCE_MESSAGE  VARCHAR2(500),
    NOTICE               VARCHAR2(500),
    CONSTRAINT CP_MAINTENANCE_STATUS_PKEY PRIMARY KEY (ID)
)
~';
EXCEPTION WHEN OTHERS THEN IF SQLCODE != -955 THEN RAISE; END IF;
END;
/

-- Seed the single system-wide row.
-- ROUND((CAST(SYS_EXTRACT_UTC(SYSTIMESTAMP) AS DATE) - DATE '1970-01-01') * 86400) is the
-- Oracle equivalent of EXTRACT(EPOCH FROM NOW())::BIGINT used in the Postgres migration: a
-- true UTC epoch. SYSDATE would be the DB host's local wall clock, off by its UTC offset.
-- Guarded with NOT EXISTS so a re-run leaves the live row (possibly in MAINTENANCE) alone.
INSERT INTO CP_MAINTENANCE_STATUS (ID, STATUS, STATUS_DISPLAY_NAME, MODIFIED_BY, MODIFIED_TIME, MAINTENANCE_MESSAGE)
SELECT 'platform', 'ACTIVE', 'Active', 'system',
        ROUND((CAST(SYS_EXTRACT_UTC(SYSTIMESTAMP) AS DATE) - DATE '1970-01-01') * 86400),
        'TIBCO Control Plane is currently in Read-Only maintenance mode.'
FROM DUAL
WHERE NOT EXISTS (SELECT 1 FROM CP_MAINTENANCE_STATUS WHERE ID = 'platform');

-- Append-only audit log; one row per activation/deactivation event.
-- SEQ is an identity column (Oracle 12c+) replacing Postgres BIGSERIAL.
BEGIN
  EXECUTE IMMEDIATE q'~
CREATE TABLE ARCHIVE_CP_MAINTENANCE_STATUS (
    SEQ                  NUMBER(20)    GENERATED BY DEFAULT ON NULL AS IDENTITY NOT NULL,
    ID                   VARCHAR2(36)  NOT NULL,
    MODIFIED_TIME        NUMBER(20)    NOT NULL,
    STATUS               VARCHAR2(50)  NOT NULL,
    STATUS_DISPLAY_NAME  VARCHAR2(255),
    MODIFIED_BY          VARCHAR2(255),
    MAINTENANCE_MESSAGE  VARCHAR2(500),
    NOTICE               VARCHAR2(500),
    CONSTRAINT ARCHIVE_CP_MAINTENANCE_STATUS_PKEY PRIMARY KEY (SEQ),
    CONSTRAINT ARCHIVE_CP_MAINTENANCE_STATUS_FKEY FOREIGN KEY (ID) REFERENCES CP_MAINTENANCE_STATUS (ID)
)
~';
EXCEPTION WHEN OTHERS THEN IF SQLCODE != -955 THEN RAISE; END IF;
END;
/

---------------------------------------------------------------------------
-- PCP-19871 / PCP-20413: Monitoring service merge — new columns and tables.
-- Mirrors Postgres 24-up.sql SECTION 1 (ALTER TABLE) and SECTIONS 2-3 (new tables).
--
-- Type-mapping decisions (see PORTING CONTRACT for full rationale):
--   BIGINT       -> NUMBER(19)
--   TEXT         -> CLOB
--   BOOLEAN      -> NUMBER(1); DEFAULT false -> DEFAULT 0
--   NUMERIC      -> NUMBER
--   DATE         -> DATE  (Oracle DATE carries a time component; the application
--                          always stores midnight so PK uniqueness is unaffected)
--   TIMESTAMPTZ  -> TIMESTAMP WITH TIME ZONE; DEFAULT NOW() -> DEFAULT SYSTIMESTAMP
--   VARCHAR(n)   -> VARCHAR2(n CHAR)
--   VARCHAR      (unbounded) -> VARCHAR2(255 CHAR) for PK columns (index key limit);
--                               VARCHAR2(4000 CHAR) for non-PK columns (contract note 3)
--   jsonb        -> CLOB CHECK (col IS JSON)
--   ORA-01430    column already exists — silenced in every ALTER wrapper below
---------------------------------------------------------------------------

-- ============================================================================
-- ALTER existing V3 tables: add monitoring columns
-- ============================================================================

-- V3_DATA_PLANES and V3_CAPABILITY_INSTANCES: their monitoring columns are added right after
-- each table's CREATE (2.9a, 2.31a), not here. The view in 4.10 and the column-scoped triggers in
-- section 5 name them, and both come long before this point in the file.

-- V3_RESOURCE_INSTANCES
BEGIN EXECUTE IMMEDIATE 'ALTER TABLE V3_RESOURCE_INSTANCES ADD MON_LAST_STATUS_UPDATED NUMBER(19)';
EXCEPTION WHEN OTHERS THEN IF SQLCODE != -1430 THEN RAISE; END IF;
END;
/
BEGIN EXECUTE IMMEDIATE 'ALTER TABLE V3_RESOURCE_INSTANCES ADD MON_MESSAGE CLOB';
EXCEPTION WHEN OTHERS THEN IF SQLCODE != -1430 THEN RAISE; END IF;
END;
/

-- ============================================================================
-- New monitoring tables
-- ============================================================================

-- PCP-20702: Async materialized-view refresh queue.
-- VIEW_ID and STATUS are in the PK so they must be VARCHAR2 (CLOB is ineligible for indexes).
-- TIMESTAMPTZ NOT NULL DEFAULT NOW() -> TIMESTAMP WITH TIME ZONE DEFAULT SYSTIMESTAMP NOT NULL.
-- Oracle requires DEFAULT before NOT NULL; reversing the order raises ORA-00907.
BEGIN
  EXECUTE IMMEDIATE q'~
CREATE TABLE V3_MV_REFRESH_QUEUE (
    VIEW_ID    VARCHAR2(255 CHAR)                            NOT NULL,
    STATUS     VARCHAR2(50 CHAR)         DEFAULT 'PENDING'   NOT NULL,
    CREATED_AT TIMESTAMP WITH TIME ZONE  DEFAULT SYSTIMESTAMP NOT NULL,
    UPDATED_AT TIMESTAMP WITH TIME ZONE  DEFAULT SYSTIMESTAMP NOT NULL,
    CONSTRAINT V3_MV_REFRESH_QUEUE_PKEY       PRIMARY KEY (VIEW_ID, STATUS),
    CONSTRAINT V3_MV_REFRESH_QUEUE_STATUS_CHK CHECK (STATUS IN ('PENDING', 'PROCESSING'))
)
~';
EXCEPTION WHEN OTHERS THEN IF SQLCODE != -955 THEN RAISE; END IF;
END;
/

BEGIN
  EXECUTE IMMEDIATE q'~
CREATE INDEX IDX_MV_REFRESH_QUEUE_STATUS_CREATED
    ON V3_MV_REFRESH_QUEUE (STATUS, CREATED_AT)
~';
EXCEPTION WHEN OTHERS THEN IF SQLCODE != -955 THEN RAISE; END IF;
END;
/

-- V3_CAPABILITY_INSTANCE_SERVICES_STATUS
-- FK to V3_CAPABILITY_INSTANCES omitted (test-fixture deviation; see Postgres 24-up.sql header).
-- NAME and CAPABILITY_INSTANCE_ID are in the PK -> VARCHAR2.
-- MESSAGE TEXT -> CLOB. LAST_UPDATED INT -> NUMBER(10).
BEGIN
  EXECUTE IMMEDIATE q'~
CREATE TABLE V3_CAPABILITY_INSTANCE_SERVICES_STATUS (
    NAME                   VARCHAR2(50 CHAR),
    CAPABILITY_INSTANCE_ID VARCHAR2(255 CHAR),
    STATUS                 VARCHAR2(16 CHAR),
    LAST_UPDATED           NUMBER(10),
    MESSAGE                CLOB,
    CONSTRAINT V3_CAP_INST_SVC_STATUS_PKEY PRIMARY KEY (NAME, CAPABILITY_INSTANCE_ID)
)
~';
EXCEPTION WHEN OTHERS THEN IF SQLCODE != -955 THEN RAISE; END IF;
END;
/

-- V3_HOMEPAGE_METRICS
-- HISTORY jsonb -> CLOB CHECK (HISTORY IS JSON). LAST_UPDATED INT -> NUMBER(10).
-- All PK columns are VARCHAR2(50 CHAR).
BEGIN
  EXECUTE IMMEDIATE q'~
CREATE TABLE V3_HOMEPAGE_METRICS (
    SUBSCRIPTION_ID VARCHAR2(50 CHAR),
    CAPABILITY_ID   VARCHAR2(50 CHAR),
    METRIC_ID       VARCHAR2(50 CHAR),
    REGION          VARCHAR2(50 CHAR),
    HOST_CLOUD_TYPE VARCHAR2(50 CHAR),
    HISTORY         CLOB  CHECK (HISTORY IS JSON),
    LAST_UPDATED    NUMBER(10),
    CONSTRAINT V3_HOMEPAGE_METRICS_PKEY
        PRIMARY KEY (SUBSCRIPTION_ID, METRIC_ID, CAPABILITY_ID, REGION, HOST_CLOUD_TYPE)
)
~';
EXCEPTION WHEN OTHERS THEN IF SQLCODE != -955 THEN RAISE; END IF;
END;
/

-- V3_TELEMETRY_RUNNING_APP_INSTANCES
-- PK columns (DATAPLANE_ID, APP_ID) use VARCHAR2(255 CHAR) to stay within Oracle's
-- index key length limit. Non-PK string columns use VARCHAR2(4000 CHAR).
-- NUMERIC -> NUMBER. DATED DATE -> NUMBER (epoch seconds, Oracle does not coerce int to DATE).
BEGIN
  EXECUTE IMMEDIATE q'~
CREATE TABLE V3_TELEMETRY_RUNNING_APP_INSTANCES (
    DATAPLANE_ID    VARCHAR2(255 CHAR),
    SUBSCRIPTION_ID VARCHAR2(255 CHAR),
    APP_ID          VARCHAR2(255 CHAR),
    CAPABILITY_ID   VARCHAR2(255 CHAR),
    CONNECTORS      VARCHAR2(4000 CHAR),
    TAGS            VARCHAR2(4000 CHAR),
    RAI             NUMBER,
    DATED           NUMBER,
    CONSTRAINT V3_TELEMETRY_RAI_PKEY PRIMARY KEY (DATAPLANE_ID, APP_ID, DATED)
)
~';
EXCEPTION WHEN OTHERS THEN IF SQLCODE != -955 THEN RAISE; END IF;
END;
/

-- V3_TELEMETRY_CLIENT_CONNECTIONS
BEGIN
  EXECUTE IMMEDIATE q'~
CREATE TABLE V3_TELEMETRY_CLIENT_CONNECTIONS (
    DATAPLANE_ID           VARCHAR2(255 CHAR),
    SUBSCRIPTION_ID        VARCHAR2(255 CHAR),
    CAPABILITY_ID          VARCHAR2(255 CHAR),
    CAPABILITY_INSTANCE_ID VARCHAR2(255 CHAR),
    CONNECTIONS            NUMBER,
    DATED                  NUMBER,
    CONSTRAINT V3_TELEMETRY_CONN_PKEY
        PRIMARY KEY (DATAPLANE_ID, CAPABILITY_ID, CAPABILITY_INSTANCE_ID, DATED)
)
~';
EXCEPTION WHEN OTHERS THEN IF SQLCODE != -955 THEN RAISE; END IF;
END;
/

-- V3_TELEMETRY_ADAPTERS
BEGIN
  EXECUTE IMMEDIATE q'~
CREATE TABLE V3_TELEMETRY_ADAPTERS (
    DATAPLANE_ID    VARCHAR2(255 CHAR),
    SUBSCRIPTION_ID VARCHAR2(255 CHAR),
    CAPABILITY_ID   VARCHAR2(255 CHAR),
    ADAPTERS        VARCHAR2(4000 CHAR),
    DATED           NUMBER,
    CONSTRAINT V3_TELEMETRY_ADAPTERS_PKEY PRIMARY KEY (DATAPLANE_ID, CAPABILITY_ID, DATED)
)
~';
EXCEPTION WHEN OTHERS THEN IF SQLCODE != -955 THEN RAISE; END IF;
END;
/

-- V3_TELEMETRY_PROCESSORS
BEGIN
  EXECUTE IMMEDIATE q'~
CREATE TABLE V3_TELEMETRY_PROCESSORS (
    DATAPLANE_ID    VARCHAR2(255 CHAR),
    SUBSCRIPTION_ID VARCHAR2(255 CHAR),
    CAPABILITY_ID   VARCHAR2(255 CHAR),
    AGENT_IP        VARCHAR2(255 CHAR),
    PROCESSORS      NUMBER,
    DATED           NUMBER,
    CONSTRAINT V3_TELEMETRY_PROCESSORS_PKEY
        PRIMARY KEY (DATAPLANE_ID, AGENT_IP, CAPABILITY_ID, DATED)
)
~';
EXCEPTION WHEN OTHERS THEN IF SQLCODE != -955 THEN RAISE; END IF;
END;
/

---------------------------------------------------------------------------
-- Port of the Postgres 26-up migration-time diagnostic. Read-only and
-- non-fatal: on a re-apply over an existing schema it reports the
-- (rule, receiver) pairings the new receiver tenant guard in
-- V3_VIEW_ALERT_RULE_WITH_EMAIL_RECEIVER excludes, so an operator sees them
-- once. On a greenfield schema there are no rows and it prints nothing.
---------------------------------------------------------------------------
SET SERVEROUTPUT ON
DECLARE
  excluded_pairings NUMBER;
  affected_rules    NUMBER;
BEGIN
  SELECT COUNT(*), COUNT(DISTINCT AR.RESOURCE_INSTANCE_ID)
    INTO excluded_pairings, affected_rules
    FROM V3_RESOURCE_INSTANCES AR
    JOIN V3_ALERT_RULES_TO_RECEIVERS ARR ON AR.RESOURCE_INSTANCE_ID = ARR.RULE_ID
    JOIN V3_RESOURCE_INSTANCES ER ON ARR.RECEIVER_ID = ER.RESOURCE_INSTANCE_ID
   WHERE AR.RESOURCE_ID = 'ALERT_RULE'
     AND ER.RESOURCE_ID IN ('EMAIL_RECEIVER', 'WEBHOOK_RECEIVER')
     AND (ER.SCOPE IS NULL OR ER.SCOPE <> 'SUBSCRIPTION'
          OR ER.SCOPE_ID IS NULL OR AR.SCOPE_ID IS NULL OR ER.SCOPE_ID <> AR.SCOPE_ID);
  IF excluded_pairings > 0 THEN
    DBMS_OUTPUT.PUT_LINE('WARNING: the receiver tenant guard excludes ' || excluded_pairings
      || ' (rule, receiver) pairing(s) across ' || affected_rules || ' rule(s). Each is either a'
      || ' cross-subscription mapping the guard is meant to stop, or a rule that will disappear from'
      || ' the Alerts list.');
  END IF;
END;
/

---------------------------------------------------------------------------
-- 26-up tail additions, folded in from the Postgres 26-up tail (O11Y BW5
-- Transactions resources + PCP-28281). Placed after all object creation and
-- before the invalid-object gate, mirroring Postgres where these are the last
-- statements before the schema-version stamp.
--
--   * Four O11Y LogsServer BW5 Transactions proxy/exporter resources (ES + OS).
--     Postgres text[] host-cloud lists become JSON arrays and ON CONFLICT DO
--     NOTHING becomes MERGE ... WHEN NOT MATCHED, as for every other seed row.
--   * The two DELETEs remove the earlier LOGS_*_PM_BW5_* ids these replace.
--   * PCP-28281 BCCE display-name rename, a plain UPDATE: the greenfield seed in
--     section 6 inserts the old name, and this converges greenfield and an
--     existing install on 'BusinessConnect (Container)'.
---------------------------------------------------------------------------
MERGE INTO V3_RESOURCES T
USING DUAL ON (T.RESOURCE_ID = 'LOGS_PRX_BW5TRANSACTIONS_ES' AND T.RESOURCE_LEVEL = 'PLATFORM' AND T.TYPE = 'logsProxyBW5Transactions')
WHEN NOT MATCHED THEN
  INSERT (RESOURCE_ID, NAME, DESCRIPTION, TYPE, RESOURCE_METADATA, RESOURCE_LEVEL, HOST_CLOUD_TYPE)
  VALUES ('LOGS_PRX_BW5TRANSACTIONS_ES',
            'Observability LogsServer Proxy BW5 Transactions Resources',
            'Observability LogsServer Proxy Resources',
            'logsProxyBW5Transactions',
            TO_CLOB('{"fields":[{"key":"LogsServer Proxy BW5 Transactions ElasticSearch","name":"LogsServer Proxy BW5 Transactions","value":{"elasticSearch":{"name":"logsProxyBW5TransactionsElasticSearch","type":"logsServer","label":"ElasticSearch","fields":[{"key":"config.proxy.bw5Transactions.elasticSearch.logIndex","name":"LogsServer ElasticSearch Proxy BW5 Transactions Log Index","dataType":"string","required":true},{"key":"config.proxy.bw5Transactions.enabled","name":"LogsServer ElasticSearch Proxy BW5 Transactions Enabled","value":true,"dataType":"boolean","required":true},{"key":"config.proxy.bw5Transactions.kind","name":"LogsServer ElasticSearch Proxy BW5 Transactions kind","value":"elasticSearch","dataType":"string","required":true},{"key":"config.proxy.bw5Transactions.elasticSearch.endpoint","name":"LogsServer ElasticSearch Proxy BW5 Transactions Endpoint","dataType":"string","required":true},{"key":"config.proxy.bw5Transactions.elasticSearch.username","name":"LogsServer ElasticSearch Proxy BW5 Transactions Username","dataType":"string","required":false},{"key":"secret.proxy.bw5Transactions.elasticSearch.password","name":"LogsServer ElasticSearch Proxy BW5 Transactions Password","dataType":"string","required":false},{"key":"secret.proxy.bw5Transactions.elasticSearch.headers","name":"LogsServer ElasticSearch Proxy BW5 Transactions Headers","dataType":"map","required":false}],"allowMultipleInstances":false}},"dataType":"map","required":false,"configVersion":"1.3.0"}]}'),
            'PLATFORM',
            '["aws","azure","control-tower"]');
MERGE INTO V3_RESOURCES T
USING DUAL ON (T.RESOURCE_ID = 'LOGS_PRX_BW5TRANSACTIONS_OS' AND T.RESOURCE_LEVEL = 'PLATFORM' AND T.TYPE = 'logsProxyBW5Transactions')
WHEN NOT MATCHED THEN
  INSERT (RESOURCE_ID, NAME, DESCRIPTION, TYPE, RESOURCE_METADATA, RESOURCE_LEVEL, HOST_CLOUD_TYPE)
  VALUES ('LOGS_PRX_BW5TRANSACTIONS_OS',
            'Observability LogsServer Proxy BW5 Transactions Resources',
            'Observability LogsServer Proxy Resources',
            'logsProxyBW5Transactions',
            TO_CLOB('{"fields":[{"key":"LogsServer Proxy BW5 Transactions OpenSearch","name":"LogsServer Proxy BW5 Transactions","value":{"openSearch":{"name":"logsProxyBW5TransactionsOpenSearch","type":"logsServer","label":"OpenSearch","fields":[{"key":"config.proxy.bw5Transactions.openSearch.logIndex","name":"LogsServer OpenSearch Proxy BW5 Transactions Log Index","dataType":"string","required":true},{"key":"config.proxy.bw5Transactions.enabled","name":"LogsServer OpenSearch Proxy BW5 Transactions Enabled","value":true,"dataType":"boolean","required":true},{"key":"config.proxy.bw5Transactions.kind","name":"LogsServer OpenSearch Proxy BW5 Transactions kind","value":"openSearch","dataType":"string","required":true},{"key":"config.proxy.bw5Transactions.openSearch.endpoint","name":"LogsServer OpenSearch Proxy BW5 Transactions Endpoint","dataType":"string","required":true},{"key":"config.proxy.bw5Transactions.openSearch.username","name":"LogsServer OpenSearch Proxy BW5 Transactions Username","dataType":"string","required":false},{"key":"secret.proxy.bw5Transactions.openSearch.password","name":"LogsServer OpenSearch Proxy BW5 Transactions Password","dataType":"string","required":false},{"key":"secret.proxy.bw5Transactions.openSearch.headers","name":"LogsServer OpenSearch Proxy BW5 Transactions Headers","dataType":"map","required":false}],"allowMultipleInstances":false}},"dataType":"map","required":false,"configVersion":"1.3.0"}]}'),
            'PLATFORM',
            '["aws","azure","control-tower"]');
MERGE INTO V3_RESOURCES T
USING DUAL ON (T.RESOURCE_ID = 'LOGS_EXP_BW5TRANSACTIONS_ES' AND T.RESOURCE_LEVEL = 'PLATFORM' AND T.TYPE = 'logsExporterBW5Transactions')
WHEN NOT MATCHED THEN
  INSERT (RESOURCE_ID, NAME, DESCRIPTION, TYPE, RESOURCE_METADATA, RESOURCE_LEVEL, HOST_CLOUD_TYPE)
  VALUES ('LOGS_EXP_BW5TRANSACTIONS_ES',
            'Observability LogsServer Exporter BW5 Transactions Resources',
            'Observability LogsServer Exporter Resources',
            'logsExporterBW5Transactions',
            TO_CLOB('{"fields":[{"key":"LogsServer Exporter BW5 Transactions ElasticSearch","name":"LogsServer Exporter BW5 Transactions ElasticSearch","value":{"elasticSearch":{"name":"logsExporterBW5TransactionsElasticSearch","type":"logsServer","label":"ElasticSearch","fields":[{"key":"config.exporter.bw5Transactions.elasticSearch.logIndex","name":"LogsServer ElasticSearch Exporter BW5 Transactions Log Index","dataType":"string","required":true},{"key":"config.exporter.bw5Transactions.enabled","name":"LogsServer ElasticSearch Exporter BW5 Transactions Enabled","value":true,"dataType":"boolean","required":true},{"key":"config.exporter.bw5Transactions.kind","name":"LogsServer ElasticSearch Exporter BW5 Transactions kind","value":"elasticSearch","dataType":"string","required":true},{"key":"config.exporter.bw5Transactions.elasticSearch.endpoint","name":"LogsServer ElasticSearch Exporter BW5 Transactions Endpoint","dataType":"string","required":true},{"key":"config.exporter.bw5Transactions.elasticSearch.username","name":"LogsServer ElasticSearch Exporter BW5 Transactions Username","dataType":"string","required":false},{"key":"secret.exporter.bw5Transactions.elasticSearch.password","name":"LogsServer ElasticSearch Exporter BW5 Transactions Password","dataType":"string","required":false},{"key":"secret.exporter.bw5Transactions.elasticSearch.headers","name":"LogsServer ElasticSearch Exporter BW5 Transactions Headers","dataType":"map","required":false}],"allowMultipleInstances":false}},"dataType":"map","required":false,"configVersion":"1.3.0"}]}'),
            'PLATFORM',
            '["aws","azure","control-tower"]');
MERGE INTO V3_RESOURCES T
USING DUAL ON (T.RESOURCE_ID = 'LOGS_EXP_BW5TRANSACTIONS_OS' AND T.RESOURCE_LEVEL = 'PLATFORM' AND T.TYPE = 'logsExporterBW5Transactions')
WHEN NOT MATCHED THEN
  INSERT (RESOURCE_ID, NAME, DESCRIPTION, TYPE, RESOURCE_METADATA, RESOURCE_LEVEL, HOST_CLOUD_TYPE)
  VALUES ('LOGS_EXP_BW5TRANSACTIONS_OS',
            'Observability LogsServer Exporter BW5 Transactions Resources',
            'Observability LogsServer Exporter Resources',
            'logsExporterBW5Transactions',
            TO_CLOB('{"fields":[{"key":"LogsServer Exporter BW5 Transactions OpenSearch","name":"LogsServer Exporter BW5 Transactions OpenSearch","value":{"openSearch":{"name":"logsExporterBW5TransactionsOpenSearch","type":"logsServer","label":"OpenSearch","fields":[{"key":"config.exporter.bw5Transactions.openSearch.logIndex","name":"LogsServer OpenSearch Exporter BW5 Transactions Log Index","dataType":"string","required":true},{"key":"config.exporter.bw5Transactions.enabled","name":"LogsServer OpenSearch Exporter BW5 Transactions Enabled","value":true,"dataType":"boolean","required":true},{"key":"config.exporter.bw5Transactions.kind","name":"LogsServer OpenSearch Exporter BW5 Transactions kind","value":"openSearch","dataType":"string","required":true},{"key":"config.exporter.bw5Transactions.openSearch.endpoint","name":"LogsServer OpenSearch Exporter BW5 Transactions Endpoint","dataType":"string","required":true},{"key":"config.exporter.bw5Transactions.openSearch.username","name":"LogsServer OpenSearch Exporter BW5 Transactions Username","dataType":"string","required":false},{"key":"secret.exporter.bw5Transactions.openSearch.password","name":"LogsServer OpenSearch Exporter BW5 Transactions Password","dataType":"string","required":false},{"key":"secret.exporter.bw5Transactions.openSearch.headers","name":"LogsServer OpenSearch Exporter BW5 Transactions Headers","dataType":"map","required":false}],"allowMultipleInstances":false}},"dataType":"map","required":false,"configVersion":"1.3.0"}]}'),
            'PLATFORM',
            '["aws","azure","control-tower"]');
MERGE INTO V3_RESOURCES T
USING DUAL ON (T.RESOURCE_ID = 'CONTAINERREGISTRY' AND T.RESOURCE_LEVEL = 'PLATFORM' AND T.TYPE = 'Container Registry')
WHEN NOT MATCHED THEN
  INSERT (RESOURCE_ID, NAME, DESCRIPTION, TYPE, RESOURCE_METADATA, RESOURCE_LEVEL, HOST_CLOUD_TYPE)
  VALUES ('CONTAINERREGISTRY',
            'Container Registry',
            'Container image registry for a subscription or data plane',
            'Container Registry',
            TO_CLOB('{"default":false,"readOnly":false,"fields":[{"key":"url","name":"Registry URL","order":1,"regex":"","dataType":"string","required":true,"fieldType":"text","maxLength":"255"},{"key":"repository","name":"Repository","order":2,"regex":"","dataType":"string","required":true,"fieldType":"text","maxLength":"255"},{"key":"username","name":"Username","order":3,"regex":"","dataType":"string","required":false,"fieldType":"text","maxLength":"255"},{"key":"password","name":"Password","order":4,"regex":"","dataType":"string","required":false,"fieldType":"password","maxLength":"255"},{"key":"secret","name":"Image Pull Secret","order":5,"regex":"","dataType":"string","required":false,"fieldType":"text","maxLength":"255"},{"key":"authType","name":"Auth Type","order":6,"regex":"","dataType":"string","required":false,"fieldType":"text","maxLength":"32"}]}'),
            'PLATFORM',
            '["k8s","control-tower"]');
-- Remove the BW5 Transactions resources added earlier in this version under their old ids
DELETE FROM V3_RESOURCE_INSTANCES WHERE RESOURCE_ID IN ('LOGS_PRX_PM_BW5_ES','LOGS_PRX_PM_BW5_OS','LOGS_EXP_PM_BW5_ES','LOGS_EXP_PM_BW5_OS');
DELETE FROM V3_RESOURCES WHERE RESOURCE_ID IN ('LOGS_PRX_PM_BW5_ES','LOGS_PRX_PM_BW5_OS','LOGS_EXP_PM_BW5_ES','LOGS_EXP_PM_BW5_OS') AND RESOURCE_LEVEL = 'PLATFORM';

-- PCP-28281: rename BCCE capability metadata to the agreed product name.
UPDATE V3_CAPABILITY_METADATA
   SET DISPLAY_NAME = 'BusinessConnect (Container)',
       DESCRIPTION  = 'BusinessConnect (Container), a containerized runtime for deploying and managing TIBCO BusinessConnect'
 WHERE CAPABILITY_ID = 'BCCE';

---------------------------------------------------------------------------
-- PCP-22347 / PCP-21269 / PCP-24730 migration for EXISTING installs. The greenfield
-- ALERT_RULE / alerts_rule seed above already carries actions, the email template
-- fields and sa_id; a schema built by an earlier 26-up seeded alerts_rule without
-- them, so refresh its metadata here. Guarded on the last-added key (sa_id) so it
-- runs once and a re-run is a no-op. Mirrors the Postgres guarded jsonb_set UPDATEs,
-- which append all four keys together. (alert_rule_custom is new on Oracle, so its
-- seed MERGE above fully covers it; no existing-install step is needed.)
---------------------------------------------------------------------------
UPDATE V3_RESOURCES
   SET RESOURCE_METADATA = TO_CLOB('{"fields": [{"key": "enabled", "name": "Enabled", "value": true, "dataType": "boolean", "required": true}, {"key": "timeIntervalForSituationToPersist", "name": "Time Interval For Situation To Persist", "value": true, "dataType": "string", "required": true}, {"key": "evaluationInterval", "name": "Evaluation Interval", "dataType": "string", "required": true}, {"key": "thresholdValue", "name": "Threshold Value", "dataType": "string", "required": true}, {"key": "severity", "name": "Severity", "dataType": "string", "required": true}, {"key": "summary", "name": "Summary", "dataType": "string", "required": false}, {"key": "capability", "name": "Capability", "dataType": "string", "required": true}, {"key": "ruleCategory", "name": "Rule Category", "dataType": "string", "required": true}, {"key": "operator", "name": "Operator", "dataType": "string", "required": true}, {"key": "dpId", "name": "Dataplane Id", "dataType": "string", "required": true}, {"key": "description", "name": "Description", "dataType": "string", "required": false}, {"key": "apps", "name": "App Ids", "dataType": "array", "required": false}, {"key": "actions", "name": "Actions", "dataType": "array", "required": false}, {"key": "emailSubjectTemplate", "name": "Email Subject Template", "dataType": "string", "required": false}, {"key": "emailBodyTemplate", "name": "Email Body Template", "dataType": "string", "required": false}, {"key": "sa_id", "name": "Service Account Id", "dataType": "string", "required": false}]}')
 WHERE RESOURCE_ID = 'ALERT_RULE' AND RESOURCE_LEVEL = 'PLATFORM' AND TYPE = 'alerts_rule'
   AND NOT JSON_EXISTS(RESOURCE_METADATA, '$.fields[*]?(@.key == "sa_id")');

---------------------------------------------------------------------------
-- PCP-22606 / PCP-22665 migration for EXISTING installs. The greenfield CREATE
-- TABLEs above already build the final state (V3_ALERT_RULES_TO_APPS absent;
-- V3_APPS / V3_ARCHIVED_APPS keyed on the composite (APP_ID, DP_ID,
-- CAPABILITY_INSTANCE_ID)). A schema created by an earlier 26-up still carries
-- the single-column PK and the retired table, so migrate it here. Every step is
-- guarded: on a greenfield schema - already in the target state - each is a
-- no-op, and a re-run never fails.
--
-- app_id (bwce-<namespace>-<appname>) is NOT unique across data planes, and one
-- capability_id can have several instances on one data plane, so the identity of
-- an app is the composite key. V3_ALERT_RULES_TO_APPS is unused (no reader/writer
-- in any service) and its APP_ID FK is the only thing referencing V3_APPS(APP_ID)
-- - dropping it clears the one blocker to widening the PK. Mirrors Postgres
-- 24-up.sql (PCP-22606 / PCP-22665).
---------------------------------------------------------------------------
-- 1) Retire V3_ALERT_RULES_TO_APPS (drops ALERT_RULES_TO_APPS_FK1 with it).
BEGIN
  EXECUTE IMMEDIATE 'DROP TABLE V3_ALERT_RULES_TO_APPS CASCADE CONSTRAINTS';
EXCEPTION WHEN OTHERS THEN IF SQLCODE != -942 THEN RAISE; END IF;
END;
/
-- 2) Widen V3_APPS PK to the composite, only while it is still single-column.
DECLARE
  n NUMBER;
BEGIN
  SELECT COUNT(*) INTO n FROM USER_CONS_COLUMNS
   WHERE CONSTRAINT_NAME = 'V3_APPS_PKEY' AND TABLE_NAME = 'V3_APPS';
  IF n = 1 THEN
    EXECUTE IMMEDIATE 'ALTER TABLE V3_APPS DROP CONSTRAINT V3_APPS_PKEY';
    EXECUTE IMMEDIATE 'ALTER TABLE V3_APPS ADD CONSTRAINT V3_APPS_PKEY PRIMARY KEY (APP_ID, DP_ID, CAPABILITY_INSTANCE_ID)';
  END IF;
END;
/
-- 3) Same widening for V3_ARCHIVED_APPS.
DECLARE
  n NUMBER;
BEGIN
  SELECT COUNT(*) INTO n FROM USER_CONS_COLUMNS
   WHERE CONSTRAINT_NAME = 'V3_ARCHIVED_APPS_PKEY' AND TABLE_NAME = 'V3_ARCHIVED_APPS';
  IF n = 1 THEN
    EXECUTE IMMEDIATE 'ALTER TABLE V3_ARCHIVED_APPS DROP CONSTRAINT V3_ARCHIVED_APPS_PKEY';
    EXECUTE IMMEDIATE 'ALTER TABLE V3_ARCHIVED_APPS ADD CONSTRAINT V3_ARCHIVED_APPS_PKEY PRIMARY KEY (APP_ID, DP_ID, CAPABILITY_INSTANCE_ID)';
  END IF;
END;
/

---------------------------------------------------------------------------
-- PCP-10543 decommission for EXISTING installs. The raw-subscription / raw-user
-- feature was removed in Postgres 25-up; sections 2.13, 2.14, 2.22 and 2.23 above
-- no longer create these tables. A schema built by an earlier 26-up still carries
-- them, so drop them here - CASCADE CONSTRAINTS also removes their triggers and
-- V2_RAW_SUBSCRIPTIONS's FK to V2_EXTERNAL_ACCOUNT_TYPES. Guarded: ORA-00942 on a
-- greenfield schema is a no-op and a re-run never fails. Mirrors Postgres 25-up.sql.
---------------------------------------------------------------------------
BEGIN
  EXECUTE IMMEDIATE 'DROP TABLE V2_RAW_SUBSCRIPTIONS CASCADE CONSTRAINTS';
EXCEPTION WHEN OTHERS THEN IF SQLCODE != -942 THEN RAISE; END IF;
END;
/
BEGIN
  EXECUTE IMMEDIATE 'DROP TABLE V2_RAW_USERS CASCADE CONSTRAINTS';
EXCEPTION WHEN OTHERS THEN IF SQLCODE != -942 THEN RAISE; END IF;
END;
/
BEGIN
  EXECUTE IMMEDIATE 'DROP TABLE V2_ARCHIVED_RAW_SUBSCRIPTIONS CASCADE CONSTRAINTS';
EXCEPTION WHEN OTHERS THEN IF SQLCODE != -942 THEN RAISE; END IF;
END;
/
BEGIN
  EXECUTE IMMEDIATE 'DROP TABLE V2_ARCHIVED_RAW_USERS CASCADE CONSTRAINTS';
EXCEPTION WHEN OTHERS THEN IF SQLCODE != -942 THEN RAISE; END IF;
END;
/

---------------------------------------------------------------------------
-- More 26-up tail additions, folded in from the end of Postgres 26-up (CIndex CDC
-- removal and the alb ingress controller). Placed with the other
-- existing-install migrations, before the invalid-object gate.
--
-- CIndex CDC removal. Sections 2.47 and 5 no longer create the CIndex audit
-- table or its triggers; a schema an earlier baseline built still carries them.
-- The five Z_V2_CINDEX_AUDIT_* triggers sit on the UTD tables and write into the
-- audit table, so they go first: dropping the table alone would leave them
-- INVALID, and the gate below would then refuse the stamp. Dropping the table
-- takes its own UPDATE_LAST_MODIFIED_TIMESTAMP trigger with it. Each DROP is
-- guarded (ORA-04080 / ORA-00942), so a greenfield run and a re-run are no-ops.
-- Postgres also drops Z_V2_CINDEX_AUDIT_USERS_UPDATE_DELETE and the three
-- Z_V2_CINDEX_ACCOUNT_USER_ROLES_* triggers; their CREATEs are commented out in
-- Postgres 1-up and were never ported here, so there is nothing to drop.
---------------------------------------------------------------------------
BEGIN
  FOR t IN (SELECT COLUMN_VALUE AS NAME FROM TABLE(SYS.ODCIVARCHAR2LIST(
              'Z_V2_CINDEX_AUDIT_ACCOUNTS',
              'Z_V2_CINDEX_AUDIT_EXTERNAL_ACCOUNTS',
              'Z_V2_CINDEX_AUDIT_SUBSCRIPTIONS',
              'Z_V2_CINDEX_AUDIT_TENANTS',
              'Z_V2_CINDEX_AUDIT_TENANT_PLANS'))) LOOP
    BEGIN
      EXECUTE IMMEDIATE 'DROP TRIGGER ' || t.NAME;
    EXCEPTION WHEN OTHERS THEN IF SQLCODE != -4080 THEN RAISE; END IF;
    END;
  END LOOP;
END;
/
BEGIN
  EXECUTE IMMEDIATE 'DROP TABLE TSCUTDB_AUDIT_V2_CINDEX_UTD_AUDIT CASCADE CONSTRAINTS';
EXCEPTION WHEN OTHERS THEN IF SQLCODE != -942 THEN RAISE; END IF;
END;
/

-- alb (AWS Load Balancer Controller) in the INGRESS controller enum, for an
-- EXISTING install. The section 6 seed already carries it, but that MERGE only
-- inserts a missing row. Guarded on the value itself, so it runs once, a re-run
-- is a no-op, and a row that already lists alb is never rewritten. Postgres
-- 26-up.sql sets the same field spec.
UPDATE V3_RESOURCES
   SET RESOURCE_METADATA = TO_CLOB('{"fields": [{"key": "ingressController", "enum": ["nginx", "kong", "traefik", "openshiftRouter", "haProxy", "alb"], "name": "Ingress Controller", "dataType": "string", "required": true, "fieldType": "dropdown"}, {"key": "ingressClassName", "name": "Ingress Class Name", "regex": "^[a-z0-9]([-a-z0-9]*[a-z0-9])?$", "dataType": "string", "required": true, "maxLength": "63"}, {"key": "fqdn", "name": "Default FQDN", "regex": "^[a-z0-9]([-a-z0-9]*[a-z0-9])?(\\.[a-z0-9]([-a-z0-9]*[a-z0-9])?)*$", "dataType": "string", "required": true, "maxLength": "255"}, {"key": "annotations", "name": "Annotations", "dataType": "array", "required": false, "maxLength": "255"}]}')
 WHERE RESOURCE_ID = 'INGRESS' AND RESOURCE_LEVEL = 'PLATFORM'
   AND NOT JSON_EXISTS(RESOURCE_METADATA, '$.fields[*].enum[*]?(@ == "alb")');

---------------------------------------------------------------------------
-- Refuse to stamp over a broken object. A view or trigger that compiles with
-- errors raises no SQL error - SQL*Plus prints a warning and carries on - so
-- without this check the stamp below would be committed over an INVALID
-- object, and the next run would read 26 and not re-apply this file.
--
-- The objects version 26 creates or replaces (listed below; the CIndex removal and
-- the alb seed update add none) are recompiled one by
-- one, then the whole schema is recompiled, because replacing an object later in
-- this file can invalidate a dependent one that is perfectly sound. After that,
-- ANY view, trigger, function, procedure, package or type still INVALID stops the
-- file - not only the listed ones, since a re-apply replaces all of them. This
-- fails closed: an unrelated object left INVALID by hand also blocks the stamp,
-- and the error names it. A clean schema has none left after the recompile.
-- Stopping the file: RAISE exits through WHENEVER SQLERROR before the stamp, so
-- SCHEMA_VERSION keeps its old value and a retry with RERUN_CURRENT_UPGRADE=true
-- re-applies the whole file.
--
-- When a later version replaces or adds a view or trigger, add it here.
---------------------------------------------------------------------------
DECLARE
  objects_26      SYS.ODCIVARCHAR2LIST := SYS.ODCIVARCHAR2LIST(
                    'SET_MODIFIED_BY_OF_V3_EXPIRATION_ALERT_NOTIFICATIONS',
                    'UPDATE_CREATED_DATE_OF_V3_EXPIRATION_ALERT_NOTIFICATIONS',
                    'UPDATE_MODIFIED_DATE_OF_V3_EXPIRATION_ALERT_NOTIFICATIONS',
                    'V3_VIEW_ALERT_RULE_WITH_EMAIL_RECEIVER',
                    'V3_VIEW_EMAIL_RECEIVER_WITH_ALERT_RULE',
                    'V3_VIEW_CAPABILITY_INSTANCE_DATA_PLANE',
                    'V3_VIEW_DATA_PLANE_CAPABILITY_INSTANCES',
                    'V3_VIEW_DATA_PLANE_MONITOR_DETAILS',
                    'V4_VIEW_DATA_PLANE_MONITOR_DETAILS',
                    'V3_VIEW_USER_ACCOUNT_SUBSCRIPTION_DATA_PLANES',
                    'POPULATE_TAG_DETAILS_TRIGGER_BY_DATAPLANES',
                    'POPULATE_TAG_DETAILS_TRIGGER_BY_CAPABILITY_INSTANCES',
                    'V3_DATA_PLANES_V3_VALIDATE_RESOURCE_INSTANCE_ID_TRIGGER',
                    'V3_CAPABILITY_INSTANCES_V3_VALIDATE_RESOURCE_INSTANCE_ID_TRIGGER',
                    'V3_CP_SA_REFS_ALERT_RULE');
  invalid_objects VARCHAR2(4000);
BEGIN
  FOR o IN (SELECT OBJECT_NAME, OBJECT_TYPE
              FROM USER_OBJECTS
             WHERE STATUS = 'INVALID'
               AND OBJECT_TYPE IN ('VIEW', 'TRIGGER')
               AND OBJECT_NAME IN (SELECT COLUMN_VALUE FROM TABLE(objects_26))) LOOP
    BEGIN
      EXECUTE IMMEDIATE 'ALTER ' || o.OBJECT_TYPE || ' "' || o.OBJECT_NAME || '" COMPILE';
    EXCEPTION WHEN OTHERS THEN
      NULL; -- a failed recompile leaves the object INVALID, which the check below reports
    END;
  END LOOP;

  -- Then every other code object this file (re)created: a re-apply replaces all of
  -- them, and one that does not compile must stop the stamp too, or a retry would
  -- read the new version and never re-apply the file. A clean schema has none left
  -- after this recompile.
  BEGIN
    DBMS_UTILITY.COMPILE_SCHEMA(SCHEMA => USER, COMPILE_ALL => FALSE);
  EXCEPTION WHEN OTHERS THEN
    NULL; -- whatever stays INVALID is reported below
  END;

  SELECT LISTAGG(OBJECT_TYPE || ' ' || OBJECT_NAME, ', ') WITHIN GROUP (ORDER BY OBJECT_NAME)
    INTO invalid_objects
    FROM USER_OBJECTS
   WHERE STATUS = 'INVALID'
     AND (OBJECT_NAME IN (SELECT COLUMN_VALUE FROM TABLE(objects_26))
          OR OBJECT_TYPE IN ('VIEW', 'TRIGGER', 'FUNCTION', 'PROCEDURE', 'PACKAGE', 'PACKAGE BODY', 'TYPE'));
  IF invalid_objects IS NOT NULL THEN
    RAISE_APPLICATION_ERROR(-20001,
      'tscutd 26-up.sql left invalid object(s), SCHEMA_VERSION not stamped: ' || invalid_objects);
  END IF;
END;
/

---------------------------------------------------------------------------
-- Name: SCHEMA_VERSION stamp
--
-- LAST STATEMENT, deliberately. Oracle commits every DDL as it executes and this
-- runner refuses rollback, so a version stamped before the final object would
-- certify a half-created schema as complete when the runner reads it back.
--
-- ONE ROW, keyed on ID. This file also runs over an existing schema (it is
-- re-runnable - see the header), where a row for an older version is already
-- there. A MERGE keyed on VERSION would append a second row beside it; this one
-- advances row 1 in place, and inserts it on a greenfield (empty) table.
--
-- The DELETE makes the stamp self-healing: a schema that already carries a
-- stray row - from an older VERSION-keyed stamp of this same file - has it
-- removed first, or setting row 1 to 26 would collide with it under
-- SCHEMA_VERSION_VERSION_KEY. On a correct schema it deletes nothing. If the
-- MERGE then fails, SQL*Plus commits on exit and the DELETE stands; the version
-- read back is then lower than 26, so the run fails and a re-run re-applies the
-- file and stamps again.
--

DELETE FROM SCHEMA_VERSION WHERE ID <> 1;

MERGE INTO SCHEMA_VERSION T
USING (SELECT 1 AS ID, 26 AS VERSION FROM DUAL) S
   ON (T.ID = S.ID)
 WHEN MATCHED THEN
      UPDATE SET T.VERSION = S.VERSION
 WHEN NOT MATCHED THEN
      INSERT (ID, VERSION) VALUES (S.ID, S.VERSION);

COMMIT;

---------------------------------------------------------------------------
-- Deliberately NOT carried over
--
-- Everything the Postgres chain contains that is absent here, and why. This
-- list is the audit trail for the last-statement-wins reduction; if you are
-- looking for something and cannot find it, it should be explained below.
--
-- OBJECTS THE CHAIN ITSELF DELETES
--   V2_SECRET_HASH                      dropped CASCADE by 3-up, never recreated.
--                                       Its 2 functions and 3 triggers go with it.
--   V2_GLOBAL_ACCOUNT_MIGRATION_DATA    all three dropped CASCADE inside 1-up,
--   V2_GLOBAL_SUBSCRIPTION_MIGRATION_DATA   immediately after being created.
--   V2_GLOBAL_USER_MIGRATION_DATA
--   V2_ARCHIVED_INVITE_HISTORY (1st)    dropped and recreated within 1-up; only
--                                       the second definition survives.
--   V3_VIEW_RESOURCE_INSTANCE_WITH_LINKED_DATAPLANES     both created by 18-up and
--   V3_VIEW_RESOURCE_INSTANCE_WITH_LINKED_CAPABILITIES   dropped CASCADE by 22-up,
--                                       superseded by V3_VIEW_RESOURCE_INSTANCE_
--                                       LINKED_ENTITIES. 13 views remain
--                                       (as regular Oracle VIEWs), not 15.
--   V3_CAPABILITY_METADATA.VERSION      dropped by 3-up, along with the PK that
--   V3_CAPABILITY_METADATA.PACKAGE      contained VERSION.
--   NAMESPACE / NAMESPACES              dropped by 22-up from V3_APPS,
--                                       V3_CAPABILITY_INSTANCES, V3_DATA_PLANES
--                                       and all three archived twins.
--   V3_APPS_UNIQUE_NAME                 dropped with V3_APPS.NAMESPACE (22-up).
--   V3_RESOURCE_INSTANCES_FK0           dropped by "ALTER TABLE v3_resources DROP
--                                       CONSTRAINT v3_resources_pkey CASCADE" in
--                                       1-up and never re-added. It could not be
--                                       re-added: the final V3_RESOURCES key is
--                                       three columns, so RESOURCE_ID alone is not
--                                       unique. Recreating it would reject inserts
--                                       Postgres accepts.
--
-- DEAD CODE (compiles on Postgres, would be INVALID on Oracle - contract note 14)
--   UPDATE_SEAT_USAGE_MODIFIED_TIME()   writes V2_ACCOUNTS.SEAT_USAGE_MODIFIED_TIME,
--                                       a column the chain never creates. Its
--                                       trigger is commented out.
--   V2_SECRET_HASH_INSERT_CREATED_TIME() and
--   VALIDATE_SUBSCRIPTION_ID_ON_INSERT_V2_SECRET_HASH_TRIGGER()
--                                       both reference the dropped V2_SECRET_HASH.
--
-- MATERIALIZED-VIEW REFRESH MACHINERY (contract note 20)
--   15 *_REFRESH functions and the 48 triggers that call them are absent.
--   All Postgres materialized views are implemented as regular Oracle VIEWs
--   (section 4). REFRESH COMPLETE ON COMMIT was blocked because the defining
--   queries use CTEs (ORA-12054); regular views need no refresh mechanism.
--   The unique indexes on the Postgres MVs are also absent: they existed
--   only to permit REFRESH ... CONCURRENTLY, which does not apply here.
--
-- pg_notify (contract note 19)
--   utd_notification_channel (3 triggers) — PORTED in Section 7b above via
--     UTD_ORACLE_NOTIFICATIONS polling table (oracleDBListener polls every 5 s).
--     NOTIFY_SUBSCRIPTION_LICENSE_CHANGE, NOTIFY_DP_LICENSE_CHANGE, and
--     NOTIFY_DP_NAMESPACES_CHANGE are all implemented.
--   v3_email_config_events (1) - not ported.
--   (v2_cindex_utd_audit_events is gone on both engines: Postgres 26-up drops its
--   trigger with the CIndex CDC audit table, and the tail section here drops the table.)
--
-- GIN INDEXES (6)
--   No Oracle equivalent below 21c, and no Oracle USM consumer or data volume yet
--   to tune against. Purely additive in a later N-up.sql.
--
-- 26-up (PCP-17392 license + PCP-21476 token expiration alerts) - folded into the baseline, not replayed
--   V3_LICENSE_ALERT_NOTIFICATIONS and its ALTER ... ADD COLUMN CLAIM_TOKEN
--                                       SUPERSEDED: PCP-21476 generalises the ledger to
--                                       V3_EXPIRATION_ALERT_NOTIFICATIONS (ALERT_TYPE +
--                                       NOTIFICATION_KEY in the key), shared by the license and
--                                       token jobs. The greenfield CREATE TABLE (2.42a) carries
--                                       CLAIM_TOKEN inline, so there is no legacy ledger to repair
--                                       and the guarded ADD is dropped. The token catalogue row
--                                       (token_expiration_alerts_rule) and the token arm/admit in
--                                       the 4.7 / 4.8 alert views are folded in alongside.
--   DROP/CREATE MATERIALIZED VIEW + unique index, for V3_VIEW_ALERT_RULE_WITH_EMAIL_RECEIVER
--   and V3_VIEW_EMAIL_RECEIVER_WITH_ALERT_RULE
--                                       Both are regular Oracle VIEWs (note 20), redefined in
--                                       place in 4.7 / 4.8; there is nothing to drop, and the
--                                       index only existed to permit REFRESH ... CONCURRENTLY.
--   The migration-time diagnostic (DO $$ ... RAISE WARNING)
--                                       NOW CARRIED as a PL/SQL port (DBMS_OUTPUT.PUT_LINE)
--                                       just before the stamp: it only says something on a
--                                       re-apply over a schema that already holds rows.
--   UPDATE schema_version SET version = 26
--                                       Replaced by the single-row MERGE stamp above, which
--                                       is last.
--   The CIndex CDC removal at the end of Postgres 26-up (DROP TRIGGER Z_V2_CINDEX_*,
--   DROP FUNCTION tscutdb_audit.V2_CINDEX_UTD_*, DROP TABLE tscutdb_audit.V2_CINDEX_UTD_AUDIT)
--                                       Folded in: the table and its six triggers
--                                       are no longer created, and the guarded DROPs in the
--                                       tail section retire them from a schema an earlier
--                                       baseline built. The trigger functions have no Oracle
--                                       counterpart (contract note 15).
--   The alb change at the end of Postgres 26-up (alb in the INGRESS controller enum)
--   UPDATE V3_RESOURCES SET RESOURCE_METADATA = ... WHERE RESOURCE_ID = 'INGRESS'
--                                       The section 6 seed carries "alb"; the guarded UPDATE in
--                                       the tail section brings an existing row up to it.
--
-- 26-up (PCP-22185 app replica status) - folded into the baseline, not replayed
--   ALTER TABLE V3_APPS ADD COLUMN IF NOT EXISTS READY_REPLICAS, AVAILABLE_REPLICAS,
--   UNAVAILABLE_REPLICAS, RESTARTS, REASON
--                                       NOW CARRIED as five guarded ADDs (ORA-01430 swallowed)
--                                       right after the CREATE TABLE (2.32a), for a re-apply
--                                       over a schema that predates the columns.
--   DROP/CREATE MATERIALIZED VIEW + unique index, for V3_VIEW_APPS_ON_SUBSCRIPTIONS
--                                       A regular Oracle VIEW (note 20), redefined in place in
--                                       4.13 with the five columns; there is nothing to drop,
--                                       and the index only existed to permit REFRESH ...
--                                       CONCURRENTLY.
--   The V3_VIEW_APPS_ON_SUBSCRIPTIONS_*_TRIGGER refresh triggers (APPS, CI, DP, SUB) recreated
--   after the view, so the APPS one also fires on the new V3_APPS columns
--                                       Absent, like every refresh trigger (note 20): a regular
--                                       view reads the new columns live, so there is nothing to
--                                       refresh. Postgres leaves its V3_RESOURCE_INSTANCES refresh
--                                       trigger as the column-scoped one created earlier in 26-up.
--                                       V3_EVENTS_AUDIT_SET_V3_APPS_AUDIT_TRAIL is left as it is,
--                                       and disabled as on Postgres.
--
-- PLAIN REPLAY NOISE
--   The 77 ALTER TABLE statements, the repeated DROP/CREATE of the same
--   materialized views (V3_VIEW_DATA_PLANE_MONITOR_DETAILS nine times), and the
--   90 ON CONFLICT re-inserts of seed rows are all folded into the final state
--   above rather than replayed.
---------------------------------------------------------------------------
