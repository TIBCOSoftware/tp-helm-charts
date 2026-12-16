#!/bin/bash
# Copyright (c) 2023-2026. Cloud Software Group, Inc.
# This file is subject to the license terms contained
# in the license file that is distributed with this file.

set +x

echo "Export Global variables"
export TP_CLUSTER_NAME=${TP_CLUSTER_NAME:-"${CLUSTER_NAME}"}
export TP_RDS_AVAILABILITY=${TP_RDS_AVAILABILITY:-"public"}
export TP_RDS_PORT=${TP_RDS_PORT:-"5432"}
export TP_RDS_INSTANCE_CLASS=${TP_RDS_INSTANCE_CLASS:-"db.t3.medium"}
export TP_RDS_USERNAME=${TP_RDS_USERNAME:-"TP_rdsadmin"}
export TP_RDS_MASTER_PASSWORD=${TP_RDS_MASTER_PASSWORD:-"TP_DBAdminPassword"}
export TP_RDS_ENGINE_VERSION=${TP_RDS_ENGINE_VERSION:-"16.8"}
export TP_WAIT_FOR_RESOURCE_AVAILABLE"="${TP_WAIT_FOR_RESOURCE_AVAILABLE:-"false"}
export TP_RDS_ENGINE=${TP_RDS_ENGINE:-"postgres"}
[ "${TP_RDS_ENGINE}" == "postgres" ] || [ "${TP_RDS_ENGINE}" == "oracle" ] || { echo "### ERROR: unsupported value of TP_RDS_ENGINE: ${TP_RDS_ENGINE}. Allowed values are postgres, oracle"; exit 1; }

# Amazon RDS for Oracle (TP_RDS_ENGINE=oracle). Reads only the TP_RDS_ORACLE_* variables below, so
# the PostgreSQL settings above never leak into it. Every resource carries an "-oracle-" name.
#   TP_RDS_ORACLE_EDITION          se2 (default, License Included) | ee (Bring Your Own License)
#   TP_RDS_ORACLE_LICENSE_MODEL    default derived from the edition
#   TP_RDS_ORACLE_ENGINE_VERSION   default: the newest 19c release update offered in the region
#   TP_RDS_ORACLE_INSTANCE_CLASS   default db.m5.large
#   TP_RDS_ORACLE_DB_NAME          default TPCP; the PDB and service name the Control Plane connects to
#   TP_RDS_ORACLE_USERNAME         default tpadmin
#   TP_RDS_ORACLE_MASTER_PASSWORD  default: generated and printed once, only when the instance is created
#   TP_RDS_ORACLE_ALLOCATED_STORAGE default 20 (GiB)
#   TP_RDS_ORACLE_SSL              false (default) | true: adds the SSL option on port 2484
#   TP_RDS_ORACLE_INSTANCE_ID      default ${TP_CLUSTER_NAME}-oracle-db; the RDS db instance identifier. With TLS the
#                                  endpoint (identifier, 12-character id, region, rds.amazonaws.com) must be at most
#                                  64 characters, so the identifier at most 32 minus the length of the region
# Like the PostgreSQL call below, the master password is passed to the AWS CLI on the command line.
# Re-running the script is safe: existing resources are reused and only what is missing is added; an
# existing instance keeps its own database name, master user and engine.
oracle_die() {
  echo "### ERROR: $*"
  exit 1
}

# the region for printed commands; a plain placeholder (not <region>, which is a redirection when pasted)
oracle_region() {
  echo "${TP_CLUSTER_REGION:-${AWS_REGION:-${AWS_DEFAULT_REGION:-REPLACE_WITH_REGION}}}"
}

oracle_die_created() {
  echo "### ERROR: $*"
  # the Oracle clean-up deletes the instance and its data, so it is only suggested for an instance this run created
  if [ "${_ora_exists}" == "true" ]; then
    echo "### RDS db instance ${_ora_id} existed before this run and was left untouched; fix the cause above and run the script again"
    exit 1
  fi
  echo "### Remove what was created with:"
  echo "TP_RDS_ENGINE=oracle TP_CLUSTER_NAME=${TP_CLUSTER_NAME} TP_RDS_ORACLE_INSTANCE_ID=${_ora_id} TP_CLUSTER_REGION=$(oracle_region) TP_CROSSPLANE_ENABLED=false TP_DELETE_CLUSTER=false ./clean-up-control-plane.sh"
  exit 1
}

oracle_generate_password() {
  local _rand _first _digit
  if command -v openssl >/dev/null 2>&1; then
    _rand=$(openssl rand -base64 48 | tr -dc 'A-Za-z0-9')
  else
    _rand=$(LC_ALL=C tr -dc 'A-Za-z0-9' < /dev/urandom | head -c 64)
  fi
  _first=$(echo "${_rand}" | tr -dc 'A-Za-z' | head -c 1)
  _digit=$(echo "${_rand}" | tr -dc '0-9' | head -c 1)
  # RDS for Oracle: 8-30 characters, must start with a letter; keep one digit for good measure
  echo "${_first:-T}${_rand:0:18}${_digit:-7}"
}

oracle_validate_inputs() {
  # printable ASCII without / " @ & ' space (RDS for Oracle rules), backslash and backquote (YAML and shell
  # quoting), and not starting with - so the AWS CLI can never read it as an option
  local LC_ALL=C _pw_re='^[]A-Za-z0-9!#$%()*+,.:;<=>?^_{|}~[][]A-Za-z0-9!#$%()*+,.:;<=>?^_{|}~[-]{7,29}$'
  case "${_ora_edition}" in
    se2) _ora_license="license-included" ;;
    ee) _ora_license="bring-your-own-license" ;;
    *) oracle_die "unsupported value of TP_RDS_ORACLE_EDITION: ${_ora_edition}. Allowed values are se2, ee" ;;
  esac
  # single-tenant container database: the PDB named by --db-name is the service the CP connects to
  _ora_engine="oracle-${_ora_edition}-cdb"
  _ora_family="${_ora_engine}-19"
  _ora_license="${TP_RDS_ORACLE_LICENSE_MODEL:-${_ora_license}}"
  [ "${_ora_ssl}" == "true" ] || [ "${_ora_ssl}" == "false" ] || oracle_die "unsupported value of TP_RDS_ORACLE_SSL: ${_ora_ssl}. Allowed values are true, false"
  # RDS db instance identifier rules
  if [ "${#_ora_id}" -gt 63 ] || ! [[ "${_ora_id}" =~ ^[A-Za-z]([A-Za-z0-9]|-[A-Za-z0-9])*$ ]]; then
    oracle_die "the RDS db instance identifier '${_ora_id}' (TP_RDS_ORACLE_INSTANCE_ID, default \${TP_CLUSTER_NAME}-oracle-db) must be 1-63 letters, digits or hyphens, start with a letter, and must not end with a hyphen or contain two consecutive hyphens"
  fi
  [[ "${_ora_db_name}" =~ ^[A-Za-z][A-Za-z0-9]{0,7}$ ]] || oracle_die "TP_RDS_ORACLE_DB_NAME must be 1-8 letters or digits and start with a letter"
  [[ "${_ora_username}" =~ ^[A-Za-z][A-Za-z0-9]{0,29}$ ]] || oracle_die "TP_RDS_ORACLE_USERNAME must be 1-30 letters or digits and start with a letter"
  case "$(echo "${_ora_username}" | tr '[:upper:]' '[:lower:]')" in
    rdsadmin|sys|system|admin) oracle_die "TP_RDS_ORACLE_USERNAME ${_ora_username} is reserved by Oracle or RDS" ;;
  esac
  if ! [[ "${_ora_storage}" =~ ^[0-9]{1,5}$ ]] || [ "${_ora_storage}" -lt 20 ] || [ "${_ora_storage}" -gt 65536 ]; then
    oracle_die "TP_RDS_ORACLE_ALLOCATED_STORAGE must be a number of GiB between 20 and 65536"
  fi
  if [ -n "${TP_RDS_ORACLE_MASTER_PASSWORD}" ]; then
    _ora_password="${TP_RDS_ORACLE_MASTER_PASSWORD}"
    [ "${_ora_password}" != "TP_DBAdminPassword" ] || oracle_die "TP_RDS_ORACLE_MASTER_PASSWORD must not be the sample password from the workshop"
    [[ "${_ora_password}" =~ ${_pw_re} ]] || oracle_die "TP_RDS_ORACLE_MASTER_PASSWORD must be 8-30 printable ASCII characters without / \" @ & ' \\ \` or spaces, and must not start with -"
  fi
}

oracle_preflight() {
  local _json _orderable
  echo "Resolve Oracle engine version"
  if [ -z "${_ora_version}" ]; then
    # JSON output, so the AWS CLI merges every page before jq picks the newest; Spatial Patch Bundle
    # (.spb) versions are a separate upgrade track and are skipped
    _json=$(aws rds describe-db-engine-versions --engine "${_ora_engine}" --output json) \
      || oracle_die "describe-db-engine-versions failed for ${_ora_engine}; Please check your AWS credentials and region"
    _ora_version=$(echo "${_json}" | jq --raw-output --arg family "${_ora_family}" \
        '[.DBEngineVersions[] | select(.DBParameterGroupFamily == $family and (.EngineVersion | contains(".spb") | not)) | .EngineVersion] | sort | last // empty' \
      | tr -d '\r')
    [[ "${_ora_version}" != *.spb* ]] || oracle_die "resolved the Spatial Patch Bundle version ${_ora_version}; set TP_RDS_ORACLE_ENGINE_VERSION"
  fi
  [[ "${_ora_version}" =~ ^19\.0\.0\.0\.ru-[^[:space:]]+$ ]] || oracle_die "could not resolve a 19c release update for ${_ora_engine} (got '${_ora_version}'); set TP_RDS_ORACLE_ENGINE_VERSION"
  echo "Check that ${_ora_class} ${_ora_engine} ${_ora_version} (${_ora_license}) can be ordered"
  # JSON output again: a --query with --output text would be applied to each page separately
  _json=$(aws rds describe-orderable-db-instance-options --engine "${_ora_engine}" --engine-version "${_ora_version}" \
    --db-instance-class "${_ora_class}" --license-model "${_ora_license}" --output json) \
    || oracle_die "describe-orderable-db-instance-options failed for ${_ora_engine} ${_ora_version}; Please check your AWS credentials and region"
  _orderable=$(echo "${_json}" | jq '.OrderableDBInstanceOptions | length' | tr -d '\r')
  if [ "${_orderable}" == "" ] || [ "${_orderable}" == "0" ]; then
    echo "Instance classes that can be ordered for ${_ora_engine} ${_ora_version} (${_ora_license}):"
    aws rds describe-orderable-db-instance-options --engine "${_ora_engine}" --engine-version "${_ora_version}" \
      --license-model "${_ora_license}" --output json | jq --raw-output '[.OrderableDBInstanceOptions[].DBInstanceClass] | unique | join(" ")'
    oracle_die "${_ora_class} is not orderable for ${_ora_engine} ${_ora_version} (${_ora_license}); set TP_RDS_ORACLE_INSTANCE_CLASS"
  fi
}

# reads the instance into _ora_status, _ora_host, _ora_endpoint, _ora_port, _ora_option_groups and _ora_inst_*; returns 1 if it does not exist
oracle_read_instance() {
  local _json
  if ! _json=$(aws rds describe-db-instances --db-instance-identifier "${_ora_id}" --output json 2>/dev/null); then
    if aws rds describe-db-instances --db-instance-identifier "${_ora_id}" 2>&1 >/dev/null | grep -q 'DBInstanceNotFound'; then
      return 1
    fi
    oracle_die "checking RDS db instance ${_ora_id} failed; Please check your AWS credentials and region"
  fi
  _ora_status=$(echo "${_json}" | jq --raw-output '.DBInstances[0].DBInstanceStatus // empty' | tr -d '\r')
  _ora_host=$(echo "${_json}" | jq --raw-output --arg h "${_ora_host}" '.DBInstances[0].Endpoint.Address // $h' | tr -d '\r')
  _ora_endpoint=$(echo "${_json}" | jq --raw-output '.DBInstances[0].Endpoint.Address // empty' | tr -d '\r')
  _ora_port=$(echo "${_json}" | jq --raw-output --arg p "${_ora_port}" '.DBInstances[0].Endpoint.Port // $p' | tr -d '\r')
  _ora_option_groups=$(echo "${_json}" | jq --raw-output '[.DBInstances[0].OptionGroupMemberships[]?.OptionGroupName] | join(" ")' | tr -d '\r')
  _ora_inst_db_name=$(echo "${_json}" | jq --raw-output '.DBInstances[0].DBName // empty' | tr -d '\r')
  _ora_inst_username=$(echo "${_json}" | jq --raw-output '.DBInstances[0].MasterUsername // empty' | tr -d '\r')
  _ora_inst_engine=$(echo "${_json}" | jq --raw-output '.DBInstances[0].Engine // empty' | tr -d '\r')
  return 0
}

# states from which the instance does not become available on its own
oracle_terminal_status() {
  case "$1" in
    deleting|failed|incompatible-*|inaccessible-encryption-credentials*|restore-error|storage-full|stopped|stopping) return 0 ;;
  esac
  return 1
}

# an existing instance keeps its own database name, master user and engine; a differing explicit setting only warns
oracle_use_instance_values() {
  local _lc_inst _lc_req
  if [ -n "${_ora_inst_db_name}" ]; then
    _lc_inst=$(echo "${_ora_inst_db_name}" | tr '[:upper:]' '[:lower:]')
    _lc_req=$(echo "${_ora_db_name}" | tr '[:upper:]' '[:lower:]')
    if [ -n "${TP_RDS_ORACLE_DB_NAME}" ] && [ "${_lc_inst}" != "${_lc_req}" ]; then
      echo "### WARNING: RDS db instance ${_ora_id} has the database name ${_ora_inst_db_name}, not TP_RDS_ORACLE_DB_NAME=${TP_RDS_ORACLE_DB_NAME}; using ${_ora_inst_db_name}"
    fi
    _ora_db_name="${_ora_inst_db_name}"
  fi
  if [ -n "${_ora_inst_username}" ]; then
    _lc_inst=$(echo "${_ora_inst_username}" | tr '[:upper:]' '[:lower:]')
    _lc_req=$(echo "${_ora_username}" | tr '[:upper:]' '[:lower:]')
    if [ -n "${TP_RDS_ORACLE_USERNAME}" ] && [ "${_lc_inst}" != "${_lc_req}" ]; then
      echo "### WARNING: RDS db instance ${_ora_id} has the master user ${_ora_inst_username}, not TP_RDS_ORACLE_USERNAME=${TP_RDS_ORACLE_USERNAME}; using ${_ora_inst_username}"
    fi
    _ora_username="${_ora_inst_username}"
  fi
  if [ -n "${_ora_inst_engine}" ]; then
    if [ -n "${TP_RDS_ORACLE_EDITION}" ] && [ "${_ora_inst_engine}" != "${_ora_engine}" ]; then
      echo "### WARNING: RDS db instance ${_ora_id} runs ${_ora_inst_engine}, not ${_ora_engine} (TP_RDS_ORACLE_EDITION=${TP_RDS_ORACLE_EDITION}); using ${_ora_inst_engine}"
    fi
    _ora_engine="${_ora_inst_engine}"
  fi
}

# read-only and before anything else: an existing instance is reused as it is, or the run stops at once
oracle_check_instance() {
  echo "Check Oracle database instance"
  oracle_read_instance || return 0
  _ora_exists="true"
  [ "${_ora_status}" != "deleting" ] || oracle_die "RDS db instance ${_ora_id} is being deleted; wait until it is gone, then run the script again"
  if [ "${_ora_status}" == "stopped" ] || [ "${_ora_status}" == "stopping" ]; then
    echo "### ERROR: RDS db instance ${_ora_id} is in ${_ora_status} state; start it (once it is stopped) with the command below, wait until it is available, then run the script again:"
    echo "aws rds start-db-instance --db-instance-identifier ${_ora_id} --region $(oracle_region)"
    exit 1
  fi
  if oracle_terminal_status "${_ora_status}"; then
    oracle_die "RDS db instance ${_ora_id} is in ${_ora_status} state and will not become available on its own; Please check AWS Console or run: aws rds describe-db-instances --db-instance-identifier ${_ora_id} --region $(oracle_region)"
  fi
  echo "RDS db instance ${_ora_id} already exists (${_ora_status})"
  oracle_use_instance_values
}

# RDS issues the TLS server certificate for the endpoint host name, and a certificate common name holds at most 64
# characters: with a longer endpoint the Oracle client (the schema-management Job) fails with ORA-29002.
# The endpoint is <identifier>.<12-character id>.<region>.rds.amazonaws.com: the identifier plus 32 plus the region.
# The region is the one the AWS CLI calls of this script really use (environment or profile), asked from AWS.
oracle_check_endpoint_length() {
  local _region _len _max
  _region=$(aws ec2 describe-availability-zones --query 'AvailabilityZones[0].RegionName' --output text 2>/dev/null)
  [[ "${_region}" =~ ^[a-z]{2}(-[a-z]+)+-[0-9]+$ ]] || _region=""
  if [ -n "${_ora_endpoint}" ]; then
    # an existing instance: its real endpoint
    _len=${#_ora_endpoint}
    _max=$((64 - _len + ${#_ora_id}))
    # the endpoint <id>.<12-character id>.<region>.rds.amazonaws.com names its own region
    [ -n "${_region}" ] || _region=$(echo "${_ora_endpoint}" | cut -d. -f3)
  elif [ -n "${_region}" ]; then
    _len=$((${#_ora_id} + 32 + ${#_region}))
    _max=$((32 - ${#_region}))
  else
    [ "${_ora_ssl}" != "true" ] || oracle_die "could not determine the AWS region the AWS CLI uses, so the endpoint length of ${_ora_id} cannot be checked; TLS (TP_RDS_ORACLE_SSL=true) needs an endpoint of at most 64 characters (the identifier plus 32 plus the region). Set AWS_REGION and run the script again"
    return 0
  fi
  [ "${_len}" -gt 64 ] || return 0
  if [ "${_ora_ssl}" != "true" ]; then
    echo "NOTE: the endpoint of RDS db instance ${_ora_id} is ${_len} characters long; TLS (TP_RDS_ORACLE_SSL=true) needs at most 64 (the certificate common name limit), so enabling it later requires renaming the instance to an identifier of at most ${_max} characters"
    return 0
  fi
  if [ -n "${_ora_endpoint}" ]; then
    echo "### ERROR: the endpoint ${_ora_endpoint} of RDS db instance ${_ora_id} is ${_len} characters long; TLS needs at most 64 (the certificate common name limit), otherwise the Oracle client rejects the server certificate with ORA-29002"
    echo "### Rename the instance to an identifier of at most ${_max} characters (RDS then issues the certificate for the new endpoint):"
    echo "aws rds modify-db-instance --db-instance-identifier ${_ora_id} --new-db-instance-identifier REPLACE_WITH_NEW_ID --apply-immediately --region ${_region}"
    echo "### Wait until it is available again, then use the new identifier for later runs of this script and for the clean-up:"
    echo "export TP_RDS_ORACLE_INSTANCE_ID=REPLACE_WITH_NEW_ID"
    exit 1
  fi
  oracle_die "the endpoint of RDS db instance ${_ora_id} would be ${_len} characters long; TLS (TP_RDS_ORACLE_SSL=true) needs at most 64 (the certificate common name limit), otherwise the Oracle client rejects the server certificate with ORA-29002. Set TP_RDS_ORACLE_INSTANCE_ID to an identifier of at most ${_max} characters in ${_region}"
}

# only for a new instance, after the preflight: the injected password, or one generated now
oracle_ensure_password() {
  [ -z "${_ora_password}" ] || return 0
  _ora_password=$(oracle_generate_password)
  if ! [[ "${_ora_password}" =~ ^[A-Za-z][A-Za-z0-9]{7,29}$ ]] || ! [[ "${_ora_password}" =~ [0-9] ]]; then
    oracle_die "generating a master password failed (check openssl or /dev/urandom); set TP_RDS_ORACLE_MASTER_PASSWORD"
  fi
  _ora_password_generated="true"
}

# adds an ingress rule; a rule that is already there is fine
oracle_authorize_port() {
  local _err
  _err=$(aws ec2 authorize-security-group-ingress --group-id "${_ora_sg_id}" --protocol tcp --port "$1" --cidr "${_cidr_block}" 2>&1 >/dev/null) && return 0
  if [[ "${_err}" == *InvalidPermission.Duplicate* ]]; then
    echo "Ingress port $1 is already open in ${_ora_sg_id}"
    return 0
  fi
  echo "${_err}"
  oracle_die_created "adding ingress port $1 to ${_ora_sg_id} failed"
}

oracle_ensure_sg() {
  echo "Create Oracle RDS security group"
  # only in the cluster VPC: a same-tagged group left in another VPC is never reused
  _ora_sg_id=$(aws ec2 describe-security-groups --filters "Name=tag:Resource,Values=${TP_CLUSTER_NAME}-oracle-rds" "Name=vpc-id,Values=${_vpc_id}" \
    --query 'SecurityGroups[0].GroupId' --output text)
  if [ "${_ora_sg_id}" != "" ] && [ "${_ora_sg_id}" != "None" ]; then
    echo "Security group ${_ora_sg_id} already exists"
  else
    # tagged in the same call, so clean-up always finds it
    _ora_sg_id=$(aws ec2 create-security-group --group-name "${TP_CLUSTER_NAME}-oracle-rds-sg" --description "Oracle RDS access from EKS worker nodes" --vpc-id "${_vpc_id}" \
      --tag-specifications "ResourceType=security-group,Tags=[{Key=Cluster,Value=${TP_CLUSTER_NAME}},{Key=Resource,Value=${TP_CLUSTER_NAME}-oracle-rds}]" \
      --output json | jq --raw-output '.GroupId' | tr -d '\r')
    if [ "${_ora_sg_id}" == "" ] || [ "${_ora_sg_id}" == "null" ]; then
      oracle_die_created "creating security group ${TP_CLUSTER_NAME}-oracle-rds-sg failed"
    fi
  fi
  # port 1521 stays open for administration (for example sqlplus) also when TLS is enabled
  oracle_authorize_port "${_ora_listener_port}"
  [ "${_ora_ssl}" != "true" ] || oracle_authorize_port "${_ora_ssl_port}"
}

oracle_ensure_subnet_group() {
  echo "Create Oracle database subnet group"
  if aws rds describe-db-subnet-groups --db-subnet-group-name "${TP_CLUSTER_NAME}-oracle-subnet-group" >/dev/null 2>&1; then
    echo "Subnet group ${TP_CLUSTER_NAME}-oracle-subnet-group already exists"
    return 0
  fi
  aws rds create-db-subnet-group \
    --db-subnet-group-name "${TP_CLUSTER_NAME}-oracle-subnet-group" \
    --db-subnet-group-description "CP Oracle database subnet group" \
    --subnet-ids "${_subnet_json}" >/dev/null \
    || oracle_die_created "creating subnet group ${TP_CLUSTER_NAME}-oracle-subnet-group failed"
}

# only with TP_RDS_ORACLE_SSL=true: the SSL option adds a TCPS listener on port 2484
oracle_ensure_option_group() {
  local _json _og_engine _og_major _ssl_opt _val
  [ "${_ora_ssl}" == "true" ] || return 0
  _ora_option_flag=" --option-group-name ${TP_CLUSTER_NAME}-oracle-options"
  echo "Create Oracle option group with the SSL option"
  if _json=$(aws rds describe-option-groups --option-group-name "${TP_CLUSTER_NAME}-oracle-options" --output json 2>/dev/null); then
    echo "Option group ${TP_CLUSTER_NAME}-oracle-options already exists"
    # an option group only attaches to an instance of the same engine and major version
    _og_engine=$(echo "${_json}" | jq --raw-output '.OptionGroupsList[0].EngineName // empty' | tr -d '\r')
    _og_major=$(echo "${_json}" | jq --raw-output '.OptionGroupsList[0].MajorEngineVersion // empty' | tr -d '\r')
    if [ "${_og_engine}" != "${_ora_engine}" ] || [ "${_og_major}" != "19" ]; then
      oracle_die_created "option group ${TP_CLUSTER_NAME}-oracle-options is for ${_og_engine} ${_og_major}, but ${_ora_engine} 19 is needed; remove it (aws rds delete-option-group --option-group-name ${TP_CLUSTER_NAME}-oracle-options --region $(oracle_region)), then run the script again"
    fi
    _ssl_opt=$(echo "${_json}" | jq --compact-output '[.OptionGroupsList[0].Options[]? | select(.OptionName == "SSL")][0] // empty' | tr -d '\r')
    if [ -n "${_ssl_opt}" ]; then
      _val=$(echo "${_ssl_opt}" | jq --raw-output '.Port // empty' | tr -d '\r')
      if [ "${_val}" != "${_ora_ssl_port}" ]; then
        oracle_die_created "the SSL option in ${TP_CLUSTER_NAME}-oracle-options listens on port ${_val}, not ${_ora_ssl_port}; change it with aws rds add-option-to-option-group (Port=${_ora_ssl_port}) or remove the option group, then run the script again"
      fi
      _val=$(echo "${_ssl_opt}" | jq --raw-output '.OptionSettings[]? | select(.Name == "SQLNET.SSL_VERSION") | .Value // empty' | tr -d '\r')
      if [ -n "${_val}" ] && [ "${_val}" != "1.2" ]; then
        echo "### WARNING: the SSL option in ${TP_CLUSTER_NAME}-oracle-options has SQLNET.SSL_VERSION=${_val}, not 1.2"
      fi
      _val=$(echo "${_ssl_opt}" | jq --raw-output '.OptionSettings[]? | select(.Name == "SQLNET.CIPHER_SUITE") | .Value // empty' | tr -d '\r')
      if [ -n "${_val}" ] && [ "${_val}" != "TLS_ECDHE_RSA_WITH_AES_256_GCM_SHA384" ]; then
        echo "### WARNING: the SSL option in ${TP_CLUSTER_NAME}-oracle-options has SQLNET.CIPHER_SUITE=${_val}, not TLS_ECDHE_RSA_WITH_AES_256_GCM_SHA384"
      fi
      return 0
    fi
    echo "Option group ${TP_CLUSTER_NAME}-oracle-options has no SSL option yet"
  else
    aws rds create-option-group \
      --option-group-name "${TP_CLUSTER_NAME}-oracle-options" \
      --engine-name "${_ora_engine}" \
      --major-engine-version 19 \
      --option-group-description "CP Oracle TLS options" >/dev/null \
      || oracle_die_created "creating option group ${TP_CLUSTER_NAME}-oracle-options failed"
  fi
  aws rds add-option-to-option-group \
    --option-group-name "${TP_CLUSTER_NAME}-oracle-options" \
    --options "OptionName=SSL,Port=${_ora_ssl_port},VpcSecurityGroupMemberships=${_ora_sg_id},OptionSettings=[{Name=SQLNET.SSL_VERSION,Value=1.2},{Name=SQLNET.CIPHER_SUITE,Value=TLS_ECDHE_RSA_WITH_AES_256_GCM_SHA384}]" \
    --apply-immediately >/dev/null \
    || oracle_die_created "adding the SSL option to ${TP_CLUSTER_NAME}-oracle-options failed"
}

oracle_create_instance() {
  echo "Create Oracle database instance"
  if [ "${_ora_exists}" == "true" ]; then
    echo "RDS db instance ${_ora_id} already exists; master password unchanged; use the one printed at creation, or reset it with:"
    echo "  aws rds modify-db-instance --db-instance-identifier ${_ora_id} --master-user-password=REPLACE_WITH_NEW_PASSWORD --apply-immediately --region $(oracle_region)"
    if [ "${_ora_ssl}" == "true" ] && [[ " ${_ora_option_groups} " != *" ${TP_CLUSTER_NAME}-oracle-options "* ]]; then
      echo "### ERROR: RDS db instance ${_ora_id} does not use the option group ${TP_CLUSTER_NAME}-oracle-options, so it has no TLS listener"
      echo "### Attach it, wait until the instance is available again, then run the script again:"
      echo "aws rds modify-db-instance --db-instance-identifier ${_ora_id} --option-group-name ${TP_CLUSTER_NAME}-oracle-options --apply-immediately"
      exit 1
    fi
    return 0
  fi
  # the two optional flags are word-split on purpose, like the PostgreSQL call below
  # shellcheck disable=SC2086
  aws rds create-db-instance \
    --db-instance-identifier "${_ora_id}" \
    --engine "${_ora_engine}" \
    --engine-version "${_ora_version}" \
    --license-model "${_ora_license}" \
    --db-instance-class "${_ora_class}" \
    --db-name "${_ora_db_name}" \
    --character-set-name AL32UTF8 \
    --port "${_ora_listener_port}" \
    --master-username "${_ora_username}" \
    --master-user-password="${_ora_password}" \
    --db-subnet-group-name "${TP_CLUSTER_NAME}-oracle-subnet-group"${_flag_publicly_accessible}${_ora_option_flag} \
    --vpc-security-group-ids "${_ora_sg_id}" \
    --allocated-storage "${_ora_storage}" \
    --storage-type gp3 \
    --storage-encrypted \
    --no-multi-az \
    --ca-certificate-identifier rds-ca-rsa2048-g1 \
    --tags "Key=Cluster,Value=${TP_CLUSTER_NAME}" "Key=Resource,Value=${TP_CLUSTER_NAME}-oracle-rds" \
    --no-paginate >/dev/null \
    || oracle_die_created "creating ${_ora_id} failed"
  # printed right away, so it is not lost if the wait below fails or is interrupted
  if [ "${_ora_password_generated}" == "true" ]; then
    echo "Generated master password (shown only once; store it securely and do not commit it): ${_ora_password}"
  fi
}

# Oracle creation often outlasts the 30 minute waiter, so keep polling for up to 30 more minutes
oracle_wait() {
  local _rc=0 _n
  [ "${TP_WAIT_FOR_RESOURCE_AVAILABLE}" == "true" ] || return 0
  echo "Waiting for RDS db instance ${_ora_id} to be available"
  aws rds wait db-instance-available --db-instance-identifier "${_ora_id}"
  _rc=$?
  if [ ${_rc} -ne 0 ]; then
    echo "### WARNING: DB instance availability check failed after maximum 30 minutes; Waiting up to 30 more minutes"
    _ora_status=''
    for _n in $(seq 1 30); do
      oracle_read_instance || oracle_die_created "RDS db instance ${_ora_id} no longer exists; Please check AWS Console"
      [ "${_ora_status}" == "available" ] && break
      oracle_terminal_status "${_ora_status}" && oracle_die_created "RDS db instance ${_ora_id} is in ${_ora_status} state and will not become available; Please check AWS Console"
      echo "RDS db instance ${_ora_id} is in ${_ora_status} state; Waiting for 1 more minute to check status"
      sleep 60
    done
    [ "${_ora_status}" == "available" ] || oracle_die "${_ora_id} is still in ${_ora_status} state; Please check AWS Console"
  fi
  echo "RDS db instance ${_ora_id} is in available state"
  oracle_read_instance || oracle_die "RDS db instance ${_ora_id} no longer exists; Please check AWS Console"
}

oracle_print_cp_details() {
  local _port="${_ora_port}" _ssl_mode="disable" _password="the master password"
  if [ "${_ora_ssl}" == "true" ]; then
    _port="${_ora_ssl_port}"
    _ssl_mode="verify-full"
  fi
  [ "${_ora_password_generated}" == "true" ] && _password="the generated master password printed above"
  [ "${_ora_exists}" == "true" ] && _password="the master password set when the instance was created"
  echo ""
  echo "Oracle database details for the Control Plane"
  echo "  host:         ${_ora_host}"
  echo "  port:         ${_port}"
  echo "  service name: ${_ora_db_name}"
  echo "  master user:  ${_ora_username}"
  [ "${_ora_ssl}" == "true" ] && echo "  note:         port ${_ora_port} (no TLS) also stays open in ${_ora_sg_id} for administration"
  echo ""
  echo "Create the Secret oracle-db-credentials in the Control Plane namespace with USERNAME=${_ora_username} and PASSWORD=<${_password}> (see the workshop README)"
  echo ""
  echo "Values for tibco-cp-base (see the workshop README for the JDBC driver and the database preparation):"
  echo "global:"
  echo "  tibco:"
  echo "    jdbcDriver:"
  echo "      source: pvc"
  echo "      pvc:"
  echo "        claimName: oracle-jdbc-driver"
  echo "        subPath: \"\""
  echo "  external:"
  echo "    db_type: oracle"
  echo "    db_driver: \"\""
  echo "    db_host: \"${_ora_host}\""
  echo "    db_port: \"${_port}\""
  echo "    db_name: \"${_ora_db_name}\""
  echo "    db_secret_name: \"oracle-db-credentials\""
  echo "    db_username: \"\""
  echo "    db_password: \"\""
  echo "    db_ssl_mode: \"${_ssl_mode}\""
  echo "    oracle_service_alias_mode: \"manage\""
  echo "tp-cp-core-finops:"
  echo "  enabled: false"
}

create_oracle_rds() {
  _ora_edition=${TP_RDS_ORACLE_EDITION:-"se2"}
  _ora_version=${TP_RDS_ORACLE_ENGINE_VERSION:-""}
  _ora_class=${TP_RDS_ORACLE_INSTANCE_CLASS:-"db.m5.large"}
  _ora_db_name=${TP_RDS_ORACLE_DB_NAME:-"TPCP"}
  _ora_username=${TP_RDS_ORACLE_USERNAME:-"tpadmin"}
  _ora_storage=${TP_RDS_ORACLE_ALLOCATED_STORAGE:-"20"}
  _ora_ssl=${TP_RDS_ORACLE_SSL:-"false"}
  _ora_listener_port="1521"
  _ora_port="${_ora_listener_port}"
  _ora_ssl_port="2484"
  _ora_password=''
  _ora_password_generated=''
  _ora_exists=''
  _ora_status=''
  _ora_option_groups=''
  _ora_inst_db_name=''
  _ora_inst_username=''
  _ora_inst_engine=''
  _ora_option_flag=''
  _ora_sg_id=''
  _ora_id=${TP_RDS_ORACLE_INSTANCE_ID:-"${TP_CLUSTER_NAME}-oracle-db"}
  _ora_endpoint=''
  _ora_host="<run: aws rds describe-db-instances --db-instance-identifier ${_ora_id} --query DBInstances[0].Endpoint.Address --output text>"

  # validation, the instance check and the preflight run before anything is created; an existing
  # instance skips the preflight, so a re-run does not depend on the newest release update
  oracle_validate_inputs
  oracle_check_instance
  oracle_check_endpoint_length
  if [ "${_ora_exists}" != "true" ]; then
    oracle_preflight
    oracle_ensure_password
  fi
  oracle_ensure_sg
  oracle_ensure_subnet_group
  oracle_ensure_option_group
  oracle_create_instance
  oracle_wait
  oracle_print_cp_details
}

[ "${TP_CLUSTER_NAME}" != "" ] || { echo "Cluster name is not specified"; exit 1; }

_ret=''
_created=''
_status=''

echo "Get VPC details"
_vpc_id=$(aws eks describe-cluster --name ${TP_CLUSTER_NAME} --query "cluster.resourcesVpcConfig.vpcId" --output text)
_cidr_block=$(aws ec2 describe-vpcs --vpc-ids ${_vpc_id} --query "Vpcs[].CidrBlock" --output text)
_flag_publicly_accessible=''

_tag1=tag:alpha.eksctl.io/cluster-name
if [ "${TP_RDS_AVAILABILITY}" == "public" ]; then
  _tag2=tag:kubernetes.io/role/elb
  _flag_publicly_accessible=" --publicly-accessible"
elif [ "${TP_RDS_AVAILABILITY}" == "private" ]; then
  _tag2=tag:kubernetes.io/role/internal-elb
  _flag_publicly_accessible=" --no-publicly-accessible"
else
  echo "### ERROR: unsupported value of TP_RDS_AVAILABILITY: ${TP_RDS_AVAILABILITY}. Allowed values are public, private"
  exit 1
fi

echo "Get subnet details"
_subnet_json=$(aws ec2 describe-subnets --filters "Name=${_tag1},Values=${TP_CLUSTER_NAME}" "Name=${_tag2},Values=1" --query 'Subnets[*].SubnetId')

[ "${TP_RDS_ENGINE}" == "oracle" ] && { create_oracle_rds; exit $?; }

echo "Create RDS security group"
_rds_group_name="rds-security-group"
_rds_group_description="RDS access from EKS worker nodes"
_rds_group_id=$(aws ec2 create-security-group --group-name ${_rds_group_name} --description "${_rds_group_description}" --vpc-id ${_vpc_id} | jq --raw-output '.GroupId')
aws ec2 create-tags --resources ${_rds_group_id} --tags Key=Cluster,Value=${TP_CLUSTER_NAME} Key=Resource,Value=${TP_CLUSTER_NAME}-rds
aws ec2 authorize-security-group-ingress --group-id ${_rds_group_id} --protocol tcp --port ${TP_RDS_PORT} --cidr ${_cidr_block}

echo "Create database subnet group"
aws rds create-db-subnet-group \
    --db-subnet-group-name ${TP_CLUSTER_NAME}-subnet-group \
    --db-subnet-group-description "CP database subnet group" \
    --subnet-ids "${_subnet_json}"

echo "Create database instance"
aws rds create-db-instance \
  --db-name postgres \
  --db-instance-identifier ${TP_CLUSTER_NAME}-db \
  --db-instance-class ${TP_RDS_INSTANCE_CLASS} \
  --engine postgres \
  --port ${TP_RDS_PORT} \
  --master-username ${TP_RDS_USERNAME} \
  --master-user-password ${TP_RDS_MASTER_PASSWORD} \
  --db-subnet-group-name ${TP_CLUSTER_NAME}-subnet-group${_flag_publicly_accessible} \
  --allocated-storage 20 \
  --no-multi-az \
  --engine-version ${TP_RDS_ENGINE_VERSION} \
  --vpc-security-group-ids ${_rds_group_id} \
  --no-paginate

if [ "${TP_WAIT_FOR_RESOURCE_AVAILABLE}" == "true" ]; then
  echo "Waiting for RDS db instance to be available"
  aws rds wait db-instance-available --db-instance-identifier ${TP_CLUSTER_NAME}-db
  _created=$?
  [ ${_created} -eq 0 ] || { echo "### WARNING: DB instance availability check failed after maximum 30 minutes (30 seconds, 60 checks)"; echo "Response code ${_created}"; }
  if [ ${_created} -ne 0 ]; then
    echo "Waiting additional 5 minutes for RDS db instance to be available"
    for n in {1..5};
    do
      _status=$(aws rds describe-db-instances --db-instance-identifier ${TP_CLUSTER_NAME}-db --query DBInstances[0].DBInstanceStatus --output text)
      _ret=$?
      if [ ${_ret} -eq 0 -a "${_status}" -ne "available" ]; then
        # sleep for a minute
        echo "RDS db instance ${TP_CLUSTER_NAME}-db is in ${_status} state; Waiting for 1 more minute to check status"
        sleep 60
      elif [ ${_ret} -eq 0 -a "${_status}" -eq "available" ]; then
        echo "RDS db instance ${TP_CLUSTER_NAME}-db is in available state"
        break
      else
        echo "### ERROR: creating ${TP_CLUSTER_NAME}-db did not finish correctly; Exiting!"
        echo "### Please check AWS Console"
        exit ${_ret}
      fi
    done
  fi
fi