# License and Gallery checks — tasks

- **Tracking:** [#105](https://github.com/jjohns-dev/pwsh-module-ci/issues/105)
- **Requirements and design:** the body of #105, which records every decision, the fleet evidence, the rule and the rejected alternatives. This spec is tasks-only by decision (2026-11-29): a separate requirements and design would restate the issue.
- **Status:** Complete — 2026-11-29 (approved 2026-11-29)

Ships as `v2.5.0`: a minor under ADR-0002 (no call changes; the copyright check turns not-broken repos red, which is not breaking). Tasks run in order and leave the branch green. Anything that writes outside this clone is marked **[approval]**.

**Rollout, decided 2026-11-29.** `v2` moves as soon as `v2.5.0` is cut, and D then proves the release on SecurityTools (green), PS.GHOps (red, then fixed) and PS.YNAB (opt-in, then fixed and released) through `@v2` itself. There are no other cleanup PRs: each other consumer that fails the copyright check is red until its own next PR carries the fix. A wrong check is fixed forward with `v2.5.1`. This departs, at the maintainer's direction and as a one-off (AGENTS.md is unchanged), from AGENTS.md's rule to pin consumers to the immutable `vX.Y.Z` before moving the major tag. Consequences accepted: a red repo's next PR of any kind (a Dependabot bump included) cannot merge until it includes the fix, and neither can a release, since `release.yml` runs the same tests. So the failure messages must say exactly what to change.

## B. Implement (this branch, `feat/license-and-gallery-checks`; spec and code in one PR)

- [x] **B1. `GalleryReadiness` setting.** Add a boolean `GalleryReadiness` key to `Get-HarnessSetting` (default `$false`), following `PesterStrictMode`'s case, and add it to the allowed-keys message.
  - *Verify:* `Harness.Tests.ps1` cases: absent → `$false`; `$true` accepted; a non-boolean fails with its own message; the unknown-key message lists it.
- [x] **B2. Load the Gallery suite only when opted in.** `Get-HarnessSharedContainer` takes the setting and leaves out `gallery.tests.ps1` unless it is `$true`; every other suite is still loaded for every repo. The `Test` task passes `$HarnessSettings.GalleryReadiness`.
  - *Verify:* `Harness.Tests.ps1`: without the key, the containers are exactly today's four suites; with it, five; a `HarnessTasks.Tests.ps1` run with the key off reports no Gallery test at all (not skipped: absent), and with it on runs them.
- [x] **B3. `Build/SharedTests/gallery.tests.ps1`.** Two assertions on the source manifest's `PrivateData.PSData`: `Tags` present and non-empty; `LicenseUri` present. Same `param (ProjectPath, ModuleName)` shape as the manifest suite.
  - *Verify:* `SharedTests.Tests.ps1` runs it lenient and strict against fixtures that each fail an exact set: no `Tags`; empty `Tags`; no `LicenseUri`; both present (fails nothing). Its "fails every one of its tests in at least one case" check passes.
- [x] **B4. Copyright assertions in `manifest.tests.ps1`** (every repo), per #105's rule:
  - no `LICENSE` at the project root → fail, "No LICENSE file at the repo root.";
  - `LICENSE` not starting with `MIT License` → skip, with the reason in the result;
  - MIT: `Copyright` must not contain "All rights reserved", and its holder (the text after the year) must equal the holder on the LICENSE's `Copyright (c) <years> <holder>` line. The year is not compared.
  - Every failure message names the fix, because a repo meets it in an unrelated PR: rule 1 quotes the recommended wording; rule 2 prints both holders and says to make the manifest or the LICENSE match.
  - *Verify:* `SharedTests.Tests.ps1` fixtures, lenient and strict: no LICENSE (fails); non-MIT (skipped, fails nothing); "All rights reserved" (fails rule 1); holder `Justin` vs `Justin Johns` (fails rule 2); year range `2018-2026` vs `2021` with the same holder (fails nothing); `Justin Johns and contributors` on both sides (fails nothing); the recommended wording (fails nothing). Every existing fixture gains a matching `LICENSE`, so no current case changes its expected failures.
- [x] **B5. Mutation pass.** For each new guard (B1's type check, B2's exclusion, each B3 assertion, each B4 rule and the no-LICENSE and non-MIT branches), a scripted mutation restored in a `finally` turns only its own cases red.
  - *Verify:* a table of mutation → cases that went red, recorded here.
  - *Result, 2026-11-29:* every mutation is caught, the files restored byte-for-byte after each. Cases are in both lenient and strict mode unless noted.

    | Mutation | Cases that went red |
    | -------- | ------------------- |
    | `GalleryReadiness` type check removed (B1) | rejects a non-boolean `GalleryReadiness`; the same for `PesterStrictMode`, which shares the check |
    | opt-in exclusion removed (B2) | the default-suites and `$false` container cases, and every `Test` task count, since the extra suite then runs everywhere |
    | `Test` task drops the setting (B2) | the Gallery suite runs with the key; a Gallery defect fails once opted in |
    | `Tags` assertion removed (B3) | no, empty and whitespace-only `Tags`; no `PrivateData`; every-test-fails-somewhere |
    | `LicenseUri` assertion removed (B3) | no `LicenseUri`; no `PrivateData`; every-test-fails-somewhere |
    | LICENSE-exists assertion removed (B4) | no LICENSE file; every-test-fails-somewhere |
    | rule 1 removed (B4) | All rights reserved under MIT; both rules broken; every-test-fails-somewhere |
    | rule 2 removed (B4) | no Copyright; a holder that differs; both rules broken |
    | non-MIT skip removed (B4) | no LICENSE file; a non-MIT LICENSE |
    | MIT detection loosened (B4) | a non-MIT LICENSE |
    | year compared (B4) | 40 cases: every default fixture pairs `(c) fixture` with a dated LICENSE line, as most repos do |
    | no-copyright-line guard removed (B4) | an MIT LICENSE with no copyright line, once that case asserted the guard's message; at first nothing went red, because the holder comparison still failed on the empty holder, only with a misleading message |

    A first pass reported nothing red for B3 and B4 because a `Filter.FullName` cannot match `SharedTests.Tests.ps1`'s templated block names (`<Suite> (<Mode>)`), so every test ran and none was evaluated against its mutant; the table above is from unfiltered runs.
- [x] **B6. Docs.** Consumer guide: the `GalleryReadiness` row in the `harness.psd1` table; the Gallery section (set the key in the same PR as the `publish` job, and only once the repo runs a release that knows it — an older harness fails on the unknown key; re-derive `min-tests`); *Shared tests* lists the copyright rule, the recommended wording `(c) <year or years> <holder>. Licensed under the MIT License.`, and the LICENSE requirements. AGENTS.md: the shared-suite description and `SharedTests.Tests.ps1` coverage. README: the shared-checks sentence.
  - *Verify:* each item in this task found by a read-through; links resolve.
- [x] **B7. Full local run.** `pwsh -File tests/Invoke-VerificationTest.ps1`.
  - *Verify:* exits 0; the count is 347 plus the cases added in B1–B4.
  - *Result, 2026-11-29:* exit 0, 389 passed (347 plus 42).
- [x] **B8. PR and merge.** [#108](https://github.com/jjohns-dev/pwsh-module-ci/pull/108), merged as `33fbcca`; 389 passed on ubuntu and on windows. Push, open the PR with the ADR-0002 classification against the nine consumers, wait for green, merge. **[approval]**
  - *Verify:* `actionlint` and `verify Pester result step` green on ubuntu and windows; `templates/Build/build.ps1` unchanged (the shim is fleet-identical).

## C. Release `v2.5.0` and move `v2`

- [x] **C1.** *Done:* `v2.5.0` on `33fbcca`, [release](https://github.com/jjohns-dev/pwsh-module-ci/releases/tag/v2.5.0) immutable. Cut annotated `v2.5.0` on the merge commit and its GitHub release, notes from `v2.4.0`. **[approval]**
  - *Verify:* `v2.5.0^{commit}` is the merge commit; the release is immutable.
- [x] **C2. Move `v2` to `v2.5.0`.** *Done:* `refs/tags/v2^{}` is `33fbcca`, tag object `aed6ec7` (was `69c1664`, on `v2.4.0`). Straight after C1, before D, so D runs on what the fleet runs. **[approval]** (admin-only tag)
  - *Verify:* `refs/tags/v2^{}` is the `v2.5.0` commit.

## D. Prove on three repos through the moved `v2`, then fix them

No pins: `v2` already points at `v2.5.0`, so each run below exercises exactly what the fleet now runs. A problem found here is fixed forward with `v2.5.1` (cut, move `v2`, redo the step).

- [x] **D1. SecurityTools, green.** *Done:* rerun of run `45262643924` green on both legs through `aed6ec7`; on ubuntu the three copyright tests executed and passed, and no Gallery test appeared. Its windows leg runs only `WindowsOnly` tests, where the shared suites do not run, so they are absent there by design. Rerun its latest `ci` run on `main`; no change needed, since its manifest already matches its LICENSE. **[approval]** (rerun)
  - *Verify:* green on every leg; the copyright test executed and passed, not skipped, in the JUnit result; no Gallery test appears (no key).
- [x] **D2. PS.GHOps, red, then fixed.** *Done:* rerun of run `43970769807` red on both legs with exactly one failure, the All rights reserved test, its message quoting the recommended wording; fixed in [PS.GHOps#27](https://github.com/jjohns-dev/PS.GHOps/pull/27), green with that test passing (155 per leg). Rerun its latest `ci` run on `main`, then open its fix PR with the manifest `Copyright` line and merge it. **[approval]** (rerun, PR, merge)
  - *Verify:* the rerun is red, failing exactly the copyright test, with a message that quotes the recommended wording; the PR run is green.
- [x] **D3. PS.YNAB, opt-in proven, then fixed and released.** *Done:* [PS.YNAB#38](https://github.com/jjohns-dev/PS.YNAB/pull/38). First push (`3903e63`): 424 executed, both Gallery tests passed, only the All rights reserved test failed. Second push (`c5d3f42`): green, floor 409 → 414. Signed `v0.3.2` on `55c8f81`; [run 46226504110](https://github.com/jjohns-dev/PS.YNAB/actions/runs/46226504110) published 0.3.2 through `publish-gallery.yml@v2` after `verify-asset` passed, and the Gallery shows `(c) 2026 Justin Johns. Licensed under the MIT License.` One PR. First push: `Build/harness.psd1` with `GalleryReadiness = $true` and nothing else. Second push: the manifest `Copyright` fix, the `min-tests` floor re-derived from that run's executed count per its AGENTS.md, and `ModuleVersion` 0.3.2. Merge, then push the signed `v0.3.2` tag. **[approval]** (PR, merge, tag)
  - *Verify:* the first push runs the Gallery suite's two tests (passing) and fails only the copyright test; the second push is green; `publish` uploads 0.3.2 through `publish-gallery.yml@v2`, the first unpinned publish, and the Gallery shows the corrected Copyright.

## E. Close out

- [x] **E1.** Tick these tasks, mark this spec complete, close #105 with links to the PR, D's runs and PRs and PS.YNAB's release, and list the repos still red and what each needs (manifest line; LICENSE holder for PS.Log, PS.SSL, AWSAutomation). Note in #106 that PS.GitHub's adoption also sets `GalleryReadiness`. **[approval]**
  - *Verify:* #105 closed; every box here checked.

## Fixed after the rollout (2026-11-29)

Each repo that failed the copyright check was fixed in its own PR, green with the three copyright tests executed and passing:

| Repo | PR | Change |
| ---- | -- | ------ |
| PS.GHOps | [PS.GHOps#27](https://github.com/jjohns-dev/PS.GHOps/pull/27) | manifest line (D2) |
| PS.YNAB | [PS.YNAB#38](https://github.com/jjohns-dev/PS.YNAB/pull/38) | manifest line, with the Gallery opt-in and 0.3.2 (D3) |
| AWSAutomation | [AWSAutomation#111](https://github.com/jjohns-dev/AWSAutomation/pull/111) | manifest line; LICENSE holder `Justin` → `Justin Johns` |
| PS.GitHub | [PS.GitHub#44](https://github.com/jjohns-dev/PS.GitHub/pull/44) | manifest line |
| PS.Log | [PS.Log#66](https://github.com/jjohns-dev/PS.Log/pull/66) | manifest line, replacing `just9539`; LICENSE holder |
| PS.SSL | [PS.SSL#84](https://github.com/jjohns-dev/PS.SSL/pull/84) | manifest line; LICENSE holder |
| joplin-mcp-pwsh | [joplin-mcp-pwsh#33](https://github.com/johnsarie27/joplin-mcp-pwsh/pull/33) | manifest line; its LICENSE holder already matched |

SecurityTools and ArcGISEnterprise needed no change. Every consumer's manifest now reads `(c) <its years> Justin Johns. Licensed under the MIT License.` (ArcGISEnterprise: `Justin Johns and contributors`).
