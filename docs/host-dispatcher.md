# Host dispatcher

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
  `cursor-agent`, `claude-router`, and `codex-local`; `opencode-qwen` and `qwen-code` remain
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
  per request and it has no terminal session. `codex-local` runs the Codex CLI
  against the router's `medium` group with the same key as `opencode-local`; it
  uses no subscription sign-in.
  Each tool runs under its own OpenBao AppRole, and `fix` runs use the read
  role. Batch `zcode` reads its Z.ai key inside the container from
  `ext-ai/data/zai/main/rw#ZAI_API_KEY`; the dispatcher does not deliver it.
  `opencode-qwen` uses the validated Qwen Cloud model alias. Qwen Cloud tools
  are accepted only for public repositories. Local tools
  accept `--profile trusted-local`, but private repositories remain refused
  until the host has an exact repository allowlist; the current owner-level
  allowlist is not sufficient. `cursor-agent` reads its API key through its
  per-tool AppRole. `opencode`, `opencode-local`, `codex-local`, and the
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
  model output, to `jobs.jsonl` in the state directory. For a `trusted-local`
  job that succeeded, `status` also returns the diff itself in `patch`, after
  gitleaks and a search for the job's own credentials; otherwise it is empty.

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

Details for credentials, environment, and container inputs: [dispatcher configuration](host-dispatcher-details.md).
