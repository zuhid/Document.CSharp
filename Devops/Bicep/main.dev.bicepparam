using './main.bicep'

// Cheapest shape that still exercises the real resources. Location is intentionally
// not set: it follows the resource group, so the same file works in any region.

param environmentName = 'dev'
param namePrefix = 'zuhid'

// Storage: blob data is the system of record, but a dev account holds throwaway data.
param storageSkuName = 'Standard_LRS'
param blobSoftDeleteDays = 7
param containerSoftDeleteDays = 7
param enableBlobVersioning = false

// One blob container is created per project name, lowercased, matching the API's
// project.ToLowerInvariant() container lookup. Empty leaves container creation to the
// API (ContainerController and the upload path both call CreateIfNotExists).
// Example: param projects = ['Finance', 'Legal']
param projects = []

// Inert until api-agent uncomments the DocumentSetting and CORS registrations in
// Program.cs. Empty AllowedExtensions means every file type is accepted.
param allowedExtensions = []
param corsOrigins = []

// B1 is the cheapest tier that supports Always On and a real custom-domain story.
param appServicePlanSkuName = 'B1'
param appServicePlanCapacity = 1
param alwaysOn = true

// Only mode Program.cs supports today; see Devops/Bicep/README.md.
param storageAuthMode = 'connectionString'

param enableMonitoring = true
param logRetentionInDays = 30
// Caps a dev log storm at roughly a coffee's worth of ingestion per day.
param logDailyQuotaGb = 1

param tags = {
  costCenter: 'engineering'
}
