# Moonlight Autopair

## Problem Statement

Every personal desktop has to be paired with the cloud desktop's Sunshine by hand: start
Moonlight, read a PIN, open the Sunshine web UI, type the PIN and a device name. It has to
be repeated per desktop, after a reinstall, and whenever one side loses its state. Only
`tab-h4xx-02` is paired today.

## Goals

- A personal desktop that can reach the Sunshine host is paired without anyone typing a PIN.
- Idempotent and quiet once paired; harmless while the host is unreachable (no failed login,
  no failed rebuild, no failed unit).
- The client appears in Sunshine under its host name.
- No secret material in this repo; the branch evaluates and deploys before the secret exists.
- Nothing changes on the Sunshine host, in the cluster, or in the image.

## Approach

`lukasf.moonlightAutopair` (NixOS module, `modules/features/gaming/moonlight-autopair`): a
user timer runs a script that, per configured host,

1. leaves quietly when the host's GameStream port does not answer or Moonlight is running;
2. runs `moonlight list <host>` headless — success means both sides trust each other, done;
3. otherwise removes Sunshine client records carrying this device's name, starts
   `moonlight pair <host> --pin <random>`, picks up the pending request from
   `GET /api/pin`, and submits `POST /api/pin {pairing_id, pin, name}` with basic auth;
4. verifies with `moonlight list` and logs one line.

The web credentials are a sops secret (netrc format) decrypted for the user; the host's
self-signed certificate is pinned by public key. On by default for the personal desktop
profiles that have the homelab tunnel. See `design.md` for the routes that were compared.

## Files Affected

- `modules/features/gaming/moonlight-autopair/nixos.nix` - new module
- `nix/tests.nix` - `moonlight-autopair` VM test (real Sunshine, real Moonlight, two machines)
- `docs/analysis/secrets_map.md` - the new secret and its recipients
- `AGENTS.md` - test list

## Risks & Considerations

- Each desktop holds Sunshine's web credentials, which administer that Sunshine instance
  (apps it launches run as the desktop user in the pod). Recipients are the personal
  desktops only, and the file is readable by the owner's user alone.
- The pairing depends on Sunshine's web API and on `moonlight pair`/`list` behaviour, both
  read from source for Sunshine v2026.914.233613 and moonlight-qt 6.2.0. The VM test pairs
  the packaged versions against each other, so an upgrade that breaks the flow fails CI
  instead of a desktop.
- A wiped Sunshine state means a new certificate: the pin stops matching and the unit logs
  that instead of sending credentials. Updating `pinnedPublicKey` (and removing the stale
  host entry in Moonlight) is a manual step by design.
- A desktop that is not a recipient of the secret fails sops activation on rebuild. The
  recipient list must include every host the module is on for: tux, tab and lenovo by
  default. `nuc-h4xx-04` has no tunnel and stays off until it is enabled there by hand.
