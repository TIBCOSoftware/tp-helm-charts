#!/bin/bash
#
# Copyright (c) 2023-2026. Cloud Software Group, Inc.
# This file is subject to the license terms contained
# in the license file that is distributed with this file.

## Oracle counterpart of
## scripts/database/postgres/tibco-cp-base/pengine/scripts/metadata.bash (PCP-24415).
##
## To support multiple deployments of TSC in the same cluster, WHO and
## TENANT_SUFFIX are folded into DB_PREFIX, with '-' converted to '_' — the same
## rule as Postgres, and it matters more here because an Oracle identifier
## containing '-' has to be quoted everywhere it is used.

## The two identifiers the runner requires, spelled engine-neutrally:
##   DB_NAME  the service name this schema is reached by — the service alias
##            registered against the PDB, and the last segment of the connection
##            URL the application is given.
##   DB_USER  the account that owns every object this service creates. In Oracle
##            a schema IS a user, so the runner derives the schema from this one
##            value; do NOT add a separate schema variable.
## Host and port arrive from the environment as ORACLE_HOST / ORACLE_PORT.
##
## oracle-helper.bash unsets DB_NAME / DB_USER / CURRENT_VERSION before sourcing
## this file and aborts the whole Job if DB_NAME or DB_USER came back empty, so
## every value must be set HERE. Both are taken verbatim from the Postgres file
## above (:10-11). Each must match ^[A-Za-z][A-Za-z0-9_$#]{0,29}$ after DB_PREFIX
## is substituted; "pengineuser" is 11 characters - but that local figure does
## NOT set the controlPlaneInstanceId budget. The binding cap is the
## platform-wide one: nine characters, derived from the LONGEST suffix in the
## Control Plane corpus (tctadomainserveruser, 20 characters: 30 - 1 separator
## - 20 = 9) and enforced by the chart at render time, before this file is ever
## read. An id this service alone could carry is refused there.

DB_NAME="${DB_PREFIX}penginedb"
DB_USER="${DB_PREFIX}pengineuser"

## No extension to install. The Postgres side does not set
## CREATE_UUID_OSSP_EXTENSION for pengine either — it has no UUID column, and the
## only generated value in the schema is SCHEMA_VERSION.ID, an identity column
## here rather than a SERIAL.

## Oracle has no upgrade chain: ../sql/7-up.sql goes straight from nothing to
## schema version 7, rather than the 1..6 chain the Postgres side upgrades
## through. PREVIOUS_VERSION records only the baseline this one replaced.
## (Version 6 re-consolidated 5 so the "casbin_rule" index key fits Oracle 19c,
## PCP-22530; version 7 adds the Oracle-only ordered policy log, PCP-26753, and
## carries the data updates of the Postgres pengine 7-up.sql -- Postgres is at 7
## too, so both maps name the same number for the same release.) A database
## already stamped 6 cannot advance to 7; see the upgrade runbook in ../sql/README.md.
##
## CURRENT_VERSION must stay in lockstep with three other places, because the
## runner re-exports it from the version map AFTER sourcing this file, derives
## the baseline's filename from the resolved value, and then reads SCHEMA_VERSION
## back to confirm the baseline stamped that same number:
##   - the `pengine: 7` entries in ../../version-map.yaml (EVERY chart-version block),
##   - the name of the baseline itself, ../sql/7-up.sql, and
##   - the integer the MERGE at the end of that file stamps.
##
## Do NOT delete CURRENT_VERSION on the grounds that the map overrides it. That
## override applies only to the manageDbSchema path; `check-schema-version
## pengine` never consults the map and compares the database against the value
## set here.
##
## The next Oracle schema change ships as 8-up.sql, stamps 8, and sets
## PREVIOUS_VERSION=7 / CURRENT_VERSION=8 here. It REPLACES ../sql/7-up.sql — the
## runner applies exactly one baseline, named for the target version.

PREVIOUS_VERSION=6
CURRENT_VERSION=7
