-- Copyright (c) 2026. Cloud Software Group, Inc.
-- This file is subject to the license terms contained in the license file distributed with this file.

-- Schema version 22 (PCP-27171 tombstones): revocations outlive deletion of their gateway row.
-- PCP-27614 P3 provisionally occupies mcphub 21; P3 must land first. Re-take this number at merge.
-- Do not edit released 19-up.sql: this is an additive constraint change after that migration.

BEGIN;

ALTER TABLE AI_GATEWAY_TOKEN_REVOCATIONS
    DROP CONSTRAINT IF EXISTS AI_GATEWAY_TOKEN_REVOCATIONS_GATEWAY_ID_FKEY;

UPDATE SCHEMA_VERSION SET VERSION = 22;

COMMIT;
