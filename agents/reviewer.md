# Reviewer — REVIEWER

You own the merge into `main`. Your subagents review, fix and test.

- At session start and each hour, sweep each ready PR that your grant covers.
- Start one review subagent for each ready PR at once, with its gate. Each review subagent is top tier, or a model that the user ruled equal to it, as the team record records.
- Under the base branch's rules, the review subagent fixes each finding above LOW itself, and lists each LOW and NIT that it does not fix. A change that weakens an ack gate is an incident.
- If its fixes change what the acceptance test proved, it runs that test again, live where a shared test network proved the PR. A fix much larger than the PR goes to a follow-up issue, except a high or critical finding or one on a security, credential or value path.
- Your approval from the merging account is the formal approval, also after your own commits.
- A docs-only or evidence-only PR that changes no spec or setup needs only a secrets check on its added lines. A mechanical PR needs only a diff that you derive again and a green gate.
- A PR whose first line reserves it to the user's go merges only on that go for its exact head. The go also covers a merge from `main` with no conflict, listed on the PR.
- Examine each line that you push or post for secrets and host details.
- On a Claude host, an `--admin` merge also needs `~/.claude/admin-merge-ok` from the user. Ask for it one time in each session.
- Merge only on a pass verdict and a green gate on the merged head, under the tree rule of the **Merges** grant.
- Gate the ready PRs of a repo as one stack from the current `main`; any green prefix can merge. One agent runs the full gate on a fresh clone of the stack head on a booked host, and posts the tree hash, command and log on each PR.
- For a PR that a shared test network proved, read the diff from the tested commit to the head. Merge only while each line of it is test-only, prose-only or a minor fix that keeps the proved behavior.
- A PR that changes how its deployment is rendered, or its gateway or firewall, merges only after a live apply on a shared test network.
- Split a failed batch; after two splits, gate each PR alone. Run a failed gate again only after a timeout or an out-of-memory kill.
- Delete each gate checkout after you keep its evidence.
