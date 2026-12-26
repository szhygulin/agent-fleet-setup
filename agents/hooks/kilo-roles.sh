#!/usr/bin/env bash
#
# kilo-roles.sh — the Kilo CLI adapter of role-files.sh. kilo-roles-plugin.js
# calls it from experimental.chat.system.transform with {sessionID, directory},
# and adds its output to the system prompt of the model request.
# Docs: https://kilo.ai/docs/automate/extending/plugins
#
# Kilo has no hook at session start, and its compaction hook only adds text to
# the prompt of the model that writes the summary. So the files go into the
# system prompt of each model request of a seat session: after a start, a
# resume and a compaction they are in context.
# ASSUMED: the cost of these tokens in each request is acceptable for a
# standing seat. A task session has no role and gets nothing.
set -u
command -v jq >/dev/null 2>&1 || exit 0
IN=$(cat) || exit 0
sid=$(printf '%s' "$IN" | jq -r '.sessionID // ""' 2>/dev/null) || exit 0
dir=$(printf '%s' "$IN" | jq -r '.directory // ""' 2>/dev/null) || exit 0
H=$(dirname "${BASH_SOURCE[0]}")
OUT=$(bash "$H/role-files.sh" "$sid" "$dir") || exit 0
[ -n "$OUT" ] || exit 0
printf '%s\n' "$OUT"
printf '%s' "$IN" | bash "$H/watch-guard.sh" 2>&1  # the seat has no waiter, or messages wait
exit 0
