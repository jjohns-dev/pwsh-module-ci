# License and Gallery checks — tasks

- **Tracking:** [#105](https://github.com/jjohns-dev/pwsh-module-ci/issues/105)
- **Requirements and design:** the body of #105, which records every decision, the fleet evidence, the rule and the rejected alternatives. This spec is tasks-only by decision (2026-11-29): a separate requirements and design would restate the issue.
- **Status:** Draft — 2026-11-29

Ships as `v2.5.0`: a minor under ADR-0002 (no call changes; the copyright check turns not-broken repos red, which is not breaking). Tasks run in order and leave the branch green. Anything that writes outside this clone is marked **[approval]**.

**Rollout order, and why it differs from `v2.1.0`'s.** The shared test minimum moved `v2` first and let consumers go red until each cleanup PR landed. Here the fixes (a manifest line, a LICENSE holder) pass under the current harness, so the cleanup PRs land **before** `v2` moves, and no consumer has a red window. The red direction is proven on a pinned, unmerged PR instead (D2).

## B. Implement (this branch, `feat/license-and-gallery-checks`; spec and code in one PR)

- [ ] **B1. `GalleryReadiness` setting.** Add a boolean `GalleryReadiness` key to `Get-HarnessSetting` (default `$false`), following `PesterStrictMode`'s case, and add it to the allowed-keys message.
  - *Verify:* `Harness.Tests.ps1` cases: absent → `$false`; `$true` accepted; a non-boolean fails with its own message; the unknown-key message lists it.
- [ ] **B2. Load the Gallery suite only when opted in.** `Get-HarnessSharedContainer` takes the setting and leaves out `gallery.tests.ps1` unless it is `$true`; every other suite is still loaded for every repo. The `Test` task passes `$HarnessSettings.GalleryReadiness`.
  - *Verify:* `Harness.Tests.ps1`: without the key, the containers are exactly today's four suites; with it, five; a `HarnessTasks.Tests.ps1` run with the key off reports no Gallery test at all (not skipped: absent), and with it on runs them.
- [ ] **B3. `Build/SharedTests/gallery.tests.ps1`.** Two assertions on the source manifest's `PrivateData.PSData`: `Tags` present and non-empty; `LicenseUri` present. Same `param (ProjectPath, ModuleName)` shape as the manifest suite.
  - *Verify:* `SharedTests.Tests.ps1` runs it lenient and strict against fixtures that each fail an exact set: no `Tags`; empty `Tags`; no `LicenseUri`; both present (fails nothing). Its "fails every one of its tests in at least one case" check passes.
- [ ] **B4. Copyright assertions in `manifest.tests.ps1`** (every repo), per #105's rule:
  - no `LICENSE` at the project root → fail, "No LICENSE file at the repo root.";
  - `LICENSE` not starting with `MIT License` → skip, with the reason in the result;
  - MIT: `Copyright` must not contain "All rights reserved", and its holder (the text after the year) must equal the holder on the LICENSE's `Copyright (c) <years> <holder>` line. The year is not compared.
  - *Verify:* `SharedTests.Tests.ps1` fixtures, lenient and strict: no LICENSE (fails); non-MIT (skipped, fails nothing); "All rights reserved" (fails rule 1); holder `Justin` vs `Justin Johns` (fails rule 2); year range `2018-2026` vs `2021` with the same holder (fails nothing); `Justin Johns and contributors` on both sides (fails nothing); the recommended wording (fails nothing). Every existing fixture gains a matching `LICENSE`, so no current case changes its expected failures.
- [ ] **B5. Mutation pass.** For each new guard (B1's type check, B2's exclusion, each B3 assertion, each B4 rule and the no-LICENSE and non-MIT branches), a scripted mutation restored in a `finally` turns only its own cases red.
  - *Verify:* a table of mutation → cases that went red, recorded here.
- [ ] **B6. Docs.** Consumer guide: the `GalleryReadiness` row in the `harness.psd1` table; the Gallery section (set the key in the same PR as the `publish` job, and only once the repo runs a release that knows it — an older harness fails on the unknown key; re-derive `min-tests`); *Shared tests* lists the copyright rule, the recommended wording `(c) <year or years> <holder>. Licensed under the MIT License.`, and the LICENSE requirements. AGENTS.md: the shared-suite description and `SharedTests.Tests.ps1` coverage. README: the shared-checks sentence.
  - *Verify:* each item in this task found by a read-through; links resolve.
- [ ] **B7. Full local run.** `pwsh -File tests/Invoke-VerificationTest.ps1`.
  - *Verify:* exits 0; the count is 347 plus the cases added in B1–B4.
- [ ] **B8. PR and merge.** Push, open the PR with the ADR-0002 classification against the nine consumers, wait for green, merge. **[approval]**
  - *Verify:* `actionlint` and `verify Pester result step` green on ubuntu and windows; `templates/Build/build.ps1` unchanged (the shim is fleet-identical).

## C. Release `v2.5.0` (tag only; `v2` does not move yet)

- [ ] **C1.** Cut annotated `v2.5.0` on the merge commit and its GitHub release, notes from `v2.4.0`. **[approval]**
  - *Verify:* `v2.5.0^{commit}` is the merge commit; the release is immutable; `v2` unchanged.

## D. Prove both directions on pinned, unmerged PRs

- [ ] **D1. Green.** A PR in SecurityTools (already `Licensed under the MIT License`, holder matching its LICENSE) repointing `ci.yml` to `@v2.5.0`, nothing else. **[approval]**
  - *Verify:* every leg green; the copyright test ran and passed (not skipped) in its JUnit result. Closed without merging.
- [ ] **D2. Red.** The same in PS.GHOps (`All rights reserved`, holder matching), before its cleanup. **[approval]**
  - *Verify:* `validate` red, failing exactly the copyright test, with a message naming "All rights reserved"; no other test fails. Closed without merging.
- [ ] **D3. Opt-in.** A PR in PS.YNAB pinning `ci.yml` to `@v2.5.0` and adding `Build/harness.psd1` with `GalleryReadiness = $true`. **[approval]**
  - *Verify:* the Gallery suite's two tests run and pass; the run without the key (D1) showed none. Closed without merging; the real opt-in is F2.

## E. Cleanup, one PR per repo, on `@v2` (passes the current harness)

Each PR is green on the current harness, labelled per that repo's release categories, and touches only the files named. **[approval]** per PR.

- [ ] **E1.** PS.Log — manifest `Copyright`; LICENSE holder `Justin` → `Justin Johns` (approved 2026-11-29).
- [ ] **E2.** PS.GHOps — manifest `Copyright`.
- [ ] **E3.** PS.GitHub — manifest `Copyright`.
- [ ] **E4.** PS.SSL — manifest `Copyright`; LICENSE holder.
- [ ] **E5.** AWSAutomation — manifest `Copyright`; LICENSE holder.
- [ ] **E6.** PS.YNAB — manifest `Copyright`.
- [ ] **E7.** joplin-mcp-pwsh — manifest `Copyright`.
  - *Verify (all):* the PR's own run green on the current harness. Then, in the repo's local clone at the merged `main`, with `.github/workflows/ci.yml` temporarily repointed to `@v2.5.0` (the shim reads the harness version from that line; the edit is reverted, never committed), `./Build/build.ps1 -ResolveDependency -TaskList Init` then `-TaskList CombineFunctionsAndStage, Test` passes, with the copyright test executed. SecurityTools and ArcGISEnterprise need no change; D1 covers SecurityTools, and ArcGISEnterprise gets the same local run.

## F. Roll out

- [ ] **F1. Move `v2` to `v2.5.0`.** Only after E1–E7 are merged. **[approval]** (admin-only tag)
  - *Verify:* `refs/tags/v2^{}` is the `v2.5.0` commit; a rerun of one consumer's `ci` run (PS.GHOps) is green through `v2`, with the copyright test executed.
- [ ] **F2. PS.YNAB opts in and releases `v0.3.2`.** One PR: `Build/harness.psd1` with `GalleryReadiness = $true`, the `min-tests` floor re-derived from that run's executed count per its AGENTS.md, and `ModuleVersion` 0.3.2. Merge, then push the signed `v0.3.2` tag. **[approval]** (PR, then tag)
  - *Verify:* `publish` uploads 0.3.2 through `publish-gallery.yml@v2` (the first unpinned publish); the Gallery shows the corrected Copyright for 0.3.2.
- [ ] **F3. Close out.** Tick these tasks, mark this spec complete, close #105 with links to the PR, the proof PRs and the cleanup PRs, and note in #106 that PS.GitHub's adoption also sets `GalleryReadiness`. **[approval]**
  - *Verify:* #105 closed; every box here checked.
