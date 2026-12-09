#!/usr/bin/env bash
# seat-fast-watch.sh -- in-session fast wake path for a fleet seat.
#
# The systemd tg_watch service is the sole Telegram client; it writes new
# addressed messages to the seat's spool and exits its poll cycle. This
# script watches the LOCAL spool and pending files only (never Telegram)
# and exits as soon as a real message line appears, so the harness delivers
# a task-completion notification to the live session within seconds. That
# completion notification is the event hook: an external message arrival
# becomes a session wake without any polling of Telegram or of the model.
#
# Contract:
#  - The session MUST re-arm this watcher after every wake (one background
#    task per watch). Two copies may run at once; the flock keeps one
#    active watcher and the other exits harmlessly.
#  - A cron backstop re-arms this watcher if the session find it unarmed,
#    so a missed re-arm degrades to the cron period, not to silence.
#
# Usage: seat-fast-watch.sh [SEAT_SLUG]   (default: kimi-pm)
set -u
SLUG="${1:-kimi-pm}"
DIR="${TG_WATCH_DIR:-$HOME/.cache/tg_watch}"
SPOOL="$DIR/$SLUG.spool"
PENDING="$DIR/$SLUG.pending"
LOCK="$DIR/$SLUG.fast-watch.lock"

exec 9>"$LOCK"
flock -n 9 || exit 0   # another live watcher already guards this seat

have_lines() {
  # Non-header spool lines (the watcher writes HOOK/STATE/tg_watch headers).
  grep -v -E '^(HOOK|STATE|tg_watch)' "$1" 2>/dev/null | grep -q .
}

while :; do
  if [ -s "$PENDING" ]; then
    echo "FAST-WAKE: pending non-empty ($(date -u +%H:%M:%SZ))"
    cat "$PENDING"
    exit 0
  fi
  if [ -s "$SPOOL" ] && have_lines "$SPOOL"; then
    echo "FAST-WAKE: spool has message lines ($(date -u +%H:%M:%SZ))"
    grep -v -E '^(HOOK|STATE|tg_watch)' "$SPOOL" | grep .
    exit 0
  fi
  sleep 5
done
