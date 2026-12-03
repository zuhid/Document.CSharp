# Document

A small ASP.NET Core Web API for storing and serving documents out of Azure Blob Storage.

Documents are addressed by GUID and grouped into per-project containers with optional folder paths of any depth. **There is no database** — a blob's name carries everything needed to describe it (`{guid}_{original file name}`, under an optional folder prefix), so the object store is the only piece of state.

| | |
| --- | --- |
| Target framework | .NET 10 (`net10.0`) |
| Assembly / namespace | `Zuhid.Document` |
| Storage | Azure Blob Storage, via [Azurite](https://learn.microsoft.com/azure/storage/common/storage-use-azurite) locally |
| Tests | xUnit, end-to-end over HTTP |

## Architecture

```mermaid
flowchart LR
    subgraph clients["Clients"]
        direction TB
        rest["VS Code REST Client<br/>Container.http · Demo.http"]
        other["curl · web app"]
    end

    subgraph app["Zuhid.Document — Kestrel on :5104"]
        direction TB
        program["Program.Main<br/>AddControllers → MapControllers"]
        container["ContainerController<br/>GET · POST · DELETE /container"]
        demo["DemoController<br/>GET /demo — scratch"]
        document["DocumentController<br/>upload · view · download · replace · delete<br/><i>commented out</i>"]
        setting["DocumentSetting<br/>AllowedExtensions · Projects<br/><i>not registered</i>"]
    end

    config["appsettings.json<br/>Storage:ConnectionString"]
    client["BlobServiceClient<br/>singleton"]

    subgraph store["Blob storage — one container per project"]
        direction TB
        azurite["Azurite<br/>:10000-10002<br/><b>local + CI</b>"]
        azure["Azure Storage account<br/><i>deployment</i>"]
    end

    rest --> program
    other --> program
    program --> container
    program --> demo
    program -.-> document
    config --> client
    setting -.-> document
    container --> client
    demo --> client
    document -.-> client
    client --> azurite
    client -.-> azure

    classDef planned stroke-dasharray: 6 4, color:#888
    class document,setting,azure planned
```

Blob names carry all the metadata, which is why no database is needed:

```
                      optional folder prefix, any depth
                     ┌───────────────┴───────────────┐
  invoices/2026/q4/9f1c8e42-…-a7b3_statement-final.pdf
  └───────┬───────┘ └──────────┬─────────┘ └────┬────┘
    blob container        document id      original file name
   (= project name)         (GUID)          (sanitized)
```

A listing is a prefix scan; a lookup by id is a scan for the `{guid}_` segment. Folder paths are normalized to lowercase and validated, and a folder's first segment may never be a GUID — otherwise it would be shadowed by the view-by-id route.

## Requirements

- [.NET 10 SDK](https://dotnet.microsoft.com/download)
- Docker, for Azurite
- `openssl`, only if you need to generate RSA keys

## Quick start

Azurite is a hard prerequisite: the default connection string is `UseDevelopmentStorage=true`, and both the app and the entire test suite talk to real blob storage rather than mocks. Start it first.

```sh
# 1. restore the local tooling (reportgenerator)
dotnet tool restore

# 2. start Azurite — uncomment docker_install_azurite in the execute block
#    at the bottom of scripts.sh, then:
./scripts.sh

# 3. run the API
dotnet run --project Document
```

The API listens on <http://localhost:5104> with `ASPNETCORE_ENVIRONMENT=Development`.

Verify it is up:

```sh
curl http://localhost:5104/container
```

## API

Base URL `http://localhost:5104`. Request and response bodies are JSON.

| Method | Route | Body | Returns |
| --- | --- | --- | --- |
| `GET` | `/container` | — | `string[]` — names of all blob containers |
| `POST` | `/container` | `{ "name": "my-container" }` | `bool` — `true` if created, `false` if it already existed |
| `DELETE` | `/container` | `{ "name": "my-container" }` | `bool` — `true` if deleted, `false` if it did not exist |
| `GET` | `/demo` | — | `string[]` — scratch endpoint, duplicates `GET /container` |

Container names must satisfy [Azure's naming rules](https://learn.microsoft.com/rest/api/storageservices/naming-and-referencing-containers--blobs--and-metadata): lowercase letters, digits and hyphens, 3–63 characters.

Every endpoint has a matching `.http` file next to its controller, runnable from VS Code with the [REST Client](https://marketplace.visualstudio.com/items?itemName=humao.rest-client) extension (recommended in `.vscode/extensions.json`):

- `Document/Container/Container.http`
- `Document/Controllers/Demo.http`

## Project structure

```
Document.slnx                       solution (new-style XML format)
├── Document/                       the API
│   ├── Program.cs                  host + DI wiring
│   ├── DocumentSetting.cs          settings record
│   ├── Container/                  ContainerController + Container.http
│   ├── Controllers/                DemoController, DocumentController (not yet enabled)
│   ├── Models/                     request/response records
│   ├── Keys/                       generated RSA keys (gitignored)
│   └── appsettings*.json
├── Document.Tests/                 xUnit suite, mirrors the API's folders
├── Devops/
│   ├── azure-pipeline.yml          Azure Pipelines CI
│   ├── deploy.sh                   infrastructure deployment task runner
│   └── Bicep/                      infrastructure-as-code (storage, App Service, App Insights)
├── scripts.sh                      local task runner
└── .editorconfig                   style and analyzer rules
```

Controllers live in **feature folders beside their `.http` file** rather than all together under `Controllers/`, and namespaces follow the folder layout. The test project mirrors the same structure.

## Configuration

`Document/appsettings.json`:

| Key | Default | Purpose |
| --- | --- | --- |
| `Storage:ConnectionString` | `UseDevelopmentStorage=true` | Blob Storage connection; point at a real account for deployment |
| `Name` | `Document` | service name |
| `AllowedHosts` | `*` | host filtering |
| `Logging:LogLevel:*` | `Information` / `Warning` | log levels |

Document upload will add `AllowedExtensions`, `Projects` and `CorsOrigin` (see [Status](#status)).

In Azure these arrive as App Service app settings, where the hierarchy separator is `__` rather than `:` (`Storage__ConnectionString`) because `:` is not legal in a Linux environment variable name — see [Devops/Bicep/README.md](Devops/Bicep/README.md).

## Testing

```sh
dotnet test Document.Tests                                                        # all tests
dotnet test Document.Tests --filter FullyQualifiedName~ContainerControllerTests    # one class
dotnet test Document.Tests --filter FullyQualifiedName~Add_CreatesContainer        # one test
```

The tests are integration tests, not unit tests, and that is deliberate: `WebApplicationFactory<Program>` boots the API in-process and drives it over HTTP exactly as a client would, while a **separate** `BlobServiceClient` talks to Azurite directly to arrange state and assert the result. A test therefore verifies through a different path than the one it exercises.

```mermaid
flowchart LR
    test["ContainerControllerTests"]
    factory["WebApplicationFactory&lt;Program&gt;<br/>boots the API in-process"]
    api["ContainerController"]
    sut["BlobServiceClient<br/>the app's singleton"]
    direct["BlobServiceClient<br/>the test's own"]
    azurite[("Azurite")]

    test -->|"act: HttpClient over HTTP"| factory
    factory --> api
    api --> sut
    sut --> azurite
    test -->|"arrange + assert"| direct
    direct --> azurite

    classDef exercise fill:#e8f0fe,stroke:#4285f4
    classDef verify fill:#e6f4ea,stroke:#34a853
    class factory,api,sut exercise
    class direct verify
```

Each test creates uniquely named containers (`it-{guid}`) and deletes them on teardown, so runs stay isolated and repeatable. **Azurite must be running** or every test fails.

For a coverage report:

```sh
# run_test "Document.Tests" is enabled by default at the bottom of scripts.sh
./scripts.sh
```

That wipes `TestResults`, runs the suite with coverage, builds an HTML report with `reportgenerator`, and opens it in Firefox. Coverage is scoped to `[Zuhid.Document]*` by `Document.Tests/coverlet.runsettings`.

## scripts.sh

A library of shell functions with an `execute` block at the bottom where the calls are commented out — uncomment the one you want and run the file.

| Function | What it does |
| --- | --- |
| `docker_install_azurite` | Azurite in Docker on ports 10000–10002 |
| `docker_install_nginx` | nginx reverse proxy in front of the API |
| `solution_initilize` | `dotnet tool restore` |
| `generate_rsa_keys Document` | writes `Document/Keys/{private,public}.key` |
| `update_dotnet_packages` | upgrades every outdated NuGet package and tool |
| `verify_code_analysis "Document.slnx"` | formatting + static code analysis, the same two checks CI runs |
| `run_test "Document.Tests"` | tests + coverage + HTML report |

`docker_install_nginx` expects `nginx/default.conf` and `nginx/proxy_headers.inc`, which are not yet in the repo.

Infrastructure deployment is **not** in this file. It lives in `Devops/deploy.sh`, which follows the same shape but leaves every call in its `execute` block commented out, so running it cannot deploy anything by accident. See [Infrastructure](#infrastructure).

## Continuous integration

`Devops/azure-pipeline.yml` runs on pull requests to `main`; push triggers are intentionally disabled, so it is a PR-validation pipeline rather than a release one. It can run on either the self-hosted `Default` pool or a Microsoft-hosted `ubuntu-latest` agent — the hosted path installs the .NET SDK, Node.js and Azurite per run. The job is capped at 20 minutes and checks out with `clean: true`, so a previous run's `bin/`, `obj/` and `TestResults/` cannot leak into it.

Packages are restored **once**, behind a NuGet cache keyed on every `.csproj`; every step after that runs `--no-restore`, and the test step runs `--no-build` against the `Release` output the analyzer step produced. In order, the job:

| Step | Gate |
| --- | --- |
| Verify formatting | `dotnet format --verify-no-changes --severity error` — fails |
| Verify static code analysis | `dotnet build -c Release -warnaserror`, which makes every `.editorconfig` severity binding — fails |
| Check vulnerable packages | `dotnet list package --vulnerable --include-transitive` — **fails** |
| Start Azurite | waits up to 30s for port 10000, dumps the Azurite log if the run fails |
| Run integration tests | the whole suite with coverage, `--blame-hang-timeout 5m` |
| Verify code coverage | line coverage below **70%** — fails |

Two notes on the coverage gate. It is enforced by `reportgenerator` rather than by a `Threshold` in `coverlet.runsettings`, because that option belongs to `coverlet.msbuild`/`coverlet.console` and the `XPlat Code Coverage` collector used here ignores unknown keys silently — a threshold set there would enforce nothing. And `minimumCoverageThresholds` is a reportgenerator *setting*, so it is passed bare rather than dash-prefixed; with a dash the tool reports an unknown parameter and still exits 0. `run_test` in `scripts.sh` applies the same 70% bar locally.

## Infrastructure

`Devops/Bicep/` provisions what the API needs in Azure: a StorageV2 account with blob soft delete (the only data store), Linux App Service hosting with a system-assigned managed identity granted `Storage Blob Data Contributor`, and optional Log Analytics + Application Insights. Parameters are per environment — `main.dev.bicepparam`, `main.test.bicepparam`, `main.prod.bicepparam` — and names are derived from a prefix plus `uniqueString(resourceGroup().id)`.

`Devops/deploy.sh` is the task runner for it — same shape as `scripts.sh`, except **every** call in its `execute` block ships commented out, because this one talks to Azure. It resolves paths from its own location, so it works from any directory.

```sh
az bicep install              # once; Bicep is not bundled with the az CLI
az login
# uncomment build_bicep dev (compile only) or deploy_bicep dev in the execute block
./Devops/deploy.sh
```

| Function | What it does |
| --- | --- |
| `build_bicep dev` | compiles the template and one environment's parameter file; no Azure login needed |
| `deploy_bicep dev` | creates the resource group, previews with what-if, prompts, then deploys |

Nothing has been deployed. [Devops/Bicep/README.md](Devops/Bicep/README.md) covers the resource list, the naming scheme, every app setting and the decisions behind them.

## Status

`ContainerController` is working. The document storage itself — upload, download, inline view, replace, delete, folder listing — is written but **currently commented out** in `Document/Controllers/DocumentController.cs`, along with the `DocumentSetting` and CORS registrations in `Program.cs`. Its comments document the design: container-per-project with an allowlist, GUID-prefixed blob names, catch-all route precedence, and folder-path normalization rules. Enabling it also needs a `DocumentModel` record, which does not exist yet.

`DemoController` is a scratch endpoint and will be removed.

## Development

Code style is enforced by `.editorconfig`: Allman braces, file-scoped namespaces, primary constructors, `var` throughout, 4-space indent for C# and 2 elsewhere, LF line endings, 200-character lines.

Those severities are not advisory. Both csproj files set `EnforceCodeStyleInBuild` and `AnalysisLevel=latest-recommended`, so a style or analyzer violation fails `dotnet build`, and CI fails the same way in its `Verify static code analysis` step. Check your work before pushing:

```sh
# uncomment verify_code_analysis "Document.slnx" in the execute block
./scripts.sh
```

## License

[MIT](LICENSE) © 2026 zuhid
