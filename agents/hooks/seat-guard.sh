#!/usr/bin/env bash
#
# seat-guard.sh — the core of the seat guard. It is the same for each agent CLI.
#
# The rule: the main loop of a standing seat (ORCH, SUPER, ISO, REVIEWER) must be able
# to answer at all times. So:
#   - a subagent launch must run in the background;
#   - a foreground shell command, or a wait for an agent, can block for
#     LIMIT_S seconds or less.
# A task agent is free. A subagent is free, also the subagent of a seat.
#
# Input: one JSON object on stdin, from an adapter:
#   {session_id, subagent: bool, kind: "agent"|"shell"|"wait"|"other",
#    background: bool, timeout_ms: number|null, can_cap: bool, hint: string}
#   can_cap is true when the CLI lets a hook change the timeout of the call.
# Output: nothing to allow the call, or one JSON object:
#   {"decision":"deny","reason":"..."}
#   {"decision":"cap","timeout_ms":N,"reason":"..."}   (only when can_cap)
# Exit 0 always. On an error, it prints nothing, so the call continues (fail open).
#
# The seat: the role map entry for session_id (agents/scripts/session-title.sh
# writes it), or else the env marker AGENT_ROLE, in the same form ("ORCH",
# "REVIEWER2+QA"). Each child process gets AGENT_ROLE, so the guard uses it only
# when AGENT_ROLE_PID is the first ancestor of this hook that is not a shell
# (the CLI that runs the hook). A task CLI that starts from the shell of a seat
# is that first ancestor itself, so it is not a seat.
# ASSUMED: a CLI that writes no role map entry starts a seat as
# `AGENT_ROLE=ORCH AGENT_ROLE_PID=$$ exec <cli>`. An env marker changes no file
# and stops with its process.
set -u
LIMIT_S=30
command -v jq >/dev/null 2>&1 || exit 0
IN=$(cat) || exit 0
eval "$(printf '%s' "$IN" | jq -r '@sh "sid=\(.session_id // "") sub=\(.subagent == true) kind=\(.kind // "") bg=\(.background == true) t=\(.timeout_ms | if type == "number" then ceil else "" end) cap=\(.can_cap == true) hint=\(.hint // "")"' 2>/dev/null)" || exit 0
[ -n "${kind:-}" ] || exit 0

case "$sid" in ''|*[!A-Za-z0-9_-]*) sid="" ;; esac
role=""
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
seat=""
for code in $(printf '%s' "$role" | tr 'a-z+' 'A-Z '); do   # deliberate word-split
  case "$code" in ORCH|ORCH[0-9]*|SUPER|SUPER[0-9]*|ISO|ISO[0-9]*|REVIEWER|REVIEWER[0-9]*) seat=$code ;; esac
done
[ -n "$seat" ] && [ "$sub" = false ] && [ "$bg" = false ] || exit 0

how=""; [ -n "$hint" ] && how=" ($hint)"
say() { jq -cn --arg d "$1" --arg r "Seat guard ($seat main loop): $2" --argjson t "${3:-null}" \
          '{decision: $d, reason: $r} + (if $t == null then {} else {timeout_ms: $t} end)'; }
case "$kind" in
  agent)
    say deny "do not wait for a subagent in the main loop of a standing seat. Launch it again in the background$how." ;;
  shell|wait)
    [ -n "$t" ] && [ "$t" -le $((LIMIT_S * 1000)) ] && exit 0
    what="foreground command"; [ "$kind" = wait ] && what="wait for an agent"
    if [ "$cap" = true ]; then
      say cap "the timeout of this $what is now $LIMIT_S s. If it needs more time, run it again in the background$how." $((LIMIT_S * 1000))
    else
      say deny "a $what can block for $LIMIT_S s or less here. Run it again in the background$how, or set a timeout of $((LIMIT_S * 1000)) ms or less."
    fi ;;
esac
exit 0
