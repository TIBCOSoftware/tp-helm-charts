-- Copyright (c) 2026. Cloud Software Group, Inc.
-- This file is subject to the license terms contained in the license file distributed with this file.

-- Rollback of schema version 22 to 21. Keep the tombstone rows and the no-cascade constraint:
-- restoring ON DELETE CASCADE would either fail with orphan rows or make future gateway deletion
-- erase revocations. Rollback changes only the version marker, as 21-down.sql does for metadata.

BEGIN;

UPDATE SCHEMA_VERSION SET VERSION = 21;

COMMIT;
