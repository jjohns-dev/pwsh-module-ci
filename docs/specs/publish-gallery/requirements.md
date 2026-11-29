# Publish to the PowerShell Gallery — requirements

- **Tracking:** [#98](https://github.com/jjohns-dev/pwsh-module-ci/issues/98)
- **Decision record:** the [design direction](https://github.com/jjohns-dev/pwsh-module-ci/issues/98#issuecomment-7123031066), as amended by the [2026-11-26 review](https://github.com/jjohns-dev/pwsh-module-ci/issues/98#issuecomment-7201585426) and the [addendum](https://github.com/jjohns-dev/pwsh-module-ci/issues/98#issuecomment-7201681467). The review wins where it conflicts with the direction; this spec wins where it departs from both (see *Decisions*).
- **Status:** Complete — 2026-11-29; approved 2026-11-28; AC 4 and AC 21 amended 2026-11-28 (see *Decisions*)

## Problem

- `release.yml` builds the module artifact and cuts a GitHub release, but nothing in the shared workflows publishes to the PowerShell Gallery. A review of the consumers on 2026-11-23 found PS.GitHub and PS.YNAB ready to publish now and others worth publishing later. Without a shared path, each consumer that publishes needs its own publish job, its own action pins and its own guards, which is the duplication ADR-0001 exists to remove.
- A Gallery publish can't be undone: the Gallery "does not support permanent deletion of packages" and offers only unlisting, after which a version "remains downloadable by specifying its exact version" ([Gallery docs](https://learn.microsoft.com/en-us/powershell/gallery/how-to/publishing-packages/deleting-packages), checked 2026-11-28). A wrong version, a wrong build or a tag/manifest mismatch is permanent, so the guards have to run before the upload, not after it.
- `release.yml` reaches all nine consumers through `@v2`. Publishing must not change the release path of a consumer that does not publish.

## User stories

- As the maintainer, I want Gallery publishing defined once in this repo, so that pins, guards and fixes reach every publishing consumer without a PR per repo.
- As the maintainer of a consumer that does not publish, I want my release path untouched, so that a Gallery feature cannot turn my CI red or change what my release does.
- As the maintainer of a consumer that publishes, I want the Gallery package built from exactly the files attached to the GitHub release, which passed analysis and tests, so that what users install is what was tested and what the release shows.
- As the maintainer, I want every condition that would make a publish wrong (wrong ref, version mismatch, missing or ambiguous release asset, missing key) checked before upload, and each to fail with a message that names the problem.
- As the maintainer, I want a failed publish to be re-runnable on its own, without rebuilding and without touching the GitHub release.

## Acceptance criteria

### Shape and opt-in

1. THE repo SHALL add a reusable workflow `publish-gallery.yml` (`on: workflow_call` only). A consumer opts in by adding a caller job that runs after its `release.yml` job (`needs:`). Calling the workflow is the only opt-in; there is no input that turns publishing on or off.
2. `release.yml` SHALL NOT change. In particular it keeps exactly one step gated on `dry-run`, and `Workflows.Tests.ps1`'s "skips only the publishing step on a dry run" case stays valid unmodified.
3. THE release SHALL be a minor (`v2.x.0`) under ADR-0002: additive, no consumer has to change, no input or job any consumer depends on is removed or renamed. The PR SHALL record this against the nine consumers.

### What is published

4. THE workflow SHALL publish the module from the zip attached to the GitHub release for the run's tag. It SHALL NOT check out the consumer, check out the harness, install build tools or rebuild. It SHALL install the manifest's `RequiredModules` from the PowerShell Gallery, at the versions the manifest declares, and nothing else: `Publish-PSResource` validates the manifest with `Test-ModuleManifest`, which fails when a `RequiredModules` entry is not installed (measured 2026-11-28, PSResourceGet 1.3.1, even against a local file-share repository). *(Amended 2026-11-28; see Decisions.)* Runtime modules float (ADR-0008), so a second build could differ from the tested one. The `.nupkg` is produced by the publish tool from those files, so the guarantee is "same files", not "same bytes".
5. WHEN no GitHub release exists for the tag, THE workflow SHALL fail without uploading. That keeps the order GitHub release first, Gallery second: the reversible step runs first and the irreversible one last, however the caller wires `needs:` or `dry-run`. A caller that passes `dry-run: true` on a tag push gets no GitHub release, so the publish fails instead of going ahead.
6. THE workflow SHALL select exactly one `<Module>-v<version>.zip` asset from that release. WHEN there are zero or several such assets, THE workflow SHALL fail and name what it found.
7. THE workflow SHALL expand the zip and publish its `<Module>/` folder. WHEN `<Module>/<Module>.psd1` is missing, THE workflow SHALL fail and name the path it expected.

### Guards — skip

8. WHEN the run's `github.ref` is not a `refs/tags/v*` ref, THE publish job SHALL be skipped by its job-level `if:`, so a consumer's release caller on `pull_request` shows the job as skipped, not failed. This check SHALL NOT be written as a failing step.
9. WHEN the tag carries a prerelease suffix (`v<major>.<minor>.<patch>-<anything>`), THE workflow SHALL skip the upload, emit a `::notice` naming the tag and saying prerelease tags are not published, and succeed. Prereleases are not published by this release (Q1). The check runs as a step, not in the job `if:`, so the notice is visible in the run.
10. WHEN `<Module>` at the manifest's version already exists on the PowerShell Gallery, THE workflow SHALL skip the upload, emit a `::notice` naming the module and version, and succeed. Accepted cost: the skip can't tell our earlier upload from anyone else's.

### Guards — fail

Every check below runs as a step inside the job, after the AC 8 ref check and before any upload. A check that fails here SHALL NOT be turned into a job-level `if:`, which would make a real problem look like a quiet skip.

11. WHEN the tag does not equal `v` followed by the manifest's `ModuleVersion`, THE workflow SHALL fail and print both values.
12. WHEN the manifest declares `PrivateData.PSData.Prerelease`, THE workflow SHALL fail. Without this, a plain `v1.2.0` tag on a manifest carrying `Prerelease = 'beta1'` would publish `1.2.0-beta1`, passing AC 11.
13. WHEN the API key is empty, THE workflow SHALL fail before any upload attempt. The secret SHALL be declared by name under `on.workflow_call.secrets` with `required: true`, not taken through `secrets: inherit`. The empty check exists because `required: true` only checks that the caller passes the secret, and a secret that is passed but unset resolves to an empty string.
14. WHEN the publish tool rejects the package, for example over a `RequiredModules` entry missing from the Gallery, THE workflow SHALL fail with the tool's error. It SHALL NOT pass `-SkipDependenciesCheck` or `-SkipModuleManifestValidate`. `Publish-PSResource` checks by default "that all dependencies are present in the target repository" ([PSResourceGet docs](https://learn.microsoft.com/en-us/powershell/module/microsoft.powershell.psresourceget/publish-psresource), checked 2026-11-28).

### Secrets, environment and permissions

15. THE workflow SHALL accept an optional `environment` input and, when one is given, run the publish job in that environment, so a consumer can require a reviewer before upload. The caller still passes the secret by name; the reusable-workflow docs allow passing a secret by name "even if it only exists in the environment".
16. THE publish job SHALL run with the narrowest `permissions:` that let it read the tag's release and download its asset, with a comment naming what needs each scope. Expected `contents: read`; the design decides and the proof run (AC 21) confirms.
17. THE API key SHALL reach only the publish job. The job that runs the consumer's tests and build code SHALL NOT receive it.

### Tooling

18. THE publish tool SHALL be `Publish-PSResource` (`Microsoft.PowerShell.PSResourceGet`) at a pinned version, per ADR-0008's "build tools pinned". `Publish-Module` (PowerShellGet v2) SHALL NOT be used.

### Verification

19. EACH guard in AC 5–7 and 9–14 SHALL be covered by a Pester case in `tests/` that extracts the step body from the workflow YAML, as the existing workflow suites do. Each case SHALL assert a direction, and each must-fail case SHALL have a must-pass counterpart. Must-fail: no release, zero matching assets, several matching assets, missing manifest, tag/version mismatch, manifest declares `Prerelease`, empty key. Must-pass or skip: matching tag, already published (notice, exit 0), prerelease tag (notice, exit 0, no upload attempted).
20. `Workflows.Tests.ps1` SHALL assert the workflow's structure: `on: workflow_call` only, the AC 8 ref check in the job `if:`, the secret declared `required: true`, no `secrets: inherit` in the documented caller, every action pinned to a full SHA, and no checkout of the consumer or harness.
21. BEFORE `v2` moves, PS.YNAB's real `v0.3.1` release, with its caller pinned to the immutable `vX.Y.Z`, SHALL prove what the suites cannot (AGENTS.md: they cover neither `if:` nor `env:`): (a) `github.ref` in the called workflow is the caller's tag ref; (b) the AC 16 permissions are enough to read the release and download its asset; (c) the secret reaches the step; (d) the job is skipped on a PS.YNAB `pull_request` run; (e) re-running only the publish job after the upload reaches the same release asset and takes the AC 10 already-published skip. There is no separate proof run and no switch that redirects or suppresses the upload: `-WhatIf` returns without validating the manifest (measured 2026-11-28), and any redirect needs a consumer-facing input or a hard-coded repository name. Every guard is proven by the suites first, and the upload is the last step, so an orchestration fault fails before anything irreversible. `v0.3.0` cannot be the proof: its release is immutable, which locks the tag, and its run's caller has no publish job. *(Amended 2026-11-28; see Decisions.)*
22. `actionlint` (the pinned `1.7.12`) SHALL pass on the new workflow.

### Docs

23. `AGENTS.md` (layout table and the consumer description), `README.md` and `docs/consumer-guide.md` SHALL document the workflow. The guide SHALL cover the caller job (`needs:` on the release job, the secret passed by name), the optional environment, that prerelease tags are not published, storing the key as a repository or environment secret (not an organization secret, which can't reach joplin-mcp-pwsh under `johnsarie27`), one key per package scoped to that package's name with the "Push new or update packages" permission, and key rotation: a key lasts at most 365 days and its expiry can't be changed, so rotation is a recurring task.

## Scope

The workflow and its tests and docs, shipped as `v2.x.0`. Consumers adopt it one at a time in their own PRs; none has to.

## Out of scope

- **Prerelease publishing.** No consumer uses it (see *Verified*); adding it later is additive, a minor. It would also need `release.yml` and the harness to carry the suffix (zip name, GitHub prerelease flag), which AC 2 rules out here.
- **Gallery-readiness checks in the harness** (`Tags`, `LicenseUri`, `ProjectUri`, MIT-consistent `Copyright`, `RequiredModules` published). A separate issue and release, so `ci.yml` catches them before a tag is cut. AC 14 makes the publish fail on what the tool itself rejects in the meantime.
- **Adopting the workflow in any consumer** beyond the first real publish after AC 21. PS.GitHub and PS.YNAB are the first candidates; joplin-mcp-pwsh (module `JoplinMcp`) has not been assessed.
- **A manual-trigger entry point** to re-publish a release after the 30-day rerun window. Taking the zip from the release asset (AC 4) makes one possible later; it is not built here.
- **Unlisting, deprecation or any Gallery management** after publish.
- **Any post-publish check against the Gallery.** It would need a retry for index lag (unverified), for little gain.

## Verified for this draft, 2026-11-28

- **Gallery versions can't be deleted, only unlisted** — Gallery docs, quoted under *Problem*.
- **`Publish-PSResource` checks dependencies against the target repository by default**, and `-SkipDependenciesCheck` bypasses that — PSResourceGet docs. The docs do not say whether the check reads `RequiredModules` only or also `NestedModules` / `ExternalModuleDependencies`; unverified.
- **`github` context in a called workflow:** "the `github` context is always associated with the caller workflow" ([reusing workflow configurations](https://docs.github.com/en/actions/reference/workflows-and-actions/reusing-workflow-configurations)). AC 21(a) still proves it end to end.
- **Rerun window and retention:** a run can be re-run "up to 30 days after its initial run", with the same `GITHUB_SHA` and `GITHUB_REF` ([re-running workflows](https://docs.github.com/en/actions/how-tos/manage-workflow-runs/re-run-workflows-and-jobs)). Artifacts and logs are kept 90 days by default, configurable up to 90 for public repos ([retention docs](https://docs.github.com/en/organizations/managing-organization-settings/configuring-the-retention-period-for-github-actions-artifacts-and-logs-in-your-organization)). The docs don't say whether a "re-run failed jobs" attempt can download artifacts from an earlier attempt, which is one reason AC 4 uses the release asset.
- **Gallery prerelease format:** `ModuleVersion` stays three-part and the suffix goes in `PSData.Prerelease`; SemVer 1.0 only, `[0-9A-Za-z-]`, no `.` or `+` ([prerelease docs](https://learn.microsoft.com/en-us/powershell/gallery/concepts/module-prerelease-support)).
- **Fleet use of prereleases:** none. On origin, 2026-11-28: no `Prerelease` line in any of the nine consumer manifests, and no `v<x>.<y>.<z>-*` tag among their 181 tags.
- **Zip naming:** `CreateBuildArtifact` names the zip `'{0}-v{1}.zip' -f $ModuleName, (Test-ModuleManifest).Version` ([build.psake.ps1:215-216](../../../Build/build.psake.ps1#L215-L216)). `.Version` is a `System.Version`, so the name never carries a prerelease suffix. `release.yml` attaches `Artifacts/*.zip` to the GitHub release, so that same file is the release asset AC 6 selects.

- **Gallery API keys:** scoped to specific packages or a glob pattern, with separate "Push new packages" and "Push new or update packages" permissions. Every key expires after 1, 90, 180, 270 or 365 days (the default); no key can be created without an expiry, the expiry can't be changed afterwards, and the Gallery emails the account holder ten days before expiry ([Managing API keys](https://learn.microsoft.com/en-us/powershell/gallery/how-to/managing-profile/creating-apikeys)).
- **No OIDC trusted publishing on the Gallery:** the request, [PowerShell/PowerShellGallery#353](https://github.com/PowerShell/PowerShellGallery/issues/353), is open with no comments. So a stored API key is the only option; if OIDC arrives, only the credential step changes.

Still unverified, left to the design or the proof run: the exact `permissions:` needed to read a release and download its asset, and Gallery index lag.

## Decisions, 2026-11-28

- **Q1 — Prerelease tags: not published** (AC 9, AC 12; out of scope above). A prerelease tag skips with a `::notice` rather than failing, because a deliberate prerelease tag is not a misconfiguration. A manifest that declares `Prerelease` still fails (AC 12), because that one is.
- **Q2 — The order guard: kept** (AC 5). It makes "GitHub release first" structural instead of a caller convention, and closes the dry-run-on-a-tag gap. No `dry-run` input on `publish-gallery.yml`.
- **Q3 — Nothing goes on the Gallery that isn't a real release** (AC 21). *Superseded the same day:* the original plan (a local file-share repository, falling back to `-WhatIf`) needed a switch the workflow can't receive without a consumer-facing input, and `-WhatIf` proved nothing. The proof is PS.YNAB's real `v0.3.1` release.
- **Amendment — `RequiredModules` are installed** (AC 4). Found while designing: manifest validation needs them installed. The alternative, recording that modules with `RequiredModules` can't publish yet, would block AWSAutomation and SecurityTools, the two consumers that declare them (`ImportExcel` among others, on origin 2026-11-28). PS.YNAB declares none, so AC 21 does not exercise this path; the suites do.
- **Q4 — Source: the GitHub release asset, not the run artifact** (AC 4, AC 6). This departs from the issue's lean and makes the review's "keep `artifact-name` on both jobs" moot. Reasons: AC 5 already reads the release, so the release is the single source of truth; callers need no `artifact-name`; a rerun doesn't depend on artifacts from an earlier attempt; and a later re-publish entry point becomes possible. Cost: on a repo without immutable releases, the asset could be replaced by someone with write access between the two jobs. With immutable releases, as PS.YNAB uses, assets are "protected from modification or deletion" once published ([immutable releases](https://docs.github.com/en/code-security/supply-chain-security/understanding-your-software-supply-chain/immutable-releases)), so the cost disappears.
