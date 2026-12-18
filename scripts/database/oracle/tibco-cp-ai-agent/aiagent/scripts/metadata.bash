#!/bin/bash
#
# Copyright (c) 2026. Cloud Software Group, Inc.
# This file is subject to the license terms contained
# in the license file that is distributed with this file.

# Oracle schema contract for the TIBCO AI Agent. Engine-neutral names;
# oracle-helper.bash creates DB_USER, its grants, the DB_NAME service alias and the
# aiagent-oracle-credential secret, then applies sql/${CURRENT_VERSION}-up.sql as DB_USER.

DB_NAME="${DB_PREFIX}aiagentdb"
DB_USER="${DB_PREFIX}aiagentuser"

PREVIOUS_VERSION=7
CURRENT_VERSION=7
