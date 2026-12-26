# agent-fleet-setup

This repo holds the rules, role files, hooks and skills for a fleet of coding agents. It has one setup for Claude Code and one setup for Codex. Kimi Code and Kilo use the Codex rules file, `AGENTS.md`.

## Roles

- **Orchestrator** (code `ORCH`): there is one, on the user's host. It gets the user's goal, owns the task list, the team record and this setup, does a task itself or gives it whole to one agent, and relays each go.
- **Isolated launcher** (code `ISO`): a Codex seat that starts one fresh agent for each brief of the orchestrator, so that a security stop of one task does not stop a different task. It is not an orchestrator.
- **Reviewer** (code `REVIEWER`): it reviews each ready pull request, fixes the findings and merges the pull request.
- **Task agent**: each other agent, on each host and of each model. It does one task itself from start to end and opens one pull request. It uses no subagent, unless the task is impossible without one. The only standing exception is one review in a fresh context of a change that it wrote, before its merge.

`CLAUDE.md` and `AGENTS.md` hold the global rules. `agents/README.md` holds the rules for all roles. Each role has one file in `agents/`.

## Layout

| Path | Contents |
|---|---|
| `CLAUDE.md`, `.claude/`, `skills/` | The Claude Code side: the rules, the hooks, the settings and the skills. |
| `AGENTS.md`, `codex/config.toml` | The Codex side. Kimi Code and Kilo also read `AGENTS.md`. |
| `agents/` | The role files, the seat guard (`agents/hooks/`) and the scripts (`agents/scripts/`). |
| `install.sh` | The installer for all CLIs. `agents/hooks/install.manifest` lists each link and each hook. |

## Install

1. Install `jq`. Without it, each hook allows all calls.
2. Clone the repo:

   ```bash
   git clone https://github.com/szhygulin/agent-fleet-setup.git ~/dev/agent-fleet-setup
   cd ~/dev/agent-fleet-setup
   ```

3. Read `CLAUDE.md`, `AGENTS.md`, `.claude/settings.json` and `codex/config.toml`. Change them for your user before you install.
4. Install, then do the check:

   ```bash
   ./install.sh
   ./install.sh --check
   ```

`install.sh` finds each CLI on the machine (`claude`, `codex`, `kimi`, `kilo`). For each CLI, it links the rules, the skills and the role files into your home directory, and it registers the hooks. The role files for Codex, Kimi Code and Kilo are at `~/.agent-config/agents/`. For Codex, the installer copies `codex/config.toml` only when `~/.codex/config.toml` does not exist, never links or replaces it, and leaves `~/.codex/agents/` alone. It adds the seat guard to `~/.codex/hooks.json` and keeps your own hooks there. An install before this version moved your own `~/.codex/config.toml` and `~/.codex/agents/` to `~/.agent-setup-backup/<time>/`; copy them back from there. Before it replaces a file that is not a link, it moves the file to `~/.agent-setup-backup/<time>/`. You can run it again. It changes only the drift.

`./install.sh --check` changes nothing. On drift, it shows a `DRIFT` line for each problem and exits 1. Each Claude Code session start runs this check.

Codex runs a user hook only after you trust it. The trust key holds the absolute path of `hooks.json`, so trust the seat guard on each host: start `codex`, open `/hooks` and trust it. `./install.sh --check` shows this as `UNENFORCED codex: trust`.

To update, run `git pull --ff-only`. Then start each CLI again.

## Adapt the setup to a project

1. Make the team record: one pinned issue with the title "Agent team setup" in a repo of your company. Write in it the seats, the hosts, the models, the routing order, the reviewer seat and the orchestrator. Only the orchestrator changes it.
2. In each project, make the file `.claude/role-files`. Do not commit it, because the hook ignores a list that git tracks. Write one line for each project file that a role must read, as `<CODE> <absolute path>.md`. A `HANDOFF-<CODE> <absolute path>.md` line gives the handoff file of that seat. A project directory that is `$HOME`, `/` or a parent of `$HOME` is not a project, so the hook ignores its list:

   ```text
   ORCH /home/me/dev/project/docs/orchestrator-project.md
   REVIEWER /home/me/dev/project/docs/gate.md
   HANDOFF-ORCH /home/me/dev/project/.handoff/orch.md
   ```

3. Make the project check file, and list it for `ORCH` in `.claude/role-files`. The orchestrator runs the checks in `agents/orchestrator-checks.md` with it. Write in it the read-only commands for the live system, the `INCIDENT:` conditions, the sweep and lost-ask tools, the project log, and the project line for each check.
4. Give a role to a session. In Claude Code, run `~/.claude-config/agents/scripts/session-title.sh <CODE>`. For a different CLI, start it as `AGENT_ROLE=<CODE> AGENT_ROLE_PID=$$ exec <cli>`.
5. The orchestrator also needs a seat file that root owns. When the seat moves to a new session, revoke the old file. Only the user grants or revokes a seat file, from their own terminal:

   ```bash
   sudo ~/.claude-config/agents/scripts/orchestrator-seat.sh grant <session id> <session name>
   ```

## Role files after a compaction

At each session start, resume and compaction, `agents/hooks/role-files.sh` shows the full text of `agents/README.md`, the files of the role, the project files for the role and the handoff file of the seat. It reads the role in the same way as the seat guard (`agents/hooks/seat-role.sh`). Its last line tells the seat to re-arm each wake path of the handoff file. Only a seat role (`ORCH`, `ISO`, `REVIEWER`) gets the print. A task role and a session with no role get nothing. Each CLI has an adapter:

| CLI | Adapter | When |
|---|---|---|
| Claude Code | `.claude/hooks/role-files.sh` | SessionStart: startup, resume, clear, compact. The text comes in parts under the 10,000-character cap. |
| Codex | `agents/hooks/codex-roles.sh` | SessionStart: startup, resume, clear, compact. |
| Kimi Code | `agents/hooks/kimi-roles.sh` | SessionStart: startup, resume. After a compaction, at the next user prompt (`UNENFORCED kimi: compaction`). |
| Kilo | `agents/hooks/kilo-roles.sh` (plugin `kilo-roles-plugin.js`) | In the system prompt of each model request of a seat. The re-arm line comes only in the first request after a start or a compaction. |

The handoff file of a seat is the file of its `HANDOFF-<CODE>` line, or else `handoff/<CODE>.md` in the setup checkout (git ignores that directory). It must be a regular `.md` file (not a symlink) that git does not track, in the project or in that directory. If it is missing, the print shows one warning line. If it is larger than 16 KiB, the print shows only its end, so write the newest state at the end.

## The seat guard

The seat guard keeps the main loop of a session responsive. `agents/hooks/seat-guard.sh` holds the rule, and each CLI has an adapter in `agents/hooks/`. In each session, with a role or not, the guard stops a foreground shell command with a timeout over 30 s, or with no timeout. Where the CLI lets a hook change the timeout (Kimi, Kilo), the guard sets it to 30 s. In a standing seat (`ORCH`, `ISO`, `REVIEWER`), the guard also:

- stops a subagent launch that does not run in the background;
- stops a wait for an agent that is longer than 30 s.

A subagent is free. Kimi identifies it by its `agent_id`. The guard gets the role from the role map that `session-title.sh` writes, or from `AGENT_ROLE` when `AGENT_ROLE_PID` is the CLI that runs the hook. A task CLI that a seat starts from its shell is not a seat. If a CLI cannot do a part of the rule, `./install.sh --check` shows `UNENFORCED <cli>: <reason>`.
The guard does not limit the commands of a subagent, but in Kimi the hook cannot tell a subagent from its seat. The guard gets the role from the role map that `session-title.sh` writes, or from `AGENT_ROLE` when `AGENT_ROLE_PID` is the CLI that runs the hook. A task CLI that a seat starts from its shell is not a seat. If a CLI cannot do a part of the rule, `./install.sh --check` shows `UNENFORCED <cli>: <reason>`.

## Other hooks

- `.claude/hooks/gate.sh` stops actions that you cannot undo: a force push, an on-chain broadcast, a privileged repo setting, a visibility change, and a session that gives itself the `ORCH` role, or the old `SUPER` role, with no seat file. A broadcast needs `~/.claude/onchain-broadcast-ok`. Only the user makes this file. It is valid for 24 hours.
- `.claude/hooks/session-start.sh` restores the session's roles, stops orphan processes and shows deploy drift. It also runs `git fetch` in the checkout. **It deletes old session data:** each `~/.claude/projects/<dir>` that is 7 days old or older and whose recorded working directory no longer exists, with its `session-env` and `file-history` entries. Remove that block from the script if you want to keep those transcripts.

## Local files

- `~/.claude/CLAUDE.local.md`: facts about one machine. `CLAUDE.md` imports it. It is never committed.
- `~/.codex/private/test-servers.md`: the names of your test hosts, for Codex. It is never committed.

## Telegram watcher

Each standing seat, and each agent with an address in the team record, keeps one watcher on the fleet channel. The same command works in Claude Code, Codex, Kimi Code and Kilo:

```bash
python3 -I agents/scripts/tg_watch.py --env <env file> --seat "<seat name>" [--orchestrator --owner <user's account id>] <chat id>:<last read id>
```

It needs the Python packages `telethon` and `python-dotenv`. The env file holds `TELEGRAM_SESSION_STRING`, `TELEGRAM_API_ID` and `TELEGRAM_API_HASH`. Use the Python that has the packages.

The command starts one **listener** for the seat, if none runs. The listener stays up through messages, quiet times and faults, and writes each message to a file. The command itself is the **waiter**: it prints the messages since the last wake when one of them is addressed to the seat. `>>` marks the addressed messages.

| CLI | How to run it | What wakes the session |
|---|---|---|
| Claude Code, Kimi Code, Kilo | As a background task. Run it again after each wake. | The end of the task |
| Codex | As a usual command. It exits at once. | `codex queue`: the listener puts a prompt in the thread. The prompt gives the command that prints the messages. |

At the end of a turn, `agents/hooks/watch-guard.sh` tells a session whose waiter ended to run the same command again. In Codex, trust the new hook once with `/hooks`. In Kilo, the text comes in the next model request.

- **Exit codes:** 0 new messages, 2 the listener does not work (the reason is shown), 3 no message for 23 hours, 4 a newer waiter of the seat took over. After 4, do not run it again.
- **A CLI that runs its shell in a sandbox without network** cannot start the listener. Start it outside the CLI, for example in a systemd user unit: the same command with `--follow`.
- **A state file outside `~/.cache/tg_watch`** works, but the hook does not see it.
- **After an update of this repo,** run the command with `--stop` and then run it again. A seat that stands down uses `--stop` too.
- **One Telegram account for each seat:** the watcher does not show the posts of its own account.

## Test

These commands change nothing in your home directory:

```bash
bash .claude/hooks/test.sh && bash .claude/hooks/test.sh --selftest
bash agents/hooks/test.sh && bash agents/hooks/test.sh --selftest
python3 -I agents/scripts/tg_watch_test.py && python3 -I agents/scripts/tg_watch_test.py --selftest
python3 -I agents/scripts/rule-parity.py --selftest && python3 -I agents/scripts/rule-parity.py
```

Each `--selftest` makes sure that its suite can fail. `rule-parity.py` makes sure that the **Standing grants** section is the same in `CLAUDE.md` and `AGENTS.md`. If you keep a ledger of your user's rules at `agents/rules-ledger.tsv`, it also finds each ledger phrase in its file.

## Contribute

Send each change as a pull request to `main`. The owner in `.github/CODEOWNERS` approves each pull request from an outside contributor before it merges. Run the tests before you send it. Write the rules and the documents in ASD-STE100.

## License

MIT. See `LICENSE`.
