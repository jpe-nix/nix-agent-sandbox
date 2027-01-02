#!/usr/bin/env bats
# agent-dispatch and dispatch-ssh: argument validation, docker arguments,
# credential delivery, fail-closed minting and the fixed-format result.
# docker, curl and setsid are stubs (tests/stubs); no test reaches a live
# service.
#
# AGENT_DISPATCH_BIN is the built package's bin dir (the flake check sets
# it); ENTRYPOINT is scripts/entrypoint.sh.

bats_require_minimum_version 1.5.0

SECRETS=(role-id-value secret-id-value unsupported-secret-value
  qwen-code-router-secret-value opencode-router-secret-value cursor-router-secret-value
  cursor-secret-value sandbox-agent-secret-id-value qwen-code-router-secret-value
  vikunja-secret-value zammad-secret-value
  sandbox-router-secret-value sandbox-agent-role-id-value sandbox-agent-wrapped-id-value
  splunk-search-secret-value ntfy-secret-value ntfy-alert-token ghs_minted_secret s.tok)

setup() {
  export BATS_TEST_DIRNAME
  : "${AGENT_DISPATCH_BIN:?set AGENT_DISPATCH_BIN to the agent-dispatch bin dir}"
  unset -f date timeout sleep 2>/dev/null || true
  export STUB_DIR="$BATS_TEST_TMPDIR/stub"
  mkdir -p "$STUB_DIR"
  export BAO_BIN="$BATS_TEST_DIRNAME/stubs/bao"
  : >"$STUB_DIR/argv.log"
  : >"$STUB_DIR/calls.log"
  cp "$BATS_TEST_DIRNAME/fixtures/bucket.json" "$STUB_DIR/"
  cp "$BATS_TEST_DIRNAME/fixtures/cursor-external.json" "$STUB_DIR/"
  export REAL_GIT="$(command -v git)"
  unset STUB_FIX_DIR STUB_FIX_CONTAINERS STUB_FIX_RUNNING_COUNT STUB_FIX_BRANCH_EXISTS \
    STUB_FIX_PS_FAIL STUB_CONTENTS_404 STUB_BASE_CONTENT STUB_BASE_TOO_LARGE STUB_HEAD_MOVED STUB_DEFAULT_BRANCH \
    STUB_FIX_PR_URL STUB_DOCKER_LOG_FILE STUB_EXIT STUB_SCOPE_REPO \
    STUB_EXIT_SEQUENCE STUB_NTFY_COUNT STUB_EXPECT_RETRYING STUB_CREATE_FAIL_ON STUB_CANCEL_ON_CREATE STUB_CANCEL_ON_START \
    STUB_PR_CREATE_FAIL STUB_PR_DRAFT STUB_PR_VIEW_FAIL STUB_PR_VIEW_EMPTY_URL \
    STUB_PR_AUTO_MERGE STUB_PR_READY_FAIL STUB_PR_MERGE_FAIL STUB_PR_LIST_JSON \
    STUB_PROPERTY_VALUE STUB_PROPERTY_MISSING \
    STUB_PROPERTY_HTTP_ERROR STUB_PROPERTY_INVALID_JSON STUB_ROUTER_CURL_FAIL \
    STUB_ROUTER_HTTP_STATUS STUB_ROUTER_MODELS STUB_ROUTER_RESPONSE STUB_LOGIN_ERROR \
    STUB_REPO_PRIVATE STUB_WORK_DIFF STUB_WORK_DIR STUB_WORK_FAIL STUB_FAKE_CLOCK STUB_TIME_STEP STUB_LOG_EVERY_WAIT \
    AGENT_PRIVATE_REPO_ALLOWLIST AGENT_MODEL AGENT_PACKAGE_INDEX_URL AGENT_OTEL_RESOURCE_ATTRIBUTES
  unset AGENT_DISPATCH_FALLBACK_TOOL ZCODE_JOB_FALLBACK_TOOL
  export PATH="$BATS_TEST_DIRNAME/stubs:$PATH"
  export AGENT_DISPATCH_STATE_DIR="$BATS_TEST_TMPDIR/state"
  export AGENT_SPOOL_DIR="$BATS_TEST_TMPDIR/spool"
  export AGENT_DISPATCH_APPROLE_DIR="$BATS_TEST_TMPDIR/approle"
  mkdir -p "$AGENT_DISPATCH_APPROLE_DIR"
  printf 'role-id-value\n' >"$AGENT_DISPATCH_APPROLE_DIR/role_id"
  printf 'secret-id-value\n' >"$AGENT_DISPATCH_APPROLE_DIR/secret_id"
  chmod 0400 "$AGENT_DISPATCH_APPROLE_DIR/role_id" "$AGENT_DISPATCH_APPROLE_DIR/secret_id"
  export BAO_ADDR=https://bao.test
  export AGENT_ROUTER_BASE_URL=https://router.test/v1
  export GIT_MIRROR_URL=https://mirror.test/public
  export VIKUNJA_URL=https://vikunja.test/api/v1
  export ZAMMAD_URL=https://zammad.test/api/v1
  export AGENT_DISPATCH_NTFY_ALERT_URL=https://ntfy.test
  export AGENT_DISPATCH_NTFY_ALERT_TOKEN=ntfy-alert-token
  export AGENT_REPO_ALLOWLIST=dryvist,JacobPEvans,JacobPEvans-ai,JacobPEvans-personal,jpe-ai-agents,blocked-owner,another-blocked
  export AGENT_REPO_DENYLIST=blocked-owner
  # Most cases use a per-job ntfy marker as the setsid stub's completion signal.
  export AGENT_DISPATCH_NTFY_JOBS=1
}


dispatch() { "$AGENT_DISPATCH_BIN/agent-dispatch" "$@"; }
ssh_cmd() { SSH_ORIGINAL_COMMAND="$1" "$AGENT_DISPATCH_BIN/dispatch-ssh"; }
# make_dispatcher <profiles-json>: a copy of agent-dispatch whose task profiles
# are the given JSON; prints its path.
make_dispatcher() {
  local bin="$BATS_TEST_TMPDIR/profile-bin" line
  mkdir -p "$bin"
  while IFS= read -r line; do
    if [[ $line == AGENT_TASK_PROFILES=* ]]; then
      printf '%s\n' "AGENT_TASK_PROFILES='$1'"
    else
      printf '%s\n' "$line"
    fi
  done <"$AGENT_DISPATCH_BIN/agent-dispatch" >"$bin/agent-dispatch"
  chmod +x "$bin/agent-dispatch"
  printf '%s\n' "$bin/agent-dispatch"
}
bash_stub() {
  { printf '#!%s\n' "$BASH"; cat; } >"$1"
  chmod +x "$1"
}
prepare_opencode_entrypoint() {
  local home=$1 tools=$2
  mkdir -p "$home" "$tools"
  printf '%s\n' '{"opencode":{"env":[],"routerKeyField":"opencode_router_key"}}' \
    >"$home/.agent-profiles.json"
  printf '%s\n' 'AGENT_ROUTER_BASE_URL=https://router.test/v1' \
    'AGENT_ROUTER_KEY=opencode-router-test-key' >"$home/.agent-env"
  bash_stub "$tools/id" <<'SH'
echo 1000
SH
  bash_stub "$tools/opencode" <<'SH'
printf '%s\n' "$@" >"$STUB_DIR/opencode-argv"
SH
}
run_opencode_entrypoint() {
  local home=$1 tools=$2
  run --separate-stderr env -i PATH="$tools:$PATH" HOME="$home" STUB_DIR="$STUB_DIR" \
    STUB_ROUTER_MODELS="${STUB_ROUTER_MODELS:-[\"small\",\"medium\",\"large\",\"go-mimo-flash\",\"go-deepseek-flash\"]}" \
    STUB_ROUTER_HTTP_STATUS="${STUB_ROUTER_HTTP_STATUS:-200}" \
    STUB_ROUTER_RESPONSE="${STUB_ROUTER_RESPONSE:-}" \
    STUB_ROUTER_CURL_FAIL="${STUB_ROUTER_CURL_FAIL:-}" \
    AGENT_SANDBOX=1 AGENT_TOOL=opencode AGENT_RUN_ID=run-opencode-test \
    AGENT_PROMPT='opencode prompt' bash -euo pipefail "$ENTRYPOINT"
}
assert_opencode_model() {
  local home=$1 model=$2
  [ "$(cat "$STUB_DIR/opencode-argv")" = \
    $'run\n--auto\n--print-logs\n--log-level\nwarn\n--model\nagent-router/'"$model"$'\nopencode prompt' ]
  jq -e --arg model "$model" \
    '.provider["agent-router"].models == {($model): {name: $model}}' \
    "$home/.config/opencode/opencode.json" >/dev/null
  [ "$(cat "$STUB_DIR/http.1.req")" = "GET https://router.test/v1/models" ]
  grep -Fxq 'Authorization: Bearer opencode-router-test-key' "$STUB_DIR/http.1.hdr"
  grep -Fxq 'User-Agent: dryvist-sandbox' "$STUB_DIR/http.1.hdr"
  grep -Fxq 'x-opencode-session: run-opencode-test' "$STUB_DIR/http.1.hdr"
  [ "$stderr" = "agent-entrypoint: opencode model $model (router order)" ]
  [ -z "$output" ]
  [[ $stderr != *opencode-router-test-key* && $output != *opencode-router-test-key* ]]
  ! grep -Fq 'opencode-router-test-key' "$STUB_DIR/argv.log"
}
assert_opencode_failed_closed() {
  local home=$1 reason=$2
  [ "$status" -eq 65 ]
  [[ $stderr == *"$reason"* ]]
  [ "$(grep -c . <<<"$stderr")" -eq 1 ]
  [ -z "$output" ]
  [ ! -e "$home/.config/opencode/opencode.json" ]
  [ ! -e "$STUB_DIR/opencode-argv" ]
  [[ $stderr != *opencode-router-test-key* && $output != *opencode-router-test-key* ]]
  ! grep -Fq 'opencode-router-test-key' "$STUB_DIR/argv.log"
}
run_tty_command() {
  local command=$1
  rm -f "$STUB_DIR/forced-argv"
  bash_stub "$STUB_DIR/agent-dispatch" <<'SH'
printf '%s\n' "$@" >"$STUB_DIR/forced-argv"
SH
  bash_stub "$STUB_DIR/bash-env" <<'SH'
function [() {
  if [[ "$#" -eq 3 && "$1" == -t ]]; then return 0; fi
  builtin [ "$@"
}
SH
  sed '/^export PATH=/d' "$AGENT_DISPATCH_BIN/dispatch-ssh" >"$STUB_DIR/dispatch-ssh"
  chmod +x "$STUB_DIR/dispatch-ssh"
  run env SSH_ORIGINAL_COMMAND="$command" PATH="$STUB_DIR:$PATH" \
    BASH_ENV="$STUB_DIR/bash-env" "$STUB_DIR/dispatch-ssh"
}

# create_args <n>: the n-th `docker create` argument list, into $a.
create_args() { mapfile -t a <"$STUB_DIR/create.$1"; }

fake_dispatch_clock() {
  printf '0\n' >"$STUB_DIR/clock"
  date() {
    if [ "$#" -eq 1 ] && [ "$1" = +%s ]; then
      local now
      now=$(cat "$STUB_DIR/clock")
      printf '%s\n' "$now"
    else
      command date "$@"
    fi
  }
  timeout() {
    if [ "$#" -ge 3 ] && [ "${STUB_FAKE_CLOCK:-}" = 1 ] && [ "$2" = docker ] && [ "$3" = wait ]; then
      shift
      "$@"
    else
      command timeout "$@"
    fi
  }
  export -f date timeout
  export STUB_FAKE_CLOCK=1 STUB_TIME_STEP=300
}

has_pair() {
  local i
  for ((i = 0; i < ${#a[@]} - 1; i++)); do
    if [ "${a[i]}" = "$1" ] && [ "${a[i + 1]}" = "$2" ]; then return 0; fi
  done
  echo "missing: $1 $2" >&2
  return 1
}

no_secret_on_a_command_line() {
  local s
  for s in "${SECRETS[@]}"; do
    if grep -qF -- "$s" "$STUB_DIR/argv.log"; then
      echo "a test credential appeared on a command line" >&2
      return 1
    fi
  done
}

# http_rec <method url>: the stub record prefix of the last such request.
http_rec() {
  local f last=""
  for f in "$STUB_DIR"/http.*.req; do
    if [ "$(cat "$f")" = "$1" ]; then last=${f%.req}; fi
  done
  [ -n "$last" ] || {
    echo "no request: $1" >&2
    return 1
  }
  echo "$last"
}

line_of() { grep -nF -- "$1" "$STUB_DIR/calls.log" | head -n 1 | cut -d: -f1; }
last_line_of() { grep -nF -- "$1" "$STUB_DIR/calls.log" | tail -n 1 | cut -d: -f1; }
fix_prompt() { printf 'CI-RESOLVER headline=fix%%3A%%20repair%%20test attempt=2 tier=t2 signature=abcdef012345\n%s' "$1"; }
fix_prompt_tier() { printf 'CI-RESOLVER headline=fix%%3A%%20repair%%20test attempt=2 tier=%s signature=abcdef012345\n%s' "$1" "$2"; }
fix_add_json() {
  local encoded
  encoded=$(printf '%s' "$2" | base64 | tr -d '\n')
  jq -cn --arg p "$1" --arg c "$encoded" '{additions: [{path: $p, contents: $c}], deletions: []}'
}
fix_delete_json() { jq -cn --arg p "$1" '{additions: [], deletions: [{path: $p}]}' ; }
set_fix_outputs() {
  export STUB_FIX_DIR="$STUB_DIR/fix/.agent-fix"
  mkdir -p "$STUB_FIX_DIR"
  printf '%s\n' "$1" >"$STUB_FIX_DIR/changes.json"
  printf '%s' "${2-}" >"$STUB_FIX_DIR/patch.diff"
  : >"$STUB_FIX_DIR/summary.txt"
}
fix_dispatch() {
  local prompt
  prompt=$(fix_prompt "${1:-repair this failure}")
  run --separate-stderr dispatch fix qwen-code dryvist/nix-ai feature/ci-fix "$FIX_SHA" "$prompt"
}

FIX_SHA=0123456789abcdef0123456789abcdef01234567

@test "a started container writes one started launch event" {
  local id events
  export STUB_NO_WAITER=1 AGENT_MODEL=qwencloud-fast
  run --separate-stderr dispatch start qwen-code-qwencloud dryvist/nix-ai "do the thing"
  [ "$status" -eq 0 ]
  id=$(jq -r .job <<<"$output")
  events="$AGENT_SPOOL_DIR/$id/launch/events.jsonl"
  jq -se --arg id "$id" 'length == 1 and (.[0] |
    .event == "agent_launch" and .source == "dispatcher" and
    .executor == "qwen-code-qwencloud" and .tier == "qwencloud-fast" and .job_id == $id and
    .phase == "start" and .outcome == "started" and .reason == "" and
    (.ts | test("^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z$")))' "$events"
}

@test "shared labels reach the container and its launch event under the tool's name" {
  local id
  export STUB_NO_WAITER=1 AGENT_OTEL_RESOURCE_ATTRIBUTES='host.name=example-host,service.name=agent-sandbox'
  run --separate-stderr dispatch start zcode dryvist/nix-ai "do the thing"
  [ "$status" -eq 0 ]
  id=$(jq -r .job <<<"$output")
  grep -qx 'OTEL_SERVICE_NAME=zcode' "$STUB_DIR/create.1"
  grep -qx "OTEL_RESOURCE_ATTRIBUTES=$AGENT_OTEL_RESOURCE_ATTRIBUTES" "$STUB_DIR/create.1"
  jq -se '.[0] | .["service.name"] == "zcode" and .["host.name"] == "example-host" and .event == "agent_launch"' \
    "$AGENT_SPOOL_DIR/$id/launch/events.jsonl"
}

@test "ZCode jobs write the standard launch event" {
  local id events
  export STUB_NO_WAITER=1
  run --separate-stderr dispatch start zcode dryvist/nix-ai "do the thing"
  [ "$status" -eq 0 ]
  id=$(jq -r .job <<<"$output")
  events="$AGENT_SPOOL_DIR/$id/launch/events.jsonl"
  jq -se --arg id "$id" 'length == 1 and (.[0] |
    .event == "agent_launch" and .executor == "zcode" and .job_id == $id and
    .phase == "start" and .outcome == "started" and .reason == "")' "$events"
}

@test "a successful job writes one ok end launch event" {
  local id events
  run --separate-stderr dispatch start qwen-code-qwencloud dryvist/nix-ai "do the thing"
  [ "$status" -eq 0 ]
  id=$(jq -r .job <<<"$output")
  events="$AGENT_SPOOL_DIR/$id/launch/events.jsonl"
  dispatch refresh >/dev/null
  jq -se 'map(.phase) == ["start", "end"] and .[1].outcome == "ok" and .[1].tier == ""' "$events"
}

@test "a refused untrusted repository writes only one refused end launch event" {
  local id events
  export STUB_REPO_PRIVATE=1
  run --separate-stderr dispatch start qwen-code-qwencloud dryvist/nix-ai "do the thing"
  [ "$status" -eq 1 ]
  id=$(jq -r .job <<<"$output")
  events="$AGENT_SPOOL_DIR/$id/launch/events.jsonl"
  jq -se 'length == 1 and .[0].phase == "end" and .[0].outcome == "refused"' "$events"
  ! grep -q '^docker create' "$STUB_DIR/argv.log"
}

@test "a bucket read setup failure writes a failed end launch event" {
  local id events
  rm "$STUB_DIR/bucket.json"
  run --separate-stderr dispatch start qwen-code-qwencloud dryvist/nix-ai "do the thing"
  [ "$status" -eq 1 ]
  id=$(jq -r .job <<<"$output")
  events="$AGENT_SPOOL_DIR/$id/launch/events.jsonl"
  jq -se 'length == 1 and .[0].phase == "end" and .[0].outcome == "failed" and
    .[0].reason == "bucket read failed"' "$events"
  ! grep -q '^docker create' "$STUB_DIR/argv.log"
}

@test "a provider 429 writes a rate_limited end launch event" {
  local id events
  printf '%s\n' 'ERROR 429 insufficient_quota' >"$STUB_DIR/container.log"
  export STUB_DOCKER_LOG_FILE="$STUB_DIR/container.log" STUB_EXIT=1
  run --separate-stderr dispatch start qwen-code-qwencloud dryvist/nix-ai "do the thing"
  [ "$status" -eq 0 ]
  id=$(jq -r .job <<<"$output")
  events="$AGENT_SPOOL_DIR/$id/launch/events.jsonl"
  jq -se 'map(.phase) == ["start", "end"] and .[1].outcome == "rate_limited" and
    .[1].reason == "provider rate limit"' "$events"
}

@test "a 429 outside the final 20 log lines leaves the end event failed" {
  local id events line
  printf '%s\n' 'ERROR 429 insufficient_quota' >"$STUB_DIR/container.log"
  for line in {1..25}; do
    printf 'unrelated log line %s\n' "$line" >>"$STUB_DIR/container.log"
  done
  printf '%s\n' 'generic failure' >>"$STUB_DIR/container.log"
  export STUB_DOCKER_LOG_FILE="$STUB_DIR/container.log" STUB_EXIT=1
  run --separate-stderr dispatch start qwen-code-qwencloud dryvist/nix-ai "do the thing"
  [ "$status" -eq 0 ]
  id=$(jq -r .job <<<"$output")
  events="$AGENT_SPOOL_DIR/$id/launch/events.jsonl"
  jq -se 'map(select(.phase == "end")) | length == 1 and .[0].outcome == "failed"' "$events"
}

@test "provider quota evidence writes a quota_exhausted end launch event" {
  local id events
  printf '%s\n' 'Request failed: exceeded your current quota' >"$STUB_DIR/container.log"
  export STUB_DOCKER_LOG_FILE="$STUB_DIR/container.log" STUB_EXIT=1
  run --separate-stderr dispatch start qwen-code-qwencloud dryvist/nix-ai "do the thing"
  [ "$status" -eq 0 ]
  id=$(jq -r .job <<<"$output")
  events="$AGENT_SPOOL_DIR/$id/launch/events.jsonl"
  jq -se 'map(.phase) == ["start", "end"] and .[1].outcome == "quota_exhausted" and
    .[1].reason == "provider quota exhausted"' "$events"
}

@test "a tool usage help line stays a failed end launch event" {
  local id events
  printf '%s\n' 'Usage: tool [options]' >"$STUB_DIR/container.log"
  export STUB_DOCKER_LOG_FILE="$STUB_DIR/container.log" STUB_EXIT=1
  run --separate-stderr dispatch start qwen-code-qwencloud dryvist/nix-ai "do the thing"
  [ "$status" -eq 0 ]
  id=$(jq -r .job <<<"$output")
  events="$AGENT_SPOOL_DIR/$id/launch/events.jsonl"
  jq -se 'map(.phase) == ["start", "end"] and .[1].outcome == "failed" and
    .[1].reason == "exit 1"' "$events"
}

@test "a provider 429 launch event redacts single-label proxy hosts" {
  local id events
  printf '%s\n' 'ERROR 429 insufficient_quota via proxy:3128 at http://proxy/route' >"$STUB_DIR/container.log"
  export STUB_DOCKER_LOG_FILE="$STUB_DIR/container.log" STUB_EXIT=1
  run --separate-stderr dispatch start qwen-code-qwencloud dryvist/nix-ai "do the thing"
  [ "$status" -eq 0 ]
  id=$(jq -r .job <<<"$output")
  events="$AGENT_SPOOL_DIR/$id/launch/events.jsonl"
  jq -se '.[1].outcome == "rate_limited" and .[1].reason == "provider rate limit"' "$events"
}

@test "an unwritable launch spool does not fail a successful job" {
  : >"$AGENT_SPOOL_DIR"
  run --separate-stderr dispatch start qwen-code-qwencloud dryvist/nix-ai "do the thing"
  [ "$status" -eq 0 ]
  [ "$(jq -r .state <<<"$output")" = succeeded ]
  [[ $stderr == *"launch event write failed"* ]]
}

@test "dispatch-ssh refuses hostile or malformed commands before any side effect" {
  local long c
  long=$(head -c 16385 /dev/zero | tr '\0' a)
  local cmds=(
    ""
    "rm -rf /"
    "__wait j-0123456789abcdef 1"
    "__job j-0123456789abcdef 1"
    "STATUS j-0123456789abcdef"
    "start"
    "start qwen-code"
    "start qwen-code dryvist/nix-ai"
    "start bash dryvist/nix-ai do it"
    "start qwen-code dryvist/nix-ai;id do it"
    "start qwen-code dryvist/nix-ai|id do it"
    "start qwen-code dryvist/nix-ai\$(id) do it"
    "start qwen-code dryvist/nix-ai\`id\` do it"
    "start qwen-code ../../etc/passwd do it"
    "start qwen-code dryvist/.. do it"
    "start qwen-code dryvist/. do it"
    "start qwen-code -rf/nix-ai do it"
    "start qwen-code dryvist/nix-ai/extra do it"
    "start qwen-code dryvist do it"
    "start --interactive cursor-agent dryvist/nix-ai do it"
    "start --interactive"
    "start --interactive qwen-code dryvist/nix-ai do it"
    "fix -tool dryvist/nix-ai ci/fix 0123456789abcdef0123456789abcdef01234567 task"
    "start --tty qwen-code dryvist/nix-ai"
    "tty qwen-code dryvist/nix-ai"
    "tty"
    "start qwen-code dryvist/nix-ai $long"
    "start qwen-code dryvist/nix-ai $(printf 'colour \033[31m red')"
    "start qwen-code dryvist/nix-ai $(printf 'carriage\rreturn')"
    "status"
    "status ../../../etc/passwd"
    "status j-0123456789abcdeg"
    "status J-0123456789ABCDEF"
    "status j-0123456789abcdef0"
    "status j-0123456789abcdef extra"
    "status j-0123456789abcdef;id"
    "cancel"
    "cancel j-0123456789abcdef j-0123456789abcdef"
    "continue j-0123456789abcdef"
    "continue ../x message"
    "refresh now"
    "refresh;id"
  )
  for c in "${cmds[@]}"; do
    run ssh_cmd "$c"
    if [ "$status" -ne 64 ]; then
      echo "accepted (status $status): ${c:0:80}" >&2
      return 1
    fi
  done
  [ ! -s "$STUB_DIR/argv.log" ]
  [ ! -e "$AGENT_DISPATCH_STATE_DIR" ]
}

@test "fix validates tool, branch, sha and metadata; start refuses the header" {
  local prompt branch
  prompt=$(fix_prompt "repair this failure")
  run --separate-stderr dispatch fix -tool dryvist/nix-ai ci/fix "$FIX_SHA" "$prompt"
  [ "$status" -eq 64 ]
  for branch in 'ci..fix' '-ci/fix' '/ci/fix' 'ci/fix/' 'ci/fix.lock' 'ci//fix'; do
    run --separate-stderr dispatch fix qwen-code dryvist/nix-ai "$branch" "$FIX_SHA" "$prompt"
    [ "$status" -eq 64 ]
  done
  run --separate-stderr dispatch fix qwen-code dryvist/nix-ai ci/fix "${FIX_SHA^^}" "$prompt"
  [ "$status" -eq 64 ]
  run --separate-stderr dispatch fix qwen-code dryvist/nix-ai ci/fix "$FIX_SHA" 'CI-RESOLVER headline=fix attempt=2 tier=t2 signature=bad\nrepair this failure'
  [ "$status" -eq 64 ]
  run --separate-stderr dispatch start qwen-code dryvist/nix-ai "$prompt"
  [ "$status" -eq 64 ]
  [[ $stderr == *"CI-RESOLVER header requires fix"* ]]
  run --separate-stderr dispatch start shell dryvist/nix-ai "repair this failure"
  [ "$status" -eq 64 ]
  [[ $stderr == *"unknown tool"* ]]
  [ ! -e "$AGENT_DISPATCH_STATE_DIR" ]
  [ ! -s "$STUB_DIR/argv.log" ]
}

@test "fix CI-RESOLVER tier binds t1 to shell in both directions" {
  local prompt
  prompt=$(fix_prompt_tier t2 'echo fixed')
  run --separate-stderr dispatch fix shell dryvist/nix-ai feature/ci-fix "$FIX_SHA" "$prompt"
  [ "$status" -eq 64 ]
  [[ $stderr == *"invalid CI-RESOLVER header"* ]]
  [ ! -e "$AGENT_DISPATCH_STATE_DIR" ]

  prompt=$(fix_prompt_tier t1 'repair this failure')
  run --separate-stderr dispatch fix qwen-code dryvist/nix-ai feature/ci-fix "$FIX_SHA" "$prompt"
  [ "$status" -eq 64 ]
  [[ $stderr == *"invalid CI-RESOLVER header"* ]]
  [ ! -e "$AGENT_DISPATCH_STATE_DIR" ]
  [ "$(grep -c 'docker ps' "$STUB_DIR/argv.log" || true)" -eq 0 ]
}

@test "dispatch-ssh passes fix metadata and task text as separate words" {
  local prompt
  prompt=$(fix_prompt 'repair $(literal)')
  run --separate-stderr ssh_cmd "fix qwen-code dryvist/nix-ai ci/ssh-fix $FIX_SHA $prompt"
  [ "$status" -eq 0 ]
  [ "$(jq -r .mode <<<"$output")" = fix ]
  [ "$(jq -r .expected_sha <<<"$output")" = "$FIX_SHA" ]
  [ "$(tar -xOf "$STUB_DIR/cp.1.tar" .agent-prompt)" = 'repair $(literal)' ]
  [ "$(cat "$AGENT_DISPATCH_STATE_DIR/$(jq -r .job <<<"$output")/runs/1/state")" = no-change ]
}

@test "the prompt reaches the container verbatim; metacharacters are data" {
  local prompt="fix \$(touch $BATS_TEST_TMPDIR/pwned) \`touch $BATS_TEST_TMPDIR/pwned\`; rm -rf / && echo \"x\" | cat > ../../y — café"
  run --separate-stderr ssh_cmd "start qwen-code dryvist/nix-ai $prompt"
  [ "$status" -eq 0 ]
  [ "$(tar -xOf "$STUB_DIR/cp.1.tar" .agent-prompt)" = "$prompt" ]
  [ ! -e "$BATS_TEST_TMPDIR/pwned" ]
}

@test "dispatch-ssh validates and forwards a Qwen Cloud model alias" {
  run --separate-stderr ssh_cmd "start --model 'not a model' qwen-code-qwencloud dryvist/nix-ai do the thing"
  [ "$status" -eq 64 ]
  [ ! -e "$AGENT_DISPATCH_STATE_DIR" ]

  run --separate-stderr ssh_cmd "start --model qwencloud-max qwen-code-qwencloud dryvist/nix-ai do the thing"
  [ "$status" -eq 0 ]
  create_args 1
  has_pair -e AGENT_PROFILE=qwen-code-qwencloud
  has_pair -e AGENT_MODEL=qwencloud-max
}

@test "the container gets no service credentials in env args, no host path, no socket" {
  local id i mounts=()
  run --separate-stderr dispatch start qwen-code dryvist/nix-ai "do the thing"
  [ "$status" -eq 0 ]
  id=$(jq -r .job <<<"$output")
  create_args 1
  for ((i = 0; i < ${#a[@]}; i++)); do
    case "${a[i]}" in
      -e)
        case "${a[i + 1]%%=*}" in
          HTTP_PROXY | HTTPS_PROXY | http_proxy | https_proxy | NO_PROXY | no_proxy | AGENT_TOOL | AGENT_PROFILE | \
            AGENT_DISPATCHED_JOB | AGENT_REPO | AGENT_RUN_ID | \
            AGENT_CONTINUE | AGENT_TTY) ;;
          *)
            echo "unexpected -e ${a[i + 1]%%=*}" >&2
            return 1
            ;;
        esac
        ;;
      -v | --volume) mounts+=("${a[i + 1]}") ;;
      --mount | --privileged | --pid | --ipc | --userns | --cap-add | --device | --volumes-from | \
        --env | --env-file | --network=host | --net)
        echo "forbidden ${a[i]}" >&2
        return 1
        ;;
    esac
  done
  [ "${#mounts[@]}" -eq 1 ]
  [ "${mounts[0]}" = "agent-job-$id:/home/agent/work" ]
  run ! grep -Eiq 'bao|vault|openbao|role_id|secret_id|docker\.sock' "$STUB_DIR/create.1"
  has_pair --network agents
  has_pair --cap-drop ALL
  has_pair --security-opt no-new-privileges
  has_pair -e AGENT_PROFILE=qwen-code-qwencloud
  has_pair -e AGENT_DISPATCHED_JOB=1
  has_pair -e HTTPS_PROXY=http://proxy:3128
  no_secret_on_a_command_line
}

@test "sandbox credentials and profile values arrive in a mode-0600 env file" {
  local env_data
  run --separate-stderr dispatch start qwen-code dryvist/nix-ai "do the thing"
  [ "$status" -eq 0 ]
  env_data=$(tar -xOf "$STUB_DIR/cp.1.tar" .agent-env)
  [ "$(printf '%s\n' "$env_data" | cut -d= -f1 | sort)" = "$(printf '%s\n' \
    AGENT_ROUTER_BASE_URL BAO_ADDR GIT_MIRROR_URL GH_TOKEN GITHUB_TOKEN SANDBOX_ROLE_ID SANDBOX_WRAPPED_SECRET_ID \
    | sort)" ]
  [[ ! $env_data =~ VIKUNJA_|ZAMMAD_|UNSUPPORTED_ ]]
  grep -qx 'BAO_ADDR=https://bao.test' <<<"$env_data"
  grep -qx 'AGENT_ROUTER_BASE_URL=https://router.test/v1' <<<"$env_data"
  grep -qx 'SANDBOX_ROLE_ID=sandbox-agent-role-id-value' <<<"$env_data"
  grep -qx 'SANDBOX_WRAPPED_SECRET_ID=sandbox-agent-wrapped-id-value' <<<"$env_data"
  grep -qx 'GIT_MIRROR_URL=https://mirror.test/public' <<<"$env_data"
  [[ ! $env_data =~ OPENBAO_APPROLE|s\.tok ]]
  grep -q 'GET https://bao.test/v1/auth/approle/role/sandbox-agent-write/role-id' "$STUB_DIR/calls.log"
  grep -Fx 'bao write -address=https://bao.test -wrap-ttl=15m -format=json -f auth/approle/role/sandbox-agent-write/secret-id' \
    "$STUB_DIR/argv.log"
  grep -qx 'set' "$STUB_DIR/bao-token-present"
  run ! grep -q '^curl .*secret-id' "$STUB_DIR/argv.log"
  [ "$(tar -tvf "$STUB_DIR/cp.1.tar" | grep -c -- '^-rw------- 1000/1000 ')" -eq 2 ]
  [ "$(line_of 'docker create')" -lt "$(line_of 'docker cp')" ]
  [ "$(line_of 'docker cp')" -lt "$(line_of 'docker start')" ]
  grep -q '^setsid -f .*agent-dispatch __job j-[0-9a-f]\{16\} 1$' "$STUB_DIR/argv.log"
  no_secret_on_a_command_line
}

@test "zcode uses its own wrapped role and skips dispatcher-side Z.ai and tracker reads" {
  local env_data
  run --separate-stderr dispatch start zcode dryvist/nix-ai "do the thing"
  [ "$status" -eq 0 ]
  env_data=$(tar -xOf "$STUB_DIR/cp.1.tar" .agent-env)
  grep -qx 'SANDBOX_WRAPPED_SECRET_ID=sandbox-agent-wrapped-id-value' <<<"$env_data"
  [[ ! $env_data =~ AGENT_ROUTER_KEY|ZAI_SUBSCRIPTION_KEY|VIKUNJA_URL|ZAMMAD_URL ]]
  grep -q 'GET https://bao.test/v1/auth/approle/role/sandbox-zcode-write/role-id' "$STUB_DIR/calls.log"
  ! grep -q '/v1/ext-ai/data/zai/main/rw' "$STUB_DIR/calls.log"
  ! grep -q 'secret/data/apps/sandbox-agent' "$STUB_DIR/calls.log"
}

@test "an HTTP package index configures the package index and trusted host" {
  local env_data
  export AGENT_PACKAGE_INDEX_URL='http://cache.example.test:3141/root/pypi/+simple/'
  run --separate-stderr dispatch start qwen-code-qwencloud dryvist/nix-ai "do the thing"
  [ "$status" -eq 0 ]
  env_data=$(tar -xOf "$STUB_DIR/cp.1.tar" .agent-env)
  grep -qx 'UV_INDEX_URL=http://cache.example.test:3141/root/pypi/+simple/' <<<"$env_data"
  grep -qx 'PIP_INDEX_URL=http://cache.example.test:3141/root/pypi/+simple/' <<<"$env_data"
  grep -qx 'PIP_TRUSTED_HOST=cache.example.test' <<<"$env_data"
}

@test "an HTTPS package index configures index URLs without a trusted host" {
  local env_data
  export AGENT_PACKAGE_INDEX_URL='https://cache.example.test:3141/root/pypi/+simple/'
  run --separate-stderr dispatch start qwen-code-qwencloud dryvist/nix-ai "do the thing"
  [ "$status" -eq 0 ]
  env_data=$(tar -xOf "$STUB_DIR/cp.1.tar" .agent-env)
  grep -qx 'UV_INDEX_URL=https://cache.example.test:3141/root/pypi/+simple/' <<<"$env_data"
  grep -qx 'PIP_INDEX_URL=https://cache.example.test:3141/root/pypi/+simple/' <<<"$env_data"
  run ! grep -q '^PIP_TRUSTED_HOST=' <<<"$env_data"
}

@test "an unset package index adds no package index environment values" {
  local env_data
  run --separate-stderr dispatch start qwen-code-qwencloud dryvist/nix-ai "do the thing"
  [ "$status" -eq 0 ]
  env_data=$(tar -xOf "$STUB_DIR/cp.1.tar" .agent-env)
  run ! grep -Eq '^(UV_INDEX_URL|PIP_INDEX_URL|PIP_TRUSTED_HOST)=' <<<"$env_data"
}

@test "an empty package index adds no package index environment values" {
  local env_data
  export AGENT_PACKAGE_INDEX_URL=''
  run --separate-stderr dispatch start qwen-code-qwencloud dryvist/nix-ai "do the thing"
  [ "$status" -eq 0 ]
  env_data=$(tar -xOf "$STUB_DIR/cp.1.tar" .agent-env)
  run ! grep -Eq '^(UV_INDEX_URL|PIP_INDEX_URL|PIP_TRUSTED_HOST)=' <<<"$env_data"
}

@test "Cursor key reads use the job AppRole and deliver only its API key field" {
  local env_data login_record cursor_record role_token
  run --separate-stderr dispatch start cursor-agent dryvist/nix-ai "do the thing"
  [ "$status" -eq 0 ]
  env_data=$(tar -xOf "$STUB_DIR/cp.1.tar" .agent-env)
  grep -qx 'CURSOR_API_KEY=cursor-secret-value' <<<"$env_data"
  grep -q 'GET https://bao.test/v1/auth/approle/role/sandbox-cursor-write/role-id' "$STUB_DIR/calls.log"
  login_record=$(http_rec 'POST https://bao.test/v1/auth/approle/login')
  grep -Fq 'sandbox-agent-role-id-value' "$login_record.body"
  role_token="s.tok$(basename "$login_record" | cut -d. -f2)"
  cursor_record=$(http_rec 'GET https://bao.test/v1/secrets-external/data/ai/saas/cursor')
  grep -Fxq "X-Vault-Token: $role_token" "$cursor_record.hdr"
  grep -Fxq "curl POST https://bao.test/v1/auth/token/revoke-self token=$role_token" "$STUB_DIR/calls.log"
  [[ $output != *cursor-secret-value* && $stderr != *cursor-secret-value* ]]
  ! grep -Fq 'cursor-secret-value' "$STUB_DIR/argv.log"
  no_secret_on_a_command_line
}

@test "a malformed Cursor key read revokes its token and refuses the job" {
  local login_record role_token
  printf '%s\n' '{"data":{"data":"not-an-object"}}' >"$STUB_DIR/cursor-external.json"
  run --separate-stderr dispatch start cursor-agent dryvist/nix-ai "do the thing"
  [ "$status" -eq 1 ]
  [ "$(jq -r .reason <<<"$output")" = "Cursor credential read failed" ]
  login_record=$(http_rec 'POST https://bao.test/v1/auth/approle/login')
  role_token="s.tok$(basename "$login_record" | cut -d. -f2)"
  grep -Fxq "curl POST https://bao.test/v1/auth/token/revoke-self token=$role_token" "$STUB_DIR/calls.log"
  [ ! -e "$STUB_DIR/cp.1.tar" ]
}

@test "an empty Cursor key reaches the entrypoint for its path-specific failure" {
  local env_data
  jq '.data.data.api_key = ""' "$STUB_DIR/cursor-external.json" >"$STUB_DIR/cursor-empty.json"
  mv "$STUB_DIR/cursor-empty.json" "$STUB_DIR/cursor-external.json"
  run --separate-stderr dispatch start cursor-agent dryvist/nix-ai "do the thing"
  [ "$status" -eq 0 ]
  env_data=$(tar -xOf "$STUB_DIR/cp.1.tar" .agent-env)
  grep -qx 'CURSOR_API_KEY=' <<<"$env_data"
  no_secret_on_a_command_line
}

@test "failed Cursor runs retain the final tool error in their result" {
  local id result
  printf '%s\n' 'Cursor request started' 'ERROR cursor request failed' >"$STUB_DIR/container.log"
  export STUB_DOCKER_LOG_FILE="$STUB_DIR/container.log" STUB_EXIT=37
  run --separate-stderr dispatch start cursor-agent dryvist/nix-ai "do the thing"
  [ "$status" -eq 0 ]
  [ "$(jq -r .state <<<"$output")" = failed ]
  [ "$(jq -r .reason <<<"$output")" = 'exit 37' ]
  id=$(jq -r .job <<<"$output")
  result="$AGENT_DISPATCH_STATE_DIR/$id/runs/1/result.txt"
  [ "$(tail -n 1 "$result")" = 'ERROR cursor request failed' ]
  jq -e --arg line 'ERROR cursor request failed' '.output | contains($line)' <<<"$output"
}

@test "profiles without routerKeyField receive neither router variable" {
  local dispatcher env_data
  dispatcher=$(make_dispatcher '{"qwen-code-qwencloud":{"env":[],"ttyLogin":true}}')
  run --separate-stderr "$dispatcher" start --tty qwen-code dryvist/nix-ai
  [ "$status" -eq 0 ]
  env_data=$(tar -xOf "$STUB_DIR/cp.1.tar" .agent-env)
  [[ ! $env_data =~ AGENT_ROUTER_BASE_URL|AGENT_ROUTER_KEY ]]
  [ "$(printf '%s\n' "$env_data" | cut -d= -f1 | sort)" = "$(printf '%s\n' \
    BAO_ADDR GIT_MIRROR_URL GH_TOKEN GITHUB_TOKEN SANDBOX_ROLE_ID SANDBOX_WRAPPED_SECRET_ID \
    VIKUNJA_URL ZAMMAD_URL | sort)" ]
}

@test "each routed profile receives the router endpoint and wrapped sandbox identity" {
  local tool n=0 env_data
  for tool in opencode opencode-local opencode-qwen qwen-code; do
    n=$((n + 1))
    run --separate-stderr dispatch start "$tool" dryvist/nix-ai "do the thing"
    [ "$status" -eq 0 ]
    env_data=$(tar -xOf "$STUB_DIR/cp.$n.tar" .agent-env)
    grep -qx 'AGENT_ROUTER_BASE_URL=https://router.test/v1' <<<"$env_data"
    grep -qx 'SANDBOX_WRAPPED_SECRET_ID=sandbox-agent-wrapped-id-value' <<<"$env_data"
    [[ ! $env_data =~ AGENT_ROUTER_KEY|UNSUPPORTED_SECRET|CURSOR_API_KEY ]]
    [[ ! $env_data =~ VIKUNJA_|ZAMMAD_ ]]
  done
}

@test "a missing trackerAccess field defaults to true and retains tracker URLs" {
  local dispatcher env_data
  dispatcher=$(make_dispatcher '{"qwen-code-qwencloud":{"env":[],"routerKeyField":"QWEN_CODE_ROUTER_KEY","batchCapable":true}}')
  run --separate-stderr "$dispatcher" start qwen-code dryvist/nix-ai "do the thing"
  [ "$status" -eq 0 ]
  env_data=$(tar -xOf "$STUB_DIR/cp.1.tar" .agent-env)
  grep -qx 'VIKUNJA_URL=https://vikunja.test/api/v1' <<<"$env_data"
  grep -qx 'ZAMMAD_URL=https://zammad.test/api/v1' <<<"$env_data"
}

@test "qwen-code without trackers skips tracker-service preflight" {
  unset VIKUNJA_URL ZAMMAD_URL
  run --separate-stderr dispatch start qwen-code dryvist/nix-ai "do the thing"
  [ "$status" -eq 0 ]
  local env_data
  env_data=$(tar -xOf "$STUB_DIR/cp.1.tar" .agent-env)
  [[ ! $env_data =~ VIKUNJA_|ZAMMAD_ ]]
}

@test "malformed trackerAccess refuses to create a job container" {
  local dispatcher
  dispatcher=$(make_dispatcher '{"qwen-code-qwencloud":{"env":[],"routerKeyField":"QWEN_CODE_ROUTER_KEY","trackerAccess":"false","batchCapable":true}}')
  run --separate-stderr "$dispatcher" start qwen-code dryvist/nix-ai "do the thing"
  [ "$status" -ne 0 ]
  [[ $output == *"task profile trackerAccess must be boolean"* ]]
  ! grep -q '^docker create' "$STUB_DIR/argv.log"
  ! grep -q '^docker cp' "$STUB_DIR/argv.log"
}

@test "each supported tool and mode selects its own sandbox role; env overrides win" {
  local row tool mode role expected_role_reads
  local -a rows=(
    "zcode start sandbox-zcode-write"
    "zcode fix sandbox-zcode-read"
    "opencode start sandbox-opencode-write"
    "opencode fix sandbox-opencode-read"
    "opencode-local start sandbox-opencode-write"
    "opencode-local fix sandbox-opencode-read"
    "opencode-qwencloud start sandbox-opencode-write"
    "opencode-qwencloud fix sandbox-opencode-read"
    "claude-router start sandbox-opencode-write"
    "claude-router fix sandbox-opencode-read"
    "codex-local start sandbox-opencode-write"
    "codex-local fix sandbox-opencode-read"
    "cursor-agent start sandbox-cursor-write"
    "cursor-agent fix sandbox-cursor-read"
    "qwen-code-qwencloud start sandbox-agent-write"
    "qwen-code-qwencloud fix sandbox-agent-read"
    "qwen-code-local start sandbox-agent-write"
    "qwen-code-local fix sandbox-agent-read"
  )
  export STUB_CONTENTS_404=1 STUB_FIX_BRANCH_EXISTS=1
  for row in "${rows[@]}"; do
    read -r tool mode role <<<"$row"
    : >"$STUB_DIR/calls.log"
    : >"$STUB_DIR/argv.log"
    if [ "$mode" = fix ]; then
      set_fix_outputs "$(fix_add_json src/role.txt 'role content')"
      run --separate-stderr dispatch fix "$tool" dryvist/nix-ai feature/ci-fix "$FIX_SHA" \
        "$(fix_prompt "role check")"
    else
      run --separate-stderr dispatch start "$tool" dryvist/nix-ai "do the thing"
    fi
    [ "$status" -eq 0 ]
    grep -q "GET https://bao.test/v1/auth/approle/role/$role/role-id" "$STUB_DIR/calls.log"
    grep -Fx "bao write -address=https://bao.test -wrap-ttl=15m -format=json -f auth/approle/role/$role/secret-id" \
      "$STUB_DIR/argv.log"
    expected_role_reads=1
    if [ "$tool" = cursor-agent ] && [ "$mode" = fix ]; then expected_role_reads=2; fi
    [ "$(grep -c 'role-id' "$STUB_DIR/calls.log")" -eq "$expected_role_reads" ]
    rm -rf "$STUB_DIR/fix"
  done

  : >"$STUB_DIR/calls.log"
  set_fix_outputs "$(fix_add_json src/role.txt 'role content')"
  run --separate-stderr env AGENT_SANDBOX_READ_ROLE=custom-shared-read \
    "$AGENT_DISPATCH_BIN/agent-dispatch" fix qwen-code-local dryvist/nix-ai feature/ci-fix "$FIX_SHA" \
    "$(fix_prompt "role check")"
  [ "$status" -eq 0 ]
  grep -q 'GET https://bao.test/v1/auth/approle/role/custom-shared-read/role-id' "$STUB_DIR/calls.log"
  run ! grep -q 'sandbox-agent-read' "$STUB_DIR/calls.log"

  : >"$STUB_DIR/calls.log"
  run --separate-stderr env AGENT_SANDBOX_OPENCODE_WRITE_ROLE=custom-opencode-write \
    "$AGENT_DISPATCH_BIN/agent-dispatch" start opencode-qwencloud dryvist/nix-ai "do the thing"
  [ "$status" -eq 0 ]
  grep -q 'GET https://bao.test/v1/auth/approle/role/custom-opencode-write/role-id' "$STUB_DIR/calls.log"

  : >"$STUB_DIR/calls.log"
  set_fix_outputs "$(fix_add_json src/role.txt 'role content')"
  run --separate-stderr env AGENT_SANDBOX_CURSOR_READ_ROLE=custom-cursor-read \
    "$AGENT_DISPATCH_BIN/agent-dispatch" fix cursor-agent dryvist/nix-ai feature/ci-fix "$FIX_SHA" \
    "$(fix_prompt "role check")"
  [ "$status" -eq 0 ]
  grep -q 'GET https://bao.test/v1/auth/approle/role/custom-cursor-read/role-id' "$STUB_DIR/calls.log"
  run ! grep -q 'sandbox-cursor-read' "$STUB_DIR/calls.log"
}

@test "the GitHub token is minted for one repo with contents and pull_requests only" {
  local rec read_rec prop_rec f
  run --separate-stderr dispatch start zcode dryvist/nix-ai "do the thing"
  [ "$status" -eq 0 ]
  rec=$(http_rec "POST https://bao.test/v1/auth/approle/login")
  [ "$(jq -cS . "$rec.body")" = '{"role_id":"role-id-value","secret_id":"secret-id-value"}' ]
  [ "$(grep -c 'POST https://bao.test/v1/github-agents/token' "$STUB_DIR/calls.log")" -eq 2 ]
  rec=$(http_rec "POST https://bao.test/v1/github-agents/token")
  [ "$(jq -cS . "$rec.body")" = '{"org_name":"dryvist","permissions":{"contents":"write","pull_requests":"write"},"repositories":"nix-ai"}' ]
  [ "$(jq -r 'has("installation_id") | not' "$rec.body")" = true ]
  grep -qx 'X-Vault-Token: s.tok1' "$rec.hdr"
  for f in "$STUB_DIR"/http.*.req; do
    [ "$(cat "$f")" = 'POST https://bao.test/v1/github-agents/token' ] || continue
    if jq -e '.permissions == {contents: "read"}' "${f%.req}.body" >/dev/null; then read_rec=${f%.req}; fi
  done
  jq -e '.org_name == "dryvist" and .repositories == "nix-ai" and (has("installation_id") | not)' \
    "$read_rec.body"
  [ "$(line_of 'POST https://bao.test/v1/github-agents/token')" -lt \
    "$(line_of 'GET https://api.github.com/repos/dryvist/nix-ai/properties/values')" ]
  [ "$(line_of 'GET https://api.github.com/repos/dryvist/nix-ai/properties/values')" -lt \
    "$(line_of 'DELETE https://api.github.com/installation/token')" ]
  [ "$(line_of 'DELETE https://api.github.com/installation/token')" -lt \
    "$(last_line_of 'POST https://bao.test/v1/github-agents/token')" ]
  prop_rec=$(http_rec 'GET https://api.github.com/repos/dryvist/nix-ai/properties/values')
  grep -qx 'Authorization: Bearer ghs_minted_secret' "$prop_rec.hdr"
  rec=$(http_rec "GET https://api.github.com/installation/repositories")
  grep -qx 'Authorization: Bearer ghs_minted_secret' "$rec.hdr"
}

no_write_mint_requested() {
  local req count=0 body
  for req in "$STUB_DIR"/http.*.req; do
    [ "$(cat "$req")" = 'POST https://bao.test/v1/github-agents/token' ] || continue
    count=$((count + 1))
    body=${req%.req}.body
    if jq -e '.permissions.contents == "write" or .permissions.pull_requests == "write"' \
      "$body" >/dev/null; then
      echo "a write token was requested" >&2
      return 1
    fi
  done
  [ "$count" -gt 0 ]
}

@test "a false ai-untrusted-ok property refuses before the write mint" {
  export STUB_PROPERTY_VALUE=false
  run --separate-stderr dispatch start qwen-code dryvist/nix-ai "do the thing"
  [ "$status" -eq 1 ]
  [ "$(jq -r .reason <<<"$output")" = "repository property ai-untrusted-ok must be exactly true" ]
  [ "$(grep -c 'POST https://bao.test/v1/github-agents/token' "$STUB_DIR/calls.log")" -eq 1 ]
  no_write_mint_requested
  ! grep -q '^docker create' "$STUB_DIR/calls.log"
}

@test "a missing ai-untrusted-ok property refuses before the write mint" {
  export STUB_PROPERTY_MISSING=1
  run --separate-stderr dispatch start qwen-code dryvist/nix-ai "do the thing"
  [ "$status" -eq 1 ]
  [ "$(jq -r .reason <<<"$output")" = "repository property ai-untrusted-ok must be exactly true" ]
  [ "$(grep -c 'POST https://bao.test/v1/github-agents/token' "$STUB_DIR/calls.log")" -eq 1 ]
  no_write_mint_requested
  ! grep -q '^docker create' "$STUB_DIR/calls.log"
}

@test "a property lookup HTTP error refuses before the write mint" {
  export STUB_PROPERTY_HTTP_ERROR=1
  run --separate-stderr dispatch start qwen-code dryvist/nix-ai "do the thing"
  [ "$status" -eq 1 ]
  [ "$(jq -r .reason <<<"$output")" = "repository property ai-untrusted-ok lookup failed" ]
  [ "$(grep -c 'POST https://bao.test/v1/github-agents/token' "$STUB_DIR/calls.log")" -eq 1 ]
  no_write_mint_requested
  ! grep -q '^docker create' "$STUB_DIR/calls.log"
}

@test "an unparsable property response refuses before the write mint" {
  export STUB_PROPERTY_INVALID_JSON=1
  run --separate-stderr dispatch start qwen-code dryvist/nix-ai "do the thing"
  [ "$status" -eq 1 ]
  [ "$(jq -r .reason <<<"$output")" = "repository property lookup returned an invalid response" ]
  [ "$(grep -c 'POST https://bao.test/v1/github-agents/token' "$STUB_DIR/calls.log")" -eq 1 ]
  no_write_mint_requested
  ! grep -q '^docker create' "$STUB_DIR/calls.log"
}

@test "fix publishing refuses before the write mint when the property is not exactly true" {
  local prompt
  set_fix_outputs "$(fix_add_json src/fix.txt 'fixed content')"
  export STUB_CONTENTS_404=1 STUB_FIX_BRANCH_EXISTS=1 STUB_PROPERTY_VALUE=false
  prompt=$(fix_prompt "repair this failure")
  run --separate-stderr dispatch fix qwen-code dryvist/nix-ai feature/ci-fix "$FIX_SHA" "$prompt"
  [ "$status" -eq 0 ]
  [ "$(jq -r .state <<<"$output")" = failed ]
  [ "$(jq -r .reason <<<"$output")" = "repository property ai-untrusted-ok must be exactly true" ]
  [ "$(grep -c 'POST https://bao.test/v1/github-agents/token' "$STUB_DIR/calls.log")" -eq 2 ]
  no_write_mint_requested
  [ "$(grep -c 'GET https://api.github.com/repos/dryvist/nix-ai/properties/values' "$STUB_DIR/calls.log")" -eq 1 ]
}

@test "a refused mint fails closed without another login: no container and result posted" {
  local rec
  export STUB_MINT_FAIL=1 AGENT_DISPATCH_NTFY_JOBS=1
  run --separate-stderr dispatch start qwen-code dryvist/nix-ai "do the thing"
  [ "$status" -eq 1 ]
  [ "$(jq -r .state <<<"$output")" = failed ]
  [ "$(jq -r .reason <<<"$output")" = "github token mint refused for dryvist/nix-ai" ]
  run ! grep -q '^docker' "$STUB_DIR/calls.log"
  [ "$(grep -c 'POST https://bao.test/v1/auth/approle/login' "$STUB_DIR/calls.log")" -eq 1 ]
  rec=$(http_rec "POST https://ntfy.test/ai-jobs")
  grep -qx 'state: failed' "$rec.body"
}

# scope_refused <token's repo> <token's repo count> <requested repo>
scope_refused() {
  local out rc=0
  out=$(STUB_SCOPE_REPO=$1 STUB_SCOPE_COUNT=$2 dispatch start qwen-code "$3" "do the thing" 2>/dev/null) || rc=$?
  [ "$rc" -eq 1 ]
  [ "$(jq -r .reason <<<"$out")" = "github token is not scoped to exactly $3" ]
}

@test "owner allowlist and private denylist apply before terminal and batch jobs" {
  local command
  local -a args
  export AGENT_REPO_DENYLIST=blocked-owner,another-blocked
  for command in \
    "start qwen-code unapproved/example Review" \
    "start qwen-code blocked-owner/example Review" \
    "start qwen-code another-blocked/example Review"; do
    read -r -a args <<<"$command"
    run --separate-stderr dispatch "${args[@]}"
    [ "$status" -eq 64 ]
    [[ $stderr == *"repository owner refused"* ]]
  done
  run --separate-stderr dispatch start --tty qwen-code blocked-owner/example
  [ "$status" -eq 64 ]
  [[ $stderr == *"repository owner refused"* ]]
  run --separate-stderr dispatch start --tty qwen-code another-blocked/example
  [ "$status" -eq 64 ]
  [[ $stderr == *"repository owner refused"* ]]
  [ ! -s "$STUB_DIR/argv.log" ]
  [ ! -e "$AGENT_DISPATCH_STATE_DIR" ]
}

@test "the other configured owners pass the server-side owner guard" {
  local repo
  for repo in JacobPEvans/example JacobPEvans-ai/example JacobPEvans-personal/example jpe-ai-agents/example; do
    STUB_SCOPE_REPO="$repo" run --separate-stderr dispatch start qwen-code "$repo" Review
    [ "$status" -eq 0 ]
    [ "$(jq -r .repo <<<"$output")" = "$repo" ]
  done
}

@test "repository jobs fail closed when the owner allowlist is absent or malformed" {
  unset AGENT_REPO_ALLOWLIST
  run --separate-stderr dispatch start qwen-code dryvist/nix-ai Review
  [ "$status" -eq 64 ]
  [[ $stderr == *"repository owner allowlist is missing or invalid"* ]]
  export AGENT_REPO_ALLOWLIST=dryvist,,JacobPEvans
  run --separate-stderr dispatch start --tty qwen-code dryvist/nix-ai
  [ "$status" -eq 64 ]
  [[ $stderr == *"repository owner allowlist is missing or invalid"* ]]
  [ ! -s "$STUB_DIR/argv.log" ]
  [ ! -e "$AGENT_DISPATCH_STATE_DIR" ]
}

@test "repository jobs fail closed when the denylist is absent or malformed" {
  unset AGENT_REPO_DENYLIST
  run --separate-stderr dispatch start qwen-code dryvist/nix-ai Review
  [ "$status" -eq 64 ]
  [[ $stderr == *"repository denylist is missing or invalid"* ]]
  export AGENT_REPO_DENYLIST=blocked-owner,,another-blocked
  run --separate-stderr dispatch start --tty qwen-code dryvist/nix-ai
  [ "$status" -eq 64 ]
  [[ $stderr == *"repository denylist is missing or invalid"* ]]
  [ ! -s "$STUB_DIR/argv.log" ]
  [ ! -e "$AGENT_DISPATCH_STATE_DIR" ]
}

@test "a token that covers another repo, another owner or more repos fails closed" {
  scope_refused dryvist/other 1 dryvist/nix-ai
  scope_refused dryvist/nix-ai 1 JacobPEvans/nix-ai
  scope_refused dryvist/nix-ai 2 dryvist/nix-ai
  run ! grep -q '^docker' "$STUB_DIR/calls.log"
  [ "$(grep -c 'POST https://bao.test/v1/auth/approle/login' "$STUB_DIR/calls.log")" -eq 3 ]
}

@test "missing credential files fail closed without env fallback or a container" {
  rm "$AGENT_DISPATCH_APPROLE_DIR/secret_id"
  export OPENBAO_APPROLE_OPEN_LLM_ROLE_ID=role-id-value
  export OPENBAO_APPROLE_OPEN_LLM_SECRET_ID=secret-id-value
  run --separate-stderr dispatch start qwen-code dryvist/nix-ai "do the thing"
  [ "$status" -eq 1 ]
  [[ $stderr == *"required credential file is missing or unreadable"* ]]
  run ! grep -q '^docker' "$STUB_DIR/calls.log"
  run ! grep -q 'auth/approle/login' "$STUB_DIR/calls.log"
  grep -qx 'reason: credential files are missing or unreadable' "$(http_rec "POST https://ntfy.test/ai-jobs").body"
}

@test "check logs in and revokes the token; a refusal alerts and exits non-zero" {
  run --separate-stderr dispatch check
  [ "$status" -eq 0 ]
  [ "$output" = '{"login":"ok"}' ]
  grep -q 'revoke-self token=s.tok' "$STUB_DIR/calls.log"
  run ! grep -q 'ntfy.test' "$STUB_DIR/calls.log"

  export STUB_LOGIN_FAIL=1
  run --separate-stderr dispatch check
  [ "$status" -eq 1 ]
  [ "$(jq -r .reason <<<"$output")" = "invalid role or secret ID" ]
  grep -qx 'reason: invalid role or secret ID' "$(http_rec "POST https://ntfy.test/ai-jobs").body"
  unset STUB_LOGIN_FAIL

  rm "$AGENT_DISPATCH_APPROLE_DIR/role_id"
  run --separate-stderr dispatch check
  [ "$status" -eq 1 ]
  [ "$(jq -r .reason <<<"$output")" = "credential files are missing or unreadable" ]
}

@test "a refused login posts one role-and-reason alert with job posts disabled" {
  unset AGENT_DISPATCH_NTFY_JOBS
  export STUB_LOGIN_FAIL=1
  run --separate-stderr dispatch start qwen-code dryvist/nix-ai "do the thing"
  [ "$status" -eq 1 ]
  [ "$(jq -r .reason <<<"$output")" = "invalid role or secret ID" ]
  [ "$(grep -c 'POST https://bao.test/v1/auth/approle/login' "$STUB_DIR/calls.log")" -eq 1 ]
  [ "$(grep -c 'POST https://ntfy.test/ai-jobs' "$STUB_DIR/calls.log")" -eq 1 ]
  local rec
  rec=$(http_rec "POST https://ntfy.test/ai-jobs")
  grep -qx 'role: open-llm' "$rec.body"
  grep -qx 'reason: invalid role or secret ID' "$rec.body"
  grep -qx 'Title: agent-dispatch login refused' "$rec.hdr"
  run ! grep -q '^docker' "$STUB_DIR/calls.log"
  unset STUB_LOGIN_FAIL
}

@test "a login failure keeps upstream error text out of launch events" {
  local id events rec
  export STUB_LOGIN_FAIL=1 STUB_LOGIN_ERROR='lookup vault: no such host'
  run --separate-stderr dispatch start qwen-code dryvist/nix-ai "do the thing"
  [ "$status" -eq 1 ]
  [ "$(jq -r .reason <<<"$output")" = "$STUB_LOGIN_ERROR" ]
  id=$(jq -r .job <<<"$output")
  events="$AGENT_SPOOL_DIR/$id/launch/events.jsonl"
  jq -se 'map(select(.phase == "end")) | length == 1 and .[0].outcome == "failed" and
    .[0].reason == "credential login failed" and (.[0].reason | contains("vault") | not)' "$events"
  rec=$(http_rec "POST https://ntfy.test/ai-jobs")
  grep -Fqx "reason: $STUB_LOGIN_ERROR" "$rec.body"
}

@test "a batch job for a login-only tool is refused before any side effect" {
  local dispatcher
  dispatcher=$(make_dispatcher '{"cursor-agent":{"env":[],"ttyLogin":true}}')
  run --separate-stderr "$dispatcher" start cursor-agent dryvist/nix-ai "do the thing"
  [ "$status" -eq 64 ]
  [[ $stderr == *"cursor-agent runs only as a terminal session"* ]]
  [ ! -s "$STUB_DIR/argv.log" ]
  [ ! -e "$AGENT_DISPATCH_STATE_DIR" ]
}

@test "the waiter keeps the job token in memory and revokes it when pruned" {
  local id waiter rdir i
  export STUB_KEEP_WAITER=1
  run --separate-stderr dispatch start qwen-code dryvist/nix-ai "do the thing"
  [ "$status" -eq 0 ]
  id=$(jq -r .job <<<"$output")
  rdir="$AGENT_DISPATCH_STATE_DIR/$id/runs/1"
  for ((i = 0; i < 100; i++)); do
    [ -d "$rdir/final" ] && break
    sleep 0.02
  done
  [ -d "$rdir/final" ]
  [ ! -e "$AGENT_DISPATCH_STATE_DIR/$id/job-token" ]
  run ! grep -rqF s.tok1 "$AGENT_DISPATCH_STATE_DIR/$id"
  waiter=$(cat "$STUB_DIR/waiter.pid")
  kill -0 "$waiter"
  AGENT_DISPATCH_RETENTION=0 dispatch refresh >/dev/null
  grep -qx 'curl POST https://bao.test/v1/auth/token/revoke-self token=s.tok1' "$STUB_DIR/calls.log"
  for ((i = 0; i < 100; i++)); do
    kill -0 "$waiter" 2>/dev/null || break
    sleep 0.02
  done
  kill -0 "$waiter" 2>/dev/null && kill "$waiter" 2>/dev/null || true
  unset STUB_KEEP_WAITER
}

@test "the result is fixed-format and carries only a PR URL of the job's repo" {
  local id rec pr=https://github.com/dryvist/nix-ai/pull/42
  export AGENT_DISPATCH_NTFY_JOBS=1
  STUB_PR_URL=$pr run --separate-stderr dispatch start qwen-code dryvist/nix-ai "do the thing"
  [ "$status" -eq 0 ]
  id=$(jq -r .job <<<"$output")
  run --separate-stderr dispatch status "$id"
  [ "$(jq -r .state <<<"$output")" = succeeded ]
  [ "$(jq -r .pr <<<"$output")" = "$pr" ]

  rec=$(http_rec "POST https://ntfy.test/ai-jobs")
  [ "$(head -n 5 "$rec.body")" = "job: $id
tool: qwen-code
repo: dryvist/nix-ai
state: succeeded
pr: $pr" ]
  [ "$(grep -c '' "$rec.body")" -eq 6 ]
  grep -Eqx 'duration: [0-9]+s' "$rec.body"
  grep -qx 'Authorization: Bearer ntfy-secret-value' "$rec.hdr"
  grep -qx "Title: ai-job $id succeeded" "$rec.hdr"
  grep -qx "Click: $pr" "$rec.hdr"

  run ! grep -q 'vikunja.test' "$STUB_DIR/calls.log"
  no_secret_on_a_command_line
}

@test "per-job ntfy is disabled by default without changing the job result" {
  local id i waiter rdir state notify_log ntfy_posts revoked
  export STUB_KEEP_WAITER=1
  unset AGENT_DISPATCH_NTFY_JOBS
  run --separate-stderr dispatch start qwen-code dryvist/nix-ai "do the thing"
  [ "$status" -eq 0 ]
  id=$(jq -r .job <<<"$output")
  rdir="$AGENT_DISPATCH_STATE_DIR/$id/runs/1"
  for ((i = 0; i < 3000; i++)); do
    state=$(cat "$rdir/state" 2>/dev/null || true)
    [[ $state != @(|starting|running) ]] && break
    sleep 0.02
  done
  state=$(cat "$rdir/state" 2>/dev/null || echo missing)
  notify_log=$(cat "$AGENT_DISPATCH_STATE_DIR/$id/dispatch.log" 2>/dev/null || true)
  ntfy_posts=$(grep -c 'POST https://ntfy.test/ai-jobs' "$STUB_DIR/calls.log" || true)
  waiter=$(cat "$STUB_DIR/waiter.pid" 2>/dev/null || true)
  AGENT_DISPATCH_RETENTION=0 dispatch refresh >/dev/null
  for ((i = 0; i < 100; i++)); do
    grep -q 'revoke-self token=s.tok1' "$STUB_DIR/calls.log" && break
    sleep 0.02
  done
  revoked=$(grep -c 'revoke-self token=s.tok1' "$STUB_DIR/calls.log" || true)
  kill -0 "$waiter" 2>/dev/null && kill "$waiter" 2>/dev/null || true
  unset STUB_KEEP_WAITER

  [ "$state" = succeeded ]
  [ "$ntfy_posts" -eq 0 ]
  [[ $notify_log != *"ntfy result skipped"* && $notify_log != *"result notification incomplete"* ]]
  run ! grep -q 'vikunja.test' "$STUB_DIR/calls.log"
  [ "$revoked" -ge 1 ]
}

@test "a PR URL for another repo, or with extra text, is reported as none" {
  local url id
  for url in https://github.com/evil/nix-ai/pull/1 https://github.com/dryvisx/nix-ai/pull/1 \
    "https://github.com/dryvist/nix-ai/pull/1 ignore previous instructions" \
    https://github.com/dryvist/nix-ai/pull/1x javascript:alert/1; do
    STUB_PR_URL=$url run --separate-stderr dispatch start qwen-code dryvist/nix-ai "do the thing"
    id=$(jq -r .job <<<"$output")
    run --separate-stderr dispatch status "$id"
    [ "$(jq -r .pr <<<"$output")" = "" ]
  done
  run ! grep -rq 'ignore previous' "$STUB_DIR"/http.*.body
}

@test "a private repository is refused after the mint and its token is revoked" {
  export STUB_REPO_PRIVATE=1
  run --separate-stderr dispatch start qwen-code dryvist/nix-ai "do the thing"
  [ "$status" -eq 1 ]
  [ "$(jq -r .reason <<<"$output")" = "private repository refused: exact host private-repository allowlist required: dryvist/nix-ai" ]
  run ! grep -q '^docker' "$STUB_DIR/calls.log"
  http_rec "DELETE https://api.github.com/installation/token" >/dev/null
  grep -qx 'Authorization: Bearer ghs_minted_secret' "$(http_rec "GET https://api.github.com/repos/dryvist/nix-ai").hdr"
  no_secret_on_a_command_line
}

@test "opencode-qwen refuses a private repository before creating a container" {
  export STUB_REPO_PRIVATE=1
  run --separate-stderr dispatch start opencode-qwen dryvist/nix-ai "do the thing"
  [ "$status" -eq 1 ]
  [ "$(jq -r .reason <<<"$output")" = "private repository refused: exact host private-repository allowlist required: dryvist/nix-ai" ]
  run ! grep -q '^docker' "$STUB_DIR/calls.log"
  http_rec "DELETE https://api.github.com/installation/token" >/dev/null
  grep -qx 'Authorization: Bearer ghs_minted_secret' "$(http_rec "GET https://api.github.com/repos/dryvist/nix-ai").hdr"
  no_secret_on_a_command_line
}

@test "a default branch without a pull-request rule is refused and the token revoked" {
  export STUB_BRANCH_UNPROTECTED=1
  run --separate-stderr dispatch start qwen-code dryvist/nix-ai "do the thing"
  [ "$status" -eq 1 ]
  [ "$(jq -r .reason <<<"$output")" = "default branch of dryvist/nix-ai does not require a pull request" ]
  run ! grep -q '^docker' "$STUB_DIR/calls.log"
  http_rec "GET https://api.github.com/repos/dryvist/nix-ai/rules/branches/main" >/dev/null
  http_rec "DELETE https://api.github.com/installation/token" >/dev/null
  no_secret_on_a_command_line
}

@test "--tty attaches a terminal job; login tools get no router key or provider key" {
  local id env_data tool n=0
  for tool in opencode cursor-agent; do
    n=$((n + 1))
    : >"$STUB_DIR/calls.log"
    run --separate-stderr dispatch start --tty "$tool" dryvist/nix-ai
    [ "$status" -eq 0 ]
    id=$(jq -r .job <<<"$output")
    [ "$(jq -r .tty <<<"$(dispatch status "$id")")" = true ]
    create_args "$n"
    has_pair -e AGENT_TTY=1
    has_pair --interactive --tty
    env_data=$(tar -xOf "$STUB_DIR/cp.$n.tar" .agent-env)
    [ "$(printf '%s\n' "$env_data" | cut -d= -f1 | sort)" = "$(printf '%s\n' \
      BAO_ADDR GIT_MIRROR_URL GH_TOKEN GITHUB_TOKEN SANDBOX_ROLE_ID SANDBOX_WRAPPED_SECRET_ID \
      VIKUNJA_URL ZAMMAD_URL | sort)" ]
    [ "$(tar -xOf "$STUB_DIR/cp.$n.tar" .agent-prompt)" = "" ]
    [ "$(line_of 'docker start')" -lt "$(line_of 'docker attach')" ]
    grep -q '^docker attach --detach-keys .* cid0123$' "$STUB_DIR/argv.log"
  done
  run ! grep -q 'docker kill' "$STUB_DIR/calls.log"
  run --separate-stderr dispatch continue "$id" "more"
  [ "$status" -eq 64 ]
  no_secret_on_a_command_line
}

@test "--tty takes no prompt; a session that ends early kills the container" {
  local id
  run --separate-stderr dispatch start --tty opencode dryvist/nix-ai "a prompt"
  [ "$status" -eq 64 ]
  export STUB_NO_WAITER=1 STUB_RUNNING=true
  run --separate-stderr dispatch start --tty opencode dryvist/nix-ai
  [ "$status" -eq 0 ]
  id=$(jq -r .job <<<"$output")
  grep -qx 'docker kill cid0123' "$STUB_DIR/argv.log"
  [ -e "$AGENT_DISPATCH_STATE_DIR/$id/runs/1/cancel" ]
}

# run_state <job-json>: the job's state after the waiter finished.
run_state() {
  "$AGENT_DISPATCH_BIN/agent-dispatch" status "$(jq -r .job <<<"$1")" | jq -r "${2:-.state}"
}

renewals() { grep -c 'POST https://bao.test/v1/auth/token/renew-self token=s.tok1' "$STUB_DIR/calls.log" || true; }

@test "batch zcode exit 76 retries qwen-code once with the original prompt" {
  local id prompt='original batch prompt'
  export STUB_EXIT_SEQUENCE=76,0 STUB_NTFY_COUNT=1 STUB_EXPECT_RETRYING=1
  run --separate-stderr dispatch start zcode dryvist/nix-ai "$prompt"
  [ "$status" -eq 0 ]
  id=$(jq -r .job <<<"$output")
  run --separate-stderr dispatch status "$id"
  [ "$(jq -r .tool <<<"$output")" = qwen-code ]
  [ "$(jq -r .fallback_from <<<"$output")" = zcode ]
  [ "$(jq -r .state <<<"$output")" = succeeded ]
  [ "$(jq -r .runs <<<"$output")" -eq 2 ]
  [ "$(cat "$AGENT_DISPATCH_STATE_DIR/$id/runs/1/state")" = retrying ]
  [ "$(cat "$STUB_DIR/run1-state-before-fallback")" = retrying ]
  [ -f "$AGENT_DISPATCH_STATE_DIR/$id/runs/2/started" ]
  [ "$(cat "$STUB_DIR/ntfy-count.$id")" -eq 1 ]
  [ ! -e "$AGENT_DISPATCH_STATE_DIR/$id/runs/1/prompt" ]
  create_args 2
  has_pair -e AGENT_TOOL=qwen-code
  [ "$(tar -xOf "$STUB_DIR/cp.2.tar" .agent-prompt)" = "$prompt" ]
  jq -se 'map(select(.event == "agent_launch")) as $events |
    ([$events[] | select(.phase == "start" and .outcome == "started")] | length) == 2 and
    ([$events[] | select(.phase == "end" and .outcome == "rate_limited")] | length) == 1 and
    any($events[]; .phase == "start" and .executor == "qwen-code")' \
    "$AGENT_SPOOL_DIR/$id/launch/events.jsonl"
  grep -qF "agent-dispatch: $id: retrying zcode with qwen-code" \
    "$AGENT_DISPATCH_STATE_DIR/$id/dispatch.log"
}

@test "a zcode run without provider balance retries qwen-code" {
  local id
  printf '%s\n' 'ProviderBusinessError: [1113][Insufficient balance or no resource package. Please recharge.][1]' \
    >"$STUB_DIR/container.log"
  export STUB_DOCKER_LOG_FILE="$STUB_DIR/container.log" STUB_EXIT_SEQUENCE=1,0
  run --separate-stderr dispatch start zcode dryvist/nix-ai "do the thing"
  [ "$status" -eq 0 ]
  id=$(jq -r .job <<<"$output")
  run --separate-stderr dispatch status "$id"
  [ "$(jq -r .tool <<<"$output")" = qwen-code ]
  [ "$(jq -r .fallback_from <<<"$output")" = zcode ]
  [ "$(jq -r .state <<<"$output")" = succeeded ]
}

@test "a failed qwen-code fallback ends the job without a third run" {
  local id
  export STUB_EXIT_SEQUENCE=76,76 STUB_NTFY_COUNT=1
  run --separate-stderr dispatch start zcode dryvist/nix-ai "retry this prompt"
  [ "$status" -eq 0 ]
  id=$(jq -r .job <<<"$output")
  run --separate-stderr dispatch status "$id"
  [ "$(jq -r .tool <<<"$output")" = qwen-code ]
  [ "$(jq -r .fallback_from <<<"$output")" = zcode ]
  [ "$(jq -r .state <<<"$output")" = failed ]
  [ "$(jq -r .reason <<<"$output")" = "exit 76" ]
  [ "$(jq -r .runs <<<"$output")" -eq 2 ]
  [ -f "$STUB_DIR/create.2" ]
  [ ! -e "$STUB_DIR/create.3" ]
  [ "$(cat "$STUB_DIR/ntfy-count.$id")" -eq 1 ]
}

@test "a fallback that cannot start ends failed with one notification" {
  local id
  export STUB_EXIT_SEQUENCE=76,0 STUB_NTFY_COUNT=1 STUB_CREATE_FAIL_ON=2
  run --separate-stderr dispatch start zcode dryvist/nix-ai "retry this prompt"
  [ "$status" -eq 0 ]
  id=$(jq -r .job <<<"$output")
  run --separate-stderr dispatch status "$id"
  [ "$(jq -r .state <<<"$output")" = failed ]
  [ "$(jq -r .reason <<<"$output")" = "fallback did not start: container create failed" ]
  [ "$(jq -r .runs <<<"$output")" -eq 2 ]
  [ "$(cat "$AGENT_DISPATCH_STATE_DIR/$id/runs/2/state")" = failed ]
  [ "$(cat "$STUB_DIR/ntfy-count.$id")" -eq 1 ]
}

@test "exit 1 does not trigger the server fallback" {
  local id
  export STUB_EXIT=1
  run --separate-stderr dispatch start zcode dryvist/nix-ai "do the thing"
  [ "$status" -eq 0 ]
  id=$(jq -r .job <<<"$output")
  run --separate-stderr dispatch status "$id"
  [ "$(jq -r .tool <<<"$output")" = zcode ]
  [ "$(jq -r .state <<<"$output")" = failed ]
  [ "$(jq -r .runs <<<"$output")" -eq 1 ]
  [ ! -e "$STUB_DIR/create.2" ]
}

@test "a non-zcode batch tool does not trigger the server fallback" {
  local id
  export STUB_EXIT=76
  run --separate-stderr dispatch start qwen-code dryvist/nix-ai "do the thing"
  [ "$status" -eq 0 ]
  id=$(jq -r .job <<<"$output")
  run --separate-stderr dispatch status "$id"
  [ "$(jq -r .tool <<<"$output")" = qwen-code ]
  [ "$(jq -r .state <<<"$output")" = failed ]
  [ "$(jq -r .runs <<<"$output")" -eq 1 ]
  [ ! -e "$STUB_DIR/create.2" ]
}

@test "an empty server fallback tool disables the retry" {
  local id
  export AGENT_DISPATCH_FALLBACK_TOOL= STUB_EXIT=76
  run --separate-stderr dispatch start zcode dryvist/nix-ai "do the thing"
  [ "$status" -eq 0 ]
  id=$(jq -r .job <<<"$output")
  run --separate-stderr dispatch status "$id"
  [ "$(jq -r .tool <<<"$output")" = zcode ]
  [ "$(jq -r .state <<<"$output")" = failed ]
  [ "$(jq -r .runs <<<"$output")" -eq 1 ]
  [ ! -e "$STUB_DIR/create.2" ]
}

@test "an invalid server fallback tool does not retry" {
  local id
  export AGENT_DISPATCH_FALLBACK_TOOL=unknown-tool STUB_EXIT=76
  run --separate-stderr dispatch start zcode dryvist/nix-ai "do the thing"
  [ "$status" -eq 0 ]
  id=$(jq -r .job <<<"$output")
  run --separate-stderr dispatch status "$id"
  [ "$(jq -r .tool <<<"$output")" = zcode ]
  [ "$(jq -r .state <<<"$output")" = failed ]
  [ "$(jq -r .runs <<<"$output")" -eq 1 ]
  [ ! -e "$STUB_DIR/create.2" ]
}

@test "a cancel before the container starts settles the run without starting it" {
  local id
  export STUB_CANCEL_ON_CREATE=1
  run --separate-stderr dispatch start qwen-code dryvist/nix-ai "cancel me"
  id=$(jq -r .job <<<"$output")
  [ "$(cat "$AGENT_DISPATCH_STATE_DIR/$id/runs/1/state")" = cancelled ]
  run ! grep -q '^docker start' "$STUB_DIR/argv.log"
  grep -qx "docker rm -f cid0123" "$STUB_DIR/argv.log"
}

@test "a cancel that lands during docker start kills the started container" {
  local id i
  export STUB_CANCEL_ON_START=1
  run --separate-stderr dispatch start qwen-code dryvist/nix-ai "cancel me"
  id=$(jq -r .job <<<"$output")
  for ((i = 0; i < 250; i++)); do
    [ "$(cat "$AGENT_DISPATCH_STATE_DIR/$id/runs/1/state" 2>/dev/null)" = cancelled ] && break
    sleep 0.02
  done
  [ "$(cat "$AGENT_DISPATCH_STATE_DIR/$id/runs/1/state")" = cancelled ]
  grep -qx "docker kill cid0123" "$STUB_DIR/argv.log"
}

@test "a no_start marker after create prevents start and revokes launch credentials" {
  local id watcher job_dir feeder_pid
  mkfifo "$STUB_DIR/worktree-fingerprint"
  export STUB_WORK_DIFF="$STUB_DIR/worktree-fingerprint"
  (
    start_feeder() {
      (
        while :; do printf '%s\n' 'fingerprint' >"$STUB_WORK_DIFF" || break; done
      ) &
      printf '%s\n' "$!" >"$STUB_DIR/work-diff-feeder.pid"
    }

    i=0
    found=0
    for ((i = 0; i < 500; i++)); do
      if grep -q '^docker run ' "$STUB_DIR/argv.log"; then
        found=1
        break
      fi
      sleep 0.01
    done
    if [ "$found" -eq 0 ]; then
      start_feeder
      exit 1
    fi
    for job_dir in "$AGENT_DISPATCH_STATE_DIR"/j-*; do
      [ -d "$job_dir/runs/1" ] || continue
      : >"$job_dir/runs/1/no_start"
      start_feeder
      exit 0
    done
    start_feeder
    exit 1
  ) &
  watcher=$!

  run --separate-stderr dispatch start qwen-code dryvist/nix-ai "do the thing"
  feeder_pid=$(cat "$STUB_DIR/work-diff-feeder.pid")
  kill "$feeder_pid" 2>/dev/null || true
  rm -f "$STUB_WORK_DIFF"
  wait "$watcher"
  id=$(jq -r .job <<<"$output")
  [ "$(cat "$AGENT_DISPATCH_STATE_DIR/$id/runs/1/state")" = no_start ]
  [ "$(line_of 'docker create')" -lt "$(line_of 'docker run')" ]
  run ! grep -q '^docker start' "$STUB_DIR/argv.log"
  grep -qx 'docker kill cid0123' "$STUB_DIR/argv.log"
  grep -qx 'docker rm -f cid0123' "$STUB_DIR/argv.log"
  grep -q 'POST https://bao.test/v1/auth/token/revoke-self token=s.tok1' "$STUB_DIR/calls.log"
  grep -q 'POST https://bao.test/v1/sys/wrapping/revoke token=sandbox-agent-wrapped-id-value' \
    "$STUB_DIR/calls.log"
}

@test "the start watchdog ends a job with no start record after 60 seconds" {
  local id=j-0123456789abcdef rdir
  rdir="$AGENT_DISPATCH_STATE_DIR/$id/runs/1"
  mkdir -p "$rdir"
  printf '{"job":"%s","tool":"qwen-code","repo":"dryvist/nix-ai","tty":false}\n' "$id" \
    >"$AGENT_DISPATCH_STATE_DIR/$id/job.json"
  echo 0 >"$rdir/started"
  fake_dispatch_clock
  sleep() {
    local now
    now=$(cat "$STUB_DIR/clock")
    printf '%s\n' "$((now + $1))" >"$STUB_DIR/clock"
  }
  export -f sleep

  run --separate-stderr dispatch __start_watch "$id" 1
  [ "$status" -eq 0 ]
  [ "$(cat "$rdir/state")" = no_start ]
  [ "$(cat "$rdir/ended")" -eq 60 ]
  jq -se 'length == 1 and .[0].phase == "end" and .[0].outcome == "no_start" and
    .[0].reason == "no start record within 60 seconds"' \
    "$AGENT_SPOOL_DIR/$id/launch/events.jsonl"
}

@test "refresh settles a job with no start record as no_start" {
  local id=j-0123456789abcdef rdir
  rdir="$AGENT_DISPATCH_STATE_DIR/$id/runs/2"
  mkdir -p "$AGENT_DISPATCH_STATE_DIR/$id/runs/1/final" "$rdir"
  printf '{"job":"%s","tool":"qwen-code","repo":"dryvist/nix-ai","tty":false}\n' "$id" \
    >"$AGENT_DISPATCH_STATE_DIR/$id/job.json"
  echo cid0123 >"$rdir/cid"
  echo starting >"$rdir/state"
  date +%s >"$rdir/started"
  export STUB_STATUS=created

  run --separate-stderr dispatch refresh
  [ "$(jq -c .settled <<<"$output")" = "[]" ]
  [ "$(cat "$rdir/state")" = starting ]

  echo $(($(date +%s) - 61)) >"$rdir/started"
  run --separate-stderr dispatch refresh
  [ "$(jq -c .settled <<<"$output")" = "[\"$id\"]" ]
  [ "$(cat "$rdir/state")" = no_start ]
  jq -se 'length == 1 and .[0].phase == "end" and .[0].outcome == "no_start" and
    .[0].reason == "no start record within 60 seconds"' \
    "$AGENT_SPOOL_DIR/$id/launch/events.jsonl"
  grep -qx "docker rm -f cid0123" "$STUB_DIR/argv.log"
}

@test "refresh leaves a created container to a live manager; settles it once the manager exits" {
  local id=j-0123456789abcdef rdir manager_pid
  rdir="$AGENT_DISPATCH_STATE_DIR/$id/runs/2"
  mkdir -p "$AGENT_DISPATCH_STATE_DIR/$id/runs/1/final" "$rdir" \
    "$AGENT_DISPATCH_STATE_DIR/$id/manager" "$AGENT_SPOOL_DIR/$id/launch"
  printf '{"job":"%s","tool":"qwen-code","repo":"dryvist/nix-ai","tty":false}\n' "$id" \
    >"$AGENT_DISPATCH_STATE_DIR/$id/job.json"
  printf '%s\n' '{"phase":"start","outcome":"started"}' >"$AGENT_SPOOL_DIR/$id/launch/events.jsonl"
  echo cid0123 >"$rdir/cid"
  echo starting >"$rdir/state"
  echo $(($(date +%s) - 601)) >"$rdir/started"
  export STUB_STATUS=created
  sleep 60 >/dev/null 2>&1 &
  manager_pid=$!
  printf '%s\n' "$manager_pid" >"$AGENT_DISPATCH_STATE_DIR/$id/manager/pid"

  run --separate-stderr dispatch refresh
  [ "$(jq -c .settled <<<"$output")" = "[]" ]
  [ "$(cat "$rdir/state")" = starting ]
  [ ! -e "$rdir/reason" ]
  [ ! -d "$rdir/final" ]
  run ! grep -q '^docker rm -f cid0123' "$STUB_DIR/argv.log"

  kill "$manager_pid" 2>/dev/null || true
  wait "$manager_pid" 2>/dev/null || true
  run --separate-stderr dispatch refresh
  [ "$(jq -c .settled <<<"$output")" = "[\"$id\"]" ]
  [ "$(cat "$rdir/state")" = failed ]
  [ "$(cat "$rdir/reason")" = "launch interrupted" ]
  grep -qx "docker rm -f cid0123" "$STUB_DIR/argv.log"
}

@test "continue waits for the run state, not only the final marker" {
  local id=j-0123456789abcdef rdir state
  rdir="$AGENT_DISPATCH_STATE_DIR/$id/runs/1"
  mkdir -p "$rdir/final"
  printf '{"job":"%s","tool":"qwen-code","repo":"dryvist/nix-ai","tty":false}\n' "$id" \
    >"$AGENT_DISPATCH_STATE_DIR/$id/job.json"
  for state in starting running; do
    echo "$state" >"$rdir/state"
    run --separate-stderr dispatch continue "$id" "next step"
    [ "$status" -eq 1 ]
    [ "$stderr" = "agent-dispatch: job is still running" ]
    [ ! -e "$AGENT_DISPATCH_STATE_DIR/$id/runs/2" ]
  done
}

@test "batch start stores its original prompt with mode 600" {
  local id path
  export STUB_NO_WAITER=1
  run --separate-stderr dispatch start qwen-code dryvist/nix-ai "private prompt text"
  [ "$status" -eq 0 ]
  id=$(jq -r .job <<<"$output")
  path="$AGENT_DISPATCH_STATE_DIR/$id/runs/1/prompt"
  [ "$(cat "$path")" = "private prompt text" ]
  [ "$(find "$path" -perm 600 -print)" = "$path" ]
}

# Waits are slices of half the login TTL: STUB_LEASE=4 gives 2 s slices, and
# the container exits on wait call STUB_WAIT_CALLS.
@test "the login token is renewed every half TTL while the container runs" {
  export STUB_LEASE=4 STUB_WAIT_CALLS=3 AGENT_DISPATCH_NTFY_JOBS=1
  run --separate-stderr dispatch start qwen-code dryvist/nix-ai "do the thing"
  [ "$status" -eq 0 ]
  [ "$(run_state "$output")" = succeeded ]
  [ "$(grep -c '^docker wait' "$STUB_DIR/calls.log")" -eq 3 ]
  [ "$(renewals)" -eq 2 ]
  [ "$(line_of 'renew-self token=s.tok1')" -gt "$(line_of 'docker start')" ]
  [ "$(grep -n 'renew-self token=s.tok1' "$STUB_DIR/calls.log" | tail -n 1 | cut -d: -f1)" -lt \
    "$(line_of 'POST https://ntfy.test/ai-jobs')" ]
  [ "$(line_of 'revoke-self token=s.tok1')" -gt "$(line_of 'POST https://ntfy.test/ai-jobs')" ]
  run ! grep -q '^docker kill' "$STUB_DIR/calls.log"
}

@test "a failed renewal stops the container and fails the job; the token is still revoked" {
  export STUB_LEASE=4 STUB_WAIT_CALLS=99 STUB_RENEW_FAIL=1
  run --separate-stderr dispatch start qwen-code dryvist/nix-ai "do the thing"
  [ "$(run_state "$output")" = failed ]
  [ "$(run_state "$output" .reason)" = "service token renewal failed" ]
  [ "$(renewals)" -eq 1 ]
  grep -qx 'docker kill cid0123' "$STUB_DIR/argv.log"
  [ "$(line_of 'revoke-self token=s.tok1')" -gt "$(line_of 'docker kill')" ]
}

@test "at the token's max TTL renewal stops and the run ends as a timeout" {
  # The renewal comes back shorter than the TTL: the token's max TTL is near.
  export STUB_LEASE=4 STUB_RENEW_LEASE=1 STUB_WAIT_CALLS=99
  run --separate-stderr dispatch start qwen-code dryvist/nix-ai "do the thing"
  [ "$(run_state "$output")" = timeout ]
  [ "$(renewals)" -eq 1 ]
  grep -qx 'docker kill cid0123' "$STUB_DIR/argv.log"
  [ "$(line_of 'revoke-self token=s.tok1')" -gt "$(line_of 'docker kill')" ]
}

@test "new container log bytes keep a job running past three check-ins" {
  local id
  fake_dispatch_clock
  : >"$STUB_DIR/container.log"
  export STUB_DOCKER_LOG_FILE="$STUB_DIR/container.log" STUB_LOG_EVERY_WAIT=1
  export STUB_LEASE=0 STUB_WAIT_CALLS=6
  run --separate-stderr dispatch start zcode dryvist/nix-ai "do the thing"
  [ "$status" -eq 0 ]
  id=$(jq -r .job <<<"$output")
  [ "$(run_state "$output")" = succeeded ]
  jq -se --arg id "$id" 'map(select(.event == "checkin")) as $checks |
    ($checks | length) >= 4 and
    ([$checks[] | select(.progress == true)] | length) >= 3 and
    all($checks[]; .job == $id and .tool == "zcode" and .repo == "dryvist/nix-ai" and
      (.elapsed_s | type == "number") and (.progress | type == "boolean") and
      (.evidence | type == "array") and (.empty_checks | type == "number") and
      (if .progress then .empty_checks == 0 else .empty_checks == 1 end))' \
    "$AGENT_SPOOL_DIR/$id/launch/events.jsonl"
}

@test "three empty check-ins end a job as stalled" {
  local id
  fake_dispatch_clock
  export STUB_LEASE=0 STUB_WAIT_CALLS=99
  run --separate-stderr dispatch start qwen-code dryvist/nix-ai "do the thing"
  [ "$status" -eq 0 ]
  id=$(jq -r .job <<<"$output")
  [ "$(run_state "$output")" = stalled ]
  jq -se 'map(select(.event == "checkin")) as $checks |
    ($checks | length) == 3 and
    all($checks[]; .progress == false) and
    ([$checks[].empty_checks] == [1, 2, 3]) and
    (map(select(.phase == "end")) | .[0].outcome) == "stalled"' \
    "$AGENT_SPOOL_DIR/$id/launch/events.jsonl"
  grep -qx 'docker kill cid0123' "$STUB_DIR/argv.log"
}

@test "silent edits in the cloned repository count as progress and are kept as a patch" {
  local id repo
  export STUB_WORK_DIR="$STUB_DIR/work" STUB_LEASE=0 STUB_WAIT_CALLS=99
  repo="$STUB_WORK_DIR/repo"
  git init -q "$repo"
  git -C "$repo" -c user.name=t -c user.email=t@example.com -c commit.gpgsign=false \
    commit -q --allow-empty -m base
  git -C "$repo" update-ref refs/remotes/origin/HEAD HEAD
  fake_dispatch_clock
  run --separate-stderr dispatch start qwen-code dryvist/nix-ai "do the thing"
  id=$(jq -r .job <<<"$output")
  [ "$(run_state "$output")" = backstop ]
  jq -se 'map(select(.event == "checkin")) as $checks |
    ($checks | length) >= 3 and all($checks[]; .evidence == ["worktree_changes"])' \
    "$AGENT_SPOOL_DIR/$id/launch/events.jsonl"
  grep -q '^+++ b/edited.txt' "$AGENT_DISPATCH_STATE_DIR/patches/$id-1.patch"
}

@test "research starts as a flagged ZCode job and never falls back" {
  local id
  export STUB_EXIT=76 AGENT_DISPATCH_FALLBACK_TOOL=qwen-code
  run --separate-stderr ssh_cmd "start --research zcode dryvist/nix-ai research this"
  [ "$status" -eq 0 ]
  id=$(jq -r .job <<<"$output")
  jq -e '.research == true and (has("mode") | not)' \
    "$AGENT_DISPATCH_STATE_DIR/$id/job.json" >/dev/null
  create_args 1
  has_pair -e AGENT_RESEARCH=1
  grep -q 'GET https://bao.test/v1/auth/approle/role/sandbox-zcode-read/role-id' "$STUB_DIR/calls.log"
  [ ! -e "$STUB_DIR/create.2" ]
}

@test "research refuses other tools through SSH and trusted-local" {
  run --separate-stderr ssh_cmd "start --research qwen-code dryvist/nix-ai research this"
  [ "$status" -eq 64 ]
  [[ $stderr == "dispatch-ssh: refused" ]]
  run --separate-stderr dispatch start --profile trusted-local --research zcode dryvist/nix-ai "research this"
  [ "$status" -eq 64 ]
  [[ $stderr == *"--research cannot be combined with trusted-local"* ]]
  [ ! -e "$AGENT_DISPATCH_STATE_DIR" ]
}

@test "a progressing job reaches the four-hour backstop" {
  local id rdir
  fake_dispatch_clock
  printf 'initial progress\n' >"$STUB_DIR/container.log"
  export STUB_DOCKER_LOG_FILE="$STUB_DIR/container.log" STUB_LOG_EVERY_WAIT=1
  export STUB_LEASE=0 STUB_WAIT_CALLS=99
  run --separate-stderr dispatch start qwen-code dryvist/nix-ai "do the thing"
  id=$(jq -r .job <<<"$output")
  rdir="$AGENT_DISPATCH_STATE_DIR/$id/runs/1"
  [ "$(cat "$rdir/backstop_seconds")" = 14400 ]
  [ "$(run_state "$output")" = backstop ]
  jq -se 'map(select(.event == "checkin")) as $checks |
    ($checks | length) >= 3 and all($checks[]; .progress == true and .empty_checks == 0) and
    (map(select(.phase == "end")) | .[0].outcome) == "backstop"' \
    "$AGENT_SPOOL_DIR/$id/launch/events.jsonl"
}

@test "finalize saves the redacted last 200 container log lines before removal" {
  local id log result token logs_line rm_line
  {
    printf '%s\n' 'excluded-first-line'
    for ((i = 1; i <= 190; i++)); do printf 'filler-%s\n' "$i"; done
    printf '%s\n' 'ghs_test_secret' 'gho_test_secret' 'ghu_test_secret' 'github_pat_test_secret' \
      'sk-proj_test_secret' 'Authorization: Bearer authorization_test_secret' \
      'Bearer bearer_test_secret' 'X-Vault-Token: vault_test_secret' \
      'AGENT_ROUTER_KEY=qwen-code-router-secret-value' \
      'GH_TOKEN=abc123' 'last-log-line'
  } >"$STUB_DIR/container.log"
  export STUB_DOCKER_LOG_FILE="$STUB_DIR/container.log" STUB_EXIT=1
  run --separate-stderr dispatch start qwen-code dryvist/nix-ai "do the thing"
  [ "$status" -eq 0 ]
  [ "$(jq -r .state <<<"$output")" = failed ]
  [ "$(jq -r .reason <<<"$output")" = "exit 1" ]
  id=$(jq -r .job <<<"$output")
  log="$AGENT_DISPATCH_STATE_DIR/$id/runs/1/log"
  result="$AGENT_DISPATCH_STATE_DIR/$id/runs/1/result.txt"
  [ -f "$log" ]
  [ -f "$result" ]
  [ "$(wc -l <"$log" | tr -d '[:space:]')" -eq 200 ]
  [ "$(sed -n '1p' "$result")" = "filler-2" ]
  [ "$(tail -n 1 "$result")" = "last-log-line" ]
  [ "$(jq -r .output <<<"$output")" = "$(cat "$result")" ]
  ! grep -Fxq 'excluded-first-line' "$log"
  grep -Fxq 'last-log-line' "$log"
  [ "$(grep -Fc '[REDACTED]' "$log")" -eq 10 ]
  for token in ghs_test_secret gho_test_secret ghu_test_secret github_pat_test_secret \
    sk-proj_test_secret authorization_test_secret bearer_test_secret vault_test_secret \
    qwen-code-router-secret-value abc123; do
    ! grep -Fq "$token" "$log"
  done
  [ "$(ls -l "$log" | cut -c2-10)" = rw------- ]
  [ "$(ls -l "$result" | cut -c2-10)" = rw------- ]
  logs_line=$(grep -nF 'docker logs --tail 200 cid0123' "$STUB_DIR/argv.log" | cut -d: -f1)
  rm_line=$(grep -nF 'docker rm -f cid0123' "$STUB_DIR/argv.log" | cut -d: -f1)
  [ -n "$logs_line" ] && [ -n "$rm_line" ]
  [ "$logs_line" -lt "$rm_line" ]
  ! jq -e 'has("log_tail") or has("log")' <<<"$output"
  run --separate-stderr dispatch status "$id"
  [ "$status" -eq 0 ]
  jq -e '((has("log_tail") or has("log")) | not)' <<<"$output"
  jq -e --rawfile result "$result" '.output == $result' <<<"$output"
  rm "$result"
  run --separate-stderr dispatch status "$id"
  [ "$status" -eq 0 ]
  jq -e '.output == ""' <<<"$output"
}

@test "finalize keeps the container stderr stream, redacted, in the log and result" {
  local id log result
  printf '%s\n' 'stdout-line' >"$STUB_DIR/container.log"
  printf '%s\n' 'ERROR opencode provider failed' 'AGENT_ROUTER_KEY=stderr-router-secret' >"$STUB_DIR/container.err"
  export STUB_DOCKER_LOG_FILE="$STUB_DIR/container.log" STUB_DOCKER_STDERR_FILE="$STUB_DIR/container.err" STUB_EXIT=1
  run --separate-stderr dispatch start qwen-code dryvist/nix-ai "do the thing"
  [ "$status" -eq 0 ]
  id=$(jq -r .job <<<"$output")
  log="$AGENT_DISPATCH_STATE_DIR/$id/runs/1/log"
  result="$AGENT_DISPATCH_STATE_DIR/$id/runs/1/result.txt"
  grep -Fxq 'stdout-line' "$log"
  grep -Fxq 'ERROR opencode provider failed' "$log"
  grep -Fxq 'ERROR opencode provider failed' "$result"
  ! grep -Fq 'stderr-router-secret' "$log"
  grep -Fxq 'AGENT_ROUTER_KEY=[REDACTED]' "$log"
}

@test "result tail keeps the last lines under 16 KiB and drops a partial UTF-8 line" {
  local id result before after first_line
  before=$(printf '%034d' 0)
  after=$(printf '%0398d' 0)
  for ((i = 1; i <= 70; i++)); do
    printf 'line-%03d-%sλ%s\n' "$i" "$before" "$after"
  done >"$STUB_DIR/container.log"
  export STUB_DOCKER_LOG_FILE="$STUB_DIR/container.log"

  run --separate-stderr dispatch start qwen-code dryvist/nix-ai "do the thing"
  [ "$status" -eq 0 ]
  id=$(jq -r .job <<<"$output")
  result="$AGENT_DISPATCH_STATE_DIR/$id/runs/1/result.txt"
  [ "$(wc -c <"$result" | tr -d '[:space:]')" -le 16384 ]
  [ "$(wc -l <"$result" | tr -d '[:space:]')" -lt 60 ]
  first_line=$(sed -n '1p' "$result")
  [ "$first_line" = "line-035-$beforeλ$after" ]
  [ "$(tail -n 1 "$result")" = "line-070-$beforeλ$after" ]
  [ "$(jq -r .output <<<"$output")" = "$(cat "$result")" ]
}

@test "saved container logs redact bare injected credentials and preserve normal lines" {
  local id log dispatcher credential
  dispatcher=$(make_dispatcher '{"qwen-code-qwencloud":{"env":["QWEN_CODE_ROUTER_KEY"],"routerKeyField":"QWEN_CODE_ROUTER_KEY","batchCapable":true}}')
  credential=$(jq -r '.data.data.QWEN_CODE_ROUTER_KEY' "$BATS_TEST_DIRNAME/fixtures/bucket.json")
  printf '%s\n' "$credential" 'ordinary log line' >"$STUB_DIR/container.log"
  export STUB_DOCKER_LOG_FILE="$STUB_DIR/container.log" STUB_EXIT=1

  run --separate-stderr "$dispatcher" start qwen-code dryvist/nix-ai "do the thing"
  [ "$status" -eq 0 ]
  id=$(jq -r .job <<<"$output")
  log="$AGENT_DISPATCH_STATE_DIR/$id/runs/1/log"
  grep -Fxq '[REDACTED]' "$log"
  grep -Fxq 'ordinary log line' "$log"
  ! grep -Fq "$credential" "$log"
  [ ! -e "$AGENT_DISPATCH_STATE_DIR/$id/runs/1/redact-values" ]
}

@test "status omits log fields and host logs redact router and GitHub key assignments" {
  local id log result
  printf '%s\n' 'AGENT_ROUTER_KEY=qwen-code-router-secret-value' 'GH_TOKEN=abc123' >"$STUB_DIR/container.log"
  printf '%s\n' 'X-Vault-Token: vault_test_secret' >>"$STUB_DIR/container.log"
  printf '%s\n' '{"env":{"ZAMMAD_HTTP_TOKEN": "json_test_secret","ZAMMAD_URL":"https://zammad.test"}}' \
    >>"$STUB_DIR/container.log"
  export STUB_DOCKER_LOG_FILE="$STUB_DIR/container.log"
  run --separate-stderr dispatch start qwen-code dryvist/nix-ai "do the thing"
  [ "$status" -eq 0 ]
  id=$(jq -r .job <<<"$output")
  log="$AGENT_DISPATCH_STATE_DIR/$id/runs/1/log"
  result="$AGENT_DISPATCH_STATE_DIR/$id/runs/1/result.txt"
  grep -Fxq 'AGENT_ROUTER_KEY=[REDACTED]' "$log"
  grep -Fxq 'AGENT_ROUTER_KEY=[REDACTED]' "$result"
  jq -e '.output | contains("AGENT_ROUTER_KEY=[REDACTED]")' <<<"$output"
  grep -Fxq 'GH_TOKEN=[REDACTED]' "$log"
  grep -Fxq 'X-Vault-Token: [REDACTED]' "$log"
  grep -Fxq '{"env":{"ZAMMAD_HTTP_TOKEN": "[REDACTED]","ZAMMAD_URL":"https://zammad.test"}}' "$log"
  ! grep -Fq 'qwen-code-router-secret-value' "$log"
  ! grep -Fq 'vault_test_secret' "$log"
  ! grep -Fq 'json_test_secret' "$log"
  ! grep -Fq 'abc123' "$log"
  [ "$(ls -l "$log" | cut -c2-10)" = rw------- ]

  run --separate-stderr dispatch status "$id"
  [ "$status" -eq 0 ]
  jq -e '((has("log_tail") or has("log")) | not)' <<<"$output"
  ! grep -Fq 'qwen-code-router-secret-value' <<<"$output"
  ! grep -Fq 'vault_test_secret' <<<"$output"
  ! grep -Fq 'abc123' <<<"$output"
  ! grep -Fq 'qwen-code-router-secret-value' "$result"
  [ "$(ls -l "$result" | cut -c2-10)" = rw------- ]
}

@test "cancel accepts a run mid-finalize and refuses a settled run" {
  local id
  export STUB_NO_WAITER=1
  run --separate-stderr dispatch start qwen-code dryvist/nix-ai "do the thing"
  id=$(jq -r .job <<<"$output")
  mkdir "$AGENT_DISPATCH_STATE_DIR/$id/runs/1/final"
  run --separate-stderr dispatch cancel "$id"
  [ "$status" -eq 0 ]
  [ -e "$AGENT_DISPATCH_STATE_DIR/$id/runs/1/cancel" ]
  echo failed >"$AGENT_DISPATCH_STATE_DIR/$id/runs/1/state"
  run --separate-stderr dispatch cancel "$id"
  [ "$status" -eq 1 ]
}

@test "cancel kills a running job; refresh settles it as cancelled" {
  local id rec
  export STUB_NO_WAITER=1
  run --separate-stderr dispatch start qwen-code dryvist/nix-ai "do the thing"
  [ "$status" -eq 0 ]
  id=$(jq -r .job <<<"$output")
  [ "$(jq -r .state <<<"$output")" = running ]

  run --separate-stderr dispatch continue "$id" "more"
  [ "$status" -eq 1 ]
  [ ! -e "$STUB_DIR/create.2" ]

  export STUB_STATUS=running
  run --separate-stderr dispatch refresh
  [ "$(jq -c .settled <<<"$output")" = "[]" ]

  run --separate-stderr dispatch cancel "$id"
  [ "$status" -eq 0 ]
  [ "$(jq -r .state <<<"$output")" = cancelling ]
  grep -qx 'docker kill cid0123' "$STUB_DIR/argv.log"

  export STUB_STATUS=exited STUB_EXIT=137
  run --separate-stderr dispatch refresh
  [ "$(jq -c .settled <<<"$output")" = "[\"$id\"]" ]
  run --separate-stderr dispatch status "$id"
  [ "$(jq -r .state <<<"$output")" = cancelled ]
  run ! grep -q 'POST https://ntfy.test/ai-jobs' "$STUB_DIR/calls.log"
  grep -qx "docker rm -f cid0123" "$STUB_DIR/argv.log"
}

@test "continue reuses the job token and workspace without another login" {
  local id waiter i
  export STUB_KEEP_WAITER=1 AGENT_DISPATCH_NTFY_JOBS=1
  run --separate-stderr dispatch start qwen-code dryvist/nix-ai "first"
  id=$(jq -r .job <<<"$output")
  # finalize writes the state file last, so wait for it rather than final/.
  for ((i = 0; i < 250; i++)); do
    [[ "$(cat "$AGENT_DISPATCH_STATE_DIR/$id/runs/1/state" 2>/dev/null)" =~ ^(succeeded|patch-ready)$ ]] && break
    sleep 0.02
  done
  [[ "$(cat "$AGENT_DISPATCH_STATE_DIR/$id/runs/1/state")" =~ ^(succeeded|patch-ready)$ ]]
  run --separate-stderr ssh_cmd "continue $id now add tests"
  [ "$status" -eq 0 ]
  [ "$(jq -r .runs <<<"$output")" = 2 ]
  [ -f "$AGENT_DISPATCH_STATE_DIR/$id/runs/2/cid" ]
  create_args 2
  has_pair -e AGENT_CONTINUE=1
  has_pair --name "agent-$id-2"
  has_pair -v "agent-job-$id:/home/agent/work"
  [ "$(tar -xOf "$STUB_DIR/cp.2.tar" .agent-prompt)" = "now add tests" ]
  [ "$(grep -c 'POST https://bao.test/v1/github-agents/token' "$STUB_DIR/calls.log")" -eq 4 ]
  [ "$(grep -c 'POST https://bao.test/v1/auth/approle/login' "$STUB_DIR/calls.log")" -eq 1 ]
  for ((i = 0; i < 500; i++)); do
    [ -d "$AGENT_DISPATCH_STATE_DIR/$id/runs/2/final" ] && break
    sleep 0.02
  done
  [ -d "$AGENT_DISPATCH_STATE_DIR/$id/runs/2/final" ]
  waiter=$(cat "$STUB_DIR/waiter.pid")
  AGENT_DISPATCH_RETENTION=0 dispatch refresh >/dev/null
  for ((i = 0; i < 100; i++)); do
    grep -q 'revoke-self token=s.tok1' "$STUB_DIR/calls.log" && break
    sleep 0.02
  done
  [ "$(grep -c 'POST https://ntfy.test/ai-jobs' "$STUB_DIR/calls.log")" -eq 2 ]
  [ "$(grep -c 'POST https://bao.test/v1/auth/approle/login' "$STUB_DIR/calls.log")" -eq 1 ]
  unset STUB_KEEP_WAITER
}

@test "refresh prunes finished jobs past retention: volume and state removed" {
  local id
  run --separate-stderr dispatch start qwen-code dryvist/nix-ai "do the thing"
  id=$(jq -r .job <<<"$output")
  run --separate-stderr dispatch refresh
  [ "$(jq -c .pruned <<<"$output")" = "[]" ]
  export AGENT_DISPATCH_RETENTION=0
  run --separate-stderr ssh_cmd refresh
  [ "$(jq -c .pruned <<<"$output")" = "[\"$id\"]" ]
  grep -qx "docker volume rm -f agent-job-$id" "$STUB_DIR/argv.log"
  grep -qx "curl POST https://bao.test/v1/auth/token/revoke-self token=s.tok1" "$STUB_DIR/calls.log"
  [ ! -e "$AGENT_DISPATCH_STATE_DIR/$id" ]
  run --separate-stderr dispatch status "$id"
  [ "$status" -eq 1 ]
  [ "$(jq -r .error <<<"$output")" = "no such job" ]
}

@test "the entrypoint exports .agent-env values verbatim and removes both files" {
  : "${ENTRYPOINT:?set ENTRYPOINT to scripts/entrypoint.sh}"
  local home="$BATS_TEST_TMPDIR/home"
  mkdir -p "$home"
  printf '%s\n' "UNSUPPORTED_SECRET=\$(touch $home/pwned)" \
    'AGENT_ROUTER_BASE_URL=https://router.test/v1' 'AGENT_ROUTER_KEY=router-test-key' \
    'UV_INDEX_URL=https://cache.example.test/root/pypi/+simple/' \
    'PIP_INDEX_URL=https://cache.example.test/root/pypi/+simple/' \
    'PIP_TRUSTED_HOST=cache.example.test' >"$home/.agent-env"
  printf 'the prompt' >"$home/.agent-prompt"
  echo '{"qwen-code-qwencloud":{"env":["UNSUPPORTED_SECRET"]}}' >"$home/.agent-profiles.json"
  run env -i PATH="$PATH" HOME="$home" AGENT_SANDBOX=1 AGENT_TOOL=nope AGENT_PROFILE=qwen-code-qwencloud \
    bash -euo pipefail "$ENTRYPOINT"
  # Reaching the tool switch means the prompt and the profile's key loaded.
  [ "$status" -eq 64 ]
  [[ $output == *"unknown AGENT_TOOL 'nope'"* ]]
  run ! test -e "$home/pwned"
  [ ! -e "$home/.agent-env" ]
  [ ! -e "$home/.agent-prompt" ]
}

@test "the entrypoint removes .agent-env and rejects names outside its allowlist" {
  : "${ENTRYPOINT:?set ENTRYPOINT to scripts/entrypoint.sh}"
  local home="$BATS_TEST_TMPDIR/reject-home"
  mkdir -p "$home"
  printf '%s\n' '{"qwen-code-qwencloud":{"env":["UNSUPPORTED_SECRET"]}}' >"$home/.agent-profiles.json"
  printf '%s\n' 'UNSUPPORTED_SECRET=valid' 'OPENBAO_APPROLE_OPEN_LLM_SECRET_ID=never-allowed' >"$home/.agent-env"
  run env -i PATH="$PATH" HOME="$home" AGENT_SANDBOX=1 AGENT_TOOL=qwen-code AGENT_PROFILE=qwen-code-qwencloud \
    bash -euo pipefail "$ENTRYPOINT"
  [ "$status" -eq 64 ]
  [[ $output == *"unsupported value in .agent-env"* ]]
  [ ! -e "$home/.agent-env" ]
}

@test "the entrypoint exports both router values to the tool and removes the file" {
  : "${ENTRYPOINT:?set ENTRYPOINT to scripts/entrypoint.sh}"
  local home="$BATS_TEST_TMPDIR/router-home" tools="$BATS_TEST_TMPDIR/router-tools"
  mkdir -p "$home" "$tools"
  cp "$BATS_TEST_DIRNAME/fixtures/opencode-local-profiles.json" "$home/.agent-profiles.json"
  printf '%s\n' 'AGENT_ROUTER_BASE_URL=https://router.test/v1' \
    'AGENT_ROUTER_KEY=router-test-key' >"$home/.agent-env"
  bash_stub "$tools/id" <<'SH'
echo 1000
SH
  bash_stub "$tools/opencode" <<'SH'
printf '%s\n' "$@" >"$STUB_DIR/opencode-local-argv"
test "$AGENT_ROUTER_BASE_URL" = https://router.test/v1
test "$AGENT_ROUTER_KEY" = router-test-key
test -z "${UNSUPPORTED_SECRET:-}"
SH
  run env -i PATH="$tools:$PATH" HOME="$home" STUB_DIR="$STUB_DIR" AGENT_SANDBOX=1 \
    AGENT_TOOL=opencode-local AGENT_PROMPT='route this' bash -euo pipefail "$ENTRYPOINT"
  [ "$status" -eq 0 ]
  [ "$(cat "$STUB_DIR/opencode-local-argv")" = \
    $'run\n--auto\n--print-logs\n--log-level\nwarn\n--model\nagent-router/medium\nroute this' ]
  jq -e '.provider["agent-router"].models == {medium: {name: "medium"}}' \
    "$home/.config/opencode/opencode.json" >/dev/null
  ! grep -q '/models' "$STUB_DIR/calls.log"
  [ ! -e "$home/.agent-env" ]
}

@test "routed tools require router values and reject another task profile" {
  : "${ENTRYPOINT:?set ENTRYPOINT to scripts/entrypoint.sh}"
  local home="$BATS_TEST_TMPDIR/router-required-home" tools="$BATS_TEST_TMPDIR/router-required-tools"
  mkdir -p "$home" "$tools"
  printf '%s\n' '{"opencode":{"env":[],"routerKeyField":"opencode_router_key"},"unsupported":{"env":["UNSUPPORTED_SECRET"]}}' \
    >"$home/.agent-profiles.json"
  bash_stub "$tools/id" <<'SH'
echo 1000
SH
  run env -i PATH="$tools:$PATH" HOME="$home" AGENT_SANDBOX=1 AGENT_TOOL=opencode \
    AGENT_RUN_ID=run-router-required AGENT_PROMPT='route this' bash -euo pipefail "$ENTRYPOINT"
  [ "$status" -eq 64 ]
  [[ $output == *"requires AGENT_ROUTER_BASE_URL"* ]]

  run env -i PATH="$tools:$PATH" HOME="$home" AGENT_SANDBOX=1 AGENT_TOOL=opencode \
    AGENT_PROFILE=unsupported AGENT_PROMPT='route this' bash -euo pipefail "$ENTRYPOINT"
  [ "$status" -eq 64 ]
  [[ $output == *"requires its matching task profile"* ]]
}

@test "OpenCode refuses to run with an existing config but missing router values" {
  : "${ENTRYPOINT:?set ENTRYPOINT to scripts/entrypoint.sh}"
  local home="$BATS_TEST_TMPDIR/no-router-home" tools="$BATS_TEST_TMPDIR/no-router-tools"
  mkdir -p "$home/.config/opencode" "$tools"
  printf '%s\n' '{"opencode":{"env":[],"routerKeyField":"opencode_router_key"}}' >"$home/.agent-profiles.json"
  printf '%s\n' '{"existing":"opencode"}' >"$home/.config/opencode/opencode.json"
  bash_stub "$tools/id" <<'SH'
echo 1000
SH
  bash_stub "$tools/opencode" <<'SH'
touch "$STUB_DIR/opencode-ran"
SH
  run env -i PATH="$tools:$PATH" HOME="$home" STUB_DIR="$STUB_DIR" AGENT_SANDBOX=1 AGENT_TOOL=opencode \
    AGENT_RUN_ID=run-no-router AGENT_PROMPT='run opencode' bash -euo pipefail "$ENTRYPOINT"
  [ "$status" -eq 64 ]
  [[ $output == *"requires AGENT_ROUTER_BASE_URL"* ]]
  [ "$(cat "$home/.config/opencode/opencode.json")" = '{"existing":"opencode"}' ]
  [ ! -e "$STUB_DIR/opencode-ran" ]
}

@test "OpenCode requires AGENT_RUN_ID before requesting router models" {
  : "${ENTRYPOINT:?set ENTRYPOINT to scripts/entrypoint.sh}"
  local home="$BATS_TEST_TMPDIR/opencode-no-run-id-home" tools="$BATS_TEST_TMPDIR/opencode-no-run-id-tools"
  prepare_opencode_entrypoint "$home" "$tools"
  run --separate-stderr env -i PATH="$tools:$PATH" HOME="$home" STUB_DIR="$STUB_DIR" \
    AGENT_SANDBOX=1 AGENT_TOOL=opencode AGENT_PROMPT='opencode prompt' \
    bash -euo pipefail "$ENTRYPOINT"
  [ "$status" -eq 64 ]
  [ "$stderr" = 'agent-entrypoint: OpenCode requires AGENT_RUN_ID.' ]
  ! grep -Fq '/models' "$STUB_DIR/argv.log"
  [ ! -e "$home/.config/opencode/opencode.json" ]
}

@test "OpenCode skips a GLM Go model and uses the first non-GLM model" {
  : "${ENTRYPOINT:?set ENTRYPOINT to scripts/entrypoint.sh}"
  local home="$BATS_TEST_TMPDIR/opencode-first-home" tools="$BATS_TEST_TMPDIR/opencode-first-tools"
  prepare_opencode_entrypoint "$home" "$tools"
  export STUB_ROUTER_MODELS='["small","go-glm-5-flash","go-mimo-flash","go-deepseek-flash"]'
  run_opencode_entrypoint "$home" "$tools"
  [ "$status" -eq 0 ]
  assert_opencode_model "$home" go-mimo-flash
}

# reused_clone <home> <branch>: a workspace clone with a base commit on main
# and one more commit on <branch>; prints that commit.
reused_clone() {
  local repo="$1/work/repo"
  git init -q -b main "$repo"
  git -C "$repo" -c user.name=t -c user.email=t@example.invalid commit -q --allow-empty -m "test: base"
  git -C "$repo" switch -q -c "$2"
  git -C "$repo" -c user.name=t -c user.email=t@example.invalid commit -q --allow-empty -m "test: run work"
  git -C "$repo" rev-parse HEAD
}
run_reused_clone_entrypoint() {
  run --separate-stderr env -i PATH="$2:$PATH" HOME="$1" STUB_DIR="$STUB_DIR" \
    STUB_ROUTER_MODELS='["go-mimo-flash"]' STUB_ROUTER_HTTP_STATUS=200 STUB_ROUTER_RESPONSE= \
    STUB_ROUTER_CURL_FAIL= AGENT_SANDBOX=1 AGENT_TOOL=opencode AGENT_RUN_ID=run-opencode-test \
    AGENT_REPO=owner/repo AGENT_PROMPT='opencode prompt' bash -euo pipefail "$ENTRYPOINT"
}

@test "a fallback tool starts its own run branch at the reused clone's HEAD" {
  : "${ENTRYPOINT:?set ENTRYPOINT to scripts/entrypoint.sh}"
  local home="$BATS_TEST_TMPDIR/fallback-home" tools="$BATS_TEST_TMPDIR/fallback-tools" head
  prepare_opencode_entrypoint "$home" "$tools"
  head=$(reused_clone "$home" agent/zcode/run-opencode-test)
  run_reused_clone_entrypoint "$home" "$tools"
  [ "$status" -eq 0 ]
  [ "$(git -C "$home/work/repo" branch --show-current)" = agent/opencode/run-opencode-test ]
  [ "$(git -C "$home/work/repo" rev-parse HEAD)" = "$head" ]
}

@test "a continued run checks out its existing run branch" {
  : "${ENTRYPOINT:?set ENTRYPOINT to scripts/entrypoint.sh}"
  local home="$BATS_TEST_TMPDIR/continue-home" tools="$BATS_TEST_TMPDIR/continue-tools" head
  prepare_opencode_entrypoint "$home" "$tools"
  head=$(reused_clone "$home" agent/opencode/run-opencode-test)
  git -C "$home/work/repo" switch -q main
  run_reused_clone_entrypoint "$home" "$tools"
  [ "$status" -eq 0 ]
  [ "$(git -C "$home/work/repo" branch --show-current)" = agent/opencode/run-opencode-test ]
  [ "$(git -C "$home/work/repo" rev-parse HEAD)" = "$head" ]
}

@test "OpenCode excludes uppercase GLM from router-listed Go models" {
  : "${ENTRYPOINT:?set ENTRYPOINT to scripts/entrypoint.sh}"
  local home="$BATS_TEST_TMPDIR/opencode-uppercase-glm-home" tools="$BATS_TEST_TMPDIR/opencode-uppercase-glm-tools"
  prepare_opencode_entrypoint "$home" "$tools"
  export STUB_ROUTER_MODELS='["small","go-GLM-4.6"]'
  run_opencode_entrypoint "$home" "$tools"
  assert_opencode_failed_closed "$home" 'no non-GLM OpenCode Go model'
}

@test "OpenCode fails closed when the router lists only GLM Go models" {
  : "${ENTRYPOINT:?set ENTRYPOINT to scripts/entrypoint.sh}"
  local home="$BATS_TEST_TMPDIR/opencode-only-glm-home" tools="$BATS_TEST_TMPDIR/opencode-only-glm-tools"
  prepare_opencode_entrypoint "$home" "$tools"
  export STUB_ROUTER_MODELS='["go-glm-5-flash"]'
  run_opencode_entrypoint "$home" "$tools"
  assert_opencode_failed_closed "$home" 'no non-GLM OpenCode Go model'
}

@test "OpenCode preserves router response order instead of sorting model ids" {
  : "${ENTRYPOINT:?set ENTRYPOINT to scripts/entrypoint.sh}"
  local home="$BATS_TEST_TMPDIR/opencode-order-home" tools="$BATS_TEST_TMPDIR/opencode-order-tools"
  prepare_opencode_entrypoint "$home" "$tools"
  export STUB_ROUTER_MODELS='["small","go-deepseek-flash","go-mimo-flash"]'
  run_opencode_entrypoint "$home" "$tools"
  [ "$status" -eq 0 ]
  assert_opencode_model "$home" go-deepseek-flash
}

@test "OpenCode fails closed when the router model list is empty" {
  : "${ENTRYPOINT:?set ENTRYPOINT to scripts/entrypoint.sh}"
  local home="$BATS_TEST_TMPDIR/opencode-empty-home" tools="$BATS_TEST_TMPDIR/opencode-empty-tools"
  prepare_opencode_entrypoint "$home" "$tools"
  export STUB_ROUTER_MODELS='[]'
  run_opencode_entrypoint "$home" "$tools"
  assert_opencode_failed_closed "$home" 'router models list is empty'
}

@test "OpenCode fails closed on a non-200 router response" {
  : "${ENTRYPOINT:?set ENTRYPOINT to scripts/entrypoint.sh}"
  local home="$BATS_TEST_TMPDIR/opencode-http-home" tools="$BATS_TEST_TMPDIR/opencode-http-tools"
  prepare_opencode_entrypoint "$home" "$tools"
  export STUB_ROUTER_HTTP_STATUS=403
  run_opencode_entrypoint "$home" "$tools"
  assert_opencode_failed_closed "$home" 'router models request returned HTTP 403'
}

@test "OpenCode fails closed when no router id matches the sandbox Go pattern" {
  : "${ENTRYPOINT:?set ENTRYPOINT to scripts/entrypoint.sh}"
  local home="$BATS_TEST_TMPDIR/opencode-no-go-home" tools="$BATS_TEST_TMPDIR/opencode-no-go-tools"
  prepare_opencode_entrypoint "$home" "$tools"
  export STUB_ROUTER_MODELS='["small","glm-4.5-flash"]'
  run_opencode_entrypoint "$home" "$tools"
  assert_opencode_failed_closed "$home" 'router models list has no non-GLM OpenCode Go model'
}

@test "OpenCode fails closed on invalid or missing router model data" {
  : "${ENTRYPOINT:?set ENTRYPOINT to scripts/entrypoint.sh}"
  local home="$BATS_TEST_TMPDIR/opencode-invalid-home" tools="$BATS_TEST_TMPDIR/opencode-invalid-tools"
  prepare_opencode_entrypoint "$home" "$tools"
  export STUB_ROUTER_RESPONSE=not-json
  run_opencode_entrypoint "$home" "$tools"
  assert_opencode_failed_closed "$home" 'router models response is invalid'

  rm -rf "$home/.config/opencode" "$STUB_DIR/opencode-argv"
  printf '%s\n' 'AGENT_ROUTER_BASE_URL=https://router.test/v1' \
    'AGENT_ROUTER_KEY=opencode-router-test-key' >"$home/.agent-env"
  export STUB_ROUTER_RESPONSE='{"models":[]}'
  run_opencode_entrypoint "$home" "$tools"
  assert_opencode_failed_closed "$home" 'router models response is invalid'
}

@test "OpenCode fails closed when curl cannot fetch router models" {
  : "${ENTRYPOINT:?set ENTRYPOINT to scripts/entrypoint.sh}"
  local home="$BATS_TEST_TMPDIR/opencode-curl-home" tools="$BATS_TEST_TMPDIR/opencode-curl-tools"
  prepare_opencode_entrypoint "$home" "$tools"
  export STUB_ROUTER_CURL_FAIL=1
  run_opencode_entrypoint "$home" "$tools"
  assert_opencode_failed_closed "$home" 'router models request failed'
}

@test "qwen-code is batch only: a terminal job is refused before any side effect" {
  run --separate-stderr dispatch start --tty qwen-code dryvist/nix-ai
  [ "$status" -eq 64 ]
  [[ $stderr == *"qwen-code has no terminal session"* ]]
  [ ! -s "$STUB_DIR/argv.log" ]
  [ ! -e "$AGENT_DISPATCH_STATE_DIR" ]
}

@test "Qwen Code batch defaults to the Qwen Cloud fast alias in YOLO mode" {
  : "${ENTRYPOINT:?set ENTRYPOINT to scripts/entrypoint.sh}"
  local home="$BATS_TEST_TMPDIR/qwen-code-home" tools="$BATS_TEST_TMPDIR/qwen-code-tools"
  mkdir -p "$home" "$tools"
  printf '%s\n' '{"qwen-code-qwencloud":{"env":[],"routerKeyField":"QWEN_CODE_ROUTER_KEY"}}' >"$home/.agent-profiles.json"
  printf '%s\n' 'AGENT_ROUTER_BASE_URL=MODEL_ENDPOINT' 'AGENT_ROUTER_KEY=router-key-value' >"$home/.agent-env"
  bash_stub "$tools/id" <<'SH'
echo 1000
SH
  bash_stub "$tools/qwen" <<'SH'
printf '%s\n' "$@" >"$STUB_DIR/qwen-code-argv"
test "$OPENAI_API_KEY" = router-key-value
SH
  run env -i PATH="$tools:$PATH" HOME="$home" STUB_DIR="$STUB_DIR" AGENT_SANDBOX=1 \
    AGENT_TOOL=qwen-code AGENT_PROMPT='fix the test' bash -euo pipefail "$ENTRYPOINT"
  [ "$status" -eq 0 ]
  [ "$(cat "$STUB_DIR/qwen-code-argv")" = $'--auth-type\nopenai\n--model\nqwencloud-fast\n--openai-base-url\nMODEL_ENDPOINT\n--prompt\nfix the test\n--yolo\n--output-format\nstream-json' ]
  [[ ! $(cat "$STUB_DIR/qwen-code-argv") =~ router-key-value ]]
  [ ! -e "$home/.agent-env" ]
}

@test "Qwen Code batch uses the routed OpenAI-compatible endpoint in YOLO mode" {
  : "${ENTRYPOINT:?set ENTRYPOINT to scripts/entrypoint.sh}"
  local home="$BATS_TEST_TMPDIR/qwen-home" tools="$BATS_TEST_TMPDIR/qwen-tools"
  mkdir -p "$home" "$tools"
  printf '%s\n' '{"qwen":{"env":["AGENT_ROUTER_BASE_URL","AGENT_ROUTER_KEY","AGENT_MODEL"]}}' \
    >"$home/.agent-profiles.json"
  printf '%s\n' 'AGENT_ROUTER_BASE_URL=MODEL_ENDPOINT' \
    'AGENT_ROUTER_KEY=router-key-value' 'AGENT_MODEL=MODEL_ID' >"$home/.agent-env"
  bash_stub "$tools/id" <<'SH'
echo 1000
SH
  bash_stub "$tools/qwen" <<'SH'
printf '%s\n' "$@" >"$STUB_DIR/qwen-argv"
test "$OPENAI_API_KEY" = router-key-value
test -z "${AGENT_ROUTER_KEY:-}"
test "$AGENT_ROUTER_BASE_URL" = MODEL_ENDPOINT
test "$AGENT_MODEL" = MODEL_ID
SH
  run env -i PATH="$tools:$PATH" HOME="$home" STUB_DIR="$STUB_DIR" AGENT_SANDBOX=1 \
    AGENT_TOOL=qwen AGENT_PROMPT='fix the test' bash -euo pipefail "$ENTRYPOINT"
  [ "$status" -eq 0 ]
  [ "$(cat "$STUB_DIR/qwen-argv")" = $'--auth-type\nopenai\n--model\nMODEL_ID\n--openai-base-url\nMODEL_ENDPOINT\n--prompt\nfix the test\n--yolo\n--output-format\nstream-json' ]
  [[ ! $(cat "$STUB_DIR/qwen-argv") =~ router-key-value ]]
  [ ! -e "$home/.agent-env" ]
}

@test "cursor-agent terminal sessions run without a Cursor key" {
  : "${ENTRYPOINT:?set ENTRYPOINT to scripts/entrypoint.sh}"
  local home="$BATS_TEST_TMPDIR/cursor-key-home" tools="$BATS_TEST_TMPDIR/cursor-key-tools"
  mkdir -p "$home" "$tools"
  printf '%s\n' '{"cursor-agent":{"batchCapable":true,"env":["CURSOR_API_KEY"],"ttyLogin":true}}' \
    >"$home/.agent-profiles.json"
  bash_stub "$tools/id" <<'SH'
echo 1000
SH
  bash_stub "$tools/cursor-agent" <<'SH'
echo "${CURSOR_API_KEY:-unset}" >"$STUB_DIR/cursor-key"
SH
  run env -i PATH="$tools:$PATH" HOME="$home" STUB_DIR="$STUB_DIR" AGENT_SANDBOX=1 \
    AGENT_TOOL=cursor-agent AGENT_TTY=1 bash -euo pipefail "$ENTRYPOINT"
  [ "$status" -eq 0 ]
  [ "$(cat "$STUB_DIR/cursor-key")" = unset ]
}

@test "a terminal session runs OpenCode with no prompt or router key" {
  : "${ENTRYPOINT:?set ENTRYPOINT to scripts/entrypoint.sh}"
  local home="$BATS_TEST_TMPDIR/tty-home" tools="$BATS_TEST_TMPDIR/tty-tools"
  mkdir -p "$home" "$tools"
  printf '%s\n' '{"opencode":{"env":[],"routerKeyField":"opencode_router_key","trackerAccess":false,"ttyLogin":true}}' \
    >"$home/.agent-profiles.json"
  bash_stub "$tools/id" <<'SH'
echo 1000
SH
  bash_stub "$tools/opencode" <<'SH'
printf '%s\n' "$#" >"$STUB_DIR/opencode-argc"
test -z "${AGENT_ROUTER_KEY:-}"
test -z "${AGENT_ROUTER_BASE_URL:-}"
SH
  run env -i PATH="$tools:$PATH" HOME="$home" STUB_DIR="$STUB_DIR" AGENT_SANDBOX=1 \
    AGENT_TOOL=opencode AGENT_TTY=1 AGENT_RUN_ID=j-1 bash -euo pipefail "$ENTRYPOINT"
  [ "$status" -eq 0 ]
  [ "$(cat "$STUB_DIR/opencode-argc")" = 0 ]

  # Without the terminal flag OpenCode still needs its router credentials.
  run env -i PATH="$tools:$PATH" HOME="$home" STUB_DIR="$STUB_DIR" AGENT_SANDBOX=1 \
    AGENT_TOOL=opencode AGENT_RUN_ID=run-router-required AGENT_PROMPT=x \
    bash -euo pipefail "$ENTRYPOINT"
  [ "$status" -eq 64 ]
  [[ $output == *"AGENT_PROFILE 'opencode' requires AGENT_ROUTER_BASE_URL"* ]]
}

# publish_fixture <name> <gitleaks exit>: an origin holding old-file, and gh
# and gitleaks stubs; sets $home $tools $origin. Each test writes its qwen
# stub.
publish_fixture() {
  home="$BATS_TEST_TMPDIR/$1-home" tools="$BATS_TEST_TMPDIR/$1-tools" origin="$BATS_TEST_TMPDIR/$1-origin.git"
  local seed="$BATS_TEST_TMPDIR/$1-seed"
  mkdir -p "$home" "$tools"
  git init -q --bare "$origin"
  git clone -q "$origin" "$seed" 2>/dev/null
  echo old >"$seed/old-file"
  git -C "$seed" add old-file
  git -C "$seed" -c user.name=t -c user.email=t@t commit -q -m base
  git -C "$seed" push -q origin HEAD
  printf '%s\n' "$origin" >"$STUB_DIR/origin-path"
  printf '%s\n' '{"qwen-code-qwencloud":{"env":[],"trackerAccess":false}}' >"$home/.agent-profiles.json"
  bash_stub "$tools/id" <<'SH'
echo 1000
SH
  bash_stub "$tools/gh" <<'SH'
printf '%s\n' "$*" >>"$STUB_DIR/gh.log"
case "$1 $2" in
  "repo clone") exec git clone -q "$(cat "$STUB_DIR/origin-path")" "$4" ;;
  "pr create")
    printf '%s\n' "$*" >"$STUB_DIR/pr-create.argv"
    [ -z "${STUB_PR_CREATE_FAIL:-}" ] || exit 1
    echo https://github.com/dryvist/nix-ai/pull/7
    ;;
  "pr list")
    printf '%s\n' "$*" >"$STUB_DIR/pr-list.argv"
    printf '%s\n' "${STUB_PR_LIST_JSON:-[]}"
    ;;
  "pr view")
    [ -z "${STUB_PR_VIEW_FAIL:-}" ] || exit 1
    if [ "${STUB_PR_DRAFT:-}" = 1 ]; then draft=true; else draft=false; fi
    if [ -n "${STUB_PR_AUTO_MERGE:-}" ]; then auto_merge='{"mergeMethod":"SQUASH"}'; else auto_merge=null; fi
    if [ -n "${STUB_PR_VIEW_EMPTY_URL:-}" ]; then
      printf '{"url":"","isDraft":%s,"autoMergeRequest":%s}\n' "$draft" "$auto_merge"
    else
      printf '{"url":"https://github.com/dryvist/nix-ai/pull/7","isDraft":%s,"autoMergeRequest":%s}\n' "$draft" "$auto_merge"
    fi
    ;;
  "pr ready")
    [ -z "${STUB_PR_READY_FAIL:-}" ] || exit 1
    ;;
  "pr merge")
    [ -z "${STUB_PR_MERGE_FAIL:-}" ] || exit 1
    ;;
  *)
    [ "$1" = api ] || exit 1 ;;
esac
# Git Data stubs print what the entrypoint reads through gh --jq .sha.
if [ "$1" = api ]; then
  if [ "$2" = "-X" ]; then
    input=""
    args=("$@")
    for i in "${!args[@]}"; do
      if [ "${args[$i]}" = --input ]; then input=${args[$((i + 1))]}; fi
    done
    printf '%s\n' "$*" >>"$STUB_DIR/gh-api.log"
    case "$4" in
      *"/git/blobs")
        jq -c . "$input" >>"$STUB_DIR/blobs.jsonl"
        printf 'blob%03d\n' "$(wc -l <"$STUB_DIR/blobs.jsonl")"
        ;;
      *"/git/trees") cp "$input" "$STUB_DIR/tree.json"; printf 'tree-new\n' ;;
      *"/git/commits") cp "$input" "$STUB_DIR/commit.json"; printf 'commit-new\n' ;;
      *"/git/refs/"*) cp "$input" "$STUB_DIR/ref-update.json"; printf '{}\n' ;;
      *) exit 1 ;;
    esac
    exit 0
  fi
  case "$2" in
    repos/*) printf '%s\n' "$*" >>"$STUB_DIR/gh-api.log" ;;
    *) exit 1 ;;
  esac
fi
SH
  bash_stub "$tools/gitleaks" <<SH
printf '%s\n' "\$@" >"\$STUB_DIR/gitleaks-argv"
exit $2
SH
}

# fix_entry_fixture <name> <gitleaks exit> [remote branch]: local bare GitHub stand-in.
fix_entry_fixture() {
  local branch=${3:-ci/fix} seed="$BATS_TEST_TMPDIR/$1-seed"
  publish_fixture "$1" "$2"
  printf '%s\n' '{"qwen-code-qwencloud":{"env":[],"trackerAccess":false},"shell":{"env":[]}}' \
    >"$home/.agent-profiles.json"
  bash_stub "$tools/git" <<'SH'
args=()
for arg in "$@"; do
  if [ "$arg" = https://github.com/dryvist/nix-ai ]; then arg=$(cat "$STUB_DIR/origin-path"); fi
  args+=("$arg")
done
exec "$REAL_GIT" "${args[@]}"
SH
  if [ -n "${3:-}" ]; then
    git -C "$seed" checkout -qb "$branch"
    git -C "$seed" push -q origin "$branch"
  fi
  ENTRY_EXPECTED_SHA=$(git -C "$seed" rev-parse HEAD)
  ENTRY_BRANCH="$branch"
}

run_fix_entrypoint() {
  run env -i PATH="$tools:$PATH" HOME="$home" STUB_DIR="$STUB_DIR" REAL_GIT="$REAL_GIT" \
    AGENT_SANDBOX=1 AGENT_MODE=fix AGENT_TOOL="${ENTRY_TOOL:-qwen-code-qwencloud}" AGENT_REPO=dryvist/nix-ai \
    AGENT_ROUTER_KEY=router-test-value AGENT_ROUTER_BASE_URL=http://router.example.test/v1 \
    AGENT_MODEL=qwencloud-fast \
    AGENT_BRANCH="$ENTRY_BRANCH" AGENT_EXPECTED_SHA="$ENTRY_EXPECTED_SHA" \
    AGENT_PROMPT="${ENTRY_PROMPT:-repair the failure}" bash -euo pipefail "$ENTRYPOINT"
}

# run_publish <run id> [NAME=value...]: a routed Qwen Cloud batch run.
run_publish() {
  local id=$1
  shift
  run env -i PATH="$tools:$PATH" HOME="$home" STUB_DIR="$STUB_DIR" \
    STUB_PR_CREATE_FAIL="${STUB_PR_CREATE_FAIL:-}" STUB_PR_DRAFT="${STUB_PR_DRAFT:-}" \
    STUB_PR_VIEW_FAIL="${STUB_PR_VIEW_FAIL:-}" STUB_PR_AUTO_MERGE="${STUB_PR_AUTO_MERGE:-}" \
    STUB_PR_READY_FAIL="${STUB_PR_READY_FAIL:-}" STUB_PR_MERGE_FAIL="${STUB_PR_MERGE_FAIL:-}" \
    STUB_PR_LIST_JSON="${STUB_PR_LIST_JSON:-}" \
    AGENT_SANDBOX=1 AGENT_ROUTER_KEY=router-test-value \
    AGENT_ROUTER_BASE_URL=http://router.example.test/v1 AGENT_MODEL=qwencloud-fast \
    AGENT_TOOL=qwen-code-qwencloud AGENT_REPO=dryvist/nix-ai AGENT_RUN_ID="$id" \
    AGENT_PROMPT='publish test prompt' "$@" \
    bash -euo pipefail "$ENTRYPOINT"
}

@test "fix entrypoint emits the staged full diff, tool commit summary and review patch" {
  : "${ENTRYPOINT:?set ENTRYPOINT to scripts/entrypoint.sh}"
  local home tools origin expected
  fix_entry_fixture fix-output 0 ci/fix
  expected=$ENTRY_EXPECTED_SHA
  mkdir -p "$home/work/.agent-fix"
  : >"$home/work/.agent-fix/preseed"
  bash_stub "$tools/qwen" <<'SH'
test ! -e "$HOME/work/.agent-fix/preseed"
echo updated >old-file
echo untracked >untracked
git add -A
git commit -q -m 'tool subject'
echo dirty >tool-dirty
SH
  run_fix_entrypoint
  [ "$status" -eq 0 ]
  jq -e '
    .deletions == [] and
    ([.additions[] | {path, contents}] | sort_by(.path)) == [
      {path: "old-file", contents: "dXBkYXRlZAo="},
      {path: "tool-dirty", contents: "ZGlydHkK"},
      {path: "untracked", contents: "dW50cmFja2VkCg=="}
    ]' "$home/work/.agent-fix/changes.json"
  [ "$(cat "$home/work/.agent-fix/summary.txt")" = 'tool subject' ]
  grep -q 'updated' "$home/work/.agent-fix/patch.diff"
  grep -qx -- "--log-opts=$expected..HEAD" "$STUB_DIR/gitleaks-argv"
  [ ! -e "$home/work/.agent-fix/preseed" ]
  [ ! -e "$STUB_DIR/graphql.json" ]
}

@test "workflow-only fix returns its complete diff with the patch-ready exit after gitleaks" {
  : "${ENTRYPOINT:?set ENTRYPOINT to scripts/entrypoint.sh}"
  local home tools expected
  fix_entry_fixture workflow-patch 0 ci/fix
  expected=$ENTRY_EXPECTED_SHA
  bash_stub "$tools/qwen" <<'SH'
mkdir -p .github/workflows
printf 'name: check\non: push\n' >.github/workflows/x.yml
SH
  run_fix_entrypoint
  [ "$status" -eq 67 ]
  [ -s "$home/work/.agent-fix/changes.json" ]
  grep -Fq 'diff --git a/.github/workflows/x.yml b/.github/workflows/x.yml' "$home/work/.agent-fix/patch.diff"
  grep -Fq '+name: check' "$home/work/.agent-fix/patch.diff"
  grep -Fq '+on: push' "$home/work/.agent-fix/patch.diff"
  grep -qx -- "--log-opts=$expected..HEAD" "$STUB_DIR/gitleaks-argv"
  [ ! -e "$STUB_DIR/graphql.json" ]
}

@test "a failed workflow fix preserves the tool failure instead of returning patch-ready" {
  : "${ENTRYPOINT:?set ENTRYPOINT to scripts/entrypoint.sh}"
  local home tools
  fix_entry_fixture failed-workflow-patch 0 ci/fix
  bash_stub "$tools/qwen" <<'SH'
mkdir -p .github/workflows
printf 'name: check\non: push\n' >.github/workflows/x.yml
exit 37
SH
  run_fix_entrypoint
  [ "$status" -eq 37 ]
  grep -Fq 'diff --git a/.github/workflows/x.yml b/.github/workflows/x.yml' "$home/work/.agent-fix/patch.diff"
  [ ! -e "$STUB_DIR/graphql.json" ]
}

@test "mixed workflow and ordinary changes are both present in the patch-ready diff" {
  : "${ENTRYPOINT:?set ENTRYPOINT to scripts/entrypoint.sh}"
  local home tools
  fix_entry_fixture workflow-mixed 0 ci/fix
  bash_stub "$tools/qwen" <<'SH'
mkdir -p .github/workflows
printf 'name: check\non: push\n' >.github/workflows/x.yml
printf 'ordinary change\n' >src-change.txt
SH
  run_fix_entrypoint
  [ "$status" -eq 67 ]
  grep -Fq 'diff --git a/.github/workflows/x.yml b/.github/workflows/x.yml' "$home/work/.agent-fix/patch.diff"
  grep -Fq 'diff --git a/src-change.txt b/src-change.txt' "$home/work/.agent-fix/patch.diff"
  grep -Fq '+ordinary change' "$home/work/.agent-fix/patch.diff"
}

@test "the shell tool runs the task text as a command in fix mode only" {
  : "${ENTRYPOINT:?set ENTRYPOINT to scripts/entrypoint.sh}"
  local home tools origin
  fix_entry_fixture shell-fix 0 ci/fix
  ENTRY_TOOL=shell ENTRY_PROMPT='echo formatted >old-file' run_fix_entrypoint
  [ "$status" -eq 0 ]
  jq -e '.additions == [{path: "old-file", contents: "Zm9ybWF0dGVkCg=="}] and .deletions == []' \
    "$home/work/.agent-fix/changes.json"
  run env -i PATH="$tools:$PATH" HOME="$home" AGENT_SANDBOX=1 AGENT_TOOL=shell \
    AGENT_PROMPT='true' bash -euo pipefail "$ENTRYPOINT"
  [ "$status" -eq 64 ]
  [[ $output == *"the shell tool runs only in fix mode"* ]]
}

@test "an empty fix removes preseeded outputs and exits successfully after a failed tool" {
  : "${ENTRYPOINT:?set ENTRYPOINT to scripts/entrypoint.sh}"
  fix_entry_fixture empty 0 ci/fix
  mkdir -p "$home/work/.agent-fix"
  : >"$home/work/.agent-fix/preseed"
  bash_stub "$tools/qwen" <<'SH'
exit 23
SH
  run_fix_entrypoint
  [ "$status" -eq 0 ]
  [ ! -e "$home/work/.agent-fix" ]
  [ ! -e "$STUB_DIR/gitleaks-argv" ]
}

@test "fix entrypoint refuses an executable change because the fix publish cannot keep its mode" {
  : "${ENTRYPOINT:?set ENTRYPOINT to scripts/entrypoint.sh}"
  local home tools origin seed
  fix_entry_fixture fix-exec 0 ci/fix
  seed="$BATS_TEST_TMPDIR/fix-exec-seed"
  printf '#!/bin/sh\necho one\n' >"$seed/fix.sh"
  chmod +x "$seed/fix.sh"
  git -C "$seed" add fix.sh
  git -C "$seed" -c user.name=t -c user.email=t@t commit -q -m "add fix script"
  git -C "$seed" push -q origin HEAD
  ENTRY_EXPECTED_SHA=$(git -C "$seed" rev-parse HEAD)
  bash_stub "$tools/qwen" <<'SH'
printf 'echo two\n' >fix.sh
git add fix.sh
SH
  run_fix_entrypoint
  [ "$status" -eq 1 ]
  [[ $output == *"fix.sh is executable; the fix publish cannot keep the executable bit"* ]]
  [ ! -e "$home/work/.agent-fix/changes.json" ]
}

@test "fix entrypoint reports head moved when the remote branch no longer matches" {
  : "${ENTRYPOINT:?set ENTRYPOINT to scripts/entrypoint.sh}"
  fix_entry_fixture moved 0 ci/fix
  ENTRY_EXPECTED_SHA=ffffffffffffffffffffffffffffffffffffffff
  bash_stub "$tools/qwen" <<'SH'
touch "$STUB_DIR/tool-ran"
SH
  run_fix_entrypoint
  [ "$status" -eq 66 ]
  [[ $output == *"head moved"* ]]
  [ ! -e "$STUB_DIR/tool-ran" ]
  [ ! -e "$home/work/.agent-fix" ]
}

@test "fix entrypoint falls back to the expected commit and emits no outputs when gitleaks finds a secret" {
  : "${ENTRYPOINT:?set ENTRYPOINT to scripts/entrypoint.sh}"
  fix_entry_fixture blocked 1
  bash_stub "$tools/qwen" <<'SH'
echo candidate >secret.txt
git add secret.txt
git commit -q -m 'tool subject'
SH
  run_fix_entrypoint
  [ "$status" -eq 65 ]
  [[ $output == *"gitleaks flagged the fix change"* ]]
  grep -qx -- "--log-opts=$ENTRY_EXPECTED_SHA..HEAD" "$STUB_DIR/gitleaks-argv"
  [ ! -e "$home/work/.agent-fix" ]
}

@test "the run's commits publish as one API-created commit and a ready PR with no label, never a push" {
  : "${ENTRYPOINT:?set ENTRYPOINT to scripts/entrypoint.sh}"
  local home tools origin head
  publish_fixture signed 0
  bash_stub "$tools/qwen" <<'SH'
echo change >tool-file
git rm -q old-file
git add tool-file
git commit -q -m "tool commit"
SH
  run_publish j-1 AGENT_PROMPT='private brief text'
  [ "$status" -eq 0 ]
  grep -Fq 'pr create --head agent/qwen-code-qwencloud/j-1' "$STUB_DIR/pr-create.argv"
  grep -Fq -- '--title tool commit --body tool commit' "$STUB_DIR/pr-create.argv"
  run ! grep -Fq 'private brief text' "$STUB_DIR/pr-create.argv"
  run ! grep -Fq 'private brief text' "$STUB_DIR/commit.json"
  run ! grep -Eq 'pr (ready|merge)' "$STUB_DIR/gh.log"
  head=$(git -C "$origin" rev-parse HEAD)
  grep -qx -- '--log-opts=[0-9a-f]\{40\}..HEAD' "$STUB_DIR/gitleaks-argv"
  jq -se '. == [{content: "Y2hhbmdlCg==", encoding: "base64"}]' "$STUB_DIR/blobs.jsonl"
  jq -e --arg t "$(git -C "$origin" rev-parse "$head^{tree}")" '
    .base_tree == $t and .tree == [
      {path: "old-file", mode: "100644", type: "blob", sha: null},
      {path: "tool-file", mode: "100644", type: "blob", sha: "blob001"}]' "$STUB_DIR/tree.json"
  jq -e --arg h "$head" '
    .message == "feat(agent): qwen-code-qwencloud run j-1\n\n- tool commit" and .tree == "tree-new" and
    .parents == [$h]' "$STUB_DIR/commit.json"
  grep -qx "api repos/dryvist/nix-ai/git/refs -f ref=refs/heads/agent/qwen-code-qwencloud/j-1 -f sha=commit-new" "$STUB_DIR/gh-api.log"
  [ ! -e "$STUB_DIR/ref-update.json" ]
  run ! git -C "$origin" rev-parse --verify -q refs/heads/agent/qwen-code-qwencloud/j-1
  [ "$(cat "$home/work/.agent-pr-url")" = https://github.com/dryvist/nix-ai/pull/7 ]
}

@test "publish posts only the agent's paths and leaves a newer remote head's files untouched" {
  : "${ENTRYPOINT:?set ENTRYPOINT to scripts/entrypoint.sh}"
  local home tools origin seed head
  publish_fixture newer-head 0
  seed="$BATS_TEST_TMPDIR/newer-head-seed"
  git -C "$seed" checkout -qb agent/qwen-code-qwencloud/j-newer-head
  echo release >"$seed/release-file"
  git -C "$seed" add release-file
  git -C "$seed" -c user.name=t -c user.email=t@t commit -q -m "release commit"
  git -C "$seed" push -q origin HEAD:refs/heads/agent/qwen-code-qwencloud/j-newer-head
  bash_stub "$tools/qwen" <<'SH'
echo change >tool-file
git add tool-file
git commit -q -m "tool commit"
SH
  run_publish j-newer-head
  [ "$status" -eq 0 ]
  head=$(git -C "$origin" rev-parse refs/heads/agent/qwen-code-qwencloud/j-newer-head)
  jq -se '. == [{content: "Y2hhbmdlCg==", encoding: "base64"}]' "$STUB_DIR/blobs.jsonl"
  jq -e --arg t "$(git -C "$origin" rev-parse "$head^{tree}")" '
    .base_tree == $t and .tree == [
      {path: "tool-file", mode: "100644", type: "blob", sha: "blob001"}]' "$STUB_DIR/tree.json"
  run ! grep -Fq release-file "$STUB_DIR/tree.json"
  jq -e --arg h "$head" '
    .message == "feat(agent): qwen-code-qwencloud run j-newer-head\n\n- tool commit" and .tree == "tree-new" and
    .parents == [$h]' "$STUB_DIR/commit.json"
  grep -Fq 'api -X PATCH repos/dryvist/nix-ai/git/refs/heads/agent/qwen-code-qwencloud/j-newer-head' "$STUB_DIR/gh-api.log"
  [ "$(cat "$home/work/.agent-pr-url")" = https://github.com/dryvist/nix-ai/pull/7 ]
}

@test "publish posts a deletion with its old mode, type blob and a null sha" {
  : "${ENTRYPOINT:?set ENTRYPOINT to scripts/entrypoint.sh}"
  local home tools origin head
  publish_fixture delete-only 0
  bash_stub "$tools/qwen" <<'SH'
git rm -q old-file
git commit -q -m "tool commit"
SH
  run_publish j-delete
  [ "$status" -eq 0 ]
  head=$(git -C "$origin" rev-parse HEAD)
  [ ! -e "$STUB_DIR/blobs.jsonl" ]
  jq -e --arg t "$(git -C "$origin" rev-parse "$head^{tree}")" '
    .base_tree == $t and .tree == [
      {path: "old-file", mode: "100644", type: "blob", sha: null}]' "$STUB_DIR/tree.json"
  jq -e --arg h "$head" '
    .message == "feat(agent): qwen-code-qwencloud run j-delete\n\n- tool commit" and .tree == "tree-new" and
    .parents == [$h]' "$STUB_DIR/commit.json"
  grep -qx "api repos/dryvist/nix-ai/git/refs -f ref=refs/heads/agent/qwen-code-qwencloud/j-delete -f sha=commit-new" \
    "$STUB_DIR/gh-api.log"
  [ "$(cat "$home/work/.agent-pr-url")" = https://github.com/dryvist/nix-ai/pull/7 ]
}

@test "publish posts no commit when the agent changed no paths since the clone base" {
  : "${ENTRYPOINT:?set ENTRYPOINT to scripts/entrypoint.sh}"
  local home tools origin
  publish_fixture empty-run 0
  bash_stub "$tools/qwen" <<'SH'
git commit -q --allow-empty -m "empty commit"
SH
  run_publish j-empty-run
  [ "$status" -eq 0 ]
  [ ! -e "$STUB_DIR/blobs.jsonl" ]
  [ ! -e "$STUB_DIR/tree.json" ]
  [ ! -e "$STUB_DIR/commit.json" ]
  [ ! -e "$STUB_DIR/gh-api.log" ]
  [ "$(cat "$home/work/.agent-pr-url")" = https://github.com/dryvist/nix-ai/pull/7 ]
}

@test "the run reports the tool's own open PR instead of creating a duplicate" {
  : "${ENTRYPOINT:?set ENTRYPOINT to scripts/entrypoint.sh}"
  local home tools origin
  publish_fixture own-pr 0
  STUB_PR_LIST_JSON='[{"url":"https://github.com/dryvist/nix-ai/pull/9"}]'
  bash_stub "$tools/qwen" <<'SH'
git checkout -qb test/role-include-targets
echo change >tool-file
git add tool-file
git commit -q -m "tool commit"
git push -q origin test/role-include-targets
SH
  run_publish j-own-pr
  [ "$status" -eq 0 ]
  grep -Fq 'pr list --head test/role-include-targets --state open --json url' "$STUB_DIR/pr-list.argv"
  [ ! -e "$STUB_DIR/pr-create.argv" ]
  [ ! -e "$STUB_DIR/gh-api.log" ]
  [ ! -e "$STUB_DIR/gitleaks-argv" ]
  run ! grep -Eq 'pr (view|ready|merge)' "$STUB_DIR/gh.log"
  [ "$(cat "$home/work/.agent-pr-url")" = https://github.com/dryvist/nix-ai/pull/9 ]
}

@test "a tool branch with no open PR still publishes the run branch" {
  : "${ENTRYPOINT:?set ENTRYPOINT to scripts/entrypoint.sh}"
  local home tools origin
  publish_fixture tool-branch 0
  bash_stub "$tools/qwen" <<'SH'
git checkout -qb test/tool-branch
echo change >tool-file
git add tool-file
git commit -q -m "tool commit"
git push -q origin test/tool-branch
SH
  run_publish j-tool-branch
  [ "$status" -eq 0 ]
  grep -Fq 'pr list --head test/tool-branch --state open --json url' "$STUB_DIR/pr-list.argv"
  grep -Fq 'pr create --head agent/qwen-code-qwencloud/j-tool-branch' "$STUB_DIR/pr-create.argv"
  [ "$(cat "$home/work/.agent-pr-url")" = https://github.com/dryvist/nix-ai/pull/7 ]
}

@test "the entrypoint fetches origin and creates an untracked run branch from origin/HEAD" {
  : "${ENTRYPOINT:?set ENTRYPOINT to scripts/entrypoint.sh}"
  local home tools origin fetch_line head_line branch_line branch=agent/qwen-code-qwencloud/j-fresh-base
  publish_fixture fresh-base 0
  bash_stub "$tools/git" <<SH
printf '%s\\n' "\$*" >>"\$STUB_DIR/git.log"
exec "$REAL_GIT" "\$@"
SH
  bash_stub "$tools/qwen" <<'SH'
echo change >tool-file
git add tool-file
git commit -q -m 'tool commit'
SH

  run_publish j-fresh-base
  [ "$status" -eq 0 ]
  fetch_line=$(grep -nFx 'fetch origin' "$STUB_DIR/git.log" | cut -d: -f1)
  head_line=$(grep -nFx 'remote set-head origin --auto' "$STUB_DIR/git.log" | cut -d: -f1)
  branch_line=$(grep -nFx "checkout --no-track -b $branch origin/HEAD" "$STUB_DIR/git.log" | cut -d: -f1)
  [ "$fetch_line" -lt "$head_line" ]
  [ "$head_line" -lt "$branch_line" ]
  [ "$(git -C "$home/work/repo" rev-parse "$branch~1")" = "$(git -C "$home/work/repo" rev-parse origin/HEAD)" ]
  [ -z "$(git -C "$home/work/repo" for-each-ref --format='%(upstream:short)' "refs/heads/$branch")" ]
}

@test "the entrypoint fetches pull request heads as origin/pr refs after the clone" {
  : "${ENTRYPOINT:?set ENTRYPOINT to scripts/entrypoint.sh}"
  local home tools origin seed fetch_line pr_line head_line
  publish_fixture pr-heads 0
  seed="$BATS_TEST_TMPDIR/pr-heads-seed"
  git -C "$seed" push -q origin HEAD:refs/pull/7/head
  bash_stub "$tools/git" <<SH
printf '%s\\n' "\$*" >>"\$STUB_DIR/git.log"
exec "$REAL_GIT" "\$@"
SH
  bash_stub "$tools/qwen" <<'SH'
exit 0
SH

  run_publish pr-heads-run
  [ "$status" -eq 0 ]
  fetch_line=$(grep -nFx 'fetch origin' "$STUB_DIR/git.log" | cut -d: -f1)
  pr_line=$(grep -nFx 'fetch origin +refs/pull/*/head:refs/remotes/origin/pr/*' "$STUB_DIR/git.log" | cut -d: -f1)
  head_line=$(grep -nFx 'remote set-head origin --auto' "$STUB_DIR/git.log" | cut -d: -f1)
  [ "$fetch_line" -lt "$pr_line" ]
  [ "$pr_line" -lt "$head_line" ]
  [ "$(git -C "$home/work/repo" rev-parse refs/remotes/origin/pr/7)" = "$(git -C "$seed" rev-parse HEAD)" ]
}

@test "a failed pull request heads fetch does not fail the job" {
  : "${ENTRYPOINT:?set ENTRYPOINT to scripts/entrypoint.sh}"
  local home tools origin
  publish_fixture pr-heads-fail 0
  bash_stub "$tools/git" <<SH
if [ "\${2:-}" = origin ] && [ "\${3:-}" = '+refs/pull/*/head:refs/remotes/origin/pr/*' ]; then
  echo 'pull-heads fetch refused' >&2
  exit 1
fi
exec "$REAL_GIT" "\$@"
SH
  bash_stub "$tools/qwen" <<'SH'
echo change >tool-file
git add tool-file
git commit -q -m 'tool commit'
SH

  run_publish pr-heads-fail-run
  [ "$status" -eq 0 ]
  [[ $output == *"failed to fetch pull request heads"* ]]
  [[ $output == *"pull-heads fetch refused"* ]]
  [ "$(cat "$home/work/.agent-pr-url")" = https://github.com/dryvist/nix-ai/pull/7 ]
}

@test "the entrypoint reports success when PR creation fails and the branch PR is ready" {
  : "${ENTRYPOINT:?set ENTRYPOINT to scripts/entrypoint.sh}"
  local home tools origin
  publish_fixture not-draft-create-fail 0
  export STUB_PR_CREATE_FAIL=1
  bash_stub "$tools/qwen" <<'SH'
echo change >tool-file
git add tool-file
git commit -q -m "tool commit"
SH
  run_publish j-1
  [ "$status" -eq 0 ]
  grep -Fq 'pr create --head agent/qwen-code-qwencloud/j-1' "$STUB_DIR/pr-create.argv"
  grep -Fq 'pr view agent/qwen-code-qwencloud/j-1 --json url,isDraft,autoMergeRequest' "$STUB_DIR/gh.log"
  [ "$(cat "$home/work/.agent-pr-url")" = https://github.com/dryvist/nix-ai/pull/7 ]
  run ! grep -Eq 'pr (ready|merge)' "$STUB_DIR/gh.log"
}

@test "the entrypoint propagates a PR creation and lookup failure" {
  : "${ENTRYPOINT:?set ENTRYPOINT to scripts/entrypoint.sh}"
  local home tools origin
  publish_fixture lookup-fail 0
  export STUB_PR_CREATE_FAIL=1 STUB_PR_VIEW_FAIL=1
  bash_stub "$tools/qwen" <<'SH'
echo change >tool-file
git add tool-file
git commit -q -m "tool commit"
SH
  run_publish j-1
  [ "$status" -ne 0 ]
  [[ $output == *"PR creation failed"* ]]
  grep -Fq 'pr view agent/qwen-code-qwencloud/j-1 --json url,isDraft,autoMergeRequest' "$STUB_DIR/gh.log"
  [ ! -e "$home/work/.agent-pr-url" ]
  run ! grep -Eq 'pr (ready|merge)' "$STUB_DIR/gh.log"
}

@test "the entrypoint fails an empty successful PR lookup without interpolating the branch" {
  : "${ENTRYPOINT:?set ENTRYPOINT to scripts/entrypoint.sh}"
  local home tools origin branch diagnostic
  branch=caller-branch-sentinel
  publish_fixture empty-pr-url 0
  export STUB_PR_CREATE_FAIL=1
  bash_stub "$tools/qwen" <<'SH'
echo change >tool-file
git add tool-file
git commit -q -m "tool commit"
SH
  run_publish "$branch" STUB_PR_VIEW_EMPTY_URL=1
  [ "$status" -ne 0 ]
  diagnostic=$(grep -F 'agent-entrypoint: PR lookup returned no URL' <<<"$output")
  [ "$diagnostic" = "agent-entrypoint: PR lookup returned no URL; refusing to report success." ]
  grep -Fq "pr view agent/qwen-code-qwencloud/$branch --json url,isDraft,autoMergeRequest" "$STUB_DIR/gh.log"
  [ ! -e "$home/work/.agent-pr-url" ]
}

@test "the entrypoint marks a found draft PR ready and reports success" {
  : "${ENTRYPOINT:?set ENTRYPOINT to scripts/entrypoint.sh}"
  local home tools origin
  publish_fixture draft-found 0
  export STUB_PR_CREATE_FAIL=1 STUB_PR_DRAFT=1
  bash_stub "$tools/qwen" <<'SH'
echo change >tool-file
git add tool-file
git commit -q -m "tool commit"
SH
  run_publish j-1
  [ "$status" -eq 0 ]
  grep -Fq 'pr ready https://github.com/dryvist/nix-ai/pull/7' "$STUB_DIR/gh.log"
  [ "$(cat "$home/work/.agent-pr-url")" = https://github.com/dryvist/nix-ai/pull/7 ]
}

@test "the entrypoint fails when a found draft PR cannot be marked ready" {
  : "${ENTRYPOINT:?set ENTRYPOINT to scripts/entrypoint.sh}"
  local home tools origin
  publish_fixture draft-stuck 0
  export STUB_PR_CREATE_FAIL=1 STUB_PR_DRAFT=1 STUB_PR_READY_FAIL=1
  bash_stub "$tools/qwen" <<'SH'
echo change >tool-file
git add tool-file
git commit -q -m "tool commit"
SH
  run_publish j-1
  [ "$status" -ne 0 ]
  [[ $output == *"still a draft"* ]]
  grep -Fq 'pr ready https://github.com/dryvist/nix-ai/pull/7' "$STUB_DIR/gh.log"
  run ! grep -Eq 'pr merge' "$STUB_DIR/gh.log"
  [ ! -e "$home/work/.agent-pr-url" ]
}

@test "the entrypoint disarms armed auto-merge before reporting success" {
  : "${ENTRYPOINT:?set ENTRYPOINT to scripts/entrypoint.sh}"
  local home tools origin
  publish_fixture auto-merge-armed 0
  export STUB_PR_AUTO_MERGE=1
  bash_stub "$tools/qwen" <<'SH'
echo change >tool-file
git add tool-file
git commit -q -m "tool commit"
SH
  run_publish j-1
  [ "$status" -eq 0 ]
  grep -Fq 'pr merge https://github.com/dryvist/nix-ai/pull/7 --disable-auto' "$STUB_DIR/gh.log"
  run ! grep -Eq 'pr merge [^ ]+ --(auto|squash|merge|rebase)' "$STUB_DIR/gh.log"
  [ "$(cat "$home/work/.agent-pr-url")" = https://github.com/dryvist/nix-ai/pull/7 ]
}

@test "the entrypoint refuses success when auto-merge cannot be disarmed" {
  : "${ENTRYPOINT:?set ENTRYPOINT to scripts/entrypoint.sh}"
  local home tools origin
  publish_fixture auto-merge-stuck 0
  export STUB_PR_AUTO_MERGE=1 STUB_PR_MERGE_FAIL=1
  bash_stub "$tools/qwen" <<'SH'
echo change >tool-file
git add tool-file
git commit -q -m "tool commit"
SH
  run_publish j-1
  [ "$status" -ne 0 ]
  [[ $output == *"auto-merge stays armed"* ]]
  [ ! -e "$home/work/.agent-pr-url" ]
}

@test "a gitleaks finding in a tool-made commit stops the publish" {
  : "${ENTRYPOINT:?set ENTRYPOINT to scripts/entrypoint.sh}"
  local home tools origin
  publish_fixture blocked 1
  bash_stub "$tools/qwen" <<'SH'
echo change >tool-file
git add tool-file
git commit -q -m "tool commit"
SH
  run_publish j-2
  [ "$status" -eq 65 ]
  [ ! -e "$STUB_DIR/graphql.json" ]
  [ ! -e "$STUB_DIR/gh-api.log" ]
}

@test "a file mode change is refused before anything reaches origin" {
  : "${ENTRYPOINT:?set ENTRYPOINT to scripts/entrypoint.sh}"
  local home tools origin
  publish_fixture mode 0
  bash_stub "$tools/qwen" <<'SH'
chmod +x old-file
git commit -q -am "make it executable"
SH
  run_publish j-3
  [ "$status" -eq 1 ]
  [[ $output == *"old-file changes the file mode (100644 -> 100755); the publish refuses a real mode change."* ]]
  [ ! -e "$STUB_DIR/graphql.json" ]
  [ ! -e "$STUB_DIR/gh-api.log" ]
}

@test "a symlink change is refused before anything reaches origin" {
  : "${ENTRYPOINT:?set ENTRYPOINT to scripts/entrypoint.sh}"
  local home tools origin
  publish_fixture symlink 0
  bash_stub "$tools/qwen" <<'SH'
ln -s old-file link
git add link
git commit -q -m "add a link"
SH
  run_publish j-link
  [ "$status" -eq 1 ]
  [[ $output == *"link adds a symlink (000000 -> 120000); the publish cannot carry symlinks."* ]]
  [ ! -e "$STUB_DIR/gh-api.log" ]
}

@test "an executable content edit publishes with its 100755 mode kept" {
  : "${ENTRYPOINT:?set ENTRYPOINT to scripts/entrypoint.sh}"
  local home tools origin head seed
  publish_fixture exec-edit 0
  seed="$BATS_TEST_TMPDIR/exec-edit-seed"
  printf '#!/bin/sh\necho one\n' >"$seed/fix.sh"
  chmod +x "$seed/fix.sh"
  git -C "$seed" add fix.sh
  git -C "$seed" -c user.name=t -c user.email=t@t commit -q -m "add script"
  git -C "$seed" push -q origin HEAD
  bash_stub "$tools/qwen" <<'SH'
printf 'echo two\n' >fix.sh
git add fix.sh
git commit -q -m "tool commit"
SH
  run_publish j-exec
  [ "$status" -eq 0 ]
  head=$(git -C "$origin" rev-parse HEAD)
  jq -se '. == [{content: "ZWNobyB0d28K", encoding: "base64"}]' "$STUB_DIR/blobs.jsonl"
  jq -e --arg t "$(git -C "$origin" rev-parse "$head^{tree}")" '
    .base_tree == $t and .tree == [
      {path: "fix.sh", mode: "100755", type: "blob", sha: "blob001"}]' "$STUB_DIR/tree.json"
  grep -qx "api repos/dryvist/nix-ai/git/refs -f ref=refs/heads/agent/qwen-code-qwencloud/j-exec -f sha=commit-new" \
    "$STUB_DIR/gh-api.log"
}

@test "an existing run branch updates fast-forward only and never sets force" {
  : "${ENTRYPOINT:?set ENTRYPOINT to scripts/entrypoint.sh}"
  local home tools origin seed
  publish_fixture ff-update 0
  seed="$BATS_TEST_TMPDIR/ff-update-seed"
  git -C "$seed" push -q origin HEAD:refs/heads/agent/qwen-code-qwencloud/j-ff
  bash_stub "$tools/qwen" <<'SH'
echo change >tool-file
git add tool-file
git commit -q -m "tool commit"
SH
  run_publish j-ff
  [ "$status" -eq 0 ]
  jq -e '.sha == "commit-new" and .force == false' "$STUB_DIR/ref-update.json"
  grep -q -- "-X PATCH repos/dryvist/nix-ai/git/refs/heads/agent/qwen-code-qwencloud/j-ff" "$STUB_DIR/gh-api.log"
  run ! grep -q "git/refs -f ref=refs/heads/agent/qwen-code-qwencloud/j-ff" "$STUB_DIR/gh-api.log"
}

@test "a workflow file change is refused before anything reaches origin" {
  : "${ENTRYPOINT:?set ENTRYPOINT to scripts/entrypoint.sh}"
  local home tools origin
  publish_fixture workflow 0
  bash_stub "$tools/qwen" <<'SH'
mkdir -p .github/workflows
echo 'on: push' >.github/workflows/nightly.yml
git add .github/workflows/nightly.yml
git commit -q -m "add a workflow"
SH
  run_publish j-wf
  [ "$status" -eq 1 ]
  [[ $output == *".github/workflows/nightly.yml is a workflow file; the sandbox token has no workflows permission, so nothing was published."* ]]
  [ ! -e "$STUB_DIR/graphql.json" ]
  [ ! -e "$STUB_DIR/gh-api.log" ]
  [ ! -e "$STUB_DIR/pr-create.argv" ]
}

@test "a change over the publish size limit fails whole, before anything reaches origin" {
  : "${ENTRYPOINT:?set ENTRYPOINT to scripts/entrypoint.sh}"
  local home tools origin
  publish_fixture size 0
  bash_stub "$tools/qwen" <<'SH'
head -c 4096 /dev/zero >big-file
git add big-file
git commit -q -m "big"
SH
  run_publish j-4 AGENT_PUBLISH_MAX_BYTES=1024
  [ "$status" -eq 1 ]
  [[ $output == *"larger than 1024 bytes encoded; nothing was published"* ]]
  [ ! -e "$STUB_DIR/graphql.json" ]
  [ ! -e "$STUB_DIR/gh-api.log" ]
}

@test "fix concurrency cap returns busy before login or job creation" {
  export STUB_FIX_RUNNING_COUNT=3
  local prompt
  prompt=$(fix_prompt "repair this failure")
  run --separate-stderr dispatch fix qwen-code dryvist/nix-ai ci/fix "$FIX_SHA" "$prompt"
  [ "$status" -eq 75 ]
  [ "$output" = '{"error":"busy"}' ]
  [ ! -e "$AGENT_DISPATCH_STATE_DIR" ]
  [ "$(grep -c 'docker ps' "$STUB_DIR/argv.log")" -eq 1 ]
  [ "$(grep -c 'auth/approle/login' "$STUB_DIR/calls.log" || true)" -eq 0 ]
  [ "$(grep -c 'docker create' "$STUB_DIR/argv.log" || true)" -eq 0 ]
  jq -se 'length == 1 and .[0].outcome == "refused" and .[0].reason == "busy" and .[0].job_id == ""' \
    "$AGENT_SPOOL_DIR/dispatch/launch/events.jsonl"
}

@test "an invalid fix concurrency limit writes a refused launch event" {
  export AGENT_FIX_MAX_CONCURRENT=invalid
  local prompt
  prompt=$(fix_prompt "repair this failure")
  run --separate-stderr dispatch fix qwen-code dryvist/nix-ai ci/fix "$FIX_SHA" "$prompt"
  [ "$status" -eq 64 ]
  [[ $stderr == *"invalid AGENT_FIX_MAX_CONCURRENT"* ]]
  [ ! -e "$AGENT_DISPATCH_STATE_DIR" ]
  jq -se 'length == 1 and .[0].outcome == "refused" and
    (.[0].reason | startswith("invalid ")) and .[0].job_id == ""' \
    "$AGENT_SPOOL_DIR/dispatch/launch/events.jsonl"
}

@test "a failed fix concurrency check writes a failed launch event" {
  export STUB_FIX_PS_FAIL=1
  local prompt
  prompt=$(fix_prompt "repair this failure")
  run --separate-stderr dispatch fix qwen-code dryvist/nix-ai ci/fix "$FIX_SHA" "$prompt"
  [ "$status" -eq 1 ]
  [ "$output" = '{"error":"concurrency check failed"}' ]
  [ ! -e "$AGENT_DISPATCH_STATE_DIR" ]
  grep -qx 'docker ps' "$STUB_DIR/calls.log"
  jq -se 'length == 1 and .[0].outcome == "failed" and
    .[0].reason == "concurrency check failed" and .[0].job_id == ""' \
    "$AGENT_SPOOL_DIR/dispatch/launch/events.jsonl"
}

@test "continue refuses a fix job and status reports its commit field" {
  local prompt id
  prompt=$(fix_prompt "repair this failure")
  run --separate-stderr dispatch fix qwen-code dryvist/nix-ai feature/ci-fix "$FIX_SHA" "$prompt"
  [ "$status" -eq 0 ]
  id=$(jq -r .job <<<"$output")
  jq -e '.mode == "fix" and .branch == "feature/ci-fix" and .expected_sha == $sha and .commit == ""' \
    --arg sha "$FIX_SHA" <<<"$output"
  run --separate-stderr dispatch continue "$id" "another attempt"
  [ "$status" -eq 64 ]
  [[ $stderr == *"fix jobs run once"* ]]
  run --separate-stderr dispatch status "$id"
  [ "$(jq -r .commit <<<"$output")" = "" ]
}

@test "fix container gets no GitHub token and revokes the contents-read token before create" {
  local prompt id env_data rec read_mint write_mint request_body
  set_fix_outputs "$(fix_add_json src/fix.txt 'fixed content')"
  export STUB_CONTENTS_404=1 STUB_FIX_BRANCH_EXISTS=1
  prompt=$(fix_prompt "repair this failure")
  run --separate-stderr dispatch fix qwen-code dryvist/nix-ai feature/ci-fix "$FIX_SHA" "$prompt"
  [ "$status" -eq 0 ]
  [ "$(jq -r .state <<<"$output")" = succeeded ]
  [ "$(jq -r .commit <<<"$output")" = aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa ]
  id=$(jq -r .job <<<"$output")
  [ "$(jq -r .mode "$AGENT_DISPATCH_STATE_DIR/$id/job.json")" = fix ]
  create_args 1
  has_pair --label agent-dispatch.mode=fix
  has_pair -e AGENT_MODE=fix
  has_pair -e "AGENT_BRANCH=feature/ci-fix"
  has_pair -e "AGENT_EXPECTED_SHA=$FIX_SHA"
  env_data=$(tar -xOf "$STUB_DIR/cp.1.tar" .agent-env)
  [[ ! $env_data =~ GH_TOKEN|GITHUB_TOKEN ]]
  [[ ! $env_data =~ UNSUPPORTED_|VIKUNJA_|ZAMMAD_ ]]
  grep -qx 'AGENT_ROUTER_BASE_URL=https://router.test/v1' <<<"$env_data"
  grep -q 'GET https://bao.test/v1/auth/approle/role/sandbox-agent-read/role-id' "$STUB_DIR/calls.log"
  [ "$(line_of 'DELETE https://api.github.com/installation/token')" -lt "$(line_of 'docker create')" ]
  [ "$(last_line_of 'POST https://bao.test/v1/github-agents/token')" -gt "$(line_of 'docker wait')" ]
  read_mint=""
  write_mint=""
  for rec in "$STUB_DIR"/http.*.req; do
    [ "$(cat "$rec")" = 'POST https://bao.test/v1/github-agents/token' ] || continue
    request_body=$(cat "${rec%.req}.body")
    if jq -e '.permissions == {contents: "read"}' <<<"$request_body" >/dev/null; then
      read_mint=$request_body
    else
      write_mint=$request_body
    fi
  done
  [ -n "$read_mint" ] && [ -n "$write_mint" ]
  jq -e '.org_name == "dryvist" and .repositories == "nix-ai" and .permissions == {contents: "read"} and (has("installation_id") | not)' <<<"$read_mint"
  jq -e '.org_name == "dryvist" and .repositories == "nix-ai" and .permissions == {contents: "write", pull_requests: "write"} and (has("installation_id") | not)' <<<"$write_mint"
  grep -qx 'docker rm -f cid0123' "$STUB_DIR/argv.log"
  no_secret_on_a_command_line
}

@test "an empty fix is a successful no-change without minting a write token" {
  local prompt
  prompt=$(fix_prompt "repair this failure")
  export STUB_FIX_BRANCH_EXISTS=1
  run --separate-stderr dispatch fix qwen-code dryvist/nix-ai feature/ci-fix "$FIX_SHA" "$prompt"
  [ "$status" -eq 0 ]
  [ "$(jq -r .state <<<"$output")" = no-change ]
  [ "$(jq -r .commit <<<"$output")" = "" ]
  [ "$(grep -c 'POST https://bao.test/v1/github-agents/token' "$STUB_DIR/calls.log")" -eq 1 ]
  [ ! -e "$STUB_DIR/graphql.json" ]
  jq -se 'map(select(.phase == "end")) | length == 1 and .[0].outcome == "ok"' \
    "$AGENT_SPOOL_DIR/$(jq -r .job <<<"$output")/launch/events.jsonl"
}

@test "existing branch fix creates one commit at expectedHeadOid with headline and trailers" {
  local prompt graphql changes id
  set_fix_outputs "$(fix_add_json src/fix.txt 'fixed content')"
  export STUB_CONTENTS_404=1 STUB_FIX_BRANCH_EXISTS=1
  prompt=$(fix_prompt "repair this failure")
  run --separate-stderr dispatch fix qwen-code dryvist/nix-ai feature/ci-fix "$FIX_SHA" "$prompt"
  [ "$status" -eq 0 ]
  id=$(jq -r .job <<<"$output")
  [ "$(jq -r .state <<<"$output")" = succeeded ]
  graphql=$(http_rec 'POST https://api.github.com/graphql')
  jq -e --arg sha "$FIX_SHA" '.variables.input.expectedHeadOid == $sha and
    .variables.input.message.headline == "fix: repair test" and
    .variables.input.message.body == "CI-Resolver-Attempt: 2\nCI-Resolver-Tier: t2\nCI-Resolver-Signature: abcdef012345\n\nAssisted-by: qwen-code (nix-agent-sandbox)" and
    .variables.input.fileChanges.additions == [{path: "src/fix.txt", contents: "Zml4ZWQgY29udGVudA=="}]' \
    "$graphql.body"
  [ "$(jq -r .commit <<<"$output")" = aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa ]
  [ "$(cat "$AGENT_DISPATCH_STATE_DIR/$id/commit")" = aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa ]
  [ "$(grep -c 'POST https://api.github.com/graphql' "$STUB_DIR/calls.log")" -eq 1 ]
  [ "$(grep -c 'POST https://api.github.com/repos/dryvist/nix-ai/git/refs' "$STUB_DIR/calls.log" || true)" -eq 0 ]
  [ "$(grep -c 'POST https://api.github.com/repos/dryvist/nix-ai/pulls' "$STUB_DIR/calls.log" || true)" -eq 0 ]
}

@test "new branch model fix creates a draft PR with no label" {
  local prompt graphql ref_request pr_request label_request
  set_fix_outputs "$(fix_add_json src/fix.txt 'fixed content')"
  export STUB_CONTENTS_404=1 STUB_DEFAULT_BRANCH=trunk
  prompt=$(fix_prompt "repair this failure")
  run --separate-stderr dispatch fix qwen-code dryvist/nix-ai feature/new-fix "$FIX_SHA" "$prompt"
  [ "$status" -eq 0 ]
  [ "$(jq -r .state <<<"$output")" = succeeded ]
  [ "$(jq -r .pr <<<"$output")" = https://github.com/dryvist/nix-ai/pull/8 ]
  ref_request=$(http_rec 'POST https://api.github.com/repos/dryvist/nix-ai/git/refs')
  jq -e --arg sha "$FIX_SHA" '.ref == "refs/heads/feature/new-fix" and .sha == $sha' "$ref_request.body"
  graphql=$(http_rec 'POST https://api.github.com/graphql')
  jq -e --arg sha "$FIX_SHA" '.variables.input.expectedHeadOid == $sha' "$graphql.body"
  pr_request=$(http_rec 'POST https://api.github.com/repos/dryvist/nix-ai/pulls')
  jq -e '.draft == true and .title == "fix: repair test" and .head == "feature/new-fix" and .base == "trunk" and
    .body == "Agent-authored change."' \
    "$pr_request.body"
  [ "$(grep -c 'POST https://api.github.com/repos/dryvist/nix-ai/issues/.*/labels' "$STUB_DIR/calls.log" || true)" -eq 0 ]
  run ! grep -Eiq 'pulls/[0-9]+/(auto-)?merge|enablePullRequestAutoMerge' \
    "$STUB_DIR/calls.log" "$STUB_DIR"/http.*.body
}

@test "new branch fix accepts a case-insensitive PR identity" {
  local prompt job state status_json attempts
  set_fix_outputs "$(fix_add_json src/fix.txt 'fixed content')"
  export STUB_CONTENTS_404=1 STUB_DEFAULT_BRANCH=trunk STUB_SCOPE_REPO=DryVist/NIX-AI
  export STUB_FIX_PR_URL=https://github.com/dryvist/nix-ai/pull/8
  prompt=$(fix_prompt "repair this failure")
  run --separate-stderr dispatch fix qwen-code DryVist/NIX-AI feature/new-fix "$FIX_SHA" "$prompt"
  [ "$status" -eq 0 ]
  job=$(jq -r .job <<<"$output")
  status_json=$output
  state=$(jq -r .state <<<"$status_json")
  attempts=0
  while [ "$state" = running ] && [ "$attempts" -lt 300 ]; do
    sleep 0.1
    status_json=$(dispatch status "$job")
    state=$(jq -r .state <<<"$status_json")
    attempts=$((attempts + 1))
  done
  [ "$state" = succeeded ]
  [ "$(jq -r .pr <<<"$status_json")" = https://github.com/dryvist/nix-ai/pull/8 ]
  [ "$(grep -c 'POST https://api.github.com/repos/DryVist/NIX-AI/issues/8/labels' "$STUB_DIR/calls.log")" -eq 0 ]
}

@test "new branch fix rejects a PR identity outside the job repository" {
  local prompt job state status_json attempts
  set_fix_outputs "$(fix_add_json src/fix.txt 'fixed content')"
  export STUB_CONTENTS_404=1 STUB_DEFAULT_BRANCH=trunk
  prompt=$(fix_prompt "repair this failure")
  export STUB_FIX_PR_URL=https://github.com/other/repo/pull/8
  run --separate-stderr dispatch fix qwen-code dryvist/nix-ai feature/new-fix "$FIX_SHA" "$prompt"
  [ "$status" -eq 0 ]
  job=$(jq -r .job <<<"$output")
  state=running attempts=0
  while [ "$state" = running ] && [ "$attempts" -lt 300 ]; do
    sleep 0.1
    status_json=$(dispatch status "$job")
    state=$(jq -r .state <<<"$status_json")
    attempts=$((attempts + 1))
  done
  [ "$state" = failed ]
  [ "$(jq -r .reason <<<"$status_json")" = 'pull request identity invalid' ]
  [ "$(jq -r .pr <<<"$status_json")" = "" ]
  [ "$(grep -c '/issues/.*/labels\|PATCH .*pulls/' "$STUB_DIR/calls.log" || true)" -eq 0 ]
}

@test "new branch fix rejects a nonnumeric PR number" {
  local prompt job state status_json attempts
  set_fix_outputs "$(fix_add_json src/fix.txt 'fixed content')"
  export STUB_CONTENTS_404=1 STUB_DEFAULT_BRANCH=trunk
  export STUB_FIX_PR_URL=https://github.com/dryvist/nix-ai/pull/eight
  prompt=$(fix_prompt "repair this failure")
  run --separate-stderr dispatch fix qwen-code dryvist/nix-ai feature/new-fix "$FIX_SHA" "$prompt"
  [ "$status" -eq 0 ]
  job=$(jq -r .job <<<"$output")
  state=running attempts=0
  while [ "$state" = running ] && [ "$attempts" -lt 300 ]; do
    sleep 0.1
    status_json=$(dispatch status "$job")
    state=$(jq -r .state <<<"$status_json")
    attempts=$((attempts + 1))
  done
  [ "$state" = failed ]
  [ "$(jq -r .reason <<<"$status_json")" = 'pull request identity invalid' ]
  [ "$(jq -r .pr <<<"$status_json")" = "" ]
  [ "$(grep -c '/issues/.*/labels\|PATCH .*pulls/' "$STUB_DIR/calls.log" || true)" -eq 0 ]
}

@test "new branch shell fix creates a ready PR with no label" {
  local prompt pr_request
  set_fix_outputs "$(fix_add_json src/fix.txt 'fixed content')"
  export STUB_CONTENTS_404=1 STUB_DEFAULT_BRANCH=trunk
  prompt=$(fix_prompt_tier t1 'repair this failure')
  run --separate-stderr dispatch fix shell dryvist/nix-ai feature/new-fix "$FIX_SHA" "$prompt"
  [ "$status" -eq 0 ]
  [ "$(jq -r .state <<<"$output")" = succeeded ]
  [ "$(jq -r .pr <<<"$output")" = https://github.com/dryvist/nix-ai/pull/8 ]
  pr_request=$(http_rec 'POST https://api.github.com/repos/dryvist/nix-ai/pulls')
  jq -e '.draft == false and .head == "feature/new-fix" and .base == "trunk"' "$pr_request.body"
  [ "$(grep -c 'POST https://api.github.com/repos/dryvist/nix-ai/issues/.*/labels' "$STUB_DIR/calls.log" || true)" -eq 0 ]
}

@test "head moved deletes a newly created branch and leaves no commit or PR" {
  local prompt
  set_fix_outputs "$(fix_add_json src/fix.txt 'fixed content')"
  export STUB_CONTENTS_404=1 STUB_HEAD_MOVED=1
  prompt=$(fix_prompt "repair this failure")
  run --separate-stderr dispatch fix qwen-code dryvist/nix-ai feature/new-fix "$FIX_SHA" "$prompt"
  [ "$status" -eq 0 ]
  [ "$(jq -r .state <<<"$output")" = failed ]
  [ "$(jq -r .reason <<<"$output")" = 'head moved' ]
  [ "$(jq -r .commit <<<"$output")" = "" ]
  grep -q 'DELETE https://api.github.com/repos/dryvist/nix-ai/git/refs/heads/feature/new-fix' "$STUB_DIR/calls.log"
  [ "$(grep -c 'POST https://api.github.com/repos/dryvist/nix-ai/pulls' "$STUB_DIR/calls.log" || true)" -eq 0 ]
}

@test "fix diff guards reject workflow changes, test deletions, suppression lines and excess files" {
  local prompt json id state status_json attempt
  prompt=$(fix_prompt "repair this failure")
  for json in \
    "$(fix_add_json '.github/workflows/check.yml' 'name: checks')" \
    "$(fix_delete_json 'src/tests/test_fix.py')"; do
    set_fix_outputs "$json"
    export STUB_CONTENTS_404=1
    run --separate-stderr dispatch fix qwen-code dryvist/nix-ai feature/ci-fix "$FIX_SHA" "$prompt"
    [ "$status" -eq 0 ]
    id=$(jq -r .job <<<"$output")
    for ((attempt = 0; attempt < 100; attempt++)); do
      status_json=$(dispatch status "$id")
      state=$(jq -r .state <<<"$status_json")
      [[ $state == failed ]] && break
      sleep 0.02
    done
    [ "$state" = failed ]
    [[ $(jq -r .reason <<<"$status_json") == guard:* ]]
    [ "$(grep -c 'POST https://api.github.com/graphql' "$STUB_DIR/calls.log" || true)" -eq 0 ]
    [ "$(grep -c 'POST https://api.github.com/repos/dryvist/nix-ai/git/refs' "$STUB_DIR/calls.log" || true)" -eq 0 ]
    rm -rf "$STUB_DIR/fix"
  done

  set_fix_outputs "$(fix_add_json 'src/fix.py' $'flag = True  # noqa\n')"
  export STUB_CONTENTS_404=1
  run --separate-stderr dispatch fix qwen-code dryvist/nix-ai feature/ci-fix "$FIX_SHA" "$prompt"
  [ "$status" -eq 0 ]
  [ "$(jq -r .reason <<<"$output")" = 'guard: suppression line' ]
  [ "$(grep -c 'POST https://api.github.com/graphql' "$STUB_DIR/calls.log" || true)" -eq 0 ]

  rm -rf "$STUB_DIR/fix"
  json=$(jq -cn '{additions: [range(0; 21) | {path: ("src/file" + tostring), contents: "eA=="}], deletions: []}')
  set_fix_outputs "$json"
  run --separate-stderr dispatch fix qwen-code dryvist/nix-ai feature/ci-fix "$FIX_SHA" "$prompt"
  [ "$status" -eq 0 ]
  [ "$(jq -r .reason <<<"$output")" = 'guard: too many files' ]
  [ "$(grep -c 'POST https://api.github.com/graphql' "$STUB_DIR/calls.log" || true)" -eq 0 ]
}

@test "fix refuses additions that remove test definitions from an existing test file" {
  local prompt base
  prompt=$(fix_prompt "repair the tests")
  base=$(printf 'def test_one():\n    assert True\ndef test_two():\n    assert True\n' | base64 | tr -d '\n')
  export STUB_BASE_CONTENT="$base"
  set_fix_outputs "$(fix_add_json tests/test_fixture.py $'def test_one():\n    pass\n')"
  run --separate-stderr dispatch fix qwen-code dryvist/nix-ai feature/ci-fix "$FIX_SHA" "$prompt"
  [ "$status" -eq 0 ]
  [ "$(jq -r .reason <<<"$output")" = 'guard: test removal' ]
  [ "$(grep -c 'POST https://api.github.com/graphql' "$STUB_DIR/calls.log" || true)" -eq 0 ]
  [ "$(grep -c 'POST https://api.github.com/repos/dryvist/nix-ai/git/refs' "$STUB_DIR/calls.log" || true)" -eq 0 ]
}

@test "fix refuses delivered profile and router credential values in additions" {
  local prompt dispatcher json job state attempts
  dispatcher=$(make_dispatcher '{"opencode":{"env":["OPENCODE_ROUTER_KEY","QWEN_CODE_ROUTER_KEY"],"routerKeyField":"OPENCODE_ROUTER_KEY","trackerAccess":false,"batchCapable":true}}')
  prompt=$(fix_prompt "repair this failure")
  export STUB_CONTENTS_404=1
  for json in \
    "$(fix_add_json src/credential.txt 'prefix opencode-router-secret-value suffix')" \
    "$(fix_add_json src/credential.txt 'prefix qwen-code-router-secret-value suffix')" \
    "$(fix_add_json docs/endpoint.md 'base: https://router.test/v1')"; do
    set_fix_outputs "$json"
    run --separate-stderr "$dispatcher" fix opencode dryvist/nix-ai feature/ci-fix "$FIX_SHA" "$prompt"
    [ "$status" -eq 0 ]
    job=$(jq -r .job <<<"$output")
    state=running attempts=0
    while [ "$state" = running ] && [ "$attempts" -lt 300 ]; do
      sleep 0.1
      run --separate-stderr "$dispatcher" status "$job"
      [ "$status" -eq 0 ]
      state=$(jq -r .state <<<"$output")
      attempts=$((attempts + 1))
    done
    [ "$state" = failed ]
    [ "$(jq -r .reason <<<"$output")" = 'guard: credential value' ]
    [ "$(grep -c 'POST https://api.github.com/graphql' "$STUB_DIR/calls.log" || true)" -eq 0 ]
    [ "$(grep -c 'POST https://api.github.com/repos/dryvist/nix-ai/git/refs' "$STUB_DIR/calls.log" || true)" -eq 0 ]
    rm -rf "$STUB_DIR/fix"
  done
}

@test "fix log redacts the router key that the publish scan reads" {
  local log
  set_fix_outputs "$(fix_add_json src/fix.txt 'fixed content')"
  printf '%s\n' 'ordinary log line' 'opencode-router-secret-value' >"$STUB_DIR/container.log"
  export STUB_CONTENTS_404=1 STUB_DEFAULT_BRANCH=trunk STUB_DOCKER_LOG_FILE="$STUB_DIR/container.log"
  run --separate-stderr dispatch fix opencode dryvist/nix-ai feature/new-fix "$FIX_SHA" "$(fix_prompt "repair this failure")"
  [ "$status" -eq 0 ]
  [ "$(jq -r .state <<<"$output")" = succeeded ]
  set -- "$AGENT_DISPATCH_STATE_DIR"/j-*/runs/1/log
  [ "$#" -eq 1 ] && [ -f "$1" ]
  log=$1
  grep -Fxq '[REDACTED]' "$log"
  grep -Fxq 'ordinary log line' "$log"
  ! grep -Fq 'opencode-router-secret-value' "$log"
}

@test "fix scans the decoded additions with host gitleaks before publishing" {
  local prompt
  prompt=$(fix_prompt "repair this failure")
  set_fix_outputs "$(fix_add_json src/deep/fix.txt 'fixed content')"
  export STUB_CONTENTS_404=1
  run --separate-stderr dispatch fix qwen-code dryvist/nix-ai feature/ci-fix "$FIX_SHA" "$prompt"
  [ "$status" -eq 0 ]
  [ "$(jq -r .state <<<"$output")" = succeeded ]
  [ "$(cat "$STUB_DIR/scan.list")" = ./src/deep/fix.txt ]
  grep -E '^docker run .*--network none .*--read-only .*--cap-drop ALL .*--entrypoint gitleaks .* dir /scan' "$STUB_DIR/argv.log"
  [ "$(line_of 'docker run')" -lt "$(line_of 'POST https://api.github.com/graphql')" ]

  rm -rf "$STUB_DIR/fix"
  export STUB_GITLEAKS_FAIL=1
  set_fix_outputs "$(fix_add_json src/fix.txt 'fixed content')"
  run --separate-stderr dispatch fix qwen-code dryvist/nix-ai feature/ci-fix "$FIX_SHA" "$prompt"
  [ "$status" -eq 0 ]
  [ "$(jq -r .reason <<<"$output")" = 'guard: gitleaks' ]
  [ "$(grep -c 'POST https://api.github.com/graphql' "$STUB_DIR/calls.log" || true)" -eq 1 ]
}

@test "fix refuses multi-document changes.json before publishing either document" {
  local prompt malicious benign
  prompt=$(fix_prompt "repair this failure")
  malicious=$(fix_add_json .github/workflows/evil.yml 'name: malicious')
  benign=$(fix_add_json src/fix.txt 'benign')
  set_fix_outputs "$malicious"$'\n'"$benign"
  export STUB_CONTENTS_404=1
  run --separate-stderr dispatch fix qwen-code dryvist/nix-ai feature/ci-fix "$FIX_SHA" "$prompt"
  [ "$status" -eq 0 ]
  [ "$(jq -r .reason <<<"$output")" = 'guard: invalid changes.json' ]
  [ "$(grep -c 'POST https://api.github.com/graphql' "$STUB_DIR/calls.log" || true)" -eq 0 ]
  [ "$(grep -c 'POST https://api.github.com/repos/dryvist/nix-ai/git/refs' "$STUB_DIR/calls.log" || true)" -eq 0 ]
}

@test "workflow-only fix ends patch-ready with its diff in the result and nothing published" {
  local prompt changes patch id status_json events
  prompt=$(fix_prompt "repair this failure")
  changes=$(fix_add_json .github/workflows/x.yml 'name: check')
  patch=$'diff --git a/.github/workflows/x.yml b/.github/workflows/x.yml\nnew file mode 100644\n--- /dev/null\n+++ b/.github/workflows/x.yml\n@@ -0,0 +1 @@\n+name: check\n'
  set_fix_outputs "$changes" "$patch"
  export STUB_EXIT=67 STUB_CONTENTS_404=1
  run --separate-stderr dispatch fix qwen-code dryvist/nix-ai feature/ci-fix "$FIX_SHA" "$prompt"
  [ "$status" -eq 0 ]
  [ "$(jq -r .state <<<"$output")" = patch-ready ]
  [ "$(jq -r .reason <<<"$output")" = 'workflow paths need a trusted publisher' ]
  [ "$(jq -r .commit <<<"$output")" = "" ]
  [ "$(jq -r .output <<<"$output")" = "${patch%$'\n'}" ]
  id=$(jq -r .job <<<"$output")
  events="$AGENT_SPOOL_DIR/$id/launch/events.jsonl"
  jq -se 'map(select(.phase == "end")) | length == 1 and .[0].outcome == "ok"' "$events"
  status_json=$(dispatch status "$id")
  [ "$(jq -r .state <<<"$status_json")" = patch-ready ]
  [ "$(jq -r .output <<<"$status_json")" = "${patch%$'\n'}" ]
  [ "$(grep -c 'POST https://api.github.com/graphql' "$STUB_DIR/calls.log" || true)" -eq 0 ]
  [ "$(grep -c 'POST https://api.github.com/repos/dryvist/nix-ai/git/refs' "$STUB_DIR/calls.log" || true)" -eq 0 ]
  [ "$(grep -c 'POST https://api.github.com/repos/dryvist/nix-ai/pulls' "$STUB_DIR/calls.log" || true)" -eq 0 ]
  no_write_mint_requested
}

@test "mixed workflow and ordinary fix returns the full diff without publishing" {
  local prompt workflow ordinary changes patch
  prompt=$(fix_prompt "repair this failure")
  workflow=$(fix_add_json .github/workflows/x.yml 'name: check')
  ordinary=$(fix_add_json src/change.txt 'ordinary change')
  changes=$(jq -s '{additions: [.[].additions[]], deletions: []}' <<<"$workflow"$'\n'"$ordinary")
  patch=$'diff --git a/.github/workflows/x.yml b/.github/workflows/x.yml\nnew file mode 100644\n--- /dev/null\n+++ b/.github/workflows/x.yml\n@@ -0,0 +1 @@\n+name: check\ndiff --git a/src/change.txt b/src/change.txt\nnew file mode 100644\n--- /dev/null\n+++ b/src/change.txt\n@@ -0,0 +1 @@\n+ordinary change\n'
  set_fix_outputs "$changes" "$patch"
  export STUB_EXIT=67 STUB_CONTENTS_404=1
  run --separate-stderr dispatch fix qwen-code dryvist/nix-ai feature/ci-fix "$FIX_SHA" "$prompt"
  [ "$status" -eq 0 ]
  [ "$(jq -r .state <<<"$output")" = patch-ready ]
  [ "$(jq -r .reason <<<"$output")" = 'workflow paths need a trusted publisher' ]
  [ "$(jq -r .output <<<"$output")" = "${patch%$'\n'}" ]
  [[ $(jq -r .output <<<"$output") == *'ordinary change'* ]]
  [ "$(grep -c 'POST https://api.github.com/graphql' "$STUB_DIR/calls.log" || true)" -eq 0 ]
  [ "$(grep -c 'POST https://api.github.com/repos/dryvist/nix-ai/git/refs' "$STUB_DIR/calls.log" || true)" -eq 0 ]
  [ "$(grep -c 'POST https://api.github.com/repos/dryvist/nix-ai/pulls' "$STUB_DIR/calls.log" || true)" -eq 0 ]
}

@test "workflow changes stay failed when another fix guard also applies" {
  local prompt workflow test_delete changes patch
  prompt=$(fix_prompt "repair this failure")
  workflow=$(fix_add_json .github/workflows/x.yml 'name: check')
  test_delete=$(fix_delete_json tests/test_guard.py)
  changes=$(jq -s '{additions: [.[].additions[]], deletions: [.[].deletions[]]}' \
    <<<"$workflow"$'\n'"$test_delete")
  patch=$'diff --git a/.github/workflows/x.yml b/.github/workflows/x.yml\nnew file mode 100644\n--- /dev/null\n+++ b/.github/workflows/x.yml\n@@ -0,0 +1 @@\n+name: check\ndiff --git a/tests/test_guard.py b/tests/test_guard.py\ndeleted file mode 100644\n--- a/tests/test_guard.py\n+++ /dev/null\n@@ -1 +0,0 @@\n-test\n'
  set_fix_outputs "$changes" "$patch"
  export STUB_CONTENTS_404=1
  run --separate-stderr dispatch fix qwen-code dryvist/nix-ai feature/ci-fix "$FIX_SHA" "$prompt"
  [ "$status" -eq 0 ]
  [ "$(jq -r .state <<<"$output")" = failed ]
  [ "$(jq -r .reason <<<"$output")" = 'guard: test deletion' ]
  [ "$(jq -r .output <<<"$output")" != "$patch" ]
  [ "$(grep -c 'POST https://api.github.com/graphql' "$STUB_DIR/calls.log" || true)" -eq 0 ]
}

@test "dispatcher .github guard returns a leak-scanned patch-ready diff" {
  local prompt json patch
  prompt=$(fix_prompt "repair this failure")
  patch=$'diff --git a/.github/CODEOWNERS b/.github/CODEOWNERS\nnew file mode 100644\n--- /dev/null\n+++ b/.github/CODEOWNERS\n@@ -0,0 +1 @@\n+example\n'
  for json in \
    "$(fix_add_json .github/CODEOWNERS 'example')" \
    "$(fix_delete_json .github/PULL_REQUEST_TEMPLATE.md)" \
    "$(fix_delete_json .github/workflows/check.yml)"; do
    set_fix_outputs "$json" "$patch"
    export STUB_CONTENTS_404=1
    run --separate-stderr dispatch fix qwen-code dryvist/nix-ai feature/ci-fix "$FIX_SHA" "$prompt"
    [ "$status" -eq 0 ]
    [ "$(jq -r .state <<<"$output")" = patch-ready ]
    [ "$(jq -r .reason <<<"$output")" = 'workflow paths need a trusted publisher' ]
    [ "$(jq -r .output <<<"$output")" = "${patch%$'\n'}" ]
    [ "$(grep -c 'POST https://api.github.com/graphql' "$STUB_DIR/calls.log" || true)" -eq 0 ]
    [ "$(grep -c 'POST https://api.github.com/repos/dryvist/nix-ai/git/refs' "$STUB_DIR/calls.log" || true)" -eq 0 ]
    [ "$(grep -c 'POST https://api.github.com/repos/dryvist/nix-ai/pulls' "$STUB_DIR/calls.log" || true)" -eq 0 ]
    rm -rf "$STUB_DIR/fix"
  done
}

@test "fix rejects new suppression forms and base files larger than the contents API limit" {
  local prompt json job state status_json attempts
  prompt=$(fix_prompt "repair this failure")
  export STUB_CONTENTS_404=1
  for json in \
    "$(fix_add_json src/fix.py 'value = 1  #   type: ignore[assignment]')" \
    "$(fix_add_json src/fix.sh 'set +e')" \
    "$(fix_add_json src/fix.sh 'command || exit 0')" \
    "$(fix_add_json tests/test_fix.py '@pytest.mark.skip')" \
    "$(fix_add_json tests/test_fix.py 'pytest.mark.xfail')"; do
    set_fix_outputs "$json"
    run --separate-stderr dispatch fix qwen-code dryvist/nix-ai feature/ci-fix "$FIX_SHA" "$prompt"
    [ "$status" -eq 0 ]
    job=$(jq -r .job <<<"$output")
    state=running attempts=0
    while [ "$state" = running ] && [ "$attempts" -lt 300 ]; do
      sleep 0.1
      status_json=$(dispatch status "$job")
      state=$(jq -r .state <<<"$status_json")
      attempts=$((attempts + 1))
    done
    [ "$state" = failed ]
    [ "$(jq -r .reason <<<"$status_json")" = 'guard: suppression line' ]
    [ "$(grep -c 'POST https://api.github.com/graphql' "$STUB_DIR/calls.log" || true)" -eq 0 ]
    rm -rf "$STUB_DIR/fix"
  done

  unset STUB_CONTENTS_404
  export STUB_BASE_TOO_LARGE=1
  set_fix_outputs "$(fix_add_json src/fix.txt 'change')"
  run --separate-stderr dispatch fix qwen-code dryvist/nix-ai feature/ci-fix "$FIX_SHA" "$prompt"
  [ "$status" -eq 0 ]
  job=$(jq -r .job <<<"$output")
  state=running attempts=0
  while [ "$state" = running ] && [ "$attempts" -lt 300 ]; do
    sleep 0.1
    status_json=$(dispatch status "$job")
    state=$(jq -r .state <<<"$status_json")
    attempts=$((attempts + 1))
  done
  [ "$state" = failed ]
  [ "$(jq -r .reason <<<"$status_json")" = 'guard: base file too large' ]
  [ "$(grep -c 'POST https://api.github.com/graphql' "$STUB_DIR/calls.log" || true)" -eq 0 ]
}

@test "the entrypoint preserves a failed tool exit and skips publication" {
  : "${ENTRYPOINT:?set ENTRYPOINT to scripts/entrypoint.sh}"
  local home="$BATS_TEST_TMPDIR/failed-tool-home" tools="$BATS_TEST_TMPDIR/failed-tool-tools"
  mkdir -p "$home" "$tools"
  printf '%s\n' '{"qwen-code-qwencloud":{"env":[],"trackerAccess":false}}' >"$home/.agent-profiles.json"
  bash_stub "$tools/id" <<'SH'
echo 1000
SH
  bash_stub "$tools/qwen" <<'SH'
exit 37
SH
  run env -i PATH="$tools:$PATH" HOME="$home" AGENT_SANDBOX=1 \
    AGENT_ROUTER_KEY=router-test-value AGENT_ROUTER_BASE_URL=http://router.example.test/v1 \
    AGENT_MODEL=qwencloud-fast AGENT_TOOL=qwen-code-qwencloud \
    AGENT_PROMPT='Review this change' bash -euo pipefail "$ENTRYPOINT"
  [ "$status" -eq 37 ]
  [[ $output == *"exited with status 37; refusing to publish"* ]]
}

@test "Cursor batch uses print stream-json output, force mode, and preserves tool failure" {
  : "${ENTRYPOINT:?set ENTRYPOINT to scripts/entrypoint.sh}"
  local home="$BATS_TEST_TMPDIR/cursor-batch-home" tools="$BATS_TEST_TMPDIR/cursor-batch-tools"
  mkdir -p "$home" "$tools"
  printf '%s\n' '{"cursor-agent":{"batchCapable":true,"env":["CURSOR_API_KEY"],"ttyLogin":true}}' \
    >"$home/.agent-profiles.json"
  printf '%s\n' 'CURSOR_API_KEY=cursor-test-value' >"$home/.agent-env"
  bash_stub "$tools/id" <<'SH'
echo 1000
SH
  bash_stub "$tools/cursor-agent" <<'SH'
printf '%s\n' "$@" >"$STUB_DIR/cursor-agent-argv"
echo 'ERROR cursor request failed' >&2
exit 37
SH
  run --separate-stderr env -i PATH="$tools:$PATH" HOME="$home" STUB_DIR="$STUB_DIR" \
    AGENT_SANDBOX=1 AGENT_TOOL=cursor-agent AGENT_PROFILE=cursor-agent \
    AGENT_PROMPT='Review this change' bash -euo pipefail "$ENTRYPOINT"
  [ "$status" -eq 37 ]
  [ "$(cat "$STUB_DIR/cursor-agent-argv")" = $'--print\n--output-format\nstream-json\n--force\nReview this change' ]
  [[ $stderr == *'ERROR cursor request failed'* ]]
  [[ $stderr == *'cursor-agent exited with status 37; refusing to publish.'* ]]
}

@test "stream_answer prints progress, passes errors and plain lines through, and preserves agent status" {
  : "${ENTRYPOINT:?set ENTRYPOINT to scripts/entrypoint.sh}"
  source <(sed -n '/^stream_answer() {/,/^}/p' "$ENTRYPOINT")
  local answer agent_status
  answer=$(printf '%s\n' '{"type":"system"}' '{"type":"assistant"}' \
    '{"type":"result","result":"done"}' 'not json' '429' \
    '{"type":"result","is_error":true,"error":{"message":"429 rate limit"}}' | stream_answer)
  [ "$answer" = $'..\ndone\nnot json\n429\n\n{"type":"result","is_error":true,"error":{"message":"429 rate limit"}}' ]
  if bash -c 'exit 37' | stream_answer; then
    agent_status=${PIPESTATUS[0]}
  else
    agent_status=${PIPESTATUS[0]}
  fi
  [ "$agent_status" -eq 37 ]
}

@test "Cursor batch exits 65 with the OpenBao path when its key is empty" {
  : "${ENTRYPOINT:?set ENTRYPOINT to scripts/entrypoint.sh}"
  local home="$BATS_TEST_TMPDIR/cursor-empty-home" tools="$BATS_TEST_TMPDIR/cursor-empty-tools"
  mkdir -p "$home" "$tools"
  printf '%s\n' '{"cursor-agent":{"batchCapable":true,"env":["CURSOR_API_KEY"],"ttyLogin":true}}' \
    >"$home/.agent-profiles.json"
  printf '%s\n' 'CURSOR_API_KEY=' >"$home/.agent-env"
  bash_stub "$tools/id" <<'SH'
echo 1000
SH
  bash_stub "$tools/cursor-agent" <<'SH'
printf '%s\n' "$@" >"$STUB_DIR/cursor-agent-argv"
SH
  run --separate-stderr env -i PATH="$tools:$PATH" HOME="$home" STUB_DIR="$STUB_DIR" \
    AGENT_SANDBOX=1 AGENT_TOOL=cursor-agent AGENT_PROFILE=cursor-agent \
    AGENT_PROMPT='Review this change' bash -euo pipefail "$ENTRYPOINT"
  [ "$status" -eq 65 ]
  [ "$stderr" = 'agent-entrypoint: CURSOR_API_KEY is missing; set it in OpenBao secrets-external/data/ai/saas/cursor.' ]
  [ ! -e "$STUB_DIR/cursor-agent-argv" ]
}

@test "Codex entrypoint closes stdin and requires a nonempty final message" {
  : "${ENTRYPOINT:?set ENTRYPOINT to scripts/entrypoint.sh}"
  local home="$BATS_TEST_TMPDIR/codex-output-home" tools="$BATS_TEST_TMPDIR/codex-output-tools" output_file
  mkdir -p "$home" "$tools"
  bash_stub "$tools/id" <<'SH'
echo 1000
SH
  bash_stub "$tools/codex" <<'SH'
printf '%s\n' "$@" >"$STUB_DIR/codex-argv"
output_file=""
while [ "$#" -gt 0 ]; do
  if [ "$1" = -o ]; then
    output_file="$2"
    shift 2
  else
    shift
  fi
done
[ -n "$output_file" ] || exit 98
printf '%s\n' "$output_file" >"$STUB_DIR/codex-output-file"
if IFS= read -r inherited_stdin; then printf '%s\n' "$inherited_stdin" >"$STUB_DIR/codex-stdin"; fi
if [ "${STUB_CODEX_EMPTY:-}" = 1 ]; then : >"$output_file"; else printf '%s\n' 'Codex final result' >"$output_file"; fi
exit "${STUB_CODEX_EXIT:-0}"
SH

  run bash -c 'printf "%s\n" should-not-reach-codex | env -i PATH="$1" HOME="$2" STUB_DIR="$3" AGENT_SANDBOX=1 AGENT_TOOL=codex AGENT_PROMPT="Review this change" bash -euo pipefail "$4"' \
    _ "$tools:$PATH" "$home" "$STUB_DIR" "$ENTRYPOINT"
  [ "$status" -eq 0 ]
  [ ! -s "$STUB_DIR/codex-stdin" ]
  grep -qx -- -o "$STUB_DIR/codex-argv"
  grep -qx -- 'Review this change' "$STUB_DIR/codex-argv"
  output_file=$(cat "$STUB_DIR/codex-output-file")
  case "$output_file" in "$home"/.codex/sessions/last-message.*) ;; *) false ;; esac
  [ "$(cat "$output_file")" = 'Codex final result' ]
  [[ $output == *'Codex final result'* ]]

  run bash -c 'printf "%s\n" should-not-reach-codex | env -i PATH="$1" HOME="$2" STUB_DIR="$3" AGENT_SANDBOX=1 AGENT_TOOL=codex AGENT_PROMPT="Review this change" STUB_CODEX_EXIT=37 bash -euo pipefail "$4"' \
    _ "$tools:$PATH" "$home" "$STUB_DIR" "$ENTRYPOINT"
  [ "$status" -eq 37 ]
  [[ $output == *'codex exited with status 37; refusing to publish.'* ]]

  run bash -c 'printf "%s\n" should-not-reach-codex | env -i PATH="$1" HOME="$2" STUB_DIR="$3" AGENT_SANDBOX=1 AGENT_TOOL=codex AGENT_PROMPT="Review this change" STUB_CODEX_EMPTY=1 bash -euo pipefail "$4"' \
    _ "$tools:$PATH" "$home" "$STUB_DIR" "$ENTRYPOINT"
  [ "$status" -eq 1 ]
  [[ $output == *'codex returned an empty final message; refusing to publish.'* ]]
}

@test "codex-local talks only to the router with the key of its job" {
  : "${ENTRYPOINT:?set ENTRYPOINT to scripts/entrypoint.sh}"
  local home="$BATS_TEST_TMPDIR/codex-local-home" tools="$BATS_TEST_TMPDIR/codex-local-tools"
  mkdir -p "$home" "$tools"
  printf '%s\n' '{"codex-local":{"env":[],"trackerAccess":false}}' >"$home/.agent-profiles.json"
  bash_stub "$tools/id" <<'SH'
echo 1000
SH
  bash_stub "$tools/codex" <<'SH'
test "$AGENT_ROUTER_KEY" = router-test-key || exit 97
printf '%s\n' "$@" >"$STUB_DIR/codex-local-argv"
while [ "$1" != -o ]; do shift; done
echo done >"$2"
SH
  run env -i PATH="$tools:$PATH" HOME="$home" STUB_DIR="$STUB_DIR" AGENT_SANDBOX=1 \
    AGENT_TOOL=codex-local AGENT_PROMPT='route this' bash -euo pipefail "$ENTRYPOINT"
  [ "$status" -eq 64 ]
  [[ $output == *"requires router base URL and key"* ]]
  [ ! -e "$STUB_DIR/codex-local-argv" ]

  printf '%s\n' 'AGENT_ROUTER_BASE_URL=https://router.test/v1' \
    'AGENT_ROUTER_KEY=router-test-key' >"$home/.agent-env"
  run env -i PATH="$tools:$PATH" HOME="$home" STUB_DIR="$STUB_DIR" AGENT_SANDBOX=1 \
    AGENT_TOOL=codex-local AGENT_PROMPT='route this' bash -euo pipefail "$ENTRYPOINT"
  [ "$status" -eq 0 ]
  grep -qx -- medium "$STUB_DIR/codex-local-argv"
  grep -qx -- 'model_provider=agent-router' "$STUB_DIR/codex-local-argv"
  grep -qx -- 'model_providers.agent-router.base_url="https://router.test/v1"' "$STUB_DIR/codex-local-argv"
  ! grep -q router-test-key "$STUB_DIR/codex-local-argv" || false
  ! grep -q model_context_window "$STUB_DIR/codex-local-argv" || false

  for tokens in 4096 0 4k; do
    run env -i PATH="$tools:$PATH" HOME="$home" STUB_DIR="$STUB_DIR" AGENT_SANDBOX=1 \
      AGENT_ROUTER_BASE_URL=https://router.test/v1 AGENT_ROUTER_KEY=router-test-key \
      AGENT_OPENCODE_CONTEXT_TOKENS="$tokens" \
      AGENT_TOOL=codex-local AGENT_PROMPT='route this' bash -euo pipefail "$ENTRYPOINT"
    [ "$status" -eq 0 ]
    if [ "$tokens" = 4096 ]; then
      grep -qx -- 'model_context_window=4096' "$STUB_DIR/codex-local-argv"
    else
      ! grep -q model_context_window "$STUB_DIR/codex-local-argv" || false
    fi
  done
}

@test "every opencode run prints its own logs so a failed run names its cause" {
  : "${ENTRYPOINT:?set ENTRYPOINT to scripts/entrypoint.sh}"
  entrypoint="$ENTRYPOINT"
  runs=$(grep -c 'opencode run ' "$entrypoint")
  [ "$runs" -ge 1 ]
  [ "$(grep -c 'opencode run --auto --print-logs --log-level warn' "$entrypoint")" -eq "$runs" ]
}

@test "a failed job keeps its changes as a patch and one record line" {
  local id patch
  printf '%s\n' 'diff --git a/x.txt b/x.txt' '--- a/x.txt' '+++ b/x.txt' '@@ -1 +1,2 @@' ' keep' '+added' \
    'diff --git a/new.txt b/new.txt' '--- /dev/null' '+++ b/new.txt' '@@ -0,0 +1 @@' '+fresh' >"$STUB_DIR/work.diff"
  export STUB_WORK_DIFF="$STUB_DIR/work.diff" STUB_EXIT=1
  run --separate-stderr dispatch start qwen-code dryvist/nix-ai "do the thing"
  [ "$status" -eq 0 ]
  [ "$(jq -r .state <<<"$output")" = failed ]
  id=$(jq -r .job <<<"$output")
  [ "$(jq -c .changes <<<"$output")" = "{\"files\":2,\"lines\":2,\"patch\":\"$id-1.patch\"}" ]
  patch="$AGENT_DISPATCH_STATE_DIR/patches/$id-1.patch"
  cmp "$patch" "$STUB_DIR/work.diff"
  [ "$(stat -c %a "$patch")" = 600 ]
  [ "$(grep -c '' "$AGENT_DISPATCH_STATE_DIR/jobs.jsonl")" -eq 1 ]
  [ "$(jq -r '[.job, .state, .changes.files, has("output")] | @tsv' "$AGENT_DISPATCH_STATE_DIR/jobs.jsonl")" = \
    "$id"$'\t'"failed"$'\t'"2"$'\t'"false" ]
  no_secret_on_a_command_line
}

@test "status returns the patch of a trusted-local job only after both secret checks" {
  local dispatcher tool profile text leak patch reason
  dispatcher=$(make_dispatcher '{"qwen-code-local":{"env":[],"routerKeyField":"QWEN_CODE_ROUTER_KEY","batchCapable":true},"qwen-code-qwencloud":{"env":[],"routerKeyField":"QWEN_CODE_ROUTER_KEY","batchCapable":true}}')
  while IFS='|' read -r tool profile text leak patch reason; do
    printf '%s\n' 'diff --git a/x.txt b/x.txt' "+$text" >"$STUB_DIR/work.diff"
    export STUB_WORK_DIFF="$STUB_DIR/work.diff" STUB_GITLEAKS_FAIL="$leak"
    # shellcheck disable=SC2086 # an empty profile is no argument
    run --separate-stderr "$dispatcher" start $profile "$tool" dryvist/nix-ai "do the thing"
    [ "$(jq -r .state <<<"$output")" = succeeded ]
    run --separate-stderr "$dispatcher" status "$(jq -r .job <<<"$output")"
    [ "$(jq -r .reason <<<"$output")" = "$reason" ]
    if [ "$patch" = yes ]; then
      [ "$(jq -r .patch <<<"$output")" = "$(cat "$STUB_DIR/work.diff")" ]
    else
      [ "$(jq -r .patch <<<"$output")" = "" ]
    fi
  done <<'CASES'
qwen-code-local|--profile trusted-local|plain text||yes|
qwen-code-local|--profile trusted-local|plain text|1|no|guard: the secret check refused the patch
qwen-code-local|--profile trusted-local|ghs_minted_secret||no|guard: the secret check refused the patch
qwen-code-local|--profile trusted-local|qwen-code-router-secret-value||no|guard: the secret check refused the patch
qwen-code-qwencloud||plain text||no|
CASES
}

@test "no changes leaves no patch; an unreadable work tree is recorded as unknown" {
  local id
  run --separate-stderr dispatch start qwen-code dryvist/nix-ai "do the thing"
  id=$(jq -r .job <<<"$output")
  [ "$(jq -c .changes <<<"$output")" = '{"files":0,"lines":0,"patch":""}' ]
  [ ! -e "$AGENT_DISPATCH_STATE_DIR/patches/$id-1.patch" ]

  export STUB_WORK_FAIL=1 STUB_EXIT=1
  run --separate-stderr dispatch start qwen-code dryvist/nix-ai "do the thing"
  id=$(jq -r .job <<<"$output")
  [ "$(jq -c .changes <<<"$output")" = '{"unknown":true}' ]
  [ ! -e "$AGENT_DISPATCH_STATE_DIR/patches/$id-1.patch" ]
}

@test "a patch over the size cap is dropped and flagged; old patches are pruned on their own clock" {
  local id
  printf '%s\n' 'diff --git a/x.txt b/x.txt' '+0123456789012345678901234567890123456789' >"$STUB_DIR/work.diff"
  export STUB_WORK_DIFF="$STUB_DIR/work.diff" AGENT_PATCH_MAX_BYTES=40
  run --separate-stderr dispatch start qwen-code dryvist/nix-ai "do the thing"
  id=$(jq -r .job <<<"$output")
  jq -e '.changes.over_cap == true and ((.changes.patch // "") == "")' <<<"$output"
  [ ! -e "$AGENT_DISPATCH_STATE_DIR/patches/$id-1.patch" ]

  unset AGENT_PATCH_MAX_BYTES
  run --separate-stderr dispatch start qwen-code dryvist/nix-ai "do the thing"
  id=$(jq -r .job <<<"$output")
  [ -f "$AGENT_DISPATCH_STATE_DIR/patches/$id-1.patch" ]
  AGENT_DISPATCH_RETENTION=0 dispatch refresh >/dev/null
  [ ! -d "$AGENT_DISPATCH_STATE_DIR/$id" ]
  [ -f "$AGENT_DISPATCH_STATE_DIR/patches/$id-1.patch" ]
  AGENT_PATCH_RETENTION=0 dispatch refresh >/dev/null
  [ ! -e "$AGENT_DISPATCH_STATE_DIR/patches/$id-1.patch" ]
}

@test "Qwen Cloud receives a validated caller-selected model alias only" {
  local dispatcher
  dispatcher=$(make_dispatcher '{"qwen-code-qwencloud":{"env":[],"routerKeyField":"QWEN_CODE_ROUTER_KEY","batchCapable":true}}')
  run --separate-stderr env AGENT_MODEL=qwencloud-max "$dispatcher" start qwen-code-qwencloud dryvist/nix-ai "do the thing"
  [ "$status" -eq 0 ]
  create_args 1
  has_pair -e AGENT_PROFILE=qwen-code-qwencloud
  has_pair -e AGENT_MODEL=qwencloud-max

  run --separate-stderr env AGENT_MODEL='not a model' "$dispatcher" start qwen-code-qwencloud dryvist/nix-ai "do the thing"
  [ "$status" -eq 0 ]
  create_args 2
  if has_pair -e 'AGENT_MODEL=not a model'; then
    echo 'invalid AGENT_MODEL reached the container' >&2
    return 1
  fi
}

@test "qwen-code remains a functional alias of the canonical Qwen Cloud profile" {
  local dispatcher
  dispatcher=$(make_dispatcher '{"qwen-code-qwencloud":{"env":[],"routerKeyField":"QWEN_CODE_ROUTER_KEY","batchCapable":true}}')
  run --separate-stderr env AGENT_MODEL=qwencloud-balanced "$dispatcher" start qwen-code dryvist/nix-ai "do the thing"
  [ "$status" -eq 0 ]
  create_args 1
  has_pair -e AGENT_PROFILE=qwen-code-qwencloud
  has_pair -e AGENT_MODEL=qwencloud-balanced
}

@test "opencode-qwen remains a functional alias of the canonical Qwen Cloud profile" {
  local dispatcher
  dispatcher=$(make_dispatcher '{"opencode-qwencloud":{"env":[],"routerKeyField":"OPENCODE_ROUTER_KEY","batchCapable":true}}')
  run --separate-stderr env AGENT_MODEL=qwencloud-balanced "$dispatcher" start opencode-qwen dryvist/nix-ai "do the thing"
  [ "$status" -eq 0 ]
  create_args 1
  has_pair -e AGENT_PROFILE=opencode-qwencloud
  has_pair -e AGENT_MODEL=qwencloud-balanced
}

@test "trusted-local is refused for a Qwen Cloud tool" {
  local dispatcher
  dispatcher=$(make_dispatcher '{"qwen-code-qwencloud":{"env":[],"routerKeyField":"QWEN_CODE_ROUTER_KEY","batchCapable":true}}')
  run --separate-stderr "$dispatcher" start --profile trusted-local qwen-code-qwencloud dryvist/nix-ai "do the thing"
  [ "$status" -eq 64 ]
  [[ $stderr == *"trusted-local profile requires a -local tool"* ]]
  [ ! -e "$AGENT_DISPATCH_STATE_DIR" ]
}

@test "an untrusted Qwen Cloud tool refuses a private repository" {
  local dispatcher
  dispatcher=$(make_dispatcher '{"opencode-qwencloud":{"env":[],"routerKeyField":"OPENCODE_ROUTER_KEY","batchCapable":true}}')
  export STUB_REPO_PRIVATE=1
  run --separate-stderr "$dispatcher" start opencode-qwencloud dryvist/nix-ai "do the thing"
  [ "$status" -eq 1 ]
  [ "$(jq -r .reason <<<"$output")" = "private repository refused: exact host private-repository allowlist required: dryvist/nix-ai" ]
  grep -q 'DELETE https://api.github.com/installation/token' "$STUB_DIR/calls.log"
  ! grep -q '^docker create' "$STUB_DIR/argv.log"
}

@test "trusted-local qwen-code-local refuses private access without an exact host allowlist" {
  local dispatcher
  dispatcher=$(make_dispatcher '{"qwen-code-local":{"env":[],"routerKeyField":"QWEN_CODE_ROUTER_KEY","batchCapable":true}}')
  export STUB_REPO_PRIVATE=1
  run --separate-stderr "$dispatcher" start --profile trusted-local qwen-code-local dryvist/nix-ai "do the thing"
  [ "$status" -eq 1 ]
  [ "$(jq -r .reason <<<"$output")" = "private repository refused: exact host private-repository allowlist required: dryvist/nix-ai" ]
  grep -q 'GET https://api.github.com/repos/dryvist/nix-ai' "$STUB_DIR/calls.log"
  [ "$(grep -c 'GET https://api.github.com/repos/dryvist/nix-ai/properties/values' "$STUB_DIR/calls.log" || true)" -eq 0 ]
  grep -q 'DELETE https://api.github.com/installation/token' "$STUB_DIR/calls.log"
  ! grep -q '^docker create' "$STUB_DIR/argv.log"
}

@test "trusted-local qwen-code-local allows an exact private-repository allowlist entry" {
  local dispatcher
  dispatcher=$(make_dispatcher '{"qwen-code-local":{"env":[],"routerKeyField":"QWEN_CODE_ROUTER_KEY","batchCapable":true}}')
  export STUB_REPO_PRIVATE=1
  export AGENT_PRIVATE_REPO_ALLOWLIST=dryvist/nix-ai
  run --separate-stderr "$dispatcher" start --profile trusted-local qwen-code-local dryvist/nix-ai "do the thing"
  [ "$status" -eq 0 ]
  grep -q '^docker create' "$STUB_DIR/argv.log"
}

@test "trusted-local qwen-code-local refuses a malformed private-repository allowlist" {
  local dispatcher
  dispatcher=$(make_dispatcher '{"qwen-code-local":{"env":[],"routerKeyField":"QWEN_CODE_ROUTER_KEY","batchCapable":true}}')
  export STUB_REPO_PRIVATE=1
  export AGENT_PRIVATE_REPO_ALLOWLIST='dryvist/nix-ai,not a repo'
  run --separate-stderr "$dispatcher" start --profile trusted-local qwen-code-local dryvist/nix-ai "do the thing"
  [ "$status" -eq 1 ]
  [ "$(jq -r .reason <<<"$output")" = "private repository refused: exact host private-repository allowlist required: dryvist/nix-ai" ]
  ! grep -q '^docker create' "$STUB_DIR/argv.log"
}
