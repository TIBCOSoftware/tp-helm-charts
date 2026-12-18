-- Copyright (c) 2026. Cloud Software Group, Inc.
-- This file is subject to the license terms contained
-- in the license file that is distributed with this file.

-- Schema version 18 (PCP-27232, class MCPB-CRED-REF) — an AI-gateway (tp-ai-gateway, GATEWAYS
-- BUSINESS_TYPE 'mcp' / GATEWAY_KIND 'B') server holds the NAME of a Secret, never a credential value.
-- This step clears the stored credential VALUES of such servers and records, by NAME, which servers it
-- cleared, so the Hub can tell the operator to re-enter each one as a Secret reference.
--
-- WHY. A row written by the 1.22 preview carries over unchanged and is read as an AI-gateway server after
-- the upgrade. Its stored token, header values or OAuth secret are never sent by the 1.23 render (which
-- reads only the Secret name), but they stay in the database, and a row whose auth type is 'none' while
-- it still holds a value is rendered with no credential and reported nowhere. The Hub's write doors refuse
-- a value since tibco/tp-mcp-hub#1678 and #1968, so no new row of this shape can be written; this step
-- removes the old ones. PM ruling 2026-10-25 (PCP-27232 migration clause), confirmed 2026-11-05.
--
-- SCOPE, exactly:
--   * rows of CP_SERVERS whose gateway (CP_SERVERS.DP_ID = GATEWAYS.ID) is BUSINESS_TYPE 'mcp' AND
--     GATEWAY_KIND 'B'. Every other row is not read for an update and stays byte-identical.
--   * in them, only the VALUE columns: TOKEN (set to ''), HEADERS (set to '{}'), and the two secret members
--     of OAUTH_CONFIG, clientSecret and dcrInitialAccessToken (removed; the rest of the OAuth setting stays).
--     The row, its NAME, URL, AUTH_TYPE and its Secret reference (CREDENTIAL_SECRET_NAME / _HEADER) stay.
--   * a row is touched only when one of those holds a value (a PRESENCE check). A row with nothing to
--     clear is not updated, so its MODIFIED_TIME does not move and a second run changes nothing.
--
-- REPORTING IS BY NAME, NEVER BY VALUE:
--   * CP_SERVER_CREDENTIAL_CLEARS (below) gets one row per cleared server: its id, gateway, name, which
--     members were cleared, and when. It holds no value and no part of one. The Hub reads it for a
--     one-time, dismissible console notice ("N AI-gateway servers had stored credential values cleared;
--     re-enter each as a Secret reference: <names>"); ACKNOWLEDGED_AT / _BY record the dismissal.
--   * a NOTICE in the upgrade Job's log, with the count and the names.
--   * the source of both is the presence check: whether a column is non-empty. No value is selected into
--     the report, logged, copied or hashed.
--
-- PRESENCE follows the Hub's isSetSecret exactly: NULL, '', '{}' and '[]' (after trimming whitespace) are
-- unset; anything else is a value. That applies to TOKEN, HEADERS and each OAuth secret member.
--
-- OAUTH_CONFIG is TEXT holding JSON (per-member encryption of the two secret members, tp-mcp-hub
-- secret-columns.ts). A value the Hub cannot read as a JSON object (it does not parse, any data exception
-- of the cast included, or it parses to a non-object other than JSON null) cannot be told apart from a
-- secret, so on a kind-B row it is reset to '{}' and the row is reported with 'oauthConfig' cleared. The
-- Hub reads such a value as {} already, so no setting it uses is lost.
--
-- ⚠️ IRREVERSIBLE BY DESIGN. The values are gone after this step, and 18-down.sql does not and cannot
-- restore them (accepted: an AI-gateway server was only ever reachable behind a default-off preview flag,
-- so no released installation holds a production credential there). An operator re-enters each listed
-- server's credential as a Secret.
--
-- The work is a function, MCPHUB_CLEAR_B_SERVER_CREDENTIAL_VALUES(), called once below, so the exact
-- statements this upgrade runs are the ones dev/tests/mcphub-pg/18-smoke.sql exercises on all four row
-- shapes (kind-B with a value and auth type 'none', kind-B with a value and 'bearer', kind-B with nothing
-- to clear, and a row of another kind with values). The function is idempotent and returns how many
-- servers it cleared. It runs inside this file's transaction, so the step either completes or changes
-- nothing.

BEGIN;

-- As 2-up.sql: a lock this step cannot get in 15s fails the Job, to be retried, instead of waiting forever. First, so
-- it also bounds the trigger DDL below (on a re-run a Hub pod reading the table holds a lock DROP TRIGGER waits for)
-- and the clear's row locks (a Hub pod holding a kind-B server row in a long transaction).
SET LOCAL lock_timeout = '15s';

CREATE TABLE IF NOT EXISTS CP_SERVER_CREDENTIAL_CLEARS (
    SERVER_ID       VARCHAR(255) NOT NULL,
    DP_ID           VARCHAR(255) NOT NULL,
    SERVER_NAME     TEXT         NOT NULL,
    -- The gateway's tenant at clear time, so a record stays scopable after its gateway is deleted.
    SUBSCRIPTION_ID VARCHAR(255),
    -- A JSON array of the members cleared, by name: any of "token", "headers", "oauthConfig". Never a value.
    CLEARED         TEXT         NOT NULL,
    CLEARED_AT      TEXT         NOT NULL,
    -- Set by the Hub when an operator dismisses the notice; NULL while it is still shown.
    ACKNOWLEDGED_AT TEXT,
    ACKNOWLEDGED_BY VARCHAR(255),
    CREATED_TIME  BIGINT,
    MODIFIED_TIME BIGINT,
    CREATED_BY    VARCHAR(255),
    MODIFIED_BY   VARCHAR(255),
    -- One row per server: a server cleared again (only possible if a value was written by hand after this
    -- step) replaces its row and shows the notice again. Deliberately NO foreign key: a deleted server
    -- keeps its record, and the Hub decides what to show for it.
    CONSTRAINT CP_SERVER_CREDENTIAL_CLEARS_PKEY PRIMARY KEY (SERVER_ID)
);
DROP TRIGGER IF EXISTS SET_CREATED_BY ON CP_SERVER_CREDENTIAL_CLEARS;
CREATE TRIGGER SET_CREATED_BY BEFORE INSERT ON CP_SERVER_CREDENTIAL_CLEARS FOR EACH ROW EXECUTE PROCEDURE TRIGGER_SET_MODIFIER();
DROP TRIGGER IF EXISTS SET_MODIFIED_BY ON CP_SERVER_CREDENTIAL_CLEARS;
CREATE TRIGGER SET_MODIFIED_BY BEFORE UPDATE ON CP_SERVER_CREDENTIAL_CLEARS FOR EACH ROW EXECUTE PROCEDURE TRIGGER_SET_MODIFIER();
DROP TRIGGER IF EXISTS SET_CREATED_TIME ON CP_SERVER_CREDENTIAL_CLEARS;
CREATE TRIGGER SET_CREATED_TIME BEFORE INSERT ON CP_SERVER_CREDENTIAL_CLEARS FOR EACH ROW EXECUTE PROCEDURE TRIGGER_SET_CREATED_TIME();
DROP TRIGGER IF EXISTS SET_MODIFIED_TIME ON CP_SERVER_CREDENTIAL_CLEARS;
CREATE TRIGGER SET_MODIFIED_TIME BEFORE UPDATE ON CP_SERVER_CREDENTIAL_CLEARS FOR EACH ROW EXECUTE PROCEDURE TRIGGER_SET_MODIFIED_TIME();

CREATE OR REPLACE FUNCTION MCPHUB_CLEAR_B_SERVER_CREDENTIAL_VALUES()
    RETURNS INTEGER
    LANGUAGE plpgsql
AS $fn$
DECLARE
    r          RECORD;
    v_cfg      JSONB;
    v_bad_cfg  BOOLEAN;
    v_token    BOOLEAN;
    v_headers  BOOLEAN;
    v_oauth    BOOLEAN;
    v_cleared  TEXT[];
    v_names    TEXT[] := ARRAY[]::TEXT[];
    v_now      TEXT := to_char(now() AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS.MS"Z"');
    v_ws       CONSTANT TEXT := E' \t\r\n';
BEGIN
    FOR r IN
        SELECT s.ID, s.DP_ID, s.NAME, s.TOKEN, s.HEADERS, s.OAUTH_CONFIG, g.SUBSCRIPTION_ID
          FROM CP_SERVERS s
          JOIN GATEWAYS g ON g.ID = s.DP_ID
         WHERE g.BUSINESS_TYPE = 'mcp' AND g.GATEWAY_KIND = 'B'
         ORDER BY s.ID
           FOR UPDATE OF s
    LOOP
        -- Presence only: each test asks whether the column holds something, as the Hub's isSetSecret does
        -- (NULL / '' / '{}' / '[]' are unset). Nothing read here leaves this function.
        v_token   := coalesce(btrim(r.TOKEN, v_ws), '') NOT IN ('', '{}', '[]');
        v_headers := coalesce(btrim(r.HEADERS, v_ws), '') NOT IN ('', '{}', '[]');
        v_cfg     := NULL;
        v_bad_cfg := FALSE;
        IF coalesce(btrim(r.OAUTH_CONFIG, v_ws), '') <> '' THEN
            BEGIN
                v_cfg := r.OAUTH_CONFIG::JSONB;
            -- class 22 (22P02 invalid JSON, 22P05 a \u0000 escape, 22003 a number out of range, ...) and class 54
            -- (nesting too deep): a value the Hub cannot read. One such row must not abort the whole upgrade.
            EXCEPTION WHEN data_exception OR program_limit_exceeded THEN
                v_bad_cfg := TRUE;
            END;
            IF NOT v_bad_cfg AND jsonb_typeof(v_cfg) NOT IN ('object', 'null') THEN
                v_bad_cfg := TRUE;
            END IF;
        END IF;
        v_oauth := v_bad_cfg OR (jsonb_typeof(v_cfg) = 'object'
                   AND (coalesce(btrim(v_cfg->>'clientSecret', v_ws), '') NOT IN ('', '{}', '[]')
                        OR coalesce(btrim(v_cfg->>'dcrInitialAccessToken', v_ws), '') NOT IN ('', '{}', '[]')));

        CONTINUE WHEN NOT (v_token OR v_headers OR v_oauth);

        v_cleared := ARRAY[]::TEXT[];
        IF v_token   THEN v_cleared := array_append(v_cleared, 'token'); END IF;
        IF v_headers THEN v_cleared := array_append(v_cleared, 'headers'); END IF;
        IF v_oauth   THEN v_cleared := array_append(v_cleared, 'oauthConfig'); END IF;

        UPDATE CP_SERVERS
           SET TOKEN        = CASE WHEN v_token   THEN '' ELSE TOKEN END,
               HEADERS      = CASE WHEN v_headers THEN '{}' ELSE HEADERS END,
               OAUTH_CONFIG = CASE
                                  WHEN v_bad_cfg THEN '{}'
                                  WHEN v_oauth   THEN (v_cfg - 'clientSecret' - 'dcrInitialAccessToken')::TEXT
                                  ELSE OAUTH_CONFIG
                              END,
               UPDATED_AT   = v_now
         WHERE ID = r.ID;

        INSERT INTO CP_SERVER_CREDENTIAL_CLEARS (SERVER_ID, DP_ID, SERVER_NAME, SUBSCRIPTION_ID, CLEARED, CLEARED_AT)
            VALUES (r.ID, r.DP_ID, r.NAME, r.SUBSCRIPTION_ID, to_jsonb(v_cleared)::TEXT, v_now)
            ON CONFLICT (SERVER_ID) DO UPDATE
               SET DP_ID = EXCLUDED.DP_ID, SERVER_NAME = EXCLUDED.SERVER_NAME, SUBSCRIPTION_ID = EXCLUDED.SUBSCRIPTION_ID,
                   CLEARED = EXCLUDED.CLEARED, CLEARED_AT = EXCLUDED.CLEARED_AT, ACKNOWLEDGED_AT = NULL, ACKNOWLEDGED_BY = NULL;

        -- A name is unique per gateway only, so the log line names the gateway too, both quoted.
        v_names := array_append(v_names, format('%L (gateway %L)', r.NAME, r.DP_ID));
    END LOOP;

    IF cardinality(v_names) > 0 THEN
        -- At most 50 names in the log line; CP_SERVER_CREDENTIAL_CLEARS holds them all.
        RAISE NOTICE 'mcphub (PCP-27232): % AI-gateway server(s) had stored credential values cleared; re-enter each as a Secret reference: % %',
            cardinality(v_names), array_to_string(v_names[1:50], ', '),
            CASE WHEN cardinality(v_names) > 50 THEN format('... and %s more', cardinality(v_names) - 50) ELSE '' END;
    END IF;
    RETURN cardinality(v_names);
END
$fn$
SET search_path FROM CURRENT;
COMMENT ON FUNCTION MCPHUB_CLEAR_B_SERVER_CREDENTIAL_VALUES() IS
    'mcphub 18 (PCP-27232) upgrade step only: clears the stored credential values of AI-gateway servers. Not for the Hub to call.';

-- The NOTICE above is the upgrade log line, and the Job's psql must print it: a server configured with
-- client_min_messages above notice (bitnami's postgresql.conf ships 'error', seen on a real CP, PCP-27232) would
-- silently drop it, and postgres-helper.bash sets no PGOPTIONS. SET LOCAL: this transaction only.
SET LOCAL client_min_messages = notice;
SELECT MCPHUB_CLEAR_B_SERVER_CREDENTIAL_VALUES();

-- UPDATE, never INSERT — postgres-helper.bash reads the version with a bare single-value SELECT and
-- whitespace-strips it, so a second row would break the version gate.
UPDATE SCHEMA_VERSION SET VERSION = 18;

COMMIT;
