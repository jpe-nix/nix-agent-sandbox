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
- `packages.<linux>.agent-image-<tag>`: The same runtime with one coding tool:
  `codex`, `agy`, `zcode`, `qwen-code`, `opencode` or `cursor`; `base` has none.
  CI publishes each under its tag, and they share the layers of `base`.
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

Full command and behavior reference: [untrusted job documentation](docs/untrusted-job.md).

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

## Tools

`zcode`, `opencode`, `opencode-local`, `opencode-qwencloud`,
`qwen-code-local`, `qwen-code-qwencloud`, `cursor-agent`, `claude-router`, and
`codex-local`; `shell` is accepted only by `fix`. `opencode-qwen` and
`qwen-code` are Qwen Cloud aliases.

## Host dispatcher

[Command reference and runtime details](docs/host-dispatcher.md).

### Credentials

[Credential requirements](docs/host-dispatcher-details.md#credentials).

### Environment

[Environment variables](docs/host-dispatcher-details.md#environment).

### Container inputs

[Container input reference](docs/host-dispatcher-details.md#container-inputs).

## CI resolver workbook

[Workbook and environment reference](docs/ci-resolver-workbook.md).

### CI resolver environment

[CI resolver settings](docs/ci-resolver-workbook.md#ci-resolver-environment).

## Safety model

[Safety model details](docs/safety-model.md).
