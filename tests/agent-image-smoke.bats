#!/usr/bin/env bats

bats_require_minimum_version 1.5.0

setup() {
  export SANDBOX_IMAGE_UNDER_TEST="${AGENT_IMAGE_UNDER_TEST:-ghcr.io/jpe-nix/nix-agent-sandbox/agent:latest}"
}

@test "the image holds exactly its own agent CLIs, which print a version as uid 1000 without baked OpenCode provider config" {
  local expected
  case "${SANDBOX_IMAGE_UNDER_TEST##*:}" in
    latest) expected="claude codex cursor-agent opencode qwen zcode" ;;
    base) expected="" ;;
    cursor) expected=cursor-agent ;;
    qwen-code) expected=qwen ;;
    *) expected=${SANDBOX_IMAGE_UNDER_TEST##*:} ;;
  esac
  run docker run --rm --user 1000:1000 --entrypoint /bin/bash "$SANDBOX_IMAGE_UNDER_TEST" \
    -euo pipefail -c '
      test "$(id -u)" = 1000
      test ! -e /home/agent/.config/opencode/opencode.json
      found=()
      for binary in agy claude codex cursor-agent opencode qwen zcode; do
        command -v "$binary" >/dev/null || continue
        found+=("$binary")
        version="$("$binary" --version)"
        test -n "$version"
      done
      echo "found: ${found[*]}"
      test "${found[*]}" = "$1"
    ' smoke "$expected"
  [ "$status" -eq 0 ]
}

@test "a tool image starts with the layers of the base image" {
  local tag=${SANDBOX_IMAGE_UNDER_TEST##*:} base tool
  [ "$tag" != latest ] || skip "the image of all tools has its own layers"
  # An image script names the plan that fixes its layers, so neither image is loaded for this.
  base=$(grep -o '/nix/store/[^" ]*-conf.json' "$(nix build --no-link --print-out-paths ".#agent-image-base")")
  tool=$(grep -o '/nix/store/[^" ]*-conf.json' "$(nix build --no-link --print-out-paths ".#agent-image-$tag")")
  jq -en --slurpfile base "$base" --slurpfile tool "$tool" \
    '$base[0].store_layers as $shared | ($shared | length) > 1 and $tool[0].store_layers[:($shared | length)] == $shared'
}

@test "repo-check toolchain and find are on PATH as uid 1000 without network" {
  run docker run --rm --network none --user 1000:1000 --entrypoint /bin/bash "$SANDBOX_IMAGE_UNDER_TEST" \
    -euo pipefail -c '
      # Repo-check binaries match requiredBinaries in
      # nix/agent-image-toolchain.nix. find is a core image utility.
      for binary in actionlint ansible-lint ansible-playbook awk find jq markdownlint-cli2 nixfmt pre-commit pytest python3 ruff sed shellcheck yamllint yq; do
        command -v "$binary" >/dev/null
      done
      python3 -c "import pytest, yaml, jinja2"
      yq --version | grep -q "mikefarah/yq.*v4\."
      test "$(npm config get ignore-scripts)" = true
    '
  [ "$status" -eq 0 ]
}

@test "a job that only leaves caches and build output stages nothing" {
  run docker run --rm --network none --user 1000:1000 --entrypoint /bin/bash "$SANDBOX_IMAGE_UNDER_TEST" \
    -euo pipefail -c '
      test "$(git config --system core.excludesFile)" = /etc/gitignore
      cd "$(mktemp -d)"
      git init -q
      mkdir -p tests/__pycache__ node_modules/pkg
      touch tests/__pycache__/test_x.cpython-314.pyc node_modules/pkg/index.js .DS_Store
      ln -s /nix/store result
      git add -A
      test -z "$(git status --porcelain)"
      mkdir -p lib build src/tags
      touch tests/test_x.py .envrc lib/x.nix build/x.sh src/result-parser.ts src/tags/index.ts result-parser.ts
      git add -A
      test "$(git diff --cached --name-only | sort | tr "\n" " ")" = ".envrc build/x.sh lib/x.nix result-parser.ts src/result-parser.ts src/tags/index.ts tests/test_x.py "
    '
  [ "$status" -eq 0 ]
}

@test "the image carries this repository's host scripts at a fixed path" {
  for script in agent-dispatch-result.sh agent-dispatch.sh dispatch-ssh.sh ci-resolver.py; do
    docker run --rm --network none --entrypoint cat "$SANDBOX_IMAGE_UNDER_TEST" \
      "/etc/agent-sandbox-scripts/$script" | cmp - "$BATS_TEST_DIRNAME/../scripts/$script"
  done
}

@test "image environment contains no credential field or OpenBao address" {
  docker image inspect --format '{{json .Config.Env}}' "$SANDBOX_IMAGE_UNDER_TEST" |
    jq -e '
      all(.[];
        ((split("=")[0] | test("key|token|secret|password|credential|openbao|bao[_-]?addr|vault"; "i")) | not)
      ) and
      all(.[];
        ((split("=")[1:] | join("=") | test("openbao|vault|bao\\.test"; "i")) | not)
      )
    ' >/dev/null
}
