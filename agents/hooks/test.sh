#!/usr/bin/env bash
#
# test.sh — the tests of the seat guard adapters and of install.sh.
#   bash agents/hooks/test.sh             run them
#   bash agents/hooks/test.sh --selftest  flip one expectation; expect exactly one FAIL
#
# 1. Each line of fixtures/<cli>.txt is "<deny|cap|allow> <payload JSON>". The
#    adapter <cli>.sh gets the payload as a standing seat (AGENT_ROLE=ORCH).
#    The Claude adapter has its cases in .claude/hooks/cases.txt.
# 2. install.sh in a temporary HOME: install, check green, delete one link,
#    check red, put a file there, install again, check green, file backed up.
set -u
cd "$(dirname "${BASH_SOURCE[0]}")" || exit 1
H=$PWD; C=$(cd ../.. && pwd -P)
SELF=0; [ "${1:-}" = --selftest ] && SELF=1
T=$(mktemp -d "${TMPDIR:-/tmp}/seatguard.XXXXXX") || exit 1
trap 'rm -rf "$T"' EXIT
pass=0; fail=0
ok() { # <want> <got> <label>
  if [ "$1" = "$2" ]; then pass=$((pass + 1)); else fail=$((fail + 1)); printf 'FAIL %s: want %s got %s\n' "$3" "$1" "$2"; fi
}

# The verdict of an adapter on one payload: deny (exit 2, or a deny or block
# decision), cap (a changed timeout of 30000 ms), or allow (nothing).
verdict() { # <adapter> <payload>
  local out rc
  out=$(printf '%s' "$2" | AGENT_ROLE=ORCH AGENT_BUS_DIR="$T/none" bash "$1" 2>/dev/null); rc=$?
  if [ "$rc" = 2 ] || printf '%s' "$out" | grep -qE '"(deny|block)"'; then echo deny
  elif printf '%s' "$out" | grep -qE '"timeout(_ms)?": ?30000'; then echo cap
  else echo allow; fi
}

flip=$SELF
for f in fixtures/*.txt; do
  cli=$(basename "$f" .txt)
  while read -r want payload; do
    case "$want" in ''|'#'*) continue ;; esac
    if [ "$flip" = 1 ]; then flip=0; case "$want" in allow) want=deny ;; *) want=allow ;; esac; fi
    ok "$want" "$(verdict "$cli.sh" "$payload")" "$cli: $payload"
  done < "$f"
done

if [ "$SELF" = 1 ]; then
  [ "$fail" = 1 ] && { echo "selftest OK: the flipped expectation gave exactly one FAIL"; exit 0; }
  echo "selftest BROKEN: want exactly 1 FAIL, got $fail"; exit 1
fi

# The Kilo plugin glue: it refuses a foreground task and cuts a bash timeout.
if command -v node >/dev/null 2>&1; then
  r=$(AGENT_ROLE=ORCH AGENT_BUS_DIR="$T/none" node --input-type=module -e '
    const SeatGuard = (await import(process.argv[1])).default.server
    const h = (await SeatGuard({ client: { session: { get: async () => ({ data: {} }) } } }))["tool.execute.before"]
    let v = "allow"; try { await h({ tool: "task", sessionID: "s" }, { args: { prompt: "p" } }) } catch { v = "deny" }
    const a = { command: "make", timeout: 31000 }; await h({ tool: "bash", sessionID: "s" }, { args: a })
    console.log(v, a.timeout)' "$H/kilo-plugin.js" 2>&1)
  ok "deny 30000" "$r" 'kilo-plugin.js: refuse a foreground task, cut a 31 s bash timeout'
else
  echo 'SKIP kilo-plugin.js: node is not on PATH'
fi

# install.sh in a temporary HOME, with a stub for each CLI of the manifest.
mkdir -p "$T/bin" "$T/home"
for c in $(awk '!/^#/ && NF { print $1 }' install.manifest | sort -u); do
  printf '#!/bin/sh\nexit 0\n' > "$T/bin/$c"; chmod +x "$T/bin/$c"
done
ln -s "$(command -v jq)" "$T/bin/jq"
inst() { HOME="$T/home" PATH="$T/bin:/usr/bin:/bin" bash "$C/install.sh" "$@" > "$T/log" 2>&1; echo $?; }
ok 0 "$(inst)" 'install exits 0'
ok 0 "$(inst --check)" 'the check after install is green'
l=$(find "$T/home" -type l | sort | head -n 1)
[ -n "$l" ] && rm -f "$l"
ok 1 "$(inst --check)" "the check is red after one link (${l#"$T"/}) is deleted"
[ -n "$l" ] && echo plain > "$l"
ok 0 "$(inst)" 'install again exits 0'
ok 0 "$(inst --check)" 'the check after install again is green'
ok 1 "$(find "$T/home/.agent-setup-backup" -type f -name "${l##*/}" 2>/dev/null | wc -l | tr -d ' ')" 'the plain file is in the backup directory'
[ "$fail" = 0 ] || cat "$T/log"

printf '%s passed, %s failed\n' "$pass" "$fail"
exit $(( fail > 0 ? 1 : 0 ))
