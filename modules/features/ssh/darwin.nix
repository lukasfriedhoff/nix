{
  config,
  lib,
  ...
}:

let
  cfg = config.lukasf.sshServer;
in
{
  options.lukasf.sshServer = {
    enable = lib.mkEnableOption "the macOS SSH server (Remote Login), key-only";

    user = lib.mkOption {
      type = lib.types.str;
      description = "The only account allowed to log in.";
    };

    authorizedKeyFiles = lib.mkOption {
      type = lib.types.listOf lib.types.path;
      default = [ ];
      description = "Public keys allowed to log in as `user`.";
    };
  };

  config = lib.mkIf cfg.enable {
    assertions = [
      {
        assertion = cfg.authorizedKeyFiles != [ ];
        message = "lukasf.sshServer needs at least one authorized key (password logins are off).";
      }
    ];

    # Turns on Remote Login through launchd. The settings land in
    # sshd_config.d/100-nix-darwin.conf; macOS's own 100-macos.conf sets none
    # of them, and sshd keeps the first value it reads.
    services.openssh = {
      enable = true;
      extraConfig = ''
        PasswordAuthentication no
        KbdInteractiveAuthentication no
        PermitRootLogin no
        AllowUsers ${cfg.user}
      '';
    };

    # Served by nix-darwin through AuthorizedKeysCommand
    # (/etc/ssh/nix_authorized_keys.d/<user>); ~/.ssh/authorized_keys stays as is.
    users.users.${cfg.user}.openssh.authorizedKeys.keyFiles = cfg.authorizedKeyFiles;
  };
}
