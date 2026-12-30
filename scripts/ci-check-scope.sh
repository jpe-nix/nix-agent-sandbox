#!/usr/bin/env bash
set -euo pipefail

event=${1:?event name required}
ref=${2:?git ref required}
shift 2

image=false
# Each target names a flake check, checks.<system>.<target>.
targets=()

add_target() {
  local candidate=$1 existing
  for existing in "${targets[@]}"; do
    [[ $existing == "$candidate" ]] && return
  done
  targets+=("$candidate")
}

if [[ $event == push && $ref == refs/heads/main ]]; then
  # The workflow's own suite job runs the full flake suite on this event.
  image=true
elif [[ $event == workflow_dispatch ]]; then
  # Manual runs stay bounded; the post-merge main push owns the full suite.
  add_target agent-cli-spool
elif [[ $event == pull_request ]]; then
  for path in "$@"; do
    case $path in
      flake.nix|flake.lock|nix/checks.nix|nix/checks-extra.nix)
        for target in agent-cli agent-dispatch agent-cli-spool ci-resolver untrusted-job untrusted-job-module sandbox-contract agent-image; do
          add_target "$target"
        done
        image=true
        ;;
      nix/agent-cli.nix|scripts/agent-cli.sh|tests/agent-cli-spool.bats)
        add_target agent-cli
        add_target agent-cli-spool
        ;;
      nix/hardening.nix)
        # Imported by both agent-cli.nix and agent-dispatch.nix.
        add_target agent-cli
        add_target agent-cli-spool
        add_target agent-dispatch
        ;;
      nix/agent-dispatch.nix|scripts/agent-dispatch.sh|scripts/agent-dispatch-result.sh|scripts/dispatch-ssh.sh|scripts/entrypoint.sh|templates/bao-agent/*|tests/agent-dispatch.bats|tests/agent-bao-agent.bats|tests/fixtures/*|tests/stubs/*)
        add_target agent-dispatch
        ;;
      scripts/ci-resolver.py|tests/test_ci_resolver.py)
        add_target ci-resolver
        ;;
      nix/untrusted-job.nix|nix/zcode-job.nix|scripts/zcode-job.sh|tests/zcode-job.bats|scripts/untrusted-job.sh|tests/untrusted-job.bats|tests/ssh-stub.sh|scripts/zcode-web-task.mjs|scripts/zcode-web-supervisor.mjs|tests/zcode-web-model.test.mjs|tests/zcode-research-tools.test.mjs)
        add_target untrusted-job
        ;;
      nix/untrusted-job-module.nix|nix/zcode-job-module.nix)
        add_target untrusted-job-module
        ;;
      nix/task-profiles.nix|nix/egress-domains.nix|nix/repo-groups.nix)
        add_target sandbox-contract
        ;;
      nix/agent-image.nix|nix/zammad-mcp.nix|scripts/zammad-mcp.sh|tests/agent-image-smoke.bats|nix/agent-image-*.nix)
        add_target agent-image
        image=true
        ;;
      .github/workflows/build-image.yml|scripts/ci-check-scope.sh|tests/ci-check-scope.sh)
        # The in-workflow contract test validates changes to the selector itself.
        ;;
      scripts/*|nix/*|tests/*)
        printf 'No CI flake-check mapping for changed path: %s\n' "$path" >&2
        exit 2
        ;;
      *) ;;
    esac
  done
fi

targets_csv=$(IFS=,; printf '%s' "${targets[*]}")
if [[ -n ${GITHUB_OUTPUT:-} ]]; then
  {
    printf 'image=%s\n' "$image"
    printf 'targets=%s\n' "$targets_csv"
  } >> "$GITHUB_OUTPUT"
else
  printf 'image=%s\ntargets=%s\n' "$image" "$targets_csv"
fi
