// The API's only data store. There is no database: blob names carry all metadata
// ("{folder}/{guid}_{fileName}"), so blob data is the system of record and the
// retention settings below are the only thing standing between a bad DELETE and
// permanent data loss.

@description('Globally unique storage account name: 3-24 chars, lowercase letters and digits only.')
@minLength(3)
@maxLength(24)
param storageAccountName string

@description('Azure region for the storage account.')
param location string

@description('Tags applied to every resource in this module.')
param tags object

@description('Storage account SKU. Standard_LRS for dev/test; a zone- or geo-redundant SKU for prod.')
@allowed([
  'Standard_LRS'
  'Standard_ZRS'
  'Standard_GRS'
  'Standard_GZRS'
  'Standard_RAGRS'
])
param skuName string = 'Standard_LRS'

@description('Allow access with the account keys. Required while the app authenticates with Storage:ConnectionString; set false only once it uses managed identity.')
param allowSharedKeyAccess bool = true

@description('Blob containers to pre-create: one per project, lowercased, matching the API\'s project.ToLowerInvariant() lookup. Empty means the API creates containers on demand.')
param blobContainerNames string[] = []

@description('Days a deleted blob can be restored. Soft delete is always on: without a database, a deleted blob is unrecoverable metadata as well as content.')
@minValue(1)
@maxValue(365)
param blobSoftDeleteDays int = 7

@description('Days a deleted container can be restored.')
@minValue(1)
@maxValue(365)
param containerSoftDeleteDays int = 7

@description('Keep previous versions of overwritten blobs. PUT /{project}/{id} replaces a blob in place, so versioning is what makes an accidental overwrite recoverable.')
param enableBlobVersioning bool = false

@description('Resource id of a Log Analytics workspace to send blob diagnostics to. Empty disables diagnostics.')
param logAnalyticsWorkspaceId string = ''

resource storageAccount 'Microsoft.Storage/storageAccounts@2023-05-01' = {
  name: storageAccountName
  location: location
  tags: tags
  sku: {
    name: skuName
  }
  kind: 'StorageV2'
  properties: {
    accessTier: 'Hot'
    // No container may be public: documents are served through the API, never by direct blob URL.
    allowBlobPublicAccess: false
    allowSharedKeyAccess: allowSharedKeyAccess
    allowCrossTenantReplication: false
    // Makes Entra ID the default in the portal/Storage Explorer, so humans browsing
    // the account behave like the app will once it moves off the connection string.
    defaultToOAuthAuthentication: true
    minimumTlsVersion: 'TLS1_2'
    supportsHttpsTrafficOnly: true
    publicNetworkAccess: 'Enabled'
    networkAcls: {
      bypass: 'AzureServices'
      // Allow: an App Service without VNet integration (see main.bicep) calls blob
      // storage from a shared outbound address pool that cannot be allow-listed.
      // Tightening this to Deny requires private endpoints + VNet integration first.
      defaultAction: 'Allow'
    }
    encryption: {
      keySource: 'Microsoft.Storage'
      requireInfrastructureEncryption: false
      services: {
        blob: {
          enabled: true
          keyType: 'Account'
        }
      }
    }
  }
}

resource blobService 'Microsoft.Storage/storageAccounts/blobServices@2023-05-01' = {
  parent: storageAccount
  name: 'default'
  properties: {
    isVersioningEnabled: enableBlobVersioning
    deleteRetentionPolicy: {
      enabled: true
      days: blobSoftDeleteDays
    }
    containerDeleteRetentionPolicy: {
      enabled: true
      days: containerSoftDeleteDays
    }
    // CORS is handled in the app (Program.cs, CorsOrigin setting), not at the blob
    // service: browsers never talk to blob storage directly in this design.
    cors: {
      corsRules: []
    }
  }
}

resource blobContainers 'Microsoft.Storage/storageAccounts/blobServices/containers@2023-05-01' = [
  for containerName in blobContainerNames: {
    parent: blobService
    name: toLower(containerName)
    properties: {
      publicAccess: 'None'
    }
  }
]

resource blobDiagnostics 'Microsoft.Insights/diagnosticSettings@2021-05-01-preview' = if (!empty(logAnalyticsWorkspaceId)) {
  // Scoped to the blob service, not the account: data-plane logs (who read/wrote/deleted
  // which blob) only exist at this scope, and they are the closest thing to an audit
  // trail a database-less design has.
  scope: blobService
  name: 'send-to-log-analytics'
  properties: {
    workspaceId: logAnalyticsWorkspaceId
    logs: [
      {
        category: 'StorageRead'
        enabled: true
      }
      {
        category: 'StorageWrite'
        enabled: true
      }
      {
        category: 'StorageDelete'
        enabled: true
      }
    ]
    metrics: [
      {
        category: 'Transaction'
        enabled: true
      }
    ]
  }
}

@description('Name of the storage account.')
output storageAccountName string = storageAccount.name

@description('Resource id of the storage account; the role assignment is scoped to it.')
output storageAccountId string = storageAccount.id

@description('Primary blob endpoint, e.g. https://<account>.blob.core.windows.net/.')
output primaryBlobEndpoint string = storageAccount.properties.primaryEndpoints.blob

@description('Containers pre-created by this deployment.')
output blobContainerNames array = [for (containerName, i) in blobContainerNames: blobContainers[i].name]
