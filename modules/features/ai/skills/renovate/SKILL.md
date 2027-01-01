---
name: renovate
description: Find and review Renovate dependency PRs in the homelab GitOps repos. Use when asked to check/list/merge Renovate PRs or dependency updates.
---

# Renovate (homelab GitOps)

Renovate keeps dependency versions current in the FluxCD repos. Checking its PRs
has two traps that make it silently look like "no PRs" — read both before running.

## How it runs here
- **GitHub Actions**, not the hosted Renovate app: `flux-apps/.github/workflows/renovate.yml`,
  cron `23 5 * * *` (daily 05:23 UTC).
- **Scope** is `RENOVATE_REPOSITORIES` in that workflow: flux-apps, flux-cluster,
  flux-app-media, mautrix-images and (since 2027-01-01) nix.
- Config: `renovate.json` at the root of each repo.
- **nix** opens PRs on Mondays: `server flake inputs`, `desktop flake inputs`, `comin`
  and the CI image. `develop` is production, so read the "Before merging" note in the
  PR body. To run it on another day, dispatch the workflow with `ignore_schedule=true`.
  A new flake input must be added to one of the update commands in `nix/renovate.json`.
- `flux-apps-monitoring` is **not** a GitHub repo under that name (gh returns a 404) — local/other remote only.

## Trap 1 — `gh` is not in PATH; NEVER swallow stderr
`gh` isn't installed in the default shell. Invoke it via nixpkgs:
```sh
nix run nixpkgs#gh -- pr list --repo lukasfriedhoff/flux-apps --state open
```
And do **not** pipe tool calls through `2>/dev/null` — a `command not found` then
looks identical to "0 results" and you'll misreport "no PRs." Check stderr / exit codes.
(See the `feedback-nixpkgs-for-missing-tools` memory.)

## Trap 2 — Renovate commits as the USER, not `renovate[bot]`
It runs with a PAT (`RENOVATE_TOKEN`), so PRs are **authored by `lukasfriedhoff`**, not
`renovate[bot]`/`app/renovate`. Filtering `--author app/renovate` returns nothing.
Filter by the **`renovate` label** (applied to every Renovate PR) or the `chore(deps):` title:
```sh
nix run nixpkgs#gh -- pr list --repo lukasfriedhoff/flux-apps --label renovate --state open \
  --json number,title,createdAt --jq '.[] | "#\(.number) \(.title)"'
```

## Checking both managed repos
```sh
for r in flux-apps flux-cluster; do
  echo "== $r =="
  nix run nixpkgs#gh -- pr list --repo lukasfriedhoff/$r --label renovate --state open \
    --json number,title --jq '.[] | "#\(.number) \(.title)"'
done
```

## Review / merge a PR
```sh
nix run nixpkgs#gh -- pr view  <N> --repo lukasfriedhoff/flux-apps           # body, files, checks
nix run nixpkgs#gh -- pr checks <N> --repo lukasfriedhoff/flux-apps          # CI (flux build/validate)
nix run nixpkgs#gh -- pr diff  <N> --repo lukasfriedhoff/flux-apps
nix run nixpkgs#gh -- pr merge <N> --repo lukasfriedhoff/flux-apps --squash  # only after CI green
```
For **major** bumps (e.g. groupfolders v22→v23, richdocuments→v12) check the app's
Nextcloud/Helm compatibility before merging — Renovate bumps the pin, not the compat.
The Nextcloud app pins are URL+sha256+version triples (see the
`nextcloud-custom-apps-renovate` memory): a major that needs a newer Nextcloud can break the seed.

## Dependency Dashboard
Renovate opens a "Dependency Dashboard" **issue** in each managed repo listing pending,
rate-limited, and errored updates (not everything becomes a PR immediately):
```sh
nix run nixpkgs#gh -- issue list --repo lukasfriedhoff/flux-apps --search "Dependency Dashboard in:title"
```


## Forgejo era (since 2026-09-21)

Renovate targets **Forgejo**: PRs live at git.h4xx.io (lukasf/flux-apps,
lukasf/flux-cluster), NOT GitHub — GitHub PRs are mirror artifacts and must
be CLOSED, never merged. List/merge via the Forgejo API (mint a token:
`kubectl -n forgejo exec deploy/forgejo -c forgejo -- forgejo admin user
generate-access-token --username lukasf --token-name x --scopes
read:repository,write:repository,write:issue --raw`).

Traps that already burned a session:
- The platform-switch commit was LOST ONCE to a mirror force-sync race —
  if GitHub PRs reappear, check `.github/workflows/renovate.yml` FIRST
  (RENOVATE_PLATFORM must be forgejo).
- `GITHUB_COM_TOKEN` (the old PAT) is required for datasource lookups;
  without it renovate finds ZERO updates while exiting 0.
- Nextcloud app majors: verify NC-compat against
  `apps.nextcloud.com/api/v1/platform/<ver>/apps.json` before merging —
  external v10 / impersonate v6 / richdocuments v12 are NC35-only.
- Until 2027-01-01 fix-nextcloud-app-pins.mjs skipped verify-custom-apps.yaml
  (version dir bumped, old filename and sha256 kept). Fixed; PR branches created
  before that still carry the broken URLs.
- Merge conflicts after sibling merges: 405 from the merge API; update
  branch via API or apply directly on main.
