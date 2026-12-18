#!/bin/bash
#
# Copyright (c) 2026. Cloud Software Group, Inc.
# This file is subject to the license terms contained
# in the license file that is distributed with this file.

################################################################################
# Database Management Entrypoint
#
# The single entry point for a schema operation, used from both directions: by
# an operator running the manual flow (global.tibco.manageDbSchema=false), who
# then does not have to know which engine helper their installation needs, and
# by the tibco-cp-base chart templates, which invoke it by its full path. It
# selects a helper from DB_TYPE and hands the invocation over to it unchanged.
# It holds no database logic of its own.
#
#   DB_TYPE unset, empty, or "postgres"  ->  postgres-helper.bash   (default)
#   DB_TYPE "oracle"                     ->  oracle-helper.bash
#   any other value                      ->  named error, exit 1
#
# Usage:
#   ./db-helper.bash <command> [args...]
#
#   DB_TYPE=oracle ./db-helper.bash upgradeDbSchema 1.20.0
#   ./db-helper.bash check-schema-version idm
#
# For detailed documentation, see README.md
#
# WHY THIS DOES NOT VALIDATE THE ENGINE ENVIRONMENT
#   Both helpers already preflight their own requirements and fail loud with a
#   named message — postgres-helper.bash wants psql, oracle-helper.bash wants
#   sqlplus, both want DB_PREFIX and (unless NO_KUBECTL_ACCESS=true)
#   POD_NAMESPACE plus kubectl. Repeating any of that here would create a second
#   source of truth for a requirement that only the helper actually knows, and
#   the two would drift. This script routes, and reports clearly when it cannot.
#
# WHY THE VERBS ARE NOT LISTED HERE
#   The two surfaces are genuinely different: Oracle refuses rollback and has no
#   no-argument `upgrade`. A combined verb list printed by this script would
#   advertise commands that the selected helper rejects. So an invocation with
#   no command, or an unrecognised one, is passed through and answered by the
#   selected helper's own usage text, which is correct for that engine.
#
# DB_TYPE HERE IS NOT MCP HUB'S DB_TYPE
#   charts/tibco-cp-mcp-hub/charts/mcp-hub-webserver/templates/deployment.yaml
#   also sets an environment variable named DB_TYPE, from
#   global.tibco.mcpHub.db.type, and its values are postgres|oracle|sqlite. That one
#   selects the MCP Hub application's own backing store; this one selects which
#   schema helper an operator — or a tibco-cp-base Job — runs. Same word,
#   unrelated scopes — do not "align" either one to the other.
#
# WHERE THE CHART TEMPLATES STAND
#   tibco-cp-base routes through this script. Its schema-management Job, its
#   jobs-cleanup delete Job and seven of its check-schema-version init containers
#   invoke /opt/tibco/tsc/scripts/db-helper.bash and project DB_TYPE from the
#   Control Plane database ConfigMap, so the helper that runs here and the engine
#   the applications were configured with cannot disagree. Selecting at run time
#   gives up none of the safety of naming a helper in the template: tp-cp-core
#   carries an unconditional engine allow-list that every tibco-cp-base render
#   evaluates, so an unrecognised value still fails at Helm render time and never
#   reaches a Job.
#
#   Routing does not carry an engine's environment with it — this script
#   normalises nothing. Each caller supplies the names its helper actually reads
#   (ORACLE_HOST / ORACLE_PORT / ORACLE_PASSWORD, or PGHOST / PGPORT /
#   PGPASSWORD), one set and never both.
#
#   tibco-cp-mcp-hub routes through this script too, from every one of its call
#   sites: the mcp-hub-webserver pre-install schema Job (manageDbSchema), its
#   jobs-cleanup delete Job, and the check-schema-version init container on the Hub
#   Deployment — the same three shapes tibco-cp-base uses. They read DB_TYPE
#   from the SAME Control Plane database ConfigMap key the tibco-cp-base Jobs read,
#   so the Hub's schema cannot be created by one engine's helper while the rest of
#   the Control Plane runs on another. Note that the chart chooses the Job's
#   environment block and scripts location at TEMPLATE time from its own
#   global.tibco.mcpHub.db.type, which is a different knob from the one projected
#   here — the chart carries a render-time guard that refuses the combination where
#   the two name different engines, because neither helper's error message would
#   name either knob.
#
#   PostgreSQL-only callers still name postgres-helper.bash by its full path:
#   tibco-cp-hawk, tibco-cp-ai-agent, and the tscscheduler init container in
#   tibco-cp-base. Both engine helpers stay directly callable and keep their paths.
################################################################################

# The sibling helpers are resolved from this script's own location, never from
# the caller's working directory, so it behaves the same run from a checkout of
# this repository and run as /opt/tibco/tsc/scripts/db-helper.bash in the image.
# Symlinks to this script are not followed: a link resolves against the link's
# own directory, and if the helpers are not beside it the check below says so.
SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)"

# Default to postgres for backward compatibility: every installation that
# predates Oracle support has no DB_TYPE set and must keep working untouched.
# `:-` and not `-`, so an exported-but-empty DB_TYPE is the default too rather
# than an unknown engine.
DB_TYPE="${DB_TYPE:-postgres}"

case "${DB_TYPE}" in
    postgres)
        targetHelper="${SCRIPT_DIR}/postgres-helper.bash"
        ;;
    oracle)
        targetHelper="${SCRIPT_DIR}/oracle-helper.bash"
        ;;
    *)
        echo "******* ERROR: unsupported DB_TYPE \"${DB_TYPE}\"" >&2
        echo "DB_TYPE must be one of: postgres, oracle" >&2
        echo "Leave DB_TYPE unset to use postgres." >&2
        exit 1
        ;;
esac

if [ ! -f "${targetHelper}" ]; then
    echo "******* ERROR: ${DB_TYPE} helper not found: ${targetHelper}" >&2
    echo "Run this script from the directory that holds the engine helpers, or reinstall the scripts bundle." >&2
    exit 1
fi

# A helper shipped without the execute bit is a real failure mode, not a
# hypothetical one (PCP-20622): a scripts-bundle build once delivered
# postgres-helper.bash non-executable and every schema Job failed with an
# unhelpful message. Say what is wrong and how to fix it, before exec fails with
# "Permission denied".
if [ ! -x "${targetHelper}" ]; then
    echo "******* ERROR: ${DB_TYPE} helper is not executable: ${targetHelper}" >&2
    echo "Restore the execute bit: chmod +x ${targetHelper}" >&2
    exit 1
fi

# Diagnostics go to stderr so that the helper's stdout is byte-for-byte what a
# direct invocation produces. check-schema-version runs in init containers and
# its output is read by people and tooling debugging a failed start.
echo "Database engine: ${DB_TYPE}" >&2
echo "Delegating to: ${targetHelper}" >&2

# exec, and "$@" quoted: the process is replaced, so the helper's exit status is
# this script's exit status with nothing in between to lose it, and every
# argument reaches it verbatim — unquoted or $*, an argument containing a space
# would arrive as two.
exec "${targetHelper}" "$@"
