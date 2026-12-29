# Mages, an alpha Matrix client (Compose Multiplatform + Matrix Rust SDK),
# installed from the upstream AppImage packaged in pkgs/mages. Opt-in per
# host: it is a ~320 MB closure, so it stays off the streamed and VM images.
{
  config,
  lib,
  pkgs,
  ...
}:

let
  cfg = config.desktop.mages;
in
{
  options.desktop.mages = {
    enable = lib.mkEnableOption "the Mages Matrix client";

    package = lib.mkPackageOption pkgs "mages" { };
  };

  config = lib.mkIf cfg.enable {
    environment.systemPackages = [ cfg.package ];
  };
}
