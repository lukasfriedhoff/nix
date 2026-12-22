# Implementation Tasks

## Phase 0: Draft in this repo (this change)
- [x] `homelab.backupTarget` module (`modules/features/homelab/backup-target/nixos.nix`)
- [x] Host `hosts/homelab/storage01/` (disko SSD-only, initrd SSH, swraid import, stage-2 array unlock, legacy MinIO bridge, exporters, smartd, users)
- [x] `storage01` in `homelabHosts` (`flake.nix`), evaluates without storage01 secrets
- [x] `unlock-storage01` SSH entry
- [x] `nix fmt`; eval of the host; eval + unit build with everything forced on; local Garage run with the generated config (boto3 + barman-cloud WAL round trip)
- [x] Owner decisions 1-5 from design.md §5 (2026-12-22: Garage, delete `docker-host`, fresh chains, no new SSD, junk exclusions + retain 7 now)
- [ ] Remaining open: watchdog, network addressing (draft defaults stand)
- [ ] `docker-host` restic repo deleted (approved; in progress outside this change, content check first)
- [x] Longhorn junk exclusions + `retain` 14 → 7 in flux-apps (decision 5)

## Phase 1: Read the box (no writes to the array)
- [ ] Get a shell (fix sshd or console at the visit)
- [ ] Record: `mdadm --detail --scan`, `blkid` (md + LUKS UUID), `/etc/crypttab` + where the array key lives, `docker inspect` MinIO image version, NIC↔VLAN↔MAC, BIOS boot mode, `ls -l /dev/disk/by-id`
- [ ] Copy `/mnt/backup/minio/minio.env` and the array key into nix-secrets (never print them)
- [ ] Verify the stored key: `cryptsetup open --test-passphrase` against the header
- [ ] **Mandatory (no spare SSD):** image the Arch SSD, not mounted rw, to `/mnt/backup/arch-ssd-<date>.img.zst` + `sfdisk -d` dump
- [ ] Verify the image (design.md §2 "Image verification"): device sha256 == decompressed sha256, `zstd -t`, read-only loop-mount of ESP + root, hash stored
- [ ] Copy the image + hash off the box (tux or NAS)

## Phase 2: nix-secrets (private repo; NOT done by this change)
- [ ] Per-host age key `secrets/profiles/personal/servers/storage01/` + recipient in `.sops.yaml`; update `docs/analysis/secrets_map.md`
- [ ] Root LUKS passphrase `secrets/profiles/personal/shared/luks/storage01.txt`
- [ ] Array key `secrets/profiles/personal/shared/luks/storage01-array.txt`
- [ ] Garage `servers/storage01/garage/rpc-secret.txt` (32-byte hex) and `garage/admin-token.txt`
- [ ] Optional: per-host mgmt key via `scripts/servers/create-management-key.sh storage01 personal` (then replace `initrd-authorized.pub`)

## Phase 3: Fill in the host
- [ ] Set `arrayLuksUuid` (and `arrayMdadmLine`) in `configuration.nix`
- [ ] Confirm the SSD by-id in `disko.nix`
- [ ] Replace `hardware-configuration.nix` draft with the facter report (`facter.json`)
- [ ] Static DHCP leases on the kiosk RB5009 for both NICs (or static addressing)
- [ ] `./scripts/checks.sh`; eval; build `environment.etc."systemd/system".source`

## Phase 4: Install (the on-site visit)
- [ ] Remove the failed SSHD (serial in docs/hardware/cluster-disk-inventory.md)
- [ ] Gate: image verification recorded as passed (no spare SSD; disko wipes Arch)
- [ ] Boot installer; network KVM if available
- [ ] Remote: `probe-installer.sh`, then `deploy-from-iso.sh storage01 <ip> --luks-secret …` (disko = SSD only — re-check disko.nix against `lsblk` right before)
- [ ] `unlock.sh storage01`; check `backup-target-volume`, `legacy-minio`, exporters, comin
- [ ] Verify from the cluster: CNPG WAL archiving and a Longhorn incremental succeed against :9000

## Phase 5: Garage
- [ ] `garage layout assign -z kiosk -c 5T <id>` + `layout apply`
- [ ] Buckets + one key per client class (cnpg, longhorn, attic, icarus); per-bucket grants
- [ ] flux-cluster: Alloy scrape for Garage :3903 (`job="garage-storage01"`) + alerts (`cluster_healthy`, disk avail)
- [ ] Canary CNPG cluster → Garage; test restore into a scratch cluster
- [ ] Remaining CNPG clusters (new `destinationPath`), each with a backup completed
- [ ] Longhorn BackupTarget `garage`; canary volume + test restore; then volumes in batches via `spec.backupTargetName`
- [ ] Copy the newest Garage metadata snapshot from the SSD to the array daily (SSD death would otherwise lose metadata and snapshots together)
- [ ] SMART wear/reallocation alert for the SA400 (it holds Garage metadata)
- [ ] Re-check before the bulk move that the junk volumes are still excluded and `retain` is 7

## Phase 6: Drain and retire MinIO
- [ ] Delete old buckets once superseded (after a verified restore from the new one)
- [ ] Disable/delete `legacy-minio.nix`; remove `/mnt/backup/minio`
- [ ] Optional: Garage on :9000 / `backup.h4xx.io`
- [ ] Runbook in the second-brain vault (not in this repo's docs/)

## Verification
- [x] `nix fmt`
- [ ] `nix flake check --no-build` (CI)
- [x] `nix eval .#nixosConfigurations.storage01.config.system.build.toplevel`
- [ ] After install: reboot test incl. remote unlock and array auto-open
