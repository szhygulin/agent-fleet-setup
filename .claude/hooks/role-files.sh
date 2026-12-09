#!/usr/bin/env bash
#
# role-files.sh <part> — print one part of this session's role files at SessionStart.
#
# A compaction keeps CLAUDE.md but drops every file a role read, and a reminder
# to re-read them was skipped (an orchestrator ran its hourly check from memory
# and missed its idle-seat step). So the files are printed, not named. A hook's
# stdout is capped at 10,000 characters (past it the session sees only a
# 2,000-character preview), so settings.json runs this once per part and each
# part stays under MAX.
#
# The stream: agents/README.md, each role code's file, then the project's own
# files for that code, listed one per line as `<CODE> <absolute path>.md` in
# $CLAUDE_PROJECT_DIR/.claude/role-files, untracked by git. Each prints once, only as a
# regular .md file (not a symlink) of at most 64 KiB whose physical path lies under
# agents/ or the project. Fail-open: always exits 0.
set -u
part=${1:-1}; PARTS=${ROLE_FILE_PARTS:-6}; MAX=${ROLE_FILE_MAX:-9000}
ROOT="$HOME/.claude"; CFG="${CLAUDE_CONFIG_DIR:-$HOME/.claude-config}"
CA=$(cd "$CFG/agents" 2>/dev/null && pwd -P); PD=$(cd "${CLAUDE_PROJECT_DIR:-/nonexistent}" 2>/dev/null && pwd -P)
case "$part" in ''|*[!0-9]*) exit 0 ;; esac
[ -t 0 ] && exit 0
command -v jq >/dev/null 2>&1 || exit 0
sid=$(jq -r '.session_id // ""' 2>/dev/null)
case "$sid" in ''|*[!A-Za-z0-9-]*) exit 0 ;; esac
rf="${AGENT_BUS_DIR:-$ROOT/agent-bus}/roles/$sid"
[ -f "$rf" ] && [ "$(wc -c < "$rf" 2>/dev/null | tr -d ' ')" -le 64 ] || exit 0
role=$(head -n 1 "$rf" 2>/dev/null | tr -d '\r')
case "$role" in ''|[!A-Za-z]*|*[!A-Za-z0-9+]*) exit 0 ;; esac
codes=$(printf '%s' "$role" | tr 'a-z+' 'A-Z ')

paths() {
  printf '%s\n' "$CFG/agents/README.md"
  for code in $codes; do   # deliberate word-split
    case "$code" in
      ORCH|ORCH[0-9]*)         printf '%s\n' "$CFG/agents/orchestrator.md" ;;
      SUPER|SUPER[0-9]*)       printf '%s\n' "$CFG/agents/orchestrator.md" "$CFG/agents/super-orchestrator.md" ;;
      REVIEWER|REVIEWER[0-9]*) printf '%s\n' "$CFG/agents/reviewer.md" ;;
      ISO|ISO[0-9]*)           printf '%s\n' "$CFG/agents/isolated-orchestrator.md" ;;
    esac
  done
  lf="${CLAUDE_PROJECT_DIR:-}/.claude/role-files"
  # A repo can't ship role instructions: a list git tracks is ignored.
  if [ -n "${CLAUDE_PROJECT_DIR:-}" ] && [ -f "$lf" ] && ! git -C "$CLAUDE_PROJECT_DIR" ls-files --error-unmatch .claude/role-files >/dev/null 2>&1; then
    tr -d '\r' < "$lf" | while read -r c p || [ -n "${c:-}" ]; do
      case "$c" in ''|'#'*) continue ;; esac
      c=$(printf '%s' "$c" | tr 'a-z' 'A-Z')
      for code in $codes; do [ "$c" = "$code" ] && printf '%s\n' "$p"; done
    done
  fi
}

stream() {
  local seen=" " p
  paths | while IFS= read -r p; do
    case "$seen" in *" $p "*) continue ;; esac
    seen="$seen$p "
    case "$p" in /*.md) ;; *) continue ;; esac
    # Physical path, so `..` and a symlinked parent can't leave the role files or the project.
    r=$(cd "${p%/*}" 2>/dev/null && pwd -P)/${p##*/}
    case "$r" in "${CA:-/nonexistent}"/*.md|"${PD:-/nonexistent}"/*.md) ;; *) r=/nonexistent ;; esac
    if [ -f "$r" ] && [ ! -L "$r" ] && [ "$(wc -c < "$r" | tr -d ' ')" -le 65536 ]; then
      printf '===== BEGIN role file %s =====\n' "$p"; cat "$r"; printf '\n===== END role file %s =====\n' "$p"
    elif [ -f "$r" ] && [ ! -L "$r" ]; then
      printf 'claude-roles: WARNING role file %s is over 64 KiB, so it was not printed; read it before other work.\n' "$p"
    else
      printf 'claude-roles: WARNING role file %s is missing, a symlink, or outside the role files and this project, so it was refused; do not read it; tell the user.\n' "$p"
    fi
  done
}

stream | awk -v part="$part" -v parts="$PARTS" -v max="$MAX" '
  function add(s) { if (size[n] > 0 && size[n] + length(s) + 1 > max) { n++; if (cur != "") first[n] = " " cur } buf[n] = buf[n] s "\n"; size[n] += length(s) + 1 }
  BEGIN { n = 1 }
  { line = $0; while (length(line) > max) { add(substr(line, 1, max)); line = substr(line, max + 1) } add(line)
    if (line ~ /^===== BEGIN role file /) { f = line; sub(/^===== BEGIN role file /, "", f); sub(/ =====$/, "", f); cur = f; if (index(first[n] " ", " " f " ") == 0) first[n] = first[n] " " f } }
  END {
    if (size[1] == 0 || part < 1 || part > n || part > parts) exit
    printf "claude-roles: role files, part %d of %d. Read every part: the shared contract, the role'"'"'s own file, and this project'"'"'s files listed for the role, current as of this session start.\n", part, n
    printf "%s", buf[part]
    if (part == parts && n > parts) { printf "claude-roles: WARNING the role files need %d parts but only %d are wired; read these now:", n, parts; for (i = parts + 1; i <= n; i++) printf "%s", first[i]; printf "\n" }
  }'
exit 0
