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
