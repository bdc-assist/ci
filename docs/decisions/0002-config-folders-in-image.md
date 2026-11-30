# 0002: Config folders that hold code ship in the image

Nov 30, 2026. Amends `STANDARD.md`, "Configuration and secrets".

**Before:** deployments always mounted `CONFIG_DIR` from a ConfigMap in the deploy repo, never using the copy in the image.

**Now:** a config folder that the code depends on ships in the image and is picked with `CONFIG_DIR`; per-environment addresses come from env vars (`<SERVER>_URL`) and secrets from `secretEnv`. A mounted ConfigMap remains for data that changes per environment on its own schedule.

**Why** (raised in review of bdc-assist/bdc-assist#80):
- bdc-assist's `examples/bdc` holds Python the app loads (`nodes.py`, `interceptors.py`) and prompts that change with each release. Mounting it would run code that skipped the image scan and signature, and a deploy-repo copy would drift from the image.
- What differs per environment is addresses and secrets, which env vars already override (`r_assist/agent.py`: `<SERVER>_URL` replaces a server's `url`).

**Limit:** an env var can replace a server's URL but not remove the server. An environment that needs a different set of MCP servers still mounts its own `mcp_servers.yaml` (or the app gains a toggle).
