-- Copyright (c) 2026. Cloud Software Group, Inc.
-- This file is subject to the license terms contained with this file.

-- Schema version 23 (PCP-27614 P7): record the latest applied-revision key acknowledgement per gateway.
-- Provisional: P3 21 and PCP-27171 22 are provisional, and this table is provisionally 23.
-- Re-take and rename at merge; whichever migration merges first receives the next main number.

BEGIN;

CREATE TABLE IF NOT EXISTS AI_GATEWAY_AGENT_KEY_ACKS (
    GATEWAY_ID      VARCHAR(255) NOT NULL,
    CONFIRMED_KIDS  JSONB NOT NULL CHECK (jsonb_typeof(CONFIRMED_KIDS) = 'array'),
    CONFIRMED_AT    TIMESTAMPTZ NOT NULL,
    CONFIG_REVISION VARCHAR(255) NOT NULL,
    CONSTRAINT AI_GATEWAY_AGENT_KEY_ACKS_PKEY PRIMARY KEY (GATEWAY_ID),
    CONSTRAINT AI_GATEWAY_AGENT_KEY_ACKS_GATEWAY_FKEY
      FOREIGN KEY (GATEWAY_ID) REFERENCES GATEWAYS(ID) ON DELETE CASCADE,
    CONSTRAINT AI_GATEWAY_AGENT_KEY_ACKS_GATEWAY_LENGTH CHECK (char_length(GATEWAY_ID) BETWEEN 1 AND 255),
    CONSTRAINT AI_GATEWAY_AGENT_KEY_ACKS_REVISION_LENGTH CHECK (char_length(CONFIG_REVISION) BETWEEN 1 AND 255)
);

UPDATE SCHEMA_VERSION SET VERSION = 23;

COMMIT;
