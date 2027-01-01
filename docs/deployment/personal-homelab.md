## Personal homelab server template

This flow reuses `hosts/homelab/template` to spin up a new personal node with
DHCP networking, Europe/Berlin timezone, and its own console password for
`root` and `lukasf` (`lukasf.loginPassword`; `new-host.sh` asks for it). SSH
password auth stays disabled unless you flip `usePasswordAuth`. To change the
password later, run `scripts/personal/set-login-password.sh <host>`, push
nix-secrets and bump the `nix-secrets` input.

All `secrets/profiles/...` paths below live in the private nix-secrets repo;
run `sops` against the local checkout (default `../nix-secrets` next to this
repo, override with `NIX_SECRETS_DIR`).

1. Boot the stock NixOS installer and set console passwords
   ```bash
   passwd root
   passwd nixos
   ```
2. Create the host from the template and fill in its identity
   ```bash
   host=YOURSHORT
   cp -r hosts/homelab/template "hosts/homelab/${host}"
   $EDITOR hosts/homelab/${host}/configuration.nix
   # set networking.hostName/domain, managementPubKey ("ssh/${host}-personal-mgmt.pub"), extraHosts hint
   ```
   Replace `hardware-configuration.nix` with the generated one from the installer (no secrets involved). You can use the helper to fetch it plus disk/NIC info:
   ```bash
   scripts/homelab/probe-installer.sh --target root@<installer-ip> --host "${host}" \
     --write-hw "hosts/homelab/${host}/hardware-configuration.nix"
   ```
3. Generate the per-host SSH key (lives in nix-secrets under `secrets/profiles/personal/desktops/common/ssh/`)
   ```bash
   scripts/servers/create-management-key.sh "${host}" personal
   ```
   This writes `<host>-personal-mgmt.{priv,pub}` into the nix-secrets checkout,
   encrypted via its `.sops.yaml`.
4. Wire the key into your personal desktops so the right identity is used automatically
   - Add the key to `resources/ssh/keys.nix`:
     ```nix
     { secret = "ssh/${host}-personal-mgmt.priv"; path = ".ssh/personal/${host}-personal-mgmt"; }
     ```
  - Add a host entry to `resources/ssh/hosts/personal.nix` (the new `keyName` field expands to `~/.ssh/personal/<name>`):
     ```nix
     {
       match = "${host}";
       alias = "${host}";
       hostName = "${host}.your.domain";
       user = "root";
       keyName = "${host}-personal-mgmt";
     }
     ```
   - Rebuild Home Manager / desktop NixOS so the config and key get installed.
5. Hook the host into the flake
   - Add a `secretsByProfile` entry for `${host}` in `flake.nix` pointing at
     `secrets/profiles/personal/servers/${host}` in the nix-secrets input. If
     the flake attr, secrets profile, and host directory share one name, just
     add the host to the `homelabHosts` list; otherwise:
     ```nix
     ${host} = mkPersonalServerSecrets "${host}";
     ```
   - Add a nixosConfiguration using `homelabServerModules`:
     ```nix
     ${host} = mkNixosHost "${host}" (
       homelabServerModules ++ [
         ./hosts/homelab/${host}/configuration.nix
       ]
     );
     ```
6. Deploy from the installer with nixos-anywhere
   ```bash
   scripts/servers/deploy-from-iso.sh "${host}" root@<installer-ip> \
     --identity ~/.ssh/personal/${host}-personal-mgmt \
     --luks-secret "../nix-secrets/secrets/profiles/personal/shared/luks/${host}.txt"
   ```
   This wrapper defaults to `--phases disko,install,reboot` (no kexec). Add
   `--with-kexec` only when you explicitly need that phase.
   For additional encrypted volumes, pass extra key files explicitly:
   ```bash
   scripts/servers/deploy-from-iso.sh "${host}" root@<installer-ip> \
     --luks-secret "../nix-secrets/secrets/profiles/personal/shared/luks/${host}.txt" \
     --disk-secret /tmp/luks-mdraid.key "../nix-secrets/secrets/profiles/personal/shared/luks/${host}-mdraid.txt"
   ```
7. After the first boot, change the default password and confirm the management
   key works:
   ```bash
   ssh ${host}   # uses ~/.ssh/personal/${host}-personal-mgmt
   sudo passwd root
   sudo passwd nixos
   ```

### Age keys per host?

You only need a per-host Age key if the machine itself must decrypt SOPS secrets
at runtime (beyond the installer/build machine). If you keep secrets decryption
on your desktops while building images (e.g. nixos-anywhere) and only ship
plaintext outputs into the system, you can skip adding another Age recipient.
If you do add one: generate with `age-keygen`, store it in nix-secrets under
`secrets/profiles/personal/servers/${host}/age.key`, and extend the nix-secrets
`.sops.yaml` with that recipient. Note that `deploy-from-iso.sh` expects that
`age.key` by default and refuses to deploy without it unless you pass
`--no-age-key`.

### Full disk encryption + remote unlock

- Define the LUKS device in the host configuration (replace the UUID):
  ```nix
  boot.initrd.luks.devices."cryptroot" = {
    device = "/dev/disk/by-uuid/<root-luks-uuid>";
    allowDiscards = true;
  };
  ```
- Enable initrd SSH for remote unlock (port 2222, authorized key must be
  plaintext at build time—use a decrypted management pubkey):
  ```nix
  homelab.initrdSsh = {
    enable = true;
    authorizedKeyFile = ./initrd-authorized.pub;
    port = 2222;
  };
  ```
  Stage 1 is systemd (NixOS 26.11 removed the scripted one) and gets one
  networkd unit from this module. By default every Ethernet port does DHCP with
  its MAC as client ID. Set `interface` to the cabled port on multi-NIC hosts,
  and `address` + `gateway` when the runtime address belongs to a bond MAC that
  stage 1 does not present (srv4, srv9). The `initrd-ssh-unlock` check in
  `nix/tests.nix` boots this path in a VM.
- Create the `initrd-authorized.pub` file next to the host config (public keys
  are safe to store in git):
  ```bash
  sops -d ../nix-secrets/secrets/profiles/personal/servers/${host}/ssh/${host}-personal-mgmt.pub \
    > hosts/homelab/${host}/initrd-authorized.pub
  ```
- Add an unlock entry to `resources/ssh/hosts/personal.nix` so you can target the
  initramfs SSH listener:
  ```nix
  {
    match = "unlock-${host}";
    alias = "unlock-${host}";
    hostName = "${host}.your.domain"; # or IP used during boot
    port = 2222;
    user = "root";
    keyName = "${host}-personal-mgmt";
  }
  ```
- If this repo is published, keep private IP addresses out of
  `resources/ssh/hosts/personal.nix` and instead add them to the SOPS secret
  `ssh/hostnames-private.conf` (decrypted to `~/.ssh/config.d/15-hostnames-private`).
- Store the LUKS passphrase in personal shared secrets, e.g.
  `secrets/profiles/personal/shared/luks/${host}.txt` in nix-secrets
  (encrypted via SOPS).
  To unlock from your desktop, use:
  ```bash
  scripts/homelab/unlock.sh ${host}
  ```
  If DNS is not ready yet in a local libvirt flow, `unlock.sh` can target the
  installer/guest IP directly:
  ```bash
  scripts/homelab/unlock.sh ${host} \
    --target root@192.168.122.30 \
    --port 2222 \
    --identity ~/.ssh/personal/${host}-personal-mgmt
  ```
  The target does not need an Age key for this; only the desktop needs it to
  decrypt the passphrase.
