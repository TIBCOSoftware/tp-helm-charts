#!/bin/bash
#
# Copyright (c) 2023-2026. Cloud Software Group, Inc.
# This file is subject to the license terms contained
# in the license file that is distributed with this file.

## Oracle counterpart of
## scripts/database/postgres/tibco-cp-base/defaultidp/scripts/metadata.bash (PCP-24230).
##
## To support multiple deployments of TSC in the same cluster, WHO and
## TENANT_SUFFIX are folded into DB_PREFIX. To avoid syntax errors for the '-'
## character, all '-' are converted to '_' for WHO / TENANT_SUFFIX values -
## the same rule as Postgres, and it matters just as much here because an
## Oracle identifier containing '-' has to be quoted everywhere it is used.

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
## Each value must also match ^[A-Za-z][A-Za-z0-9_$#]{0,29}$ AFTER DB_PREFIX is
## substituted. "defaultidpuser" is 14 characters before the prefix - but that
## local figure does NOT set the controlPlaneInstanceId budget. The binding cap
## is the platform-wide one: nine characters, derived from the LONGEST suffix in
## the Control Plane corpus (tctadomainserveruser, 20 characters: 30 - 1
## separator - 20 = 9) and enforced by the chart at render time, before this
## file is ever read. An id this service alone could carry is refused there.

DB_NAME="${DB_PREFIX}defaultidpdb"
DB_USER="${DB_PREFIX}defaultidpuser"

## No extension to install. The Postgres side does not set
## CREATE_UUID_OSSP_EXTENSION for this service either - defaultidp has no UUID
## column, and the only generated value in the schema is SCHEMA_VERSION.ID,
## which is an identity column here rather than a SERIAL.

## PREVIOUS_VERSION=0 because Oracle has no installed base: ../sql/2-up.sql is a
## consolidated CREATE that goes straight from "nothing" to schema version 2,
## rather than the 1..2 chain the Postgres side must still upgrade through.
## (The Postgres metadata.bash declares PREVIOUS_VERSION=2 because its chain is
## already fully applied on every live database.)
##
## CURRENT_VERSION must stay in lockstep with three other places, because the
## runner re-exports it from the version map AFTER sourcing this file, derives
## the baseline's filename from the resolved value, and then reads
## SCHEMA_VERSION back to confirm the baseline stamped that same number:
##   - the `defaultidp: 2` entries in ../../version-map.yaml,
##   - the name of the baseline itself, ../sql/2-up.sql, and
##   - the integer the MERGE at the end of that file stamps.
##
## Do NOT delete CURRENT_VERSION on the grounds that the map overrides it. That
## override applies only to the manageDbSchema path; `check-schema-version
## defaultidp` never consults the map and compares the database against the
## value set here, so it fails outright if this line is missing. For the same
## reason a greenfield install refuses to run when this value and the map
## disagree: the schema would be created at the map's version while the
## readiness gate waited on this one.
##
## The next Oracle schema change ships as 3-up.sql, stamps 3, and sets
## PREVIOUS_VERSION=2 / CURRENT_VERSION=3 here. While Oracle has no installed
## base it REPLACES ../sql/2-up.sql - the runner applies exactly one baseline,
## named for the target version.

PREVIOUS_VERSION=0
CURRENT_VERSION=2
