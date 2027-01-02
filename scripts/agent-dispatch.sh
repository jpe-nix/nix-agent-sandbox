# shellcheck shell=bash
# The `agent-dispatch` host dispatcher (wrapped by writeShellApplication).
#
# Runs on the sandbox Docker host. A repo job is one disposable container plus
# one named Docker volume, `agent-job-<id>`, mounted at /home/agent/work. A
# Every verb prints one JSON object on stdout.
#
#   start <tool> <owner/repo> <prompt>
#   start --tty <tool> [owner/repo]
#   fix <tool> <owner/repo> <branch> <expected-sha> <prompt>
#   continue <job-id> <message>
#   status <job-id>
#   cancel <job-id>
#   refresh
#   check
#
# Each job uses one service token to read its profile. Start jobs mint a
# repository write token; fix jobs use a read token for checks, then mint a
# write token on the host after the container exits.
#
# The container receives the GitHub token, the selected profile values and
# the prompt as files copied in with `docker cp` between create and start. It
# never receives service credentials, a host path or the Docker socket.
#
# `--tty` runs the same job attached to the caller's terminal: the container
# gets a TTY, and the dispatcher attaches to it after the waiter takes over.
# A tool whose profile sets ttyLogin signs in by hand inside the session and
# gets no router key. Untrusted repositories must have a public default branch
# with an active pull-request ruleset; trusted local access is checked separately.

export LC_ALL=C
set +x
umask 077

IMAGE="${AGENT_IMAGE:-ghcr.io/jpe-nix/nix-agent-sandbox/agent:latest}"
STATE_DIR="${AGENT_DISPATCH_STATE_DIR:-/var/lib/agent-dispatch}"
APPROLE_DIR="${AGENT_DISPATCH_APPROLE_DIR:-/etc/agent-dispatch/approle}"
BUCKET=secret/data/apps/open-llm
ZAI_BUCKET=ext-ai/data/zai/main/rw
CURSOR_BUCKET=secrets-external/data/ai/saas/cursor
GITHUB_API=https://api.github.com
MAX_TEXT=16384
JOB_MANAGER=0
JOB_TOKEN_TTL=0
JOB_ENDED=0
JOB_REDACT_VALUES=()
DISPATCH_CHECKIN_SECONDS=300
DISPATCH_STALLED_CHECKS=3

usage() {
  cat >&2 <<'EOF'
usage:
  agent-dispatch start <tool> <owner/repo> <prompt>
  agent-dispatch fix <tool> <owner/repo> <branch> <expected-sha> <prompt>
  agent-dispatch start --tty <tool> [owner/repo]
  agent-dispatch continue <job-id> <message>
  agent-dispatch status <job-id>
  agent-dispatch cancel <job-id>
  agent-dispatch refresh
  agent-dispatch check

tools: opencode-qwencloud (default), zcode, opencode, opencode-local, opencode-qwen, cursor-agent, qwen-code-qwencloud, qwen-code, qwen-code-local, claude-router, codex-local
fix-only tool: shell (runs the prompt as a bash command)
EOF
  exit 64
}

refuse() {
  echo "agent-dispatch: $1" >&2
  exit 64
}

# --- Argument validation (the only validator; dispatch-ssh relies on it) ---
valid_tool() {
  case "$1" in
    zcode | opencode | opencode-local | opencode-qwencloud | opencode-qwen | cursor-agent | qwen-code-qwencloud | qwen-code | qwen-code-local | claude-router | codex-local) ;;
    *) return 1 ;;
  esac
}

tool_profile() {
  case "$1" in
    qwen-code | qwen-code-qwencloud) printf '%s' qwen-code-qwencloud ;;
    opencode-qwen | opencode-qwencloud) printf '%s' opencode-qwencloud ;;
    *) printf '%s' "$1" ;;
  esac
}

qwen_cloud_tool() {
  case "$1" in
    qwen-code | qwen-code-qwencloud | opencode-qwen | opencode-qwencloud) return 0 ;;
    *) return 1 ;;
  esac
}

local_tool() {
  [[ $1 == *-local ]]
}

valid_model_alias() {
  [[ $1 =~ ^[a-z0-9][a-z0-9._-]{0,63}$ ]] && single_line "$1"
}

# GitHub owner: alphanumerics and inner hyphens. Repo: [A-Za-z0-9._-], never
# "." or "..".
valid_repo() {
  [[ $1 =~ ^[A-Za-z0-9][A-Za-z0-9-]{0,38}/[A-Za-z0-9._-]{1,100}$ ]] &&
    [ "${1#*/}" != . ] && [ "${1#*/}" != .. ]
}

repo_scope_guard() {
  local owner_lc=${1%%/*} allowed denied listed=false
  local -a allowed_owners denied_owners
  owner_lc=${owner_lc,,}
  if [[ ! ${AGENT_REPO_ALLOWLIST:-} =~ ^[A-Za-z0-9][A-Za-z0-9-]{0,38}(,[A-Za-z0-9][A-Za-z0-9-]{0,38})*$ ]]; then
    echo "repository owner allowlist is missing or invalid"
    return
  fi
  IFS=, read -r -a allowed_owners <<<"$AGENT_REPO_ALLOWLIST"
  for allowed in "${allowed_owners[@]}"; do
    [ "$owner_lc" != "${allowed,,}" ] || listed=true
  done
  [ "$listed" = true ] || {
    echo "repository owner refused"
    return
  }
  if [[ ! ${AGENT_REPO_DENYLIST:-} =~ ^[A-Za-z0-9][A-Za-z0-9-]{0,38}(,[A-Za-z0-9][A-Za-z0-9-]{0,38})*$ ]]; then
    echo "repository denylist is missing or invalid"
    return
  fi
  IFS=, read -r -a denied_owners <<<"$AGENT_REPO_DENYLIST"
  for denied in "${denied_owners[@]}"; do
    [ "$owner_lc" != "${denied,,}" ] || {
      echo "repository owner refused"
      return
    }
  done
}

valid_job() {
  [[ $1 =~ ^j-[0-9a-f]{16}$ ]]
}

valid_branch() {
  local part
  local -a parts
  [[ $1 =~ ^[A-Za-z0-9._/-]{1,200}$ ]] && [[ $1 != -* ]] && [[ $1 != /* ]] &&
    [[ $1 != */ ]] && [[ $1 != *.lock ]] && [[ $1 != *..* ]] && [[ $1 != *//* ]] || return 1
  IFS=/ read -r -a parts <<<"$1"
  for part in "${parts[@]}"; do
    [[ -n $part && $part != .* && $part != *..* && $part != *. && $part != *.lock ]] || return 1
  done
}

# Prompt or message: non-empty, bounded, no ASCII control characters other
# than tab and newline. The text is data; nothing ever evaluates it.
valid_text() {
  local control=$'[\001-\010\013-\037\177]'
  [ -n "$1" ] && [ "${#1}" -le "$MAX_TEXT" ] && [[ $1 != *$control* ]]
}

single_line() {
  [[ $1 != *$'\n'* && $1 != *$'\r'* ]]
}

rand_hex() {
  od -An -N"$1" -tx1 /dev/urandom | tr -d ' \n'
}

# --- Service requests. Tokens travel in header files and bodies on file
# descriptors, never on a command line. ---
bao_login() {
  local role_file="$APPROLE_DIR/role_id" secret_file="$APPROLE_DIR/secret_id" role_id secret_id file
  for file in "$role_file" "$secret_file"; do
    if [ ! -f "$file" ] || [ ! -r "$file" ]; then
      echo "agent-dispatch: required credential file is missing or unreadable: $file" >&2
      return 64
    fi
  done
  role_id=$(<"$role_file")
  secret_id=$(<"$secret_file")
  if [ -z "$role_id" ] || [ -z "$secret_id" ]; then
    echo "agent-dispatch: required credential file is empty under $APPROLE_DIR" >&2
    return 64
  fi
  curl -sS --fail-with-body --max-time 60 -X POST \
    --data-binary @<(ROLE_ID="$role_id" SECRET_ID="$secret_id" \
      jq -n '{role_id: env.ROLE_ID, secret_id: env.SECRET_ID}') \
    "${BAO_ADDR:?}/v1/auth/approle/login"
}

# service_login: one AppRole login into the caller's $login. On refusal it
# sets the caller's $reason to a one-line cause and returns 1.
service_login() {
  local rc=0
  login=$(bao_login) || rc=$?
  if [ "$rc" -eq 64 ]; then
    reason="credential files are missing or unreadable"
  elif [ "$rc" -ne 0 ]; then
    reason=$(jq -r '.errors[0] // empty' <<<"$login" 2>/dev/null || true)
    reason=${reason//$'\n'/ }
    reason=${reason//$'\r'/ }
    reason=${reason:0:300}
    [ -n "$reason" ] || reason="request failed"
  elif [ -z "$(jq -r '.auth.client_token // empty' <<<"$login")" ]; then
    reason="login returned no token"
  else
    return 0
  fi
  return 1
}

# bao_req <method> <path> <token> [json-body]
bao_req() {
  if [ $# -ge 4 ]; then
    curl -sS --fail-with-body --max-time 60 -X "$1" \
      -H @<(printf 'X-Vault-Token: %s\n' "$3") \
      --data-binary @<(printf '%s' "$4") "${BAO_ADDR:?}/v1/$2"
  else
    curl -sS --fail-with-body --max-time 60 -X "$1" \
      -H @<(printf 'X-Vault-Token: %s\n' "$3") "${BAO_ADDR:?}/v1/$2"
  fi
}

bao_revoke() {
  bao_req POST auth/token/revoke-self "$1" >/dev/null 2>&1 || true
}

bao_wrap_req() {
  BAO_TOKEN="$2" "${BAO_BIN:-bao}" write -address="${BAO_ADDR:?}" \
    -wrap-ttl=15m -format=json -f "auth/approle/role/$1/secret-id"
}

bao_revoke_wrap() {
  bao_req POST sys/wrapping/revoke "$1" >/dev/null 2>&1 || true
}

sandbox_role_for() {
  local tool=$1 mode=$2
  case "$tool:$mode" in
    zcode:fix | zcode:research) printf '%s' "${AGENT_SANDBOX_ZCODE_READ_ROLE:-sandbox-zcode-read}" ;;
    zcode:*) printf '%s' "${AGENT_SANDBOX_ZCODE_WRITE_ROLE:-sandbox-zcode-write}" ;;
    opencode:fix | opencode-local:fix | opencode-qwen:fix | opencode-qwencloud:fix | claude-router:fix | codex-local:fix)
      printf '%s' "${AGENT_SANDBOX_OPENCODE_READ_ROLE:-sandbox-opencode-read}" ;;
    opencode:* | opencode-local:* | opencode-qwen:* | opencode-qwencloud:* | claude-router:* | codex-local:*)
      printf '%s' "${AGENT_SANDBOX_OPENCODE_WRITE_ROLE:-sandbox-opencode-write}" ;;
    qwen-code-local:fix | qwen-code-qwencloud:fix | qwen-code:fix)
      printf '%s' "${AGENT_SANDBOX_READ_ROLE:-sandbox-agent-read}" ;;
    qwen-code-local:* | qwen-code-qwencloud:* | qwen-code:*)
      printf '%s' "${AGENT_SANDBOX_WRITE_ROLE:-sandbox-agent-write}" ;;
    cursor-agent:fix) printf '%s' "${AGENT_SANDBOX_CURSOR_READ_ROLE:-sandbox-cursor-read}" ;;
    cursor-agent:*) printf '%s' "${AGENT_SANDBOX_CURSOR_WRITE_ROLE:-sandbox-cursor-write}" ;;
    *)
      if [ "$mode" = fix ]; then
        printf '%s' "${AGENT_SANDBOX_READ_ROLE:-sandbox-agent-read}"
      else
        printf '%s' "${AGENT_SANDBOX_WRITE_ROLE:-sandbox-agent-write}"
      fi
      ;;
  esac
}

# read_cursor_bucket <role> <service-token> [role-id]: authenticate as the
# job's AppRole to read its Cursor key, then revoke the short-lived token.
read_cursor_bucket() {
  local role=$1 service_token=$2 role_id=${3:-} role_response wrapped_response wrap_token
  local unwrap_response secret_id login_response role_token bucket
  if [ -z "$role_id" ]; then
    role_response=$(bao_req GET "auth/approle/role/$role/role-id" "$service_token") || return 1
    role_id=$(jq -r '.data.role_id // empty' <<<"$role_response") || return 1
    if [ -z "$role_id" ] || ! single_line "$role_id"; then return 1; fi
  fi
  wrapped_response=$(bao_wrap_req "$role" "$service_token") || return 1
  wrap_token=$(jq -r '.wrap_info.token // empty' <<<"$wrapped_response") || return 1
  if [ -z "$wrap_token" ] || ! single_line "$wrap_token"; then return 1; fi
  unwrap_response=$(bao_req POST sys/wrapping/unwrap "$wrap_token") || {
    bao_revoke_wrap "$wrap_token"
    return 1
  }
  secret_id=$(jq -r '.data.secret_id // empty' <<<"$unwrap_response") || return 1
  if [ -z "$secret_id" ] || ! single_line "$secret_id"; then return 1; fi
  login_response=$(curl -sS --fail-with-body --max-time 60 -X POST \
    --data-binary @<(ROLE_ID="$role_id" SECRET_ID="$secret_id" \
      jq -n '{role_id: env.ROLE_ID, secret_id: env.SECRET_ID}') \
    "${BAO_ADDR:?}/v1/auth/approle/login") || {
    unset secret_id
    return 1
  }
  unset secret_id unwrap_response wrapped_response
  role_token=$(jq -r '.auth.client_token // empty' <<<"$login_response") || return 1
  unset login_response
  if [ -z "$role_token" ] || ! single_line "$role_token"; then return 1; fi
  bucket=$(bao_req GET "$CURSOR_BUCKET" "$role_token") || {
    bao_revoke "$role_token"
    unset role_token
    return 1
  }
  if ! jq -e '.data.data | type == "object"' <<<"$bucket" >/dev/null; then
    bao_revoke "$role_token"
    unset role_token
    return 1
  fi
  bao_revoke "$role_token"
  unset role_token wrap_token
  printf '%s' "$bucket"
}

# field <name>: one value from the caller's $bucket (a KV v2 read).
field() {
  jq -r --arg k "$1" '.data.data[$k] // empty' <<<"$bucket"
}

zai_field() {
  jq -r --arg k "$1" '.data.data[$k] // empty' <<<"$zai_bucket"
}

cursor_external_field() {
  jq -r --arg k "$1" '.data.data[$k] // empty' <<<"$cursor_external_bucket"
}

credential_value() {
  case "$1" in
    ZAI_SUBSCRIPTION_KEY) zai_field ZAI_API_KEY ;;
    CURSOR_API_KEY) cursor_external_field api_key ;;
    *) field "$1" ;;
  esac
}

# The token must list exactly the job's repo; the mint request names its owner
# and repository.
scope_ok() {
  local resp
  resp=$(curl -sS --fail-with-body --max-time 30 \
    -H @<(printf 'Authorization: Bearer %s\nAccept: application/vnd.github+json\n' "$1") \
    "$GITHUB_API/installation/repositories") || return 1
  jq -e --arg r "$2" '.total_count == 1 and
    (.repositories[0].full_name | ascii_downcase) == ($r | ascii_downcase)' \
    <<<"$resp" >/dev/null
}

gh_get() {
  curl -sS --fail-with-body --max-time 30 \
    -H @<(printf 'Authorization: Bearer %s\nAccept: application/vnd.github+json\n' "$1") \
    "$GITHUB_API/$2"
}

private_repo_allowlisted() {
  local repo=$1 entry listed=false
  local -a private_repos
  [ -n "${AGENT_PRIVATE_REPO_ALLOWLIST:-}" ] || return 1
  IFS=, read -r -a private_repos <<<"$AGENT_PRIVATE_REPO_ALLOWLIST"
  [ "${#private_repos[@]}" -gt 0 ] || return 1
  for entry in "${private_repos[@]}"; do
    valid_repo "$entry" || return 1
    [ "${entry,,}" != "${repo,,}" ] || listed=true
  done
  [ "$listed" = true ]
}

# repo_guard <token> <repo> <allow-private>: prints why the repo is refused,
# or nothing. Visibility is taken from the scoped GitHub response, never from
# caller environment. Every accepted repository still needs an active
# pull-request ruleset on its default branch.
repo_guard() {
  local resp="" branch rules="" visibility
  resp=$(gh_get "$1" "repos/$2") || true
  visibility=$(jq -r 'if .private == false and .visibility == "public" then
      "public"
    elif .private == true and (.visibility == "private" or .visibility == "internal") then
      "private"
    else "unknown" end' <<<"$resp" 2>/dev/null || printf '%s' unknown)
  if [ "$visibility" = unknown ]; then
    echo "private or unknown repository refused: $2"
    return
  fi
  if [ "$visibility" = private ]; then
    if [ "${3:-0}" != 1 ] || ! private_repo_allowlisted "$2"; then
      echo "private repository refused: exact host private-repository allowlist required: $2"
      return
    fi
  fi
  branch=$(jq -r '.default_branch // empty | @uri' <<<"$resp")
  rules=$(gh_get "$1" "repos/$2/rules/branches/$branch") || true
  if ! jq -e 'any(.[]; .type == "pull_request")' <<<"$rules" >/dev/null 2>&1; then
    echo "default branch of $2 does not require a pull request"
  fi
}

# A refused repository's token is revoked at once.
gh_revoke() {
  curl -sS --max-time 30 -o /dev/null -X DELETE \
    -H @<(printf 'Authorization: Bearer %s\nAccept: application/vnd.github+json\n' "$1") \
    "$GITHUB_API/installation/token" >/dev/null 2>&1 || true
}

repo_property_guard() {
  local token=$1 repo=$2 properties
  properties=$(gh_get "$token" "repos/$repo/properties/values") || {
    echo "repository property ai-untrusted-ok lookup failed"
    return 1
  }
  if ! jq -e 'type == "array"' <<<"$properties" >/dev/null 2>&1; then
    echo "repository property lookup returned an invalid response"
    return 1
  fi
  if ! jq -e --arg name ai-untrusted-ok '
    ([.[] | objects | select(.property_name == $name)] as $matches |
      ($matches | length) == 1 and $matches[0].value == "true")
  ' <<<"$properties" >/dev/null 2>&1; then
    echo "repository property ai-untrusted-ok must be exactly true"
    return 1
  fi
}

# repo_write_guard <repo> <service-token>: refuses unless the repository's
# ai-untrusted-ok property is exactly "true". The lookup uses a read-only
# token of its own, revoked before any write token is minted.
repo_write_guard() {
  local repo=$1 service_token=$2 request mint read_token reason
  request=$(jq -cn --arg o "${repo%%/*}" --arg r "${repo#*/}" \
    '{org_name: $o, repositories: $r, permissions: {contents: "read"}}')
  mint=$(bao_req POST github-agents/token "$service_token" "$request") || {
    echo "github token mint refused for $repo"
    return 1
  }
  read_token=$(jq -r '.data.token // empty' <<<"$mint")
  if [ -z "$read_token" ] || ! single_line "$read_token"; then
    if [ -n "$read_token" ]; then gh_revoke "$read_token"; fi
    echo "github read token is invalid for $repo"
    return 1
  fi
  reason=$(repo_property_guard "$read_token" "$repo") || true
  gh_revoke "$read_token"
  if [ -n "$reason" ]; then
    echo "$reason"
    return 1
  fi
}

# --- Job state: $STATE_DIR/<id>/{job.json,pr_url,runs/<n>/...} ---
latest_run() {
  local r n=0
  for r in "$STATE_DIR/$1"/runs/*; do
    r=${r##*/}
    if [[ $r =~ ^[0-9]+$ ]] && [ "$r" -gt "$n" ]; then n=$r; fi
  done
  echo "$n"
}

job_get() {
  jq -r "$2" "$STATE_DIR/$1/job.json"
}

job_json() {
  local dir="$STATE_DIR/$1" run rdir started ended commit output_file
  run=$(latest_run "$1")
  rdir="$dir/runs/$run"
  started=$(cat "$rdir/started" 2>/dev/null || date +%s)
  ended=$(cat "$rdir/ended" 2>/dev/null || date +%s)
  commit=$(cat "$dir/commit" 2>/dev/null || true)
  if [ -f "$rdir/result.txt" ]; then
    output_file="$rdir/result.txt"
  else
    output_file=/dev/null
  fi
  jq -c --arg state "$(cat "$rdir/state" 2>/dev/null || echo starting)" \
    --arg reason "$(cat "$rdir/reason" 2>/dev/null || true)" \
    --arg pr "$(cat "$dir/pr_url" 2>/dev/null || true)" \
    --arg commit "$commit" \
    --argjson changes "$(cat "$rdir/changes.json" 2>/dev/null || echo null)" \
    --rawfile output "$output_file" \
    --argjson runs "$run" --argjson duration "$((ended - started))" \
    'del(.model) | . + {state: $state, reason: $reason, pr: $pr, runs: $runs, duration: $duration, commit: $commit,
      changes: $changes, output: $output}' \
    "$dir/job.json"
}

# status_json <id>: the job JSON, with the checked patch of the latest run.
status_json() {
  local run patch=/dev/null
  run=$(latest_run "$1")
  if [ -e "$STATE_DIR/$1/runs/$run/patch_checked" ] && [ -f "$STATE_DIR/patches/$1-$run.patch" ]; then
    patch="$STATE_DIR/patches/$1-$run.patch"
  fi
  job_json "$1" | jq -c --rawfile patch "$patch" '. + {patch: $patch}'
}

# The fixed-format result. Every value was validated or generated here; no
# model output reaches it.
result_lines() {
  local dir="$STATE_DIR/$1" rdir="$STATE_DIR/$1/runs/$2" started ended
  started=$(cat "$rdir/started")
  ended=$(cat "$rdir/ended")
  printf 'job: %s\ntool: %s\nrepo: %s\nstate: %s\npr: %s\nduration: %ss\n' \
    "$1" "$(job_get "$1" .tool)" "$(job_get "$1" .repo)" "$(cat "$rdir/state")" \
    "$(cat "$dir/pr_url" 2>/dev/null || echo none)" "$((ended - started))"
}

post_ntfy() {
  local url=$1 topic=$2 token=$3 title=$4 body=$5 pr=${6:-}
  curl -sS --fail-with-body --max-time 30 -o /dev/null -X POST \
    -H @<(printf 'Authorization: Bearer %s\nTitle: %s\n' "$token" "$title"
      if [ -n "$pr" ]; then printf 'Click: %s\n' "$pr"; fi) \
    --data-binary @<(printf '%s\n' "$body") "$url/$topic"
}

notify_login_refused() {
  local reason=$1 url="${AGENT_DISPATCH_NTFY_ALERT_URL:-}" token="${AGENT_DISPATCH_NTFY_ALERT_TOKEN:-}"
  local topic="${AGENT_DISPATCH_NTFY_TOPIC:-ai-jobs}" body
  if [ -z "$url" ] || [ -z "$token" ] || [[ ! $topic =~ ^[A-Za-z0-9_-]{1,64}$ ]]; then
    echo "agent-dispatch: login refusal alert not configured" >&2
    return 1
  fi
  body=$(printf 'role: open-llm\nreason: %s' "$reason")
  post_ntfy "$url" "$topic" "$token" "agent-dispatch login refused" "$body"
}

notify() {
  local id=$1 run=$2 tok=$3 lines title pr bucket url token rc=0
  local topic="${AGENT_DISPATCH_NTFY_TOPIC:-ai-jobs}"
  [ "${AGENT_DISPATCH_NTFY_JOBS:-}" = 1 ] || return 0
  lines=$(result_lines "$id" "$run")
  title="ai-job $id $(cat "$STATE_DIR/$id/runs/$run/state")"
  pr=$(cat "$STATE_DIR/$id/pr_url" 2>/dev/null || true)

  bucket=$(bao_req GET "$BUCKET" "$tok") || {
    return 1
  }

  url=$(field NTFY_URL)
  token=$(field NTFY_AI_JOBS_TOKEN)
  if [[ $topic =~ ^[A-Za-z0-9_-]{1,64}$ ]] && [ -n "$url" ] && [ -n "$token" ]; then
    post_ntfy "$url" "$topic" "$token" "$title" "$lines" "$pr" || rc=1
  else
    echo "agent-dispatch: $id: ntfy result skipped: topic, URL or token missing" >&2
    rc=1
  fi
  return "$rc"
}

# The PR URL the entrypoint wrote after the tool exited, accepted only when
# it points at the job's repo.
read_pr_url() {
  local url prefix="https://github.com/$2/pull/" n
  url=$(docker cp "$1:/home/agent/work/.agent-pr-url" - 2>/dev/null |
    tar -xOf - 2>/dev/null | head -c 300 | head -n 1) || true
  [[ ${url,,} == "${prefix,,}"* ]] || return 0
  n=${url:${#prefix}}
  if [[ $n =~ ^[0-9]+$ ]]; then printf '%s\n' "$url"; fi
}

# gh_status_get <token> <path>: set GH_HTTP_STATUS and GH_HTTP_BODY.
gh_status_get() {
  local response
  response=$(curl -sS --max-time 30 -w $'\n%{http_code}' \
    -H @<(printf 'Authorization: Bearer %s\nAccept: application/vnd.github+json\n' "$1") \
    "$GITHUB_API/$2") || return 1
  GH_HTTP_STATUS=${response##*$'\n'}
  GH_HTTP_BODY=${response%$'\n'*}
  [[ $GH_HTTP_STATUS =~ ^[0-9]{3}$ ]]
}

gh_write() {
  curl -sS --fail-with-body --max-time 60 -X "$1" \
    -H @<(printf 'Authorization: Bearer %s\nAccept: application/vnd.github+json\nContent-Type: application/json\n' "$2") \
    --data-binary @<(printf '%s' "$4") "$GITHUB_API/$3"
}

fix_changes_valid() {
  local file=$1
  jq -se '
    def path_ok:
      type == "string" and length > 0 and (startswith("/") | not) and
      ((contains("\u0000") or contains("\n") or contains("\r")) | not) and
      (split("/") | all(. != "" and . != "." and . != ".." and . != ".git"));
    length == 1 and (.[0] |
    type == "object" and (keys == ["additions", "deletions"]) and
    (.additions | type == "array") and (.deletions | type == "array") and
    all(.additions[]; type == "object" and (keys == ["contents", "path"]) and
      (.path | path_ok) and (.contents | type == "string" and
        test("^(?:[A-Za-z0-9+/]{4})*(?:[A-Za-z0-9+/]{2}==|[A-Za-z0-9+/]{3}=)?$"))) and
    all(.deletions[]; type == "object" and (keys == ["path"]) and (.path | path_ok)) and
    (([.additions[].path, .deletions[].path] | length) > 0) and
    (([.additions[].path, .deletions[].path] | length) ==
      ([.additions[].path, .deletions[].path] | unique | length)))
  ' "$file" >/dev/null 2>&1
}

# ponytail: line heuristics for now; a real AST check comes later.
fix_suppression_added() {
  local base_json=$1 new_json=$2
  jq -en --slurpfile b "$base_json" --slurpfile n "$new_json" '
    def suppressed:
      test("#[[:space:]]*noqa|eslint-disable|@ts-ignore|@ts-nocheck|#[[:space:]]*type:[[:space:]]*ignore|\\|\\|[[:space:]]*true|\\|\\|[[:space:]]*:|\\|\\|[[:space:]]*exit 0|set \\+e|continue-on-error: true|pytest\\.mark\\.skip|pytest\\.mark\\.xfail|@pytest\\.mark\\.skip|\\.skip\\(|xit\\(|t\\.Skip\\(");
    ($b[0] | split("\n")) as $base |
    ($n[0] | split("\n")) as $new |
    reduce $new[] as $line ({base: $base, found: false};
      if ($line | suppressed) then
        (.base | index($line)) as $index |
        if $index == null then .found = true else .base = (.base | del(.[$index])) end
      else . end) | .found
  '
}

# ponytail: compares definition lines only; a test whose body is gutted but whose
# definition line stays passes. t2/t3 commits never auto-merge, so review catches it.
fix_test_definitions_removed() {
  local base_json=$1 new_json=$2
  jq -en --slurpfile b "$base_json" --slurpfile n "$new_json" '
    def test_definition:
      test("^[[:space:]]*(async[[:space:]]+)?def test_|^[[:space:]]*(it|test|describe)\\(|^[[:space:]]*func Test|^[[:space:]]*@test |^[[:space:]]*#\\[test\\]");
    ($b[0] | split("\n")) as $base |
    ($n[0] | split("\n")) as $new |
    reduce $base[] as $line ({new: $new, found: false};
      if ($line | test_definition) then
        (.new | index($line)) as $index |
        if $index == null then .found = true else .new = (.new | del(.[$index])) end
      else . end) | .found
  '
}

# Keep credential values in shell memory while scanning binary additions.
# ponytail: verbatim matches only; encoded or split values pass. fix_gitleaks
# covers known secret formats.
fix_contains_credential() {
  local file=$1 value=$2 chunk
  [ -n "$value" ] || return 1
  while IFS= read -r -d '' chunk || [ -n "$chunk" ]; do
    [[ $chunk == *"$value"* ]] && return 0
  done <"$file"
  return 1
}

# fix_gitleaks <dir>: scan the decoded additions with the pinned image's
# gitleaks in a fresh container that has no network and only reads <dir>.
fix_gitleaks() {
  docker run --rm --network none --read-only --cap-drop ALL \
    --security-opt no-new-privileges --user "$(id -u):$(id -g)" \
    -v "$1:/scan:ro" --entrypoint gitleaks "$IMAGE" \
    dir /scan --redact --no-banner >/dev/null 2>&1
}

fix_api_path() {
  jq -rn --arg p "$1" '$p | split("/") | map(@uri) | join("/")'
}

# publish_fix_token <id> <run> <container> <token>: all untrusted change
# data is validated before any GitHub write.
publish_fix_token() {
  local id=$1 run=$2 gh=$4 dir="$STATE_DIR/$1" rdir="$STATE_DIR/$1/runs/$2"
  local max_bytes="${AGENT_PUBLISH_MAX_BYTES:-8388608}" max_files="${AGENT_FIX_MAX_FILES:-20}"
  local tmp listing member previous path base64_file base_json new_json api_path suppression_rc changes
  local branch sha headline attempt tier signature body resp rc oid created=0 default_branch pr_url pr_number pr_repo repo
  local tool profile router_key_field name value zai_bucket="" cursor_external_bucket="" need_zai=0 need_cursor=0 patch_ready_only=${7:-0}
  local -a credential_names=() credential_values=()
  local -a members=()
  tmp=$(mktemp -d)
  if [[ ! $max_files =~ ^[0-9]+$ ]]; then
    echo "invalid publisher limit" >"$rdir/reason"
    rm -rf "$tmp"
    return 1
  fi
  listing=$(tar -tf "$5" 2>/dev/null) || {
    echo "guard: invalid fix output archive" >"$rdir/reason"
    rm -rf "$tmp"
    return 1
  }
  while IFS= read -r member; do
    case "$member" in
      .agent-fix/ | ./.agent-fix/ | .agent-fix/changes.json | ./.agent-fix/changes.json | \
        .agent-fix/patch.diff | ./.agent-fix/patch.diff | .agent-fix/summary.txt | ./.agent-fix/summary.txt)
        for previous in "${members[@]}"; do
          if [ "$previous" = "$member" ]; then
            echo "guard: duplicate fix output archive entry" >"$rdir/reason"
            rm -rf "$tmp"
            return 1
          fi
        done
        members+=("$member")
        ;;
      *)
        echo "guard: invalid fix output archive" >"$rdir/reason"
        rm -rf "$tmp"
        return 1
        ;;
    esac
  done <<<"$listing"
  member=""
  for path in "${members[@]}"; do
    if [[ $path == .agent-fix/changes.json || $path == ./.agent-fix/changes.json ]]; then member=$path; fi
  done
  if [ -z "$member" ] || ! tar -xOf "$5" "$member" >"$tmp/changes.json" 2>/dev/null; then
    echo "guard: missing changes.json" >"$rdir/reason"
    rm -rf "$tmp"
    return 1
  fi
  if ! fix_changes_valid "$tmp/changes.json"; then
    echo "guard: invalid changes.json" >"$rdir/reason"
    rm -rf "$tmp"
    return 1
  fi
  if ! jq -sc '.[0]' "$tmp/changes.json" >"$tmp/changes.normalized.json"; then
    echo "guard: invalid changes.json" >"$rdir/reason"
    rm -rf "$tmp"
    return 1
  fi
  changes="$tmp/changes.normalized.json"
  branch=$(job_get "$id" .branch)
  sha=$(job_get "$id" .expected_sha)
  if ! valid_job "$id" || [[ ! $sha =~ ^[0-9a-f]{40}$ ]]; then
    echo "invalid fix metadata" >"$rdir/reason"
    rm -rf "$tmp"
    return 1
  fi
  tool=$(job_get "$id" .tool)
  profile=$(tool_profile "$tool")
  mapfile -t credential_names < <(jq -r --arg t "$profile" '.[$t].env[]?' <<<"$AGENT_TASK_PROFILES")
  for name in "${credential_names[@]}"; do
    case "$name" in ZAI_SUBSCRIPTION_KEY) need_zai=1 ;; esac
    [ "$name" != CURSOR_API_KEY ] || need_cursor=1
  done
  if [ "$need_zai" -eq 1 ]; then
    zai_bucket=$(bao_req GET "$ZAI_BUCKET" "${6:-}") || zai_bucket=""
  fi
  if [ "$need_cursor" -eq 1 ]; then
    cursor_external_bucket=$(read_cursor_bucket "$(sandbox_role_for "$tool" fix)" "${6:-}") || cursor_external_bucket=""
  fi
  for name in "${credential_names[@]}"; do
    value=$(credential_value "$name")
    if [ -z "$value" ] || [[ $value == *$'\n'* ]]; then
      echo "guard: credential value unavailable" >"$rdir/reason"
      rm -rf "$tmp"
      return 1
    fi
    credential_values+=("$value")
  done
  router_key_field=$(jq -r --arg t "$profile" '.[$t].routerKeyField // empty' <<<"$AGENT_TASK_PROFILES")
  if [ -n "$router_key_field" ]; then
    value=$(field "$router_key_field")
    if [ -z "$value" ] || [[ $value == *$'\n'* ]] || [[ $value == *$'\r'* ]]; then
      echo "guard: credential value unavailable" >"$rdir/reason"
      rm -rf "$tmp"
      return 1
    fi
    credential_values+=("$value")
    JOB_REDACT_VALUES+=("$value")
    value=${AGENT_ROUTER_BASE_URL#*://}
    value=${value%%/*}
    [ -z "$value" ] || credential_values+=("$value")
  fi
  # Keep non-workflow policy refusals distinct so a .github edit only becomes
  # patch-ready when no other publish guard also applies.
  if jq -e --argjson max "$max_files" \
    'any(.deletions[].path; test("(^|/)(tests?|__tests__|spec|t)/|_tests?\\.|_spec\\.|\\.test\\.|\\.spec\\.|(^|/)(test_[^/]*|tests|conftest)\\.py$")) or
     (([.additions[].path, .deletions[].path] | length) > $max)' \
    "$changes" >/dev/null; then
    if jq -e 'any(.deletions[].path; test("(^|/)(tests?|__tests__|spec|t)/|_tests?\\.|_spec\\.|\\.test\\.|\\.spec\\.|(^|/)(test_[^/]*|tests|conftest)\\.py$"))' \
      "$changes" >/dev/null; then
      echo "guard: test deletion" >"$rdir/reason"
    else
      echo "guard: too many files" >"$rdir/reason"
    fi
    rm -rf "$tmp"
    return 1
  fi

  jq -r '.additions[].path' "$changes" >"$tmp/paths"
  mkdir "$tmp/scan"
  while IFS= read -r path; do
    base64_file="$tmp/new.b64"
    base_json="$tmp/base.json"
    new_json="$tmp/new.json"
    jq -r --arg p "$path" '.additions[] | select(.path == $p) | .contents' \
      "$changes" >"$base64_file" || {
      echo "guard: invalid base64 contents" >"$rdir/reason"
      rm -rf "$tmp"
      return 1
    }
    base64 -d "$base64_file" >"$tmp/new" 2>/dev/null || {
      echo "guard: invalid base64 contents" >"$rdir/reason"
      rm -rf "$tmp"
      return 1
    }
    if ! jq -Rs . <"$tmp/new" >"$new_json"; then
      echo "guard: invalid added file" >"$rdir/reason"
      rm -rf "$tmp"
      return 1
    fi
    for value in "${credential_values[@]}"; do
      if fix_contains_credential "$tmp/new" "$value"; then
        echo "guard: credential value" >"$rdir/reason"
        rm -rf "$tmp"
        return 1
      fi
    done
    # fix_changes_valid already refused absolute paths and . or .. segments.
    mkdir -p "$tmp/scan/$(dirname "$path")"
    cp "$tmp/new" "$tmp/scan/$path"
    api_path=$(fix_api_path "$path")
    if ! gh_status_get "$gh" "repos/$(job_get "$id" .repo)/contents/$api_path?ref=$sha"; then
      echo "guard: base file lookup failed" >"$rdir/reason"
      rm -rf "$tmp"
      return 1
    fi
    case "$GH_HTTP_STATUS" in
      200)
        if ! jq -e '.encoding == "base64" and (.content | type == "string")' \
          <<<"$GH_HTTP_BODY" >/dev/null; then
          if jq -e '.encoding == "none"' <<<"$GH_HTTP_BODY" >/dev/null; then
            echo "guard: base file too large" >"$rdir/reason"
          else
            echo "guard: base file response invalid" >"$rdir/reason"
          fi
          rm -rf "$tmp"
          return 1
        fi
        jq -r '.content | gsub("\\s"; "")' <<<"$GH_HTTP_BODY" >"$tmp/base.b64"
        if ! base64 -d "$tmp/base.b64" >"$tmp/base" 2>/dev/null || ! jq -Rs . <"$tmp/base" >"$base_json"; then
          echo "guard: base file response invalid" >"$rdir/reason"
          rm -rf "$tmp"
          return 1
        fi
        ;;
      404)
        jq -n '""' >"$base_json"
        ;;
      *)
        echo "guard: base file lookup failed" >"$rdir/reason"
        rm -rf "$tmp"
        return 1
        ;;
    esac
    suppression_rc=0
    if [[ $path =~ (^|/)(tests?|__tests__|spec|t)/|_tests?\.|_spec\.|\.test\.|\.spec\.|(^|/)(test_[^/]*|tests|conftest)\.py$ ]]; then
      fix_test_definitions_removed "$base_json" "$new_json" || suppression_rc=$?
      if [ "$suppression_rc" -eq 0 ]; then
        echo "guard: test removal" >"$rdir/reason"
        rm -rf "$tmp"
        return 1
      elif [ "$suppression_rc" -ne 1 ]; then
        echo "guard: test line comparison failed" >"$rdir/reason"
        rm -rf "$tmp"
        return 1
      fi
    fi
    suppression_rc=0
    fix_suppression_added "$base_json" "$new_json" || suppression_rc=$?
    if [ "$suppression_rc" -eq 0 ]; then
      echo "guard: suppression line" >"$rdir/reason"
      rm -rf "$tmp"
      return 1
    elif [ "$suppression_rc" -ne 1 ]; then
      echo "guard: added line comparison failed" >"$rdir/reason"
      rm -rf "$tmp"
      return 1
    fi
  done <"$tmp/paths"
  unset zai_bucket cursor_external_bucket value
  credential_values=()
  if ! fix_gitleaks "$tmp/scan"; then
    echo "guard: gitleaks" >"$rdir/reason"
    rm -rf "$tmp"
    return 1
  fi
  if jq -e 'any(.additions[].path, .deletions[].path; startswith(".github/"))' \
    "$changes" >/dev/null; then
    if jq -e 'any(.additions[].path, .deletions[].path; startswith(".github/workflows/"))' \
      "$changes" >/dev/null; then
      echo "guard: workflow path" >"$rdir/reason"
    else
      echo "guard: github path" >"$rdir/reason"
    fi
    rm -rf "$tmp"
    return 1
  fi
  if [ "$patch_ready_only" = 1 ]; then
    echo "guard: patch-ready exit without .github path" >"$rdir/reason"
    rm -rf "$tmp"
    return 1
  fi
  local commit_data gh_rc=0 request
  commit_data="$dir/commit-message.json"
  headline=$(jq -r .headline "$commit_data")
  attempt=$(jq -r .attempt "$commit_data")
  tier=$(jq -r .tier "$commit_data")
  signature=$(jq -r .signature "$commit_data")
  body=$(printf 'CI-Resolver-Attempt: %s\nCI-Resolver-Tier: %s\nCI-Resolver-Signature: %s\n\nAssisted-by: %s (nix-agent-sandbox)' \
    "$attempt" "$tier" "$signature" "$(job_get "$id" .tool)")
  if ! gh_status_get "$gh" "repos/$(job_get "$id" .repo)/git/ref/heads/$branch"; then
    echo "github branch lookup failed" >"$rdir/reason"
    rm -rf "$tmp"
    return 1
  fi
  case "$GH_HTTP_STATUS" in
    200) ;;
    404)
      request=$(jq -cn --arg r "refs/heads/$branch" --arg s "$sha" '{ref: $r, sha: $s}')
      resp=$(gh_write POST "$gh" "repos/$(job_get "$id" .repo)/git/refs" "$request" 2>/dev/null) || resp=""
      if [ -z "$resp" ]; then
        echo "head moved" >"$rdir/reason"
        rm -rf "$tmp"
        return 1
      fi
      created=1
      ;;
    *)
      echo "github branch lookup failed" >"$rdir/reason"
      rm -rf "$tmp"
      return 1
      ;;
  esac
  jq -n --slurpfile changes "$changes" --arg repo "$(job_get "$id" .repo)" \
    --arg branch "$branch" --arg sha "$sha" --arg headline "$headline" --arg body "$body" \
    --arg query 'mutation($input: CreateCommitOnBranchInput!) { createCommitOnBranch(input: $input) { commit { oid } } }' \
    '{query: $query, variables: {input: {branch: {repositoryNameWithOwner: $repo, branchName: $branch},
      expectedHeadOid: $sha, message: {headline: $headline, body: $body},
      fileChanges: {additions: $changes[0].additions, deletions: $changes[0].deletions}}}}' \
    >"$tmp/graphql.json" || {
    echo "github commit request invalid" >"$rdir/reason"
    rm -rf "$tmp"
    return 1
  }
  if ! curl -sS --fail-with-body --max-time 60 -X POST \
    -H @<(printf 'Authorization: Bearer %s\nAccept: application/vnd.github+json\nContent-Type: application/json\n' "$gh") \
    --data-binary @"$tmp/graphql.json" "$GITHUB_API/graphql" >"$tmp/graphql.response" 2>/dev/null; then gh_rc=1; fi
  resp=$(cat "$tmp/graphql.response" 2>/dev/null || true)
  if [ "$gh_rc" -ne 0 ] || jq -e '(.errors | type == "array" and length > 0) or (.data.createCommitOnBranch.commit.oid | type != "string")' \
    <<<"$resp" >/dev/null 2>&1; then
    if jq -er '[.errors[]?.message // ""] | join(" ") | test("(?i)(head.*moved|expected.*head|head.*expected|updated since)")' \
      <<<"$resp" >/dev/null 2>&1; then
      echo "head moved" >"$rdir/reason"
    else
      echo "github commit rejected" >"$rdir/reason"
    fi
    if [ "$created" = 1 ]; then
      curl -sS --max-time 30 -o /dev/null -X DELETE \
        -H @<(printf 'Authorization: Bearer %s\nAccept: application/vnd.github+json\n' "$gh") \
        "$GITHUB_API/repos/$(job_get "$id" .repo)/git/refs/heads/$branch" >/dev/null 2>&1 || true
    fi
    rm -rf "$tmp"
    return 1
  fi
  oid=$(jq -r '.data.createCommitOnBranch.commit.oid' <<<"$resp")
  if [[ ! $oid =~ ^[0-9a-f]{40}$ ]]; then
    echo "github commit response invalid" >"$rdir/reason"
    rm -rf "$tmp"
    return 1
  fi
  echo "$oid" >"$dir/commit"
  if [ "$created" = 1 ]; then
    if ! gh_status_get "$gh" "repos/$(job_get "$id" .repo)" || \
      [[ $GH_HTTP_STATUS != 200 ]]; then
      echo "default branch lookup failed" >"$rdir/reason"
      rm -rf "$tmp"
      return 1
    fi
    default_branch=$(jq -r '.default_branch // empty' <<<"$GH_HTTP_BODY")
    if [ -z "$default_branch" ]; then
      echo "default branch lookup failed" >"$rdir/reason"
      rm -rf "$tmp"
      return 1
    fi
    # Shell results open ready; other tools open draft.
    draft=true
    [ "$tool" != shell ] || draft=false
    request=$(jq -cn --argjson draft "$draft" --arg title "$headline" --arg head "$branch" --arg base "$default_branch" \
      '{title: $title, head: $head, base: $base, draft: $draft, body: "Agent-authored change."}')
    resp=$(gh_write POST "$gh" "repos/$(job_get "$id" .repo)/pulls" "$request" 2>/dev/null) || resp=""
    pr_url=$(jq -r '.html_url // empty' <<<"$resp")
    pr_repo=""
    pr_number=""
    if [[ $pr_url =~ ^https://github\.com/([^/]+)/([^/]+)/pull/([0-9]+)$ ]]; then
      pr_repo="${BASH_REMATCH[1]}/${BASH_REMATCH[2]}"
      pr_number=${BASH_REMATCH[3]}
    fi
    repo=$(job_get "$id" .repo)
    if [[ ${pr_repo,,} == "${repo,,}" ]] && [ -n "$pr_number" ]; then
      echo "$pr_url" >"$dir/pr_url"
    else
      echo "pull request identity invalid" >"$rdir/reason"
      rm -rf "$tmp"
      return 1
    fi
  fi
  echo succeeded >"$rdir/fix_state"
  rm -rf "$tmp"
}

# publish_fix <id> <run> <container> <service-token>: mint the write token
# only after the container has exited, then revoke it on every path.
publish_fix() {
  local id=$1 run=$2 cid=$3 tok=$4 repo bucket mint gh reason patch_ready_only=${5:-0}
  local rdir="$STATE_DIR/$1/runs/$2"
  local tmp request max_bytes="${AGENT_PUBLISH_MAX_BYTES:-8388608}" archive_size cp_rc rc=0
  repo=$(job_get "$id" .repo)
  tmp=$(mktemp -d)
  if [[ ! $max_bytes =~ ^[0-9]+$ ]]; then
    echo "invalid publisher limit" >"$rdir/reason"
    rm -rf "$tmp"
    return 1
  fi
  if ! docker cp "$cid:/home/agent/work/.agent-fix" - 2>"$tmp/cp.err" | \
    head -c "$((max_bytes + 1))" >"$tmp/fix.tar"; then cp_rc=1; else cp_rc=0; fi
  archive_size=$(wc -c <"$tmp/fix.tar")
  if [ "$archive_size" -gt "$max_bytes" ]; then
    echo "guard: output exceeds ${max_bytes} bytes" >"$rdir/reason"
    rm -rf "$tmp"
    return 1
  fi
  if [ "$cp_rc" -ne 0 ]; then
    if [[ $(<"$tmp/cp.err") == *"Could not find the file"* ]]; then
      echo no-change >"$rdir/fix_state"
      rm -rf "$tmp"
      return 0
    fi
    echo "fix outputs could not be copied" >"$rdir/reason"
    rm -rf "$tmp"
    return 1
  fi
  bucket=$(bao_req GET "$BUCKET" "$tok") || bucket=""
  request=$(jq -cn --arg o "${repo%%/*}" --arg r "${repo#*/}" --argjson read_only "$patch_ready_only" \
    '{org_name: $o, repositories: $r, permissions:
      (if $read_only == 1 then {contents: "read"} else {contents: "write", pull_requests: "write"} end)}')
  reason=$(repo_write_guard "$repo" "$tok") || {
    echo "$reason" >"$rdir/reason"
    rm -rf "$tmp"
    return 1
  }
  mint=$(bao_req POST github-agents/token "$tok" "$request") || mint=""
  gh=$(jq -r '.data.token // empty' <<<"$mint")
  if [ -z "$gh" ] || ! scope_ok "$gh" "$repo"; then
    if [ -n "$gh" ]; then gh_revoke "$gh"; fi
    echo "github token is not scoped to exactly $repo" >"$rdir/reason"
    rm -rf "$tmp"
    return 1
  fi
  if publish_fix_token "$id" "$run" "$cid" "$gh" "$tmp/fix.tar" "$tok" "$patch_ready_only"; then rc=0; else rc=$?; fi
  gh_revoke "$gh"
  rm -rf "$tmp"
  return "$rc"
}

# save_work <id> <run>: keep what a repo job changed, in every end state.
# Git reads the untrusted work tree in a container with no network and a
# read-only volume; nothing from it runs on the host. Writes
# $rdir/changes.json: {files, lines, patch}, or {unknown: true} when the
# volume cannot be read. The patch lives in $STATE_DIR/patches and outlasts
# the job state (AGENT_PATCH_RETENTION).
save_work() {
  local id=$1 rdir="$STATE_DIR/$1/runs/$2" name="$1-$2.patch" max="${AGENT_PATCH_MAX_BYTES:-8388608}" size counts
  local patch="$STATE_DIR/patches/$name"
  mkdir -p "$STATE_DIR/patches"
  chmod 700 "$STATE_DIR/patches"
  local rc=0
  docker run --rm --network none --read-only --cap-drop ALL \
    --security-opt no-new-privileges -e GIT_OPTIONAL_LOCKS=0 \
    -v "agent-job-$id:/w:ro" --entrypoint sh "$IMAGE" -c '
      # The entrypoint clones into repo/ inside the volume.
      cd /w/repo || exit 1
      g() { git -c safe.directory="$PWD" -c core.fsmonitor=false -c core.hooksPath=/dev/null "$@"; }
      g rev-parse --verify -q origin/HEAD >/dev/null || exit 1
      g diff --no-ext-diff --no-textconv --binary origin/HEAD || exit 1
      g ls-files -o --exclude-standard -z |
        while IFS= read -r -d "" f; do g diff --no-ext-diff --no-textconv --binary --no-index /dev/null "$f"; done
      exit 0' 2>/dev/null | head -c "$((max + 1))" >"$patch" || rc=$?
  # 141: head closed the pipe at the size cap.
  if [ "$rc" -ne 0 ] && [ "$rc" -ne 141 ]; then
    rm -f "$patch"
    echo '{"unknown": true}' >"$rdir/changes.json"
    return 0
  fi
  chmod 600 "$patch"
  size=$(stat -c %s "$patch")
  counts=$(jq -Rn '[inputs] | {files: (map(select(startswith("diff --git "))) | length),
    lines: (map(select(test("^[+-]") and (test("^(\\+\\+\\+|---) ") | not))) | length)}' "$patch" 2>/dev/null) ||
    counts='{"unknown": true}'
  if [ "$size" -eq 0 ]; then
    rm -f "$patch"
    name=""
  elif [ "$size" -gt "$max" ]; then
    # Over the cap: keep the counts of what was read, drop the cut patch.
    rm -f "$patch"
    name=""
    counts=$(jq -c '. + {over_cap: true}' <<<"$counts")
  fi
  jq -c --arg patch "$name" '. + {patch: $patch}' <<<"$counts" >"$rdir/changes.json"
}

# check_patch <id> <run> <service-token>: let `status` return the saved patch
# of a run, once it holds no credential of the job and no known secret format.
check_patch() {
  local rdir="$STATE_DIR/$1/runs/$2" patch="$STATE_DIR/patches/$1-$2.patch" tmp bucket key value clean=1
  [ -f "$patch" ] || return 0
  # The container reads its router key itself, so the key is not in JOB_REDACT_VALUES.
  bucket=$(bao_req GET "$BUCKET" "$3") || bucket=""
  key=$(jq -r --arg t "$(tool_profile "$(job_get "$1" .tool)")" '.[$t].routerKeyField // empty' <<<"$AGENT_TASK_PROFILES")
  key=$(field "$key")
  [ -n "$key" ] || clean=0
  for value in "$key" "${JOB_REDACT_VALUES[@]}"; do
    if fix_contains_credential "$patch" "$value"; then clean=0; fi
  done
  tmp=$(mktemp -d)
  cp "$patch" "$tmp/"
  if [ "$clean" = 1 ] && fix_gitleaks "$tmp"; then
    touch "$rdir/patch_checked"
  else
    echo "guard: the secret check refused the patch" >"$rdir/reason"
  fi
  rm -rf "$tmp"
}

# save_patch_ready_diff <id> <run> <container>: copy only the entrypoint's
# leak-scanned unified diff into the result store. No GitHub API write occurs.
save_patch_ready_diff() {
  local id=$1 run=$2 cid=$3 rdir="$STATE_DIR/$1/runs/$2"
  local max="${AGENT_PUBLISH_MAX_BYTES:-8388608}" tmp archive_size cp_rc=0 listing member patch_size path
  local patch_count=0
  tmp=$(mktemp -d)
  if [[ ! $max =~ ^[0-9]+$ ]]; then
    echo "invalid publisher limit" >"$rdir/reason"
    rm -rf "$tmp"
    return 1
  fi
  docker cp "$cid:/home/agent/work/.agent-fix" - 2>"$tmp/cp.err" | \
    head -c "$((max + 1))" >"$tmp/fix.tar" || cp_rc=$?
  archive_size=$(wc -c <"$tmp/fix.tar")
  if [ "$archive_size" -gt "$max" ]; then
    echo "guard: output exceeds ${max} bytes" >"$rdir/reason"
    rm -rf "$tmp"
    return 1
  fi
  if [ "$cp_rc" -ne 0 ]; then
    echo "patch-ready diff could not be copied" >"$rdir/reason"
    rm -rf "$tmp"
    return 1
  fi
  listing=$(tar -tf "$tmp/fix.tar" 2>/dev/null) || {
    echo "guard: invalid patch-ready archive" >"$rdir/reason"
    rm -rf "$tmp"
    return 1
  }
  member=""
  while IFS= read -r path; do
    case "$path" in
      .agent-fix/ | ./.agent-fix/) ;;
      .agent-fix/changes.json | ./.agent-fix/changes.json | \
        .agent-fix/summary.txt | ./.agent-fix/summary.txt) ;;
      .agent-fix/patch.diff | ./.agent-fix/patch.diff)
        member=$path
        patch_count=$((patch_count + 1))
        ;;
      *)
        echo "guard: invalid patch-ready archive" >"$rdir/reason"
        rm -rf "$tmp"
        return 1
        ;;
    esac
  done <<<"$listing"
  if [ "$patch_count" -ne 1 ] || ! tar -xOf "$tmp/fix.tar" "$member" >"$rdir/patch.diff" 2>/dev/null; then
    echo "guard: missing patch-ready diff" >"$rdir/reason"
    rm -f "$rdir/patch.diff"
    rm -rf "$tmp"
    return 1
  fi
  patch_size=$(wc -c <"$rdir/patch.diff")
  if [ "$patch_size" -eq 0 ] || [ "$patch_size" -gt "$max" ] ||
    ! grep -q '^diff --git ' "$rdir/patch.diff"; then
    echo "guard: invalid patch-ready diff" >"$rdir/reason"
    rm -f "$rdir/patch.diff"
    rm -rf "$tmp"
    return 1
  fi
  chmod 600 "$rdir/patch.diff"
  rm -rf "$tmp"
}

patch_ready_for_guard() {
  local id=$1 run=$2 cid=$3 rdir="$STATE_DIR/$1/runs/$2" guard_reason
  guard_reason=$(cat "$rdir/reason" 2>/dev/null || true)
  case "$guard_reason" in
    "guard: workflow path" | "guard: github path") ;;
    *) return 1 ;;
  esac
  if ! save_patch_ready_diff "$id" "$run" "$cid"; then return 1; fi
  echo "workflow paths need a trusted publisher" >"$rdir/reason"
}

# fallback_eligible <id> <run> <exit-code>: true when a rate-limited first
# zcode batch run gets one same-job retry; sets FALLBACK_TOOL.
fallback_eligible() {
  local id=$1 run=$2 code=$3 fallback_tool
  FALLBACK_TOOL=""
  [ "$(job_get "$id" '(.research // false)')" != true ] || return 1
  [ "$run" = 1 ] && [ "$code" = 76 ] || return 1
  [ "$(job_get "$id" .tty)" = false ] || return 1
  [ "$(job_get "$id" '(.mode // "start")')" = start ] || return 1
  [ "$(job_get "$id" .tool)" = zcode ] || return 1
  [ -z "$(job_get "$id" '.fallback_from // empty')" ] || return 1
  [ -f "$STATE_DIR/$id/runs/1/prompt" ] || return 1
  fallback_tool=${AGENT_DISPATCH_FALLBACK_TOOL-qwen-code}
  [ -n "$fallback_tool" ] && valid_tool "$fallback_tool" || return 1
  jq -e --arg t "$fallback_tool" '.[$t].batchCapable == true' \
    <<<"$AGENT_TASK_PROFILES" >/dev/null || return 1
  FALLBACK_TOOL=$fallback_tool
}

# fallback_not_started <id> <run> <token> <detail>: settle a fallback that
# never launched as failed and post the result once.
fallback_not_started() {
  local id=$1 run=$2 tok=$3 detail=$4 rdir now
  rdir="$STATE_DIR/$id/runs/$run"
  if [ ! -d "$rdir" ]; then
    run=1
    rdir="$STATE_DIR/$id/runs/1"
  fi
  mkdir -p "$rdir/final"
  now=$(date +%s)
  [ -f "$rdir/started" ] || echo "$now" >"$rdir/started"
  echo "fallback did not start: $detail" >"$rdir/reason"
  echo "$now" >"$rdir/ended"
  echo failed >"$rdir/state"
  launch_event "$id" end failed "fallback did not start" || true
  rm -f "$STATE_DIR/$id/runs/1/prompt"
  job_json "$id" | jq -c 'del(.output)' >>"$STATE_DIR/jobs.jsonl" || true
  notify "$id" "$run" "$tok" ||
    echo "agent-dispatch: $id: result notification incomplete" >&2
}

# settle_stale_retry <id> <run-dir>: fail a retry whose manager did not start.
# Refresh sends no notification because the job token lives only in the manager's memory.
settle_stale_retry() {
  local id=$1 rdir=$2 manager_pid ended now
  manager_pid=$(cat "$STATE_DIR/$id/manager/pid" 2>/dev/null || true)
  if [[ $manager_pid =~ ^[0-9]+$ ]] && kill -0 "$manager_pid" 2>/dev/null; then
    return 1
  fi
  if [ -z "$manager_pid" ]; then
    ended=$(cat "$rdir/ended" 2>/dev/null || true)
    if [[ $ended =~ ^[0-9]+$ ]]; then
      now=$(date +%s)
      [ $((now - ended)) -ge "$DISPATCH_NO_START_SECONDS" ] || return 1
    fi
  fi
  echo "fallback did not start: job manager unavailable after retrying" >"$rdir/reason"
  echo failed >"$rdir/state"
  launch_event "$id" end failed "fallback did not start" || true
  rm -f "$STATE_DIR/$id/runs/1/prompt"
  job_json "$id" | jq -c 'del(.output)' >>"$STATE_DIR/jobs.jsonl" || true
  return 0
}

redact_log_values() {
  local line value
  while IFS= read -r line || [ -n "$line" ]; do
    for value in "${JOB_REDACT_VALUES[@]}"; do
      # Skip short values to avoid masking normal text.
      [ "${#value}" -ge 8 ] || continue
      line=${line//"$value"/'[REDACTED]'}
    done
    printf '%s\n' "$line"
  done
}

# launch_event <id> <phase> <outcome> <reason> [tool] [model]: append a
# monitoring record without making spool availability part of job success.
launch_event() {
  local id=$1 phase=$2 outcome=$3 reason=$4 executor=${5:-} model=${6:-}
  # A refusal before a job exists still needs a spool directory the log shipper tails.
  local dir="${AGENT_SPOOL_DIR:-/var/lib/agent-sandbox/spool}/${1:-dispatch}/launch"
  if [ -z "$executor" ]; then
    executor=$(job_get "$id" '.tool // "none"' 2>/dev/null) || executor=none
    model=$(job_get "$id" '.model // ""' 2>/dev/null) || model=""
  fi
  [ -n "$executor" ] || executor=none
  valid_model_alias "$model" || model=""
  if ! mkdir -p "$dir" || ! {
    printf '%s\n' "$reason" | redact_log_values | jq -cn \
      --arg ts "$(date -u +%Y-%m-%dT%H:%M:%SZ)" --arg executor "$executor" \
      --arg tier "$model" --arg job_id "$id" --arg phase "$phase" --arg outcome "$outcome" \
      --arg labels "${AGENT_OTEL_RESOURCE_ATTRIBUTES:-}" \
      --rawfile reason /dev/stdin '
      {event: "agent_launch", ts: $ts, source: "dispatcher", executor: $executor,
       tier: $tier, job_id: $job_id, phase: $phase, outcome: $outcome,
       reason: ($reason | split("\n")[0] | gsub("\r"; "") |
         gsub("(?i)(?:authorization|host(?:name)?|ip(?:_address)?|[a-z0-9_-]*(?:key|token|secret|password|auth)[a-z0-9_-]*)[\\\"[:space:]]*[:=].*"; "<redacted>") |
         gsub("(?i)bearer[[:space:]]+[^[:space:]]+|[a-z][a-z0-9+.-]*://[^[:space:]]+|(?:[a-z0-9_-]+\\.)*[a-z0-9_-]+:[0-9]{1,5}|[a-z0-9_.-]+/[a-z0-9_./-]+"; "<redacted>") |
         gsub("(?i)\\[REDACTED\\]|gh[opsu]_[a-z0-9_-]+|github_pat_[a-z0-9_-]+|sk-[a-z0-9_-]+|[a-z0-9_-]{20,}|[a-z0-9_-]+(?:\\.[a-z0-9_-]+)+|[a-f0-9]*:[a-f0-9:]*:[a-f0-9:]*"; "<redacted>") |
         .[0:200])} +
      if $labels == "" then {} else
        ($labels | split(",") | map(split("=") | {(.[0]): .[1]}) | add) + {"service.name": $executor}
      end' >>"$dir/events.jsonl"
  }; then
    echo "agent-dispatch: launch event write failed" >&2
  fi
  return 0
}

# launch_started <id>: return success when the job stream contains its start record.
launch_started() {
  local path="${AGENT_SPOOL_DIR:-/var/lib/agent-sandbox/spool}/$1/launch/events.jsonl"
  [ -f "$path" ] && jq -se 'any(.[]; .phase == "start" and .outcome == "started")' "$path" >/dev/null
}

# launch_checkin <id> <elapsed> <progress> <evidence> <empty_checks>:
# append a progress check to the job's launch event stream.
launch_checkin() {
  local id=$1 elapsed=$2 progress=$3 evidence=$4 empty_checks=$5
  local dir="${AGENT_SPOOL_DIR:-/var/lib/agent-sandbox/spool}/$id/launch" tool repo model
  tool=$(job_get "$id" .tool 2>/dev/null) || tool=none
  repo=$(job_get "$id" .repo 2>/dev/null) || repo=""
  model=$(job_get "$id" '.model // ""' 2>/dev/null) || model=""
  valid_model_alias "$model" || model=""
  if ! mkdir -p "$dir" || ! jq -cn \
    --arg ts "$(date -u +%Y-%m-%dT%H:%M:%SZ)" --arg tool "$tool" --arg repo "$repo" \
    --arg model "$model" --arg job "$id" --argjson elapsed_s "$elapsed" \
    --argjson progress "$progress" --argjson evidence "$evidence" \
    --argjson empty_checks "$empty_checks" \
    '{event: "checkin", ts: $ts, source: "dispatcher", executor: $tool,
      tier: $model, job_id: $job, phase: "checkin", outcome: (if $progress then "progress" else "idle" end),
      reason: "", job: $job, tool: $tool, repo: $repo, elapsed_s: $elapsed_s,
      progress: $progress, evidence: $evidence, empty_checks: $empty_checks}' >>"$dir/events.jsonl"; then
    echo "agent-dispatch: launch check-in write failed" >&2
  fi
  return 0
}

# finalize <id> <run> [token] [classification] [event reason]: settle a run's
# terminal state once, remove its container (the volume stays for `continue`),
# and post the result. A fixed event reason keeps upstream failure text out of
# monitoring records.
finalize() {
  local id=$1 run=$2 tok=${3:-} classification=${4:-} event_reason=${5:-}
  local rdir="$STATE_DIR/$1/runs/$2" state cid code pr mode reason outcome error_line
  mkdir "$rdir/final" 2>/dev/null || return 0
  if [ "${#JOB_REDACT_VALUES[@]}" -eq 0 ] && [ -f "$rdir/redact-values" ]; then
    mapfile -t JOB_REDACT_VALUES <"$rdir/redact-values"
  fi
  code=$(cat "$rdir/exit" 2>/dev/null || true)
  cid=$(cat "$rdir/cid" 2>/dev/null || true)
  mode=$(job_get "$id" .mode 2>/dev/null || echo start)
  if [ -f "$rdir/reason" ]; then
    state=failed
  elif [ -e "$rdir/cancel" ]; then
    state=cancelled
  elif [ -e "$rdir/no_start" ]; then
    state=no_start
  elif [ -e "$rdir/stalled" ]; then
    state=stalled
  elif [ -e "$rdir/backstop" ]; then
    state=backstop
  elif [ -e "$rdir/timeout" ]; then
    state=timeout
  elif [ "$mode" = fix ] && [ "$code" = 67 ]; then
    if [ -n "$cid" ] && publish_fix "$id" "$run" "$cid" "$tok" 1; then
      state=failed
      echo "patch-ready exit without workflow path" >"$rdir/reason"
    elif [ -n "$cid" ] && patch_ready_for_guard "$id" "$run" "$cid"; then
      state='patch-ready'
    else
      state=failed
      [ -f "$rdir/reason" ] || echo "patch-ready output failed validation" >"$rdir/reason"
    fi
  elif [ "$code" = 0 ]; then
    if [ "$mode" = fix ]; then
      if [ -n "$cid" ] && publish_fix "$id" "$run" "$cid" "$tok"; then
        state=$(cat "$rdir/fix_state" 2>/dev/null || echo succeeded)
      elif [ -n "$cid" ] && patch_ready_for_guard "$id" "$run" "$cid"; then
        state='patch-ready'
      else
        state=failed
        [ -f "$rdir/reason" ] || echo "fix publish failed" >"$rdir/reason"
      fi
    else
      state=succeeded
    fi
  else
    state=failed
    # ZCode ends with 1 when the provider account has no balance (code 1113).
    if [ "$code" = 1 ] && [ -n "$cid" ] && [ "$(job_get "$id" .tool)" = zcode ] &&
      grep -q '^ProviderBusinessError: \[1113\]' <<<"$(docker logs --tail 200 "$cid" 2>&1)"; then
      code=76
      echo "$code" >"$rdir/exit"
    fi
    echo "exit ${code:-unknown}" >"$rdir/reason"
    if fallback_eligible "$id" "$run" "$code"; then state=retrying; fi
  fi
  if [ "$state" = failed ] && [ "$run" -gt 1 ] &&
    [ "$(job_get "$id" '.fallback_from // empty')" = zcode ] &&
    [ "$(cat "$rdir/state" 2>/dev/null || true)" != running ]; then
    reason=$(cat "$rdir/reason" 2>/dev/null || echo "launch failed")
    echo "fallback did not start: $reason" >"$rdir/reason"
  fi
  if [ -n "$cid" ]; then
    if [ "$mode" != fix ] && [ -n "$(job_get "$id" .repo)" ]; then
      pr=$(read_pr_url "$cid" "$(job_get "$id" .repo)")
      if [ -n "$pr" ]; then echo "$pr" >"$STATE_DIR/$id/pr_url"; fi
    fi
    if docker logs --tail 200 "$cid" 2>&1 | redact_log_values | jq -Rr \
      'gsub("(?i)(?<prefix>(?:authorization|x-vault-token):[[:space:]]*).*"; "\(.prefix)[REDACTED]") |
       gsub("(?i)(?<prefix>[A-Z0-9_.-]*(?:KEY|TOKEN|SECRET|PASSWORD|AUTH)[A-Z0-9_.-]*=).*"; "\(.prefix)[REDACTED]") |
       gsub("(?i)(?<prefix>\"[A-Z0-9_.-]*(?:KEY|TOKEN|SECRET|PASSWORD|AUTH)[A-Z0-9_.-]*\"[[:space:]]*:[[:space:]]*)\"[^\"]*\""; "\(.prefix)\"[REDACTED]\"") |
       gsub("ghs_[A-Za-z0-9_-]+|gho_[A-Za-z0-9_-]+|ghu_[A-Za-z0-9_-]+|github_pat_[A-Za-z0-9_-]+|sk-[A-Za-z0-9_-]+|(?i)bearer[[:space:]]+[^[:space:]]+"; "[REDACTED]")' \
      >"$rdir/log"; then
      :
    else
      : >"$rdir/log"
    fi
    chmod 600 "$rdir/log"
    if [ -n "$(job_get "$id" .repo)" ]; then save_work "$id" "$run"; fi
    if [ "$state" = succeeded ] && [ "$(job_get "$id" .trust_profile)" = trusted-local ]; then
      check_patch "$id" "$run" "$tok"
    fi
    docker rm -f "$cid" >/dev/null 2>&1 || true
  fi
  if [ "$state" = patch-ready ]; then
    cp "$rdir/patch.diff" "$rdir/result.txt"
    chmod 600 "$rdir/result.txt"
  else
    write_result_tail "$rdir"
  fi
  rm -f "$rdir/redact-values"
  date +%s >"$rdir/ended"
  reason=$(cat "$rdir/reason" 2>/dev/null || true)
  outcome=failed
  case "$state" in
    succeeded|patch-ready|no-change) outcome=ok ;;
    cancelled) reason=cancelled ;;
    timeout) outcome=timeout ;;
    no_start)
      outcome=no_start
      reason="no start record within $DISPATCH_NO_START_SECONDS seconds"
      event_reason=${event_reason:-$reason}
      echo "$reason" >"$rdir/reason"
      ;;
    stalled)
      outcome=stalled
      reason="no progress after three empty check-ins"
      event_reason=${event_reason:-$reason}
      echo "$reason" >"$rdir/reason"
      ;;
    backstop)
      outcome=backstop
      reason="$((DISPATCH_BACKSTOP_SECONDS / 3600))-hour backstop reached"
      event_reason=${event_reason:-$reason}
      echo "$reason" >"$rdir/reason"
      ;;
    failed)
      if [ "$classification" = refused ]; then
        outcome=refused
      elif [ -f "$rdir/log" ]; then
        # shortcut: the label comes from the last 20 log lines, so task output
        # that prints a provider error phrase can label an unrelated failure as
        # a limit; every such run still ends as a failure, and the router's own
        # 429 and budget metrics are the authoritative provider-limit count.
        error_line=$(tail -n 20 "$rdir/log" | jq -Rrs 'split("\n") as $lines |
          ([$lines[] | select(test("(?i)(^|[^0-9])429([^0-9]|$)|rate[ _-]*limit"))][0]) //
          ([$lines[] | select(test("(?i)insufficient[[:space:]_-]quota|quota[[:space:]_-]+exceeded|exceeded[[:space:]]+your[[:space:]]+current[[:space:]]+quota|out[[:space:]]+of[[:space:]]+credits|credit[[:space:]]+balance|usage[[:space:]_-]+limits?"))][0]) // ""')
        if [[ ${error_line,,} =~ (^|[^0-9])429([^0-9]|$)|rate[\ _-]*limit ]]; then
          outcome=rate_limited
          reason='provider rate limit'
        elif [[ ${error_line,,} =~ insufficient[[:space:]_-]quota|quota[[:space:]_-]+exceeded|exceeded[[:space:]]+your[[:space:]]+current[[:space:]]+quota|out[[:space:]]+of[[:space:]]+credits|credit[[:space:]]+balance|usage[[:space:]_-]+limits? ]]; then
          outcome=quota_exhausted
          reason='provider quota exhausted'
        fi
      fi
      ;;
  esac
  if [ "$state" = retrying ]; then
    outcome=rate_limited
    reason="zcode rate limited or without balance; retrying"
  fi
  launch_event "$id" end "$outcome" "${event_reason:-$reason}"
  # One line per finished run, for log collection. No model output. Written
  # before the state file, which is the signal that the run has settled.
  job_json "$id" | jq -c --arg state "$state" 'del(.output) | .state = $state' >>"$STATE_DIR/jobs.jsonl" || true
  echo "$state" >"$rdir/state"
  if [ -n "$tok" ] && [ "$state" != retrying ]; then
    notify "$id" "$run" "$tok" || echo "agent-dispatch: $id: result notification incomplete" >&2
  fi
}

# abort <id> <run> <reason> [job-token] [outcome]: fail the run closed and print
# the job JSON. A policy refusal passes its outcome to finalization.
abort() {
  echo "$3" >"$STATE_DIR/$1/runs/$2/reason"
  finalize "$1" "$2" "${4:-}" "${5:-}"
  if [ -n "${4:-}" ] && [ "$JOB_MANAGER" -eq 0 ]; then bao_revoke "$4"; fi
  job_json "$1"
}

# no_start_abort <id> <run> <token> <container> <wrapped-secret-id>:
# stop launch work after its start deadline expires or refresh settles it.
no_start_abort() {
  local id=$1 run=$2 tok=${3:-} cid=${4:-} wrapped=${5:-}
  local rdir="$STATE_DIR/$1/runs/$2" tries=0 state started now
  if [ ! -e "$rdir/no_start" ]; then
    started=$(cat "$rdir/started" 2>/dev/null || echo 0)
    now=$(date +%s)
    [ $((now - started)) -ge "$DISPATCH_NO_START_SECONDS" ] || return 0
    : >"$rdir/no_start"
  fi
  [ -d "$rdir/final" ] || finalize "$id" "$run" "$tok"
  while [ "$tries" -lt 50 ]; do
    state=$(cat "$rdir/state" 2>/dev/null || true)
    case "$state" in
      no_start | failed | cancelled | timeout | stalled | backstop | succeeded | patch-ready | no-change) break ;;
    esac
    [ -d "$rdir/final" ] || break
    sleep 0.1
    tries=$((tries + 1))
  done
  if [ -n "$cid" ]; then
    docker kill "$cid" >/dev/null 2>&1 || true
    docker rm -f "$cid" >/dev/null 2>&1 || true
  fi
  [ -z "$wrapped" ] || bao_revoke_wrap "$wrapped" || true
  if [ -n "$tok" ] && [ "$JOB_MANAGER" -eq 0 ]; then bao_revoke "$tok"; fi
  if [ "$JOB_MANAGER" -eq 1 ]; then JOB_ENDED=1 JOB_TOKEN_TTL=0; fi
  job_json "$id"
  return 1
}

# start_watch <id> <run>: settle a submission that has no start record after
# its one-minute launch window.
start_watch() {
  local id=$1 run=$2 rdir="$STATE_DIR/$1/runs/$2" started deadline now
  started=$(cat "$rdir/started" 2>/dev/null) || return 1
  [[ $started =~ ^[0-9]+$ ]] || return 1
  deadline=$((started + DISPATCH_NO_START_SECONDS))
  while [ ! -d "$rdir/final" ]; do
    launch_started "$id" && return 0
    now=$(date +%s)
    if [ "$now" -ge "$deadline" ]; then
      : >"$rdir/no_start"
      finalize "$id" "$run"
      return 0
    fi
    sleep 1
  done
}

abort_login() {
  local id=$1 run=$2 reason=$3
  echo "$reason" >"$STATE_DIR/$id/runs/$run/reason"
  finalize "$id" "$run" "" "" "credential login failed"
  notify_login_refused "$reason" || echo "agent-dispatch: $id: login refusal alert incomplete" >&2
  job_json "$id"
}

# container_args <id> <run> <tool> <repo> <continue> <tty> <mode>:
# the `docker create` arguments, into $args. Only non-secret values appear
# here.
container_args() {
  local proxy="${AGENT_PROXY_URL:-http://proxy:3128}" workspace profile model
  profile=$(tool_profile "$3")
  args=(
    --name "agent-$1-$2"
    --label "agent-dispatch.job=$1"
    --network "${AGENT_NETWORK:-agents}"
    -e "HTTP_PROXY=$proxy"
    -e "HTTPS_PROXY=$proxy"
    -e "http_proxy=$proxy"
    -e "https_proxy=$proxy"
    -e "NO_PROXY=127.0.0.1,localhost,::1"
    -e "no_proxy=127.0.0.1,localhost,::1"
    -e "AGENT_TOOL=$3"
    -e "AGENT_PROFILE=$profile"
    -e "AGENT_RUN_ID=$1"
    --memory "${AGENT_MEMORY:-$AGENT_MEMORY_DEFAULT}"
    --cpus "${AGENT_CPUS:-$AGENT_CPUS_DEFAULT}"
    --pids-limit "${AGENT_PIDS_LIMIT:-$AGENT_PIDS_LIMIT_DEFAULT}"
    --security-opt no-new-privileges
    --cap-drop ALL
  )
  if [ -n "${AGENT_OTEL_RESOURCE_ATTRIBUTES:-}" ]; then
    args+=(-e "OTEL_SERVICE_NAME=$3" -e "OTEL_RESOURCE_ATTRIBUTES=$AGENT_OTEL_RESOURCE_ATTRIBUTES")
  fi
  if [ -n "$4" ]; then
    args+=(-e AGENT_DISPATCHED_JOB=1 -e "AGENT_REPO=$4" -v "agent-job-$1:/home/agent/work")
  else
    workspace="$STATE_DIR/$1/runs/$2/work"
    mkdir -p "$workspace"
    printf '%s\n' "Public mirror repositories: \${GIT_MIRROR_URL}/<owner>/<repo>." >"$workspace/README.md"
    chmod 755 "$workspace"
    chmod 644 "$workspace/README.md"
    args+=(-e AGENT_PUBLIC_MIRROR=1 -v "$workspace:/home/agent/work:ro")
  fi
  if [ "$7" = fix ]; then
    args+=(--label agent-dispatch.mode=fix -e AGENT_MODE=fix
      -e "AGENT_BRANCH=$(job_get "$1" .branch)"
      -e "AGENT_EXPECTED_SHA=$(job_get "$1" .expected_sha)")
  fi
  if [ "$(job_get "$1" '(.research // false)')" = true ]; then args+=(-e AGENT_RESEARCH=1); fi
  if [ "$5" = 1 ]; then args+=(-e AGENT_CONTINUE=1); fi
  if [ "$6" = 1 ]; then args+=(--interactive --tty -e AGENT_TTY=1); fi
  model=$(job_get "$1" 'if has("model") then .model else null end')
  if [ "$model" = null ]; then model=${AGENT_MODEL:-}; fi
  if qwen_cloud_tool "$3" && valid_model_alias "$model"; then
    args+=(-e "AGENT_MODEL=$model")
  fi
  args+=("$IMAGE")
}

# deliver <cid> <prompt> <mode>: the run's secrets (NAME=value lines) and prompt, as
# files owned by the container's uid 1000, streamed in with `docker cp`.
# Uses the caller's $names, $bucket, $gh and optional router key.
deliver() {
  local tmp name value rc=0 repo=${4:-} tracker_access=${5:-true}
  local package_index_authority
  tmp=$(mktemp -d)
  {
    JOB_REDACT_VALUES=()
    if [ -n "$repo" ]; then
      if [ "$3" != fix ]; then
        printf 'GH_TOKEN=%s\nGITHUB_TOKEN=%s\n' "$gh" "$gh"
        JOB_REDACT_VALUES+=("$gh")
      fi
      printf 'BAO_ADDR=%s\nSANDBOX_ROLE_ID=%s\nSANDBOX_WRAPPED_SECRET_ID=%s\n' \
        "$BAO_ADDR" "$sandbox_role_id" "$sandbox_wrapped_secret_id"
      JOB_REDACT_VALUES+=("$sandbox_role_id" "$sandbox_wrapped_secret_id")
      printf 'GIT_MIRROR_URL=%s\n' "$GIT_MIRROR_URL"
      if [ "$tracker_access" = true ]; then
        printf 'VIKUNJA_URL=%s\nZAMMAD_URL=%s\n' "$VIKUNJA_URL" "$ZAMMAD_URL"
      fi
    else
      printf 'GIT_MIRROR_URL=%s\n' "$GIT_MIRROR_URL"
    fi
    if [ -n "${AGENT_PACKAGE_INDEX_URL:-}" ]; then
      if single_line "$AGENT_PACKAGE_INDEX_URL"; then
        printf 'UV_INDEX_URL=%s\nPIP_INDEX_URL=%s\n' \
          "$AGENT_PACKAGE_INDEX_URL" "$AGENT_PACKAGE_INDEX_URL"
        case "${AGENT_PACKAGE_INDEX_URL,,}" in
          http://*)
            package_index_authority=${AGENT_PACKAGE_INDEX_URL#*://}
            package_index_authority=${package_index_authority%%[/?#]*}
            package_index_authority=${package_index_authority##*@}
            case "$package_index_authority" in
              \[* ) ;;
              *)
                package_index_authority=${package_index_authority%%:*}
                if [ -n "$package_index_authority" ]; then
                  printf 'PIP_TRUSTED_HOST=%s\n' "$package_index_authority"
                else
                  rc=1
                fi
                ;;
            esac
            ;;
        esac
      else
        rc=1
      fi
    fi
    for name in "${names[@]}"; do
      value=$(credential_value "$name")
      single_line "$value" || rc=1
      printf '%s=%s\n' "$name" "$value"
      [ -z "$value" ] || JOB_REDACT_VALUES+=("$value")
    done
    if [ -n "$router_key_field" ]; then
      printf 'AGENT_ROUTER_BASE_URL=%s\n' "$AGENT_ROUTER_BASE_URL"
    fi
  } >"$tmp/.agent-env"
  chmod 600 "$tmp/.agent-env"
  printf '%s' "$2" >"$tmp/.agent-prompt"
  if [ "$rc" = 0 ]; then
    tar --numeric-owner --owner=1000 --group=1000 -C "$tmp" -cf - .agent-env .agent-prompt |
      docker cp - "$1:/home/agent/" >/dev/null || rc=1
  fi
  rm -rf "$tmp"
  return "$rc"
}

# run_job <id> <run> <prompt>: log in, mint, create, deliver, start, and hand
# the run to a detached waiter. Prints the job JSON; fails closed.
run_job() {
  local id=$1 run=$2 prompt=$3 rdir="$STATE_DIR/$1/runs/$2"
  local tool repo profile mode tty tty_login trusted_local=0 cont=0 login tok lease bucket zai_bucket="" cursor_external_bucket="" mint gh="" cid name request tracker_access
  local router_key_field="" sandbox_role_id="" sandbox_wrapped_secret_id="" sandbox_role="" role_mode role_response wrapped_response reason value worktree_snapshot
  local -a names args
  JOB_REDACT_VALUES=()
  tool=$(job_get "$id" .tool)
  profile=$(tool_profile "$tool")
  repo=$(job_get "$id" .repo)
  mode=$(job_get "$id" '(.mode // "start")')
  tty=$(job_get "$id" 'if .tty then 1 else 0 end')
  if [ "$(job_get "$id" '(.trust_profile // "")')" = trusted-local ] || \
    { [ "$mode" = fix ] && local_tool "$tool"; }; then
    trusted_local=1
  fi
  # A terminal session of a login tool: the user signs in by hand, so the
  # container gets no router key and no provider key.
  tty_login=0
  if [ "$tty" = 1 ] && jq -e --arg t "$profile" '.[$t].ttyLogin == true' <<<"$AGENT_TASK_PROFILES" >/dev/null; then
    tty_login=1
  fi
  if ! jq -e --arg t "$profile" 'has($t)' <<<"$AGENT_TASK_PROFILES" >/dev/null; then
    abort "$id" "$run" "no task profile for $tool"
    return 1
  fi
  if ! jq -e --arg t "$profile" '
    (.[$t] | type == "object") and
    (if (.[$t] | has("trackerAccess")) then (.[$t].trackerAccess | type == "boolean") else true end)
  ' <<<"$AGENT_TASK_PROFILES" >/dev/null; then
    abort "$id" "$run" "task profile trackerAccess must be boolean"
    return 1
  fi
  tracker_access=$(jq -r --arg t "$profile" \
    'if (.[$t] | has("trackerAccess")) then .[$t].trackerAccess else true end' \
    <<<"$AGENT_TASK_PROFILES")
  if [ "$tty_login" = 1 ]; then tracker_access=true; fi
  if [ "$run" != 1 ]; then cont=1; fi
  date +%s >"$rdir/started"
  echo starting >"$rdir/state"
  if ! setsid -f "$0" __start_watch "$id" "$run" </dev/null \
    >>"$STATE_DIR/$id/dispatch.log" 2>&1; then
    abort "$id" "$run" "start monitor start failed"
    return 1
  fi

  if [ "$run" = 1 ]; then
    if ! service_login; then
      abort_login "$id" "$run" "$reason"
      return 1
    fi
    tok=$(jq -r '.auth.client_token' <<<"$login")
    lease=$(jq -r '.auth.lease_duration // 0' <<<"$login")
  else
    tok=${4:-}
    lease=$JOB_TOKEN_TTL
  fi
  unset login
  [ -n "$tok" ] || {
    abort "$id" "$run" "job token is empty"
    return 1
  }
  bucket=$(bao_req GET "$BUCKET" "$tok") || {
    abort "$id" "$run" "bucket read failed" "$tok"
    return 1
  }
  mapfile -t names < <(jq -r --arg t "$profile" '.[$t].env[]?' <<<"$AGENT_TASK_PROFILES")
  for name in "${names[@]}"; do
    if [ "$name" = ZAI_SUBSCRIPTION_KEY ]; then
      zai_bucket=$(bao_req GET "$ZAI_BUCKET" "$tok") || {
        abort "$id" "$run" "Z.ai credential read failed" "$tok"
        return 1
      }
      break
    fi
  done
  if [ "$tty_login" = 1 ]; then names=(); fi
  for name in "${names[@]}"; do
    value=$(credential_value "$name")
    [ "$name" != CURSOR_API_KEY ] || continue
    if [ -n "$value" ] && single_line "$value"; then :; else
      abort "$id" "$run" "profile credential is missing or invalid" "$tok"
      return 1
    fi
  done
  router_key_field=$(jq -r --arg t "$profile" '.[$t].routerKeyField // empty' <<<"$AGENT_TASK_PROFILES")
  if [ "$tty_login" = 1 ]; then router_key_field=""; fi
  if [ -n "$router_key_field" ]; then
    if [ -z "${AGENT_ROUTER_BASE_URL:-}" ] || [[ $AGENT_ROUTER_BASE_URL == *$'\n'* ]] || \
      [[ $AGENT_ROUTER_BASE_URL == *$'\r'* ]]; then
      abort "$id" "$run" "router configuration is missing or invalid" "$tok"
      return 1
    fi
  fi

  if [ -z "${BAO_ADDR:-}" ] || [ -z "${GIT_MIRROR_URL:-}" ] || \
    ! single_line "$BAO_ADDR" || ! single_line "$GIT_MIRROR_URL" || \
    [[ ! $BAO_ADDR =~ ^https?://[^[:space:]]+$ ]]; then
    abort "$id" "$run" "sandbox service configuration is missing or invalid" "$tok"
    return 1
  fi
  if [ "$tracker_access" = true ] && \
    { [ -z "${VIKUNJA_URL:-}" ] || [ -z "${ZAMMAD_URL:-}" ] || \
      ! single_line "$VIKUNJA_URL" || ! single_line "$ZAMMAD_URL"; }; then
    abort "$id" "$run" "sandbox service configuration is missing or invalid" "$tok"
    return 1
  fi

  if [ -n "$repo" ]; then
  if [ "$mode" = fix ]; then
    request=$(jq -cn --arg o "${repo%%/*}" --arg r "${repo#*/}" \
      '{org_name: $o, repositories: $r, permissions: {contents: "read"}}')
    mint=$(bao_req POST github-agents/token "$tok" "$request") || {
      abort "$id" "$run" "github token mint refused for $repo" "$tok"
      return 1
    }
  else
  if [ "$trusted_local" != 1 ]; then
    reason=$(repo_write_guard "$repo" "$tok") || {
      if [ "$reason" = "repository property ai-untrusted-ok must be exactly true" ]; then
        abort "$id" "$run" "$reason" "$tok" refused
      else
        abort "$id" "$run" "$reason" "$tok"
      fi
      return 1
    }
  fi
  # One repo, contents + pull requests only (no workflow edits). The
  # org name and repository travel as strings, the form the policy matches.
  mint=$(bao_req POST github-agents/token "$tok" "$(jq -cn --arg o "${repo%%/*}" --arg r "${repo#*/}" \
    '{org_name: $o, repositories: $r,
      permissions: {contents: "write", pull_requests: "write"}}')") || {
    abort "$id" "$run" "github token mint refused for $repo" "$tok"
    return 1
  }
  fi
  gh=$(jq -r '.data.token // empty' <<<"$mint")
  if [ -z "$gh" ] || ! single_line "$gh" || ! scope_ok "$gh" "$repo"; then
    if [ -n "$gh" ]; then gh_revoke "$gh"; fi
    abort "$id" "$run" "github token is not scoped to exactly $repo" "$tok" refused
    return 1
  fi
  reason=$(repo_guard "$gh" "$repo" "$trusted_local")
  if [ -n "$reason" ]; then
    gh_revoke "$gh"
    abort "$id" "$run" "$reason" "$tok" refused
    return 1
  fi
  if [ "$mode" = fix ]; then
    gh_revoke "$gh"
    gh=""
  fi

  # A research job publishes nothing, so it starts with the read role.
  role_mode=$mode
  if [ "$(job_get "$id" '(.research // false)')" = true ]; then role_mode=research; fi
  sandbox_role=$(sandbox_role_for "$tool" "$role_mode")
  role_response=$(bao_req GET "auth/approle/role/$sandbox_role/role-id" "$tok") || {
    abort "$id" "$run" "sandbox role lookup failed" "$tok"
    return 1
  }
  sandbox_role_id=$(jq -r '.data.role_id // empty' <<<"$role_response")
  if [ -z "$sandbox_role_id" ] || ! single_line "$sandbox_role_id"; then
    abort "$id" "$run" "sandbox role lookup returned no role ID" "$tok"
    return 1
  fi
  for name in "${names[@]}"; do
    if [ "$name" = CURSOR_API_KEY ]; then
      cursor_external_bucket=$(read_cursor_bucket "$sandbox_role" "$tok" "$sandbox_role_id") || {
        abort "$id" "$run" "Cursor credential read failed" "$tok"
        return 1
      }
      value=$(credential_value CURSOR_API_KEY)
      if [ -n "$value" ] && ! single_line "$value"; then
        abort "$id" "$run" "profile credential is missing or invalid" "$tok"
        return 1
      fi
      break
    fi
  done
  wrapped_response=$(bao_wrap_req "$sandbox_role" "$tok") || {
    abort "$id" "$run" "sandbox SecretID wrapping failed" "$tok"
    return 1
  }
  sandbox_wrapped_secret_id=$(jq -r '.wrap_info.token // empty' <<<"$wrapped_response")
  if [ -z "$sandbox_wrapped_secret_id" ] || ! single_line "$sandbox_wrapped_secret_id"; then
    abort "$id" "$run" "sandbox SecretID wrapping returned no token" "$tok"
    return 1
  fi
  fi

  if ! no_start_abort "$id" "$run" "$tok" "" "$sandbox_wrapped_secret_id"; then return 1; fi
  echo "$DISPATCH_BACKSTOP_SECONDS" >"$rdir/backstop_seconds"
  echo "$lease" >"$rdir/ttl"
  container_args "$id" "$run" "$tool" "$repo" "$cont" "$tty" "$mode"
  cid=$(docker create "${args[@]}") || {
    if [ -n "$sandbox_wrapped_secret_id" ]; then bao_revoke_wrap "$sandbox_wrapped_secret_id"; fi
    abort "$id" "$run" "container create failed" "$tok"
    return 1
  }
  echo "$cid" >"$rdir/cid"
  if ! no_start_abort "$id" "$run" "$tok" "$cid" "$sandbox_wrapped_secret_id"; then return 1; fi
  deliver "$cid" "$prompt" "$mode" "$repo" "$tracker_access" || {
    if [ -n "$sandbox_wrapped_secret_id" ]; then bao_revoke_wrap "$sandbox_wrapped_secret_id"; fi
    abort "$id" "$run" "credential delivery failed" "$tok"
    return 1
  }
  # Refresh can finalize a stopped job after its in-memory manager is gone.
  if ! (umask 077 && printf '%s\n' "${JOB_REDACT_VALUES[@]}" >"$rdir/redact-values") ||
    ! chmod 600 "$rdir/redact-values"; then
    rm -f "$rdir/redact-values"
    abort "$id" "$run" "credential redaction handoff failed" "$tok"
    return 1
  fi
  if ! no_start_abort "$id" "$run" "$tok" "$cid" "$sandbox_wrapped_secret_id"; then return 1; fi
  worktree_snapshot=$(worktree_fingerprint "$id" 2>/dev/null || true)
  if [ -n "$worktree_snapshot" ]; then printf '%s\n' "$worktree_snapshot" >"$rdir/worktree-start"; fi
  # A cancel that arrived before the container started: settle it without starting.
  if [ -e "$rdir/cancel" ]; then
    if [ -n "$sandbox_wrapped_secret_id" ]; then bao_revoke_wrap "$sandbox_wrapped_secret_id"; fi
    finalize "$id" "$run" "$tok"
    if [ -n "$tok" ] && [ "$JOB_MANAGER" -eq 0 ]; then bao_revoke "$tok"; fi
    job_json "$id"
    return 1
  fi
  if ! no_start_abort "$id" "$run" "$tok" "$cid" "$sandbox_wrapped_secret_id"; then return 1; fi
  docker start "$cid" >/dev/null || {
    if [ -n "$sandbox_wrapped_secret_id" ]; then bao_revoke_wrap "$sandbox_wrapped_secret_id"; fi
    abort "$id" "$run" "container start failed" "$tok"
    return 1
  }
  if ! no_start_abort "$id" "$run" "$tok" "$cid" "$sandbox_wrapped_secret_id"; then return 1; fi
  launch_event "$id" start started ""
  # A cancel that landed after the check above could not kill a container that had not started.
  if [ -e "$rdir/cancel" ]; then docker kill "$cid" >/dev/null 2>&1 || true; fi
  unset bucket zai_bucket cursor_external_bucket value role_response wrapped_response sandbox_role_id sandbox_wrapped_secret_id
  echo running >"$rdir/state"

  if [ "$JOB_MANAGER" -eq 1 ]; then
    job_json "$id"
    return 0
  fi

  # The waiter receives the token on stdin and retains it in memory for the
  # entire job. It alone renews, notifies, and starts later continuations.
  mkdir "$STATE_DIR/$id/manager" || {
    abort "$id" "$run" "job manager already exists" "$tok"
    return 1
  }
  if ! printf '%s\n' "$tok" "${JOB_REDACT_VALUES[@]}" | setsid -f "$0" __job "$id" "$run" \
    >>"$STATE_DIR/$id/dispatch.log" 2>&1; then
    rmdir "$STATE_DIR/$id/manager" 2>/dev/null || true
    abort "$id" "$run" "job manager start failed" "$tok"
    return 1
  fi
  job_json "$id"
}

# worktree_fingerprint <id>: hash repository commits and file contents in the
# job volume without running any work-tree files.
worktree_fingerprint() {
  local id=$1 output
  output=$(docker run --rm --network none --read-only --cap-drop ALL \
    --security-opt no-new-privileges -e GIT_OPTIONAL_LOCKS=0 \
    -v "agent-job-$id:/w:ro" --entrypoint sh "$IMAGE" -c '
      # The entrypoint clones into repo/ inside the volume.
      cd /w/repo || exit 1
      g() { git -c safe.directory="$PWD" -c core.fsmonitor=false -c core.hooksPath=/dev/null "$@"; }
      commit=$(g rev-parse --verify -q HEAD) || exit 1
      metadata=$(find . -path ./.git -prune -o -type f -printf "%p %m %s %T@\n") || exit 1
      files=$(find . -path ./.git -prune -o -type f -print0 | sort -z | xargs -0 -r sha256sum) || exit 1
      links=$(find . -path ./.git -prune -o -type l -printf "%p -> %l\n") || exit 1
      printf "%s\n%s\n%s\n%s\n" "$commit" "$metadata" "$files" "$links" | sha256sum
    ' 2>/dev/null) || return 1
  output=${output%% *}
  [[ $output =~ ^[[:xdigit:]]{64}$ ]] || return 1
  printf '%s' "$output"
}

# wait_run <id> <run> <token>: check progress every five minutes, renew the
# in-memory job token while it runs, and enforce the four-hour backstop.
wait_run() {
  local id=$1 run=$2 tok=$3 rdir="$STATE_DIR/$1/runs/$2" cid code rc ttl step
  local now end deadline expiry slice renewed lease job_end=0 checkin_at last_checkin renew_at start_deadline has_start=0
  local log_bytes current_worktree worktree_snapshot elapsed empty_checks=0 progress evidence
  JOB_ENDED=0
  cid=$(cat "$rdir/cid")
  ttl=$(cat "$rdir/ttl")
  now=$(date +%s)
  deadline=$((now + $(cat "$rdir/backstop_seconds")))
  expiry=$deadline
  if [ "$ttl" -gt 0 ]; then expiry=$((now + ttl)); fi
  step=$((ttl / 2))
  if [ "$step" -lt 1 ]; then step=1; fi
  checkin_at=$((now + DISPATCH_CHECKIN_SECONDS))
  last_checkin=$(cat "$rdir/started")
  renew_at=$((now + step))
  start_deadline=$(($(cat "$rdir/started") + DISPATCH_NO_START_SECONDS))
  if launch_started "$id"; then has_start=1; fi
  worktree_snapshot=$(cat "$rdir/worktree-start" 2>/dev/null || true)
  [ -n "$worktree_snapshot" ] || worktree_snapshot=$(worktree_fingerprint "$id" 2>/dev/null || true)
  while :; do
    now=$(date +%s)
    if [ "$now" -ge "$deadline" ]; then
      : >"$rdir/backstop"
      job_end=1
      docker kill "$cid" >/dev/null 2>&1 || true
      break
    fi
    if [ "$has_start" -eq 0 ] && [ "$now" -ge "$start_deadline" ]; then
      : >"$rdir/no_start"
      job_end=1
      docker kill "$cid" >/dev/null 2>&1 || true
      break
    fi
    if [ "$now" -ge "$expiry" ]; then
      : >"$rdir/timeout"
      job_end=1
      docker kill "$cid" >/dev/null 2>&1 || true
      break
    fi
    if [ "$ttl" -gt 0 ] && [ "$now" -ge "$renew_at" ]; then
      renewed=$(bao_req POST auth/token/renew-self "$tok" '{}') || renewed=""
      lease=$(jq -r '.auth.lease_duration // 0' <<<"$renewed" 2>/dev/null) || lease=0
      if [ "${lease:-0}" -le 0 ]; then
        echo "service token renewal failed" >"$rdir/reason"
        job_end=1
        docker kill "$cid" >/dev/null 2>&1 || true
        break
      fi
      ttl=$lease
      JOB_TOKEN_TTL=$lease
      step=$((ttl / 2))
      if [ "$step" -lt 1 ]; then step=1; fi
      now=$(date +%s)
      expiry=$((now + ttl))
      renew_at=$((now + step))
    fi
    end=$((deadline < expiry ? deadline : expiry))
    if [ "$now" -ge "$checkin_at" ]; then
      progress=false
      evidence='[]'
      log_bytes=$(docker logs --since "$last_checkin" "$cid" 2>/dev/null | wc -c | tr -d '[:space:]') || log_bytes=0
      if [[ $log_bytes =~ ^[0-9]+$ ]] && [ "$log_bytes" -gt 0 ]; then
        progress=true
        evidence='["container_logs"]'
      fi
      current_worktree=$(worktree_fingerprint "$id" 2>/dev/null || true)
      if [ -n "$current_worktree" ] && [ -n "$worktree_snapshot" ] && \
        [ "$current_worktree" != "$worktree_snapshot" ]; then
        progress=true
        if [ "$evidence" = '[]' ]; then
          evidence='["worktree_changes"]'
        else
          evidence='["container_logs","worktree_changes"]'
        fi
      fi
      if [ "$progress" = true ]; then
        empty_checks=0
      else
        empty_checks=$((empty_checks + 1))
      fi
      elapsed=$((now - $(cat "$rdir/started")))
      launch_checkin "$id" "$elapsed" "$progress" "$evidence" "$empty_checks"
      last_checkin=$now
      checkin_at=$((now + DISPATCH_CHECKIN_SECONDS))
      if [ -n "$current_worktree" ]; then worktree_snapshot=$current_worktree; fi
      if [ "$empty_checks" -ge "$DISPATCH_STALLED_CHECKS" ]; then
        : >"$rdir/stalled"
        job_end=1
        docker kill "$cid" >/dev/null 2>&1 || true
        break
      fi
    fi
    slice=$((end - now))
    if [ "$ttl" -gt 0 ] && [ "$slice" -gt "$step" ]; then slice=$step; fi
    if [ "$slice" -gt $((checkin_at - now)) ]; then slice=$((checkin_at - now)); fi
    if [ "$ttl" -gt 0 ] && [ "$slice" -gt $((renew_at - now)) ]; then slice=$((renew_at - now)); fi
    if [ "$has_start" -eq 0 ] && [ "$slice" -gt $((start_deadline - now)) ]; then
      slice=$((start_deadline - now))
    fi
    rc=0
    code=$(timeout "$slice" docker wait "$cid") || rc=$?
    if [ "$rc" -eq 0 ]; then
      echo "$code" >"$rdir/exit"
      break
    fi
    # Anything but a slice running out is a docker error: finalize fails it.
    [ "$rc" -eq 124 ] || break
  done
  finalize "$id" "$run" "$tok"
  now=$(date +%s)
  JOB_TOKEN_TTL=$((expiry - now))
  if [ "$JOB_TOKEN_TTL" -lt 0 ]; then JOB_TOKEN_TTL=0; fi
  if [ "$job_end" -eq 1 ]; then JOB_ENDED=1 JOB_TOKEN_TTL=0; fi
}

# The manager owns the token for the job's lifetime. Continue requests are
# non-secret prompt files in new run directories; the token never touches disk.
job_loop() {
  local id=$1 run=$2 tok="" credential rdir latest next prompt now idle_until manager_dir fallback_tool
  manager_dir="$STATE_DIR/$id/manager"
  IFS= read -r tok || true
  JOB_REDACT_VALUES=()
  while IFS= read -r credential; do JOB_REDACT_VALUES+=("$credential"); done
  if [ -z "$tok" ]; then
    rm -f "$STATE_DIR/$id/runs/1/prompt"
    rmdir "$manager_dir" 2>/dev/null || true
    return 1
  fi
  JOB_MANAGER=1
  printf '%s\n' "$$" >"$manager_dir/pid"
  trap 'rm -f "$STATE_DIR/$id/runs/1/prompt"; if [ -n "$tok" ]; then bao_revoke "$tok"; fi; rmdir "$manager_dir" 2>/dev/null || true' EXIT
  trap 'exit 0' HUP INT TERM

  while [ -d "$STATE_DIR/$id" ]; do
    rdir="$STATE_DIR/$id/runs/$run"
    if [ ! -d "$rdir/final" ] && [ -f "$rdir/cid" ]; then
      wait_run "$id" "$run" "$tok"
      [ "$JOB_ENDED" -eq 0 ] || break
      if [ "$(cat "$rdir/state" 2>/dev/null || true)" = retrying ]; then
        if fallback_eligible "$id" "$run" "$(cat "$rdir/exit" 2>/dev/null || true)"; then
          fallback_tool=$FALLBACK_TOOL
          if [ -e "$rdir/cancel" ]; then
            echo "cancelled before fallback start" >"$rdir/reason"
            date +%s >"$rdir/ended"
            echo cancelled >"$rdir/state"
            launch_event "$id" end cancelled "cancelled before fallback start" "$fallback_tool"
            job_json "$id" | jq -c 'del(.output)' >>"$STATE_DIR/jobs.jsonl" || true
            notify "$id" "$run" "$tok" ||
              echo "agent-dispatch: $id: result notification incomplete" >&2
            rm -f "$rdir/prompt"
            break
          fi
          prompt=$(cat "$rdir/prompt"; printf '.')
          prompt=${prompt%.}
          next=$((run + 1))
          if mkdir "$STATE_DIR/$id/runs/$next"; then
            date +%s >"$STATE_DIR/$id/runs/$next/started"
            if [ -e "$rdir/cancel" ]; then : >"$STATE_DIR/$id/runs/$next/cancel"; fi
            if jq --arg tool "$fallback_tool" \
              '.tool = $tool | .fallback_from = "zcode"' \
              "$STATE_DIR/$id/job.json" >"$STATE_DIR/$id/job.json.tmp" &&
              chmod 600 "$STATE_DIR/$id/job.json.tmp" &&
              mv "$STATE_DIR/$id/job.json.tmp" "$STATE_DIR/$id/job.json"; then
              rm -f "$rdir/prompt"
              echo "agent-dispatch: $id: retrying zcode with $fallback_tool" >&2
              run=$next
              if ! run_job "$id" "$run" "$prompt" "$tok" &&
                [ ! -d "$STATE_DIR/$id/runs/$run/final" ]; then
                fallback_not_started "$id" "$run" "$tok" "dispatcher refused the fallback run"
              fi
              continue
            fi
            rm -f "$STATE_DIR/$id/job.json.tmp"
            rmdir "$STATE_DIR/$id/runs/$next" 2>/dev/null || true
            fallback_not_started "$id" "$next" "$tok" "job metadata update failed"
          else
            fallback_not_started "$id" "$next" "$tok" "fallback run directory could not be created"
          fi
          if [ -d "$STATE_DIR/$id/runs/$next" ]; then run=$next; fi
        else
          fallback_not_started "$id" "$run" "$tok" "fallback eligibility was lost before start"
        fi
      fi
      rm -f "$STATE_DIR/$id/runs/1/prompt"
    fi
    idle_until=$(($(date +%s) + JOB_TOKEN_TTL))

    while [ -d "$STATE_DIR/$id" ]; do
      [ ! -e "$STATE_DIR/$id/end" ] || break 2
      now=$(date +%s)
      if [ "$now" -ge "$idle_until" ]; then break 2; fi
      latest=$(latest_run "$id")
      if [ "$latest" -gt "$run" ]; then
        next=$latest
        rdir="$STATE_DIR/$id/runs/$next"
        if [ -f "$rdir/prompt" ]; then
          prompt=$(cat "$rdir/prompt"; printf '.')
          prompt=${prompt%.}
          rm -f "$rdir/prompt"
          run=$next
          run_job "$id" "$run" "$prompt" "$tok" || true
          break
        fi
      fi
      sleep 1
    done
  done

  rm -f "$STATE_DIR/$id/runs/1/prompt"
  bao_revoke "$tok"
  tok=""
  JOB_MANAGER=0
  trap - EXIT
  rmdir "$manager_dir" 2>/dev/null || true
}

job_exists() {
  valid_job "$1" || refuse "invalid job id"
  [ -f "$STATE_DIR/$1/job.json" ] || {
    jq -cn --arg job "$1" '{job: $job, error: "no such job"}'
    exit 1
  }
}

decode_header_value() {
  local value=$1 i=0 char hex code
  decoded_value=""
  while [ "$i" -lt "${#value}" ]; do
    char=${value:$i:1}
    case "$char" in
      +) decoded_value+=" "; i=$((i + 1)) ;;
      %)
        hex=${value:$((i + 1)):2}
        [[ $hex =~ ^[0-9A-Fa-f]{2}$ ]] || return 1
        code=$((16#$hex))
        [ "$code" -ge 32 ] && [ "$code" -ne 127 ] || return 1
        printf -v char '%b' "\\x$hex"
        decoded_value+="$char"
        i=$((i + 3))
        ;;
      [-A-Za-z0-9._~]) decoded_value+="$char"; i=$((i + 1)) ;;
      *) return 1 ;;
    esac
  done
}

parse_fix_prompt() {
  local header=${1%%$'\n'*} rest re
  local encoded
  re='^CI-RESOLVER headline=([-A-Za-z0-9._~+]|%[0-9A-Fa-f]{2})+ attempt=([1-9]) tier=(t[123]) signature=([0-9a-f]{12})$'
  [[ $header =~ $re ]] || return 1
  encoded=${header#CI-RESOLVER headline=}
  encoded=${encoded%% attempt=*}
  attempt=${BASH_REMATCH[2]}
  tier=${BASH_REMATCH[3]}
  signature=${BASH_REMATCH[4]}
  decode_header_value "$encoded" || return 1
  headline=$decoded_value
  re='^(build|chore|ci|docs|feat|fix|perf|refactor|revert|style|test)(\([a-z0-9-]+\))?(!)?: .{1,100}$'
  [[ $headline =~ $re ]] || return 1
  rest=${1#*$'\n'}
  [ "$rest" != "$1" ] || return 1
  fix_task=$rest
}

cmd_start() {
  local tty=0 trust_profile="" model="" model_set=0 research=0 tool profile repo="" prompt="" id dir reason
  if [ "${1:-}" = --tty ]; then
    tty=1
    shift
  fi
  if [ "$tty" = 1 ]; then
    case $# in
      1) tool=$1 ;;
      2) tool=$1 repo=$2 ;;
      *) usage ;;
    esac
  else
    while [ "${1:-}" = --profile ] || [ "${1:-}" = --model ] || [ "${1:-}" = --research ]; do
      case "$1" in
        --profile)
          [ -z "$trust_profile" ] && [ "${2:-}" = trusted-local ] || refuse "unknown start profile"
          trust_profile=$2
          shift 2
          ;;
        --model)
          [ "$model_set" -eq 0 ] && [ $# -ge 2 ] || refuse "invalid AGENT_MODEL"
          model=$2
          model_set=1
          shift 2
          ;;
        --research)
          [ "$research" = 0 ] || refuse "duplicate research flag"
          research=1
          shift
          ;;
      esac
    done
    [ $# -ge 1 ] || usage
    tool=$1
    shift
    while [ "${1:-}" = --profile ] || [ "${1:-}" = --model ] || [ "${1:-}" = --research ]; do
      case "$1" in
        --profile)
          [ -z "$trust_profile" ] && [ "${2:-}" = trusted-local ] || refuse "unknown start profile"
          trust_profile=$2
          shift 2
          ;;
        --model)
          [ "$model_set" -eq 0 ] && [ $# -ge 2 ] || refuse "invalid AGENT_MODEL"
          model=$2
          model_set=1
          shift 2
          ;;
        --research)
          [ "$research" = 0 ] || refuse "duplicate research flag"
          research=1
          shift
          ;;
      esac
    done
    [ $# -eq 2 ] || usage
    repo=$1 prompt=$2
  fi
  valid_tool "$tool" || refuse "unknown tool"
  if [ "$research" = 1 ]; then
    [ "$tool" = zcode ] || refuse "--research requires zcode"
    [ -z "$trust_profile" ] || refuse "--research cannot be combined with trusted-local"
  fi
  profile=$(tool_profile "$tool")
  if [ "$model_set" -eq 1 ]; then
    qwen_cloud_tool "$tool" || refuse "AGENT_MODEL is only supported for Qwen Cloud tools"
    valid_model_alias "$model" || refuse "invalid AGENT_MODEL"
  elif qwen_cloud_tool "$tool" && valid_model_alias "${AGENT_MODEL:-}"; then
    model=$AGENT_MODEL
  fi
  if [ -n "$trust_profile" ] && ! local_tool "$tool"; then
    refuse "trusted-local profile requires a -local tool"
  fi
  if [ -n "$repo" ]; then
    valid_repo "$repo" || refuse "invalid owner/repo"
    reason=$(repo_scope_guard "$repo")
    if [ -n "$reason" ]; then
      launch_event "" end refused "$reason" "$tool" "$model"
      refuse "$reason"
    fi
  else
    [ "$tty" = 1 ] && [ "$tool" = zcode ] || refuse "terminal sessions without a repository are only available for zcode"
  fi
  if [ "$tty" = 0 ]; then
    valid_text "$prompt" || refuse "invalid prompt"
    [[ ${prompt%%$'\n'*} != CI-RESOLVER* ]] || refuse "CI-RESOLVER header requires fix"
    # A batch job needs a profile the operator marks batchCapable.
    if ! jq -e --arg t "$profile" '.[$t].batchCapable == true' <<<"$AGENT_TASK_PROFILES" >/dev/null; then
      reason="$tool runs only as a terminal session (--tty)"
      launch_event "" end refused "$reason" "$tool" "$model"
      refuse "$reason"
    fi
  else
    if ! jq -e --arg t "$profile" '.[$t].ttyLogin == true' <<<"$AGENT_TASK_PROFILES" >/dev/null; then
      reason="$tool has no terminal session"
      launch_event "" end refused "$reason" "$tool" "$model"
      refuse "$reason"
    fi
  fi
  id="j-$(rand_hex 8)"
  dir="$STATE_DIR/$id"
  mkdir -p "$STATE_DIR"
  mkdir "$dir"
  mkdir -p "$dir/runs/1"
  if [ "$tty" = 0 ]; then
    if ! printf '%s' "$prompt" >"$dir/runs/1/prompt" ||
      ! chmod 600 "$dir/runs/1/prompt"; then
      rm -f "$dir/runs/1/prompt"
      launch_event "$id" end failed "could not secure original prompt" "$tool" "$model"
      refuse "could not secure original prompt"
    fi
  fi
  jq -n --arg job "$id" --arg tool "$tool" --arg repo "$repo" --arg profile "$trust_profile" --arg model "$model" \
    --argjson t "$tty" --argjson research "$research" \
    '{job: $job, tool: $tool, repo: $repo, tty: ($t == 1), trust_profile: $profile, model: $model} +
      (if $research == 1 then {research: true} else {} end)' \
    >"$dir/job.json"
  if ! run_job "$id" 1 "$prompt"; then
    rm -f "$dir/runs/1/prompt"
    return 1
  fi
  if [ "$tty" = 1 ]; then attach "$id"; fi
}

cmd_fix() {
  local tool profile repo branch sha raw_prompt prompt id dir cap running count=0 line tier reason model=""
  [ $# -eq 5 ] || usage
  tool=$1 repo=$2 branch=$3 sha=$4 raw_prompt=$5
  [[ $tool != -* ]] || refuse "unknown tool"
  # shell is fix-only, so it stays out of valid_tool (the start and client list).
  [ "$tool" = shell ] || valid_tool "$tool" || refuse "unknown tool"
  if qwen_cloud_tool "$tool" && valid_model_alias "${AGENT_MODEL:-}"; then model=$AGENT_MODEL; fi
  profile=$(tool_profile "$tool")
  valid_repo "$repo" || refuse "invalid owner/repo"
  valid_branch "$branch" || refuse "invalid branch"
  [[ $sha =~ ^[0-9a-f]{40}$ ]] || refuse "invalid expected sha"
  parse_fix_prompt "$raw_prompt" || refuse "invalid CI-RESOLVER header"
  if { [ "$tier" = t1 ] && [ "$tool" != shell ]; } || \
    { [ "$tier" != t1 ] && [ "$tool" = shell ]; }; then
    refuse "invalid CI-RESOLVER header"
  fi
  prompt=$fix_task
  valid_text "$prompt" || refuse "invalid prompt"
  reason=$(repo_scope_guard "$repo")
  if [ -n "$reason" ]; then
    launch_event "" end refused "$reason" "$tool" "$model"
    refuse "$reason"
  fi
  # shell runs the workbook's deterministic command and needs no model credential.
  if [ "$tool" != shell ] && ! jq -e --arg t "$profile" '.[$t].batchCapable == true' <<<"$AGENT_TASK_PROFILES" >/dev/null; then
    reason="$tool runs only as a terminal session"
    launch_event "" end refused "$reason" "$tool" "$model"
    refuse "$reason"
  fi
  cap=${AGENT_FIX_MAX_CONCURRENT:-3}
  if [[ ! $cap =~ ^[0-9]+$ ]]; then
    reason="invalid AGENT_FIX_MAX_CONCURRENT"
    launch_event "" end refused "$reason" "$tool" "$model"
    refuse "$reason"
  fi
  running=$(docker ps --quiet --filter label=agent-dispatch.mode=fix --filter status=running) || {
    launch_event "" end failed "concurrency check failed" "$tool" "$model"
    jq -cn '{error: "concurrency check failed"}'
    return 1
  }
  while IFS= read -r line; do
    [ -n "$line" ] && count=$((count + 1))
  done <<<"$running"
  if [ "$count" -ge "$cap" ]; then
    launch_event "" end refused busy "$tool" "$model"
    jq -cn '{error: "busy"}'
    return 75
  fi
  id="j-$(rand_hex 8)"
  dir="$STATE_DIR/$id"
  mkdir -p "$STATE_DIR"
  mkdir "$dir"
  mkdir -p "$dir/runs/1"
  jq -n --arg job "$id" --arg tool "$tool" --arg repo "$repo" --arg branch "$branch" \
    --arg sha "$sha" --arg model "$model" '{job: $job, tool: $tool, repo: $repo, tty: false, model: $model,
      mode: "fix", branch: $branch, expected_sha: $sha}' >"$dir/job.json"
  jq -n --arg headline "$headline" --arg attempt "$attempt" --arg tier "$tier" \
    --arg signature "$signature" '{headline: $headline, attempt: $attempt, tier: $tier, signature: $signature}' \
    >"$dir/commit-message.json"
  run_job "$id" 1 "$prompt" || return 1
}

# attach <id>: the caller's terminal joins the running container. The waiter
# still owns the job. When the session ends early (hang-up or detach), the
# container is killed and the run settles as cancelled.
attach() {
  local rdir="$STATE_DIR/$1/runs/1" cid
  cid=$(cat "$rdir/cid")
  trap 'end_session "$rdir" "$cid"; exit 0' HUP INT TERM
  docker attach --detach-keys ctrl-^,ctrl-^ "$cid" || true
  end_session "$rdir" "$cid"
}

end_session() {
  if [ "$(docker inspect -f '{{.State.Running}}' "$2" 2>/dev/null)" = true ]; then
    : >"$1/cancel"
    docker kill "$2" >/dev/null 2>&1 || true
  fi
}

cmd_continue() {
  local id last next dir rdir manager_pid prompt tries=0 reason
  [ $# -eq 2 ] || usage
  id=$1
  valid_job "$id" || refuse "invalid job id"
  valid_text "$2" || refuse "invalid message"
  job_exists "$id"
  [ "$(job_get "$id" '(.mode // "start")')" != fix ] || refuse "fix jobs run once; start a new job"
  reason=$(repo_scope_guard "$(job_get "$id" .repo)")
  if [ -n "$reason" ]; then
    launch_event "$id" end refused "$reason"
    refuse "$reason"
  fi
  if [ "$(job_get "$id" .tty)" = true ]; then
    refuse "a terminal job ends with its session"
  fi
  dir="$STATE_DIR/$id"
  last=$(latest_run "$id")
  [ -d "$dir/runs/$last/final" ] || {
    job_json "$id"
    echo "agent-dispatch: job is still running" >&2
    exit 1
  }
  # The state file, written last by finalize, is what marks a run settled.
  case "$(cat "$dir/runs/$last/state" 2>/dev/null || true)" in
    succeeded | patch-ready | no-change | failed | cancelled | timeout | stalled | no_start | backstop) ;;
    *)
      job_json "$id"
      echo "agent-dispatch: job is still running" >&2
      exit 1
      ;;
  esac
  manager_pid=$(cat "$dir/manager/pid" 2>/dev/null || true)
  if [[ ! $manager_pid =~ ^[0-9]+$ ]] || ! kill -0 "$manager_pid" 2>/dev/null; then
    launch_event "$id" end refused "job token is unavailable; start a new job"
    refuse "job token is unavailable; start a new job"
  fi
  next=$((last + 1))
  rdir="$dir/runs/$next"
  mkdir "$rdir" 2>/dev/null || {
    echo "agent-dispatch: job is busy" >&2
    exit 1
  }
  date +%s >"$rdir/started"
  echo starting >"$rdir/state"
  printf '%s' "$2" >"$rdir/prompt"
  chmod 600 "$rdir/prompt"
  while [ "$tries" -lt 50 ]; do
    [ -f "$rdir/cid" ] || [ -d "$rdir/final" ] && break
    manager_pid=$(cat "$dir/manager/pid" 2>/dev/null || true)
    if [[ ! $manager_pid =~ ^[0-9]+$ ]] || ! kill -0 "$manager_pid" 2>/dev/null; then
      echo "job token expired" >"$rdir/reason"
      finalize "$id" "$next"
      job_json "$id"
      echo "agent-dispatch: job token is unavailable; start a new job" >&2
      exit 1
    fi
    sleep 0.1
    tries=$((tries + 1))
  done
  job_json "$id"
}

cmd_cancel() {
  local id=$1 rdir cid state
  job_exists "$id"
  rdir="$STATE_DIR/$id/runs/$(latest_run "$id")"
  state=$(cat "$rdir/state" 2>/dev/null || true)
  # The state file, written last by finalize, is what marks a run settled; a run mid-finalize still takes a cancel.
  case "$state" in
    succeeded | patch-ready | no-change | failed | cancelled | timeout | stalled | no_start | backstop)
      job_json "$id"
      echo "agent-dispatch: job is not running" >&2
      exit 1
      ;;
  esac
  : >"$rdir/cancel"
  # A continuation run may have been created meanwhile; mark the latest run too.
  if [ "$STATE_DIR/$id/runs/$(latest_run "$id")" != "$rdir" ]; then
    rdir="$STATE_DIR/$id/runs/$(latest_run "$id")"
    : >"$rdir/cancel"
  fi
  cid=$(cat "$rdir/cid" 2>/dev/null || true)
  if [ -n "$cid" ]; then docker kill "$cid" >/dev/null 2>&1 || true; fi
  job_json "$id" | jq -c '.state = "cancelling"'
}

# check: one login, then revoke, so a credential that stops working alerts
# before a job needs it.
cmd_check() {
  local login reason
  if ! service_login; then
    notify_login_refused "$reason" || echo "agent-dispatch: check: login refusal alert incomplete" >&2
    jq -cn --arg r "$reason" '{login: "refused", reason: $r}'
    return 1
  fi
  bao_revoke "$(jq -r '.auth.client_token' <<<"$login")"
  jq -cn '{login: "ok"}'
}

# refresh: settle runs whose waiter is gone, then prune finished jobs older
# than AGENT_DISPATCH_RETENTION seconds (container, volume and state).
cmd_refresh() {
  local now mtime dir id rdir cid status ended manager_pid i age start_recorded keep="${AGENT_DISPATCH_RETENTION:-86400}"
  local -a settled=() pruned=()
  now=$(date +%s)
  for dir in "$STATE_DIR"/patches/*.patch; do
    # A concurrent prune can remove the file after the glob matched it.
    mtime=$(stat -c %Y "$dir" 2>/dev/null) || continue
    if [ $((now - mtime)) -ge "${AGENT_PATCH_RETENTION:-1209600}" ]; then rm -f "$dir"; fi
  done
  for dir in "$STATE_DIR"/j-*; do
    id=${dir##*/}
    if ! valid_job "$id" || [ ! -f "$dir/job.json" ]; then continue; fi
    rdir="$dir/runs/$(latest_run "$id")"
    if [ ! -d "$rdir/final" ]; then
      cid=$(cat "$rdir/cid" 2>/dev/null || true)
      age=$((now - $(cat "$rdir/started" 2>/dev/null || echo "$now")))
      start_recorded=0
      launch_started "$id" && start_recorded=1
      if [ "$start_recorded" -eq 0 ] && [ "$age" -ge "$DISPATCH_NO_START_SECONDS" ]; then
        # A submitted job without a start record expires after one minute.
        : >"$rdir/no_start"
      elif [ -z "$cid" ]; then
        [ "$age" -ge 600 ] || continue
        echo "launch interrupted" >"$rdir/reason"
      else
        status=$(docker inspect -f '{{.State.Status}}' "$cid" 2>/dev/null || echo gone)
        case "$status" in
          running | restarting | paused) continue ;;
          created)
            [ "$age" -ge 600 ] || continue
            # The manager can be alive between creating the container and starting it.
            manager_pid=$(cat "$dir/manager/pid" 2>/dev/null || true)
            if [[ $manager_pid =~ ^[0-9]+$ ]] && kill -0 "$manager_pid" 2>/dev/null; then
              continue
            fi
            echo "launch interrupted" >"$rdir/reason"
            ;;
          *) docker inspect -f '{{.State.ExitCode}}' "$cid" >"$rdir/exit" 2>/dev/null || rm -f "$rdir/exit" ;;
        esac
      fi
      finalize "$id" "${rdir##*/}"
      if [ "$(cat "$rdir/state" 2>/dev/null || true)" = retrying ]; then
        settle_stale_retry "$id" "$rdir" || true
      fi
      settled+=("$id")
    else
      if [ "$(cat "$rdir/state" 2>/dev/null || true)" = retrying ]; then
        if settle_stale_retry "$id" "$rdir"; then
          settled+=("$id")
        fi
        continue
      fi
      ended=$(cat "$rdir/ended" 2>/dev/null || echo "$now")
      if [ $((now - ended)) -ge "$keep" ]; then
        : >"$dir/end"
        manager_pid=$(cat "$dir/manager/pid" 2>/dev/null || true)
        if [[ $manager_pid =~ ^[0-9]+$ ]] && kill -0 "$manager_pid" 2>/dev/null; then
          for ((i = 0; i < 50; i++)); do
            [ -d "$dir/manager" ] || break
            sleep 0.1
          done
        fi
        if [ -n "$(job_get "$id" .repo)" ]; then
          docker volume rm -f "agent-job-$id" >/dev/null 2>&1 || true
        fi
        rm -rf "$dir"
        pruned+=("$id")
      fi
    fi
  done
  jq -cn --arg s "${settled[*]}" --arg p "${pruned[*]}" \
    '{settled: ($s | split(" ") | map(select(. != ""))),
      pruned: ($p | split(" ") | map(select(. != "")))}'
}

cmd="${1:-}"
[ $# -gt 0 ] && shift

case "$cmd" in
  start) cmd_start "$@" ;;
  fix) cmd_fix "$@" ;;
  continue) cmd_continue "$@" ;;
  status)
    [ $# -eq 1 ] || usage
    job_exists "$1"
    status_json "$1"
    ;;
  cancel)
    [ $# -eq 1 ] || usage
    cmd_cancel "$1"
    ;;
  refresh)
    [ $# -eq 0 ] || usage
    cmd_refresh
    ;;
  check)
    [ $# -eq 0 ] || usage
    cmd_check
    ;;
  __job)
    # Internal: the detached job manager run_job starts. Not reachable over SSH.
    if [ $# -ne 2 ] || ! valid_job "$1" || [[ ! $2 =~ ^[0-9]+$ ]]; then usage; fi
    job_loop "$1" "$2"
    ;;
  __start_watch)
    # Internal: watch a submission for its start record. Not reachable over SSH.
    if [ $# -ne 2 ] || ! valid_job "$1" || [[ ! $2 =~ ^[0-9]+$ ]]; then usage; fi
    start_watch "$1" "$2"
    ;;
  *) usage ;;
esac
