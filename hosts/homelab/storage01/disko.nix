# storage01 disk layout: the boot SSD ONLY.
#
# The md RAID6 backup array (8 x 1 TB SSHD + spare, LUKS, xfs, ~5 TB of
# backups) is NOT declared here on purpose. disko formats every disk it
# knows about, and `nixos-anywhere`/`deploy-from-iso.sh` run the disko phase,
# so listing the array would destroy the only copy of every homelab backup.
# The array is imported untouched by mdadm and unlocked/mounted in stage 2 by
# homelab.backupTarget.volume (see configuration.nix).
#
# Before running the disko phase, confirm on the installer that this by-id
# name is the 240 GB Kingston SA400 and nothing else:
#   ls -l /dev/disk/by-id/ | grep -v part
#   lsblk -o NAME,SIZE,MODEL,SERIAL,TYPE,FSTYPE
_: {
  disko.devices.disk.main = {
    type = "disk";
    # TO CONFIRM at install time (model string as udev renders it).
    device = "/dev/disk/by-id/ata-KINGSTON_SA400S37240G_50026B7380548352";
    content = {
      type = "gpt";
      partitions = {
        boot = {
          priority = 1;
          size = "1G";
          type = "EF00";
          content = {
            type = "filesystem";
            format = "vfat";
            mountpoint = "/boot";
            extraArgs = [
              "-n"
              "EFI"
            ];
          };
        };
        # 16 GiB on a 15.5 GiB box: MinIO died by host OOM with no swap in
        # 2026, and Garage plus a metadata snapshot must never OOM-kill
        # mid-write. Random-key encrypted: swap can hold S3 secrets.
        swap = {
          size = "16G";
          content = {
            type = "swap";
            randomEncryption = true;
            discardPolicy = "both";
          };
        };
        # Root also holds the Garage metadata (/var/lib/garage/meta): it is
        # latency-bound and must stay off the spinning array.
        root = {
          size = "100%";
          content = {
            type = "luks";
            name = "cryptroot";
            passwordFile = "/tmp/luks.key";
            settings.allowDiscards = true;
            content = {
              type = "filesystem";
              format = "ext4";
              mountpoint = "/";
            };
          };
        };
      };
    };
  };
}
