# Infrastructure (Bicep)

Infrastructure-as-code for the `Zuhid.Document` API. Authoring only — nothing here has
been deployed to Azure.

## Layout

```
Devops/
├── deploy.sh                       task runner: build_bicep / deploy_bicep
└── Bicep/
    ├── main.bicep                  resource group scoped entry point
    ├── main.dev.bicepparam         dev parameters
    ├── main.test.bicepparam        test parameters
    ├── main.prod.bicepparam        prod parameters
    └── modules/
        ├── storage.bicep           storage account, blob service, containers
        ├── app.bicep               App Service plan, web app, managed identity, app settings
        ├── monitoring.bicep        Log Analytics + Application Insights (optional)
        └── storageRoleAssignment.bicep
                                    Storage Blob Data Contributor on the storage account
```

## What gets provisioned

| Resource | Module | Notes |
| --- | --- | --- |
| Storage account (`StorageV2`) | `storage.bicep` | HTTPS only, TLS 1.2 minimum, `allowBlobPublicAccess: false`, Entra ID as the portal default |
| Blob service | `storage.bicep` | Blob + container soft delete always on; optional versioning |
| Blob containers | `storage.bicep` | One per entry in `projects`, lowercased. None by default — see below |
| App Service plan (Linux) | `app.bicep` | `reserved: true`; B1 in dev/test, P0v3 in prod |
| Web app | `app.bicep` | `httpsOnly`, TLS 1.2, FTP basic auth off, system-assigned managed identity |
| Role assignment | `storageRoleAssignment.bicep` | `Storage Blob Data Contributor` for the app's identity, scoped to the storage account |
| Log Analytics workspace | `monitoring.bicep` | Optional (`enableMonitoring`) |
| Application Insights | `monitoring.bicep` | Workspace-based, codeless attach app settings |
| Diagnostic settings | `storage.bicep`, `app.bicep` | Blob data-plane logs and App Service HTTP/console/platform logs, only when monitoring is on |

There is **no Key Vault**. `Document/Keys/private.key` and `public.key` exist in the
working tree and are produced by `generate_rsa_keys` in `scripts.sh`, but no C# file
reads them — there is no JWT, signing or encryption code in the project. Adding a Key
Vault now would provision a secret store with nothing to store. Revisit if and when
the keys get wired up.

### Blob containers

The API has no fixed container names. `ContainerController` creates and deletes
whatever container the caller names, and the (currently commented-out)
`DocumentController` maps a project to a container with
`service.GetBlobContainerClient(project.ToLowerInvariant())`, allowing only projects
listed in the `Projects` setting.

So containers are driven by the `projects` parameter: each entry is pre-created
lowercased, which matches the lookup the app performs. Leave `projects` empty and
container creation stays entirely with the API — both `ContainerController.Add` and
the upload path call `CreateIfNotExists`. Pre-creating is still worth it in prod,
because a container created by the template inherits the deployment's settings and
shows up in the what-if diff.

## Prerequisites

```sh
az --version                 # Azure CLI
az bicep install             # Bicep is a separate download, not bundled with az
az login
az account set --subscription "<subscription>"
```

Deploying needs rights to create resources **and** role assignments in the target
resource group (Owner, or Contributor + User Access Administrator) — the
`Storage Blob Data Contributor` grant fails under plain Contributor.

## Compile and deploy

Both wrapped as functions in `Devops/deploy.sh`. That script keeps **every** call in
its `execute` block commented out — it deploys to Azure, so running it by accident
must do nothing. Uncomment the one you want, then run `./Devops/deploy.sh`. It
resolves `Bicep/` from its own location, so it works from any working directory:

```sh
build_bicep dev              # compiles template + parameter file, no Azure login needed
deploy_bicep dev             # resource group + what-if preview + confirmation prompt
deploy_bicep prod rg-zuhid-document-prod eastus
```

The equivalent by hand, from the repository root:

```sh
# compile only
az bicep build --file Devops/Bicep/main.bicep --stdout > /dev/null
az bicep build-params --file Devops/Bicep/main.dev.bicepparam --stdout > /dev/null

# preview
az group create --name rg-zuhid-document-dev --location eastus
az deployment group what-if \
  --resource-group rg-zuhid-document-dev \
  --parameters Devops/Bicep/main.dev.bicepparam

# apply
az deployment group create \
  --name document-dev-$(date -u +%Y%m%d-%H%M%S) \
  --resource-group rg-zuhid-document-dev \
  --parameters Devops/Bicep/main.dev.bicepparam \
  --query properties.outputs
```

A `.bicepparam` file names its own template in its `using` line, so do **not** also
pass `--template-file`; the CLI rejects the combination.

Then publish the application code into the provisioned app:

```sh
dotnet publish Document -c Release -o /tmp/document-publish
(cd /tmp/document-publish && zip -r ../document.zip .)
az webapp deploy --resource-group rg-zuhid-document-dev \
  --name "$(az deployment group show -g rg-zuhid-document-dev -n <deployment> \
    --query properties.outputs.webAppName.value -o tsv)" \
  --src-path /tmp/document.zip --type zip
```

## Naming

Names are derived, not passed in, so the same parameter file is reusable across
resource groups:

| Resource | Pattern | Example (`namePrefix: zuhid`, `dev`) |
| --- | --- | --- |
| Storage account | `st{prefix≤5}{env}{uniqueString(rg)}` truncated to 24 | `stzuhiddev5fj3k2h8d9sl2` |
| Web app | `app-{prefix}-document-{env}-{uniqueString(rg)}` | `app-zuhid-document-dev-5fj3k2h8d9sl2` |
| App Service plan | `asp-{prefix}-document-{env}` | `asp-zuhid-document-dev` |
| Log Analytics | `log-{prefix}-document-{env}` | `log-zuhid-document-dev` |
| App Insights | `appi-{prefix}-document-{env}` | `appi-zuhid-document-dev` |

`uniqueString(resourceGroup().id)` is stable for the life of the resource group:
redeploying hits the same resources, while two resource groups never collide on the
globally unique storage account and `*.azurewebsites.net` names. Override
`storageAccountName` or `webAppName` to opt out of derivation entirely.

## App settings

App Service app settings become environment variables, and `:` is not legal in a
Linux environment variable name. ASP.NET Core's substitute for the hierarchy
separator is `__`, so `Configuration["Storage:ConnectionString"]` is fed by
`Storage__ConnectionString`.

| App setting | Config key | Read today? |
| --- | --- | --- |
| `Storage__BlobServiceUri` | `Storage:BlobServiceUri` | **Yes, and it wins** — `Program.cs` uses it with `DefaultAzureCredential` whenever it is non-empty |
| `Storage__ConnectionString` | `Storage:ConnectionString` | **Fallback only** — used when `Storage:BlobServiceUri` is empty, which is how local dev and the tests reach Azurite |
| `AllowedExtensions` | `AllowedExtensions` | No — the `DocumentSetting` registration is commented out |
| `Projects` | `Projects` | No — same |
| `CorsOrigin` | `CorsOrigin` | No — the CORS registration is commented out |
| `ASPNETCORE_ENVIRONMENT` | — | Yes. `dev` → `Development`, `test` → `Staging`, `prod` → `Production` |
| `APPLICATIONINSIGHTS_CONNECTION_STRING` and two `*ApplicationInsights*` settings | — | Only present when `enableMonitoring` is true |

`AllowedExtensions`, `Projects` and `CorsOrigin` are deployed with the values from
`allowedExtensions`, `projects` and `corsOrigins`, joined with `;` because the app
splits them itself. They are inert until those registrations are uncommented, and
wiring them now means enabling the feature is a code change only.

## Connection string vs managed identity

`Program.cs` supports both paths and picks by configuration: if
`Storage:BlobServiceUri` is set it builds the client with `DefaultAzureCredential`,
otherwise it falls back to `Storage:ConnectionString`, and it throws at startup if
neither is present. Local development and the Azurite-backed test suite stay on the
connection string, which is the only thing Azurite accepts — it has no Entra
identity to authenticate against.

The template always creates a system-assigned managed identity on the web app, always
grants it `Storage Blob Data Contributor` on the storage account, and always sets
`Storage__BlobServiceUri`. **A deployed app therefore authenticates with its managed
identity regardless of `storageAuthMode`**, because the app prefers that key.

That leaves `storageAuthMode` controlling less than its name suggests:

- `connectionString` (default, all three environments) — additionally emits
  `Storage__ConnectionString` from the account keys and keeps
  `allowSharedKeyAccess: true`. The app ignores it while `Storage__BlobServiceUri` is
  set, so it acts as a safety net: clear that one setting on the app and it falls back
  to shared key with no redeployment.
- `managedIdentity` — omits the connection string setting and sets
  `allowSharedKeyAccess: false`, so shared keys stop working account-wide. Now a
  supported configuration rather than one that breaks startup.

Worth tidying up, with nobody blocked in the meantime: either stop emitting
`Storage__BlobServiceUri` in `connectionString` mode so the parameter really does
select the credential, or retire the parameter and go identity-only in Azure. Until
then read `storageAuthMode` as "also keep shared-key access available", not as "use
shared key".

## Decisions and assumptions

- **App Service on Linux** for hosting: one always-on, controller-based HTTP API, no
  database, no background work, no scale-to-zero requirement. It gives managed TLS, a
  managed identity, codeless Application Insights and a first-class
  `AzureWebApp@1` pipeline task with no container plumbing. The alternative is
  **Azure Container Apps**, which becomes the better choice once the service is
  containerized, wants scale-to-zero, or grows siblings needing internal ingress.
  Azure Functions is the wrong model: the controllers stream multi-megabyte uploads
  and downloads.
- **`linuxFxVersion: 'DOTNETCORE|10.0'`** assumes the target region offers the .NET 10
  runtime. Check with `az webapp list-runtimes --os linux` before the first
  deployment; if it is missing, either publish self-contained or move to a container
  image, both of which change `linuxFxVersion`.
- **Public network access** on both the storage account and the web app. The app
  calls blob storage over the internet from App Service's shared outbound address
  pool, which cannot be allow-listed, so `networkAcls.defaultAction` is `Allow`.
  Locking this down means VNet integration plus a private endpoint for blob — a
  deliberate follow-up, not an oversight.
- **Soft delete is non-optional** (minimum 1 day, 7 in dev/test, 30 in prod). With no
  database, a deleted blob takes its metadata with it.
- **CORS is left unset on the web app.** App Service's CORS layer answers preflight
  requests itself and would shadow the ASP.NET Core policy built from `CorsOrigin`.
- **No health check path.** The API has no health endpoint; `/Container` would work
  but hits storage on every probe. `healthCheckPath` is parameterized and empty by
  default.
- **No deployment stage in `Devops/azure-pipeline.yml`.** That pipeline runs on pull
  requests to `main` only, with push triggers deliberately disabled, so it is not a
  release pipeline. Deployment is manual via `Devops/deploy.sh` for now.
- **Not included:** Key Vault (see above), custom domain and certificate, deployment
  slots, autoscale rules, budget/alert rules, private endpoints.
