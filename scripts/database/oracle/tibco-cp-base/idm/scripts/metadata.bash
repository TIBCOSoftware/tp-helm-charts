#!/bin/bash
#
# Copyright (c) 2023-2026. Cloud Software Group, Inc.
# This file is subject to the license terms contained
# in the license file that is distributed with this file.

## Oracle counterpart of
## scripts/database/postgres/tibco-cp-base/idm/scripts/metadata.bash (PCP-23516).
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
## Host and port come from the environment (ORACLE_HOST / ORACLE_PORT), exactly
## as PGHOST / PGPORT do on the Postgres side.
##
## THESE NAMES ARE THE RUNNER'S CONTRACT, not a local choice. oracle-helper.bash
## unsets DB_NAME / DB_USER / CURRENT_VERSION, sources this file, and aborts the
## WHOLE schema Job if DB_NAME or DB_USER came back empty. It additionally
## refuses a file that still declares the retired ORACLE_SERVICE / ORACLE_USER /
## ORACLE_SCHEMA / DB_SCHEMA spellings, so a half-converted file fails loudly
## rather than silently installing nothing.

DB_NAME="${DB_PREFIX}tscidmdb"
DB_USER="${DB_PREFIX}tscidmuser"

## No extension to install. The Postgres side sets CREATE_UUID_OSSP_EXTENSION=true
## so UUID_GENERATE_V4() exists; Oracle generates ids with the built-in
## SYS_GUID(), reformatted to the canonical dashed form by a column default.
## See porting contract note 2 in ../sql/1-up.sql.

## PREVIOUS_VERSION mirrors CURRENT_VERSION, as it does in tscutd and tscorch.
## The Oracle runner never reads it: oracle-helper.bash OVERRIDES the inherited
## upgradeDBSchema precisely so it does not walk PREVIOUS_VERSION+1 ..
## CURRENT_VERSION looking for one file per step, which a consolidated baseline
## cannot satisfy - it applies the single baseline and refuses a service that
## ships any other *-up.sql. Equality is still the safe value rather than 0:
## any inherited Postgres path that did read it would conclude "already at the
## required version" instead of hunting for a 2-up.sql .. 10-up.sql chain that
## does not exist.
##
## CURRENT_VERSION is 11 and the only file on disk is 11-up.sql. Each Oracle
## baseline is named for the version it stamps, so the runner derives the
## filename from the resolved version and refuses anything else on disk.
##
## ../../version-map.yaml carries `idm: 11` for 1.23.0, and its value OVERRIDES
## CURRENT_VERSION at run time - the runner sources this file and then re-exports
## CURRENT_VERSION from the resolved map entry. The two must be kept in lockstep.
## The next Oracle schema change ships as 12-up.sql, stamps 12, sets
## PREVIOUS_VERSION=11 / CURRENT_VERSION=12 here, and adds the matching map entry.

PREVIOUS_VERSION=10
CURRENT_VERSION=11
