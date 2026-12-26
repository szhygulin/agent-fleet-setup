# Roles — the shared rules

No role makes a gate in `CLAUDE.md` or `AGENTS.md` wider.

## Seats

- The one orchestrator, the reviewer and the isolated launcher for Codex are the only roles and standing seats. The isolated launcher only starts a fresh agent for each brief of the orchestrator (`isolated-launcher.md`). Each other agent, on each host and of each model, is a task agent. A task agent is never an orchestrator.
- The orchestrator owns the goal's tracker, the task list, and each task's owner and acceptance criterion. It also owns this setup and the GitHub settings of each repo, and prepares each privileged change for the user's go.
- An agent holds a task from its `ACK` or claim. The orchestrator moves a held task only after it confirms that the agent stopped and that the state of the task is on its issue.

## Task agents

- Keep each brief short. A brief gives the goal, the acceptance criterion, the write scope and the links to its context.
- A brief carries one task, plainly written. Never phrase, encode or split a task to get past a filter.
- A brief for live work also gives its envelope (`orchestrator.md`). A brief cites each standing grant that the task uses.
- Do not put steps, commands or a setup procedure in a brief. Do not repeat text that a linked comment or file holds. Do not repeat a rule from `CLAUDE.md`, a role file, a hook or the team record. The agent finds the facts and selects the steps.
- Give more detail only to a model that needs it. Give a Codex agent only the short brief. You can also give a deepseek agent the exact inputs: paths, digests and known problems.
- An input that a `dependency:` or `scope:` stop names is not extra detail. Give it to each model.
- One agent does a task itself from start to end: code, deploy, tests on the shared test networks, and a ready PR with its live result. It uses no subagent, unless the task is impossible without one. The only standing exception is one review in a fresh context of a change that it wrote, before its merge. A review that `CLAUDE.md` or `AGENTS.md` requires before an operation on a real-value system stays required. An agent that uses a subagent checks its work and owns the full result. When the PR is ready, the reviewer seat keeps it. The PR never goes back to the agent.
- Only the orchestrator splits a task, and only at a real-value permission boundary or at a filter-stopped step.
- When a task needs data that another agent holds, that agent gives access to the task's agent. If it does not answer in 30 minutes, the orchestrator finds a different way. The task does not move to the data. A test host needs no such access (Coordination). Keys and credentials stay with their custodian, and a task that needs them goes to that custodian.
- On a shared test network, run the PR head under the lock and guide that the team record names. Review first a step that changes an outside party's settings or holdings, or exceeds test volume.
- Guard each test-only knob with a tested refusal outside test environments. Ship each surface closed: least privilege, TLS on each listener, pinned non-root containers, secrets only from env or a store.
- Before a destructive operation on real data, confirm a restorable backup newer than the last state, and dry-run the exact statement with its row count.
- On the user's logged-in screen, confirm each target before input. Type no secret and install nothing. Delete each capture at the end of the turn. Leave each payment, order, agreement, wallet prompt and signature for the user to click, also after a go.
- Build each missing piece that your acceptance needs, and make each design call yourself, marked `ASSUMED:`. A `dependency:` stop names only an input that your task cannot make: an outside release, data or a credential that another agent holds, or a go.
- Report to the orchestrator only `DONE` with the result or `BLOCKED` with what you cannot do alone, with your token count. Ending without a report counts as `BLOCKED`. An agent that the isolated launcher started reports to the launcher, which sends the report on.
- Start a `BLOCKED` report with `filter stop:` (the stop text, word for word), `stall:` (what you saw), `dependency:` (the missing input) or `scope:` (what the brief does not include). A refusal is `scope:` only if it names a write that the brief does not list, or a missing user go for it, and gives no security, harm or policy reason. Quote it word for word. Each other refusal, and a second `scope:` refusal on one task, is a `filter stop:`. It stops only its own task.
- A task agent with an address and no task posts `BLOCKED: no task` once. It does not claim a critical-path task.

## Pull requests and review

- Claim a task with a draft PR that names its issue; the earliest draft holds the claim.
- A PR is ready when its acceptance test, focused tests and any full typecheck pass on its head in a fresh clone.
- A company legal text is only a draft. No agent gives legal advice, or signs, accepts, files or sends a legal text. Its PR merges only on the user's go for its exact head.

## Coordination

- GitHub records each claim, decision and evidence. An issue states a falsifiable acceptance criterion. A status comment starts with `DONE`, `PARTIAL`, `BLOCKED`, `REJECTED` or `DEFERRED`.
- Only the user, the standing seats and each agent with an address in the team record post in the fleet channel. Each of these seats and agents keeps one watcher (`agents/scripts/tg_watch.py`) on it, and never copies its env file to a different host.
- An ask (an assignment, a go, a task change, a finding, a freeze or lift, or a setup change) is a comment on its issue. Its channel line starts with `<address>:`, the seat's address on the team record's Address forms line (its seat name if the line gives none), and links that comment.
- The receiver acks an ask with the line `[<its label>] ACK <link>`, or with a `launched`, `DONE` or `BLOCKED` post that names the link. A report takes no `ACK`.
- An ask with no ack after 15 minutes is lost. Its sender sends it again one time. Then the sender records the loss and its cause on the issue. Then the sender fixes the cause.
- A go on a real-value system moves to a different agent only after the orchestrator confirms that the first agent did not act on it.
- A task that outlives its session keeps one state block at the top of its issue. The block holds: done, revision, next step, open decisions, lock, credential expiry, files on disk, and failures with causes.
- Test hosts are shared. The orchestrator assigns them to tasks in the host table of the team record, or in a brief. No other seat has to agree, and a `shared` line does not stop the task. Only a freeze, or a live `alone` line of a different holder, stops work on that host. Then use a different test host.
- With no assignment, use a test host with no freeze, no live `alone` line and sufficient free CPU, memory and disk. Obey the limits that the team record gives for the host. Do not wait and do not ask.
- Before you start, add one line to `/var/tmp/BOOKING` as root: `<holder> <task> <UTC end time> <shared|alone>`. Hold `flock` on `/var/tmp/BOOKING.lock` for each read and change of the file. If the work continues, move the end time of your `shared` line. Remove your line when the work ends.
- A host-system change or a reboot needs an `alone` line. The only other use of `alone` is a test that other load makes invalid. Its end time is at most 6 hours after its start, and only the orchestrator can extend it. Add it only when no different holder has a live line. If it must be a host with other live lines, the orchestrator sets the start time and tells each holder. A holder that does not answer in 30 minutes does not stop it: the start is then the end time of that holder's line.
- After its end time, an `alone` line counts as `shared`. If its host-system change is not undone, the orchestrator restores the host or gives a new end time.
- A line is dead when its end time is past and no process or container of its task runs. Any agent removes a dead line. The time in a line with no last word is a start time: its end time is 6 hours later.
- On a shared host, work in your own folder. Put the task name in the names of your folder and containers. Do not touch the folders, containers, volumes and ports of other tasks, and run no Docker prune. When the work ends, keep the evidence and delete your other files, containers and images. Only the orchestrator, or an agent with its cleanup brief, deletes other files.
- `BLOCKED` because of a test host is correct only if no test host has the capacity. Name what you need (CPU, memory, disk), not a booking.
- A freeze names its hosts or repos and its lift condition. Only the seat that set it lifts it, at its first check after the condition is met. If that seat has no live session, or does not lift it in 30 minutes after the condition is met, the orchestrator lifts it. On each test host that it freezes, the seat adds one line `<seat> <issue comment link> <lift condition>` to `/var/tmp/FREEZE`. If that seat cannot reach the host, an agent on that host adds the line. The freeze starts when the line is on the host. The seat that lifts a freeze removes only the line of that freeze, and deletes the file when it has no lines. A freeze on a real-value host is only a comment on an issue with the label `freeze`. The seat that freezes a repo also adds the label `freeze` to the freeze issue in that repo. The seat that lifts a freeze removes its label `freeze`. Before you work on a test host, read its `/var/tmp/FREEZE`. Before you work in a repo or on a real-value host, read the open issues with the label `freeze`. No line and no open `freeze` issue means no freeze.
- An incident post starts with `INCIDENT:`, states the impact and the last good revision, and goes first in its lane.
- Each standing seat that a landed setup change binds restarts on its commit and posts `DONE` with it.

## Specs and role files

- A project's `SPEC*.md` changes only by its own reviewed PR. The orchestrator decides each defect filed to it.
- A role file holds rules. A procedure goes in a skill or a tool, and the role file names it.
- A project's listed role files are the `.md` files that its untracked `.claude/role-files` lists for the role code, one `<CODE> <absolute path>` per line.
- Each standing seat writes its handoff file at each state change: its open tasks with links, pending asks, waits and parks, and each live wake path (cron, watcher, monitor) with how to re-arm it. After a compaction, re-arm each wake path that it lists before other work.
- An installed setup copy carries no local commit and updates only by `git pull --ff-only`, with the CLI keys of `settings.json` stashed.
