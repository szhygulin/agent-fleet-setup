#!/bin/bash
# session-title.sh <ROLE> [ROLE...] — record this session's role(s) in the
# agent-bus role map and set the terminal tab title once. Roles join with "+".
set -u
ROLE="${1:?usage: session-title.sh <ROLE> [ROLE...]}"
shift
for r in "$@"; do ROLE="$ROLE+$r"; done

ROLES_DIR="${AGENT_BUS_DIR:-$HOME/.claude/agent-bus}/roles"
mkdir -p "$ROLES_DIR"

# Keyed by the session id that the harness exports.
if [ -n "${CLAUDE_CODE_SESSION_ID:-}" ]; then
  printf '%s\n' "$ROLE" > "$ROLES_DIR/$CLAUDE_CODE_SESSION_ID"
else
  echo "session-title: CLAUDE_CODE_SESSION_ID is not set — role map not written" >&2
fi

REPO=$(basename "$(git rev-parse --show-toplevel 2>/dev/null || printf '%s' "$PWD")")
TITLE=$(printf '\033]2;%s · %s\a' "$ROLE" "$REPO")
# /dev/tty can be writable yet fail to open (ENXIO, no controlling tty), and the
# shell reports that before an inner redirect takes effect — wrap the group.
{ [ -w /dev/tty ] && printf '%s' "$TITLE" > /dev/tty; } 2>/dev/null || printf '%s' "$TITLE"
echo "session-title: $ROLE · $REPO"
