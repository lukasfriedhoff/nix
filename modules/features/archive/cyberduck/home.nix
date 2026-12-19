{
  config,
  pkgs,
  lib,
  ...
}:
let
  cfg = config.programs.cyberduck;
in
{
  options.programs.cyberduck = {
    enable = lib.mkEnableOption "Cyberduck S3 client";
  };

  config = lib.mkMerge [
    {
      programs.cyberduck.enable = lib.mkDefault pkgs.stdenv.hostPlatform.isDarwin;
    }
    (lib.mkIf (cfg.enable && pkgs.stdenv.hostPlatform.isDarwin) {
      home.packages = with pkgs; [
        cyberduck
      ];
    })
  ];
}
