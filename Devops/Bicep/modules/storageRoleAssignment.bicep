// A role assignment scoped to the storage account.
//
// This lives in its own module because a roleAssignment's name and scope must be
// resolvable before the deployment starts, and the web app's principal id is only
// known after the app is created. Crossing a module boundary turns the principal id
// into a parameter, which ARM does treat as known up front (Bicep error BCP120
// otherwise).

@description('Name of the existing storage account the role is granted on.')
param storageAccountName string

@description('Object id of the principal receiving the role, e.g. a web app\'s system-assigned managed identity.')
param principalId string

@description('Guid of the built-in or custom role definition to assign.')
param roleDefinitionId string

@description('Type of the principal. ServicePrincipal avoids a replication race against a freshly created managed identity.')
@allowed([
  'Device'
  'ForeignGroup'
  'Group'
  'ServicePrincipal'
  'User'
])
param principalType string = 'ServicePrincipal'

resource storageAccount 'Microsoft.Storage/storageAccounts@2023-05-01' existing = {
  name: storageAccountName
}

resource roleAssignment 'Microsoft.Authorization/roleAssignments@2022-04-01' = {
  scope: storageAccount
  // guid() of scope + principal + role keeps the name deterministic, so redeploying
  // updates the same assignment instead of failing on a duplicate.
  name: guid(storageAccount.id, principalId, roleDefinitionId)
  properties: {
    roleDefinitionId: subscriptionResourceId('Microsoft.Authorization/roleDefinitions', roleDefinitionId)
    principalId: principalId
    principalType: principalType
  }
}

@description('Resource id of the role assignment.')
output roleAssignmentId string = roleAssignment.id

@description('Name (guid) of the role assignment.')
output roleAssignmentName string = roleAssignment.name
