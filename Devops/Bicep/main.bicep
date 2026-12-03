metadata description = 'Azure resources for the Zuhid.Document API: a blob storage account (its only data store), Linux App Service hosting with a managed identity, and optional Application Insights.'

targetScope = 'resourceGroup'

// ----------------------------------------------------------------------------------
// Parameters
// ----------------------------------------------------------------------------------

@description('Deployment environment. Drives resource names, SKUs and ASPNETCORE_ENVIRONMENT.')
@allowed([
  'dev'
  'test'
  'prod'
])
param environmentName string

@description('Azure region for every resource. Defaults to the resource group\'s region.')
param location string = resourceGroup().location

@description('Short name prefix used in every resource name. Lowercase letters and digits only: it flows into the storage account name, which allows nothing else.')
@minLength(2)
@maxLength(12)
param namePrefix string = 'zuhid'

@description('Tags merged onto every resource, in addition to the environment/workload tags this template sets.')
param tags object = {}

@description('Override for the storage account name. Empty derives a deterministic globally unique name.')
@maxLength(24)
param storageAccountName string = ''

@description('Override for the web app name. Empty derives a deterministic globally unique name.')
@maxLength(60)
param webAppName string = ''

@description('Storage account SKU. Standard_LRS for dev/test; zone- or geo-redundant for prod, since blob data is the system of record.')
@allowed([
  'Standard_LRS'
  'Standard_ZRS'
  'Standard_GRS'
  'Standard_GZRS'
  'Standard_RAGRS'
])
param storageSkuName string = 'Standard_LRS'

@description('Days a deleted blob stays restorable.')
@minValue(1)
@maxValue(365)
param blobSoftDeleteDays int = 7

@description('Days a deleted container stays restorable.')
@minValue(1)
@maxValue(365)
param containerSoftDeleteDays int = 7

@description('Keep previous versions of overwritten blobs. Recommended for prod: PUT /{project}/{id} replaces a blob in place.')
param enableBlobVersioning bool = false

@description('Project names from the API\'s Projects setting. Each becomes one lowercased blob container, pre-created by this deployment. Empty leaves container creation to the API.')
param projects string[] = []

@description('Upload allowlist for the API\'s AllowedExtensions setting, e.g. [\'.pdf\', \'.png\']. Empty means every file type is accepted.')
param allowedExtensions string[] = []

@description('Allowed browser origins for the API\'s CorsOrigin setting, e.g. [\'https://app.example.com\'].')
param corsOrigins string[] = []

@description('App Service plan SKU. B1 for dev/test, P0v3 or larger for prod.')
param appServicePlanSkuName string = 'B1'

@description('Number of App Service plan instances.')
@minValue(1)
@maxValue(30)
param appServicePlanCapacity int = 1

@description('.NET runtime stack for the Linux worker. Verify availability with "az webapp list-runtimes --os linux" before changing a region.')
param linuxFxVersion string = 'DOTNETCORE|10.0'

@description('Keep the worker warm. Must be false on Free/Shared plans, which do not support it.')
param alwaysOn bool = true

@description('Path App Service pings for health. Empty by default because the API has no dedicated health endpoint yet.')
param healthCheckPath string = ''

@description('How the API authenticates to Blob Storage. "connectionString" is all the code supports today; "managedIdentity" drops that app setting and needs a code change first.')
@allowed([
  'connectionString'
  'managedIdentity'
])
param storageAuthMode string = 'connectionString'

@description('Allow basic-auth publishing over SCM (/Kudu). Required for publish-profile deploys.')
param allowScmBasicAuth bool = true

@description('Deploy Log Analytics + Application Insights. false skips the monitoring module entirely and leaves the telemetry app settings and all diagnostic settings off.')
param enableMonitoring bool = true

@description('Days of Log Analytics retention. 30 is the included floor.')
@minValue(30)
@maxValue(730)
param logRetentionInDays int = 30

@description('Log Analytics daily ingestion cap in GB. -1 is uncapped.')
param logDailyQuotaGb int = -1

// ----------------------------------------------------------------------------------
// Names and derived values
// ----------------------------------------------------------------------------------

var workload = 'document'
var resourceSuffix = '${namePrefix}-${workload}-${environmentName}'

// uniqueString(resourceGroup().id) is stable for the life of the resource group, so
// repeat deployments hit the same resources while two resource groups never collide
// on the globally unique storage account and *.azurewebsites.net names.
var uniqueSuffix = uniqueString(resourceGroup().id)

// Storage account names allow only lowercase letters and digits, 3-24 chars. Budget:
// 'st' (2) + prefix (<=5) + environment (<=4) + uniqueString (13) = 24.
var storagePrefix = take(replace(replace(toLower(namePrefix), '-', ''), '_', ''), 5)
var derivedStorageAccountName = take('st${storagePrefix}${environmentName}${uniqueSuffix}', 24)

var derivedWebAppName = 'app-${resourceSuffix}-${uniqueSuffix}'

// Resolved here rather than read back from the storage module's output: the role
// assignment below needs the account name before the deployment starts.
var effectiveStorageAccountName = empty(storageAccountName) ? derivedStorageAccountName : storageAccountName

// The app reads these as ';'-delimited strings and splits them itself, so arrays are
// joined here rather than exposed as pre-joined string parameters.
var allowedExtensionsSetting = join(allowedExtensions, ';')
var projectsSetting = join(projects, ';')
var corsOriginSetting = join(corsOrigins, ';')

// dev maps to Development so the developer exception page is available; test maps to
// Staging so it loads appsettings.Production-like config without claiming to be prod.
var aspNetCoreEnvironments = {
  dev: 'Development'
  test: 'Staging'
  prod: 'Production'
}

var defaultTags = {
  workload: 'zuhid-${workload}'
  environment: environmentName
  managedBy: 'bicep'
}

var allTags = union(defaultTags, tags)

// Storage Blob Data Contributor: read/write/delete blobs and containers, which is the
// whole data plane this API uses. Built-in role ids are the same in every tenant.
var storageBlobDataContributorRoleId = 'ba92f5b4-2d11-453d-a403-e96b0029c9fe'

// ----------------------------------------------------------------------------------
// Modules
// ----------------------------------------------------------------------------------

module monitoring 'modules/monitoring.bicep' = if (enableMonitoring) {
  name: 'monitoring-${environmentName}'
  params: {
    logAnalyticsWorkspaceName: 'log-${resourceSuffix}'
    applicationInsightsName: 'appi-${resourceSuffix}'
    location: location
    tags: allTags
    retentionInDays: logRetentionInDays
    dailyQuotaGb: logDailyQuotaGb
  }
}

// Referencing outputs of a conditional module through a ternary is safe: ARM's if()
// evaluates only the branch it returns, so these are not resolved when the module is
// skipped.
var logAnalyticsWorkspaceId = enableMonitoring ? monitoring!.outputs.logAnalyticsWorkspaceId : ''
var applicationInsightsConnectionString = enableMonitoring
  ? monitoring!.outputs.applicationInsightsConnectionString
  : ''

module storage 'modules/storage.bicep' = {
  name: 'storage-${environmentName}'
  params: {
    storageAccountName: effectiveStorageAccountName
    location: location
    tags: allTags
    skuName: storageSkuName
    // Shared keys are exactly what Storage:ConnectionString authenticates with, so
    // they stay enabled in that mode and are switched off in managedIdentity mode.
    // listKeys() still succeeds when they are off; the keys it returns just stop
    // being accepted, which is the point.
    allowSharedKeyAccess: storageAuthMode == 'connectionString'
    blobContainerNames: projects
    blobSoftDeleteDays: blobSoftDeleteDays
    containerSoftDeleteDays: containerSoftDeleteDays
    enableBlobVersioning: enableBlobVersioning
    logAnalyticsWorkspaceId: logAnalyticsWorkspaceId
  }
}

module app 'modules/app.bicep' = {
  name: 'app-${environmentName}'
  params: {
    appServicePlanName: 'asp-${resourceSuffix}'
    webAppName: empty(webAppName) ? derivedWebAppName : webAppName
    location: location
    tags: allTags
    appServicePlanSkuName: appServicePlanSkuName
    appServicePlanCapacity: appServicePlanCapacity
    linuxFxVersion: linuxFxVersion
    alwaysOn: alwaysOn
    aspNetCoreEnvironment: aspNetCoreEnvironments[environmentName]
    healthCheckPath: healthCheckPath
    storageAccountName: storage.outputs.storageAccountName
    storageAuthMode: storageAuthMode
    allowedExtensions: allowedExtensionsSetting
    projects: projectsSetting
    corsOrigin: corsOriginSetting
    applicationInsightsConnectionString: applicationInsightsConnectionString
    logAnalyticsWorkspaceId: logAnalyticsWorkspaceId
    allowScmBasicAuth: allowScmBasicAuth
  }
}

// ----------------------------------------------------------------------------------
// Role assignment
// ----------------------------------------------------------------------------------

// Granted in both auth modes: harmless while the app still uses a connection string,
// and it means flipping storageAuthMode to 'managedIdentity' needs no extra
// deployment. Scoped to the storage account rather than the resource group -- the app
// has no business touching any other account that lands in this group.
module storageBlobDataContributor 'modules/storageRoleAssignment.bicep' = {
  name: 'storage-blob-contributor-${environmentName}'
  params: {
    storageAccountName: effectiveStorageAccountName
    principalId: app.outputs.principalId
    roleDefinitionId: storageBlobDataContributorRoleId
    principalType: 'ServicePrincipal'
  }
  // No dependsOn needed: app.outputs.principalId already chains this module behind
  // the app module, which itself waits on the storage module.
}

// ----------------------------------------------------------------------------------
// Outputs
// ----------------------------------------------------------------------------------

@description('Name of the storage account backing the API.')
output storageAccountName string = storage.outputs.storageAccountName

@description('Resource id of the storage account.')
output storageAccountId string = storage.outputs.storageAccountId

@description('Primary blob endpoint; also the value of the Storage__BlobServiceUri app setting.')
output blobEndpoint string = storage.outputs.primaryBlobEndpoint

@description('Blob containers pre-created from the projects parameter.')
output blobContainerNames array = storage.outputs.blobContainerNames

@description('Name of the web app, for the Azure Pipelines deploy task.')
output webAppName string = app.outputs.webAppName

@description('Default hostname of the API, without a scheme.')
output webAppHostName string = app.outputs.webAppHostName

@description('Base URL of the API.')
output webAppUrl string = app.outputs.webAppUrl

@description('Principal id of the web app\'s system-assigned managed identity.')
output webAppPrincipalId string = app.outputs.principalId

@description('Name of the App Service plan.')
output appServicePlanName string = app.outputs.appServicePlanName

@description('Name of the Application Insights component, or empty when monitoring is disabled.')
output applicationInsightsName string = enableMonitoring ? monitoring!.outputs.applicationInsightsName : ''

@description('Name of the Log Analytics workspace, or empty when monitoring is disabled.')
output logAnalyticsWorkspaceName string = enableMonitoring ? monitoring!.outputs.logAnalyticsWorkspaceName : ''

@description('Which authentication path the app settings are wired for.')
output storageAuthMode string = storageAuthMode
