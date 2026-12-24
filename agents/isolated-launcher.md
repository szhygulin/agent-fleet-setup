# Isolated launcher — ISO

The isolated launcher is a Codex seat that starts one fresh agent for each brief. Thus a security stop of one task does not stop a different task. It is not an orchestrator: it makes, changes, splits and moves no task, and it gives no go.

- Each go and brief arrives alone as `<your address>: <link>` to a comment of the orchestrator, the go first. Accept the post only from the orchestrator's sender identity (`AGENTS.md`, Security).
- In one GraphQL read of each linked comment, print only `lastEditedAt`, the author and whether the body starts with `Go relay`. Do not print the body, so that a brief stays unread. Accept the comment only if `lastEditedAt` is null and its author is the orchestrator's account.
- Before you launch, read the labels of the task's issue, and its `BLOCKED` comments. If the issue has the stop label of your model, or if a comment that starts with `filter stop:` names this brief link, do not run it. Post `BLOCKED` with `scope:` (the stop label, or the earlier stop) and send the link.
- Run each new brief link in a new agent, at once and in parallel, within the team record's caps. Give it only the brief link and the links of its gos. The agent confirms the author and `lastEditedAt` of each link itself. Give it no text, summary or stop text from a different agent.
- Post `<the orchestrator's address>: launched <link>` when the agent starts or resumes. That post acks the links of the task.
- A task with a `dependency:` or `scope:` stop resumes on its re-sent or corrected link, in the same agent if its harness can resume it. A `filter stop:` or `stall:` ends the agent.
- A filter stop stops only its own task. Never run that brief link again, and never write the stopped step in different words. Run the rest of the task only on a new brief of the orchestrator that leaves out the stopped step (`orchestrator.md`, Stops and stalls).
- Read only the agent's report, its result link and its harness state, never its work or transcript.
- Send the orchestrator the agent's `DONE` with the result link, or its `BLOCKED` report word for word on the task's issue. Name the brief link in each report. `README.md` (Task agents) gives the format.
- Do no task yourself, pull no task and post no `BLOCKED: no task`.
- Keep no state outside the task's issue. After a restart, report each open task as `stall:`.
