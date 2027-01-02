# Host dispatcher configuration

## Credentials

Start jobs get a GitHub token scoped to exactly their repo, with `contents` and
`pull_requests` write. Fix jobs use a `contents: read` token for repository
checks and revoke it before container creation; the host mints the write token
after the container exits. The dispatcher fails closed when a token lists any
other repo. Notifications and continuations reuse the job's host-side token;
the dispatcher renews it while a container runs and revokes it when the job
is pruned or its lease expires.
The dispatcher sends one role-and-reason alert when a service login is refused.

Before a container starts, the dispatcher copies one mode-0600 `.agent-env`
file and the prompt into its home directory. It contains the GitHub token for
start jobs, the OpenBao address, the selected sandbox AppRole id and wrapped
SecretID, the public mirror URL, service URLs, and profile values. The
OpenBao Agent unwraps the one-use SecretID and reads the router key field
selected by the tool profile from `secret/data/apps/sandbox-agent-router`. It
reads Vikunja and Zammad tokens from `secret/data/apps/sandbox-agent` and
creates per-tool MCP configuration.
The AppRole policy grants read access to both leaves. Its token has a
server-side 15-minute TTL. The host supplies the Z.ai plan key from the
external leaf only for profiles that request it. The container reads no other
OpenBao paths. Service credentials, host paths and the Docker socket are not
passed as container arguments or mounts.

## Environment

| Name | Use |
| --- | --- |
| `BAO_ADDR` | OpenBao endpoint passed to the container |
| `AGENT_REPO_ALLOWLIST` | Comma-separated repository owner allowlist |
| `AGENT_PRIVATE_REPO_ALLOWLIST` | Exact `owner/repo` list for `--profile trusted-local`; others refused, a malformed entry refuses all |
| `AGENT_REPO_DENYLIST` | Comma-separated repository owner denylist |
| `AGENT_DISPATCH_NTFY_TOPIC` | Result and alert topic (`ai-jobs` default) |
| `AGENT_DISPATCH_NTFY_JOBS` | Post results to ntfy when `1` (default off) |
| `AGENT_ROUTER_BASE_URL` | Router endpoint for profiles with a router key |
| `AGENT_MODEL` | Qwen Cloud router alias: `qwencloud-fast` (default), `qwencloud-balanced`, or `qwencloud-max` |
| `AGENT_DISPATCH_STATE_DIR` | job state (default `/var/lib/agent-dispatch`) |
| `AGENT_SPOOL_DIR` | Launch event spool root (default `/var/lib/agent-sandbox/spool`) |
| `AGENT_DISPATCH_RETENTION` | seconds a finished job is kept (default 86400) |
| `AGENT_PATCH_RETENTION` | seconds a saved patch is kept (default 1209600) |
| `AGENT_PATCH_MAX_BYTES` | size cap of a saved patch (8 MiB default) |
| `AGENT_FIX_MAX_CONCURRENT` | running fix jobs allowed at once (default 3) |
| `AGENT_FIX_MAX_FILES` | files a fix job may publish (default 20) |
| `AGENT_PUBLISH_MAX_BYTES` | Encoded change/fix output cap (8 MiB default) |
| `AGENT_IMAGE`, `AGENT_NETWORK`, `AGENT_PROXY_URL` | As for `agent` |
| `AGENT_MEMORY`, `AGENT_CPUS` | As for `agent` |
| `AGENT_PIDS_LIMIT` | As for `agent` |
| `AGENT_TIMEOUT` | Local `agent` runs only |
| `AGENT_OTEL_RESOURCE_ATTRIBUTES` | Optional OpenTelemetry labels for every job container and launch event; the tool's name becomes `service.name` |
| `AGENT_PACKAGE_INDEX_URL` | Optional Python package index; sets `UV_INDEX_URL`, `PIP_INDEX_URL`, and `PIP_TRUSTED_HOST` for HTTP |

Profile fields read: external profile values requested by a tool, and fields
from the router-key and tracker-token leaves used by the entrypoint.
Result
delivery uses `NTFY_URL` and `NTFY_AI_JOBS_TOKEN`. The host provides `docker`, `curl` and `setsid`.

## Container inputs

| Input | Meaning |
| --- | --- |
| `AGENT_TOOL`, `AGENT_PROFILE` | Tool and profile |
| `AGENT_REPO`, `AGENT_RUN_ID` | Repo and job id |
| `AGENT_MODE=fix`, `AGENT_BRANCH` | Fix mode and branch |
| `AGENT_EXPECTED_SHA` | Expected branch head |
| `AGENT_CONTINUE=1` | a continued run on an existing workspace |
| `AGENT_TTY=1` | Run the tool's interactive session on the attached terminal |
| `AGENT_OPENCODE_CONTEXT_TOKENS` | Context tokens of the `opencode-local` model's `limit` block and of `codex-local` |
| `AGENT_OPENCODE_OUTPUT_TOKENS` | Output tokens for that `limit` (8192 when unset) |
| `~/.agent-env` | Start GitHub/profile keys; fix profile/router keys |
| `~/.agent-prompt` | the prompt or message |
| `~/work/.agent-pr-url` | Written after exit; read by the dispatcher |
