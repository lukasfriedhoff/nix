# storage01 — the homelab's backup target (kiosk site, reached from the
# cluster over the site-to-site WireGuard tunnel).
#
# Plain NixOS host, NOT a k3s node: backups must not share fate with the
# cluster they protect. Lenovo ThinkServer TS130, 15.5 GiB RAM, 240 GB SATA
# SSD for the OS + Garage metadata, md RAID6 (8 x 1 TB 2.5" SSHD + 1 spare)
# under LUKS + xfs for the data.
#
# DRAFT, not installed yet. Everything marked TO CONFIRM must be read off the
# box (installer shell) before the first deploy. Plan and order of
# operations: openspec/changes/storage01-nixos-backup-target/.
{
  config,
  secrets,
  inputs,
  lib,
  ...
}:

let
  hostName = "storage01";

  # TO CONFIRM: `blkid /dev/md127` (or /dev/md0) on the installer, the
  # crypto_LUKS UUID of the assembled array. Null keeps the unlock unit, the
  # legacy MinIO and Garage off — nothing touches the array until it is set.
  arrayLuksUuid = null;

  # TO CONFIRM: `mdadm --detail --scan` on the installer. Null falls back to
  # incremental auto-assembly of every array found (AUTO +all), which is what
  # the Arch install relies on today.
  arrayMdadmLine = null;

  arrayKeySecret = "${secrets.profileShared}/luks/storage01-array.txt";
  garageRpcSecret = "${secrets.primary}/garage/rpc-secret.txt";
  garageAdminSecret = "${secrets.primary}/garage/admin-token.txt";
  hasArrayKey = builtins.pathExists arrayKeySecret;
  hasGarageSecrets = builtins.pathExists garageRpcSecret && builtins.pathExists garageAdminSecret;
  arrayReady = arrayLuksUuid != null && hasArrayKey;
  garageReady = arrayReady && hasGarageSecrets;
in
{
  imports = [
    inputs.disko.nixosModules.disko
    ../../common/default.nix
    ../common.nix
    ./hardware-configuration.nix
    ./disko.nix
    ./legacy-minio.nix
  ];

  networking.hostName = hostName;
  shared.network.domain = "lab.h4xx.io";

  warnings =
    lib.optional (!arrayReady)
      "storage01: backup array not configured (arrayLuksUuid unset or nix-secrets luks/storage01-array.txt missing); array, legacy MinIO and Garage stay off."
    ++
      lib.optional (arrayReady && !hasGarageSecrets)
        "storage01: Garage secrets missing in nix-secrets (garage/rpc-secret.txt, garage/admin-token.txt); Garage stays off.";

  # ---------------------------------------------------------------------------
  # Access, boot and unlock
  # ---------------------------------------------------------------------------
  homelab.personalServer = {
    enable = true;
    managementPubKey = null;
    usePasswordAuth = false;
  };

  # Today's working storage01 key (~/.ssh/personal/storage01, sops
  # ssh/storage01.priv). Swap for a per-host storage01-personal-mgmt key if
  # one is generated with scripts/servers/create-management-key.sh.
  users.users.root.openssh.authorizedKeys.keyFiles = [ ./initrd-authorized.pub ];
  users.users.nixos.openssh.authorizedKeys.keyFiles = [ ./initrd-authorized.pub ];

  boot.loader.systemd-boot.enable = true;
  boot.loader.efi.canTouchEfiVariables = true;

  # Root (SSD) is unlocked remotely: scripts/homelab/unlock.sh storage01.
  homelab.initrdSsh = {
    enable = true;
    authorizedKeyFile = ./initrd-authorized.pub;
  };
  boot.initrd.network.udhcpc.enable = true;
  boot.initrd.network.udhcpc.extraArgs = [
    "-t"
    "20"
    "-T"
    "3"
    "-x"
    "hostname:${hostName}"
  ];
  # Both NICs are Intel (TS130 onboard 82579LM + an Intel add-in card, MAC
  # prefix 00:1b:21) — TO CONFIRM with facter. Load e1000e in initrd so the
  # unlock SSH has a link.
  boot.initrd.availableKernelModules = lib.mkAfter [ "e1000e" ];
  boot.initrd.kernelModules = [ "e1000e" ];

  # Only cryptroot is opened in initrd; the array is opened in stage 2 from a
  # sops key so a reboot needs exactly one remote unlock.
  boot.initrd.luks.devices = lib.mkForce {
    cryptroot = {
      device = "/dev/disk/by-partlabel/disk-main-root";
      allowDiscards = true;
    };
  };

  # ---------------------------------------------------------------------------
  # Network: DHCP on both NICs (static leases on the kiosk RB5009):
  # mgmt VLAN 30 -> 10.1.30.15, storage VLAN 40 -> 10.1.40.244
  # (backup.h4xx.io, the address Alloy scrapes). TO CONFIRM which NIC carries
  # which VLAN and that both leases are static.
  # ---------------------------------------------------------------------------
  networking.extraHosts = ''
    10.1.30.15 storage01 storage01.lab.h4xx.io
  '';

  # ---------------------------------------------------------------------------
  # Backup array (md RAID6 -> LUKS -> xfs), imported, never formatted.
  # ---------------------------------------------------------------------------
  boot.swraid = {
    enable = true;
    mdadmConf = ''
      ${if arrayMdadmLine != null then arrayMdadmLine else "AUTO +all"}
      MAILADDR root
    '';
  };

  services.udev.extraRules = ''
    # RAID6 small-write performance: the default 256-page stripe cache makes
    # every sub-stripe write a read-modify-write. 4096 pages x 9 members
    # = ~144 MiB of RAM. TO MEASURE before/after with fio on the installer.
    ACTION=="add|change", SUBSYSTEM=="block", KERNEL=="md*", ATTR{md/stripe_cache_size}="4096"

    # The SMART-FAILED SSHD (serial W770473H, not an array member) stalled
    # the SATA bus in 2026 and took MinIO's drive offline. Arch only ever
    # detached it at runtime; detach it on every boot until it is pulled.
    ACTION=="add", SUBSYSTEM=="block", ENV{DEVTYPE}=="disk", ENV{ID_SERIAL_SHORT}=="W770473H", RUN+="/bin/sh -c 'echo 1 > /sys/block/%k/device/delete'"
  '';

  # The box wedges under I/O (load 19, ~14 % iowait, exporter unreachable for
  # hours): cap dirty pages so one burst cannot queue minutes of writeback on
  # a ~4 MB/s small-write array.
  boot.kernel.sysctl = {
    "vm.dirty_background_bytes" = 268435456;
    "vm.dirty_bytes" = 1073741824;
  };

  sops.secrets."storage01-array-luks-key" = lib.mkIf arrayReady {
    sopsFile = arrayKeySecret;
    format = "binary";
    mode = "0400";
    owner = "root";
  };

  # ---------------------------------------------------------------------------
  # Object stores
  # ---------------------------------------------------------------------------
  # Phase 1: the old MinIO data set, served unchanged at :9000.
  storage01.legacyMinio.enable = arrayReady;

  # Phase 2: Garage alongside, single node, data on the array, meta on SSD.
  homelab.backupTarget = {
    enable = garageReady;
    openFirewall = true;
    volume = {
      enable = arrayReady;
      device = "/dev/disk/by-uuid/${toString arrayLuksUuid}";
      mapperName = "raid-backups";
      mountPoint = "/mnt/backup";
      fsType = "xfs";
      keyFile = config.sops.secrets."storage01-array-luks-key".path or null;
    };
    dataDir = "/mnt/backup/garage/data";
    metadataDir = "/var/lib/garage/meta";
    capacity = "5T";
    rpcSecretFile = config.sops.secrets."garage-rpc-secret".path or null;
    adminTokenFile = config.sops.secrets."garage-admin-token".path or null;
  };

  sops.secrets."garage-rpc-secret" = lib.mkIf garageReady {
    sopsFile = garageRpcSecret;
    format = "binary";
    mode = "0400";
    owner = "garage";
  };
  sops.secrets."garage-admin-token" = lib.mkIf garageReady {
    sopsFile = garageAdminSecret;
    format = "binary";
    mode = "0400";
    owner = "garage";
  };

  # ---------------------------------------------------------------------------
  # Monitoring: same ports and job names the Alloy static scrape
  # `storage01_host` already uses (10.1.40.244:9100 / :9633), so dashboards
  # and the storage01-backup-host + SMART alerts survive the reinstall.
  # ---------------------------------------------------------------------------
  services.prometheus.exporters.node = {
    enable = true;
    openFirewall = true;
    enabledCollectors = [
      "systemd"
      "mdadm"
    ];
  };
  services.prometheus.exporters.smartctl = {
    enable = true;
    openFirewall = true;
    # One smartctl per device, serially: give 10 disks room.
    maxInterval = "120s";
  };
  # smartd for scheduled self-tests only (alerting is the exporter's job).
  # Short tests, staggered by the default scheduler; no long tests — a long
  # test on all members at once would starve the array for hours.
  services.smartd = {
    enable = true;
    autodetect = true;
    defaults.autodetected = "-a -o on -S on -s (S/../../7/03)";
    notifications = {
      mail.enable = false;
      wall.enable = false;
    };
  };

  # ---------------------------------------------------------------------------
  # Users (same pattern as srv8/srv9)
  # ---------------------------------------------------------------------------
  users.groups.sudo = { };
  sops.secrets."login-password-hash" = {
    sopsFile = "${secrets.profileShared}/login-password-hash.txt";
    format = "binary";
    neededForUsers = true;
  };
  users.users.lukasf = {
    isNormalUser = true;
    group = "users";
    extraGroups = [
      "sudo"
      "wheel"
    ];
    hashedPasswordFile = config.sops.secrets."login-password-hash".path;
    openssh.authorizedKeys.keyFiles = [ ./initrd-authorized.pub ];
  };
  users.users.root = {
    initialHashedPassword = lib.mkForce null;
    hashedPasswordFile = config.sops.secrets."login-password-hash".path;
  };
}
