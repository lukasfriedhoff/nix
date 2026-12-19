# Media players for every desktop: VLC and SMPlayer.
#
# Home Manager is only wired into desktop hosts (baseDesktopModules, the
# Darwin host and the standalone desktop homes), never into servers, so this
# is on by default and reaches all personal and work desktops without a
# profile list to keep in step.
{
  config,
  lib,
  pkgs,
  ...
}:

let
  cfg = config.programs.mediaPlayers;
  inherit (pkgs.stdenv.hostPlatform) isDarwin;
in
{
  options.programs.mediaPlayers = {
    enable = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = "Install the VLC and SMPlayer media players.";
    };

    vlcPackage = lib.mkOption {
      type = lib.types.package;
      # nixpkgs builds VLC from source for Linux only; macOS gets the
      # upstream app bundle.
      default = if isDarwin then pkgs.vlc-bin else pkgs.vlc;
      defaultText = lib.literalExpression "if isDarwin then pkgs.vlc-bin else pkgs.vlc";
      description = "VLC package to install.";
    };

    smplayerPackage = lib.mkOption {
      type = lib.types.nullOr lib.types.package;
      # SMPlayer is not available for macOS in nixpkgs.
      default = if isDarwin then null else pkgs.smplayer;
      defaultText = lib.literalExpression "if isDarwin then null else pkgs.smplayer";
      description = "SMPlayer package to install; null skips it.";
    };
  };

  config = lib.mkIf cfg.enable {
    home.packages = [
      cfg.vlcPackage
    ]
    ++ lib.optionals (cfg.smplayerPackage != null) [
      cfg.smplayerPackage
      # SMPlayer is only a front end; it needs mpv to play anything.
      pkgs.mpv
    ];
  };
}
