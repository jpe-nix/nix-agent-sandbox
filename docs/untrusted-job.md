# Untrusted job runner

`untrusted-job` submits batch work to the restricted dispatcher for untrusted,
non-zero-data-retention executors. Its configuration
contains the SSH alias, approved non-sensitive repository subset, and the SSO
URL of the always-on native Web/Server session. The Home Manager module is
disabled by default and requires an explicit repository list when enabled.
An entry may be an exact `owner/repo` or an `owner/*` pattern.
The `zcode-job` command remains as a compatibility alias.
The `start` syntax is `untrusted-job start --tool <tool> [--profile
trusted-local] [--research] <owner/repo> <prompt>`. `--research` works with
`zcode` only: the job reads web pages and answers with text. Its
[live test](research-live-test.md) shows that it can do nothing else.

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
