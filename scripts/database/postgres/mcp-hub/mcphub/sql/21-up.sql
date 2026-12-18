-- Copyright (c) 2026. Cloud Software Group, Inc.
-- This file is subject to the license terms contained
-- in the license file distributed with this file.

-- Schema version 21 (PCP-27614 P3): durable metadata for Hub-minted AI Gateway agent tokens.
-- It stores claims and ownership needed to validate/revoke a jti, never the bearer token or key material.
-- No gateway foreign key: retained mint metadata is a tombstone after gateway deletion.
--
-- Numbering: 20 was the mcphub CURRENT_VERSION on origin/main when this P3 worktree was created from
-- 82c473479e. Re-take the next unused mcphub number from origin/main at merge; rename this file and
-- move the version values together if another migration lands first.

BEGIN;

CREATE TABLE IF NOT EXISTS AI_GATEWAY_AGENT_TOKENS (
    JTI          VARCHAR(128) COLLATE "C" NOT NULL,
    -- Intentionally no FK: mint metadata is a tombstone and must survive gateway deletion.
    -- The P5 verifier denies by default when the referenced gateway row no longer exists.
    GATEWAY_ID   VARCHAR(255) NOT NULL,
    VS_ID        VARCHAR(255) NOT NULL,
    SUB          VARCHAR(512) NOT NULL,
    KID          VARCHAR(64)  NOT NULL,
    IAT          BIGINT       NOT NULL,
    EXP          BIGINT       NOT NULL,
    MINTED_BY    VARCHAR(255) NOT NULL,

    CONSTRAINT AI_GATEWAY_AGENT_TOKENS_PKEY PRIMARY KEY (JTI),
    CONSTRAINT AI_GATEWAY_AGENT_TOKENS_JTI_LENGTH CHECK (char_length(JTI) BETWEEN 1 AND 128),
    CONSTRAINT AI_GATEWAY_AGENT_TOKENS_GATEWAY_LENGTH CHECK (char_length(GATEWAY_ID) BETWEEN 1 AND 255),
    CONSTRAINT AI_GATEWAY_AGENT_TOKENS_VS_LENGTH CHECK (char_length(VS_ID) BETWEEN 1 AND 255),
    CONSTRAINT AI_GATEWAY_AGENT_TOKENS_SUB_LENGTH CHECK (char_length(SUB) BETWEEN 1 AND 512),
    CONSTRAINT AI_GATEWAY_AGENT_TOKENS_KID_LENGTH CHECK (char_length(KID) BETWEEN 1 AND 64),
    CONSTRAINT AI_GATEWAY_AGENT_TOKENS_MINTED_BY_LENGTH CHECK (char_length(MINTED_BY) BETWEEN 1 AND 255),
    CONSTRAINT AI_GATEWAY_AGENT_TOKENS_EXP_AFTER_IAT CHECK (EXP > IAT)
);

CREATE INDEX IF NOT EXISTS IDX_AI_GATEWAY_AGENT_TOKENS_GATEWAY_VS_EXP
    ON AI_GATEWAY_AGENT_TOKENS (GATEWAY_ID, VS_ID, EXP);

UPDATE SCHEMA_VERSION SET VERSION = 21;

COMMIT;
