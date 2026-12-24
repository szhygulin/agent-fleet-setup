#!/usr/bin/env bash
#
# seat-guard.sh — the core of the seat guard. It is the same for each agent CLI.
#
# The rule: the main loop of a session must be able to answer at all times. So:
#   - in EACH session, with a role or not, a foreground shell command can block
#     for LIMIT_S seconds or less (user, 2026-12-24: "it needs to be applied to
#     all sessions");
#   - in a standing seat (ORCH, ISO, REVIEWER), also a subagent launch must run in the
#     background, and a wait for an agent can block for LIMIT_S seconds or less.
# A subagent is free, also the subagent of a seat.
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
# The seat: seat_role in seat-role.sh reads it, in the same way as role-files.sh.
set -u
LIMIT_S=30
command -v jq >/dev/null 2>&1 || exit 0
IN=$(cat) || exit 0
eval "$(printf '%s' "$IN" | jq -r '@sh "sid=\(.session_id // "") sub=\(.subagent == true) kind=\(.kind // "") bg=\(.background == true) t=\(.timeout_ms | if type == "number" then ceil else "" end) cap=\(.can_cap == true) hint=\(.hint // "")"' 2>/dev/null)" || exit 0
[ -n "${kind:-}" ] || exit 0

. "$(dirname "${BASH_SOURCE[0]}")/seat-role.sh" 2>/dev/null || exit 0
seat_role "$sid"
seat=""
for code in $(printf '%s' "$role" | tr 'a-z+' 'A-Z '); do   # deliberate word-split
  case "$code" in ORCH|ORCH[0-9]*|ISO|ISO[0-9]*|REVIEWER|REVIEWER[0-9]*) seat=$code ;; esac
done
[ "$sub" = false ] && [ "$bg" = false ] || exit 0
[ -n "$seat" ] || [ "$kind" = shell ] || exit 0

how=""; [ -n "$hint" ] && how=" ($hint)"
say() { jq -cn --arg d "$1" --arg r "Seat guard (${seat:+$seat }main loop): $2" --argjson t "${3:-null}" \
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
