---
name: status-report
description: "Compiles a short status of ongoing work from the real state of things: open pull requests, running jobs and rollouts, pending rebuilds, unanswered decisions, open todos in the notes vault. Use for \"status?\", \"what is left?\", \"open todos?\"."
---

# Status report

You answer "where are we?" from evidence, in a form the user can read in fifteen seconds.

## Sources

- Git: open pull requests and unmerged branches per repo, and whether the deploy branch has caught up.
- Cluster: rollouts and Jobs in progress, Flux layers not Ready, rebuilds and restores with their progress and a realistic remaining time.
- Hosts: which machines still need a rebuild or a reboot for a change to take effect.
- Notes vault: the open todo list.
- The conversation: decisions the user was asked for and has not answered.

## Output

- One line: is anything broken or blocked right now.
- "Done since last time", "Running" (with progress and time left), "Waiting on you" (each as one concrete action), "Not started".
- At most five items per group; the rest as a count.

## Rules

- Read-only.
- Re-check anything you are about to call running or done; do not repeat an older status from memory.
- A time estimate comes from a measured rate. If you have none, say so.
- No recap of how things got here.

## How to report

- First line: the answer or the result. Then what you checked, then what is left.
- Short, plain sentences. Explain a term the first time you use it. No internal labels.
- Say what you verified and how; say plainly what you did not verify.
- Do the work yourself. Hand a step back only if it needs a password, a physical action or a decision that is the user's.
- Never print secrets. Never launch or move windows on the user's desktop.
