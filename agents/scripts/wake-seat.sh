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
set -u
cli=${1:-}; sf=${2:-}; drain=${3:-}
[ -n "$cli" ] || exit 64
[ -r "$sf" ] || exit 0
sid=$(tr -d '[:space:]' < "$sf" 2>/dev/null) || exit 0
[ -n "$sid" ] || exit 0
[ -n "$drain" ] && { bash "$drain" >/dev/null 2>&1 || true; }
prompt='Fleet hook: a Telegram message addressed to this seat just arrived. Run your fleet hook tick now: read the pending file, act under your role, and post only claims, blocks or results.'
case $cli in
  kilo)
    bin=${KILO_BIN:-$(command -v kilo || true)}
    [ -n "$bin" ] || exit 0
    exec "$bin" run -s "$sid" "$prompt"
    ;;
  *)
    exit 64
    ;;
esac
