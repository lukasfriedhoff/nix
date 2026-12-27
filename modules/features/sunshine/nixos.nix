{
  config,
  lib,
  pkgs,
  ...
}:

let
  cfg = config.lukasf.sunshine;

  # Xorg's dummy driver gives Sunshine something to capture when there is no
  # physical output. A container has no seat and no TTY, so GDM cannot start
  # and KMS capture has no CRTC to read — the virtual framebuffer is what makes
  # a headless desktop streamable at all.
  dummyMonitor = ''
    Section "Monitor"
      Identifier "sunshine-dummy"
      HorizSync   ${toString cfg.headless.horizSync}
      VertRefresh ${toString cfg.headless.vertRefresh}
      ${cfg.headless.modeLine}
    EndSection

    Section "Device"
      Identifier "sunshine-dummy-device"
      Driver     "dummy"
      VideoRam   ${toString cfg.headless.videoRamKb}
    EndSection

    Section "Screen"
      Identifier  "sunshine-dummy-screen"
      Device      "sunshine-dummy-device"
      Monitor     "sunshine-dummy"
      DefaultDepth 24
      SubSection "Display"
        Depth     24
        Modes     "${cfg.headless.resolution}"
      EndSubSection
    EndSection
  '';

  # In a pod /dev is a tmpfs, not devtmpfs: the kernel announces Sunshine's
  # virtual keyboard and mouse to udev, but no /dev/input/eventN node ever
  # appears, so libinput has nothing to open.
  inputNode = pkgs.writeShellScript "sunshine-input-node" ''
    export PATH=${lib.makeBinPath [ pkgs.coreutils ]}
    case "$1" in
      add)
        mkdir -p /dev/input
        [ -e "/dev/input/$2" ] || mknod "/dev/input/$2" c "$3" "$4"
        chgrp input "/dev/input/$2"
        chmod 0660 "/dev/input/$2"
        ;;
      remove)
        rm -f "/dev/input/$2"
        ;;
    esac
  '';

  inputNodeRules = ''
    ACTION=="add", SUBSYSTEM=="input", KERNEL=="event*", RUN+="${inputNode} add %k %M %m"
    ACTION=="remove", SUBSYSTEM=="input", KERNEL=="event*", RUN+="${inputNode} remove %k"
  '';

  applyCredentials = pkgs.writeShellScript "sunshine-apply-credentials" ''
    d=${lib.escapeShellArg (toString cfg.credentialsDir)}
    if [ -r "$d/username" ] && [ -r "$d/password" ]; then
      ${lib.getExe cfg.package} --creds "$(${lib.getExe' pkgs.coreutils "cat"} "$d/username")" \
        "$(${lib.getExe' pkgs.coreutils "cat"} "$d/password")" >/dev/null 2>&1
    else
      echo "sunshine: no credentials in $d, keeping the stored ones" >&2
    fi
  '';
in
{
  options.lukasf.sunshine = {
    enable = lib.mkEnableOption "Sunshine game/desktop stream host for Moonlight";

    package = lib.mkPackageOption pkgs "sunshine" { };

    openFirewall = lib.mkEnableOption "open the Sunshine stream and web-UI ports";

    vaapiDevice = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
      example = "/dev/dri/renderD128";
      description = ''
        Render node used for hardware encoding. Null lets Sunshine pick.

        The node must be passed into the container; the userspace VAAPI driver
        comes from this image's mesa, not from the host, which is why a server
        host without a graphics stack can still back a streaming container.
      '';
    };

    headless = {
      enable = lib.mkEnableOption "an Xorg dummy virtual display for headless capture" // {
        default = true;
      };

      resolution = lib.mkOption {
        type = lib.types.str;
        default = "1920x1080";
        description = "Virtual display resolution.";
      };

      modeLine = lib.mkOption {
        type = lib.types.str;
        default = ''Modeline "1920x1080" 148.50 1920 2448 2492 2640 1080 1084 1089 1125 +hsync +vsync'';
        description = "Modeline matching {option}`resolution`.";
      };

      horizSync = lib.mkOption {
        type = lib.types.str;
        default = "5.0 - 200.0";
        description = "Dummy monitor horizontal sync range, in kHz.";
      };

      vertRefresh = lib.mkOption {
        type = lib.types.str;
        default = "5.0 - 200.0";
        description = "Dummy monitor vertical refresh range, in Hz.";
      };

      videoRamKb = lib.mkOption {
        type = lib.types.int;
        default = 256000;
        description = ''
          Dummy driver framebuffer size in KB. Must exceed
          width * height * 4; 256 MB comfortably covers 4K.
        '';
      };

      user = lib.mkOption {
        type = lib.types.str;
        default = "lukasf";
        description = "User automatically logged in to own the streamed session.";
      };
    };

    portal = {
      enable = lib.mkEnableOption ''
        capturing an existing Wayland session through xdg-desktop-portal
        (PipeWire, memory buffers). This is the path for a headless wlroots
        session: Sunshine's own wlr capture needs dmabuf export and KMS needs
        a CRTC, neither of which a Pixman-rendered headless compositor has.
        The encoder stays on Sunshine's auto-detection, so a render node
        gives VA-API (H.264/HEVC/AV1 on a 7900 XTX, tested 2026-12-27) and
        no render node falls back to libx264. Mutually exclusive with
        {option}`headless.enable`
      '';

      output = lib.mkOption {
        type = lib.types.str;
        default = "HEADLESS-1";
        description = ''
          Compositor output xdg-desktop-portal-wlr hands out. It is pinned
          because the portal's default chooser is interactive (slurp) and
          blocks forever when nobody is there to click.
        '';
      };
    };

    containerInput.enable = lib.mkEnableOption ''
      the plumbing Sunshine's uinput devices need inside a privileged
      container: group access to /dev/uinput and a udev rule that creates
      the /dev/input nodes devtmpfs would create on a real host. The
      compositor must also read kernel input devices (for wlroots:
      `libinput` in WLR_BACKENDS and LIBSEAT_BACKEND=noop)
    '';

    credentialsDir = lib.mkOption {
      type = lib.types.nullOr lib.types.path;
      default = null;
      example = "/var/lib/sunshine-credentials";
      description = ''
        Directory holding `username` and `password` files for the web UI
        (a mounted secret; never a store path). Applied with
        `sunshine --creds` before every start, so the secret stays the
        source of truth. Null leaves the first-run setup to the web UI.
      '';
    };

    settings = lib.mkOption {
      type = lib.types.attrsOf lib.types.anything;
      default = { };
      description = "Extra settings merged into {option}`services.sunshine.settings`.";
    };
  };

  config = lib.mkIf cfg.enable (
    lib.mkMerge [
      {
        services.sunshine = {
          enable = true;
          inherit (cfg) package;
          inherit (cfg) openFirewall;
          # DRM/KMS capture needs CAP_SYS_ADMIN. Harmless with the dummy driver
          # and required the moment a real output is used instead.
          capSysAdmin = lib.mkDefault (!cfg.portal.enable);
          settings = lib.mkMerge [
            (lib.mkIf (cfg.vaapiDevice != null) { adapter_name = cfg.vaapiDevice; })
            (lib.mkIf cfg.portal.enable {
              capture = "portal";
            })
            cfg.settings
          ];
        };

        # Sunshine synthesises keyboard/mouse input through uinput; without the
        # node and group the stream connects but stays read-only.
        boot.kernelModules = [ "uinput" ];
        hardware.uinput.enable = lib.mkDefault true;
        users.users.${cfg.headless.user}.extraGroups = lib.mkAfter [
          "input"
          "video"
          "render"
        ];

        # mesa in the image is what provides radeonsi/iHD; the render node alone
        # is not enough for VAAPI to initialise.
        hardware.graphics.enable = lib.mkDefault true;

        assertions = [
          {
            assertion = cfg.vaapiDevice == null || lib.hasPrefix "/dev/dri/" cfg.vaapiDevice;
            message = "lukasf.sunshine.vaapiDevice must be a /dev/dri render node.";
          }
          {
            assertion = !(cfg.portal.enable && cfg.headless.enable);
            message = "lukasf.sunshine: portal capture streams an existing Wayland session; disable headless.enable (the Xorg dummy display).";
          }
        ];
      }

      (lib.mkIf cfg.portal.enable {
        xdg.portal = {
          enable = lib.mkDefault true;
          wlr = {
            enable = lib.mkDefault true;
            settings.screencast = {
              chooser_type = "none";
              output_name = cfg.portal.output;
            };
          };
        };

        # The portal answers on the session bus, so it has to be up, and
        # started with the compositor's environment, before Sunshine probes
        # its capture backends.
        systemd.user.services.sunshine = {
          wants = [ "xdg-desktop-portal.service" ];
          after = [
            "xdg-desktop-portal.service"
            "pipewire.service"
          ];
        };
      })

      (lib.mkIf cfg.containerInput.enable {
        # hardware.uinput's udev rule never fires here: the container
        # runtime creates the node (root, 0600) and nothing coldplugs it.
        systemd.tmpfiles.rules = [ "z /dev/uinput 0660 root input -" ];

        # Container profiles switch services.udev off, yet systemd's own
        # udevd still runs and reads /etc/udev/rules.d — so ship the one
        # rule as a plain file there instead of turning the whole NixOS
        # rule set loose on a pod that can see the node's devices.
        environment.etc."udev/rules.d/90-sunshine-input-nodes.rules" = lib.mkIf (
          !config.services.udev.enable
        ) { text = inputNodeRules; };
        services.udev.extraRules = lib.mkIf config.services.udev.enable inputNodeRules;
      })

      (lib.mkIf (cfg.credentialsDir != null) {
        systemd.user.services.sunshine.serviceConfig.ExecStartPre = "${applyCredentials}";
      })

      (lib.mkIf cfg.headless.enable {
        services.xserver = {
          enable = lib.mkDefault true;
          videoDrivers = lib.mkDefault [ "dummy" ];
          extraConfig = dummyMonitor;
        };

        # GDM expects a seat and a TTY, neither of which exists in a container.
        # Autologin straight into the session so Sunshine's user service has a
        # display to attach to.
        services.displayManager = {
          gdm.enable = lib.mkForce false;
          autoLogin = {
            enable = lib.mkDefault true;
            user = lib.mkDefault cfg.headless.user;
          };
        };
      })
    ]
  );
}
