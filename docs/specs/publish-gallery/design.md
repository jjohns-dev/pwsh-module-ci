# Publish to the PowerShell Gallery — design

- **Tracking:** [#98](https://github.com/jjohns-dev/pwsh-module-ci/issues/98)
- **Requirements:** [requirements.md](requirements.md) (approved 2026-11-28, AC 4 and AC 21 amended)
- **Status:** Complete — 2026-11-29; approved 2026-11-28

## Approach

A new reusable workflow, `publish-gallery.yml`, with one job that runs only on a `refs/tags/v*` ref. It uses no third-party actions and checks nothing out: `gh` and PowerShell are already on the runner. The job installs PSResourceGet at a pinned version, then runs one step that, in order, checks the key, reads the tag, finds the tag's GitHub release, downloads and (when the release is immutable) verifies its zip, checks the manifest against the tag, skips if the Gallery already has that version, installs the manifest's `RequiredModules`, and publishes.

Almost all the logic sits in one `run:` block, so the Pester suites can run every guard in both directions (AC 19). The only orchestration the suites can't see is the job `if:` and the `env:` mapping, and AC 21's real PS.YNAB `v0.3.1` release proves those.

Ships as `v2.4.0` (the latest tag is `v2.3.0`).

## Architecture

```mermaid
flowchart TD
    push["Consumer pushes tag v0.3.1"] --> rel["release job<br/>(release.yml@v2, unchanged)"]
    rel -->|"GitHub release + zip asset<br/>(immutable once published)"| gh[(GitHub release)]
    rel --> pub["publish job<br/>(publish-gallery.yml@v2)"]
    pub -->|"if: startsWith(github.ref, 'refs/tags/v')"| steps
    subgraph steps["Publish the module (one run: block)"]
        direction TB
        k["1. key empty? → fail"] --> t["2. tag: vX.Y.Z-suffix? → notice, exit 0<br/>not vX.Y.Z? → fail"]
        t --> r["3. gh release view: missing? → fail"]
        r --> a["4. exactly one Module-vX.Y.Z.zip? else fail"]
        a --> d["5. download; immutable? verify-asset, mismatch → fail<br/>not immutable → notice"]
        d --> m["6. expand; Module/Module.psd1 missing? → fail<br/>ModuleVersion ≠ tag? → fail<br/>Prerelease declared? → fail"]
        m --> f["7. Find-PSResource: already there? → notice, exit 0<br/>lookup error? → fail"]
        f --> q["8. install RequiredModules"]
        q --> p["9. Publish-PSResource → PSGallery"]
    end
    gh -.->|read| r
    gh -.->|download| d
    p --> gal[(PowerShell Gallery)]
```

On a `pull_request` run the caller still calls the workflow (the release job runs as a dry run), and the publish job shows as skipped.

### The workflow

```yaml
name: publish-gallery
run-name: publish-gallery

on:
  workflow_call:
    inputs:
      environment:
        description: 'Deployment environment for the publish job, e.g. one with required reviewers'
        required: false
        type: string
        default: ''
    secrets:
      PSGALLERY_API_KEY:
        description: 'PowerShell Gallery API key, scoped to this package with "Push new or update packages"'
        required: true

permissions: {}

env:
  # Build tool, pinned per ADR-0008. Not in Build/depend.psd1, which every consumer build installs.
  PSRESOURCEGET_VERSION: '1.3.1'

jobs:
  publish:
    name: publish
    # A job-level skip, not a failing step: a consumer's pull_request dry run must show skipped, not red (AC 8).
    if: startsWith(github.ref, 'refs/tags/v')
    runs-on: ubuntu-latest
    timeout-minutes: 15
    environment: ${{ inputs.environment }}
    permissions:
      contents: read # gh release view / download / verify-asset on the caller's repo
    steps:
      - name: Install PSResourceGet
        shell: pwsh
        run: |
          $ErrorActionPreference = 'Stop'
          ...
      - name: Publish the module
        id: publish
        shell: pwsh
        env:
          GH_TOKEN: ${{ github.token }}
          GH_REPO: ${{ github.repository }}
          TAG: ${{ github.ref_name }}
          PSGALLERY_API_KEY: ${{ secrets.PSGALLERY_API_KEY }}
        run: |
          $ErrorActionPreference = 'Stop'
          ...
```

### The step, in order

Each failure writes `::error::` with the values involved, then exits 1. Each skip writes `::notice::`, then exits 0. The script ends with `exit 0` (AGENTS.md: `$LASTEXITCODE` from `gh` would otherwise fail a successful step).

| # | Check | Outcome | AC |
| - | ----- | ------- | -- |
| 1 | `PSGALLERY_API_KEY` empty | fail | 13 |
| 2 | `TAG` matches `^v(\d+\.\d+\.\d+)-.+$` | notice "prerelease tags are not published", exit 0 | 9 |
| 2 | `TAG` doesn't match `^v(\d+\.\d+\.\d+)$` | fail, print the tag | 11 |
| 3 | `gh release view $TAG --json isImmutable,assets` exits non-zero | fail "no GitHub release for tag" | 5 |
| 4 | assets matching `^(?<module>.+)-v<escaped version>\.zip$`: not exactly one | fail, list every asset name | 6 |
| 5 | `gh release download` that asset; if `isImmutable`, `gh release verify-asset`, exits non-zero | fail | (design: integrity) |
| 5 | release not immutable | notice "release is not immutable; asset not verified", continue | (design) |
| 6 | `Expand-Archive`; `<module>/<module>.psd1` missing | fail, print the expected path | 7 |
| 6 | `Import-PowerShellDataFile`: `ModuleVersion` ≠ version | fail, print both | 11 |
| 6 | `PrivateData.PSData.Prerelease` non-empty | fail | 12 |
| 7 | `Find-PSResource -Name <module> -Version <version> -Repository PSGallery` returns it | notice "already published", exit 0 | 10 |
| 7 | it errors with anything but `PackageNotFound` | fail, print the error | (design) |
| 8 | `Install-PSResource` each `RequiredModules` entry | fail with the tool's error | 4 |
| 9 | `Publish-PSResource -Path <module dir> -Repository PSGallery -ApiKey ...` | fail with the tool's error | 14 |

The manifest is read with `Import-PowerShellDataFile`, not `Test-ModuleManifest`, because the latter needs `RequiredModules` installed, and step 6 runs before step 8 on purpose: there's no point installing dependencies for a manifest that is about to be rejected.

**`RequiredModules` resolve exactly as the harness resolves them** (ADR-0008, `Get-HarnessDependency`), so the upload validates against the dependency versions the build tested. A string entry, or a hashtable with only `ModuleVersion`, installs latest, with no `-Version`, because the latest release satisfies a minimum. `RequiredVersion` installs that exact version, passed as a bare `-Version '<v>'`, which PSResourceGet treats as an exact pin. `MaximumVersion` fails with the harness's own message, because a NuGet range does not resolve to its newest member (`docs/dependency-stack.md`). Every entry is resolved before any is installed. Installs use `-Repository PSGallery -TrustRepository -Scope CurrentUser`.

*Corrected during implementation, 2026-11-28, re-approved:* the approved draft mapped each entry to a NuGet range (`[v,)`, `[min,max]`, `(,v]`). That contradicted ADR-0008, and could have validated the upload against older dependency versions than the build tested. The step now mirrors the harness instead of calling it, since AC 4 rules out a harness checkout. A drift test in `PublishGallery.Tests.ps1` runs the real `Get-HarnessDependency` and the step on the same manifest and requires the same result, so a change to either copy of the rule fails the required check.

**Step 7 distinguishes "absent" from "lookup failed"** by the errors' `FullyQualifiedErrorId`. Measured on 2026-11-28 with PSResourceGet 1.3.1: a missing version, or a missing package, returns `$null` with **two** errors, `PackageNotFound,…FindPSResource` and `FindVersionConvertToPSResourceFailure,…FindPSResource` ("Package does not exist on the server"). So "absent" is any `PackageNotFound` error among them, and "lookup failed" is errors with no `PackageNotFound` at all. Treating every error as absent would be harmless, because the Gallery rejects a duplicate upload, but it would turn an outage into a confusing publish error instead of a clear lookup error.

**The installer step** runs `Install-PSResource -Name Microsoft.PowerShell.PSResourceGet -Version $env:PSRESOURCEGET_VERSION -Repository PSGallery -TrustRepository -Scope CurrentUser`. The publish step then imports that version explicitly with `Import-Module -RequiredVersion`, so it doesn't drift with the version the runner image bundles.

### The caller

```yaml
jobs:
  release:
    uses: jjohns-dev/pwsh-module-ci/.github/workflows/release.yml@v2
    # ... unchanged ...

  publish:
    needs: release
    uses: jjohns-dev/pwsh-module-ci/.github/workflows/publish-gallery.yml@v2
    permissions:
      contents: read
    secrets:
      PSGALLERY_API_KEY: ${{ secrets.PSGALLERY_API_KEY }}
    # with:
    #   environment: gallery   # optional, e.g. with required reviewers
```

No `artifact-name`, no `dry-run`: the release asset is the source and its existence is the order guard (AC 4–5).

## Affected files

| File | Change |
| ---- | ------ |
| `.github/workflows/publish-gallery.yml` | New. |
| `tests/PublishGallery.Tests.ps1` | New. Runs the `Publish the module` body against fixtures, both directions per guard (AC 19). |
| `tests/Workflows.Tests.ps1` | New `Describe 'publish-gallery.yml'` for the structure (AC 20). `publish-gallery.yml` is deliberately **not** added to `$workflows`, whose cases require a harness checkout. |
| `tests/WorkflowStep.Helpers.ps1` | Likely unchanged. Stubs are prepended to the body by the test, so `Invoke-StepBody` needs no new parameter. If a `-Prelude` parameter reads better, it's a small, backward-compatible addition. |
| `AGENTS.md` | Layout table row; the "three reusable workflows" sentence becomes four; validating-a-change paragraph names the new suite. |
| `README.md` | Workflows list. |
| `docs/consumer-guide.md` | Caller job, the secret and where to store it, the environment input, key scope and rotation, prerelease tags not published (AC 23). Recommends immutable releases: both kinds publish, but only an immutable one gets the `verify-asset` check. |
| `docs/adr/0009-github-release-is-the-source-of-truth.md` | New ADR (see *ADR check*). |
| `.github/workflows/actionlint.yml` | Unchanged if it lints every workflow file; to confirm while implementing. |
| `.github/workflows/self-test.yml` | Unchanged. The new suite needs only PSResourceGet, which ships with the runners' pwsh; to confirm on the first PR run. |

## Testing

`tests/PublishGallery.Tests.ps1` extracts the `Publish the module` body with `Get-WorkflowStepBody -Id publish` and runs it through `Invoke-StepBody`, as the other workflow suites do.

**Stubs.** The test prepends PowerShell function definitions for `gh`, `Find-PSResource`, `Install-PSResource` and `Publish-PSResource` to the body. In PowerShell, a function takes precedence over a cmdlet or an executable of the same name, so the body runs unchanged, calling the stubs (measured 2026-11-28: a `gh` function and a `Find-PSResource` function both won after `Import-Module Microsoft.PowerShell.PSResourceGet`, and the `gh` stub's `$global:LASTEXITCODE` reached the caller). Each stub records its arguments to a file in `TestDrive:` and returns what the case configures (exit code, JSON, a fixture zip copied into `--dir`). That lets a case assert both the exit code and whether `Publish-PSResource` was called at all: "no upload attempted" is checked directly, not inferred from the exit code.

`Import-Module -RequiredVersion $env:PSRESOURCEGET_VERSION` in the body is satisfied by setting the variable to the PSResourceGet version the test host has, so the suite needs no new install.

**Fixtures** are built in `TestDrive:` in `BeforeAll`: a minimal module (`Fixture/Fixture.psd1`, `.psm1`), zipped as `Fixture-v1.2.3.zip`, plus variants with a wrong `ModuleVersion`, a `Prerelease` entry, a `RequiredModules` list and no manifest.

**Cases** (each must-fail has a must-pass counterpart, per AGENTS.md):

| Must fail (exit 1, no publish call) | Must pass |
| ----------------------------------- | --------- |
| empty key | key set → reaches publish |
| tag `v1.2` (not three-part) | tag `v1.2.3` |
| no release (`gh release view` exits 1) | release found |
| zero matching assets; two matching assets | exactly one, alongside a non-matching asset |
| immutable and `verify-asset` exits 1 | immutable and verify passes; not immutable → notice, continues |
| no `Fixture/Fixture.psd1` in the zip | present |
| `ModuleVersion` 1.2.4 under tag `v1.2.3` | equal |
| manifest declares `Prerelease` | doesn't |
| `Find-PSResource` errors with something other than `PackageNotFound` | `PackageNotFound` → publishes |
| `Install-PSResource` throws for a `RequiredModules` entry | entries installed as the harness resolves them, then publishes |
| an entry declares `MaximumVersion` (alone, or with `ModuleVersion`) | the step and `Get-HarnessDependency` agree on the same manifest |
| | tag `v1.2.3-beta1` → notice, exit 0, no release lookup, no publish |
| | already on the Gallery → notice, exit 0, no publish |

**Structure** (`Workflows.Tests.ps1`): `on` has only `workflow_call`; the secret is declared with `required: true`; the job `if:` is exactly `startsWith(github.ref, 'refs/tags/v')`; workflow `permissions: {}` and job `contents: read`; no step `uses:` at all (so no checkout and nothing to pin); the API key appears in the `env:` of the publish step only; `PSRESOURCEGET_VERSION` is set and matches a three-part version.

## Alternatives considered

- **A step in `release.yml`.** Rejected in the issue thread: it changes the release path of every consumer, puts the key in the job that runs consumer code, and needs a gate input. AC 2.
- **The run artifact as the source.** Rejected in review (Q4): a separate source from the release that the order guard checks, `artifact-name` duplicated on two jobs, and unclear availability from earlier attempts on a rerun.
- **Several steps chained with `if:` on step outputs.** It would give a step per guard in the Actions UI, but the suites can't evaluate `if:`, so the skip paths (prerelease, already published) would only be proven by a real run. One step keeps every path under the suites.
- **The logic in a script file in this repo.** It would read better than a long `run:` block, but it needs a checkout of this repo, which AC 4 rules out, and the repo's convention is to test the YAML that ships.
- **A marketplace publish action** (e.g. `natescherer/publish-powershell-action`). It adds a third-party dependency to pin and trust with the key. The search descriptions of the ones found mention no tag, version or already-published guards; their code was not read.
- **Hard-requiring an immutable release.** Stronger, but unverified across the fleet; a notice keeps non-immutable consumers working while still verifying wherever it's possible.
- **PSResourceGet pinned in `Build/depend.psd1`.** One place for all pins, but every consumer's build would then install it, changing the release path (AC 2), and the publish job doesn't run the harness.

## Risks / tradeoffs

*Outcome, 2026-11-29:* the first three risks below were confirmed safe by PS.YNAB's `v0.3.1` release; see *Proof* in [tasks.md](tasks.md). `RequiredModules` and a caller-supplied environment were not exercised.

- **`environment: ''` when no environment is given.** Unverified that an empty string means "no environment" rather than an error or an environment named `""`. PS.YNAB's proof release passes none, so AC 21 covers the empty case. A caller that does pass an environment is covered only by the docs quoted in the requirements. If the empty case misbehaves, the fallback is a conditional expression for `environment:`, decided while implementing.
- **`gh release verify-asset` under `contents: read`.** It worked locally with my full-scope token. Whether the job's `GITHUB_TOKEN` with only `contents: read` can read the attestation is unverified; AC 21(b) proves it. If it can't, the job adds `attestations: read`, which the design can only confirm on a real run.
- **The runner's `gh` version.** `verify-asset` exists in gh 2.106.0 (local). The `ubuntu-latest` image's gh version is unverified; an older gh without the subcommand would fail step 5 on immutable releases. AC 21 covers it.
- **Stubs can drift from the real tools.** The suites prove the logic against what the stubs return; the real `gh` and PSResourceGet output formats are proven only by AC 21. The stubs model only what was measured on 2026-11-28 (the `gh` JSON fields above, `release not found` exit 1, `PackageNotFound`).
- **The `RequiredModules` path isn't exercised by the proof** (PS.YNAB declares none). It rests on the suites until AWSAutomation or SecurityTools adopts. The rule is held in two places, the harness and the step, and the drift test keeps them together.
- **A partial failure.** If the upload succeeds and the job then fails (a timeout, say), a rerun takes the already-published skip (AC 10). The accepted cost, already in the requirements, is that the skip can't tell our upload from anyone else's.

### Well-Architected check

The change adds a new public interface (a reusable workflow) and an irreversible external dependency, so it's architecturally significant.

- **Security — a long-lived credential, accepted, not traded.** The Gallery has no OIDC trusted publishing ([PowerShellGallery#353](https://github.com/PowerShell/PowerShellGallery/issues/353)), so a stored key is the only option. Mitigations: one key per package, push-only scope, the key only in one step's `env:`, `contents: read` only, an optional environment with reviewers, and `verify-asset` on immutable releases as a second control on what gets uploaded. When the Gallery adds OIDC, only the credential source changes.
- **Operational Excellence — key expiry surfaces at release time.** A key lasts at most 365 days; when it lapses, the next release's publish job fails, possibly months after the expiry. The Gallery's ten-day warning email is the only early signal. Accepted: the failure is loud and the fix is a rotation plus a rerun. The consumer guide makes rotation a recurring task (AC 23).
- **Reliability — no re-publish after 30 days.** A rerun is limited to 30 days, and there's no manual entry point (out of scope). A Gallery outage lasting longer, or a key that lapses unnoticed, means cutting a new patch release. Deliberately traded for a smaller surface: one entry point, one set of guards. Blast radius: only consumers that call the workflow, only on a tag push; `release.yml` is untouched.
- **Performance Efficiency:** n/a, one short job per release.
- **Cost Optimization:** n/a, minutes per release.
- **Sustainability:** n/a.

### ADR check

One candidate: **the GitHub release is the source of truth for every published copy of a consumer's module, and the reversible publish (GitHub) always runs before the irreversible one (Gallery).** It constrains how any future distribution channel is added, not just this workflow, which is the cross-cutting, durable kind of decision the spec workflow promotes to an ADR rather than leaving in a spec. Accepted 2026-11-28: ADR-0009, written alongside the implementation.

Everything else here is feature-local.
