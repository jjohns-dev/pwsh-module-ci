# Consumer guide

How a PowerShell module repo calls the reusable workflows in this repo, and how its build runs. Covers `v2`, which runs every consumer's build from the shared harness in [`Build/`](../Build). A repo still pinned to a `v1.x.y` tag runs its own vendored `Build/` and is migrated by the steps under [Migrating from `v1`](#migrating-from-v1); the moving `@v1` tag no longer exists.

## Calling the workflows

A consumer repo keeps its own trigger conditions and permissions, and calls the shared job:

```yaml
# .github/workflows/ci.yml
name: ci
on:
  pull_request:
    branches: ["*"]
  push:
    branches: [main]
concurrency:
  group: ci-${{ github.ref }}
  cancel-in-progress: true
jobs:
  validate:
    uses: jjohns-dev/pwsh-module-ci/.github/workflows/ci.yml@v2
    permissions:
      contents: read
      checks: write
```

```yaml
# .github/workflows/release.yml
name: release
on:
  push:
    tags: ["v[0-9].[0-9]+.[0-9]+"]
  pull_request:
    branches: ["*"]
jobs:
  release:
    uses: jjohns-dev/pwsh-module-ci/.github/workflows/release.yml@v2
    with:
      dry-run: ${{ github.event_name == 'pull_request' }}
    permissions:
      contents: write
```

```yaml
# .github/workflows/pssa-sarif.yml
name: pssa-sarif
on:
  pull_request:
    branches: ["*"]
  push:
    branches: [main]
jobs:
  analyze:
    uses: jjohns-dev/pwsh-module-ci/.github/workflows/pssa-sarif.yml@v2
    permissions:
      contents: read
      security-events: write
```

The release caller's `pull_request` trigger runs the whole release path on every PR (build, test, verify, upload the artifact) and skips only publishing, so a PR proves the release works before a tag is pushed. If the job carries an `if:` that admits only tags, widen it to `startsWith(github.ref, 'refs/tags/v') || github.event_name == 'pull_request'`, or the PR run is skipped.

On a tag, `release.yml` fails right after staging unless the tag equals `v` plus the staged manifest's `ModuleVersion`, plus `-<Prerelease>` when `PrivateData.PSData.Prerelease` is set: `v1.2.3` for `1.2.3`, `v1.2.3-beta1` for `1.2.3` with `Prerelease = 'beta1'`. The release takes the tag's name and the zip takes the manifest's version, so without the check a mismatch publishes a release whose asset is a different version, and an immutable release locks it in. To recover, fix the manifest and tag the fixed commit with the next version. On a pull request the check is skipped with a notice, since there is no tag to compare. Needs `v2.6.0` or later.

Each workflow checks this repo out at its own commit and moves it to the runner's temporary folder, outside your checkout, before running it against your checkout. So the harness version always matches the workflow version you pinned, and your tests, analysis and package never see the harness's files. `v2.0.0` left it in `.harness/` inside your checkout, where a test that walks the repo found it on Windows ([#77](https://github.com/jjohns-dev/pwsh-module-ci/issues/77)).

### Inputs

| Input | Workflow | Default | Effect |
| ----- | -------- | ------- | ------ |
| `os-matrix` | `ci.yml` | `'["ubuntu-latest", "windows-latest", "macos-latest"]'` | Runners, and optionally per-leg settings; see [Runner matrix](#runner-matrix) |
| `min-tests` | `ci.yml` | `0` (off) | Floor on executed tests; see [Minimum test count](#minimum-test-count) |
| `artifact-name` | `release.yml` | `'Artifacts'` | Display name of the uploaded build artifact |
| `dry-run` | `release.yml` | `false` | Skip only the publishing step |
| `upload-sarif` | `pssa-sarif.yml` | `true` | Upload the findings to the Security tab; `false` reports them in the run instead, see [Private repos without Code Security](#private-repos-without-code-security) |
| `environment` | `publish-gallery.yml` | `''` (none) | Deployment environment for the publish job, for example one with required reviewers; see [Publishing to the PowerShell Gallery](#publishing-to-the-powershell-gallery) |

`artifact-name` must be valid on every event that runs it. `github.ref_name` is `<n>/merge` on a pull request, and artifact names cannot contain `/`, so a repo-specific name needs a PR fallback:

```yaml
    with:
      artifact-name: ${{ github.event_name == 'pull_request' && 'MyModule-dry-run' || format('MyModule-{0}', github.ref_name) }}
```

`pssa-sarif.yml` takes one input, `upload-sarif`. `v1`'s `psscriptanalyzer-settings-path` is gone: the scan uses the harness's settings plus your [`harness.psd1`](#buildharnesspsd1) exclusions, the same settings as the build's `Analyze` task. The scopes differ: `Analyze` checks only the staged module, while the scan covers the whole repo, tests included, except `.git/`.

### Private repos without Code Security

Uploading SARIF needs code scanning, and on a **private** repo that needs GitHub Code Security. Without it the upload step fails and the job goes red on every run. Set `upload-sarif: false` and the workflow skips the SARIF conversion and upload, runs the same analysis with the same rules and `PSScriptAnalyzer` version, and reports in the run itself:

- one annotation per finding, with file, line and column, so findings show on the PR diff (`::error` for `Error`, `::warning` for `Warning`);
- a findings table in the run's step summary, or a "no findings" line when clean. GitHub shows at most 10 error and 10 warning annotations per step, so on a repo with more findings the summary table is the complete list;
- a failed job when any finding is at `Error` severity, the same threshold as the build's `Analyze` task. `Warning` findings are annotated and do not fail it. The threshold is fixed; there is no input to change it.

```yaml
jobs:
  analyze:
    uses: jjohns-dev/pwsh-module-ci/.github/workflows/pssa-sarif.yml@v2.3.0
    with:
      upload-sarif: false
    permissions:
      contents: read
      security-events: write   # still required: a called job cannot exceed the caller's token
```

The caller must **still grant `security-events: write`**, even with `upload-sarif: false`. The `analyze` job requests it, a called workflow cannot exceed the token its caller grants, and `permissions:` cannot depend on an input, so omitting it fails the run at startup. Granting it does not enable code scanning. The job is still named `analyze`, so a required check keeps its name.

Annotations and the summary treat analyzer messages and file names as data: `%`, line breaks, `:` and `,` are escaped, so a crafted file name or string in a scanned file cannot inject a workflow command.

## Publishing to the PowerShell Gallery

`publish-gallery.yml` publishes your module to the PowerShell Gallery from the zip on the tag's GitHub release: the same files that passed analysis and tests and that the release shows ([ADR-0009](adr/0009-github-release-is-the-source-of-truth.md)). It is opt-in: calling it is the opt-in, and a repo that doesn't call it sees no change. Add a second job to your release caller:

```yaml
# .github/workflows/release.yml
jobs:
  release:
    uses: jjohns-dev/pwsh-module-ci/.github/workflows/release.yml@v2
    # ... as above ...

  publish:
    needs: release
    uses: jjohns-dev/pwsh-module-ci/.github/workflows/publish-gallery.yml@v2
    permissions:
      contents: read
    secrets:
      PSGALLERY_API_KEY: ${{ secrets.PSGALLERY_API_KEY }}
```

Pass the key by name, never with `secrets: inherit`. On a pull request the job is skipped, not failed: it runs only on a `refs/tags/v*` ref. It checks out nothing and installs no build tools; it needs `contents: read` to read your release.

### Gallery-readiness checks

In the same PR that adds the `publish` job, add `Build/harness.psd1` with `GalleryReadiness = $true` (or add the key to your existing file). The shared `gallery.tests.ps1` then checks on every PR that the manifest declares `Tags` and a `LicenseUri` in `PrivateData.PSData`, so a gap is caught before a tag is cut, not at upload. It adds 2 executed tests, so re-derive your `min-tests` floor from that PR's run. Needs `v2.5.0` or later: an older harness fails the build on the unknown key.

### The API key

- **Create one key per package** on the Gallery, scoped to that package's name, with the **Push new or update packages** permission.
- **Store it as a repository secret** named `PSGALLERY_API_KEY`, or as an environment secret together with the `environment` input. Not as an organization secret: a `jjohns-dev` organization secret can't reach a repo owned by another account, such as joplin-mcp-pwsh.
- **Rotate it.** Every Gallery key expires after at most 365 days, and the expiry can't be changed once set. The Gallery emails the account holder ten days before. When a key lapses, the next release's publish job fails at upload: regenerate the key, update the secret, and re-run the publish job.
- **Optional review gate.** Pass `environment: <name>` to run the publish job in a deployment environment with required reviewers. Store the key in that environment and still pass it by name in `secrets:`.

### What it checks

Each check runs before the upload, because a Gallery version can be unlisted but never deleted. In order:

| Condition | Result |
| --------- | ------ |
| The key is empty | Fails |
| The tag has a prerelease suffix, e.g. `v1.2.0-beta1` | Skips with a notice; prereleases are not published |
| The tag is not `v<major>.<minor>.<patch>` | Fails |
| The tag has no GitHub release, e.g. after a dry run | Fails: the GitHub release always comes first |
| Not exactly one `<Module>-v<version>.zip` on the release | Fails, listing the assets |
| The release is immutable and the zip doesn't match its attestation (`gh release verify-asset`) | Fails |
| The release is not immutable | A notice; the zip isn't verified |
| `<Module>/<Module>.psd1` is missing from the zip | Fails |
| The manifest's `ModuleVersion` doesn't equal the tag | Fails |
| The manifest declares `PrivateData.PSData.Prerelease` | Fails |
| The Gallery already has this version | Skips with a notice |
| The Gallery lookup itself fails | Fails |
| A `RequiredModules` entry can't be installed, or declares `MaximumVersion` | Fails |
| `Publish-PSResource` rejects the package | Fails with its error |

**Use immutable releases** (repository setting) if you can. Both kinds publish, but only an immutable release's assets are locked, and only then is the zip verified against the release's attestation.

**`RequiredModules` must already be on the Gallery.** The job installs them exactly as the build did ([Dependencies](#dependencies)), because `Publish-PSResource` validates the manifest with `Test-ModuleManifest`, and it also checks that every dependency exists in the target repository.

### Re-running

Re-run only the publish job. If the upload succeeded and the job then failed, the re-run finds the version on the Gallery and skips with a notice. A run can be re-run for 30 days; after that, publishing a missed release means cutting a new patch release.

## Runner matrix

`os-matrix` accepts **two forms**, and `ci.yml` normalises them into one before building its matrix. Most repos never need the second.

**A JSON array of OS names.** The common case — every runner does the same thing.

```yaml
jobs:
  validate:
    uses: jjohns-dev/pwsh-module-ci/.github/workflows/ci.yml@v2
    with:
      os-matrix: '["ubuntu-latest", "windows-latest"]'
      min-tests: 91
    permissions:
      contents: read
      checks: write
```

**A JSON array of objects.** Use this when runners need *different* values — a different test scope, a different floor, or both. Each object must carry `os`; `pesterScope` and `minTests` are optional and apply only to that leg.

```yaml
jobs:
  validate:
    uses: jjohns-dev/pwsh-module-ci/.github/workflows/ci.yml@v2
    with:
      os-matrix: >-
        [{"os":"ubuntu-latest","pesterScope":"CrossPlatform","minTests":986},
         {"os":"windows-latest","pesterScope":"WindowsOnly","minTests":20}]
    permissions:
      contents: read
      checks: write
```

| Key | Required | Effect |
| --- | -------- | ------ |
| `os` | yes | The runner label, as `runs-on` |
| `pesterScope` | no | Passed to the `Test` task as `-Properties @{ PesterScope = ... }`. Omitted entirely when absent, so the harness default `All` stands |
| `minTests` | no | This leg's floor. Overrides the workflow-wide `min-tests` for this leg only |

The two forms are interchangeable per call, not per entry — do not mix strings and objects in the same array. Supplying an object without an `os` key fails the `normalize` job with a message naming the offending entry, rather than producing a leg that silently does nothing.

Why one polymorphic input rather than a second `os-matrix-include` input: when a matrix declares both `os:` and `include:`, an `os` leg that no `include` entry matches **still runs**, carrying empty values. A caller who supplied the include list but forgot to narrow `os-matrix` would get an extra leg whose empty `pesterScope` fell through to the default — green, and wrong. Measured; see [ADR-0006](adr/0006-host-the-build-harness-in-this-repo.md).

Expanding the input is done by a small `normalize` job that runs before `validate`. It adds one check name, `<your job> / normalize matrix`, and leaves the existing `<your job> / validate (<os>)` names unchanged — measured, so required-check rules do not need editing when you adopt this.

## Pester result verification

`ci.yml` verifies the JUnit XML that the `Test` task writes, after the Pester step and independently of the harness's own gate. The run fails if no result file was produced, if the root `<testsuites>` element reports `errors > 0`, or if it reports `tests == 0`. `release.yml` carries the identical step.

This exists because a discovery or container error attaches to the *container* rather than to a test, so a gate written as `if ($TestResults.FailedCount -gt 0)` leaves `FailedCount` at `0` and the build passes having collected a fraction of its suite. The counts must be read from the **root** `<testsuites>` element: the child `<testsuite>` reports `errors="0"` for the same run, so a check written against the child parses cleanly and silently never fires.

The harness configures Pester with `TestResult.OutputFormat = 'JUnitXml'` and writes `Artifacts/Test-Unit_<timestamp>.xml`, so a `v2` consumer configures nothing. `NUnitXml` is not supported — the verification step fails with an explicit message naming the root element it found, and `dorny/test-reporter`'s `java-junit` reporter cannot parse NUnit-format XML either.

The verification step is the gate; the `dorny/test-reporter` step is display only and keeps `fail-on-error: false` / `fail-on-empty: false`.

### Minimum test count

A suite can also shrink with `errors = 0`: a test-file glob that stops matching, a file moved outside the selected folders, or a `-ForEach` data source that shrinks rather than empties. It can also stop *running* without shrinking at all, when tests become skipped or tag-excluded. To catch both, pass the optional `min-tests` input to `ci.yml`. The run then fails when a result file's **executed** count — root `tests` minus `disabled` — is below it. The default, `0`, disables the check. `release.yml` does not take the input: a release is cut from a commit that already passed `ci.yml`, so the floor is set in one place.

```yaml
jobs:
  validate:
    uses: jjohns-dev/pwsh-module-ci/.github/workflows/ci.yml@v2
    with:
      min-tests: 430
    permissions:
      contents: read
      checks: write
```

`min-tests` is a floor, not an exact count, so adding tests never fails a run. Derive it from the **executed** count, using the lowest across your runner OSes when they differ. It catches a large drop rather than a single lost file, and it only stays useful if you raise it as the suite grows. The full procedure is in [`test-integrity.md`](test-integrity.md#deriving-a-min-tests-floor).

When the lowest-across-OSes compromise costs too much — one leg running a fraction of the suite, so a single floor is either far too low for the other leg or fails it outright — give each leg its own `minTests` through the object form of `os-matrix`, described under [Runner matrix](#runner-matrix). A leg that declares no `minTests` falls back to the workflow-wide `min-tests`.

The floor is compared against each result file separately, so it assumes one `Test-*.xml` per run, which is what the harness writes.

## The build harness

### What your repo must look like

| Path | Required | Notes |
| ---- | -------- | ----- |
| `<Module>.psd1` at the repo root | yes | Exactly one root `.psd1`; its name is the module name. Two, or none, fails the build |
| `<Module>.psm1` at the repo root | yes | |
| `Public/` | yes | Must contain at least one file |
| `Private/` | no | Staged when present |
| `README.md` | yes | Staged into the module |
| `Tests/<folder>/*.tests.ps1` | yes | Cross-platform tests, one folder level below `Tests/` |
| `Tests/<folder>/*.tests.windows.ps1` | no | Windows-only tests |
| `Build/build.ps1` | yes | The [shim](#running-the-build-locally), byte-identical to the template |
| `Build/harness.psd1` | no | Only for the settings [below](#buildharnesspsd1) |

Staging copies exactly the manifest, the root module, `README.md`, `Public/` and `Private/` into `Staging/<Module>/`. Anything else at the root, such as `examples/` or `docs/`, is not shipped.

Test files are named in lowercase, `*.tests.ps1` and `*.tests.windows.ps1`. The harness matches names case-insensitively, so this is a consistency rule rather than a functional one.

### Test selection

`PesterScope` decides which files run:

| `PesterScope` | Runs |
| ------------- | ---- |
| `All` (default) | every `*.tests.ps1`, plus every `*.tests.windows.ps1` on Windows |
| `CrossPlatform` | every `*.tests.ps1` |
| `WindowsOnly` | every `*.tests.windows.ps1` |

A scope that selects no files fails the build. Set it per leg with `pesterScope` in `os-matrix`, or locally with `-Properties @{ PesterScope = 'CrossPlatform' }`.

### Shared tests

From `v2.1.0` the harness also runs suites of its own against your module, from [`Build/SharedTests/`](../Build/SharedTests), and from `v2.2.0` a fourth, `help.tests.ps1`. They run after your tests, in the same Pester run and the same result file, so they count toward `min-tests` like your own. They run under `All` and `CrossPlatform` and not under `WindowsOnly`.

| Suite | Tests | Checks |
| ----- | ----- | ------ |
| `help.tests.ps1` | 4 per exported function, plus 1 | each function has comment-based help with a `.SYNOPSIS`, a `.DESCRIPTION` and an `.EXAMPLE`, and a non-empty `.PARAMETER` for exactly its declared parameters, common parameters excepted; one test checks that every `.LINK` URI is a well-formed absolute `http` or `https` URI, offline, and skips a `.LINK` naming a command. A function with a `DynamicParam` block may document parameters it does not declare statically |
| `manifest.tests.ps1` | 14 | passes `Test-ModuleManifest`; `RootModule` is `<Module>.psm1`; non-empty `Description`, `Author` and `Copyright`; `FunctionsToExport` non-empty and equal to the `Public/*.ps1` names; no `*` in any export field; `ProjectUri` in `PrivateData.PSData`; `PowerShellVersion` exactly `5.1`, or from `7.0` up to the PowerShell running the tests; a `LICENSE` file at the repo root and, from `v2.5.0`, a `Copyright` consistent with it (see [Copyright and LICENSE](#copyright-and-license)); and, after importing the staged module, every `Public/` function actually exported |
| `meta.tests.ps1` | 3 | no UTF-8 BOM, no tab and no `0x00` byte in any `.ps1`, `.psm1`, `.psd1`, `.json`, `.xml`, `.cmd`, `.mof`, `.gitignore` or `.gitattributes` outside `.git/`, `Staging/` and `Artifacts/`, dot-folders included, and skipping files git ignores; one test per check, each failure naming every file |
| `pathliterals.tests.ps1` | 1 per `Public/*.ps1` | no backslash after `$HOME`, `$PSScriptRoot`, `$PWD` or `$TestDrive` inside a string; comments and help do not count |

So a repo with `n` public functions runs `18 + 5n` shared tests (`15 + 5n` before `v2.5.0`), plus 2 more with [`GalleryReadiness`](#buildharnesspsd1). Do not keep your own copies of these checks: delete `Tests/Common/help.tests.ps1`, `manifest.tests.ps1`, `meta.tests.ps1`, `PathLiterals.tests.ps1` and `MetaFixers.psm1`, or `Tests/Unit/Module.tests.ps1`, and recalculate `min-tests` from the next run. Function unit tests stay in your repo.

#### Copyright and LICENSE

From `v2.5.0` the manifest suite checks that your manifest's `Copyright` agrees with the `LICENSE` file at your repo root ([#105](https://github.com/jjohns-dev/pwsh-module-ci/issues/105)):

- **No `LICENSE` fails:** a public module without a license grants no rights to use it.
- **A `LICENSE` that doesn't start with `MIT License` skips** the two rules below, with the reason in the result. Both rules assume MIT.
- **Under MIT, `Copyright` must not say "All rights reserved"**, which contradicts the license.
- **Under MIT, `Copyright` must name the same holder** as the LICENSE's `Copyright (c) <years> <holder>` line. The holder is the text after the year, up to the first sentence end, so `Justin Johns and contributors` is compared whole. The year is not compared: a manifest's `2018-2026` may outrun the LICENSE's first year.

Recommended wording, which passes both rules:

```powershell
Copyright = '(c) 2026 Justin Johns. Licensed under the MIT License.'
```

When the holders differ, change whichever is wrong, the manifest or the LICENSE, so both name the copyright holder.

Your tests run in the harness's session and can read `$env:HARNESS_PROJECT_PATH`, `$env:HARNESS_MODULE_NAME` and `$env:HARNESS_MANIFEST_PATH`. The legacy `$env:BHProjectPath`, `$env:BHProjectName` and `$env:BHPSModuleManifest` are set to the same values for tests that still read them.

### Tasks and properties

`Build/build.ps1 -TaskList <task[]>` accepts these tasks, which are the names `v1` repos already used:

| Task | Does |
| ---- | ---- |
| `Init` | Prints the build details. Combine with `-ResolveDependency` to install dependencies first |
| `Setup` | Recreates `Artifacts/` and `Staging/` |
| `CombineFunctionsAndStage` | Stages the module into `Staging/<Module>/`. The name is historical; nothing is combined |
| `ImportStagingModule` | Imports the staged module |
| `Analyze` | Runs PSScriptAnalyzer on the staged module |
| `Test` | Imports the staged module, runs your tests and then the [shared tests](#shared-tests), and writes the JUnit result to `Artifacts/`. Each test file still loads whichever module it imports itself |
| `CreateBuildArtifact` | Zips `Staging/` to `Artifacts/<Module>-v<ModuleVersion>.zip` |
| `Cleanup` | Deletes `Artifacts/` and `Staging/` |
| `Default` | Runs `Test` |

Properties you can override with `-Properties`:

| Property | Default | Effect |
| -------- | ------- | ------ |
| `PesterScope` | `All` | See [Test selection](#test-selection) |
| `ScriptAnalysisFailBuildOnSeverityLevel` | `Error` | `Analyze` fails on findings at or above `Error`, `Warning` or `Any`; `None` never fails |

### `Build/harness.psd1`

Optional, and only for a genuine difference that must also apply to local runs. A repo that needs none of these has no file. Copy [`templates/Build/harness.psd1`](../templates/Build/harness.psd1) and uncomment what you need:

| Key | Type | Default | Used by |
| --- | ---- | ------- | ------- |
| `PSScriptAnalyzerExcludeRules` | string array | none | AWSAutomation, whose `AWS.Tools.*` calls never take a `PSCredential` |
| `PesterExcludeTag` | string array | none | PS.SSL, whose `Network` tests call a live endpoint |
| `PesterStrictMode` | boolean | `$false` | none at present; runs a repo's tests under `Set-StrictMode -Version Latest` |
| `GalleryReadiness` | boolean | `$false` | from `v2.5.0`, a module that publishes with [`publish-gallery.yml`](#publishing-to-the-powershell-gallery); adds the shared `gallery.tests.ps1` (`Tags` and `LicenseUri` in `PrivateData.PSData`). Without it the suite is not loaded at all |

An unknown key, or a value of the wrong type, fails the build, so a misspelt setting cannot be silently ignored. That includes a key newer than the harness you run: add `GalleryReadiness` only once your callers run `v2.5.0` or later, and not while a caller is pinned to an older `vX.Y.Z`. Exclusions apply to both the build's `Analyze` task and the Security-tab scan. Prefer an inline `SuppressMessageAttribute` when a finding is confined to a few files, such as a test fixture, so the rule stays on for the rest of the module.

**Running excluded tests.** The harness always applies `PesterExcludeTag` and has no override. Run tagged tests with Pester directly from the repo root, pointing `-Path` at the files that hold them, for example PS.SSL's network tests:

```powershell
Invoke-Pester -Path ./Tests/Integration/PS.SSL.Network.Integration.tests.ps1 -TagFilter 'Network' -Output Detailed
```

Name the files rather than `./Tests`: Pester still discovers every file under `-Path` before applying `-TagFilter`, and a test file that depends on `$env:BHPSModuleManifest` or `$env:HARNESS_*` at discovery can fail outside the harness, where they are unset. PS.SSL's network test file falls back to the manifest at the repo root when those are unset; five of its other test files do not, so `-Path ./Tests` reports 5 failed containers (measured 2026-11-12).

### Dependencies

The harness installs two kinds of module when run with `-ResolveDependency` ([ADR-0008](adr/0008-runtime-modules-float-build-tools-pinned.md)):

- **Build tools**, pinned in this repo's [`Build/depend.psd1`](../Build/depend.psd1): Pester, psake and PSScriptAnalyzer. You do not declare them.
- **Runtime modules**, read from your manifest's `RequiredModules`:

| Manifest entry | Installs |
| -------------- | -------- |
| `'Name'` | the latest release |
| `@{ ModuleName = 'Name'; ModuleVersion = 'x' }` | the latest release, which satisfies the minimum |
| `@{ ModuleName = 'Name'; RequiredVersion = 'x' }` | exactly `x` |
| `@{ ModuleName = 'Name'; MaximumVersion = 'x' }` | nothing: the build fails, naming the module |

Every build logs `Build tools: ...` and one `Resolved dependency: <name> <version>` line per module; with runtime modules floating, that line is the record of what a build ran against. A pin belongs in the manifest, where users' installs see it too.

## Running the build locally

Run the same commands CI runs, through your repo's `Build/build.ps1`:

```powershell
./Build/build.ps1 -ResolveDependency -TaskList Init
./Build/build.ps1 -TaskList CombineFunctionsAndStage, Analyze, Test
./Build/build.ps1 -TaskList Test -Properties @{ PesterScope = 'CrossPlatform' }
./Build/build.ps1 -TaskList Cleanup
```

`Build/build.ps1` is a **shim**, identical in every consumer, copied from [`templates/Build/build.ps1`](../templates/Build/build.ps1). Do not edit it. It:

1. reads the harness version from the `jjohns-dev/pwsh-module-ci/.github/workflows/ci.yml@<ref>` line in your `.github/workflows/ci.yml`, so local runs use the same harness as CI;
2. keeps a clone of this repo under your local application data folder, `pwsh-module-ci` (on macOS, `~/Library/Application Support/pwsh-module-ci`), fetches with `--tags --force`, and checks out `<ref>`, or `origin/<ref>` when `<ref>` is a branch;
3. calls the harness's `Build/build.ps1 -ProjectPath <your repo>` with every argument you passed, and exits with its exit code.

Things to know:

- **It needs `git` and PowerShell 7 on `PATH`, and network access.** A failed fetch stops the run rather than running a cached harness that may not match CI.
- **Pin a tag or a full commit SHA.** A branch pin such as `@main` works from shim `2.0.2` (the `Version:` line in its header); an older copy resolves it to a stale commit in the cache ([#73](https://github.com/jjohns-dev/pwsh-module-ci/issues/73)), so refresh it first. CI is unaffected either way, since it never runs the shim.
- **The harness warns when your shim differs from the template.** The build still runs; replace your copy with the template's.
- **The cache is shared** by every repo on the machine, and switches commit when repos pin different versions.

**Without the shim.** Clone this repo and call the harness directly; check out the tag your `ci.yml` pins to match CI:

```powershell
& <path-to-pwsh-module-ci>/Build/build.ps1 -ProjectPath <path-to-your-module> -TaskList Test
```

## Migrating from `v1`

One PR per repo ([ADR-0007](adr/0007-replacing-what-runs-the-build-is-a-major.md)):

- Replace `Build/build.ps1` with the shim; delete `Build/build.psake.ps1`, `Build/depend.psd1` and `Build/PSScriptAnalyzerSettings.psd1`.
- Add `Build/harness.psd1` only if the repo needs one of its settings.
- Make sure every runtime module is in the manifest's `RequiredModules`; the deleted `depend.psd1` no longer supplies any.
- Repoint all three callers from `@v1` to `@v2`, drop `psscriptanalyzer-settings-path`, and give the release caller its `pull_request` dry-run trigger.
- Rename test files to lowercase with `git mv`.
- Update `AGENTS.md`, `CONTRIBUTING.md` and anything else that describes the old build.
- Confirm executed test counts per leg are unchanged, and the dry-run artifact matches the last release apart from changes you can name.
- Close any Dependabot PR that moves a caller to `@v2` on its own: it would run the harness with the old `Build/` still present.
