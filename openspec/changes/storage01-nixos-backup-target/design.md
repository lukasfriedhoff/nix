# Design — storage01 NixOS Backup Target

## 1. Decision: which object store (decided 2026-12-22: Garage)

The host base (Part A) is the same for every option below. Only
`homelab.backupTarget` changes.

| Option | Fit for one 15.5 GiB box, 8 slow SSHDs, behind a ~30 Mbit/s tunnel | Verdict |
|---|---|---|
| **Garage, single node, on md RAID6** | Single Rust binary. nixpkgs has `services.garage` (package must be set explicitly; `garage` is still the 1.x alias, this repo uses `garage_2` = 2.6.0). The in-cluster instances (v2.5.0) use 85-142 MiB RSS each; a local test of the generated config used ~33 MiB idle. Metadata on SSD, data on the array. A second node at another site can join later (`replication_factor` 2 needs a new layout). | **Chosen** (owner, 2026-12-22) |
| Rook/Ceph on k3s | k3s control plane for one workload; Ceph's `osd_memory_target` default is 4 GiB per OSD, so 8 OSDs want ~32 GiB on a 15.5 GiB box, plus MON/MGR/RGW. Single-node Ceph is possible (CRUSH failure domain `osd`) but is the pattern Ceph docs warn about. Slow 2.5" SSHDs give poor BlueStore latency. Joining it to the prod cluster would make the backups share fate with what they back up. | Rejected |
| SeaweedFS | Master + volume + filer + S3 gateway for one node; filer needs its own metadata store. Gains nothing over md RAID6 here. (The repo already has an unused `lukasf.seaweedfs` module, so this is not a tooling argument.) | Rejected |
| Stay on MinIO (nixpkgs build) | nixpkgs 26.05 marks it insecure: abandoned upstream, open CVEs incl. unauthenticated object writes. No images. It OOM-looped here in 2026. | Only as the transitional bridge |
| No object store (NFS/restic REST targets) | Longhorn needs S3/NFS/SMB/Azure; CNPG barman-cloud needs S3/Azure/GCS. An NFS Longhorn target across the tunnel inherits the NFS stall problems already seen to the kiosk NAS. | Rejected |

Why keep this Garage **separate** from the in-cluster Garage: separate
`rpc_secret`, never `garage node connect` between them. A shared cluster would
replicate a bad layout change or a deleted bucket straight into the backups.

Garage settings chosen (module defaults, each documented in the option):

- `replication_factor = 1` — upstream documents 1 as test-only (no
  redundancy). Redundancy here is the RAID6 below; host or metadata loss is not
  covered, the same exposure as today's MinIO single drive (`EC:0`). The offsite
  node is the real fix.
- `db_engine = "lmdb"` with `metadata_fsync = true` and
  `metadata_auto_snapshot_interval = "24h"` — upstream notes LMDB corruption
  risk after unclean shutdowns; with one replica there is no peer to heal from,
  and this box wedges. `sqlite` is the alternative if LMDB ever corrupts (slower).
- `data_fsync = true` — upstream default is false; with rf=1 a block lost in a
  crash cannot be resynced, while the client already believes the upload
  succeeded. Costs write latency on the array; measure.
- `s3_region = "us-east-1"` — the Longhorn target URLs already say
  `@us-east-1`, and boto3 (barman-cloud) defaults to it.
- `metrics_token` unset — Alloy's static scrape sends no Authorization header
  (same lesson as the in-cluster Garage). `admin_token_file` guards the admin
  API.
- Fixed `garage` system user instead of the nixpkgs `DynamicUser`, so the data
  dir on the array never needs a recursive chown.

Garage limits that matter for backups (upstream S3 compatibility table):
no bucket versioning, no object lock, no bucket policies (per-key per-bucket
grants instead), lifecycle only `Expiration` + `AbortIncompleteMultipartUpload`.

## 2. Migration

### Constraints

- ~5.07 TB used of 6.0 TB; 0.93 TB free.
- Usage (MinIO scanner, 2026-09-22): `homelab-longhorn-backups` 2.73 TB /
  1.77 M objects, `docker-host` restic repo 2.67 TB / 151 K objects, attic
  171 GB, matrix 61 GB, nextcloud 26 GB, immich 21 GB, rest < 1 GB.
- The array does ~4 MB/s (≈32 Mbit/s) of small synchronous writes, so the
  local array is not much faster than the tunnel for Longhorn-sized blocks.
- Tunnel: 27 Mbit/s per flow measured raw, 41 Mbit/s after the MTU fix,
  ~20 Mbit/s observed during nightly Longhorn batches.

Arithmetic for a fresh full Longhorn chain of 2.7 TB:
2.7e12 B x 8 / 27e6 bit/s = 8.0e5 s ≈ **9.3 days** at a sustained 27 Mbit/s
(6.1 days at 41, 12.5 days at 20). Upper bound: 2.73 TB is the backupstore
INCLUDING 14 retained generations and known junk (transcode cache, Nix
stores, deleted volumes); a fresh full chain of the live data is smaller, but
its size is not known without reading the volumes' actual usage.

### Options

**M1 — Install on SSD, re-import the array, keep MinIO serving it (bridge).**
Always the first step, whichever of M2-M4 follows. Changes the OS, not the
data. Risk: the install itself (see §3). Rollback: write the verified Arch SSD
image (step 0b) back onto the SSD. There is no spare SSD (decision 4), so the
image is the ONLY rollback; see "Rollback without a spare SSD" below.

**M2 — Bucket-by-bucket `rclone move` MinIO → Garage on the same box.**
Space-neutral per object, no tunnel traffic. Feasible for everything except
the Longhorn bucket only after `docker-host` is gone. For Longhorn: all backup
jobs paused for the whole copy (lock files and the backup.cfg/volume.cfg
index must not change mid-copy), duration unknown (1.77 M small objects
read+write on the same RAID6 — between ~1.5 and ~8 days on the numbers above),
and it carries the 14-generation history and junk along.

**M3 — Fresh chains on Garage, old data kept until superseded (chosen 2026-12-22).**
CNPG: point each cluster's `barmanObjectStore` at Garage with a new
`destinationPath` → a new base backup + WAL from now on (the biggest
databases are tens of GB, i.e. hours over the tunnel). Longhorn: add a second
BackupTarget `garage`; move volumes by setting `spec.backupTargetName`,
smallest first, a few per night, each starting a new full chain. The old
`default` target stays attached for restores. Needs free space for the new
chains next to the old ones → requires deleting `docker-host` first (≈3.6 TB
free afterwards) and excluding the junk volumes from backup.

**M4 — Fresh start, delete old data immediately.** Fastest and simplest; no
restore point for ~1-2 weeks for the Longhorn data. Rejected.

### Recommended sequence, with what is at risk and the rollback

| Step | What happens | At risk | Rollback |
|---|---|---|---|
| 0a | Read array LUKS key (keyfile or passphrase, from Arch `/etc/crypttab`), MinIO `minio.env` and version, `mdadm --detail --scan`, `blkid` of md + LUKS, NIC↔VLAN mapping, MACs. Store key + env in nix-secrets; verify the key opens the header (`cryptsetup open --test-passphrase`). | Nothing written. | n/a |
| 0b | **Mandatory gate.** Image the Arch SSD with its filesystems NOT mounted read-write (from the NixOS installer at the start of the visit, or from Arch only after `mount -o remount,ro` of every SSD fs): `dd if=<ssd> bs=4M \| zstd -T0 > /mnt/backup/arch-ssd-<date>.img.zst`, plus `sfdisk -d <ssd>` next to it. Verify before anything wipes the SSD, see "Image verification" below. | ~25 GB of the free space. | delete the image |
| 0c | `docker-host` restic repo: **delete (decided 2026-12-22, execution in progress outside this change**, content check first; at the filesystem level under MinIO if the store is full). | That repo, by decision. | none once deleted |
| 1 | On-site: pull failed SSHD, boot installer, `deploy-from-iso.sh storage01 <ip>` (disko = the existing SA400 only, Arch is wiped), first boot, remote unlock, array auto-opens, `legacy-minio` serves the same endpoint. | Backups pause for the install window (hours); the array only if a disk is misidentified; Arch is gone, so a failed install falls back to the image only. | restore the image onto the SSD (below) |
| 2 | Garage up (secrets added, layout assigned once). Canary bucket: one small CNPG cluster to Garage; test restore into a scratch cluster. Then the remaining CNPG clusters. | That cluster's new WAL chain. | flip `endpointURL` back to MinIO |
| 3 | Longhorn: BackupTarget `garage`, canary volume, test restore, then a few volumes per night (respecting the tunnel and the night qbittorrent window). | Per volume: gap between last old backup and first complete new one; old remains restorable. | set `backupTargetName: default` |
| 4 | After each CNPG cluster's retention window and each volume's first full new chain + test restore: delete the old bucket / backupvolume. Finally disable `legacy-minio`, delete `/mnt/backup/minio`. | Old history, by design. | none after delete — gate on the test restore |
| 5 | Optionally move Garage to port 9000 + `backup.h4xx.io` so client configs read naturally again. | brief endpoint flap | revert |

### Image verification (gate for step 1, decision 4)

The disko phase does not start until all of these pass and are written down:

1. Checksum: `sha256sum <ssd>` and `zstd -dc arch-ssd-<date>.img.zst |
   sha256sum` match (both taken with the SSD not mounted rw, so the device
   does not change between the two reads). Store the hash next to the image.
2. Integrity: `zstd -t arch-ssd-<date>.img.zst`.
3. Loop-mount test: decompress to a sparse raw file on the array (`zstd -d
   --sparse`, ~240 GB apparent, only the used blocks allocated), `losetup
   --read-only -P`, then mount the ESP and the root partition read-only (via
   `cryptsetup open --readonly` first if Arch root turns out to be encrypted)
   and check `/etc/os-release`, `/etc/fstab`, `/etc/crypttab`, the kernel +
   initramfs in `/boot`. Then unmount, detach, delete the raw file; keep the
   `.zst` + hash + `sfdisk` dump.
4. Copy the `.zst` + hash off the box (tux or the NAS) as well, so a rollback
   does not depend on the array assembling.

### Rollback without a spare SSD (decision 4)

What it costs: console access (network KVM or a second visit; the box cannot
be booted into an installer remotely otherwise), an installer USB, assembling
the array read-only and `zstd -dc image | dd of=<ssd>` (~240 GB sequential, on
the order of an hour), so several hours of backup downtime in total. The Arch
that comes back is frozen at image time (SSH still broken, same wedges). MinIO
data on the array is unaffected, because Arch's MinIO uses the array, but
anything Garage wrote there is ignored by Arch. Without a verified image there
is no rollback; NixOS itself is reproducible from git and needs none.

### Garage metadata on the existing SA400

The draft's case for a new SSD was that the 240 GB Kingston SA400 is DRAM-less
(and has run since 2025) yet will hold Garage's LMDB metadata. That risk stays.
Mitigations already in the draft (`modules/features/homelab/backup-target/nixos.nix`):
`metadataFsync = true` → `metadata_fsync` (a crash cannot leave a torn LMDB
that has no peer to heal from), `metadataSnapshotInterval = "24h"` →
`metadata_auto_snapshot_interval` (two newest snapshots kept), `dataFsync =
true`. The host adds `smartd` self-tests and the smartctl exporter on the SSD.
Not mitigated: Garage writes those snapshots into the metadata dir on the same
SSD, so SSD death loses metadata and snapshots together, and the data blocks on
the array cannot be reassembled without metadata. Phase 5 task: copy the newest
snapshot to the array daily (or point Garage's snapshot directory there, if the
2.6 config supports it — unverified). Replacing the SSD later is a disko
reinstall plus a metadata restore from that copy; Garage's random write
pattern also makes a SMART wear/reallocation alert on this disk worth adding.

## 3. Remote install plan (at most one on-site visit)

Today SSH fails during key exchange and `sudo` needs a password, so a
kexec-based install from the running Arch is not available without first
fixing SSH — which also needs console access. Plan the visit as the install:

1. Before the visit: steps 0a/0b need a working shell on the box. If SSH stays
   broken, 0a/0b happen at the start of the visit from the installer: assemble
   the array (`mdadm --assemble --readonly` for 0a; read-write only for the
   image write in 0b), Arch SSD unmounted. The image verification gate (§2)
   must pass before `deploy-from-iso.sh` runs, so budget visit time for it, or
   leave the installer + KVM running and do 0b/verification remotely.
2. On site: remove the failed SSHD (`W770473H`), check BIOS boot mode (UEFI
   expected: Arch has a vfat `/boot`), boot the NixOS installer from USB, plug
   in a network KVM if available, confirm the network, leave.
3. Remotely: `scripts/homelab/probe-installer.sh` (facter report), confirm
   the by-id names, run `deploy-from-iso.sh` with `--luks-secret`, unlock,
   verify.
4. If anything fails after the visit, the KVM (or a second visit) is the
   fallback; the verified Arch SSD image, written back onto the same SSD, is
   the only way back (no spare SSD).

Intel AMT on the TS130's C206 platform might allow remote KVM; unverified.

## 4. Unlock

- Root (SSD, LUKS): initrd SSH on port 2222 via `homelab.initrdSsh`, unlocked
  with `scripts/homelab/unlock.sh storage01` from tux (`unlock-storage01` SSH
  entry, mgmt address). Passphrase in nix-secrets
  `secrets/profiles/personal/shared/luks/storage01.txt` (created by the deploy
  flow, not by this change).
- Array (md → LUKS): opened in stage 2 by `backup-target-volume.service` with
  the sops secret `luks/storage01-array.txt`. No prompt. The existing key is
  reused; adding a new keyslot is optional and NOT part of the first boot.
- Alternative for unattended reboots: Clevis/Tang (`boot.initrd.clevis`) with a
  Tang server in the cluster. Not chosen: it couples the backup box's boot to
  the cluster being up — exactly the dependency to avoid.

## 5. Decisions

Decided by the owner on 2026-12-22:

1. **Object store:** Garage, single node (§1).
2. **`docker-host` restic repo (2.67 TB):** delete. Approved; execution in
   progress outside this change, with a content check first.
3. **Longhorn history:** fresh chains (M3).
4. **New boot SSD:** no. The existing SA400 is reinstalled in place; the
   verified image is the rollback (§2) and the metadata-on-SA400 risk is
   tracked in §2 "Garage metadata on the existing SA400".
5. **Junk exclusions + retention, before the Longhorn move:** done now in
   flux-apps (`apps/longhorn-recurringjobs/`): `jellyfin-transcode-cache`,
   `hydra-nix-store`, `nix-remote-builder-nix-store` no longer backed up,
   `retain` 14 → 7.

Still open (draft defaults apply until decided):

- **Watchdog reboot on wedge:** off (draft default: a reboot leaves the box
  locked at initrd, which is no better than wedged) vs. hardware watchdog via
  `systemd.settings.Manager.RuntimeWatchdogSec`.
- **Network addressing:** DHCP with static leases (draft default, matches the
  other homelab hosts) vs. static addresses in nix.

## 6. Verified vs. assumed

Verified (2026-12-22):
- nixpkgs 26.05 `services.garage` options and behaviour (DynamicUser,
  `package` without default); `garage_2` = 2.6.0, `garage` = 1.3.1.
- nixpkgs `minio` = RELEASE.2025-10-15, marked insecure/abandoned (eval error
  text lists the CVEs).
- nixpkgs `prometheus-smartctl-exporter` = 0.14.0; kernel 6.18.68.
- Garage docs: rf=1 test-only; LMDB default + corruption caveat; fsync
  defaults false; `*_file` secret options; S3 compatibility gaps (no
  versioning/object lock/policies).
- Generated `garage.toml` runs: a local Garage 2.6.0 with the module's config
  served boto3 1.42 (default checksums on) PUT/multipart/list/get/delete, and
  `barman-cloud-wal-archive`/`-wal-restore` 3.20.1 round-tripped a 16 MiB WAL.
- Cluster: Longhorn v1.13.1, one BackupTarget `default` at
  `s3://homelab-longhorn-backups@us-east-1/`; `Volume.spec.backupTargetName`
  exists; CNPG clusters use the in-tree `barmanObjectStore` at
  `http://backup.h4xx.io:9000` (Barman Cloud plugin not installed).
- In-cluster Garage v2.5.0, 85-142 MiB RSS per node.

Assumed / unverified:
- Longhorn backupstore against Garage (only a community report).
- barman-cloud *base backups* via CNPG against Garage (only WAL tested; the
  CNPG docs' `AWS_REQUEST_CHECKSUM_CALCULATION=when_required` workaround is
  the fallback if checksum errors appear).
- All box facts (from metrics, not from a shell); NIC↔VLAN mapping; UEFI;
  by-id model strings; md/LUKS UUIDs; how the array key is stored on Arch;
  the MinIO version on the box being ≤ RELEASE.2025-10-15.
- `stripe_cache_size` and fsync costs on this array — to be measured.
- Throughput of a local MinIO→Garage copy (M2).
