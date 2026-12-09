#!/usr/bin/env bash
# Tests of wake-seat.sh. Each case goes red without its guard.
#   bash agents/scripts/wake-seat-test.sh
# A fake kilo records each run. The lock cases need flock; without it they report SKIP.
set -u
S="$(cd "$(dirname "$0")" && pwd)/wake-seat.sh"
T=$(mktemp -d "${TMPDIR:-/tmp}/wakeseat.XXXXXX") || exit 1
trap 'rm -rf "${T:?}"' EXIT
fail=0
ok() { if [ "$1" = "$2" ]; then echo "PASS $3"; else echo "FAIL $3: want $1 got $2"; fail=1; fi; }
# The fake CLI: log the argv, mark an overlap if another run is active, then sleep $FAKE_SLEEP.
cat > "$T/kilo" <<'K'
#!/usr/bin/env bash
[ -e "$T/running" ] && echo overlap >> "$T/overlap"
: > "$T/running"; printf '%s|' "$@" >> "$T/runs"; echo >> "$T/runs"
[ -n "${FAKE_AGAIN:-}" ] && : > "$T/sid.again"
sleep "${FAKE_SLEEP:-0}"; rm -f "$T/running"
K
chmod +x "$T/kilo"
wake() { T="$T" KILO_BIN="$T/kilo" bash "$S" kilo "$T/sid"; echo $?; }
runs() { [ -f "$T/runs" ] && wc -l < "$T/runs" | tr -d ' ' || echo 0; }

# 1. A session id that the CLI can read as an option, or with a shell character, is refused.
for bad in '-x' '--help' 'a;b' 'a$(id)' 'a/../b'; do
  printf '%s\n' "$bad" > "$T/sid"; rm -f "$T/runs"
  ok "65 0" "$(wake 2>/dev/null) $(runs)" "refuse the session id $bad"
done

if ! command -v flock >/dev/null 2>&1; then
  echo "SKIP the lock cases: flock is not on PATH"
  exit "$fail"
fi

# 2. A good id goes to the CLI as one argument, after "run -s".
printf ' ses_AB-1 \n' > "$T/sid"; rm -f "$T/runs"
ok 0 "$(wake)" 'a good session id runs the CLI'
ok "run|-s|ses_AB-1|" "$(cut -c1-16 "$T/runs")" 'the CLI gets run -s <id>'

# 3. A wake while a wake runs does not start a second CLI run on the same session.
#    It makes the running wake run the CLI once more, after the first run.
rm -f "$T/runs" "$T/overlap"
( FAKE_SLEEP=2 wake >/dev/null ) & a=$!
sleep 0.5
ok 0 "$(FAKE_SLEEP=2 wake)" 'a second wake exits at once'
ok 0 "$(FAKE_SLEEP=2 wake)" 'a third wake exits at once'
wait "$a"
ok "2 none" "$(runs) $(cat "$T/overlap" 2>/dev/null || echo none)" 'two runs, one after the other, and no overlap'

# 4. A burst of wakes during each run stays bounded: at most 3 runs.
rm -f "$T/runs"
ok 0 "$(FAKE_AGAIN=1 wake)" 'a wake under a burst exits 0'
ok 3 "$(runs)" 'a burst gives at most 3 runs'
exit "$fail"
