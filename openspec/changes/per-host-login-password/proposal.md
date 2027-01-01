# Per-host login passwords

## Problem Statement
Root and lukasf share one password on every server, and its hash is public in
this repo's history. Changing the secret does not change the password: with
`users.mutableUsers = true` NixOS reads `hashedPasswordFile` only when it
creates an account. The servers also keep the bootstrap account `nixos` with
the public password.

## Goals
- One password per host, changed by a commit
- No bootstrap account or public password on installed servers
- A host's hash is readable only by that host and the personal desktops

## Approach
`lukasf.loginPassword` reads `<primary>/login-password-hash.txt` and turns
mutable users off. `scripts/personal/set-login-password.sh` writes the file.
Hosts are switched one commit at a time: srv4, srv1, srv8, srv9.

## Files Affected
- `modules/features/login-password/nixos.nix` - the module
- `modules/features/homelab/{personal-server,initrd-ssh}/nixos.nix` - no bootstrap account next to it
- `scripts/personal/set-login-password.sh`, `scripts/homelab/new-host.sh`
- `hosts/homelab/{srv4,srv1,srv8,srv9,template}/configuration.nix`

## Risks & Considerations
- `passwd` on a host no longer lasts, and undeclared accounts are removed.
- If the secret cannot be decrypted, password login is locked. SSH keys still work.
- The desktops follow separately; they have to be checked for local accounts first.
