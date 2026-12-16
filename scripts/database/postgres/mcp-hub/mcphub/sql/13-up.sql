-- Copyright (c) 2026. Cloud Software Group, Inc.
-- This file is subject to the license terms contained
-- in the license file that is distributed with this file.

-- Schema version 13 (PCP-25921; the last file of window B, see below) — CP_TOOLS.UPSTREAM_NAME, the
-- name an upstream MCP server publishes for a tool, exactly as published (case-preserved), kept
-- beside the slug.
--
-- WHAT IT IS FOR. The gateway publishes a federated MCP tool under a composite slug
-- ({gateway-slug}{sep}{slugified tool name}, lower-cased), and that slug is what CP_TOOLS.NAME
-- (refresh path) and CP_TOOLS.PROTOCOL_NAME (both paths) hold. The AI Gateway selects a Virtual
-- Server's tools by the name the upstream server published, case-sensitively, and a slug cannot be
-- turned back into it ('customer360mcpserver-getcustomers' does not say 'GetCustomers'). The Hub
-- captures the name verbatim from the gateway list's originalName / original_name, for MCP tools
-- only, on both gateway-read paths (tp-mcp-hub backend/src/routes/sync/refresh.ts and pull.ts), and
-- serves it as `upstreamName`. NULL = "not known yet", never ''.
-- Hub side: backend/src/lib/tool-upstream-name.ts.
--
-- WHY A NEW FILE, AND WHY 13 — 1-up.sql through 8-up.sql are merged to main; editing one bricks a
-- self-apply install that already ran it (tp-mcp-hub pg-migrate.ts refuses changed bytes) and never
-- reaches an upgraded CP. 9 to 13 are window B (the F2 lane, PCP-25746): five DDL changes, one
-- core-cp-scripts rebuild and one repin (tp-helm-charts#11501), in this order: 9 is
-- tp-helm-charts#11251, 10 #11242, 11 #11544, 12 #11531, and 13 is this file, the last of the five.
-- It depends on none of the others for content. The number is the lane's order: if the order
-- changes, this file, 13-down.sql, metadata.bash and version-map.yaml are renamed and re-bumped
-- together, and the rest of this comment depends on the content, not on the number.
--
-- ⚠️ NULLABLE, NO DEFAULT, NO BACKFILL. A slug cannot be reversed, so no statement here could fill an
-- existing row: the name is only known to the gateway and the upstream server. A row is filled by
-- the Hub's next read of the gateway (the Refresh button, a pull, the reconcile after a push), and
-- until then it stays NULL, which the API serves as `upstreamName: null`. A default would invent a
-- name and '' would read as "the server published an empty name"; the Hub never writes either.
--
-- ⚠️ version-map.yaml's mcphub VALUE MUST MOVE 12 -> 13 IN THIS SAME CHANGE (the existing "1.20.0"
-- key; never a new key — see that file). Left at 12, the Job resolves target=12, early-returns, and
-- the column never arrives. The Hub reads and writes the column through lib/column-capability.ts,
-- so nothing fails: tool sync keeps working and the name is simply not captured, announced only by
-- one WARN naming the missing column. Survivable, and therefore silent — check the bump.
--
-- ⚠️ A CP GETS THIS COLUMN ONLY WITH A RE-PINNED core-cp-scripts IMAGE built from a tree that
-- carries this file (tp-control-plane Secure CI, then commonImages.cpScripts.tag in
-- mcp-hub-webserver values.yaml). Until that pin moves, the Hub runs with the column absent — the
-- degrade above, no outage.
--
-- SQLITE MIRROR: tp-mcp-hub backend/src/sqlite-schema.ts (tp-mcp-hub#1688, same ticket). It merges
-- first, under a self-expiring PENDING_PG_COLUMNS entry in its schema-parity test (hub CI reads the
-- Postgres SQL from tp-helm-charts main); that entry fails on purpose once this file is on main,
-- and a follow-up hub PR drops it.

BEGIN;

-- TEXT, not VARCHAR(n): the value is whatever the upstream server published and the Hub must never
-- truncate it (PROTOCOL_NAME, the nearest neighbour, is TEXT too). It reads identically on SQLite
-- and Postgres.
ALTER TABLE CP_TOOLS ADD COLUMN IF NOT EXISTS UPSTREAM_NAME TEXT;

-- UPDATE, never INSERT — postgres-helper.bash reads the version with a bare single-value SELECT
-- and whitespace-strips it, so a second row would collapse to "1213" at the version gate.
UPDATE SCHEMA_VERSION SET VERSION = 13;

COMMIT;
