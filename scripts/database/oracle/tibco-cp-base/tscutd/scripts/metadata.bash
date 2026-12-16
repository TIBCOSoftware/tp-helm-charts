#!/bin/bash
#
# Copyright (c) 2023-2026. Cloud Software Group, Inc.
# This file is subject to the license terms contained
# in the license file that is distributed with this file.

## Oracle counterpart of
## scripts/database/postgres/tibco-cp-base/tscutd/scripts/metadata.bash.
##
## To support multiple deployments of TSC in the same cluster, WHO and
## TENANT_SUFFIX are folded into DB_PREFIX, with every '-' converted to '_' - an
## Oracle identifier containing '-' has to be quoted everywhere it is used.
##
## The two identifiers the runner requires, spelled engine-neutrally:
##   DB_NAME  the service name this schema is reached by. Oracle has no
##            "database" in the PostgreSQL sense: this is the service alias
##            registered against the PDB, and it is the last segment of the
##            connection URL the application is given.
##   DB_USER  the account that owns every object this service creates. In Oracle
##            a schema IS a user, so the runner derives the schema from this one
##            value. Do NOT add a separate schema variable: the baseline is
##            applied while connected AS this user, so a schema that could differ
##            from it would be written in one place and read back from another.
## Host and port arrive from the environment as ORACLE_HOST / ORACLE_PORT.
##
## oracle-helper.bash unsets DB_NAME / DB_USER / CURRENT_VERSION before sourcing
## this file, so every value it needs must be set HERE - an inherited environment
## variable will not do. It aborts the whole schema-management Job if DB_NAME or
## DB_USER came back empty, and check-schema-version additionally requires
## CURRENT_VERSION.
##
## Each value must match ^[A-Za-z][A-Za-z0-9_$#]{0,29}$ AFTER DB_PREFIX is
## substituted. "tscutuser" is 9 characters before the prefix.

DB_NAME="${DB_PREFIX}tscutdb"
DB_USER="${DB_PREFIX}tscutuser"

## ONE up file: ../sql/<CURRENT_VERSION>-up.sql, the consolidated baseline that
## goes from "nothing" to the version it stamps. There are no step files, so
## PREVIOUS_VERSION is not read on Oracle and stays 0.
PREVIOUS_VERSION=0
CURRENT_VERSION=26

## The baseline is written to be RE-RUNNABLE. On a fresh install it creates the
## schema. A schema stamped below CURRENT_VERSION is refused by oracle-helper.bash
## unless RERUN_CURRENT_UPGRADE=true, which applies ../sql/<CURRENT_VERSION>-up.sql
## OVER it; at CURRENT_VERSION the same flag re-applies it, as on Postgres. Every
## CREATE TABLE / INDEX / SEQUENCE in it swallows "name already in use", constraint
## and column additions are guarded, views and triggers are CREATE OR REPLACE,
## seeds only insert what is missing, and the one SCHEMA_VERSION row (ID 1) is
## re-stamped last.
##
## The limit: a re-apply ADDS and REPLACES; it does not change an existing column,
## key or row unless the file carries an explicit, guarded in-place change for it
## (the CAPABILITY_ID VARCHAR2 -> CLOB IS JSON conversion block is the example).
## 25 -> 26 is a new table, its triggers, a seed row, replaced views and that one
## column conversion.
##
## 26 was then extended IN PLACE, because the Postgres 26-up.sql was: it recreates
## V3_VIEW_DATA_PLANE_CAPABILITY_INSTANCES with CONNECTIVITY_STATUS, and scopes the
## resource-instance validation and tag-detail triggers on V3_DATA_PLANES and
## V3_CAPABILITY_INSTANCES to every column but the monitoring timestamps. Postgres
## kept the number, so Oracle keeps it too - a 27 here would make the two maps
## disagree for the same release. Both are re-runnable shapes (CREATE OR REPLACE
## VIEW / TRIGGER), so a schema already at 26 picks them up with
## RERUN_CURRENT_UPGRADE=true - the same flag a Postgres database that ran the
## earlier 26-up.sql needs.
##
## 26 was extended in place a second time when Postgres appended two more changes
## to its 26-up.sql (one SQL migration per release): the CIndex CDC removal - the
## CIndex audit table and its triggers are no longer created, and guarded DROPs
## retire them from an existing schema - and alb in the INGRESS controller enum,
## seeded on a fresh install and added to an existing row by a guarded UPDATE. A
## schema already at 26 picks both up with RERUN_CURRENT_UPGRADE=true. No down
## script ships for 26: no Oracle release resolves 25, so there is nothing to walk
## back to.
##
## Shipping the next version (27):
##   1. rename ../sql/26-up.sql to 27-up.sql and fold the change into it, keeping
##      every new statement re-runnable (the corpus invariants check the shapes),
##      and add ../sql/27-down.sql, which takes 27 back to 26 and stamps 26 itself;
##   2. change the SCHEMA_VERSION stamp's literal to 27;
##   3. add every new or replaced view/trigger to the pre-stamp INVALID check,
##      and write any change to an existing column, key or row as an explicit,
##      guarded in-place block;
##   4. bump CURRENT_VERSION here and tscutd in ../../version-map.yaml together.
