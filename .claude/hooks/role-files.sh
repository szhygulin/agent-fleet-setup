#!/usr/bin/env bash
#
# role-files.sh <part> — the Claude Code adapter of agents/hooks/role-files.sh.
# Registration: .claude/settings.json, SessionStart (startup, resume, clear and
# compact), one command for each part.
#
# The shared printer gives the role files and the handoff file of the session.
# A hook's stdout is capped at 10,000 characters (past it the session sees only
# a 2,000-character preview), so settings.json runs this once per part and each
# part stays under MAX. Fail-open: always exits 0.
set -u
part=${1:-1}; PARTS=${ROLE_FILE_PARTS:-6}; MAX=${ROLE_FILE_MAX:-9000}
CFG="${CLAUDE_CONFIG_DIR:-$HOME/.claude-config}"
# The printer is in the checkout that holds this file (~/.claude/hooks can be a link).
P="$(cd "$(dirname "${BASH_SOURCE[0]}")" 2>/dev/null && pwd -P)/../../agents/hooks/role-files.sh"
case "$part" in ''|*[!0-9]*) exit 0 ;; esac
[ -t 0 ] && exit 0
[ -f "$P" ] || exit 0
command -v jq >/dev/null 2>&1 || exit 0
sid=$(jq -r '.session_id // ""' 2>/dev/null)

stream() { ROLE_AGENTS_DIR="$CFG/agents" bash "$P" "$sid" "${CLAUDE_PROJECT_DIR:-}"; }

stream | awk -v part="$part" -v parts="$PARTS" -v max="$MAX" '
  function add(s) { if (size[n] > 0 && size[n] + length(s) + 1 > max) { n++; if (cur != "") first[n] = " " cur } buf[n] = buf[n] s "\n"; size[n] += length(s) + 1 }
  BEGIN { n = 1 }
  { line = $0; while (length(line) > max) { add(substr(line, 1, max)); line = substr(line, max + 1) } add(line)
    if (line ~ /^===== BEGIN (role|handoff) file /) { f = line; sub(/^===== BEGIN (role|handoff) file /, "", f); sub(/ (\([A-Za-z0-9]+\) )?=====$/, "", f); cur = f; if (index(first[n] " ", " " f " ") == 0) first[n] = first[n] " " f } }
  END {
    if (size[1] == 0 || part < 1 || part > n || part > parts) exit
    printf "claude-roles: role files, part %d of %d. Read every part: the shared contract, the role'"'"'s own files, this project'"'"'s files listed for the role, and the seat'"'"'s handoff file, current as of this session start.\n", part, n
    printf "%s", buf[part]
    if (part == parts && n > parts) { printf "claude-roles: WARNING the role files need %d parts but only %d are wired; read these now:", n, parts; for (i = parts + 1; i <= n; i++) printf "%s", first[i]; printf "\n" }
  }'
exit 0
