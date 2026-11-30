# 0002: Config code ships in the image; config YAML may be mounted

Nov 30, 2026. Amends `STANDARD.md`, "Configuration and secrets". Raised in review of bdc-assist/bdc-assist#80.

**Before:** deployments always mounted `CONFIG_DIR` from a ConfigMap in the deploy repo, never using the copy in the image.

**Now:**
- Python in a config folder (bdc-assist's `nodes.py`, `interceptors.py`) ships only in the image. It is never mounted, so it is always scanned and signed.
- Config YAML has defaults in the image (`CONFIG_DIR` picks a folder). A deployment may mount its own YAML: single files over the image's folder (for example `mcp_servers.yaml`), or a whole folder for a bot made only of YAML.
- Addresses come from `<SERVER>_URL` env vars and secrets from `secretEnv`, before reaching for mounted YAML.

**Why**
- *Against mounting everything:* `examples/bdc` holds Python the app loads. Mounting it would run code that skipped the scan and signature, and a deploy-repo copy of release-coupled prompts would drift from the image.
- *Against baking everything:* r-assist is meant to be redeployed with a different MCP server list, or as a different assistant, without a new repo and image each time. r-assist already runs YAML-only bots (`config/`, `examples/fastapi` have no `.py`).
- *Drift guard:* the app fails at startup on YAML that doesn't fit it (unknown prompt placeholders, a missing `{tools}` slot, field clashes), and `deploy.sh` uses `--atomic`. In step 7, `chart-check.yml` loads each mounted config with its pinned image so a mismatch fails CI first.

**Tested** (bdc-assist image, read-only root):
- `CONFIG_DIR=/app/examples/bdc` + `R_DOC_MCP_URL` reaches a bdc-doc-mcp container.
- Only `mcp_servers.yaml` mounted over `/app/examples/bdc` (doc server only): the BDC bot starts with no MCP errors; Dug and Artie are gone.
- `examples/fastapi` mounted as `CONFIG_DIR=/config`: a different, YAML-only assistant runs on the same image.

**Note:** each server's tool `prompt:` lives in `mcp_servers.yaml`, so a deployment that mounts its own server list also owns those tool prompts.
