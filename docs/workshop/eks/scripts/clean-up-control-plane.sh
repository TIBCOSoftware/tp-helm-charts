#!/bin/bash
# Copyright (c) 2023-2026. Cloud Software Group, Inc.
# This file is subject to the license terms contained
# in the license file that is distributed with this file.

set +x

_ret=''
_deleted=''
_status=''
_db_parameter_group=''
_db_cluster_parameter_group=''
_db_subnet_group=''
_db_security_group_name=''
_db_security_group_id=''
_oracle_claim_name=''
_oracle_claim_namespace=''
_oracle_composite=''
_oracle_db_instance_mr=''
_oracle_db_instance=''
# parameter group and option group of the RDS Oracle db instance, read from its managed resource at discovery
_oracle_db_parameter_group=''
_oracle_option_group=''
_oracle_db_subnet_group=''
_oracle_db_security_group_id=''
# true when the RDS Oracle db instance is deleted with a final DB snapshot, which keeps the option group in use
_oracle_final_snapshot=''
# backup retention period of the RDS Oracle db instance when it is greater than 0; crossplane deletes the db instance keeping
# its automated backups (deleteAutomatedBackups false), which keep the option group in use
_oracle_automated_backups=''
_oracle_leftovers=()
_kubectl_out=''
_kubectl_err=''
# bounded retries of the RDS Oracle associated resources deletion (option group, parameter group, subnet group, security group)
_oracle_retry_attempts=10
_oracle_retry_interval=30
# crossplane generated names of the RDS Oracle claim ${CP_RESOURCE_PREFIX}-oracle, after "${CP_RESOURCE_PREFIX}-oracle-":
# the composite is <claim>-xxxxx and its managed resources are <claim>-xxxxx-xxxxx
_oracle_composite_name_suffix='^[a-z0-9]{5}$'
_oracle_mr_name_suffix='^[a-z0-9]{5}-[a-z0-9]{5}$'
# key of the tag added by the claims chart to the RDS Oracle db instance and security group of the claim
# ${CP_RESOURCE_PREFIX}-oracle, with the value ${CP_RESOURCE_PREFIX}-oracle (the claim name)
_oracle_owner_tag_key='tibco-platform-oracle-claim'

usage() {
  echo "Make sure following variables are set before running the script"
  echo -e "export TP_CLUSTER_NAME"
  echo -e "export TP_CLUSTER_REGION"
  echo -e "export TP_STORAGE_CLASS_EFS (Default value: efs-sc)"
  echo -e "export TP_CROSSPLANE_ENABLED (Allowed values: true/false)"
  echo -e "export TP_DELETE_CLUSTER (Allowed values: true/false)"
  echo -e "export TP_DELETE_TIBCO_RESOURCE_SET (Default value: true)"
  echo -e "export TP_CROSSPLANE_ROLE (Default value: \${TP_CLUSTER_NAME}-crossplane-\${TP_CLUSTER_REGION})"
  echo -e "export CP_RESOURCE_PREFIX (Required, if you are using crossplane to create AWS resources)"
  echo -e "export TP_ORACLE_FINAL_DB_SNAPSHOT_IDENTIFIER (Optional, final snapshot identifier for the RDS Oracle db instance, used only if the instance is deleted after crossplane is removed; if not set, the instance is deleted without a final snapshot)"
  echo -e "export TP_ORACLE_CLEANUP_RERUN (Default value: false; set to true to look up and delete the leftover RDS Oracle resources of the claim \${CP_RESOURCE_PREFIX}-oracle in AWS by their tags, and the option group \${CP_RESOURCE_PREFIX}-oracle-option and parameter group \${CP_RESOURCE_PREFIX}-oracle-param, when the claim is no longer in the cluster, e.g. on a re-run of the script)"
  exit 1
}

# RDS db instance is a special case since it takes significant time for deletion
function check_rds_db_instance_deletion() {
  _db_name="${1}"
  aws rds wait db-instance-deleted --db-instance-identifier ${_db_name}
  _deleted=$?
  if [ ${_deleted} -eq 0 ]; then
    echo "RDS db instance ${_db_name} deleted successfully"
    return 0
  else
    echo "### ERROR: Failed to delete RDS db instance ${_db_name} after maximum 30 minutes (30 seconds, 60 checks)"
    echo "Error code ${_deleted}"
    echo "Waiting additional 5 minutes to delete RDS db instance"
    # the status is checked once more after the last wait
    for (( _n=0 ; _n<=5 ; _n++ ));
    do
      _status=$(aws rds describe-db-instances --db-instance-identifier "${_db_name}" --query DBInstances[0].DBInstanceStatus --output text 2>&1)
      _ret=$?
      if [ ${_ret} -ne 0 ] && echo "${_status}" | grep -q "DBInstanceNotFound"; then
        # only DBInstanceNotFound indicates that db instance is deleted
        echo "RDS db instance ${_db_name} deleted successfully"
        return 0
      fi
      [ ${_n} -lt 5 ] || break
      if [ ${_ret} -eq 0 ]; then
        echo "RDS db instance ${_db_name} is in ${_status} state; Waiting for 1 more minute to check status"
      else
        # any other failure (e.g. throttling or expired credentials) is retried
        echo "### WARNING: Failed to check status of RDS db instance ${_db_name}; Waiting for 1 more minute to check status"
        echo "${_status}"
      fi
      # sleep for a minute
      sleep 60
    done
    echo "### ERROR: deleting ${_db_name} did not finish correctly; RDS db instance ${_db_name} is still not deleted after additional waiting"
    echo "### Please check AWS Console and re-run the script when ${_db_name} is deleted"
    return 1
  fi
}

# RDS aurora db cluster is a special case since it takes significant time for deletion
function check_rds_db_cluster_deletion() {
  _db_cluster_name="${1}"
  aws rds wait db-cluster-deleted --db-cluster-identifier ${_db_cluster_name}
  _deleted=$?
  if [ ${_deleted} -eq 0 ]; then
    echo "RDS aurora db cluster ${_db_cluster_name} deleted successfully"
    return 0
  else
    echo "### ERROR: Failed to delete RDS aurora db cluster ${_db_cluster_name} after maximum 30 minutes (30 seconds, 60 checks)"
    echo "Error code ${_deleted}"
    echo "Waiting additional 10 minutes to delete RDS aurora db cluster"
    for n in {1..5};
    do
      _status=$(aws rds describe-db-clusters --db-cluster-identifier ${_db_cluster_name} --query DBClusters[0].Status --output text)
      _ret=$?
      if [ ${_ret} -eq 0 -o "${_status}" -eq "deleting" ]; then
        # sleep for a minute
        echo "RDS aurora db cluster ${_db_cluster_name} is in ${_status} state; Waiting for 1 more minute to check status"
        sleep 120
      elif [ ${_ret} -eq 254 -o "${_status}" -eq "" ]; then
        # return code 254 indicates that aurora db cluster is not found i.e. deleted
        return 0
      else
        echo "### ERROR: deleting ${_db_cluster_name} did not finish correctly; Exiting!"
        echo "### Please check AWS Console and re-run the script when ${_db_cluster_name} is deleted"
        return ${_ret}
      fi
    done
  fi
}

# Provision to delete AWS RDS resources separately
function delete_aws_rds_associated_resources() {
  _resource_type=${1}
  shift
  _resource_id=${1}
  case ${_resource_type} in
    "--subnet-group")
      aws rds delete-db-subnet-group --db-subnet-group-name ${_resource_id}
    ;;
    "--db-parameter-group")
      aws rds delete-db-parameter-group --db-parameter-group-name ${_resource_id}
    ;;
    "--db-cluster-parameter-group")
      aws rds delete-db-cluster-parameter-group --db-cluster-parameter-group-name ${_resource_id}
    ;;
    "--option-group")
      aws rds delete-option-group --option-group-name "${_resource_id}"
    ;;
    "--security-group")
      aws ec2 delete-security-group --group-id ${_resource_id}
    ;;
  esac
}

# Amazon RDS for Oracle (TP_RDS_ENGINE=oracle) resources created by create-rds.sh.
# Prints the instance status, "gone" if the instance does not exist; returns 1 on any other error
function oracle_rds_instance_status() {
  if _ora_out=$(aws rds describe-db-instances --db-instance-identifier "${_ora_id}" --query 'DBInstances[0].DBInstanceStatus' --output text 2>&1); then
    echo "${_ora_out}"
  elif [[ "${_ora_out}" == *"DBInstanceNotFound"* ]]; then
    echo "gone"
  else
    echo "${_ora_out}" >&2
    return 1
  fi
}

# Deletes an Oracle RDS associated resource; a resource that does not exist is skipped.
# Retries while RDS still holds a dependency on it (e.g. right after the instance is removed).
# An option group can stay "in use" for well over five minutes after its instance is deleted, so it gets 20 minutes.
function delete_oracle_rds_resource() {
  _ora_kind="${1}"
  _ora_res="${2}"
  _ora_tries=10
  [ "${_ora_kind}" == "option-group" ] && _ora_tries=40
  case ${_ora_kind} in
    "option-group") _ora_cmd=(aws rds delete-option-group --option-group-name) ;;
    "parameter-group") _ora_cmd=(aws rds delete-db-parameter-group --db-parameter-group-name) ;;
    "subnet-group") _ora_cmd=(aws rds delete-db-subnet-group --db-subnet-group-name) ;;
    "security-group") _ora_cmd=(aws ec2 delete-security-group --group-id) ;;
  esac
  for (( _ora_try=1; _ora_try<=_ora_tries; _ora_try++ )); do
    if _ora_out=$("${_ora_cmd[@]}" "${_ora_res}" 2>&1); then
      echo "Oracle RDS ${_ora_kind} ${_ora_res} deleted"
      return 0
    elif [[ "${_ora_out}" == *"NotFound"* ]]; then
      echo "Oracle RDS ${_ora_kind} ${_ora_res} not found; skipping"
      return 0
    fi
    echo "${_ora_out}"
    echo "Deleting Oracle RDS ${_ora_kind} ${_ora_res} failed (attempt ${_ora_try} of ${_ora_tries}); Waiting for 30 seconds to retry"
    sleep 30
  done
  echo "### ERROR: failed to delete Oracle RDS ${_ora_kind} ${_ora_res}; Please delete it from the AWS Console"
  return 1
}

# Deletes only the Oracle RDS instance and its own option group, parameter group, subnet group and
# security group. The PostgreSQL database, EFS, crossplane resources and the cluster are left as is
function delete_oracle_rds() {
  _ora_id="${TP_RDS_ORACLE_INSTANCE_ID:-${TP_CLUSTER_NAME}-oracle-db}"
  _ora_rc=0
  _ora_status=$(oracle_rds_instance_status) || { echo "### ERROR: checking RDS db instance ${_ora_id} failed; Exiting!"; return 1; }
  if [ "${_ora_status}" == "gone" ]; then
    echo "RDS db instance ${_ora_id} not found; skipping"
  else
    if [ "${_ora_status}" != "deleting" ]; then
      echo "Deleting RDS db instance ${_ora_id}"
      aws rds delete-db-instance --db-instance-identifier "${_ora_id}" --skip-final-snapshot --delete-automated-backups --no-paginate >/dev/null \
        || { echo "### ERROR: deleting RDS db instance ${_ora_id} failed; Exiting!"; return 1; }
    fi
    echo "Waiting to delete RDS db instance ${_ora_id}"
    if ! aws rds wait db-instance-deleted --db-instance-identifier "${_ora_id}"; then
      echo "Waiting additional 30 minutes to delete RDS db instance ${_ora_id}"
      for _ora_try in {1..30}; do
        _ora_status=$(oracle_rds_instance_status) || { echo "### ERROR: checking RDS db instance ${_ora_id} failed; Exiting!"; return 1; }
        [ "${_ora_status}" == "gone" ] && break
        if [ "${_ora_status}" != "deleting" ]; then
          echo "### ERROR: RDS db instance ${_ora_id} is in ${_ora_status} state; Please check AWS Console and re-run the script"
          return 1
        fi
        echo "RDS db instance ${_ora_id} is in ${_ora_status} state (check ${_ora_try} of 30); Waiting for 1 more minute to check status"
        sleep 60
      done
      [ "${_ora_status}" == "gone" ] || { echo "### ERROR: RDS db instance ${_ora_id} is still deleting; Please re-run the script when it is deleted"; return 1; }
    fi
    echo "RDS db instance ${_ora_id} deleted successfully"
  fi

  delete_oracle_rds_resource option-group "${TP_CLUSTER_NAME}-oracle-options" || _ora_rc=1
  delete_oracle_rds_resource parameter-group "${TP_CLUSTER_NAME}-oracle-params" || _ora_rc=1
  delete_oracle_rds_resource subnet-group "${TP_CLUSTER_NAME}-oracle-subnet-group" || _ora_rc=1
  _ora_sg_ids=$(aws ec2 describe-security-groups --filters "Name=tag:Resource,Values=${TP_CLUSTER_NAME}-oracle-rds" --query 'SecurityGroups[*].GroupId' --output text) \
    || { echo "### ERROR: looking up the Oracle RDS security group failed"; return 1; }
  for _ora_sg_id in ${_ora_sg_ids}; do
    delete_oracle_rds_resource security-group "${_ora_sg_id}" || _ora_rc=1
  done
  [ -n "${_ora_sg_ids}" ] || echo "Oracle RDS security group not found; skipping"
  return ${_ora_rc}
}

# The Oracle pass leaves everything else in place; the default pass removes the rest
function oracle_rds_next_step() {
  echo "Oracle RDS resources deleted; nothing else was touched. To run the default clean-up for everything else, run:"
  echo "unset TP_RDS_ENGINE; ./clean-up-control-plane.sh"
}

# Manual command to delete an RDS Oracle associated resource
function aws_rds_oracle_manual_delete_command() {
  case ${1} in
    "--db-instance") echo "aws rds delete-db-instance --db-instance-identifier ${2} --skip-final-snapshot --no-delete-automated-backups" ;;
    "--subnet-group") echo "aws rds delete-db-subnet-group --db-subnet-group-name ${2}" ;;
    "--db-parameter-group") echo "aws rds delete-db-parameter-group --db-parameter-group-name ${2}" ;;
    "--option-group") echo "aws rds delete-option-group --option-group-name ${2}" ;;
    "--security-group") echo "aws ec2 delete-security-group --group-id ${2}" ;;
  esac
}

# Delete RDS Oracle associated resources; resources which are already deleted (not found) are tolerated
# Resources which are still in use (e.g. by the db instance being deleted or its lingering network interfaces) are retried
# An option group used by a final DB snapshot, or by the retained automated backups, remains until they are deleted, so it
# is not retried
function delete_aws_rds_oracle_associated_resources() {
  _resource_type=${1}
  _resource_id=${2}
  for (( _attempt=1 ; _attempt<=_oracle_retry_attempts ; _attempt++ ));
  do
    _output=$(delete_aws_rds_associated_resources "${_resource_type}" "${_resource_id}" 2>&1)
    _ret=$?
    if [ ${_ret} -eq 0 ]; then
      echo "Deleted ${_resource_id}"
      return 0
    elif echo "${_output}" | grep -q "NotFound"; then
      echo "${_resource_id} not found, it is already deleted"
      return 0
    elif [ "${_resource_type}" == "--option-group" ] && \
      { echo "${_output}" | grep -q -i "snapshot" || { [ "${_oracle_final_snapshot}" == "true" ] && echo "${_output}" | grep -q "InvalidOptionGroupStateFault"; }; }; then
      echo "### NOTE: Option group ${_resource_id} is used by the final DB snapshot of the RDS Oracle db instance; it remains until the snapshot is deleted, skipping it"
      echo "${_output}"
      _oracle_leftovers+=("$(aws_rds_oracle_manual_delete_command "${_resource_type}" "${_resource_id}")   (after the final DB snapshot of the RDS Oracle db instance is deleted${_oracle_automated_backups:+, and its retained automated backups are deleted})")
      return 0
    elif [ "${_resource_type}" == "--option-group" ] && [ -n "${_oracle_automated_backups}" ] && \
      echo "${_output}" | grep -q "InvalidOptionGroupStateFault"; then
      echo "### NOTE: Option group ${_resource_id} is used by the retained automated backups of the RDS Oracle db instance (backupRetentionPeriod ${_oracle_automated_backups}); it remains until the automated backups are deleted, skipping it"
      echo "${_output}"
      _oracle_leftovers+=("$(aws_rds_oracle_manual_delete_command "${_resource_type}" "${_resource_id}")   (after the retained automated backups of the RDS Oracle db instance are deleted: aws rds describe-db-instance-automated-backups --db-instance-identifier ${_oracle_db_instance})")
      return 0
    elif echo "${_output}" | grep -q -E "InvalidOptionGroupStateFault|InvalidDBParameterGroupState|DependencyViolation|InvalidDBSubnetGroupStateFault"; then
      echo "${_resource_id} is still in use (attempt ${_attempt}/${_oracle_retry_attempts})"
      [ ${_attempt} -lt ${_oracle_retry_attempts} ] && { echo "Waiting ${_oracle_retry_interval} seconds to retry"; sleep ${_oracle_retry_interval}; }
    else
      break
    fi
  done
  echo "### WARNING: Failed to delete ${_resource_id}; please delete it manually"
  echo "${_output}"
  _oracle_leftovers+=("$(aws_rds_oracle_manual_delete_command "${_resource_type}" "${_resource_id}")")
  return 0
}

# Delete an RDS Oracle group (option group or parameter group) of the db instance; a group which is not set (the AWS
# default group is used) or an AWS default group (named default.<engine>-<version>) is never deleted
# Arguments: resource type of delete_aws_rds_associated_resources, group name, description
function delete_rds_oracle_group() {
  if [ -z "${2}" ]; then
    echo "RDS Oracle db instance ${3} is not set (the AWS default ${3} is used); nothing to delete"
  elif starts_with "${2}" "default."; then
    echo "RDS Oracle db instance ${3} ${2} is an AWS default ${3}; skipping it"
  else
    echo "Deleting RDS Oracle db instance ${3}"
    delete_aws_rds_oracle_associated_resources "${1}" "${2}"
  fi
}

# Delete the RDS Oracle option group and parameter group, which are pre-created (as the RDS aurora db cluster parameter group
# ${CP_RESOURCE_PREFIX}-db-param) and set in the claim; they can be deleted only after the db instance is deleted.
# The names are read from the managed resource of the db instance at discovery, or are the names recommended in the
# workshop README on a re-run without the managed resource. Groups which are already deleted (or never created) are not
# found, which is tolerated
function delete_rds_oracle_groups() {
  delete_rds_oracle_group --option-group "${_oracle_option_group}" "option group"
  delete_rds_oracle_group --db-parameter-group "${_oracle_db_parameter_group}" "parameter group"
}

# Print exactly one non empty line of the input; fails if the input has no or more than one non empty line
function single_line() {
  _lines=$(echo "${1}" | grep -v '^[[:space:]]*$')
  [ -n "${_lines}" ] && [ "$(echo "${_lines}" | wc -l)" -eq 1 ] && echo "${_lines}"
}

# Fixed-string prefix check; the prefix (e.g. CP_RESOURCE_PREFIX) is never used as a glob or a regular expression
function starts_with() {
  [ "${1:0:${#2}}" == "${2}" ]
}

# True when the name is "${CP_RESOURCE_PREFIX}-oracle-<suffix>" and the suffix matches the given anchored regular expression
# (e.g. ${_oracle_mr_name_suffix}); the prefix is compared as a fixed string, so the names of another prefix (e.g. the
# PostgreSQL managed resource cp1-oracle-postgres-xxxxx-xxxxx of the prefix cp1-oracle for the prefix cp1) never match
function rds_oracle_name_matches() {
  starts_with "${1}" "${CP_RESOURCE_PREFIX}-oracle-" && [[ "${1:${#CP_RESOURCE_PREFIX}+8}" =~ ${2} ]]
}

# Run kubectl with the given arguments; the output is in _kubectl_out, the error output in _kubectl_err
function run_kubectl() {
  local _err_file _rc
  _err_file=$(mktemp)
  _kubectl_out=$(kubectl "$@" 2> "${_err_file}")
  _rc=$?
  _kubectl_err=$(cat "${_err_file}")
  rm -f "${_err_file}"
  return ${_rc}
}

# Error of the RDS Oracle discovery; nothing is deleted at this point
function rds_oracle_discovery_error() {
  echo "### ERROR: Failed to look up ${1} in the cluster; nothing is deleted"
  echo "${_kubectl_err}"
  echo "### Please check the access to the cluster and re-run the script"
}

# True when the kubectl error output (_kubectl_err) shows that the cluster API cannot be reached (e.g. the cluster is already
# deleted on a re-run of the script), as opposed to an error returned by a reachable cluster
function kubectl_cluster_unreachable() {
  echo "${_kubectl_err}" | grep -q -i -E "Unable to connect to the server|connection refused|no such host|couldn't get current server API group list"
}

# Deletion protection of the RDS Oracle db instance in AWS (the provider does not report it in the managed resource);
# prints true or false, a db instance which does not exist (yet) is not protected; fails on any other error
function get_rds_oracle_deletion_protection() {
  local _out
  if _out=$(aws rds describe-db-instances --db-instance-identifier "${1}" --query 'DBInstances[0].DeletionProtection' --output text 2>&1); then
    if [ "$(echo "${_out}" | tr '[:upper:]' '[:lower:]')" == "true" ]; then echo "true"; else echo "false"; fi
  elif echo "${_out}" | grep -q "DBInstanceNotFound"; then
    echo "false"
  else
    echo "${_out}"
    return 1
  fi
}

# External name (or the given jsonpath) of the only crossplane managed resource of the given kind of the RDS Oracle composite
# Empty when there is no or more than one such managed resource; fails on any kubectl error
function get_rds_oracle_composite_resource() {
  _kind=${1}
  _jsonpath=${2:-'{range .items[*]}{.metadata.annotations.crossplane\.io/external-name}{"\n"}{end}'}
  if ! run_kubectl get "${_kind}" -l "crossplane.io/composite=${_oracle_composite}" -o jsonpath="${_jsonpath}"; then
    # printed to stderr, since the output of this function is captured
    rds_oracle_discovery_error "${_kind} managed resources of the RDS Oracle composite ${_oracle_composite}" >&2
    return 1
  fi
  single_line "${_kubectl_out}"
  return 0
}

# Discover the crossplane managed resources of the RDS Oracle claim ${CP_RESOURCE_PREFIX}-oracle of this installation
# The managed resources are selected by the claim and composite labels; the AWS names are read from the managed resources
# (crossplane generates them), never built from the prefix. A missing RDSInstance resource type means no RDS Oracle claim;
# an unreachable cluster (e.g. already deleted) is treated as no RDS Oracle claim in the cluster, so the rest of the clean-up
# (and the re-run lookup in AWS) still runs; any other kubectl error stops the script before anything is deleted
function get_rds_oracle_instance_managed_resources() {
  run_kubectl get RDSInstance.database.aws.crossplane.io -l "crossplane.io/claim-name=${_oracle_claim_name}" \
    -o jsonpath='{range .items[*]}{.metadata.name}{"|"}{.metadata.annotations.crossplane\.io/external-name}{"|"}{.metadata.labels.crossplane\.io/composite}{"|"}{.metadata.labels.crossplane\.io/claim-namespace}{"|"}{.spec.forProvider.deletionProtection}{"|"}{.spec.forProvider.skipFinalSnapshotBeforeDeletion}{"|"}{.spec.forProvider.dbParameterGroupName}{"|"}{.spec.forProvider.optionGroupName}{"|"}{.spec.forProvider.backupRetentionPeriod}{"\n"}{end}'
}

function discover_rds_oracle_managed_resources() {
  _oracle_claim_name="${CP_RESOURCE_PREFIX}-oracle"
  _ok=false
  # a cluster that cannot be reached is retried, so that a short network error is not taken for a deleted cluster
  for _attempt in 1 2 3; do
    if get_rds_oracle_instance_managed_resources; then _ok=true; break; fi
    kubectl_cluster_unreachable && [ ${_attempt} -lt 3 ] || break
    echo "The cluster cannot be reached, retrying in 10 seconds"
    sleep 10
  done
  if [ "${_ok}" != "true" ]; then
    if echo "${_kubectl_err}" | grep -q -F "doesn't have a resource type"; then
      echo "RDSInstance resource type is not installed; no RDS Oracle claim ${_oracle_claim_name} found in the cluster"
      return 0
    fi
    if kubectl_cluster_unreachable; then
      echo "### WARNING: The cluster cannot be reached; no RDS Oracle claim ${_oracle_claim_name} is looked up in the cluster"
      echo "${_kubectl_err}"
      echo "### If the RDS Oracle claim still exists, please stop the script, check the access to the cluster and re-run the script;"
      echo "### if the cluster is already deleted, set TP_ORACLE_CLEANUP_RERUN=true to look up the leftover RDS Oracle resources in AWS"
      return 0
    fi
    rds_oracle_discovery_error "RDSInstance managed resources of the RDS Oracle claim ${_oracle_claim_name}"
    return 1
  fi
  _matches=()
  while IFS='|' read -r _name _external_name _composite _claim_namespace _deletion_protection _skip_final_snapshot _parameter_group _option_group _backup_retention_period; do
    [ -n "${_name}" ] || continue
    if ! rds_oracle_name_matches "${_name}" "${_oracle_mr_name_suffix}"; then
      echo "Ignoring RDSInstance ${_name}; it does not belong to the RDS Oracle claim ${_oracle_claim_name}"
      continue
    fi
    _matches+=("${_name}|${_external_name}|${_composite}|${_claim_namespace}|${_deletion_protection}|${_skip_final_snapshot}|${_parameter_group}|${_option_group}|${_backup_retention_period}")
  done <<< "${_kubectl_out}"

  [ ${#_matches[@]} -gt 0 ] || { echo "No RDS Oracle claim ${_oracle_claim_name} found in the cluster"; return 0; }
  if [ ${#_matches[@]} -gt 1 ]; then
    echo "### ERROR: Found ${#_matches[@]} RDSInstance managed resources for the RDS Oracle claim ${_oracle_claim_name}; expected exactly one"
    printf '  %s\n' "${_matches[@]}"
    echo "### Please delete the RDS Oracle claims manually and re-run the script"
    return 1
  fi
  IFS='|' read -r _name _external_name _composite _claim_namespace _deletion_protection _skip_final_snapshot _parameter_group _option_group _backup_retention_period <<< "${_matches[0]}"
  # the provider sets the external name to the managed resource name on its first reconcile; use the same name until then
  if [ -z "${_external_name}" ]; then
    _external_name="${_name}"
  fi
  if ! rds_oracle_name_matches "${_composite}" "${_oracle_composite_name_suffix}" || \
    ! starts_with "${_name}" "${_composite}-" || [ -z "${_claim_namespace}" ]; then
    echo "### ERROR: RDSInstance ${_name} has external name '${_external_name}', composite '${_composite}' and claim namespace '${_claim_namespace}'; expected a composite of the RDS Oracle claim ${_oracle_claim_name}"
    echo "### Please delete the RDS Oracle claim manually and re-run the script"
    return 1
  fi
  # crossplane cannot delete a db instance with deletion protection; fail now instead of waiting for the deletion.
  # Both the desired value (spec.forProvider of the managed resource) and the value in AWS must be false: the claim may
  # already be patched while the db instance still has deletion protection enabled. The provider does not report the
  # value of the db instance in the managed resource, so it is read from AWS
  if ! _observed_deletion_protection=$(get_rds_oracle_deletion_protection "${_external_name}"); then
    echo "### ERROR: Failed to check the deletion protection of RDS Oracle db instance ${_external_name} in AWS; nothing is deleted"
    echo "${_observed_deletion_protection}"
    echo "### Please check the access to AWS and re-run the script"
    return 1
  fi
  if [ "${_deletion_protection}" == "true" ] || [ "${_observed_deletion_protection}" == "true" ]; then
    echo "### ERROR: RDS Oracle db instance ${_external_name} (RDSInstance ${_name}) has deletion protection enabled; nothing is deleted (desired: '${_deletion_protection}', in AWS: '${_observed_deletion_protection}')"
    echo "### Please disable the deletion protection of the RDS Oracle claim, wait until the value of the db instance in AWS is False, and re-run the script:"
    echo "  kubectl patch tibcooracleinstance.database.platform.tibco.com -n ${_claim_namespace} ${_oracle_claim_name} --type merge -p '{\"spec\":{\"parameters\":{\"deletionProtection\":false}}}'"
    echo "  aws rds describe-db-instances --db-instance-identifier ${_external_name} --query 'DBInstances[0].DeletionProtection' --output text"
    return 1
  fi

  _oracle_db_instance_mr="${_name}"
  _oracle_db_instance="${_external_name}"
  _oracle_composite="${_composite}"
  _oracle_claim_namespace="${_claim_namespace}"
  # the groups the db instance actually uses (set in the claim); empty when the AWS default group is used
  _oracle_db_parameter_group="${_parameter_group}"
  _oracle_option_group="${_option_group}"
  # crossplane takes a final DB snapshot unless the claim skips it (skipFinalSnapshotBeforeDeletion, default true)
  [ "${_skip_final_snapshot}" == "true" ] || _oracle_final_snapshot=true
  # crossplane keeps the automated backups of the db instance (deleteAutomatedBackups false); with a backup retention period
  # greater than 0 they keep the option group in use
  if [[ "${_backup_retention_period}" =~ ^[0-9]+$ ]] && [ "${_backup_retention_period}" -gt 0 ]; then
    _oracle_automated_backups="${_backup_retention_period}"
  fi
  # the AWS names of the composed associated resources are read from the managed resources of the same composite; the
  # parameter group and the option group are not composed, they are pre-created and their names are read above
  _oracle_db_subnet_group=$(get_rds_oracle_composite_resource DBSubnetGroup.database.aws.crossplane.io) || return 1
  _oracle_db_security_group_id=$(get_rds_oracle_composite_resource SecurityGroup.ec2.aws.crossplane.io \
    '{range .items[*]}{.status.atProvider.securityGroupID}{"\n"}{end}') || return 1
  echo "Found RDS Oracle claim ${_oracle_claim_namespace}/${_oracle_claim_name}: db instance ${_oracle_db_instance}, subnet group '${_oracle_db_subnet_group}', security group '${_oracle_db_security_group_id}', parameter group '${_oracle_db_parameter_group}', option group '${_oracle_option_group}'"
  [ "${_oracle_final_snapshot}" == "true" ] && echo "RDS Oracle db instance ${_oracle_db_instance} is deleted with a final DB snapshot (skipFinalSnapshotBeforeDeletion of the claim is not true)"
  [ -n "${_oracle_automated_backups}" ] && echo "RDS Oracle db instance ${_oracle_db_instance} is deleted keeping its automated backups (backupRetentionPeriod ${_oracle_automated_backups}), which keep the option group in use"
  return 0
}

# Delete the RDS Oracle claim and wait until crossplane deletes the db instance; crossplane uses the deletion settings of the claim
# (skipFinalSnapshotBeforeDeletion, finalDBSnapshotIdentifier, deletionProtection)
function delete_rds_oracle_claim() {
  echo "Deleting RDS Oracle claim ${_oracle_claim_namespace}/${_oracle_claim_name}"
  if ! run_kubectl delete tibcooracleinstance.database.platform.tibco.com -n "${_oracle_claim_namespace}" "${_oracle_claim_name}" --ignore-not-found=true --wait=false; then
    echo "### ERROR: Failed to delete RDS Oracle claim ${_oracle_claim_namespace}/${_oracle_claim_name}"
    echo "${_kubectl_err}"
    return 1
  fi
  [ -n "${_kubectl_out}" ] && echo "${_kubectl_out}"
  echo "Waiting for crossplane to delete RDS Oracle db instance ${_oracle_db_instance} (maximum 60 minutes)"
  for (( _n=1 ; _n<=60 ; _n++ ));
  do
    # only a successful lookup without the managed resource counts as deleted
    if run_kubectl get RDSInstance.database.aws.crossplane.io "${_oracle_db_instance_mr}" --ignore-not-found=true -o name; then
      if [ -z "${_kubectl_out}" ]; then
        echo "RDS Oracle db instance managed resource ${_oracle_db_instance_mr} is deleted"
        break
      fi
    else
      echo "### WARNING: Failed to check RDS Oracle db instance managed resource ${_oracle_db_instance_mr}"
      echo "${_kubectl_err}"
    fi
    if [ ${_n} -eq 60 ]; then
      echo "### ERROR: RDS Oracle db instance managed resource ${_oracle_db_instance_mr} is still not deleted after 60 minutes"
      echo "### Please check the status with: kubectl describe RDSInstance.database.aws.crossplane.io ${_oracle_db_instance_mr}"
      return 1
    fi
    sleep 60
  done
  # the composed associated resources can be deleted only after the db instance is deleted; give crossplane some time to
  # delete them
  _kinds="SecurityGroup.ec2.aws.crossplane.io,DBSubnetGroup.database.aws.crossplane.io"
  for (( _n=1 ; _n<=10 ; _n++ ));
  do
    # only a successful lookup without managed resources counts as deleted
    if run_kubectl get "${_kinds}" -l "crossplane.io/composite=${_oracle_composite}" -o name; then
      [ -n "${_kubectl_out}" ] || { echo "RDS Oracle associated managed resources are deleted"; return 0; }
      _mrs="${_kubectl_out}"
    else
      _mrs="${_kubectl_err}"
    fi
    [ ${_n} -lt 10 ] && sleep 30
  done
  echo "### WARNING: RDS Oracle associated managed resources are still not deleted (or could not be checked); they are deleted from AWS after the charts are uninstalled"
  echo "${_mrs}"
  return 0
}

# Ownership of an RDS Oracle db instance or security group found in AWS, from its tags: owned only when it is tagged with cluster-name
# ${TP_CLUSTER_NAME} (commonTags of the claim) AND with ${_oracle_owner_tag_key} ${CP_RESOURCE_PREFIX}-oracle (added by
# the claims chart); both are compared for exact equality, so the resources of a claim of another prefix (e.g. the
# prefix cp1-oracle for the prefix cp1) or of another cluster never match. The tags written by crossplane are not used.
# Arguments: cluster-name tag, ownership tag
function aws_rds_oracle_resource_owned() {
  [ "${1}" == "${TP_CLUSTER_NAME}" ] && [ "${2}" == "${CP_RESOURCE_PREFIX}-oracle" ]
}

# Select the RDS Oracle resources found in AWS that are owned by this installation, from input lines
# "<id><TAB><cluster-name tag><TAB><ownership tag>"; the owned ids are in _candidates.
# Resources of the claim (ownership tag ${CP_RESOURCE_PREFIX}-oracle) which are not tagged with cluster-name ${TP_CLUSTER_NAME}
# are reported and skipped (counted in _skipped); those without a cluster-name tag at all are also listed for manual deletion
# (after verifying that they belong to this installation). Resources without the ownership tag of the claim are ignored.
# Arguments: description, resource type of aws_rds_oracle_manual_delete_command
function select_owned_aws_rds_oracle_resources() {
  _description=${1}
  _manual_resource_type=${2}
  _candidates=''
  _skipped=0
  while IFS=$'\t' read -r _id _tag_cluster_name _tag_owner; do
    [ -n "${_id}" ] || continue
    if aws_rds_oracle_resource_owned "${_tag_cluster_name}" "${_tag_owner}"; then
      _candidates="${_candidates}${_id}"$'\n'
    elif [ "${_tag_owner}" == "${CP_RESOURCE_PREFIX}-oracle" ]; then
      _skipped=$(( _skipped + 1 ))
      echo "Found ${_description} ${_id} (${_oracle_owner_tag_key} ${_tag_owner}), but it is not tagged with cluster-name ${TP_CLUSTER_NAME} (cluster-name: '${_tag_cluster_name}'); skipping it"
      if [ -z "${_tag_cluster_name}" ] || [ "${_tag_cluster_name}" == "None" ]; then
        _oracle_leftovers+=("$(aws_rds_oracle_manual_delete_command "${_manual_resource_type}" "${_id}")   (not tagged with cluster-name; verify that it belongs to this installation before deleting it)")
      fi
    fi
  done
}

# The RDS db subnet group is not tagged, so its ownership cannot be verified: the subnet groups named as generated by
# crossplane for the claim ${CP_RESOURCE_PREFIX}-oracle (${CP_RESOURCE_PREFIX}-oracle-xxxxx-xxxxx) are listed for manual deletion only
function list_rds_oracle_subnet_groups() {
  _output=$(aws rds describe-db-subnet-groups --query "DBSubnetGroups[].DBSubnetGroupName" --output text 2> /dev/null | tr '\t' '\n')
  while read -r _subnet_group; do
    { [ -n "${_subnet_group}" ] && rds_oracle_name_matches "${_subnet_group}" "${_oracle_mr_name_suffix}"; } || continue
    echo "Found RDS db subnet group ${_subnet_group}, its ownership cannot be verified; skipping it"
    _oracle_leftovers+=("$(aws_rds_oracle_manual_delete_command --subnet-group "${_subnet_group}")")
  done <<< "${_output}"
}

# Re-run of the script (or the RDS Oracle managed resources are already deleted): crossplane is uninstalled at this point,
# so look up the RDS Oracle db instance and security group in AWS by their tags and delete only the ones owned by this
# installation: tagged with cluster-name ${TP_CLUSTER_NAME} AND ${_oracle_owner_tag_key} ${CP_RESOURCE_PREFIX}-oracle.
# The pre-created option group and parameter group (named as recommended in the workshop README, since there is no managed
# resource to read their names from) are deleted by their names after the db instance is deleted, unless a
# db instance of the claim which is not owned by this installation is found (it may still use them). The subnet groups of
# the claim are listed for manual deletion in any case.
# Runs only when TP_ORACLE_CLEANUP_RERUN is true, since it looks up the resources of the whole AWS account and region
function delete_rds_oracle_resources_without_crossplane() {
  # no managed resource to read the group names from: the names recommended in the workshop README
  _oracle_db_parameter_group="${_oracle_readme_db_parameter_group}"
  _oracle_option_group="${_oracle_readme_option_group}"
  echo "Looking up leftover RDS Oracle resources of the claim ${CP_RESOURCE_PREFIX}-oracle tagged with cluster-name ${TP_CLUSTER_NAME} in AWS"
  _tag_query="Tags[?Key=='cluster-name'].Value|[0],Tags[?Key=='${_oracle_owner_tag_key}'].Value|[0]"
  if ! _output=$(aws rds describe-db-instances --query "DBInstances[].[DBInstanceIdentifier,${_tag_query//Tags/TagList}]" --output text 2>&1); then
    echo "### WARNING: Failed to look up RDS db instances; skipping RDS Oracle resources"
    echo "${_output}"
    return 0
  fi
  select_owned_aws_rds_oracle_resources "RDS db instance" --db-instance <<< "${_output}"
  _instances=${_candidates}
  _skipped_instances=${_skipped}

  # the filter only narrows the lookup to the security groups of the claim; the ownership is decided by the tags
  _security_groups=''
  if _output=$(aws ec2 describe-security-groups --filters "Name=tag:${_oracle_owner_tag_key},Values=${CP_RESOURCE_PREFIX}-oracle" \
    --query "SecurityGroups[].[GroupId,${_tag_query}]" --output text 2>&1); then
    select_owned_aws_rds_oracle_resources "security group" --security-group <<< "${_output}"
    _security_groups=${_candidates}
  else
    echo "### WARNING: Failed to look up security groups; skipping them"
    echo "${_output}"
  fi

  # listed before anything is deleted, so an orphan subnet group is reported even when no tagged resource is found
  list_rds_oracle_subnet_groups

  if [ ${_skipped_instances} -gt 0 ]; then
    echo "### WARNING: Found an RDS db instance of the RDS Oracle claim ${CP_RESOURCE_PREFIX}-oracle which is not owned by this installation; skipping the option group ${_oracle_option_group} and the parameter group ${_oracle_db_parameter_group}"
    _oracle_leftovers+=("$(aws_rds_oracle_manual_delete_command --option-group "${_oracle_option_group}")   (after verifying that no RDS db instance uses it)")
    _oracle_leftovers+=("$(aws_rds_oracle_manual_delete_command --db-parameter-group "${_oracle_db_parameter_group}")   (after verifying that no RDS db instance uses it)")
  fi

  if [ -z "${_instances}${_security_groups}" ]; then
    echo "No leftover RDS Oracle resources tagged as owned by this installation found in AWS"
    [ ${_skipped_instances} -gt 0 ] || delete_rds_oracle_groups
    return 0
  fi

  if [ "$(echo "${_instances}" | grep -c -v '^[[:space:]]*$')" -gt 1 ]; then
    echo "### WARNING: Found more than one RDS db instance tagged as owned by the RDS Oracle claim ${CP_RESOURCE_PREFIX}-oracle; skipping RDS Oracle resources"
    echo "${_instances}"
    for _instance in ${_instances}; do
      _oracle_leftovers+=("$(aws_rds_oracle_manual_delete_command --db-instance "${_instance}")")
    done
    if [ ${_skipped_instances} -eq 0 ]; then
      _oracle_leftovers+=("$(aws_rds_oracle_manual_delete_command --option-group "${_oracle_option_group}")")
      _oracle_leftovers+=("$(aws_rds_oracle_manual_delete_command --db-parameter-group "${_oracle_db_parameter_group}")")
    fi
    return 0
  fi

  for _instance in ${_instances}; do
    _oracle_db_instance="${_instance}"
    # honour the default of the claim (skipFinalSnapshotBeforeDeletion: true), unless a final snapshot identifier is given;
    # the automated backups are kept (the AWS CLI deletes them by default)
    _snapshot_args=("--skip-final-snapshot")
    if [ -n "${TP_ORACLE_FINAL_DB_SNAPSHOT_IDENTIFIER}" ]; then
      _snapshot_args=("--no-skip-final-snapshot" "--final-db-snapshot-identifier" "${TP_ORACLE_FINAL_DB_SNAPSHOT_IDENTIFIER}")
      _oracle_final_snapshot=true
    fi
    echo "Deleting RDS Oracle db instance ${_oracle_db_instance}"
    _output=$(aws rds delete-db-instance --db-instance-identifier "${_oracle_db_instance}" "${_snapshot_args[@]}" --no-delete-automated-backups 2>&1)
    _ret=$?
    if [ ${_ret} -ne 0 ] && ! echo "${_output}" | grep -q -E "DBInstanceNotFound|already being deleted"; then
      echo "### ERROR: Failed to delete RDS Oracle db instance ${_oracle_db_instance}"
      echo "${_output}"
      return 1
    fi
    echo "Waiting to delete RDS Oracle db instance"
    check_rds_db_instance_deletion "${_oracle_db_instance}" || return 1
  done

  # the db instance is deleted at this point
  [ ${_skipped_instances} -gt 0 ] || delete_rds_oracle_groups

  for _security_group in ${_security_groups}; do
    delete_aws_rds_oracle_associated_resources --security-group "${_security_group}"
  done
  return 0
}

echo "Exporting Global variables"
export TP_CLUSTER_NAME=${TP_CLUSTER_NAME:-"${CLUSTER_NAME}"}
export TP_CLUSTER_REGION=${TP_CLUSTER_REGION:-"${CLUSTER_REGION}"}
export TP_STORAGE_CLASS_EFS=${TP_STORAGE_CLASS_EFS:-"efs-sc"}
export TP_CROSSPLANE_ENABLED=${TP_CROSSPLANE_ENABLED:-"${CROSSPLANE_ENABLED}"}
export TP_DELETE_CLUSTER=${TP_DELETE_CLUSTER:-"true"}
_role_name="${TP_CLUSTER_NAME}-crossplane-${TP_CLUSTER_REGION}"
export TP_CROSSPLANE_ROLE="${TP_CROSSPLANE_ROLE:-${_role_name}}"
export TP_DELETE_TIBCO_RESOURCE_SET=${TP_DELETE_TIBCO_RESOURCE_SET:-"true"}
export CP_RESOURCE_PREFIX=${CP_RESOURCE_PREFIX}
export TP_RDS_ENGINE=${TP_RDS_ENGINE:-"postgres"}
export TP_ORACLE_CLEANUP_RERUN=${TP_ORACLE_CLEANUP_RERUN:-"false"}
# following the pattern for the RDS Oracle option group and parameter group names recommended in the workshop README; used
# only on a re-run without the managed resource of the db instance (otherwise the names are read from it)
_oracle_readme_db_parameter_group="${CP_RESOURCE_PREFIX}-oracle-param"
_oracle_readme_option_group="${CP_RESOURCE_PREFIX}-oracle-option"

[ -n "${TP_CLUSTER_NAME}" ] || { printf "Missing value for TP_CLUSTER_NAME\n\n"; usage; }
[ -n "${TP_CLUSTER_REGION}" ] || { printf "Missing value for TP_CLUSTER_REGION\n\n"; usage; } 
[ -n "${TP_CROSSPLANE_ENABLED}" ] || { printf "Missing value for TP_CROSSPLANE_ENABLED\n\n"; usage; }
[ -n "${TP_DELETE_CLUSTER}" ] || { printf "Missing value for TP_DELETE_CLUSTER\n\n"; usage; }
[ "${TP_RDS_ENGINE}" == "postgres" ] || [ "${TP_RDS_ENGINE}" == "oracle" ] || { echo "### ERROR: unsupported value of TP_RDS_ENGINE: ${TP_RDS_ENGINE}. Allowed values are postgres, oracle"; exit 1; }

# The Oracle database is removed in its own pass (TP_RDS_ENGINE=oracle); run the default pass afterwards
[ "${TP_RDS_ENGINE}" == "oracle" ] && { delete_oracle_rds && oracle_rds_next_step; exit $?; }

if [ "${TP_CROSSPLANE_ENABLED}" == "true" ]; then
  [ -n "${CP_RESOURCE_PREFIX}" ] || { printf "Missing value for CP_RESOURCE_PREFIX\n\n"; usage; }
  # RDS Oracle db instance (optional) created using the crossplane claim ${CP_RESOURCE_PREFIX}-oracle
  # the identifiers are recorded before anything is deleted, since the crossplane managed resources are removed along with the
  # claims; a failed lookup (on a reachable cluster) or a claim which cannot be deleted stops the script here
  discover_rds_oracle_managed_resources || exit 1
fi

# need to output empty string otherwise will output null
_efs_id=$(kubectl get sc ${TP_STORAGE_CLASS_EFS} -oyaml --ignore-not-found=true | yq eval '.parameters.fileSystemId // ""')
[ "${_efs_id}" != "" ] || { echo "Storage class ${TP_STORAGE_CLASS_EFS} not found, continuing with deletion of other objects"; }

if [ "${TP_DELETE_TIBCO_RESOURCE_SET}" == "true" ]; then
  _namespaces=$(kubectl get tibcoresourceset -A --no-headers -o custom-columns=":metadata.namespace" | sort | uniq | tr '\n' ' ')
  for _namespace in ${_namespaces}; do
    echo "Namespace ${_namespace}: removing TibcoResourceSetCRs..."
    kubectl delete tibcoresourceset -n ${_namespace} --all
  done
  sleep 120
fi

if [ "${TP_CROSSPLANE_ENABLED}" == "true" ]; then
  # we are using RDS aurora db cluster using crossplane, the cluster, subnet group, parameter group and security group identifiers can be found using CP_RESOURCE_PREFIX
  _db_cluster_name=$(kubectl get DBCluster.rds.aws.crossplane.io --no-headers -o custom-columns=":metadata.name" 2> /dev/null | grep -F "${CP_RESOURCE_PREFIX}-aurora-cluster")
  _db_cluster_parameter_group=$(kubectl get DBClusterParameterGroup.rds.aws.crossplane.io --no-headers -o custom-columns=":metadata.name" 2> /dev/null | grep -F "${CP_RESOURCE_PREFIX}-aurora-cluster")
  # 1.10.0 onwards, we do not use crossplane to create cluster parameter group, so the above command will result into an empty string.
  # following the pattern for cluster parameter group name recommended in the workshop README
  if [ -z "${_db_cluster_parameter_group}" ]; then
    # only when it exists: the README creates it for the Aurora claim only (not for an RDS Oracle claim)
    if aws rds describe-db-cluster-parameter-groups --db-cluster-parameter-group-name "${CP_RESOURCE_PREFIX}-db-param" > /dev/null 2>&1; then
      _db_cluster_parameter_group="${CP_RESOURCE_PREFIX}-db-param"
    else
      echo "RDS db cluster parameter group ${CP_RESOURCE_PREFIX}-db-param not found; nothing to delete"
    fi
  fi
  _db_subnet_group=$(kubectl get DBSubnetGroup.database.aws.crossplane.io --no-headers -o custom-columns=":metadata.name" 2> /dev/null | grep -F "${CP_RESOURCE_PREFIX}-aurora-cluster")
  _db_security_group_name=$(kubectl get SecurityGroup.ec2.aws.crossplane.io --no-headers -o custom-columns=":metadata.name" 2> /dev/null | grep -F "${CP_RESOURCE_PREFIX}-aurora-cluster")
  [ -n "${_db_security_group_name}" ] && _db_security_group_id=$(kubectl get SecurityGroup.ec2.aws.crossplane.io ${_db_security_group_name} -o=jsonpath='{@.status.atProvider.securityGroupID}' 2> /dev/null)
fi

# Delete Ingress and Gateway objects first so their cloud load balancers are torn down
# before the cluster is deleted; otherwise leaked load balancers block network deletion.
echo "Deleting all ingress objects"
kubectl delete ingress -A --all --timeout=180s

echo "Deleting all gateway objects"
kubectl delete httproute -A --all --ignore-not-found=true --timeout=180s 2>/dev/null
kubectl delete gateway -A --all --ignore-not-found=true --timeout=180s 2>/dev/null

echo "Sleep 2 minutes"
sleep 120

echo "Deleting all installed charts with no layer labels"
helm ls --selector '!layer' -a -A -o json | jq -r '.[] | "\(.name) \(.namespace)"' | while read -r _line; do
  _release=$(echo ${_line} | awk '{print $1}')
  _namespace=$(echo ${_line} | awk '{print $2}')
  helm uninstall -n "${_namespace}" "${_release}"
  sleep 60 # sleep to wait for uninstallation
done

# RDS Oracle db instance is deleted by crossplane (using the deletion settings of the claim) after the Control Plane
# charts (no layer labels) are uninstalled, since their uninstallation may still use the database, and before the charts
# with layer labels (claims, compositions, providers, crossplane) are uninstalled
if [ "${TP_CROSSPLANE_ENABLED}" == "true" ] && [ -n "${_oracle_composite}" ]; then
  delete_rds_oracle_claim
  _ret=$?
  [ ${_ret} -eq 0 ] || { printf "### ERROR: Failed to delete RDS Oracle db instance %s using crossplane\n" "${_oracle_db_instance}"; printf "Please delete the RDS Oracle claim and related resources manually and then re-run the script again\n"; exit ${_ret}; }
fi

for (( _chart_layer=4 ; _chart_layer>=0 ; _chart_layer-- ));
do
  echo "Deleting all installed charts with layer ${_chart_layer} labels"
  helm ls --selector "layer=${_chart_layer}" -a -A -o json | jq -r '.[] | "\(.name) \(.namespace)"' | while read -r _line; do
    _release=$(echo ${_line} | awk '{print $1}')
    _namespace=$(echo ${_line} | awk '{print $2}')
    helm uninstall -n "${_namespace}" "${_release}"
    sleep 60 # sleep to wait for uninstallation
  done
done

# Special waiting for RDS aurora db cluster deletion, since it takes around 20+ minutes
if [ "${TP_CROSSPLANE_ENABLED}" == "true" ] && [ -n "${_db_cluster_name}" ]; then
  echo "Waiting to delete RDS aurora db cluster"
  check_rds_db_cluster_deletion "${_db_cluster_name}"
  _ret=$?
  [ ${_ret} -eq 0 ] || { printf "### ERROR: Failed to delete RDS aurora db cluster ${_db_cluster_name} even after sufficient waiting\n"; printf "Please delete AWS RDS aurora db cluster and related resources manually and then re-run the script again"; exit ${_ret}; }
fi

# RDS Oracle db instance is deleted by crossplane when its claim is deleted; confirm that it is deleted in AWS
# The associated resources can be deleted only after the db instance is deleted; those already deleted by crossplane are not found
if [ "${TP_CROSSPLANE_ENABLED}" == "true" ] && [ -n "${_oracle_composite}" ]; then
  echo "Waiting to delete RDS Oracle db instance"
  check_rds_db_instance_deletion "${_oracle_db_instance}"
  _ret=$?
  [ ${_ret} -eq 0 ] || { printf "### ERROR: Failed to delete RDS Oracle db instance %s even after sufficient waiting\n" "${_oracle_db_instance}"; printf "Please delete AWS RDS Oracle db instance and related resources (option group, parameter group, subnet group, security group) manually and then re-run the script again"; exit ${_ret}; }

  # the names of the pre-created option group and parameter group, the subnet group name and the security group id are read
  # from the managed resources at discovery; a subnet group or security group not found there is reported with the command
  # to look it up
  delete_rds_oracle_groups
  if [ -n "${_oracle_db_subnet_group}" ]; then
    echo "Deleting RDS Oracle db subnet group"
    delete_aws_rds_oracle_associated_resources --subnet-group "${_oracle_db_subnet_group}"
  else
    echo "### WARNING: RDS Oracle db subnet group was not found in the managed resources of the claim"
    _oracle_leftovers+=("db subnet group (not found in the managed resources, named ${_oracle_composite}-*): aws rds describe-db-subnet-groups --query \"DBSubnetGroups[].DBSubnetGroupName\" --output text")
  fi
  if [ -n "${_oracle_db_security_group_id}" ]; then
    echo "Deleting RDS Oracle db security group"
    delete_aws_rds_oracle_associated_resources --security-group "${_oracle_db_security_group_id}"
  else
    echo "### WARNING: RDS Oracle security group id was not found in the managed resources of the claim"
    _oracle_leftovers+=("security group (id not found in the managed resources): aws ec2 describe-security-groups --filters \"Name=group-name,Values=${CP_RESOURCE_PREFIX}-oracle-sg-*\" Name=tag:cluster-name,Values=${TP_CLUSTER_NAME} Name=tag:${_oracle_owner_tag_key},Values=${CP_RESOURCE_PREFIX}-oracle --query \"SecurityGroups[].GroupId\" --output text")
  fi
elif [ "${TP_CROSSPLANE_ENABLED}" == "true" ] && [ "${TP_ORACLE_CLEANUP_RERUN}" == "true" ]; then
  delete_rds_oracle_resources_without_crossplane
  _ret=$?
  [ ${_ret} -eq 0 ] || { printf "### ERROR: Failed to delete RDS Oracle db instance %s\n" "${_oracle_db_instance}"; printf "Please delete AWS RDS Oracle db instance and related resources (option group, parameter group, subnet group, security group) manually and then re-run the script again"; exit ${_ret}; }
elif [ "${TP_CROSSPLANE_ENABLED}" == "true" ]; then
  echo "No RDS Oracle claim found; to look up and delete the leftover RDS Oracle resources of the claim ${CP_RESOURCE_PREFIX}-oracle in AWS by their tags, and the option group ${_oracle_readme_option_group} and parameter group ${_oracle_readme_db_parameter_group} (e.g. on a re-run of the script), set TP_ORACLE_CLEANUP_RERUN=true"
fi
if [ ${#_oracle_leftovers[@]} -gt 0 ]; then
  echo "### WARNING: Following RDS Oracle resources are not deleted; please delete them manually"
  printf '  %s\n' "${_oracle_leftovers[@]}"
fi


if [ "${TP_CROSSPLANE_ENABLED}" == "false" ]; then
  if [ "${_efs_id}" != "" ]; then
    echo "Detected EFS_ID: ${_efs_id}; Now deleting EFS"
    aws efs describe-mount-targets --file-system-id ${_efs_id} > mount_targets.json
    _mount_target_ids=$(jq -r '.MountTargets[].MountTargetId' mount_targets.json)
    for _id in ${_mount_target_ids[@]}; do
      echo "Deleting Mount Target with ID: ${_id}"
      aws efs delete-mount-target --mount-target-id ${_id}
    done
    echo "Mount Target deletion is in progress...Sleep 2 minutes"
    sleep 120
    aws efs delete-file-system --file-system-id ${_efs_id}

    _efs_sg_id=$(aws ec2 describe-security-groups --filters Name=tag:Resource,Values=${TP_CLUSTER_NAME}-efs --query "SecurityGroups[*].{Name:GroupName,ID:GroupId}" | yq eval '.[].ID  // ""')
    if [ "${_efs_sg_id}" != "" ]; then
      echo "Detected EFS_SG_ID: ${_efs_sg_id} now deleting EFS_SG_ID"
      delete_aws_rds_associated_resources --security-group ${_efs_sg_id}
    fi
    rm -rf mount_targets.json
  fi

  echo "Deleting RDS db instance"
  aws rds delete-db-instance --db-instance-identifier ${TP_CLUSTER_NAME}-db --skip-final-snapshot --no-paginate

  # echo "Deleting Redis"
  # aws elasticache delete-replication-group --replication-group-id ${TP_CLUSTER_NAME}-redis --no-retain-primary-cluster --no-paginate

  echo "Waiting to delete RDS db instance"
  check_rds_db_instance_deletion "${TP_CLUSTER_NAME}-db"
  _ret=$?
  [ ${_ret} -eq 0 ] || { printf "### ERROR: Failed to delete RDS db instance ${TP_CLUSTER_NAME}-db even after sufficient waiting\n"; printf "Please try the deletion manually and re-run the scripts"; exit ${_ret}; }

  # echo "Waiting to delete Redis"
  # aws elasticache wait replication-group-deleted --replication-group-id ${TP_CLUSTER_NAME}-redis
  # _deleted=$?
  # [ ${_deleted} -eq 0 ] || { echo "### ERROR: Failed to delete Redis replication group ${TP_CLUSTER_NAME}-redis after 10 minutes (15 seconds, 40 checks)"; echo "Error code ${_deleted}"; }
  # if [ ${_deleted} -ne 0 ]; then
  #   echo "Waiting additional 5 minutes to delete Redis replication group"
  #   for n in {1..5};
  #   do
  #     _status=$(aws elasticache describe-replication-groups --replication-group-id ${TP_CLUSTER_NAME}-redis --query ReplicationGroups[0].Status --output text)
  #     _ret=$?
  #     if [ ${_ret} -eq 0 -o "${_status}" -eq "deleting" ]; then
  #       # sleep for a minute
  #       echo "Redis replication group ${TP_CLUSTER_NAME}-redis is in ${_status} state; Waiting for 1 more minute to check status"
  #       sleep 60
  #     elif [ ${_ret} -eq 254 -o "${_status}" -eq "" ]; then
  #       # return code 254 indicates that db instance is not found
  #       break
  #     else
  #       echo "### ERROR: deleting ${TP_CLUSTER_NAME}-redis operation did not finish correctly; Exiting!"
  #       echo "### ### Please check AWS Console and re-run the script when ${TP_CLUSTER_NAME}-redis is deleted"
  #       exit ${_ret}
  #     fi
  #   done
  # fi

  _db_subnet_group="${TP_CLUSTER_NAME}-subnet-group"

  # echo "Deleting Cache subnet group"
  # aws elasticache delete-cache-subnet-group --cache-subnet-group-name ${TP_CLUSTER_NAME}-cache-subnet-group --no-paginate

  _db_security_group_id=$(aws ec2 describe-security-groups --filters Name=tag:Resource,Values=${TP_CLUSTER_NAME}-rds --query "SecurityGroups[*].{Name:GroupName,ID:GroupId}" | yq eval '.[].ID  // ""')

  # echo "Deleting Redis security group"
  # _redis_sg_id=$(aws ec2 describe-security-groups --filters Name=tag:Resource,Values=${TP_CLUSTER_NAME}-redis --query "SecurityGroups[*].{Name:GroupName,ID:GroupId}" | yq eval '.[].ID  // ""')
  # if [ "${_redis_sg_id}" != "" ]; then
  #   echo "Detected Redis security group id: ${_redis_sg_id}; Now deleting"
  #   aws ec2 delete-security-group --group-id ${_redis_sg_id}
  # fi
fi

# Even if RDS aurora db cluster/instance is removed, the associated resources may linger; deleting those
[ -n "${_db_parameter_group}" ] && { echo "Deleting RDS db instance parameter group"; delete_aws_rds_associated_resources --db-parameter-group "${_db_parameter_group}"; }
[ -n "${_db_cluster_parameter_group}" ] && { echo "Deleting RDS db cluster parameter group"; delete_aws_rds_associated_resources --db-cluster-parameter-group "${_db_cluster_parameter_group}"; }
[ -n "${_db_subnet_group}" ] && { echo "Deleting RDS db subnet group"; delete_aws_rds_associated_resources --subnet-group "${_db_subnet_group}"; }
[ -n "${_db_security_group_id}" ] && { echo "Deleting RDS db security group"; delete_aws_rds_associated_resources --security-group "${_db_security_group_id}"; }


if [ "${TP_CROSSPLANE_ENABLED}" == "true" ]; then
  echo "Detaching role policy to IAM role ${TP_CROSSPLANE_ROLE}"
  aws iam detach-role-policy --policy-arn arn:aws:iam::aws:policy/AdministratorAccess --role-name ${TP_CROSSPLANE_ROLE}
  _ret=$?
  [ ${_ret} -eq 0 ] || { echo "### ERROR: failed to detach policy to IAM role for crossplane. Please re-run the script"; exit ${_ret}; }

  echo "Deleting crossplane role"
  aws iam delete-role --role-name ${TP_CROSSPLANE_ROLE}
  _ret=$?
  [ ${_ret} -eq 0 ] || { echo "### ERROR: failed to delete IAM role for crossplane. Please re-run the script"; exit ${_ret}; }
fi

if [ "${TP_DELETE_CLUSTER}" == "true" ]; then
  echo "Deleting cluster"
  eksctl delete cluster --name=${TP_CLUSTER_NAME} --disable-nodegroup-eviction --force
else 
  echo "Not deleting cluster"
fi
