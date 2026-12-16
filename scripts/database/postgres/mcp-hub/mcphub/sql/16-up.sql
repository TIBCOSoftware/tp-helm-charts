-- Copyright (c) 2026. Cloud Software Group, Inc.
-- This file is subject to the license terms contained
-- in the license file that is distributed with this file.

-- Schema version 16 (PCP-25898 P2; PCP-27447, 1.23 release gate 6): CP_SERVERS.GATEWAY_ENTITY_ID
-- and CP_SERVERS.HUB_ORIGIN, the record of which gateway MCP server (peer) a Hub server is.
--
-- WHAT IT IS FOR. PCP-21059 gave the other four synced kinds (CP_TOOLS, CP_PROMPTS, CP_RESOURCES,
-- CP_VIRTUAL_SERVERS) a GATEWAY_ENTITY_ID: the id the gateway assigned, stamped by the Hub that
-- created the object. It left peers out. On a shared external database each gateway lists the
-- other's peers, and with no id to say whose a peer is, every peer write matched by NAME or URL. A
-- push's stale sweep deleted the other data plane's peer. A same-named row overwrote it. The OAuth
-- setup path PUT a decrypted credential into it. The Hub's peer doors (tp-mcp-hub PCP-25898 P2)
-- read this column to refuse a write onto a peer another data plane claims.
--
-- AND WHY 1.23 NEEDS IT (PCP-27447). Since PCP-27150 a Hub server delete removes the gateway peer
-- only by the id this column records, never by name or URL. The PCP-24841 sweep (2026-10-28,
-- 1.23.0-alpha.121, a fresh PostgreSQL CP) found no mcphub migration adding it, so no server there
-- records its peer: a console delete answered success while the gateway kept the server running
-- and kept the OAuth client it had registered for it. With this column the Hub records the peer
-- it creates, a pull records the peer of a server pushed before 1.23, and the delete removes it.
-- Without it, the Hub refuses that delete (409) rather than report success.
--
-- SHAPE: exactly the other four kinds' (1-up.sql, PCP-21059). VARCHAR(255), nullable, NO
-- default, NO backfill, plus the same partial unique index. A pre-upgrade row has no evidence until
-- the Hub stamps it; NULL is "unrecorded", the state every peer row is in today on PostgreSQL.
--
-- AND CP_SERVERS.HUB_ORIGIN (pm, 2026-10-14), the column the other three kinds already have (1-up.sql,
-- PCP-22742), with the same spelling and the same meaning:
--   - 'native': the Hub created or adopted this peer, so GATEWAY_ENTITY_ID is a CLAIM;
--   - 'federated': a pull imported it, so GATEWAY_ENTITY_ID is only the REFERENCE the Hub resolves
--     the peer through;
--   - '': legacy, i.e. every pre-upgrade row (the DEFAULT); not a claim.
-- Both columns are needed because a peer's gateway id now lives ONLY in GATEWAY_ENTITY_ID (the
-- Hub's own id no longer adopts the gateway's, ruling D4 (a)). So every imported row carries it,
-- while a pull with two or more gateway data planes must not claim what it imports (ruling D3).
--
-- ⚠️ NUMBER 16 IS WINDOW C's ALLOCATION (F2, PCP-25746, 2026-10-28; workspace-tibco
-- working/manager/evidence/PCP-25746/window-c-migration-numbers.md). It merges only after 14
-- (tibco/tp-helm-charts#11507) and 15 (tibco/tp-helm-charts#11654, moved there from #11588) are on main: invariant 10 of
-- migration-invariants.bats refuses a hole, and a database already past 16 would never apply a
-- lower number that lands later. Only the allocator renumbers. Written in 2026-10-14 as 10; window
-- B took 9 to 13.
--
-- ⚠️ version-map.yaml's mcphub VALUE MOVES TO 16 IN THIS SAME CHANGE (under the existing "1.20.0"
-- key; never a new key, see that file). Left behind, the Job resolves the old target,
-- early-returns, and the columns never arrive. The Hub reads them defensively
-- (lib/column-capability.ts) and refuses a delete it cannot address, with one loud WARN naming the
-- cpScripts re-pin. That survives, and is therefore silent: check the bump.
--
-- ⚠️ A CP GETS THESE COLUMNS ONLY WITH A RE-PINNED core-cp-scripts IMAGE built from a tree that
-- carries this file: tp-control-plane Secure CI, then commonImages.cpScripts.tag in
-- mcp-hub-webserver values.yaml, before or with the Hub image that relies on them (window C's one
-- rebuild and re-pin, the F2 lane).
--
-- ITS DATA ROW (the seed requirement from 15 on, dev/tests/mcphub-pg-apply.sh): dev/tests/mcphub-pg/16-seed.sql commits
-- one CP_SERVERS row with both columns set right after this file; 16-retained.sql checks it survives the round trip.
-- 16-smoke.sql checks the defaults and the partial unique index.
--
-- SQLITE MIRROR: tp-mcp-hub backend/src/sqlite-schema.ts already has both columns and the index
-- (PCP-25898 P2, on main since 2026-10-15), with two PENDING_PG_COLUMNS entries in
-- backend/tests/schema-parity.test.ts. After this merges, one Hub companion moves the Hub's charts
-- SQL pin (.github/helm-charts-sql-ref, tibco/tp-mcp-hub#1803) to this merge and drops the two
-- entries.

BEGIN;

ALTER TABLE CP_SERVERS ADD COLUMN IF NOT EXISTS GATEWAY_ENTITY_ID VARCHAR(255);
CREATE UNIQUE INDEX IF NOT EXISTS IDX_CP_SERVERS_DP_GW_ENTITY ON CP_SERVERS (DP_ID, GATEWAY_ENTITY_ID) WHERE GATEWAY_ENTITY_ID IS NOT NULL;
ALTER TABLE CP_SERVERS ADD COLUMN IF NOT EXISTS HUB_ORIGIN TEXT DEFAULT '';

-- UPDATE, never INSERT. postgres-helper.bash reads the version with a bare single-value SELECT
-- and whitespace-strips it, so a second row would collapse into one garbled number at the
-- version gate.
UPDATE SCHEMA_VERSION SET VERSION = 16;

COMMIT;
