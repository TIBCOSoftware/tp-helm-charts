-- Copyright (c) 2023-2026. Cloud Software Group, Inc.
-- This file is subject to the license terms contained
-- in the license file that is distributed with this file.
--
-- tibco-cp-ai-agent schema version 7 (release 1.23).
--
-- A Google Vertex AI connection (auth_method 'gcp_service_account')
-- stores no secret, exactly like a Bedrock assume-role connection. Vertex is
-- called as TESSA's own Google service account, which the customer grants a role
-- on their project; nothing of the customer's is stored. This widens the
-- assume-role no-stored-secret constraint from 6-up.sql to both keyless methods,
-- under the same name (the invariant is one idea). Agent twin: migration 009.
--
-- conversation_logs_file_context gains a nullable `attachments` column:
-- the per-file records (name, size, used/skipped + reason) behind the chat's "which
-- files were used" line. Metadata only, never file content. Agent twin: the runtime
-- ALTER in the conversation store, which also adds it on first use.
--
-- Transactional and safe to re-run: the repair touches only Vertex rows holding a
-- secret, the constraint is dropped and re-added, and the column is added only if
-- missing.

BEGIN;

UPDATE tenant_llm_providers
   SET api_key = NULL,
       credentials = NULL
 WHERE auth_method = 'gcp_service_account'
   AND (
        (api_key IS NOT NULL AND btrim(api_key) <> '')
        OR (credentials IS NOT NULL AND btrim(credentials) NOT IN ('', '{}'))
   );

ALTER TABLE tenant_llm_providers
    DROP CONSTRAINT IF EXISTS tenant_llm_providers_assume_role_no_secret;

ALTER TABLE tenant_llm_providers
    ADD CONSTRAINT tenant_llm_providers_assume_role_no_secret
    CHECK (
        auth_method NOT IN ('aws_assume_role', 'gcp_service_account')
        OR (
            (credentials IS NULL OR btrim(credentials) IN ('', '{}'))
            AND (api_key IS NULL OR btrim(api_key) = '')
        )
    );

-- The table is created by the agent on its first file upload,
-- so on a fresh install it does not exist yet: IF EXISTS keeps the upgrade from
-- aborting there, and the agent creates the table with the column. Nullable with no
-- default, so existing rows are untouched and there is no table rewrite.
ALTER TABLE IF EXISTS conversation_logs_file_context
    ADD COLUMN IF NOT EXISTS attachments TEXT;

-- Deleting a chat session marks its uploaded-file summaries with
-- deleted_at (0 = active), like conversation_logs, instead of erasing them; the agent
-- erases them only when CONVERSATION_HARD_DELETE is on. Same IF EXISTS reasoning as
-- above. A constant default is metadata-only, no table rewrite.
ALTER TABLE IF EXISTS conversation_logs_file_context
    ADD COLUMN IF NOT EXISTS deleted_at BIGINT DEFAULT 0;

UPDATE SCHEMA_VERSION
   SET version = 7,
       description = 'Vertex (gcp_service_account) connections store no secret';

COMMIT;
