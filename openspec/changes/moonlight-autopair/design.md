# Design: how the desktops get paired

Read from source and tried against the packaged versions (Sunshine v2026.914.233613,
moonlight-qt 6.2.0, identical on the stable and unstable inputs).

## What pairing is

Moonlight keeps a client key and certificate plus a host list in
`~/.config/Moonlight Game Streaming Project/Moonlight.conf` (QSettings ini; the private key
sits next to ordinary preferences). Sunshine keeps its own certificate under
`~/.config/sunshine/credentials/` and the accepted client certificates as `named_devices`
(`name`, `cert`, `uuid`, `enabled`) in `sunshine_state.json`. Pairing exchanges the two
certificates, authenticated by a 4-digit PIN.

## Routes

### A. Scripted PIN (chosen)

`moonlight pair <host> --pin <pin>` on the client, the same PIN to Sunshine's web API.

- `POST /api/pin` takes `{"pairing_id", "pin", "name"}`; the id comes from `GET /api/pin`
  (`{"pairings":[{id,name,address}]}`). Every Moonlight client sends the same `uniqueid`, and
  Sunshine keys pending sessions by it, so there is at most one pending Moonlight pairing.
- CSRF: a request with neither `Origin` nor `Referer` is let through; `csrf_allowed_origins`
  only matters for browsers. Basic auth is enough.
- `moonlight pair` is a QML view. It runs with `QT_QPA_PLATFORM=offscreen` and no display,
  but waits on a dialog after success, so the script ends it with SIGTERM once Sunshine
  reports success (Moonlight flushes its settings on the way out).
- `moonlight list <host>` has no GUI and exits 0 only when it could fetch the app list with
  the client certificate — the cheapest check that covers both directions of trust.
- Sunshine never deduplicates client records, and a certificate that appears twice is
  rejected (`is_client_enabled`). The script therefore removes records with its own device
  name before pairing again.

### B. Pre-seeded trust

Client certificates declared in nix and merged into `sunshine_state.json`; host entry and
server certificate seeded into each `Moonlight.conf`.

- Needs no credential on the clients — its one real advantage.
- Sunshine rewrites `named_devices` from memory on every change, so a merge is only safe
  before start, and it must deduplicate by certificate or it locks the client out.
- Moonlight rewrites its whole host array from memory; the file mixes the private key,
  preferences and the host list, so Home Manager cannot own it and an activation script
  would have to edit QSettings escapes while Moonlight is closed.
- Each new desktop: run Moonlight once, extract the public certificate, commit it, rebuild
  the image, roll the pod. The server certificate would have to be pinned in the repo too,
  or supplied to Sunshine (`pkey`/`cert`) from a cluster Secret.

### C. Something built in

Neither project has unattended pairing or a certificate allowlist in these versions.

## Comparison

| | A scripted PIN | B pre-seeded |
|---|---|---|
| Secret on clients | Sunshine web credentials | none |
| Upgrades | public CLI + documented API; VM test catches a break | two private file formats, edited behind the programs' backs |
| Pod rollout | nothing to do (state persists) | nothing to do |
| Wiped home volume | update one pin, remove the stale Moonlight entry, then automatic | re-pin the server cert on every client, rebuild each |
| New desktop | add its age key to the secret's recipients, rebuild it | first run, export cert, commit, image rebuild, pod rollout, rebuild it |
| Host side | no change | module change + image rebuild per client |

A wins on everything except the credential. That credential already reaches these desktops
in practice (the owner types it into the web UI from them), stays within the personal
desktop recipients, and is used only against a pinned certificate.

## Details

- **Offline** is decided by `GET http://<host>:47989/serverinfo` with a 5 s timeout; no
  answer means exit 0 with no output. The unit is a oneshot on a user timer (1 min after
  login, then every 15 min), so nothing in login or `nixos-rebuild` waits on it.
- **Moonlight running**: skipped, because the GUI rewrites the host list from memory and
  would drop a pairing made by a second process.
- **Secret absent** at evaluation: the module emits a warning and defines no unit.
- **Credentials** are read by curl from a netrc file; they never appear in argv. The PIN
  does, for the seconds a single-use pairing takes.
