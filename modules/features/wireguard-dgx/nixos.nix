{
  config,
  lib,
  pkgs,
  secrets ? { },
  ...
}:

# WireGuard client into the network the DGX Spark sits on. The peer is run
# by a third party, not by the homelab, and routes only the Spark itself.
#
# One key pair for every desktop (secrets in nix-secrets common/shared/
# wireguard-dgx): the peer roams to whichever machine handshook last, so
# only one desktop can use the tunnel at a time. No persistent keepalive
# for the same reason: an idle desktop must not keep pulling the peer's
# endpoint away from the one in use. A key per host would lift both limits.
let
  cfg = config.lukasf.wireguard.dgx;
  iface = "wg-dgx";
  secretsDir = "/var/lib/sops-nix/wireguard-dgx";
  sharedRoot = secrets.shared or null;
  secretFile = name: if sharedRoot == null then null else "${sharedRoot}/wireguard-dgx/${name}";
  wg = lib.getExe' pkgs.wireguard-tools "wg";
  peerUnit = "wireguard-${iface}-peer-site";

  # The endpoint lives in nix-secrets (no third-party address in this
  # repo), so it is set at runtime; running it again re-resolves the name.
  setEndpoint = pkgs.writeShellScript "wg-dgx-endpoint" ''
    set -eu
    ep=$(${pkgs.coreutils}/bin/tr -d '[:space:]' < ${config.sops.secrets."wireguard-dgx-endpoint".path})
    exec ${wg} set ${iface} peer ${lib.escapeShellArg cfg.peerPublicKey} endpoint "$ep"
  '';
in
{
  options.lukasf.wireguard.dgx = {
    enable = lib.mkEnableOption "the WireGuard tunnel to the DGX Spark's network";

    address = lib.mkOption {
      type = lib.types.str;
      default = "10.0.0.7/32";
      description = "Tunnel address of this client.";
    };

    peerPublicKey = lib.mkOption {
      type = lib.types.str;
      default = "qcDdeCYdOB5cJbOBTfkjL1lz9s2yqqyI0v6FcYrqa08=";
      description = "Public key of the peer.";
    };

    allowedIPs = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [ "192.168.10.22/32" ];
      description = "Addresses routed through the tunnel (the Spark only).";
    };
  };

  config = lib.mkIf cfg.enable {
    assertions = [
      {
        assertion = sharedRoot != null;
        message = "lukasf.wireguard.dgx needs secrets.shared (nix-secrets common/shared).";
      }
    ];

    sops.secrets =
      lib.mapAttrs'
        (
          name: file:
          lib.nameValuePair "wireguard-dgx-${name}" {
            sopsFile = secretFile file;
            format = "binary";
            owner = "root";
            mode = "0400";
            path = "${secretsDir}/${name}";
          }
        )
        {
          priv = "private-key.priv";
          psk = "preshared-key.txt";
          endpoint = "endpoint.txt";
        };

    systemd.tmpfiles.rules = [ "d ${secretsDir} 0700 root root -" ];

    networking.wireguard.interfaces.${iface} = {
      ips = [ cfg.address ];
      privateKeyFile = config.sops.secrets."wireguard-dgx-priv".path;
      peers = [
        {
          name = "site";
          publicKey = cfg.peerPublicKey;
          presharedKeyFile = config.sops.secrets."wireguard-dgx-psk".path;
          inherit (cfg) allowedIPs;
        }
      ];
    };

    # Sets the endpoint once the peer exists, and again every 5 minutes so
    # a changed DNS record is picked up.
    systemd.services."${iface}-endpoint" = {
      description = "Set the endpoint of the ${iface} peer";
      after = [
        "${peerUnit}.service"
        "network-online.target"
      ];
      wants = [ "network-online.target" ];
      # Requisite, not Requires: the timer must not bring a tunnel back up
      # that was stopped on purpose.
      requisite = [ "${peerUnit}.service" ];
      partOf = [ "${peerUnit}.service" ];
      wantedBy = [ "${peerUnit}.service" ];
      serviceConfig = {
        Type = "oneshot";
        ExecStart = setEndpoint;
        # DNS may not be up yet right after boot or resume.
        Restart = "on-failure";
        RestartSec = 10;
      };
      startLimitIntervalSec = 0;
    };
    systemd.timers."${iface}-endpoint" = {
      wantedBy = [ "timers.target" ];
      timerConfig = {
        OnUnitActiveSec = "5min";
        OnBootSec = "2min";
      };
    };
  };
}
