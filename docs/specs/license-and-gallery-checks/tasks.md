# License and Gallery checks — tasks

- **Tracking:** [#105](https://github.com/jjohns-dev/pwsh-module-ci/issues/105)
- **Requirements and design:** the body of #105, which records every decision, the fleet evidence, the rule and the rejected alternatives. This spec is tasks-only by decision (2026-11-29): a separate requirements and design would restate the issue.
- **Status:** Draft — 2026-11-29

Ships as `v2.5.0`: a minor under ADR-0002 (no call changes; the copyright check turns not-broken repos red, which is not breaking). Tasks run in order and leave the branch green. Anything that writes outside this clone is marked **[approval]**.

**Rollout, decided 2026-11-29.** `v2` moves as soon as `v2.5.0` is cut, and there are no cleanup PRs: each consumer that fails the copyright check is red until its own next PR carries the fix. A wrong check is fixed forward with `v2.5.1`. This departs, at the maintainer's direction, from AGENTS.md's rule to pin consumers to the immutable `vX.Y.Z` before moving the major tag. Consequences accepted: a red repo's next PR of any kind (a Dependabot bump included) cannot merge until it includes the fix, and neither can a release, since `release.yml` runs the same tests. So the failure messages must say exactly what to change.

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
  - Every failure message names the fix, because a repo meets it in an unrelated PR: rule 1 quotes the recommended wording; rule 2 prints both holders and says to make the manifest or the LICENSE match.
  - *Verify:* `SharedTests.Tests.ps1` fixtures, lenient and strict: no LICENSE (fails); non-MIT (skipped, fails nothing); "All rights reserved" (fails rule 1); holder `Justin` vs `Justin Johns` (fails rule 2); year range `2018-2026` vs `2021` with the same holder (fails nothing); `Justin Johns and contributors` on both sides (fails nothing); the recommended wording (fails nothing). Every existing fixture gains a matching `LICENSE`, so no current case changes its expected failures.
- [ ] **B5. Mutation pass.** For each new guard (B1's type check, B2's exclusion, each B3 assertion, each B4 rule and the no-LICENSE and non-MIT branches), a scripted mutation restored in a `finally` turns only its own cases red.
  - *Verify:* a table of mutation → cases that went red, recorded here.
- [ ] **B6. Docs.** Consumer guide: the `GalleryReadiness` row in the `harness.psd1` table; the Gallery section (set the key in the same PR as the `publish` job, and only once the repo runs a release that knows it — an older harness fails on the unknown key; re-derive `min-tests`); *Shared tests* lists the copyright rule, the recommended wording `(c) <year or years> <holder>. Licensed under the MIT License.`, and the LICENSE requirements. AGENTS.md: the shared-suite description and `SharedTests.Tests.ps1` coverage. README: the shared-checks sentence.
  - *Verify:* each item in this task found by a read-through; links resolve.
- [ ] **B7. Full local run.** `pwsh -File tests/Invoke-VerificationTest.ps1`.
  - *Verify:* exits 0; the count is 347 plus the cases added in B1–B4.
- [ ] **B8. PR and merge.** Push, open the PR with the ADR-0002 classification against the nine consumers, wait for green, merge. **[approval]**
  - *Verify:* `actionlint` and `verify Pester result step` green on ubuntu and windows; `templates/Build/build.ps1` unchanged (the shim is fleet-identical).

## C. Release `v2.5.0` and move `v2`

- [ ] **C1.** Cut annotated `v2.5.0` on the merge commit and its GitHub release, notes from `v2.4.0`. **[approval]**
  - *Verify:* `v2.5.0^{commit}` is the merge commit; the release is immutable.
- [ ] **C2. Move `v2` to `v2.5.0`.** Straight after C1. **[approval]** (admin-only tag)
  - *Verify:* `refs/tags/v2^{}` is the `v2.5.0` commit.

## D. Confirm both directions on the fleet

- [ ] **D1. Green.** Rerun the latest `ci` run on `main` in SecurityTools and in ArcGISEnterprise, which already match their LICENSE. **[approval]** (reruns)
  - *Verify:* both green through `v2`; the copyright test executed and passed, not skipped, in the JUnit result.
- [ ] **D2. Red.** Rerun the latest `ci` run on `main` in PS.GHOps (`All rights reserved`, holder matching) and PS.Log (both rules). **[approval]** (reruns)
  - *Verify:* `validate` red, failing exactly the copyright test(s) and nothing else, with messages that name the fix. If any of D1 or D2 is wrong, fix forward with `v2.5.1`.

## E. PS.YNAB, its own next PR

- [ ] **E1. Opt in and release `v0.3.2`.** One PR: the manifest `Copyright` fix, `Build/harness.psd1` with `GalleryReadiness = $true`, the `min-tests` floor re-derived from that run's executed count per its AGENTS.md, and `ModuleVersion` 0.3.2. Merge, then push the signed `v0.3.2` tag. **[approval]** (PR, then tag)
  - *Verify:* the PR run executes the Gallery suite and the copyright test, and is green; `publish` uploads 0.3.2 through `publish-gallery.yml@v2`, the first unpinned publish; the Gallery shows the corrected Copyright for 0.3.2.

## F. Close out

- [ ] **F1.** Tick these tasks, mark this spec complete, close #105 with links to the PR, the reruns and PS.YNAB's release, and list the repos still red and what each needs (manifest line; LICENSE holder for PS.Log, PS.SSL, AWSAutomation). Note in #106 that PS.GitHub's adoption also sets `GalleryReadiness`. **[approval]**
  - *Verify:* #105 closed; every box here checked.
