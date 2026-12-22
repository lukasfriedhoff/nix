{
  config,
  lib,
  pkgs,
  ...
}:

# Standalone S3 backup target: an encrypted data volume (LUKS over whatever
# block device the host has, e.g. an md RAID) plus a Garage node on top of it.
#
# Deliberately NOT part of the k3s cluster: a backup target must not share
# fate with what it backs up. The in-cluster Garage (namespace object-storage)
# is a separate cluster with its own rpc secret; never join the two.

let
  cfg = config.homelab.backupTarget;
  vol = cfg.volume;
  inherit (lib)
    mkEnableOption
    mkIf
    mkMerge
    mkOption
    mkPackageOption
    optional
    optionals
    types
    ;

  unlockUnit = "backup-target-volume";
  volumeUnits = optionals vol.enable [ "${unlockUnit}.service" ];
  dataPaths = if lib.isList cfg.dataDir then map (d: d.path) cfg.dataDir else [ cfg.dataDir ];
in
{
  options.homelab.backupTarget = {
    enable = mkEnableOption "Garage S3 backup target on a dedicated host";

    package = mkPackageOption pkgs "garage_2" { };

    openFirewall = mkEnableOption "the S3 API and admin/metrics ports in the firewall (RPC only when rpcPublicAddr is set)";

    volume = {
      enable = mkEnableOption "stage-2 LUKS unlock and mount of the backup data volume";

      device = mkOption {
        type = types.str;
        example = "/dev/disk/by-uuid/00000000-0000-0000-0000-000000000000";
        description = ''
          LUKS block device holding the data filesystem. Use a stable path
          (the LUKS header UUID) — md device numbers change between distros.
        '';
      };

      mapperName = mkOption {
        type = types.str;
        default = "backup-data";
        description = "dm-crypt mapping name (/dev/mapper/<name>).";
      };

      mountPoint = mkOption {
        type = types.str;
        default = "/mnt/backup";
        description = "Where the decrypted filesystem is mounted.";
      };

      fsType = mkOption {
        type = types.str;
        default = "xfs";
        description = "Filesystem on the decrypted device (mounted as-is, never formatted).";
      };

      mountOptions = mkOption {
        type = types.listOf types.str;
        default = [ "noatime" ];
        description = "Mount options for the data filesystem.";
      };

      keyFile = mkOption {
        type = types.nullOr types.str;
        default = null;
        example = lib.literalExpression ''config.sops.secrets."backup-volume-luks-key".path'';
        description = ''
          Runtime path of the LUKS passphrase/key file (typically a sops-nix
          secret). CR/LF are stripped before it is fed to cryptsetup, matching
          how deploy-from-iso.sh and new-host.sh write passphrases.
        '';
      };
    };

    metadataDir = mkOption {
      type = types.str;
      default = "/var/lib/garage/meta";
      description = "Garage metadata directory. Put it on SSD; it is small but latency-bound.";
    };

    dataDir = mkOption {
      type = with types; either str (listOf attrs);
      default = "/mnt/backup/garage/data";
      description = ''
        Garage data directory (or a list of `{ path; capacity; }` tables, see
        the Garage `data_dir` reference).
      '';
    };

    capacity = mkOption {
      type = types.nullOr types.str;
      default = null;
      example = "5T";
      description = ''
        Capacity advertised in the cluster layout. Informational for the
        operator: Garage applies it with `garage layout assign -c`, it is not
        a config-file key.
      '';
    };

    replicationFactor = mkOption {
      type = types.ints.positive;
      default = 1;
      description = ''
        Garage replication_factor. 1 means no redundancy inside Garage
        (redundancy comes from the RAID below). Raising it later requires a
        new layout, see the Garage docs; plan a second node before changing it.
      '';
    };

    dbEngine = mkOption {
      type = types.enum [
        "lmdb"
        "sqlite"
      ];
      default = "lmdb";
      description = "Metadata engine. LMDB is the upstream default; keep metadataFsync on with it.";
    };

    metadataFsync = mkOption {
      type = types.bool;
      default = true;
      description = ''
        fsync metadata writes. Upstream default is false; with a single
        replica a torn LMDB after a hard reset has no peer to heal from, so
        this host trades metadata write latency (SSD) for crash safety.
      '';
    };

    dataFsync = mkOption {
      type = types.bool;
      default = true;
      description = ''
        fsync data blocks before acknowledging a PUT. Upstream default is
        false. With replicationFactor = 1 a lost block cannot be resynced from
        a peer, and a backup client would believe the upload succeeded.
      '';
    };

    metadataSnapshotInterval = mkOption {
      type = types.nullOr types.str;
      default = "24h";
      description = "metadata_auto_snapshot_interval (Garage keeps the two newest snapshots).";
    };

    compressionLevel = mkOption {
      type = types.either types.int (types.enum [ "none" ]);
      default = 1;
      description = "zstd level for data blocks (Garage default 1; 'none' disables).";
    };

    s3Region = mkOption {
      type = types.str;
      default = "us-east-1";
      description = ''
        Region Garage answers to. us-east-1 matches the Longhorn backup-target
        URLs (`s3://<bucket>@us-east-1/`) and the boto3 default barman-cloud
        uses, so clients need no region change.
      '';
    };

    s3Port = mkOption {
      type = types.port;
      default = 3900;
      description = "S3 API port.";
    };

    rpcPort = mkOption {
      type = types.port;
      default = 3901;
      description = "Inter-node RPC port.";
    };

    adminPort = mkOption {
      type = types.port;
      default = 3903;
      description = "Admin API port; also serves /metrics.";
    };

    rpcPublicAddr = mkOption {
      type = types.nullOr types.str;
      default = null;
      example = "10.1.40.244:3901";
      description = "Address other Garage nodes reach this one on. Only needed once there is a second node.";
    };

    rpcSecretFile = mkOption {
      type = types.nullOr types.str;
      default = null;
      description = ''
        File holding the 32-byte hex rpc_secret. Garage refuses secret files
        readable by other users, so the sops secret must be owned by the
        garage user with mode 0400.
      '';
    };

    adminTokenFile = mkOption {
      type = types.nullOr types.str;
      default = null;
      description = "File holding the admin API token (guards every admin endpoint).";
    };

    metricsTokenFile = mkOption {
      type = types.nullOr types.str;
      default = null;
      description = ''
        Optional token for /metrics. Leave null when the scraper (Alloy
        static scrape) cannot send an Authorization header, which is the
        case in this homelab.
      '';
    };

    memoryMax = mkOption {
      type = types.nullOr types.str;
      default = "4G";
      description = "systemd MemoryMax for the Garage unit (null for no limit).";
    };

    extraSettings = mkOption {
      inherit ((pkgs.formats.toml { })) type;
      default = { };
      description = "Extra garage.toml settings, merged over the generated ones.";
    };
  };

  config = mkIf cfg.enable (mkMerge [
    {
      assertions = [
        {
          assertion = cfg.rpcSecretFile != null;
          message = "homelab.backupTarget.rpcSecretFile must be set (Garage will not start without an rpc_secret).";
        }
        {
          assertion = !vol.enable || vol.keyFile != null;
          message = "homelab.backupTarget.volume.keyFile must be set when the data volume unlock is enabled.";
        }
      ];

      users.users.garage = {
        isSystemUser = true;
        group = "garage";
        description = "Garage object storage";
      };
      users.groups.garage = { };

      services.garage = {
        enable = true;
        inherit (cfg) package;
        settings = lib.recursiveUpdate (
          {
            metadata_dir = cfg.metadataDir;
            data_dir = cfg.dataDir;
            db_engine = cfg.dbEngine;
            replication_factor = cfg.replicationFactor;
            metadata_fsync = cfg.metadataFsync;
            data_fsync = cfg.dataFsync;
            compression_level = cfg.compressionLevel;
            rpc_bind_addr = "[::]:${toString cfg.rpcPort}";
            rpc_secret_file = cfg.rpcSecretFile;
            s3_api = {
              api_bind_addr = "[::]:${toString cfg.s3Port}";
              s3_region = cfg.s3Region;
            };
            admin = {
              api_bind_addr = "[::]:${toString cfg.adminPort}";
            }
            // lib.optionalAttrs (cfg.adminTokenFile != null) { admin_token_file = cfg.adminTokenFile; }
            // lib.optionalAttrs (cfg.metricsTokenFile != null) { metrics_token_file = cfg.metricsTokenFile; };
          }
          // lib.optionalAttrs (cfg.metadataSnapshotInterval != null) {
            metadata_auto_snapshot_interval = cfg.metadataSnapshotInterval;
          }
          // lib.optionalAttrs (cfg.rpcPublicAddr != null) { rpc_public_addr = cfg.rpcPublicAddr; }
        ) cfg.extraSettings;
      };

      # The nixpkgs unit uses DynamicUser, whose UID is not stable across
      # rebuilds — wrong for a data dir outside /var/lib on a 6 TB array that
      # must never need a recursive chown. Run as a fixed system user instead.
      systemd.services.garage = {
        after = volumeUnits;
        requires = volumeUnits;
        unitConfig = {
          RequiresMountsFor = [ cfg.metadataDir ] ++ dataPaths;
          # Never let Garage write into an empty mountpoint on the root disk
          # because the array failed to unlock.
          ConditionPathIsMountPoint = mkIf vol.enable vol.mountPoint;
        };
        serviceConfig = {
          DynamicUser = lib.mkForce false;
          User = "garage";
          Group = "garage";
          StateDirectory = lib.mkForce "garage";
          StateDirectoryMode = "0700";
          MemoryMax = mkIf (cfg.memoryMax != null) cfg.memoryMax;
          Restart = "on-failure";
          RestartSec = "10s";
        };
      };

      systemd.tmpfiles.rules = [
        "d ${cfg.metadataDir} 0700 garage garage -"
      ]
      ++ map (p: "d ${p} 0700 garage garage -") dataPaths;

      networking.firewall.allowedTCPPorts = mkIf cfg.openFirewall (
        [
          cfg.s3Port
          cfg.adminPort
        ]
        ++ optional (cfg.rpcPublicAddr != null) cfg.rpcPort
      );
    }

    (mkIf vol.enable {
      # Same shape as homelab.longhornDisks: a oneshot in stage 2 after sops
      # has installed the key, so only the root disk needs the initrd prompt.
      systemd.services.${unlockUnit} = {
        description = "Unlock and mount the backup data volume";
        after = [ "systemd-udev-settle.service" ];
        wantedBy = [ "multi-user.target" ];
        # Re-running on every switch would remount under a live Garage.
        restartIfChanged = false;
        path = [
          pkgs.coreutils
          pkgs.cryptsetup
          pkgs.gnugrep
          pkgs.util-linux
          pkgs.xfsprogs
        ];
        serviceConfig = {
          Type = "oneshot";
          RemainAfterExit = true;
        };
        script = ''
          set -euo pipefail
          mapper=${lib.escapeShellArg vol.mapperName}
          mountpoint=${lib.escapeShellArg vol.mountPoint}

          mkdir -p "$mountpoint"
          if ! cryptsetup status "$mapper" 2>/dev/null | grep -q "is active"; then
            test -b ${lib.escapeShellArg vol.device}
            tr -d '\r\n' < ${lib.escapeShellArg vol.keyFile} \
              | cryptsetup open ${lib.escapeShellArg vol.device} "$mapper" --key-file=-
          fi
          test -b "/dev/mapper/$mapper"
          if ! findmnt -rn "$mountpoint" >/dev/null 2>&1; then
            mount -t ${vol.fsType} -o ${lib.concatStringsSep "," vol.mountOptions} \
              "/dev/mapper/$mapper" "$mountpoint"
          fi
        '';
      };
    })
  ]);
}
