-- Copyright (c) 2026. Cloud Software Group, Inc.
-- This file is subject to the license terms contained
-- in the license file that is distributed with this file.

-- ============================================================================
-- PCP-10543: Drop raw-subscription and raw-user tables
--
-- The raw-subscription and raw-user features have been removed from the
-- tp-cp-user-subscriptions service. Drop the tables, archive tables, and
-- trigger function that are no longer used.
-- ============================================================================

-- Drop triggers first (CASCADE on the tables would handle this, but being
-- explicit keeps the intent clear).
DROP TRIGGER IF EXISTS VALIDATE_RAW_SUBSCRIPTION_INSERT ON V2_RAW_SUBSCRIPTIONS;
DROP TRIGGER IF EXISTS SET_MODIFIED_TIME ON V2_RAW_SUBSCRIPTIONS;
DROP TRIGGER IF EXISTS SET_CREATED_TIME ON V2_RAW_USERS;
DROP TRIGGER IF EXISTS SET_MODIFIED_TIME ON V2_RAW_USERS;

-- Drop the trigger function.
DROP FUNCTION IF EXISTS VALIDATE_RAW_SUBSCRIPTION() CASCADE;

-- Drop the main tables (CASCADE drops the FK constraint to V2_EXTERNAL_ACCOUNT_TYPES).
DROP TABLE IF EXISTS V2_RAW_SUBSCRIPTIONS CASCADE;
DROP TABLE IF EXISTS V2_RAW_USERS CASCADE;

-- Drop the archive tables.
DROP TABLE IF EXISTS V2_ARCHIVED_RAW_SUBSCRIPTIONS CASCADE;
DROP TABLE IF EXISTS V2_ARCHIVED_RAW_USERS CASCADE;






ALTER TABLE V3_DATA_PLANES ADD COLUMN IF NOT EXISTS MON_LAST_STATUS_UPDATED BIGINT DEFAULT (EXTRACT(EPOCH FROM NOW())::BIGINT);
ALTER TABLE V3_DATA_PLANES ADD COLUMN IF NOT EXISTS MON_MESSAGE TEXT;

ALTER TABLE V3_DATA_PLANES ADD COLUMN IF NOT EXISTS CONNECTIVITY_STATUS BOOLEAN DEFAULT false;
ALTER TABLE V3_DATA_PLANES ADD COLUMN IF NOT EXISTS CONNECTIVITY_STATUS_LAST_UPDATED BIGINT DEFAULT (EXTRACT(EPOCH FROM NOW())::BIGINT);


ALTER TABLE V3_CAPABILITY_INSTANCES ADD COLUMN IF NOT EXISTS MON_LAST_STATUS_UPDATED BIGINT DEFAULT (EXTRACT(EPOCH FROM NOW())::BIGINT);
ALTER TABLE V3_CAPABILITY_INSTANCES ADD COLUMN IF NOT EXISTS MON_MESSAGE TEXT;

ALTER TABLE V3_RESOURCE_INSTANCES ADD COLUMN IF NOT EXISTS MON_LAST_STATUS_UPDATED BIGINT;
ALTER TABLE V3_RESOURCE_INSTANCES ADD COLUMN IF NOT EXISTS MON_MESSAGE TEXT;



CREATE TABLE IF NOT EXISTS V3_CAPABILITY_INSTANCE_SERVICES_STATUS (
                                                                      NAME VARCHAR(50),
    CAPABILITY_INSTANCE_ID VARCHAR(255),
    STATUS VARCHAR(16),
    LAST_UPDATED INT,
    MESSAGE TEXT,
    PRIMARY KEY (NAME, CAPABILITY_INSTANCE_ID)
    );


CREATE TABLE IF NOT EXISTS V3_HOMEPAGE_METRICS (
                                                   SUBSCRIPTION_ID VARCHAR(50),
    CAPABILITY_ID VARCHAR(50),
    METRIC_ID VARCHAR(50),
    REGION VARCHAR(50),
    HOST_CLOUD_TYPE VARCHAR(50),
    HISTORY jsonb,
    LAST_UPDATED INT,
    CONSTRAINT V3_HOMEPAGE_METRICS_PKEY PRIMARY KEY (SUBSCRIPTION_ID, METRIC_ID, CAPABILITY_ID, REGION, HOST_CLOUD_TYPE)
    );


DROP TRIGGER IF EXISTS MON_INSERT_CONN_STATUS ON V3_DATA_PLANES;
DROP FUNCTION IF EXISTS MON_PROC_INSERT_CONN_STATUS() CASCADE;
DROP FUNCTION IF EXISTS MON_TRIGGER_SET_CONN_LAST_UPDATED() CASCADE;
DROP TABLE IF EXISTS MON_DP_CONNECTIVITY_STATUS;

DROP TABLE IF EXISTS MON_FINOPS_MIGRATION_MARKER;


CREATE TABLE IF NOT EXISTS V3_TELEMETRY_RUNNING_APP_INSTANCES (
                                                                  DATAPLANE_ID VARCHAR,
                                                                  SUBSCRIPTION_ID VARCHAR,
                                                                  APP_ID VARCHAR,
                                                                  CAPABILITY_ID VARCHAR,
                                                                  CONNECTORS VARCHAR,
                                                                  TAGS VARCHAR,
                                                                  RAI NUMERIC,
                                                                  DATED DATE,
                                                                  PRIMARY KEY (DATAPLANE_ID, APP_ID, DATED)
    );

CREATE TABLE IF NOT EXISTS V3_TELEMETRY_CLIENT_CONNECTIONS (
                                                               DATAPLANE_ID VARCHAR,
                                                               SUBSCRIPTION_ID VARCHAR,
                                                               CAPABILITY_ID VARCHAR,
                                                               CAPABILITY_INSTANCE_ID VARCHAR,
                                                               CONNECTIONS NUMERIC,
                                                               DATED DATE,
                                                               PRIMARY KEY (DATAPLANE_ID, CAPABILITY_ID, CAPABILITY_INSTANCE_ID, DATED)
    );

CREATE TABLE IF NOT EXISTS V3_TELEMETRY_ADAPTERS (
                                                     DATAPLANE_ID VARCHAR,
                                                     SUBSCRIPTION_ID VARCHAR,
                                                     CAPABILITY_ID VARCHAR,
                                                     ADAPTERS VARCHAR,
                                                     DATED DATE,
                                                     PRIMARY KEY (DATAPLANE_ID, CAPABILITY_ID, DATED)
    );

CREATE TABLE IF NOT EXISTS V3_TELEMETRY_PROCESSORS (
                                                       DATAPLANE_ID VARCHAR,
                                                       SUBSCRIPTION_ID VARCHAR,
                                                       CAPABILITY_ID VARCHAR,
                                                       AGENT_IP VARCHAR,
                                                       PROCESSORS NUMERIC,
                                                       DATED DATE,
                                                       PRIMARY KEY (DATAPLANE_ID, AGENT_IP, CAPABILITY_ID, DATED)
    );



UPDATE schema_version SET version = 25;
