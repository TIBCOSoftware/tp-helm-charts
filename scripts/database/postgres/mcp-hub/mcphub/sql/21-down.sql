-- Copyright (c) 2026. Cloud Software Group, Inc.
-- This file is subject to the license terms contained
-- in the license file distributed with this file.

-- Rollback of schema version 21 (PCP-27614 P3) to 20.
-- Retain mint metadata and its index so a rollback never destroys token ownership/expiry evidence.

BEGIN;

UPDATE SCHEMA_VERSION SET VERSION = 20;

COMMIT;
