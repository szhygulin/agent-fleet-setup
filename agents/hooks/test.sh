#!/usr/bin/env bash
#
# test.sh — the tests of the seat guard adapters and of install.sh.
#   bash agents/hooks/test.sh             run them
#   bash agents/hooks/test.sh --selftest  flip one expectation; expect exactly one FAIL
#
# 1. Each line of fixtures/<cli>.txt is "<deny|cap:<timeout>|allow> <payload JSON>",
#    where <timeout> is the new timeout in the unit of the CLI. The
#    adapter <cli>.sh gets the payload as a standing seat: seat() starts it as
#    a seat starts its CLI (AGENT_ROLE=ORCH AGENT_ROLE_PID=$$ exec <cli>).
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

# seat <command>: run it under a fake seat CLI (python3, not a shell) whose PID is AGENT_ROLE_PID.
seat() { AGENT_ROLE=ORCH AGENT_BUS_DIR="$T/none" python3 -c 'import os,subprocess,sys; os.environ["AGENT_ROLE_PID"]=str(os.getpid()); sys.exit(subprocess.run(sys.argv[1:]).returncode)' "$@"; }

# The verdict of an adapter on one payload: deny (exit 2, or a deny or block
# decision), cap:<the new timeout> (updatedInput), or allow (nothing).
verdict() { # <adapter> <payload>
  local out rc
  out=$(printf '%s' "$2" | seat bash "$1" 2>/dev/null); rc=$?
  if [ "$rc" = 2 ] || printf '%s' "$out" | grep -qE '"(deny|block)"'; then echo deny
  elif printf '%s' "$out" | grep -q '"updatedInput"'; then echo "cap:$(printf '%s' "$out" | jq -r '.hookSpecificOutput.updatedInput.timeout')"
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

# AGENT_ROLE marks a seat only when AGENT_ROLE_PID is one of the first 4
# ancestors of the hook. A child CLI that gets AGENT_ROLE from a seat is free.
p=$(grep -m1 '^deny ' fixtures/claude.txt | cut -d' ' -f2-)
v() { grep -q '"deny"' && echo deny || echo allow; }
ok allow "$(printf '%s' "$p" | env -u AGENT_ROLE_PID AGENT_ROLE=ORCH AGENT_BUS_DIR="$T/none" bash claude.sh | v)" 'AGENT_ROLE with no AGENT_ROLE_PID is not a seat'
ok allow "$(printf '%s' "$p" | AGENT_ROLE=ORCH AGENT_ROLE_PID=1 AGENT_BUS_DIR="$T/none" bash claude.sh | v)" 'an AGENT_ROLE_PID that is not an ancestor is not a seat'
ok deny "$(printf '%s' "$p" | seat bash claude.sh | v)" 'the hook of the seat CLI is in the seat'
# A child task CLI that the seat starts from its tool shell (bash -c replaces itself).
ok allow "$(printf '%s' "$p" | seat bash -c 'python3 -c "import subprocess,sys; sys.exit(subprocess.run([\"/bin/sh\", \"-c\", sys.argv[1]]).returncode)" "bash claude.sh"' | v)" 'the hook of a child CLI of the seat is not in the seat'

# The Kilo plugin glue: it refuses a foreground task and cuts a bash timeout.
if command -v node >/dev/null 2>&1; then
  r=$(AGENT_ROLE=ORCH AGENT_BUS_DIR="$T/none" node --input-type=module -e '
    process.env.AGENT_ROLE_PID = String(process.pid)
    const SeatGuard = (await import(process.argv[1])).default.server
    const h = (await SeatGuard({ client: { session: { get: async () => ({ data: {} }) } } }))["tool.execute.before"]
    let v = "allow"; try { await h({ tool: "task", sessionID: "s" }, { args: { prompt: "p" } }) } catch { v = "deny" }
    const a = { command: "make", timeout: 31000 }; await h({ tool: "bash", sessionID: "s" }, { args: a })
    console.log(v, a.timeout)' "$H/kilo-plugin.js" 2>&1)
  ok "deny 30000" "$r" 'kilo-plugin.js: refuse a foreground task, cut a 31 s bash timeout'
else
  echo 'SKIP kilo-plugin.js: node is not on PATH'
fi

# The role-files adapters print the role files of a seat (role-files.sh), and
# nothing for a session with no role. The role is read as the seat guard reads it.
B="$T/bus"; mkdir -p "$B/roles"; printf 'ORCH\n' > "$B/roles/rs"; printf 'QA\n' > "$B/roles/rq"; printf 'ISO\n' > "$B/roles/ri"  # rn has no entry
has() { grep -c "$1" | tr -d ' '; }
cx() { printf '{"session_id":"%s","cwd":"","hook_event_name":"SessionStart","source":"compact"}' "$1" | env -u AGENT_ROLE AGENT_BUS_DIR="$B" bash codex-roles.sh; }
ok 1 "$(cx rs | jq -r '.hookSpecificOutput.additionalContext' | has 'BEGIN role file .*orchestrator-checks.md')" 'codex-roles.sh: an ORCH seat gets orchestrator-checks.md'
ok 1 "$(cx ri | jq -r '.hookSpecificOutput.additionalContext' | has 'BEGIN role file .*isolated-launcher.md')" 'codex-roles.sh: an ISO seat gets isolated-launcher.md'
ok SessionStart "$(cx rs | jq -r '.hookSpecificOutput.hookEventName')" 'codex-roles.sh: the output is SessionStart additionalContext'
ok 0 "$(cx rn | wc -c | tr -d ' ')" 'codex-roles.sh: a session with no role gets nothing'
ok 0 "$(cx rq | wc -c | tr -d ' ')" 'codex-roles.sh: a task role (QA) gets nothing'
ok 1 "$(jq '[.hooks.SessionStart[] | select(.matcher | test("compact")) | .hooks[] | select(.command | test("codex-roles.sh")) | select(.additionalContextLimit > 2500)] | length' codex-hooks.json)" 'codex-hooks.json: SessionStart runs codex-roles.sh after a compaction, over the default limit'
km() { printf '{"hook_event_name":"%s","session_id":"%s","cwd":""}' "$1" "$2" | env -u AGENT_ROLE AGENT_BUS_DIR="$B" bash kimi-roles.sh | jq -r '.hookSpecificOutput.additionalContext // empty' | has 'BEGIN role file .*agents/README.md'; }
ok 1 "$(km SessionStart rs)" 'kimi-roles.sh: SessionStart prints the role files'
ok 0 "$(km UserPromptSubmit rs)" 'kimi-roles.sh: a prompt with no compaction before it prints nothing'
ok 0 "$(km PostCompact rs)" 'kimi-roles.sh: PostCompact prints nothing'
ok 1 "$(km UserPromptSubmit rs)" 'kimi-roles.sh: the first prompt after a compaction prints the role files'
ok 0 "$(km UserPromptSubmit rs)" 'kimi-roles.sh: the second prompt after it prints nothing'
km PostCompact rs >/dev/null; km SessionStart rs >/dev/null
ok 0 "$(km UserPromptSubmit rs)" 'kimi-roles.sh: a SessionStart after a compaction clears the mark, so the next prompt prints nothing'
km PostCompact rn >/dev/null
ok 0 "$(km UserPromptSubmit rn)" 'kimi-roles.sh: a session with no role gets nothing after a compaction'
# The env marker: the hook of the seat CLI prints, a child CLI of the seat does not.
ok 1 "$(printf '{"session_id":"none","cwd":""}' | seat bash codex-roles.sh | has 'orchestrator-checks.md')" 'codex-roles.sh: AGENT_ROLE of the seat CLI counts'
ok 0 "$(printf '{"session_id":"none","cwd":""}' | env -u AGENT_ROLE_PID AGENT_ROLE=ORCH AGENT_BUS_DIR="$T/none" bash codex-roles.sh | wc -c | tr -d ' ')" 'codex-roles.sh: AGENT_ROLE with no AGENT_ROLE_PID is not a seat'
if command -v node >/dev/null 2>&1; then
  r=$(env -u AGENT_ROLE AGENT_BUS_DIR="$B" node --input-type=module -e '
    const RF = (await import(process.argv[1])).default.server
    const h = (await RF({ directory: "" }))["experimental.chat.system.transform"]
    const a = { system: ["base"] }; await h({ sessionID: "rs" }, a)
    const b = { system: ["base"] }; await h({ sessionID: "rn" }, b)
    console.log(a.system.length, /orchestrator-checks\.md/.test(a.system[1] ?? ""), b.system.length)' "$H/kilo-roles-plugin.js" 2>&1)
  ok "2 true 1" "$r" 'kilo-roles-plugin.js: a seat gets the role files in its system prompt, a session with no role does not'
  # The re-arm line comes in the first request and in the first request after a compaction, not in each request.
  r=$(env -u AGENT_ROLE AGENT_BUS_DIR="$B" node --input-type=module -e '
    const p = await (await import(process.argv[1])).default.server({ directory: "" })
    const h = p["experimental.chat.system.transform"]
    const req = async () => { const o = { system: [] }; await h({ sessionID: "rs" }, o); const t = o.system[0] ?? ""
      return (/BEGIN role file/.test(t) ? "F" : "-") + (/before other work, re-arm each wake path/.test(t) ? "R" : "-") }
    const out = [await req(), await req()]
    await p.event({ event: { type: "session.compacted", properties: { sessionID: "rs" } } })
    out.push(await req(), await req())
    console.log(out.join(" "))' "$H/kilo-roles-plugin.js" 2>&1)
  ok "FR F- FR F-" "$r" 'kilo-roles-plugin.js: the re-arm line only in the first request after a start or a compaction'
else
  echo 'SKIP kilo-roles-plugin.js: node is not on PATH'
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

# A checkout at a link target (a clone at ~/.claude-config) is never moved.
d=.claude-config; [ -f "$C/CLAUDE.md" ] || d=.agent-config
mkdir -p "$T/h2/$d" && (cd "$C" && tar cf - --exclude .git .) | (cd "$T/h2/$d" && tar xf -)
ok 1 "$(HOME="$T/h2" PATH="$T/bin:/usr/bin:/bin" bash "$T/h2/$d/install.sh" > "$T/log" 2>&1; echo $?)" "install from a checkout at ~/$d exits 1"
ok 1 "$([ -f "$T/h2/$d/install.sh" ] && [ ! -L "$T/h2/$d" ] && echo 1)" "the checkout at ~/$d stays in place"

# A Kimi config with an old seat-guard block (no marker line) gets no second block.
if [ -f "$C/AGENTS.md" ]; then
  mkdir -p "$T/h3/.kimi-code" && printf '[[hooks]]\nevent = "PreToolUse"\ncommand = "bash agents/hooks/kimi.sh"\n' > "$T/h3/.kimi-code/config.toml"
  HOME="$T/h3" PATH="$T/bin:/usr/bin:/bin" bash "$C/install.sh" > "$T/log" 2>&1
  ok 1 "$(grep -c 'agents/hooks/kimi.sh' "$T/h3/.kimi-code/config.toml")" 'an old Kimi block gets no second block'
fi
# The user's own Codex files: a private config.toml, agents/*.toml and a hooks.json
# with its own SessionStart hook. Install keeps each one, and the check stays green.
if [ -f "$C/AGENTS.md" ]; then
  U="$T/h4"; mkdir -p "$U/.codex/agents"
  printf 'model = "mine"\n' > "$U/.codex/config.toml"; printf 'name = "mine"\n' > "$U/.codex/agents/mine.toml"
  printf '{"hooks":{"SessionStart":[{"hooks":[{"type":"command","command":"bash /bin/true mine.sh"}]}]}}\n' > "$U/.codex/hooks.json"
  i4() { HOME="$U" PATH="$T/bin:/usr/bin:/bin" bash "$C/install.sh" "$@" > "$T/log" 2>&1; echo $?; }
  ok 0 "$(i4)" "install over the user's own Codex files exits 0"
  ok 'model = "mine"' "$([ -L "$U/.codex/config.toml" ] && echo link || cat "$U/.codex/config.toml")" "the user's config.toml stays in place"
  ok 1 "$([ ! -L "$U/.codex/agents" ] && [ -f "$U/.codex/agents/mine.toml" ] && echo 1)" "the user's agents/*.toml stays visible"
  ok 1 "$(jq '[.hooks.SessionStart[]?.hooks[].command] | map(select(test("mine.sh"))) | length' "$U/.codex/hooks.json" 2>/dev/null)" "the user's SessionStart hook stays registered"
  ok 1 "$(jq '[.hooks.PreToolUse[]?.hooks[].command] | map(select(test("codex.sh"))) | length' "$U/.codex/hooks.json" 2>/dev/null)" 'the seat guard is registered beside it'
  ok 1 "$(jq '[.hooks.SessionStart[]?.hooks[].command] | map(select(test("codex-roles.sh"))) | length' "$U/.codex/hooks.json" 2>/dev/null)" 'the role-files hook is registered beside the user SessionStart hook'
  ok 0 "$(i4 --check)" "the check is green with the user's own files in place"
  ok 0 "$(i4)" 'install again exits 0'
  ok 1 "$(jq '[.hooks.PreToolUse[]?.hooks[].command] | map(select(test("codex.sh"))) | length' "$U/.codex/hooks.json" 2>/dev/null)" 'install again adds no second guard'
  jq 'del(.hooks.PreToolUse)' "$U/.codex/hooks.json" > "$T/hj" && cp "$T/hj" "$U/.codex/hooks.json"
  ok 1 "$(i4 --check)" 'the check is red when the guard is not registered'
  ok 0 "$(i4)" 'install again puts the guard back'
  jq '.hooks.SessionStart |= map(select([.hooks[].command] | map(test("codex-roles.sh")) | any | not))' "$U/.codex/hooks.json" > "$T/hj" && cp "$T/hj" "$U/.codex/hooks.json"
  ok 1 "$(i4 --check)" 'the check is red when the role-files hook is not registered'
  ok 1 "$(grep -c 'does not register agents/hooks/codex-roles.sh' "$T/log")" 'the check names the missing role-files hook'
fi
# A hooks.json that links to the user's own file stays a link, and the merge goes into that file.
# A hooks.json that is not JSON is kept, with no temporary file left. A config.toml that an old
# install linked into the checkout becomes a copy.
if [ -f "$C/AGENTS.md" ]; then
  U="$T/h5"; mkdir -p "$U/.codex" "$U/dots"
  printf '{"hooks":{"SessionStart":[{"hooks":[{"type":"command","command":"bash /bin/true mine.sh"}]}]}}\n' > "$U/dots/hooks.json"
  ln -s ../dots/hooks.json "$U/.codex/hooks.json"; ln -s "$C/codex/config.toml" "$U/.codex/config.toml"
  i5() { HOME="$U" PATH="$T/bin:/usr/bin:/bin" bash "$C/install.sh" "$@" > "$T/log" 2>&1; echo $?; }
  ok 1 "$(i5 --check)" 'the check is red while config.toml links into the checkout'
  ok 0 "$(i5)" 'install over a linked hooks.json exits 0'
  ok 1 "$([ -L "$U/.codex/hooks.json" ] && echo 1)" "the link to the user's own hooks.json stays"
  ok 1 "$(jq '[.hooks.SessionStart[]?.hooks[].command] | map(select(test("mine.sh"))) | length' "$U/dots/hooks.json" 2>/dev/null)" "the user's own hooks.json keeps its hook"
  ok 1 "$(jq '[.hooks.PreToolUse[]?.hooks[].command] | map(select(test("codex.sh"))) | length' "$U/dots/hooks.json" 2>/dev/null)" "the guard is merged into the user's own hooks.json"
  ok 1 "$([ ! -L "$U/.codex/config.toml" ] && cmp -s "$C/codex/config.toml" "$U/.codex/config.toml" && echo 1)" 'a config.toml link into the checkout becomes a copy'
  ok 0 "$(i5 --check)" 'the check is green after that install'
  U="$T/h6"; mkdir -p "$U/.codex"; printf '{"hooks": ' > "$U/.codex/hooks.json"
  HOME="$U" PATH="$T/bin:/usr/bin:/bin" bash "$C/install.sh" > "$T/log" 2>&1
  ok '{"hooks": ' "$(cat "$U/.codex/hooks.json")" 'a hooks.json that is not JSON stays as it was'
  ok 0 "$(find "$U/.codex" -name 'hooks.json.tmp.*' | wc -l | tr -d ' ')" 'a failed merge leaves no temporary file'
fi
# The tests of agents/scripts/*-test.sh. A case that needs a missing tool prints SKIP and does not fail.
for t in "$C"/agents/scripts/*-test.sh; do
  ok 0 "$(bash "$t" > "$T/script.log" 2>&1; echo $?)" "${t#"$C"/}"
  grep -E '^(SKIP|FAIL)' "$T/script.log"
done
[ "$fail" = 0 ] || cat "$T/log"

printf '%s passed, %s failed\n' "$pass" "$fail"
exit $(( fail > 0 ? 1 : 0 ))
