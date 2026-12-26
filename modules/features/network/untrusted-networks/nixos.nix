{
  config,
  lib,
  pkgs,
  ...
}:

# Drops every connection opened from outside while the machine sits on a
# network named here, whatever the regular firewall allows (SSH, Steam, mDNS,
# ping, published container ports). The NixOS firewall opens ports per
# interface, and a laptop uses the same interface at home and at a congress,
# so the decision has to follow the network instead: by NetworkManager
# connection name (the SSID for WiFi) or by the DNS domain DHCP hands out,
# which is the only thing that identifies a wired network.
let
  cfg = config.lukasf.untrustedNetworks;

  sync = pkgs.writeShellApplication {
    name = "untrusted-net-sync";
    runtimeInputs = [
      pkgs.iptables
      pkgs.networkmanager
      pkgs.gnugrep
      pkgs.coreutils
    ];
    text = builtins.readFile ./sync.sh;
  };
in
{
  options.lukasf.untrustedNetworks = {
    enable = lib.mkEnableOption "dropping all incoming connections on untrusted networks";

    connections = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [ ];
      example = [ "40C3" ];
      description = "NetworkManager connection names (SSIDs for WiFi) to treat as untrusted.";
    };

    domains = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [ ];
      example = [ "congress.ccc.de" ];
      description = ''
        DNS domains from DHCP that mark a network as untrusted. Covers wired
        connections, whose profile applies to any cable plugged in.
      '';
    };
  };

  config = lib.mkIf cfg.enable {
    assertions = [
      {
        assertion = config.networking.networkmanager.enable;
        message = "lukasf.untrustedNetworks reads the active networks from NetworkManager.";
      }
      {
        assertion = !config.networking.nftables.enable;
        message = "lukasf.untrustedNetworks manages an iptables chain; it has no nftables variant.";
      }
    ];

    systemd.services.untrusted-net-sync = {
      description = "Drop incoming connections on untrusted networks";
      after = [
        "firewall.service"
        "NetworkManager.service"
      ];
      wantedBy = [ "multi-user.target" ];
      environment = {
        UNTRUSTED_CONNECTIONS = lib.concatStringsSep "\n" cfg.connections;
        UNTRUSTED_DOMAINS = lib.concatStringsSep "\n" cfg.domains;
      };
      serviceConfig = {
        Type = "oneshot";
        ExecStart = lib.getExe sync;
      };
    };

    # Every change of network re-runs the sync. Restart rather than start: the
    # oneshot is inactive between runs either way, and a run that is still in
    # flight must not swallow the newer event.
    networking.networkmanager.dispatcherScripts = [
      {
        type = "basic";
        source = pkgs.writeShellScript "untrusted-net-dispatch" ''
          case "$2" in
            up | down | dhcp4-change | dhcp6-change)
              ${lib.getExe' pkgs.systemd "systemctl"} restart --no-block untrusted-net-sync.service
              ;;
          esac
        '';
      }
    ];
  };
}
