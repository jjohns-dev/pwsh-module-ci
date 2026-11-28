# Publish to the PowerShell Gallery — tasks

- **Tracking:** [#98](https://github.com/jjohns-dev/pwsh-module-ci/issues/98)
- **Requirements:** [requirements.md](requirements.md) · **Design:** [design.md](design.md) (both approved 2026-11-28)
- **Status:** Draft — 2026-11-28

Tasks run in order. Each one leaves `main`-bound work green: the suite passes after every task in part B. Anything that writes outside this clone (push, PR, merge, tag, release, a consumer PR, a ruleset, a secret, the Gallery) is marked **[approval]** and waits for an explicit go-ahead at that point, per the org-write rule.

## A. Land the spec

- [ ] **A1.** Push `docs/spec-publish-gallery` and open a PR with the three spec files. **[approval]**
  - *Verify:* `actionlint` and `verify Pester result step` green on the PR; nothing outside `docs/specs/publish-gallery/` changed (`git diff --stat origin/main`).
- [ ] **A2.** Merge it. **[approval]**
  - *Verify:* `main` carries the three files; the branch is deleted.

## B. Implement (branch `feat/publish-gallery`, from `main` after A2)

- [ ] **B1. Workflow skeleton.** Add `.github/workflows/publish-gallery.yml` as in the design: `on.workflow_call` with the `environment` input and the required `PSGALLERY_API_KEY` secret, `permissions: {}`, the `PSRESOURCEGET_VERSION` pin, the `publish` job with its `if:`, `environment:`, `contents: read`, the install step, and a `Publish the module` step (`id: publish`) whose body so far only sets `$ErrorActionPreference` and exits 0. *(AC 1, 8, 13, 15, 16, 18)*
  - *Verify:* `ConvertFrom-Yaml` parses it; `Invoke-VerificationTest.ps1` still green (no existing case picks the file up).
- [ ] **B2. Structure tests.** Add `Describe 'publish-gallery.yml'` to `tests/Workflows.Tests.ps1` with the design's structure cases. *(AC 20)*
  - *Verify:* green; then, for each case, a scripted mutation of the YAML (restored in a `finally`, per AGENTS.md) turns that case red.
- [ ] **B3. Suite scaffold.** Add `tests/PublishGallery.Tests.ps1`: body extraction by id, the stub prelude (`gh`, `Find-PSResource`, `Install-PSResource`, `Publish-PSResource`, each recording calls to `TestDrive:`), and the fixture builder (module, zip, variants). No guard cases yet; the end-to-end happy-path case arrives with B9. *(AC 19)*
  - *Verify:* the fixture builder produces `Fixture-v1.2.3.zip` whose expanded tree holds `Fixture/Fixture.psd1`; Pester discovers the file with no errors.
- [ ] **B4. Key and tag** (steps 1–2). Cases: empty key fails; `v1.2` fails; `v1.2.3-beta1` notices and exits 0 with no `gh` call; `v1.2.3` proceeds. *(AC 9, 11, 13)*
  - *Verify:* the new cases green, both directions.
- [ ] **B5. Release, asset, integrity** (steps 3–5). Cases: no release fails; zero and two matching assets fail and list the names; one matching asset beside a non-matching one proceeds; immutable with `verify-asset` exiting 1 fails; immutable with it passing proceeds; mutable notices and proceeds. *(AC 5, 6)*
  - *Verify:* green, both directions; the stubbed `gh` calls record the exact `release view` / `download` / `verify-asset` arguments.
- [ ] **B6. Manifest** (step 6). Cases: missing `Fixture/Fixture.psd1` fails with the expected path; `ModuleVersion` 1.2.4 under `v1.2.3` fails printing both; a declared `Prerelease` fails; a correct manifest proceeds. *(AC 7, 11, 12)*
  - *Verify:* green, both directions.
- [ ] **B7. Already published** (step 7). Cases: found → notice, exit 0, no install or publish call; `PackageNotFound` → proceeds; any other error fails. *(AC 10)*
  - *Verify:* green, both directions.
- [ ] **B8. `RequiredModules`** (step 8). Cases: none → no install call; a string, a `ModuleVersion`, a `RequiredVersion`, and a `ModuleVersion` + `MaximumVersion` entry → one install each with the mapped range (`latest`, `[v, )`, `[v]`, `[min, max]`); an install that throws fails. *(AC 4)*
  - *Verify:* green, both directions; the recorded `-Version` strings match exactly.
- [ ] **B9. Publish** (step 9) and the smoke case. Cases: the happy path calls `Publish-PSResource` once with `-Repository PSGallery`, the expanded module path and the key, and never with `-SkipDependenciesCheck` or `-SkipModuleManifestValidate`; a publish that throws fails with its message. *(AC 14)*
  - *Verify:* green, both directions.
- [ ] **B10. Mutation pass over the guards.** For each guard in steps 1–7, a scripted mutation that deletes it (restored in a `finally`) turns its must-fail case red, and no other case. *(AC 19; AGENTS.md "a check that never fires looks identical to a check that passes")*
  - *Verify:* a table of guard → case that went red, pasted in the PR.
- [ ] **B11. ADR-0009.** `docs/adr/0009-github-release-is-the-source-of-truth.md`, Nygard format, via the `adr` skill: the release is the source of truth for every published copy; the reversible publish runs before the irreversible one; negative consequences from the design's Well-Architected check (no re-publish after 30 days, long-lived key).
  - *Verify:* the five sections present; it links the spec and #98.
- [ ] **B12. Docs.** `AGENTS.md` (layout row, "three" → "four" reusable workflows, the new suite in *Validating a change*), `README.md` (workflows list), `docs/consumer-guide.md` (caller job, secret as a repository or environment secret, the environment input, key scope "Push new or update packages" for one package, 365-day rotation, prerelease tags not published, immutable releases recommended). *(AC 23)*
  - *Verify:* every AC 23 item found in the guide by a read-through against the list; links resolve.
- [ ] **B13. Full local run.** `pwsh -File tests/Invoke-VerificationTest.ps1` on macOS.
  - *Verify:* exits 0; the passed count rises by the number of cases added in B2–B9.
- [ ] **B14. PR.** Push `feat/publish-gallery`, open the PR, record the ADR-0002 minor classification against the nine consumers (no input or job removed or renamed; `release.yml` byte-identical). **[approval]** *(AC 2, 3, 22)*
  - *Verify:* `actionlint` green (AC 22); `verify Pester result step` green on ubuntu and windows; `git diff origin/main -- .github/workflows/release.yml` empty.
- [ ] **B15. Merge.** **[approval]**
  - *Verify:* `main` carries the change; the branch is deleted.

## C. Release `v2.4.0` (tag only; `v2` does not move yet)

- [ ] **C1.** Cut the annotated `v2.4.0` on the merge commit, and a GitHub release with notes from the PRs since `v2.3.0`. **[approval]**
  - *Verify:* `git rev-parse 'v2.4.0^{commit}'` is the merge commit; the release exists and is immutable; `v2` still resolves to its previous commit.

## D. Prove it on PS.YNAB `v0.3.1` (AC 21)

- [ ] **D1. Key and secret (you).** Create a Gallery API key scoped to `PS.YNAB` with "Push new or update packages" and an expiry you choose; store it as the repository secret `PSGALLERY_API_KEY` in `jjohns-dev/PS.YNAB`. I never see the key.
  - *Verify:* `gh secret list -R jjohns-dev/PS.YNAB` lists `PSGALLERY_API_KEY` (name only).
- [ ] **D2. Caller PR.** In PS.YNAB, add the `publish` job pinned to `publish-gallery.yml@v2.4.0`, and pin the `release` job to `release.yml@v2.4.0` for the same run. **[approval]**
  - *Verify (AC 21d):* on the PR run, `release` runs as a dry run and `publish / publish` shows **skipped**, not failed.
- [ ] **D3. Merge it, then release `v0.3.1`.** Bump `ModuleVersion` to `0.3.1` by PS.YNAB's own process and push the `v0.3.1` tag. **[approval]**
  - *Verify (AC 21a–c):* the `publish` job succeeds; its log shows the tag read as `v0.3.1`, `verify-asset` succeeding, and the upload; `Find-PSResource PS.YNAB -Version 0.3.1 -Repository PSGallery` returns it (allowing for index lag).
- [ ] **D4. Rerun only the publish job.** **[approval]**
  - *Verify (AC 21e):* the rerun succeeds with the `already published` notice and no upload attempt.
- [ ] **D5. Record the result** in this spec (*Proof* section) and resolve the design's open risks: `environment: ''`, `verify-asset` under `contents: read`, the runner's `gh` version.
  - *Verify:* each risk marked confirmed or fixed, with the run URL.

If D2–D4 fail before the upload: fix on a new branch, cut `v2.4.1`, repoint PS.YNAB's pins, and repeat. A bad `vX.Y.Z` is never moved (AGENTS.md).

## E. Roll out

- [ ] **E1. Move `v2` to `v2.4.0`.** Only after D4. **[approval]** (admin-only tag)
  - *Verify:* `git ls-remote origin 'refs/tags/v2^{}'` shows the `v2.4.0` commit.
- [ ] **E2. Repoint PS.YNAB to `@v2`** for both jobs. **[approval]**
  - *Verify:* its PR run green, with `publish` skipped.
- [ ] **E3. Close out #98.** Retitle the issue and update its body to match the spec (it still describes a step in `release.yml`), tick the acceptance criteria, link the spec, ADR-0009 and the proof run, then close it. **[approval]**
  - *Verify:* the issue is closed with every box checked.
- [ ] **E4. Follow-ups.** Open, or confirm already open, the Gallery-readiness issue (harness checks) and a PS.GitHub adoption issue. **[approval]**
  - *Verify:* both issue links recorded here.
