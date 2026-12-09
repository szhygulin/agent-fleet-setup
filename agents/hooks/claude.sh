#!/usr/bin/env bash
#
# claude.sh — the Claude Code adapter of seat-guard.sh.
# Registration: .claude/settings.json, PreToolUse, matcher "Agent|Task|Bash".
# Docs: https://code.claude.com/docs/en/hooks
#
# - A hook call from inside a subagent carries agent_id. The main loop has none.
# - For Bash, the adapter returns updatedInput with timeout 30000 and no
#   permissionDecision, so the normal permission checks still run. A command
#   that reaches its timeout moves to the background; it is not stopped.
# - For Agent, it refuses. Auto mode can deny an Agent call that a hook changed.
# ASSUMED: an Agent call with no run_in_background is a foreground launch,
# because some modes (claude -p, the SDK) wait by default.
set -u
command -v jq >/dev/null 2>&1 || exit 0
IN=$(cat) || exit 0
N=$(printf '%s' "$IN" | jq -c '{
  session_id, subagent: ((.agent_id // "") != ""),
  kind: ({Agent: "agent", Task: "agent", Bash: "shell"}[.tool_name // ""] // "other"),
  background: (.tool_input.run_in_background == true),
  timeout_ms: .tool_input.timeout, can_cap: true, hint: "run_in_background: true"}' 2>/dev/null) || exit 0
OUT=$(printf '%s' "$N" | bash "$(dirname "${BASH_SOURCE[0]}")/seat-guard.sh") || exit 0
[ -n "$OUT" ] || exit 0
printf '%s' "$OUT" | jq -c --argjson in "$IN" '{hookSpecificOutput: ({hookEventName: "PreToolUse"} +
  if .decision == "deny" then {permissionDecision: "deny", permissionDecisionReason: .reason}
  else {updatedInput: ($in.tool_input + {timeout: .timeout_ms})} end)}' 2>/dev/null
exit 0
