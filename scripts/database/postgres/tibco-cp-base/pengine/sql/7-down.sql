-- Copyright (c) 2026. Cloud Software Group, Inc.
-- This file is subject to the license terms contained
-- in the license file that is distributed with this file.

---------------------------------------------------------------------------
-- Rollback database schema changes for 1.23.0 (reverse of 7-up.sql), schema 7 -> 6.
-- 7-up.sql applied two changes; this file reverses both and rolls the version back to 6:
--   * PCP-26275: removes 'ct-allow-wildcard':true from the PLATFORM_OPS and DEV_OPS policy rows.
--   * PCP-19812: reverts the Phase-1 BW6 grants that 7-up migrated to the k8s-aligned grammar
--       <dp>|bw6|allentities|<agentId> -> <dp>|bw6|<agentId>
--       <dp>|bw6|allentities           -> <dp>|bw6
--
-- Both are scoped and idempotent (no-op when the change is absent), so the file is safe to re-run.
-- BW5 rows untouched.
--
-- CAVEAT (BW6): only the `allentities` grants are reversible. New-tree grants created via the V3
-- API after the upgrade (`<dp>|bw6|{infra,domain,appspace,appnode,apparchive,application}|...`)
-- have no Phase-1 representation and are intentionally left untouched — a clean rollback assumes
-- none were created (roll back within the maintenance window, before any new-tree grant is assigned).
--
-- WHY THIS FILE MUST EXIST. Without a down script a rollback leaves SCHEMA_VERSION at 7, and the
-- older chart's pengine pod (check-sql-schema-version, CURRENT_VERSION=6) never becomes ready.
-- See 6-down.sql for the full explanation.
---------------------------------------------------------------------------

------------------------------------------------------------------------
--
--  Remove the ct-allow-wildcard flag from the PLATFORM_OPS and DEV_OPS policy rows,
--  only if CASBIN_RULE table exists
------------------------------------------------------------------------
DO $$ BEGIN

            UPDATE CASBIN_RULE
               SET V5 = REPLACE(V5, ';''ct-allow-wildcard'':true', '')
             WHERE PTYPE = 'p'
               AND V0 IN ('PLATFORM_OPS', 'DEV_OPS')
               AND V5 LIKE '%''ct-allow-wildcard''%';

            RAISE NOTICE 'Table CASBIN_RULE exists, hence removed ct-allow-wildcard from PLATFORM_OPS and DEV_OPS metadata successfully';

EXCEPTION

            -- Handle sqlstate=42P01 i.e. undefined_table/relation "[Table]" does not exist. Ref: https://www.postgresql.org/docs/current/errcodes-appendix.html
                WHEN sqlstate '42P01' THEN

                RAISE NOTICE 'Table CASBIN_RULE does not exists, hence skipping permissions rollback';

END $$;

------------------------------------------------------------------------
--
--  Reverse BW6 g2 grants back to the Phase-1 grammar,
--  only if CASBIN_RULE table exists
------------------------------------------------------------------------
DO $$ BEGIN

            -- 1. reverse agent grants: <dp>|bw6|allentities|<agentId> -> <dp>|bw6|<agentId>
            UPDATE CASBIN_RULE
            SET V2 = regexp_replace(V2, '\|bw6\|allentities\|', '|bw6|')
            WHERE PTYPE = 'g2'
              AND V2 ~ '\|bw6\|allentities\|[^|]+$';

            -- 2. reverse all-agents grants: <dp>|bw6|allentities -> <dp>|bw6
            UPDATE CASBIN_RULE
            SET V2 = regexp_replace(V2, '\|bw6\|allentities$', '|bw6')
            WHERE PTYPE = 'g2'
              AND V2 ~ '\|bw6\|allentities$';

            RAISE NOTICE 'Table CASBIN_RULE exists, hence reverted BW6 grants to the Phase-1 grammar successfully';

EXCEPTION

            -- Handle sqlstate=42P01 i.e. undefined_table/relation "[Table]" does not exist. Ref: https://www.postgresql.org/docs/current/errcodes-appendix.html
                WHEN sqlstate '42P01' THEN

                RAISE NOTICE 'Table CASBIN_RULE does not exist, hence skipping BW6 rollback';

END $$;


-- Roll back database schema version (going from 7 back to 6)
UPDATE SCHEMA_VERSION SET version = 6;
