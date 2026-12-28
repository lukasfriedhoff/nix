{
  config,
  lib,
  pkgs,
  secrets,
  ...
}:

{
  imports = [
    ../../common/default.nix
    ./hardware-configuration.nix
  ];

  networking.hostName = "tux-h4xx-01";

  # Keep a system-owned age key copy so sops-nix can decrypt secrets reliably
  # during activation and make WireGuard key material available at boot/login.
  sops.age.keyFile = "/var/lib/sops-nix/age/keys.txt";

  system.activationScripts.bootstrapSopsAgeKey = {
    text = ''
      if [ ! -s /var/lib/sops-nix/age/keys.txt ] && [ -s /home/lukasf/.config/sops/age/keys.txt ]; then
        install -d -m 0700 /var/lib/sops-nix/age
        install -m 0600 /home/lukasf/.config/sops/age/keys.txt /var/lib/sops-nix/age/keys.txt
      fi
    '';
  };

  hardwareProfiles.tuxedo.infinitybookPro16Gen8.enable = true;

  # Keep enough journal to see the run-up to a GPU drop (the 100M fleet default
  # rotated the 2026-12-18 Xid 79 crashes away within four days).
  services.journald.settings.Journal.SystemMaxUse = "2G";

  boot.loader.systemd-boot.enable = true;
  boot.loader.efi.canTouchEfiVariables = true;
  boot.supportedFilesystems = [ "ntfs" ];
  boot.loader.systemd-boot.configurationLimit = lib.mkDefault 10;
  boot.loader.generic-extlinux-compatible.configurationLimit = lib.mkDefault 10;
  boot.loader.grub.configurationLimit = lib.mkDefault 10;

  boot.initrd.luks.devices.cryptdata = {
    device = "/dev/disk/by-uuid/f23e2488-c72e-402a-9bf7-7a2348861b87";
    allowDiscards = true;
  };

  fileSystems."/data" = {
    device = "/dev/tux-data/data";
    fsType = "ext4";
    options = [
      "nofail"
      "x-systemd.device-timeout=10s"
    ];
  };

  fileSystems."/home/lukasf/Nextcloud" = {
    device = "/data/nextcloud";
    fsType = "none";
    options = [
      "bind"
      "x-systemd.requires-mounts-for=/data"
    ];
  };

  fileSystems."/home/lukasf/nextcloud-prod" = {
    device = "/data/nextcloud-prod";
    fsType = "none";
    options = [
      "bind"
      "x-systemd.requires-mounts-for=/data"
    ];
  };

  fileSystems."/home/lukasf/nextcloud-testing" = {
    device = "/data/nextcloud-testing";
    fsType = "none";
    options = [
      "bind"
      "x-systemd.requires-mounts-for=/data"
    ];
  };

  fileSystems."/home/lukasf/media" = {
    device = "/data/media";
    fsType = "none";
    options = [
      "bind"
      "x-systemd.requires-mounts-for=/data"
    ];
  };

  systemd.tmpfiles.rules = [
    "d /data 0755 root root -"
    "d /data/media 0750 lukasf users -"
    "d /data/nextcloud 0750 lukasf users -"
    "d /data/nextcloud-prod 0750 lukasf users -"
    "d /data/nextcloud-testing 0750 lukasf users -"
  ];

  desktop.personalWorkstation = {
    enable = true;
    wireguardAddress = "10.1.90.2/24";
  };

  # One font definition for the workstations and the streamed cloud-desktop.
  desktop.fonts.enable = true;

  # Sway session next to GNOME (GDM offers both); bindings mirror AeroSpace.
  desktop.sway = {
    enable = true;
    nvidiaUnsupportedGpu = true;
    shell = "noctalia"; # set to "waybar" to go back
  };

  # Keep WireGuard system-managed so homelab DNS and remote builders are
  # available before rebuilds and other privileged automation.
  lukasf.wireguard.homelab.userUnit.enable = false;

  desktop.gaming = {
    defaultRenderer = "nvidia";
    fpsLimit = null;
  };

  lukasf.tuxedoControlCenter.enable = true;
  lukasf.shadowTech.enable = true;
  lukasf.kvm.enable = true;
  lukasf.huggingface.enable = true;

  # Congress networks hand out public addresses to a few thousand curious
  # neighbours: nothing may connect in there, SSH included. The domain covers
  # the wired ports, which have no name of their own.
  lukasf.untrustedNetworks = {
    enable = true;
    connections = [ "40C3" ];
    domains = [ "congress.ccc.de" ];
  };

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

  # SSH access. Neither mechanism below rewrites ~/.ssh/authorized_keys,
  # which would drop imperatively added keys.
  # - The shared personal-desktop identity pub comes from sops (desktops
  #   share one keypair) and is wired via AuthorizedKeysFile, which sshd
  #   reads at login, so the runtime sops path works.
  # - The dedicated Mac -> tux tunnel pub is checked in next to this config
  #   and goes through /etc/ssh/authorized_keys.d instead: sshd's
  #   StrictModes refuses an AuthorizedKeysFile under /nix/store (the store
  #   directory is group-writable, mode 1775), so a store path there is
  #   silently ignored and the Mac falls back to password auth.
  sops.secrets."personal-desktop-key-pub" = {
    sopsFile = "${secrets.profileCommon}/ssh/id_ed25519.pub";
    format = "binary";
    mode = "0444";
    owner = "root";
  };

  services.openssh.authorizedKeysFiles = lib.mkAfter [
    config.sops.secrets."personal-desktop-key-pub".path
  ];

  # Reap dead sessions quickly: the Mac's reverse tunnels (llama-share-tux,
  # video-share-tux) otherwise leave their listeners behind for hours after a WiFi drop
  # and every reconnect fails with "remote port forwarding failed".
  services.openssh.settings = {
    ClientAliveInterval = 15;
    ClientAliveCountMax = 3;
  };

  users.users.lukasf.openssh.authorizedKeys.keyFiles = [ ./tunnel-tux.pub ];

  # Power management
  powerManagement.powertop.enable = false;
  services.tlp.enable = false;

  # JBL Xtreme 3: multipoint speaker without a voice profile. HFP/HSP probing
  # kept its link out of sniff mode (starving the other paired host) and raced
  # the A2DP transport setup on connect.
  lukasf.pipewire.a2dpOnlyDevices = [ "20:18:5B:56:61:BA" ];

  services.pipewire.extraConfig = {
    pipewire."10-stable-clock" = {
      "context.properties" = {
        "default.clock.rate" = 48000;
        "default.clock.quantum" = 2048;
        "default.clock.min-quantum" = 1024;
        "default.clock.max-quantum" = 2048;
      };
    };
    "pipewire-pulse"."20-stable-latency" = {
      "context.properties" = {
        "default.clock.rate" = 48000;
        "default.clock.quantum" = 2048;
      };
      "stream.properties" = {
        "node.latency" = "2048/48000";
        "resample.quality" = 8;
      };
    };
  };

  # On-site (10.1.11.0/24 WiFi) network fixes, previously imperative on the
  # NM profile and lost on every resolved/NM state desync (3rd recurrence):
  # /25 routes beat the WG /24 (no hairpin NAT at the site) and lab DNS is
  # answered by the local gateway. Dispatcher runs as root on every up/DHCP
  # event, so it survives resolved restarts and profile churn.
  networking.networkmanager.dispatcherScripts = [
    {
      type = "basic";
      source = pkgs.writeText "onsite-lab-net" ''
        [ "$1" = wlo1 ] || exit 0
        case "$2" in up | dhcp4-change) : ;; *) exit 0 ;; esac
        ip -4 addr show dev wlo1 | grep -q "inet 10\.1\.11\." || exit 0
        resolvectl dns wlo1 10.1.11.1 || true
        resolvectl domain wlo1 "~lab.h4xx.io" || true
        ip route replace 10.1.30.0/25 via 10.1.11.1 dev wlo1 || true
        ip route replace 10.1.30.128/25 via 10.1.11.1 dev wlo1 || true
      '';
    }
  ];

  # Sway output layout via kanshi (switches on hotplug): external screen
  # above, internal panel centered below; positions use logical (scaled)
  # sizes. Profiles are matched first-to-last, so the EDID-specific
  # ultrawide entry must precede the generic HDMI fallback (LG 4K), which
  # would otherwise also match the ultrawide.
  home-manager.users.lukasf = {
    # llama.cpp on the work MacBook as 127.0.0.1:11434, on demand with
    # llama-mac-up / llama-mac-down, at home and over the VPN alike (the
    # OpenCode llama-tunnel provider points there).
    lukasf.llamaMacTunnel.enable = true;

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
    # reboot and resumes agent chats. Needs Home Manager unstable, so it lives
    # here until the other desktops move. pane_history stays off: it would
    # write terminal output, secrets included, to disk.
    programs.herdr = {
      enable = true;
      mutableSettings = true;
      settings = {
        session.resume_agents_on_restore = true;
        theme.name = "catppuccin";
      };
    };

    # Super+Shift+g: gaming toggle. Fullscreen games size themselves from
    # the modes of the output they spawn on before any window rule runs,
    # so the only deterministic multi-monitor fix is having one output.
    # Kanshi re-applies the docked profile when the panel comes back.
    wayland.windowManager.sway.config.keybindings = pkgs.lib.mkOptionDefault {
      "Mod4+Shift+g" = "output eDP-1 toggle";
    };
    # Games belong on the external screen: sway spawns windows on the
    # focused output, and a game that fullscreens on the internal panel
    # locks in 2560x1600 and only gets scaled when moved. Proton's Wayland
    # driver exposes app_ids like "icarus-win64-shipping.exe"; XWayland
    # games use class "steam_app_<appid>".
    wayland.windowManager.sway.config.window.commands = [
      {
        criteria.app_id = "\\.exe$";
        command = "move window to output HDMI-A-1";
      }
      {
        criteria.class = "^steam_app_";
        command = "move window to output HDMI-A-1";
      }
      {
        # gamescope's virtual display scales losslessly, so moving it is
        # always safe - unlike bare game windows, which size themselves to
        # their spawn output before any rule fires.
        criteria.app_id = "^gamescope$";
        command = "move window to output HDMI-A-1, fullscreen";
      }
    ];
    services.kanshi.settings = [
      {
        profile.name = "mobile";
        profile.outputs = [
          {
            criteria = "eDP-1";
            position = "0,0";
          }
        ];
      }
      {
        # 49" 5120x1440: scale 1 matches 27"-QHD density;
        # (5120-2560)/2 = 1280 x-offset.
        profile.name = "docked-ultrawide";
        profile.outputs = [
          {
            criteria = "LG Electronics LG ULTRAWIDE 304NTFA5P539";
            position = "0,0";
            scale = 1.0;
          }
          {
            criteria = "eDP-1";
            position = "1280,1440";
          }
        ];
      }
      {
        # LG 4K: (3840-2560)/2 = 640 x-offset. EDID-matched like the
        # ultrawide: a generic HDMI-A-1 criteria races against slow EDID
        # reads at session start and can capture the wrong monitor.
        profile.name = "docked-4k";
        profile.outputs = [
          {
            criteria = "LG Electronics LG HDR 4K 0x000684D2";
            position = "0,0";
          }
          {
            criteria = "eDP-1";
            position = "640,2160";
          }
        ];
      }
    ];
  };
}
