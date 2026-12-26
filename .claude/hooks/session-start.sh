#!/usr/bin/env bash
#
# session-start.sh — the one session-boundary hook.
#
# Every check reads a LIVE surface, compares it to the source of record that
# surface deploys from, and reports or reaps the difference. Idempotent,
# fail-open, always exits 0 — it never blocks session start.
#
# Runs at SessionStart, and at clean-exit SessionEnd with CLEANUP_SKIP_NET=1,
# which drops every network probe AND the report-only warnings — stdout at exit
# is a dead letter. DRY_RUN=1 prints without touching anything.
# Warnings go to STDOUT: a SessionStart hook's stderr is a dead letter at exit 0,
# its stdout is injected into the session.
set -u
DRY_RUN=${DRY_RUN:-0}
SKIP_NET=${CLEANUP_SKIP_NET:-0}
ROOT="$HOME/.claude"
CFG="${CLAUDE_CONFIG_DIR:-$HOME/.claude-config}"
MIN_AGE_DAYS=${MIN_AGE_DAYS:-7}
SESSION_SUBS="session-env file-history"

warn() { printf 'claude-cleanup: WARNING %s\n' "$1"; }

# macOS ships neither timeout(1) nor gtimeout, and a bare `timeout` dies 127 and
# no-ops its whole hook. Deliberately word-split at each call site.
_to=""
if   timeout  -k 1 5 true >/dev/null 2>&1; then _to="timeout -k 3 15"
elif gtimeout -k 1 5 true >/dev/null 2>&1; then _to="gtimeout -k 3 15"; fi

# Resolve the checkout the live config deploys from. Identity anchors on
# ~/.claude/CLAUDE.md's symlink, never on this hook's own path: ~/.claude/hooks
# may itself be a directory symlink, so a hook cannot read its own deploy target.
_deref() { # hop-bounded; stock macOS readlink has no -f
  local l="$1" n=0 t
  while [ -L "$l" ] && [ "$n" -lt 8 ]; do
    t=$(readlink "$l" 2>/dev/null) || break
    case "$t" in /*) l="$t" ;; *) l="${l%/*}/$t" ;; esac
    n=$((n + 1))
  done
  printf '%s' "$l"
}
REPO=""
if [ -L "$ROOT/CLAUDE.md" ]; then
  dep=$(_deref "$ROOT/CLAUDE.md")
  [ -e "$dep" ] && REPO=$(cd "${dep%/*}" 2>/dev/null && pwd -P)
  case "$REPO" in */agent-fleet-setup|*/agent-fleet-setup/.claude/worktrees/*) ;; *) REPO="" ;; esac
fi
[ -z "$REPO" ] && [ -d "$CFG/.claude/hooks" ] && REPO=$(cd "$CFG" 2>/dev/null && pwd -P)

# ── prune ~/.claude state whose source is gone ──────────────────────────────
if stat -f '%m' / >/dev/null 2>&1; then _MT=(stat -f '%m'); else _MT=(stat -c '%Y'); fi
NOW=$(date +%s)
tally=""
prune() { # <dir> <label>
  if [ "$DRY_RUN" = 1 ]; then echo "[dry-run] prune $2: $1"; else rm -rf "$1"; fi
  tally="$tally$2 "
}
doomed=""
for d in "$ROOT"/projects/*/; do
  [ -d "$d" ] || continue
  newest=$(find "$d" -type f -exec "${_MT[@]}" {} + 2>/dev/null | sort -n | tail -1)
  [ -n "$newest" ] || continue
  [ $(( (NOW - newest) / 86400 )) -lt "$MIN_AGE_DAYS" ] && continue
  # A project dir is doomed when its recorded cwd is gone, or it records none.
  cwd=""
  for jf in "$d"/*.jsonl; do
    [ -f "$jf" ] || continue
    cwd=$(grep -m1 -ho '"cwd":"[^"]*"' "$jf" 2>/dev/null | head -1 | sed 's/^"cwd":"//; s/"$//')
    [ -n "$cwd" ] && break
  done
  [ -n "$cwd" ] && [ -d "$cwd" ] && continue
  for jf in "$d"/*.jsonl; do [ -f "$jf" ] && doomed="$doomed $(basename "$jf" .jsonl)"; done
  prune "$d" projects
done
for sid in $doomed; do            # deliberate word-split
  for sub in $SESSION_SUBS; do [ -d "$ROOT/$sub/$sid" ] && prune "$ROOT/$sub/$sid" "$sub"; done
done

# ── restate this session's roles ────────────────────────────────────────────
# A role is assigned in a user turn, and a compaction or a resume can drop that
# turn from context while the role map still holds it. Stdout here is injected
# into the session, so the role survives. The map is a file the user's account
# can write, so an entry is printed only when it is nothing but role codes, and
# an ORCH code is stated together with whether the root-owned seat file backs it.
# Runs BEFORE the reaper below, and refreshes the entry it restates.
if [ "$SKIP_NET" != 1 ] && [ ! -t 0 ] && command -v jq >/dev/null 2>&1; then
  sid=$(jq -r '.session_id // ""' 2>/dev/null)
  case "$sid" in ''|*[!A-Za-z0-9-]*) sid="" ;; esac
  rf="${AGENT_BUS_DIR:-$ROOT/agent-bus}/roles/$sid"
  if [ -n "$sid" ] && [ -f "$rf" ] && [ "$(wc -c < "$rf" 2>/dev/null | tr -d ' ')" -le 64 ]; then
    role=$(head -n 1 "$rf" 2>/dev/null | tr -d '\r')
    case "$role" in
      ''|[!A-Za-z]*|*[!A-Za-z0-9+]*) ;;
      *)
        [ "$DRY_RUN" = 1 ] || touch "$rf" 2>/dev/null
        printf 'claude-roles: the role map (written by session-title.sh) holds %s for this session, and a role holds across compaction and resume. Work inside it. Its role files are printed in full in this session start'"'"'s \"claude-roles: role files, part N of M\" blocks (role-files.sh); read every part. If no part 1 block is in context, read %s/agents/README.md and the role'"'"'s file now.\n' "$role" "$CFG"
        case "+$(printf '%s' "$role" | tr 'a-z' 'A-Z')+" in
          *+ORCH+*|*+ORCH[0-9]*)
            seat="/etc/claude-orchestrator/$sid"
            if [ -f "$seat" ] && [ "$(stat -c %u "$seat" 2>/dev/null || stat -f %u "$seat" 2>/dev/null)" = 0 ]; then
              printf 'claude-roles: the root-owned orchestrator seat file is on file for this session.\n'
            else
              warn "the role map names this session ORCH but no root-owned seat file backs it, so its relays are void — the user grants it from their own terminal: sudo $CFG/agents/scripts/orchestrator-seat.sh grant $sid <this session's name>"
            fi ;;
        esac
        # A standing seat keeps a fleet watcher from its session's start
        # (agents/README.md, Coordination). The map holds role codes, not seat names, so a watcher
        # counts when its --seat name ends in the code ("ORCH", "Beta REVIEWER2"):
        # this proves one runs on this host for the code, not that it is this
        # session's. A pgrep error is UNKNOWN, never a silent pass.
        for code in $(printf '%s' "$role" | tr 'a-z+' 'A-Z '); do   # deliberate word-split
          case "$code" in ORCH|ORCH[0-9]*|REVIEWER|REVIEWER[0-9]*) ;; *) continue ;; esac
          # In a UTF-8 locale, macOS pgrep fails on a process with arguments that are not UTF-8.
          pids=$(LC_ALL=C pgrep -u "$(id -u)" -i -f -- "agents/scripts/tg_watch\.py .*--seat[= ][\"']?([^ \"'-][^ ]* ){0,3}$code[\"']?( |\$)" 2>/dev/null); rc=$?
          # The listener (--follow) stays up when the waiter ended. It wakes no session, so it does not count.
          if [ "$rc" = 0 ]; then
            rc=1
            for w in $pids; do case "$(LC_ALL=C ps -o command= -p "$w" 2>/dev/null)" in ''|*" --follow"*) ;; *) rc=0 ;; esac; done
          fi
          case $rc in
            0) ;;
            1) warn "this session holds the standing seat $code, but no fleet watcher runs for it on this host (no tg_watch.py --seat ...$code process) — arm $CFG/agents/scripts/tg_watch.py on the fleet channel the team setup record names before other work (README, Telegram watcher)" ;;
            *) warn "fleet-watcher check UNKNOWN for standing seat $code — pgrep failed" ;;
          esac
        done ;;
    esac
  fi
fi

# Role-map entries: session-title.sh writes one per session id and nothing
# reaped them, so a retired seat kept reading as live in the
# roster. An entry is reaped once its transcript is gone, or once NEITHER the
# entry nor the transcript has been written for MIN_AGE_DAYS — a role is no
# longer re-registered after a compaction, so the transcript is the liveness
# signal and a working session is never unseated.
for f in "${AGENT_BUS_DIR:-$ROOT/agent-bus}"/roles/*; do
  [ -f "$f" ] || continue
  n=${f##*/}
  tj=$(ls "$ROOT"/projects/*/"$n".jsonl 2>/dev/null | head -n 1)
  if [ -n "$tj" ]; then
    m1=$("${_MT[@]}" "$f" 2>/dev/null || echo "$NOW"); m2=$("${_MT[@]}" "$tj" 2>/dev/null || echo "$NOW")
    [ "$m2" -gt "$m1" ] 2>/dev/null && m1=$m2
    [ $(( (NOW - m1) / 86400 )) -lt "$MIN_AGE_DAYS" ] && continue
  fi
  if [ "$DRY_RUN" = 1 ]; then echo "[dry-run] prune seat: $n ($(cat "$f" 2>/dev/null))"; else rm -f "$f"; fi
  tally="${tally}seat "
done

# ── reap orphaned runaway processes ─────────────────────────────────────────
# One mechanism over one table; a new runaway class is a ROW:
#   label ; pgrep -f pattern ; ancestor depth ; min age seconds ; ownership proof
# SAFETY INVARIANT: a process is killed only when it READS AS ORPHANED — no live
# claude/node owner within its row's ancestor depth, and init, or a subreaper
# standing in for it, reached inside it. That read is evidence, never proof.
# A live session's child survives whatever its name, so an in-session runaway is
# out of scope by design and still needs a manual kill.
# Where the desktop init — `systemd --user`, launchd — parents everything the
# user runs, that walk proves nothing by itself, so a row may demand a second and
# kernel-attested proof about the process. The cmdline then only enumerates
# candidates and carries no safety weight.
# DEPTH IS A CLAIM ABOUT REPARENTING, and only depth 1 makes it: past that,
# `is_orphan` reads "my parent is alive and ITS parent is init" — every process a
# desktop app spawns — as orphaned, and the row is back to its pattern for a
# boundary. A wrapper's child goes with the wrapper through the pkill below, or is
# caught next boundary once it has reparented for real.
REAP_TABLE='
shell;/\.claude/shell-snapshots/snapshot-;1;0
tsserver;(^|/)tsserver\.js|(^|/)typescript-language-server;1;600
vitest;node_modules/vitest/dist/workers/;1;600
chain-node;(^|/)anvil( |$)|(^|/)hardhat node( |$);1;600
grep-search;(^|/)ugrep( |$)|(^|/)rg( |$);1;600
scratch-proc;/claude-[0-9]+/;1;600;scratch
mcp;(^|[/@ ._-])mcp([@ _-]|$)|mcp[._-]server|@modelcontextprotocol;1;600;stdio
'
# The scratchpad root is /tmp/claude-<uid>, resolved to its physical path: on
# macOS TMPDIR names /var/folders/... while the scratchpad sits under /private/tmp,
# so the variable points at the wrong tree and every cwd read reports the real one.
SCRATCH_ROOT=$(cd "/tmp/claude-$(id -u)" 2>/dev/null && pwd -P)
# Evidence the KERNEL attests, never what a cmdline says: an editor opened on a
# scratchpad file NAMES that path without owning it. `scratch` proves the process
# lives in a scratchpad; `stdio` proves only that a LAUNCHER wired fd 0 rather
# than a terminal — which is why it is paired with depth 1, never trusted alone.
# Evidence that cannot be read spares the process, the doubt rule is_orphan runs.
owns() { # <pid> <proof>
  local p=$1 v
  case "$2" in
    scratch)  # cwd resolves inside a scratchpad
      [ -n "$SCRATCH_ROOT" ] || return 1
      v=$(readlink "/proc/$p/cwd" 2>/dev/null) ||
        v=$(lsof -a -p "$p" -d cwd -Fn 2>/dev/null | sed -n 's/^n//p')
      case "${v:-.}/" in "$SCRATCH_ROOT"/*) return 0 ;; esac ;;
    stdio)    # fd 0 wired by a launcher, not a terminal, a file or /dev/null
      v=$(readlink "/proc/$p/fd/0" 2>/dev/null) ||
        v=$(lsof -a -p "$p" -d 0 -Ft 2>/dev/null | sed -n 's/^t//p')
      case "$v" in pipe:*|socket:*|PIPE|unix) return 0 ;; esac ;;
  esac
  return 1
}
# `etimes` is a procps extension: macOS ps rejects the keyword, the read came back
# empty, and an empty age sanitized to 0 fails every row's `-gt` — so the whole
# table was a silent no-op there. `etime` is the portable spelling both ps builds
# answer, at the cost of parsing [[DD-]HH:]MM:SS back into seconds.
etime_secs() { # <pid>
  local e d=0 h=0 m s
  e=$(ps -o etime= -p "$1" 2>/dev/null | tr -d ' ')
  case "$e" in ''|*[!0-9:-]*) printf 0; return ;; esac
  case "$e" in *:*) ;; *) printf 0; return ;; esac
  case "$e" in *-*) d=${e%%-*}; e=${e#*-} ;; esac
  case "$e" in *:*:*) h=${e%%:*}; e=${e#*:} ;; esac
  m=${e%%:*}; s=${e#*:}
  case "$s" in *:*) printf 0; return ;; esac   # more fields than any ps emits
  # Without 10#, a zero-padded field is read as octal and 08 dies "value too great".
  printf '%s' "$(( 10#${d:-0} * 86400 + 10#${h:-0} * 3600 + 10#${m:-0} * 60 + 10#${s:-0} ))"
}
is_orphan() { # <pid> <depth>
  local p=$1 d=$2 comm
  while [ "$d" -gt 0 ]; do
    p=$(ps -o ppid= -p "$p" 2>/dev/null | tr -d ' ')
    [ -n "$p" ] || return 1          # an UNREADABLE parent is UNKNOWN, never orphaned
    comm=$(ps -o comm= -p "$p" 2>/dev/null); comm=${comm##*/}
    case "$comm" in claude*|node*) return 1 ;; esac
    case "$p:$comm" in 1:*|0:*|*:systemd) return 0 ;; esac
    # WSL2 hands orphans to a per-session subreaper under /init rather than to pid
    # 1, so the walk above never reached init and every row was a silent no-op.
    # This is the `systemd --user` case above under another name and proves no
    # more: a subreaper parents its OWN children as well as the orphans it
    # adopted, and nothing here separates the two. Session leadership does not —
    # the leftovers this table exists to catch are themselves leaders. Nor does
    # the `stdio` proof, which a subreaper wires by construction, so that row
    # keeps only its depth here. The ppid is what bounds the class: a live interop
    # session keeps its own /init between the subreaper and pid 1, so only a
    # subreaper outliving the session that launched it is ever reached. Of the two
    # marks only ppid is kernel-attested; off WSL, where every daemon's child
    # clears it, argv is the whole bound.
    [ "$(ps -o ppid= -p "$p" 2>/dev/null | tr -d ' ')" = 1 ] &&
      [ "$(ps -ww -o args= -p "$p" 2>/dev/null)" = /init ] && return 0
    d=$((d - 1))
  done
  return 1
}
while IFS=';' read -r label pat depth minage proof; do
  [ -n "${label:-}" ] || continue
  # A malformed row is skipped WHOLE and the skip is announced: a silently
  # disabled reaper reads exactly like a healthy one.
  case "${depth:-}:${minage:-}" in *[!0-9:]*|:*|*:)
    warn "reaper row '$label' is malformed (depth=${depth:-} minage=${minage:-}) — row DISABLED"; continue ;;
  esac
  case "${proof:-}" in ''|scratch|stdio) ;; *)
    warn "reaper row '$label' names unknown ownership proof '$proof' — row DISABLED"; continue ;;
  esac
  # A pattern starting with '-' is parsed as OPTIONS without the `--`: pgrep dies
  # 2 with a usage dump on the stderr this discards, which is indistinguishable
  # from the exit 1 that means "no match" — the row then reaps nothing and says
  # nothing. Separating "rejected" (>1) from "no match" (1) is what makes it loud,
  # and it is also what keeps this safe on a pgrep that does not accept `--`:
  # that build announces a DISABLED row instead of silently matching nothing.
  hits=$(pgrep -f -- "$pat" 2>/dev/null); rc=$?
  if [ "$rc" -gt 1 ]; then
    warn "reaper row '$label' pattern was REJECTED by pgrep (exit $rc) — row DISABLED"; continue
  fi
  while IFS= read -r pid; do
    [ -n "$pid" ] && kill -0 "$pid" 2>/dev/null || continue
    # Never the agent itself: an `mcp` token reaches any headless `claude -p`
    # cmdline that merely mentions one, and that kill lands on a live session.
    # Keyed on the ARGV the row matched, not on comm — comm is `claude` only for
    # the native build, and `node` under an npm or bun install.
    self=$(ps -ww -o args= -p "$pid" 2>/dev/null)
    case "$self" in
      claude|claude\ *|*/claude|*/claude\ *|*@anthropic-ai/claude-code/*) continue ;;
    esac
    is_orphan "$pid" "$depth" || continue
    [ -z "$proof" ] || owns "$pid" "$proof" || continue
    age=$(etime_secs "$pid")
    [ "$age" -gt "$minage" ] || continue
    if [ "$DRY_RUN" = 1 ]; then echo "[dry-run] reap $label: pid=$pid age=${age}s"
    else pkill -TERM -P "$pid" 2>/dev/null; kill -TERM "$pid" 2>/dev/null
         sleep 0.5; kill -0 "$pid" 2>/dev/null && kill -KILL "$pid" 2>/dev/null; fi
    tally="$tally$label "
  done <<EOF
$hits
EOF
done < <(printf '%s\n' "$REAP_TABLE")
[ -n "$tally" ] && printf 'claude-cleanup: %s\n' "$(printf '%s\n' $tally | sort | uniq -c | awk '{printf "%s=%s ", $2, $1}')"

# ── deploy drift: the manifest check of install.sh ──────────────────────────
# One list, agents/hooks/install.manifest, names each link and hook. This block
# runs `install.sh --check`, which changes nothing. Report-only, so SessionEnd
# (SKIP_NET=1) skips it: stdout at exit is a dead letter.
if [ "$SKIP_NET" != 1 ]; then
  if [ -z "$REPO" ] || [ ! -f "$REPO/install.sh" ]; then
    warn "~/.claude/CLAUDE.md does not resolve to a checkout with install.sh — in the checkout, run ./install.sh (see the README)"
  else
    out=$($_to bash "$REPO/install.sh" --check 2>&1); rc=$?
    case "$rc" in
      0) ;;
      1) printf '%s\n' "$out" | grep '^DRIFT' | while IFS= read -r l; do warn "deploy $l — run $REPO/install.sh"; done ;;
      *) warn "deploy-drift check UNKNOWN — install.sh --check exited $rc" ;;
    esac
  fi
fi

# ── config staleness: is the live checkout behind its upstream? ────────────
if [ "$SKIP_NET" != 1 ]; then
  if [ -z "$REPO" ]; then
    warn "config-staleness UNKNOWN — no checkout resolved; deployed canon and gate rules are unchecked for staleness"
  elif [ "$(git -C "$REPO" symbolic-ref --quiet --short HEAD 2>/dev/null)" = main ]; then
    # Compare against the remote main ACTUALLY TRACKS, never a hardcoded origin:
    # this repo's remote is named per-machine, and where no origin exists the old
    # spelling compared against nothing and reported stale-by-zero forever.
    # No upstream is UNKNOWN, never a silent pass — a skipped staleness check
    # reads exactly like a fresh checkout.
    up=$(git -C "$REPO" rev-parse --abbrev-ref --symbolic-full-name '@{upstream}' 2>/dev/null)
    case "$up" in
      */*)
        $_to git -C "$REPO" -c http.lowSpeedLimit=1 -c http.lowSpeedTime=10 fetch --quiet "${up%%/*}" >/dev/null 2>&1
        behind=$(git -C "$REPO" rev-list --count "HEAD..$up" 2>/dev/null)
        case "$behind" in ''|*[!0-9]*) behind=0 ;; esac
        [ "$behind" -gt 0 ] && warn "the live config checkout is $behind commit(s) behind $up — CLAUDE.md and gate rules are stale; before gate-relevant work and never mid-session, run 'git -C $REPO pull --ff-only'" ;;
      *)
        warn "config-staleness UNKNOWN — main tracks no remote in $REPO; deployed canon and gate rules are unchecked for staleness" ;;
    esac
  fi
fi

exit 0
