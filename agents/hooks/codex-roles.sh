#!/usr/bin/env bash
#
# codex-roles.sh — the Codex CLI adapter of role-files.sh.
# Registration: ~/.codex/hooks.json (codex-hooks.json), SessionStart with the
# matcher startup|resume|clear|compact. After a compaction, Codex runs the
# SessionStart hooks with source "compact" before the next model request.
# Docs: https://learn.chatgpt.com/docs/hooks
#
# - The payload holds session_id and cwd. The project is cwd.
# - additionalContext is added as developer context. Codex cuts it past
#   additionalContextLimit tokens (default 2,500), so the registration sets a
#   higher limit.
set -u
command -v jq >/dev/null 2>&1 || exit 0
IN=$(cat) || exit 0
sid=$(printf '%s' "$IN" | jq -r '.session_id // ""' 2>/dev/null) || exit 0
cwd=$(printf '%s' "$IN" | jq -r '.cwd // ""' 2>/dev/null) || exit 0
OUT=$(bash "$(dirname "${BASH_SOURCE[0]}")/role-files.sh" "$sid" "$cwd") || exit 0
[ -n "$OUT" ] || exit 0
jq -cn --arg c "$OUT" '{hookSpecificOutput: {hookEventName: "SessionStart", additionalContext: $c}}' 2>/dev/null
exit 0
