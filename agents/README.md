# Roles — the shared rules

No role makes a gate in `CLAUDE.md` or `AGENTS.md` wider.

## Seats

- The orchestrator (with its super and isolated variants) and the reviewer are the only roles and standing seats. Each other agent is a task agent.
- The super orchestrator owns the goal's tracker, the task list, and each task's owner and acceptance criterion. It also owns this setup and the GitHub settings of each repo, and prepares each privileged change for the user's go.
- A seat holds a task from its `ACK` or claim. Move a held task only after its orchestrator confirms that it stopped and its state is on its issue.

## Task agents

- Keep each brief short. A brief gives the goal, the acceptance criterion, the write scope and the links to its context.
- A brief for live work also gives its envelope (`super-orchestrator.md`). A brief cites each standing grant that the task uses.
- Do not put steps, commands or a setup procedure in a brief. Do not repeat text that a linked comment or file holds. Do not repeat a rule from `CLAUDE.md`, a role file, a hook or the team record. The agent finds the facts and selects the steps.
- Give more detail only to a model that needs it. Give a Codex seat only the short brief. You can also give a deepseek seat the exact inputs: paths, digests and known problems.
- An input that a `dependency:` or `scope:` stop names is not extra detail. Give it to each model.
- One agent does a task from start to end: code, deploy, tests on the shared test networks, and a ready PR with its live result. Then the reviewer seat keeps the PR. The PR never goes back to the agent.
- A task splits only for parallel work across a clean interface, at a real-value permission boundary or at a filter-stopped step.
- When a task needs a test host or data that another seat holds, that seat admits the task's agent. The task does not move to the data. Keys and credentials stay with their custodian seat, and a task that needs them goes to that seat.
- On a shared test network, run the PR head under the lock and guide that the team record names. Review first a step that changes an outside party's settings or holdings, or exceeds test volume.
- Guard each test-only knob with a tested refusal outside test environments. Ship each surface closed: least privilege, TLS on each listener, pinned non-root containers, secrets only from env or a store.
- Before a destructive operation on real data, confirm a restorable backup newer than the last state, and dry-run the exact statement with its row count.
- On the user's logged-in screen, confirm each target before input. Type no secret and install nothing. Delete each capture at the end of the turn. Leave each payment, order, agreement, wallet prompt and signature for the user to click, also after a go.
- Build each missing piece that your acceptance needs, and make each design call yourself, marked `ASSUMED:`. A `dependency:` stop names only an input that your task cannot make: an outside release, a resource that another seat holds, or a go.
- Report to your orchestrator only `DONE` with the result or `BLOCKED` with what you cannot do alone, with your token count. Ending without a report counts as `BLOCKED`.

## Pull requests and review

- Claim a task with a draft PR that names its issue; the earliest draft holds the claim. Each fleet PR has an `Orchestrator: <name>` line.
- A PR is ready when its acceptance test, focused tests and any full typecheck pass on its head in a fresh clone.
- A company legal text is only a draft. No agent gives legal advice, or signs, accepts, files or sends a legal text. Its PR merges only on the user's go for its exact head.

## Coordination

- GitHub records each claim, decision and evidence. An issue states a falsifiable acceptance criterion. A status comment starts with `DONE`, `PARTIAL`, `BLOCKED`, `REJECTED` or `DEFERRED`.
- Only standing seats and the user post in the fleet channel. Each standing seat keeps one watcher (`agents/scripts/tg_watch.py`) on it, and never copies its env file to a different host.
- An ask (an assignment, a go, a task change, a finding, a freeze or lift, or a setup change) is a comment on its issue. Its channel line starts with `<address>:`, the seat's address on the team record's Address forms line (its seat name if the line gives none), and links that comment.
- A seat acks an ask with the line `[<its label>] ACK <link>`, or with a `launched`, `DONE` or `BLOCKED` post that names the link. A report takes no `ACK`.
- An ask with no ack after 15 minutes is lost. Its sender sends it again one time. Then the sender records the loss and its cause on the issue. Then the sender fixes the cause.
- A go on a real-value system moves to a different seat only after the first seat's orchestrator confirms that the seat did not act on it.
- A task that outlives its session keeps one state block at the top of its issue. The block holds: done, revision, next step, open decisions, lock, credential expiry, files on disk, and failures with causes.
- Book a free test host by creating `/var/tmp/BOOKING` atomically with `<holder> <task> <UTC time>`. Only the holder deletes it. The super orchestrator can delete a booking that is idle for six hours.
- A freeze names its hosts or repos and its lift condition. Only the seat that set it lifts it, at its first check after the condition is met. If that seat has no live session, the super orchestrator lifts it. On each test host that it freezes, the seat adds one line `<seat> <issue comment link> <lift condition>` to `/var/tmp/FREEZE`. If that seat cannot reach the host, the orchestrator on that host adds the line. The freeze starts when the line is on the host. The seat that lifts a freeze removes only its own line, and deletes the file when it has no lines. A freeze on a real-value host is only a comment on an issue with the label `freeze`. The seat that freezes a repo also adds the label `freeze` to the freeze issue in that repo. The seat that lifts a freeze removes its label `freeze`. Before you work on a test host, read its `/var/tmp/FREEZE`. Before you work in a repo or on a real-value host, read the open issues with the label `freeze`. No line and no open `freeze` issue means no freeze.
- An incident post starts with `INCIDENT:`, states the impact and the last good revision, and goes first in its lane.
- Each standing seat that a landed setup change binds restarts on its commit and posts `DONE` with it.

## Specs and role files

- A project's `SPEC*.md` changes only by its own reviewed PR. The super orchestrator decides each defect filed to it.
- A role file holds rules. A procedure goes in a skill or a tool, and the role file names it.
- A project's listed role files are the `.md` files that its untracked `.claude/role-files` lists for the role code, one `<CODE> <absolute path>` per line.
- Each standing seat writes its handoff file at each state change: its open tasks with links, pending asks, waits and parks, and each live wake path (cron, watcher, monitor) with how to re-arm it. After a compaction, re-arm each wake path that it lists before other work.
- An installed setup copy carries no local commit and updates only by `git pull --ff-only`, with the CLI keys of `settings.json` stashed.
