-- Copyright (c) 2026. Cloud Software Group, Inc.
-- This file is subject to the license terms contained
-- in the license file that is distributed with this file.

-- Schema version 17 (PCP-27230 T0) — what the Hub records about a kind-B (tp-ai-gateway) tool from the
-- gateway's OWN inventory, what it last heard about each server's listing, what a Virtual Server's
-- selection pins, which servers hold a listing slot, and the order and pace of the captures. Additive
-- only: no existing value changes, apart from CAPTURE_SEQ starting at 0 on every gateway.
--
-- WHAT IT IS FOR. A tp-ai-gateway selects a Virtual Server's tools by the name the upstream server
-- publishes. The Hub learns those names from the gateway's inventory (the "capture"), and a name is
-- served only while it is BOUND: observed by the gateway's current instance, from the tool's own
-- server, under the server definition the Hub holds now. A selection pins the server and the
-- definitions it was made against, so a changed tool is shown for review instead of served silently.
-- Design: workspace-tibco working/architecture/2026-10-28-pcp27230-b-tool-names-design.md (§10 wins);
-- this column list as the architect reviewed it: 2026-10-28-pcp27230-b-schema18-review.md.
--
-- Column by column (all nullable, NO default, NO backfill, but the capture ticket: each other value is an
-- observation, or a selection or admission made after this change, and no statement could reconstruct one
-- for an existing row):
--   * CP_TOOLS.BOUND_SERVER_ID — the OWNER: CP_SERVERS.ID of the server whose complete listing bound the
--     row; NULL = unresolved. Deliberately NO foreign key: a deleted server leaves its rows unresolved
--     when they are read, and cascades nothing.
--   * CP_TOOLS.BOUND_FINGERPRINT — the fingerprint the GATEWAY reported for the server entry it listed.
--   * CP_TOOLS.BOUND_INSTANCE_ID — the gateway instance that answered (the value
--     GATEWAYS.CAPABILITY_INSTANCE_ID holds).
--   * CP_TOOLS.ABSENT_SINCE — set by a complete listing of the OWNER that lacks the tool, cleared by one
--     that lists it. Only an owned row is ever absent.
--   * CP_TOOLS.TOOL_DEF_HASH — the per-tool definition hash the gateway reported; opaque and versioned,
--     the Hub never computes it.
--   * CP_SERVERS.INVENTORY_STATE / INVENTORY_CHECKED_AT / INVENTORY_DETAIL — the server's last listing as
--     the Hub recorded it: an open TEXT state whose set is closed in the Hub's code (NO CHECK, so a new
--     state needs no migration), when, and a bounded JSON detail (the closed code, counts).
--   * CP_SERVERS.INVENTORY_ADMITTED_AT — when the server took one of the gateway's listing slots (the
--     gateway lists only the first ENTRY_CAP = 40 entries of mcpServers[], in document order); NULL: it
--     holds none. The Hub's capture (PCP-27230 T5a) writes it from the gateway's own inventory, and the
--     Hub's render (T4) reads it to order mcpServers[]. Who keeps a slot, and when the render trusts the
--     slots, are rules of the Hub's code, not of this file: workspace-tibco
--     working/architecture/2026-10-29-pcp27230-entry-cap-admission.md, its follow-up, and the rulings
--     recorded there.
--   * CP_VIRTUAL_SERVERS.TOOL_PINS — versioned JSON: each selected tool's pin (the owner id, the
--     Hub-side definition hash, the tool hash). One column on the Virtual Server's own row, so the
--     members and their pins are written together under the DP config lock and its tenancy.
--   * GATEWAYS.CAPTURE_SEQ — the capture ticket, taken by compare-and-set before an inventory read; a
--     capture's write lands only while the stored value still equals its ticket, so an older listing
--     never overwrites a newer one, whichever Hub replica captured it. NOT NULL DEFAULT 0, as APPLY_SEQ
--     (8-up.sql): a compare-and-set needs a value to compare, and NULL equals nothing, so every gateway
--     starts at 0. It is a counter, not an observation.
--   * GATEWAYS.CAPTURE_MARKED_AT / CAPTURE_MARK_DUE_AT — the pace of the sends a capture causes: the last
--     capture-driven mark, and a mark deferred to that time (NULL: none owed).
--   * GATEWAYS.CAPTURE_STATE — versioned, bounded JSON written by the Hub's capture (T5a): when a capture
--     last matched the gateway's confirmed document (`okAt`) and that document's hash (`okHash`), and the
--     last attempt (`lastAt`) with its closed code (`lastCode`, never error text). NULL: never captured.
--     The Hub reads it to decide whether the slots order the render (T4, T5a) and to show an admin a
--     capture outage (T5a); those rules are its code's, as above, not this file's.
--
-- ⚠️ THE OWNER AND ITS BINDING GO TOGETHER: CP_TOOLS_B_BINDING_WHOLE (below). The three BOUND_* columns
-- are all set or all NULL, the tool hash is held exactly when the row is bound, and only a bound row
-- can be absent. A writer that cannot keep an owner writes none of them. Every existing row meets it
-- (all five NULL). The SQLite mirror carries the same rule.
--
-- WHY A NEW FILE, AND WHY 17. 1-up.sql to 14-up.sql are merged; editing a merged file bricks a
-- self-apply install that already ran it (tp-mcp-hub pg-migrate.ts refuses changed bytes) and never
-- reaches an upgraded CP. Window C's allocation list (PCP-25746, F2) gave this ticket 17, ruled by
-- manager-aigw on 2026-10-28 (the earlier 17 could not be ready by the window's cutoff). The upgrade
-- loop runs every version in turn, so 17 needs 15 (tibco/tp-helm-charts#11654) and 16 (#11636) on main
-- first. Whichever merges later re-syncs metadata.bash and version-map.yaml with main: keep every
-- paragraph, and take the higher numbers.
--
-- ⚠️ version-map.yaml's mcphub VALUE MOVES TO 17 IN THIS SAME CHANGE (the existing "1.20.0" key; never a
-- new key). Left behind, the Job resolves the old target, early-returns, and none of this arrives.
-- Nothing fails: the Hub asks whether every column is there before it names any of them (tp-mcp-hub
-- lib/b-tool-identity-schema.ts), and its capture (T5a) binds and serves no kind-B tool name until they
-- are (fail closed), so the AI Gateway's Virtual Servers keep their tools unconfirmed, each with a reason.
-- The one sign is the Hub's DEGRADED warning, logged once per table, naming the missing columns and
-- this fix.
--
-- ⚠️ A CP GETS THIS ONLY WITH A RE-PINNED core-cp-scripts IMAGE built from a tree that carries this
-- file (tp-control-plane Secure CI, then commonImages.cpScripts.tag in mcp-hub-webserver values.yaml),
-- pinned before or with the Hub image that reads it.
--
-- ⚠️ A DATABASE DRIVEN TO VERSION 17 BY AN IMAGE THAT LACKS THIS FILE WILL NOT SELF-REPAIR:
-- upgradeDBSchema early-returns on "already at the required version". The repair is the chart flag
-- `rerunCurrentUpgrade: true` on mcp-hub-webserver for one upgrade, not manual SQL. Everything below is
-- idempotent (ADD COLUMN IF NOT EXISTS, and the constraint skipped by its SQLSTATE, never dropped and
-- re-added: a re-run must not restore this file's definition over a later migration's).
--
-- SQLITE MIRROR: tp-mcp-hub backend/src/sqlite-schema-b-tool-identity.ts (its T0 companion PR, same
-- ticket). It merges first, under self-expiring PENDING_PG_COLUMNS entries in its schema-parity test;
-- those entries fail on purpose once this file is in the SQL the Hub's CI reads, and the Hub's pin
-- companion drops them.
--
-- ATOMICITY: wrapped in an explicit transaction, because postgres-helper.bash runs an upgrade file with
-- ON_ERROR_STOP=1 but WITHOUT --single-transaction.

BEGIN;

-- The two id columns take the type of the column whose value they hold: CP_SERVERS.ID and GATEWAYS.CAPABILITY_INSTANCE_ID are both
-- VARCHAR(255) (1-up.sql), so a value copied from either always fits, and a comparison with either needs no cast. (The SQLite mirror
-- declares TEXT, as it does for every VARCHAR of this schema.)
ALTER TABLE CP_TOOLS ADD COLUMN IF NOT EXISTS BOUND_SERVER_ID   VARCHAR(255);
ALTER TABLE CP_TOOLS ADD COLUMN IF NOT EXISTS BOUND_FINGERPRINT TEXT;
ALTER TABLE CP_TOOLS ADD COLUMN IF NOT EXISTS BOUND_INSTANCE_ID VARCHAR(255);
ALTER TABLE CP_TOOLS ADD COLUMN IF NOT EXISTS ABSENT_SINCE      TEXT;
ALTER TABLE CP_TOOLS ADD COLUMN IF NOT EXISTS TOOL_DEF_HASH     TEXT;

-- Idempotent like the rest: a re-run (rerunCurrentUpgrade, or this file after its down file) finds the
-- constraint by its name on CP_TOOLS and skips it, caught by its SQLSTATE as 8-up.sql's is.
DO $$ BEGIN
    ALTER TABLE CP_TOOLS ADD CONSTRAINT CP_TOOLS_B_BINDING_WHOLE CHECK (
        ((BOUND_SERVER_ID IS NULL AND BOUND_FINGERPRINT IS NULL AND BOUND_INSTANCE_ID IS NULL)
          OR (BOUND_SERVER_ID IS NOT NULL AND BOUND_FINGERPRINT IS NOT NULL AND BOUND_INSTANCE_ID IS NOT NULL))
        AND ((TOOL_DEF_HASH IS NULL) = (BOUND_SERVER_ID IS NULL))
        AND (ABSENT_SINCE IS NULL OR BOUND_SERVER_ID IS NOT NULL));
EXCEPTION WHEN duplicate_object THEN NULL;
END $$;

ALTER TABLE CP_SERVERS ADD COLUMN IF NOT EXISTS INVENTORY_STATE       TEXT;
ALTER TABLE CP_SERVERS ADD COLUMN IF NOT EXISTS INVENTORY_CHECKED_AT  TEXT;
ALTER TABLE CP_SERVERS ADD COLUMN IF NOT EXISTS INVENTORY_DETAIL      TEXT;
ALTER TABLE CP_SERVERS ADD COLUMN IF NOT EXISTS INVENTORY_ADMITTED_AT TEXT;

ALTER TABLE CP_VIRTUAL_SERVERS ADD COLUMN IF NOT EXISTS TOOL_PINS TEXT;

-- BIGINT, as APPLY_SEQ: SQLite's INTEGER is 64-bit, and the SQLite mirror declares INTEGER NOT NULL DEFAULT 0.
ALTER TABLE GATEWAYS ADD COLUMN IF NOT EXISTS CAPTURE_SEQ         BIGINT NOT NULL DEFAULT 0;
ALTER TABLE GATEWAYS ADD COLUMN IF NOT EXISTS CAPTURE_MARKED_AT   TEXT;
ALTER TABLE GATEWAYS ADD COLUMN IF NOT EXISTS CAPTURE_MARK_DUE_AT TEXT;
ALTER TABLE GATEWAYS ADD COLUMN IF NOT EXISTS CAPTURE_STATE       TEXT;

-- UPDATE, never INSERT — postgres-helper.bash reads the version with a bare single-value SELECT and
-- whitespace-strips it, so a second row would break the version gate.
UPDATE SCHEMA_VERSION SET VERSION = 17;

COMMIT;
