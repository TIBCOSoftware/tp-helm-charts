#!/bin/bash
#
# Copyright (c) 2023-2026. Cloud Software Group, Inc.
# This file is subject to the license terms contained
# in the license file that is distributed with this file.

## To support multiple deployments of TSC in same EKS cluster WHO and TENANT_SUFFIX is added.
## To avoid the postgres syntax errors for '-' character, all the '-' converted to '_' for WHO / TENANT_SUFFIX values.

PGDATABASE="${DB_PREFIX}mcphubdb"
PGUSER="${DB_PREFIX}mcphubuser"

# PCP-27171 (S1): 18 -> 19 (AI_GATEWAY_TOKEN_REVOCATIONS: the Hub's durable record of each tp-ai-gateway's token
#   deny-list, a `jti` or a subject with its REVOKED_BEFORE per row, with the time a send may leave it out. A new
#   table, a child of GATEWAYS (GATEWAY_ID, ON DELETE CASCADE); the rollback keeps it and its rows. Needs only
#   GATEWAYS. Main's next number (18 is PCP-27232, #11824). The pm's hold of 2026-10-30 (merge after the 1.23 cut)
#   is superseded by the owner naming PCP-27171 for main on 2026-11-09; 1.23 is not cut, so it reaches 1.23. If
#   another migration lands first this paragraph and both values below move with it.)
# PCP-27232 (MCPB-CRED-REF): 17 -> 18 (clears the stored credential VALUES of AI-gateway servers: on
#   CP_SERVERS rows whose gateway is mcp/B, TOKEN -> '', HEADERS -> '{}' and OAUTH_CONFIG's clientSecret /
#   dcrInitialAccessToken removed, by MCPHUB_CLEAR_B_SERVER_CREDENTIAL_VALUES(); and CP_SERVER_CREDENTIAL_CLEARS,
#   the NAMES of the servers it cleared, for the Hub's one-time notice. Irreversible by design (pm ruling
#   2026-11-05): the rollback restores no value and drops nothing. The number is claimed at merge: it
#   serializes with #11732 (PCP-27171) and #11325 (PCP-27642), and whichever merges later renumbers this
#   block, its up/down/seed/retained/smoke files, the pin and the version-map value together.)
# PCP-27230 (T0): 16 -> 17 (what the Hub records about a kind-B tool from the gateway's own inventory:
#   CP_TOOLS BOUND_SERVER_ID / BOUND_FINGERPRINT / BOUND_INSTANCE_ID / ABSENT_SINCE / TOOL_DEF_HASH, never
#   half-set by CHECK CP_TOOLS_B_BINDING_WHOLE; CP_SERVERS INVENTORY_STATE / _CHECKED_AT / _DETAIL /
#   _ADMITTED_AT; CP_VIRTUAL_SERVERS TOOL_PINS; GATEWAYS CAPTURE_SEQ / CAPTURE_MARKED_AT /
#   CAPTURE_MARK_DUE_AT / CAPTURE_STATE. All nullable with no default and no backfill, but CAPTURE_SEQ (NOT NULL DEFAULT 0,
#   as APPLY_SEQ); the rollback keeps all of it. Window C, allocated 17 by PCP-25746
#   (manager-aigw's ruling, 2026-10-28); merges AFTER 15 (#11654) and 16 (#11636).)
# PCP-25898 P2 / PCP-27447: 15 -> 16 (CP_SERVERS GATEWAY_ENTITY_ID + its partial unique index, and
#   HUB_ORIGIN DEFAULT '': which gateway MCP server a Hub server is, and whether that is a claim. The
#   server delete removes the gateway server only by this record (1.23 gate 6). Additive; the
#   rollback keeps both. 16 is window C's allocation (F2, PCP-25746): it merges after 14
#   (tp-helm-charts#11507) and 15 (#11654), whose paragraphs sit below this one; only the allocator
#   renumbers, and then this block, 16-up.sql, 16-down.sql and the version-map value move together.)
# PCP-24764 (S6): 14 -> 15 (the LLM store: LLM_PROVIDERS, LLM_MODELS, LLM_CLIENT_KEYS,
#   LLM_KEY_REVOCATIONS and LLM_GATEWAY_POLICIES, five new tables, each a child of GATEWAYS
#   (GATEWAY_ID, ON DELETE CASCADE), that the tp-ai-gateway driver's `llm` section renders. New
#   tables only; the rollback keeps all five and their rows. Needs only GATEWAYS (1-up.sql). 15 is
#   window C's number (PCP-25746); 9-14 merge first (14 is PCP-26328's tombstones), and if the
#   order changes this paragraph and both values below move with it.)
# PCP-26328: 13 -> 14 (CP_GATEWAY_TOMBSTONES — the gateway objects a data plane removed through the
#   Hub; a push removes a gateway server only when a row there names it. A new table with CHECKs on
#   its vocabularies; its rollback keeps it. Merges AFTER 13 (#11542, CP_TOOLS.UPSTREAM_NAME), which
#   follows 9 to 12.)
# PCP-25921: 12 -> 13 (CP_TOOLS UPSTREAM_NAME, nullable with no default and no backfill: the name an
#   upstream MCP server publishes for a tool, exactly as published, kept beside the slug that a
#   federated tool's NAME and PROTOCOL_NAME hold. Additive; the rollback keeps the column. 13 is the
#   last file of window B (the F2 lane, PCP-25746): 9 is tp-helm-charts#11251, 10 #11242, 11 #11544,
#   12 #11531, then this one, with one core-cp-scripts rebuild and one repin (#11501). It depends on
#   none of them for content; if the order changes, this block, 13-up.sql, 13-down.sql and the
#   version-map value are renumbered together.)
# PCP-25748: 11 -> 12 (the MCP section of the tp-ai-gateway driver: CP_SERVERS CREDENTIAL_SECRET_NAME and
#   CREDENTIAL_HEADER, nullable with no default, the NAME of the Secret that holds a mcp/B server's upstream
#   credential and the header it is sent in; and OAUTH_JWKS_CACHE, the issuer JWKS the Hub fetched, with its
#   max-age. Additive; the rollback keeps all of it. Written as 15, renumbered to 12 when the window's order
#   was set: 9 (#11251), 10 (#11242) and 11 (#11544) merge first. Merges AFTER 11.)
# PCP-24764: 10 -> 11 (GATEWAY_SNAPSHOTS EFFECTIVE_HASH, ERROR and DETAIL, the unified engine
#   driver's apply ledger record, nullable with no default. Additive; the rollback keeps all three.
#   Needs the GATEWAY_SNAPSHOTS table, 10 (tibco/tp-helm-charts#11242), so it merges after that
#   table is on main. 11 is its place in window B (2026-10-26: 9 #11251, 10 #11242, 11 this, 12
#   #11531); written as a placeholder 17 and renumbered. If the order changes, the pm's standing rule
#   of 2026-10-25 applies: main's CURRENT_VERSION + 1 at merge, and both values below move with it.)
# PCP-25746: 9 -> 10 (GATEWAYS CAPABILITIES + ENGINE_SCHEMA_VERSION, and the GATEWAY_SNAPSHOTS
#   table — the Hub foundation for tp-ai-gateway (mcp/B): what a row has enabled, the snapshot
#   schema its engine accepts, and the per-gateway snapshot record. Additive only. Merges AFTER
#   9, PCP-25873's CP_SERVERS AUTH_OWNER (#11251).)
# PCP-25873: 8 -> 9 (CP_SERVERS AUTH_OWNER — the Hub's claim on an operator auth change the
#   gateway has not confirmed, so a manual pull keeps that change until it is pushed. Nullable,
#   no default, no backfill: NULL is "no claim", today's behaviour).
# PCP-24764, PCP-27166: 7 -> 8 (GATEWAYS APPLY_SEQ BIGINT NOT NULL DEFAULT 0, the unified engine
#   driver's send counter, and GATE_MARK_SEQ / GATE_MARK_REVISION, the generation gate's base pointer,
#   nullable and never half-set by CHECK GATEWAYS_GATE_MARK_WHOLE. Additive; the rollback keeps all
#   three and the CHECK. Needs only GATEWAYS (1-up.sql). 8 is main's next number (manager-hub,
#   2026-10-25); it goes to whichever migration pair (with its core-cp-scripts rebuild and re-pin) is
#   mergeable first, and if another lands first this paragraph and both values below move with it.)
# PCP-24560: 6 -> 7 (DATA, not DDL: rewrite RetryWithBackoffPlugin bindings stuck in the legacy
#   'enforce' blocking token to 'transform'. The plugin cannot produce a deny, so PCP-23515's
#   attach default mis-blocked it; it was added to the non-gating catalog after version 2 shipped,
#   so its data correction needs its own file — same shape as 2-up.sql PART B, one plugin).
# PCP-24963: 5 -> 6 (CP_SERVERS INJECTABLE_HEADERS — the per-server allow-list of header NAMES
#   a gateway plugin may inject onto the upstream request. Nullable with NO DEFAULT, breaking
#   the CP_SERVERS house style on purpose: NULL "never declared" and '[]' "explicitly revoked"
#   are opposite instructions to a gateway whose guard is `is not None`).
# PCP-24759 (AC 5): 4 -> 5 (GATEWAYS RUNTIME_HEALTH + observation time/error, DESIRED_ and
#   APPLIED_CONFIG_REVISION — health and applied configuration, separated from liveness).
# PCP-24759: 3 -> 4 (GATEWAYS BUSINESS_TYPE + GATEWAY_KIND — the gateway product pair).
# PCP-24482: 2 -> 3 (GATEWAYS reported_* version columns + PLACEMENT).
# ⚠️ NEITHER VALUE REACHES THE APPLY LOOP. Both are overwritten before it runs:
#   PREVIOUS_VERSION — upgradeDBSchema reads it from the live DB (`SELECT VERSION FROM
#     …SCHEMA_VERSION`), forcing 1 when that read is empty; rollbackDBSchema and the dispatcher
#     do the same.
#   CURRENT_VERSION  — runManualSchemaAction and manageDbSchemaCommand each `unset` it, source
#     this file, then `export` it from the version-map resolution.
# What CURRENT_VERSION IS load-bearing for is invariant 1 in
# scripts/database/tests/migration-invariants.bats, which asserts it equals the highest N-up.sql
# shipped here. PREVIOUS_VERSION is checked by nothing; it is kept in step by convention, as
# every peer service's metadata.bash does.
#
# ⚠️ DO NOT RE-DERIVE THE OLD CLAIM that leaving a value behind would make the loop re-run the
# previous N-up.sql — it reads plausibly, it is false, and it has now been written here twice.
#
# (Symbols, not line offsets, deliberately: an offset drifts on the next edit above it and
# nothing fails. Grep the function names.)
# PCP-27614 P3: mcphub 20 -> 21 (AI_GATEWAY_AGENT_TOKENS mint metadata), provisional.
# PCP-27171 follow-up tombstones provisionally uses 22; PCP-27614 P7 kid acknowledgements provisionally use 23.
# Re-take the next main number at merge and renumber this whole dependent chain if merge order changes.
PREVIOUS_VERSION=22
CURRENT_VERSION=23
