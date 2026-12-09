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
#  - The watcher fires once for each new content of the pending file and the
#    spool. It records a checksum of what it fired on in SLUG.fast-watch.seen,
#    so a re-arm on the same content waits and does not loop.
#
# Usage: seat-fast-watch.sh SEAT_SLUG   (lower-case letters, digits and "-")
# Exit codes: 0 fired or another watcher holds the lock, 64 usage, 69 no flock.
set -u
SLUG="${1:-}"
case $SLUG in ''|-*|*[!a-z0-9-]*) echo "usage: seat-fast-watch.sh SEAT_SLUG (a-z, 0-9, -)" >&2; exit 64 ;; esac
command -v flock >/dev/null 2>&1 || { echo "seat-fast-watch: flock is not on PATH" >&2; exit 69; }
umask 077
DIR="${TG_WATCH_DIR:-$HOME/.cache/tg_watch}"
mkdir -p "$DIR" || exit 1
SPOOL="$DIR/$SLUG.spool"
PENDING="$DIR/$SLUG.pending"
LOCK="$DIR/$SLUG.fast-watch.lock"
SEEN="$DIR/$SLUG.fast-watch.seen"

exec 9>"$LOCK"
flock -n 9 || exit 0   # another live watcher already guards this seat

lines() {
  # The pending file, then the non-header spool lines (the watcher writes HOOK/STATE/tg_watch headers).
  cat "$PENDING" 2>/dev/null
  grep -v -E '^(HOOK|STATE|tg_watch)' "$SPOOL" 2>/dev/null | grep .
}

while :; do
  now=$(lines)
  if [ -n "$now" ]; then
    sum=$(printf '%s' "$now" | cksum)
    if [ "$sum" != "$(cat "$SEEN" 2>/dev/null)" ]; then
      printf '%s\n' "$sum" > "$SEEN"
      echo "FAST-WAKE: new message lines ($(date -u +%H:%M:%SZ))"
      printf '%s\n' "$now"
      exit 0
    fi
  fi
  sleep "${FAST_WATCH_SLEEP:-5}"
done
