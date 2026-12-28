{
  config,
  inputs,
  lib,
  pkgs,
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

  # NetworkManager is the only DHCP client. nixos-facter sets useDHCP on every
  # detected NIC, which would start dhcpcd next to it: the two then fight over
  # the same addresses and default routes.
  networking.dhcpcd.enable = false;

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
  };

  # Sway session next to GNOME (GDM offers both); bindings mirror AeroSpace.
  desktop.sway = {
    enable = true;
    nvidiaUnsupportedGpu = true;
    shell = "noctalia"; # same shell as tux; "waybar" goes back
  };

  # Match tux-h4xx-01 behavior: start homelab WireGuard from the user session.
  lukasf.wireguard.homelab.userUnit.enable = true;

  desktop.gaming.defaultRenderer = "nvidia";

  lukasf.kvm.enable = true;
  lukasf.huggingface.enable = true;

  # Same rule as tux: on a congress network nothing may connect in, SSH
  # included. The domain covers the wired ports, which have no name.
  lukasf.untrustedNetworks = {
    enable = true;
    connections = [ "40C3" ];
    domains = [ "congress.ccc.de" ];
  };

  # Local k3d clusters and the rest of tux's dev tooling.
  virtualisation = {
    docker.enable = true;
    podman.dockerCompat = lib.mkForce false;
  };

  environment.systemPackages = with pkgs; [
    k3d
    mumble
  ];

  users.users.lukasf.extraGroups = lib.mkAfter [
    "docker"
    "gamemode"
    "input"
    "libvirtd"
    "kvm"
  ];

  boot.kernelModules = [ "uinput" ];
  services.udev.extraRules = ''
    KERNEL=="uinput", MODE="0660", GROUP="input"
  '';

  sops.secrets."login-password-hash" = {
    sopsFile = "${secrets.profileShared}/login-password-hash.txt";
    format = "binary";
    neededForUsers = true;
  };

  users.users.lukasf.hashedPasswordFile = config.sops.secrets."login-password-hash".path;

  # The session pieces tux runs next to Sway. Display, gaming and Mac-tunnel
  # settings stay on tux: they describe its screens and its hardware.
  home-manager.users.lukasf = {
    # Kubernetes desktop UI. Electron, so it is opt-in per host rather than
    # part of the CLI bundle in modules/features/devops/kubectl.
    programs.headlamp.enable = true;

    # A user unit rather than ~/.config/autostart, so it starts in Sway and
    # GNOME alike and comes back after a crash.
    services.nextcloud-client = {
      enable = true;
      startInBackground = true;
    };

    # Terminal multiplexer that restores workspaces, tabs and panes after a
    # reboot and resumes agent chats. pane_history stays off: it would write
    # terminal output, secrets included, to disk.
    programs.herdr = {
      enable = true;
      mutableSettings = true;
      settings = {
        session.resume_agents_on_restore = true;
        theme.name = "catppuccin";
      };
    };
  };
}
