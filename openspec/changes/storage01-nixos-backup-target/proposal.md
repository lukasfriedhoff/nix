# storage01: NixOS Backup Target

## Problem Statement

`storage01` is the **only** backup target of the homelab: every CNPG barman
archive (20 clusters), the Longhorn backupstore (all volumes), `icarus-backup`,
the Attic-related buckets and the retired docker-host's 2.67 TB restic repo
live in one MinIO on one box. It is not managed by this repo.

What the box is (from node-exporter/smartctl history in Mimir, 2026-12-22 —
SSH currently fails during key exchange, so nothing below was read on the box):

- Lenovo ThinkServer TS130 (BIOS 2012), 8 threads, 15.5 GiB RAM, 8 GiB swap,
  two 1 Gbit Intel NICs, mgmt `10.1.30.15` + storage VLAN `10.1.40.244`
  (`backup.h4xx.io`). Kiosk site; the cluster reaches it over the site-to-site
  WireGuard tunnel (~20-41 Mbit/s per flow measured in Nov 2026).
- Arch Linux, kernel 6.13.8 (March 2025), never updated. OS on a 240 GB
  Kingston SA400 SSD.
- Data: `md0` RAID6 of 8 x 1 TB Seagate ST1000LM014 2.5" SSHDs + 1 spare →
  LUKS (`raid-backups`) → xfs at `/mnt/backup`, 6.0 TB, ~0.93 TB free. A
  tenth SSHD has FAILED SMART, is not in the array, and was only detached at
  runtime (`/sys/block/sdi/device/delete`), so it comes back on every reboot.
- MinIO runs as a hand-made docker container named `backup-recovery-temp`
  with `GOMEMLIMIT=5GiB` after OOM-looping for weeks in 2026.

"It often crashes", as measured: 1 reboot in 90 days, 64 days uptime, but the
exporter was unreachable in ~20 separate hours, peak load 19, ~14 % average
iowait, the array sustains ~4 MB/s of small synchronous writes, sshd is broken
and the smartctl exporter has been dead since 2026-11-15. **Reading: wedged
services and I/O stalls, not kernel panics.** That is an interpretation of
metrics, not an established root cause; the reinstall is justified regardless
(unmanaged, unpatched, unreachable, single point of failure).

On top of that, MinIO itself is a dead end: its public images were withdrawn
(2025), and nixpkgs 26.05 marks `minio` **insecure and abandoned upstream**,
with open CVEs including unauthenticated object writes (CVE-2026-40344,
CVE-2026-41145). The version on storage01 is older and equally affected.

## Goals

1. storage01 is a declarative NixOS host in this repo (comin, sops, initrd SSH
   unlock, node-exporter + smartctl-exporter on the same ports as today, swap,
   current kernel), deployable remotely with **at most one on-site visit**.
2. The existing array is **imported, never reformatted**; no backup data is
   lost or made unreachable at any step.
3. The S3 service moves from MinIO to a maintained object store
   (recommended: single-node Garage), bucket by bucket, with a rollback at
   every step.
4. Backups keep running throughout, or a gap is explicit, bounded and agreed.

## Decisions (owner, 2026-12-22)

1. Object store: **single-node Garage**.
2. `docker-host` restic repo (2.67 TB): **delete**. Approved; execution in
   progress outside this change (content check first, then deletion).
3. Longhorn history: **fresh chains** (M3), no in-place copy.
4. Boot disk: **no new SSD**. The existing 240 GB Kingston SA400 is wiped and
   reinstalled in place; the Arch install does not survive as a physical
   rollback disk. Rollback comes only from the verified SSD image (step 0b,
   now mandatory).
5. Before the Longhorn move: stop backing up `jellyfin-transcode-cache`,
   `hydra-nix-store`, `nix-remote-builder-nix-store` and lower the Longhorn
   `retain` 14 → 7. Done now in flux-apps, ahead of the migration.

Still open (drafted defaults stand): watchdog reboot, network addressing
(design.md §5).

Non-goals: offsite replication (enabled by this design, separate change);
making storage01 a k3s node; changing the clients' backup schedules or
retention except where the migration needs it.

## Approach

### Part A — the host base (independent of the object-store decision)

- New host `hosts/homelab/storage01/` from the homelab template pattern
  (srv8/srv9 shape), wired into `homelabHosts` in `flake.nix`.
- `disko.nix` declares **only the boot SSD**: ESP 1 G, 16 G random-key
  encrypted swap, LUKS root (ext4) for the OS and Garage metadata. The array
  is deliberately absent from disko, because disko formats every disk it knows.
- The array is assembled by mdadm (`boot.swraid`, `AUTO +all` until the
  `ARRAY` line is read off the box), unlocked in **stage 2** from a sops key
  and mounted read-write at `/mnt/backup` by a oneshot unit (same shape as
  `homelab.longhornDisks`). Garage and MinIO refuse to start unless
  `/mnt/backup` is a mount point, so a failed unlock can never make them write
  into the root SSD.
- Unlock story: one remote unlock per boot, `scripts/homelab/unlock.sh
  storage01` against initrd SSH (port 2222, `unlock-storage01` SSH entry).
  The array needs no prompt.
- Stability measures against the observed wedges: current LTS kernel, 16 G
  swap, dirty-page caps (256 MiB / 1 GiB, as on the Longhorn nodes), md
  `stripe_cache_size` 4096 (to be measured), the failed SSHD detached by serial
  at every boot via udev, MinIO/Garage under `MemoryMax`.
- Monitoring parity: `services.prometheus.exporters.node` (:9100, `mdadm` +
  `systemd` collectors) and `services.prometheus.exporters.smartctl` (:9633,
  nixpkgs ships v0.14.0, the version pinned in-cluster), so the existing Alloy
  static scrape `storage01_host` and the `storage01-backup-host` / SMART
  alerts keep working with no change. `smartd` runs weekly short self-tests.

### Part B — the object store (decided 2026-12-22, see design.md §1)

Chosen: **single-node Garage** (`homelab.backupTarget`, new reusable
module in `modules/features/homelab/backup-target/`), data on the array,
metadata on the SSD, `replication_factor = 1`, `metadata_fsync` and
`data_fsync` on, daily metadata snapshots, `s3_region = us-east-1` so the
existing Longhorn URL form and boto3 defaults need no change. A second Garage
node at another site can later join the same cluster for a real offsite
copy. Alternatives (Ceph via Rook, SeaweedFS, staying on MinIO, plain
filesystem targets) are weighed in design.md §1. Part A stands whichever is
chosen; only `homelab.backupTarget` would be swapped.

### Part C — the migration (design.md §2)

Chosen path (M1 then M3):

0. **Before the wipe:** extract the array LUKS key and the MinIO env file
   into nix-secrets; image the Arch SSD onto the array **and verify the image**
   (checksum against the device + read-only loop-mount test, design.md §2
   step 0b) — a hard gate, because the SSD is reused and the image is the only
   way back; delete the 2.67 TB `docker-host` restic repo (decided; this is
   what makes room for the fresh chains).
1. **Host swap, data untouched (the one on-site visit):** pull the failed
   SSHD, boot the NixOS installer, install onto the existing SSD (wiping
   Arch), array untouched, then serve the
   **old MinIO data set unchanged** from NixOS (`legacy-minio.nix`, same
   endpoint, same credentials from the env file on the array). Clients notice a
   reboot, nothing else.
2. **Garage alongside on the same xfs.** CNPG clusters switch to Garage with
   fresh base backups + WAL (small, minutes to hours each); their old MinIO
   buckets stay readable until the new chains cover the retention window.
3. **Longhorn moves volume by volume** using a second `BackupTarget`
   (`garage`) and each volume's `spec.backupTargetName` (Longhorn ≥ 1.8,
   cluster runs 1.13.1): smallest volumes first, a fresh full chain per
   volume over the tunnel; the old target stays attached for restores.
4. **Drain MinIO:** delete each old bucket once its replacement is verified
   by a test restore; then stop and remove `legacy-minio`.

Rejected as the default: an in-place `rclone move` of the Longhorn
backupstore (keeps history, avoids the tunnel, but needs all Longhorn backups
paused for an unknown duration on a ~4 MB/s small-write array, and it copies
1.77 M objects of 14-generation history including known junk). It stays the
documented fallback if the fresh chain proves too slow.

## Files Affected

- `hosts/homelab/storage01/configuration.nix` — new host (draft; array,
  MinIO and Garage gated off until the array UUID and secrets exist).
- `hosts/homelab/storage01/disko.nix` — boot SSD only.
- `hosts/homelab/storage01/hardware-configuration.nix` — draft TS130 modules,
  replaced by facter at install.
- `hosts/homelab/storage01/legacy-minio.nix` — transitional MinIO unit,
  deleted at the end of the migration.
- `hosts/homelab/storage01/initrd-authorized.pub` — today's storage01 key.
- `modules/features/homelab/backup-target/nixos.nix` — new
  `homelab.backupTarget` module (Garage + encrypted data volume).
- `flake.nix` — `storage01` added to `homelabHosts` (evaluates without any
  storage01 secrets; the gated parts emit a warning instead).
- `resources/ssh/hosts/personal.nix` — `unlock-storage01` entry.
- `README.md` — host inventory row.
- Outside this repo (tasks only, not done here): nix-secrets (`.sops.yaml`
  recipient, age key, LUKS root + array key, Garage secrets), flux-apps /
  flux-cluster (backup endpoints, BackupTarget, credentials), RB5009 static
  leases.

## Risks & Considerations

- **The array is the only copy of every backup.** Any step that touches it
  (disko, mdadm assemble with a wrong config, LUKS) is the dangerous one; the
  design keeps the array read-mostly and untouched by the installer, and step
  0 secures its key before anything else.
- **Losing the array key = losing all backups.** It must be in nix-secrets
  (and verified to open the array) before the Arch SSD is wiped.
- **Remote box.** If the installer or the first NixOS boot does not come up on
  the network, someone has to be there. Hence: the install is the single
  planned on-site visit and a cheap network KVM (the GL.iNet Comet pattern)
  is recommended for the window.
- **No spare SSD (decision 4): rollback = restore the image.** The Arch SSD
  is wiped by disko, so going back means booting an installer, assembling and
  opening the array, and writing the verified image back onto the SSD
  (~240 GB sequential, roughly an hour), i.e. console access (KVM or another
  visit), several hours of backup downtime, and an Arch state frozen at image
  time. Without a verified image there is no rollback at all — hence the gate.
- **Garage metadata on the DRAM-less SA400** (this was the main argument for a
  new SSD, now declined). LMDB on a DRAM-less, aging consumer SSD is the
  likeliest place for a torn write or a dead disk. Mitigated by
  `metadata_fsync = true` (module option `metadataFsync`, default on) and
  `metadata_auto_snapshot_interval = "24h"` (`metadataSnapshotInterval`),
  plus `smartd` + the smartctl exporter watching the SSD. Gap: the snapshots
  live on the same SSD, so they cover corruption, not SSD death; copying them
  to the array is a Phase 5 task. Losing the SSD without a copy makes the
  Garage data on the array unreadable (it cannot be rebuilt from blocks).
- **Every reboot needs a remote unlock** (LUKS root, repo standard). A crash
  at night means backups are down until someone runs `unlock.sh`. Accepted
  trade-off, see design.md §4 (Tang/Clevis is the alternative).
- **comin deploys `develop` here too.** A bad change reaches the backup target
  within ~30 min like any server. Garage has `restartTriggers` on its config,
  so a config change restarts it; the volume unit is `restartIfChanged =
  false`.
- **Garage `replication_factor = 1` is documented upstream as test-only.**
  Disk loss is covered by RAID6 below; metadata corruption or host loss is not
  — which is the same exposure as today's single MinIO drive (`EC:0`).
  Mitigations: metadata on SSD with fsync + daily snapshots, plus the offsite
  node as the follow-up change.
- **Garage has no object lock / versioning.** A compromised client key can
  delete its backups. Same as today (unconfigured on MinIO); an offsite node
  with separate keys, or restic append-only elsewhere, is the mitigation.
- **Longhorn against Garage is unverified upstream** (one community report,
  no official statement). Step 3 starts with a canary volume and a test
  restore before any further volume moves.
- **Transitional MinIO is insecure by nixpkgs' own assessment.** It is no
  worse than today's, but phase 1 must stay short and port 9000 should only be
  reachable from the cluster and mgmt networks.
