-- Copyright (c) 2026. Cloud Software Group, Inc.
-- This file is subject to the license terms contained
-- in the license file that is distributed with this file.

-- Moves only the version: DEPLOY_NOTE stays, and moving its text back into DESCRIPTION would overwrite what operators
-- wrote there since the upgrade.

BEGIN;

UPDATE SCHEMA_VERSION SET VERSION = 19;

COMMIT;
