<!-- 
 Copyright (c) 2023-2026. Cloud Software Group, Inc.
 This file is subject to the license terms contained
 in the license file that is distributed with this file. 
-->

[dp-configure-namespace](charts/dp-configure-namespace) is used to create the following objects in dataplane namespace
* ClusterRoles
* ClusterRoleBinding
* ServiceAccount
* RoleBinding
* NetworkPolicies

# Use-case 1

Customer has created new primary namespace and applied the Tibco platform dataPlane label.
Customer now wants to create new service-account, cluster-role, cluster-role-binding, role-binding & (optional) network policies.

## Release Namespace and Primary Namespace
.Release.Namespace is same as .Values.global.tibco.primaryNamespaceName.
So, service-account is created in this namespace, which will be referred in the subsequent application namespace(s) configuration.

## Sample values
global:
  tibco:
    dataPlaneId: "abcd" # Mandatory
    primaryNamespaceName: "dp-namespace" # Mandatory
    serviceAccount: "sa" # Mandatory

createServiceAccount: true # Default true

createNetworkPolicy: false # Default false, set to true to enable network policies
nodeCidrIpBlock: "" # If createNetworkPolicy above is true, node CIDR IP block is required
podCidrIpBlock: "" # If createNetworkPolicy above is true & pod CIDR IP block is different from nodeCidrIpBlock, then podCidrIpBlock is required. Otherwise, it will be set equal to nodeCidrIpBlock

# Use-case 2

Customer has created new application namespace and applied the Tibco platform dataPlane labels.
The cluster-roles, cluster-role-binidng are present and service-account in primary namespace is to be used.
To enable application deployment Customer needs to create role-binding and network policies in the new namespace.

## Release Namespace and Primary Namespace
.Release.Namespace is NOT same as .Values.global.tibco.primaryNamespaceName.
So, only role-binding and (optional) network policies are created in this namespace.
Service Account is used from the primaryNamespaceName.

## Sample values
global:
  tibco:
    dataPlaneId: "abcd" # Mandatory
    primaryNamespaceName: "dp-namespace" # Mandatory
    serviceAccount: "sa" # Mandatory

createNetworkPolicy: false # Default false, set to true to enable network policies
nodeCidrIpBlock: "" # If createNetworkPolicy above is true, node CIDR IP block is required
podCidrIpBlock: "" # If createNetworkPolicy above is true & pod CIDR IP block is different from nodeCidrIpBlock, then podCidrIpBlock is required. Otherwise, it will be set equal to nodeCidrIpBlock

# The AI gateway Role (`rbac.aiGateway`)

With `rbac.aiGateway` on (the default), every Data Plane namespace gets a Role `<dpId>-ai-gateway` (`<dpId>` is
`global.tibco.dataPlaneId`), bound to the Data Plane's service account. It holds every right the AI gateway chart
(`tp-ai-gateway`) needs to be installed, upgraded and removed the way the MCP Hub deploys it (with the gateway's
service account provided, not created: `serviceAccount.create: false`), on its own: no other capability's Role,
`rbac.ems` among them, is needed. Helm's release records come from the `<dpId>-infra` Role, as for every capability, and
so does everything the chart's session key hook needs (a Job that Helm waits for: create, delete, get, list and watch on
`jobs`, and the hook pod's create on `secrets`): the infra Role is rendered on every Data Plane whatever the flags, and
this Role grants nothing on `jobs`.

Only `rbac.aiGateway: false` (or the string `"false"`) removes the Role. An absent key reads as on, so an upgrade
from an earlier version with `helm upgrade --reuse-values`, whose replayed values have no `rbac.aiGateway`, gets the
Role too.

| API group / resource | Verbs |
|---|---|
| apps / deployments | get, create, patch, delete |
| core / services, configmaps | get, create, patch, delete |
| core / persistentvolumeclaims | get, create, patch, delete (the gateway's state claim; an uninstall deletes it once the gateway chart no longer keeps it) |
| networking.k8s.io / ingresses | get, create, patch, delete |
| core / serviceaccounts | get (the chart's check of the account its pod runs as) |

There is no NetworkPolicy right: an AI gateway release that turns `networkPolicy.enabled` on is refused by the API
server (403 on networkpolicies).

**Known limit.** On a Data Plane whose dp-configure-namespace predates the `<dpId>-ai-gateway` Role, the AI gateway
relies on other capabilities' Roles: with `rbac.ems`, `rbac.bwce`, `rbac.bw5ce`, `rbac.flogo`, `rbac.bcce`,
`rbac.springboot` and `rbac.mcpGateway` all false, deploying an AI gateway is refused by the API server (403 on
persistentvolumeclaims).
Upgrade dp-configure-namespace to `<version>` or later. With `rbac.ems` and `rbac.bcce` false, upgrading an existing AI
gateway release in place (not a Hub action today) needs patch on persistentvolumeclaims, and with the relay on also on
ingresses, which only the EMS and BCCE Roles grant before `<version>`.
