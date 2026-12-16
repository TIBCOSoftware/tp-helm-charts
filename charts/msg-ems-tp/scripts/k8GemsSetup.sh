#!/bin/bash

#
# Copyright (c) 2023-2026. Cloud Software Group, Inc.
# This file is subject to the license terms contained
# in the license file that is distributed with this file.
#

base="$(cd "${0%/*}" 2>/dev/null; echo "$PWD")"
cmd="${0##*/}"
usage="$cmd  -- configure K8 EMS server gems users"

tmpdir=/logs/tmp/ems-reg
rm -rf $tmpdir
mkdir -p $tmpdir
cd $tmpdir
export EMS_REG_USER=${EMS_REG_USER:-admin}
export EMS_REG_PASS=${EMS_REG_PASS:-""}
export EMS_RESTD_DIR=$tmpdir
export EMS_CERT_DIR=
export MSG_DP_TYPE=k8s


echo >&2 "#+: Checking for View-user"
#.. Setup ems-registraton info
logDebug="-log-level debug"
logDebug=
MSG_DP_TYPE=k8s
export EMS_RESTD_DIR=$PWD/restd
mkdir -p $EMS_RESTD_DIR
setupRegistration=$( ems-registration 2>&1 k8sregister $logDebug -preload )
# Check capability for a view user
audit=$(echo 'show  state' | ems-registration 2>&1  tibemsadmin $logDebug -role view "$MY_INSTANCE_ID" )
# echo "#+: ====== DEBUG ====== $setupRegistration"
# echo "#+: ====== DEBUG ====== $audit"
egrep -q 'State:[[:space:]]+active' <<< "$audit" && echo "... Already have a view user" && exit 0
# Cleanup
rm -f "$EMS_RESTD_DIR"/*

# This is the normal case for a fresh install
# else VIEW-USER missing
# Attempt to update the registration using default Admin user
cat - <<! > $tmpdir/reg.yaml
groupName: $EMS_CAP_NAME
groupType: ems
dataplaneId: $MY_DATAPLANE_ID
resourceInstanceId: $MY_INSTANCE_ID
registrationUser: "$EMS_REG_USER"
registrationPass: "$EMS_REG_PASS"
clientUrl: "$EMS_PODS_URL"
monitorUrl: "$EMS_PODS_MONURL"
!

echo >&2 "#+: Setting / Updating Gems permissions"
ems-registration register -spec reg.yaml
rtc=$?

gemsAdminUser=$( egrep adminUser /credentials/gems.credentials.yaml | cut -d: -f2- | tr -d ' ' )
gemsAdminPass=$( egrep adminPassword /credentials/gems.credentials.yaml | cut -d: -f2- | tr -d ' ' )
if [ $rtc -ne 0 ] && [ -n "$gemsAdminUser" ] && [ -n "$gemsAdminPass" ]; then
    # Default admin use
    echo >&2 "#+: Default admin user failed, retrying a Gems admin user"
    cat - <<! > $tmpdir/reg.yaml
groupName: $EMS_CAP_NAME
groupType: ems
dataplaneId: $MY_DATAPLANE_ID
resourceInstanceId: $MY_INSTANCE_ID
registrationUser: $gemsAdminUser
registrationPass: $gemsAdminPass
clientUrl: "$EMS_PODS_URL"
monitorUrl: "$EMS_PODS_MONURL"
!

    echo >&2 "#+: Retry setting  Gems permissions"
    ems-registration register -spec reg.yaml
    rtc=$?
fi

rm -rf $tmpdir
exit $rtc
