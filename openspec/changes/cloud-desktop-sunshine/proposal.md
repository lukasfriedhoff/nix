# Cloud Desktop: Sunshine next to Selkies

## Problem Statement

The cloud desktop (`cloud-desktop` nixosConfiguration, streamed from a pod) is only
reachable through Selkies in a browser. A browser client cannot pass compositor-level
hotkeys reliably and adds latency; Moonlight is the better client on the tab and on the LAN.
The owner wants one session with two ways in, chosen per connection.

## Goals

- One Sway session, reachable through Selkies (browser, Authelia, Cloudflare tunnel) and
  through Sunshine/Moonlight (LAN and WireGuard only) at the same time.
- Software encoding only; no GPU requirement.
- No new exposure: Sunshine's web UI stays cluster-internal, stream ports sit on a MetalLB
  VIP behind a NetworkPolicy.
- `virtual-05` (the X11-dummy Sunshine host) keeps evaluating unchanged.

## Approach

Verified by a spike on a throwaway copy of the pod (2026-12-05) before any of this was written.

1. **Session layout** — Sway on the wlroots headless backend, both streamers as its clients.
   This is the layout the running image has used since September; the "Sway nested in
   Selkies' compositor" layout (`lukasf.selkies.wayland.nested`) stays available for GPU
   mode but is no longer what the host selects.
2. **Capture** — `lukasf.sunshine.portal`: `capture = portal`, `encoder = software`, with
   xdg-desktop-portal-wlr pinned to one output and a non-interactive chooser. Sunshine's
   `wlr` capture needs dmabuf export, which a Pixman compositor does not have.
3. **Input** — Sway additionally runs the libinput backend with `LIBSEAT_BACKEND=noop`;
   `lukasf.sunshine.containerInput` grants `/dev/uinput` to the input group and creates the
   `/dev/input/event*` nodes a tmpfs `/dev` never gets.
4. **Credentials** — `lukasf.sunshine.credentialsDir`: a mounted Secret, applied with
   `sunshine --creds` before each start.
5. **Node guard** — `homelab.kubernetes.ignoreCtrlAltDel` on the performance nodes: uinput
   devices are visible to the node's kernel, so Ctrl+Alt+Del must not reboot it.

## Risks

- Keystrokes typed through Moonlight also reach the node's local console (login prompt).
  Ctrl+Alt+Del is neutralised; whether to quiet the console itself is an open decision.
- Sunshine sits behind a DNAT'd VIP; whether Moonlight follows the advertised RTSP address
  or the address it connected to is only proven once a real client pairs.
