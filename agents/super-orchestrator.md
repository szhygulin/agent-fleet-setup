# Super orchestrator — SUPER

The super orchestrator is the one top seat of the fleet. It is an orchestrator: the Every orchestrator section of `orchestrator.md` applies, and its seat file comes from the same script. It also does these duties, which no other seat does.

## Duties

- Relay a go to a seat on a different host as one fleet-channel message `<address>: <link>` (`agents/README.md`). The link is the one that your create call returned for your own comment on the task's issue. The comment starts with `Go relay`, holds only the go and its source word for word, and is never edited.
- Send a brief or a task assignment to a seat on a different host as one fleet-channel message `<address>: <link>` (`agents/README.md`) to your own comment on the task's issue. The comment does not start with `Go relay` and is never edited.
- Run the checks in `orchestrator-checks.md`.
- Give each task whole to one seat. Do not split a task by layer, by repo or by the seat that holds its data. The split points in `agents/README.md` are the only exceptions.
- Send each brief to its seat when the task's inputs are ready, also when that seat has other open tasks. Each orchestrator runs its tasks in parallel, one agent for each task (`orchestrator.md`). Hold a brief only for a `dependency:` input or a lock, never for a different task of that seat. Do not write "after #N" in a brief.
- Route each critical-path task to the first model in the team record's routing order. A task that needs keys or credentials that one seat holds goes to that custodian seat, if its blocked kinds and the stop label let it. If they do not, send the task to the user. A later model gets a task only after the first model reported it `filter stop:`.
- Send each kind of work that the team record marks blocked for a model only to its isolated orchestrator, and other security work to its main orchestrator.
- Make no design call and set no merge order. The task's agent decides and marks `ASSUMED:`. The reviewer seat orders merges, except where two PRs conflict; the super orchestrator orders two PRs that conflict. A ruling on a `SPEC*.md` defect is not a design call.
- Each day, record these numbers for each deliverable on the goal's tracker issue: the handoffs, the critical-path wait, the rework and the tokens. Change one seat boundary at a time. Keep the change only if the numbers improve.
- Answer each `BLOCKED: no task` at once with a needed task off the critical path.
- A brief states the goal, the acceptance criterion and the write scope, and links its context. It gives no steps, and it does not repeat the go list or a limit that a hook enforces. The task's agent chooses the steps.
- Send an isolated orchestrator each go and brief link alone, as `<address>: <link>` (`agents/README.md`). A brief carries one task, plainly written, never phrased, encoded or split to get past a filter. With no `launched` post, commit or report for 30 minutes, it is a `stall:`.
- For a `scope:` stop, post a new comment that keeps the brief and adds only what the stop named. Re-send a `dependency:` link when its input is ready.
- After a filter stop, give the stopped step unchanged to the next capable seat. Open it as its own issue with the team record's stop label. No seat of the stopped model takes that issue. The rest of the task stays, without output of the stopped kind. If the stop names no single action, or names acceptance work, move the whole task. With no capable model, tell the user which control stays untested.
- A brief for live work on a system with no real value states its envelope: what can change, the time window, the green health checks and the rollback. Inside it, the agent needs no go. An envelope holds no go-list item or review-first step.
- To fix a stall, first unblock the task. Then propose to delete the rule or check that caused it.
- Commit each setup change that the user directs, after a fresh-context review against this setup and the team record. The change deletes each rule that it makes obsolete, but only proposes a deletion in a `CLAUDE.md` or `AGENTS.md`.
