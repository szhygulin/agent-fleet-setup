#!/usr/bin/env bash
#
# claude.sh — the Claude Code adapter of seat-guard.sh.
# Registration: .claude/settings.json, PreToolUse, matcher "Agent|Task|Bash".
# Docs: https://code.claude.com/docs/en/hooks
#
# - A hook call from inside a subagent carries agent_id. The main loop has none.
# - The adapter refuses and never changes a call: in auto mode, a retry drops
#   updatedInput, so a changed timeout is not a safe limit.
# ASSUMED: an Agent call with no run_in_background runs in the background. Proof:
# claude -p 2.1.340 (haiku), 2026-12-09 09:20Z, with CLAUDE_CODE_FORK_SUBAGENT=0
# and =1: a call with no flag gave "status":"async_launched" in both modes.
# So only run_in_background: false is a foreground launch.
# - Monitor always streams in the background, so it is free. A live seat got
#   the shell refusal for a Monitor call. The matcher (Agent|Task|Bash) does not
#   name Monitor, and only tool_name Bash reaches the shell branch, so that
#   payload said Bash with the Monitor input (timeout_ms, persistent; the Bash
#   tool has neither). ASSUMED: either shape is a Monitor call. The shape counts
#   only for tool_name Bash with both keys, so no other call passes on one key.
set -u
command -v jq >/dev/null 2>&1 || exit 0
IN=$(cat) || exit 0
N=$(printf '%s' "$IN" | jq -c '{
  session_id, subagent: ((.agent_id // "") != ""),
  kind: ({Agent: "agent", Task: "agent", Bash: "shell"}[.tool_name // ""] // "other"),
  background: (if .tool_name == "Monitor" or (.tool_name == "Bash" and ((.tool_input // {}) | type == "object" and has("persistent") and has("timeout_ms"))) then true
               elif .tool_name == "Bash" then .tool_input.run_in_background == true
               else .tool_input.run_in_background != false end),
  timeout_ms: .tool_input.timeout, can_cap: false, hint: "run_in_background: true"}' 2>/dev/null) || exit 0
OUT=$(printf '%s' "$N" | bash "$(dirname "${BASH_SOURCE[0]}")/seat-guard.sh") || exit 0
[ -n "$OUT" ] || exit 0
printf '%s' "$OUT" | jq -c '{hookSpecificOutput: {hookEventName: "PreToolUse",
  permissionDecision: "deny", permissionDecisionReason: .reason}}' 2>/dev/null
exit 0
