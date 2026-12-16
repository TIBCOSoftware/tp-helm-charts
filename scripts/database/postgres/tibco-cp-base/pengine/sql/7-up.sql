-- Copyright (c) 2026. Cloud Software Group, Inc.
-- This file is subject to the license terms contained
-- in the license file that is distributed with this file.

---------------------------------------------------
-- Database schema changes for 1.23.0 (pengine schema 6 -> 7). Two changes ship in this
-- same bump and are applied together here rather than as separate migrations:
--   * PCP-26275 (with PCP-26276): add 'ct-allow-wildcard':true to every PLATFORM_OPS
--     (Data plane Manager) and DEV_OPS (Capability Manager) policy row.
--   * PCP-19812: migrate Phase-1 BW6 grants to the k8s-aligned entity grammar in place.
--
-- ct-allow-wildcard: PEngine builds its control-tower matcher from this flag: an "all data
-- planes" grant reaches control-tower (BMDP) data planes only for roles whose policy rows
-- carry it. Without the flag, Data plane Manager and Capability Manager granted on all data
-- planes are denied on BMDPs (PCP-27445). PEngine also re-seeds every p-row from the mounted
-- policy.csv on each start (enforcer/enforcer.go RemovePolicies -> AddPoliciesEx), and the
-- chart's policy.csv carries the same flag; this migration makes the stored rows consistent
-- before PEngine restarts. It only updates existing p-rows; it never inserts (casbin's primary
-- key is a Meow hash computed in Go, see 6-up.sql).
--
-- BW6 migration: rewrite Phase-1 BW6 g2 grants in place —
--   <dp>|bw6            -> <dp>|bw6|allentities            (all agents)
--   <dp>|bw6|<agentId>  -> <dp>|bw6|allentities|<agentId>  (one agent)
-- Idempotent: step 1 excludes rows already ending in an entity keyword (so "<dp>|bw6|allentities"
-- is NOT re-rewritten to "...|allentities|allentities"), and step 2 only matches a bare "...|bw6"
-- tail. BW5 rows untouched. The app-enforced reserved-keyword invariant guarantees a Phase-1
-- agentId is never itself an entity keyword, so "<dp>|bw6|<X>" with X an entity keyword is already
-- new-form and is skipped. See the tp-cp-pengine PCP-19812 BW6 migration runbook.
--
-- Both DO-blocks skip rows that already carry the change, so this file is safe to re-run.
---------------------------------------------------

------------------------------------------------------------------------
--
--  Flag the PLATFORM_OPS and DEV_OPS policy rows,
--  only if CASBIN_RULE table exists
------------------------------------------------------------------------
DO $$ BEGIN

            UPDATE CASBIN_RULE
               SET V5 = SUBSTRING(V5 FROM 1 FOR LENGTH(V5) - 1) || ';''ct-allow-wildcard'':true}'
             WHERE PTYPE = 'p'
               AND V0 IN ('PLATFORM_OPS', 'DEV_OPS')
               AND V5 LIKE '%}'
               AND V5 NOT LIKE '%''ct-allow-wildcard''%';

            RAISE NOTICE 'Table CASBIN_RULE exists, hence added ct-allow-wildcard to PLATFORM_OPS and DEV_OPS metadata successfully';

EXCEPTION

            -- Handle sqlstate=42P01 i.e. undefined_table/relation "[Table]" does not exist. Ref: https://www.postgresql.org/docs/current/errcodes-appendix.html
                WHEN sqlstate '42P01' THEN

                RAISE NOTICE 'Table CASBIN_RULE does not exists, hence skipping permissions update';

END $$;

------------------------------------------------------------------------
--
--  Rewrite BW6 g2 grants to the k8s-aligned entity grammar,
--  only if CASBIN_RULE table exists
------------------------------------------------------------------------
DO $$ BEGIN

            -- 1. agent grants: <dp>|bw6|<agentId> -> <dp>|bw6|allentities|<agentId>
            --    (exactly one segment after bw6, and it is NOT already an entity keyword)
            UPDATE CASBIN_RULE
            SET V2 = regexp_replace(V2, '\|bw6\|', '|bw6|allentities|')
            WHERE PTYPE = 'g2'
              AND V2 ~ '\|bw6\|[^|]+$'
              AND V2 !~ '\|bw6\|(allentities|infra|domain|appspace|apparchive|appnode|application)$';

            -- 2. all-agents grants: <dp>|bw6 -> <dp>|bw6|allentities
            UPDATE CASBIN_RULE
            SET V2 = V2 || '|allentities'
            WHERE PTYPE = 'g2'
              AND V2 ~ '\|bw6$';

            RAISE NOTICE 'Table CASBIN_RULE exists, hence migrated BW6 Phase-1 grants to the k8s-aligned entity grammar successfully';

EXCEPTION

            -- Handle sqlstate=42P01 i.e. undefined_table/relation "[Table]" does not exist. Ref: https://www.postgresql.org/docs/current/errcodes-appendix.html
                WHEN sqlstate '42P01' THEN

                RAISE NOTICE 'Table CASBIN_RULE does not exist, hence skipping BW6 migration';

END $$;


-- Update database schema at the end (earlier version is 1.22.0 i.e. 6)
UPDATE SCHEMA_VERSION SET version = 7;
