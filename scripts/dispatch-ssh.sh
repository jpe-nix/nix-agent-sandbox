# The `dispatch-ssh` forced-command entrypoint (wrapped by writeShellApplication).
#
# Install it as the `command=` of an authorized_keys entry. It reads
# SSH_ORIGINAL_COMMAND, accepts only these seven verbs, and hands each word to
# `agent-dispatch` as its own argument:
#
#   start [--profile trusted-local] [--model <alias>] [--research] <tool> <owner/repo> <prompt...>
#   fix <tool> <owner/repo> <branch> <sha> <prompt...>
#   tty <tool> [owner/repo]        (only with a terminal: ssh -t)
#   continue <job-id> <message...>
#   status <job-id>
#   cancel <job-id>
#   refresh
#
# The prompt or message is the rest of the line after the fixed words,
# passed verbatim as one argument. No shell ever evaluates the line, and
# agent-dispatch validates every value. Anything else exits 64.

export LC_ALL=C
line="${SSH_ORIGINAL_COMMAND:-}"

refuse() {
  echo "dispatch-ssh: refused" >&2
  exit 64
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

# Drop leading whitespace from $line.
trim() {
  line="${line#"${line%%[![:space:]]*}"}"
}

# Move the next whitespace-delimited word of $line into $word.
pop() {
  trim
  word="${line%%[[:space:]]*}"
  line="${line#"$word"}"
}

pop
verb="$word"
case "$verb" in
  start)
    pop
    profile="" model="" research=0
    while [ "$word" = --profile ] || [ "$word" = --model ] || [ "$word" = --research ]; do
      option=$word
      pop
      if [ "$option" = --profile ]; then
        if [ -n "$profile" ] || [ "$word" != trusted-local ]; then refuse; fi
        profile=$word
      elif [ "$option" = --research ]; then
        if [ "$research" = 1 ]; then refuse; fi
        research=1
        continue
      else
        if [ -n "$model" ] || ! valid_model_alias "$word"; then refuse; fi
        model=$word
      fi
      pop
    done
    # A flag in the tool position (start --tty ...) would bypass the
    # terminal check below.
    case "$word" in -*) refuse ;; esac
    tool="$word"
    pop
    while [ "$word" = --profile ] || [ "$word" = --model ] || [ "$word" = --research ]; do
      option=$word
      pop
      if [ "$option" = --profile ]; then
        if [ -n "$profile" ] || [ "$word" != trusted-local ]; then refuse; fi
        profile=$word
      elif [ "$option" = --research ]; then
        if [ "$research" = 1 ]; then refuse; fi
        research=1
        continue
      else
        if [ -n "$model" ] || ! valid_model_alias "$word"; then refuse; fi
        model=$word
      fi
      pop
    done
    repo="$word"
    trim
    [ -z "$model" ] || qwen_cloud_tool "$tool" || refuse
    [ "$research" = 0 ] || { [ "$tool" = zcode ] && [ -z "$profile" ] || refuse; }
    start_flags=()
    [ -z "$profile" ] || start_flags+=(--profile "$profile")
    [ -z "$model" ] || start_flags+=(--model "$model")
    [ "$research" = 0 ] || start_flags+=(--research)
    exec agent-dispatch start "${start_flags[@]}" "$tool" "$repo" "$line"
    ;;
  fix)
    pop
    case "$word" in -*) refuse ;; esac
    tool="$word"
    pop
    repo="$word"
    pop
    branch="$word"
    pop
    sha="$word"
    trim
    exec agent-dispatch fix "$tool" "$repo" "$branch" "$sha" "$line"
    ;;
  tty)
    [ -t 0 ] && [ -t 1 ] || refuse
    pop
    tool="$word"
    trim
    if [ -z "$line" ]; then
      exec agent-dispatch start --tty "$tool"
    fi
    pop
    repo="$word"
    trim
    [ -z "$line" ] || refuse
    exec agent-dispatch start --tty "$tool" "$repo"
    ;;
  continue)
    pop
    id="$word"
    trim
    exec agent-dispatch continue "$id" "$line"
    ;;
  status | cancel)
    pop
    id="$word"
    trim
    [ -z "$line" ] || refuse
    exec agent-dispatch "$verb" "$id"
    ;;
  refresh)
    trim
    [ -z "$line" ] || refuse
    exec agent-dispatch refresh
    ;;
  *) refuse ;;
esac
