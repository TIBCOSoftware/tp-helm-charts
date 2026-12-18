#!/bin/bash
#
# Copyright (c) 2026. Cloud Software Group, Inc.
# This file is subject to the license terms contained
# in the license file that is distributed with this file.

################################################################################
# Oracle Database Schema Management Script
#
# The Oracle counterpart of postgres-helper.bash. It manages the Oracle schemas
# for TIBCO Platform deployments: schema-user creation, greenfield schema
# creation, the schema-version gate used by init containers, and teardown.
#
# Usage:
#   ./oracle-helper.bash manageDbSchema <target_chart_version>
#   ./oracle-helper.bash upgradeDbSchema <target_chart_version>
#   ./oracle-helper.bash rollbackDbSchema <target_chart_version>   (walks a schema back down)
#   ./oracle-helper.bash delete
#   ./oracle-helper.bash check-schema-version <service>
#
# HOW THIS RELATES TO postgres-helper.bash
#   This script SOURCES postgres-helper.bash and overrides the parts that speak
#   SQL. It does that rather than copying, because the version-map machinery
#   (has_version_map, resolve_target_schema_version, validate_target_chart_version
#   and the pure-bash YAML readers underneath them) is engine-independent and
#   must not be allowed to drift between the two runners. Sourcing is safe: the
#   Postgres dispatch is guarded by `[[ "${BASH_SOURCE[0]}" == "${0}" ]]`, and
#   its only top-level side effects are two exports of client settings.
#
#   Everything inherited that speaks psql is either overridden below or
#   unreachable from the Oracle entry points, and a fail-loud psql() shadow
#   (see "THE PSQL GUARD") turns any remaining call site into an immediate,
#   named, greppable abort instead of a silent wrong answer.
#
# WHAT IS DELIBERATELY NOT INHERITED
#   * The N-up/N-down replay chain. The Oracle tree ships ONE SQL file per
#     service: a CONSOLIDATED baseline named for the version it stamps (tscutd
#     ships 26-up.sql and stamps SCHEMA_VERSION = 26, idm ships 10-up.sql and
#     stamps 10). Walking PREVIOUS+1..CURRENT would look for 1-up.sql ...
#     25-up.sql and fail on the first of them. An EXISTING schema behind the
#     target is refused, unless RERUN_CURRENT_UPGRADE=true asks for that same
#     file to be applied over it; a baseline written to be re-runnable (tscutd's
#     is) then adds what is missing, replaces views and triggers and re-stamps
#     the one SCHEMA_VERSION row, and one that is not stops at its first CREATE
#     with ORA-00955. See upgradeDBSchema.
#   * The PostgreSQL rollback functions (downgradeDBSchema, rollbackDBSchema). Oracle
#     DOES walk a schema down, but through its own code (see "Rollback" below), and
#     these two inherited names refuse. The Postgres walk warns about a missing
#     N-down.sql and still reports "Successfully rolled back"; inheriting that
#     would turn "cannot roll back" into a green Job.
#   * "Skip when the SQL is missing". A service directory that ships no
#     sql/<CURRENT_VERSION>-up.sql fails loud here. On Postgres that prints
#     "skipping table creation" and returns 0, which on Oracle would report a
#     green Job over an empty schema.
#   * The inherited EFS down-sql cache (persist_down_sql_to_efs /
#     persist_all_down_sql_to_efs). It builds its paths from PSQL_SCRIPTS_LOCATION,
#     which the Oracle arm must not set, so reusing it would find nothing and return
#     0. Oracle redefines both against ORACLE_SCRIPTS_LOCATION: that is how an OLDER
#     image finds a NEWER release's down script on a rollback. Every managed run adds
#     the down scripts EFS does not hold yet before it touches each service's schema,
#     never replacing an existing copy, so one reaches EFS even from a run that
#     stamped the new version and then failed; a differing copy is reported then and
#     replaced only after a successful run, as before. (PostgreSQL stores each step's down script as that
#     step succeeds, and all of them again after a successful run.)
#
# ENVIRONMENT
#   DB_PREFIX                 controlPlaneInstanceId + "_" (mandatory)
#   ORACLE_HOST / ORACLE_PORT the listener to connect to (mandatory)
#   ORACLE_SCRIPTS_LOCATION   the oracle/<chart-group> tree: version-map.yaml
#                             plus one directory per service
#   MASTER_ORACLE_USER /      the administrative account, or the same values in
#   MASTER_ORACLE_PASSWORD    ${VOLUME_LOCATION}/secret-volume/USERNAME|PASSWORD
#   MASTER_ORACLE_SERVICE     service name for administrative connections
#                             (defaults to the service's own DB_NAME)
#   ORACLE_PASSWORD           the service user's own password. Used by
#                             check-schema-version, and by the schema paths when this run
#                             did not itself create the user and the credential secret
#                             cannot be read back - see _oracle_resolve_service_password.
#                             This INPUT keeps its engine-named spelling, as ORACLE_HOST and
#                             ORACLE_PORT do. It is NOT the key of the secret this runner
#                             WRITES: that one is engine-neutral, DB_PASSWORD, because it is
#                             a consumer contract rather than an input to this script
#   ORACLE_SERVICE_ALIAS_MODE manage (default) | verify | off - how the per-service Oracle
#                             service aliases the applications connect through are treated.
#                             See _oracle_ensure_service_alias
#   DB_SSL_MODE               disable (default when unset or empty) | verify-full. disable is
#                             plain TCP; verify-full is walletless TCPS with
#                             ssl_server_dn_match=on, trusting the CA PEM the chart mounts over
#                             /etc/ssl/certs/ca-certificates.crt, and ORACLE_PORT must then be
#                             the TCPS listener. Anything else is refused before connecting.
#                             See _oracle_validate_tls_config
#   NO_KUBECTL_ACCESS, KUBECTL_COMMANDS_FILE, POD_NAMESPACE, SKIP_SERVICES,
#   DELETE_DB_ON_UNINSTALL    - same meaning as on the Postgres side
#   DELETE_DB_ACL             same INPUT as on the Postgres side, but this engine draws a
#                             wider circle around it: here it gates the credential secret
#                             as well as the database objects, so DELETE_DB_ACL=false
#                             leaves <service>-oracle-credential in place along with the
#                             account it unlocks. postgres-helper.bash deletes
#                             <service>-postgres-credential from OUTSIDE its own gate, so
#                             on that engine the same value keeps the role and destroys
#                             the only copy of its password. See deleteOracleSchemaUser
#
# For the schema contract itself, see oracle/<chart-group>/<service>/sql/README.md
################################################################################

# NOTE: `set -e` is intentionally NOT enabled, for the same reason it is not
# enabled in postgres-helper.bash: the error-handling model is `fn; rc=$?`, and
# probes legitimately return non-zero to mean "not found".

# Locate and load the Postgres helper. Only the engine-independent parts are used
# (see the header); everything that speaks SQL is overridden below.
_ORACLE_HELPER_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
_POSTGRES_HELPER="${_ORACLE_HELPER_DIR}/postgres-helper.bash"
if [ ! -f "${_POSTGRES_HELPER}" ]; then
  echo "******* ERROR: postgres-helper.bash not found at ${_POSTGRES_HELPER}" >&2
  echo "******* oracle-helper.bash reuses its version-map machinery and cannot run without it" >&2
  if [[ "${BASH_SOURCE[0]}" != "${0}" ]]; then
    return 1
  fi
  exit 1
fi
# shellcheck source=scripts/database/postgres-helper.bash
# shellcheck disable=SC1091
source "${_POSTGRES_HELPER}"

################################################################################
# THE PSQL GUARD
################################################################################

# Shadow psql() so that a PostgreSQL client call made from ANY inherited helper
# aborts here instead of reaching a server.
#
# This matters because psql IS installed in the runtime image. Without the
# shadow, an inherited probe pointed at an Oracle listener does not fail loudly:
# every one of those probes is written `$(psql ... 2>/dev/null)`, so the
# connection error is swallowed, the probe comes back empty, and the caller
# takes its "SCHEMA_VERSION table missing" branch with a current version of 0.
# That is a silently wrong branch, not a crash.
#
# Shadowing intercepts every inherited call site, including ones a future
# postgres-helper.bash change introduces - which is what makes the
# zero-diff-to-postgres-helper design safe, and is strictly stronger than an
# enumerated override list.
#
# `exit` rather than `return`, so a direct call kills the run. Be clear about the
# limit of that: most inherited call sites are `$(psql ... 2>/dev/null)` or
# `psql ... | grep`, and both run in a subshell, so there the exit kills only the
# subshell and the caller carries on with an empty result - loudly, because the
# message still reaches the Job log, but not fatally. That is precisely why the
# orchestration functions carrying inline psql are ALSO overridden explicitly
# below. The guard is a backstop, not a substitute.
psql() {
  echo "******* ERROR: ORACLE_HELPER_PSQL_GUARD: the Oracle runner invoked psql: psql $*" >&2
  echo "******* A PostgreSQL client call reached the Oracle path. This is a bug in" >&2
  echo "******* oracle-helper.bash: the function that made the call has to be overridden." >&2
  exit 70
}

################################################################################
# Environment and credentials
################################################################################

# Setup and validate the Oracle environment variables.
setupOracleEnvironment() {
    echo "...Setting up Oracle environment"

    if [ -z "${ORACLE_HOST}" ] || [ -z "${ORACLE_PORT}" ]; then
        echo "******* ERROR: ORACLE_HOST and ORACLE_PORT are required"
        return 1
    fi

    # Before anything connects: a TLS setting this runner cannot honour is a configuration
    # error, and every statement below would fail on it the same way.
    _oracle_validate_tls_config || return 1

    if [ -z "${VOLUME_LOCATION}" ]; then
        VOLUME_LOCATION="$(pwd)"
        export VOLUME_LOCATION
        echo "...Using default VOLUME_LOCATION: ${VOLUME_LOCATION}"
    fi

    if [ -z "${ORACLE_SCRIPTS_LOCATION}" ]; then
        export ORACLE_SCRIPTS_LOCATION="${VOLUME_LOCATION}/oracle/tibco-cp-base"
    fi

    if [ ! -d "${ORACLE_SCRIPTS_LOCATION}" ]; then
        echo "******* ERROR: Scripts directory '${ORACLE_SCRIPTS_LOCATION}' does not exist"
        return 1
    fi

    # The directory existing is not the same as it being the Oracle corpus. A volume mounted
    # one level up, or an image layer that carried the service trees but not the map, leaves
    # a perfectly plausible directory with no version-map.yaml in it - and the two ways out
    # of here both fail badly:
    #
    #   * the schema paths continue into the INHERITED version-map machinery, which is
    #     written for Postgres. It answers "set VERSION_MAP_FILE or PSQL_SCRIPTS_LOCATION"
    #     (postgres-helper.bash:144) - advice an Oracle operator must not take, because
    #     PSQL_SCRIPTS_LOCATION points at the PostgreSQL tree, whose schema numbers belong
    #     to a different engine. What reaches the log ahead of it is a bare
    #     "version-map.yaml not found" naming neither the engine nor the path it read.
    #   * teardown never consults the map at all, so it simply proceeds - and there a
    #     mis-mount is not a wrong version number but a wrong LIST OF SCHEMAS TO DROP.
    #     Measured against the runner before this gate existed: `delete` over a map-less
    #     tree connected, issued DROP USER ... CASCADE and reported "Deleted all Oracle
    #     schemas and users" with status 0.
    #
    # Asked through resolve_version_map_file so that this gate and the resolution rules -
    # which honour VERSION_MAP_FILE ahead of the tree - cannot drift apart.
    local _version_map
    _version_map="$(resolve_version_map_file)" || _version_map=""
    if [ -z "${_version_map}" ] || [ ! -f "${_version_map}" ]; then
        echo "******* ERROR: Oracle version-map not found: expected '${ORACLE_SCRIPTS_LOCATION}/version-map.yaml'"
        if [ -n "${VERSION_MAP_FILE}" ]; then
            echo "******* VERSION_MAP_FILE is set to '${VERSION_MAP_FILE}' and no readable file is there"
        fi
        echo "******* ORACLE_SCRIPTS_LOCATION must name the oracle/<chart-group> tree that ships"
        echo "******* version-map.yaml, e.g. /opt/tibco/tsc/scripts/oracle/tibco-cp-base - not its"
        echo "******* parent, and not the PostgreSQL tree: those schema versions are for a"
        echo "******* different engine, which is why PSQL_SCRIPTS_LOCATION is not honoured here."
        return 1
    fi

    echo "...Oracle environment setup completed"
    echo "...Volume location: ${VOLUME_LOCATION}"
    echo "...Scripts location: ${ORACLE_SCRIPTS_LOCATION}"
    echo "...Version map: ${_version_map}"

    return 0
}

# Export the administrative credentials from the mounted secret or the environment.
# Deliberately NOT export-master-credentials: that one sets MASTER_PGUSER/PGPASSWORD.
export-master-oracle-credentials() {
    if [ -f "${VOLUME_LOCATION}/secret-volume/USERNAME" ]; then
        MASTER_ORACLE_USER="$(cat "${VOLUME_LOCATION}/secret-volume/USERNAME")"
        export MASTER_ORACLE_USER
    elif [ -z "${MASTER_ORACLE_USER}" ]; then
        echo "******* ERROR: MASTER_ORACLE_USER is not set and no username file found"
        return 1
    else
        echo "...Using master user from environment: ${MASTER_ORACLE_USER}"
    fi

    if [ -f "${VOLUME_LOCATION}/secret-volume/PASSWORD" ]; then
        MASTER_ORACLE_PASSWORD="$(cat "${VOLUME_LOCATION}/secret-volume/PASSWORD")"
        export MASTER_ORACLE_PASSWORD
    elif [ -z "${MASTER_ORACLE_PASSWORD}" ]; then
        echo "******* ERROR: MASTER_ORACLE_PASSWORD is not set and no password file found"
        return 1
    else
        echo "...Using master password from environment: [REDACTED]"
    fi

    return 0
}

# Generate a password for a schema user.
#
# The 30-character ceiling is kept because it is the CONSERVATIVE one: every Oracle target
# this Control Plane ships against accepts a 30-character password and nothing here needs a
# longer one. WHAT ENFORCES IT IS NOT SETTLED IN THIS TREE. The note at the end of this
# function reads it as a server-side property of the account's password verifier, which
# makes the applicable ceiling depend on the verifier the target is configured for; the
# attribution to the client driver that used to stand on this line could not be
# substantiated, and the two statements could not both be true. Read 30 as a value that is
# safe under either reading rather than as a measured limit, and measure before moving it.
#
# Keeping it alphanumeric avoids having to quote the value in every connect string, JDBC
# URL and Kubernetes secret it is copied into, and avoids '&', which SQL*Plus would treat
# as a substitution prefix.
get-random-oracle-password() {
    local _random _digit
    _random="$(openssl rand -base64 48 | tr -dc 'A-Za-z0-9' | cut -c1-26)"
    if [ ${#_random} -lt 26 ]; then
        echo "******* ERROR: Failed to generate a schema-user password" >&2
        return 1
    fi

    # ora12c_verify_function - what a hardened Oracle profile usually has
    # PASSWORD_VERIFY_FUNCTION set to - requires at least one letter AND at least one digit.
    # The alphanumeric filter above admits both but guarantees neither: roughly one
    # generated password in a hundred holds no digit at all, and CREATE USER then fails
    # with ORA-28003 on an otherwise healthy install, at random, once in a hundred services.
    # The leading "Tp" already guarantees the letters, so only the digit needs forcing.
    if [[ "${_random}" != *[0-9]* ]]; then
        _digit=$(( RANDOM % 10 ))
        _random="${_random:0:25}${_digit}"
    fi

    # Leading letter: an Oracle password starting with a digit has to be quoted.
    # 28 characters, starting with a letter, under the 30-character ceiling the comment on
    # this function explains. A password ceiling is a property of the account's password
    # verifier rather than of the client, and which verifier a given target runs is not
    # pinned anywhere in this tree, so 30 is kept as the value that is safe under all of
    # them. Do not raise it without testing against every Oracle version this Control Plane
    # certifies - 19c is not testable here yet.
    echo "Tp${_random}"
}

# OVERRIDE of postgres-helper.bash:121. The inherited implementation resolves the map
# against PSQL_SCRIPTS_LOCATION, which on an Oracle install points at the Postgres tree
# (the container ships both) and maps every service to the Postgres schema version.
# Everything built on top of it - has_version_map, resolve_target_schema_version,
# validate_target_chart_version - follows this one function, so redirecting it here is
# what puts the whole inherited version-map machinery on the Oracle map.
resolve_version_map_file() {
  if [ -n "${VERSION_MAP_FILE}" ]; then
    echo "${VERSION_MAP_FILE}"
    return 0
  fi
  if [ -n "${ORACLE_SCRIPTS_LOCATION}" ] && [ -f "${ORACLE_SCRIPTS_LOCATION}/version-map.yaml" ]; then
    echo "${ORACLE_SCRIPTS_LOCATION}/version-map.yaml"
    return 0
  fi
  return 1
}

################################################################################
# SQL*Plus engine primitives
#
# Every statement this script runs goes through _oracle_exec. There is exactly one
# place that builds a wrapper, one place that logs on, and one place that decides
# what an error means.
################################################################################

# Refuse a value that could close the string or the statement it is spliced into, or start
# a SQL*Plus command on a line of its own.
#
# Everything this script sends is a temp file SQL*Plus executes as the administrative
# account, and SQL*Plus has a HOST command. A value carrying a quote, a semicolon or a
# newline is therefore not a syntax error waiting to happen - it is arbitrary SQL, and by
# way of HOST arbitrary shell, in a pod that holds the Control Plane service account and
# the master database credentials. Two of the splices are inside a single-quoted string
# (UPPER('...') in the probes), which a single quote alone breaks out of.
#
# These values come from the chart's own configuration and not from an end user, so this is
# defence in depth rather than a live exploit. It is here because the file already
# half-implemented it for the password, and because it is published to a public mirror.
#   $1 the name to use in the message   $2 the value
_oracle_reject_sql_metacharacters() {
    local _name="$1" _value="$2"

    case "${_value}" in
        *'"'*|*"'"*|*';'*|*$'\n'*|*$'\r'*)
            echo "******* ERROR: ${_name} contains a quote, a semicolon or a line break: '${_value}'" >&2
            echo "******* SQL*Plus runs the generated script as the administrative account and has a HOST" >&2
            echo "******* command, so a value that can end a string or a statement can run anything." >&2
            echo "******* Refusing rather than connecting with it." >&2
            return 1
            ;;
    esac

    return 0
}

# Require a value to be an Oracle identifier this runner can splice in unquoted.
#
# The CHARACTER SET is Oracle's own unquoted-identifier rule: a letter, then letter, digit,
# underscore, dollar or hash. Nothing it admits can end a string, end a statement or begin
# a new line.
#
# The LENGTH, 30, is this runner's own deliberate cap and NOT a limit the database still
# enforces - Oracle raised identifiers to 128 bytes in 12.2. It is kept because it is the
# floor that is safe on every target this Control Plane ships against, including an
# instance running with COMPATIBLE below 12.2, and because nothing in the corpus comes
# close to needing more.
#
# WHAT AN OPERATOR ACTUALLY HITS IS NOT 30, IT IS NINE. Every identifier here is
# <instanceId>_<suffix>, the longest suffix in the Oracle corpus is tctadomainserveruser at
# 20 characters, and 30 - 1 separator - 20 leaves nine characters for the instance id. Both
# charts hard-code that nine and refuse a longer instance id at render time, long before
# this regex is reached, so raising the bound here ALONE changes nothing an operator can
# observe. Raising it is a coordinated change across this regex, the cap in both chart
# guards, and the per-service figures in the corpus metadata.bash headers.
#
# Matched with bash's [[ =~ ]] and NOT with `grep -qE '^...$'`: grep anchors per LINE, so
# a value of $'tscutuser\nHOST id' passes a grep anchor on the strength of its first line.
# The bash operator matches the whole string.
#   $1 the name to use in the message   $2 the value
_oracle_validate_identifier() {
    local _name="$1" _value="$2"

    if [ -z "${_value}" ]; then
        echo "******* ERROR: ${_name} is not set" >&2
        echo "******* Refusing to build a SQL*Plus script around an identifier that is empty." >&2
        return 1
    fi

    # The pattern MUST live in a variable and MUST be referenced unquoted. Written inline, bash
    # parameter-expands the `$#` inside the bracket class before the regex is compiled, so the
    # class silently becomes [A-Za-z0-9_<argcount>]: a name containing `$` or `#` is rejected and
    # one containing the digit of the argument count is accepted. Both wrong, and neither
    # reachable from a chart-generated name, which is why it survived. Quoting the right-hand
    # side would be the other classic error -- that turns the regex into a literal string.
    local _oracle_identifier_re='^[A-Za-z][A-Za-z0-9_$#]{0,29}$'
    if [[ ! "${_value}" =~ $_oracle_identifier_re ]]; then
        echo "******* ERROR: ${_name} is not a usable Oracle identifier: '${_value}'" >&2
        echo "******* It has to be a letter followed by up to 29 more of letter, digit, underscore," >&2
        echo "******* dollar or hash. This value is spliced unquoted into a script SQL*Plus runs as" >&2
        echo "******* the administrative account, so refusing is the only safe answer." >&2
        return 1
    fi

    return 0
}

# The two identifiers a service's metadata.bash declares, checked as a set so that one run
# reports every bad value rather than the first. Called at each of the three places a
# metadata.bash is sourced, before anything built from it reaches the client.
#
# There is no third check for the schema: in Oracle a schema IS a user, so the schema is
# DB_USER (see _oracle_schema_name) and the DB_USER check below is therefore the schema's
# check as well. Adding one would validate the same value twice.
#   $1 the service label to use in the messages
_oracle_validate_service_identifiers() {
    local _label="$1" _rc=0

    _oracle_validate_identifier "DB_NAME for '${_label}'" "${DB_NAME}" || _rc=1
    _oracle_validate_identifier "DB_USER for '${_label}'" "${DB_USER}" || _rc=1

    return ${_rc}
}

# The TLS mode this run connects with. Unset and empty both mean disable, which is what the
# chart projects when global.external.db_ssl_mode is left alone.
_oracle_tls_mode() {
    printf '%s' "${DB_SSL_MODE:-disable}"
}

# Can this runner honour the TLS settings it was given?
#
# The same two-value contract the chart enforces at render time, checked again here because a
# manual invocation never went through a render. Only disable and verify-full exist on this
# arm: SQL*Plus without a wallet can either speak plain TCP or speak TCPS and verify the
# server against the system CA bundle, and nothing in between. require, verify-ca, allow and
# prefer are PostgreSQL modes with no walletless SQL*Plus equivalent, and the match is
# case-sensitive on purpose so a value that only looks right is refused rather than guessed.
#
# For verify-full the host and port are also held to a strict shape. They are spliced into an
# EZConnect URL, where '?', '&' and '/' start parameters and paths of their own - a host of
# 'db?ssl_server_dn_match=off' would otherwise switch off the very check this mode exists for.
# A bare IPv6 literal is refused by the same rule; it would also never match a certificate SAN.
#
# The CA is read from _ORACLE_CA_BUNDLE, an internal override for the tests; in a pod it is
# the system bundle the chart mounts the CA PEM over by subPath. Checked as a non-empty
# regular file because a subPath whose Secret key is missing does not leave a missing path:
# it leaves a directory, which is readable.
_oracle_validate_tls_config() {
    local _mode _ca="${_ORACLE_CA_BUNDLE:-/etc/ssl/certs/ca-certificates.crt}"
    _mode="$(_oracle_tls_mode)"

    case "${_mode}" in
        disable)
            return 0
            ;;
        verify-full) ;;
        *)
            echo "******* ERROR: DB_SSL_MODE must be disable or verify-full on Oracle; got '${_mode}'" >&2
            echo "******* disable connects over plain TCP; verify-full connects over TCPS and verifies the" >&2
            echo "******* server certificate and host name against the mounted CA. Other modes have no" >&2
            echo "******* walletless SQL*Plus equivalent. Refusing rather than connecting with a guess." >&2
            return 1
            ;;
    esac

    # In variables and unquoted on the right-hand side, for the reason given in
    # _oracle_validate_identifier.
    local _host_re='^[A-Za-z0-9]([A-Za-z0-9.-]*[A-Za-z0-9])?$' _port_re='^[0-9]{1,5}$'
    if [[ ! "${ORACLE_HOST}" =~ $_host_re ]]; then
        echo "******* ERROR: ORACLE_HOST is not a plain host name or IPv4 address: '${ORACLE_HOST}'" >&2
        echo "******* With DB_SSL_MODE=verify-full it is spliced into a TCPS connect URL, where any" >&2
        echo "******* other character could add or override connection parameters." >&2
        return 1
    fi
    if [[ ! "${ORACLE_PORT}" =~ $_port_re ]]; then
        echo "******* ERROR: ORACLE_PORT is not a port number: '${ORACLE_PORT}'" >&2
        echo "******* With DB_SSL_MODE=verify-full it must be the number of the TCPS listener." >&2
        return 1
    fi

    if [ ! -f "${_ca}" ] || [ ! -r "${_ca}" ] || [ ! -s "${_ca}" ]; then
        echo "******* ERROR: DB_SSL_MODE=verify-full but the CA bundle '${_ca}' is not a readable, non-empty file" >&2
        echo "******* The chart mounts the CA PEM from the Secret named by" >&2
        echo "******* global.tibco.db_ssl_root_cert_secretname over that path. Check that the Secret" >&2
        echo "******* exists and holds the PEM under the key global.tibco.db_ssl_root_cert_filename." >&2
        return 1
    fi

    return 0
}

# The connect identifier a CONNECT command logs on through, on stdout.
#
# disable: the EZConnect form this runner has always used, unchanged byte for byte.
# verify-full: a TCPS URL with ssl_server_dn_match=on, so the server certificate must chain
# to the mounted CA AND name ORACLE_HOST. Double-quoted, because SQL*Plus otherwise reads the
# '?' and '=' as its own syntax; that is the form proven to log on over TCPS from inside a
# script. The service is spliced into the same URL, so in this mode it is held to the shape
# of an Oracle service name for the same reason the host is.
#   $1 the service to connect to
_oracle_connect_identifier() {
    local _service="$1"

    _oracle_validate_tls_config || return 1

    if [ "$(_oracle_tls_mode)" = "verify-full" ]; then
        local _service_re='^[A-Za-z0-9][A-Za-z0-9_.$#-]*$'
        if [[ ! "${_service}" =~ $_service_re ]]; then
            echo "******* ERROR: the service name is not usable in a TCPS connect URL: '${_service}'" >&2
            echo "******* It may hold only letters, digits, '_', '.', '-', '\$' and '#'." >&2
            return 1
        fi
        printf '"tcps://%s:%s/%s?ssl_server_dn_match=on"' "${ORACLE_HOST}" "${ORACLE_PORT}" "${_service}"
        return 0
    fi

    printf '//%s:%s/%s' "${ORACLE_HOST}" "${ORACLE_PORT}" "${_service}"
}

# Emit the preamble every wrapper starts with, on stdout.
#   $1 user  $2 password  $3 service  $4 schema (empty to skip)  $5 mode (ddl|query)
_oracle_wrapper_preamble() {
    local _user="$1" _password="$2" _service="$3" _schema="$4" _mode="$5"

    # Everything below is spliced into a file SQL*Plus executes as the account it logs on
    # as. This is the one gate every statement in this script passes through, so it is
    # where the values are checked. MASTER_ORACLE_USER arrives here as _user and is not
    # held to the identifier rule - it is whatever the operator's administrative account is
    # called - but it still may not carry anything that ends a string or a statement.
    _oracle_reject_sql_metacharacters "the user name"    "${_user}"    || return 1
    _oracle_reject_sql_metacharacters "the service name" "${_service}" || return 1
    _oracle_reject_sql_metacharacters "the schema name"  "${_schema}"  || return 1
    _oracle_reject_sql_metacharacters "ORACLE_HOST"      "${ORACLE_HOST}" || return 1
    _oracle_reject_sql_metacharacters "ORACLE_PORT"      "${ORACLE_PORT}" || return 1

    # The CONNECT command below delimits the password with double quotes, which is what
    # lets it carry '@', '/', ';' and the rest - so a password is deliberately NOT put
    # through the check above. Two characters it still cannot carry: SQL*Plus has no escape
    # for a double quote inside that delimiter, so a password containing one is not a
    # syntax error but a logon as a different string; and a line break would end the
    # CONNECT command and hand whatever follows to SQL*Plus as a command of its own.
    if [[ "${_password}" == *'"'* ]]; then
        echo "******* ERROR: the password for '${_user}' contains a double quote" >&2
        echo "******* SQL*Plus cannot represent one inside a CONNECT command. Change the password." >&2
        return 1
    fi

    if [[ "${_password}" == *$'\n'* || "${_password}" == *$'\r'* ]]; then
        echo "******* ERROR: the password for '${_user}' contains a line break" >&2
        echo "******* It would end the CONNECT command and leave the rest of it as a SQL*Plus command." >&2
        echo "******* Change the password, or check the mounted secret for a stray newline." >&2
        return 1
    fi

    local _ident
    _ident="$(_oracle_connect_identifier "${_service}")" || return 1

    # SQL*Plus exits 0 after a failed statement unless told otherwise, so without this a
    # failed migration is reported as a successful Job.
    #
    # FAILURE, not SQL.SQLCODE. SQL.SQLCODE makes the ORA- number the process exit status,
    # and POSIX masks an exit status to its low 8 bits, so every ORA number that is a
    # multiple of 256 comes back as 0 - the exact outcome this line exists to prevent.
    # ORA-01536 ("space quota exceeded for tablespace") and ORA-02048 are both realistic
    # DDL failures and both truncate to 0, which would log that the baseline was applied
    # and report a green Job over a half-created schema whose version was never stamped.
    # FAILURE is always 1; the ORA- number is still in the log, where it is readable in
    # full.
    echo "WHENEVER SQLERROR EXIT FAILURE"
    echo "WHENEVER OSERROR EXIT FAILURE"
    # '&' introduces a substitution variable in SQL*Plus. Without this the client
    # would silently blank out everything from an '&' to the next delimiter - in a
    # password, or in the seed data the service DDL carries - without raising.
    echo "SET DEFINE OFF"

    if [ "${_mode}" = "query" ]; then
        # Return the bare value: no header, no "1 row selected", no page breaks, and
        # no wrapping, so the caller can trim whitespace and use what is left.
        echo "SET HEADING OFF"
        echo "SET FEEDBACK OFF"
        echo "SET PAGESIZE 0"
        echo "SET VERIFY OFF"
        echo "SET LINESIZE 4000"
        echo "SET TRIMSPOOL ON"
        echo "SET TRIMOUT ON"
    fi

    # Log on from inside the script rather than from argv, where `ps` would show the
    # password to every process on the node.
    echo "CONNECT ${_user}/\"${_password}\"@${_ident}"

    if [ -n "${_schema}" ]; then
        # Oracle has no search_path. Unqualified objects - which is how the service DDL
        # is written - resolve to, and are CREATEd in, the session's current schema.
        echo "ALTER SESSION SET CURRENT_SCHEMA = ${_schema};"
    fi
}

# Run SQL through SQL*Plus. The SQL body is read from stdin.
#   $1 user  $2 password  $3 service  $4 schema (empty to skip)  $5 mode (ddl|query)
#   $6 optional: "strict" also fails on a "created with compilation errors" warning
_oracle_exec() {
    local _wrapper _rc

    _wrapper="$(mktemp)" || {
        echo "******* ERROR: Failed to create a temporary SQL file" >&2
        return 1
    }
    # mktemp creates the file 0600; it holds a password until it is removed below.
    if ! _oracle_wrapper_preamble "$1" "$2" "$3" "$4" "$5" > "${_wrapper}"; then
        rm -f "${_wrapper}"
        return 1
    fi
    cat >> "${_wrapper}"
    printf '\nEXIT SUCCESS\n' >> "${_wrapper}"

    # Oracle numbers that a SUCCESSFUL connection emits. They warn about the account, not
    # about the statement, so the scan below must not read them as failures - a Control
    # Plane whose master account is inside its password grace period would otherwise fail
    # every schema Job it runs.
    local _benign='ORA-28002|ORA-28011'

    # </dev/null so a client that somehow gets past the WHENEVER handlers cannot sit
    # waiting on a credential prompt and hang the Job.
    local _out
    _out="$(sqlplus -S /nolog "@${_wrapper}" < /dev/null)"
    _rc=$?

    rm -f "${_wrapper}"

    # Captured and re-emitted rather than streamed, so the two things below can happen: the
    # scan, and - in createOracleSchemaUser - redaction of a password SQL*Plus echoes back
    # inside the statement that failed.
    printf '%s\n' "${_out}"

    # Belt and braces behind WHENEVER SQLERROR. That handler covers a SQL error; it does not
    # cover an SP2- client-side error, and a client that ignored the handler for any reason
    # would exit 0 with the ORA- number sitting in output nothing reads. Refuse to report
    # success over a message that names a failure.
    if [ ${_rc} -eq 0 ] \
       && printf '%s\n' "${_out}" | grep -E '^[[:space:]]*(ORA-|SP2-)' \
            | grep -qvE "^[[:space:]]*(${_benign})"; then
        echo "******* ERROR: SQL*Plus exited 0 but reported an error; see the ORA-/SP2- message above" >&2
        return 1
    fi

    # Strict mode, asked for only when a baseline is applied OVER AN EXISTING SCHEMA. A PL/SQL
    # object (trigger, procedure, view) that fails to compile is NOT a SQL error: SQL*Plus
    # prints "Warning: ... created with compilation errors.", WHENEVER SQLERROR does not fire,
    # no ORA- line is emitted, and the file reaches its stamp over an INVALID object. There
    # that warning is a failed apply. It is deliberately not applied to the greenfield path:
    # making it global is gated on live greenfield runs of all the Oracle corpora coming back
    # clean.
    if [ ${_rc} -eq 0 ] && [ "${6:-}" = "strict" ] \
       && printf '%s\n' "${_out}" | grep -qE '^Warning: .* with compilation errors'; then
        echo "******* ERROR: SQL*Plus exited 0 but an object was created with compilation errors; see the warning above" >&2
        return 1
    fi

    return ${_rc}
}

# Send a captured stderr file on to the Job log and remove it.
#
# Every probe below captures stdout on its own and redirects stderr to a file rather than
# merging the two with 2>&1, so that a warning can never be mistaken for a result. The
# diagnostics still have to reach the log, which is what this does.
_oracle_relay_stderr() {
    local _file="$1"

    if [ -s "${_file}" ]; then
        cat "${_file}" >&2
    fi
    rm -f "${_file}"
}

# The Oracle service name every connection this runner makes is aimed at, whichever account
# it logs on as.
#
# It is deliberately the SAME target for the master and for the schema user. The service
# user is created through the administrative connection, so the only place it is certain to
# exist is the database that connection reached; aiming its own logon somewhere else would
# fail with ORA-01017 or, worse, find a same-named user in another PDB.
#
# DB_NAME - "${DB_PREFIX}tscutdb" from the service's metadata.bash - is now created and
# started as a real Oracle service alias by _oracle_ensure_service_alias, because that is the
# last segment of the URL the applications connect through. This runner still does NOT
# connect through it, for three reasons none of which go away: the alias is created BY a
# connection, so the first install cannot depend on it; the schema Job does not run in a
# replica region (tp-cp-core/templates/jobs.yaml gates it on is_replica_region), so there it
# may never have been created at all; and under ORACLE_SERVICE_ALIAS_MODE=off it is not this
# runner's object in the first place.
#
# So as a FALLBACK for a caller that sets no override, DB_NAME is still a name that may not
# be registered - measured against Oracle Free 23ai before the alias existed, with the schema
# present and correct, that arm answered ORA-12514 "Service cp1_tscutdb is not registered
# with the listener" on all 60 attempts. charts/tibco-cp-base/values.yaml documents
# MASTER_ORACLE_SERVICE (external.db_name, e.g. FREEPDB1) as the override that names the one
# PDB every Control Plane schema lives in.
#
# WHO SETS IT: the schema-management Job, and every check-schema-version init container that
# reaches this file through db-helper.bash on the Oracle arm. They must all be given it, or
# the readiness gate aims at the alias instead of at the PDB, and they must all be given
# ORACLE_SERVICE_ALIAS_MODE from the same chart value the schema Job reads, or an install
# running in 'off' mode would block its own pods on _oracle_check_alias_reachable.
_oracle_connect_service() {
    printf '%s' "${MASTER_ORACLE_SERVICE:-${DB_NAME}}"
}

# The schema this service's objects live in. In Oracle a schema IS a user, so this is the
# service's own DB_USER and nothing else: the baseline is applied while connected AS that
# user (_oracle_exec_service passes an empty schema for exactly this reason), so a schema
# that could be declared independently would be written in one place and read back from
# another. It is a function rather than a variable so there is no second value to keep in
# step, and it is validated by the DB_USER check in _oracle_validate_service_identifiers.
_oracle_schema_name() {
    printf '%s' "${DB_USER}"
}

# _oracle_exec under the administrative account.
#   $1 schema (empty to skip)  $2 mode (ddl|query)
_oracle_exec_master() {
    _oracle_exec "${MASTER_ORACLE_USER}" "${MASTER_ORACLE_PASSWORD}" \
                 "$(_oracle_connect_service)" "$1" "$2"
}

# _oracle_exec as the SCHEMA USER, which is how everything that creates or reads this
# service's own objects is issued.
#
# This is the Oracle analogue of what the Postgres path does with SET ROLE ${PGUSER}
# (postgres-helper.bash:473). It is a CONNECT rather than a role switch because Oracle has
# no identity-switching equivalent: ALTER SESSION SET CURRENT_SCHEMA changes where an
# UNQUALIFIED name is looked up, and nothing else. It does put the objects in the right
# schema - that much was measured, and nothing this corpus creates ever landed in SYSTEM -
# but two things it does not reach, both measured against Oracle Free 23ai with the real
# tscutd corpus:
#
#   * the privileges a statement is checked against. CREATE MATERIALIZED VIEW issued by the
#     master account requires the OWNER to hold CREATE TABLE as a DIRECT grant, which
#     RESOURCE does not satisfy; the run died ORA-01031 on the first of the corpus's 13
#     materialized views with 72 tables and 95 indexes already committed, because Oracle
#     commits every DDL as it executes.
#   * the resolution of a user-defined TYPE inside CAST(...), which goes against the
#     CONNECTED user and not against CURRENT_SCHEMA. As SYSTEM the corpus's own collection
#     type is looked up as SYSTEM.TSCUTD_TEXT_LIST and raises ORA-00904 - 6,000 lines in,
#     leaving four invalid materialized views and an unstamped SCHEMA_VERSION behind.
#
# Connected as the owner the same 6,453-line file applies clean, and no ALTER SESSION is
# needed at all - the default current schema is already this user's own, which is why the
# schema argument below is empty.
#   $1 the schema user's password  $2 mode (ddl|query)  $3 optional: "strict" (see _oracle_exec)
_oracle_exec_service() {
    _oracle_exec "${DB_USER}" "$1" "$(_oracle_connect_service)" "" "$2" "${3:-}"
}

# Is this service's Oracle alias defined, and is it running?
#   prints  missing | stopped | running   and returns 0
#   prints nothing and returns 2 when the question could not be answered
#
# Two senses, not one. A service that is DEFINED but STOPPED is what every database restart
# leaves behind: Oracle persists the definition in the data dictionary, but NONE is the
# default setting for a PDB's services clause and a PDB's default service is the only one
# started when the PDB re-opens. An existence-only probe would skip CREATE_SERVICE, skip
# START_SERVICE, and hand the applications an alias the listener answers ORA-12514 for.
#
# COUNT(*) through _oracle_single_number rather than row presence, for the same reason
# _oracle_schema_user_exists does it: SQL*Plus prints a line of its own on a SUCCESSFUL
# connect whenever the account is inside its password grace period, and a warning is not a
# bare number.
_oracle_service_alias_state() {
    local _out _err_file _rc _defined _running

    _err_file="$(mktemp)" || {
        echo "******* ERROR: Failed to create a temporary file for the service-alias probe" >&2
        return 2
    }
    _out="$(_oracle_exec_master "" query 2>"${_err_file}" <<EOF
SELECT COUNT(*) FROM ALL_SERVICES WHERE UPPER(NAME) = UPPER('${DB_NAME}');
EOF
)"
    _rc=$?
    _oracle_relay_stderr "${_err_file}"

    if [ ${_rc} -ne 0 ]; then
        printf '%s\n' "${_out}" >&2
        _oracle_service_alias_probe_help >&2
        return 2
    fi

    _defined="$(_oracle_single_number "${_out}")" || {
        printf '%s\n' "${_out}" >&2
        echo "******* ERROR: the alias definition probe for '${DB_NAME}' returned no single numeric value" >&2
        return 2
    }

    if [ "${_defined}" = "0" ]; then
        printf 'missing'
        return 0
    fi

    _err_file="$(mktemp)" || {
        echo "******* ERROR: Failed to create a temporary file for the service-alias probe" >&2
        return 2
    }
    # V\$ACTIVE_SERVICES: the backslash is load-bearing. In an unquoted heredoc bash expands
    # $ACTIVE_SERVICES to nothing and the statement becomes "FROM V WHERE ..." - ORA-00942.
    _out="$(_oracle_exec_master "" query 2>"${_err_file}" <<EOF
SELECT COUNT(*) FROM V\$ACTIVE_SERVICES WHERE UPPER(NAME) = UPPER('${DB_NAME}');
EOF
)"
    _rc=$?
    _oracle_relay_stderr "${_err_file}"

    if [ ${_rc} -ne 0 ]; then
        printf '%s\n' "${_out}" >&2
        _oracle_service_alias_probe_help >&2
        return 2
    fi

    _running="$(_oracle_single_number "${_out}")" || {
        printf '%s\n' "${_out}" >&2
        echo "******* ERROR: the alias running probe for '${DB_NAME}' returned no single numeric value" >&2
        return 2
    }

    if [ "${_running}" = "0" ]; then printf 'stopped'; else printf 'running'; fi
    return 0
}

# Why the probe could not answer, and what to do about it. One place, two callers.
_oracle_service_alias_probe_help() {
    echo "******* ERROR: could not determine the state of Oracle service '${DB_NAME}'"
    echo "*******"
    echo "******* The administrative account '${MASTER_ORACLE_USER}' needs to read ALL_SERVICES and"
    echo "******* V\$ACTIVE_SERVICES. If the ORA- number above is ORA-00942, grant:"
    echo "*******     GRANT SELECT ON SYS.ALL_SERVICES        TO ${MASTER_ORACLE_USER};"
    echo "*******     GRANT SELECT ON SYS.V_\$ACTIVE_SERVICES  TO ${MASTER_ORACLE_USER};"
    echo "*******"
    echo "******* Or set ORACLE_SERVICE_ALIAS_MODE=off (chart value"
    echo "******* global.external.oracle_service_alias_mode) to take the service aliases out of"
    echo "******* this runner's hands entirely. See 'Oracle service aliases' in"
    echo "******* scripts/database/README.md."
}

# Ensure this service's Oracle alias exists and is running.
#
# The alias is the last segment of the connection URL the applications are given -
# //host:port/${DB_NAME} - which is the shape a PostgreSQL URL has and the shape the Go
# services are written against. It is NOT how this runner connects: every _oracle_exec here
# goes through _oracle_connect_service, which resolves MASTER_ORACLE_SERVICE first. See the
# note there for why that separation is deliberate and does not go away.
#
# Silent on the happy path. _oracle_exec fails the run on any output line starting ORA- or
# SP2-, with only ORA-28002 and ORA-28011 exempt, so an "already exists" path that printed
# its own ORA- number would red every second install. The handlers below print nothing.
#
# Those handlers re-read the dictionary instead of naming an error number. DBMS_SERVICE's
# documented numbers for "already exists" and "already running" are attached in the
# documentation to DELETE/MODIFY rather than to CREATE/START, and have not been measured on
# the image this ships against; pinning the wrong one would turn every second install red.
# Asking the database whether the thing we wanted is now true cannot be wrong. A genuine
# ORA-01031 from a missing ALTER SYSTEM leaves the count at zero, is re-raised, and still
# fails the Job - which is the point.
#
# THE ALIAS IS NOT RESTART-PERSISTENT. Oracle keeps the DEFINITION but does not start a
# non-default service when the PDB re-opens, and ALTER PLUGGABLE DATABASE ... SAVE STATE
# records the open mode only (DBA_PDB_SAVED_STATES has no service column). The permanent fix
# is a database startup trigger, which is deliberately not in this change. What is here instead:
# the probe runs on EVERY run, so re-running this Job restarts a stopped alias for free, and
# the 'stopped' branch below says so in the log at the moment it happens.
_oracle_ensure_service_alias() {
    local _mode="${ORACLE_SERVICE_ALIAS_MODE:-manage}" _state _rc

    case "${_mode}" in
        off)
            echo "...Service-alias management is off; '${DB_NAME}' is the database administrator's"
            echo "...responsibility. The applications will connect to $(_oracle_connect_identifier "${DB_NAME}")."
            return 0
            ;;
        manage|verify) ;;
        *)
            echo "******* ERROR: ORACLE_SERVICE_ALIAS_MODE must be manage, verify or off; got '${_mode}'"
            return 1
            ;;
    esac

    _state="$(_oracle_service_alias_state)" || return 1

    if [ "${_state}" = "running" ]; then
        echo "...Service alias '${DB_NAME}' is defined and running"
        return 0
    fi

    if [ "${_mode}" = "verify" ]; then
        echo "******* ERROR: Oracle service alias '${DB_NAME}' is ${_state}, and"
        echo "******* ORACLE_SERVICE_ALIAS_MODE is 'verify' - in this mode the runner issues no"
        echo "******* service DDL. A database administrator must run, connected to the PDB:"
        echo "*******     BEGIN DBMS_SERVICE.CREATE_SERVICE('${DB_NAME}', '${DB_NAME}'); END;"
        echo "*******     /"
        echo "*******     BEGIN DBMS_SERVICE.START_SERVICE('${DB_NAME}'); END;"
        echo "*******     /"
        echo "******* Refusing rather than reporting success over an alias the listener does not"
        echo "******* answer for - the applications would get ORA-12514 with no explanation."
        return 1
    fi

    if [ "${_state}" = "stopped" ]; then
        echo "...Service alias '${DB_NAME}' is DEFINED but NOT RUNNING. That is what an Oracle"
        echo "...restart leaves behind: only a PDB's default service is started when the PDB"
        echo "...re-opens. Starting it now."
    else
        echo "...Service alias '${DB_NAME}' is missing; creating and starting it"
    fi

    # PL/SQL identifiers cannot begin with an underscore, hence n_found.
    _oracle_exec_master "" ddl <<EOF
DECLARE
  n_found NUMBER;
BEGIN
  BEGIN
    DBMS_SERVICE.CREATE_SERVICE(service_name => '${DB_NAME}',
                                network_name => '${DB_NAME}');
  EXCEPTION WHEN OTHERS THEN
    SELECT COUNT(*) INTO n_found FROM ALL_SERVICES WHERE UPPER(NAME) = UPPER('${DB_NAME}');
    IF n_found = 0 THEN RAISE; END IF;
  END;
  BEGIN
    DBMS_SERVICE.START_SERVICE(service_name => '${DB_NAME}');
  EXCEPTION WHEN OTHERS THEN
    SELECT COUNT(*) INTO n_found FROM V\$ACTIVE_SERVICES WHERE UPPER(NAME) = UPPER('${DB_NAME}');
    IF n_found = 0 THEN RAISE; END IF;
  END;
END;
/
EOF
    _rc=$?
    if [ ${_rc} -ne 0 ]; then
        echo "******* ERROR: Failed to create or start Oracle service alias '${DB_NAME}'. Exit code: ${_rc}"
        echo "*******"
        echo "******* If the number above is ORA-01031, '${MASTER_ORACLE_USER}' is missing one of the two"
        echo "******* privileges DBMS_SERVICE requires. Grant them and re-run:"
        echo "*******     GRANT ALTER SYSTEM TO ${MASTER_ORACLE_USER};"
        echo "*******     GRANT EXECUTE ON SYS.DBMS_SERVICE TO ${MASTER_ORACLE_USER};"
        echo "*******"
        echo "******* If this database is managed by Oracle Restart or Clusterware, DBMS_SERVICE must"
        echo "******* NOT be used on it at all - have the DBA add the service with srvctl and set"
        echo "******* ORACLE_SERVICE_ALIAS_MODE=verify. See scripts/database/README.md."
        return ${_rc}
    fi

    # Read back rather than trust. START_SERVICE returning without an error is not evidence
    # the listener now answers for the name, and the whole point of the alias is that it does.
    _state="$(_oracle_service_alias_state)" || return 1
    if [ "${_state}" != "running" ]; then
        echo "******* ERROR: service alias '${DB_NAME}' is still '${_state}' after CREATE_SERVICE and"
        echo "******* START_SERVICE reported no error. Refusing to report success over an alias the"
        echo "******* applications cannot connect through."
        return 1
    fi

    echo "...Service alias '${DB_NAME}' is now defined and running"
    return 0
}

# Pull a single numeric value out of SQL*Plus output. Prints it and returns 0; prints
# nothing and returns 1 unless the output holds exactly one all-digits line.
#
# Two failure modes make this stricter than the `tr -d '[:space:]'` it replaces. A result
# set with more than one row concatenates into a plausible number - rows 2 and 3 of
# SCHEMA_VERSION read back as "23" - so more than one numeric line is rejected outright
# rather than joined. And SQL*Plus can put a line the caller did not ask for in front of
# the value (ORA-28002 "the password will expire within n days" is emitted on a SUCCESSFUL
# connect), which stripping whitespace turns into an unparseable blob; matching a bare
# numeric line ignores it instead.
_oracle_single_number() {
    local _text="$1" _matches _count

    _matches="$(printf '%s\n' "${_text}" | grep -E '^[[:space:]]*[0-9]+[[:space:]]*$')"
    if [ -z "${_matches}" ]; then
        return 1
    fi

    _count="$(printf '%s\n' "${_matches}" | wc -l | tr -d '[:space:]')"
    if [ "${_count}" != "1" ]; then
        return 1
    fi

    printf '%s' "$(printf '%s' "${_matches}" | tr -d '[:space:]')"
    return 0
}

# Is there a SCHEMA_VERSION table in this schema at all?
#   0 - yes    1 - no    2 - the question could not be answered
#   $1 user  $2 password  $3 service  $4 schema
#
# Asked against ALL_TABLES, fully qualified, with no ALTER SESSION: the point of this probe
# is to answer the question the failed read could not, so it must not be able to fail the
# same way the read did.
_oracle_schema_version_table_exists() {
    local _schema="$4" _out _err_file _rc _count

    _err_file="$(mktemp)" || {
        echo "******* ERROR: Failed to create a temporary file for the SCHEMA_VERSION existence probe" >&2
        return 2
    }

    _out="$(_oracle_exec "$1" "$2" "$3" "" query 2>"${_err_file}" <<EOF
SELECT COUNT(*) FROM ALL_TABLES WHERE OWNER = UPPER('${_schema}') AND TABLE_NAME = 'SCHEMA_VERSION';
EOF
)"
    _rc=$?
    _oracle_relay_stderr "${_err_file}"

    if [ ${_rc} -ne 0 ]; then
        echo "${_out}" >&2
        echo "******* ERROR: Could not determine whether SCHEMA_VERSION exists in '${_schema}' (exit code: ${_rc})" >&2
        return 2
    fi

    _count="$(_oracle_single_number "${_out}")" || {
        echo "******* ERROR: SCHEMA_VERSION existence probe returned no single numeric value: '${_out}'" >&2
        return 2
    }

    [ "${_count}" != "0" ]
}

# Read the schema version a service's SCHEMA_VERSION table is stamped with.
#
# Prints the version on stdout and returns:
#   0 - the version was read
#   1 - there is no SCHEMA_VERSION table: this schema is greenfield
#   2 - the question could not be answered (fail loud, do not guess)
#
# The 1-versus-2 split is the whole point of this function. Its caller creates the schema
# from the consolidated baseline when it sees 1, and Oracle auto-commits DDL, so there is
# no undoing that branch once it has been taken over a live, populated schema. Insufficient
# privileges (ORA-01031), a dead listener (ORA-12541), a network timeout (ORA-12170), a
# rejected password and a non-numeric answer all mean "unknown". None of them means
# "empty", and the greenfield branch is reachable only from a confirmed missing table.
#   $1 user  $2 password  $3 service  $4 schema
_oracle_read_schema_version() {
    local _schema="$4" _out _err _err_file _rc _version _exists _session_schema

    _err_file="$(mktemp)" || {
        echo "******* ERROR: Failed to create a temporary file for the SCHEMA_VERSION probe" >&2
        return 2
    }

    # Set the session schema only when the connection is NOT the schema owner - which here
    # means the administrative account, the one check-schema-version falls back to when it
    # holds no service credential. A connection as the owner already defaults to the right
    # schema, and the query below qualifies the table by owner in either case, so the
    # statement would be a no-op. Compared case-folded because Oracle folds an unquoted
    # identifier to upper case while these two arrive spelled as metadata.bash wrote them.
    _session_schema="${_schema}"
    if [ "$(printf '%s' "$1" | tr '[:lower:]' '[:upper:]')" \
       = "$(printf '%s' "${_schema}" | tr '[:lower:]' '[:upper:]')" ]; then
        _session_schema=""
    fi

    # MAX(VERSION), not the bare column: most consolidated baselines stamp with
    # MERGE ... WHEN NOT MATCHED THEN INSERT, which appends a row instead of updating one,
    # so a schema that has been stamped more than once holds more than one row. A
    # re-runnable baseline keeps ONE row (ID 1) and re-stamps it in place, but a schema it
    # inherits may still carry an appended row until that baseline next runs over it.
    #
    # The Oracle SCHEMA_VERSION table has exactly two columns, ID and VERSION (see
    # section 2.47 of the service's baseline). It carries no STATUS and no pending
    # version: asking for either would raise ORA-00904, which an init container would
    # read as "schema not ready" until it timed out.
    #
    # 2>"${_err_file}" and never 2>&1: Oracle emits warnings on a SUCCESSFUL connect
    # (ORA-28002, ORA-28011), and merging them into the result makes a healthy schema read
    # as unreadable. postgres-helper.bash:530-535 documents the same trap for kubectl
    # (PCP-20008). The captured stderr is relayed to the Job log for diagnosis and searched
    # for the ORA- number, but it never reaches the parsed value.
    _out="$(_oracle_exec "$1" "$2" "$3" "${_session_schema}" query 2>"${_err_file}" <<EOF
SELECT MAX(VERSION) FROM ${_schema}.SCHEMA_VERSION;
EOF
)"
    _rc=$?
    _err="$(cat "${_err_file}" 2>/dev/null)"
    _oracle_relay_stderr "${_err_file}"

    if [ ${_rc} -ne 0 ]; then
        # SQL*Plus reports ORA- errors on stdout and the wrapper's own refusals on stderr,
        # so the number has to be looked for on both.
        if printf '%s\n%s\n' "${_out}" "${_err}" | grep -q 'ORA-00942'; then
            _oracle_schema_version_table_exists "$1" "$2" "$3" "${_schema}"
            _exists=$?

            if [ ${_exists} -eq 1 ]; then
                return 1
            fi

            if [ ${_exists} -eq 0 ]; then
                echo "******* ERROR: SCHEMA_VERSION exists in '${_schema}' but reading it raised ORA-00942" >&2
                echo "******* Oracle raises that same number for a table the connected user is not allowed to" >&2
                echo "******* read, so this is a privilege problem, not an empty schema. Refusing to treat it" >&2
                echo "******* as greenfield and re-create objects that are already there." >&2
                return 2
            fi

            return 2
        fi

        echo "${_out}" >&2
        echo "******* ERROR: Could not read SCHEMA_VERSION in '${_schema}' (exit code: ${_rc})" >&2
        echo "******* The error above is not ORA-00942, so this schema is NOT known to be empty." >&2
        return 2
    fi

    _version="$(_oracle_single_number "${_out}")" || {
        echo "******* ERROR: SCHEMA_VERSION query did not return exactly one numeric value: '${_out}'" >&2
        echo "******* An empty answer means the table is present but was never stamped, and more than one" >&2
        echo "******* value means it holds several rows. Neither can be resolved to a version here." >&2
        return 2
    }

    echo "${_version}"
    return 0
}

################################################################################
# Rollback
#
# The same WALK as the PostgreSQL path (postgres-helper.bash, downgradeDBSchema), on purpose:
# when the schema a Job finds is AHEAD of the version its chart resolves - which is what
# `helm rollback` does, by re-creating the older release's Job - the Job walks it back down,
# one N-down.sql at a time, and a missing script behaves as it does there. There is ONE
# intended difference, and it is not in the walk: WHEN the down scripts reach EFS. PostgreSQL
# stores each step's down script as that step succeeds, and all of them again after a
# successful run. Oracle adds the ones EFS does not hold yet before it touches each service's
# schema, never replacing an existing copy, and replaces copies only after a successful run,
# as before - because Oracle commits each DDL as it runs, so a run can stamp the new version
# and still fail.
#
#   * The Job that runs on a rollback is the OLDER release's, so the walk has to already be in
#     the older image. That image does not contain the NEWER release's N-down.sql, so the newer
#     release leaves a copy on EFS (persist_all_down_sql_to_efs below) and the walk looks in its
#     own tree first and on EFS second. A script EFS does not hold yet is added before the
#     schema is touched, so a run that stamps the new version and then fails has still left
#     it for the rollback that follows; an existing copy is replaced only after a successful
#     run, so a run that fails earlier - or an older image whose walk fails - changes no copy
#     already there. The manual verbs, rollbackDbSchema included, store nothing, as on
#     PostgreSQL.
#   * Each down script moves SCHEMA_VERSION itself, in whatever form its own service's baseline
#     uses, exactly as the PostgreSQL scripts end with their own UPDATE. The walk does not.
#   * Like the PostgreSQL walk, a down script that is in neither place is a WARNING and the walk
#     carries on to the next version, and the run still ends "Successfully rolled back". That is
#     a known defect of the PostgreSQL walk, reproduced here deliberately so the two engines
#     behave the same; it is tracked separately and should be fixed in both at once.
#
# Oracle commits every DDL statement as it runs, so unlike PostgreSQL a down script that fails
# half way leaves what it already did in place. Write each statement to be re-runnable, so a
# retry of the Job converges.
################################################################################

# The refusal. Reached by an entry point that does not walk.
#   $1 optional: the reason, appended to the first line
_oracle_refuse_downgrade() {
    echo "******* ERROR: this Oracle schema cannot be rolled back here${1:+: $1}"
    echo "******* A schema is walked back down by the chart-managed Job, or by rollbackDbSchema."
    echo "******* Anything else is refused rather than reported as a rollback that did not happen."
    return 1
}

# Where the down script for one version is: this image's own tree first, EFS second, the same
# order as the PostgreSQL walk. EFS is what lets an older image roll back through a script it
# was built before. Prints the path and succeeds, or prints nothing and fails.
#   $1 the version the script takes the schema DOWN from
_oracle_down_script() {
    local _tree="${ORACLE_SCRIPTS_LOCATION}/${SERVICE_NAME}/sql/${1}-down.sql"
    local _efs="${EFS_BASE_PATH:-/private/tsc/config/db-scripts/tibco-cp-base}/${SERVICE_NAME}/${1}-down.sql"

    if [ -f "${_tree}" ]; then
        printf '%s' "${_tree}"
        return 0
    fi
    if [ -f "${_efs}" ]; then
        printf '%s' "${_efs}"
        return 0
    fi
    return 1
}

# Walk a schema down to the version the chart asks for. A port of downgradeDBSchema.
#   $1 the schema user's password  $2 the version the schema is at  $3 the target version
_oracle_walk_down() {
    local _password="$1" _n="$2" _to="$3" _script _rc=0

    echo "...Starting database rollback from version ${_n} to ${_to}"
    while [ "${_n}" -gt "${_to}" ]; do
        echo "...Rolling back schema version ${_n}"
        _script="$(_oracle_down_script "${_n}")"
        if [ -n "${_script}" ]; then
            echo "...Executing rollback script: ${_script}"
            # 'strict': a view, trigger or procedure the script restores can compile with errors and
            # SQL*Plus still exits 0, which would leave an INVALID object under a green Job. On
            # PostgreSQL the same defect fails the script, so this is what keeps the two alike.
            _oracle_exec_service "${_password}" ddl strict < "${_script}"
            _rc=$?
            if [ ${_rc} -ne 0 ]; then
                echo "******* ERROR: Rollback failed for version ${_n}"
                return ${_rc}
            fi
        else
            echo "...WARNING: Rollback script not found for version ${_n}"
            echo "...Checked: ${ORACLE_SCRIPTS_LOCATION}/${SERVICE_NAME}/sql/${_n}-down.sql"
            echo "...Checked: ${EFS_BASE_PATH:-/private/tsc/config/db-scripts/tibco-cp-base}/${SERVICE_NAME}/${_n}-down.sql"
            echo "...Skipping rollback for version ${_n} (no down.sql available)"
        fi
        _n=$(( _n - 1 ))
    done
    echo "...Successfully rolled back database to version ${_to}"
    return ${_rc}
}

# OVERRIDE of postgres-helper.bash:709. Same job - leave this release's down scripts where an
# OLDER image can find them - but the source is ORACLE_SCRIPTS_LOCATION. The inherited one
# builds its path from PSQL_SCRIPTS_LOCATION, which the Oracle arm must not set (the render
# gate fails the build if it does), so reusing it would find nothing and say so in a log line
# while returning 0: a silent no-op that surfaces only at the rollback that needed the file.
#
# Two modes, one per call site in _oracle_run_schema_action:
#   * --no-clobber, BEFORE a service's schema is touched: adds only a script EFS has no copy
#     of yet and leaves an existing copy alone - silently when it is identical, with a WARNING
#     when it differs, since it is replaced only after a successful run. That is what
#     makes a NEW down script reach EFS even when the run that carries it then fails; and
#     because it never replaces anything, a run that never gets as far as the schema - an
#     unreachable database, a refused CREATE USER, a backoff retry, an older image on a
#     `helm rollback` whose walk then fails - cannot change a copy that is already there.
#   * the default, after a SUCCESSFUL run, as before: writes the file and replaces any copy
#     already there, so only a run that succeeded can replace one.
#
# Neither mode touches something at the destination that is not a regular file (a directory,
# a dangling symlink): it is named in a WARNING and left as it is, and nothing is stored. A
# rename onto a directory would move the copy INTO it and still say "Stored", while the walk,
# which looks for a regular file, would find nothing there.
#
# Only under the chart-managed Job (MANAGE_DB_SCHEMA=true): the manual verbs have no EFS
# mounted. A failed copy is a loud WARNING and not a failed Job, in both modes: as on
# PostgreSQL after a successful run, and before the schema action because a copy must not
# stop the action that comes after it. If the file is missing when a rollback needs it, the
# walk warns and skips that version, as the PostgreSQL walk does.
#   $1 the version the script takes the schema down from
#   $2 --no-clobber to leave an existing copy untouched (optional)
persist_down_sql_to_efs() {
    [ "${MANAGE_DB_SCHEMA}" = "true" ] || return 0

    local _version="$1"
    local _no_clobber="false"
    [ "${2:-}" = "--no-clobber" ] && _no_clobber="true"
    local _efs_base="${EFS_BASE_PATH:-/private/tsc/config/db-scripts/tibco-cp-base}"
    local _src="${ORACLE_SCRIPTS_LOCATION}/${SERVICE_NAME}/sql/${_version}-down.sql"
    local _dest_dir="${_efs_base}/${SERVICE_NAME}"
    local _dest="${_dest_dir}/${_version}-down.sql"

    [ -f "${_src}" ] || return 0

    # -L as well as -e, which is false for a dangling symlink. -f follows a symlink, so one to
    # a regular file is treated as that file.
    if { [ -e "${_dest}" ] || [ -L "${_dest}" ]; } && [ ! -f "${_dest}" ]; then
        echo "******* WARNING: ${_version}-down.sql was NOT stored: ${_dest} is not a regular file, and it was"
        echo "******* left as it is. A later rollback through version ${_version} will skip it with a warning, unless"
        echo "******* another copy is available, and can still end 'Successfully rolled back' with the schema unchanged."
        return 0
    fi

    # An existing copy is not this mode's to replace. One with different bytes is named, as it
    # is the one a rollback through this version will run if it happens before a successful run
    # replaces it. cmp answers 1 for "differs" and 2 for "could not tell".
    if [ "${_no_clobber}" = "true" ] && [ -f "${_dest}" ]; then
        local _kept_rc=0
        cmp -s "${_src}" "${_dest}" || _kept_rc=$?
        if [ ${_kept_rc} -eq 1 ]; then
            echo "******* WARNING: ${_dest} differs from this image's ${_version}-down.sql and was NOT replaced"
            echo "******* (it is replaced only after a successful run); a rollback through version ${_version} before"
            echo "******* then, by an image that does not carry its own, will execute the EFS copy."
        elif [ ${_kept_rc} -ne 0 ]; then
            echo "******* WARNING: could not compare ${_dest} with this image's ${_version}-down.sql (cmp exit ${_kept_rc});"
            echo "******* left as it is."
        fi
        return 0
    fi

    if ! mkdir -p "${_dest_dir}"; then
        echo "******* WARNING: cannot create ${_dest_dir}; ${_version}-down.sql was NOT stored. A later"
        echo "******* rollback through version ${_version} will skip it with a warning, unless another copy is"
        echo "******* available, and can still end 'Successfully rolled back' with the schema unchanged."
        return 0
    fi

    # Replacing a copy with DIFFERENT bytes is still done - this image's script is the one for
    # this version - but it is named first, so a release that changed a published down script,
    # or two releases that disagree about one, show up in the log rather than silently. cmp
    # answers 1 for "differs" and 2 for "could not tell" (an unreadable copy, say); only the
    # first is a claim about the bytes.
    if [ -f "${_dest}" ]; then
        local _cmp_rc=0
        cmp -s "${_src}" "${_dest}" || _cmp_rc=$?
        if [ ${_cmp_rc} -eq 1 ]; then
            echo "******* WARNING: ${_dest} differs from this image's ${_version}-down.sql; it is being"
            echo "******* replaced with this image's copy, which is the one a rollback through version ${_version} will run."
        elif [ ${_cmp_rc} -ne 0 ]; then
            echo "******* WARNING: could not compare ${_dest} with this image's ${_version}-down.sql (cmp exit ${_cmp_rc});"
            echo "******* it is being replaced with this image's copy, which is the one a rollback through version ${_version} will run."
        fi
    fi

    # Staged beside the destination and renamed into place, so a copy that dies half way can never
    # leave a truncated script where the walk would find and execute it - and a rollback script
    # is destructive, so "incomplete SQL" is worse than "no SQL". A previous good copy survives a
    # failed refresh. The rename is within one directory, so it is atomic.
    # mktemp, not a PID suffix: two Jobs on one EFS can share a PID, and one would overwrite the
    # other's half-written stage. It creates the file 0600, so restore the mode a copy would have.
    local _stage
    _stage="$(mktemp "${_dest}.XXXXXX")" || _stage=""
    if [ -z "${_stage}" ] || ! cp "${_src}" "${_stage}" || ! chmod 0644 "${_stage}" || ! cmp -s "${_src}" "${_stage}" || ! mv -f "${_stage}" "${_dest}"; then
        [ -n "${_stage}" ] && rm -f "${_stage}"
        echo "******* WARNING: ${_version}-down.sql was NOT stored intact at ${_dest}; any copy already there was left"
        echo "******* as it was. A later rollback through version ${_version} will skip it with a warning, unless"
        echo "******* another copy is available, and can still end 'Successfully rolled back' with the schema unchanged."
        return 0
    fi

    echo "...Stored ${_version}-down.sql in EFS: ${_dest}"
}

# OVERRIDE of postgres-helper.bash:742. Every down script this image carries, rather than
# only the ones an upgrade stepped over, so one added retroactively is stored too. The
# PostgreSQL version loops 1..CURRENT_VERSION, which on a service that ships a single file
# per version would probe numbers that cannot exist; the glob finds what is there.
#   $1 --no-clobber, passed on to persist_down_sql_to_efs (optional). That mode is the early
#      call, so outside the chart-managed Job it says nothing: the post-success call says it.
persist_all_down_sql_to_efs() {
    local _mode="${1:-}"
    if [ "${MANAGE_DB_SCHEMA}" != "true" ]; then
        [ "${_mode}" = "--no-clobber" ] && return 0
        echo "...Skipping EFS sync for ${SERVICE_NAME} (manageDbSchema=false / manual mode)"
        return 0
    fi

    local _file _version
    for _file in "${ORACLE_SCRIPTS_LOCATION}/${SERVICE_NAME}/sql/"*-down.sql; do
        [ -f "${_file}" ] || continue
        _version="$(basename "${_file}" -down.sql)"
        case "${_version}" in
            ''|*[!0-9]*) continue ;;
        esac
        persist_down_sql_to_efs "${_version}" ${_mode:+"${_mode}"}
    done
}

# OVERRIDE of postgres-helper.bash:921, which warns once per missing N-down.sql and reports
# success. These two inherited names are not how Oracle walks down - the walk is reached
# through upgradeDBSchema - so they refuse instead of doing a second, divergent thing.
downgradeDBSchema() {
    _oracle_refuse_downgrade "downgradeDBSchema is the inherited PostgreSQL entry point; use manageDbSchema or rollbackDbSchema"
}

# OVERRIDE of postgres-helper.bash:990.
rollbackDBSchema() {
    _oracle_refuse_downgrade "rollbackDBSchema is the inherited PostgreSQL entry point; use manageDbSchema or rollbackDbSchema"
}

# OVERRIDE of postgres-helper.bash:1710. The manual rollback verb, for a chart installed with
# manageDbSchema=false. Same worker as the managed path, with the one difference that it may
# only ever move a schema DOWN: a rollback request must not create a schema or advance one.
#   $1 target chart version
rollbackDbCommand() {
    local _rc

    if [ -z "$1" ]; then
        echo "******* ERROR: rollbackDbSchema needs a target chart version"
        return 1
    fi

    _ORACLE_ROLLBACK_ONLY=true
    _oracle_run_schema_action "Manual rollback" "$1"
    _rc=$?
    _ORACLE_ROLLBACK_ONLY=""
    return ${_rc}
}

################################################################################
# Schema user management
################################################################################

# The schema user's own password, when THIS run is the one that set it - createOracleSchemaUser
# having created the user, or _oracle_repair_missing_credential having reset it. Nobody else
# writes it, it holds the value for the service currently being processed only, and the
# service loop clears it between services so one service can never be handed another's
# credential. It is the first and best source _oracle_resolve_service_password consults.
_ORACLE_SERVICE_PASSWORD=""

# Set by rollbackDbCommand for the duration of one run: the manual rollback verb may only
# move a schema DOWN, never create or advance one. Empty for every other entry point.
_ORACLE_ROLLBACK_ONLY=""

# Does the schema user exist?
#   0 - yes    1 - no    2 - the question could not be answered (fail loud, do not guess)
_oracle_schema_user_exists() {
    local _out _err_file _rc _count

    _err_file="$(mktemp)" || {
        echo "******* ERROR: Failed to create a temporary file for the schema-user probe" >&2
        return 2
    }

    # COUNT(*) read through a strict single-numeric-line matcher, and NOT "did the query
    # print any rows at all". The row-presence test looks unambiguous and is not: any line
    # SQL*Plus adds of its own accord makes a zero-row answer look non-empty, and Oracle
    # adds one on a SUCCESSFUL connect whenever the account is inside its password grace
    # period (ORA-28002) or its profile has expired (ORA-28011). Reading that as "the user
    # exists" skips CREATE USER and skips writing the credential secret, and the run still
    # reports success. A count cannot be faked by a warning line, because a warning is not
    # a bare number.
    #
    # Separated stderr for the same reason - see _oracle_relay_stderr.
    _out="$(_oracle_exec_master "" query 2>"${_err_file}" <<EOF
SELECT COUNT(*) FROM ALL_USERS WHERE USERNAME = UPPER('${DB_USER}');
EOF
)"
    _rc=$?
    _oracle_relay_stderr "${_err_file}"

    if [ ${_rc} -ne 0 ]; then
        echo "${_out}" >&2
        echo "******* ERROR: Could not determine whether user '${DB_USER}' exists (exit code: ${_rc})" >&2
        return 2
    fi

    _count="$(_oracle_single_number "${_out}")" || {
        echo "${_out}" >&2
        echo "******* ERROR: The schema-user probe for '${DB_USER}' returned no single numeric value" >&2
        return 2
    }

    [ "${_count}" != "0" ]
}

# Write - or, with NO_KUBECTL_ACCESS, emit the command that writes - the Kubernetes
# secret holding the schema user's password.
createUpdateOracleUserSecret() {
    local _password="${1}"
    local _secret_name="${SERVICE_NAME}-oracle-credential"
    local __exit_code=0

    if [ "${NO_KUBECTL_ACCESS}" = "true" ]; then
        echo "...Generating kubectl commands (NO_KUBECTL_ACCESS=true)"
        echo "...Commands will be saved to: ${KUBECTL_COMMANDS_FILE}"
        generate-kubectl-oracle-command "${SERVICE_NAME}" "${_password}"
        return 0
    fi

    # Encoded BEFORE the manifest rather than inside it, for two reasons.
    #
    # `base64 -w0` is a GNU extension: BSD/macOS base64 has no -w at all and fails on it, so
    # the substitution collapses to an empty string. `printf | base64 | tr -d` is the portable
    # spelling - the password is 28 characters (get-random-oracle-password) so no
    # implementation wraps it anyway, but tr makes that a property of this line rather than of
    # the input length.
    #
    # And a command substitution inside a heredoc cannot fail the write: whatever it produced,
    # empty included, is applied and kubectl reports success. That is the worst outcome
    # available here - a Secret whose DB_PASSWORD is the empty string, over a schema user
    # created with a real one, which every later run then reads back and logs on with. Nothing
    # says the credential is wrong until an init container has been failing ORA-01017 for
    # long enough for somebody to look.
    local _encoded
    _encoded="$(printf '%s' "${_password}" | base64 | tr -d '\n\r')"
    if [ -z "${_encoded}" ]; then
        echo "******* ERROR: Could not base64-encode the password for '${DB_USER}'"
        echo "******* Refusing to write secret ${_secret_name} with an empty DB_PASSWORD."
        return 1
    fi

    kubectl apply -f - <<EOF
apiVersion: v1
kind: Secret
type: Opaque
metadata:
  name: ${_secret_name}
  namespace: ${POD_NAMESPACE}
data:
  DB_PASSWORD: ${_encoded}
EOF
    __exit_code=$?

    if [ ${__exit_code} -ne 0 ]; then
        echo "******* ERROR: Failed to create/update secret ${_secret_name} for user '${DB_USER}'. Exit code: ${__exit_code}"
    else
        echo "...Created/updated Kubernetes secret ${_secret_name} for user '${DB_USER}'"
    fi

    return ${__exit_code}
}

# Append a secret-creation command to KUBECTL_COMMANDS_FILE, creating the file with a
# header on first use. The Oracle counterpart of generate-kubectl-command: a different
# secret name and a different key from the PostgreSQL runner's
# ${SERVICE_NAME}-postgres-credential / PGPASSWORD, so the two cannot overwrite each other.
# That separation is by name today; when the PostgreSQL arm adopts the same neutral spelling
# it will need another discriminator.
generate-kubectl-oracle-command() {
    local _service_name="$1"
    local _password="$2"

    if [ -z "${KUBECTL_COMMANDS_FILE}" ]; then
        return 0
    fi

    if [ ! -f "${KUBECTL_COMMANDS_FILE}" ]; then
        cat > "${KUBECTL_COMMANDS_FILE}" << EOF
#!/bin/bash
# Kubernetes secret creation commands
# Generated by oracle-helper.bash
#
# Instructions:
# 1. Review the commands below
# 2. Run this script in your Kubernetes environment
# 3. Verify the secrets are created successfully

# Set the target namespace
$(if [ -n "${POD_NAMESPACE}" ]; then echo "export NAMESPACE=\"${POD_NAMESPACE}\""; else echo "# export NAMESPACE=\"your-namespace-here\"  # Uncomment and set your target namespace"; fi)

EOF
        chmod +x "${KUBECTL_COMMANDS_FILE}"
    fi

    cat >> "${KUBECTL_COMMANDS_FILE}" << EOF
# Service: ${_service_name}
kubectl create secret generic ${_service_name}-oracle-credential \\
  --from-literal=DB_PASSWORD='${_password}' \\
  --namespace=\${NAMESPACE}

EOF
}

# Repair a schema user whose Kubernetes credential secret went missing. The Oracle port of
# PCP-20008 (postgres-helper.bash:518-560).
#
# The hole it closes: the secret is written only on the create branch, so a run that creates
# the user and then dies before writing it - OOMKilled, an evicted node, a failed kubectl -
# leaves every later run taking the "already exists, skipping creation" path. Those runs
# apply the baseline and exit 0, so the install is permanently green with a generated
# password that nothing holds and nothing can recover, while the pods that need the secret
# stay stuck. The chart's backoffLimit: 3 is justified by a self-heal, and this arm did not
# have one. Neither Oracle nor this script keeps a recoverable plaintext, so resetting the
# password is the only repair available.
#
# Guarded so it fires ONLY on a secret that is confirmed absent or confirmed unusable --
# never on one that already holds a DB_PASSWORD, because a running pod may have it mounted.
# --ignore-not-found makes a genuine not-found rc 0 with empty stdout, which is distinct
# from a real error (rc != 0), so the three cases are unambiguous. STDOUT is captured on its own: kubectl prints non-fatal warnings on
# STDERR even when it succeeds, and merging them would make a real not-found look non-empty
# and silently skip the repair - the exact trap postgres-helper.bash:530-535 documents.
_oracle_repair_missing_credential() {
    local _secret_name="${SERVICE_NAME}-oracle-credential"
    local _lookup _lookup_rc _password _out __exit_code

    if [ "${NO_KUBECTL_ACCESS}" = "true" ]; then
        # There is no cluster to ask, and failing here would break every re-run in this
        # mode. Say what cannot be checked instead of implying it was.
        echo "******* WARNING: schema user '${DB_USER}' already exists, and with NO_KUBECTL_ACCESS"
        echo "******* set its credential secret '${_secret_name}' cannot be checked from here."
        echo "******* If that secret is missing, reset the password with ALTER USER and write it by"
        echo "******* hand: neither Oracle nor this script can recover the original."
        return 0
    fi

    # Probed by KEY and not merely by name. An earlier runner wrote this same secret name
    # with the password under ORACLE_PASSWORD; on an upgrade a name-only probe finds that
    # secret, returns "present", and skips the repair -- and the run then dies further on in
    # _oracle_resolve_service_password, which reads .data.DB_PASSWORD and finds nothing.
    # Asking for the key folds "missing" and "present but wrong key" into the one case the
    # repair already handles, so such a secret is reset and rewritten instead of stranding
    # the install. jsonpath on an absent secret and on an absent key both yield empty
    # stdout, which is the same signal this function already treats as not-found.
    _lookup="$(kubectl get secret "${_secret_name}" --namespace "${POD_NAMESPACE}" --ignore-not-found --output "jsonpath={.data.DB_PASSWORD}")"
    _lookup_rc=$?

    if [ ${_lookup_rc} -ne 0 ]; then
        # Not a clean not-found, so whether the credential exists is unknown - and on this
        # path "unknown" cannot be treated as "fine", because that is the whole failure
        # being fixed. The Postgres side warns and carries on; this one refuses, in keeping
        # with the rest of this file.
        echo "******* ERROR: could not check whether secret '${_secret_name}' exists (kubectl exited ${_lookup_rc}; see stderr above)"
        echo "******* Refusing to continue: if that secret is missing, this run would report success"
        echo "******* over a schema user whose password nothing holds. Grant the Job's service account"
        echo "******* 'get' on secrets in namespace '${POD_NAMESPACE}', or fix the error above."
        return 1
    fi

    if [ -n "${_lookup}" ]; then
        return 0
    fi

    echo "...Schema user '${DB_USER}' exists but secret '${_secret_name}' is missing or carries no DB_PASSWORD - repairing the credential"
    _password="$(get-random-oracle-password)" || return 1

    # Captured and redacted for the same reason CREATE USER is: SQL*Plus echoes the
    # offending line of its buffer back on a SQL error, and this one carries the password.
    _out="$(_oracle_exec_master "" ddl <<EOF
ALTER USER ${DB_USER} IDENTIFIED BY "${_password}";
EOF
)"
    __exit_code=$?
    printf '%s\n' "${_out//${_password}/[REDACTED]}"

    if [ ${__exit_code} -ne 0 ]; then
        echo "******* ERROR: Failed to reset the password for '${DB_USER}' during credential repair. Exit code: ${__exit_code}"
        return ${__exit_code}
    fi

    echo "...Reset the password for existing schema user '${DB_USER}'"
    # Remember it: the schema paths below connect AS this user, and a reset that is not
    # carried forward would send the rest of the run looking for a password only this
    # function ever held.
    _ORACLE_SERVICE_PASSWORD="${_password}"
    createUpdateOracleUserSecret "${_password}"
    return $?
}

# Create the schema user if it is not there yet. In Oracle a schema IS a user, so the
# Postgres CREATE USER / CREATE DATABASE / CREATE SCHEMA sequence collapses into this.
createOracleSchemaUser() {
    local __exit_code=0 _user_state _password

    # This function and _oracle_repair_missing_credential are the only writers of the
    # global, and the service loop calls this one first for every service - so clearing it
    # here is what stops service N+1 connecting with service N's password.
    _ORACLE_SERVICE_PASSWORD=""

    _oracle_schema_user_exists
    _user_state=$?

    if [ ${_user_state} -eq 2 ]; then
        return 1
    fi

    if [ ${_user_state} -eq 0 ]; then
        echo "...Schema user '${DB_USER}' already exists, skipping creation"
        # ... but do not skip the credential. See _oracle_repair_missing_credential.
        _oracle_repair_missing_credential
        return $?
    fi

    _password="$(get-random-oracle-password)" || return 1
    echo "...Creating schema user '${DB_USER}'"

    # Identifiers are left unquoted so Oracle folds them to upper case, which is what a
    # client connecting as DB_USER gets. Quoting them here would make the schema
    # case-sensitive and force every consumer to quote it too. The password is quoted
    # because it is not an identifier and its case must be preserved.
    #
    # Captured rather than left to stream, because of how SQL*Plus reports a SQL error: it
    # echoes the offending line of its buffer back, and for this statement that line carries
    # the plaintext password. A PASSWORD_VERIFY_FUNCTION on the profile (ORA-28003), an
    # ORA-01920 name clash or an ORA-65096 common-user rule are all enough to trigger it, and
    # the credential would then sit in the Job log for the retention period of the cluster's
    # log stack.
    local _out
    _out="$(_oracle_exec_master "" ddl <<EOF
CREATE USER ${DB_USER} IDENTIFIED BY "${_password}";
GRANT CREATE SESSION TO ${DB_USER};
GRANT RESOURCE TO ${DB_USER};
GRANT CREATE VIEW, CREATE MATERIALIZED VIEW, CREATE SYNONYM TO ${DB_USER};
GRANT UNLIMITED TABLESPACE TO ${DB_USER};
-- CREATE TABLE is already in RESOURCE, so this direct grant is redundant for a user who
-- builds their own objects -- measured, as the owner, on Oracle Free 23ai: RESOURCE alone
-- creates a materialized view. It is here because it was NOT redundant while the runner
-- applied the DDL as the master account: Oracle requires the OWNER of a materialized view
-- to hold CREATE TABLE as a DIRECT grant when somebody else creates it, and with RESOURCE
-- alone the container table cannot be built and CREATE MATERIALIZED VIEW fails ORA-01031.
-- The real tscutd corpus died that way on the first of its 13 materialized views, with 72
-- tables and 95 indexes already committed -- Oracle commits every DDL as it executes, so
-- that half-built schema stayed. _oracle_exec_service removed the cause; the grant is kept
-- because it costs nothing and, like the four explicit grants above it, states a privilege
-- this schema needs instead of trusting the contents of a role Oracle has changed before.
GRANT CREATE TABLE TO ${DB_USER};
EOF
)"
    __exit_code=$?

    # get-random-oracle-password emits nothing but letters and digits, so this substitution
    # is exact - there is no pattern character in the value for bash to interpret.
    printf '%s\n' "${_out//${_password}/[REDACTED]}"

    if [ ${__exit_code} -ne 0 ]; then
        echo "******* ERROR: Failed to create schema user '${DB_USER}'. Exit code: ${__exit_code}"
        return ${__exit_code}
    fi

    # The schema paths connect AS this user. Nothing else in this run can obtain the
    # password it was just given except by reading the secret back, so carry it forward.
    _ORACLE_SERVICE_PASSWORD="${_password}"

    createUpdateOracleUserSecret "${_password}"
    return $?
}

# The password to log on with as the schema user, printed on stdout.
#
# Three sources, in order, and each of them is a place the password genuinely is rather than
# a place it might be:
#   1. the value this run set - createOracleSchemaUser has just created the user, or
#      _oracle_repair_missing_credential has just reset it. This is the ordinary case for a
#      greenfield install and needs no cluster and no environment.
#   2. ORACLE_PASSWORD. Already part of this runner's contract: check-schema-version reads
#      it and the service README documents it.
#   3. the credential secret this runner itself wrote, read back through kubectl - the same
#      lookup, and the same separated-STDERR discipline, as _oracle_repair_missing_credential.
#
# When none of them yields one the run STOPS, and it says which of the three to supply.
# Falling back to the administrative account is exactly the defect this resolution exists to
# remove, and it fails LATE rather than at the connection: as SYSTEM the corpus runs 6,000 of
# its 6,453 lines before ORA-00904, and Oracle has committed all of it.
#
# Diagnostics go to STDERR so the caller can capture the value with $(...).
_oracle_resolve_service_password() {
    local _secret_name="${SERVICE_NAME}-oracle-credential"
    local _encoded _password _err_file _rc

    if [ -n "${_ORACLE_SERVICE_PASSWORD}" ]; then
        printf '%s' "${_ORACLE_SERVICE_PASSWORD}"
        return 0
    fi

    if [ -n "${ORACLE_PASSWORD}" ]; then
        echo "...Using ORACLE_PASSWORD from the environment to connect as '${DB_USER}'" >&2
        printf '%s' "${ORACLE_PASSWORD}"
        return 0
    fi

    if [ "${NO_KUBECTL_ACCESS}" = "true" ]; then
        echo "******* ERROR: no password is available for schema user '${DB_USER}'" >&2
        echo "******* This run did not create that user, so it never held its password, and with" >&2
        echo "******* NO_KUBECTL_ACCESS=true the secret '${_secret_name}' cannot be read back from a" >&2
        echo "******* cluster. Set ORACLE_PASSWORD to that user's password and run this again." >&2
        echo "******* Connecting as '${MASTER_ORACLE_USER}' instead is not an option: Oracle resolves a" >&2
        echo "******* user-defined type inside CAST(...) against the CONNECTED user rather than against" >&2
        echo "******* CURRENT_SCHEMA, so the administrative account cannot apply this schema's DDL - and" >&2
        echo "******* it finds that out 6,000 lines in, with every statement before it committed." >&2
        return 1
    fi

    _err_file="$(mktemp)" || {
        echo "******* ERROR: Failed to create a temporary file for the credential read-back" >&2
        return 1
    }

    # STDOUT captured on its own: kubectl prints non-fatal warnings on STDERR even when it
    # succeeds, and merging them here would glue one to the front of the password
    # (postgres-helper.bash:530-535, PCP-20008). Relayed to the log, never to the value.
    _encoded="$(kubectl get secret "${_secret_name}" --namespace "${POD_NAMESPACE}" \
                    --output "jsonpath={.data.DB_PASSWORD}" 2>"${_err_file}")"
    _rc=$?
    _oracle_relay_stderr "${_err_file}"

    if [ ${_rc} -ne 0 ]; then
        echo "******* ERROR: could not read secret '${_secret_name}' to connect as '${DB_USER}'" >&2
        echo "******* (kubectl exited ${_rc}; see the error above). Grant the Job's service account" >&2
        echo "******* 'get' on secrets in namespace '${POD_NAMESPACE}', or set ORACLE_PASSWORD." >&2
        return 1
    fi

    if [ -z "${_encoded}" ]; then
        echo "******* ERROR: secret '${_secret_name}' carries no DB_PASSWORD key" >&2
        echo "******* That secret is written by this runner when it creates the schema user, so an" >&2
        echo "******* empty one means it was replaced by hand or by another tool. Set ORACLE_PASSWORD" >&2
        echo "******* to '${DB_USER}''s password, or delete the secret and let the credential" >&2
        echo "******* repair reset it." >&2
        return 1
    fi

    _password="$(printf '%s' "${_encoded}" | base64 -d 2>/dev/null)"
    if [ -z "${_password}" ]; then
        echo "******* ERROR: the DB_PASSWORD in secret '${_secret_name}' does not decode" >&2
        echo "******* A Kubernetes secret holds its values base64-encoded and this one did not decode" >&2
        echo "******* to anything. Refusing to attempt a logon with the raw field." >&2
        return 1
    fi

    echo "...Read the credential for '${DB_USER}' back from secret '${_secret_name}'" >&2

    # The value is handed to _oracle_exec, and therefore to _oracle_wrapper_preamble, which
    # holds it to EXACTLY the gates the master password is held to: CONNECT delimits a
    # password with double quotes, so ';' and '@' are safe inside it, and the two characters
    # that would break out of that delimiter - a double quote and a line break - are refused
    # there for both accounts alike. It is deliberately not put through
    # _oracle_reject_sql_metacharacters as well: that would hold the service account to a
    # stricter rule than the administrative one and reject passwords SQL*Plus handles.
    printf '%s' "${_password}"
    return 0
}

################################################################################
# Schema creation and advance
################################################################################

# Validate that a service directory actually ships an Oracle schema.
#
# Most Control Plane services are PostgreSQL-only and simply have no directory under
# the Oracle tree, so they are never seen by the service loop at all. A directory that
# IS present but ships no SQL is a packaging error. postgres-helper.bash:461 prints
# "No 1-up.sql file found ... skipping table creation" and returns 0 for this; here
# that would report a green Job over an empty schema, so it fails instead.
_oracle_require_service_sql_tree() {
    local _service="$1"
    local _sql_dir="${ORACLE_SCRIPTS_LOCATION}/${_service}/sql"

    # The baseline is named for the version it stamps, so without a version there is no
    # filename to look for. Guarded separately rather than left to expand to nothing: an
    # empty value would make the existence check ask for "-up.sql" AND make the find below
    # report the real baseline as an extra file - two confusing errors where one clear one
    # belongs.
    if [ -z "${CURRENT_VERSION}" ]; then
        echo "******* ERROR: CURRENT_VERSION is not set, so there is no way to tell which baseline"
        echo "******* service '${_service}' is supposed to ship. In the managed flow it is re-exported"
        echo "******* from the version map before this runs; called directly, source the service's"
        echo "******* metadata.bash first."
        return 1
    fi

    if [ ! -d "${_sql_dir}" ]; then
        echo "******* ERROR: service '${_service}' ships no Oracle SQL directory at ${_sql_dir}"
        echo "******* A service directory under ${ORACLE_SCRIPTS_LOCATION} with no sql/ tree is a"
        echo "******* packaging error. Failing loudly rather than leaving an empty schema behind."
        return 1
    fi

    if [ ! -f "${_sql_dir}/${CURRENT_VERSION}-up.sql" ]; then
        echo "******* ERROR: service '${_service}' ships no baseline at ${_sql_dir}/${CURRENT_VERSION}-up.sql"
        echo "******* An Oracle baseline is named for the version it stamps, so the target version and"
        echo "******* the filename move together. What is actually in that directory:"
        # -printf is a GNU extension and some minimal base images ship a find without it, so
        # the listing falls back rather than the gate turning on which find is installed.
        find "${_sql_dir}" -maxdepth 1 -name '*-up.sql' -printf '*******   %f\n' 2>/dev/null \
            || find "${_sql_dir}" -maxdepth 1 -name '*-up.sql' | sed 's|.*/|*******   |'
        return 1
    fi

    # ... and exactly one of them, named for the version it stamps. An Oracle *-up.sql IS
    # its schema version - that is what naming it ${CURRENT_VERSION}-up.sql buys - but it is
    # a GREENFIELD BASELINE, not an incremental step: it goes from nothing to that version
    # in one file. There is therefore no meaning to be given to a second file. A lower
    # numbered one is a superseded baseline that must be deleted, not kept; a higher
    # numbered one is either an increment this runner has no chain to walk, or a
    # re-consolidated baseline whose predecessor should have gone with it. Applying
    # "everything on disk in file order" - which this used to do - stamps a version nothing
    # asked for, and once the database reads above CURRENT_VERSION every later run takes the
    # rollback branch, which walks it down through whatever down scripts exist and leaves the
    # schema as it is where none does.
    #
    # DELIBERATELY NOT relaxed to "no file numbered above CURRENT_VERSION". Under that rule a
    # greenfield install at 24 with 23-up.sql and 24-up.sql both on disk would pass the gate
    # and then apply only 24-up.sql - an increment - against an empty schema, ALTERing tables
    # that do not exist and committing the wreckage as it went.
    #
    # The supported way to ship the next Oracle version is therefore to RE-CONSOLIDATE: rename
    # the baseline to the new version, fold the change into it so it still creates everything
    # from nothing, and bump CURRENT_VERSION plus the version-map entry. A baseline written
    # to be re-runnable also upgrades an EXISTING schema with that same file when
    # RERUN_CURRENT_UPGRADE=true - see upgradeDBSchema - which is what lets the one-file
    # model carry an installed base. There are no step files: a change that a re-apply
    # cannot make (a changed column, key or data) has to be written into the file as an
    # explicit, guarded in-place change.
    local _extra _line
    _extra="$(find "${_sql_dir}" -maxdepth 1 -name '*-up.sql' ! -name "${CURRENT_VERSION}-up.sql" | sort)"
    if [ -n "${_extra}" ]; then
        echo "******* ERROR: service '${_service}' ships a *-up.sql other than its baseline ${CURRENT_VERSION}-up.sql:"
        while IFS= read -r _line; do
            echo "*******   ${_line}"
        done <<< "${_extra}"
        echo "******* This runner applies exactly one file, the baseline named for the target version."
        echo "******* Ship the next version by renaming that baseline, not by adding a step file beside"
        echo "******* it. Refusing rather than applying files whose resulting schema version is"
        echo "******* undefined."
        return 1
    fi

    return 0
}

# What the service's own metadata.bash declares, read WITHOUT disturbing the value the
# version map installed. The managed flow sources metadata.bash and then re-exports
# CURRENT_VERSION from the resolved map entry, so by the time anything downstream runs the
# declared number is gone - and sourcing the file again to recover it would put it back.
# A subshell keeps both numbers available without a second global to keep in step.
#   $1 service name
_oracle_declared_schema_version() {
    local _metadata="${ORACLE_SCRIPTS_LOCATION}/${1}/scripts/metadata.bash"

    [ -f "${_metadata}" ] || return 1
    (
        unset CURRENT_VERSION
        # shellcheck disable=SC1090
        . "${_metadata}" >/dev/null 2>&1
        printf '%s' "${CURRENT_VERSION}"
    )
}

# The check every apply of a baseline makes before its first statement: metadata.bash and the
# version map must name the same version.
#
# The two numbers must agree because the map is not the only reader. check-schema-version
# sources metadata.bash and never consults the map, so a schema stamped at the map's number
# leaves that readiness gate waiting for a version this run is never going to install.
# Nothing else catches it: the baseline is named for the version it stamps, so the
# post-apply read-back compares the map against itself and passes.
#
# The corollary, stated so it is not discovered later: a single image cannot carry one
# schema version for one chart version and another for the next. metadata.bash holds one
# number, so per-chart-version schema divergence is unsupported on Oracle - a real
# migration bumps metadata.bash and the version-map entry together.
_oracle_require_declared_version_matches_map() {
    local _declared
    _declared="$(_oracle_declared_schema_version "${SERVICE_NAME}")"
    if [ -z "${_declared}" ]; then
        echo "******* ERROR: metadata.bash for service '${SERVICE_NAME}' declares no CURRENT_VERSION"
        echo "******* The version map resolved ${CURRENT_VERSION}, but the declared value is what"
        echo "******* check-schema-version compares the database against. Set CURRENT_VERSION=${CURRENT_VERSION}"
        echo "******* in that file."
        return 1
    fi

    if [ "${_declared}" != "${CURRENT_VERSION}" ]; then
        echo "******* ERROR: service '${SERVICE_NAME}' declares CURRENT_VERSION=${_declared} but the version map"
        echo "******* resolved ${CURRENT_VERSION} for this chart version. On Oracle these must be equal before"
        echo "******* a baseline is applied: the baseline is named for the version it stamps, so this run would"
        echo "******* stamp the schema at ${CURRENT_VERSION} while check-schema-version - which reads"
        echo "******* metadata.bash and never the map - waited for ${_declared} forever."
        echo "******* Fix $(resolve_version_map_file) or the service's metadata.bash, not both to a third value."
        return 1
    fi

    return 0
}

# Create the schema from scratch: the one consolidated baseline, then read back the version
# it stamped. The baseline stamps SCHEMA_VERSION itself, and stamps it LAST, which is the
# invariant that makes "SCHEMA_VERSION present" mean "all objects present" - see the NOT
# ATOMIC note in the service's own baseline.
#   $1 the schema user's password, as upgradeDBSchema resolved it (optional; resolved here
#      when this function is called directly)
_oracle_create_schema_from_baseline() {
    local _password="${1:-}"
    local _sql_dir="${ORACLE_SCRIPTS_LOCATION}/${SERVICE_NAME}/sql"
    local _baseline="${_sql_dir}/${CURRENT_VERSION}-up.sql"
    local _rc _stamped

    # Re-checked here rather than only in the service loop: this is the function that
    # actually writes to the database, and it is reachable from upgradeDBSchema directly.
    _oracle_require_service_sql_tree "${SERVICE_NAME}" || return 1

    # GREENFIELD ONLY, and that scope is deliberate. This function is reached from exactly
    # one place - the branch of upgradeDBSchema that found no SCHEMA_VERSION table. Applying
    # the same file over an EXISTING schema (RERUN_CURRENT_UPGRADE=true) is
    # _oracle_apply_baseline_over_schema, which adds the strict compile check and a retry
    # message that knows what the schema read before the apply.
    _oracle_require_declared_version_matches_map || return 1

    # Same reason, and it must happen BEFORE the first statement: a resolution that fails
    # half way through a baseline leaves committed DDL behind.
    if [ -z "${_password}" ]; then
        _password="$(_oracle_resolve_service_password)" || return 1
    fi

    echo "...Executing SQL script: ${_baseline} as '${DB_USER}'"
    _oracle_exec_service "${_password}" ddl < "${_baseline}"
    _rc=$?
    if [ ${_rc} -ne 0 ]; then
        echo "******* ERROR: Failed to execute DDL statements in '${_baseline}' against schema '${DB_USER}'. Exit code: ${_rc}"
        return ${_rc}
    fi
    echo "...Applied $(basename "${_baseline}") for '${SERVICE_NAME}'"

    # Read back what is actually in the table. The exit status above only says the client
    # did not report an error; the stamped version is the one piece of evidence that the
    # whole file ran and left this schema where the version-map said this chart version
    # puts it. Without this the runner reports a green Job on nothing more than "sqlplus
    # exited 0", which is exactly what the truncated exit status (F6) can also produce.
    _stamped="$(_oracle_read_schema_version \
        "${DB_USER}" "${_password}" "$(_oracle_connect_service)" "$(_oracle_schema_name)")"
    _rc=$?

    if [ ${_rc} -ne 0 ]; then
        echo "******* ERROR: '${SERVICE_NAME}': the baseline ran but SCHEMA_VERSION cannot be read back from"
        echo "******* schema '${DB_USER}'. The baseline stamps that table last, so this means the file"
        echo "******* did not run to completion. The schema is in an unknown state and has to be inspected"
        echo "******* before this Job is retried - Oracle has already committed whatever did run."
        return 1
    fi

    if [ "${_stamped}" != "${CURRENT_VERSION}" ]; then
        echo "******* ERROR: '${SERVICE_NAME}': the baseline stamped SCHEMA_VERSION ${_stamped}, but this run"
        echo "******* resolved ${CURRENT_VERSION} for this chart version. The version-map and"
        echo "******* ${_baseline} disagree about what this chart version installs."
        echo "******* Leaving the mismatch loud: a schema stamped above the resolved version makes every"
        echo "******* later run take the refuse-downgrade branch."
        return 1
    fi

    echo "...Schema '${DB_USER}' reads back at version ${_stamped}, as resolved for this chart version"
    return 0
}

# Apply the service's baseline OVER AN EXISTING SCHEMA, then read back the version it stamped.
# Only ever reached on an explicit RERUN_CURRENT_UPGRADE=true, for a schema behind the target
# or at it (upgradeDBSchema decides). Generic for every service: nothing is dropped first, so
# it only works for a baseline WRITTEN to be re-runnable - every CREATE TABLE / INDEX /
# SEQUENCE swallowing ORA-00955, every constraint and column addition guarded, every view and
# trigger CREATE OR REPLACE, every seed guarded, a single-row SCHEMA_VERSION stamp keyed on ID
# (tscutd's is). A service whose baseline is a plain CREATE stops at its first CREATE with
# ORA-00955 and the Job fails there, after Oracle has committed whatever ran before it.
#
# What a re-apply of a re-runnable baseline does and does not do:
#   * it CREATEs every table, index and sequence the schema is missing (an existing one is
#     left exactly as it is - its CREATE swallows ORA-00955), adds missing constraints and
#     columns, REPLACEs every view, trigger and function with this version's definition, and
#     inserts the seed rows that are missing without touching ones that are present;
#   * it does NOT change a column, key or row that already exists, unless the file carries an
#     explicit, guarded in-place change for it (tscutd's CAPABILITY_ID conversion block is
#     the example).
#
# Strict, unlike the greenfield path: a view or trigger that compiles with errors is a failed
# apply here, not a warning in the log - see _oracle_exec.
#   $1 the schema user's password, as upgradeDBSchema resolved it
#   $2 the version SCHEMA_VERSION read before the apply
_oracle_apply_baseline_over_schema() {
    local _password="$1"
    local _from="$2"
    local _baseline="${ORACLE_SCRIPTS_LOCATION}/${SERVICE_NAME}/sql/${CURRENT_VERSION}-up.sql"
    local _file _rc _stamped _after _after_rc

    _oracle_require_service_sql_tree "${SERVICE_NAME}" || return 1
    _oracle_require_declared_version_matches_map || return 1

    _file="$(basename "${_baseline}")"
    echo "...Executing SQL script: ${_baseline} as '${DB_USER}' over the existing schema"
    _oracle_exec_service "${_password}" ddl strict < "${_baseline}"
    _rc=$?
    if [ ${_rc} -ne 0 ]; then
        echo "******* ERROR: '${SERVICE_NAME}': applying ${_file} over schema '${DB_USER}' (at version ${_from}) failed. Exit code: ${_rc}"
        echo "******* Oracle has committed whatever ran before the failure."
        # What a retry will do depends on what the file managed to stamp, and the message
        # has to be true about it: the next run decides from SCHEMA_VERSION alone.
        _after="$(_oracle_read_schema_version \
            "${DB_USER}" "${_password}" "$(_oracle_connect_service)" "$(_oracle_schema_name)")"
        _after_rc=$?
        if [ ${_after_rc} -ne 0 ]; then
            echo "******* SCHEMA_VERSION cannot be read back either, so what a retry does is unknown."
            echo "******* Inspect the schema before re-running this Job."
        elif [ "${_after}" = "${CURRENT_VERSION}" ] && [ "${_from}" != "${CURRENT_VERSION}" ]; then
            echo "******* The file already stamped version ${CURRENT_VERSION}, so a plain retry will NOT re-apply"
            echo "******* ${_file}. Repair the failing object, then run once with RERUN_CURRENT_UPGRADE=true"
            echo "******* to re-apply it, and check the schema for INVALID objects."
        elif [ "${_after}" = "${CURRENT_VERSION}" ]; then
            echo "******* SCHEMA_VERSION reads ${CURRENT_VERSION}, as it did before this run, so a plain retry"
            echo "******* takes no action. Fix the cause and re-run with RERUN_CURRENT_UPGRADE=true to re-apply"
            echo "******* ${_file}."
        else
            echo "******* SCHEMA_VERSION still reads ${_after}, so a plain retry refuses to advance it. After"
            echo "******* fixing the cause, re-run with RERUN_CURRENT_UPGRADE=true to apply ${_file} again from"
            echo "******* the top. An ORA-00955 above means this service's baseline is not written to be"
            echo "******* re-runnable and cannot be applied over an existing schema."
        fi
        return ${_rc}
    fi
    echo "...Applied ${_file} for '${SERVICE_NAME}' over the existing schema"

    _stamped="$(_oracle_read_schema_version \
        "${DB_USER}" "${_password}" "$(_oracle_connect_service)" "$(_oracle_schema_name)")"
    _rc=$?
    if [ ${_rc} -ne 0 ]; then
        echo "******* ERROR: '${SERVICE_NAME}': ${_file} ran but SCHEMA_VERSION cannot be read back from"
        echo "******* schema '${DB_USER}'. Inspect the schema before this Job is retried."
        return 1
    fi

    if [ "${_stamped}" != "${CURRENT_VERSION}" ]; then
        echo "******* ERROR: '${SERVICE_NAME}': after ${_file} SCHEMA_VERSION reads ${_stamped}, expected"
        echo "******* ${CURRENT_VERSION}. The file did not reach its stamp, or stamps a different version"
        echo "******* than it is named for. Fix the file, then re-run with RERUN_CURRENT_UPGRADE=true."
        return 1
    fi

    echo "...Schema '${DB_USER}' reads back at version ${_stamped}, as resolved for this chart version"
    return 0
}

# OVERRIDE of postgres-helper.bash:824. Two things make the inherited body wrong here:
# it walks PREVIOUS_VERSION+1..CURRENT_VERSION looking for one file per step, which on
# a consolidated baseline (CURRENT_VERSION=26, only 26-up.sql on disk) fails on the
# first missing step; and the preamble it writes around each file - SET ROLE and
# SET search_path - has no Oracle meaning.
#
# Outcomes, by what SCHEMA_VERSION reads:
#   no table           greenfield: the baseline, once (_oracle_create_schema_from_baseline)
#   below CURRENT      refused ("cannot advance"), nothing applied - unless
#                      RERUN_CURRENT_UPGRADE=true, which applies the baseline over the schema
#                      (_oracle_apply_baseline_over_schema)
#   at CURRENT         nothing, unless RERUN_CURRENT_UPGRADE=true, which re-applies the
#                      baseline as the Postgres runner re-runs its current script
#   above CURRENT      refused as a downgrade
upgradeDBSchema() {
    local _db_version _password _rc

    # Resolved once, up front, and shared with the baseline below: both the version read and
    # the DDL log on as the schema user, and finding out that no password is available only
    # after the read has succeeded would abort with the schema half considered.
    _password="$(_oracle_resolve_service_password)" || return 1

    _db_version="$(_oracle_read_schema_version \
        "${DB_USER}" "${_password}" "$(_oracle_connect_service)" "$(_oracle_schema_name)")"
    _rc=$?

    # Only a confirmed missing SCHEMA_VERSION table means greenfield. Every other way the
    # read can fail - no listener, a rejected password, insufficient privileges, a table
    # that is present but unstamped - leaves open the possibility that this is a live,
    # populated schema, and the baseline is a one-shot CREATE that Oracle auto-commits.
    # There is no rollback from getting this branch wrong.
    if [ ${_rc} -eq 2 ]; then
        echo "******* ERROR: could not read the schema version of '${DB_USER}' - aborting '${SERVICE_NAME}'"
        echo "******* The underlying Oracle error is above. Refusing to fall back to the greenfield"
        echo "******* baseline: it would run the whole consolidated CREATE over a schema that may"
        echo "******* already hold data, and Oracle commits every DDL statement as it executes."
        return 1
    fi

    if [ ${_rc} -ne 0 ]; then
        # The manual rollback verb only ever moves a schema DOWN. A schema that does not
        # exist is not one to roll back, and creating it here would be an install that
        # was asked for as a rollback.
        if [ "${_ORACLE_ROLLBACK_ONLY}" = "true" ]; then
            echo "******* ERROR: '${DB_USER}' has no SCHEMA_VERSION table, so there is nothing to roll back."
            echo "******* rollbackDbSchema never creates a schema; use upgradeDbSchema or manageDbSchema."
            return 1
        fi
        echo "...No SCHEMA_VERSION table in '${DB_USER}' - creating the schema from the consolidated baseline"
        _oracle_create_schema_from_baseline "${_password}"
        return $?
    fi

    echo "...Schema '${DB_USER}' is at version ${_db_version}. Required version is ${CURRENT_VERSION}."

    if [ "${_ORACLE_ROLLBACK_ONLY}" = "true" ]; then
        if [ "${_db_version}" -lt "${CURRENT_VERSION}" ]; then
            echo "******* ERROR: schema '${DB_USER}' is at version ${_db_version}, BELOW the requested ${CURRENT_VERSION}."
            echo "******* rollbackDbSchema only moves a schema down; use upgradeDbSchema or manageDbSchema to advance it."
            return 1
        fi
        if [ "${_db_version}" -eq "${CURRENT_VERSION}" ]; then
            echo "...Schema '${DB_USER}' is already at version ${CURRENT_VERSION}. Nothing to roll back."
            return 0
        fi
    fi

    if [ "${_db_version}" -eq "${CURRENT_VERSION}" ]; then
        # Same version, but the baseline file can gain objects within a version (a later build
        # adding to ${CURRENT_VERSION}-up.sql, or a view corrected in place), so
        # RERUN_CURRENT_UPGRADE=true re-applies it, as the Postgres runner re-runs its current
        # script. Only works for a re-runnable baseline - see the behind-version branch below.
        if [ "${RERUN_CURRENT_UPGRADE}" = "true" ]; then
            echo "...Schema '${DB_USER}' is at version ${CURRENT_VERSION}; RERUN_CURRENT_UPGRADE is set - re-applying the ${CURRENT_VERSION} baseline"
            _oracle_apply_baseline_over_schema "${_password}" "${_db_version}"
            return $?
        fi
        echo "...Schema '${DB_USER}' is already at version ${CURRENT_VERSION}. No action needed."
        return 0
    fi

    # Ahead of the target: this Job belongs to an OLDER release than the schema, so walk it
    # back down - the same thing the PostgreSQL path does on the same condition, and with the
    # same behaviour (see "Rollback" below).
    if [ "${_db_version}" -gt "${CURRENT_VERSION}" ]; then
        # Only the chart-managed Job and the explicit rollback verb may walk a schema down. The
        # manual UPGRADE verb must not: an operator who typed "upgrade" and found a destructive
        # rollback had been run would be right to be alarmed, and PostgreSQL's manual upgrade
        # never does it either.
        if [ "${MANAGE_DB_SCHEMA}" != "true" ] && [ "${_ORACLE_ROLLBACK_ONLY}" != "true" ]; then
            echo "******* ERROR: schema '${DB_USER}' is at version ${_db_version}, ahead of the required ${CURRENT_VERSION}"
            _oracle_refuse_downgrade "upgradeDbSchema only moves a schema up; use rollbackDbSchema to walk it down"
            return 1
        fi
        echo "...Schema '${DB_USER}' is at version ${_db_version}, ahead of the required ${CURRENT_VERSION} - rolling back"
        _oracle_walk_down "${_password}" "${_db_version}" "${CURRENT_VERSION}"
        return $?
    fi

    # RERUN_CURRENT_UPGRADE=true is an explicit request to apply the current baseline even
    # though the schema is behind, instead of failing. Generic: it holds for any N -> M and
    # any service, not one particular step. Nothing is dropped first, so this only works for
    # a baseline written to be re-runnable (tscutd's 26-up.sql is: every CREATE swallows
    # ORA-00955, seeds are guarded). It adds what is missing and replaces views and triggers;
    # it does not alter an existing object's definition unless the file carries an explicit
    # in-place change for it. A service whose baseline is a plain CREATE stops with ORA-00955
    # and the Job fails there.
    if [ "${RERUN_CURRENT_UPGRADE}" = "true" ]; then
        echo "...RERUN_CURRENT_UPGRADE is set and schema '${DB_USER}' is at version ${_db_version}, behind ${CURRENT_VERSION} - applying the ${CURRENT_VERSION} baseline"
        echo "...NOTE: nothing is dropped; the baseline only adds missing objects, and fails with ORA-00955 if it is not written to be re-runnable"
        _oracle_apply_baseline_over_schema "${_password}" "${_db_version}"
        return $?
    fi

    echo "******* ERROR: cannot advance '${SERVICE_NAME}' from schema version ${_db_version} to ${CURRENT_VERSION}"
    echo "******* The Oracle tree ships one consolidated baseline per service, not an N-up chain."
    echo "******* The file numbers ARE the versions - ${CURRENT_VERSION}-up.sql stamps ${CURRENT_VERSION} -"
    echo "******* and the corpus carries no incremental script for this step. Failing loudly rather"
    echo "******* than running the baseline over live data unasked. Nothing has been applied."
    echo "******* (Set RERUN_CURRENT_UPGRADE=true to apply the ${CURRENT_VERSION} baseline anyway.)"
    return 1
}

################################################################################
# Main Operations
################################################################################

# The one worker behind manageDbSchema, upgradeDbSchema and rollbackDbSchema. They differ in
# their log label and in which directions each may move a schema: upgradeDbSchema only up;
# rollbackDbSchema (_ORACLE_ROLLBACK_ONLY) only down; the chart-managed manageDbSchema
# whichever the schema it finds needs, as on PostgreSQL.
#   $1 - label used in the log
#   $2 - target chart version (e.g. 1.20.0)
_oracle_run_schema_action() {
    local _label="$1"
    local _target_version="$2"
    local __exit_code=0

    setRerunCurrentUpgrade

    setupOracleEnvironment
    __exit_code=$?
    if [ ${__exit_code} -ne 0 ]; then
        echo "******* ERROR: Failed to setup Oracle environment. Exit code: ${__exit_code}"
        return ${__exit_code}
    fi

    # Resolved against the Oracle version-map (resolve_version_map_file is overridden
    # above), so an unmapped chart version stops the run before it connects.
    validate_target_chart_version "${_target_version}" || return 1

    echo "...Setting up master credentials"
    export-master-oracle-credentials || return 1

    echo "...Processing database services for ${_label} to chart version ${_target_version}"

    local __db_services="" __dir __service
    for __dir in "${ORACLE_SCRIPTS_LOCATION}"/*/; do
        [ -d "${__dir}" ] || continue
        __db_services="${__db_services} $(basename "${__dir}")"
    done

    # An empty corpus is the one case where the service loop below runs zero times and
    # every check inside it - the SQL-tree gate, the version-map gate, the user creation -
    # is skipped in silence, leaving the tail of this function to report success. That is
    # the same failure mode _oracle_require_service_sql_tree already refuses one level
    # down, so refuse it here too rather than reporting a green Job over a database
    # nothing has managed.
    if [ -z "${__db_services// /}" ]; then
        echo "******* ERROR: no service directories under ${ORACLE_SCRIPTS_LOCATION} - the Oracle corpus is empty"
        echo "******* Refusing to report success over an unmanaged database. The tree must hold one"
        echo "******* directory per service, each with scripts/metadata.bash and"
        echo "******* sql/<CURRENT_VERSION>-up.sql."
        return 1
    fi

    if [ -n "${SKIP_SERVICES}" ]; then
        echo "...Skipping services: ${SKIP_SERVICES}"
        local __filtered_services="" __skip __skip_service
        for __service in ${__db_services}; do
            __skip_service=false
            for __skip in ${SKIP_SERVICES}; do
                if [ "${__service}" = "${__skip}" ]; then
                    __skip_service=true
                    break
                fi
            done
            if [ "${__skip_service}" = "false" ]; then
                __filtered_services="${__filtered_services} ${__service}"
            fi
        done
        __db_services="${__filtered_services}"

        # Distinct from the empty corpus above: the operator asked for this, so it is not an
        # error - but it must not read as "every schema is now at the target version".
        if [ -z "${__db_services// /}" ]; then
            echo "...SKIP_SERVICES excluded every service in ${ORACLE_SCRIPTS_LOCATION}; nothing to do"
            return 0
        fi
    fi

    echo "...Services to be processed:${__db_services}"

    local _resolved_version
    for __service in ${__db_services}; do
        export SERVICE_NAME="${__service}"

        echo ""
        echo "=========================================="
        echo "${_label}: ${SERVICE_NAME} -> chart ${_target_version}"
        echo "=========================================="

        if [ ! -f "${ORACLE_SCRIPTS_LOCATION}/${SERVICE_NAME}/scripts/metadata.bash" ]; then
            echo "******* ERROR: metadata.bash not found for service '${SERVICE_NAME}'"
            __exit_code=1
            break
        fi

        # Reset first so a metadata file that forgets one of them is detectable rather
        # than inheriting the previous service's value.
        # Listed one by one rather than as a glob. `unset DB_USER*` is not a variable
        # pattern: bash expands it as a PATHNAME first, so with no matching file in the
        # cwd - which is VOLUME_LOCATION - it is a silent no-op that defeats this reset,
        # and with one it unsets that FILE's name, blanking DB_USER_PWD while leaving
        # DB_USER stale. The retired spellings stay in the list so the check below can
        # only ever see one the sourced file set itself.
        unset DB_NAME DB_SCHEMA DB_USER ORACLE_SCHEMA ORACLE_SERVICE ORACLE_USER CURRENT_VERSION
        # shellcheck disable=SC1090
        source "${ORACLE_SCRIPTS_LOCATION}/${SERVICE_NAME}/scripts/metadata.bash"

        if [ -z "${DB_NAME}" ] || [ -z "${DB_USER}" ]; then
            echo "******* ERROR: metadata.bash for service '${SERVICE_NAME}' must declare DB_NAME and DB_USER"
            __exit_code=1
            break
        fi

        if [ -n "${ORACLE_SERVICE}${ORACLE_USER}${ORACLE_SCHEMA}${DB_SCHEMA}" ]; then
            echo "******* ERROR: metadata.bash for service '${SERVICE_NAME}' declares a retired identifier"
            echo "******* (ORACLE_SERVICE / ORACLE_USER / ORACLE_SCHEMA / DB_SCHEMA). The contract is"
            echo "******* DB_NAME + DB_USER; the schema is derived from DB_USER and must not be declared."
            __exit_code=1
            break
        fi

        # Before the first connection built from them: both of these are spliced
        # unquoted into a script the administrative account executes.
        if ! _oracle_validate_service_identifiers "${SERVICE_NAME}"; then
            __exit_code=1
            break
        fi

        _resolved_version="$(resolve_target_schema_version "${SERVICE_NAME}" "${_target_version}")"
        if [ -z "${_resolved_version}" ]; then
            echo "******* ERROR: service '${SERVICE_NAME}' ships an Oracle schema but has no version-map entry at or before ${_target_version}"
            echo "******* Add it to $(resolve_version_map_file). Skipping the service instead would"
            echo "******* leave its schema silently unmanaged."
            __exit_code=1
            break
        fi

        if ! echo "${_resolved_version}" | grep -qE '^[0-9]+$'; then
            echo "******* ERROR: version-map entry for '${SERVICE_NAME}' at ${_target_version} is not a number: '${_resolved_version}'"
            __exit_code=1
            break
        fi

        echo "...Resolved target schema version for ${SERVICE_NAME}: ${_resolved_version}"
        export CURRENT_VERSION="${_resolved_version}"

        # Before anything is created: a service directory that ships no SQL is a
        # packaging error, and finding that out after the user exists is worse. It runs
        # AFTER the re-export above, not before it, because the baseline is named for
        # CURRENT_VERSION and the value the apply will use is the resolved one. Above the
        # re-export this gate would answer for metadata.bash's number while
        # _oracle_create_schema_from_baseline answered for the map's - two assertions about
        # two different filenames, agreeing today only because every shipped service happens
        # to declare what its map entry says. createOracleSchemaUser is still below, so the
        # property this gate exists for is unchanged.
        #
        # NOT for the manual rollback verb. It never applies a baseline, so it has no use for the
        # target's, and the next-version checklist deletes exactly that file: a tree carrying
        # 27-up.sql and 27-down.sql has no 26-up.sql, so rolling back to 26 from it would fail here
        # before the down script was reached.
        if [ "${_ORACLE_ROLLBACK_ONLY}" != "true" ] && ! _oracle_require_service_sql_tree "${SERVICE_NAME}"; then
            __exit_code=1
            break
        fi

        # BEFORE this service's schema is touched, and only for a down script EFS does not hold
        # yet: an existing copy is never replaced here. Oracle commits every DDL as it executes,
        # so a run can stamp the new SCHEMA_VERSION and still fail after it - and a NEW down
        # script stored only on success would then be missing from EFS exactly when the `helm
        # rollback` that follows needs it, because that rollback runs the OLDER image, which
        # does not carry it. Not replacing is what keeps this early: a run that never gets as
        # far as the schema - an unreachable database, a refused CREATE USER, every backoff
        # retry, an older image whose walk then fails - leaves every existing copy as it was.
        # Replacing one stays the job of the call after a successful run, below, as before; a
        # copy that differs from this image's is reported here and left for that call.
        #
        # Safe ahead of the walk too. Only versions this image carries are written and nothing is
        # removed or replaced, and for exactly those versions the walk reads this image's own
        # tree before EFS, so it never executes a copy written here; a NEWER release's script for
        # a version this image does not carry is left untouched for the walk to find.
        # Warning-only, and a no-op outside the chart-managed Job and when the image carries no
        # down script, which is the case for every service today.
        #
        # Not for the manual rollback verb, even with MANAGE_DB_SCHEMA=true inherited from the
        # environment: a rollback never needs to publish its own down scripts, and the refusal
        # below ("schema user does not exist") must leave no side effect behind. The managed
        # manageDbSchema path, which can walk down on a `helm rollback`, keeps the store.
        if [ "${_ORACLE_ROLLBACK_ONLY}" != "true" ]; then
            persist_all_down_sql_to_efs --no-clobber
        fi

        # The manual rollback verb must not create anything: a user that does not exist is
        # not a schema to roll back, and the creation below would turn a refused rollback into
        # an install with a freshly minted credential. 2 means the question could not be
        # answered, which is a failure and not "no".
        if [ "${_ORACLE_ROLLBACK_ONLY}" = "true" ]; then
            _oracle_schema_user_exists
            __exit_code=$?
            if [ ${__exit_code} -eq 1 ]; then
                echo "******* ERROR: schema user '${DB_USER}' does not exist, so there is nothing to roll back."
                echo "******* rollbackDbSchema never creates a user or a schema; use upgradeDbSchema or manageDbSchema."
                break
            fi
            if [ ${__exit_code} -ne 0 ]; then
                break
            fi
            # AND NOTHING ELSE BEFORE THE WALK. createOracleSchemaUser is not called on this
            # path even though the user exists: on an existing user it goes on to
            # _oracle_repair_missing_credential, which resets the password with ALTER USER and
            # rewrites the Secret whenever the credential is missing - and every pod still
            # holding the old password then fails ORA-01017. _oracle_ensure_service_alias is
            # skipped for the same reason: it may CREATE_SERVICE / START_SERVICE. The walk finds
            # the password through _oracle_resolve_service_password (the Secret, or
            # ORACLE_PASSWORD) and fails there if neither has it. Cleared here because
            # createOracleSchemaUser, which normally clears it per service, does not run.
            _ORACLE_SERVICE_PASSWORD=""
        else
            createOracleSchemaUser
            __exit_code=$?

            # Here rather than inside createOracleSchemaUser, which early-returns the moment the
            # schema user exists - so the CREATE USER block runs exactly once in the database's
            # lifetime and an alias call placed there would never fire on a re-install, an
            # upgrade or a retry. And before upgradeDBSchema, so a privilege failure aborts with
            # zero baseline DDL committed; Oracle commits every DDL as it executes.
            if [ ${__exit_code} -eq 0 ]; then
                _oracle_ensure_service_alias
                __exit_code=$?
            fi
        fi

        if [ ${__exit_code} -eq 0 ]; then
            upgradeDBSchema
            __exit_code=$?
        fi

        # After a SUCCESSFUL run only, and on every successful run rather than only when the
        # schema moved: a release that adds a down script without changing a version still
        # has to leave it where the next release's rollback will look. This is the call that
        # REPLACES an existing copy, so only a run that succeeded can change one; the early
        # call above only adds what is missing. No-op when the image carries no down script,
        # which is the case for every service today.
        #
        # Not for the manual rollback verb, as on PostgreSQL, whose manual rollback never
        # stores: a rollback has no down scripts of its own to publish, even when its walk
        # succeeds with MANAGE_DB_SCHEMA=true inherited from the environment.
        if [ ${__exit_code} -eq 0 ] && [ "${_ORACLE_ROLLBACK_ONLY}" != "true" ]; then
            persist_all_down_sql_to_efs
        fi

        if [ ${__exit_code} -ne 0 ]; then
            echo "******* ERROR: ${_label} failed for '${SERVICE_NAME}'. Exit code: ${__exit_code}"
            break
        fi
        echo "...Completed ${_label} for ${SERVICE_NAME}"
    done

    if [ ${__exit_code} -eq 0 ]; then
        echo -e "\n\n...Completed ${_label} for all eligible services"
    else
        echo "******* ERROR: ${_label} aborted - at least one service failed. Exit code: ${__exit_code}"
    fi

    if [ ${__exit_code} -eq 0 ] && [ "${ORACLE_SERVICE_ALIAS_MODE:-manage}" != "off" ]; then
        echo ""
        echo "...NOTE: the Oracle service aliases the applications connect through are created and"
        echo "...started by this Job, but Oracle does NOT restart a non-default service when the PDB"
        echo "...re-opens. After a database restart, a container restart or a PDB bounce, the"
        echo "...applications will answer ORA-12514 until this Job is re-run (which restarts the"
        echo "...aliases automatically) or a database administrator starts them by hand."
        echo "...See 'Oracle service aliases' in scripts/database/README.md."
    fi

    return ${__exit_code}
}

# OVERRIDE of postgres-helper.bash:1718. Chart-managed entry point.
manageDbSchemaCommand() {
    # Gates the EFS down-sql cache (persist_down_sql_to_efs), which is only meaningful under
    # the chart-managed Job: the manual verbs run without that volume mounted.
    export MANAGE_DB_SCHEMA=true
    _oracle_run_schema_action "Managed schema action" "$1"
}

# OVERRIDE of postgres-helper.bash:1550. upgradeDbCommand is inherited and calls this
# with "upgrade"; rollbackDbCommand is overridden and does not come through here, so the
# rollback branch only catches a direct caller and sends it the same way.
runManualSchemaAction() {
    local _action="$1"
    local _target_version="$2"

    if [ "${_action}" = "rollback" ]; then
        rollbackDbCommand "${_target_version}"
        return $?
    fi

    if [ "${_action}" != "upgrade" ]; then
        _oracle_refuse_downgrade "unknown schema action '${_action}'"
        return 1
    fi

    _oracle_run_schema_action "Manual upgrade" "${_target_version}"
}

# OVERRIDE of postgres-helper.bash:1134 / :1463 / :1539. The legacy no-argument
# `upgrade` flow reads CURRENT_VERSION straight out of metadata.bash and has no
# version-map. The Oracle tree has shipped a version-map from its first release, so
# these entry points exist only to say which verb to use instead.
setupPostgreSQLForService() {
    echo "******* ERROR: setupPostgreSQLForService has no Oracle equivalent"
    echo "******* Use: manageDbSchema <target_chart_version> or upgradeDbSchema <target_chart_version>"
    return 1
}

installOrUpgrade() {
    setupPostgreSQLForService
}

upgrade() {
    setupPostgreSQLForService
}

################################################################################
# Schema Version Checking
################################################################################

# Does this diagnostic text name an error that WAITING CANNOT FIX?
#
# check-schema-version retries a failed read because the commonest reason an init container
# cannot answer the question is that the database is still starting. That is true of a dead
# listener, a PDB still opening and a network timeout, and it is not true of these: Oracle
# refused the logon, refused the privilege, or the TLS handshake failed on its configuration
# (see _oracle_error_is_tls_config). None of them changes while the pod sits there, so
# retrying one costs the full 60 x 3s and then fails with the line it already printed on
# attempt 1 - three minutes per service, and a log that reads like a startup race when the
# real answer is a wrong password.
#
# An ALLOWLIST of refusals, not a denylist of transients: an ORA number nobody thought about
# keeps the retry, which is the safe direction. ORA-00942 is deliberately absent - it is the
# number the greenfield branch is built on, and _oracle_read_schema_version raises 2 for it
# only when its own existence probe could not answer either, which is itself a "cannot reach
# the database" answer.
#   $1 the text to classify
_oracle_error_never_resolves() {
    # ORA-01017 wrong password   ORA-01005 no password given   ORA-28000 account locked
    # ORA-28001 password expired ORA-01031 insufficient privileges
    printf '%s\n' "$1" | grep -qE 'ORA-01017|ORA-01005|ORA-28000|ORA-28001|ORA-01031' \
        || _oracle_error_is_tls_config "$1"
}

# Does this diagnostic text name a TLS handshake that failed on configuration? Under
# DB_SSL_MODE=verify-full these three arrive on attempt 1 and on every attempt after it.
#   ORA-29002 the server certificate does not name ORACLE_HOST (ssl_server_dn_match)
#   ORA-29024 the server certificate does not chain to the mounted CA
#   ORA-28864 TCPS was sent to a listener port that speaks plain TCP
#   $1 the text to classify
_oracle_error_is_tls_config() {
    printf '%s\n' "$1" | grep -qE 'ORA-29002|ORA-29024|ORA-28864'
}

# Can the applications actually reach this schema through the name they are given?
#
# Reached in a cluster by the check-schema-version init containers, which run this file
# through db-helper.bash on the Oracle arm. Read the note above _oracle_connect_service for
# what those containers must be given for it to answer the right question.
#
# What it is for. The gate above connects to MASTER_ORACLE_SERVICE - the PDB - because that
# is the one database the schema is certain to be in. The APPLICATIONS do not: they are
# handed //host:port/${DB_NAME}, an Oracle service alias. Those are different names, so a
# green schema-version check over an alias that is missing or stopped is a gate that passes
# and then lets the pod CrashLoop on ORA-12514 with nothing in the log saying why - the same
# shape as the defect the MASTER_ORACLE_SERVICE fix closed on the other side. This is the
# only place in the repo that can turn that into a named failure.
#
# A bare SELECT 1 FROM DUAL through the alias, with the credential this arm already resolved.
# It needs no dictionary privilege at all - only that the listener answers for the name -
# which is precisely the question, and it is the only form a least-privilege service account
# can ask.
#   $1 user  $2 password
_oracle_check_alias_reachable() {
    local _user="$1" _password="$2" _rc

    [ "${ORACLE_SERVICE_ALIAS_MODE:-manage}" = "off" ] && return 0
    # Nothing to test when the connection above already went through the alias.
    [ -z "${MASTER_ORACLE_SERVICE}" ] && return 0
    [ "${MASTER_ORACLE_SERVICE}" = "${DB_NAME}" ] && return 0

    _oracle_exec "${_user}" "${_password}" "${DB_NAME}" "" query >/dev/null 2>&1 <<'EOF'
SELECT 1 FROM DUAL;
EOF
    _rc=$?
    [ ${_rc} -eq 0 ] && return 0

    echo "ERROR: the schema is present and at the right version, but the Oracle service alias"
    echo "ERROR: '${DB_NAME}' is not answering. This service's applications connect to"
    echo "ERROR: $(_oracle_connect_identifier "${DB_NAME}") and will fail ORA-12514."
    echo "ERROR:"
    echo "ERROR: The usual cause is a database or container restart. Oracle keeps a service's"
    echo "ERROR: DEFINITION across a restart but starts only the PDB's default service when the"
    echo "ERROR: PDB re-opens, so the alias comes back defined and stopped."
    echo "ERROR:"
    echo "ERROR: Fix, either of:"
    echo "ERROR:   * re-run the Control Plane schema-management Job - it restarts every alias"
    echo "ERROR:     it manages, every time it runs; or"
    echo "ERROR:   * connected to the PDB as an account holding ALTER SYSTEM and EXECUTE ON"
    echo "ERROR:     SYS.DBMS_SERVICE:  BEGIN DBMS_SERVICE.START_SERVICE('${DB_NAME}'); END;  /"
    echo "ERROR:"
    echo "ERROR: To stop the database dropping the alias on the next restart, have a DBA open"
    echo "ERROR: the PDB with  ALTER PLUGGABLE DATABASE <pdb> OPEN SERVICES = ALL;"
    echo "ERROR: See 'Oracle service aliases' in scripts/database/README.md."
    return 1
}

# OVERRIDE of postgres-helper.bash:205. Used by init containers to hold a pod back
# until its schema is at the version the image expects. That expected version comes
# from the service's own metadata.bash, not from the version-map: the question being
# asked is "is the database ready for THIS image".
check-schema-version() {
  local _service_name="${1:-}"
  local _requested_host="${2:-${ORACLE_HOST}}"
  local _requested_port="${3:-${ORACLE_PORT}}"

  if [ -z "${_service_name}" ]; then
    echo "ERROR: Service name is required"
    echo "Usage: check-schema-version <service_name> [host] [port]"
    return 1
  fi

  if [ -z "${DB_PREFIX}" ]; then
    echo "ERROR: DB_PREFIX is required"
    echo "Set DB_PREFIX to the controlPlaneInstanceId value with underscore suffix (global.tibco.controlPlaneInstanceId from tibco-cp-chart)"
    echo "Example: if controlPlaneInstanceId is 'cp1', then export DB_PREFIX=\"cp1_\""
    return 1
  fi

  if [ -z "${_requested_host}" ] || [ -z "${_requested_port}" ]; then
    echo "ERROR: Missing required database connection parameters"
    echo "Required environment variables: ORACLE_HOST, ORACLE_PORT"
    return 1
  fi
  # Dynamic scope: the exec primitives read these two globals.
  local ORACLE_HOST="${_requested_host}"
  local ORACLE_PORT="${_requested_port}"

  # Checked against the host and port this check will actually use, and before the retry
  # loop: a refused TLS setting surfaces there as a failed read and would be retried 60 times.
  _oracle_validate_tls_config || return 1

  local _metadata_file=""
  if [ -n "${ORACLE_SCRIPTS_LOCATION}" ]; then
    _metadata_file="${ORACLE_SCRIPTS_LOCATION}/${_service_name}/scripts/metadata.bash"
  else
    local _script_dir
    _script_dir="$(dirname "${BASH_SOURCE[0]}")"
    if [ -d "${_script_dir}/oracle/tibco-cp-base" ]; then
      _metadata_file="${_script_dir}/oracle/tibco-cp-base/${_service_name}/scripts/metadata.bash"
    elif [ -d "/opt/tibco/tsc/scripts/oracle/tibco-cp-base" ]; then
      _metadata_file="/opt/tibco/tsc/scripts/oracle/tibco-cp-base/${_service_name}/scripts/metadata.bash"
    else
      echo "ERROR: Cannot locate the Oracle scripts directory. Set ORACLE_SCRIPTS_LOCATION."
      return 1
    fi
  fi

  if [ ! -f "${_metadata_file}" ]; then
    echo "ERROR: Metadata file not found: ${_metadata_file}"
    return 1
  fi

  # Explicit and glob-free, for the reason given at the same reset in the service loop.
  unset DB_NAME DB_SCHEMA DB_USER ORACLE_SCHEMA ORACLE_SERVICE ORACLE_USER CURRENT_VERSION
  # shellcheck disable=SC1090
  source "${_metadata_file}"

  if [ -z "${DB_NAME}" ] || [ -z "${DB_USER}" ] || [ -z "${CURRENT_VERSION}" ]; then
    echo "ERROR: Missing required variables in metadata file: ${_metadata_file}"
    echo "Required: DB_NAME, DB_USER, CURRENT_VERSION"
    return 1
  fi

  if [ -n "${ORACLE_SERVICE}${ORACLE_USER}${ORACLE_SCHEMA}${DB_SCHEMA}" ]; then
    echo "ERROR: metadata.bash for service '${_service_name}' declares a retired identifier"
    echo "ERROR: (ORACLE_SERVICE / ORACLE_USER / ORACLE_SCHEMA / DB_SCHEMA). The contract is"
    echo "ERROR: DB_NAME + DB_USER; the schema is derived from DB_USER and must not be declared."
    return 1
  fi

  # The emptiness gate above says the values are there; this says they are usable. Both are
  # spliced into the probe, so the check comes before the connection.
  _oracle_validate_service_identifiers "${_service_name}" || return 1

  # Least privilege first: an init container is given the service's own credential.
  # Fall back to the administrative account so the check also works from the schema
  # Job, which has no per-service password.
  local _conn_user _conn_password _conn_service
  if [ -n "${ORACLE_PASSWORD}" ]; then
    _conn_user="${DB_USER}"
    _conn_password="${ORACLE_PASSWORD}"
    # Through _oracle_connect_service, and NOT the bare DB_NAME this used to use, so
    # that the readiness gate looks in the database the schema was actually created in. The
    # two are not the same thing: DB_NAME is "${DB_PREFIX}tscutdb", the per-service alias
    # the applications are given, and nothing in this repo registers it with the
    # listener yet. Measured against Oracle Free 23ai with the schema present and
    # correct, this arm answered ORA-12514 "Service cp1_tscutdb is not registered with the
    # listener" on all 60 attempts and then failed - while the master arm below, which
    # already honoured the override, passed on its first.
    #
    # This makes the two arms agree; it does not on its own make the init container work.
    # A pod is given ORACLE_PASSWORD and its own connection details, so unless the chart
    # also projects MASTER_ORACLE_SERVICE into it, the fallback here is still the
    # unregistered name. That part is chart-side and is not in this change.
    _conn_service="$(_oracle_connect_service)"
  else
    echo "...ORACLE_PASSWORD is not set; checking with the master account"
    export-master-oracle-credentials || return 1
    _conn_user="${MASTER_ORACLE_USER}"
    _conn_password="${MASTER_ORACLE_PASSWORD}"
    _conn_service="$(_oracle_connect_service)"
  fi

  echo "Checking schema version for service: ${_service_name}"
  echo "Service: ${DB_NAME}"
  echo "Schema: ${DB_USER}"
  echo "Expected version: ${CURRENT_VERSION}"

  local _max_attempts=60
  local _attempt=1
  local _db_version=""
  local _read_rc=0
  local _read_err_file _read_err

  while [ ${_attempt} -le ${_max_attempts} ]; do
    echo "Attempt ${_attempt}/${_max_attempts}: Checking schema version..."

    # The diagnostics are captured as well as relayed, because the retry decision below is
    # made on the Oracle number in them. Same separate-stderr idiom as the probes themselves:
    # the value on stdout is the version and nothing else.
    _read_err_file="$(mktemp)" || {
      echo "ERROR: Failed to create a temporary file for the schema-version read"
      return 1
    }
    _db_version="$(_oracle_read_schema_version "${_conn_user}" "${_conn_password}" "${_conn_service}" "$(_oracle_schema_name)" 2>"${_read_err_file}")"
    _read_rc=$?
    _read_err="$(cat "${_read_err_file}" 2>/dev/null)"
    _oracle_relay_stderr "${_read_err_file}"

    if [ ${_read_rc} -eq 0 ]; then
      if [ "${_db_version}" = "${CURRENT_VERSION}" ]; then
        echo "Schema version check passed: ${_db_version}"
        _oracle_check_alias_reachable "${_conn_user}" "${_conn_password}" || return 1
        return 0
      fi
      echo "Schema version mismatch - Current: '${_db_version}', Expected: '${CURRENT_VERSION}'"
    elif [ ${_read_rc} -eq 1 ]; then
      echo "No SCHEMA_VERSION table in schema '${DB_USER}' - the schema is not initialized yet (Expected: '${CURRENT_VERSION}')"
    elif _oracle_error_never_resolves "${_read_err}"; then
      # Oracle refused the logon or the privilege. The remaining attempts would print this
      # same line and then fail anyway, so fail on the first one and say why.
      echo "ERROR: SCHEMA_VERSION could not be read in schema '${DB_USER}' because Oracle refused the connection, not because the database is still starting"
      if _oracle_error_is_tls_config "${_read_err}"; then
        echo "ERROR: See the ORA- number above - a failed TLS handshake does not resolve by waiting, so this is not retried"
        echo "ERROR: With DB_SSL_MODE=verify-full, check that ORACLE_PORT is the TCPS listener, that the mounted CA signed the server certificate, and that the certificate names '${ORACLE_HOST}'"
        return 1
      fi
      echo "ERROR: See the ORA- number above - a rejected credential or a missing privilege does not resolve by waiting, so this is not retried"
      echo "ERROR: Check the ORACLE_PASSWORD this pod is given against the ${_service_name}-oracle-credential secret, and that '${_conn_user}' may read ${DB_USER}.SCHEMA_VERSION"
      return 1
    else
      # Deliberately still a retry and not an abort: this is an init container, and the
      # commonest reason the read cannot be answered is that the listener is not up yet.
      # The message says which of the two it is so the log does not read as "not
      # initialized" when the real answer is a rejected password.
      echo "SCHEMA_VERSION could not be read in schema '${DB_USER}' - see the Oracle error above; retrying in case the database is still starting"
    fi

    echo "Waiting 3 seconds before retry..."
    sleep 3
    _attempt=$((_attempt + 1))
  done

  echo "ERROR: Schema version check failed after ${_max_attempts} attempts"
  echo "Current version: ${_db_version:-unknown}, expected: ${CURRENT_VERSION}"
  return 1
}

################################################################################
# Deletion
################################################################################

# Remove the Kubernetes Secret holding a schema user's password - or, with
# NO_KUBECTL_ACCESS, append the command that removes it to the script an operator runs.
#
# CALLED ONLY WHERE THIS RUN DROPPED THE ACCOUNT AND WATCHED IT LEAVE THE DICTIONARY, which
# is what the name of this function is for. The Secret and the account it authenticates are
# a pair: this runner is the only thing that writes <service>-oracle-credential
# (createUpdateOracleUserSecret), the password is generated here and Oracle keeps no
# plaintext of it, and no chart template declares the Secret as a resource - so it carries
# no Helm ownership and `helm uninstall` never reaps it either. The two failure directions
# are not symmetric. Removing the credential while the account survives strands every pod
# still holding it for the rest of the uninstall window, and is repaired only by a later
# manage run, which re-derives a password through the master account. Leaving the credential
# behind when the account is gone is inert: it authenticates nothing. So the one call site
# spends the first direction only against evidence THIS run produced - it found the account,
# dropped it, and re-read the dictionary. An "it was already absent" answer is NOT that
# evidence, and deleteOracleSchemaUser's early return does not call here at all.
#
# The name is derived here rather than passed in, in the same spelling
# createUpdateOracleUserSecret uses, so the two sides cannot drift apart.
#
# RETURNS 0 ONLY IF THE SECRET IS GONE. This used to send stderr to /dev/null and answer
# every non-zero exit with "not found or already deleted", so a Forbidden, an unreachable
# API server and an admission rejection all read as the benign case, in a message that
# asserted the opposite of what happened, with the status dropped - and the teardown went on
# to print "Deleted all Oracle schemas and users" over a credential still sitting in the
# namespace. That wording was carried over from the runner that deleted the Secret
# unconditionally and outside the gate; this one makes the deletion the single point at
# which the credential actually goes, so the gap became load-bearing.
#
# So: THE DELETE ASKS FOR --ignore-not-found, which makes the ordinary re-run - a teardown
# run twice over the same namespace - exit 0 with nothing on stdout, so an absent Secret is
# a status rather than a sentence to be parsed. Every non-zero exit is then a refusal:
# printed VERBATIM and returned non-zero.
#
# A text match survives only as the fallback for a kubectl too old for that flag, and only
# for a message that is BOTH a NotFound and about THIS Secret. It used to be
# `*NotFound*|*"not found"*`, a bare substring match that also answered
# `bash: kubectl: command not found` (rc 127, where no kubectl ran at all),
# `Error from server (NotFound): the server could not find the requested resource` (a 404
# from a mis-proxied or aggregated API server, which is about the ENDPOINT and not about a
# Secret) and `namespaces "x" not found`. Each of those returned 0 and printed "not found or
# already deleted" over a credential still sitting in the namespace, recorded nothing, and
# let the teardown sign off clean - the exact shape the paragraph above exists to close.
# rc 127 is refused on its own line, ahead of any text, for the reason it is special: a
# binary that never ran cannot have produced evidence about anything.
#
# THE CALL SITE DOES NOT TURN THAT STATUS INTO A FAILED TEARDOWN - see it for the argument -
# so the function also records what it could not remove in _ORACLE_CREDENTIALS_LEFT_BEHIND.
# That is what keeps teardownOracleEnvironment from printing a bare "Deleted all Oracle
# schemas and users" over a Secret a kubectl denial left in the namespace, WITHOUT giving
# the loop a second way to break. Recorded here rather than at the call site because this
# is the only place that knows the delete was attempted and refused, and a call site added
# later cannot forget to do it.

# THREE SIGNALS, BECAUSE THE OUTCOMES NEED DIFFERENT WORDS. All space-separated, all read
# only by teardownOracleEnvironment, and all reset there per run.
#
#   _ORACLE_CREDENTIALS_LEFT_BEHIND  deletes that were ISSUED AND DENIED. Appended to by
#                                    _oracle_delete_credential_secret, which is the only
#                                    place that knows a delete was attempted and refused.
#   _ORACLE_CREDENTIALS_KEPT         Secrets deleteOracleSchemaUser decided ON PURPOSE not
#                                    to remove - the already-absent-user early return and
#                                    the indeterminate post-drop re-read. "could not be
#                                    removed" would be false of these: no delete was issued.
#   _ORACLE_DROPS_UNCONFIRMED        services whose DROP USER exited 0 but whose follow-up
#                                    dictionary read could not be answered. THE DISTINCTION
#                                    THAT MATTERS: the other two are Kubernetes-side
#                                    outcomes over a database change this run WATCHED
#                                    complete, so "dropped every schema" stays true of
#                                    them. This one is a DATABASE-side unknown, and a
#                                    summary claiming the drop happened would be asserting
#                                    exactly what the run failed to establish.
#
# They are separate rather than merged because the summary has to say which it is, and a
# single list would force one wording onto all three. What they share is the thing that
# matters: a run with ANY of them non-empty must not close with "Deleted all Oracle schemas
# and users", because either a credential of this chart group's is still in the namespace or
# a schema this run tried to drop was never confirmed gone.
_ORACLE_CREDENTIALS_LEFT_BEHIND=""
_ORACLE_CREDENTIALS_KEPT=""
_ORACLE_DROPS_UNCONFIRMED=""

_oracle_delete_credential_secret() {
    local _secret_name="${SERVICE_NAME}-oracle-credential"
    local _err _rc

    if [ "${NO_KUBECTL_ACCESS}" = "true" ]; then
        local _delete_commands_file="kubectl-delete-secret-commands.sh"
        if [ ! -f "${_delete_commands_file}" ]; then
            cat > "${_delete_commands_file}" << EOF
#!/bin/bash
# Kubernetes secret deletion commands
# Generated by oracle-helper.bash
#
# Instructions:
# 1. Review the commands below
# 2. Update the NAMESPACE variable if needed
# 3. Run this script in your Kubernetes environment

# Set the target namespace
$(if [ -n "${POD_NAMESPACE}" ]; then echo "export NAMESPACE=\"${POD_NAMESPACE}\""; else echo "# export NAMESPACE=\"your-namespace-here\"  # Uncomment and set your target namespace"; fi)

EOF
            chmod +x "${_delete_commands_file}"
        fi
        echo "kubectl delete secret ${_secret_name} -n \${NAMESPACE}" >> "${_delete_commands_file}"
        return 0
    fi

    # STDOUT folded into STDERR on purpose: the only thing on stdout is kubectl's own
    # "secret ... deleted" line, which this function replaces with its own, and a failure
    # message split across two captures cannot be printed back in one piece.
    _err="$(kubectl delete secret "${_secret_name}" -n "${POD_NAMESPACE}" --ignore-not-found 2>&1)"
    _rc=$?

    if [ ${_rc} -eq 0 ]; then
        # BOTH HALVES OF THIS ARM SUCCEEDED; only the sentence differs. With
        # --ignore-not-found kubectl answers a Secret that was not there with silence, and a
        # delete that landed with its own "secret ... deleted" line, so emptiness is the
        # discriminator - and reporting a deletion that did not happen is the inaccuracy
        # the rest of this function exists to avoid.
        if [ -z "${_err}" ]; then
            echo "...Secret ${_secret_name} not found or already deleted"
        else
            echo "...Deleted secret ${_secret_name}"
        fi
        return 0
    fi

    case "${_rc}:${_err}" in
        # No kubectl ran, so nothing it printed is evidence about a Secret.
        127:*)
            ;;
        # The older-kubectl fallback: a NotFound that names the Secret this call asked for.
        *"(NotFound)"*"${_secret_name}"*)
            echo "...Secret ${_secret_name} not found or already deleted"
            return 0
            ;;
    esac

    echo "******* WARNING: could not delete secret ${_secret_name} (kubectl exited ${_rc}):"
    echo "${_err}"
    _ORACLE_CREDENTIALS_LEFT_BEHIND="${_ORACLE_CREDENTIALS_LEFT_BEHIND} ${_secret_name}"
    return 1
}

# How long DROP USER keeps trying while the account still has sessions. Attempts, not
# seconds, so the bound holds however long one SQL*Plus round trip takes; the defaults give
# a pod that is still inside a 30-second termination grace period time to go away.
ORACLE_DROP_USER_ATTEMPTS="${ORACLE_DROP_USER_ATTEMPTS:-12}"
ORACLE_DROP_USER_RETRY_INTERVAL="${ORACLE_DROP_USER_RETRY_INTERVAL:-5}"

# End every session logged on as DB_USER, so DROP USER ... CASCADE is not refused with
# ORA-01940. Returns 0 when the kill loop ran, non-zero when it could not (the caller
# degrades to retrying the drop - see _oracle_drop_schema_user).
#
# NEEDS TWO PRIVILEGES BEYOND WHAT CREATE/DROP USER NEED: SELECT on V_$SESSION (directly, or
# through SELECT_CATALOG_ROLE / SELECT ANY DICTIONARY) and ALTER SYSTEM. Both are documented
# with the other administrative grants in scripts/database/README.md. The query is dynamic
# SQL on purpose, so the block compiles for any account: one that cannot read V$SESSION fails
# at the OPEN with ORA-00942, which SQL*Plus reports as an ordinary error and the caller
# turns into the degraded path, instead of a PL/SQL compile error naming a line number.
#
# ORA-00030 (the session ended between the read and the kill) and ORA-00031 (already marked
# for kill) are the two outcomes that mean the session is on its way out, so neither stops
# the loop. Anything else - ORA-01031 for a missing ALTER SYSTEM above all - is raised.
_oracle_end_user_sessions() {
    _oracle_exec_master "" ddl <<EOF
DECLARE
  TYPE t_cur IS REF CURSOR;
  c        t_cur;
  v_sid    NUMBER;
  v_serial NUMBER;
BEGIN
  OPEN c FOR 'SELECT SID, SERIAL# FROM V\$SESSION WHERE USERNAME = :u' USING UPPER('${DB_USER}');
  LOOP
    FETCH c INTO v_sid, v_serial;
    EXIT WHEN c%NOTFOUND;
    BEGIN
      EXECUTE IMMEDIATE 'ALTER SYSTEM KILL SESSION ''' || v_sid || ',' || v_serial || ''' IMMEDIATE';
    EXCEPTION WHEN OTHERS THEN
      IF SQLCODE NOT IN (-30, -31) THEN
        CLOSE c;
        RAISE;
      END IF;
    END;
  END LOOP;
  CLOSE c;
END;
/
EOF
}

# DROP USER ${DB_USER} CASCADE, with the account first locked and its sessions ended, and
# the drop retried for a bounded time while Oracle still answers ORA-01940.
#
# THE ORDER MATTERS. ACCOUNT LOCK first, so a connection pool that is still alive cannot
# log a fresh session straight back on behind the kill; then the kill; then the drop. A
# killed session can linger in V$SESSION as KILLED until PMON cleans it up, and that is
# what the retry is for - each attempt ends whatever sessions are still there first.
#
# IT NEVER FAILS HARDER THAN A BARE DROP DID. A lock or kill the administrative account is
# not allowed to issue is a WARNING, and the run degrades to the bounded retry: a drop with
# no session left to block it succeeds exactly as before, and one that is still blocked
# fails with the same ORA-01940 it always did, only later. Any error other than ORA-01940
# fails the drop at once, as before. A drop that finally fails UNLOCKS the account again
# (best effort), so a teardown that did not happen does not leave a locked schema behind
# for anything that still uses it.
_oracle_drop_schema_user() {
    local _attempt=1 _out _rc _locked=false _kill=true

    if _oracle_exec_master "" ddl <<EOF
ALTER USER ${DB_USER} ACCOUNT LOCK;
EOF
    then
        _locked=true
    else
        echo "******* WARNING: could not lock '${DB_USER}' before dropping it; a pool that is still"
        echo "******* alive may log back on between the session kill and the drop (the retry covers it)."
    fi

    while :; do
        # Tried until it is first refused, then not again: the refusal is a missing grant,
        # and repeating it would only print the same ORA- line on every attempt.
        if [ "${_kill}" = "true" ] && ! _oracle_end_user_sessions; then
            echo "******* WARNING: could not end the sessions of '${DB_USER}' - the administrative account"
            echo "******* needs SELECT on V_\$SESSION and ALTER SYSTEM for that (see the ORA- line above)."
            echo "******* Falling back to retrying DROP USER while the sessions close on their own."
            _kill=false
        fi

        _out="$(_oracle_exec_master "" ddl 2>&1 <<EOF
DROP USER ${DB_USER} CASCADE;
EOF
)"
        _rc=$?
        printf '%s\n' "${_out}"

        if [ ${_rc} -eq 0 ]; then
            return 0
        fi

        if ! printf '%s\n' "${_out}" | grep -q 'ORA-01940'; then
            break
        fi

        if [ ${_attempt} -ge "${ORACLE_DROP_USER_ATTEMPTS}" ]; then
            echo "******* '${DB_USER}' still has a connected session after ${_attempt} attempt(s) (ORA-01940)."
            break
        fi

        echo "...'${DB_USER}' is still connected (ORA-01940); retrying in ${ORACLE_DROP_USER_RETRY_INTERVAL}s (attempt ${_attempt}/${ORACLE_DROP_USER_ATTEMPTS})"
        sleep "${ORACLE_DROP_USER_RETRY_INTERVAL}"
        _attempt=$((_attempt + 1))
    done

    if [ "${_locked}" = "true" ]; then
        _oracle_exec_master "" ddl <<EOF || echo "******* WARNING: could not unlock '${DB_USER}' after the failed drop; unlock it by hand."
ALTER USER ${DB_USER} ACCOUNT UNLOCK;
EOF
    fi
    return ${_rc}
}

# Drop a service's schema user and everything it owns.
#
# THE TWO ENGINES DELIBERATELY DIFFER ON DELETE_DB_ACL, and a reader comparing them should
# know which way round. Here the credential secret is removed only from INSIDE the gate and
# only where THIS RUN dropped the account and re-read the dictionary to see it go, so
# DELETE_DB_ACL=false keeps the user and keeps its secret - and so does an account that was
# already absent when this run started, which is argued at that arm. In postgres-helper.bash,
# deleteDatabaseSchemaUser drops the role
# inside its gate and then deletes <service>-postgres-credential from OUTSIDE it, keyed only
# on the preceding exit code - which is still 0 when the gate was skipped - so there the
# same value keeps the role and destroys the only copy of its password. That divergence is
# the point rather than an oversight: a surviving account whose credential has been
# destroyed is the half-state this function exists to make unreachable.
deleteOracleSchemaUser() {
    local __exit_code=0 _user_state

    if [ "${DELETE_DB_ACL}" = "true" ]; then
        _oracle_schema_user_exists
        _user_state=$?

        if [ ${_user_state} -eq 2 ]; then
            return 1
        fi

        if [ ${_user_state} -ne 0 ]; then
            echo "...Skipping deletion for '${SERVICE_NAME}' (schema user '${DB_USER}' not found)"
            # THIS ARM TOUCHES NOTHING IN KUBERNETES, and says so, because the Job log is
            # the only place an operator would ever find out. All this run knows is one
            # answer about one name: COUNT(*) FROM ALL_USERS for '${DB_USER}' inside
            # ${MASTER_ORACLE_SERVICE:-${DB_NAME}} came back 0. The Secret is named for
            # SERVICE_NAME, which carries neither the DB_PREFIX the Control Plane instance id
            # is rendered into nor the PDB that was probed, so "that account is absent" is not
            # "this Secret is mine to delete" - a cleanup Job rendered with another instance's
            # id reads absent for every service while the credentials it would remove are
            # still unlocking live schemas.
            echo "******* NOTICE: the secret ${SERVICE_NAME}-oracle-credential is left in place - nothing"
            echo "******* in this run can prove it belongs to the instance this Job was rendered for."
            echo "******* Nothing else reaps that secret either: remove it by hand once you have"
            echo "******* confirmed no schema user still uses it."
            # Recorded so the teardown's closing sentence names it. This notice is a per-
            # service line somewhere in the middle of the log; the summary is the part an
            # operator reads, and it must not claim a clean sweep over a credential this
            # run chose to keep.
            _ORACLE_CREDENTIALS_KEPT="${_ORACLE_CREDENTIALS_KEPT} ${SERVICE_NAME}-oracle-credential"
            return 0
        fi

        # Inside the DELETE_DB_ACL gate on purpose: DELETE_DB_ACL=false means "leave the
        # database objects alone", and because the credential is only meaningful while the
        # schema it unlocks exists, leaving the schema means leaving the credential too -
        # the Secret is removed only where the user it authenticates is provably gone.
        # Removing a service while leaving the user it fronts is incoherent with the same
        # reading. And only in 'manage' mode - in verify/off this runner did not create the
        # alias and it is not ours to remove.
        #
        # STOP before DELETE, and both before DROP USER: DELETE_SERVICE on a running service
        # is refused, and a session still connected through the alias makes DROP USER CASCADE
        # fail ORA-01940, which the comment below already warns about. Stopping the service is
        # the only part of that under this runner's control.
        #
        # Same dictionary re-check as the create path, for the same reason: no error number is
        # hardcoded, so "already stopped" and "does not exist" cost nothing and a real
        # privilege failure is still re-raised.
        if [ "${ORACLE_SERVICE_ALIAS_MODE:-manage}" = "manage" ]; then
            echo "...Stopping and deleting service alias '${DB_NAME}'"
            _oracle_exec_master "" ddl <<EOF
DECLARE
  n_found NUMBER;
BEGIN
  BEGIN
    DBMS_SERVICE.STOP_SERVICE(service_name => '${DB_NAME}');
  EXCEPTION WHEN OTHERS THEN
    SELECT COUNT(*) INTO n_found FROM V\$ACTIVE_SERVICES WHERE UPPER(NAME) = UPPER('${DB_NAME}');
    IF n_found > 0 THEN RAISE; END IF;
  END;
  BEGIN
    DBMS_SERVICE.DELETE_SERVICE(service_name => '${DB_NAME}');
  EXCEPTION WHEN OTHERS THEN
    SELECT COUNT(*) INTO n_found FROM ALL_SERVICES WHERE UPPER(NAME) = UPPER('${DB_NAME}');
    IF n_found > 0 THEN RAISE; END IF;
  END;
END;
/
EOF
            __exit_code=$?
            if [ ${__exit_code} -ne 0 ]; then
                echo "******* ERROR: Failed to remove service alias '${DB_NAME}'. Exit code: ${__exit_code}"
                return ${__exit_code}
            fi
        fi

        # A schema IS a user in Oracle, so this is the equivalent of the Postgres
        # DROP DATABASE + DROP USER pair. A session still connected as the user makes it
        # fail with ORA-01940, and "the workloads are gone" is NOT something this Job can
        # rely on: a post-delete hook starts once Helm has deleted the objects, not once
        # their pods have finished terminating, so a pod in its grace period - or a pool
        # that has not closed yet - is still logged on. _oracle_drop_schema_user locks the
        # account, ends its sessions and retries the drop for a bounded time on ORA-01940,
        # the Oracle counterpart of the pg_terminate_backend step in postgres-helper.bash.
        echo "...Dropping schema user '${DB_USER}' and all objects it owns"
        _oracle_drop_schema_user
        __exit_code=$?

        if [ ${__exit_code} -ne 0 ]; then
            echo "******* ERROR: Failed to drop schema user '${DB_USER}'. Exit code: ${__exit_code}"
            return ${__exit_code}
        fi

        # RE-PROBE THE DICTIONARY before the credential goes. The check above is the DROP's
        # exit status, and an exit status is not a dictionary read: SQL*Plus can report
        # success over a statement that did not take effect, which is a shape this file
        # already defends once (the ORA-/SP2- scan in _oracle_exec, there because
        # `EXIT SQL.SQLCODE` truncates an ORA- number to 8 bits and lands on 0). That scan
        # covers the error it can see in the output; it cannot cover one that never printed.
        # Deleting the credential of an account that survived is the expensive direction, so
        # it is spent only against the dictionary saying the account is no longer there.
        #
        # An INDETERMINATE re-probe KEEPS the Secret, for the same reason the probe at the
        # top of this function refuses to go on: a question that could not be answered is
        # not an answer. If the DROP did land, that leaves an inert Secret behind - the
        # cheap direction, and the only path in this function where a dropped schema keeps
        # its credential.
        _oracle_schema_user_exists
        _user_state=$?

        if [ ${_user_state} -eq 1 ]; then
            # THE ONLY PLACE THE CREDENTIAL IS EVER REMOVED, and the evidence behind it is
            # this run's own: it found the account, dropped it, and re-read the dictionary to
            # see it gone. That is a stronger thing than the early return above has, which is
            # why that one deletes nothing - an account that was absent before this run
            # started says nothing about who the Secret belongs to.
            #
            # THE DELETE'S FAILURE IS WARNED, NOT RETURNED. It was tempting to fail here on
            # the grounds that "the schema is gone and its password was not removed", but
            # that password belongs to a user that has just been DROPPED: it authenticates
            # nothing. Failing would stop teardownOracleEnvironment's loop, abandoning every
            # service sorting after this one with its SCHEMA intact, and at the backoffLimit 0
            # of charts/tibco-cp-base/charts/tp-cp-core/templates/jobs-cleanup.yaml it would
            # fail `helm uninstall` outright - on every attempt, because an RBAC denial, an
            # admission webhook or a finalizer answers a retry exactly as it answered the
            # first try. _oracle_delete_credential_secret has already printed the kubectl
            # error verbatim and recorded the Secret, so the teardown's closing sentence names
            # it rather than claiming a clean sweep.
            _oracle_delete_credential_secret || true
        elif [ ${_user_state} -eq 0 ]; then
            echo "******* WARNING: DROP USER reported success but '${DB_USER}' is still in the"
            echo "******* dictionary. Keeping secret ${SERVICE_NAME}-oracle-credential - the account"
            echo "******* it authenticates still exists, and this run holds the only copy of its"
            echo "******* password until a later manage run re-derives one through the master account."
            # FAILS THE SERVICE. The DROP is the one irreversible step here and the
            # dictionary says it did not happen, so the teardown has not done what it is
            # about to report. It also restores the retry the mcp-hub cleanup Job bought on
            # its Oracle arm with backoffLimit 2
            # (charts/tibco-cp-mcp-hub/charts/mcp-hub-webserver/templates/jobs-cleanup.yaml):
            # a second attempt finds the user still present, re-enters the real delete path
            # and converges, which a 0 return denies. The tp-cp-core cleanup Job runs at
            # backoffLimit 0, so there this buys no retry - it turns a teardown that would
            # have reported success over a live schema into a post-delete hook that fails
            # where somebody can see it, which is the whole point.
            __exit_code=1
        else
            echo "******* WARNING: could not re-check whether '${DB_USER}' is gone after DROP USER."
            echo "******* Keeping secret ${SERVICE_NAME}-oracle-credential rather than removing a"
            echo "******* credential whose account this run cannot prove is gone. The DROP itself"
            echo "******* reported success, so this run is NOT treating that as a failed teardown."
            # Recorded for the same reason as the early return above: the status is 0, so the
            # summary is the only thing standing between this and a log that reads as a
            # completed cleanup.
            _ORACLE_CREDENTIALS_KEPT="${_ORACLE_CREDENTIALS_KEPT} ${SERVICE_NAME}-oracle-credential"
            # AND recorded as a DATABASE-side unknown, which the credential lists are not.
            # The other two signals describe a Kubernetes outcome over a drop this run
            # watched land, so "dropped every schema" remains true under them. Here the
            # re-read never answered, so that sentence would assert the one thing this
            # branch could not establish - and status 0 means nothing else will say so.
            _ORACLE_DROPS_UNCONFIRMED="${_ORACLE_DROPS_UNCONFIRMED} ${SERVICE_NAME}"
            # THE TWO ARMS DIFFER ON STATUS ON PURPOSE, and this is the half that does NOT
            # fail. Above, the dictionary answered and said the account is still there: that
            # is evidence the DROP did not land, and stopping is right. Here the dictionary
            # did not answer at all, and an unanswerable re-read after a DROP that exited 0 -
            # and passed the ORA-/SP2- scan in _oracle_exec - is the ABSENCE of evidence, not
            # evidence of absence of effect. _oracle_schema_user_exists returns 2 for purely
            # local reasons too: a failed mktemp lands on it, as does any listener blip or
            # any output _oracle_single_number cannot parse.
            #
            # Failing here cost more than it could ever buy. teardownOracleEnvironment breaks
            # its service loop on the first non-zero return, so one unreadable dictionary
            # abandoned every service sorting after it - their schemas AND their credentials
            # survived a teardown that had already dropped this one. And the post-delete hook
            # Job in charts/tibco-cp-base/charts/tp-cp-core/templates/jobs-cleanup.yaml runs
            # at backoffLimit 0, so `helm uninstall` of tibco-cp-base failed outright on a
            # transient read where it had always succeeded.
            #
            # So the Secret is kept - that part is unchanged, and it is kept for the same
            # reason on BOTH arms: not being able to prove the account is gone is not
            # permission to destroy the only copy of its password. What is not kept is the
            # failure: this arm returns the DROP's own status, which is 0.
        fi
    else
        # The cost of pairing the secret with the account, said out loud. No chart template
        # declares <service>-oracle-credential, so it carries no Helm ownership and
        # `helm uninstall` never reaps it: with the gate false this runner returns having
        # touched nothing in Kubernetes, and that secret stays in the namespace for good
        # unless somebody removes it. Named here because the Job log is the only place an
        # operator would ever find out.
        echo "******* NOTICE: DELETE_DB_ACL=false - schema user '${DB_USER}' is left in place, and"
        echo "******* with it the secret ${SERVICE_NAME}-oracle-credential that unlocks it. Nothing"
        echo "******* else reaps that secret: remove it by hand when the schema is finally dropped."
    fi

    return ${__exit_code}
}

# Delete every Oracle schema this chart group owns.
teardownOracleEnvironment() {
    local __exit_code=0
    # Per run, not per process: deleteDB can be called twice in one shell, and a list
    # carried over from the first call would name Secrets the second one never touched.
    _ORACLE_CREDENTIALS_LEFT_BEHIND=""
    _ORACLE_CREDENTIALS_KEPT=""
    _ORACLE_DROPS_UNCONFIRMED=""
    echo ""
    echo "Deleting Oracle schemas and users..."

    setupOracleEnvironment
    __exit_code=$?
    if [ ${__exit_code} -ne 0 ]; then
        echo "******* ERROR: Failed to setup Oracle environment for deletion. Exit code: ${__exit_code}"
        return ${__exit_code}
    fi

    echo "...Setting up master credentials"
    export-master-oracle-credentials || return 1

    local __db_services="" __dir __service
    for __dir in "${ORACLE_SCRIPTS_LOCATION}"/*/; do
        [ -d "${__dir}" ] || continue
        __db_services="${__db_services} $(basename "${__dir}")"
    done

    # Deleting nothing is a legitimate outcome on this path - an uninstall of a Control
    # Plane whose Oracle corpus was empty really has nothing to drop - so this warns
    # rather than failing. What it must not do is say "Deleted all Oracle schemas and
    # users", which reads as a completed teardown to whoever is decommissioning the
    # database.
    if [ -z "${__db_services// /}" ]; then
        echo "******* WARNING: no service directories under ${ORACLE_SCRIPTS_LOCATION} - the Oracle corpus is empty"
        echo "...Deleted nothing: there are no Oracle schemas or users declared by this chart group"
        unset DELETE_DB_ACL
        return 0
    fi

    if [ -n "${SKIP_SERVICES}" ]; then
        echo "...Skipping services: ${SKIP_SERVICES}"
        local __filtered_services="" __skip __skip_service
        for __service in ${__db_services}; do
            __skip_service=false
            for __skip in ${SKIP_SERVICES}; do
                if [ "${__service}" = "${__skip}" ]; then
                    __skip_service=true
                    break
                fi
            done
            if [ "${__skip_service}" = "false" ]; then
                __filtered_services="${__filtered_services} ${__service}"
            fi
        done
        __db_services="${__filtered_services}"

        if [ -z "${__db_services// /}" ]; then
            echo "...SKIP_SERVICES excluded every service; deleted nothing"
            unset DELETE_DB_ACL
            return 0
        fi
    fi

    echo "...Services to be processed:${__db_services}"

    for __service in ${__db_services}; do
        export SERVICE_NAME="${__service}"

        echo ""
        echo "=========================================="
        echo "Deleting service: ${SERVICE_NAME}"
        echo "=========================================="

        # Aborts, exactly as the manage loop does at the same gate and as every other check
        # below does. A `continue` here leaves __exit_code untouched, so a service directory
        # that shipped without its metadata is skipped and the tail of this function still
        # prints "Deleted all Oracle schemas and users" with status 0 - the sentence the
        # empty-corpus branch above deliberately refuses to print, over a database that still
        # holds that service's schema.
        #
        # And setting __exit_code before continuing would not fix it either: the next service
        # round the loop assigns `__exit_code=$?` from deleteOracleSchemaUser, so one healthy
        # service sorting after the broken one puts the flag back to 0. Measured - a tree of
        # abroken + tscutd reported a completed teardown that way. Only the abort is correct.
        if [ ! -f "${ORACLE_SCRIPTS_LOCATION}/${SERVICE_NAME}/scripts/metadata.bash" ]; then
            echo "******* ERROR: metadata.bash not found for service '${SERVICE_NAME}'"
            __exit_code=1
            break
        fi

        # Explicit and glob-free, for the reason given at the same reset in the manage loop.
        unset DB_NAME DB_SCHEMA DB_USER ORACLE_SCHEMA ORACLE_SERVICE ORACLE_USER CURRENT_VERSION
        # shellcheck disable=SC1090
        source "${ORACLE_SCRIPTS_LOCATION}/${SERVICE_NAME}/scripts/metadata.bash"

        # An empty DB_USER here would send a DROP at whatever the previous service
        # left behind, or at nothing. Neither is acceptable on a destructive path.
        if [ -z "${DB_NAME}" ] || [ -z "${DB_USER}" ]; then
            echo "******* ERROR: metadata.bash for service '${SERVICE_NAME}' declares no DB_NAME / DB_USER; refusing to drop anything"
            __exit_code=1
            break
        fi

        if [ -n "${ORACLE_SERVICE}${ORACLE_USER}${ORACLE_SCHEMA}${DB_SCHEMA}" ]; then
            echo "******* ERROR: metadata.bash for service '${SERVICE_NAME}' declares a retired identifier"
            echo "******* (ORACLE_SERVICE / ORACLE_USER / ORACLE_SCHEMA / DB_SCHEMA). The contract is"
            echo "******* DB_NAME + DB_USER; the schema is derived from DB_USER and must not be declared."
            __exit_code=1
            break
        fi

        # DB_USER goes into DROP USER ... CASCADE, so on this path a value that can end
        # the statement drops whatever the rest of it names.
        if ! _oracle_validate_service_identifiers "${SERVICE_NAME}"; then
            __exit_code=1
            break
        fi

        deleteOracleSchemaUser
        __exit_code=$?

        echo "...Completed deleting ${SERVICE_NAME}"

        [ ${__exit_code} -ne 0 ] && break
    done

    # THE SUMMARY MOVES, THE STATUS DOES NOT. No credential call site in
    # deleteOracleSchemaUser fails its service over a Secret, for the reasons given there, so
    # these branches keep the closing sentence honest without giving the loop above a second
    # way to break. The phrase the clean path prints is deliberately NOT a substring of any
    # of the others - an operator or a log scraper looking for "Deleted all Oracle schemas
    # and users" must not find it over a run that left credentials in the namespace, or over
    # one that was never allowed to drop anything in the first place.
    echo ""
    if [ ${__exit_code} -ne 0 ]; then
        echo "******* ERROR: Failed to delete schemas - at least one step failed. Exit code: ${__exit_code}"
    elif [ "${DELETE_DB_ACL}" != "true" ]; then
        # READ BEFORE `unset DELETE_DB_ACL` BELOW, which is why the unset stays where it is.
        # Without this branch the gate-false run - which issues no DROP USER, no alias DDL
        # and no kubectl call at all - fell through to the clean-sweep sentence and reported
        # a completed teardown over a database it had not touched.
        echo "...Left every Oracle schema and user in place (DELETE_DB_ACL=false)"
    elif [ -n "${_ORACLE_DROPS_UNCONFIRMED// /}" ]; then
        # ORDERED BEFORE THE CREDENTIAL BRANCH ON PURPOSE, because it is the weaker claim and
        # the weaker claim has to win. That branch says the database side completed; this one
        # exists precisely because, for at least one service, this run could not establish
        # that. Saying "dropped every schema" here would assert the single fact the
        # indeterminate re-read failed to confirm, and the status is 0, so no other line
        # would contradict it.
        echo "...Finished deleting Oracle schemas and users, but could not confirm every drop"
    elif [ -n "${_ORACLE_CREDENTIALS_LEFT_BEHIND// /}${_ORACLE_CREDENTIALS_KEPT// /}" ]; then
        # The database side did complete; what did not is the Kubernetes side, named below.
        echo "...Dropped every Oracle schema and user this chart group owns"
    else
        echo "...Deleted all Oracle schemas and users"
    fi

    # NAMED WHENEVER THE LISTS ARE NON-EMPTY, and deliberately not as a branch of the chain
    # above. As an `elif` on a clean exit code these lines vanished from exactly the run that
    # needs them most: one service's credential delete refused (recorded, status still 0) and
    # a LATER service failing its DROP left the generic error line alone at the tail of the
    # log, with the Secret names dropped.
    if [ -n "${_ORACLE_CREDENTIALS_LEFT_BEHIND// /}" ]; then
        echo "******* WARNING: could not remove the credential secret(s):${_ORACLE_CREDENTIALS_LEFT_BEHIND}"
        echo "******* The accounts they unlocked are gone, so they authenticate nothing - but no"
        echo "******* chart template declares them, so nothing else will ever reap them. Delete"
        echo "******* them by hand; the kubectl error for each is above."
    fi

    if [ -n "${_ORACLE_CREDENTIALS_KEPT// /}" ]; then
        echo "******* NOTICE: deliberately kept the credential secret(s):${_ORACLE_CREDENTIALS_KEPT}"
        echo "******* This run could not prove the account each one unlocks is gone, so it did not"
        echo "******* destroy the only copy of a password that may still be in use. The per-service"
        echo "******* reason for each is above. Nothing else reaps them: remove each by hand once"
        echo "******* you have confirmed its schema user is gone."
    fi

    unset DELETE_DB_ACL
    return ${__exit_code}
}

# OVERRIDE of postgres-helper.bash:1413. The inherited delete() gates on
# DELETE_DB_ON_UNINSTALL and calls this, so only this one has to be replaced.
deleteDB() {
    local __exit_code=0
    export DELETE_DB_ACL="${DELETE_DB_ACL:-true}"

    teardownOracleEnvironment
    __exit_code=$?
    if [ ${__exit_code} -ne 0 ]; then
        echo "******* ERROR: Failed to delete the Oracle environment. Exit code: ${__exit_code}"
    fi

    unset DELETE_DB_ACL
    return ${__exit_code}
}

################################################################################
# Main Execution
################################################################################

# Only execute main logic if script is run directly (not sourced)
if [[ "${BASH_SOURCE[0]}" == "${0}" ]]; then
    inputCommand=$1
    echo "Got command: ${inputCommand}..."
    echo ""

    # check-schema-version runs in init containers: no kubectl, no namespace, no
    # administrative privileges required.
    if [ "${inputCommand}" = "check-schema-version" ]; then
        service_name=$2
        if [ -z "${service_name}" ]; then
            echo "Usage: $0 check-schema-version <service_name>"
            echo "Example: $0 check-schema-version tscutd"
            exit 1
        fi
        check-schema-version "${service_name}"
        exit $?
    fi

    if [ "${NO_KUBECTL_ACCESS}" != "true" ]; then
        if [ -z "${POD_NAMESPACE}" ]; then
            echo "******* ERROR: POD_NAMESPACE is required when kubectl access is enabled"
            echo "Set POD_NAMESPACE or use NO_KUBECTL_ACCESS=true to generate kubectl commands instead"
            exit 1
        fi

        if ! command -v kubectl > /dev/null 2>&1; then
            echo "******* ERROR: kubectl not available but cluster access is expected (NO_KUBECTL_ACCESS=false)"
            echo "Install kubectl or set NO_KUBECTL_ACCESS=true to generate kubectl commands to be run later by your team"
            exit 1
        fi
    fi

    # The Oracle client, and only the Oracle client. postgres-helper.bash:1912 aborts
    # when psql is missing; psql is not a dependency of an Oracle install, and gating
    # this path on it would refuse to run on a node that has no PostgreSQL at all.
    if ! command -v sqlplus > /dev/null 2>&1; then
        echo "******* ERROR: sqlplus not available but required for database operations"
        echo "Install the Oracle Instant Client (SQL*Plus)"
        exit 1
    fi

    # get-random-oracle-password is the only source of a schema-user password, and it is
    # openssl that generates it. Missing, the run does not fail here - it fails at the first
    # CREATE USER, which on a multi-service corpus is after earlier services have already
    # been created and committed. Checked alongside the client for that reason.
    if ! command -v openssl > /dev/null 2>&1; then
        echo "******* ERROR: openssl not available but required to generate schema-user passwords"
        echo "Install openssl"
        exit 1
    fi

    if [ -z "${DB_PREFIX}" ]; then
        echo "******* ERROR: DB_PREFIX is required"
        echo "Set DB_PREFIX to the controlPlaneInstanceId value with underscore suffix (global.tibco.controlPlaneInstanceId from tibco-cp-chart)"
        echo "Example: if controlPlaneInstanceId is 'cp1', then export DB_PREFIX=\"cp1_\""
        exit 1
    fi

    case "${inputCommand}" in
        manageDbSchema)
            if [ -z "$2" ]; then
                echo "Usage: $0 manageDbSchema <target_chart_version>"
                echo "Example: $0 manageDbSchema 1.20.0"
                exit 1
            fi
            manageDbSchemaCommand "$2"
            ;;
        upgradeDbSchema)
            if [ -z "$2" ]; then
                echo "Usage: $0 upgradeDbSchema <target_chart_version>"
                echo "Example: $0 upgradeDbSchema 1.20.0"
                exit 1
            fi
            upgradeDbCommand "$2"
            ;;
        rollbackDbSchema)
            if [ -z "$2" ]; then
                echo "Usage: $0 rollbackDbSchema <target_chart_version>"
                echo "Example: $0 rollbackDbSchema 1.20.0"
                exit 1
            fi
            rollbackDbCommand "$2"
            ;;
        delete)
            delete
            ;;
        *)
            echo "Usage: $0 {manageDbSchema|upgradeDbSchema|rollbackDbSchema|delete|check-schema-version}"
            echo "Available commands:"
            echo "  manageDbSchema <target_chart_version>    - Chart-managed: create or advance every Oracle schema to the version mapped for the given chart version"
            echo "  upgradeDbSchema <target_chart_version>   - Manual forward-only equivalent of manageDbSchema (manageDbSchema=false)"
            echo "  rollbackDbSchema <target_chart_version>  - Walk a schema back down through its N-down.sql scripts; only moves a schema down"
            echo "  delete                                   - Drop every Oracle schema user, its objects, and its secret"
            echo "  check-schema-version <service>           - Check if a schema matches the version its image expects (for init containers)"
            exit 1
            ;;
    esac

    __exit_code=$?
    if [ ${__exit_code} -ne 0 ]; then
        echo -e "\n\n******* ERROR: Please check above for failures"
        exit ${__exit_code}
    fi

    echo -e "\n\nDone..."
fi
