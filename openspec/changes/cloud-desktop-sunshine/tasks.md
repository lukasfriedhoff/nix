# Implementation Tasks

- [x] `lukasf.sunshine`: `portal`, `containerInput`, `credentialsDir` options
- [x] `cloud-desktop`: headless Sway with libinput backend, Sunshine enabled, avahi off
- [x] `homelab.kubernetes.ignoreCtrlAltDel`, enabled on srv1 and srv9
- [x] Image built from the committed revision and pushed to Harbor (cloud-desktop:2026-12-05-1)
- [x] flux-apps: VIP Service, NetworkPolicy, credentials mount, new image tag
- [x] Verified on the live pod: Selkies 200 + video, Sunshine portal capture + x264 probe
- [ ] Pair the tab and test a real Moonlight session (with the owner)
- [ ] Decide on the node-console keystroke exposure

Follow-up work (Noctalia, fonts, applications, session recovery, password) is tracked in
`openspec/changes/cloud-desktop-parity/`.
