# bdc-assist/ci

Reusable GitHub Actions workflows and starter files that build, scan, sign and release every deployable `bdc-assist` image the same way. [`STANDARD.md`](STANDARD.md) is the spec.

Adopt: copy `templates/ci.yml` to `.github/workflows/ci.yml`, `templates/Dockerfile.python` (or `Dockerfile.web`) to `Dockerfile`, `templates/dockerignore` to `.dockerignore`, `templates/dependabot.yml` to `.github/dependabot.yml`. Callers pin an exact tag (`@vX.Y.Z`); Dependabot proposes upgrades.

Verify any image:

```bash
cosign verify ghcr.io/bdc-assist/<repo>@<digest> \
  --certificate-oidc-issuer https://token.actions.githubusercontent.com \
  --certificate-identity-regexp '^https://github.com/bdc-assist/ci/\.github/workflows/build-image\.yml@refs/tags/v'
```
