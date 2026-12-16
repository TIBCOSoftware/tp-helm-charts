-- Copyright (c) 2026. Cloud Software Group, Inc.
-- This file is subject to the license terms contained
-- in the license file that is distributed with this file.

-- Rollback of schema version 10 (PCP-25746) — back to version 9.
--
-- ⚠️ THIS DELIBERATELY DROPS NOTHING — not the GATEWAY_SNAPSHOTS table, not the
-- GATEWAYS.CAPABILITIES or GATEWAYS.ENGINE_SCHEMA_VERSION columns — following 3-down.sql,
-- 4-down.sql and 5-down.sql. A rollback exists to get a CP running again, and the realistic
-- sequence leaves some Hub pods already on the new image. Dropping an object they name turns a
-- cosmetic problem into errors on live paths: 42703 (undefined column) on a gateway create that
-- records capabilities, 42P01 (undefined table) for a pod that records a snapshot.
--
-- ⚠️ WHAT DROPPING THEM WOULD DESTROY IS IDENTITY AND EVIDENCE. CAPABILITIES is what each
-- tp-ai-gateway row has enabled; drop it and those rows can no longer say what they serve.
-- GATEWAY_SNAPSHOTS is the record of which configuration each gateway was given, and when ("what
-- was running when"); a rollback performed BECAUSE a configuration went wrong would erase the
-- only stored trace of the revisions involved, at exactly the moment someone needs it.
-- Retention costs two nullable columns and one table.
--
-- ⇒ IF THESE OBJECTS MUST GENUINELY BE REMOVED — a schema audit, not a rollback — that is its own
-- forward migration, and it should say in its own text what evidence it is discarding.
--
-- ⚠️ NOTHING IN THIS REPO CHECKS THIS BODY: down files are not in the sha256 pin set, and
-- migration-invariants invariant 8 checks only that this FILE EXISTS. tp-mcp-hub's
-- backend/tests/gateway-pair-down-migration.test.ts sweeps every *-down.sql body, and its
-- PCP-25746 case fails if a down file drops GATEWAY_SNAPSHOTS, CAPABILITIES or
-- ENGINE_SCHEMA_VERSION.
BEGIN;

-- UPDATE, never INSERT — see the note in 10-up.sql.
UPDATE SCHEMA_VERSION SET VERSION = 9;

COMMIT;
