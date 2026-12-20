# The `agent` dispatch CLI (wrapped by writeShellApplication).
#
# Launches the agent image with Apple `container` (preferred on macOS) or
# Docker — locally, or on the docker-host VM via --host (DOCKER_HOST=ssh://).
# Autonomy comes from the image, not from how the host shell was blessed.

IMAGE="${AGENT_IMAGE:-ghcr.io/jpe-nix/nix-agent-sandbox/agent:latest}"

# Per-run transcript spool root on a --host docker daemon. A host-side log
# shipper can tail this tree to keep each run's session records after the
# --rm container is destroyed; the host provisioning creates the root and
# prunes old runs.
SPOOL_DIR="${AGENT_SPOOL_DIR:-/var/lib/agent-sandbox/spool}"

usage() {
  cat >&2 <<'EOF'
usage:
  agent run [--tool claude|codex|qwen|zcode|opencode|cursor-agent]
            [--host fqdn] [--profile name] [--no-oauth] <prompt...>
  agent shell [--host fqdn]

Runs the prompt fully autonomously inside a disposable container (--rm).

The workstation's subscription-OAuth credentials for the selected --tool
are injected into the container per run (never baked into the image, never
passed via -e): claude prefers an exported CLAUDE_CODE_OAUTH_TOKEN (from
`claude setup-token`; a long-lived token, so no per-run file copy needed),
else ~/.claude/.credentials.json, else the macOS Keychain "Claude
Code-credentials" item; codex reads ${CODEX_HOME:-~/.codex}/auth.json.
This needs the docker runtime — Apple `container` has no stdin-tar `cp`, so
injection is refused there. Missing or expired Claude credentials are a hard
failure naming what to refresh, not a silent skip. API-key tools use their
task profile and do not take the OAuth path.

--host runs on that Docker host over SSH (DOCKER_HOST=ssh://fqdn) and
attaches the container to its egress-allowlisted network (AGENT_NETWORK,
default "agents"; proxy AGENT_PROXY_URL, default http://proxy:3128).

--profile selects a task profile (lib.taskProfiles): each environment
variable it names is forwarded from the caller's environment and must be
set.

Routed tools receive AGENT_ROUTER_BASE_URL and AGENT_ROUTER_KEY from their
task profile. Override the image with AGENT_IMAGE.

On the docker runtime, autonomous runs are capped and hardened (defaults
baked in nix/agent-cli.nix, overridable per run): AGENT_MEMORY (8g),
AGENT_CPUS (4), AGENT_PIDS_LIMIT (512), plus no-new-privileges + cap-drop
ALL, and a wall-clock AGENT_TIMEOUT (3600s) after which the container is
killed. The container also runs a gitleaks scan on its staged diff before
any push and aborts on a finding.
EOF
  exit 64
}

runtime() {
  # A remote --host is Docker-only; Apple `container` has no remote engine.
  if [ -n "${DOCKER_HOST:-}" ]; then
    echo docker
  elif command -v container >/dev/null 2>&1; then
    echo container
  elif command -v docker >/dev/null 2>&1; then
    echo docker
  else
    echo "agent: need Apple 'container' or docker on PATH" >&2
    exit 69
  fi
}

# Forward only the credentials that are actually set, plus any extra names
# passed as arguments (a task profile's variables). Values are passed
# explicitly (KEY=VALUE) because Apple `container` does not support
# bare-name env passthrough the way docker does.
env_flags() {
  local tool="${1:-}" var
  shift || true
  local -a fixed_vars=()
  case "$tool" in
    zcode | opencode | cursor-agent)
      fixed_vars=(AGENT_ROUTER_BASE_URL AGENT_ROUTER_KEY)
      ;;
    qwen | qwen-code | qwen-code-qwencloud | qwen-code-local | opencode-qwen | opencode-qwencloud)
      fixed_vars=()
      ;;
    *)
      fixed_vars=(ANTHROPIC_API_KEY OPENAI_API_KEY CLAUDE_CODE_OAUTH_TOKEN)
      ;;
  esac
  for var in "${fixed_vars[@]}" "$@"; do
    if [ -n "${!var:-}" ]; then
      printf -- '-e\n%s=%s\n' "$var" "${!var}"
    fi
  done
}

# Variable names a task profile requires (empty for no profile).
# Call as `vars="$(profile_vars "$profile")" || exit 64`.
profile_vars() {
  [ -n "$1" ] || return 0
  jq -r --arg p "$1" \
    'if has($p) then .[$p].env[] else error("agent: unknown --profile \($p)") end' \
    <<<"${AGENT_TASK_PROFILES:?run the nix-built agent, which bakes in the task profiles}"
}

require_tool_profile() {
  case "$1" in
    qwen | zcode | opencode | cursor-agent)
      [ "$2" = "$1" ] || {
        echo "agent: routed tool '$1' requires its matching task profile." >&2
        return 64
      }
      ;;
    qwen-code)
      case "$2" in
        qwen-code | qwen-code-qwencloud | qwen-code-local) ;;
        *)
          echo "agent: routed tool '$1' requires a qwen-code profile." >&2
          return 64
          ;;
      esac
      ;;
    qwen-code-qwencloud)
      case "$2" in
        qwen-code | qwen-code-qwencloud) ;;
        *)
          echo "agent: routed tool '$1' requires a qwen-code-qwencloud profile." >&2
          return 64
          ;;
      esac
      ;;
    qwen-code-local)
      [ "$2" = qwen-code-local ] || {
        echo "agent: routed tool '$1' requires the qwen-code-local profile." >&2
        return 64
      }
      ;;
    opencode-qwen)
      case "$2" in
        opencode-qwen | opencode-qwencloud) ;;
        *)
          echo "agent: routed tool '$1' requires an opencode-qwen profile." >&2
          return 64
          ;;
      esac
      ;;
    opencode-qwencloud)
      case "$2" in
        opencode-qwen | opencode-qwencloud) ;;
        *)
          echo "agent: routed tool '$1' requires an opencode-qwencloud profile." >&2
          return 64
          ;;
      esac
      ;;
  esac
}

# --- Subscription-OAuth credential injection (launcher-side only; the
# container never bakes these in and never receives them via -e/`docker run
# -e`, which would leak into `docker inspect` and shell history on any
# remote host). One tar stream, written only for the selected --tool, piped
# into the container's home dir between `docker create` and `docker start`
# via `docker cp -`. Requires docker: Apple `container copy` has no
# stdin-tar form, so callers on that runtime must pass --no-oauth.
oauth_paths() { # tool -> "src\tdest" lines; dest is relative to /home/agent
  case "$1" in
    claude)
      printf '%s\t%s\n' "${HOME}/.claude/.credentials.json" .claude/.credentials.json
      ;;
    codex)
      printf '%s\t%s\n' "${CODEX_HOME:-${HOME}/.codex}/auth.json" .codex/auth.json
      ;;
  esac
}

uses_oauth() {
  case "$1" in claude | codex) return 0 ;; *) return 1 ;; esac
}

inject_oauth_creds() {
  local cid="$1" tool="$2" tmp found=0 blob now_ms exp

  # `claude setup-token` mints a long-lived token meant for exactly this
  # (headless/CI) use case — prefer it over the interactive session's
  # credentials file when the caller already has one exported, since it
  # sidesteps both the file-injection path and the refresh-rotation risk
  # noted in the README. env_flags() forwards it; nothing to inject here.
  if [ "$tool" = claude ] && [ -n "${CLAUDE_CODE_OAUTH_TOKEN:-}" ]; then
    return 0
  fi

  # +%3N is GNU-only; BSD/macOS date lacks it. Whole-seconds*1000 keeps the
  # Claude ms-epoch comparison correct to within 1s.
  now_ms="$(( $(date +%s) * 1000 ))"
  tmp="$(mktemp -d)"
  trap 'rm -rf "$tmp"' RETURN
  chmod 700 "$tmp"

  while IFS=$'\t' read -r src dest; do
    if [ -f "$src" ]; then
      mkdir -p "$tmp/$(dirname "$dest")"
      cp "$src" "$tmp/$dest"
      found=1
    fi
  done < <(oauth_paths "$tool")

  # claude has no auth.json-on-disk guarantee outside a logged-in CLI
  # session; the desktop app's login instead lands in Keychain.
  if [ "$tool" = claude ] && [ "$found" -eq 0 ]; then
    blob="$(security find-generic-password -s "Claude Code-credentials" -w 2>/dev/null)" || true
    if [ -n "$blob" ]; then
      mkdir -p "$tmp/.claude"
      printf '%s' "$blob" >"$tmp/.claude/.credentials.json"
      found=1
    fi
  fi

  if [ "$found" -eq 0 ]; then
    echo "agent: no subscription-OAuth credentials found for --tool ${tool}." >&2
    case "$tool" in
      claude) echo "agent: run 'claude setup-token' and export CLAUDE_CODE_OAUTH_TOKEN, or log into Claude Code interactively." >&2 ;;
      codex) echo "agent: run 'codex login' to populate ${CODEX_HOME:-${HOME}/.codex}/auth.json." >&2 ;;
    esac
    echo "agent: or pass --no-oauth to run with API-key auth instead." >&2
    exit 64
  fi

  # Reject a known-dead refresh token here rather than shipping it into
  # the container to fail loudly there after burning a whole run. Only
  # Claude exposes a checkable expiry on disk; codex's auth.json has
  # none (nothing to compare against), and is refreshed by the CLI itself.
  case "$tool" in
    claude)
      exp="$(jq -re '.claudeAiOauth.refreshTokenExpiresAt // empty' "${tmp}/.claude/.credentials.json" 2>/dev/null)" || exp=""
      if [ -n "$exp" ] && [ "$exp" -lt "$now_ms" ]; then
        echo "agent: claude's stored refresh token expired; run 'claude setup-token' and export CLAUDE_CODE_OAUTH_TOKEN, or log in interactively." >&2
        exit 64
      fi
      ;;
  esac

  chmod -R go-rwx "$tmp"
  # --owner/--group re-home the archive to the container's non-root agent
  # user (uid/gid 1000) so the entrypoint can read what root's docker cp
  # wrote — see nix/agent-image.nix homeDir and its uid 1000 `agent` user.
  tar --owner=1000:1000 --group=1000:1000 -C "$tmp" -cf - . \
    | docker cp - "${cid}:/home/agent/"
}

# --host: run on that Docker host and join its egress-allowlisted network.
host_flags=()
apply_host() {
  export DOCKER_HOST="ssh://$1"
  local proxy="${AGENT_PROXY_URL:-http://proxy:3128}"
  host_flags=(
    --network "${AGENT_NETWORK:-agents}"
    -e "HTTP_PROXY=${proxy}"
    -e "HTTPS_PROXY=${proxy}"
    -e "http_proxy=${proxy}"
    -e "https_proxy=${proxy}"
  )
}

# Persist the run's records on a remote --host daemon: bind-mount per-run
# host spool dirs onto each CLI's record SUBDIRECTORY — never its state-home
# root. The roots hold the baked autonomous configs (~/.codex/config.toml etc.)
# and the OAuth creds injected by inject_oauth_creds; mounting a root would
# shadow the configs and spill the creds onto the host disk. The subdirs
# (~/.claude/projects, ~/.codex/sessions and ~/.zcode/cli/log) hold only session
# or event records, which a host-side log shipper can tail before --rm teardown.
#
# docker auto-creates a missing bind source as root, but the agent runs as uid
# 1000 and could not then write it. So the leaves are pre-created by a throwaway
# container that runs as that same uid 1000 (image default) — the leaves come
# out 1000-owned and agent-writable, shipper-readable, with no world-writable
# chmod and no second channel beyond the docker protocol --host already speaks.
# The 1777 spool root (created by the host provisioning) is what lets
# uid 1000 mkdir here; if it is absent the prepare fails and the run proceeds
# WITHOUT capture rather than aborting.
spool_mount_flags() {
  local run_id="$1"
  local rd="${SPOOL_DIR}/${run_id}"
  if ! docker run --rm -v "${SPOOL_DIR}:/spool" --entrypoint mkdir "$IMAGE" \
    -p "/spool/${run_id}/claude" "/spool/${run_id}/codex" "/spool/${run_id}/zcode" >&2; then
    echo "agent: could not prepare the record spool at ${rd} (is /var/lib/agent-sandbox/spool present on the host?); this run's records will not be captured." >&2
    return 0
  fi
  printf -- '-v\n%s\n' "${rd}/claude:/home/agent/.claude/projects"
  printf -- '-v\n%s\n' "${rd}/codex:/home/agent/.codex/sessions"
  printf -- '-v\n%s\n' "${rd}/zcode:/home/agent/.zcode/cli/log"
}

cmd="${1:-}"
[ $# -gt 0 ] && shift

case "$cmd" in
  run)
    tool=claude
    repo=""
    profile=""
    no_oauth=0
    while [ $# -gt 0 ]; do
      case "$1" in
        --tool)
          tool="$2"
          shift 2
          ;;
        --repo)
          echo "agent: local --repo runs are retired; start the job through the dispatcher: untrusted-job start <owner/repo> <prompt>" >&2
          exit 64
          ;;
        --host)
          apply_host "$2"
          shift 2
          ;;
        --profile)
          profile="$2"
          shift 2
          ;;
        --no-oauth)
          no_oauth=1
          shift
          ;;
        --)
          shift
          break
          ;;
        -*)
          usage
          ;;
        *)
          break
          ;;
      esac
    done
    [ $# -gt 0 ] || usage
    prompt="$*"

    if [ -z "${profile}" ]; then
      case "${tool}" in
        qwen | zcode | opencode | cursor-agent) profile="${tool}" ;;
        qwen-code) profile=qwen-code-qwencloud ;;
        qwen-code-qwencloud) profile=qwen-code-qwencloud ;;
        qwen-code-local) profile=qwen-code-local ;;
        opencode-qwen) profile=opencode-qwencloud ;;
        opencode-qwencloud) profile=opencode-qwencloud ;;
      esac
    fi
    require_tool_profile "$tool" "$profile" || exit $?

    pvars_list="$(profile_vars "${profile}")" || exit 64
    pvars=()
    [ -z "${pvars_list}" ] || mapfile -t pvars <<<"${pvars_list}"

    rt="$(runtime)"
    flags=()
    while IFS= read -r line; do flags+=("$line"); done < <(env_flags "$tool" "${pvars[@]}")

    # Stable id shared by the entrypoint (branch name) and the transcript spool
    # path. Only a remote --host run has a host daemon with the spool to mount.
    run_id="$(date +%Y%m%d-%H%M%S)-$$"
    spool_flags=()
    if [ -n "${DOCKER_HOST:-}" ]; then
      while IFS= read -r line; do spool_flags+=("$line"); done < <(spool_mount_flags "$run_id")
    fi

    run_flags=(
      -e "AGENT_TOOL=$tool"
      -e "AGENT_REPO=$repo"
      -e "AGENT_PROFILE=$profile"
      -e "AGENT_PROMPT=$prompt"
      -e "AGENT_RUN_ID=$run_id"
      "${host_flags[@]}"
      "${spool_flags[@]}"
      "${flags[@]}"
    )

    # Resource ceilings + hardening. These are Docker/cgroup+cap flags;
    # Apple `container` isolates via its own VM-per-container and does not
    # accept them, so they apply only on the docker runtime (which is also
    # the only remote/multi-tenant path — see --host). The entrypoint runs
    # as non-root uid 1000, so --cap-drop ALL leaves nothing it needs.
    hardening=()
    if [ "$rt" = docker ]; then
      hardening=(
        --memory "${AGENT_MEMORY:-${AGENT_MEMORY_DEFAULT}}"
        --cpus "${AGENT_CPUS:-${AGENT_CPUS_DEFAULT}}"
        --pids-limit "${AGENT_PIDS_LIMIT:-${AGENT_PIDS_LIMIT_DEFAULT}}"
        --security-opt no-new-privileges
        --cap-drop ALL
      )
    fi

    # ponytail: Apple `container` local runs stay simple (no hardening, no
    # timeout) — its VM boundary covers isolation and the wall-clock kill
    # below is docker-specific. Autonomous/remote runs are always docker.
    oauth=0
    if [ "${no_oauth}" -ne 1 ] && uses_oauth "$tool"; then oauth=1; fi

    if [ "${oauth}" -eq 0 ] && [ "$rt" != docker ]; then
      exec "$rt" run --rm "${run_flags[@]}" "$IMAGE"
    fi
    [ "$rt" = docker ] || {
      echo "agent: OAuth credential injection needs the docker runtime (got '${rt}'); pass --no-oauth to run without it." >&2
      exit 64
    }
    cid="$(docker create --rm "${hardening[@]}" "${run_flags[@]}" "$IMAGE")"
    # --rm/AutoRemove only reaps a *started* container, so a create-then-fail
    # path (inject_oauth_creds exiting on missing/expired creds) would strand
    # this one in `Created` forever (#14). The EXIT trap removes it on any exit
    # and cancels the timeout watchdog if one was started. The flow no longer
    # `exec`s, so the trap also fires after a normal run — there `docker rm -f`
    # is a harmless no-op on the already-reaped container.
    trap '[ -n "${watchdog:-}" ] && { kill "${watchdog}" 2>/dev/null; wait "${watchdog}" 2>/dev/null; }; docker rm -f "$cid" >/dev/null 2>&1 || true' EXIT

    if [ "${oauth}" -eq 1 ]; then
      inject_oauth_creds "$cid" "$tool"
    fi

    # Wall-clock timeout: a background watchdog kills the container after
    # AGENT_TIMEOUT (--rm then reaps it); macOS has no `timeout` coreutil, so
    # this is the portable equivalent. The EXIT trap cancels it.
    timeout="${AGENT_TIMEOUT:-${AGENT_TIMEOUT_DEFAULT}}"
    (
      sleep "$timeout" && docker kill "$cid" >/dev/null 2>&1
    ) &
    watchdog=$!
    status=0
    docker start -a "$cid" || status=$?
    exit "$status"
    ;;
  sweep)
    echo "agent: local sweep runs are retired; start the jobs through the dispatcher: untrusted-job start <owner/repo> <prompt>" >&2
    exit 64
    ;;
  shell)
    while [ $# -gt 0 ]; do
      case "$1" in
        --host)
          apply_host "$2"
          shift 2
          ;;
        *)
          usage
          ;;
      esac
    done
    rt="$(runtime)"
    flags=()
    while IFS= read -r line; do flags+=("$line"); done < <(env_flags "$tool")
    exec "$rt" run --rm -it -e AGENT_SHELL=1 "${host_flags[@]}" "${flags[@]}" "$IMAGE"
    ;;
  *)
    usage
    ;;
esac
