-- Copyright (c) 2026. Cloud Software Group, Inc.
-- This file is subject to the license terms contained
-- in the license file that is distributed with this file.

---------------------------------------------------------------------------
-- Rollback of 11-up.sql: drop the partial index. CONCURRENTLY to avoid an
-- ACCESS EXCLUSIVE lock on OAUTH2_ACCESS_TOKENS; IF EXISTS makes it a no-op when
-- the forward build never completed.
---------------------------------------------------------------------------

DROP INDEX CONCURRENTLY IF EXISTS idx_oauth2_access_tokens_named_expiry;

-- Drop the optional alert-rule reference column added in 11-up.sql.
ALTER TABLE OAUTH2_ACCESS_TOKENS
    DROP COLUMN IF EXISTS ALERT_RULE_ID;

-- Roll back database schema version (going from 11 back to 10)
UPDATE SCHEMA_VERSION SET version = 10;
