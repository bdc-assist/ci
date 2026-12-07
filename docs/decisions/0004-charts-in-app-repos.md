# 0004: Charts live in app repos; the deploy repo holds environments

Dec 7, 2026. Replaces `STANDARD.md` "Helm deployment standard" (which put every chart in the deploy repo). Ships in ci v1.3.0.

**Decision**
- Each deployable repo has `chart/`: a thin app chart that depends on the `common` library chart and holds the app's defaults. `release.yml` publishes it at the app's version (`oci://ghcr.io/bdc-assist/charts/<app>`); `common` is published with each ci tag.
- `bdc-assist/deploy` (private) holds, per environment, the releases (chart + chart version + namespace) and their values files, plus `deploy.sh`, `set-image.sh`, `run-pipeline.sh` and its checks. One Helm release per app; no umbrella chart.
- Experiments are extra releases of the same chart with their own values (another graph, another image), next to the release that tracks the latest version.
- Dev is RENCI's Sterling cluster, namespace `bdc-assist-dev`. Secrets are Kubernetes Secrets created out of band and referenced by name; External Secrets comes when a secret store exists.
- A NetworkPolicy is off by default and documented: RENCI's `default-namespace-isolation` already admits traffic only from the same namespace, the ingress controllers and monitoring.
- Ingress: a host per process by default; serving several apps under paths of one host is an option (`ingress.path`, `stripPath`).

**Why**
- A chart that lives with its code changes in the same PR as that code (a new env var, port or process), so they can't drift; the deploy repo pins image digest and chart version together.
- Per-app releases keep upgrades and rollbacks independent; "deploy everything" is a loop in `deploy.sh`.
- The shared rules (digest-only images, UID 10001, read-only root, resources, no code in ConfigMaps) stay in one library chart instead of being copied into each app chart.

**Tested** (`tests/charts.sh`, in ci's CI): four valid cases (two-process service with ingress, subpath, config file, secret ref and NetworkPolicy; stateful service; Job; CronJob) render and pass kubeconform with Kubernetes 1.31 schemas; nine invalid ones (tag, no or short digest, no resources, no health, `.py` config, multi-replica RWO volume, Job without `runId`, neither processes nor job) are refused with their message; `templates/chart/` renders. The four valid cases were also accepted by the dev cluster's API server in a server-side dry run.

**Addendum (v1.4.0, Dec 7):** `processes` may be a map keyed by process name, and is the recommended form: Helm merges maps but replaces lists, so with a list every environment file had to repeat each process (ports, health paths, commands, resources) and would drift from the app chart. Env values go through `tpl`, so an app default can name its own release (an experiment release's agent finds its own server). Tested in `tests/charts.sh` (`ok-map` with an environment override and assertions, `ok-map-single`).

**Addendum (v1.5.0, Dec 7):** a process (or job) may carry its own `secretEnv`, added to the release-wide list, so a credential reaches only the container that uses it. dug-mcp needs it: its public agent must not receive the Redis password its MCP server uses. Tested (`ok-secret-scope`, with a check that fails if the secret leaks to the other process).
