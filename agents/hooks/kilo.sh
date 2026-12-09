#!/usr/bin/env bash
#
# kilo.sh — the Kilo CLI adapter of seat-guard.sh. kilo-plugin.js calls it
# from tool.execute.before with {tool, sessionID, parentID, args}.
# Docs: https://kilo.ai/docs/automate/extending/plugins
#
# - A subagent session has a parentID. The main session has none.
# - Without KILO_EXPERIMENTAL_BACKGROUND_SUBAGENTS=true, the task tool refuses
#   background: true. Then a Kilo seat cannot launch a subagent at all.
# - The bash tool has no background flag. The plugin can change its args, so
#   the adapter cuts the timeout (default 120000 ms) to 30000 ms. Kilo stops a
#   command at its timeout.
set -u
command -v jq >/dev/null 2>&1 || exit 0
IN=$(cat) || exit 0
N=$(printf '%s' "$IN" | jq -c '{
  session_id: .sessionID, subagent: ((.parentID // "") != ""),
  kind: ({task: "agent", bash: "shell"}[.tool // ""] // "other"),
  background: (.args.background == true),
  timeout_ms: (.args.timeout // 120000), can_cap: true,
  hint: (if .tool == "task" then "background: true, with KILO_EXPERIMENTAL_BACKGROUND_SUBAGENTS=true"
         else "nohup <command> > <log> 2>&1 &" end)}' 2>/dev/null) || exit 0
OUT=$(printf '%s' "$N" | bash "$(dirname "${BASH_SOURCE[0]}")/seat-guard.sh") || exit 0
[ -n "$OUT" ] || exit 0
printf '%s' "$OUT" | jq -c '{hookSpecificOutput: (
  if .decision == "deny" then {permissionDecision: "deny", permissionDecisionReason: .reason}
  else {updatedInput: {timeout: .timeout_ms}} end)}' 2>/dev/null
exit 0
