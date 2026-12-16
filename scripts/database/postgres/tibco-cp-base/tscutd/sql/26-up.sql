-- Copyright (c) 2026. Cloud Software Group, Inc.
-- This file is subject to the license terms contained
-- in the license file that is distributed with this file.

-- Database schema changes for 1.23.0 (schema 26)

DO $$
DECLARE
    pruned_subs INT;
    pruned_dps  INT;
    pruned_cis  INT;
BEGIN
    WITH cleaned AS (
        UPDATE v2_subscriptions s
        SET resource_instance_ids = (
            SELECT COALESCE(array_agg(e ORDER BY ord), '{}')
            FROM unnest(s.resource_instance_ids) WITH ORDINALITY AS t(e, ord)
            WHERE EXISTS (SELECT 1 FROM v3_resource_instances v WHERE v.resource_instance_id = e)
        )
        WHERE s.resource_instance_ids IS NOT NULL
          AND EXISTS (
              SELECT 1 FROM unnest(s.resource_instance_ids) AS e
              WHERE NOT EXISTS (SELECT 1 FROM v3_resource_instances v WHERE v.resource_instance_id = e)
          )
        RETURNING 1
    )
    SELECT count(*) INTO pruned_subs FROM cleaned;

    WITH cleaned AS (
        UPDATE v3_data_planes d
        SET resource_instance_ids = (
            SELECT COALESCE(array_agg(e ORDER BY ord), '{}')
            FROM unnest(d.resource_instance_ids) WITH ORDINALITY AS t(e, ord)
            WHERE EXISTS (SELECT 1 FROM v3_resource_instances v WHERE v.resource_instance_id = e)
        )
        WHERE d.resource_instance_ids IS NOT NULL
          AND EXISTS (
              SELECT 1 FROM unnest(d.resource_instance_ids) AS e
              WHERE NOT EXISTS (SELECT 1 FROM v3_resource_instances v WHERE v.resource_instance_id = e)
          )
        RETURNING 1
    )
    SELECT count(*) INTO pruned_dps FROM cleaned;

    WITH cleaned AS (
        UPDATE v3_capability_instances c
        SET resource_instance_ids = (
            SELECT COALESCE(array_agg(e ORDER BY ord), '{}')
            FROM unnest(c.resource_instance_ids) WITH ORDINALITY AS t(e, ord)
            WHERE EXISTS (SELECT 1 FROM v3_resource_instances v WHERE v.resource_instance_id = e)
        )
        WHERE c.resource_instance_ids IS NOT NULL
          AND EXISTS (
              SELECT 1 FROM unnest(c.resource_instance_ids) AS e
              WHERE NOT EXISTS (SELECT 1 FROM v3_resource_instances v WHERE v.resource_instance_id = e)
          )
        RETURNING 1
    )
    SELECT count(*) INTO pruned_cis FROM cleaned;

    RAISE NOTICE 'orphan resource instance cleanup: % subscription, % data-plane, % capability-instance row(s) rewritten', pruned_subs, pruned_dps, pruned_cis;
END $$;

--
-- License Management Phase 3: license expiration alerts
--
-- Adds the license and token expiration ALERT_RULE resource types ('expiration_alerts_rule',
-- 'token_expiration_alerts_rule'), a shared notification-dedup ledger
-- (V3_EXPIRATION_ALERT_NOTIFICATIONS), and widens the alert-rule/receiver views to carry both
-- alongside capability rules.
--
-- A license expiration rule is a V3_RESOURCE_INSTANCES row with RESOURCE_ID = 'ALERT_RULE' and
-- RESOURCE_TYPE = 'expiration_alerts_rule'. RESOURCE_TYPE is the only discriminator: capability
-- ALERT_RULE instances leave it NULL. Every reader that must see only one kind of rule therefore
-- filters on RESOURCE_TYPE, not on RESOURCE_ID.
--
-- There is deliberately no second materialized view for license rules. One would duplicate the
-- shape of V3_VIEW_ALERT_RULE_WITH_EMAIL_RECEIVER (one row per rule x receiver) and differ only in
-- the RESOURCE_ID it admits, bringing a second refresh function, a second trigger set and a second
-- UTM policy entry to keep in step with the first. Widening the existing view instead is safe
-- because
-- neither of its two readers can select a license row: the data-plane list filters on metadata key
-- 'dpId' (license rules store 'licenseScopeId') and the subscription list sends an explicit
-- resource_type.eq.alerts_rule. See the RESOURCE_TYPE column below.
--

-- ALERT_RULE / expiration_alerts_rule resource type.
--
-- Shares RESOURCE_ID 'ALERT_RULE' with the capability alert rule (10-up.sql, TYPE 'alerts_rule').
-- That is allowed because the v3_resources primary key is (RESOURCE_ID, RESOURCE_LEVEL, TYPE)
-- (5-up.sql), so the two rows differ by TYPE. A reader of this table that wants one of them must
-- therefore filter on TYPE as well as RESOURCE_ID.
--
-- 'capability' is fixed to LICENSEFILE (seeded as an INFRA capability in 16-up.sql) because
-- EmailAlertSender selects the email template by capability id.
--
-- The key is 'category', not 'ruleCategory': the read path (alertDataHelper.go FIELD_CATEGORY,
-- emailAlertSender.go) reads 'category'. Only the legacy v1 alerts-service mapper reads
-- 'ruleCategory', and license rules never reach it.
--
-- No field declares dataType "integer": validateAlertRule asserts field.Value.(int) but
-- encoding/json decodes every JSON number as float64, so an "integer" field can never pass
-- validation. 'thresholds' is therefore an array.
INSERT INTO v3_resources (RESOURCE_ID, NAME, DESCRIPTION, TYPE, RESOURCE_METADATA, HOST_CLOUD_TYPE, RESOURCE_LEVEL)
VALUES ('ALERT_RULE', 'LICENSE ALERT RULE Resource', 'License expiration alert rule', 'expiration_alerts_rule',
    '{
        "fields": [
            {
                "key": "enabled",
                "name": "Enabled",
                "value": true,
                "dataType": "boolean",
                "required": true
            },
            {
                "key": "licenseScope",
                "name": "License Scope",
                "dataType": "string",
                "required": true
            },
            {
                "key": "licenseScopeId",
                "name": "License Scope Id",
                "dataType": "string",
                "required": true
            },
            {
                "key": "thresholds",
                "name": "Threshold Days",
                "dataType": "array",
                "required": true
            },
            {
                "key": "expirationDate",
                "name": "Expiration Date",
                "dataType": "string",
                "required": false
            },
            {
                "key": "severity",
                "name": "Severity",
                "dataType": "string",
                "required": true
            },
            {
                "key": "summary",
                "name": "Summary",
                "dataType": "string",
                "required": false
            },
            {
                "key": "description",
                "name": "Description",
                "dataType": "string",
                "required": false
            },
            {
                "key": "category",
                "name": "Category",
                "dataType": "string",
                "required": true
            },
            {
                "key": "capability",
                "name": "Capability",
                "dataType": "string",
                "required": true
            }
        ]
    }',
    '{"k8s"}', 'PLATFORM')
-- DO UPDATE, not DO NOTHING. The v3_resources primary key is (RESOURCE_ID, RESOURCE_LEVEL, TYPE)
-- (5-up.sql), so that full triple is the conflict target - RESOURCE_ID alone is not a unique
-- constraint and naming it would fail the migration with a "no unique or exclusion constraint
-- matching" error at the upsert. Refreshing RESOURCE_METADATA when the row exists makes re-applying the
-- migration converge on the current field spec. Only the metadata is refreshed - NAME/DESCRIPTION
-- are display strings the field spec does not depend on.
ON CONFLICT (RESOURCE_ID, RESOURCE_LEVEL, TYPE) DO UPDATE SET RESOURCE_METADATA = EXCLUDED.RESOURCE_METADATA;

-- Token alert catalogue row: the third ALERT_RULE resource type ('token_expiration_alerts_rule'),
-- alongside capability 'alerts_rule' and license 'expiration_alerts_rule'. The v3_resources primary
-- key is (RESOURCE_ID, RESOURCE_LEVEL, TYPE), so the rows differ by TYPE; readers filter on TYPE.
-- tokenName and ownerUserId are optional on input (the orchestrator pins tokenName per rule and
-- stamps ownerUserId from the caller's JWT when omitted); the numeric fields are stored as strings;
-- no scope field (token alerting is subscription-only).
INSERT INTO v3_resources (RESOURCE_ID, NAME, DESCRIPTION, TYPE, RESOURCE_METADATA, HOST_CLOUD_TYPE, RESOURCE_LEVEL)
VALUES ('ALERT_RULE', 'TOKEN ALERT RULE Resource', 'OAuth named token expiration alert rule', 'token_expiration_alerts_rule',
    '{
        "fields": [
            {
                "key": "enabled",
                "name": "Enabled",
                "value": true,
                "dataType": "boolean",
                "required": true
            },
            {
                "key": "advanceNoticeDays",
                "name": "Advance Notice Days",
                "dataType": "string",
                "required": false
            },
            {
                "key": "repeatIntervalDays",
                "name": "Repeat Interval Days",
                "dataType": "string",
                "required": false
            },
            {
                "key": "tokenName",
                "name": "Token Name",
                "dataType": "string",
                "required": false
            },
            {
                "key": "ownerUserId",
                "name": "Owner User Id",
                "dataType": "string",
                "required": false
            },
            {
                "key": "severity",
                "name": "Severity",
                "dataType": "string",
                "required": false
            },
            {
                "key": "summary",
                "name": "Summary",
                "dataType": "string",
                "required": false
            },
            {
                "key": "description",
                "name": "Description",
                "dataType": "string",
                "required": false
            },
            {
                "key": "category",
                "name": "Category",
                "dataType": "string",
                "required": false
            },
            {
                "key": "capability",
                "name": "Capability",
                "dataType": "string",
                "required": false
            }
        ]
    }',
    '{"k8s"}', 'PLATFORM')
ON CONFLICT (RESOURCE_ID, RESOURCE_LEVEL, TYPE) DO UPDATE SET RESOURCE_METADATA = EXCLUDED.RESOURCE_METADATA;

-- Generic notification-dedup ledger shared by the expiry-alert evaluators. ALERT_TYPE is the
-- discriminator ('license', 'token', ...); NOTIFICATION_KEY is the per-type bucket within a rule.
-- One row per (rule, ALERT_TYPE, NOTIFICATION_KEY, expiry generation); a new EXPIRATION_DATE starts a
-- new row. CLAIM_TOKEN is a single-attempt claim written before dispatch so overlapping runs do not
-- double-send (nullable; pre-claim rows read as another run's claim). ON DELETE CASCADE drops a
-- rule's notification history with the rule.
CREATE TABLE IF NOT EXISTS V3_EXPIRATION_ALERT_NOTIFICATIONS (
    RULE_ID          VARCHAR(255) NOT NULL,
    ALERT_TYPE       VARCHAR(32)  NOT NULL,
    NOTIFICATION_KEY VARCHAR(512) NOT NULL,
    EXPIRATION_DATE  VARCHAR(32)  NOT NULL,
    LAST_SENT_DATE   VARCHAR(32)  NOT NULL,
    CLAIM_TOKEN      VARCHAR(64),
    CREATED_BY       VARCHAR(255),
    CREATED_DATE     BIGINT,
    MODIFIED_BY      VARCHAR(255),
    MODIFIED_DATE    BIGINT,
    PRIMARY KEY (RULE_ID, ALERT_TYPE, NOTIFICATION_KEY, EXPIRATION_DATE),
    CONSTRAINT V3_EXPIRATION_ALERT_NOTIF_FK0 FOREIGN KEY (RULE_ID)
        REFERENCES V3_RESOURCE_INSTANCES(RESOURCE_INSTANCE_ID) ON DELETE CASCADE
);

DROP TRIGGER IF EXISTS UPDATE_CREATED_DATE_OF_V3_EXPIRATION_ALERT_NOTIFICATIONS ON V3_EXPIRATION_ALERT_NOTIFICATIONS;
CREATE TRIGGER UPDATE_CREATED_DATE_OF_V3_EXPIRATION_ALERT_NOTIFICATIONS BEFORE INSERT ON V3_EXPIRATION_ALERT_NOTIFICATIONS FOR EACH ROW EXECUTE FUNCTION  INSERT_DATES();
DROP TRIGGER IF EXISTS UPDATE_MODIFIED_DATE_OF_V3_EXPIRATION_ALERT_NOTIFICATIONS ON V3_EXPIRATION_ALERT_NOTIFICATIONS;
CREATE TRIGGER UPDATE_MODIFIED_DATE_OF_V3_EXPIRATION_ALERT_NOTIFICATIONS BEFORE UPDATE ON V3_EXPIRATION_ALERT_NOTIFICATIONS FOR EACH ROW EXECUTE FUNCTION  UPDATE_DATE();
DROP TRIGGER IF EXISTS SET_MODIFIED_BY_OF_V3_EXPIRATION_ALERT_NOTIFICATIONS ON V3_EXPIRATION_ALERT_NOTIFICATIONS;
CREATE TRIGGER SET_MODIFIED_BY_OF_V3_EXPIRATION_ALERT_NOTIFICATIONS BEFORE INSERT OR UPDATE ON V3_EXPIRATION_ALERT_NOTIFICATIONS FOR EACH ROW EXECUTE FUNCTION TRIGGER_SET_MODIFIER();

-- Widen V3_VIEW_ALERT_RULE_WITH_EMAIL_RECEIVER to carry license expiration rule rows.
--
-- The view name is unchanged on purpose: it is referenced by name from tp-cp-web-server and from
-- the UTM table policy in tp-cp-user-subscriptions, and renaming it would be a cross-repo change
-- for no gain. It has been "...WITH_EMAIL_RECEIVER" since 10-up.sql and has admitted
-- WEBHOOK_RECEIVER since 20-up.sql, so the name already under-describes its contents.
--
-- Only the materialized view is dropped, NOT the refresh function and NOT the three triggers that
-- call it. That works because V3_VIEW_ALERT_RULE_WITH_EMAIL_RECEIVER_REFRESH() passes the view name
-- to V3_ENQUEUE_MV_REFRESH as a *string* (24-up.sql made it async), so it holds no catalog
-- dependency on the view and survives the drop. 12-up.sql redefined this same view exactly this
-- way and recreated only the unique index. Do NOT add DROP FUNCTION ... CASCADE here: that would
-- silently take the three triggers with it, and this migration does not recreate them.
DROP MATERIALIZED VIEW IF EXISTS V3_VIEW_ALERT_RULE_WITH_EMAIL_RECEIVER;
CREATE MATERIALIZED VIEW V3_VIEW_ALERT_RULE_WITH_EMAIL_RECEIVER
AS
SELECT
    AR.RESOURCE_INSTANCE_ID AS RESOURCE_INSTANCE_ID,
    -- 'ALERT_RULE' for both rule types; see RESOURCE_TYPE below for the discriminator.
    AR.RESOURCE_ID AS RESOURCE_ID,
    AR.RESOURCE_INSTANCE_NAME AS RESOURCE_INSTANCE_NAME,
    AR.RESOURCE_INSTANCE_DESCRIPTION AS RESOURCE_INSTANCE_DESCRIPTION,
    AR.RESOURCE_INSTANCE_METADATA AS RESOURCE_INSTANCE_METADATA,
    AR.SCOPE AS SCOPE,
    AR.REGION AS REGION,
    -- AR.SCOPE_ID is the subscription id for both rule types, and the two tenant guards below
    -- depend on that. Capability and license ALERT_RULE instances are always created
    -- SUBSCRIPTION-scoped. If a DATAPLANE-scoped rule instance is ever allowed, SCOPE_ID becomes a
    -- dp_id and both guards must change with it.
    AR.SCOPE_ID AS SUBSCRIPTION_ID,
    -- The EMAIL_RECEIVER_* names predate WEBHOOK_RECEIVER support and are kept verbatim:
    -- EMAIL_RECEIVER_ID is half the unique index and all four are read by name in the web-server
    -- BFF mapper. Renaming them is a web-server change.
    ER.RESOURCE_INSTANCE_ID AS EMAIL_RECEIVER_ID,
    ER.RESOURCE_INSTANCE_NAME AS EMAIL_RECEIVER_NAME,
    ER.RESOURCE_INSTANCE_DESCRIPTION AS EMAIL_RECEIVER_DESCRIPTION,
    ER.RESOURCE_INSTANCE_METADATA AS EMAIL_RECEIVER_METADATA,
    -- The discriminator, and the only column this migration adds to 20-up.sql's list: the BFF
    -- mapper reads the others by name, so appending one is invisible to it. 'expiration_alerts_rule'
    -- for a license rule, 'alerts_rule' for a capability rule. Normalised rather than projecting
    -- AR.RESOURCE_TYPE as-is because capability instances leave RESOURCE_TYPE NULL and the UTM filter
    -- grammar has no IS NULL operator - with the raw column the capability list could not select its
    -- own rows (resource_type.ne.expiration_alerts_rule drops NULLs too). Every consumer that must not
    -- see license rules filters resource_type.eq.alerts_rule; a license UI filters
    -- resource_type.eq.expiration_alerts_rule.
    -- Token arm: a token rule must normalize to 'token_expiration_alerts_rule', not fall to the
    -- 'alerts_rule' ELSE (which would surface it in the capability Alerts list).
    CASE
        WHEN AR.RESOURCE_TYPE = 'expiration_alerts_rule' THEN 'expiration_alerts_rule'
        WHEN AR.RESOURCE_TYPE = 'token_expiration_alerts_rule' THEN 'token_expiration_alerts_rule'
        ELSE 'alerts_rule'
        END AS RESOURCE_TYPE,
    --
    -- Nothing else license-specific is projected, on purpose. Flattening the rule's metadata into
    -- LICENSE_SCOPE / LICENSE_SCOPE_ID / EXPIRATION_DATE / THRESHOLDS / SEVERITY / ENABLED, or
    -- adding ER.RESOURCE_ID to distinguish receiver types, would add columns no caller reads: the
    -- cronjob reads V3_RESOURCE_INSTANCES directly, the orchestrator resolves receivers at dispatch
    -- time, and the web-server selects only resource_type.eq.alerts_rule. Each is also already
    -- derivable from a column that is here -- RESOURCE_INSTANCE_METADATA carries the rule's fields,
    -- EMAIL_RECEIVER_METADATA carries the receiver's 'type' -- and a future license UI can read
    -- them the same generic way the capability UI already reads capability rules. Adding columns to
    -- a shipped view with a live caller is not free, so it needs a consumer first.
    --
    -- No scalar DP_ID either, and that one would actively misfire: the UTM policy for this view
    -- lists dp_id in SECURE_COLUMN (dbutil/utm.go) even though 20-up.sql never defined such a
    -- column, so the entry is inert; defining one would quietly activate an unreviewed secure
    -- column. DP_DETAILS already carries dp_id.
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
        -- Tenant guard on the receiver, new in this migration, and the reason it is needed:
        -- V3_ALERT_RULES_TO_RECEIVERS is not row-secured (SECURE_COLUMN is empty for it in utm.go,
        -- with INSERT allowed), so an authenticated tenant can POST a mapping from its own rule to
        -- *any* receiver id in the database. Without this predicate, filtering the view by the
        -- attacker's own subscription_id then returns the victim's receiver metadata -- their email
        -- address or webhook configuration -- on a row whose SUBSCRIPTION_ID is honestly the
        -- attacker's, so every other control in the view passes.
        --
        -- This is the same guard the orchestrator already applies at write time: both
        -- validateAlertRule and validateLicenseAlertRule resolve receivers with
        -- scope.eq.SUBSCRIPTION and scope_id.eq.<the rule's subscription>. Restating it here means
        -- the view cannot project a pairing the supported create/update paths would have refused,
        -- so it drops nothing legitimate.
        --
        -- ER is an inner join, so a rule whose only receiver is foreign leaves the view entirely
        -- rather than appearing with NULL receiver columns. That is the intended failure mode: a
        -- rule with nobody legitimate to notify has nothing to project. It costs no alert, because
        -- the dispatch paths read V3_ALERT_RULES_TO_RECEIVERS and V3_RESOURCE_INSTANCES directly,
        -- never this view.
        AND ER.SCOPE = 'SUBSCRIPTION'
        AND ER.SCOPE_ID = AR.SCOPE_ID
        -- One data plane join serving both rule types. A capability rule names its data plane in
        -- metadata 'dpId'; a license rule uses 'licenseScopeId', and only when licenseScope is
        -- 'DATAPLANE' -- a SUBSCRIPTION-scoped licence covers every data plane in the subscription
        -- except those that overrode it with their own file, a 1:N relationship a single column on
        -- a one-row-per-rule view cannot express. DP_ID and DP_NAME are therefore NULL on
        -- SUBSCRIPTION-scoped license rows by design; the orchestrator already resolves that set
        -- (HandleGetLicensesSetupHandler -> LinkedDataPlanes) and the cronjob surfaces it as the
        -- affectedDataPlanes annotation. Do not try to reproduce it here.
        --
        -- The licenseScope guard is not redundant with the dp_id match. dp_ids are xids and
        -- subscription ids come from TSC, so a collision is not expected -- but nothing in the
        -- schema forbids one, and this makes "DP columns are populated only on DATAPLANE rows" a
        -- property of the SQL rather than an accident of two id namespaces not overlapping.
        --
        -- get_alert_metadata_value replaces the inline correlated subquery 20-up.sql used for
        -- 'dpId'. It reads the same shape (metadata->'fields', matching field->>'key', returning
        -- field->>'value', 10-up.sql:197) but adds LIMIT 1, which removes the "more than one row
        -- returned by a subquery" error the bare subquery raises if metadata ever carries two dpId
        -- fields.
        --
        -- DP.SUBSCRIPTION_ID = AR.SCOPE_ID is the second tenant guard: it stops a forged dpId or
        -- licenseScopeId from rendering another tenant's data plane name into this tenant's alert.
        --
        -- All of these belong in ON, not WHERE. In WHERE they would collapse the LEFT JOIN to an
        -- inner join and silently drop every rule that names no data plane -- which is every
        -- SUBSCRIPTION-scoped license rule.
        --
        -- DP_ID is the primary key of V3_DATA_PLANES, so at most one row can match and the join
        -- cannot multiply rows; the GROUP BY below exists for the DP_DETAILS json_agg, not for this.
        LEFT JOIN V3_DATA_PLANES DP
                  ON DP.DP_ID = COALESCE(
                          get_alert_metadata_value(AR.RESOURCE_INSTANCE_METADATA, 'dpId'),
                          CASE
                              WHEN get_alert_metadata_value(AR.RESOURCE_INSTANCE_METADATA, 'licenseScope') = 'DATAPLANE'
                                  THEN get_alert_metadata_value(AR.RESOURCE_INSTANCE_METADATA, 'licenseScopeId')
                              END)
                      AND DP.SUBSCRIPTION_ID = AR.SCOPE_ID
WHERE
    -- Both rule types. This is safe for the existing (capability) Alerts UI because neither
    -- web-server consumer can select a license row:
    --   * the data-plane list filters
    --     $filter=field_equals_2(resource_instance_metadata,'key','dpId',<scopeId>) and license
    --     rules store 'licenseScopeId', never 'dpId' -- and api.js additionally keeps only rows
    --     whose resource_type is 'alerts_rule';
    --   * the subscription list sends an explicit &$filter=resource_type.eq.alerts_rule.
    -- A license UI selects with resource_type.eq.expiration_alerts_rule. Any new consumer of this
    -- view MUST filter on RESOURCE_TYPE -- it is no longer single-type, and RESOURCE_ID no longer
    -- tells the two apart.
    AR.RESOURCE_ID = 'ALERT_RULE'
  AND ER.RESOURCE_ID IN ('EMAIL_RECEIVER', 'WEBHOOK_RECEIVER')
GROUP BY
    AR.RESOURCE_INSTANCE_ID, AR.RESOURCE_ID, AR.RESOURCE_TYPE, AR.RESOURCE_INSTANCE_NAME,
    AR.RESOURCE_INSTANCE_DESCRIPTION, AR.RESOURCE_INSTANCE_METADATA, AR.SCOPE, AR.REGION, AR.SCOPE_ID,
    DP.NAME, ER.RESOURCE_INSTANCE_ID, ER.RESOURCE_INSTANCE_NAME, ER.RESOURCE_INSTANCE_DESCRIPTION,
    ER.RESOURCE_INSTANCE_METADATA
    WITH DATA;

-- Unchanged from 20-up.sql, and still unique: license rules are distinct RESOURCE_INSTANCE_IDs, so
-- widening the WHERE cannot collide with an existing (rule, receiver) pair. Recreated because it
-- was dropped along with the materialized view above. REFRESH ... CONCURRENTLY requires it.
CREATE UNIQUE INDEX V3_VIEW_ALERT_RULE_WITH_EMAIL_RECEIVER_INDEX
    ON V3_VIEW_ALERT_RULE_WITH_EMAIL_RECEIVER USING btree (RESOURCE_INSTANCE_ID, EMAIL_RECEIVER_ID);

-- No refresh function and no triggers are (re)created here. The three statement triggers installed
-- by 20-up.sql on V3_RESOURCE_INSTANCES, V3_ALERT_RULES_TO_RECEIVERS and V3_DATA_PLANES already
-- cover every table this widened view reads, and they already fire on license-rule writes because
-- those land in the first two of those tables.

-- Report, at migration time, any (rule, receiver) pairing the new tenant guard excludes.
--
-- The guard above (ER.SCOPE = 'SUBSCRIPTION' AND ER.SCOPE_ID = AR.SCOPE_ID) sits on an INNER join,
-- so a rule whose only receiver fails it leaves the view entirely -- the rule stops appearing in
-- the Alerts list with no error anywhere. That is the correct outcome for the forged cross-tenant
-- mapping the guard exists to stop, and it should be a no-op for everything else: the orchestrator
-- resolves receivers with scope.eq.SUBSCRIPTION and scope_id.eq.<the rule's subscription> on both
-- create paths, so no supported write can produce a pairing this drops.
--
-- "Should be" is the problem. That invariant constrains today's write paths, not rows already in
-- the database, and it is asserted from another repository. This block turns the assumption into
-- an observation at the one moment someone is watching: the count is zero on a database whose
-- history matches the claim, and non-zero output is the signal to look before the Alerts list
-- quietly loses rules.
--
-- Read-only and non-fatal on purpose. A migration is the wrong place to fail a deployment over
-- pre-existing data, and the guard is a security fix that should land either way.
DO $$
DECLARE
    excluded_pairings BIGINT;
    affected_rules    BIGINT;
BEGIN
    SELECT COUNT(*), COUNT(DISTINCT AR.RESOURCE_INSTANCE_ID)
      INTO excluded_pairings, affected_rules
      FROM V3_RESOURCE_INSTANCES AR
      JOIN V3_ALERT_RULES_TO_RECEIVERS ARR ON AR.RESOURCE_INSTANCE_ID = ARR.RULE_ID
      JOIN V3_RESOURCE_INSTANCES ER ON ARR.RECEIVER_ID = ER.RESOURCE_INSTANCE_ID
     WHERE AR.RESOURCE_ID = 'ALERT_RULE'
       AND ER.RESOURCE_ID IN ('EMAIL_RECEIVER', 'WEBHOOK_RECEIVER')
       AND (ER.SCOPE IS DISTINCT FROM 'SUBSCRIPTION' OR ER.SCOPE_ID IS DISTINCT FROM AR.SCOPE_ID);

    IF excluded_pairings > 0 THEN
        RAISE WARNING 'PCP-17392: the receiver tenant guard excludes % (rule, receiver) pairing(s) across % rule(s). Each is either a cross-subscription mapping the guard is meant to stop, or a rule that will disappear from the Alerts list. To review them, join V3_ALERT_RULES_TO_RECEIVERS to V3_RESOURCE_INSTANCES for both rule and receiver and keep rows where (ER.SCOPE IS DISTINCT FROM ''SUBSCRIPTION'' OR ER.SCOPE_ID IS DISTINCT FROM AR.SCOPE_ID) - the same predicate this diagnostic counts, so the review query cannot come back empty when a NULL or scope-only mismatch is what triggered the warning.',
            excluded_pairings, affected_rules;
    END IF;
END
$$;

-- ---------------------------------------------------------------------------------------------
-- Keep license alert rules out of the receiver-side view.
--
-- V3_VIEW_EMAIL_RECEIVER_WITH_ALERT_RULE is the mirror image of the view above: one row per
-- receiver, with the rules pointing at it aggregated into ALERT_RULE_DETAILS. Its rule side has
-- never filtered on RESOURCE_ID, so any resource instance linked through
-- V3_ALERT_RULES_TO_RECEIVERS is aggregated in -- including a license expiration rule.
--
-- That is no longer hypothetical as of this migration. resolveLicenseAlertReceiver creates an
-- EMAIL_RECEIVER instance in the customer's subscription and links it to the license rule, so from
-- the first license upload the subscription Receivers list (usersubscriptions-util.js:688, which
-- reads this view for EMAIL_RECEIVER/WEBHOOK_RECEIVER and renders ALERT_RULE_DETAILS through
-- alerts.js:77) shows license rules inside the capability Alerts UI, where nothing knows how to
-- render them.
--
-- The filter goes in the ON clause, not in WHERE. Both joins below are LEFT JOINs precisely so a
-- receiver with no rules still appears with ALERT_RULE_DETAILS NULL; in WHERE the predicate would
-- be evaluated after the join and would drop those receivers entirely, emptying the Receivers list
-- of every receiver that has not been wired to a rule yet. In ON it only stops the license rule
-- from matching, so such a receiver falls back to the same NULL the CASE below already produces.
--
-- DROP MATERIALIZED VIEW without CASCADE, and no function or trigger is touched: 24-up.sql made
-- this view's refresh function asynchronous (PERFORM V3_ENQUEUE_MV_REFRESH('<name>')), so it names
-- the view in a string inside a plpgsql body and records no catalog dependency on it. Its two
-- triggers hang off the function, not off the view, and survive the drop. Only the unique index has
-- to be recreated, because REFRESH ... CONCURRENTLY requires it.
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
        -- FILTER excludes the all-NULL AR rows the LEFT JOIN produces. A receiver linked to a
        -- license expiration rule keeps its ARR row, but the RESOURCE_TYPE predicate below leaves AR
        -- NULL for it. If the same receiver also has a capability rule,
        -- COUNT is nonzero, the ELSE branch runs, and without this FILTER json_agg would emit a
        -- bogus {"alert_rule_id": null, ...} object alongside the real one. COUNT already ignores
        -- NULLs, so the CASE and the aggregate now agree on which rows count.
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
        -- The only change from 20-up.sql. This view feeds the capability Alerts UI, which has no
        -- rendering for a license rule; a license UI must read
        -- V3_VIEW_ALERT_RULE_WITH_EMAIL_RECEIVER with resource_type.eq.expiration_alerts_rule instead.
        -- Because this is an ON predicate on a LEFT JOIN, a receiver's license mapping does not
        -- drop the receiver; it leaves AR NULL, which the json_agg FILTER above then discards.
        -- IS DISTINCT FROM, not <>: capability instances leave RESOURCE_TYPE NULL, and <> would
        -- evaluate to NULL for them and drop every capability rule.
        AND AR.RESOURCE_ID = 'ALERT_RULE'
        -- Capability-only admit: a capability rule carries RESOURCE_TYPE NULL or 'alerts_rule' (both
        -- spellings), so admit both and exclude the license and token expiration rule types.
        AND (AR.RESOURCE_TYPE IS NULL OR AR.RESOURCE_TYPE = 'alerts_rule')
        -- Tenant guard on the rule, the mirror of the one on the receiver in the sibling view
        -- above. Same root cause: V3_ALERT_RULES_TO_RECEIVERS is not row-secured (SECURE_COLUMN
        -- is empty for it in utm.go, with INSERT allowed), so a tenant can POST a mapping naming
        -- any RULE_ID in the database. This view is traversed receiver -> rule, so the forged
        -- direction is the opposite one: *your rule -> my receiver*. The row's SUBSCRIPTION_ID is
        -- ER.SCOPE_ID, honestly the caller's own, so ownership passes -- while ALERT_RULE_DETAILS
        -- carries the victim's alert_rule_name, description, metadata and subscription_id.
        --
        -- Pre-existing rather than introduced by this migration (20-up.sql has the same unguarded
        -- join), but this migration DROPs and re-CREATEs the view with the mirror guard written a
        -- hundred lines above, so it is the moment to close it.
        --
        -- On a LEFT JOIN this costs no receiver row: a foreign rule leaves AR NULL exactly as the
        -- RESOURCE_ID predicate does, and the json_agg FILTER discards it. A receiver whose only
        -- mapping was forged keeps its row with ALERT_RULE_DETAILS NULL.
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



DROP TRIGGER IF EXISTS V3_VIEW_ACCOUNT_ALLOWED_RESOURCE_DP_TRIGGER ON V3_DATA_PLANES;
CREATE TRIGGER V3_VIEW_ACCOUNT_ALLOWED_RESOURCE_DP_TRIGGER AFTER
    INSERT OR DELETE OR UPDATE OF SUBSCRIPTION_ID, DP_ID, NAME, DESCRIPTION, HOST_CLOUD_TYPE, STATUS, REGISTERED_REGION, RUNNING_REGION, CREATED_DATE, MODIFIED_DATE, CREATED_BY, MODIFIED_BY, TAGS, RESOURCE_INSTANCE_IDS, DP_CONFIG, EULA, CONTAINER_REGISTRY_CREDENTIAL, OAUTH2_CREDENTIAL, CONNECTION_DETAILS, MONITORING_STATUS, MON_MESSAGE, CONNECTIVITY_STATUS
ON V3_DATA_PLANES
    FOR EACH STATEMENT EXECUTE PROCEDURE V3_VIEW_ACCOUNT_ALLOWED_RESOURCE_REFRESH();

DROP TRIGGER IF EXISTS V3_VIEW_ALERT_RULE_WITH_EMAIL_RECEIVER_DATA_PLANES_TRIGGER ON V3_DATA_PLANES;
CREATE TRIGGER V3_VIEW_ALERT_RULE_WITH_EMAIL_RECEIVER_DATA_PLANES_TRIGGER AFTER
    INSERT OR DELETE OR UPDATE OF SUBSCRIPTION_ID, DP_ID, NAME, DESCRIPTION, HOST_CLOUD_TYPE, STATUS, REGISTERED_REGION, RUNNING_REGION, CREATED_DATE, MODIFIED_DATE, CREATED_BY, MODIFIED_BY, TAGS, RESOURCE_INSTANCE_IDS, DP_CONFIG, EULA, CONTAINER_REGISTRY_CREDENTIAL, OAUTH2_CREDENTIAL, CONNECTION_DETAILS, MONITORING_STATUS, MON_MESSAGE, CONNECTIVITY_STATUS
ON V3_DATA_PLANES
    FOR EACH STATEMENT EXECUTE PROCEDURE V3_VIEW_ALERT_RULE_WITH_EMAIL_RECEIVER_REFRESH();

DROP TRIGGER IF EXISTS V4_VIEW_DATA_PLANE_MONITOR_DETAILS_SH_TRIGGER ON V3_DATA_PLANES;


DROP TRIGGER IF EXISTS V3_VIEW_ALERT_RULE_WITH_EMAIL_RECEIVER_RI_TRIGGER ON V3_RESOURCE_INSTANCES;
CREATE TRIGGER V3_VIEW_ALERT_RULE_WITH_EMAIL_RECEIVER_RI_TRIGGER AFTER
    INSERT OR DELETE OR UPDATE OF RESOURCE_INSTANCE_ID, RESOURCE_ID, RESOURCE_INSTANCE_NAME, RESOURCE_INSTANCE_DESCRIPTION, SCOPE, SCOPE_ID, REGION, RESOURCE_INSTANCE_METADATA, CREATED_BY, MODIFIED_BY, CREATED_TIME, MODIFIED_TIME, RESOURCE_LEVEL, CAPABILITY_ID, RESOURCE_TYPE, MONITORING_STATUS, MON_MESSAGE
ON V3_RESOURCE_INSTANCES
    FOR EACH STATEMENT EXECUTE PROCEDURE V3_VIEW_ALERT_RULE_WITH_EMAIL_RECEIVER_REFRESH();

DROP TRIGGER IF EXISTS V3_VIEW_EMAIL_RECEIVER_WITH_ALERT_RULE_RI_TRIGGER ON V3_RESOURCE_INSTANCES;
CREATE TRIGGER V3_VIEW_EMAIL_RECEIVER_WITH_ALERT_RULE_RI_TRIGGER AFTER
    INSERT OR DELETE OR UPDATE OF RESOURCE_INSTANCE_ID, RESOURCE_ID, RESOURCE_INSTANCE_NAME, RESOURCE_INSTANCE_DESCRIPTION, SCOPE, SCOPE_ID, REGION, RESOURCE_INSTANCE_METADATA, CREATED_BY, MODIFIED_BY, CREATED_TIME, MODIFIED_TIME, RESOURCE_LEVEL, CAPABILITY_ID, RESOURCE_TYPE, MONITORING_STATUS, MON_MESSAGE
ON V3_RESOURCE_INSTANCES
    FOR EACH STATEMENT EXECUTE PROCEDURE V3_VIEW_EMAIL_RECEIVER_WITH_ALERT_RULE_REFRESH();

DROP TRIGGER IF EXISTS V3_VIEW_APPS_ON_SUBSCRIPTIONS_RI_TRIGGER ON V3_RESOURCE_INSTANCES;
CREATE TRIGGER V3_VIEW_APPS_ON_SUBSCRIPTIONS_RI_TRIGGER AFTER
    INSERT OR DELETE OR UPDATE OF RESOURCE_INSTANCE_ID, RESOURCE_ID, RESOURCE_INSTANCE_NAME, RESOURCE_INSTANCE_DESCRIPTION, SCOPE, SCOPE_ID, REGION, RESOURCE_INSTANCE_METADATA, CREATED_BY, MODIFIED_BY, CREATED_TIME, MODIFIED_TIME, RESOURCE_LEVEL, CAPABILITY_ID, RESOURCE_TYPE, MONITORING_STATUS, MON_MESSAGE
ON V3_RESOURCE_INSTANCES
    FOR EACH STATEMENT EXECUTE PROCEDURE V3_VIEW_APPS_ON_SUBSCRIPTIONS_REFRESH();

DROP TRIGGER IF EXISTS V3_VIEW_DATA_PLANE_CAPABILITY_INSTANCES_RI_TRIGGER ON V3_RESOURCE_INSTANCES;
CREATE TRIGGER V3_VIEW_DATA_PLANE_CAPABILITY_INSTANCES_RI_TRIGGER AFTER
    INSERT OR DELETE OR UPDATE OF RESOURCE_INSTANCE_ID, RESOURCE_ID, RESOURCE_INSTANCE_NAME, RESOURCE_INSTANCE_DESCRIPTION, SCOPE, SCOPE_ID, REGION, RESOURCE_INSTANCE_METADATA, CREATED_BY, MODIFIED_BY, CREATED_TIME, MODIFIED_TIME, RESOURCE_LEVEL, CAPABILITY_ID, RESOURCE_TYPE, MONITORING_STATUS, MON_MESSAGE
ON V3_RESOURCE_INSTANCES
    FOR EACH STATEMENT EXECUTE PROCEDURE V3_VIEW_DATA_PLANE_CAPABILITY_INSTANCES_REFRESH();

DROP TRIGGER IF EXISTS V3_VIEW_DATA_PLANE_MONITOR_DETAILS_CAPABILITY_TRIGGER ON V3_DATA_PLANES;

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

DROP TRIGGER IF EXISTS V3_VALIDATE_RESOURCE_INSTANCE_ID_TRIGGER ON V3_DATA_PLANES;
CREATE TRIGGER V3_VALIDATE_RESOURCE_INSTANCE_ID_TRIGGER BEFORE
    INSERT OR UPDATE OF SUBSCRIPTION_ID, DP_ID, NAME, DESCRIPTION, HOST_CLOUD_TYPE, STATUS, REGISTERED_REGION, RUNNING_REGION, CREATED_DATE, MODIFIED_DATE, CREATED_BY, MODIFIED_BY, TAGS, RESOURCE_INSTANCE_IDS, DP_CONFIG, EULA, CONTAINER_REGISTRY_CREDENTIAL, OAUTH2_CREDENTIAL, CONNECTION_DETAILS, MONITORING_STATUS, MON_MESSAGE, CONNECTIVITY_STATUS
ON V3_DATA_PLANES
    FOR EACH ROW EXECUTE PROCEDURE V3_VALIDATE_RESOURCE_INSTANCE_ID();

DROP TRIGGER IF EXISTS V3_VALIDATE_RESOURCE_INSTANCE_ID_TRIGGER ON V3_CAPABILITY_INSTANCES;
CREATE TRIGGER V3_VALIDATE_RESOURCE_INSTANCE_ID_TRIGGER BEFORE
    INSERT OR UPDATE OF CAPABILITY_ID, DP_ID, VERSION, STATUS, REGION, CREATED_TIME, MODIFIED_TIME, CREATED_BY, MODIFIED_BY, TAGS, CAPABILITY_INSTANCE_ID, CAPABILITY_INSTANCE_NAME, CAPABILITY_INSTANCE_DESCRIPTION, CONCRETE_RECIPE, RESOURCE_INSTANCE_IDS, EULA, CAPABILITY_TYPE, CAPABILITY_INSTANCE_METADATA, MONITORING_STATUS, MON_MESSAGE
ON V3_CAPABILITY_INSTANCES
    FOR EACH ROW EXECUTE PROCEDURE V3_VALIDATE_RESOURCE_INSTANCE_ID();

DROP TRIGGER IF EXISTS POPULATE_TAG_DETAILS_TRIGGER_BY_DATAPLANES ON V3_DATA_PLANES;
CREATE TRIGGER POPULATE_TAG_DETAILS_TRIGGER_BY_DATAPLANES AFTER
    INSERT OR UPDATE OF SUBSCRIPTION_ID, DP_ID, NAME, DESCRIPTION, HOST_CLOUD_TYPE, STATUS, REGISTERED_REGION, RUNNING_REGION, CREATED_DATE, MODIFIED_DATE, CREATED_BY, MODIFIED_BY, TAGS, RESOURCE_INSTANCE_IDS, DP_CONFIG, EULA, CONTAINER_REGISTRY_CREDENTIAL, OAUTH2_CREDENTIAL, CONNECTION_DETAILS, MONITORING_STATUS, MON_MESSAGE, CONNECTIVITY_STATUS
ON V3_DATA_PLANES
    FOR EACH ROW EXECUTE FUNCTION UPDATE_TAGS_DETAIL();

DROP TRIGGER IF EXISTS POPULATE_TAG_DETAILS_TRIGGER_BY_CAPABILITY_INSTANCES ON V3_CAPABILITY_INSTANCES;
CREATE TRIGGER POPULATE_TAG_DETAILS_TRIGGER_BY_CAPABILITY_INSTANCES AFTER
    INSERT OR UPDATE OF CAPABILITY_ID, DP_ID, VERSION, STATUS, REGION, CREATED_TIME, MODIFIED_TIME, CREATED_BY, MODIFIED_BY, TAGS, CAPABILITY_INSTANCE_ID, CAPABILITY_INSTANCE_NAME, CAPABILITY_INSTANCE_DESCRIPTION, CONCRETE_RECIPE, RESOURCE_INSTANCE_IDS, EULA, CAPABILITY_TYPE, CAPABILITY_INSTANCE_METADATA, MONITORING_STATUS, MON_MESSAGE
ON V3_CAPABILITY_INSTANCES
    FOR EACH ROW EXECUTE FUNCTION UPDATE_TAGS_DETAIL();

-- Add O11Y BW5 Transactions Proxy ElasticSearch resources
INSERT INTO V3_RESOURCES(RESOURCE_ID, NAME, DESCRIPTION, TYPE, RESOURCE_METADATA, HOST_CLOUD_TYPE, RESOURCE_LEVEL)
VALUES ('LOGS_PRX_BW5TRANSACTIONS_ES','Observability LogsServer Proxy BW5 Transactions Resources','Observability LogsServer Proxy Resources','logsProxyBW5Transactions','{"fields":[{"key":"LogsServer Proxy BW5 Transactions ElasticSearch","name":"LogsServer Proxy BW5 Transactions","value":{"elasticSearch":{"name":"logsProxyBW5TransactionsElasticSearch","type":"logsServer","label":"ElasticSearch","fields":[{"key":"config.proxy.bw5Transactions.elasticSearch.logIndex","name":"LogsServer ElasticSearch Proxy BW5 Transactions Log Index","dataType":"string","required":true},{"key":"config.proxy.bw5Transactions.enabled","name":"LogsServer ElasticSearch Proxy BW5 Transactions Enabled","value":true,"dataType":"boolean","required":true},{"key":"config.proxy.bw5Transactions.kind","name":"LogsServer ElasticSearch Proxy BW5 Transactions kind","value":"elasticSearch","dataType":"string","required":true},{"key":"config.proxy.bw5Transactions.elasticSearch.endpoint","name":"LogsServer ElasticSearch Proxy BW5 Transactions Endpoint","dataType":"string","required":true},{"key":"config.proxy.bw5Transactions.elasticSearch.username","name":"LogsServer ElasticSearch Proxy BW5 Transactions Username","dataType":"string","required":false},{"key":"secret.proxy.bw5Transactions.elasticSearch.password","name":"LogsServer ElasticSearch Proxy BW5 Transactions Password","dataType":"string","required":false},{"key":"secret.proxy.bw5Transactions.elasticSearch.headers","name":"LogsServer ElasticSearch Proxy BW5 Transactions Headers","dataType":"map","required":false}],"allowMultipleInstances":false}},"dataType":"map","required":false,"configVersion":"1.3.0"}]}','{"aws","azure","control-tower"}','PLATFORM')
    ON CONFLICT DO NOTHING;

-- Add O11Y BW5 Transactions Proxy OpenSearch resources
INSERT INTO V3_RESOURCES(RESOURCE_ID, NAME, DESCRIPTION, TYPE, RESOURCE_METADATA, HOST_CLOUD_TYPE, RESOURCE_LEVEL)
VALUES ('LOGS_PRX_BW5TRANSACTIONS_OS','Observability LogsServer Proxy BW5 Transactions Resources','Observability LogsServer Proxy Resources','logsProxyBW5Transactions','{"fields":[{"key":"LogsServer Proxy BW5 Transactions OpenSearch","name":"LogsServer Proxy BW5 Transactions","value":{"openSearch":{"name":"logsProxyBW5TransactionsOpenSearch","type":"logsServer","label":"OpenSearch","fields":[{"key":"config.proxy.bw5Transactions.openSearch.logIndex","name":"LogsServer OpenSearch Proxy BW5 Transactions Log Index","dataType":"string","required":true},{"key":"config.proxy.bw5Transactions.enabled","name":"LogsServer OpenSearch Proxy BW5 Transactions Enabled","value":true,"dataType":"boolean","required":true},{"key":"config.proxy.bw5Transactions.kind","name":"LogsServer OpenSearch Proxy BW5 Transactions kind","value":"openSearch","dataType":"string","required":true},{"key":"config.proxy.bw5Transactions.openSearch.endpoint","name":"LogsServer OpenSearch Proxy BW5 Transactions Endpoint","dataType":"string","required":true},{"key":"config.proxy.bw5Transactions.openSearch.username","name":"LogsServer OpenSearch Proxy BW5 Transactions Username","dataType":"string","required":false},{"key":"secret.proxy.bw5Transactions.openSearch.password","name":"LogsServer OpenSearch Proxy BW5 Transactions Password","dataType":"string","required":false},{"key":"secret.proxy.bw5Transactions.openSearch.headers","name":"LogsServer OpenSearch Proxy BW5 Transactions Headers","dataType":"map","required":false}],"allowMultipleInstances":false}},"dataType":"map","required":false,"configVersion":"1.3.0"}]}','{"aws","azure","control-tower"}','PLATFORM')
    ON CONFLICT DO NOTHING;

-- Add O11Y BW5 Transactions Exporter ElasticSearch resources
INSERT INTO V3_RESOURCES(RESOURCE_ID, NAME, DESCRIPTION, TYPE, RESOURCE_METADATA, HOST_CLOUD_TYPE, RESOURCE_LEVEL)
VALUES ('LOGS_EXP_BW5TRANSACTIONS_ES','Observability LogsServer Exporter BW5 Transactions Resources','Observability LogsServer Exporter Resources','logsExporterBW5Transactions','{"fields":[{"key":"LogsServer Exporter BW5 Transactions ElasticSearch","name":"LogsServer Exporter BW5 Transactions ElasticSearch","value":{"elasticSearch":{"name":"logsExporterBW5TransactionsElasticSearch","type":"logsServer","label":"ElasticSearch","fields":[{"key":"config.exporter.bw5Transactions.elasticSearch.logIndex","name":"LogsServer ElasticSearch Exporter BW5 Transactions Log Index","dataType":"string","required":true},{"key":"config.exporter.bw5Transactions.enabled","name":"LogsServer ElasticSearch Exporter BW5 Transactions Enabled","value":true,"dataType":"boolean","required":true},{"key":"config.exporter.bw5Transactions.kind","name":"LogsServer ElasticSearch Exporter BW5 Transactions kind","value":"elasticSearch","dataType":"string","required":true},{"key":"config.exporter.bw5Transactions.elasticSearch.endpoint","name":"LogsServer ElasticSearch Exporter BW5 Transactions Endpoint","dataType":"string","required":true},{"key":"config.exporter.bw5Transactions.elasticSearch.username","name":"LogsServer ElasticSearch Exporter BW5 Transactions Username","dataType":"string","required":false},{"key":"secret.exporter.bw5Transactions.elasticSearch.password","name":"LogsServer ElasticSearch Exporter BW5 Transactions Password","dataType":"string","required":false},{"key":"secret.exporter.bw5Transactions.elasticSearch.headers","name":"LogsServer ElasticSearch Exporter BW5 Transactions Headers","dataType":"map","required":false}],"allowMultipleInstances":false}},"dataType":"map","required":false,"configVersion":"1.3.0"}]}','{"aws","azure","control-tower"}','PLATFORM')
    ON CONFLICT DO NOTHING;

-- Add O11Y BW5 Transactions Exporter OpenSearch resources
INSERT INTO V3_RESOURCES(RESOURCE_ID, NAME, DESCRIPTION, TYPE, RESOURCE_METADATA, HOST_CLOUD_TYPE, RESOURCE_LEVEL)
VALUES ('LOGS_EXP_BW5TRANSACTIONS_OS','Observability LogsServer Exporter BW5 Transactions Resources','Observability LogsServer Exporter Resources','logsExporterBW5Transactions','{"fields":[{"key":"LogsServer Exporter BW5 Transactions OpenSearch","name":"LogsServer Exporter BW5 Transactions OpenSearch","value":{"openSearch":{"name":"logsExporterBW5TransactionsOpenSearch","type":"logsServer","label":"OpenSearch","fields":[{"key":"config.exporter.bw5Transactions.openSearch.logIndex","name":"LogsServer OpenSearch Exporter BW5 Transactions Log Index","dataType":"string","required":true},{"key":"config.exporter.bw5Transactions.enabled","name":"LogsServer OpenSearch Exporter BW5 Transactions Enabled","value":true,"dataType":"boolean","required":true},{"key":"config.exporter.bw5Transactions.kind","name":"LogsServer OpenSearch Exporter BW5 Transactions kind","value":"openSearch","dataType":"string","required":true},{"key":"config.exporter.bw5Transactions.openSearch.endpoint","name":"LogsServer OpenSearch Exporter BW5 Transactions Endpoint","dataType":"string","required":true},{"key":"config.exporter.bw5Transactions.openSearch.username","name":"LogsServer OpenSearch Exporter BW5 Transactions Username","dataType":"string","required":false},{"key":"secret.exporter.bw5Transactions.openSearch.password","name":"LogsServer OpenSearch Exporter BW5 Transactions Password","dataType":"string","required":false},{"key":"secret.exporter.bw5Transactions.openSearch.headers","name":"LogsServer OpenSearch Exporter BW5 Transactions Headers","dataType":"map","required":false}],"allowMultipleInstances":false}},"dataType":"map","required":false,"configVersion":"1.3.0"}]}','{"aws","azure","control-tower"}','PLATFORM')
    ON CONFLICT DO NOTHING;
-- ============================================================================
-- Service Account entity, storage and lifecycle
--
-- A Service Account is a non-interactive identity used by Control Plane
-- automation. Stored as a first-class entity with its own ID and name,
-- scoped to a TSC account, with an optional list of authorized users (TEXT[]).
-- Name is unique and immutable per TSC account (enforced via UQ0).
-- STATE defaults to ACTIVE; set to DISABLED to deactivate without deleting.
-- ============================================================================

CREATE TABLE IF NOT EXISTS V3_CP_SERVICE_ACCOUNTS (
    SERVICE_ACCOUNT_ID   VARCHAR(255) NOT NULL,
    TSC_ACCOUNT_ID       VARCHAR(255) NOT NULL,
    SERVICE_ACCOUNT_NAME VARCHAR(255) NOT NULL,
    AUTHORIZED_USERS     TEXT[],
    STATE                VARCHAR(50)  NOT NULL DEFAULT 'ACTIVE'
                                     CHECK (STATE IN ('ACTIVE', 'DISABLED')),
    CREATED_BY           VARCHAR(255),
    MODIFIED_BY          VARCHAR(255),
    CREATED_TIME         BIGINT       DEFAULT 0 NOT NULL,
    MODIFIED_TIME        BIGINT       DEFAULT 0 NOT NULL,
    COMMENT              VARCHAR(1024),
    CONSTRAINT V3_CP_SERVICE_ACCOUNTS_PKEY PRIMARY KEY (SERVICE_ACCOUNT_ID),
    CONSTRAINT V3_CP_SERVICE_ACCOUNTS_FK0  FOREIGN KEY (TSC_ACCOUNT_ID) REFERENCES V2_ACCOUNTS(TSC_ACCOUNT_ID),
    CONSTRAINT V3_CP_SERVICE_ACCOUNTS_UQ0  UNIQUE (TSC_ACCOUNT_ID, SERVICE_ACCOUNT_NAME)
);

DROP TRIGGER IF EXISTS SET_CREATED_TIME ON V3_CP_SERVICE_ACCOUNTS;
CREATE TRIGGER SET_CREATED_TIME BEFORE INSERT ON V3_CP_SERVICE_ACCOUNTS FOR EACH ROW EXECUTE PROCEDURE TRIGGER_SET_CREATED_TIME();
DROP TRIGGER IF EXISTS SET_MODIFIED_TIME ON V3_CP_SERVICE_ACCOUNTS;
CREATE TRIGGER SET_MODIFIED_TIME BEFORE UPDATE ON V3_CP_SERVICE_ACCOUNTS FOR EACH ROW EXECUTE PROCEDURE TRIGGER_SET_MODIFIED_TIME();

-- Validate that every element of AUTHORIZED_USERS exists in V2_USERS.
-- PostgreSQL does not support FK constraints on array elements, so this trigger
-- enforces referential integrity at the application boundary.
CREATE OR REPLACE FUNCTION V3_CP_SA_CHECK_AUTHORIZED_USERS_FN()
RETURNS TRIGGER AS $$
DECLARE
    uid TEXT;
BEGIN
    IF NEW.AUTHORIZED_USERS IS NOT NULL THEN
        FOREACH uid IN ARRAY NEW.AUTHORIZED_USERS LOOP
            IF NOT EXISTS (SELECT 1 FROM V2_USERS WHERE USER_ENTITY_ID = uid) THEN
                RAISE EXCEPTION 'authorized_users validation failed: user % does not exist in V2_USERS', uid
                    USING ERRCODE = 'foreign_key_violation';
            END IF;
        END LOOP;
    END IF;
    RETURN NEW;
END;
$$ LANGUAGE plpgsql;

DROP TRIGGER IF EXISTS CHECK_AUTHORIZED_USERS ON V3_CP_SERVICE_ACCOUNTS;
CREATE TRIGGER CHECK_AUTHORIZED_USERS
    BEFORE INSERT OR UPDATE OF AUTHORIZED_USERS ON V3_CP_SERVICE_ACCOUNTS
    FOR EACH ROW EXECUTE PROCEDURE V3_CP_SA_CHECK_AUTHORIZED_USERS_FN();

-- One row per thing that uses a Service Account. RESTRICT makes deleting an SA that is still
-- referenced fail; the orchestrator reads this table to tell the caller what is using it.
-- Consumers keep their rows in step with a trigger on their own table, in the same transaction
-- as their write, so a consumer save and an SA delete cannot race.
CREATE TABLE IF NOT EXISTS V3_CP_SERVICE_ACCOUNT_REFERENCES (
    SERVICE_ACCOUNT_ID VARCHAR(255) NOT NULL,
    REFERRER_TYPE      VARCHAR(64)  NOT NULL,
    REFERRER_ID        VARCHAR(255) NOT NULL,
    CONSTRAINT V3_CP_SA_REFS_PKEY PRIMARY KEY (REFERRER_TYPE, REFERRER_ID),
    CONSTRAINT V3_CP_SA_REFS_FK0  FOREIGN KEY (SERVICE_ACCOUNT_ID)
        REFERENCES V3_CP_SERVICE_ACCOUNTS(SERVICE_ACCOUNT_ID) ON DELETE RESTRICT
);

CREATE INDEX IF NOT EXISTS V3_CP_SA_REFS_IDX0 ON V3_CP_SERVICE_ACCOUNT_REFERENCES (SERVICE_ACCOUNT_ID);

-- Alert rules carry their SA in RESOURCE_INSTANCE_METADATA.fields[] under key 'sa_id'.
CREATE OR REPLACE FUNCTION V3_CP_SA_REFS_ALERT_RULE_FN()
RETURNS TRIGGER AS $$
DECLARE
    sa TEXT;
BEGIN
    IF TG_OP IN ('UPDATE', 'DELETE') THEN
        DELETE FROM V3_CP_SERVICE_ACCOUNT_REFERENCES
         WHERE REFERRER_TYPE = 'ALERT_RULE'
           AND REFERRER_ID   = OLD.RESOURCE_INSTANCE_ID;
    END IF;

    IF TG_OP = 'DELETE' THEN
        RETURN OLD;
    END IF;

    SELECT NULLIF(TRIM(f->>'value'), '')
      INTO sa
      FROM jsonb_array_elements(COALESCE(NEW.RESOURCE_INSTANCE_METADATA->'fields', '[]'::jsonb)) AS f
     WHERE f->>'key' = 'sa_id'
     LIMIT 1;

    IF sa IS NOT NULL THEN
        INSERT INTO V3_CP_SERVICE_ACCOUNT_REFERENCES (SERVICE_ACCOUNT_ID, REFERRER_TYPE, REFERRER_ID)
        VALUES (sa, 'ALERT_RULE', NEW.RESOURCE_INSTANCE_ID);
    END IF;

    RETURN NEW;
END;
$$ LANGUAGE plpgsql;

DROP TRIGGER IF EXISTS V3_CP_SA_REFS_ALERT_RULE_UPSERT ON V3_RESOURCE_INSTANCES;
CREATE TRIGGER V3_CP_SA_REFS_ALERT_RULE_UPSERT
    AFTER INSERT OR UPDATE OF RESOURCE_INSTANCE_METADATA ON V3_RESOURCE_INSTANCES
    FOR EACH ROW WHEN (NEW.RESOURCE_ID = 'ALERT_RULE')
    EXECUTE PROCEDURE V3_CP_SA_REFS_ALERT_RULE_FN();

DROP TRIGGER IF EXISTS V3_CP_SA_REFS_ALERT_RULE_DELETE ON V3_RESOURCE_INSTANCES;
CREATE TRIGGER V3_CP_SA_REFS_ALERT_RULE_DELETE
    AFTER DELETE ON V3_RESOURCE_INSTANCES
    FOR EACH ROW WHEN (OLD.RESOURCE_ID = 'ALERT_RULE')
    EXECUTE PROCEDURE V3_CP_SA_REFS_ALERT_RULE_FN();

-- Re-create V3_VIEW_APPS_ON_SUBSCRIPTIONS so MODIFIED_BY / CREATED_BY resolve a
-- service-account guid to its name. V3_APPS.MODIFIED_BY / CREATED_BY stores a guid: for a signed-in
-- user it is a V2_USERS.USER_ENTITY_ID, but for a service-account caller (e.g. an alert rule action)
-- it is a V3_CP_SERVICE_ACCOUNTS.SERVICE_ACCOUNT_ID. The prior definition looked the guid up in
-- V2_USERS only, so a service-account change left the field NULL on the apps list. Each field now
-- resolves in order: user full name, else service-account name, else NULL when the guid matches
-- neither. NULLIF(TRIM(...), '') collapses a missing user (no row -> NULL) and an empty/whitespace
-- name alike to NULL, so COALESCE falls through to the service-account lookup. Placed after
-- V3_CP_SERVICE_ACCOUNTS is created above, since the view now references it.
--
-- As with the other view rebuilds in this migration, only the materialized view is dropped -- never
-- CASCADE. 24-up.sql made its refresh function asynchronous (it passes the view name to
-- V3_ENQUEUE_MV_REFRESH as a string), so the function and its triggers hold no catalog dependency on
-- the view and must survive; only the unique index is recreated, for REFRESH ... CONCURRENTLY.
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
    COALESCE(
        NULLIF(TRIM((select CONCAT(U.firstname || ' ',lastname) from v2_users U where U.USER_ENTITY_ID = APPS.MODIFIED_BY)), ''),
        (select SA.SERVICE_ACCOUNT_NAME from V3_CP_SERVICE_ACCOUNTS SA where SA.SERVICE_ACCOUNT_ID = APPS.MODIFIED_BY)
    ) as modified_by,
    COALESCE(
        NULLIF(TRIM((select CONCAT(U.firstname || ' ',lastname) from v2_users U where U.USER_ENTITY_ID = APPS.CREATED_BY)), ''),
        (select SA.SERVICE_ACCOUNT_NAME from V3_CP_SERVICE_ACCOUNTS SA where SA.SERVICE_ACCOUNT_ID = APPS.CREATED_BY)
    ) as created_by
FROM V2_SUBSCRIPTIONS SUB JOIN V3_DATA_PLANES DP ON SUB.SUBSCRIPTION_ID = DP.SUBSCRIPTION_ID
                          JOIN V3_CAPABILITY_INSTANCES CI ON DP.DP_ID = CI.DP_ID
                          JOIN V3_APPS APPS ON CI.CAPABILITY_INSTANCE_ID = APPS.CAPABILITY_INSTANCE_ID
    WITH DATA;

CREATE UNIQUE INDEX IF NOT EXISTS V3_VIEW_APPS_ON_SUBSCRIPTIONS_INDEX ON V3_VIEW_APPS_ON_SUBSCRIPTIONS (SUBSCRIPTION_ID,REGISTERED_REGION,DP_ID,CAPABILITY_INSTANCE_ID,APP_ID);

-- Register a third variant of the ALERT_RULE resource ("custom") whose fields
-- describe a PromQL expression plus an actions[] array. The existing ALERT_RULE rows (types
-- 'alerts_rule' and 'expiration_alerts_rule') remain untouched. v3_resources PK is
-- (resource_id, resource_level, type), so this new row coexists.
--
-- Custom rule instances are admitted by both widened views above: V3_VIEW_ALERT_RULE_WITH_EMAIL_RECEIVER
-- projects them with RESOURCE_TYPE 'alerts_rule' (anything other than 'expiration_alerts_rule'), and
-- V3_VIEW_EMAIL_RECEIVER_WITH_ALERT_RULE only excludes 'expiration_alerts_rule'.
INSERT INTO v3_resources (
    RESOURCE_ID, NAME, DESCRIPTION, TYPE, RESOURCE_METADATA, HOST_CLOUD_TYPE, RESOURCE_LEVEL
) VALUES (
    'ALERT_RULE',
    'ALERT RULE Resource',
    'ALERT RULE Resource',
    'alert_rule_custom',
    '{"fields": [
        {"key": "p8sExpression", "name": "Prometheus Expression", "dataType": "string", "required": true},
        {"key": "enabled", "name": "Enabled", "dataType": "boolean", "required": true},
        {"key": "timeIntervalForSituationToPersist", "name": "Time Interval For Situation To Persist", "dataType": "string", "required": true},
        {"key": "severity", "name": "Severity", "dataType": "string", "required": true},
        {"key": "summary", "name": "Summary", "dataType": "string", "required": false},
        {"key": "description", "name": "Description", "dataType": "string", "required": false},
        {"key": "actions", "name": "Actions", "dataType": "array", "required": false}
    ]}'::jsonb,
    '{"k8s"}',
    'PLATFORM'
) ON CONFLICT DO NOTHING;

-- Add 'actions' field (optional) to basic alert rule (alerts_rule) resource metadata.
-- Custom rules (alert_rule_custom) already have actions from the INSERT above.
-- continueOnError is stored per-action inside the actions array, no separate field needed.
-- Existing basic rules without actions are unaffected.
UPDATE v3_resources
SET resource_metadata = jsonb_set(
    resource_metadata,
    '{fields}',
    (resource_metadata -> 'fields') ||
    '[{"key": "actions", "name": "Actions", "dataType": "array", "required": false}]'::jsonb
)
WHERE resource_id = 'ALERT_RULE'
  AND type = 'alerts_rule'
  AND NOT (resource_metadata -> 'fields' @> '[{"key": "actions"}]');

-- Register the user-supplied email template fields on both ALERT_RULE variants.
-- emailSubjectTemplate overrides the subject text that follows the CP-owned "TIBCO Platform: "
-- prefix; emailBodyTemplate replaces the Alert Details block in the alert email body. Both are
-- stored verbatim in v3_resource_instances.resource_instance_metadata (jsonb, so the 64 KB
-- source cap is enforced in the orchestrator, not here) and are deliberately never forwarded to
-- alert-service. Required-ness differs by variant: both templates are mandatory on custom rules,
-- which have no CP-authored default to fall back to, and optional on basic rules, where the
-- existing capability/base-template fallback still applies. Basic rules additionally carry an
-- all-or-nothing rule -- supply both templates or neither -- which a per-field 'required'
-- boolean cannot express, so that one is enforced in the orchestrator rather than here. Both
-- keys are always appended together, so guarding on emailBodyTemplate alone is sufficient.
UPDATE v3_resources
SET resource_metadata = jsonb_set(
    resource_metadata,
    '{fields}',
    (resource_metadata -> 'fields') ||
    '[{"key": "emailSubjectTemplate", "name": "Email Subject Template", "dataType": "string", "required": false},
      {"key": "emailBodyTemplate", "name": "Email Body Template", "dataType": "string", "required": false}]'::jsonb
)
WHERE resource_id = 'ALERT_RULE'
  AND type = 'alerts_rule'
  AND NOT (resource_metadata -> 'fields' @> '[{"key": "emailBodyTemplate"}]');

UPDATE v3_resources
SET resource_metadata = jsonb_set(
    resource_metadata,
    '{fields}',
    (resource_metadata -> 'fields') ||
    '[{"key": "emailSubjectTemplate", "name": "Email Subject Template", "dataType": "string", "required": true},
      {"key": "emailBodyTemplate", "name": "Email Body Template", "dataType": "string", "required": true}]'::jsonb
)
WHERE resource_id = 'ALERT_RULE'
  AND type = 'alert_rule_custom'
  AND NOT (resource_metadata -> 'fields' @> '[{"key": "emailBodyTemplate"}]');

-- Bind a rule to the Service Account whose token the Control Plane presents when it
-- invokes the capability-contributed action endpoints. Registered on both ALERT_RULE variants
-- because basic rules can carry actions[] too (see the actions section above). Optional here rather than required:
-- it is only meaningful when actions[] is non-empty, and a per-field 'required' boolean cannot
-- express that dependency, so the orchestrator enforces it.
UPDATE v3_resources
SET resource_metadata = jsonb_set(
    resource_metadata,
    '{fields}',
    (resource_metadata -> 'fields') ||
    '[{"key": "sa_id", "name": "Service Account Id", "dataType": "string", "required": false}]'::jsonb
)
WHERE resource_id = 'ALERT_RULE'
  AND type IN ('alerts_rule', 'alert_rule_custom')
  AND NOT (resource_metadata -> 'fields' @> '[{"key": "sa_id"}]');

-- Remove the BW5 Transactions resources added earlier in this version under their old IDs
DELETE FROM V3_RESOURCE_INSTANCES WHERE RESOURCE_ID IN ('LOGS_PRX_PM_BW5_ES','LOGS_PRX_PM_BW5_OS','LOGS_EXP_PM_BW5_ES','LOGS_EXP_PM_BW5_OS');
DELETE FROM V3_RESOURCES WHERE RESOURCE_ID IN ('LOGS_PRX_PM_BW5_ES','LOGS_PRX_PM_BW5_OS','LOGS_EXP_PM_BW5_ES','LOGS_EXP_PM_BW5_OS') AND RESOURCE_LEVEL = 'PLATFORM';

--
-- Rename BCCE capability metadata to the agreed product name
-- "BusinessConnect (Container)". 22-up.sql seeded this row with ON CONFLICT DO NOTHING,
-- so existing installs keep the old name until an explicit UPDATE overwrites it. The CP
-- "choose a Capability" page renders DISPLAY_NAME / DESCRIPTION verbatim.
UPDATE V3_CAPABILITY_METADATA
   SET DISPLAY_NAME = 'BusinessConnect (Container)',
       DESCRIPTION  = 'BusinessConnect (Container), a containerized runtime for deploying and managing TIBCO BusinessConnect'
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
    DP.CONNECTIVITY_STATUS,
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
                                  CONNECTION_DETAILS, RESOURCE_INSTANCE_IDS, CONNECTIVITY_STATUS
    ON V3_DATA_PLANES
    FOR EACH STATEMENT EXECUTE PROCEDURE V3_VIEW_DATA_PLANE_CAPABILITY_INSTANCES_REFRESH();

--
-- PCP-25566: Remove the CIndex (Customer Index) CDC audit synchronization
--
-- The CIndex triggers recorded changes on the UTD tables into tscutdb_audit.V2_CINDEX_UTD_AUDIT and
-- published them on the 'v2_cindex_utd_audit_events' NOTIFY channel for delivery to the TIBCO IT
-- Customer Index API. The feature is no longer used by the Control Plane (the triggers have been
-- disabled since 1-up.sql), so drop the triggers, trigger functions and audit table. The NOTIFY
-- channel is not a database object; it goes away with V2_CINDEX_UTD_AUDIT_NOTIFY_EVENT().
-- The tscutdb_audit schema stays: it still holds V3_EVENTS and its audit functions.
--
-- MIRRORED in tp-cp-user-subscriptions/testdata/scripts/postgres/tscutd/sql/26-up.sql; the copies are
-- hand-maintained, so any change here MUST be applied in both places.
--

-- Triggers on the UTD tables (including those whose CREATE was already commented out in 1-up.sql)
DROP TRIGGER IF EXISTS Z_V2_CINDEX_AUDIT_ACCOUNTS ON V2_ACCOUNTS;
DROP TRIGGER IF EXISTS Z_V2_CINDEX_AUDIT_TENANTS ON V2_TENANTS;
DROP TRIGGER IF EXISTS Z_V2_CINDEX_AUDIT_EXTERNAL_ACCOUNTS ON V2_EXTERNAL_ACCOUNTS;
DROP TRIGGER IF EXISTS Z_V2_CINDEX_AUDIT_TENANT_PLANS ON V2_TENANT_PLANS;
DROP TRIGGER IF EXISTS Z_V2_CINDEX_AUDIT_SUBSCRIPTIONS ON V2_SUBSCRIPTIONS;
DROP TRIGGER IF EXISTS Z_V2_CINDEX_AUDIT_USERS_UPDATE_DELETE ON V2_USERS;
DROP TRIGGER IF EXISTS Z_V2_CINDEX_ACCOUNT_USER_ROLES_DELETE ON V2_ACCOUNT_USER_DETAILS;
DROP TRIGGER IF EXISTS Z_V2_CINDEX_ACCOUNT_USER_ROLES_INSERT ON V2_ACCOUNT_USER_DETAILS;
DROP TRIGGER IF EXISTS Z_V2_CINDEX_ACCOUNT_USER_ROLES_UPDATE ON V2_ACCOUNT_USER_DETAILS;

-- Trigger functions
DROP FUNCTION IF EXISTS tscutdb_audit.V2_CINDEX_UTD_AUDIT() CASCADE;
DROP FUNCTION IF EXISTS tscutdb_audit.V2_CINDEX_UTD_USERS_AUDIT() CASCADE;
DROP FUNCTION IF EXISTS tscutdb_audit.V2_CINDEX_UTD_ACCOUNT_USER_ROLES_AUDIT() CASCADE;
DROP FUNCTION IF EXISTS tscutdb_audit.V2_CINDEX_UTD_AUDIT_NOTIFY_EVENT() CASCADE;
DROP FUNCTION IF EXISTS tscutdb_audit.V2_CINDEX_UTD_AUDIT_UPDATE_LAST_MODIFIED_TIMESTAMP() CASCADE;

-- Audit table (also drops its own triggers and the ID sequence)
DROP TABLE IF EXISTS tscutdb_audit.V2_CINDEX_UTD_AUDIT CASCADE;

-- Add "alb" (AWS Load Balancer Controller) to the INGRESS controller enum.
UPDATE V3_RESOURCES
SET RESOURCE_METADATA = '{"fields":[{"key":"ingressController","enum":["nginx","kong","traefik","openshiftRouter","haProxy","alb"],"name":"Ingress Controller","dataType":"string","required":true,"fieldType":"dropdown"},{"key":"ingressClassName","name":"Ingress Class Name","regex":"^[a-z0-9]([-a-z0-9]*[a-z0-9])?$","dataType":"string","required":true,"maxLength":"63"},{"key":"fqdn","name":"Default FQDN","regex":"^[a-z0-9]([-a-z0-9]*[a-z0-9])?(\\.[a-z0-9]([-a-z0-9]*[a-z0-9])?)*$","dataType":"string","required":true,"maxLength":"255"},{"key":"annotations","name":"Annotations","dataType":"array","required":false,"maxLength":"255"}]}'
WHERE RESOURCE_ID = 'INGRESS' AND RESOURCE_LEVEL = 'PLATFORM';

-- PCP-22185: Store K8s readiness fields in V3_APPS so CI/CD pipelines can detect
-- failed rollouts and stuck upgrades via the CP API.

-- Step 1: Add new replica/status columns to V3_APPS.
ALTER TABLE V3_APPS
    ADD COLUMN IF NOT EXISTS READY_REPLICAS        INT DEFAULT 0,
    ADD COLUMN IF NOT EXISTS AVAILABLE_REPLICAS    INT DEFAULT 0,
    ADD COLUMN IF NOT EXISTS UNAVAILABLE_REPLICAS  INT DEFAULT 0,
    ADD COLUMN IF NOT EXISTS RESTARTS              INT DEFAULT 0,
    ADD COLUMN IF NOT EXISTS REASON                VARCHAR(512);

-- Step 2: Recreate the materialized view to project the new columns.
-- Triggers are preserved — the trigger function V3_VIEW_APPS_ON_SUBSCRIPTIONS_REFRESH()
-- already exists and enqueues an async refresh (introduced in 24-up.sql).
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
    APPS.READY_REPLICAS,
    APPS.AVAILABLE_REPLICAS,
    APPS.UNAVAILABLE_REPLICAS,
    APPS.RESTARTS,
    APPS.REASON,
    APPS.TAGS as app_tags,
    APPS.APP_LINKS,
    APPS.EULA as app_eula,
    APPS.RESOURCE_INSTANCE_IDS as app_resource_instance_ids,
    APPS.CREATED_TIME,
    APPS.MODIFIED_TIME,
    (SELECT f->>'value' FROM V3_RESOURCE_INSTANCES NRI, jsonb_array_elements(NRI.RESOURCE_INSTANCE_METADATA->'fields') AS f WHERE NRI.RESOURCE_INSTANCE_ID = ANY(APPS.RESOURCE_INSTANCE_IDS) AND NRI.RESOURCE_ID = 'NAMESPACE' AND f->>'key' = 'namespaceName' ORDER BY CASE WHEN NRI.RESOURCE_INSTANCE_METADATA->'fields' @> '[{"key":"isPrimary","value":true}]'::jsonb THEN 0 ELSE 1 END LIMIT 1) as app_namespace,
    COALESCE(
        NULLIF(TRIM((select CONCAT(U.firstname || ' ',lastname) from v2_users U where U.USER_ENTITY_ID = APPS.MODIFIED_BY)), ''),
        (select SA.SERVICE_ACCOUNT_NAME from V3_CP_SERVICE_ACCOUNTS SA where SA.SERVICE_ACCOUNT_ID = APPS.MODIFIED_BY)
    ) as modified_by,
    COALESCE(
        NULLIF(TRIM((select CONCAT(U.firstname || ' ',lastname) from v2_users U where U.USER_ENTITY_ID = APPS.CREATED_BY)), ''),
        (select SA.SERVICE_ACCOUNT_NAME from V3_CP_SERVICE_ACCOUNTS SA where SA.SERVICE_ACCOUNT_ID = APPS.CREATED_BY)
    ) as created_by
FROM V2_SUBSCRIPTIONS SUB JOIN V3_DATA_PLANES DP ON SUB.SUBSCRIPTION_ID = DP.SUBSCRIPTION_ID
    JOIN V3_CAPABILITY_INSTANCES CI ON DP.DP_ID = CI.DP_ID
    JOIN V3_APPS APPS ON CI.CAPABILITY_INSTANCE_ID = APPS.CAPABILITY_INSTANCE_ID
WITH DATA;

CREATE UNIQUE INDEX IF NOT EXISTS V3_VIEW_APPS_ON_SUBSCRIPTIONS_INDEX ON V3_VIEW_APPS_ON_SUBSCRIPTIONS (SUBSCRIPTION_ID,REGISTERED_REGION,DP_ID,CAPABILITY_INSTANCE_ID,APP_ID);

-- Step 3: Recreate triggers so they also fire on changes to the new columns.
-- The trigger function (queue-based since 24-up.sql) does not need to change.
-- V3_VIEW_APPS_ON_SUBSCRIPTIONS_RI_TRIGGER is deliberately NOT recreated here: it does not name any V3_APPS
-- column, and the column-scoped version created earlier in this file (which leaves out the heartbeat-written
-- MON_LAST_STATUS_UPDATED) must stay in effect.
DROP TRIGGER IF EXISTS V3_VIEW_APPS_ON_SUBSCRIPTIONS_APPS_TRIGGER ON V3_APPS;
CREATE TRIGGER V3_VIEW_APPS_ON_SUBSCRIPTIONS_APPS_TRIGGER AFTER
    INSERT OR DELETE OR UPDATE OF DP_ID, APP_ID, APP_NAME, APP_DESCRIPTION, APP_VERSION, CAPABILITY_INSTANCE_ID, CAPABILITY_ID, CAPABILITY_VERSION, STATE, DESIRED_REPLICAS, READY_REPLICAS, AVAILABLE_REPLICAS, UNAVAILABLE_REPLICAS, RESTARTS, REASON, TAGS, APP_LINKS, EULA, RESOURCE_INSTANCE_IDS, CREATED_TIME, MODIFIED_TIME, CREATED_BY, MODIFIED_BY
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


INSERT INTO V3_RESOURCES (RESOURCE_ID, NAME, DESCRIPTION, TYPE, RESOURCE_METADATA, RESOURCE_LEVEL, HOST_CLOUD_TYPE)
VALUES ('CONTAINERREGISTRY', 'Container Registry', 'Container image registry for a subscription or data plane', 'Container Registry',
        '{"default":false,"readOnly":false,"fields":[{"key":"url","name":"Registry URL","order":1,"regex":"","dataType":"string","required":true,"fieldType":"text","maxLength":"255"},{"key":"repository","name":"Repository","order":2,"regex":"","dataType":"string","required":true,"fieldType":"text","maxLength":"255"},{"key":"username","name":"Username","order":3,"regex":"","dataType":"string","required":false,"fieldType":"text","maxLength":"255"},{"key":"password","name":"Password","order":4,"regex":"","dataType":"string","required":false,"fieldType":"password","maxLength":"255"},{"key":"secret","name":"Image Pull Secret","order":5,"regex":"","dataType":"string","required":false,"fieldType":"text","maxLength":"255"},{"key":"authType","name":"Auth Type","order":6,"regex":"","dataType":"string","required":false,"fieldType":"text","maxLength":"32"}]}',
        'PLATFORM', '{k8s,control-tower}')
ON CONFLICT DO NOTHING;

CREATE OR REPLACE FUNCTION generate_ulid() RETURNS TEXT AS $$
DECLARE
    encoding CONSTANT TEXT := '0123456789ABCDEFGHJKMNPQRSTVWXYZ';
    timestamp_ms BIGINT;
    ts_part TEXT := '';
    rand_part TEXT;
    i INT;
BEGIN
    timestamp_ms := (EXTRACT(EPOCH FROM clock_timestamp()) * 1000)::BIGINT;
    FOR i IN 1..10 LOOP
        ts_part := substr(encoding, (timestamp_ms & 31)::INT + 1, 1) || ts_part;
        timestamp_ms := timestamp_ms >> 5;
    END LOOP;
    rand_part := upper(substr(replace(gen_random_uuid()::text, '-', ''), 1, 16));
    RETURN ts_part || rand_part;
END;
$$ LANGUAGE plpgsql;

CREATE OR REPLACE FUNCTION cr_build_ri_metadata(cred JSONB) RETURNS JSONB AS $$
    SELECT jsonb_build_object('fields', jsonb_build_array(
        jsonb_build_object('key','url','name','Registry URL','order',1,'dataType','string','required',true,'fieldType','text','maxLength','255','value',COALESCE(cred->>'url','')),
        jsonb_build_object('key','repository','name','Repository','order',2,'dataType','string','required',true,'fieldType','text','maxLength','255','value',COALESCE(cred->>'repository','')),
        jsonb_build_object('key','username','name','Username','order',3,'dataType','string','required',false,'fieldType','text','maxLength','255','value',COALESCE(cred->>'username','')),
        jsonb_build_object('key','password','name','Password','order',4,'dataType','string','required',false,'fieldType','password','maxLength','255','value',COALESCE(cred->>'password','')),
        jsonb_build_object('key','secret','name','Image Pull Secret','order',5,'dataType','string','required',false,'fieldType','text','maxLength','255','value',COALESCE(cred->>'secret','')),
        jsonb_build_object('key','authType','name','Auth Type','order',6,'dataType','string','required',false,'fieldType','text','maxLength','32','value',
            CASE
                WHEN COALESCE(cred->>'username','') <> '' THEN 'basicAuth'
                WHEN COALESCE(cred->>'secret','')   <> '' THEN 'secret'
                ELSE 'none'
            END)
    ));
$$ LANGUAGE sql IMMUTABLE;

BEGIN;

LOCK TABLE v2_subscriptions     IN SHARE ROW EXCLUSIVE MODE;
LOCK TABLE v3_data_planes       IN SHARE ROW EXCLUSIVE MODE;
LOCK TABLE v3_resource_instances IN SHARE ROW EXCLUSIVE MODE;

DO $$
DECLARE
    sub_record RECORD;
    ri_id TEXT;
    has_col BOOLEAN;
BEGIN
    SELECT EXISTS (
        SELECT 1 FROM information_schema.columns
        WHERE table_name = 'v2_subscriptions' AND column_name = 'container_registry_credential'
    ) INTO has_col;

    IF NOT has_col THEN
        RAISE NOTICE 'v2_subscriptions.container_registry_credential already dropped, skipping subscription backfill';
        RETURN;
    END IF;

    FOR sub_record IN
        SELECT subscription_id,
               (array_agg(container_registry_credential) FILTER (WHERE container_registry_credential IS NOT NULL))[1] AS cred
        FROM v2_subscriptions
        GROUP BY subscription_id
        HAVING count(container_registry_credential) FILTER (WHERE container_registry_credential IS NOT NULL) > 0
    LOOP
        SELECT resource_instance_id INTO ri_id
        FROM v3_resource_instances
        WHERE resource_id = 'CONTAINERREGISTRY' AND scope = 'SUBSCRIPTION' AND scope_id = sub_record.subscription_id
        LIMIT 1;

        IF ri_id IS NULL THEN
            ri_id := generate_ulid();
            INSERT INTO v3_resource_instances (
                resource_instance_id, resource_id, resource_instance_name,
                resource_instance_description, scope, scope_id, region,
                resource_instance_metadata, created_by, modified_by,
                created_time, modified_time, resource_level
            ) VALUES (
                ri_id, 'CONTAINERREGISTRY', 'subscription',
                'Container registry for subscription', 'SUBSCRIPTION', sub_record.subscription_id, NULL,
                cr_build_ri_metadata(sub_record.cred), 'migration-25', 'migration-25',
                EXTRACT(EPOCH FROM NOW())::BIGINT::TEXT, EXTRACT(EPOCH FROM NOW())::BIGINT::TEXT,
                'PLATFORM'
            );
        END IF;

        UPDATE v2_subscriptions
        SET resource_instance_ids = array_append(COALESCE(resource_instance_ids, '{}'), ri_id)
        WHERE subscription_id = sub_record.subscription_id
          AND NOT (ri_id = ANY(COALESCE(resource_instance_ids, '{}')));
    END LOOP;
END $$;

DO $$
DECLARE
    dp_record RECORD;
    sub_cred JSONB;
    sub_ri_id TEXT;
    dp_ri_id TEXT;
    has_col BOOLEAN;
BEGIN
    SELECT EXISTS (
        SELECT 1 FROM information_schema.columns
        WHERE table_name = 'v3_data_planes' AND column_name = 'container_registry_credential'
    ) INTO has_col;

    IF NOT has_col THEN
        RAISE NOTICE 'v3_data_planes.container_registry_credential already dropped, skipping data-plane backfill';
        RETURN;
    END IF;

    FOR dp_record IN
        SELECT dp_id, name, subscription_id, running_region,
               container_registry_credential AS cred
        FROM v3_data_planes
        WHERE container_registry_credential IS NOT NULL
    LOOP
        SELECT (array_agg(container_registry_credential) FILTER (WHERE container_registry_credential IS NOT NULL))[1]
        INTO sub_cred
        FROM v2_subscriptions
        WHERE subscription_id = dp_record.subscription_id;

        SELECT resource_instance_id INTO sub_ri_id
        FROM v3_resource_instances
        WHERE resource_id = 'CONTAINERREGISTRY' AND scope = 'SUBSCRIPTION' AND scope_id = dp_record.subscription_id
        LIMIT 1;

        IF sub_cred IS NOT NULL AND sub_ri_id IS NOT NULL
           AND cr_build_ri_metadata(dp_record.cred) = cr_build_ri_metadata(sub_cred) THEN
            UPDATE v3_data_planes
            SET resource_instance_ids = array_append(COALESCE(resource_instance_ids, '{}'), sub_ri_id)
            WHERE dp_id = dp_record.dp_id
              AND NOT (sub_ri_id = ANY(COALESCE(resource_instance_ids, '{}')));
        ELSE
            SELECT resource_instance_id INTO dp_ri_id
            FROM v3_resource_instances
            WHERE resource_id = 'CONTAINERREGISTRY' AND scope = 'DATAPLANE' AND scope_id = dp_record.dp_id
            LIMIT 1;

            IF dp_ri_id IS NULL THEN
                dp_ri_id := generate_ulid();
                INSERT INTO v3_resource_instances (
                    resource_instance_id, resource_id, resource_instance_name,
                    resource_instance_description, scope, scope_id, region,
                    resource_instance_metadata, created_by, modified_by,
                    created_time, modified_time, resource_level
                ) VALUES (
                    dp_ri_id, 'CONTAINERREGISTRY', 'dp-' || dp_record.name,
                    'Container registry for data plane', 'DATAPLANE', dp_record.dp_id, dp_record.running_region,
                    cr_build_ri_metadata(dp_record.cred), 'migration-25', 'migration-25',
                    EXTRACT(EPOCH FROM NOW())::BIGINT::TEXT, EXTRACT(EPOCH FROM NOW())::BIGINT::TEXT,
                    'PLATFORM'
                );
            END IF;

            UPDATE v3_data_planes
            SET resource_instance_ids = array_append(COALESCE(resource_instance_ids, '{}'), dp_ri_id)
            WHERE dp_id = dp_record.dp_id
              AND NOT (dp_ri_id = ANY(COALESCE(resource_instance_ids, '{}')));
        END IF;
    END LOOP;
END $$;

COMMIT;

DROP FUNCTION IF EXISTS cr_build_ri_metadata(JSONB);

UPDATE schema_version SET version = 26;
