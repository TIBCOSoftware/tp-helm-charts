#!/bin/bash
#
# Copyright (c) 2023-2026. Cloud Software Group, Inc.
# This file is subject to the license terms contained
# in the license file that is distributed with this file.

## Oracle counterpart of
## scripts/database/postgres/tibco-cp-base/tscorch/scripts/metadata.bash.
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
## substituted. "tscorchuser" is 11 characters before the prefix.

DB_NAME="${DB_PREFIX}tscorchdb"
DB_USER="${DB_PREFIX}tscorchuser"

## PREVIOUS_VERSION=0 because Oracle has no installed base: the consolidated
## baseline in ../sql goes straight from "nothing" to the version it stamps.
PREVIOUS_VERSION=0
CURRENT_VERSION=1
