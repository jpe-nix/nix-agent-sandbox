# shellcheck shell=bash
export LC_ALL=C
# Set before any use, so an inherited environment value cannot mark a job as submitted.
submitted=0
json_mode=${UNTRUSTED_JOB_JSON:-${ZCODE_JOB_JSON:-0}}
wait_default=${UNTRUSTED_JOB_WAIT:-${ZCODE_JOB_WAIT:-240}}
fallback_tool_default=${UNTRUSTED_JOB_FALLBACK_TOOL-${ZCODE_JOB_FALLBACK_TOOL-qwen-code}}
ssh_bin=${UNTRUSTED_JOB_SSH:-${ZCODE_JOB_SSH:-}}

if [[ "${1:-}" == -h || "${1:-}" == --help ]]; then
  printf '%s\n' \
    'Usage: untrusted-job start [--tool <tool>] [--profile trusted-local] [--research] <owner/repo> <prompt>' \
    '       untrusted-job continue <job-id> <message>' \
    '       untrusted-job status|result|cancel <job-id>' \
    '       untrusted-job result <job-id> --output FILE  (also writes the output text to FILE)' \
    '       untrusted-job live|repos' \
    'start and continue wait up to UNTRUSTED_JOB_WAIT seconds (default 240, range 1..290).' \
    'Set UNTRUSTED_JOB_JSON=1 for the original immediate JSON response.' \
    'A rate-limited or without provider balance zcode job (exit 76) retries once with UNTRUSTED_JOB_FALLBACK_TOOL (default qwen-code; empty disables).' \
    'tools: opencode-qwencloud (default), zcode, opencode, opencode-local, opencode-qwen, cursor-agent, qwen-code-qwencloud, qwen-code, qwen-code-local, claude-router, codex-local'
  exit 0
fi

fail() {
  if [ "${submitted:-0}" = 1 ] && [ "$json_mode" != 1 ] && [ -n "${id:-}" ]; then
    printf 'FAIL|%s|%s\n' "$id" "$(printf '%s' "$1" | tr -d '\r\n')"
    exit 1
  fi
  jq -cn --arg error "$1" '{error: $error}'
  exit "${2:-64}"
}

# Mirrors valid_tool in scripts/agent-dispatch.sh. The dispatcher runs on
# another host, so this client cannot read that list at runtime; the bats
# suite fails when the two lists differ.
tool_allowed() {
  case "$1" in
    zcode | opencode | opencode-local | opencode-qwencloud | opencode-qwen | cursor-agent | qwen-code-qwencloud | qwen-code | qwen-code-local | claude-router | codex-local) ;;
    *) return 1 ;;
  esac
}

local_tool() {
  [[ $1 == *-local ]]
}

qwen_cloud_tool() {
  case "$1" in
    qwen-code | qwen-code-qwencloud | opencode-qwen | opencode-qwencloud) return 0 ;;
    *) return 1 ;;
  esac
}

valid_model_alias() {
  [[ $1 =~ ^[a-z0-9][a-z0-9._-]{0,63}$ ]] &&
    [[ $1 != *$'\n'* && $1 != *$'\r'* ]]
}

valid_repo() {
  [[ $1 =~ ^[A-Za-z0-9][A-Za-z0-9-]{0,38}/[A-Za-z0-9._-]{1,100}$ ]] &&
    [ "${1#*/}" != . ] && [ "${1#*/}" != .. ]
}

valid_allowed_repo() {
  [[ $1 =~ ^[A-Za-z0-9][A-Za-z0-9-]{0,38}/\*$ ]] || valid_repo "$1"
}

allowed_repo() {
  local owner=${1%%/*}
  valid_repo "$1" && jq -e --arg repo "${1,,}" --arg owner "${owner,,}" \
    '.allowedRepos | any((ascii_downcase) as $allowed |
      $allowed == $repo or $allowed == ($owner + "/*"))' \
    <<<"$config" >/dev/null
}

valid_text() {
  local control=$'[\001-\010\013-\037\177]'
  [ -n "$1" ] && [ "${#1}" -le 16384 ] && [[ $1 != *$control* ]]
}

# start and continue hand their text to an untrusted agent, so the caller
# must state that it only contains public data.
untrusted_gate() {
  [ "${UNTRUSTED_OK:-}" = public ] ||
    fail "UNTRUSTED_OK=public is required: jobs run untrusted agents and may only receive public data"
}

# Anonymous git read: the environment is cleared, so no inherited git config or
# GIT_DIR can reach the call; credential helpers, askpass, terminal prompts and
# global or system git config are disabled. Only exit 0 (reachable) allows the
# repository. It runs in an empty directory so no repository config is read.
require_public_repo() {
  local probe rc=0
  probe=$(mktemp -d) || fail "repository is not verifiably public: $1"
  (cd "$probe" &&
    env -i PATH="$PATH" GIT_TERMINAL_PROMPT=0 GIT_ASKPASS=/bin/false GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1 \
      git -c credential.helper= ls-remote --exit-code "https://github.com/$1" HEAD >/dev/null 2>&1) || rc=$?
  rmdir "$probe" 2>/dev/null || true
  [ "$rc" -eq 0 ] || fail "repository is not verifiably public: $1"
}

config_path=${UNTRUSTED_JOB_CONFIG:-${ZCODE_JOB_CONFIG:-}}
if [ -z "$config_path" ]; then
  config_root=${XDG_CONFIG_HOME:-$HOME/.config}
  new_config_path="$config_root/untrusted-job/config.json"
  old_config_path="$config_root/zcode-job/config.json"
  if [ -e "$new_config_path" ] || [ ! -e "$old_config_path" ]; then
    config_path=$new_config_path
  else
    config_path=$old_config_path
  fi
fi
config=$(jq -ces 'select(length == 1) | .[0] | select(type == "object" and
  (.sshHost | type == "string" and test("^[A-Za-z0-9][A-Za-z0-9._-]*$")) and
  (.allowedRepos | type == "array" and length > 0 and all(.[]; type == "string")) and
  (.liveUrl == null or (.liveUrl | type == "string" and test("^https://[^\\s]+$"))))' \
  "$config_path" 2>/dev/null) || fail "Missing or invalid untrusted-job configuration"
while IFS= read -r repo; do
  valid_allowed_repo "$repo" || fail "Invalid approved repository list"
done < <(jq -r '.allowedRepos[]' <<<"$config")

host=$(jq -r '.sshHost' <<<"$config")
verb="${1:-}"
[ $# -gt 0 ] && shift
id=""

request() {
  local rc returned_tool stderr_file matched line reason request_verb
  request_verb=${1%% *}
  stderr_file=$(mktemp)
  if response=$(timeout "${request_timeout:-300}" "$ssh_bin" -T -n -o BatchMode=yes -o ConnectTimeout=10 \
      -o ServerAliveInterval=15 -o ServerAliveCountMax=2 \
      -o ForwardAgent=no -o ClearAllForwardings=yes -o PermitLocalCommand=no \
      -o RemoteCommand=none -o 'SendEnv=-*' -- "$host" "$1" 2>"$stderr_file"); then
    rc=0
    cat "$stderr_file" >&2
    rm -f "$stderr_file"
  else
    rc=$?
    if [ "$rc" -eq 124 ] && [ "${submitted:-0}" = 1 ]; then
      cat "$stderr_file" >&2
      rm -f "$stderr_file"
      fail timeout 1
    fi
    matched=""
    if [ -z "$response" ]; then
      # A refusal is the dispatcher's own agent-dispatch line on stderr with
      # no response; only that first line is reported, never the rest.
      while IFS= read -r line; do
        if [[ $line == 'agent-dispatch:'* ]]; then matched=$line; break; fi
      done <"$stderr_file"
    fi
    if [ -n "$matched" ]; then
      rm -f "$stderr_file"
      reason=${matched#agent-dispatch:}
      reason=${reason# }
      if [ "$json_mode" != 1 ]; then
        printf '%s\n' "$matched" >&2
        if [ "${submitted:-0}" = 1 ] && [ -n "${id:-}" ]; then
          printf 'FAIL|%s|%s\n' "$id" "$(printf '%s' "${reason:0:300}" | tr -d '\r\n')"
          exit 1
        fi
      fi
      jq -cn --arg reason "$reason" '{error: "dispatcher refused", reason: ($reason | .[0:300])}'
      exit "$rc"
    fi
    cat "$stderr_file" >&2
    rm -f "$stderr_file"
    [ -n "$response" ] || fail "Dispatcher SSH request failed" "$rc"
  fi
  response=$(jq -ces 'select(length == 1 and (.[0] | type == "object")) | .[0]' \
    <<<"$response" 2>/dev/null) || fail "Invalid dispatcher JSON" 1
  jq -e --arg id "$id" '(.job | type == "string" and test("^j-[0-9a-f]{16}$")) and
    ($id == "" or .job == $id) and (.tool | type == "string") and
    (.repo | type == "string") and
    (.state | IN("starting", "running", "cancelling", "retrying", "succeeded", "patch-ready", "no-change", "failed", "cancelled", "timeout", "stalled", "no_start", "backstop")) and
    (.output == null or (.output | type == "string")) and
    (.reason == null or (.reason | type == "string")) and
    (.duration | type == "number" and . >= 0 and floor == .) and
    (.pr | type == "string")' <<<"$response" >/dev/null || fail "Invalid dispatcher result" 1
  returned_tool=$(jq -r '.tool' <<<"$response")
  tool_allowed "$returned_tool" || fail "Dispatcher tool is not supported" 1
  repo=$(jq -r '.repo' <<<"$response")
  allowed_repo "$repo" || fail "Dispatcher repository is not approved" 1
  if [ "$request_verb" = start ]; then
    [ "$returned_tool" = "$requested_tool" ] ||
      { [ "$requested_tool" = zcode ] && jq -e '.fallback_from == "zcode"' <<<"$response" >/dev/null; } ||
      fail "Dispatcher returned a different tool" 1
    [ "${repo,,}" = "${requested_repo,,}" ] ||
      fail "Dispatcher returned a different repository" 1
  fi
  pr=$(jq -r '.pr' <<<"$response")
  if [ -n "$pr" ]; then
    prefix="https://github.com/$repo/pull/"
    [[ ${pr,,} == "${prefix,,}"* && ${pr:${#prefix}} =~ ^[0-9]+$ ]] ||
      fail "Invalid dispatcher PR URL" 1
  fi
  response=$(jq -c '{job, tool, repo, trust_profile: (.trust_profile // ""), state, pr, duration, runs, reason,
    fallback_from: (.fallback_from // null), output: (.output // "")}' <<<"$response")
  if [ "$rc" -ne 0 ]; then
    if [ "$json_mode" != 1 ] && { [ "$verb" = start ] || [ "$verb" = continue ]; }; then
      id=$(jq -r '.job' <<<"$response")
      submitted=1
      fail "$(jq -r '.reason // "request failed"' <<<"$response")" 1
    fi
    printf '%s\n' "$response"
    exit "$rc"
  fi
}

case "$verb" in
  start)
    requested_tool=opencode-qwencloud
    requested_profile=""
    research=0
    if [ "${1:-}" = --tool ]; then
      [ $# -ge 2 ] || fail "usage: untrusted-job start [--tool <tool>] [--profile trusted-local] <owner/repo> <prompt>"
      requested_tool=$2
      shift 2
    fi
    while [ "${1:-}" = --profile ] || [ "${1:-}" = --research ]; do
      if [ "$1" = --research ]; then research=1; shift; continue; fi
      [ -z "$requested_profile" ] && [ "${2:-}" = trusted-local ] || fail "Unsupported start profile"
      requested_profile=$2
      shift 2
    done
    [ $# -eq 2 ] || fail "usage: untrusted-job start [--tool <tool>] [--profile trusted-local] <owner/repo> <prompt>"
    tool_allowed "$requested_tool" || fail "Unsupported tool"
    fallback_tool=$fallback_tool_default
    [ -z "$fallback_tool" ] || tool_allowed "$fallback_tool" || fail "Unsupported UNTRUSTED_JOB_FALLBACK_TOOL"
    if [ -n "$requested_profile" ] && ! local_tool "$requested_tool"; then
      fail "trusted-local profile requires a -local tool"
    fi
    if [ "$research" = 1 ]; then
      [ "$requested_tool" = zcode ] || fail "--research requires zcode"
      [ -z "$requested_profile" ] || fail "--research cannot be combined with trusted-local"
      fallback_tool=""
    fi
    allowed_repo "$1" || fail "Repository is not approved for untrusted jobs"
    valid_text "$2" || fail "Invalid prompt"
    requested_repo="$1"
    start_prompt="$2"
    requested_model=""
    if qwen_cloud_tool "$requested_tool" && valid_model_alias "${AGENT_MODEL:-}"; then
      requested_model=$AGENT_MODEL
    fi
    request_line="start"
    if [ -n "$requested_profile" ]; then
      request_line+=" --profile $requested_profile"
    fi
    [ "$research" = 0 ] || request_line+=" --research"
    if [ -n "$requested_model" ]; then
      request_line+=" --model $requested_model"
    fi
    if [ -z "$requested_profile" ]; then
      untrusted_gate
      require_public_repo "$requested_repo"
    fi
    request "$request_line $requested_tool $requested_repo $2"
    ;;
  continue | status | result | cancel)
    if [ "$verb" = continue ]; then
      [ $# -eq 2 ] || fail "usage: untrusted-job continue <job-id> <message>"
      valid_text "$2" || fail "Invalid continuation message"
    elif [ "$verb" = result ] && [ $# -eq 3 ] && [ "$2" = --output ]; then
      output_path=$3
      [ -n "$output_path" ] || fail "usage: untrusted-job result <job-id> [--output FILE]"
      set -- "$1"
    else
      [ $# -eq 1 ] || fail "usage: untrusted-job $verb <job-id>"
    fi
    id="$1"
    [[ $id =~ ^j-[0-9a-f]{16}$ ]] || fail "Invalid job id"
    # Validate the existing job's tool and repository before a mutation.
    request "status $id"
    if [ "$verb" = continue ]; then
      if [ "$(jq -r '.trust_profile // empty' <<<"$response")" = trusted-local ] && \
        local_tool "$(jq -r '.tool' <<<"$response")"; then
        :
      else
        untrusted_gate
        require_public_repo "$(jq -r '.repo' <<<"$response")"
      fi
      request "continue $id $2"
    fi
    if [ "$verb" = cancel ]; then request "cancel $id"; fi
    if [ "$verb" = result ]; then
      jq -e '.state | IN("succeeded", "patch-ready", "no-change", "failed", "cancelled", "timeout", "stalled", "no_start", "backstop")' \
        <<<"$response" >/dev/null || fail "Job has no terminal result" 1
      response=$(jq -c '. + {result: (["job: " + .job, "tool: " + .tool,
        (if .fallback_from == null then empty else "fallback_from: " + .fallback_from end),
        "repo: " + .repo, "state: " + .state,
        "pr: " + (if .pr == "" then "none" else .pr end),
        "duration: " + (.duration | tostring) + "s",
        "output:\n" + (.output // "") +
          (if .state == "failed" or .state == "patch-ready" then
            (if (.output // "") == "" or ((.output // "") | endswith("\n"))
             then "" else "\n" end) + "reason: " + (.reason // "")
          else "" end)] | join("\n"))}' <<<"$response")
      # --output FILE: the job's output text alone, for non-interactive readers.
      if [ -n "${output_path:-}" ]; then
        jq -j '.output // ""' <<<"$response" >"$output_path" || fail "Cannot write $output_path" 1
      fi
    fi
    ;;
  live)
    [ $# -eq 0 ] || fail "usage: untrusted-job live"
    jq -e '.liveUrl != null' <<<"$config" >/dev/null || fail "untrusted-job live needs liveUrl in the configuration"
    jq -c '{url: .liveUrl, surface: "zcode-web-server"}' <<<"$config"
    exit 0
    ;;
  repos)
    [ $# -eq 0 ] || fail "usage: untrusted-job repos"
    jq -c '{repos: .allowedRepos}' <<<"$config"
    exit 0
    ;;
  *) fail "usage: untrusted-job start|continue|status|result|cancel|live|repos" ;;
esac
if { [ "$verb" = start ] || [ "$verb" = continue ]; } && [ "$json_mode" != 1 ]; then
  id=$(jq -r '.job' <<<"$response")
  submitted=1
  fallback_done=0
  wait_seconds=$wait_default
  [[ $wait_seconds =~ ^[0-9]{1,6}$ ]] || wait_seconds=240
  wait_seconds=$((10#$wait_seconds))
  # Each SSH call stays under the dispatcher's 300-second limit.
  ((wait_seconds <= 290)) || wait_seconds=290
  ((wait_seconds >= 1)) || wait_seconds=1
  deadline=$((SECONDS + wait_seconds))
  while :; do
    remaining=$((deadline - SECONDS))
    [ "$remaining" -gt 0 ] || fail timeout 1
    request_timeout=$remaining
    request "status $id"
    state=$(jq -r '.state' <<<"$response")
    case "$state" in
      succeeded)
        pr=$(jq -r '.pr' <<<"$response")
        printf 'DONE|%s|%s\n' "$id" "${pr:-no-pr}"
        exit 0 ;;
      patch-ready)
        printf 'PATCH_READY|%s|no-pr\n' "$id"
        exit 0 ;;
      retrying)
        ;;
      no-change | failed | cancelled | timeout | stalled | no_start | backstop)
        reason=$(jq -r '.reason // empty' <<<"$response")
        if [ "$verb" = start ] && [ "$requested_tool" = zcode ] &&
          [ "$state" = failed ] && [ "$reason" = "exit 76" ] &&
          [ "$fallback_done" = 0 ] && [ -n "$fallback_tool" ] &&
          jq -e '.fallback_from == null' <<<"$response" >/dev/null; then
          fallback_done=1
          old_id=$id
          requested_tool=$fallback_tool
          id=""
          request "start $requested_tool $requested_repo $start_prompt"
          id=$(jq -r '.job' <<<"$response")
          printf 'untrusted-job: zcode rate-limited or without provider balance (exit 76) on %s; retrying with %s as %s\n' \
            "$old_id" "$requested_tool" "$id" >&2
        else
          fail "${reason:-$state}" 1
        fi
        ;;
    esac
    remaining=$((deadline - SECONDS))
    [ "$remaining" -gt 0 ] || fail timeout 1
    if [ "$remaining" -lt 5 ]; then sleep "$remaining"; else sleep 5; fi
  done
fi
printf '%s\n' "$response"
