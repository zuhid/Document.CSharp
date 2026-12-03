# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

Detailed, area-specific guidance lives in the agent definitions under `.claude/agents/` — read the one covering the area you are touching instead of duplicating its knowledge here.

## What this is

`Zuhid.Document` is an ASP.NET Core (net10.0) controller-based Web API that stores documents in Azure Blob Storage. **There is no database** — blob naming carries all metadata, which is a deliberate design decision.

`Document.slnx` (new-style XML solution) holds two projects:

| Project | Purpose | Agent |
| --- | --- | --- |
| `Document/` | the API; assembly + root namespace `Zuhid.Document` | `api-agent` |
| `Document.Tests/` | xUnit suite, end-to-end over HTTP | `test-agent` |
| `Devops/`, `scripts.sh`, root config | pipeline, build, local infra | `devops-agent` |

## Azurite is a hard prerequisite

`Storage:ConnectionString` is `UseDevelopmentStorage=true` in `Document/appsettings.json`, and the tests hit real blob storage rather than mocks. **The app and the entire test suite fail without Azurite running.** Start it first:

```sh
# uncomment docker_install_azurite in the execute block at the bottom of scripts.sh, then:
./scripts.sh          # Azurite on ports 10000-10002
```

CI starts its own Azurite; see the `devops-agent`.

## Commands

```sh
dotnet tool restore                      # once: installs reportgenerator (dotnet-tools.json)
dotnet build Document.slnx
dotnet run --project Document            # http://localhost:5104, ASPNETCORE_ENVIRONMENT=Development
dotnet test Document.Tests               # needs Azurite
```

`./scripts.sh` is the task runner: functions are defined at the top and **called from a commented-out `execute` block at the bottom** — uncomment the one you want, then run the file. Keep that shape. Only `run_test "Document.Tests"` is enabled by default.

## Repo-wide rules

**Do not commit, push, or create pull requests.** The user handles all git operations themselves.

`.editorconfig` is the style authority, ~460 lines, most rules at `error` severity: Allman braces, file-scoped namespaces, primary constructors, `var` everywhere, collection expressions, explicit accessibility modifiers, 4-space indent for `.cs` and 2 everywhere else, LF endings (also forced by `.gitattributes`), 200-char lines. Read it before inventing style. Its severities are **binding**: both csproj files set `EnforceCodeStyleInBuild` and `AnalysisLevel=latest-recommended`, so a violation fails `dotnet build`. CI enforces it in the `Verify static code analysis` step of `Devops/azure-pipeline.yml` (`dotnet build $(solution) -warnaserror`, which also promotes the rules `.editorconfig` keeps at `warning`); `verify_code_analysis` in `scripts.sh` runs the same check locally.

Controllers live in **feature folders beside their `.http` file** (`Document/Container/ContainerController.cs` + `Container.http`), mirrored by the test folder (`Document.Tests/Container/`). `dotnet_style_namespace_match_folder` is an error, so a new folder means a new namespace. The `.http` files are live, driven by the REST Client extension — update them in the same change as the endpoint.

`Document/Controllers/DocumentController.cs` is the main feature and is **entirely commented out**, along with the `DocumentSetting` and CORS registrations in `Program.cs`. Its comments encode the storage and routing design. Read the `api-agent` before touching document storage.

## Agents

Three specialized agents own the areas above. Delegate to them rather than re-deriving their context:

- **`devops-agent`** — `Devops/azure-pipeline.yml`, `scripts.sh`, `dotnet-tools.json`, `.editorconfig`, `.vscode/`, coverage config, Azurite/Docker setup.
- **`api-agent`** — controllers, models, `Program.cs` wiring, appsettings, the blob layer, `.http` files.
- **`test-agent`** — the xUnit suite, `WebApplicationFactory` host setup, Azurite fixtures and test isolation, `coverlet.runsettings`.

Each one carries the conventions, constraints and verification steps for its area, and states what it does *not* own so work gets routed rather than done in the wrong place.
