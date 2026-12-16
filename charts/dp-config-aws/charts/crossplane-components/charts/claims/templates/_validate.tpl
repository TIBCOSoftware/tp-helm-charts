{{/*
  Copyright (c) 2023-2026. Cloud Software Group, Inc.
  This file is subject to the license terms contained
  in the license file that is distributed with this file.
*/}}

{{/*
================================================================
                  SECTION VALIDATION
================================================================   
*/}}

{{/* returns "true" when the value is an integer (a whole float64 from a values file, or an int from --set), else empty */}}
{{- define "claims.is-integer" }}
{{- if or (kindIs "int" .) (kindIs "int64" .) }}
{{- "true" }}
{{- else if and (kindIs "float64" .) (eq (float64 .) (floor .)) }}
{{- "true" }}
{{- end }}
{{- end }}

{{/* returns, as YAML, the oracleInstance mandatory and additional configuration parameters as one map;
     null values are dropped, keys set in both blocks are rejected in claims.validate;
     "true"/"false" and digit-only strings of boolean and integer parameters are converted */}}
{{- define "claims.oracle-parameters" }}
{{- $params := dict }}
{{- range $key, $value := .Values.oracleInstance.mandatoryConfigurationParameters | default dict }}
{{- if not (kindIs "invalid" $value) }}
{{- $_ := set $params $key $value }}
{{- end }}
{{- end }}
{{- range $key, $value := .Values.oracleInstance.additionalConfigurationParameters | default dict }}
{{- if and (not (kindIs "invalid" $value)) (not (hasKey $params $key)) }}
{{- $_ := set $params $key $value }}
{{- end }}
{{- end }}
{{- range $key := list "applyImmediately" "deletionProtection" "enablePerformanceInsights" "multiAZ" "publiclyAccessible" "skipFinalSnapshotBeforeDeletion" "storageEncrypted" }}
{{- $value := get $params $key }}
{{- if and (kindIs "string" $value) (has $value (list "true" "false")) }}
{{- $_ := set $params $key (eq $value "true") }}
{{- end }}
{{- end }}
{{- range $key := list "allocatedStorage" "maxAllocatedStorage" "backupRetentionPeriod" }}
{{- $value := get $params $key }}
{{- if and (kindIs "string" $value) (regexMatch "^[0-9]+$" $value) }}
{{- $_ := set $params $key (atoi $value) }}
{{- end }}
{{- end }}
{{- toYaml $params }}
{{- end }}

{{/* values path of an oracleInstance configuration parameter, in the block where it is set (mandatoryConfigurationParameters
     unless it is set only in additionalConfigurationParameters); arguments: dict with "params" (the mandatory parameters) and "key" */}}
{{- define "claims.oracle-parameter-path" -}}
crossplane-components.claims.oracleInstance.{{ if and (hasKey .params .key) (not (kindIs "invalid" (get .params .key))) }}mandatoryConfigurationParameters{{ else }}additionalConfigurationParameters{{ end }}.{{ .key }}
{{- end }}

{{/* key of the tag <commonResourcePrefix>-oracle added to the resources of the oracleInstance claim; reserved, not to be set in commonTags or resourceTags */}}
{{- define "claims.oracle-ownership-tag-key" -}}
tibco-platform-oracle-claim
{{- end }}

{{- define "claims.validate" }}

{{/* validation for commonResourcePrefix claims */}}
{{- if not .Values.commonResourcePrefix }}
{{- fail (printf "crossplane-components.claims.commonResourcePrefix is required to be passed as helm values\nPlease set commonResourcePrefix as a string of MAXIMUM 10 lowercase alphanumeric characters (starting with an alphabet) which can include 1 hyphen (-), but not end with it, e.g. dev-1\nSet a unique name for each claims chart installation") }}
{{- end }}
{{- if or (not (mustRegexMatch "^[a-z][a-z0-9]*[-]?[a-z0-9]+$" .Values.commonResourcePrefix)) (gt (len .Values.commonResourcePrefix) 10) }}
{{- fail (printf "crossplane-components.claims.commonResourcePrefix must be a string of MAXIMUM 10 lowercase alphanumeric characters (starting with an alphabet) which can include 1 hyphen (-), but not end with it, e.g. dev-1") -}}
{{- end }}

{{/* validation for efs claims */}}
{{- if eq .Values.efs.create true }}
{{- if not .Values.efs.connectionDetailsSecret }}
{{- fail (printf "crossplane-components.claims.efs.connectionDetailsSecret is required to be passed as helm values") }}
{{- end }}
{{- if not .Values.efs.mandatoryConfigurationParameters }}
{{- fail (printf "crossplane-components.claims.efs.mandatoryConfigurationParameters are required to be passed as helm values") -}}
{{- end }}
{{- if not .Values.efs.mandatoryConfigurationParameters.performanceMode }}
{{- fail (printf "crossplane-components.claims.efs.mandatoryConfigurationParameters.performanceMode is required to be passed as helm values") }}
{{- end }}
{{- if not .Values.efs.mandatoryConfigurationParameters.throughputMode }}
{{- fail (printf "crossplane-components.claims.efs.mandatoryConfigurationParameters.throughputMode is required to be passed as helm values") }}
{{- end }}
{{- if eq .Values.efs.storageClass.create true }}
{{- if not .Values.efs.storageClass.name }}
{{- fail (printf "crossplane-components.claims.efs.storageClass.name is required to be passed as helm values") }}
{{- end }}
{{- end }}
{{- if eq .Values.efs.persistentVolume.create true }}
{{- if not .Values.efs.persistentVolume.name }}
{{- fail (printf "crossplane-components.claims.efs.persistentVolume.name is required to be passed as helm values") }}
{{- end }}
{{- end }}
{{- if and (.Values.efs.persistentVolume) (.Values.efs.storageClass) }}
{{- if and (eq .Values.efs.persistentVolume.create true) (eq .Values.efs.storageClass.create true) }}
{{- fail (printf "crossplane-components.claims.efs.persistentVolume and crossplane-components.claims.efs.storageClass both cannot be created at the same time") }}
{{- end }}
{{- end }}
{{- end }}

{{/* validation for postgresInstance claims */}}
{{- if eq .Values.postgresInstance.create true }}
{{- if not .Values.postgresInstance.connectionDetailsSecret }}
{{- fail (printf "crossplane-components.claims.postgresInstance.connectionDetailsSecret is required to be passed as helm values") -}}
{{- end }}
{{- if not .Values.postgresInstance.mandatoryConfigurationParameters }}
{{- fail (printf "crossplane-components.claims.postgresInstance.mandatoryConfigurationParameters are required to be passed as helm values") -}}
{{- end }}
{{- if not .Values.postgresInstance.mandatoryConfigurationParameters.dbInstanceClass }}
{{- fail (printf "crossplane-components.claims.postgresInstance.mandatoryConfigurationParameters.dbInstanceClass is required to be passed as helm values") -}}
{{- end }}
{{- if not .Values.postgresInstance.mandatoryConfigurationParameters.dbName }}
{{- fail (printf "crossplane-components.claims.postgresInstance.mandatoryConfigurationParameters.dbName is required to be passed as helm values") -}}
{{- end }}
{{- if not .Values.postgresInstance.mandatoryConfigurationParameters.engine }}
{{- fail (printf "crossplane-components.claims.postgresInstance.mandatoryConfigurationParameters.engine is required to be passed as helm values") -}}
{{- end }}
{{- if not .Values.postgresInstance.mandatoryConfigurationParameters.engineVersion }}
{{- fail (printf "crossplane-components.claims.postgresInstance.mandatoryConfigurationParameters.engineVersion is required to be passed as helm values") -}}
{{- end }}
{{- if not .Values.postgresInstance.mandatoryConfigurationParameters.masterUsername }}
{{- fail (printf "crossplane-components.claims.postgresInstance.mandatoryConfigurationParameters.masterUsername is required to be passed as helm values") -}}
{{- end }}
{{- if empty .Values.postgresInstance.mandatoryConfigurationParameters.port }}
{{- fail (printf "crossplane-components.claims.postgresInstance.mandatoryConfigurationParameters.port is required to be passed as helm values") -}}
{{- end }}
{{- end }}

{{/* validation for oracleInstance claims */}}
{{- if .Values.oracleInstance }}
{{- if not (or (kindIs "bool" .Values.oracleInstance.create) (kindIs "invalid" .Values.oracleInstance.create)) }}
{{- fail (printf "crossplane-components.claims.oracleInstance.create must be a boolean (true or false), use --set instead of --set-string") -}}
{{- end }}
{{- if and (kindIs "bool" .Values.oracleInstance.create) .Values.oracleInstance.create }}
{{- if not .Values.oracleInstance.connectionDetailsSecret }}
{{- fail (printf "crossplane-components.claims.oracleInstance.connectionDetailsSecret is required to be passed as helm values") -}}
{{- end }}
{{- if not .Values.oracleInstance.mandatoryConfigurationParameters }}
{{- fail (printf "crossplane-components.claims.oracleInstance.mandatoryConfigurationParameters are required to be passed as helm values") -}}
{{- end }}
{{- /* commonResourcePrefix is validated above, which also keeps the AWS name of the security group
       valid (starts with a letter, lowercase letters, digits and single hyphens) */ -}}
{{- $oracleParams := .Values.oracleInstance.mandatoryConfigurationParameters }}
{{- $oracleAdditionalParams := .Values.oracleInstance.additionalConfigurationParameters | default dict }}
{{- if not (kindIs "map" $oracleAdditionalParams) }}
{{- fail (printf "crossplane-components.claims.oracleInstance.additionalConfigurationParameters must be a map of configuration parameters") -}}
{{- end }}
{{- range $key, $value := $oracleAdditionalParams }}
{{- if and (not (kindIs "invalid" $value)) (hasKey $oracleParams $key) (not (kindIs "invalid" (get $oracleParams $key))) }}
{{- fail (printf "crossplane-components.claims.oracleInstance.additionalConfigurationParameters.%s must not be passed when crossplane-components.claims.oracleInstance.mandatoryConfigurationParameters.%s is set" $key $key) -}}
{{- end }}
{{- end }}
{{- /* parameters set by the chart in the claim; they must not be passed in either block */ -}}
{{- range $key := list "prefix" "region" "vpcId" "nodeCIDR" "subnetIds" "sslIngressRule" "tags" }}
{{- if and (hasKey $oracleParams $key) (not (kindIs "invalid" (get $oracleParams $key))) }}
{{- fail (printf "crossplane-components.claims.oracleInstance.mandatoryConfigurationParameters.%s must not be passed, the parameter is set by the chart" $key) -}}
{{- end }}
{{- if and (hasKey $oracleAdditionalParams $key) (not (kindIs "invalid" (get $oracleAdditionalParams $key))) }}
{{- fail (printf "crossplane-components.claims.oracleInstance.additionalConfigurationParameters.%s must not be passed, the parameter is set by the chart" $key) -}}
{{- end }}
{{- end }}
{{- /* mandatory and additional parameters as one map, as rendered in the claim; the parameters required by the claim
       (the XRD) can be set in either block */ -}}
{{- $oracleAllParams := include "claims.oracle-parameters" . | fromYaml }}
{{- range $key := list "dbInstanceClass" "dbName" "engine" "engineVersion" "masterUsername" }}
{{- if not (get $oracleAllParams $key) }}
{{- fail (printf "crossplane-components.claims.oracleInstance.mandatoryConfigurationParameters.%s is required to be passed as helm values" $key) -}}
{{- end }}
{{- end }}
{{- if empty $oracleAllParams.port }}
{{- fail (printf "crossplane-components.claims.oracleInstance.mandatoryConfigurationParameters.port is required to be passed as helm values") -}}
{{- end }}
{{- if not (hasKey $oracleAllParams "publiclyAccessible") }}
{{- fail (printf "crossplane-components.claims.oracleInstance.mandatoryConfigurationParameters.publiclyAccessible is required to be passed as helm values") -}}
{{- end }}
{{- if not (include "claims.is-integer" $oracleAllParams.port) }}
{{- fail (printf "%s must be an integer" (include "claims.oracle-parameter-path" (dict "params" $oracleParams "key" "port"))) -}}
{{- end }}
{{- if or (lt (int64 $oracleAllParams.port) 1150) (gt (int64 $oracleAllParams.port) 65535) }}
{{- fail (printf "%s must be between 1150 and 65535" (include "claims.oracle-parameter-path" (dict "params" $oracleParams "key" "port"))) -}}
{{- end }}
{{- /* only Standard Edition 2 (multitenant) with the license included is supported */ -}}
{{- if ne (toString $oracleAllParams.engine) "oracle-se2-cdb" }}
{{- fail (printf "%s must be oracle-se2-cdb, the oracle-ee, oracle-ee-cdb and oracle-se2 engines are not supported" (include "claims.oracle-parameter-path" (dict "params" $oracleParams "key" "engine"))) -}}
{{- end }}
{{- if ne ($oracleAllParams.licenseModel | default "license-included" | toString) "license-included" }}
{{- fail (printf "%s must be license-included, bring-your-own-license is not supported" (include "claims.oracle-parameter-path" (dict "params" $oracleParams "key" "licenseModel"))) -}}
{{- end }}
{{- if or (not (regexMatch "^[A-Za-z][A-Za-z0-9]{0,7}$" (toString $oracleAllParams.dbName))) (eq (upper (toString $oracleAllParams.dbName)) "RDSCDB") }}
{{- fail (printf "%s must be a string of MAXIMUM 8 alphanumeric characters (starting with an alphabet) and must not be RDSCDB" (include "claims.oracle-parameter-path" (dict "params" $oracleParams "key" "dbName"))) -}}
{{- end }}
{{- range $key := list "applyImmediately" "deletionProtection" "enablePerformanceInsights" "multiAZ" "publiclyAccessible" "skipFinalSnapshotBeforeDeletion" "storageEncrypted" }}
{{- if and (hasKey $oracleAllParams $key) (not (kindIs "bool" (get $oracleAllParams $key))) }}
{{- fail (printf "%s must be a boolean (true or false)" (include "claims.oracle-parameter-path" (dict "params" $oracleParams "key" $key))) -}}
{{- end }}
{{- end }}
{{- range $key := list "allocatedStorage" "maxAllocatedStorage" "backupRetentionPeriod" }}
{{- if and (hasKey $oracleAllParams $key) (not (include "claims.is-integer" (get $oracleAllParams $key))) }}
{{- fail (printf "%s must be an integer" (include "claims.oracle-parameter-path" (dict "params" $oracleParams "key" $key))) -}}
{{- end }}
{{- end }}
{{- /* a null tag value would be rendered as "<nil>" */ -}}
{{- range $key, $value := .Values.commonTags }}
{{- if kindIs "invalid" $value }}
{{- fail (printf "crossplane-components.claims.commonTags.%s must have a value when the oracleInstance claim is created, set a value or remove the tag" $key) -}}
{{- end }}
{{- end }}
{{- range $key, $value := .Values.oracleInstance.resourceTags }}
{{- if kindIs "invalid" $value }}
{{- fail (printf "crossplane-components.claims.oracleInstance.resourceTags.%s must have a value, set a value or remove the tag" $key) -}}
{{- end }}
{{- end }}
{{- $oracleOwnershipTagKey := include "claims.oracle-ownership-tag-key" . }}
{{- if and (kindIs "map" .Values.commonTags) (hasKey .Values.commonTags $oracleOwnershipTagKey) }}
{{- fail (printf "crossplane-components.claims.commonTags.%s must not be passed when the oracleInstance claim is created, the tag is set by the chart" $oracleOwnershipTagKey) -}}
{{- end }}
{{- if and (kindIs "map" .Values.oracleInstance.resourceTags) (hasKey .Values.oracleInstance.resourceTags $oracleOwnershipTagKey) }}
{{- fail (printf "crossplane-components.claims.oracleInstance.resourceTags.%s must not be passed, the tag is set by the chart" $oracleOwnershipTagKey) -}}
{{- end }}
{{- if and (eq (toString $oracleAllParams.skipFinalSnapshotBeforeDeletion) "false") (not $oracleAllParams.finalDBSnapshotIdentifier) }}
{{- fail (printf "%s is required to be passed as helm values when %s is false" (include "claims.oracle-parameter-path" (dict "params" $oracleParams "key" "finalDBSnapshotIdentifier")) (include "claims.oracle-parameter-path" (dict "params" $oracleParams "key" "skipFinalSnapshotBeforeDeletion"))) -}}
{{- end }}
{{- /* RDS DB snapshot identifier: 1 to 255 letters, digits and hyphens, starts with a letter, no two consecutive hyphens, no trailing hyphen */ -}}
{{- if and (eq (toString $oracleAllParams.skipFinalSnapshotBeforeDeletion) "false") (or (not (regexMatch "^[A-Za-z](-?[A-Za-z0-9])*$" (toString $oracleAllParams.finalDBSnapshotIdentifier))) (gt (len (toString $oracleAllParams.finalDBSnapshotIdentifier)) 255)) }}
{{- fail (printf "%s must be a string of 1 to 255 letters, digits and hyphens (starting with a letter), must not contain two consecutive hyphens and must not end with a hyphen" (include "claims.oracle-parameter-path" (dict "params" $oracleParams "key" "finalDBSnapshotIdentifier"))) -}}
{{- end }}
{{- if and .Values.oracleInstance.ssl (not (or (kindIs "bool" .Values.oracleInstance.ssl.enabled) (kindIs "invalid" .Values.oracleInstance.ssl.enabled))) }}
{{- fail (printf "crossplane-components.claims.oracleInstance.ssl.enabled must be a boolean (true or false), use --set instead of --set-string") -}}
{{- end }}
{{- if and .Values.oracleInstance.ssl (kindIs "bool" .Values.oracleInstance.ssl.enabled) .Values.oracleInstance.ssl.enabled }}
{{- if empty .Values.oracleInstance.ssl.port }}
{{- fail (printf "crossplane-components.claims.oracleInstance.ssl.port is required to be passed as helm values when ssl is enabled") -}}
{{- end }}
{{- if not (include "claims.is-integer" .Values.oracleInstance.ssl.port) }}
{{- fail (printf "crossplane-components.claims.oracleInstance.ssl.port must be an integer") -}}
{{- end }}
{{- if or (lt (int64 .Values.oracleInstance.ssl.port) 1150) (gt (int64 .Values.oracleInstance.ssl.port) 65535) }}
{{- fail (printf "crossplane-components.claims.oracleInstance.ssl.port must be between 1150 and 65535") -}}
{{- end }}
{{- if eq (int .Values.oracleInstance.ssl.port) (int $oracleAllParams.port) }}
{{- fail (printf "crossplane-components.claims.oracleInstance.ssl.port must be different from %s" (include "claims.oracle-parameter-path" (dict "params" $oracleParams "key" "port"))) -}}
{{- end }}
{{- if not $oracleAllParams.optionGroupName }}
{{- fail (printf "%s is required to be passed as helm values when ssl is enabled, the SSL option lives in the pre-created option group (the AWS default option group has no SSL option)" (include "claims.oracle-parameter-path" (dict "params" $oracleParams "key" "optionGroupName"))) -}}
{{- end }}
{{- end }}
{{- end }}
{{- end }}

{{/* validation for aurora cluster and global database claims */}}
{{- if eq .Values.auroraCluster.create true }}
{{- if not .Values.auroraCluster.connectionDetailsSecret }}
{{- fail (printf "crossplane-components.claims.auroraCluster.connectionDetailsSecret is required to be passed as helm values") -}}
{{- end }}
{{- if not .Values.auroraCluster.mandatoryConfigurationParameters }}
{{- fail (printf "crossplane-components.claims.auroraCluster.mandatoryConfigurationParameters are required to be passed as helm values") -}}
{{- end }}
{{/*
{{- if not .Values.auroraCluster.mandatoryConfigurationParameters.dbParameterGroupFamily }}
{{- fail (printf "crossplane-components.claims.auroraCluster.mandatoryConfigurationParameters.dbParameterGroupFamily is required to be passed as helm values") -}}
{{- end }}
*/}}
{{- if not .Values.auroraCluster.mandatoryConfigurationParameters.dbInstanceClass }}
{{- fail (printf "crossplane-components.claims.auroraCluster.mandatoryConfigurationParameters.dbInstanceClass is required to be passed as helm values") -}}
{{- end }}
{{- if not .Values.auroraCluster.mandatoryConfigurationParameters.engine }}
{{- fail (printf "crossplane-components.claims.auroraCluster.mandatoryConfigurationParameters.engine is required to be passed as helm values") -}}
{{- end }}
{{- if not .Values.auroraCluster.mandatoryConfigurationParameters.engineVersion }}
{{- fail (printf "crossplane-components.claims.auroraCluster.mandatoryConfigurationParameters.engineVersion is required to be passed as helm values") -}}
{{- end }}
{{- if not .Values.auroraCluster.mandatoryConfigurationParameters.engineMode }}
{{- fail (printf "crossplane-components.claims.auroraCluster.mandatoryConfigurationParameters.engineMode is required to be passed as helm values") -}}
{{- end }}
{{- if empty .Values.auroraCluster.mandatoryConfigurationParameters.port }}
{{- fail (printf "crossplane-components.claims.auroraCluster.mandatoryConfigurationParameters.port is required to be passed as helm values") -}}
{{- end }}
{{- if .Values.auroraCluster.globalDatabase }}
{{- if and (.Values.auroraCluster.globalDatabase.primaryCluster.create) (.Values.auroraCluster.globalDatabase.secondaryCluster.create) -}}
{{- fail (printf "only one of crossplane-components.claims.auroraCluster.globalDatabase.primaryCluster or crossplane-components.claims.auroraCluster.globalDatabase.secondaryCluster is required to be passed as helm values") -}}
{{- end }}
{{- if (not (.Values.auroraCluster.globalDatabase.secondaryCluster.create)) }}
{{- if not .Values.auroraCluster.mandatoryConfigurationParameters.databaseName }}
{{- fail (printf "crossplane-components.claims.auroraCluster.mandatoryConfigurationParameters.databaseName is required to be passed as helm values for primary cluster") -}}
{{- end }}
{{- if not .Values.auroraCluster.mandatoryConfigurationParameters.masterUsername }}
{{- fail (printf "crossplane-components.claims.auroraCluster.mandatoryConfigurationParameters.masterUsername is required to be passed as helm values for primary cluster") -}}
{{- end }}
{{- end }}
{{- if and .Values.auroraCluster.globalDatabase.primaryCluster }}
{{- if and (.Values.auroraCluster.globalDatabase.primaryCluster.create) (not (.Values.auroraCluster.globalDatabase.secondaryCluster.create)) }}
{{- if empty .Values.auroraCluster.globalDatabase.primaryCluster.deletionProtection }}
{{- fail (printf "crossplane-components.claims.auroraCluster.globalDatabase.primaryCluster.deletionProtection is required to be passed as helm values") -}}
{{- end }}
{{- end }}
{{- end }}
{{- if .Values.auroraCluster.globalDatabase.secondaryCluster }}
{{- if and (.Values.auroraCluster.globalDatabase.secondaryCluster.create) (not (.Values.auroraCluster.globalDatabase.primaryCluster.create)) }}
{{- if not .Values.auroraCluster.globalDatabase.secondaryCluster.globalClusterIdentifier }}
{{- fail (printf "crossplane-components.claims.auroraCluster.globalDatabase.secondaryCluster.globalClusterIdentifier is required to be passed as helm values") -}}
{{- end }}
{{- if .Values.auroraCluster.mandatoryConfigurationParameters.databaseName }}
{{- fail (printf "crossplane-components.claims.auroraCluster.mandatoryConfigurationParameters.databaseName is not required to be passed as helm values for secondary cluster") -}}
{{- end }}
{{- if .Values.auroraCluster.mandatoryConfigurationParameters.masterUsername }}
{{- fail (printf "crossplane-components.claims.auroraCluster.mandatoryConfigurationParameters.masterUsername is not required to be passed as helm values for secondary cluster") -}}
{{- end }}
{{- end }}
{{- end }}
{{- end }}
{{- end }}

{{/* validation for redis claims */}}
{{- if eq .Values.redis.create true }}
{{- if not .Values.redis.connectionDetailsSecret }}
{{- fail (printf "crossplane-components.claims.redis.connectionDetailsSecret is required to be passed as helm values") }}
{{- end }}
{{- if not .Values.redis.mandatoryConfigurationParameters }}
{{- fail (printf "crossplane-components.claims.redis.mandatoryConfigurationParameters are required to be passed as helm values") -}}
{{- end }}
{{- if not .Values.redis.mandatoryConfigurationParameters.cacheNodeType }}
{{- fail (printf "crossplane-components.claims.redis.mandatoryConfigurationParameters.cacheNodeType is required to be passed as helm values") -}}
{{- end }}
{{- if not .Values.redis.mandatoryConfigurationParameters.cacheParameterGroupName }}
{{- fail (printf "crossplane-components.claims.redis.mandatoryConfigurationParameters.cacheParameterGroupName is required to be passed as helm values") -}}
{{- end }}
{{- if not .Values.redis.mandatoryConfigurationParameters.engineVersion }}
{{- fail (printf "crossplane-components.claims.redis.mandatoryConfigurationParameters.engineVersion is required to be passed as helm values") -}}
{{- end }}
{{- if empty .Values.redis.mandatoryConfigurationParameters.port }}
{{- fail (printf "crossplane-components.claims.redis.mandatoryConfigurationParameters.port is required to be passed as helm values") -}}
{{- end }}
{{- end }}

{{/* validation for ses claims */}}
{{- if eq .Values.ses.create true }}
{{- if not .Values.ses.connectionDetailsSecret }}
{{- fail (printf "crossplane-components.claims.ses.connectionDetailsSecret is required to be passed as helm values") }}
{{- end }}
{{- if not .Values.ses.mandatoryConfigurationParameters }}
{{- fail (printf "crossplane-components.claims.ses.mandatoryConfigurationParameters are required to be passed as helm values") -}}
{{- end }}
{{- if not .Values.ses.mandatoryConfigurationParameters.emailIdentity }}
{{- fail (printf "crossplane-components.claims.ses.mandatoryConfigurationParameters.emailIdentity is required to be passed as helm values") -}}
{{- end }}
{{- end }}

{{/* validation for iam claims */}}
{{- if eq .Values.iam.create true }}
{{- if not .Values.iam.connectionDetailsSecret }}
{{- fail (printf "crossplane-components.claims.iam.connectionDetailsSecret is required to be passed as helm values") }}
{{- end }}
{{- if not .Values.iam.mandatoryConfigurationParameters }}
{{- fail (printf "crossplane-components.claims.iam.mandatoryConfigurationParameters are required to be passed as helm values") -}}
{{- end }}
{{- if not .Values.iam.mandatoryConfigurationParameters.serviceAccount }}
{{- fail (printf "crossplane-components.claims.iam.mandatoryConfigurationParameters.serviceAccount are required to be passed as helm values") -}}
{{- end }}
{{- if eq .Values.iam.mandatoryConfigurationParameters.serviceAccount.create true}}
{{- if not .Values.iam.mandatoryConfigurationParameters.serviceAccount.name }}
{{- fail (printf "crossplane-components.claims.iam.mandatoryConfigurationParameters.serviceAccount.name is required to be passed as helm values") -}}
{{- end }}
{{- if not .Values.iam.mandatoryConfigurationParameters.serviceAccount.namespace }}
{{- fail (printf "crossplane-components.claims.iam.mandatoryConfigurationParameters.serviceAccount.namespace is required to be passed as helm values") -}}
{{- end }}
{{- end }}
{{- end }}
{{- end }}