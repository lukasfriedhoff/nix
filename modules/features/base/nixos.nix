{
  config,
  lib,
  pkgs,
  ...
}:

let
  cfg = config.profiles.base;
in
{
  options.profiles.base = {
    enable = lib.mkEnableOption "base NixOS defaults" // {
      default = true;
    };

    # Off by default: the desktop layers in flake.nix turn it on. Servers
    # stay out because their roots are not known to have the headroom (srv8
    # is a 100 GiB k3s node that the kubelet lets fill with images, the VMs
    # are smaller), and the cloud-desktop must never collect garbage at all
    # (see hosts/personal/cloud-desktop/container.nix).
    nixFreeSpaceFloor.enable = lib.mkEnableOption ''
      garbage collection during builds once the store's filesystem runs low
      (nix.settings.min-free / max-free)
    '';
  };

  config = lib.mkIf cfg.enable {
    # Locale & time shared across every machine (desktop & server).
    time.timeZone = "Europe/Berlin";

    i18n = {
      defaultLocale = "en_US.UTF-8";
      extraLocaleSettings = {
        LC_ADDRESS = "de_DE.UTF-8";
        LC_IDENTIFICATION = "de_DE.UTF-8";
        LC_MEASUREMENT = "de_DE.UTF-8";
        LC_MONETARY = "de_DE.UTF-8";
        LC_NAME = "de_DE.UTF-8";
        LC_NUMERIC = "de_DE.UTF-8";
        LC_PAPER = "de_DE.UTF-8";
        LC_TELEPHONE = "de_DE.UTF-8";
        LC_TIME = "de_DE.UTF-8";
      };
    };

    # Core Nix settings shared by all systems. Per-profile modules decide on allowUnfree.
    nix.settings.experimental-features = [
      "nix-command"
      "flakes"
    ];

    # Automatic store optimization - deduplicates identical files via hard links.
    nix.optimise = {
      automatic = true;
      dates = [ "03:45" ];
    };

    # Automatic garbage collection - removes old generations and unreferenced store paths.
    nix.gc = {
      automatic = true;
      dates = "weekly";
      options = "--delete-older-than 30d";
    };

    # A floor under builds: the weekly GC above does not help when one large
    # build fills the disk in an afternoon (lenovo's root went to 0 bytes
    # twice on 2026-12-28). Below 10 GiB free the daemon collects garbage
    # until 30 GiB are free or nothing unreferenced is left; live
    # generations and gcroots are never touched.
    nix.settings.min-free = lib.mkIf cfg.nixFreeSpaceFloor.enable (
      lib.mkDefault (10 * 1024 * 1024 * 1024)
    );
    nix.settings.max-free = lib.mkIf cfg.nixFreeSpaceFloor.enable (
      lib.mkDefault (30 * 1024 * 1024 * 1024)
    );

    environment.systemPackages = [
      pkgs.age
    ];

    # Default state version
    system.stateVersion = lib.mkDefault "25.05";
  };
}
