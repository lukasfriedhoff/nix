{
  config,
  lib,
  secrets ? { },
  ...
}:

let
  cfg = config.lukasf.loginPassword;
  primaryRoot = secrets.primary or null;
in
{
  options.lukasf.loginPassword = {
    enable = lib.mkEnableOption ''
      a per-host login password from nix-secrets. The repo is then the only
      source of accounts and passwords: `passwd` changes and accounts that are
      not in the config are reverted on the next activation
    '';

    users = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [
        "root"
        "lukasf"
      ];
      description = "Accounts that get the host's login password.";
    };

    sopsFile = lib.mkOption {
      type = lib.types.nullOr (lib.types.either lib.types.path lib.types.str);
      default = if primaryRoot == null then null else "${primaryRoot}/login-password-hash.txt";
      defaultText = lib.literalExpression ''"''${secrets.primary}/login-password-hash.txt"'';
      description = ''
        Encrypted file holding one crypt(3) hash. Write it with
        `scripts/personal/set-login-password.sh <host>`.
      '';
    };
  };

  config = lib.mkIf cfg.enable {
    assertions = [
      {
        assertion = cfg.sopsFile != null;
        message = "lukasf.loginPassword needs secrets.primary or an explicit sopsFile.";
      }
    ];

    # With mutable users NixOS reads hashedPasswordFile only when it creates
    # the account, so a changed secret would never reach an installed host.
    users.mutableUsers = false;

    sops.secrets."login-password-hash" = {
      inherit (cfg) sopsFile;
      format = "binary";
      neededForUsers = true;
    };

    users.users = lib.genAttrs cfg.users (_: {
      hashedPasswordFile = config.sops.secrets."login-password-hash".path;
    });
  };
}
