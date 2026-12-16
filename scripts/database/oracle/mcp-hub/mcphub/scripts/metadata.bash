#!/bin/bash
#
# Copyright (c) 2023-2026. Cloud Software Group, Inc.
# This file is subject to the license terms contained
# in the license file that is distributed with this file.

## Oracle counterpart of
## scripts/database/postgres/mcp-hub/mcphub/scripts/metadata.bash.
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
## substituted. "mcphubuser" is 10 characters before the prefix - but that
## local figure is NOT the budget for DB_PREFIX. The binding cap is the
## platform-wide one: nine characters of controlPlaneInstanceId, derived from
## the LONGEST suffix in the Control Plane corpus (tctadomainserveruser, 20
## characters: 30 - 1 separator - 20 = 9) and enforced by the chart at render
## time, before this file is ever read.

DB_NAME="${DB_PREFIX}mcphubdb"
DB_USER="${DB_PREFIX}mcphubuser"

## PREVIOUS_VERSION equals CURRENT_VERSION because Oracle has no installed base: the
## consolidated baseline in ../sql goes straight from "nothing" to the version it
## stamps, so there is no earlier Oracle version to step up from.
##
## NO RUNNER CODE READS PREVIOUS_VERSION ON THE ORACLE PATH - every mention of it in
## oracle-helper.bash is a comment. That is deliberate, not an omission: the helper
## OVERRIDES the inherited upgradeDBSchema precisely so it does NOT walk
## PREVIOUS_VERSION+1 .. CURRENT_VERSION looking for one file per step. A consolidated
## baseline cannot satisfy that walk - ../sql holds the single 23-up.sql and the runner
## refuses a service that ships any other *-up.sql.
##
## Do NOT restate the invariant this comment used to claim. The check that exists is a
## DIFFERENT one: _oracle_create_schema_from_baseline compares the CURRENT_VERSION
## declared HERE against the version the map resolved for this chart version, and
## hard-fails when those disagree - because check-schema-version sources this file and
## never consults the map, so a schema created at the map's number would leave that
## readiness gate waiting forever. PREVIOUS_VERSION takes no part in that comparison,
## and the Oracle corpus proves nothing else checks it either: peer services declare it
## both ways and all run green (idm 10/10, tasdomainserver 3/3, but tscutd 0/25,
## pengine 5/6).
##
## It is still declared, so do not delete it as dead weight. The Postgres counterpart at
## ../../../../postgres/mcp-hub/mcphub/scripts/metadata.bash declares it, the two files
## are read side by side every time this schema moves, and the day Oracle grows a real
## incremental chain the walk needs a number to start from. Mirroring CURRENT_VERSION is
## the safer parked value than 0: should any inherited Postgres path ever read it, equality
## makes it conclude "already at the required version" rather than hunt for a 1-up.sql ..
## 23-up.sql chain that was never shipped on this side.
##
## 23 follows the Postgres chain, whose 21..23 are numbered provisionally on main. If they are
## renumbered, both values here move with ../sql/23-up.sql's name, its stamp and the map.
PREVIOUS_VERSION=23
CURRENT_VERSION=23
