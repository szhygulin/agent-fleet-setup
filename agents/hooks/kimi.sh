#!/usr/bin/env bash
#
# kimi.sh — the Kimi Code CLI adapter of seat-guard.sh.
# Registration: a [[hooks]] block in ~/.kimi-code/config.toml (kimi-hooks.toml).
# Docs: https://moonshotai.github.io/kimi-code/en/customization/hooks.md
#
# - PreToolUse carries agent_id: "main" for the main agent and a distinct ID
#   for each subagent. An older payload without agent_id is treated as main.
# - Agent runs in the foreground unless run_in_background is true.
# - Bash timeout is in seconds (live test, Kimi Code 2.9.0, 2026-12-09: a
#   timeout of 120 ran a 40 s command in the foreground).
# - For Bash, updatedInput replaces the whole input and needs no decision. With
#   the default bash_auto_background_on_timeout = true, a command that reaches
#   its timeout moves to the background. With false, Kimi stops the command.
set -u
command -v jq >/dev/null 2>&1 || exit 0
IN=$(cat) || exit 0
N=$(printf '%s' "$IN" | jq -c '{
  session_id, subagent: ((.agent_id // "main") != "main"),
  kind: ({Agent: "agent", Bash: "shell"}[.tool_name // ""] // "other"),
  background: (.tool_input.run_in_background == true),
  timeout_ms: ((.tool_input.timeout // 60) * 1000), can_cap: true, hint: "run_in_background: true"}' 2>/dev/null) || exit 0
OUT=$(printf '%s' "$N" | bash "$(dirname "${BASH_SOURCE[0]}")/seat-guard.sh") || exit 0
[ -n "$OUT" ] || exit 0
printf '%s' "$OUT" | jq -c --argjson in "$IN" '{hookSpecificOutput: ({hookEventName: "PreToolUse"} +
  if .decision == "deny" then {permissionDecision: "deny", permissionDecisionReason: .reason}
  else {updatedInput: ($in.tool_input + {timeout: (.timeout_ms / 1000 | floor)})} end)}' 2>/dev/null
exit 0
