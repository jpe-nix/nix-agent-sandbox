# nix-agent-sandbox

Nix-built OCI runtime for fully autonomous AI coding agents (Claude Code,
Codex CLI, Qwen Code, ZCode, OpenCode, and Cursor Agent). The container is the
permission boundary: inside it,
every tool runs with all approvals bypassed; outside it, nothing changes
except a pushed branch/PR.

Architecture: [docs.jacobpevans.com/autonomous-agents](https://docs.jacobpevans.com/autonomous-agents/overview)

## What this repo owns

- `packages.<linux>.agent-image`: OCI image with coding CLIs, ZCode Web/Server,
  Vikunja/Zammad MCP, git/gh/nix, repo checks, and nix-ai rendered configs.
- `packages.*.agent-cli`: `agent run|shell` dispatches through Apple `container`
  on macOS or Docker, locally or remotely with `--host`.
- `packages.*.agent-dispatch`: `agent-dispatch` and `dispatch-ssh` run the job
  dispatcher for the sandbox Docker host ([below](#host-dispatcher)).
- `packages.*.ci-resolver`: `ci-resolver` reconciles failed workflow runs into
  check runs, dispatcher jobs, and review requests.
- `packages.*.untrusted-job`: SSH runner for untrusted, non-zero-data-retention
  executors, with JSON output and an approved repository subset.
- `homeManagerModules.untrusted-job`: Optional client package and configuration
  for a restricted SSH alias and native Web/Server URL.
- `lib.egressDomains`: Egress allowlist enforced by the Docker host's CONNECT
  proxy.
- `lib.taskProfiles`: Task profiles list the environment variables each
  `--profile` requires.
- `lib.repoGroups`: Named repo groups.
- `.github/workflows/build-image.yml`: Builds both architectures and publishes
  the multi-arch manifest to GHCR.

## Installation

```sh
# Run the dispatch CLI directly from the flake
nix run "github:dryvist/nix-agent-sandbox?ref=vN" -- run --tool claude "task..."

# Or install it into a profile / home-manager packages
nix profile install "github:dryvist/nix-agent-sandbox?ref=vN#agent-cli"
```

The agent image itself is published by CI to
`ghcr.io/jpe-nix/nix-agent-sandbox/agent:latest` (multi-arch); the CLI
pulls it on first use. Building the image locally requires a Linux
builder: `nix build .#agent-image`.

## Untrusted job runner

`untrusted-job` submits batch work to the restricted dispatcher for untrusted,
non-zero-data-retention executors. Its configuration
contains the SSH alias, approved non-sensitive repository subset, and the SSO
URL of the always-on native Web/Server session. The Home Manager module is
disabled by default and requires an explicit repository list when enabled.
An entry may be an exact `owner/repo` or an `owner/*` pattern.
The `zcode-job` command remains as a compatibility alias.
The `start` syntax is `untrusted-job start --tool <tool> [--profile
trusted-local] <owner/repo> <prompt>`.

```sh
untrusted-job repos
untrusted-job live
untrusted-job start --tool opencode-qwencloud "$repo" "$prompt"
untrusted-job start --tool qwen-code-local --profile trusted-local "$repo" "$prompt"
untrusted-job status "$job_id"
untrusted-job result "$job_id"
untrusted-job continue "$job_id" "$message"
untrusted-job cancel "$job_id"
```

`start` and `continue` poll until the job ends and print one line:
`DONE|<job-id>|<pr-url-or-no-pr>`, `PATCH_READY|<job-id>|no-pr`, or
`FAIL|<job-id>|<reason>`. `UNTRUSTED_JOB_WAIT`
sets the wait in seconds (default 240, clamped to 1–290); a timeout prints
`FAIL|<job-id>|timeout` and leaves the job running. When a `zcode` job fails
rate-limited or without provider balance (`exit 76`), the client retries once with
`UNTRUSTED_JOB_FALLBACK_TOOL` (default `qwen-code`) for the same repository and
prompt, and the replacement job id appears in every later line. The server
reports `retrying` while it starts a batch fallback, then retries the job once
inside the same job with
`AGENT_DISPATCH_FALLBACK_TOOL` (default `qwen-code`; empty disables), so the job
id stays the same and the client keeps waiting. Setting
`UNTRUSTED_JOB_FALLBACK_TOOL` empty disables the client fallback.
`UNTRUSTED_JOB_JSON=1` returns the immediate JSON response instead. Other
commands print JSON. `result`
requires a terminal job and includes `job`, `tool`, `repo`, `state`, `pr`, and
`duration`. Server-fallback results also include `fallback_from: zcode`. A
`patch-ready` result appends its reason and complete leak-scanned unified diff;
`status` and `result` exit successfully. `live` returns the configured SSO URL;
`repos` returns the approved subset.
Dispatcher results can end as `succeeded`, `patch-ready`, `no-change`,
`failed`, `cancelled`, `timeout`, `stalled`, `no_start`, or `backstop`.
The previous `ZCODE_JOB_*` environment variable names remain accepted, with
the `UNTRUSTED_JOB_*` names taking precedence.
`start --tool` selects `opencode-qwencloud` (default), `zcode`, `opencode`,
`opencode-local`, `qwen-code-qwencloud`, `qwen-code-local`,
`cursor-agent`, or `claude-router`. The old names `opencode-qwen` and
`qwen-code` remain working aliases for their Qwen Cloud profiles. The
dispatcher reports the requested tool, and each job reports the tool it ran
under. `--profile trusted-local` is
accepted only for `*-local` tools, but private repositories remain refused until
the host has an exact repository allowlist; the current owner-level allowlist is
not sufficient. Untrusted tools remain public-only. `UNTRUSTED_OK=public` is an
invocation marker for those untrusted tools, not proof that a repository is
public. Unapproved repositories and unknown tools fail before SSH.
Continuations and cancellations verify the job's tool and repository before
sending a mutation.
The dispatcher independently checks its current repository access.

Requests contain the repository or job id and task text. Polls use separate
SSH calls bounded by the remaining wait. Exit 64 indicates invalid input or configuration;
exit 1 indicates an invalid response or unavailable result; transport failures
preserve the SSH or timeout exit code. Errors are JSON objects with `error`.

The shared `ai-delegation` plugin's `delegate-to-ai` skill owns content
eligibility and trusted verification of the returned draft PR.

## Usage

```sh
# One-shot autonomous run against a repo; output is a branch + PR. Start it
# through the dispatcher. Local `agent run --repo` is retired; it exits and
# prints this command instead.
untrusted-job start --tool opencode-qwencloud dryvist/some-repo \
  "fix the flaky test in ci.yml"

# Qwen Code through the dispatcher; router credentials come from its host-side
# profile, while the per-call AGENT_MODEL selects the Qwen Cloud alias.
UNTRUSTED_OK=public AGENT_MODEL="qwencloud-fast" \
  untrusted-job start --tool qwen-code-qwencloud dryvist/some-repo \
  "fix the failing test"

# Debug shell inside the image (add --host to debug on the Docker host)
agent shell
```

The entrypoint refuses to start unless `AGENT_SANDBOX=1` (set only by the
image) and the uid is non-root. The autonomous configs are never rendered
onto a host filesystem by any code path.

Dispatched jobs authenticate through OpenBao Agent with a one-use,
response-wrapped AppRole SecretID. Agent injects selected credentials into the
tool process or its mode-0600 MCP config; dispatched-job files are removed at exit.

## Host dispatcher

`agent-dispatch` runs on the sandbox Docker host. A repo job is one disposable
container plus one named Docker volume, `agent-job-<id>`, mounted at
`/home/agent/work`. A repo-less ZCode terminal gets a read-only workspace with
the public mirror URL placeholder and no repo volume. Each verb prints one JSON
object.

```sh
agent-dispatch start <tool> <owner/repo> <prompt>
agent-dispatch fix <tool> <owner/repo> <branch> <expected-sha> <prompt>
agent-dispatch start --tty <tool> <owner/repo>
agent-dispatch continue <job-id> <message>
agent-dispatch status <job-id>
agent-dispatch cancel <job-id>
agent-dispatch refresh
agent-dispatch check
```

- **Tools**: `zcode`, `opencode`, `opencode-local`,
  `opencode-qwencloud`, `qwen-code-local`, `qwen-code-qwencloud`,
  `cursor-agent`, and `claude-router`; `opencode-qwen` and `qwen-code` remain
  aliases for the corresponding Qwen Cloud tools. Job ids are `j-` plus 16 hex
  digits. A batch
  job needs a credential that works without a person:
  `opencode` and `opencode-local` use `AGENT_ROUTER_BASE_URL` and separate
  router keys: `opencode` uses `sandbox_agent_router_llm_router_key` with the
  first `go-*` model id available to its key, and `opencode-local` uses
  `sandbox_agent_local_router_llm_router_key` with router group `medium`.
  `zcode` reads `ZAI_API_KEY` from OpenBao
  `ext-ai/data/zai/main/rw`; ZCode selects its own model.
  `qwen-code-local` uses the local router group. The Qwen Cloud tools use the
  router key and `AGENT_MODEL`; its accepted aliases are `qwencloud-fast`
  (the default), `qwencloud-balanced`, and `qwencloud-max`. `cursor-agent` batch runs use `CURSOR_API_KEY`, `--print`,
  `--output-format text`, and `--force` for prompt-free edits. They use the
  tool's default model; `--tty` keeps interactive sign-in. `shell` is accepted
  only by `fix`: it runs the task text as a `bash` command and needs no model
  credential. `claude-router` batch runs drive the Claude Code CLI headless
  against the router's `medium` capability with the same key; the router picks the model
  per request and it has no terminal session.
  Each tool runs under its own OpenBao AppRole, and `fix` runs use the read
  role. Batch `zcode` reads its Z.ai key inside the container from
  `ext-ai/data/zai/main/rw#ZAI_API_KEY`; the dispatcher does not deliver it.
  `opencode-qwen` uses the validated Qwen Cloud model alias. Qwen Cloud tools
  are accepted only for public repositories. Local tools
  accept `--profile trusted-local`, but private repositories remain refused
  until the host has an exact repository allowlist; the current owner-level
  allowlist is not sufficient. `cursor-agent` reads its API key through its
  per-tool AppRole. `opencode`, `opencode-local`, and the
  Qwen Cloud OpenCode profile read their selected router key from
  `secret/data/apps/sandbox-agent-router` and have no tracker access. Other
  tools keep the shared `sandbox-agent-read` and `sandbox-agent-write` roles,
  which also read the Vikunja and Zammad tokens.
- **Repositories**: owners are limited to the comma-separated owner allowlist
  the host supplies in `AGENT_REPO_ALLOWLIST`, minus the owner denylist in
  `AGENT_REPO_DENYLIST`. A missing or malformed list refuses every job. For
  untrusted tools, the default branch must be public and have an active ruleset
  that requires a pull request. A `trusted-local` job remains refused for a
  private repository until the host has an exact repository allowlist; the
  current owner-level allowlist is not sufficient. After the mint, the
  dispatcher checks the repository with the job's token. It refuses any other
  repository and revokes that token. Classic branch protection is not readable
  with the job token and does not count.
- **Output**: the container publishes `agent/<tool>/<job-id>` and opens a ready
  PR with no label. Every branch requires signed commits, so the run's tree reaches
  GitHub as one commit created through the Git Data REST API, which GitHub signs
  for the job's App token like `createCommitOnBranch` commits. It carries file
  contents with their git mode (100644 or 100755): a symlink, a submodule, or a
  real mode change is refused, and a change larger than `AGENT_PUBLISH_MAX_BYTES`
  encoded (default 8 MiB) fails whole. The dispatcher records the PR URL only
  when it points at the job's repo. The job's clone also fetches every pull
  request head, so pull request N is available as `origin/pr/N`. Before the
  run reports the PR, the entrypoint marks a draft ready and disarms an armed
  auto-merge; a green run cannot merge itself before the required review.
- **`continue`** starts a new container on the same workspace and branch.
- **`fix`** applies a change to the named branch at the expected 40-character
  commit. Its prompt starts with a
  `CI-RESOLVER headline=<urlencoded> attempt=<1-9> tier=<t1|t2|t3>
  signature=<12 lowercase hex>` line; the remaining prompt is the task. The
  dispatcher publishes the validated change with an API-created commit. It
  refuses workflow and other `.github/` edits, test deletions, added suppression
  lines, and changes over `AGENT_FIX_MAX_FILES`
  (default 20). If the branch did not exist, it creates it at the expected
  commit and opens a PR to the repository's default branch with no label. Tools
  other than `shell` open that PR as a draft; `shell` results open ready. Fix
  jobs run once and report the created commit
  oid, or an empty `commit` field when there is no change. A workflow or other
  `.github/` edit that passes the remaining checks ends as `patch-ready`: the
  complete unified diff is available in `untrusted-job result` for a trusted caller
  to review and publish. The entrypoint uses exit code 67 for a workflow-path
  diff, which the dispatcher maps to this terminal state. It creates no GitHub
  branch, commit, or pull request.
- **`cancel`** kills the container. **`refresh`** settles runs whose waiter
  has gone and removes finished jobs older than `AGENT_DISPATCH_RETENTION`.
- **`check`** logs in once and revokes the token. When the login fails, or a
  credential file is missing, it posts the same login alert a job would and
  exits 1. Run it from a timer so a broken credential shows up before a job
  needs it. It is not reachable over SSH.
- **`--tty`** runs the job on the caller's terminal (`ssh -t`, verb `tty`).
  The container gets a TTY and runs the tool's own interactive session with no
  prompt. A repo-less terminal is available only for `zcode`; it has no GitHub
  token, repo volume or publishing step, and clones use the public tree in
  `GIT_MIRROR_URL`. Repo-bound sessions retain the existing publish flow. A
  tool whose profile sets `ttyLogin` (zcode, opencode, cursor-agent)
  signs in by hand inside the session and gets no router key or provider key. A
  hang-up or detach kills the container and the run settles as cancelled. A
  terminal job has no `continue`.
- **Supervision**: every five minutes, the dispatcher checks for new container
  log bytes or changes in the job work tree and appends a check-in to the launch
  event stream. Three empty check-ins end the run as `stalled`. A run with no
  start record after 60 seconds ends as `no_start`. Progress allows a run to
  continue until the four-hour `backstop`; `timeout` remains for token lease
  expiry.
- **Results**: dispatcher responses include the last 200 redacted container log
  lines, at most 16 KiB, keeping the final tool error available when a run fails. Each finished
  run posts a fixed six-line result (job, tool, repo, state, PR URL, duration)
  to ntfy only when `AGENT_DISPATCH_NTFY_JOBS=1`; that record contains no model
  output. The dispatcher files no tracker task for a run.
- **Kept work**: when a repo job ends, in any state, the dispatcher reads the
  work tree against `origin/HEAD` in a container with no network and the job
  volume read-only. A diff is saved as `patches/<job>-<run>.patch` in the state
  directory, and the job JSON carries `changes` (`files`, `lines`, `patch`;
  `unknown` when the volume cannot be read; `over_cap` when the diff exceeds
  the cap and is dropped). Each finished run appends one JSON line, without
  model output, to `jobs.jsonl` in the state directory.

The image also runs the upstream ZCode Web/Server and includes
`zcode-web-task`. The task client reads a prompt from stdin and writes a JSON
`created` event with the native task id before sending it, followed by a
terminal event. Its `start <workspace-name>` and `resume <task-id>
<workspace-name>` commands use the same persistent workspace and task store as
the Web UI. The service environment file (by default
`/run/agent-service.env`) contains `ZAI_SUBSCRIPTION_KEY` and
`AGENT_WEB_TOKEN`. The supervisor configures the native Z.ai provider from the
subscription key, and ZCode uses its saved model selection for each task. The
entrypoint loads the credentials for the supervisor, and the task client leaves
model selection to ZCode. A controller's own cancellation or timeout state
takes precedence over a native task's terminal outcome.

`dispatch-ssh` is the forced command for an `authorized_keys` entry. It
reads `SSH_ORIGINAL_COMMAND` and accepts only the seven verbs. `tty <tool>` is
accepted without a repository only for `zcode`; repo-bound `tty <tool>
<owner/repo>` remains available to the supported tools. Extra words are
refused. `tty` is refused without a terminal, so the entry needs the `pty`
option. It passes each
word to `agent-dispatch` as its own argument, and the prompt is the rest of
the line. No shell evaluates the line, and `agent-dispatch` validates every
value: the tool allowlist, the `owner/repo` pattern, the job-id pattern and
the prompt (16 KiB, no control characters other than tab and newline).

### Credentials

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

### Environment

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

### Container inputs

| Input | Meaning |
| --- | --- |
| `AGENT_TOOL`, `AGENT_PROFILE` | Tool and profile |
| `AGENT_REPO`, `AGENT_RUN_ID` | Repo and job id |
| `AGENT_MODE=fix`, `AGENT_BRANCH` | Fix mode and branch |
| `AGENT_EXPECTED_SHA` | Expected branch head |
| `AGENT_CONTINUE=1` | a continued run on an existing workspace |
| `AGENT_TTY=1` | Run the tool's interactive session on the attached terminal |
| `AGENT_OPENCODE_CONTEXT_TOKENS` | Context tokens for the `opencode-local` model's `limit` block |
| `AGENT_OPENCODE_OUTPUT_TOKENS` | Output tokens for that `limit` (8192 when unset) |
| `~/.agent-env` | Start GitHub/profile keys; fix profile/router keys |
| `~/.agent-prompt` | the prompt or message |
| `~/work/.agent-pr-url` | Written after exit; read by the dispatcher |

## CI resolver workbook

`ci-resolver` reads workbook entries from `CI_RESOLVER_WORKBOOK_DIR`: the
`automation/ci-workbook/*.md` OKF fragments of `ai-llm-prompts` (`index.md`
is skipped). An entry's one-line `ci_workbook` frontmatter field is a JSON
object with `id`, `class` (`aggregate`, `transient`, `never_retry`,
`deterministic`, `recipe` or `human`), `match.log` and the optional
`fix.command` and `reproduce`; the body is the recipe. A `deterministic` entry
runs its `fix.command` through the dispatcher's `shell` tool (the deterministic path).
`ci-resolver learn --workbook-repo <checkout>` writes `learned-<signature>.md`
entries into that checkout's `automation/ci-workbook/`; it changes files only.

### CI resolver environment

| Name | Use |
| --- | --- |
| `CI_RESOLVER_APP_ID` | GitHub App ID for checks; needed for automatic merges |

`CI_RESOLVER_MODEL_TIERS` sets the ordered, comma-separated model tiers.
The resolver uses `t2` for `opencode-local` and `t3` for the Qwen Cloud fallback.
The default, `t2,t3`, tries the local profile first and Qwen Cloud only after
`t2` fails for the same signature. The currently accepted orders are `t2` and
`t2,t3`; `t4` is unsupported. The Qwen Cloud tier is skipped for private
repositories. Set `t2` for local fixes only.

## Safety model

- **Filesystem/process**: disposable container, non-root, `--rm`. On the
  docker runtime, runs are resource-capped (`--memory` / `--cpus` /
  `--pids-limit`) and hardened (`--security-opt no-new-privileges`,
  `--cap-drop ALL`). Local `agent` runs use `AGENT_TIMEOUT` (default 3600s).
  `agent-dispatch` checks progress every five minutes, ends three empty checks
  as `stalled`, and uses a four-hour `backstop`. Resource defaults live in
  `nix/hardening.nix`; the local timeout default lives in `nix/agent-cli.nix`.
- **Secret egress**: before publishing, the entrypoint runs `gitleaks` on every
  new commit of the run, including commits the tool made itself, and stops
  (redacted output) on a finding. In fix mode the host publisher also runs
  the pinned image's `gitleaks` over the decoded additions, in a fresh
  container with no network and a read-only mount, and refuses on a finding.
- **Session and event records**: a `--host` run bind-mounts a per-run host
  spool dir onto the Claude and Codex session subdirs (`~/.claude/projects`,
  `~/.codex/sessions`) and the ZCode CLI event log dir (`~/.zcode/cli/log`)
  under `/var/lib/agent-sandbox/spool/<run-id>/`, so their
  records outlive `--rm`. A host-side Cribl Edge shipper can tail them; the host
  provisioning creates the spool root and prunes old runs. Only the record
  subdirs are mounted — never the state-home roots,
  which hold the baked autonomous configs and the injected OAuth creds.
- **Credentials**: the selected task profile determines the variables a run
  may receive. The residual deny list is shared with `jpe-nix/nix-ai` and
  rendered into each supported tool's native format.
  Risk: an OAuth refresh occurring inside the container could rotate the
  token and leave the workstation's copy stale, since both would then be
  racing to hold the current refresh token. Not yet observed in canary use;
  treat a "please re-authenticate" prompt on the workstation after an agent
  run as the signal to watch for.
- **Network**: on a remote Docker host, containers join an internal-only
  Docker network whose sole route out is a CONNECT proxy allowlisting
  `lib.egressDomains`.
- **Secrets**: the container receives only the fixed credential list and the
  variables its `--profile` names, from the caller's environment. No GitHub
  token is forwarded into a local run.
- **Durability**: git. The branch/PR is the only thing that survives the run.
