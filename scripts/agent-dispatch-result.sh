# Included before agent-dispatch.sh by nix/agent-dispatch.nix.
write_result_tail() {
  local rdir=$1 log="$1/log" size boundary
  : >"$rdir/result.txt"
  if [ ! -f "$log" ]; then
    chmod 600 "$rdir/result.txt"
    return
  fi
  size=$(wc -c <"$log")
  if ((size > 16384)); then
    # One byte by offset: a reader that stops early would SIGPIPE its writer under pipefail.
    boundary=$(dd if="$log" bs=1 skip=$((size - 16385)) count=1 2>/dev/null | od -An -t x1 | tr -d '[:space:]')
    if [ "$boundary" = 0a ]; then
      tail -c 16384 "$log" | redact_log_values >"$rdir/result.txt"
    else
      tail -c 16384 "$log" | sed '1d' | redact_log_values >"$rdir/result.txt"
    fi
  else
    redact_log_values <"$log" >"$rdir/result.txt"
  fi
  chmod 600 "$rdir/result.txt"
}
