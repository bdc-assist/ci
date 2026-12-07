# Spec: Image Build and Release Standard

Nov 30, 2026 · @yaphet

Every deployable repo in github.com/bdc-assist builds its image the same way, releases the same way, and deploys through the same Helm chart shape. This spec tells a coding agent exactly what that standard is and the order to roll it out in.

## Scope and decisions

**In scope:** the image build, versioning and release process for every deployable repo; one set of reusable GitHub Actions workflows; a Helm chart standard and a deploy script for the dev cluster; a contract for batch jobs that run as Kubernetes Jobs.

**Out of scope:** cloud infrastructure (another team provides it), automated continuous deployment (not decided), where production pulls images from (not decided), and any workflow engine beyond Kubernetes Jobs.

| Topic | Decision | Status |
| --- | --- | --- |
| Build registry | GitHub Container Registry, `ghcr.io/bdc-assist/<image>` | Decided |
| Deployment tool | Helm | Decided |
| Pipeline runtime | Kubernetes Jobs and CronJobs | Decided for now |
| Workflow engine | Temporal may come later; the job contract keeps that door open | Deferred |
| Continuous deployment | Not automated yet; a deploy script is the interface | Deferred |
| Prod image source | ECR mirror or GHCR over an approved path | Not decided |
| Infrastructure | Provided by another team | Decided |

**Rules for the agent**

- Work in the order of the work plan below. One pull request per step, per repo.
- Keep application behavior unchanged. Packaging, CI and chart changes only, unless a step says otherwise.
- Never commit secrets, tokens, account IDs or kubeconfigs.
- Never reference an image by a moving tag (`latest`, `main`) in a chart or values file. Digests only.
- Where this spec leaves a choice open, stop and ask. Do not pick a default.
- Record each non-obvious choice in `docs/decisions/` of the repo it affects.

## Repos in scope

Six repos deploy; none has a tag or release yet, and only `dug-mcp` builds an image today. Every repo is classed as one of three kinds, and the kind decides its Dockerfile template and chart template.

| Repo | Kind | Stack | Image | State today (Nov 30, 2026) |
| --- | --- | --- | --- | --- |
| `bdc-assist` | service | Python 3.12, uv lockfile | `ghcr.io/bdc-assist/bdc-assist` | No Dockerfile or CI; package still named `r-assist` |
| `bdc-assist-client` | web | React, Vite, TypeScript, npm lockfile | `ghcr.io/bdc-assist/bdc-assist-client` | No Dockerfile or CI; version `0.0.0` |
| `bdc-doc-mcp` | service (stateful) | Python 3.12, uv lockfile | `ghcr.io/bdc-assist/bdc-doc-mcp` | No Dockerfile or CI; embedded Chroma needs a persistent volume |
| `bdc-doc-builder` | job | Python 3.12, uv lockfile | `ghcr.io/bdc-assist/bdc-doc-builder` | No Dockerfile or CI; package still named `r-doc-builder` |
| `dug-kg-builder` | job | Python 3.12, uv lockfile, CLIs `build-kg` and `load-redis-graph` | `ghcr.io/bdc-assist/dug-kg-builder` | No Dockerfile or CI |
| `dug-mcp` | service (two processes) | Python 3.12, `requirements.txt`, no lockfile | `ghcr.io/bdc-assist/dug-mcp` | Dockerfile installs extra packages inline; CI pushes only `:latest` for amd64 and arm64 |

The templates `r-assist`, `r-doc-mcp` and `r-doc-builder` do not deploy. They get the same Dockerfile and CI files so that any repo made from them starts compliant.

**Kinds**

- **service:** a long-running HTTP process (API or MCP server). Deployment, Service, health probes.
- **web:** static files built once and served by an unprivileged web server. Deployment, Service.
- **job:** a run-to-completion CLI. Job or CronJob, no Service.

One repo builds one image. A repo with several processes (`dug-mcp`: MCP server and agent API) runs them as separate deployments of the same image with different commands.

## Image standard

Each image is built once per commit on main, from a lockfile, runs as non-root, and is pushed to GHCR with an immutable tag, a scan, an SBOM and a signature.

**Dockerfile rules (every kind)**

- Multi-stage: a build stage and a slim runtime stage with no compilers or package caches.
- Base images pinned by digest (`python:3.12-slim@sha256:…`). Dependabot keeps the digests current.
- Dependencies only from the lockfile: `uv sync --frozen` or `npm ci`. A stale lockfile fails the build.
- Run as UID `10001`. Write only to `/tmp` or a mounted volume, so a read-only root filesystem works.
- No secrets, no `.env` files and no environment-specific build arguments. The same image runs in every environment; configuration arrives at runtime.
- A `.dockerignore` that excludes `.git`, `.env*`, local data folders and caches.
- Services listen on `0.0.0.0` and the port in the `PORT` variable (default `8000`), log to stdout and stop cleanly on `SIGTERM`.
- Services expose a health endpoint. Keep an existing one and declare its path in the chart; otherwise add `GET /healthz` returning 200.
- Platform `linux/amd64`. Other platforms only if someone needs them (see open questions).

**Python template** (service and job kinds)

```dockerfile
# syntax=docker/dockerfile:1
FROM python:3.12-slim@sha256:<digest> AS build
COPY --from=ghcr.io/astral-sh/uv:<version>@sha256:<digest> /uv /bin/uv
ENV UV_COMPILE_BYTECODE=1 UV_LINK_MODE=copy UV_PYTHON_DOWNLOADS=never
WORKDIR /app
COPY pyproject.toml uv.lock ./
RUN uv sync --frozen --no-dev --no-install-project
COPY . .
RUN uv sync --frozen --no-dev

FROM python:3.12-slim@sha256:<digest>
RUN useradd --uid 10001 --no-create-home app
WORKDIR /app
COPY --from=build --chown=10001:10001 /app /app
ENV PATH="/app/.venv/bin:$PATH" PYTHONUNBUFFERED=1
USER 10001
EXPOSE 8000
CMD ["<entrypoint>"]
```

For a job, `CMD` prints the CLI's help; the chart sets the real command. `dug-mcp` first moves its dependencies, including the packages its Dockerfile installs inline today, into `pyproject.toml` with a `uv.lock`.

**Web template** (`bdc-assist-client`)

```dockerfile
# syntax=docker/dockerfile:1
FROM node:24-slim@sha256:<digest> AS build
WORKDIR /app
COPY package.json package-lock.json ./
RUN npm ci
COPY . .
RUN npm run build

FROM nginxinc/nginx-unprivileged:<version>@sha256:<digest>
COPY --from=build /app/dist /usr/share/nginx/html
COPY deploy/nginx.conf /etc/nginx/conf.d/default.conf
EXPOSE 8080
```

Vite bakes environment values in at build time, which breaks "one image everywhere". The client instead fetches `/config.json` at startup, and the chart mounts that file from a ConfigMap per environment. This is the one application change this spec requires.

**Tags**

| Tag | Produced when | Moves? |
| --- | --- | --- |
| `sha-<12-char commit>` | Every push to main | Never |
| `X.Y.Z` | A release of that commit | Never |
| `X.Y` | A release of that commit | Yes, to the newest patch |
| none (build and scan only) | A pull request | Not pushed |

No workflow produces `latest`. The existing `dug-mcp:latest` stays untouched until a release replaces it, and nothing deploys from it.

**Scan, SBOM and signature**

- Trivy scans the built image. The build fails on a critical vulnerability with a fix available; high findings go in the job summary. Exceptions live in `.trivyignore`, each with a reason and an expiry date. An exception that must be limited to a path, such as public keys embedded in a dependency, goes in `.trivyignore.yaml` (`paths`, `statement`, `expired_at`); `build-image.yml` uses that file when it exists.
- Syft generates an SPDX JSON SBOM, attached to the image as a signed attestation.
- cosign signs the image keyless, with the workflow's GitHub OIDC identity. Because signing happens in the central reusable workflow, the signer identity is the same for every repo, so one verification rule covers them all:

```bash
cosign verify ghcr.io/bdc-assist/<repo>@<digest> \
  --certificate-oidc-issuer https://token.actions.githubusercontent.com \
  --certificate-identity-regexp '^https://github.com/bdc-assist/ci/\.github/workflows/build-image\.yml@refs/tags/v'
```

## Versioning and releases

A release is a semver git tag cut automatically when a merge to main brings a `feat:`, a `fix:` or a breaking change. It never rebuilds: it adds version tags to the image that main already built for that commit.

**Versioning rules**

- Tags are `vX.Y.Z`. Each repo releases on its own; the first release of every repo is `v0.1.0`, cut on the first merge after its caller gains the release job.
- Pull request titles follow Conventional Commits, and PRs are squash-merged with the PR title as the commit message. A PR-title check enforces it.
- `fix:` bumps the patch, `feat:` the minor, and a `!` or `BREAKING CHANGE` the major (the minor while the version is `0.x`). Other types (`chore:`, `docs:`, `ci:`, `refactor:`, ...) don't release on their own; their changes ship with the next release.
- The version lives in the git tag, the image tags and the GitHub Release, whose notes list the merged PRs. `pyproject.toml` and `package.json` versions are not maintained (CI would have to push to protected main), and there is no `CHANGELOG.md`.

**Release flow**

Every push to main runs `release.yml` after the image job, in the same run:

1. It computes the next version from the commit messages since the last `vX.Y.Z` tag. Nothing releasable: it stops.
2. It looks up the digest of `sha-<commit>` for the pushed commit. If that image does not exist, the release fails; it does not build one.
3. It verifies the image signature against the rule above.
4. It adds the `X.Y.Z` and `X.Y` tags to that same digest.
5. It creates the `vX.Y.Z` tag and a GitHub Release with notes generated from the merged PRs, the image reference with digest, and the SBOM.

The approval on the feature PR is the release approval; there is no separate release PR.

**Branch protection on main** (every deployable repo and template)

- Changes only through pull requests, squash merge only, with the PR title as the default commit message.
- Required checks: lint and tests, image build and scan, PR title.
- At least one approval.

## Reusable CI workflows

All build and release logic lives in one new repo, `bdc-assist/ci`. Each app repo holds only a short caller file, so a change to the standard is made once and rolled out by bumping a version.

```
bdc-assist/ci/
  .github/workflows/
    test-python.yml     # uv sync --frozen, ruff, pytest
    test-node.yml       # npm ci, lint, test, build
    build-image.yml     # build, Trivy scan, SBOM, sign, push; outputs the digest
    release.yml         # next version from commits, tag promotion of the built digest, GitHub Release
    pr-title.yml        # Conventional Commits check on PR titles
    chart-check.yml     # helm lint, helm template, kubeconform (used by the deploy repo)
  templates/
    Dockerfile.python
    Dockerfile.web
    dockerignore
    ci.yml              # the caller file copied into each repo
  STANDARD.md           # this spec, kept with the code
```

**Rules**

- The `ci` repo is versioned with its own `vX.Y.Z` tags. Callers pin an exact tag, and Dependabot proposes upgrades.
- Every third-party action is pinned by commit SHA.
- Workflows use only `GITHUB_TOKEN` and GitHub OIDC. No personal access tokens or stored registry passwords.
- Each job asks for the smallest permissions it needs.

| Workflow | Runs on | Permissions |
| --- | --- | --- |
| `test-python.yml`, `test-node.yml` | PRs and main | `contents: read` |
| `build-image.yml` | PRs (no push) and main (push) | `contents: read`, `packages: write`, `id-token: write` |
| `release.yml` | main, after the image job | `contents: write`, `packages: write` |
| `pr-title.yml` | PRs | `pull-requests: read` |

**Caller file in each repo** (`.github/workflows/ci.yml`)

The release job runs after the image job in the same run, so a release always finds the image it promotes.

```yaml
# Copy to .github/workflows/ci.yml. Node repos: use test-node.yml for the test job.
# Templates (repos that don't deploy): set push: false and leave out the release job.
name: ci
on:
  pull_request:
    types: [opened, edited, synchronize, reopened]  # edited: re-check a changed PR title
  push:
    branches: [main]
permissions:
  contents: read
jobs:
  pr-title:
    if: github.event_name == 'pull_request'
    uses: bdc-assist/ci/.github/workflows/pr-title.yml@v1.2.1
    permissions:
      pull-requests: read
  test:
    if: github.event.action != 'edited'  # a title or description edit doesn't rerun the build
    uses: bdc-assist/ci/.github/workflows/test-python.yml@v1.2.1
  image:
    needs: test
    uses: bdc-assist/ci/.github/workflows/build-image.yml@v1.2.1
    permissions:
      contents: read
      packages: write
      id-token: write
    with:
      image: ${{ github.event.repository.name }}
      push: ${{ github.event_name == 'push' }}
  release:
    if: github.event_name == 'push'
    needs: image
    uses: bdc-assist/ci/.github/workflows/release.yml@v1.2.1
    permissions:
      contents: write
      packages: write
    with:
      image: ${{ github.event.repository.name }}
      digest: ${{ needs.image.outputs.digest }}
```

`dug-mcp`'s existing `build-push.yml` is deleted when its caller file lands.

## Helm deployment standard

Every app deploys from a thin chart that uses one shared library chart, configured by a values file per environment and namespace. A script runs Helm today; automated CD will call the same script or replace it later.

```
bdc-assist/deploy/
  charts/
    common/               # library chart: service, web and job templates
    bdc-assist/           # thin app charts: Chart.yaml + values.schema.json
    bdc-assist-client/
    bdc-doc-mcp/
    bdc-doc-builder/
    dug-kg-builder/
    dug-mcp/
  envs/
    dev/
      app/<app>.yaml        # services and web client
      pipelines/<app>.yaml  # jobs
  scripts/
    deploy.sh             # helm upgrade --install for one app
    set-image.sh          # writes a new digest into a values file
```

**What the `common` chart guarantees for every app**

- The image is rendered as `repository@digest`. A missing or non-digest value fails the render.
- Pod security: non-root UID `10001`, read-only root filesystem with an `emptyDir` at `/tmp`, no privilege escalation, all capabilities dropped, the default seccomp profile.
- Resource requests and a memory limit on every container.
- A default-deny NetworkPolicy plus the allows the values file lists.
- Secrets only through ExternalSecret references, never inline values.

**Values shape** (service example)

```yaml
image:
  repository: ghcr.io/bdc-assist/dug-mcp
  digest: sha256:<64 hex characters>
processes:                     # one entry per process; most apps have one
  - name: mcp-server
    command: ["<entrypoint>", "--transport", "sse"]
    port: 8000
    health: /healthz
    replicas: 1
    resources:
      requests: {cpu: 250m, memory: 512Mi}
      limits: {memory: 1Gi}
  - name: agent-api
    command: ["<entrypoint>"]
    port: 8000
    health: /healthz
env:
  LOG_LEVEL: info
secretEnv:                     # synced from Secrets Manager by External Secrets
  - name: OPENAI_API_KEY
    key: dev/dug-mcp/openai-api-key
persistence:                   # bdc-doc-mcp only, for its Chroma data
  enabled: false
```

A job chart replaces `processes` with a `job` block (see the batch job contract below).

**Deploying**

- `scripts/deploy.sh <env> <namespace> <app>` runs `helm upgrade --install` with `--atomic --wait --timeout 10m` and the matching values file.
- To ship a new build, run `scripts/set-image.sh <env> <namespace> <app> <digest>`, open a PR with the change, and run the deploy script after it merges.
- The deploy repo's own CI runs `chart-check.yml` on every PR: lint, render every values file, validate with kubeconform, and verify the signature of every pinned digest.

## Batch job contract

A pipeline step is a container that runs one CLI command, takes its inputs as arguments and environment variables, writes its outputs to S3, and exits with a meaningful code. Kubernetes Jobs run these steps today; a workflow engine such as Temporal could run the same containers later without changing them.

**Every step must**

- Do one thing, as one CLI command (`build-kg`, `load-redis-graph`, the doc builder's build). Ordering steps is the orchestrator's job, not the step's.
- Take data locations as URIs in arguments or environment variables, never as files left on disk by an earlier step.
- Write outputs under a run-specific prefix, `s3://<staging bucket>/<pipeline>/<RUN_ID>/`, and finish by writing `result.json` there, listing what it produced.
- Be safe to rerun with the same `RUN_ID`: a retry overwrites or skips its own outputs and never duplicates them.
- Exit `0` on success, `75` on a failure worth retrying (a timeout, a rate limit), and any other non-zero code on a failure that is not.
- Log progress to stdout and never wait for input.

**Job block in the values file**

```yaml
job:
  command: ["build-kg", "--input", "<input uri>", "--output", "<output uri>"]
  schedule: ""                 # empty = one-off Job; a cron string = CronJob
  backoffLimit: 3
  activeDeadlineSeconds: 14400
  ttlSecondsAfterFinished: 86400
```

The `common` chart sets `RUN_ID` to the Job's name and adds a pod failure policy that fails the Job at once on any exit code other than `0` or `75`.

**Running a multi-step pipeline before an engine exists:** `scripts/run-pipeline.sh` in the deploy repo creates each step's Job in order and waits for it to complete. It is a stopgap and goes away when an engine is chosen.

**What changes if Temporal comes later:** each step becomes an activity that starts the same container; ordering and retries move into a workflow definition in a separate worker repo. App repos do not import a workflow SDK now.

**Known gap:** `bdc-doc-builder` pushes its output straight into `bdc-doc-mcp`'s ingest API instead of writing to S3. This spec packages it as it is; splitting it into a build step and a publish step is a follow-up (see open questions).

## Configuration and secrets

All configuration reaches a container at runtime, from the deploy repo or Secrets Manager; nothing environment-specific is baked into an image.

| What | Where it lives | How it reaches the pod |
| --- | --- | --- |
| Plain settings (URLs, model names, log level) | `env:` in the app's values file | Environment variables |
| Secrets (API keys, ingest tokens) | AWS Secrets Manager, at `<env>/<app>/<name>` | External Secrets Operator syncs a Kubernetes Secret, exposed as environment variables |
| Code in a config folder (`nodes.py`, `interceptors.py`) | The app repo | Baked into the image; never mounted |
| Config YAML (prompts, predefined responses, project settings, MCP server list, source lists) | Defaults in the app repo, so in the image; a deployment's own YAML in `envs/<env>/<namespace>/<app>-config/` in the deploy repo | `CONFIG_DIR` picks a folder in the image. A ConfigMap mounted read-only replaces single files (for example `mcp_servers.yaml`) or, for a YAML-only bot, the whole folder |
| Web client settings | `config.json` in the client's values | A ConfigMap mounted at `/config.json` |

**Rules**

- Each repo keeps a `.env.example` that lists every variable the app reads, with a one-line comment. It is the reference for the values file.
- Values files set every service URL explicitly. Defaults such as `http://127.0.0.1:8000` are for local runs only.
- Code reaches a container only through its image, so it is always scanned and signed. The `common` chart refuses a config ConfigMap that contains `.py` files. A bot that needs its own code is its own repo made from the template, with its own image.
- Prefer env vars for what differs per environment: `<SERVER>_URL` overrides a server's address, `secretEnv` its credentials. Mount YAML when the content differs: another server list, other prompts, or a different YAML-only bot on the same engine image.
- A deploy PR pins the image digest and the mounted YAML together. The app validates its config at startup, and `chart-check.yml` loads each mounted config with its pinned image, so a mismatch fails CI instead of a rollout.

## Work order

Eight steps, in this order. `dug-mcp` is the pilot because it already builds an image, so it shows the change from today's process most clearly. Each step ends with checks the agent runs and pastes into its PR.

1. **Create `bdc-assist/ci`.** Reusable workflows, Dockerfile and caller templates, `STANDARD.md`; tag `v1.0.0`.
   - Done when: every workflow passes `actionlint`, and step 2 succeeds against `v1.0.0`.
2. **Pilot on `dug-mcp`.** Move its dependencies into `pyproject.toml` with `uv.lock`, adopt the Python template and the caller file, delete `build-push.yml`.
   - Done when: a PR builds and scans without pushing; the merge pushes `sha-<commit>` with an SBOM and a signature that passes the `cosign verify` rule; both processes start locally as UID `10001` and answer their health checks.
3. **Services and web client.** `bdc-assist`, `bdc-doc-mcp`, `bdc-assist-client`, including the client's switch to `/config.json`.
   - Done when: the step 2 checks pass for each repo, and the client reads its API URL from `/config.json`.
4. **Jobs.** `bdc-doc-builder` and `dug-kg-builder`.
   - Done when: each image builds, signs and runs `--help` as UID `10001`, and each repo has an issue listing where the job falls short of the batch job contract. The agent fixes nothing in that list without approval.
5. **Templates.** `r-assist`, `r-doc-mcp`, `r-doc-builder` get the Dockerfile and a caller file that builds and scans but never pushes.
   - Done when: CI passes on each template with no image pushed.
6. **Releases.** The PR-title and release jobs in each caller, and branch protection (an org admin applies the protection rules).
   - Done when: merging the caller change in each deployable repo creates `v0.1.0` and adds `0.1.0` and `0.1` to that merge's digest, with no new build; the next `fix:` merge in `dug-mcp` creates `v0.1.1` the same way.
7. **Deploy repo.** `bdc-assist/deploy` with the `common` library chart, one thin chart per app, dev values files, the scripts and `chart-check.yml`.
   - Done when: every values file renders and validates, and a test PR that pins a tag instead of a digest fails CI.
8. **First dev deploy.** Run `deploy.sh` for each app into the infra team's dev cluster.
   - Done when: every service is healthy, the client loads in a browser, and a one-off run of each job completes. For a job whose contract gaps from step 4 are fixed, the run also writes `result.json`, and a rerun with the same `RUN_ID` creates no duplicates.

## Open questions

The agent can start steps 1 and 2 with the first three unanswered; the rest are needed by the step named.

- [ ] Are `bdc-assist/ci` and `bdc-assist/deploy` the right names for the two new repos, and who in the org creates them? (step 1)
- [ ] Keyless cosign records every signature in Sigstore's public transparency log. Is that acceptable for the ATO, or should images be signed with a key held in AWS KMS? (step 1)
- [ ] Should GHCR images be public, like the repos, or private? Private images need a pull secret in every cluster. (step 2)
- [ ] Does anyone need arm64 images? `dug-mcp` builds them today. (step 2)
- [x] ~~Should the package names in `pyproject.toml` be renamed to match their repos?~~ Moot: releases no longer use package names. (step 6)
- [x] ~~release-please with Conventional Commits, or tags cut by hand?~~ Neither: every releasable merge is tagged automatically (`docs/decisions/0003-release-on-merge.md`). (step 6)
- [x] ~~Who approves releases, for the CODEOWNERS file in each repo?~~ Moot: the feature PR's approval is the release approval. (step 6)
- [ ] Is anything running today from `dug-mcp`'s own Kubernetes manifests that the new chart replaces? (step 7)
- [ ] Which jobs run on a schedule, and how often? (step 7)
- [ ] When should `bdc-doc-builder` be split into a build step that writes to S3 and a separate publish step? (follow-up)
