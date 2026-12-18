-- Copyright (c) 2026. Cloud Software Group, Inc.
-- This file is subject to the license terms contained
-- in the license file that is distributed with this file.

-- Rollback of 26-up.sql (license + token expiration alerts).


CREATE OR REPLACE FUNCTION cr_ri_to_credential(md JSONB, ri_id TEXT) RETURNS JSONB AS $$
    SELECT jsonb_strip_nulls(jsonb_build_object(
        'username',   NULLIF((SELECT f->>'value' FROM jsonb_array_elements(md->'fields') f WHERE f->>'key' = 'username'), ''),
        'password',   NULLIF((SELECT f->>'value' FROM jsonb_array_elements(md->'fields') f WHERE f->>'key' = 'password'), ''),
        'url',        COALESCE((SELECT f->>'value' FROM jsonb_array_elements(md->'fields') f WHERE f->>'key' = 'url'), ''),
        'repository', COALESCE((SELECT f->>'value' FROM jsonb_array_elements(md->'fields') f WHERE f->>'key' = 'repository'), ''),
        'id',         NULLIF(ri_id, ''),
        'secret',     NULLIF((SELECT f->>'value' FROM jsonb_array_elements(md->'fields') f WHERE f->>'key' = 'secret'), '')
    ));
$$ LANGUAGE sql IMMUTABLE;

BEGIN;

LOCK TABLE v2_subscriptions      IN SHARE ROW EXCLUSIVE MODE;
LOCK TABLE v3_data_planes        IN SHARE ROW EXCLUSIVE MODE;
LOCK TABLE v3_resource_instances IN SHARE ROW EXCLUSIVE MODE;

DO $$
DECLARE
    rec RECORD;
    has_col BOOLEAN;
BEGIN
    SELECT EXISTS (
        SELECT 1 FROM information_schema.columns
        WHERE table_name = 'v2_subscriptions' AND column_name = 'container_registry_credential'
    ) INTO has_col;

    IF NOT has_col THEN
        RAISE NOTICE 'v2_subscriptions.container_registry_credential missing, skipping reverse-backfill';
        RETURN;
    END IF;

    FOR rec IN
        SELECT s.subscription_id, ri.resource_instance_metadata AS md, ri.resource_instance_id AS ri_id
        FROM (SELECT DISTINCT subscription_id, resource_instance_ids FROM v2_subscriptions) s
        JOIN LATERAL (
            SELECT r.resource_instance_metadata, r.resource_instance_id
            FROM v3_resource_instances r
            WHERE r.resource_id = 'CONTAINERREGISTRY'
              AND r.scope = 'SUBSCRIPTION'
              AND r.scope_id = s.subscription_id
              AND r.resource_instance_id = ANY(COALESCE(s.resource_instance_ids, '{}'))
            LIMIT 1
        ) ri ON TRUE
    LOOP
        UPDATE v2_subscriptions
        SET container_registry_credential = cr_ri_to_credential(rec.md, rec.ri_id)
        WHERE subscription_id = rec.subscription_id;
    END LOOP;
END $$;

DO $$
DECLARE
    rec RECORD;
    has_col BOOLEAN;
BEGIN
    SELECT EXISTS (
        SELECT 1 FROM information_schema.columns
        WHERE table_name = 'v3_data_planes' AND column_name = 'container_registry_credential'
    ) INTO has_col;

    IF NOT has_col THEN
        RAISE NOTICE 'v3_data_planes.container_registry_credential missing, skipping reverse-backfill';
        RETURN;
    END IF;

    FOR rec IN
        SELECT dp.dp_id, ri.resource_instance_metadata AS md, ri.resource_instance_id AS ri_id
        FROM v3_data_planes dp
        JOIN LATERAL (
            SELECT r.resource_instance_metadata, r.resource_instance_id
            FROM v3_resource_instances r
            WHERE r.resource_id = 'CONTAINERREGISTRY'
              AND r.resource_instance_id = ANY(COALESCE(dp.resource_instance_ids, '{}'))
            ORDER BY CASE WHEN r.scope = 'DATAPLANE' THEN 0 ELSE 1 END
            LIMIT 1
        ) ri ON TRUE
    LOOP
        UPDATE v3_data_planes
        SET container_registry_credential = cr_ri_to_credential(rec.md, rec.ri_id)
        WHERE dp_id = rec.dp_id;
    END LOOP;
END $$;

UPDATE v2_subscriptions s
SET resource_instance_ids = COALESCE((
        SELECT array_agg(x ORDER BY ord)
        FROM unnest(s.resource_instance_ids) WITH ORDINALITY AS t(x, ord)
        WHERE x NOT IN (SELECT resource_instance_id FROM v3_resource_instances WHERE resource_id = 'CONTAINERREGISTRY')
    ), '{}')
WHERE s.resource_instance_ids && (
        SELECT COALESCE(array_agg(resource_instance_id::text), '{}'::text[])
        FROM v3_resource_instances WHERE resource_id = 'CONTAINERREGISTRY'
    );

UPDATE v3_data_planes dp
SET resource_instance_ids = COALESCE((
        SELECT array_agg(x ORDER BY ord)
        FROM unnest(dp.resource_instance_ids) WITH ORDINALITY AS t(x, ord)
        WHERE x NOT IN (SELECT resource_instance_id FROM v3_resource_instances WHERE resource_id = 'CONTAINERREGISTRY')
    ), '{}')
WHERE dp.resource_instance_ids && (
        SELECT COALESCE(array_agg(resource_instance_id::text), '{}'::text[])
        FROM v3_resource_instances WHERE resource_id = 'CONTAINERREGISTRY'
    );

DELETE FROM v3_resource_instances WHERE resource_id = 'CONTAINERREGISTRY';
DELETE FROM v3_resources          WHERE resource_id = 'CONTAINERREGISTRY';

COMMIT;

DROP FUNCTION IF EXISTS cr_ri_to_credential(JSONB, TEXT);

-- Remove "alb" from the INGRESS controller enum (restores the value set in 21-up.sql).
UPDATE V3_RESOURCES SET RESOURCE_METADATA = '{"fields":[{"key":"ingressController","enum":["nginx","kong","traefik","openshiftRouter", "haProxy"],"name":"Ingress Controller","dataType":"string","required":true,"fieldType":"dropdown"},{"key":"ingressClassName","name":"Ingress Class Name","regex":"^[a-z0-9]([-a-z0-9]*[a-z0-9])?$","dataType":"string","required":true,"maxLength":"63"},{"key":"fqdn","name":"Default FQDN","regex":"^[a-z0-9]([-a-z0-9]*[a-z0-9])?(\\.[a-z0-9]([-a-z0-9]*[a-z0-9])?)*$","dataType":"string","required":true,"maxLength":"255"},{"key":"annotations","name":"Annotations","dataType":"array","required":false,"maxLength":"255"}]}'
WHERE RESOURCE_ID = 'INGRESS' AND RESOURCE_LEVEL = 'PLATFORM';

-- Restore V3_VIEW_APPS_ON_SUBSCRIPTIONS to its pre-26 definition (21-up.sql), whose
-- MODIFIED_BY / CREATED_BY resolve the stored guid against V2_USERS only. This must run BEFORE the
-- V3_CP_SERVICE_ACCOUNTS drop below: 26-up.sql's definition references that table in its COALESCE
-- fallback subqueries, so the materialized view holds a catalog dependency on it and DROP TABLE
-- would otherwise fail.
--
-- As in 26-up.sql, only the materialized view is dropped -- never CASCADE. 24-up.sql made its refresh
-- function asynchronous (the function names the view in a string and holds no catalog dependency on
-- it), so the function and its triggers must survive; only the unique index is recreated, for
-- REFRESH ... CONCURRENTLY.
DROP MATERIALIZED VIEW IF EXISTS V3_VIEW_APPS_ON_SUBSCRIPTIONS;

CREATE MATERIALIZED VIEW V3_VIEW_APPS_ON_SUBSCRIPTIONS
AS
SELECT
    SUB.SUBSCRIPTION_ID,
    DP.DP_ID,
    DP.NAME as dp_name,
    DP.DESCRIPTION as dp_description,
    DP.HOST_CLOUD_TYPE,
    DP.STATUS as dp_status,
    DP.REGISTERED_REGION,
    DP.RUNNING_REGION,
    DP.TAGS as dp_tags,
    CI.CAPABILITY_INSTANCE_ID,
    CI.CAPABILITY_INSTANCE_NAME,
    CI.CAPABILITY_ID,
    CI.CAPABILITY_INSTANCE_DESCRIPTION,
    (SELECT f->>'value' FROM V3_RESOURCE_INSTANCES NRI, jsonb_array_elements(NRI.RESOURCE_INSTANCE_METADATA->'fields') AS f WHERE NRI.RESOURCE_INSTANCE_ID = ANY(CI.RESOURCE_INSTANCE_IDS) AND NRI.RESOURCE_ID = 'NAMESPACE' AND f->>'key' = 'namespaceName' ORDER BY CASE WHEN NRI.RESOURCE_INSTANCE_METADATA->'fields' @> '[{"key":"isPrimary","value":true}]'::jsonb THEN 0 ELSE 1 END LIMIT 1) as capability_instance_namespace,
    CI.STATUS as capability_instance_status,
    CI.TAGS as capability_instance_tags,
    APPS.CAPABILITY_VERSION as capability_instance_version,
    APPS.APP_ID,
    APPS.APP_NAME,
    APPS.APP_DESCRIPTION,
    APPS.APP_VERSION,
    APPS.STATE as app_state,
    APPS.DESIRED_REPLICAS,
    APPS.TAGS as app_tags,
    APPS.APP_LINKS,
    APPS.EULA as app_eula,
    APPS.RESOURCE_INSTANCE_IDS as app_resource_instance_ids,
    APPS.CREATED_TIME,
    APPS.MODIFIED_TIME,
    (SELECT f->>'value' FROM V3_RESOURCE_INSTANCES NRI, jsonb_array_elements(NRI.RESOURCE_INSTANCE_METADATA->'fields') AS f WHERE NRI.RESOURCE_INSTANCE_ID = ANY(APPS.RESOURCE_INSTANCE_IDS) AND NRI.RESOURCE_ID = 'NAMESPACE' AND f->>'key' = 'namespaceName' ORDER BY CASE WHEN NRI.RESOURCE_INSTANCE_METADATA->'fields' @> '[{"key":"isPrimary","value":true}]'::jsonb THEN 0 ELSE 1 END LIMIT 1) as app_namespace,
    (select CONCAT(U.firstname || ' ',lastname) from v2_users U where U.USER_ENTITY_ID = APPS.MODIFIED_BY)
        as modified_by,
    (select CONCAT(U.firstname|| ' ',lastname) from v2_users U where U.USER_ENTITY_ID = APPS.CREATED_BY)
        as created_by
FROM V2_SUBSCRIPTIONS SUB JOIN V3_DATA_PLANES DP ON SUB.SUBSCRIPTION_ID = DP.SUBSCRIPTION_ID
                          JOIN V3_CAPABILITY_INSTANCES CI ON DP.DP_ID = CI.DP_ID
                          JOIN V3_APPS APPS ON CI.CAPABILITY_INSTANCE_ID = APPS.CAPABILITY_INSTANCE_ID
    WITH DATA;

CREATE UNIQUE INDEX IF NOT EXISTS V3_VIEW_APPS_ON_SUBSCRIPTIONS_INDEX ON V3_VIEW_APPS_ON_SUBSCRIPTIONS (SUBSCRIPTION_ID,REGISTERED_REGION,DP_ID,CAPABILITY_INSTANCE_ID,APP_ID);

-- The references table holds a foreign key to V3_CP_SERVICE_ACCOUNTS, so it goes first.
DROP TRIGGER  IF EXISTS V3_CP_SA_REFS_ALERT_RULE_UPSERT ON V3_RESOURCE_INSTANCES;
DROP TRIGGER  IF EXISTS V3_CP_SA_REFS_ALERT_RULE_DELETE ON V3_RESOURCE_INSTANCES;
DROP FUNCTION IF EXISTS V3_CP_SA_REFS_ALERT_RULE_FN();
DROP TABLE    IF EXISTS V3_CP_SERVICE_ACCOUNT_REFERENCES;

-- Drop the V3_CP_SERVICE_ACCOUNTS table introduced in 26-up.sql.
-- Triggers are dropped automatically via CASCADE when the table is dropped.
DROP TABLE IF EXISTS V3_CP_SERVICE_ACCOUNTS;

-- Drop the authorized-users validation trigger function separately;
-- it survives table DROP because it is not attached to a specific table.
DROP FUNCTION IF EXISTS V3_CP_SA_CHECK_AUTHORIZED_USERS_FN();

-- Remove the 'sa_id' field from both ALERT_RULE variants. Stripped first because
-- 26-up.sql appends it last, keeping this file a reverse-order inverse.
UPDATE v3_resources
SET resource_metadata = jsonb_set(
    resource_metadata,
    '{fields}',
    (
        SELECT jsonb_agg(field ORDER BY ordinality)
        FROM jsonb_array_elements(resource_metadata -> 'fields') WITH ORDINALITY AS t(field, ordinality)
        WHERE field->>'key' != 'sa_id'
    )
)
WHERE resource_id = 'ALERT_RULE'
  AND type IN ('alerts_rule', 'alert_rule_custom')
  AND (resource_metadata -> 'fields' @> '[{"key": "sa_id"}]');

-- Remove the email template fields from both ALERT_RULE variants. Reverses the two
-- jsonb_set appends in 26-up.sql. One statement covers both rows because the keys are identical;
-- only their 'required' flag differed. The custom-variant rollback further down drops the custom row
-- outright, so stripping its fields here is redundant but harmless, and keeps this section a
-- faithful inverse of its counterpart.
UPDATE v3_resources
SET resource_metadata = jsonb_set(
    resource_metadata,
    '{fields}',
    (
        SELECT jsonb_agg(field ORDER BY ordinality)
        FROM jsonb_array_elements(resource_metadata -> 'fields') WITH ORDINALITY AS t(field, ordinality)
        WHERE field->>'key' NOT IN ('emailSubjectTemplate', 'emailBodyTemplate')
    )
)
WHERE resource_id = 'ALERT_RULE'
  AND type IN ('alerts_rule', 'alert_rule_custom')
  AND (resource_metadata -> 'fields' @> '[{"key": "emailBodyTemplate"}]');

-- Remove 'actions' field from basic alert rule (alerts_rule) resource metadata.
-- Reverses the jsonb_set that appended the 'actions' field in 26-up.sql.
UPDATE v3_resources
SET resource_metadata = jsonb_set(
    resource_metadata,
    '{fields}',
    (
        SELECT jsonb_agg(field ORDER BY ordinality)
        FROM jsonb_array_elements(resource_metadata -> 'fields') WITH ORDINALITY AS t(field, ordinality)
        WHERE field->>'key' != 'actions'
    )
)
WHERE resource_id = 'ALERT_RULE'
  AND type = 'alerts_rule'
  AND (resource_metadata -> 'fields' @> '[{"key": "actions"}]');

-- Remove the 'alert_rule_custom' variant registered in 26-up.sql.
DELETE FROM v3_resources
WHERE resource_id = 'ALERT_RULE'
  AND type = 'alert_rule_custom';
CREATE OR REPLACE FUNCTION V3_VIEW_DATA_PLANE_MONITOR_DETAILS_REFRESH()
    RETURNS TRIGGER LANGUAGE plpgsql AS $$
BEGIN
    PERFORM V3_ENQUEUE_MV_REFRESH('V3_VIEW_DATA_PLANE_MONITOR_DETAILS');
    RETURN NULL;
END; $$;

DROP MATERIALIZED VIEW IF EXISTS V3_VIEW_DATA_PLANE_MONITOR_DETAILS CASCADE;
CREATE MATERIALIZED VIEW V3_VIEW_DATA_PLANE_MONITOR_DETAILS
AS
SELECT
    VDP.SUBSCRIPTION_ID,
    json_agg(row_to_json((
        SELECT ColumnName
        FROM (SELECT VDP.DP_ID, VDP.NAME, VDP.REGISTERED_REGION, VDP.RUNNING_REGION, VDP.DP_CONFIG, VDP.STATUS, VDP.HOST_CLOUD_TYPE,
             (SELECT ARRAY_AGG(NRI.RESOURCE_INSTANCE_NAME ORDER BY CASE WHEN NRI.RESOURCE_INSTANCE_METADATA->'fields' @> '[{"key":"isPrimary","value":true}]'::jsonb THEN 0 ELSE 1 END) FROM V3_RESOURCE_INSTANCES NRI WHERE NRI.SCOPE_ID = VDP.DP_ID AND NRI.RESOURCE_ID = 'NAMESPACE' AND NRI.SCOPE = 'DATAPLANE'),
             DPCP.CAPABILITIES, VRI.RESOURCE_INSTANCES)
                 AS ColumnName (DP_ID, NAME, REGISTERED_REGION, RUNNING_REGION, DP_CONFIG, DP_STATUS, HOST_CLOUD_TYPE, NAMESPACES, CAPABILITIES, RESOURCE_INSTANCES)
    ))) DATAPLANES
FROM V3_DATA_PLANES VDP LEFT JOIN (SELECT DP_ID, json_agg(row_to_json((
    SELECT ColumnName
    FROM (
             SELECT CAPABILITY_INSTANCE_ID, CAPABILITY_INSTANCE_NAME, CAPABILITY_INSTANCE_DESCRIPTION, CAPABILITY_ID, DISPLAY_NAME, CI.CAPABILITY_TYPE, CAPABILITY_INSTANCE_METADATA,
             (SELECT f->>'value' FROM V3_RESOURCE_INSTANCES NRI, jsonb_array_elements(NRI.RESOURCE_INSTANCE_METADATA->'fields') AS f WHERE NRI.RESOURCE_INSTANCE_ID = ANY(CI.RESOURCE_INSTANCE_IDS) AND NRI.RESOURCE_ID = 'NAMESPACE' AND f->>'key' = 'namespaceName' ORDER BY CASE WHEN NRI.RESOURCE_INSTANCE_METADATA->'fields' @> '[{"key":"isPrimary","value":true}]'::jsonb THEN 0 ELSE 1 END LIMIT 1),
             CI.VERSION, STATUS, REGION, TAGS)
             AS ColumnName (CAPABILITY_INSTANCE_ID, CAPABILITY_INSTANCE_NAME, CAPABILITY_INSTANCE_DESCRIPTION, CAPABILITY_ID, NAME, CAPABILITY_TYPE, CAPABILITY_INSTANCE_METADATA, NAMESPACE, VERSION, STATUS, REGION, TAGS)
))) CAPABILITIES
                                   FROM (V3_CAPABILITY_INSTANCES CI LEFT JOIN V3_CAPABILITY_METADATA CR USING (CAPABILITY_ID,CAPABILITY_TYPE))
                                   GROUP BY DP_ID) DPCP ON VDP.DP_ID = DPCP.DP_ID LEFT JOIN  (SELECT SCOPE_ID, json_agg(row_to_json((SELECT ColumnName
                                                                                                                                     FROM (SELECT RESOURCE_INSTANCE_ID, RESOURCE_ID, RESOURCE_INSTANCE_METADATA)
                                                                                                                                              AS ColumnName (RESOURCE_INSTANCE_ID, RESOURCE_ID, RESOURCE_INSTANCE_METADATA)
))) AS RESOURCE_INSTANCES FROM V3_RESOURCE_INSTANCES
                                                                                              WHERE  SCOPE = 'DATAPLANE' AND (RESOURCE_ID = 'HAWKDOMAIN' OR RESOURCE_ID = 'BW6TEAAGENT' OR RESOURCE_ID='BETEAAGENT' OR RESOURCE_ID='MSGSERVER' OR RESOURCE_ID='MFTSERVER')
                                                                                              GROUP BY SCOPE_ID) VRI ON VDP.DP_ID = VRI.SCOPE_ID
GROUP BY VDP.SUBSCRIPTION_ID
    WITH DATA;

CREATE UNIQUE INDEX V3_VIEW_DATA_PLANE_MONITOR_DETAILS_INDEX ON V3_VIEW_DATA_PLANE_MONITOR_DETAILS (SUBSCRIPTION_ID);

DROP TRIGGER IF EXISTS V3_VIEW_DATA_PLANE_MONITOR_DETAILS_SH_TRIGGER ON V3_DATA_PLANES;
CREATE TRIGGER V3_VIEW_DATA_PLANE_MONITOR_DETAILS_SH_TRIGGER AFTER
    INSERT OR DELETE OR UPDATE OF SUBSCRIPTION_ID, DP_ID, NAME, REGISTERED_REGION, RUNNING_REGION, DP_CONFIG, STATUS, HOST_CLOUD_TYPE
ON V3_DATA_PLANES
    FOR EACH STATEMENT EXECUTE PROCEDURE V3_VIEW_DATA_PLANE_MONITOR_DETAILS_REFRESH();

DROP TRIGGER IF EXISTS V3_VIEW_DATA_PLANE_MONITOR_DETAILS_CI_TRIGGER ON V3_CAPABILITY_INSTANCES;
CREATE TRIGGER V3_VIEW_DATA_PLANE_MONITOR_DETAILS_CI_TRIGGER AFTER
    INSERT OR DELETE OR UPDATE OF DP_ID, CAPABILITY_INSTANCE_ID, CAPABILITY_INSTANCE_NAME, CAPABILITY_INSTANCE_DESCRIPTION, CAPABILITY_ID, CAPABILITY_TYPE, CAPABILITY_INSTANCE_METADATA, RESOURCE_INSTANCE_IDS, VERSION, STATUS, REGION, TAGS
ON V3_CAPABILITY_INSTANCES
    FOR EACH STATEMENT EXECUTE PROCEDURE V3_VIEW_DATA_PLANE_MONITOR_DETAILS_REFRESH();

DROP TRIGGER IF EXISTS V3_VIEW_DATA_PLANE_MONITOR_DETAILS_CAPABILITY_TRIGGER ON V3_CAPABILITY_METADATA;
CREATE TRIGGER V3_VIEW_DATA_PLANE_MONITOR_DETAILS_CAPABILITY_TRIGGER AFTER
    INSERT OR UPDATE OR DELETE
              ON V3_CAPABILITY_METADATA
                  FOR EACH STATEMENT EXECUTE PROCEDURE V3_VIEW_DATA_PLANE_MONITOR_DETAILS_REFRESH();

DROP TRIGGER IF EXISTS V3_VIEW_DATA_PLANE_MONITOR_DETAILS_RI_TRIGGER ON V3_RESOURCE_INSTANCES;
CREATE TRIGGER V3_VIEW_DATA_PLANE_MONITOR_DETAILS_RI_TRIGGER AFTER
    INSERT OR DELETE
    OR UPDATE OF RESOURCE_INSTANCE_ID, RESOURCE_INSTANCE_NAME, RESOURCE_INSTANCE_METADATA,
                 RESOURCE_ID, SCOPE, SCOPE_ID
    ON V3_RESOURCE_INSTANCES
    FOR EACH STATEMENT EXECUTE PROCEDURE V3_VIEW_DATA_PLANE_MONITOR_DETAILS_REFRESH();



DROP TRIGGER IF EXISTS V3_VIEW_ACCOUNT_ALLOWED_RESOURCE_DP_TRIGGER ON V3_DATA_PLANES;
CREATE TRIGGER V3_VIEW_ACCOUNT_ALLOWED_RESOURCE_DP_TRIGGER AFTER
    INSERT OR UPDATE OR DELETE
ON V3_DATA_PLANES
    FOR EACH STATEMENT EXECUTE PROCEDURE V3_VIEW_ACCOUNT_ALLOWED_RESOURCE_REFRESH();

DROP TRIGGER IF EXISTS V3_VIEW_ALERT_RULE_WITH_EMAIL_RECEIVER_DATA_PLANES_TRIGGER ON V3_DATA_PLANES;
CREATE TRIGGER V3_VIEW_ALERT_RULE_WITH_EMAIL_RECEIVER_DATA_PLANES_TRIGGER
    AFTER INSERT OR UPDATE OR DELETE
    ON V3_DATA_PLANES
    FOR EACH STATEMENT
    EXECUTE PROCEDURE V3_VIEW_ALERT_RULE_WITH_EMAIL_RECEIVER_REFRESH();

DROP TRIGGER IF EXISTS V4_VIEW_DATA_PLANE_MONITOR_DETAILS_SH_TRIGGER ON V3_DATA_PLANES;
CREATE TRIGGER V4_VIEW_DATA_PLANE_MONITOR_DETAILS_SH_TRIGGER AFTER
    INSERT OR UPDATE OR DELETE
              ON V3_DATA_PLANES
                  FOR EACH STATEMENT EXECUTE PROCEDURE V4_VIEW_DATA_PLANE_MONITOR_DETAILS_REFRESH();


DROP TRIGGER IF EXISTS V3_VIEW_ALERT_RULE_WITH_EMAIL_RECEIVER_RI_TRIGGER ON V3_RESOURCE_INSTANCES;
CREATE TRIGGER V3_VIEW_ALERT_RULE_WITH_EMAIL_RECEIVER_RI_TRIGGER AFTER
    INSERT OR UPDATE OR DELETE
    ON V3_RESOURCE_INSTANCES
    FOR EACH STATEMENT
    EXECUTE PROCEDURE V3_VIEW_ALERT_RULE_WITH_EMAIL_RECEIVER_REFRESH();

DROP TRIGGER IF EXISTS V3_VIEW_EMAIL_RECEIVER_WITH_ALERT_RULE_RI_TRIGGER ON V3_RESOURCE_INSTANCES;
CREATE TRIGGER V3_VIEW_EMAIL_RECEIVER_WITH_ALERT_RULE_RI_TRIGGER AFTER
    INSERT OR UPDATE OR DELETE
    ON V3_RESOURCE_INSTANCES
    FOR EACH STATEMENT
    EXECUTE PROCEDURE V3_VIEW_EMAIL_RECEIVER_WITH_ALERT_RULE_REFRESH();

DROP TRIGGER IF EXISTS V3_VIEW_APPS_ON_SUBSCRIPTIONS_RI_TRIGGER ON V3_RESOURCE_INSTANCES;
CREATE TRIGGER V3_VIEW_APPS_ON_SUBSCRIPTIONS_RI_TRIGGER AFTER
    INSERT OR UPDATE OR DELETE
              ON V3_RESOURCE_INSTANCES
                  FOR EACH STATEMENT EXECUTE PROCEDURE V3_VIEW_APPS_ON_SUBSCRIPTIONS_REFRESH();

DROP TRIGGER IF EXISTS V3_VIEW_DATA_PLANE_CAPABILITY_INSTANCES_RI_TRIGGER ON V3_RESOURCE_INSTANCES;
CREATE TRIGGER V3_VIEW_DATA_PLANE_CAPABILITY_INSTANCES_RI_TRIGGER AFTER
    INSERT OR UPDATE OR DELETE
              ON V3_RESOURCE_INSTANCES
                  FOR EACH STATEMENT EXECUTE PROCEDURE V3_VIEW_DATA_PLANE_CAPABILITY_INSTANCES_REFRESH();

-- Drop the generic notification-dedup ledger and its triggers (26-up creates only this table). The
-- extra DROP of the legacy per-license table covers environments that applied an earlier 26.
DROP TRIGGER IF EXISTS UPDATE_CREATED_DATE_OF_V3_EXPIRATION_ALERT_NOTIFICATIONS ON V3_EXPIRATION_ALERT_NOTIFICATIONS;
DROP TRIGGER IF EXISTS UPDATE_MODIFIED_DATE_OF_V3_EXPIRATION_ALERT_NOTIFICATIONS ON V3_EXPIRATION_ALERT_NOTIFICATIONS;
DROP TRIGGER IF EXISTS SET_MODIFIED_BY_OF_V3_EXPIRATION_ALERT_NOTIFICATIONS ON V3_EXPIRATION_ALERT_NOTIFICATIONS;
DROP TABLE IF EXISTS V3_EXPIRATION_ALERT_NOTIFICATIONS;
DROP TABLE IF EXISTS V3_LICENSE_ALERT_NOTIFICATIONS;

-- Remove both expiration ALERT_RULE resource types (license 'expiration_alerts_rule' and token
-- 'token_expiration_alerts_rule') and their instances. Every predicate names RESOURCE_TYPE / TYPE so
-- the capability alert rule (same RESOURCE_ID) survives. Rule instances are removed first
-- (V3_ALERT_RULES_TO_RECEIVERS has no ON DELETE CASCADE on RULE_ID), and before the view restores
-- below, which are populated WITH DATA.
DELETE FROM V3_ALERT_RULES_TO_RECEIVERS
WHERE RULE_ID IN (SELECT RESOURCE_INSTANCE_ID FROM V3_RESOURCE_INSTANCES
                  WHERE RESOURCE_ID = 'ALERT_RULE'
                    AND RESOURCE_TYPE IN ('expiration_alerts_rule', 'token_expiration_alerts_rule'));
DELETE FROM V3_RESOURCE_INSTANCES
WHERE RESOURCE_ID = 'ALERT_RULE'
  AND RESOURCE_TYPE IN ('expiration_alerts_rule', 'token_expiration_alerts_rule');
DELETE FROM V3_RESOURCES
WHERE RESOURCE_ID = 'ALERT_RULE'
  AND TYPE IN ('expiration_alerts_rule', 'token_expiration_alerts_rule');

-- Clean up EMAIL_RECEIVER instances auto-created from a token rule's recipients, left orphaned by the
-- deletes above. Auto-created receivers carry metadata 'autoCreatedBy' = 'TokenExpiration'; only
-- those are removed, and only when no other rule still maps them (NOT EXISTS guard).
DELETE FROM V3_RESOURCE_INSTANCES ER
WHERE ER.RESOURCE_ID = 'EMAIL_RECEIVER'
  AND get_alert_metadata_value(ER.RESOURCE_INSTANCE_METADATA, 'autoCreatedBy') = 'TokenExpiration'
  AND NOT EXISTS (SELECT 1 FROM V3_ALERT_RULES_TO_RECEIVERS ARR
                  WHERE ARR.RECEIVER_ID = ER.RESOURCE_INSTANCE_ID);

-- Restore V3_VIEW_ALERT_RULE_WITH_EMAIL_RECEIVER to its pre-26 definition.
--
-- 26-up.sql widened this view to admit license expiration rules alongside capability rules, added
-- the RESOURCE_TYPE discriminator column, extended the data-plane join to resolve a DATAPLANE-scoped
-- licence, and added two tenant guards. A rollback that only dropped the license objects would leave
-- the widened view in place, with a RESOURCE_TYPE column no pre-26 reader expects. The definition
-- here is 20-up.sql's with one deliberate exception: both of 26-up.sql's tenant guards are kept.
--   * The receiver guard closes a cross-tenant exposure (V3_ALERT_RULES_TO_RECEIVERS is not
--     row-secured, so a forged mapping could otherwise project another tenant's receiver here).
--   * The data-plane guard (DP.SUBSCRIPTION_ID = AR.SCOPE_ID) stops a forged 'dpId' in a rule's
--     metadata from rendering another tenant's data plane into DP_NAME / DP_DETAILS.
-- Neither drops anything a supported write path can produce, so rolling the schema back is no
-- reason to reopen them.
--
-- As in 26-up.sql, only the materialized view is dropped: the refresh function and its three
-- triggers hold no catalog dependency on it (the function passes the view name to
-- V3_ENQUEUE_MV_REFRESH as a string) and must survive. Do not add CASCADE.
DROP MATERIALIZED VIEW IF EXISTS V3_VIEW_ALERT_RULE_WITH_EMAIL_RECEIVER;
CREATE MATERIALIZED VIEW V3_VIEW_ALERT_RULE_WITH_EMAIL_RECEIVER
AS
SELECT
    AR.RESOURCE_INSTANCE_ID AS RESOURCE_INSTANCE_ID,
    AR.RESOURCE_ID AS RESOURCE_ID,
    AR.RESOURCE_INSTANCE_NAME AS RESOURCE_INSTANCE_NAME,
    AR.RESOURCE_INSTANCE_DESCRIPTION AS RESOURCE_INSTANCE_DESCRIPTION,
    AR.RESOURCE_INSTANCE_METADATA AS RESOURCE_INSTANCE_METADATA,
    AR.SCOPE AS SCOPE,
    AR.REGION AS REGION,
    AR.SCOPE_ID AS SUBSCRIPTION_ID,
    ER.RESOURCE_INSTANCE_ID AS EMAIL_RECEIVER_ID,
    ER.RESOURCE_INSTANCE_NAME AS EMAIL_RECEIVER_NAME,
    ER.RESOURCE_INSTANCE_DESCRIPTION AS EMAIL_RECEIVER_DESCRIPTION,
    ER.RESOURCE_INSTANCE_METADATA AS EMAIL_RECEIVER_METADATA,
    DP.NAME AS DP_NAME,
    CASE
        WHEN COUNT(DP.DP_ID) = 0 THEN NULL
        ELSE json_agg(
                json_build_object(
                        'dp_id', DP.DP_ID,
                        'name', DP.NAME,
                        'description', DP.DESCRIPTION,
                        'registered_region', DP.REGISTERED_REGION,
                        'running_region', DP.RUNNING_REGION
                )
             )
        END AS DP_DETAILS
FROM
    V3_RESOURCE_INSTANCES AR
        JOIN
    V3_ALERT_RULES_TO_RECEIVERS ARR
    ON AR.RESOURCE_INSTANCE_ID = ARR.RULE_ID
        JOIN
    V3_RESOURCE_INSTANCES ER
    ON ARR.RECEIVER_ID = ER.RESOURCE_INSTANCE_ID
        -- Kept from 26-up.sql; see the header above.
        AND ER.SCOPE = 'SUBSCRIPTION'
        AND ER.SCOPE_ID = AR.SCOPE_ID
        LEFT JOIN V3_DATA_PLANES DP
                  ON DP.DP_ID = (
                      SELECT value->>'value'
                      FROM jsonb_array_elements(AR.RESOURCE_INSTANCE_METADATA->'fields') AS fields
                      WHERE fields->>'key' = 'dpId'
                  )
                      -- Kept from 26-up.sql; see the header above. In ON, not WHERE, so a rule
                      -- naming no data plane still survives the LEFT JOIN.
                      AND DP.SUBSCRIPTION_ID = AR.SCOPE_ID
WHERE
    AR.RESOURCE_ID = 'ALERT_RULE'
  AND ER.RESOURCE_ID IN ('EMAIL_RECEIVER', 'WEBHOOK_RECEIVER')
GROUP BY
    AR.RESOURCE_INSTANCE_ID, AR.RESOURCE_ID, AR.RESOURCE_INSTANCE_NAME, AR.RESOURCE_INSTANCE_DESCRIPTION,
    AR.RESOURCE_INSTANCE_METADATA, AR.SCOPE, AR.REGION, AR.SCOPE_ID, DP.NAME,
    ER.RESOURCE_INSTANCE_ID, ER.RESOURCE_INSTANCE_NAME, ER.RESOURCE_INSTANCE_DESCRIPTION, ER.RESOURCE_INSTANCE_METADATA
    WITH DATA;

CREATE UNIQUE INDEX V3_VIEW_ALERT_RULE_WITH_EMAIL_RECEIVER_INDEX
    ON V3_VIEW_ALERT_RULE_WITH_EMAIL_RECEIVER USING btree (RESOURCE_INSTANCE_ID, EMAIL_RECEIVER_ID);

-- Restore V3_VIEW_EMAIL_RECEIVER_WITH_ALERT_RULE to its pre-26 definition, which
-- aggregated every linked rule regardless of RESOURCE_ID. 26-up.sql added RESOURCE_ID and
-- RESOURCE_TYPE predicates to its rule-side ON clause; this drops them again.
-- Otherwise 20-up.sql's definition, except that 26-up.sql's rule tenant guard and the json_agg
-- FILTER it depends on are kept, for the same reason as the receiver guard in the view above: a
-- forged *your rule -> my receiver* mapping would put another tenant's alert_rule_name and
-- metadata into ALERT_RULE_DETAILS, and the guard drops nothing legitimate.
--
-- Like the view above, it is recreated only after the license rows are deleted (see the DELETEs
-- above): this definition has no RESOURCE_ID filter, so it would otherwise bake them into
-- ALERT_RULE_DETAILS until the next refresh.
--
-- As above, only the materialized view is dropped -- never CASCADE. 24-up.sql made this view's
-- refresh function asynchronous, so the function names the view in a string and holds no catalog
-- dependency on it; the function and its two triggers must survive. Only the unique index is
-- recreated, for REFRESH ... CONCURRENTLY.
DROP MATERIALIZED VIEW IF EXISTS V3_VIEW_EMAIL_RECEIVER_WITH_ALERT_RULE;
CREATE MATERIALIZED VIEW V3_VIEW_EMAIL_RECEIVER_WITH_ALERT_RULE
AS
SELECT
    ER.RESOURCE_INSTANCE_ID AS RESOURCE_INSTANCE_ID,
    ER.RESOURCE_ID AS RESOURCE_ID,
    ER.RESOURCE_INSTANCE_NAME AS RESOURCE_INSTANCE_NAME,
    ER.RESOURCE_INSTANCE_DESCRIPTION AS RESOURCE_INSTANCE_DESCRIPTION,
    ER.RESOURCE_INSTANCE_METADATA AS RESOURCE_INSTANCE_METADATA,
    ER.SCOPE AS SCOPE,
    ER.SCOPE_ID AS SUBSCRIPTION_ID,
    ER.REGION AS REGION,
    CASE
        WHEN COUNT(AR.RESOURCE_INSTANCE_ID) = 0 THEN NULL
        ELSE json_agg(
                json_build_object(
                        'alert_rule_id', AR.RESOURCE_INSTANCE_ID,
                        'alert_rule_name', AR.RESOURCE_INSTANCE_NAME,
                        'alert_rule_description', AR.RESOURCE_INSTANCE_DESCRIPTION,
                        'alert_rule_metadata', AR.RESOURCE_INSTANCE_METADATA,
                        'scope', AR.SCOPE,
                        'region', AR.REGION,
                        'subscription_id', AR.SCOPE_ID
                )
             -- The guard below leaves AR NULL for a foreign rule rather than dropping the receiver
             -- row; FILTER keeps that NULL out of the array instead of emitting a null object.
             ) FILTER (WHERE AR.RESOURCE_INSTANCE_ID IS NOT NULL)
        END AS ALERT_RULE_DETAILS
FROM
    V3_RESOURCE_INSTANCES ER
        LEFT JOIN
    V3_ALERT_RULES_TO_RECEIVERS ARR
    ON ER.RESOURCE_INSTANCE_ID = ARR.RECEIVER_ID
        LEFT JOIN
    V3_RESOURCE_INSTANCES AR
    ON ARR.RULE_ID = AR.RESOURCE_INSTANCE_ID
        -- Kept from 26-up.sql; see the header above.
        AND AR.SCOPE = 'SUBSCRIPTION'
        AND AR.SCOPE_ID = ER.SCOPE_ID
WHERE
    ER.RESOURCE_ID IN ('EMAIL_RECEIVER', 'WEBHOOK_RECEIVER')
GROUP BY
    ER.RESOURCE_INSTANCE_ID, ER.RESOURCE_ID, ER.RESOURCE_INSTANCE_NAME, ER.RESOURCE_INSTANCE_DESCRIPTION,
    ER.RESOURCE_INSTANCE_METADATA, ER.SCOPE, ER.SCOPE_ID, ER.REGION
    WITH DATA;

CREATE UNIQUE INDEX V3_VIEW_EMAIL_RECEIVER_WITH_ALERT_RULE_INDEX
    ON V3_VIEW_EMAIL_RECEIVER_WITH_ALERT_RULE USING btree (RESOURCE_INSTANCE_ID);

DROP TRIGGER IF EXISTS V3_VALIDATE_RESOURCE_INSTANCE_ID_TRIGGER ON V3_DATA_PLANES;
CREATE TRIGGER V3_VALIDATE_RESOURCE_INSTANCE_ID_TRIGGER BEFORE
    INSERT OR UPDATE
ON V3_DATA_PLANES
    FOR EACH ROW EXECUTE PROCEDURE V3_VALIDATE_RESOURCE_INSTANCE_ID();

DROP TRIGGER IF EXISTS V3_VALIDATE_RESOURCE_INSTANCE_ID_TRIGGER ON V3_CAPABILITY_INSTANCES;
CREATE TRIGGER V3_VALIDATE_RESOURCE_INSTANCE_ID_TRIGGER BEFORE
    INSERT OR UPDATE
ON V3_CAPABILITY_INSTANCES
    FOR EACH ROW EXECUTE PROCEDURE V3_VALIDATE_RESOURCE_INSTANCE_ID();

DROP TRIGGER IF EXISTS POPULATE_TAG_DETAILS_TRIGGER_BY_DATAPLANES ON V3_DATA_PLANES;
CREATE TRIGGER POPULATE_TAG_DETAILS_TRIGGER_BY_DATAPLANES AFTER
    INSERT OR UPDATE
ON V3_DATA_PLANES
    FOR EACH ROW EXECUTE FUNCTION UPDATE_TAGS_DETAIL();

DROP TRIGGER IF EXISTS POPULATE_TAG_DETAILS_TRIGGER_BY_CAPABILITY_INSTANCES ON V3_CAPABILITY_INSTANCES;
CREATE TRIGGER POPULATE_TAG_DETAILS_TRIGGER_BY_CAPABILITY_INSTANCES AFTER
    INSERT OR UPDATE
ON V3_CAPABILITY_INSTANCES
    FOR EACH ROW EXECUTE FUNCTION UPDATE_TAGS_DETAIL();

-- PCP-25566: Recreate the CIndex audit table, trigger functions and triggers exactly as 1-up.sql
-- left them, including the trailing DISABLE TRIGGER statements.

--
-- 2. Name: tscutdb_audit.V2_CINDEX_UTD_AUDIT
--

CREATE TABLE IF NOT EXISTS tscutdb_audit.V2_CINDEX_UTD_AUDIT (
    ID BIGSERIAL NOT NULL PRIMARY KEY,
    TABLE_NAME VARCHAR(50) NOT NULL,
    DATA JSONB NOT NULL,
    OLD_DATA JSONB,
    QUERY TEXT NOT NULL,
    OPERATION VARCHAR(20) NOT NULL,
    CREATED_AT TIMESTAMP WITHOUT TIME ZONE NOT NULL,
    STATUS VARCHAR(20) DEFAULT 'created'::VARCHAR NOT NULL,
    LAST_MODIFIED_AT TIMESTAMP WITHOUT TIME ZONE
);

--------------------------------------------------------------------------------------------------------

-- tscutdb_audit.V2_CINDEX_UTD_AUDIT_UPDATE_LAST_MODIFIED_TIMESTAMP()

DROP FUNCTION IF EXISTS tscutdb_audit.V2_CINDEX_UTD_AUDIT_UPDATE_LAST_MODIFIED_TIMESTAMP() CASCADE;
CREATE FUNCTION tscutdb_audit.V2_CINDEX_UTD_AUDIT_UPDATE_LAST_MODIFIED_TIMESTAMP()
    RETURNS TRIGGER
    LANGUAGE plpgsql
    AS $function$
BEGIN
    IF (TG_OP = 'UPDATE') THEN
        NEW.last_modified_at = timezone('utc', now());
    END IF;
    RETURN NEW;
END;
$function$;

DROP TRIGGER IF EXISTS UPDATE_LAST_MODIFIED_TIMESTAMP ON tscutdb_audit.V2_CINDEX_UTD_AUDIT;
CREATE TRIGGER UPDATE_LAST_MODIFIED_TIMESTAMP BEFORE UPDATE ON tscutdb_audit.V2_CINDEX_UTD_AUDIT FOR EACH ROW EXECUTE PROCEDURE tscutdb_audit.V2_CINDEX_UTD_AUDIT_UPDATE_LAST_MODIFIED_TIMESTAMP();

-- CPS-1934: remove created_time, modified_time, created_by, modified_by, comment columns from the notification sent to pg_notify
-- for v2_external_accounts table events

DROP FUNCTION IF EXISTS tscutdb_audit.V2_CINDEX_UTD_AUDIT_NOTIFY_EVENT() CASCADE;
CREATE FUNCTION tscutdb_audit.V2_CINDEX_UTD_AUDIT_NOTIFY_EVENT()
	RETURNS TRIGGER
	LANGUAGE plpgsql
	AS $function$
DECLARE
    data            JSON;
    id              TEXT;
    action          TEXT;
    objectName      TEXT;
    objectToSend    JSON;
    notification    JSON;
    columnsToRemove TEXT[];
    col             TEXT;
BEGIN
    data = to_json(NEW.data);
    -- CPS-1934: remove created_time, modified_time, created_by, modified_by, comment columns from the notification sent to pg_notify
    -- for v2_external_accounts table events
    IF (NEW.table_name = 'v2_external_accounts') THEN
        columnsToRemove = ARRAY ['created_time','modified_time','created_by','modified_by','comment'];
        FOREACH col IN ARRAY columnsToRemove
            LOOP
                data = data::jsonb - col;
            END LOOP;
    END IF;
    IF (NEW.operation = 'INSERT') THEN
        action = 'CREATE';
    ELSE
        action = NEW.operation;
    END IF;
    IF (NEW.table_name = 'v2_users' OR NEW.table_name = 'v2_account_user_details') THEN
        objectName = 'tsc_account_owners';
    ELSE
        objectName = concat('tsc', SUBSTRING(NEW.table_name, 3));
    END IF;

    objectToSend = json_build_object(objectName, data);
    notification =
            json_build_object('Data', objectToSend, 'id', NEW.id::TEXT, 'action', action, 'timestamp', NEW.created_at);

    -- CPS-1588: Notify only if the size is less than 8K, else the record will remain in 'created' state
    -- and will be picked up within 5 mins by the cp-cronjobs CIndexAuditDataNotiferJob periodically
    IF octet_length(notification::TEXT) < 8000 THEN
        -- Execute pg_notify(channel, notification)
        PERFORM pg_notify('v2_cindex_utd_audit_events', notification::TEXT);

        -- update the state to 'notified'
        UPDATE tscutdb_audit.v2_cindex_utd_audit SET status = 'notified' WHERE v2_cindex_utd_audit.id = NEW.id;
    END IF;

    -- Result is ignored since this is an AFTER trigger
    RETURN NULL;
END;
$function$;

DROP TRIGGER IF EXISTS V2_CINDEX_UTD_AUDIT_EVENT_NOTIFIER ON tscutdb_audit.V2_CINDEX_UTD_AUDIT;
CREATE TRIGGER V2_CINDEX_UTD_AUDIT_EVENT_NOTIFIER AFTER INSERT ON tscutdb_audit.V2_CINDEX_UTD_AUDIT FOR EACH ROW EXECUTE PROCEDURE TSCUTDB_AUDIT.V2_CINDEX_UTD_AUDIT_NOTIFY_EVENT();

--

DROP FUNCTION IF EXISTS tscutdb_audit.V2_CINDEX_UTD_USERS_AUDIT() CASCADE;
CREATE FUNCTION tscutdb_audit.V2_CINDEX_UTD_USERS_AUDIT()
    RETURNS TRIGGER
    LANGUAGE plpgsql
AS $function$
DECLARE
    account_ids   JSONB;
    user_data     JSONB;
    old_user_data JSONB;
BEGIN
    IF (tg_op = 'UPDATE') THEN
        account_ids = (SELECT jsonb_agg(tsc_account_id)
                       FROM v2_account_user_details v2au
                       WHERE v2au.user_entity_id = NEW.user_entity_id
                         AND v2au.role_id = 'owner')::JSONB;
        IF (jsonb_array_length(account_ids) > 0) THEN
            user_data = jsonb_build_object('tsc_account_id', account_ids, 'role_id', 'owner', 'user_entity_id',
                                           NEW.user_entity_id, 'email', NEW.email, 'created_date', NEW.created_date,
                                           'modified_date', NEW.modified_date);
            old_user_data = jsonb_build_object('tsc_account_id', account_ids, 'role_id', 'owner', 'user_entity_id',
                                               OLD.user_entity_id, 'email', OLD.email, 'created_date', OLD.created_date,
                                               'modified_date', OLD.modified_date);
            INSERT INTO tscutdb_audit.v2_cindex_utd_audit(table_name, data, old_data, query, operation, created_at)
            VALUES (tg_table_name, user_data, old_user_data, current_query(), TG_OP, timezone('utc', now()));
        END IF;
    ELSEIF (tg_op = 'DELETE') THEN
        user_data = json_build_object('email', OLD.email, 'user_entity_id', OLD.user_entity_id, 'created_date',
                                      OLD.created_date, 'modified_date', OLD.modified_date);
        INSERT INTO tscutdb_audit.v2_cindex_utd_audit(table_name, data, query, operation, created_at)
        VALUES (tg_table_name, user_data, current_query(), TG_OP, timezone('utc', now()));
    END IF;
    RETURN NULL;
END;
$function$;

-- CPS-1934: remove created_time, modified_time, created_by, modified_by, comment columns from being
--  saved to tscutdb_audit.v2_cindex_utd_audit table for v2_external_accounts table events

DROP FUNCTION IF EXISTS tscutdb_audit.V2_CINDEX_UTD_AUDIT() CASCADE;
CREATE FUNCTION tscutdb_audit.V2_CINDEX_UTD_AUDIT()
	RETURNS TRIGGER
	LANGUAGE plpgsql
	AS $function$
DECLARE
    columns_to_ignore TEXT[] := ARRAY ['seat_usage_modified_time',
        'grace_period_notification_time',
        'expiry_notification_time',
        'last_login_date'];
    NewDataColumnsRemoved   JSON;
    OldDataColumnsRemoved   JSON;
    columnsToRemove 	    TEXT[];
    col             	    TEXT;
BEGIN
    -- NEW holds new database row for INSERT/UPDATE and is null for DELETE
    IF (TG_OP = 'INSERT' or TG_OP = 'UPDATE') THEN
        NewDataColumnsRemoved = to_jsonb(NEW.*);
    END IF;
    -- OLD holds old database row for UPDATE/DELETE and is null for INSERT
    IF (TG_OP = 'UPDATE' OR TG_OP = 'DELETE') THEN
        OldDataColumnsRemoved = to_jsonb(OLD.*);
    END IF;
    -- CPS-1934: remove created_time, modified_time, created_by, modified_by, comment columns from being
    -- saved to tscutdb_audit.v2_cindex_utd_audit table for v2_external_accounts table events
    IF (TG_TABLE_NAME = 'v2_external_accounts') THEN
        columnsToRemove = ARRAY ['created_time','modified_time','created_by','modified_by','comment'];
        FOREACH col IN ARRAY columnsToRemove
            LOOP
                IF (TG_OP = 'INSERT' or TG_OP = 'UPDATE') THEN
                    NewDataColumnsRemoved = NewDataColumnsRemoved::jsonb - col;
                END IF;
                IF (TG_OP = 'UPDATE' OR TG_OP = 'DELETE') THEN
                    OldDataColumnsRemoved = OldDataColumnsRemoved::jsonb - col;
                END IF;
            END LOOP;
    END IF;
    IF (TG_OP = 'INSERT') THEN
        INSERT INTO tscutdb_audit.v2_cindex_utd_audit(table_name, data, query, operation, created_at)
        VALUES (TG_TABLE_NAME, NewDataColumnsRemoved, current_query(), TG_OP, timezone('utc', now()));

        -- insert the updated row only if the data that has changed is not limited to columns_to_ignore
    ELSIF (TG_OP = 'UPDATE') THEN
        IF EXISTS(
                SELECT 1
                FROM jsonb_each(to_jsonb(OLD)) AS pre,
                     jsonb_each(to_jsonb(NEW)) AS post
                WHERE pre.key = post.key
                  AND pre.value IS DISTINCT FROM post.value
                  AND NOT (pre.key = ANY (columns_to_ignore))
            ) THEN
            INSERT INTO tscutdb_audit.v2_cindex_utd_audit(table_name, data, old_data, query, operation, created_at)
            VALUES (TG_TABLE_NAME, NewDataColumnsRemoved, to_jsonb(old.*), current_query(), TG_OP, timezone('utc', now()));
        END IF;
    ELSIF (TG_OP = 'DELETE') THEN
        INSERT INTO tscutdb_audit.v2_cindex_utd_audit(table_name, data, query, operation, created_at)
        VALUES (TG_TABLE_NAME, OldDataColumnsRemoved, current_query(), TG_OP, timezone('utc', now()));
    END IF;
    RETURN NULL; -- result is ignored since this is an AFTER trigger
END;
$function$;

-- tscutdb_audit.V2_CINDEX_UTD_ACCOUNT_USER_ROLES_AUDIT()

DROP FUNCTION IF EXISTS tscutdb_audit.V2_CINDEX_UTD_ACCOUNT_USER_ROLES_AUDIT() CASCADE;
CREATE FUNCTION tscutdb_audit.V2_CINDEX_UTD_ACCOUNT_USER_ROLES_AUDIT()
	RETURNS TRIGGER
	LANGUAGE plpgsql
	AS $function$
DECLARE
    account_data      JSONB;
    user_data         JSONB;
    old_account_data  JSONB;
    columns_to_ignore TEXT[] := ARRAY ['last_login_date'];
BEGIN
    IF (TG_OP = 'INSERT') THEN
        account_data = json_build_object('tsc_account_id', jsonb_build_array(NEW.tsc_account_id), 'role_id',
                                         NEW.role_id::TEXT);
        --get user data and store this into a json object
        user_data = (SELECT row_to_json(rows)
                     FROM (SELECT email, user_entity_id, created_date, modified_date
                           FROM v2_users
                           WHERE user_entity_id = NEW.user_entity_id) AS rows)::JSONB;
        account_data = account_data || user_data;
        INSERT INTO tscutdb_audit.v2_cindex_utd_audit(table_name, data, query, operation, created_at)
        VALUES (tg_table_name, account_data, current_query(), TG_OP, timezone('utc', now()));
    ELSEIF (tg_op = 'UPDATE') THEN
        -- insert the updated row only if the data that has changed is not limited to columns_to_ignore
        IF EXISTS(
                SELECT 1
                FROM jsonb_each(to_jsonb(OLD)) AS pre,
                     jsonb_each(to_jsonb(NEW)) AS post
                WHERE pre.KEY = post.KEY
                  AND pre.value IS DISTINCT FROM post.value
                  AND NOT (pre.KEY = ANY (columns_to_ignore))
            ) THEN
            account_data = jsonb_build_object('tsc_account_id', jsonb_build_array(new.tsc_account_id), 'role_id',
                                              new.role_id::TEXT);
            old_account_data = jsonb_build_object('tsc_account_id', jsonb_build_array(old.tsc_account_id), 'role_id',
                                                  old.role_id::TEXT);
            --get user data and store this into a json object
            user_data = (SELECT row_to_json(rows)
                         FROM (SELECT email, user_entity_id, created_date, modified_date
                               FROM v2_users
                               WHERE user_entity_id = OLD.user_entity_id) AS rows)::JSONB;
            account_data = account_data || user_data;
            old_account_data = old_account_data || user_data;
            INSERT INTO tscutdb_audit.v2_cindex_utd_audit(table_name, data, old_data, query, operation, created_at)
            VALUES (tg_table_name, account_data, old_account_data, current_query(), TG_OP, timezone('utc', now()));
        END IF;
    ELSEIF (tg_op = 'DELETE') THEN
        account_data = jsonb_build_object('tsc_account_id', jsonb_build_array(old.tsc_account_id), 'role_id',
                                          OLD.role_id::TEXT);
        --get user data and store this into a json object
        user_data = (SELECT row_to_json(rows)
                     FROM (SELECT email, user_entity_id, created_date, modified_date
                           FROM v2_users
                           WHERE user_entity_id = OLD.user_entity_id) AS rows)::JSONB;
        account_data = account_data || user_data;
        INSERT INTO tscutdb_audit.v2_cindex_utd_audit(table_name, data, query, operation, created_at)
        VALUES (tg_table_name, account_data, current_query(), TG_OP, timezone('utc', now()));
    END IF;
    RETURN NULL;
END;
$function$;

DROP TRIGGER IF EXISTS z_v2_cindex_audit_accounts ON V2_ACCOUNTS;
CREATE TRIGGER z_v2_cindex_audit_accounts AFTER INSERT OR DELETE OR UPDATE ON V2_ACCOUNTS FOR EACH ROW EXECUTE PROCEDURE tscutdb_audit.V2_CINDEX_UTD_AUDIT();
DROP TRIGGER IF EXISTS Z_V2_CINDEX_AUDIT_TENANTS ON V2_TENANTS;
CREATE TRIGGER Z_V2_CINDEX_AUDIT_TENANTS AFTER INSERT OR DELETE OR UPDATE ON V2_TENANTS FOR EACH ROW EXECUTE PROCEDURE tscutdb_audit.V2_CINDEX_UTD_AUDIT();
DROP TRIGGER IF EXISTS Z_V2_CINDEX_AUDIT_EXTERNAL_ACCOUNTS ON V2_EXTERNAL_ACCOUNTS;
CREATE TRIGGER Z_V2_CINDEX_AUDIT_EXTERNAL_ACCOUNTS AFTER INSERT OR DELETE OR UPDATE ON V2_EXTERNAL_ACCOUNTS FOR EACH ROW EXECUTE PROCEDURE tscutdb_audit.V2_CINDEX_UTD_AUDIT();
DROP TRIGGER IF EXISTS Z_V2_CINDEX_AUDIT_TENANT_PLANS ON V2_TENANT_PLANS;
CREATE TRIGGER Z_V2_CINDEX_AUDIT_TENANT_PLANS AFTER INSERT OR DELETE OR UPDATE ON V2_TENANT_PLANS FOR EACH ROW EXECUTE PROCEDURE tscutdb_audit.V2_CINDEX_UTD_AUDIT();
DROP TRIGGER IF EXISTS Z_V2_CINDEX_AUDIT_SUBSCRIPTIONS ON V2_SUBSCRIPTIONS;
CREATE TRIGGER Z_V2_CINDEX_AUDIT_SUBSCRIPTIONS AFTER INSERT OR DELETE OR UPDATE ON V2_SUBSCRIPTIONS FOR EACH ROW EXECUTE PROCEDURE tscutdb_audit.V2_CINDEX_UTD_AUDIT();

-- Disable all CIndex Audit related triggers
ALTER TABLE TSCUTDB_AUDIT.V2_CINDEX_UTD_AUDIT DISABLE TRIGGER V2_CINDEX_UTD_AUDIT_EVENT_NOTIFIER;
ALTER TABLE V2_ACCOUNTS DISABLE TRIGGER Z_V2_CINDEX_AUDIT_ACCOUNTS;
ALTER TABLE V2_TENANTS  DISABLE TRIGGER Z_V2_CINDEX_AUDIT_TENANTS;
ALTER TABLE V2_EXTERNAL_ACCOUNTS DISABLE TRIGGER Z_V2_CINDEX_AUDIT_EXTERNAL_ACCOUNTS;
ALTER TABLE V2_TENANT_PLANS DISABLE TRIGGER Z_V2_CINDEX_AUDIT_TENANT_PLANS;
ALTER TABLE V2_SUBSCRIPTIONS DISABLE TRIGGER Z_V2_CINDEX_AUDIT_SUBSCRIPTIONS;
-- Remove O11Y BW5 Transactions proxy and exporter resources
DELETE FROM V3_RESOURCE_INSTANCES WHERE RESOURCE_ID IN ('LOGS_PRX_BW5TRANSACTIONS_ES','LOGS_PRX_BW5TRANSACTIONS_OS','LOGS_EXP_BW5TRANSACTIONS_ES','LOGS_EXP_BW5TRANSACTIONS_OS');
DELETE FROM V3_RESOURCES WHERE RESOURCE_ID IN ('LOGS_PRX_BW5TRANSACTIONS_ES','LOGS_PRX_BW5TRANSACTIONS_OS','LOGS_EXP_BW5TRANSACTIONS_ES','LOGS_EXP_BW5TRANSACTIONS_OS') AND RESOURCE_LEVEL = 'PLATFORM';

-- Restore the BCCE metadata name seeded by 22-up.sql.
UPDATE V3_CAPABILITY_METADATA
   SET DISPLAY_NAME = 'BusinessConnect Container Edition',
       DESCRIPTION  = 'BusinessConnect Container Edition, a containerized runtime for deploying and managing TIBCO BusinessConnect'
 WHERE CAPABILITY_ID = 'BCCE';

DROP MATERIALIZED VIEW IF EXISTS V3_VIEW_DATA_PLANE_CAPABILITY_INSTANCES;
CREATE MATERIALIZED VIEW V3_VIEW_DATA_PLANE_CAPABILITY_INSTANCES AS
WITH
ns_ri AS (
    SELECT
        RI.RESOURCE_INSTANCE_ID,
        RI.SCOPE_ID                 AS dp_id,
        RI.RESOURCE_INSTANCE_NAME   AS namespace_name,
        CASE WHEN RI.RESOURCE_INSTANCE_METADATA->'fields'
                  @> '[{"key":"isPrimary","value":true}]'::jsonb
             THEN 0 ELSE 1 END      AS primary_order
    FROM V3_RESOURCE_INSTANCES RI
    WHERE RI.RESOURCE_ID = 'NAMESPACE'
      AND RI.SCOPE       = 'DATAPLANE'
),
dp_ns AS (
    SELECT dp_id,
           ARRAY_AGG(namespace_name ORDER BY primary_order) AS namespaces
    FROM   ns_ri
    GROUP  BY dp_id
),
ci_ns AS (
    SELECT DISTINCT ON (CI.CAPABILITY_INSTANCE_ID)
        CI.CAPABILITY_INSTANCE_ID,
        NS.namespace_name
    FROM  V3_CAPABILITY_INSTANCES CI,
          unnest(CI.RESOURCE_INSTANCE_IDS) AS ri_id
    JOIN  ns_ri NS ON NS.resource_instance_id = ri_id
    ORDER BY CI.CAPABILITY_INSTANCE_ID, NS.primary_order
),
ci_flat AS (
    SELECT
        CI.DP_ID,
        CI.CAPABILITY_INSTANCE_ID,
        CI.CAPABILITY_INSTANCE_NAME,
        CI.CAPABILITY_INSTANCE_DESCRIPTION,
        CI.CAPABILITY_ID,
        CI.VERSION,
        CI.STATUS,
        CI.REGION,
        CI.TAGS,
        CI.MODIFIED_TIME,
        CI.MONITORING_STATUS,
        CI.CAPABILITY_INSTANCE_METADATA->>'provisioningMode' AS provisioning_mode,
        CR.DISPLAY_NAME,
        CR.CAPABILITY_TYPE,
        cn.namespace_name AS namespace
    FROM  V3_CAPABILITY_INSTANCES CI
    LEFT  JOIN V3_CAPABILITY_METADATA CR USING (CAPABILITY_ID, CAPABILITY_TYPE)
    LEFT  JOIN ci_ns cn            USING (CAPABILITY_INSTANCE_ID)
),
ci_agg AS (
    SELECT
        cf.DP_ID,
        json_agg(row_to_json((
            SELECT ColumnName
            FROM (
                SELECT cf.CAPABILITY_INSTANCE_ID,
                       cf.CAPABILITY_INSTANCE_NAME,
                       cf.CAPABILITY_INSTANCE_DESCRIPTION,
                       cf.CAPABILITY_ID,
                       cf.DISPLAY_NAME,
                       cf.CAPABILITY_TYPE,
                       cf.namespace,
                       cf.VERSION, cf.STATUS, cf.REGION, cf.TAGS,
                       cf.MODIFIED_TIME, cf.MONITORING_STATUS,
                       cf.provisioning_mode
            ) AS ColumnName (
                CAPABILITY_INSTANCE_ID, CAPABILITY_INSTANCE_NAME, CAPABILITY_INSTANCE_DESCRIPTION,
                CAPABILITY_ID, CAPABILITY_NAME, CAPABILITY_TYPE, NAMESPACE,
                VERSION, STATUS, REGION, TAGS, MODIFIED_TIME, MONITORING_STATUS,
                PROVISIONING_MODE
            )
        ))) AS CAPABILITIES
    FROM   ci_flat cf
    GROUP  BY cf.DP_ID
),
app_agg AS (
    SELECT DP_ID,
           json_agg(row_to_json((
               SELECT ColumnName
               FROM (SELECT A.APP_ID, A.APP_NAME, A.APP_VERSION,
                            A.CAPABILITY_INSTANCE_ID, A.CAPABILITY_ID,
                            A.CAPABILITY_VERSION, A.STATE, A.TAGS, A.MODIFIED_TIME)
                    AS ColumnName (APP_ID, APP_NAME, APP_VERSION,
                                   CAPABILITY_INSTANCE_ID, CAPABILITY_ID,
                                   CAPABILITY_VERSION, STATE, TAGS, MODIFIED_TIME)
           ))) AS APPS
    FROM   V3_APPS A
    GROUP  BY DP_ID
)
SELECT
    DP.SUBSCRIPTION_ID,
    DP.DP_ID,
    DP.NAME,
    DP.DESCRIPTION,
    DP.HOST_CLOUD_TYPE,
    DP.DP_CONFIG,
    DP.STATUS,
    DP.MONITORING_STATUS,
    DP.REGISTERED_REGION,
    DP.RUNNING_REGION,
    DP.CREATED_DATE,
    DP.MODIFIED_DATE,
    DP.TAGS,
    DP.CONTAINER_REGISTRY_CREDENTIAL,
    DP.CONNECTION_DETAILS,
    COALESCE(dn.namespaces, ARRAY[]::TEXT[]) AS NAMESPACES,
    ci_agg.CAPABILITIES,
    app_agg.APPS,
    RI.RESOURCE_INSTANCE_METADATA
FROM  V3_DATA_PLANES DP
          LEFT  JOIN dp_ns    dn    ON dn.dp_id     = DP.DP_ID
          LEFT  JOIN ci_agg         ON ci_agg.DP_ID = DP.DP_ID
          LEFT  JOIN app_agg        ON app_agg.DP_ID = DP.DP_ID
          LEFT  JOIN V3_RESOURCE_INSTANCES RI
                     ON RI.SCOPE          = 'DATAPLANE'
                         AND RI.SCOPE_ID       = DP.DP_ID
                         AND RI.RESOURCE_ID    = 'SERVICEACCOUNT'
                         AND RI.RESOURCE_LEVEL = 'INFRA'
    WITH DATA;

CREATE UNIQUE INDEX VIEW_DATA_PLANE_CAPABILITY_INSTANCE_INDEX
    ON V3_VIEW_DATA_PLANE_CAPABILITY_INSTANCES (DP_ID);

DROP TRIGGER IF EXISTS V3_VIEW_DATA_PLANE_CAPABILITY_INSTANCES_DP_TRIGGER ON V3_DATA_PLANES;
CREATE TRIGGER V3_VIEW_DATA_PLANE_CAPABILITY_INSTANCES_DP_TRIGGER AFTER
    INSERT OR DELETE OR UPDATE OF SUBSCRIPTION_ID, DP_ID, NAME, DESCRIPTION,
                                  HOST_CLOUD_TYPE, DP_CONFIG, STATUS,
                                  REGISTERED_REGION, RUNNING_REGION,
                                  CREATED_DATE, MODIFIED_DATE, TAGS,
                                  CONTAINER_REGISTRY_CREDENTIAL,
                                  CONNECTION_DETAILS, RESOURCE_INSTANCE_IDS
    ON V3_DATA_PLANES
    FOR EACH STATEMENT EXECUTE PROCEDURE V3_VIEW_DATA_PLANE_CAPABILITY_INSTANCES_REFRESH();

-- Step 1: Restore the materialized view without the new columns.
DROP MATERIALIZED VIEW IF EXISTS V3_VIEW_APPS_ON_SUBSCRIPTIONS;

CREATE MATERIALIZED VIEW V3_VIEW_APPS_ON_SUBSCRIPTIONS
AS
SELECT
    SUB.SUBSCRIPTION_ID,
    DP.DP_ID,
    DP.NAME as dp_name,
    DP.DESCRIPTION as dp_description,
    DP.HOST_CLOUD_TYPE,
    DP.STATUS as dp_status,
    DP.REGISTERED_REGION,
    DP.RUNNING_REGION,
    DP.TAGS as dp_tags,
    CI.CAPABILITY_INSTANCE_ID,
    CI.CAPABILITY_INSTANCE_NAME,
    CI.CAPABILITY_ID,
    CI.CAPABILITY_INSTANCE_DESCRIPTION,
    (SELECT f->>'value' FROM V3_RESOURCE_INSTANCES NRI, jsonb_array_elements(NRI.RESOURCE_INSTANCE_METADATA->'fields') AS f WHERE NRI.RESOURCE_INSTANCE_ID = ANY(CI.RESOURCE_INSTANCE_IDS) AND NRI.RESOURCE_ID = 'NAMESPACE' AND f->>'key' = 'namespaceName' ORDER BY CASE WHEN NRI.RESOURCE_INSTANCE_METADATA->'fields' @> '[{"key":"isPrimary","value":true}]'::jsonb THEN 0 ELSE 1 END LIMIT 1) as capability_instance_namespace,
    CI.STATUS as capability_instance_status,
    CI.TAGS as capability_instance_tags,
    APPS.CAPABILITY_VERSION as capability_instance_version,
    APPS.APP_ID,
    APPS.APP_NAME,
    APPS.APP_DESCRIPTION,
    APPS.APP_VERSION,
    APPS.STATE as app_state,
    APPS.DESIRED_REPLICAS,
    APPS.TAGS as app_tags,
    APPS.APP_LINKS,
    APPS.EULA as app_eula,
    APPS.RESOURCE_INSTANCE_IDS as app_resource_instance_ids,
    APPS.CREATED_TIME,
    APPS.MODIFIED_TIME,
    (SELECT f->>'value' FROM V3_RESOURCE_INSTANCES NRI, jsonb_array_elements(NRI.RESOURCE_INSTANCE_METADATA->'fields') AS f WHERE NRI.RESOURCE_INSTANCE_ID = ANY(APPS.RESOURCE_INSTANCE_IDS) AND NRI.RESOURCE_ID = 'NAMESPACE' AND f->>'key' = 'namespaceName' ORDER BY CASE WHEN NRI.RESOURCE_INSTANCE_METADATA->'fields' @> '[{"key":"isPrimary","value":true}]'::jsonb THEN 0 ELSE 1 END LIMIT 1) as app_namespace,
    (select CONCAT(U.firstname || ' ',lastname) from v2_users U where U.USER_ENTITY_ID = APPS.MODIFIED_BY)
    as modified_by,
                                                                    (select CONCAT(U.firstname|| ' ',lastname) from v2_users U where U.USER_ENTITY_ID = APPS.CREATED_BY)
    as created_by
FROM V2_SUBSCRIPTIONS SUB JOIN V3_DATA_PLANES DP ON SUB.SUBSCRIPTION_ID = DP.SUBSCRIPTION_ID
    JOIN V3_CAPABILITY_INSTANCES CI ON DP.DP_ID = CI.DP_ID
    JOIN V3_APPS APPS ON CI.CAPABILITY_INSTANCE_ID = APPS.CAPABILITY_INSTANCE_ID
WITH DATA;

CREATE UNIQUE INDEX IF NOT EXISTS V3_VIEW_APPS_ON_SUBSCRIPTIONS_INDEX ON V3_VIEW_APPS_ON_SUBSCRIPTIONS (SUBSCRIPTION_ID,REGISTERED_REGION,DP_ID,CAPABILITY_INSTANCE_ID,APP_ID);

-- Restore triggers without the new column names.
DROP TRIGGER IF EXISTS V3_VIEW_APPS_ON_SUBSCRIPTIONS_APPS_TRIGGER ON V3_APPS;
CREATE TRIGGER V3_VIEW_APPS_ON_SUBSCRIPTIONS_APPS_TRIGGER AFTER
    INSERT OR DELETE OR UPDATE OF DP_ID, APP_ID, APP_NAME, APP_DESCRIPTION, APP_VERSION, CAPABILITY_INSTANCE_ID, CAPABILITY_ID, CAPABILITY_VERSION, STATE, DESIRED_REPLICAS, TAGS, APP_LINKS, EULA, RESOURCE_INSTANCE_IDS, CREATED_TIME, MODIFIED_TIME, CREATED_BY, MODIFIED_BY
              ON V3_APPS
                  FOR EACH STATEMENT EXECUTE PROCEDURE V3_VIEW_APPS_ON_SUBSCRIPTIONS_REFRESH();

DROP TRIGGER IF EXISTS V3_VIEW_APPS_ON_SUBSCRIPTIONS_CI_TRIGGER ON V3_CAPABILITY_INSTANCES;
CREATE TRIGGER V3_VIEW_APPS_ON_SUBSCRIPTIONS_CI_TRIGGER AFTER
    INSERT OR DELETE OR UPDATE OF DP_ID, CAPABILITY_INSTANCE_ID, CAPABILITY_INSTANCE_NAME, CAPABILITY_ID, CAPABILITY_INSTANCE_DESCRIPTION, RESOURCE_INSTANCE_IDS, STATUS, TAGS
              ON V3_CAPABILITY_INSTANCES
                  FOR EACH STATEMENT EXECUTE PROCEDURE V3_VIEW_APPS_ON_SUBSCRIPTIONS_REFRESH();

DROP TRIGGER IF EXISTS V3_VIEW_APPS_ON_SUBSCRIPTIONS_DP_TRIGGER ON V3_DATA_PLANES;
CREATE TRIGGER V3_VIEW_APPS_ON_SUBSCRIPTIONS_DP_TRIGGER AFTER
    INSERT OR DELETE OR UPDATE OF SUBSCRIPTION_ID, DP_ID, NAME, DESCRIPTION, HOST_CLOUD_TYPE, STATUS, REGISTERED_REGION, RUNNING_REGION, TAGS
              ON V3_DATA_PLANES
                  FOR EACH STATEMENT EXECUTE PROCEDURE V3_VIEW_APPS_ON_SUBSCRIPTIONS_REFRESH();

DROP TRIGGER IF EXISTS V3_VIEW_APPS_ON_SUBSCRIPTIONS_SUB_TRIGGER ON V2_SUBSCRIPTIONS;
CREATE TRIGGER V3_VIEW_APPS_ON_SUBSCRIPTIONS_SUB_TRIGGER AFTER
    INSERT OR UPDATE OR DELETE
              ON V2_SUBSCRIPTIONS
                  FOR EACH STATEMENT EXECUTE PROCEDURE V3_VIEW_APPS_ON_SUBSCRIPTIONS_REFRESH();

DROP TRIGGER IF EXISTS V3_VIEW_APPS_ON_SUBSCRIPTIONS_RI_TRIGGER ON V3_RESOURCE_INSTANCES;
CREATE TRIGGER V3_VIEW_APPS_ON_SUBSCRIPTIONS_RI_TRIGGER AFTER
    INSERT OR UPDATE OR DELETE
              ON V3_RESOURCE_INSTANCES
                  FOR EACH STATEMENT EXECUTE PROCEDURE V3_VIEW_APPS_ON_SUBSCRIPTIONS_REFRESH();

-- Step 2: Drop the new columns from V3_APPS.
ALTER TABLE V3_APPS
DROP COLUMN IF EXISTS READY_REPLICAS,
    DROP COLUMN IF EXISTS AVAILABLE_REPLICAS,
    DROP COLUMN IF EXISTS UNAVAILABLE_REPLICAS,
    DROP COLUMN IF EXISTS RESTARTS,
    DROP COLUMN IF EXISTS REASON;

-- Update database schema at the end (rolling back to 1.22.0 i.e. 25)
UPDATE schema_version SET version = 25;
