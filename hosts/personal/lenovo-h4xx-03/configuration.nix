{
  config,
  inputs,
  lib,
  secrets,
  ...
}:

{
  imports = [
    ../../common/default.nix
    ./hardware-configuration.nix
    inputs.disko.nixosModules.disko
    ./disko.nix
  ];

  networking.hostName = "lenovo-h4xx-03";

  # Keep the system decryption key on the root filesystem so setupSecrets does
  # not depend on /home being mounted during early boot.
  sops.age.keyFile = "/var/lib/sops-nix/age/keys.txt";

  system.activationScripts.bootstrapSopsAgeKey = {
    text = ''
      if [ ! -s /var/lib/sops-nix/age/keys.txt ] && [ -s /home/lukasf/.config/sops/age/keys.txt ]; then
        install -d -m 0700 /var/lib/sops-nix/age
        install -m 0600 /home/lukasf/.config/sops/age/keys.txt /var/lib/sops-nix/age/keys.txt
      fi
    '';
  };

  hardwareProfiles.lenovo.thinkpadP15Gen2i.enable = true;

  boot.loader.systemd-boot.enable = true;
  boot.loader.efi.canTouchEfiVariables = true;
  boot.loader.systemd-boot.configurationLimit = lib.mkDefault 10;
  boot.loader.generic-extlinux-compatible.configurationLimit = lib.mkDefault 10;
  boot.loader.grub.configurationLimit = lib.mkDefault 10;
  boot.resumeDevice = "/dev/mapper/vg0-swap";

  desktop.personalWorkstation = {
    enable = true;
    wireguardAddress = "10.1.90.5/24";
    # Nextcloud client unit, herdr, uinput access; shared with tux and the
    # cloud-desktop image. Display, gaming and Mac-tunnel settings stay on
    # tux: they describe its screens and its hardware.
    session.enable = true;
  };

  # One font definition for the workstations and the streamed cloud-desktop.
  desktop.fonts.enable = true;

  # Sway session next to GNOME (GDM offers both); bindings mirror AeroSpace.
  desktop.sway = {
    enable = true;
    nvidiaUnsupportedGpu = true;
    shell = "noctalia"; # same shell as tux; "waybar" goes back
  };

  # Match tux-h4xx-01 behavior: start homelab WireGuard from the user session.
  lukasf.wireguard.homelab.userUnit.enable = true;
  # WireGuard to the DGX Spark's network (modules/features/wireguard-dgx); shared key, one desktop at a time.
  lukasf.wireguard.dgx.enable = true;

  desktop.gaming.defaultRenderer = "nvidia";

  lukasf.kvm.enable = true;

  # Same rule as tux: on a congress network nothing may connect in, SSH
  # included. The domain covers the wired ports, which have no name.
  lukasf.untrustedNetworks = {
    enable = true;
    connections = [ "40C3" ];
    domains = [ "congress.ccc.de" ];
  };

  users.users.lukasf.extraGroups = lib.mkAfter [
    "libvirtd"
    "kvm"
  ];

  sops.secrets."login-password-hash" = {
    sopsFile = "${secrets.profileShared}/login-password-hash.txt";
    format = "binary";
    neededForUsers = true;
  };

  users.users.lukasf.hashedPasswordFile = config.sops.secrets."login-password-hash".path;
}
