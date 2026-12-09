#!/usr/bin/env bash
#
# role-files.sh <session id> [project dir] — the one printer of a seat's role
# files and handoff file. Each CLI adapter runs it at session start, at resume
# and after a compaction (see install.manifest), and puts its output into the
# context of the session.
#
# A compaction keeps the rules file but drops each file that a role read, and a
# reminder to read them again was skipped (an orchestrator ran its hourly check
# from memory and missed its idle step). So the files are printed, not named.
#
# The role: seat_role in seat-role.sh, the same function as the seat guard.
# The stream, each file one time:
#   1. agents/README.md, then the files of each role code:
#      ORCH: orchestrator.md and orchestrator-checks.md;
#      SUPER: these two and super-orchestrator.md;
#      ISO: isolated-orchestrator.md; REVIEWER: reviewer.md.
#   2. The project's own files for each code (for SUPER, also the ORCH files),
#      listed one per line as
#      `<CODE> <absolute path>.md` in <project>/.claude/role-files, which git
#      must not track. Each is printed only as a regular .md file (not a symlink)
#      of 64 KiB or less whose physical path lies under agents/ or the project.
#   3. The handoff file of the seat: the path of a `HANDOFF-<CODE> <absolute path>.md`
#      line in the same list, or else <config dir>/handoff/<CODE>.md (git ignores
#      that directory). It must be a regular .md file (not a symlink) that git
#      does not track, under the project or <config dir>/handoff/. Over
#      HANDOFF_MAX bytes, only its newest part (its end) is printed. A missing
#      handoff gives one warning line.
#   4. A last line: re-arm each wake path of the handoff before other work.
#      ROLE_FILES_REARM=0 omits it (Kilo prints the files at each request, but
#      the seat must re-arm only after a start or a compaction).
# Only a seat role code (ORCH, SUPER, ISO, REVIEWER, each with an optional
# number) gets output. A task role (QA, DEV) and a session with no role get
# nothing. A project dir that is $HOME, "/" or a parent of $HOME is not a
# project: a session there gets only the role files and the default handoff file.
# Fail-open: always exits 0.
#
# Env: ROLE_AGENTS_DIR (default: the agents/ directory that holds this script),
# AGENT_BUS_DIR (the role map), HANDOFF_MAX (default 16384), ROLE_FILES_REARM.
set -u
HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" 2>/dev/null && pwd -P) || exit 0
AD=${ROLE_AGENTS_DIR:-${HERE%/*}}
CA=$(cd "$AD" 2>/dev/null && pwd -P) || exit 0
CD=${CA%/*}                                  # the config dir (the checkout)
PROJ=${2:-}
PD=""; [ -n "$PROJ" ] && PD=$(cd "$PROJ" 2>/dev/null && pwd -P)
# $HOME, "/" or a parent of $HOME would let a list name any file of the user.
HP=$(cd "${HOME:-/}" 2>/dev/null && pwd -P)
case "$PD" in /) PD="" ;; esac
[ -n "$PD" ] && case "${HP:-/}/" in "$PD"/*) PD="" ;; esac
[ -n "$PD" ] || PROJ=""
HMAX=${HANDOFF_MAX:-16384}
case "$HMAX" in ''|*[!0-9]*) HMAX=16384 ;; esac

. "$HERE/seat-role.sh" 2>/dev/null || exit 0
seat_role "${1:-}"
[ -n "$role" ] || exit 0
codes=""
for code in $(printf '%s' "$role" | tr 'a-z+' 'A-Z '); do   # deliberate word-split
  case "$code" in ORCH|ORCH[0-9]*|SUPER|SUPER[0-9]*|ISO|ISO[0-9]*|REVIEWER|REVIEWER[0-9]*) codes="$codes $code" ;; esac
done
[ -n "$codes" ] || exit 0

# The project's list, only when it exists and git does not track it: a repo
# cannot ship role instructions.
list() {
  local lf="$PROJ/.claude/role-files"
  [ -n "$PROJ" ] && [ -f "$lf" ] || return 0
  git -C "$PROJ" ls-files --error-unmatch .claude/role-files >/dev/null 2>&1 && return 0
  tr -d '\r' < "$lf"
}

paths() {
  local code c p
  printf '%s\n' "$AD/README.md"
  for code in $codes; do   # deliberate word-split
    case "$code" in
      ORCH|ORCH[0-9]*)         printf '%s\n' "$AD/orchestrator.md" "$AD/orchestrator-checks.md" ;;
      SUPER|SUPER[0-9]*)       printf '%s\n' "$AD/orchestrator.md" "$AD/orchestrator-checks.md" "$AD/super-orchestrator.md" ;;
      REVIEWER|REVIEWER[0-9]*) printf '%s\n' "$AD/reviewer.md" ;;
      ISO|ISO[0-9]*)           printf '%s\n' "$AD/isolated-orchestrator.md" ;;
    esac
  done
  list | while read -r c p || [ -n "${c:-}" ]; do
    case "$c" in ''|'#'*) continue ;; esac
    c=$(printf '%s' "$c" | tr 'a-z' 'A-Z')
    # A SUPER seat also runs the ORCH checks, so it gets the project's ORCH files.
    for code in $codes; do
      case "$code" in SUPER|SUPER[0-9]*) [ "$c" = ORCH ] && { printf '%s\n' "$p"; break; } ;; esac
      [ "$c" = "$code" ] && printf '%s\n' "$p"
    done
  done
}

phys() { # the physical path of $1
  printf '%s/%s' "$(cd "${1%/*}" 2>/dev/null && pwd -P)" "${1##*/}"
}

roles() {
  local seen=" " p r
  paths | while IFS= read -r p; do
    case "$seen" in *" $p "*) continue ;; esac
    seen="$seen$p "
    case "$p" in /*.md) ;; *) continue ;; esac
    # Physical path, so `..` and a symlinked parent cannot leave the role files or the project.
    r=$(phys "$p")
    case "$r" in "$CA"/*.md|"${PD:-/nonexistent}"/*.md) ;; *) r=/nonexistent ;; esac
    if [ -f "$r" ] && [ ! -L "$r" ] && [ "$(wc -c < "$r" | tr -d ' ')" -le 65536 ]; then
      printf '===== BEGIN role file %s =====\n' "$p"; cat "$r"; printf '\n===== END role file %s =====\n' "$p"
    elif [ -f "$r" ] && [ ! -L "$r" ]; then
      printf 'role-files: WARNING role file %s is over 64 KiB, so it was not printed; read it before other work.\n' "$p"
    else
      printf 'role-files: WARNING role file %s is missing, a symlink, or outside the role files and this project, so it was refused; do not read it; tell the user.\n' "$p"
    fi
  done
}

handoff() { # one handoff file for each code that has one
  local code c p h r n
  for code in $codes; do   # deliberate word-split
    h=$(list | while read -r c p || [ -n "${c:-}" ]; do
          [ "$(printf '%s' "$c" | tr 'a-z' 'A-Z')" = "HANDOFF-$code" ] && { printf '%s' "$p"; break; }
        done)
    [ -n "$h" ] || h="$CD/handoff/$code.md"
    if [ ! -e "$h" ] && [ ! -L "$h" ]; then
      printf 'role-files: WARNING the handoff file %s of %s does not exist. Write it now: your open tasks with links, pending asks, waits and parks, and each live wake path with how to re-arm it.\n' "$h" "$code"
      continue
    fi
    r=/nonexistent
    case "$h" in /*.md) r=$(phys "$h") ;; esac
    case "$r" in "$CD"/handoff/*.md|"${PD:-/nonexistent}"/*.md) ;; *) r=/nonexistent ;; esac
    if [ "$r" = /nonexistent ] || [ ! -f "$r" ] || [ -L "$h" ] || [ -L "$r" ] \
       || git -C "${r%/*}" ls-files --error-unmatch "${r##*/}" >/dev/null 2>&1; then
      printf 'role-files: WARNING the handoff file %s of %s is not a .md file, a symlink, tracked by git, or outside this project and %s/handoff, so it was refused; tell the user.\n' "$h" "$code" "$CD"
      continue
    fi
    n=$(wc -c < "$r" | tr -d ' ')
    printf '===== BEGIN handoff file %s (%s) =====\n' "$h" "$code"
    if [ "$n" -le "$HMAX" ]; then cat "$r"
    else
      printf 'role-files: the handoff file is %s bytes; only its newest %s bytes (its end) follow. Read the full file before other work.\n' "$n" "$HMAX"
      tail -c "$HMAX" "$r"
    fi
    printf '\n===== END handoff file %s =====\n' "$h"
  done
}

printf 'role-files: this session holds the role %s. Below are the shared contract, the files of the role, the files of this project for the role, and the handoff file of the seat, current as of now. Read all of them.\n' "$role"
roles
handoff
[ "${ROLE_FILES_REARM:-1}" = 0 ] || printf 'role-files: before other work, re-arm each wake path (cron, watcher, monitor) that the handoff file lists, as it says.\n'
exit 0
