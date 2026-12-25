{
  config,
  lib,
  pkgs,
  ...
}:

# The work MacBook serves llama.cpp on its loopback only. This opens a local
# forward to it from the desktop side, so clients here keep using 127.0.0.1
# wherever the desktop is: on the Mac's LAN or on the road over the VPN.
# It runs on demand (llama-mac-up / llama-mac-down) and is the alternative
# to the Mac-initiated reverse tunnel (llama-share-tux on the Mac), which
# needs the desktop's current address and only works on the same LAN. Both
# end on the same local port, so only one of them can be up at a time.
let
  cfg = config.lukasf.llamaMacTunnel;
in
{
  options.lukasf.llamaMacTunnel = {
    enable = lib.mkEnableOption "an SSH forward to the llama.cpp server on the work MacBook";

    package = lib.mkPackageOption pkgs "openssh" { };

    autoStart = lib.mkEnableOption "starting the forward at login instead of on demand";

    sshHost = lib.mkOption {
      type = lib.types.str;
      default = "work-mbp-01";
      description = ''
        SSH host alias of the Mac. User, key and address come from the SSH
        config (resources/ssh/hosts/personal.nix plus hostnames-private.conf).
      '';
    };

    localPort = lib.mkOption {
      type = lib.types.port;
      default = 11434;
      description = "Loopback port on this machine that clients connect to.";
    };

    remotePort = lib.mkOption {
      type = lib.types.port;
      default = 11434;
      description = "Loopback port llama-server listens on on the Mac.";
    };

    extraArgs = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [ ];
      description = "Extra arguments for ssh, placed before the host.";
    };
  };

  config = lib.mkIf cfg.enable {
    home.packages = [
      (pkgs.writeShellScriptBin "llama-mac-up" ''
        systemctl --user start llama-mac-tunnel.service
        systemctl --user --no-pager --lines=0 status llama-mac-tunnel.service
      '')
      (pkgs.writeShellScriptBin "llama-mac-down" ''
        exec systemctl --user stop llama-mac-tunnel.service
      '')
    ];

    systemd.user.services.llama-mac-tunnel = {
      Unit.Description = "SSH forward to llama.cpp on ${cfg.sshHost}";
      Service = {
        # The host entry's ProxyCommand resolves the Mac through Avahi and
        # falls back to the configured address; it needs these on PATH.
        Environment = [
          "PATH=${
            lib.makeBinPath [
              pkgs.avahi
              pkgs.netcat-openbsd
              pkgs.coreutils
              pkgs.bash
            ]
          }"
        ];
        # -4: the .local name also resolves to a link-local IPv6 that fails
        # with "No route to host". Keepalives make a dead link visible within
        # a minute, and Restart brings the forward back after WiFi drops, a
        # VPN reconnect or a restart of the Mac. No connection sharing: the
        # forward must not live inside an interactive session's master and
        # end with it.
        ExecStart = lib.escapeShellArgs (
          [
            (lib.getExe' cfg.package "ssh")
            "-4"
            "-N"
            "-o"
            "BatchMode=yes"
            "-o"
            "ExitOnForwardFailure=yes"
            "-o"
            "ConnectTimeout=10"
            "-o"
            "ServerAliveInterval=15"
            "-o"
            "ServerAliveCountMax=3"
            "-o"
            "ControlMaster=no"
            "-o"
            "ControlPath=none"
            "-L"
            "127.0.0.1:${toString cfg.localPort}:127.0.0.1:${toString cfg.remotePort}"
          ]
          ++ cfg.extraArgs
          ++ [ cfg.sshHost ]
        );
        Restart = "always";
        RestartSec = 10;
      };
      Install = lib.mkIf cfg.autoStart { WantedBy = [ "default.target" ]; };
    };
  };
}
