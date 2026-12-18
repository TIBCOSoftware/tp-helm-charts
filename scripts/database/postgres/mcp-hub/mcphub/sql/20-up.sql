-- Copyright (c) 2026. Cloud Software Group, Inc.
-- This file is subject to the license terms contained
-- in the license file that is distributed with this file.

-- The backfill runs only in the block that adds the column: on a row a Hub at 20 wrote, DESCRIPTION is the operator's
-- text, and a re-run would move one that starts with a Hub text.
-- The backfill keys on the text alone, never the status: an operator can edit the description of a failed or deploying
-- row, and a health probe can set a failed row online and keep the Hub's text. The list holds the fixed texts of every
-- Hub that can upgrade to 20, not only the latest Hub's.
-- They match by substr, not LIKE: '_' is a LIKE wildcard.

BEGIN;

DO $$
BEGIN
    ALTER TABLE GATEWAYS ADD COLUMN DEPLOY_NOTE TEXT NOT NULL DEFAULT '';

    UPDATE GATEWAYS SET DEPLOY_NOTE = DESCRIPTION, DESCRIPTION = ''
     WHERE ORIGIN = 'cp_dp'
       AND DESCRIPTION IS NOT NULL AND DESCRIPTION <> ''
       AND DEPLOY_NOTE = ''
       AND (DESCRIPTION IN ('phase:deprovision','phase:resolve','phase:render','phase:install','converge:timeout')
            OR substr(DESCRIPTION, 1, length('Provisioning failed: ')) = 'Provisioning failed: '
            OR substr(DESCRIPTION, 1, length('Deploy failed: ')) = 'Deploy failed: '
            OR substr(DESCRIPTION, 1, length('Re-provisioning failed: ')) = 'Re-provisioning failed: '
            OR substr(DESCRIPTION, 1, length('Redeploy failed: ')) = 'Redeploy failed: '
            OR substr(DESCRIPTION, 1, length('Upgrade failed: ')) = 'Upgrade failed: '
            OR substr(DESCRIPTION, 1, length('Deprovision failed: ')) = 'Deprovision failed: '
            OR substr(DESCRIPTION, 1, length('Redeploy deprovision failed: ')) = 'Redeploy deprovision failed: '
            OR substr(DESCRIPTION, 1, length('Redeploy did not complete: ')) = 'Redeploy did not complete: '
            OR substr(DESCRIPTION, 1, length('Redeploy not applied: ')) = 'Redeploy not applied: '
            OR substr(DESCRIPTION, 1, length('Provisioning succeeded but no capability_instance_id'))
               = 'Provisioning succeeded but no capability_instance_id'
            OR substr(DESCRIPTION, 1, length('A gateway for this capability instance already exists'))
               = 'A gateway for this capability instance already exists'
            OR substr(DESCRIPTION, 1, length('Deployment was interrupted before it finished'))
               = 'Deployment was interrupted before it finished'
            OR substr(DESCRIPTION, 1, length('A gateway with the same name already exists on this Data Plane and was not adopted.'))
               = 'A gateway with the same name already exists on this Data Plane and was not adopted.');
EXCEPTION WHEN duplicate_column THEN NULL;
END $$;

UPDATE SCHEMA_VERSION SET VERSION = 20;

COMMIT;
