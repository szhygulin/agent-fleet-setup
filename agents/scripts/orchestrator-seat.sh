#!/bin/bash
# orchestrator-seat.sh grant <session-id> <session-name> | revoke <session-id> | list
#
# The orchestrator seat file. An orchestrator relay carries the user's authority
# (CLAUDE.md, Security), so the seat is a root-owned file,
# /etc/claude-orchestrator/<session id>, holding the name that session sends
# under: every session runs as the user's own account and could write anything
# that account can, and none of them can write this. The user runs it from
# their own terminal:
#
#   sudo ~/.claude-config/agents/scripts/orchestrator-seat.sh grant <session-id> <session-name>
#
# gate.sh rule 7 reads the file's owner; a relay's receiver reads the name.
# A seat stays until revoked; when an orchestrator seat moves, revoke the old one.
set -u
DIR=/etc/claude-orchestrator
usage() { echo "usage: sudo orchestrator-seat.sh grant <session-id> <session-name> | sudo orchestrator-seat.sh revoke <session-id> | orchestrator-seat.sh list" >&2; exit 2; }
case "${1:-}" in
  list) for f in "$DIR"/*; do [ -f "$f" ] && printf '%s\t%s\n' "${f##*/}" "$(head -n 1 "$f")"; done; exit 0 ;;
  grant|revoke) ;;
  *) usage ;;
esac
SID=${2:-}
case "$SID" in ''|-*|*[!A-Za-z0-9-]*) usage ;; esac
NAME=${3:-}
if [ "$1" = grant ]; then case "$NAME" in ''|-*|*[!A-Za-z0-9._-]*) usage ;; esac; fi
if [ "$(id -u)" != 0 ]; then
  echo "orchestrator-seat: run it with sudo — the seat file is root-owned so that only the user can write it" >&2
  exit 1
fi
if [ "$1" = grant ]; then
  mkdir -p "$DIR" && chown 0:0 "$DIR" && chmod 0755 "$DIR" || exit 1
  printf '%s\n' "$NAME" > "$DIR/$SID" && chown 0:0 "$DIR/$SID" && chmod 0644 "$DIR/$SID" || exit 1
  echo "orchestrator-seat: granted $SID to $NAME"
else
  rm -f "$DIR/$SID" && echo "orchestrator-seat: revoked $SID"
fi
