#!/usr/bin/env bash
# Test for seat-fast-watch.sh: fires on a pending line, honors the flock.
set -u
T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT
mkdir -p "$T/d"
printf '12-09 12:00 test (id 1): hello seat\n' > "$T/d/kimi-pm.pending"

out=$(TG_WATCH_DIR="$T/d" bash "$(dirname "$0")/seat-fast-watch.sh" 2>&1)
echo "$out" | grep -q 'FAST-WAKE: pending non-empty' && echo "$out" | grep -q 'hello seat' \
  && echo "PASS pending-fire" || { echo "FAIL pending-fire: $out"; exit 1; }

# Empty dirs: clear the pending line first; the watcher must stay alive.
rm -f "$T/d/kimi-pm.pending"
( TG_WATCH_DIR="$T/d" bash "$(dirname "$0")/seat-fast-watch.sh" & echo $! > "$T/pid" ) >/dev/null 2>&1
sleep 1
if ! kill -0 "$(cat "$T/pid")" 2>/dev/null; then echo "FAIL: watcher exited on empty dirs"; exit 1; fi
# A second copy must exit at once on the flock (one active watcher per seat).
( TG_WATCH_DIR="$T/d" bash "$(dirname "$0")/seat-fast-watch.sh" & echo $! > "$T/pid2" ) >/dev/null 2>&1
sleep 1
if kill -0 "$(cat "$T/pid2")" 2>/dev/null; then echo "FAIL: duplicate watcher stayed up"; kill "$(cat "$T/pid2")"; exit 1; fi
kill "$(cat "$T/pid")" 2>/dev/null
echo "PASS empty-hold + duplicate-lock"
