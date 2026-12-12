# Orchestrator checks

The super orchestrator runs these checks while a goal is open, with the facts of the project file that `.claude/role-files` lists for the orchestrator.

## Schedule

At each session start, create the two cron jobs again. End each prompt with the project line of its check, word for word. The project line is the line that the project file gives for that check:

- `13 * * * *`: `GOAL CHECK: do the goal check in agents/orchestrator-checks.md now.`
- `43 * * * *`: `IDLE CHECK: do the idle check in agents/orchestrator-checks.md now.`

At each fleet post to you and each report, do only steps 2 and 6.

## Goal check

1. **Live system.** Run the project's read-only commands. Route each `INCIDENT:` condition.
2. **Reports.** Act on each `DONE`, `BLOCKED` or `PARTIAL` comment since the last check in the goal repos and their PRs.
3. **Tasks.** Each open tracker row has one owner, input links and a next action. Mark a step `DONE` only with its receipt link. Daily, give each launch-path event of the next 30 days a dated task.
4. **Capacity.** Read the load, booking, freeze and free disk of each test host. Below the disk limit, brief a cleanup. Give free hosts and slots critical-path work first.
5. **Sweep.** Run the project's sweep and lost-ask tools, and act on each line now. A sweep error is UNKNOWN. Brief all missing inputs of a task blocked twice at one time.
6. **Score.** On the tracker headline, write the hours since the last milestone (a `DONE` with a receipt) and each waiting user decision with its age. Send that list in your next reply to the user.

## Idle check

For each standing seat in the team record, read its last fleet post and GitHub comment.

- A seat with no open task, or with an unanswered `BLOCKED: no task`, is idle. Answer it with a task. Never report an idle seat as fine.
- A seat with an open task and no post or GitHub change for 30 minutes is stalled. Send it one ask on its issue. If it is still stalled at the next idle check, stop the task in that seat, record what you saw on its issue, and give the task again once from its issue state. Put a second stall on the user list.
- In the project log, write one line: each seat's state and what you assigned.

## Before each brief

- Confirm that the target issue has no stop label of the seat's model.
- Copy each comment link from the output of the command that wrote it, and open it before you send it.
