#!/usr/bin/env bash
#
# codex.sh — the Codex CLI adapter of seat-guard.sh.
# Registration: ~/.codex/hooks.json (codex-hooks.json), PreToolUse.
# Docs: https://learn.chatgpt.com/docs/hooks (was developers.openai.com/codex/hooks)
#
# - A hook call from a subagent thread carries agent_id. The main thread has none.
# - spawn_agent does not block, so it is free. wait_agent blocks: its
#   timeout_ms (default 30000) must be 30 s or less.
# - The shell payload holds only the command, so the hook cannot see a timeout.
#   The CLI itself ends each exec_command wait at 30 s or less (yield_time_ms).
# - Codex applies updatedInput only with "allow", which skips approval, so
#   the adapter refuses and does not change the call.
set -u
command -v jq >/dev/null 2>&1 || exit 0
IN=$(cat) || exit 0
N=$(printf '%s' "$IN" | jq -c '{
  session_id, subagent: ((.agent_id // "") != ""),
  kind: (if (.tool_name // "" | test("wait_agent$")) then "wait" else "other" end),
  background: false, timeout_ms: (.tool_input.timeout_ms // 30000), can_cap: false,
  hint: "spawn_agent, then read its notification"}' 2>/dev/null) || exit 0
OUT=$(printf '%s' "$N" | bash "$(dirname "${BASH_SOURCE[0]}")/seat-guard.sh") || exit 0
[ -n "$OUT" ] || exit 0
printf '%s' "$OUT" | jq -c '{hookSpecificOutput: {hookEventName: "PreToolUse",
  permissionDecision: "deny", permissionDecisionReason: .reason}}' 2>/dev/null
exit 0
