// Hosting for the Zuhid.Document API.
//
// Why App Service on Linux: the API is a single always-on, controller-based HTTP
// service with no database, no background work, no queue consumer and no need to
// scale to zero. App Service gives it managed TLS on *.azurewebsites.net, a
// system-assigned managed identity, codeless Application Insights attach and a
// first-class Azure Pipelines deploy task (AzureWebApp@1) with zero container
// plumbing. Linux because nothing in the app is Windows-specific and the Linux
// plan is cheaper per core.
//
// The alternative is Azure Container Apps (worth it once the service is
// containerized, needs scale-to-zero, or grows sibling services needing internal
// ingress) -- noted in Devops/Bicep/README.md. Azure Functions is the wrong model:
// the controllers stream multi-megabyte file uploads and downloads.

@description('Name of the App Service plan.')
param appServicePlanName string

@description('Globally unique web app name; becomes <name>.azurewebsites.net, so DNS-label rules apply (letters, digits, hyphens).')
@minLength(2)
@maxLength(60)
param webAppName string

@description('Azure region for the plan and the web app.')
param location string

@description('Tags applied to every resource in this module.')
param tags object

@description('App Service plan SKU. B1 for dev/test, P0v3/P1v3 for prod. The tier is inferred from the name by ARM.')
param appServicePlanSkuName string = 'B1'

@description('Number of plan instances.')
@minValue(1)
@maxValue(30)
param appServicePlanCapacity int = 1

@description('.NET runtime stack for the Linux worker. Must be a stack the target region offers: check with "az webapp list-runtimes --os linux".')
param linuxFxVersion string = 'DOTNETCORE|10.0'

@description('Keep the worker warm. Not supported on Free/Shared plans, so leave false there.')
param alwaysOn bool = true

@description('Value of ASPNETCORE_ENVIRONMENT, which selects appsettings.{Environment}.json.')
param aspNetCoreEnvironment string = 'Production'

@description('Path App Service pings for health, e.g. /Container. Empty disables health check: the API has no dedicated health endpoint today.')
param healthCheckPath string = ''

@description('Name of the storage account the API reads and writes. Referenced as existing so the connection string is built here instead of being passed around as a module output.')
param storageAccountName string

@description('How the API authenticates to Blob Storage. "connectionString" is the only mode the current code supports; "managedIdentity" omits the connection string app setting.')
@allowed([
  'connectionString'
  'managedIdentity'
])
param storageAuthMode string = 'connectionString'

@description('Semicolon-delimited upload allowlist for the AllowedExtensions setting, e.g. ".pdf;.png". Empty means every file type is accepted.')
param allowedExtensions string = ''

@description('Semicolon-delimited project allowlist for the Projects setting. Each project maps to one blob container.')
param projects string = ''

@description('Semicolon-delimited CORS origins for the CorsOrigin setting, e.g. "https://app.example.com".')
param corsOrigin string = ''

@description('Application Insights connection string. Empty leaves the telemetry app settings off entirely.')
param applicationInsightsConnectionString string = ''

@description('Resource id of a Log Analytics workspace to send App Service diagnostics to. Empty disables diagnostics.')
param logAnalyticsWorkspaceId string = ''

@description('Allow basic-auth publishing over SCM (/Kudu). Needed by publish-profile deploys; turn off once deployment uses an Entra service connection only.')
param allowScmBasicAuth bool = true

resource storageAccount 'Microsoft.Storage/storageAccounts@2023-05-01' existing = {
  name: storageAccountName
}

// App Service app settings surface as environment variables, and ':' is not a legal
// character in a Linux environment variable name. ASP.NET Core's documented
// substitute for the hierarchy separator is '__', so Program.cs's
// Configuration["Storage:ConnectionString"] is fed by Storage__ConnectionString.
// AllowedExtensions / Projects / CorsOrigin are top-level keys and need no separator.
var storageAccountKey = storageAccount.listKeys().keys[0].value
var sharedKeyConnectionString = 'DefaultEndpointsProtocol=https;AccountName=${storageAccountName};AccountKey=${storageAccountKey};EndpointSuffix=${environment().suffixes.storage}'

// Built as an explicit array rather than a dictionary + items(): the app settings
// list is a resource-property loop, and Bicep requires loop sources to be resolvable
// before the deployment starts, which listKeys() and primaryEndpoints are not.
var storageSettings = storageAuthMode == 'connectionString'
  ? [
      {
        name: 'Storage__ConnectionString'
        value: sharedKeyConnectionString
      }
    ]
  : []

var telemetrySettings = empty(applicationInsightsConnectionString)
  ? []
  : [
      {
        name: 'APPLICATIONINSIGHTS_CONNECTION_STRING'
        value: applicationInsightsConnectionString
      }
      {
        // Codeless attach for .NET on Linux: '~3' is the agent extension line, and
        // 'recommended' collects requests/dependencies without a code change.
        name: 'ApplicationInsightsAgent_EXTENSION_VERSION'
        value: '~3'
      }
      {
        name: 'XDT_MicrosoftApplicationInsights_Mode'
        value: 'recommended'
      }
    ]

var baseSettings = [
  {
    name: 'ASPNETCORE_ENVIRONMENT'
    value: aspNetCoreEnvironment
  }

  // The next three are read by the DocumentSetting and CORS registrations in
  // Program.cs, which are currently commented out: they are inert until api-agent
  // enables them, and are wired here so enabling them needs no infrastructure change.
  {
    name: 'AllowedExtensions'
    value: allowedExtensions
  }
  {
    name: 'Projects'
    value: projects
  }
  {
    name: 'CorsOrigin'
    value: corsOrigin
  }

  // Identity-based path. Nothing reads this yet -- Program.cs constructs
  // BlobServiceClient from a connection string only -- so it is set in both modes
  // to make the eventual
  //   new BlobServiceClient(new Uri(cfg["Storage:BlobServiceUri"]), new DefaultAzureCredential())
  // a one-line code change rather than a redeployment.
  {
    name: 'Storage__BlobServiceUri'
    value: storageAccount.properties.primaryEndpoints.blob
  }
]

var appSettings = concat(baseSettings, storageSettings, telemetrySettings)

resource appServicePlan 'Microsoft.Web/serverfarms@2023-12-01' = {
  name: appServicePlanName
  location: location
  tags: tags
  kind: 'linux'
  sku: {
    name: appServicePlanSkuName
    capacity: appServicePlanCapacity
  }
  properties: {
    // reserved: true is what actually makes the plan Linux; kind alone is cosmetic.
    reserved: true
  }
}

resource webApp 'Microsoft.Web/sites@2023-12-01' = {
  name: webAppName
  location: location
  tags: tags
  kind: 'app,linux'
  identity: {
    // System-assigned: the identity's lifetime matches the app, and the
    // Storage Blob Data Contributor assignment in main.bicep targets its principal id.
    type: 'SystemAssigned'
  }
  properties: {
    serverFarmId: appServicePlan.id
    httpsOnly: true
    clientAffinityEnabled: false
    publicNetworkAccess: 'Enabled'
    siteConfig: {
      linuxFxVersion: linuxFxVersion
      alwaysOn: alwaysOn
      ftpsState: 'Disabled'
      http20Enabled: true
      minTlsVersion: '1.2'
      scmMinTlsVersion: '1.2'
      remoteDebuggingEnabled: false
      webSocketsEnabled: false
      healthCheckPath: empty(healthCheckPath) ? null : healthCheckPath
      // CORS is left empty on purpose. App Service's CORS layer answers preflight
      // requests itself and would shadow the ASP.NET Core policy built from the
      // CorsOrigin setting, giving two places to configure the same thing.
      cors: null
      appSettings: appSettings
    }
  }
}

// FTP is never used to deploy this app; leaving basic auth on it is pure attack surface.
resource ftpBasicAuth 'Microsoft.Web/sites/basicPublishingCredentialsPolicies@2023-12-01' = {
  parent: webApp
  name: 'ftp'
  properties: {
    allow: false
  }
}

resource scmBasicAuth 'Microsoft.Web/sites/basicPublishingCredentialsPolicies@2023-12-01' = {
  parent: webApp
  name: 'scm'
  properties: {
    allow: allowScmBasicAuth
  }
}

resource webAppDiagnostics 'Microsoft.Insights/diagnosticSettings@2021-05-01-preview' = if (!empty(logAnalyticsWorkspaceId)) {
  scope: webApp
  name: 'send-to-log-analytics'
  properties: {
    workspaceId: logAnalyticsWorkspaceId
    logs: [
      {
        category: 'AppServiceHTTPLogs'
        enabled: true
      }
      {
        // stdout/stderr from Kestrel, which is where an unhandled startup failure
        // (for example a bad Storage__ConnectionString) actually shows up.
        category: 'AppServiceConsoleLogs'
        enabled: true
      }
      {
        category: 'AppServiceAppLogs'
        enabled: true
      }
      {
        category: 'AppServicePlatformLogs'
        enabled: true
      }
      {
        category: 'AppServiceAuditLogs'
        enabled: true
      }
    ]
    metrics: [
      {
        category: 'AllMetrics'
        enabled: true
      }
    ]
  }
}

@description('Name of the web app.')
output webAppName string = webApp.name

@description('Resource id of the web app.')
output webAppId string = webApp.id

@description('Default hostname of the web app, without a scheme.')
output webAppHostName string = webApp.properties.defaultHostName

@description('Base URL of the API.')
output webAppUrl string = 'https://${webApp.properties.defaultHostName}'

@description('Principal id of the system-assigned managed identity; role assignments target this.')
output principalId string = webApp.identity.principalId

@description('Name of the App Service plan.')
output appServicePlanName string = appServicePlan.name
