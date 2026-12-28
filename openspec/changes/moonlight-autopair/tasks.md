# Implementation Tasks

## Module
- [x] `lukasf.moonlightAutopair` with `hosts`, `deviceName`, `sopsFile`, `credentialsFile`, `interval`
- [x] On by default for the personal desktop profiles with the homelab tunnel
- [x] Warning instead of a unit while the secret does not exist

## Verification
- [x] `moonlight-autopair` VM test: first pairing, quiet second run, replaced record, offline host
- [x] `nix fmt`, `./scripts/checks.sh`
- [x] Personal desktops and the cloud desktop still evaluate

## Owner
- [ ] Create `secrets/profiles/personal/desktops/common/sunshine/web-credentials.netrc` in nix-secrets
- [ ] Bump the `nix-secrets` input, rebuild tux, lenovo, tab
- [ ] Decide on nuc-h4xx-04 (LAN only, off by default): add its age key to the recipients and set `lukasf.moonlightAutopair.enable = true` there
- [ ] Confirm each desktop shows up in Sunshine's client list under its host name
