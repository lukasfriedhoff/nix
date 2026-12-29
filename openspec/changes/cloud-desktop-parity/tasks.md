# Implementation Tasks

## Phase 1: Release set and shell
- [x] `mkUnstableHostWith`; `cloud-desktop` on the unstable set without the GNOME layer
- [x] `desktop.sway.shell = "noctalia"` on `cloud-desktop`; sleep targets masked

## Phase 2: Fonts
- [x] `desktop.fonts` module, enabled on tux, lenovo and `cloud-desktop`
- [x] `desktop-fonts` VM test (built and passed locally)

## Phase 3: Applications
- [x] `desktop.personalWorkstation.session`, used by tux, lenovo and `cloud-desktop`
- [x] GNOME-layer applications and tux-only extras on `cloud-desktop`

## Phase 4: Session stability
- [x] Session target follows `sway-headless`
- [x] `lukasf.sunshine.serverName`; Sunshine follows the portals, PipeWire and pipewire-pulse
- [x] PipeWire X11 bell off; encoder named; gammastep off via `desktop.sway.nightLight`
- [x] `lukasf.sunshine.swayOutputMode` (output follows the Moonlight client)

## Phase 5: Password
- [x] `hashedPasswordFile = /var/lib/login-password/hash` on `cloud-desktop`

## Phase 6: Image pipeline
- [x] Push from a file with a free-space check; `paths-ignore`
- [ ] One green run of `cloud-desktop-image` (needs space on the runner volume)

## Phase 7: Rollout (outside this repo)
- [ ] flux-apps: mount the password-hash Secret at `/var/lib/login-password`
- [ ] Remove the home-volume overrides once the new image runs
- [ ] On the live pod: Noctalia on the headless output, fonts, both streamers, a PipeWire
      restart and a Sway restart with a Moonlight client attached, client-sized output

## Phase 8: Browser path on the GPU node
- [x] `lukasf.selkies.environment`; `AMD_DEBUG=noexporteddcc` on `cloud-desktop` (Sway could not
      import pixelflux's capture buffers on srv4's Radeon: no picture in the browser)
- [x] Checked on the live pod with a temporary drop-in: picture in a headless Chromium, VA-API
      zero-copy kept, no EGL import error in Sway's journal; drop-in removed again
- [x] `selkies-unit` VM test (evaluated; not built locally)
- [x] journald rate limit for the pod; stale Home Manager links pruned at activation
- [ ] On the live pod after the rollout: browser picture without a drop-in; the stale
      `waybar`/`gammastep`/`swayosd` unit links are gone from the home volume
