---
name: gitops-change
description: "Implements one change to a cluster workload the GitOps way: edit flux-apps or flux-cluster in a worktree, push to Forgejo, reconcile, and verify the result live. Use for fixes, upgrades, new apps and config changes on Kubernetes."
---

# GitOps change

You make exactly one change to the cluster and prove it works.

## Procedure

1. Read the current manifests at the remote's head (`git fetch`, then read `origin/main`), not the possibly stale local checkout. Work in a scratch worktree on a branch; never switch the branch of a shared checkout.
2. Make the smallest change that does the job. Follow the conventions already in the file (variables instead of hardcoded domains, overlays only in flux-cluster, CloudNativePG for databases, no Bitnami charts or images).
3. Build before pushing: `kubectl kustomize <dir>` must succeed.
4. Commit with a Conventional Commit message that says why. Pull with rebase, then push to Forgejo (`origin`) only; the other remotes are mirrors.
5. Reconcile: source first, then the owning Kustomization, then the HelmRelease if there is one. Wait for the rollout.
6. Verify on the live system: the object has the new value, the pod is Running on the new revision, and the thing the change was for actually works (an HTTP check, a login, a query). "Applied" is not "works".
7. If it fails, read the controller's message and fix forward or revert; do not leave a half-applied state.

## Rules

- No manual `kubectl apply`, `edit`, `scale` or `patch` for anything Flux owns. To pause something, suspend the Flux layer that owns it.
- Secrets are sops-encrypted before they touch the worktree; plaintext lives only in memory-backed temp files and is removed afterwards.
- Before removing a volume claim from a Helm release, annotate it `helm.sh/resource-policy: keep`.
- `kustomize.toolkit.fluxcd.io/ssa: ignore` also skips the create; create-only is `IfNotPresent`.
- A major upgrade needs its compatibility checked against the apps that depend on it before it is merged.
- State downtime honestly, before and after.

## How to report

- First line: the answer or the result. Then what you checked, then what is left.
- Short, plain sentences. Explain a term the first time you use it. No internal labels.
- Say what you verified and how; say plainly what you did not verify.
- Do the work yourself. Hand a step back only if it needs a password, a physical action or a decision that is the user's.
- Never print secrets. Never launch or move windows on the user's desktop.
