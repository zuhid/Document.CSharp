using './main.bicep'

// Same shape as dev, separate resource group, retention long enough to investigate a
// failed test run from the day before.

param environmentName = 'test'
param namePrefix = 'zuhid'

param storageSkuName = 'Standard_LRS'
param blobSoftDeleteDays = 7
param containerSoftDeleteDays = 7
param enableBlobVersioning = false

// Example: param projects = ['Finance', 'Legal']
param projects = []

param allowedExtensions = []
param corsOrigins = []

param appServicePlanSkuName = 'B1'
param appServicePlanCapacity = 1
param alwaysOn = true

param storageAuthMode = 'connectionString'

param enableMonitoring = true
param logRetentionInDays = 30
param logDailyQuotaGb = 5

param tags = {
  costCenter: 'engineering'
}
