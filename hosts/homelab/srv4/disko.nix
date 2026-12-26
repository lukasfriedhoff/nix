{ lib, ... }:

let
  hostName = "srv4";
  homelabDisks = import ../../../resources/homelab/disks.nix;
  longhornDiskEntries = lib.filterAttrs (
    _: v: v.host == hostName && v.purpose == "longhorn"
  ) homelabDisks;
  # Sorted by id, so disks 1-4 are the SATA SSDs (ata-…) and 5-8 the NVMe
  # drives (nvme-…). The longhornDisks module derives the same numbering.
  longhornDiskIds = builtins.attrNames longhornDiskEntries;
  longhornDiskIndex = lib.listToAttrs (
    lib.imap0 (idx: diskId: {
      name = diskId;
      value = idx + 1;
    }) longhornDiskIds
  );
  longhornLuksKeyFiles = lib.unique (
    map (diskId: longhornDiskEntries.${diskId}.luksKeyFile or null) longhornDiskIds
  );
  longhornPasswordFiles = lib.unique (
    map (diskId: longhornDiskEntries.${diskId}.luksPasswordFile or null) longhornDiskIds
  );
in
{
  assertions = [
    {
      assertion = lib.length longhornDiskIds == 8;
      message = "srv4 disko: expected eight Longhorn disks in resources/homelab/disks.nix.";
    }
    {
      assertion = lib.length longhornLuksKeyFiles == 1 && lib.head longhornLuksKeyFiles != null;
      message = "srv4 disko: longhorn disks must define exactly one shared luksKeyFile in resources/homelab/disks.nix.";
    }
    {
      assertion = lib.length longhornPasswordFiles == 1 && lib.head longhornPasswordFiles != null;
      message = "srv4 disko: longhorn disks must define exactly one shared luksPasswordFile in resources/homelab/disks.nix.";
    }
  ];

  disko.devices.disk = {
    main = {
      type = "disk";
      device = "/dev/disk/by-id/ata-SAMSUNG_SSD_PM830_2.5__7mm_256GB_S0TZNSAC530949";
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
          # No swap partition: a k8s node runs without swap.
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
  // lib.genAttrs longhornDiskIds (diskId: {
    type = "disk";
    device = "/dev/disk/by-id/${diskId}";
    content = {
      type = "gpt";
      partitions.data = {
        size = "100%";
        content = {
          type = "luks";
          name = "cryptlonghorn${toString longhornDiskIndex.${diskId}}";
          passwordFile = lib.head longhornPasswordFiles;
          settings.allowDiscards = true;
          content = {
            type = "filesystem";
            format = "ext4";
            mountpoint = "/var/lib/longhorn-disk${toString longhornDiskIndex.${diskId}}";
            mountOptions = [
              "defaults"
              "nofail"
              "discard"
            ];
            extraArgs = [
              "-L"
              "longhorn-disk${toString longhornDiskIndex.${diskId}}"
            ];
          };
        };
      };
    };
  });
}
