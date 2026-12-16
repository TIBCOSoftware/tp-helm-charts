-- Copyright (c) 2026. Cloud Software Group, Inc.
-- This file is subject to the license terms contained
-- in the license file that is distributed with this file.

---------------------------------------------------
-- Database schema changes for 1.23 (schema 11)
---------------------------------------------------

---------------------------------------------------------------------------
-- REMEMBER to update the metadata.bash when adding a new n-up.sql file
---------------------------------------------------------------------------

-- Partial index for the per-region "named access tokens nearing expiry" lookup, leading with
-- (REGION, EXPIRATION_DATES_SECONDS) and excluding internal '@cic.%', client-credentials, in-flight
-- auth-code and tombstoned rows.
--
-- Built CONCURRENTLY to avoid an ACCESS EXCLUSIVE lock on the hot OAUTH2_ACCESS_TOKENS table; n-up.sql
-- files run outside a transaction, so CONCURRENTLY is allowed here (it is not in 1-up.sql). The DROP is
-- a retry guard: a failed CONCURRENTLY build leaves an INVALID index that IF NOT EXISTS would otherwise
-- keep.
DROP INDEX CONCURRENTLY IF EXISTS idx_oauth2_access_tokens_named_expiry;

CREATE INDEX CONCURRENTLY IF NOT EXISTS idx_oauth2_access_tokens_named_expiry
    ON OAUTH2_ACCESS_TOKENS (REGION, EXPIRATION_DATES_SECONDS)
    WHERE ACCESS_TOKEN_NAME NOT LIKE '@cic.%'
      AND CLIENT_ID IS NULL
      AND AUTH_CODE IS NULL
      AND MARKED_FOR_DELETION = false;

-- Optional reference to the named token's expiration alert rule (the alert-rule resource-instance id).
-- It is stamped by the web-server after an alert is created for a token and cleared when the alert is
-- removed; it stays null for a token that has no alert. The column is nullable with no default, so the
-- add is a metadata-only change that leaves existing rows untouched.
--
-- OAUTH2_ACCESS_TOKENS is on the hot login / token-validation path, and ADD COLUMN needs a brief
-- ACCESS EXCLUSIVE lock. Bound the wait with lock_timeout and retry so a long-running transaction
-- cannot queue all token traffic behind an ALTER that waits indefinitely: each attempt waits at most
-- lock_timeout for the lock, and other work drains between attempts.
DO $$
DECLARE
    attempts int := 0;
BEGIN
    LOOP
        BEGIN
            SET LOCAL lock_timeout = '3s';
            ALTER TABLE OAUTH2_ACCESS_TOKENS ADD COLUMN IF NOT EXISTS ALERT_RULE_ID VARCHAR(32);
            EXIT;
        EXCEPTION WHEN lock_not_available THEN
            attempts := attempts + 1;
            IF attempts >= 10 THEN
                RAISE;
            END IF;
            PERFORM pg_sleep(3);
        END;
    END LOOP;
END $$;

-- Update database schema at the end (earlier version is 10)
UPDATE SCHEMA_VERSION SET version = 11;
