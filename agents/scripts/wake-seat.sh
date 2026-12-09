#!/usr/bin/env bash
# wake-seat.sh — resume a seat's CLI session when an addressed message arrives.
# This is the event-driven wake: tg_watch.py --wake runs it on arrival, so the
# seat does not poll a timer for messages.
#
#   wake-seat.sh <cli> <session-file> [<drain-script>]
#
# The session file holds the CLI session id the seat wrote at session start
# (the re-arm step). The optional drain script moves the resident watcher's
# spool into the pending file before the CLI runs; the prompt tells the
# session to read it. Extra CLIs add a case here, not a timer.
#
# One wake runs for each session file at a time (flock on <session-file>.lock).
# A wake that finds the lock held writes <session-file>.again and exits 0. The
# wake that holds the lock then runs the CLI again, at most MAX_RUNS times in all.
# Exit codes: 64 usage, 65 a session id that is not safe, 69 no flock.
set -u
umask 077
MAX_RUNS=3
cli=${1:-}; sf=${2:-}; drain=${3:-}
[ -n "$cli" ] || exit 64
case $cli in kilo) ;; *) exit 64 ;; esac
[ -r "$sf" ] || exit 0
sid=$(tr -d '[:space:]' < "$sf" 2>/dev/null) || exit 0
[ -n "$sid" ] || exit 0
# The id goes to the CLI as one argument. Refuse a value that the CLI can read as an option, or any other character.
case $sid in -*|*[!A-Za-z0-9_-]*) echo "wake-seat: the session id in $sf is not safe" >&2; exit 65 ;; esac
command -v flock >/dev/null 2>&1 || { echo "wake-seat: flock is not on PATH" >&2; exit 69; }
bin=${KILO_BIN:-$(command -v kilo || true)}
[ -n "$bin" ] || exit 0
exec 9>"$sf.lock"
flock -n 9 || { : > "$sf.again"; exit 0; }
prompt='Fleet hook: a Telegram message addressed to this seat just arrived. Run your fleet hook tick now: read the pending file, act under your role, and post only claims, blocks or results.'
n=0
while [ "$n" -lt "$MAX_RUNS" ]; do
  n=$((n + 1))
  rm -f "$sf.again"
  [ -n "$drain" ] && { bash "$drain" >/dev/null 2>&1 9>&- || true; }
  "$bin" run -s "$sid" "$prompt" 9>&-
  [ -e "$sf.again" ] || break
done
exit 0
