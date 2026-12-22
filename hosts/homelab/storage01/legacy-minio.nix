# TRANSITIONAL: serve the existing MinIO data set from NixOS so every client
# (CNPG barman, Longhorn, restic) keeps working unchanged at
# http://backup.h4xx.io:9000 the moment the box comes back on NixOS, before a
# single byte has moved to Garage. Delete this file once the last bucket is
# migrated (see openspec/changes/storage01-nixos-backup-target).
#
# It reproduces the old `backup-recovery-temp` docker container exactly:
#   - data dir /mnt/backup/minio/data, seen by MinIO as /mnt/data (BindPaths),
#     because MINIO_VOLUMES=/mnt/data inside the env file;
#   - config + root credentials from the env file ON THE ARRAY
#     (/mnt/backup/minio/minio.env) — no new secret is created, nothing moves
#     into nix-secrets until MinIO is retired;
#   - GOMEMLIMIT=5GiB, the fix for the 2026 OOM loop.
# It runs as root like the container did: the data tree is root-owned and a
# recursive chown of ~2 M objects on this array would take many hours.
#
# Uses the nixpkgs source build (RELEASE.2025-10-15), not a container image:
# MinIO withdrew its public images. TO CONFIRM before cutover: the release the
# old container ran is not NEWER than this one (MinIO does not promise to read
# a data set written by a newer release).
{
  config,
  lib,
  pkgs,
  ...
}:

let
  cfg = config.storage01.legacyMinio;
  mountPoint = config.homelab.backupTarget.volume.mountPoint;
in
{
  options.storage01.legacyMinio = {
    enable = lib.mkEnableOption "the transitional MinIO serving the pre-NixOS backup data set";
    package = lib.mkPackageOption pkgs "minio" { };
  };

  config = lib.mkIf cfg.enable {
    # nixpkgs marks MinIO insecure: upstream abandoned it, and the open CVEs
    # include unauthenticated object writes (CVE-2026-40344, CVE-2026-41145).
    # The Arch box already runs an older, equally affected MinIO; this bridge
    # changes nothing there, but it is a reason to keep phase 1 SHORT.
    nixpkgs.config.permittedInsecurePackages = [ cfg.package.name ];

    systemd.services.legacy-minio = {
      description = "Legacy MinIO (pre-NixOS backup data set, transitional)";
      after = [
        "network-online.target"
        "backup-target-volume.service"
      ];
      wants = [ "network-online.target" ];
      requires = [ "backup-target-volume.service" ];
      wantedBy = [ "multi-user.target" ];
      unitConfig = {
        ConditionPathIsMountPoint = mountPoint;
        ConditionPathExists = "${mountPoint}/minio/minio.env";
      };
      environment = {
        MINIO_CONFIG_ENV_FILE = "${mountPoint}/minio/minio.env";
        GOMEMLIMIT = "5GiB";
      };
      serviceConfig = {
        ExecStart = "${lib.getExe cfg.package} server --address :9000 --console-address :9001";
        BindPaths = [ "${mountPoint}/minio/data:/mnt/data" ];
        MemoryMax = "8G";
        Restart = "on-failure";
        RestartSec = "30s";
        LimitNOFILE = 65536;
        ProtectSystem = "full";
        ProtectHome = true;
        PrivateTmp = true;
        NoNewPrivileges = true;
      };
    };

    networking.firewall.allowedTCPPorts = [
      9000
      9001
    ];
  };
}
