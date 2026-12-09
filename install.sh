#!/usr/bin/env bash
#
# install.sh — link this checkout into each agent CLI on this machine, and
# register the hooks. One manifest drives it: agents/hooks/install.manifest.
#
#   ./install.sh           install. You can run it again; it changes only drift.
#   ./install.sh --check   change nothing. Exit 1 on drift.
#
# Before it replaces or changes a file that is not a link, it puts a copy in
# ~/.agent-setup-backup/<time>/. The check makes sure that:
#   - each link resolves into this checkout;
#   - jq is on PATH;
#   - each hook script is executable;
#   - each script path that a registration file names exists;
#   - each adapter refuses its known-bad fixture and allows its known-good one;
#   - each role-files adapter prints the role files for a seat, and nothing for
#     a session with no role.
set -u
C=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P) || exit 1
H="$C/agents/hooks"
CHECK=0; [ "${1:-}" = --check ] && CHECK=1
BK="$HOME/.agent-setup-backup/$(date +%Y%m%d-%H%M%S)"
bad=0
drift() { printf 'DRIFT %s\n' "$*"; bad=1; }
rel() { printf '~/%s' "${1#"$HOME"/}"; }

real() { # the physical path of $1, with each link followed
  local p=$1 n=0 t
  while [ -L "$p" ] && [ "$n" -lt 16 ]; do
    t=$(readlink "$p") || break
    case "$t" in /*) p=$t ;; *) p=${p%/*}/$t ;; esac
    n=$((n + 1))
  done
  if [ -d "$p" ]; then (cd "$p" && pwd -P); else printf '%s/%s' "$(cd "${p%/*}" 2>/dev/null && pwd -P)" "${p##*/}"; fi
}

backup() { # <file> <cp|mv>
  mkdir -p "$BK/$(dirname "${1#"$HOME"/}")" && "$2" "$1" "$BK/${1#"$HOME"/}" && echo "backup $(rel "$1") -> $BK"
}

link() { # <source> <target>
  [ -L "$2" ] && [ "$(real "$2")" = "$(real "$1")" ] && return
  # Never move the checkout itself (for example a clone at ~/.claude-config).
  [ "$(real "$2")" = "$C" ] && { drift "$(rel "$2") is this checkout; clone it in a different directory"; return; }
  if [ "$CHECK" = 1 ]; then drift "link $(rel "$2") does not resolve to ${1#"$C"/} in $C"; return; fi
  mkdir -p "${2%/*}" || return
  if [ -e "$2" ] && [ ! -L "$2" ]; then backup "$2" mv || { drift "cannot back up $(rel "$2")"; return; }; fi
  ln -sfn "$1" "$2" && echo "link $(rel "$2") -> $1"
}

append() { # <block> <target>: the target must hold each line of the block
  local l miss=0 mark
  while IFS= read -r l; do [ -z "$l" ] || grep -qxF -- "$l" "$2" 2>/dev/null || miss=1; done < "$1"
  [ "$miss" = 0 ] && return
  # A block that names the same adapter is an old block: never add a second one.
  mark=$(grep -m1 -oE 'agents/hooks/[A-Za-z0-9_.-]+\.sh' "$1")
  if [ "$CHECK" = 1 ] || { [ -n "$mark" ] && grep -qF -- "$mark" "$2" 2>/dev/null; }; then
    drift "$(rel "$2") does not hold the block ${1#"$C"/} (if an old block is there, edit it by hand)"; return
  fi
  mkdir -p "${2%/*}" || return
  [ -f "$2" ] && { backup "$2" cp || return; }
  cat "$1" >> "$2" && echo "append ${1#"$C"/} -> $(rel "$2")"
}

seed() { # <source> <target>: copy the source only when no target exists; never replace the user's file
  # An old install linked the target to the source, so edits went into the checkout: make it a copy.
  if [ -L "$2" ] && [ "$(real "$2")" = "$(real "$1")" ]; then
    if [ "$CHECK" = 1 ]; then drift "$(rel "$2") still links to ${1#"$C"/}; run install.sh to make it a copy"; return; fi
    rm -f "$2" && cp "$1" "$2" && echo "seed ${1#"$C"/} -> $(rel "$2") (was a link into the checkout)"; return
  fi
  [ -e "$2" ] || [ -L "$2" ] && return
  if [ "$CHECK" = 1 ]; then drift "$(rel "$2") is missing (install.sh seeds it from ${1#"$C"/})"; return; fi
  mkdir -p "${2%/*}" && cp "$1" "$2" && echo "seed ${1#"$C"/} -> $(rel "$2")"
}

unlink_old() { # <source> <target>: remove a link that an old install made from the target to the source
  [ -L "$2" ] && [ "$(real "$2")" = "$(real "$1")" ] || return
  if [ "$CHECK" = 1 ]; then drift "$(rel "$2") still links to ${1#"$C"/}; run install.sh to remove the old link"; return; fi
  rm -f "$2" && echo "unlink $(rel "$2") (an old install made it)"
}

merge() { # <hooks JSON in the checkout> <hooks JSON under HOME>: add our hook groups, keep the user's
  local have t=$2 old=0
  # An old install's link to our file is replaced. A link to the user's own file
  # (a dotfiles repo) is kept, and the merge writes into the file it names.
  if [ -L "$2" ]; then
    if [ "$(real "$2")" = "$(real "$1")" ]; then old=1; else t=$(real "$2"); fi
  fi
  have=$(jq -r --slurpfile o "$1" '([$o[0].hooks[][].hooks[].command] - [.hooks[]?[]?.hooks[]?.command]) | length' "$t" 2>/dev/null)
  [ "$have" = 0 ] && [ "$old" = 0 ] && return
  if [ "$CHECK" = 1 ]; then drift "$(rel "$2") does not register each hook of ${1#"$C"/}, or is still a link"; return; fi
  mkdir -p "${2%/*}" || return
  if [ "$old" = 1 ]; then rm -f "$2"; fi
  if [ ! -e "$t" ]; then cp "$1" "$t" && echo "merge ${1#"$C"/} -> $(rel "$2") (new file)"; return; fi
  backup "$t" cp || return
  jq --slurpfile o "$1" '(. // {}) as $u | ([$u.hooks[]?[]?.hooks[]?.command]) as $mine
    | $u + {hooks: (reduce ($o[0].hooks | to_entries[]) as $e ($u.hooks // {};
        .[$e.key] = ((.[$e.key] // []) + [$e.value[] | select(([.hooks[].command] - $mine) | length > 0)])))}' \
    "$t" > "$t.tmp.$$" && mv "$t.tmp.$$" "$t" && echo "merge ${1#"$C"/} -> $(rel "$2")" \
    || { rm -f "$t.tmp.$$"; drift "cannot merge into $(rel "$2"); is it valid JSON?"; }
}

smoke() { # <cli> <adapter as registered>: refuse the first deny fixture, allow the first allow fixture
  local v p out rc got R
  # A temporary role map names the fixture sessions ORCH.
  R=$(mktemp -d "${TMPDIR:-/tmp}/seatsmoke.XXXXXX") || return; mkdir -p "$R/roles"
  printf 'ORCH\n' > "$R/roles/smoke"; printf 'ORCH\n' > "$R/roles/ses_smoke"
  for v in deny allow; do
    p=$(grep -m1 "^$v " "$H/fixtures/$1.txt" 2>/dev/null | cut -d' ' -f2-)
    [ -n "$p" ] || { drift "hook $1: no $v line in agents/hooks/fixtures/$1.txt"; continue; }
    out=$(printf '%s' "$p" | env -u AGENT_ROLE AGENT_BUS_DIR="$R" bash "$2" 2>&1); rc=$?
    got=allow; { [ "$rc" = 2 ] || printf '%s' "$out" | grep -qE '"(deny|block)"'; } && got=deny
    [ "$got" = "$v" ] || drift "hook $1: the smoke run of $2 gave $got for the $v fixture"
  done
  rm -rf "${R:?}"
}

registered() { # <cli> <adapter> <registration file under HOME>: set REG to the registered path of the adapter
  local a="$C/$2" r="$HOME/$3" p q
  REG=""
  [ -f "$r" ] || { drift "hook $1: $(rel "$r") is missing"; return 1; }
  # A registration file in agents/hooks (a plugin) runs the adapter beside it.
  case "$(real "$r")" in "$H"/*) REG=$(dirname "$(real "$r")")/${a##*/} ;; esac
  for p in $(grep -oE '[$~/][A-Za-z0-9_./$~{}-]*\.(sh|py|js|mjs|ts)' "$r" 2>/dev/null | sort -u); do  # deliberate word-split
    q=${p/#\~\//$HOME/}; q=${q//\$\{HOME\}/$HOME}; q=${q//\$HOME/$HOME}
    [ -f "$q" ] || { drift "hook $1: $(rel "$r") names $p, which does not exist"; continue; }
    [ "$(real "$q")" = "$(real "$a")" ] && REG=$q
  done
  [ -n "$REG" ] && [ -f "$REG" ] || { drift "hook $1: $(rel "$r") does not register $2"; return 1; }
}

hook() { # <cli> <adapter> <registration file under HOME>
  [ -x "$C/$2" ] && [ -x "$H/seat-guard.sh" ] || drift "hook $1: $2 or agents/hooks/seat-guard.sh is not executable"
  registered "$@" && smoke "$1" "$REG"
}

roles() { # <cli> <adapter> <registration file under HOME>: the role files print for a seat, and not for a task session
  local R sid want out
  [ -x "$C/$2" ] && [ -x "$H/role-files.sh" ] || drift "roles $1: $2 or agents/hooks/role-files.sh is not executable"
  registered "$@" || return
  R=$(mktemp -d "${TMPDIR:-/tmp}/rolesmoke.XXXXXX") || return; mkdir -p "$R/roles"; printf 'ORCH\n' > "$R/roles/smoke"
  for sid in smoke smokenone; do
    want=1; [ "$sid" = smokenone ] && want=0
    out=$(jq -cn --arg s "$sid" '{hook_event_name: "SessionStart", source: "startup", session_id: $s, sessionID: $s, cwd: "", directory: ""}' \
          | env -u AGENT_ROLE -u CLAUDE_PROJECT_DIR AGENT_BUS_DIR="$R" bash "$REG" 2>&1)
    if [ "$want" = 1 ]; then
      printf '%s' "$out" | grep -q 'BEGIN role file' || drift "roles $1: the smoke run of $REG printed no role file for a seat"
    else
      [ -z "$out" ] || drift "roles $1: the smoke run of $REG printed text for a session with no role"
    fi
  done
  rm -rf "${R:?}"
}

run() {
  local cli kind src dst rest seen=" " skip=" " s
  [ -r "$H/install.manifest" ] || { drift "the manifest $H/install.manifest is not readable"; return; }
  while read -r cli kind src dst rest; do
    case "$cli" in ''|'#'*) continue ;; esac
    case "$seen" in *" $cli "*) ;; *)
      seen="$seen$cli "
      # The first row of a CLI names its rules file. Without it here, skip the CLI.
      command -v "$cli" >/dev/null 2>&1 && [ -e "$C/$src" ] || skip="$skip$cli " ;;
    esac
    case "$skip" in *" $cli "*) continue ;; esac
    case "$kind" in
      link)
        case "$src" in
          */\*) for s in "$C/${src%/\*}"/*; do [ -e "$s" ] && link "$s" "$HOME/${dst%/\*}/${s##*/}"; done ;;
          .) link "$C" "$HOME/$dst" ;;
          *) [ -e "$C/$src" ] && link "$C/$src" "$HOME/$dst" ;;
        esac ;;
      append) append "$C/$src" "$HOME/$dst" ;;
      seed) seed "$C/$src" "$HOME/$dst" ;;
      merge) merge "$C/$src" "$HOME/$dst" ;;
      unlink) unlink_old "$C/$src" "$HOME/$dst" ;;
      hook) [ "$CHECK" = 1 ] && hook "$cli" "$src" "$dst" ;;
      roles) [ "$CHECK" = 1 ] && roles "$cli" "$src" "$dst" ;;
      none) [ "$CHECK" = 1 ] && echo "UNENFORCED $cli: $src $dst $rest" ;;
    esac
  done < "$H/install.manifest"
}

command -v jq >/dev/null 2>&1 || drift "jq is not on PATH; each hook fails open without it"
[ "$CHECK" = 1 ] || { run; CHECK=1; }
run
[ "$bad" = 0 ] && echo "install check: OK ($C)"
exit "$bad"
