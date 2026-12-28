# Implementation Tasks

## Phase 1: Release set and shell
- [ ] `mkUnstableHostWith`; `cloud-desktop` on the unstable set without the GNOME layer
- [ ] `desktop.sway.shell = "noctalia"` on `cloud-desktop`

## Phase 2: Fonts
- [ ] `desktop.fonts` module, enabled on tux, lenovo and `cloud-desktop`
- [ ] `desktop-fonts` test

## Phase 3: Applications
- [ ] `desktop.personalWorkstation.session`, used by tux, lenovo and `cloud-desktop`
- [ ] GNOME-layer applications and tux-only extras on `cloud-desktop`

## Phase 4: Session stability
- [ ] Session target follows `sway-headless`; sleep targets masked
- [ ] `lukasf.sunshine.serverName` / `stateDir`; Sunshine follows the portal and PipeWire

## Phase 5: Password
- [ ] `lukasf.loginPasswordFile` module and `login-password-file` test
- [ ] Enabled on `cloud-desktop`

## Phase 6: Rollout (outside this repo)
- [ ] flux-apps: mount the password-hash Secret at `/var/lib/login-password`
- [ ] Remove the home-volume overrides once the new image runs
- [ ] Check Noctalia, fonts and both streamers on the live pod
