# ADR 9: The GitHub Release Is the Source of Truth for Every Published Copy

## Status

Accepted — 2026-11-28

## Context

- `release.yml` stages, analyses and tests a consumer's module, zips it as `<Module>-v<version>.zip`, and attaches that zip to the tag's GitHub release. Until #98 that release was the only published copy.
- #98 adds a second channel, the PowerShell Gallery, and others may follow (a private feed, a signed package). Each channel needs a source for what it publishes, and an order relative to the GitHub release.
- The channels differ in what can be undone. A GitHub release can be deleted; the Gallery "does not support permanent deletion of packages" and only unlists them ([Gallery docs](https://learn.microsoft.com/en-us/powershell/gallery/how-to/publishing-packages/deleting-packages)).
- Runtime modules float to their latest release (ADR-0008), so a second build of the same commit can resolve different dependencies from the one that was tested.
- A run artifact is a separate copy of the same files. It expires with artifact retention (90 days by default), and the docs don't say whether a "re-run failed jobs" attempt can download an artifact from an earlier attempt. A run can be re-run for 30 days after it started.
- On a repository with immutable releases, a published release's assets are "protected from modification or deletion", its tag is locked, and an attestation lets `gh release verify-asset` prove a local file is the published asset ([immutable releases](https://docs.github.com/en/code-security/supply-chain-security/understanding-your-software-supply-chain/immutable-releases)). Not every consumer uses immutable releases. PS.YNAB does.
- A consumer's release caller passes `dry-run: true` on pull requests, and nothing stops a caller from passing it on a tag push. A dry run builds and uploads the artifact but creates no GitHub release.

## Decision

- We will publish every distributed copy of a consumer's module from the zip attached to the tag's GitHub release, never from a rebuild and never from a run artifact.
- We will run the reversible publish, the GitHub release, before any irreversible one. A channel's publish fails when the tag has no GitHub release, so the order holds however the caller wires its jobs or `dry-run`.
- We will verify the downloaded zip with `gh release verify-asset` whenever the release is immutable, and say so in the run when it is not.
- We will add each channel as its own reusable workflow, called after `release.yml`, without changing `release.yml`. `publish-gallery.yml` is the first ([spec](../specs/publish-gallery/), [#98](https://github.com/jjohns-dev/pwsh-module-ci/issues/98)).

## Consequences

- **Positive** — every channel publishes the files that passed analysis and tests and that the GitHub release shows. No channel can drift to a rebuilt package.
- **Positive** — the order is structural: a missing or dry-run release stops the irreversible publish instead of relying on each caller to wire `needs:` correctly.
- **Positive** — a channel's publish can be re-run on its own, without rebuilding and without touching the GitHub release.
- **Negative** — nothing can be published after the 30-day rerun window without a new entry point, such as a manual trigger that takes a tag. None exists. A channel outage, or an expired credential noticed late, means cutting a new patch release.
- **Negative** — on a repository without immutable releases, someone with write access could replace the asset between the release job and a channel's job, and no check would catch it. Only immutable releases close that gap, and they're recommended, not required.
- **Negative** — every channel workflow needs `contents: read` and a GitHub API call to find the release, and it fails if GitHub is unavailable even when the channel itself is up.
- **Neutral** — publishing to any channel requires cutting a GitHub release first. A consumer that wanted a channel without GitHub releases would have to amend this ADR.
- **Neutral** — a channel that needs a different artifact than the release zip, such as a signed package, can't follow this rule as written. It would have to produce that artifact from the release zip, or amend this ADR.
