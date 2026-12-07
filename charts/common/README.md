# common

Library chart every bdc-assist app chart depends on. An app chart's only template is
`{{ include "common.app" . }}`; this chart renders the rest from values and refuses to render what
breaks the standard (`STANDARD.md`, "Helm deployment standard"). Published with each ci tag as
`oci://ghcr.io/bdc-assist/charts/common:<version>`; tested by `tests/charts.sh`.

## Values

Defaults in brackets. An app chart's `values.yaml` holds the app's defaults; an environment's values
file in `bdc-assist/deploy` overrides them.

| Key | Meaning |
| --- | --- |
| `image.repository` | Image without tag, e.g. `ghcr.io/bdc-assist/dug-mcp`. A tag or digest here fails the render. |
| `image.digest` | `sha256:<64 hex>`; required. Written per environment by `set-image.sh`. |
| `imagePullSecrets` [`[]`] | Secret names, for private images only. |
| `nameOverride` [release name] | Base name of every object. |
| `processes` | A service or web app, one entry per process (see below). Prefer a **map keyed by process name**: Helm merges maps, so an environment sets one field of one process (`processes.agent.ingress.host`) without repeating the rest. A list also works but is replaced whole by any override. Exactly one of `processes` / `job`. |
| `job` | A run-to-completion job (see below). |
| `env` [`{}`] | Plain environment variables for every container. Values go through `tpl`, so a default may use `{{ .Release.Name }}` (e.g. `http://{{ .Release.Name }}-server:8000/sse`). |
| `secretEnv` [`[]`] | `{name, secret, key}`: an env var from a key of a Kubernetes Secret created out of band. |
| `configFiles` [`{}`] | `<absolute path>: <content>`, mounted read-only (ConfigMap + `subPath`). `.py` paths are refused: code comes only from the image. A change restarts the pods. |
| `persistence` [`enabled: false`, `mountPath: /data`, `size: 1Gi`, `storageClass: ""`, `existingClaim: ""`] | One ReadWriteOnce volume, kept when the release is deleted. Only with a single process and one replica; updates use `Recreate`. |
| `ingress.className` [`nginx`], `ingress.clusterIssuer` [`letsencrypt`], `ingress.annotations` [`{}`] | Shared by every process's ingress. |
| `networkPolicy.enabled` [`false`] | Off by default: RENCI isolates each namespace already. On: only the release's pods, the ingress controller (`networkPolicy.ingressControllerNamespace` [`ingress-nginx`], when a process has a host) and `networkPolicy.allowFrom` (NetworkPolicyPeers) may connect. Egress stays open. |

**A process** (`processes[]`):

| Key | Meaning |
| --- | --- |
| key / `name` | The map key (or a list entry's `name`). Objects are `<name>-<key>`; a one-entry map or an unnamed list entry uses `<name>` alone. |
| `port` | Required. The container listens on it; the chart sets `PORT` to it. The Service exposes the same port. |
| `health` | Required. HTTP path for the readiness and liveness probes. |
| `resources` | Required: `requests` and `limits.memory`. |
| `command`, `args` [image's] | Override the image's entrypoint, e.g. a second process of the same image. |
| `replicas` [`1`] | |
| `env` [`{}`] | Extra env for this process only. |
| `secretEnv` [`[]`] | Secret refs for this process only (same shape as the top-level `secretEnv`), so a credential reaches only the container that uses it. |
| `ingress.host` [none] | Public host (`<host>-tls` certificate from cert-manager). None: in-cluster only. |
| `ingress.path` [`/`], `ingress.stripPath` [`false`] | Serve under a path of a shared host; `stripPath` removes the prefix before the app sees it. Clients that follow absolute paths (the SSE MCP transport's `/messages/`) need their own host. |
| `ingress.tls` [`true`] | `false` for the other ingresses of a shared host, so one owns the certificate. |
| `ingress.annotations` [`{}`] | Extra annotations (e.g. CORS) on this ingress. |

**A job** (`job`):

| Key | Meaning |
| --- | --- |
| `command` | Required: the CLI to run. |
| `resources` | Required, as for a process. |
| `runId` | Required for a one-off Job (lowercase, digits, dashes): the Job is `<name>-<runId>` and `RUN_ID` is its name. `deploy.sh` sets it. |
| `schedule` [`""`] | A cron string makes it a CronJob (no `runId`; `RUN_ID` is each Job's generated name). |
| `backoffLimit` [`3`], `activeDeadlineSeconds` [`14400`], `ttlSecondsAfterFinished` [`86400`] | |
| `env` [`{}`] | Extra env for the job. |
| `secretEnv` [`[]`] | Secret refs for the job only. |

Every job retries only on exit code `75`; any other non-zero exit fails the Job at once, and a node
drain doesn't count as a failure.
