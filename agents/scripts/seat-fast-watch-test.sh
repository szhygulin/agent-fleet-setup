#!/usr/bin/env bash
# Tests of seat-fast-watch.sh. Each case goes red without its guard.
#   bash agents/scripts/seat-fast-watch-test.sh
# The cases that need flock report SKIP when it is not on PATH.
set -u
S="$(cd "$(dirname "$0")" && pwd)/seat-fast-watch.sh"
T=$(mktemp -d "${TMPDIR:-/tmp}/fastwatch.XXXXXX") || exit 1
# Each background watcher writes its PID to $T/pids. The exit trap stops each one.
trap 'for p in $(cat "$T/pids" 2>/dev/null); do kill "$p" 2>/dev/null; done; rm -rf "${T:?}"' EXIT
fail=0
ok() { if [ "$1" = "$2" ]; then echo "PASS $3"; else echo "FAIL $3: want $1 got $2"; fail=1; fi; }
D="$T/d"; mkdir -p "$D"
fw() { TG_WATCH_DIR="$D" FAST_WATCH_SLEEP=0.2 bash "$S" "$@"; }
bg() { TG_WATCH_DIR="$D" FAST_WATCH_SLEEP=0.2 bash "$S" "$@" > "$T/bg.out" 2>&1 & echo $! >> "$T/pids"; echo $!; }
# bounded <command>: its exit code, or 143 if it still runs after 3 s (a guard that is missing must not hang the test).
bounded() { "$@" >/dev/null 2>&1 & local p=$! k; ( sleep 3; kill "$p" ) >/dev/null 2>&1 & k=$!; wait "$p"; local rc=$?; kill "$k" 2>/dev/null; echo "$rc"; }
alive() { sleep 1; kill -0 "$1" 2>/dev/null && echo up || echo down; }

# 1. The slug is required, and it can not move the paths out of the directory.
for bad in '' '../x' '-h' 'Kimi PM'; do
  ok 64 "$(bounded env TG_WATCH_DIR="$D" bash "$S" "$bad")" "refuse the slug '$bad'"
done

# 2. Without flock the watcher exits 69 with a reason, not 0 (a silent exit 0 looks like a wake).
mkdir -p "$T/noflock"; for c in mkdir cat grep date sleep cksum; do p=$(command -v "$c") && ln -s "$p" "$T/noflock/$c"; done
ok 69 "$(bounded env PATH="$T/noflock" TG_WATCH_DIR="$D" "$(command -v bash)" "$S" seat-a)" 'no flock: exit 69'

if ! command -v flock >/dev/null 2>&1; then
  echo "SKIP the watch cases: flock is not on PATH"
  exit "$fail"
fi

# 3. A pending line fires the watcher.
printf '12-09 12:00 test (id 1): hello seat\n' > "$D/seat-a.pending"
out=$(fw seat-a 2>&1)
ok "fire hello" "$(echo "$out" | grep -q 'FAST-WAKE' && echo fire) $(echo "$out" | grep -o hello)" 'a pending line fires'

# 4. A re-arm on the same content waits. It does not fire again (no wake loop).
p=$(bg seat-a)
ok up "$(alive "$p")" 'the same pending content does not fire again'
# 5. New content fires the waiting watcher.
printf '12-09 12:01 test (id 1): second\n' >> "$D/seat-a.pending"
sleep 1
ok "down second" "$(kill -0 "$p" 2>/dev/null && echo up || echo down) $(grep -o second "$T/bg.out" | head -1)" 'new content fires'

# 6. Spool message lines fire; header lines alone do not.
printf 'HOOK LISTENING\nSTATE 1:2\n' > "$D/seat-b.spool"
p=$(bg seat-b)
ok up "$(alive "$p")" 'header lines alone do not fire'
printf '12-09 12:02 test (id 1): spool line\n' >> "$D/seat-b.spool"
sleep 1
ok down "$(kill -0 "$p" 2>/dev/null && echo up || echo down)" 'a spool message line fires'

# 7. Empty files: the watcher waits. A second copy exits at once on the lock.
p=$(bg seat-c)
ok up "$(alive "$p")" 'the watcher waits on empty files'
q=$(bg seat-c)
ok down "$(alive "$q")" 'a second watcher exits on the lock'
exit "$fail"
