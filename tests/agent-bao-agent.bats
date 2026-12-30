#!/usr/bin/env bats

bats_require_minimum_version 1.5.0

teardown() {
  if [ -n "${BAO_SERVER_PID:-}" ]; then
    kill "$BAO_SERVER_PID" 2>/dev/null || true
    wait "$BAO_SERVER_PID" 2>/dev/null || true
  fi
}

bash_stub() {
  { printf '#!%s\n' "$BASH"; cat; } >"$1"
  chmod +x "$1"
}

@test "entrypoint selects the ZCode AppRole config for start and fix" {
  : "${ENTRYPOINT:?set ENTRYPOINT to scripts/entrypoint.sh}"
  local home="$BATS_TEST_TMPDIR/zcode-home" tools="$BATS_TEST_TMPDIR/zcode-bin"
  local auth_dir="$BATS_TEST_TMPDIR/zcode-auth" mode expected_config
  mkdir -p "$home" "$tools" "$auth_dir"
  printf '%s\n' '{"zcode":{"env":[],"trackerAccess":false}}' >"$home/.agent-profiles.json"
  bash_stub "$tools/id" <<'SH'
echo 1000
SH
  bash_stub "$tools/bao" <<'SH'
set -euo pipefail
test "$1" = agent
test "$2" = "-config=/etc/openbao-agent/${EXPECTED_CONFIG}.hcl"
test -z "${SANDBOX_ROLE_ID:-}"
test -z "${SANDBOX_WRAPPED_SECRET_ID:-}"
test "${BAO_ADDR}" = https://bao.test
test "$(cat "$STUB_AUTH_DIR/role-id")" = role-id-test
test "$(cat "$STUB_AUTH_DIR/wrapped-secret-id")" = wrapped-secret-id-test
test "$(ls -l "$STUB_AUTH_DIR/role-id" | cut -c2-10)" = rw-------
test "$(ls -l "$STUB_AUTH_DIR/wrapped-secret-id" | cut -c2-10)" = rw-------
printf '%s\n' "$2" >>"$STUB_DIR/configs"
SH
  for mode in start fix research; do
    if [ "$mode" = start ]; then expected_config=write-zcode; else expected_config=read-zcode; fi
    run env -i PATH="$tools:$PATH" HOME="$home" STUB_DIR="$BATS_TEST_TMPDIR" \
      STUB_AUTH_DIR="$auth_dir" AGENT_SANDBOX=1 AGENT_DISPATCHED_JOB=1 \
      AGENT_TOOL=zcode AGENT_PROFILE=zcode AGENT_MODE="${mode/research/start}" \
      AGENT_RESEARCH="$([ "$mode" != research ] || echo 1)" \
      AGENT_PROMPT='Inspect the repository' BAO_ADDR=https://bao.test \
      SANDBOX_ROLE_ID=role-id-test SANDBOX_WRAPPED_SECRET_ID=wrapped-secret-id-test \
      AGENT_OPENBAO_AUTH_DIR="$auth_dir" EXPECTED_CONFIG="$expected_config" \
      AGENT_BRANCH=task AGENT_REPO=example/repo \
      AGENT_EXPECTED_SHA=0000000000000000000000000000000000000000 \
      bash -euo pipefail "$ENTRYPOINT"
    [ "$status" -eq 0 ]
    [ ! -e "$auth_dir/role-id" ]
    [ ! -e "$auth_dir/wrapped-secret-id" ]
  done
  [ "$(wc -l <"$BATS_TEST_TMPDIR/configs" | tr -d ' ')" = 3 ]
}

@test "ZCode Agent templates render the subscription and tracker-free MCP config" {
  local config template
  for config in read-zcode write-zcode; do
    template="templates/bao-agent/${config}.hcl"
    grep -Fq 'auth/approle/role/sandbox-zcode-' "$template"
    grep -Fq 'templates/zai-key.ctmpl' "$template"
    grep -Fq 'templates/zcode-mcp-public.ctmpl' "$template"
  done
  grep -Fq 'ext-ai/data/zai/main/rw' templates/bao-agent/zai-key.ctmpl
  grep -Fq '.Data.data.ZAI_API_KEY' templates/bao-agent/zai-key.ctmpl
  grep -Fq '"mcp":{"servers":{}}' templates/bao-agent/zcode-mcp-public.ctmpl
  grep -Fq 'secret/data/apps/sandbox-agent' templates/bao-agent/zcode-mcp.ctmpl
}

@test "research flag limits ZCode tools and ordinary starts keep them" {
  : "${ENTRYPOINT:?set ENTRYPOINT to scripts/entrypoint.sh}"
  local home="$BATS_TEST_TMPDIR/research-home" tools="$BATS_TEST_TMPDIR/research-bin"
  mkdir -p "$home" "$tools"
  printf '%s\n' '{"zcode":{"env":[],"trackerAccess":false}}' >"$home/.agent-profiles.json"
  bash_stub "$tools/id" <<'SH'
echo 1000
SH
  git init -q "$home/work/repo"
  git -C "$home/work/repo" -c user.name=test -c user.email=test@example.com commit -q --allow-empty -m "test: initial"
  bash_stub "$tools/zcode-configure-key" <<'SH'
exit 0
SH
  bash_stub "$tools/zcode" <<'SH'
printf '%s\n' "$@" >"$HOME/zcode-args-$AGENT_RUN_ID"
printf 'Research answer\n'
SH
  run env -i PATH="$tools:$PATH" HOME="$home" AGENT_SANDBOX=1 \
    AGENT_TOOL=zcode AGENT_MODE=start AGENT_RESEARCH=1 AGENT_RUN_ID=research \
    AGENT_REPO=example/repo AGENT_PROMPT=Research ZAI_API_KEY=fixture-key \
    bash -euo pipefail "$ENTRYPOINT"
  [ "$status" -eq 0 ]
  [ "${lines[-1]}" = "Research answer" ]
  grep -Fxq -- '--disallowed-tools' "$home/zcode-args-research"
  grep -Fxq -- 'Bash Read Grep Glob Edit Write Agent Task Skill js CreateSession ForkSession SendToSession CreateWorkflow AmendWorkflow SaveWorkflow EvalWorkflowSnippet FillWorkflowHole CronCreate CronDelete CronPauseSelf CronUpdate DeferredToolCall EnterPlanMode ExitPlanMode InterruptSession OpenSession ReadTopicResource RenameSession ResolveWorkflowQuestion RespondToCoordinator ResumeWorkflowRun SendMessage SetSessionArchived SetSessionPinned SuggestPluginInstall TaskStop TodoWrite OffPeakCreate escalate submit_result' \
    "$home/zcode-args-research"

  run env -i PATH="$tools:$PATH" HOME="$home" AGENT_SANDBOX=1 \
    AGENT_TOOL=zcode AGENT_MODE=start AGENT_RUN_ID=ordinary AGENT_REPO=example/repo \
    AGENT_PROMPT=Research ZAI_API_KEY=fixture-key bash -euo pipefail "$ENTRYPOINT"
  [ "$status" -eq 0 ]
  [ "$(cat "$home/zcode-args-ordinary")" = $'--prompt\nResearch\n--mode\nyolo' ]
}

@test "entrypoint selects the OpenCode local router key field from its profile" {
  : "${ENTRYPOINT:?set ENTRYPOINT to scripts/entrypoint.sh}"
  local home="$BATS_TEST_TMPDIR/local-key-home" tools="$BATS_TEST_TMPDIR/local-key-bin"
  local auth_dir="$BATS_TEST_TMPDIR/local-key-auth"
  mkdir -p "$home" "$tools" "$auth_dir"
  cp "$BATS_TEST_DIRNAME/fixtures/opencode-local-profiles.json" "$home/.agent-profiles.json"
  bash_stub "$tools/id" <<'SH'
echo 1000
SH
  bash_stub "$tools/bao" <<'SH'
test "$1" = agent
test "${AGENT_SANDBOX_ROUTER_KEY_FIELD}" = sandbox_agent_local_router_llm_router_key
SH
  run env -i PATH="$tools:$PATH" HOME="$home" AGENT_SANDBOX=1 AGENT_DISPATCHED_JOB=1 \
    AGENT_TOOL=opencode-local AGENT_MODE=start AGENT_PROMPT='route locally' BAO_ADDR=https://bao.test \
    SANDBOX_ROLE_ID=role-id-test SANDBOX_WRAPPED_SECRET_ID=wrapped-secret-id-test \
    AGENT_OPENBAO_AUTH_DIR="$auth_dir" bash -euo pipefail "$ENTRYPOINT"
  [ "$status" -eq 0 ]
  [ ! -e "$auth_dir/role-id" ]
  [ ! -e "$auth_dir/wrapped-secret-id" ]
}

@test "entrypoint selects the Qwen Cloud OpenCode profile and aliases" {
  : "${ENTRYPOINT:?set ENTRYPOINT to scripts/entrypoint.sh}"
  local home="$BATS_TEST_TMPDIR/opencode-qwen-home" tools="$BATS_TEST_TMPDIR/opencode-qwen-bin"
  local auth_dir="$BATS_TEST_TMPDIR/opencode-qwen-auth" mode expected_config profile
  mkdir -p "$home" "$tools" "$auth_dir"
  printf '%s\n' \
    '{"opencode-qwencloud":{"env":[],"routerKeyField":"OPENCODE_ROUTER_KEY","sandboxRouterKeyField":"sandbox_agent_router_llm_router_key"},"opencode-qwen":{"env":[],"routerKeyField":"OPENCODE_ROUTER_KEY","sandboxRouterKeyField":"sandbox_agent_router_llm_router_key"}}' \
    >"$home/.agent-profiles.json"
  bash_stub "$tools/id" <<'SH'
echo 1000
SH
  bash_stub "$tools/bao" <<'SH'
set -euo pipefail
test "$1" = agent
test "$2" = "-config=/etc/openbao-agent/${EXPECTED_CONFIG}.hcl"
test "${AGENT_SANDBOX_ROUTER_KEY_FIELD}" = sandbox_agent_router_llm_router_key
SH
  for profile in opencode-qwencloud opencode-qwen; do
    for mode in start fix; do
      if [ "$mode" = fix ]; then
        expected_config=read-opencode
      else
        expected_config=write-opencode
      fi
      run env -i PATH="$tools:$PATH" HOME="$home" AGENT_SANDBOX=1 AGENT_DISPATCHED_JOB=1 \
        AGENT_TOOL=opencode-qwen AGENT_PROFILE="$profile" AGENT_MODE="$mode" \
        AGENT_PROMPT='route Qwen through the router' BAO_ADDR=https://bao.test \
        SANDBOX_ROLE_ID=role-id-test SANDBOX_WRAPPED_SECRET_ID=wrapped-secret-id-test \
        AGENT_OPENBAO_AUTH_DIR="$auth_dir" EXPECTED_CONFIG="$expected_config" \
        AGENT_BRANCH=task AGENT_REPO=example/repo \
        AGENT_EXPECTED_SHA=0000000000000000000000000000000000000000 \
        bash -euo pipefail "$ENTRYPOINT"
      [ "$status" -eq 0 ]
    done
  done
  [ ! -e "$auth_dir/role-id" ]
  [ ! -e "$auth_dir/wrapped-secret-id" ]
}

@test "entrypoint selects Qwen Code Cloud aliases and canonical local router key fields" {
  : "${ENTRYPOINT:?set ENTRYPOINT to scripts/entrypoint.sh}"
  local home="$BATS_TEST_TMPDIR/qwen-home" tools="$BATS_TEST_TMPDIR/qwen-bin"
  local auth_dir="$BATS_TEST_TMPDIR/qwen-auth" tool profile tool_profile expected_field
  mkdir -p "$home" "$tools" "$auth_dir"
  printf '%s\n' \
    '{"qwen-code-qwencloud":{"env":[],"routerKeyField":"QWEN_CODE_ROUTER_KEY","sandboxRouterKeyField":"sandbox_agent_router_llm_router_key"},"qwen-code":{"env":[],"routerKeyField":"QWEN_CODE_ROUTER_KEY","sandboxRouterKeyField":"sandbox_agent_router_llm_router_key"},"qwen-code-local":{"env":[],"routerKeyField":"QWEN_CODE_LOCAL_ROUTER_KEY","sandboxRouterKeyField":"sandbox_agent_local_router_llm_router_key"}}' \
    >"$home/.agent-profiles.json"
  bash_stub "$tools/id" <<'SH'
echo 1000
SH
  bash_stub "$tools/bao" <<'SH'
set -euo pipefail
test "$1" = agent
test "$2" = -config=/etc/openbao-agent/write-qwen.hcl
test "${AGENT_SANDBOX_ROUTER_KEY_FIELD}" = "$EXPECTED_FIELD"
SH
  for tool_profile in \
    qwen-code:qwen-code-qwencloud \
    qwen-code:qwen-code \
    qwen-code-local:qwen-code-local; do
    tool=${tool_profile%%:*}
    profile=${tool_profile#*:}
    if [ "$profile" = qwen-code-local ]; then
      expected_field=sandbox_agent_local_router_llm_router_key
    else
      expected_field=sandbox_agent_router_llm_router_key
    fi
    run env -i PATH="$tools:$PATH" HOME="$home" AGENT_SANDBOX=1 AGENT_DISPATCHED_JOB=1 \
      AGENT_TOOL="$tool" AGENT_PROFILE="$profile" AGENT_MODE=start AGENT_PROMPT='route Qwen' \
      BAO_ADDR=https://bao.test EXPECTED_FIELD="$expected_field" \
      SANDBOX_ROLE_ID=role-id-test SANDBOX_WRAPPED_SECRET_ID=wrapped-secret-id-test \
      AGENT_OPENBAO_AUTH_DIR="$auth_dir" bash -euo pipefail "$ENTRYPOINT"
    [ "$status" -eq 0 ]
  done
  [ ! -e "$auth_dir/role-id" ]
  [ ! -e "$auth_dir/wrapped-secret-id" ]
}

@test "entrypoint selects public configs only for a batch profile without trackers" {
  : "${ENTRYPOINT:?set ENTRYPOINT to scripts/entrypoint.sh}"
  local home="$BATS_TEST_TMPDIR/public-home" tools="$BATS_TEST_TMPDIR/public-bin"
  local auth_dir="$BATS_TEST_TMPDIR/public-auth" mode expected_config
  mkdir -p "$home" "$tools" "$auth_dir"
  printf '%s\n' '{"codex":{"env":[],"trackerAccess":false}}' \
    >"$home/.agent-profiles.json"
  bash_stub "$tools/id" <<'SH'
echo 1000
SH
  bash_stub "$tools/bao" <<'SH'
test "$1" = agent
test "$2" = "-config=/etc/openbao-agent/${EXPECTED_CONFIG}.hcl"
SH
  for mode in start fix; do
    if [ "$mode" = fix ]; then
      expected_config=read-public
    else
      expected_config=write-public
    fi
    run env -i PATH="$tools:$PATH" HOME="$home" AGENT_SANDBOX=1 AGENT_DISPATCHED_JOB=1 \
      AGENT_TOOL=codex AGENT_PROFILE=codex AGENT_MODE="$mode" AGENT_PROMPT='Inspect the repository' \
      BAO_ADDR=https://bao.test SANDBOX_ROLE_ID=role-id-test \
      SANDBOX_WRAPPED_SECRET_ID=wrapped-secret-id-test AGENT_OPENBAO_AUTH_DIR="$auth_dir" \
      EXPECTED_CONFIG="$expected_config" AGENT_REPO=example/repo AGENT_BRANCH=task \
      AGENT_EXPECTED_SHA=0000000000000000000000000000000000000000 \
      bash -euo pipefail "$ENTRYPOINT"
    [ "$status" -eq 0 ]
  done
}

@test "entrypoint selects Cursor configs for start and fix jobs" {
  : "${ENTRYPOINT:?set ENTRYPOINT to scripts/entrypoint.sh}"
  local home="$BATS_TEST_TMPDIR/cursor-home" tools="$BATS_TEST_TMPDIR/cursor-bin"
  local auth_dir="$BATS_TEST_TMPDIR/cursor-auth" mode expected_config
  mkdir -p "$home" "$tools" "$auth_dir"
  printf '%s\n' '{"cursor-agent":{"env":[],"trackerAccess":false}}' \
    >"$home/.agent-profiles.json"
  bash_stub "$tools/id" <<'SH'
echo 1000
SH
  bash_stub "$tools/bao" <<'SH'
test "$1" = agent
test "$2" = "-config=/etc/openbao-agent/${EXPECTED_CONFIG}.hcl"
SH
  for mode in start fix; do
    if [ "$mode" = fix ]; then
      expected_config=read-cursor
    else
      expected_config=write-cursor
    fi
    run env -i PATH="$tools:$PATH" HOME="$home" AGENT_SANDBOX=1 AGENT_DISPATCHED_JOB=1 \
      AGENT_TOOL=cursor-agent AGENT_PROFILE=cursor-agent AGENT_MODE="$mode" AGENT_PROMPT='Inspect the repository' \
      BAO_ADDR=https://bao.test SANDBOX_ROLE_ID=role-id-test \
      SANDBOX_WRAPPED_SECRET_ID=wrapped-secret-id-test AGENT_OPENBAO_AUTH_DIR="$auth_dir" \
      EXPECTED_CONFIG="$expected_config" AGENT_REPO=example/repo AGENT_BRANCH=task \
      AGENT_EXPECTED_SHA=0000000000000000000000000000000000000000 \
      bash -euo pipefail "$ENTRYPOINT"
    [ "$status" -eq 0 ]
  done
  [ ! -e "$auth_dir/role-id" ]
  [ ! -e "$auth_dir/wrapped-secret-id" ]
}

@test "every Agent config uses a wrapping role the dispatcher can mint" {
  local hcl role
  for hcl in templates/bao-agent/*.hcl; do
    [ "$(grep -Ec '^[[:space:]]*secret_id_response_wrapping_path[[:space:]]*=' "$hcl")" -eq 1 ] || {
      echo "expected one wrapping path: $hcl" >&2
      false
    }
    role=$(sed -nE 's/^[[:space:]]*secret_id_response_wrapping_path[[:space:]]*=[[:space:]]*"auth\/approle\/role\/([^/]+)\/secret-id"[[:space:]]*$/\1/p' "$hcl")
    case "$role" in
      sandbox-agent-write | sandbox-agent-read | sandbox-opencode-write | sandbox-opencode-read | \
        sandbox-zcode-write | sandbox-zcode-read | \
        sandbox-cursor-write | sandbox-cursor-read) ;;
      *)
        echo "wrapping role is not minted by the dispatcher: $hcl ($role)" >&2
        false
        ;;
    esac
  done
  [ "$(sed -nE 's/^[[:space:]]*secret_id_response_wrapping_path[[:space:]]*=[[:space:]]*"auth\/approle\/role\/([^/]+)\/secret-id"[[:space:]]*$/\1/p' templates/bao-agent/write-zcode.hcl)" = sandbox-zcode-write ]
  [ "$(sed -nE 's/^[[:space:]]*secret_id_response_wrapping_path[[:space:]]*=[[:space:]]*"auth\/approle\/role\/([^/]+)\/secret-id"[[:space:]]*$/\1/p' templates/bao-agent/read-zcode.hcl)" = sandbox-zcode-read ]
  [ "$(sed -nE 's/^[[:space:]]*secret_id_response_wrapping_path[[:space:]]*=[[:space:]]*"auth\/approle\/role\/([^/]+)\/secret-id"[[:space:]]*$/\1/p' templates/bao-agent/write-cursor.hcl)" = sandbox-cursor-write ]
  [ "$(sed -nE 's/^[[:space:]]*secret_id_response_wrapping_path[[:space:]]*=[[:space:]]*"auth\/approle\/role\/([^/]+)\/secret-id"[[:space:]]*$/\1/p' templates/bao-agent/read-cursor.hcl)" = sandbox-cursor-read ]
}

@test "entrypoint refuses a malformed trackerAccess value" {
  : "${ENTRYPOINT:?set ENTRYPOINT to scripts/entrypoint.sh}"
  local home="$BATS_TEST_TMPDIR/malformed-profile-home" tools="$BATS_TEST_TMPDIR/malformed-profile-bin"
  mkdir -p "$home" "$tools"
  printf '%s\n' '{"opencode-local":{"env":[],"trackerAccess":"false"}}' >"$home/.agent-profiles.json"
  bash_stub "$tools/id" <<'SH'
echo 1000
SH
  bash_stub "$tools/bao" <<'SH'
touch "$STUB_DIR/bao-ran"
SH
  run env -i PATH="$tools:$PATH" HOME="$home" STUB_DIR="$BATS_TEST_TMPDIR" \
    AGENT_SANDBOX=1 AGENT_DISPATCHED_JOB=1 AGENT_TOOL=opencode-local AGENT_PROFILE=opencode-local \
    AGENT_PROMPT='Inspect the repository' BAO_ADDR=https://bao.test \
    SANDBOX_ROLE_ID=role-id-test SANDBOX_WRAPPED_SECRET_ID=wrapped-secret-id-test \
    bash -euo pipefail "$ENTRYPOINT"
  [ "$status" -eq 64 ]
  [[ $output == *"trackerAccess must be boolean"* ]]
  [ ! -e "$BATS_TEST_TMPDIR/bao-ran" ]
}

@test "Zammad MCP wrapper invokes the packaged command without uvx" {
  local wrapper="${ZAMMAD_MCP_WRAPPER_SOURCE:?}"
  run grep -Fq uvx "${wrapper}"
  [ "$status" -eq 1 ]
  grep -Fq 'exec env -u PYTHONPATH -u PYTHONHOME mcp-zammad "$@"' "${wrapper}"
}

@test "every Agent config renders static secrets once per job and survives auth failure" {
  local hcl
  for hcl in templates/bao-agent/*.hcl; do
    grep -Eq '^  static_secret_render_interval = "24h"$' "$hcl" || { echo "render interval missing: $hcl" >&2; false; }
    grep -Eq '^  exit_on_retry_failure +=  *true$' "$hcl" || { echo "first-render fail-closed missing: $hcl" >&2; false; }
    grep -Eq '^    exit_on_err = false$' "$hcl" || { echo "exit_on_err missing: $hcl" >&2; false; }
  done
}

