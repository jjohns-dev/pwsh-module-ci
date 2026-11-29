# Publish to the PowerShell Gallery — tasks

- **Tracking:** [#98](https://github.com/jjohns-dev/pwsh-module-ci/issues/98)
- **Requirements:** [requirements.md](requirements.md) · **Design:** [design.md](design.md) (both approved 2026-11-28)
- **Status:** Complete — 2026-11-29 (approved 2026-11-28, single branch, see B)

Tasks run in order. Each one leaves the branch green: the suite passes after every task in part B. Part A (a separate spec PR) was dropped on approval. Anything that writes outside this clone (push, PR, merge, tag, release, a consumer PR, a ruleset, a secret, the Gallery) is marked **[approval]** and waits for an explicit go-ahead at that point, per the org-write rule.

## B. Implement

All work, the spec included, lands in one PR from the branch `docs/spec-publish-gallery` (decided 2026-11-28: a separate spec PR, as in #89/#90, buys nothing here).

- [x] **B1. Workflow skeleton.** Add `.github/workflows/publish-gallery.yml` as in the design: `on.workflow_call` with the `environment` input and the required `PSGALLERY_API_KEY` secret, `permissions: {}`, the `PSRESOURCEGET_VERSION` pin, the `publish` job with its `if:`, `environment:`, `contents: read`, the install step, and a `Publish the module` step (`id: publish`) whose body so far only sets `$ErrorActionPreference` and exits 0. *(AC 1, 8, 13, 15, 16, 18)*
  - *Verify:* `ConvertFrom-Yaml` parses it; `Invoke-VerificationTest.ps1` still green (no existing case picks the file up).
- [x] **B2. Structure tests.** Add `Describe 'publish-gallery.yml'` to `tests/Workflows.Tests.ps1` with the design's structure cases. *(AC 20)*
  - *Verify:* green; then, for each case, a scripted mutation of the YAML (restored in a `finally`, per AGENTS.md) turns that case red.
- [x] **B3. Suite scaffold.** Add `tests/PublishGallery.Tests.ps1`: body extraction by id, the stub prelude (`gh`, `Find-PSResource`, `Install-PSResource`, `Publish-PSResource`, each recording calls to `TestDrive:`), and the fixture builder (module, zip, variants). No guard cases yet; the end-to-end happy-path case arrives with B9. *(AC 19)*
  - *Verify:* the fixture builder produces `Fixture-v1.2.3.zip` whose expanded tree holds `Fixture/Fixture.psd1`; Pester discovers the file with no errors.
- [x] **B4. Key and tag** (steps 1–2). Cases: empty key fails; `v1.2` fails; `v1.2.3-beta1` notices and exits 0 with no `gh` call; `v1.2.3` proceeds. *(AC 9, 11, 13)*
  - *Verify:* the new cases green, both directions.
- [x] **B5. Release, asset, integrity** (steps 3–5). Cases: no release fails; zero and two matching assets fail and list the names; one matching asset beside a non-matching one proceeds; immutable with `verify-asset` exiting 1 fails; immutable with it passing proceeds; mutable notices and proceeds. *(AC 5, 6)*
  - *Verify:* green, both directions; the stubbed `gh` calls record the exact `release view` / `download` / `verify-asset` arguments.
- [x] **B6. Manifest** (step 6). Cases: missing `Fixture/Fixture.psd1` fails with the expected path; `ModuleVersion` 1.2.4 under `v1.2.3` fails printing both; a declared `Prerelease` fails; a correct manifest proceeds. *(AC 7, 11, 12)*
  - *Verify:* green, both directions.
- [x] **B7. Already published** (step 7). Cases: found → notice, exit 0, no install or publish call; `PackageNotFound` → proceeds; any other error fails. *(AC 10)*
  - *Verify:* green, both directions.
- [x] **B8. `RequiredModules`** (step 8). Cases: none → no install call; a string and a `ModuleVersion` entry → installed with no `-Version`; a `RequiredVersion` entry → a bare `-Version` exact pin; a `MaximumVersion` entry, alone or with `ModuleVersion`, fails with nothing installed; an install that throws fails; a drift test requires the step and the harness's `Get-HarnessDependency` to agree on the same manifest. *(AC 4; ADR-0008)* *Corrected 2026-11-28 and re-approved: the first version mapped entries to NuGet ranges, against ADR-0008; see the design.*
  - *Verify:* green, both directions; the recorded `-Version` values match exactly; mutating the rule in the step alone, or in the harness alone, turns the drift test red.
- [x] **B9. Publish** (step 9) and the smoke case. Cases: the happy path calls `Publish-PSResource` once with `-Repository PSGallery`, the expanded module path and the key, and never with `-SkipDependenciesCheck` or `-SkipModuleManifestValidate`; a publish that throws fails with its message. *(AC 14)*
  - *Verify:* green, both directions.
- [x] **B10. Mutation pass over the guards.** For each guard in steps 1–7, a scripted mutation that deletes it (restored in a `finally`) turns its must-fail case red, and no other case. *(AC 19; AGENTS.md "a check that never fires looks identical to a check that passes")*
  - *Verify:* a table of guard → case that went red, pasted in the PR.
  - *Result, 2026-11-28:* every mutation turned only its own cases red; the workflow was restored byte-for-byte after each.

    | Mutation (step) | Cases that went red |
    | --------------- | ------------------- |
    | key check removed (1) | the 3 empty / whitespace / unset key cases |
    | prerelease-tag skip removed (2) | prerelease tag skips with a notice |
    | tag-format check removed (2) | the 3 non-vX.Y.Z tag cases |
    | missing-release check removed (3) | no GitHub release |
    | asset-count check removed (4) | no asset matches; two assets match |
    | verify-asset failure removed (5) | immutable asset fails attestation |
    | missing-manifest check removed (6) | zip has no manifest |
    | version check removed (6) | ModuleVersion does not match the tag |
    | manifest-Prerelease check removed (6) | manifest declares Prerelease |
    | already-published skip removed (7) | already on the Gallery skips |
    | lookup-error check removed (7) | Gallery lookup errors |
    | install-failure exit removed (8) | entry cannot be installed |
    | `ModuleVersion` pinned as `[v,)` in the step (8, re-run after the correction) | installs Minimum at latest; agrees with the harness |
    | `MaximumVersion` accepted in the step (8, re-run) | the 2 MaximumVersion cases; the 2 harness-agreement refusals |
    | `ModuleVersion` pinned in `Get-HarnessDependency` only (harness side) | agrees with the harness, and nothing else |
    | publish-failure exit removed (9) | Publish-PSResource rejects the package |
    | `-SkipDependenciesCheck` added (9) | never skips the dependency check |
- [x] **B11. ADR-0009.** Committed as `Proposed`; B15 flips it to `Accepted` before merge. `docs/adr/0009-github-release-is-the-source-of-truth.md`, Nygard format, via the `adr` skill: the release is the source of truth for every published copy; the reversible publish runs before the irreversible one; negative consequences from the design's Well-Architected check (no re-publish after 30 days, long-lived key).
  - *Verify:* the five sections present; it links the spec and #98.
- [x] **B12. Docs.** `AGENTS.md` (layout row, "three" → "four" reusable workflows, the new suite in *Validating a change*), `README.md` (workflows list), `docs/consumer-guide.md` (caller job, secret as a repository or environment secret, the environment input, key scope "Push new or update packages" for one package, 365-day rotation, prerelease tags not published, immutable releases recommended). *(AC 23)*
  - *Verify:* every AC 23 item found in the guide by a read-through against the list; links resolve.
- [x] **B13. Full local run.** `pwsh -File tests/Invoke-VerificationTest.ps1` on macOS.
  - *Verify:* exits 0; the passed count rises by the number of cases added in B2–B9.
  - *Result, 2026-11-28:* exit 0, 347 passed (baseline 303, plus 10 structure and 34 step cases).
- [x] **B14. PR.** [#103](https://github.com/jjohns-dev/pwsh-module-ci/pull/103); `actionlint` green, 347 passed on ubuntu and on windows, `release.yml` diff empty. Push the branch, open the PR (spec and implementation together), record the ADR-0002 minor classification against the nine consumers (no input or job removed or renamed; `release.yml` byte-identical). **[approval]** *(AC 2, 3, 22)*
  - *Verify:* `actionlint` green (AC 22); `verify Pester result step` green on ubuntu and windows; `git diff origin/main -- .github/workflows/release.yml` empty.
- [x] **B15. Merge.** First push a commit changing ADR-0009's Status from `Proposed` to `Accepted`, dated that day, once the PR review agrees (the `adr` skill: acceptance happens before merge). **[approval]**
  - *Verify:* ADR-0009 reads `Accepted — <date>` on `main`; `main` carries the change; the branch is deleted.

## C. Release `v2.4.0` (tag only; `v2` does not move yet)

- [x] **C1.** Cut the annotated `v2.4.0` on the merge commit, and a GitHub release with notes from the PRs since `v2.3.0`. **[approval]** *Done 2026-11-29:* `v2.4.0^{commit}` is `4294b11`; [release](https://github.com/jjohns-dev/pwsh-module-ci/releases/tag/v2.4.0) immutable and Latest; `v2` unchanged at `cd626d1`.
  - *Verify:* `git rev-parse 'v2.4.0^{commit}'` is the merge commit; the release exists and is immutable; `v2` still resolves to its previous commit.

## D. Prove it on PS.YNAB `v0.3.1` (AC 21)

- [x] **D1. Key and secret (you).** Create a Gallery API key scoped to `PS.YNAB` with "Push new or update packages" and an expiry you choose; store it as the repository secret `PSGALLERY_API_KEY` in `jjohns-dev/PS.YNAB`. I never see the key.
  - *Verify:* `gh secret list -R jjohns-dev/PS.YNAB` lists `PSGALLERY_API_KEY` (name only).
- [x] **D2. Caller PR.** [PS.YNAB#35](https://github.com/jjohns-dev/PS.YNAB/pull/35). In PS.YNAB, add the `publish` job pinned to `publish-gallery.yml@v2.4.0`, and pin the `release` job to `release.yml@v2.4.0` for the same run. **[approval]**
  - *Verify (AC 21d):* on the PR run, `release` runs as a dry run and `publish / publish` shows **skipped**, not failed.
- [x] **D3. Merge it, then release `v0.3.1`.** Bump in [PS.YNAB#36](https://github.com/jjohns-dev/PS.YNAB/pull/36); signed tag `v0.3.1` on `e4a49c8`. Bump `ModuleVersion` to `0.3.1` by PS.YNAB's own process and push the `v0.3.1` tag. **[approval]**
  - *Verify (AC 21a–c):* the `publish` job succeeds; its log shows the tag read as `v0.3.1`, `verify-asset` succeeding, and the upload; `Find-PSResource PS.YNAB -Version 0.3.1 -Repository PSGallery` returns it (allowing for index lag).
- [x] **D4. Rerun only the publish job.** **[approval]**
  - *Verify (AC 21e):* the rerun succeeds with the `already published` notice and no upload attempt.
- [x] **D5. Record the result** in this spec (*Proof* section) and resolve the design's open risks: `environment: ''`, `verify-asset` under `contents: read`, the runner's `gh` version.
  - *Verify:* each risk marked confirmed or fixed, with the run URL.

If D2–D4 fail before the upload: fix on a new branch, cut `v2.4.1`, repoint PS.YNAB's pins, and repeat. A bad `vX.Y.Z` is never moved (AGENTS.md).

## E. Roll out

- [x] **E1. Move `v2` to `v2.4.0`.** Only after D4. **[approval]** (admin-only tag) *Done 2026-11-29:* `refs/tags/v2^{}` is `4294b11`; tag object `69c1664` (was `3ed112a`, on `v2.3.0`).
  - *Verify:* `git ls-remote origin 'refs/tags/v2^{}'` shows the `v2.4.0` commit.
- [x] **E2. Repoint PS.YNAB to `@v2`** for both jobs. **[approval]** [PS.YNAB#37](https://github.com/jjohns-dev/PS.YNAB/pull/37); its run resolved both workflows through `v2` at `69c1664`, `publish` skipped.
  - *Verify:* its PR run green, with `publish` skipped.
- [x] **E3. Close out #98.** Retitle the issue and update its body to match the spec (it still describes a step in `release.yml`), tick the acceptance criteria, link the spec, ADR-0009 and the proof run, then close it. **[approval]**
  - *Verify:* the issue is closed with every box checked.
- [x] **E4. Follow-ups.** [#105](https://github.com/jjohns-dev/pwsh-module-ci/issues/105) (harness Gallery-readiness checks), [#106](https://github.com/jjohns-dev/pwsh-module-ci/issues/106) (PS.GitHub adoption). Open, or confirm already open, the Gallery-readiness issue (harness checks) and a PS.GitHub adoption issue. **[approval]**
  - *Verify:* both issue links recorded here.

## Proof, 2026-11-29

PS.YNAB `v0.3.1`, both caller jobs pinned to `@v2.4.0` ([run 46206180352](https://github.com/jjohns-dev/PS.YNAB/actions/runs/46206180352)). PS.YNAB 0.3.1 is on the [PowerShell Gallery](https://www.powershellgallery.com/packages/PS.YNAB/0.3.1).

| AC 21 | Evidence | Result |
| ----- | -------- | ------ |
| (a) `github.ref` is the caller's tag | publish log: `TAG: v0.3.1`; the version check passed | confirmed |
| (b) the permissions read the release and its asset | `release view`, `download` and `verify-asset` succeeded under `contents: read` alone | confirmed |
| (c) the secret reaches the step | the upload was accepted: `Published PS.YNAB 0.3.1 to the PowerShell Gallery.`; `Find-PSResource` returns 0.3.1, published 00:24:59 UTC | confirmed |
| (d) skipped on `pull_request` | `publish / publish` skipped on [PS.YNAB#35](https://github.com/jjohns-dev/PS.YNAB/pull/35) and #36, with `release` a dry run (its GitHub release step skipped) | confirmed |
| (e) a rerun of only `publish` takes the already-published skip | attempt 2: `verify-asset` passed again, then `::notice::PS.YNAB 0.3.1 is already on the PowerShell Gallery; nothing to publish.`; the release job was not rerun (attempt 2 carries attempt 1's timestamps) | confirmed |

The order held: the GitHub release published at 00:24:44 UTC, the Gallery version at 00:24:59. `verify-asset` matched `sha256:343c012e…` against the immutable release's attestation; the asset digest is unchanged after the rerun.

The design's open risks:

- **`environment: ''` means no environment:** confirmed; the job ran with an empty `environment:` and no deployment.
- **`verify-asset` under `contents: read`:** confirmed; `attestations: read` is not needed.
- **The runner's `gh` has `verify-asset`:** confirmed on `ubuntu-latest`.
- **`RequiredModules`:** not exercised (PS.YNAB declares none); still covered by the suites and the drift test only, until AWSAutomation or SecurityTools adopts.
- **Caller-supplied `environment`:** not exercised; covered only by the reusable-workflow docs quoted in the requirements.
