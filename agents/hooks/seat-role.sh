# seat-role.sh — the one function that reads the role of a session.
# seat-guard.sh and role-files.sh source it, so they read the role in the same way.
#
# seat_role <session id> sets $role:
#   - the role map entry for the session id (agents/scripts/session-title.sh
#     writes it), the first line of its first 64 bytes; or else
#   - the env marker AGENT_ROLE, in the same form ("ORCH", "REVIEWER2+QA"). Each
#     child process gets AGENT_ROLE, so it counts only when AGENT_ROLE_PID is the
#     first ancestor of this hook that is not a shell (the CLI that runs the
#     hook). A task CLI that starts from the shell of a seat is that first
#     ancestor itself, so it is not a seat.
# A role that holds a character other than A-Z, a-z, 0-9 or "+" is empty.
# ASSUMED: a CLI that writes no role map entry starts a seat as
# `AGENT_ROLE=ORCH AGENT_ROLE_PID=$$ exec <cli>`. An env marker changes no file
# and stops with its process.
seat_role() {
  local sid=$1 rf p c n
  role=""
  case "$sid" in ''|*[!A-Za-z0-9_-]*) sid="" ;; esac
  rf="${AGENT_BUS_DIR:-$HOME/.claude/agent-bus}/roles/$sid"
  [ -n "$sid" ] && [ -f "$rf" ] && role=$(head -c 64 "$rf" 2>/dev/null | head -n 1 | tr -d '\r')
  if [ -z "$role" ] && [ -n "${AGENT_ROLE:-}" ] && [ -n "${AGENT_ROLE_PID:-}" ]; then
    p=$PPID n=0
    while [ "$n" -lt 8 ] && [ "${p:-0}" -gt 1 ] 2>/dev/null; do
      c=$(ps -o comm= -p "$p" 2>/dev/null); c=${c##*/}; c=${c#-}
      case "$c" in bash|sh|zsh|dash) ;; *) [ "$p" = "$AGENT_ROLE_PID" ] && role=$AGENT_ROLE; break ;; esac
      p=$(ps -o ppid= -p "$p" 2>/dev/null | tr -d ' '); n=$((n + 1))
    done
  fi
  case "$role" in *[!A-Za-z0-9+]*) role="" ;; esac
  return 0
}
