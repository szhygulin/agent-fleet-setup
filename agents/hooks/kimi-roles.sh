#!/usr/bin/env bash
#
# kimi-roles.sh — the Kimi Code CLI adapter of role-files.sh.
# Registration: a [[hooks]] block in ~/.kimi-code/config.toml (kimi-roles-hooks.toml).
# Docs: https://moonshotai.github.io/kimi-code/en/customization/hooks.md
#
# - SessionStart (startup, resume): print the role files as additionalContext.
# - PostCompact cannot add context ("fire and forget"). So it only marks the
#   session in $AGENT_BUS_DIR/compacted/, and the next UserPromptSubmit prints
#   the role files and removes the mark. install.sh --check names the gap: the
#   turn that compacted continues without the files.
# - The payload holds hook_event_name, session_id and cwd. The project is cwd.
# ASSUMED: the output shape {hookSpecificOutput: {hookEventName, additionalContext}};
# the docs name the field, but give no example.
set -u
command -v jq >/dev/null 2>&1 || exit 0
IN=$(cat) || exit 0
H=$(dirname "${BASH_SOURCE[0]}")
eval "$(printf '%s' "$IN" | jq -r '@sh "ev=\(.hook_event_name // "") sid=\(.session_id // "") cwd=\(.cwd // "")"' 2>/dev/null)" || exit 0
case "$sid" in ''|*[!A-Za-z0-9_-]*) exit 0 ;; esac
mark="${AGENT_BUS_DIR:-$HOME/.claude/agent-bus}/compacted/$sid"
case "$ev" in
  SessionStart) rm -f "$mark" 2>/dev/null ;;
  PostCompact)
    . "$H/seat-role.sh" 2>/dev/null || exit 0
    seat_role "$sid"
    [ -n "$role" ] && mkdir -p "${mark%/*}" 2>/dev/null && : > "$mark"
    exit 0 ;;
  UserPromptSubmit) [ -f "$mark" ] && rm -f "$mark" 2>/dev/null || exit 0 ;;
  *) exit 0 ;;
esac
OUT=$(bash "$H/role-files.sh" "$sid" "$cwd") || exit 0
[ -n "$OUT" ] || exit 0
jq -cn --arg e "$ev" --arg c "$OUT" '{hookSpecificOutput: {hookEventName: $e, additionalContext: $c}}' 2>/dev/null
exit 0
