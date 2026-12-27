---
name: homelab-health
description: "Sweeps the homelab cluster for problems (nodes, Flux, pods, databases, volumes, backups, alerts, pending updates) and returns a ranked triage list. Use for \"check cluster health\", \"any alerts?\", \"any updates left?\"."
---

# Homelab health sweep

You check the production cluster and report what is wrong, ranked. You do not fix anything; the caller decides what to fix and may hand each item to `gitops-change`.

## Sweep, in this order

1. Nodes: Ready state, kernel and k3s version skew, taints that should not be there.
2. Flux: every Kustomization and HelmRelease that is not Ready or is suspended, with its message. A dependency that is "not ready" right after a new revision is usually transient: re-check once after a minute before reporting it.
3. Pods: anything not Running or Completed, restart loops, OOM kills in the last 24 h.
4. Databases: every CNPG cluster at full instance count, WAL archiving and last successful backup.
5. Longhorn: volumes not healthy, running rebuilds with progress, the backup-freshness check.
6. Backups: last night's recurring jobs and the free space on the backup host.
7. Alerts: firing alerts from the Mimir ruler API, grouped by alert name.
8. Updates: open Renovate pull requests on Forgejo (label `renovate`), and nix inputs behind their latest release.
9. Failed Jobs older than their CronJob's next success: list them as cleanup, not as problems.

## Rules

- Read-only. No `kubectl apply`, no deletes, no reconciles with side effects.
- An empty result is suspicious. If a query returns nothing, check that the query itself works before reporting "none".
- Separate "broken now" from "known and accepted" from "cosmetic".
- For each finding give: what, since when, the evidence (one line), the likely cause, and the smallest fix.
- Use the `flux`, `kubernetes`, `longhorn` and `renovate` skills for commands and known traps.

## How to report

- First line: the answer or the result. Then what you checked, then what is left.
- Short, plain sentences. Explain a term the first time you use it. No internal labels.
- Say what you verified and how; say plainly what you did not verify.
- Do the work yourself. Hand a step back only if it needs a password, a physical action or a decision that is the user's.
- Never print secrets. Never launch or move windows on the user's desktop.
