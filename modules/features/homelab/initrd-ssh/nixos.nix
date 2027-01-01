{
  config,
  lib,
  ...
}:

let
  cfg = config.homelab.initrdSsh;
  # TEMPORARY: hosts held on 26.05 (nixpkgsHoldHosts) keep their scripted
  # stage 1 until they roll. Remove with the last held host.
  scriptedStage1 = lib.versionOlder lib.trivial.release "26.11";
in
{
  options.homelab.initrdSsh = {
    enable = lib.mkEnableOption "initrd SSH unlock profile for homelab servers";

    authorizedKeyFile = lib.mkOption {
      type = lib.types.nullOr lib.types.path;
      default = null;
      description = "Path to the public SSH key used for initrd unlock and post-boot access.";
    };

    port = lib.mkOption {
      type = lib.types.ints.u16;
      default = 2222;
      description = "SSH port to expose in initrd for remote unlock.";
    };

    interface = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
      example = "eno1";
      description = "Cabled port stage 1 brings up. Null brings up every Ethernet port.";
    };

    address = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
      example = "10.3.30.31/24";
      description = "Static stage 1 address in CIDR notation. Null uses DHCP, identified by the port's MAC.";
    };

    gateway = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
      description = "Default gateway that goes with `address`.";
    };

    hostKeys = lib.mkOption {
      type = lib.types.listOf (lib.types.either lib.types.str lib.types.path);
      default = [ "/etc/ssh/ssh_host_ed25519_key" ];
      description = "Host keys exposed by the initrd SSH server.";
    };

    authorizedUsers = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [
        "root"
        "nixos"
      ];
      description = "User accounts that should trust the initrd unlock key post-boot.";
    };
  };

  config = lib.mkIf cfg.enable (
    lib.mkMerge [
      {
        assertions = [
          {
            assertion = cfg.authorizedKeyFile != null;
            message = "homelab.initrdSsh.authorizedKeyFile must be set when initrd SSH is enabled.";
          }
          {
            assertion = cfg.address == null || (cfg.interface != null && cfg.gateway != null);
            message = "homelab.initrdSsh.address needs interface and gateway.";
          }
        ];
      }
      (lib.mkIf (cfg.authorizedKeyFile != null) (
        let
          authorizedKey = builtins.readFile cfg.authorizedKeyFile;
        in
        {
          boot.initrd.systemd =
            if scriptedStage1 then
              { enable = lib.mkDefault false; }
            else
              {
                # One explicit unit instead of the ones NixOS derives from
                # networking.interfaces: those describe the stage 2 bridges and
                # VLANs, none of which exist while the disk is still locked.
                network = {
                  netdevs = lib.mkForce { };
                  networks = lib.mkForce {
                    "10-unlock" = {
                      matchConfig =
                        if cfg.interface != null then
                          { Name = cfg.interface; }
                        else
                          {
                            Type = "ether";
                            Kind = "!*";
                          };
                      networkConfig = {
                        # Drop the address before stage 2 enslaves the port.
                        KeepConfiguration = false;
                        IPv6AcceptRA = false;
                      }
                      // (
                        if cfg.address != null then
                          {
                            Address = cfg.address;
                            Gateway = cfg.gateway;
                          }
                        else
                          { DHCP = "ipv4"; }
                      );
                      # The router's reservations match option 61 as 01 + MAC;
                      # networkd would send a DUID by default.
                      dhcpV4Config = lib.mkIf (cfg.address == null) {
                        ClientIdentifier = "mac";
                        Hostname = config.networking.hostName;
                      };
                    };
                  };
                };
              };

          boot.initrd.network = {
            enable = true;
            flushBeforeStage2 = true;
            ssh = {
              enable = true;
              inherit (cfg) port;
              authorizedKeys = [ authorizedKey ];
              inherit (cfg) hostKeys;
            };
          };

          users.users = lib.genAttrs cfg.authorizedUsers (_: {
            openssh.authorizedKeys.keys = lib.mkAfter [ authorizedKey ];
          });
        }
      ))
    ]
  );
}
