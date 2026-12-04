# 0003: Release on every releasable merge, not through release PRs

Dec 4, 2026. Replaces release-please in `STANDARD.md` "Versioning and releases". Ships in ci v1.2.0.

**Decision:** every push to main whose commits since the last `vX.Y.Z` tag include a `feat:`, a `fix:` or a breaking change is released right away. `release.yml` computes the version, adds `X.Y.Z` and `X.Y` to the image that run built, and creates the tag and a GitHub Release with generated notes and the SBOM. A repo's first release is `v0.1.0`.

**Why**
- release-please opens release PRs with `GITHUB_TOKEN`, and GitHub starts no workflows for those PRs, so required checks never report on them. Fixing that needs a GitHub App token (against the "only `GITHUB_TOKEN` and OIDC" rule) or a protection bypass.
- Releasing on merge needs neither: no release PR, no release approver (the feature PR's approval is the release approval), no extra permissions. Deploys already pin digests, so batching releases buys little.

**Consequences**
- The version lives in the git tag, the image tags and the GitHub Release. `pyproject.toml` / `package.json` versions are not maintained, and there is no `CHANGELOG.md`; release notes list the merged PRs.
- PR titles must be Conventional Commits and merges squash-only, with the PR title as the commit message (`pr-title.yml` plus repo settings).
- `release.yml` drops `pull-requests: write`; it needs `contents: write` and `packages: write`.

**Tested:** `tests/release-version.sh` runs the workflow's own version step against throwaway histories: first release, nothing releasable, fix, feat, highest bump wins, breaking in `0.x` and in `1.x`, a `BREAKING CHANGE` footer, and non-conventional subjects. A deliberately broken bump makes it fail.
