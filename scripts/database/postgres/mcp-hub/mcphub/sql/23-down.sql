-- Copyright (c) 2026. Cloud Software Group, Inc.
-- This file is subject to the license terms contained with this file.

-- Provisional rollback retains acknowledgement data, matching 21-down and 22-down.
BEGIN;
UPDATE SCHEMA_VERSION SET VERSION = 22;
COMMIT;
