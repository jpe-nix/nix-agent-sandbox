#!/usr/bin/env bash
set -euo pipefail
printf '%s\n' "$@" >"$STUB_DIR/ssh-argv"
printf '%s\n' "${!#}" >>"$STUB_DIR/ssh-commands"
# Per-call responses: a test writes $STUB_DIR/replies/<call-number> to stand
# in for response.json on that one call; the counter covers every call made.
calls=$(( $(cat "$STUB_DIR/ssh-count" 2>/dev/null || echo 0) + 1 ))
printf '%s\n' "$calls" >"$STUB_DIR/ssh-count"
reply="$STUB_DIR/response.json"
if [ -e "$STUB_DIR/replies/$calls" ]; then reply="$STUB_DIR/replies/$calls"; fi
fail_on="${STUB_SSH_FAIL_ON:-}"
if [ "${STUB_SSH_EXIT:-0}" -ne 0 ] && { [ -z "$fail_on" ] || [[ ${!#} == "$fail_on"* ]]; }; then
  if [ -e "$STUB_DIR/ssh-stderr" ]; then cat "$STUB_DIR/ssh-stderr" >&2; fi
  if [ "${STUB_RESPONSE_ON_ERROR:-0}" = 1 ]; then cat "$STUB_DIR/response.json"; fi
  exit "$STUB_SSH_EXIT"
fi
if [[ ${!#} == cancel* ]]; then
  jq '.state = "cancelling"' "$reply"
else
  cat "$reply"
fi
