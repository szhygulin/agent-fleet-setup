#!/usr/bin/env bash
#
# watch-guard.sh — the end-of-turn hook of the Telegram watcher, for each CLI.
# A session that ran the waiter of agents/scripts/tg_watch.py, and has none now,
# gets the command to run again: exit 2, with the reason on stderr. Claude Code,
# Codex and Kimi Code then go on with the turn. Each other session gets nothing.
# Kilo has no such hook: kilo-roles.sh adds the text to the prompt of the seat.
# It fails open: without python3, or on an error, the turn ends.
set -u
command -v python3 >/dev/null 2>&1 || exit 0
err=$(python3 -I "$(dirname "${BASH_SOURCE[0]}")/../scripts/tg_watch.py" --guard 2>&1 >/dev/null)
[ $? = 10 ] && [ -n "$err" ] || exit 0   # 10 is only the answer of the guard
printf '%s\n' "$err" >&2
exit 2
