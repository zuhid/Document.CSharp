using './main.bicep'

// Production. The deliberate differences from dev/test are redundancy, retention and
// blob versioning: with no database, the blob is the only copy of both the document
// and its metadata.

param environmentName = 'prod'
param namePrefix = 'zuhid'

// Zone-redundant: survives a single datacenter loss inside the region. Requires a
// region with availability zones -- fall back to Standard_LRS, or Standard_GZRS for
// cross-region durability, if the target region has none.
param storageSkuName = 'Standard_ZRS'
param blobSoftDeleteDays = 30
param containerSoftDeleteDays = 30
// PUT /{project}/{id} overwrites a blob in place, so versioning is the only way back
// from a bad replace.
param enableBlobVersioning = true

// Set the real project list before the first prod deployment: the API rejects any
// project that is not in this allowlist, so an empty list serves nothing.
// Example: param projects = ['Finance', 'Legal']
param projects = []

param allowedExtensions = []
param corsOrigins = []

// P0v3 is the entry Premium v3 tier: dedicated compute, autoscale, deployment slots.
param appServicePlanSkuName = 'P0v3'
param appServicePlanCapacity = 1
param alwaysOn = true

// Still 'connectionString' because that is all Program.cs reads. The managed identity
// and its Storage Blob Data Contributor assignment are provisioned either way, so
// this flips to 'managedIdentity' the moment the code change lands.
param storageAuthMode = 'connectionString'

// Left enabled on purpose: several Azure Pipelines deploy tasks fetch a publish
// profile, which stops working when SCM basic auth is off. Set false once the release
// pipeline deploys exclusively through an Entra service connection.
param allowScmBasicAuth = true

param enableMonitoring = true
param logRetentionInDays = 90
param logDailyQuotaGb = -1

param tags = {
  costCenter: 'engineering'
  dataClassification: 'confidential'
}
