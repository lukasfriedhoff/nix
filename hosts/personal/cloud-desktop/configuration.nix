# The personal desktop as a Kubernetes-streamed container: the Sway session
# tux and lenovo run (Noctalia shell, full Home Manager profile, stylix
# theming, the "tux" identity) on the wlroots headless backend, streamed by
# Selkies and Sunshine. Built on the same unstable set as those two hosts
# (flake.nix) and shipped as an OCI image via the cloud-desktop-image
# package; container.nix carries the pod overrides.
{
  lib,
  linuxUser,
  pkgs,
  ...
}:

{
  imports = [
    ../../common/default.nix
  ];

  networking.hostName = "cloud-desktop";

  # Desktop hosts normally inherit this from the GNOME module.
  nixpkgs.config.allowUnfree = true;

  # Elsewhere the GNOME module owns the user; this host has no DE module.
  users.users.${linuxUser} = {
    isNormalUser = true;
    description = "Lukas Friedhoff";
    extraGroups = [ "wheel" ];
    # Boots the user manager (and with it the sway-headless session) at
    # system start — nobody logs in to a pod.
    linger = true;
  };

  # The real daily-driver session: Sway with the user's full HM config
  # (Noctalia, the shared tiling bindings), running on the wlroots
  # headless backend as a lingering user service — no seat, no DM.
  #
  # Sway is its own compositor and both streamers are its clients: Selkies
  # (browser) captures it over screencopy and injects through the virtual
  # keyboard/pointer protocols, Sunshine (Moonlight) captures it through
  # xdg-desktop-portal-wlr and injects through uinput. Either can restart
  # without taking the session down, and the output keeps its pinned mode
  # whether or not a browser is attached — which is why this is not the
  # "Sway nested in Selkies' compositor" layout (lukasf.selkies.wayland.nested).
  # Direct capture works in software mode (Pixman) and on a GPU; on srv4's
  # Radeon it needs the AMD_DEBUG switch set on lukasf.selkies below.
  desktop.sway = {
    enable = true;
    # The shell tux and lenovo run; needs the unstable Home Manager this
    # host is built with (see flake.nix).
    shell = "noctalia";
  };
  # No GNOME, no X server and no login session here, so none of the routes
  # that bring fonts to tux and lenovo exist; this is the shared set as
  # system fonts. (Alacritty once fell back to proportional DejaVu Sans in
  # monospace cells for lack of Fira Code: "l s", "hushl ogi n".)
  desktop.fonts.enable = true;
  systemd.user.services.sway-headless = {
    description = "Headless Sway session for Selkies and Sunshine streaming";
    wantedBy = [ "default.target" ];
    # Without the Home Manager config Sway starts on the stock one, which
    # never reaches sway-session.target; wait for the dotfile instead of
    # racing it (linger-users is ordered after HM activation as well).
    unitConfig.ConditionPathExists = "%h/.config/sway/config";
    # A login shell's PATH. Without it Sway inherits the unit default
    # (coreutils, grep, sed, systemd): every `exec` binding runs through
    # `sh -c`, finds no sh, and fails with "execve failed: No such file or
    # directory" — Super+Return, Super+d and the rest silently do nothing.
    path = [
      "/run/wrappers"
      "/etc/profiles/per-user/${linuxUser}"
      "/run/current-system/sw"
    ];
    environment = {
      # libinput next to headless: Sunshine's uinput keyboard and mouse are
      # kernel devices, which the headless backend alone never reads.
      WLR_BACKENDS = "headless,libinput";
      # No logind seat in a pod; noop lets libinput open the device nodes
      # directly with the user's own (input group) permissions.
      LIBSEAT_BACKEND = "noop";
      # Start with zero input devices: they appear when a client connects.
      WLR_LIBINPUT_NO_DEVICES = "1";
      WLR_HEADLESS_OUTPUTS = "1";
      # Without a usable render node wlroots refuses llvmpipe and exits;
      # a slow desktop beats a black one.
      WLR_RENDERER_ALLOW_SOFTWARE = "1";
    };
    serviceConfig = {
      ExecStart = "/etc/profiles/per-user/${linuxUser}/bin/sway";
      # Start the session target here rather than relying on the exec line
      # inside the Home Manager sway config: in a pod that line does not
      # reliably fire, and without it graphical-session.target — which
      # selkies and sunshine are wantedBy — never activates.
      # sway-session.target is a regular unit that BindsTo
      # graphical-session.target, so starting it is both allowed and
      # sufficient (graphical-session.target itself is passive: starting it
      # directly exits 4 and, from ExecStartPost, that failure takes Sway
      # down with it).
      #
      # The environment goes into the user manager first: the portal
      # services are bus-activated and pick their backend from
      # XDG_CURRENT_DESKTOP, so one started without it serves no ScreenCast
      # at all and Sunshine finds nothing to capture.
      #
      # SWAYSOCK goes in as well. The Sway config imports it too, but only
      # once Sway runs its exec lines, and the target is up before that:
      # autotiling and workspace-autoname then start without it and fail
      # once with "Failed to retrieve the i3 or sway IPC socket path". The
      # socket is the one that answers, since a crashed Sway leaves its
      # own behind. Without an answer the target starts as before.
      ExecStartPost = pkgs.writeShellScript "sway-session-up" ''
        for _ in $(seq 1 50); do
          for s in wayland-1 wayland-0; do
            if [ -S "$XDG_RUNTIME_DIR/$s" ]; then
              systemctl --user set-environment WAYLAND_DISPLAY="$s" XDG_CURRENT_DESKTOP=sway
              for _ in $(seq 1 25); do
                for ipc in "$XDG_RUNTIME_DIR"/sway-ipc.*.sock; do
                  if [ -S "$ipc" ] && timeout 2 swaymsg -s "$ipc" -t get_version >/dev/null 2>&1; then
                    systemctl --user set-environment SWAYSOCK="$ipc"
                    break 2
                  fi
                done
                sleep 0.2
              done
              systemctl --user try-restart xdg-desktop-portal-wlr.service xdg-desktop-portal.service || true
              exec systemctl --user start sway-session.target
            fi
          done
          sleep 0.2
        done
        echo "no wayland socket appeared; not starting the session target" >&2
        exit 1
      '';
      # Sway gone means every client of the session is attached to
      # nothing. Take the session target down with it, on a crash as on a
      # stop, so that the units bound to it (both streamers, the portals,
      # the shell) stop here and start fresh when ExecStartPost raises the
      # target again.
      ExecStopPost = "-${pkgs.systemd}/bin/systemctl --user stop sway-session.target";
      Restart = "always";
      RestartSec = 5;
    };
  };

  # App stack only: no wireguardAddress, so the workstation module wires no
  # VPN; container.nix trims the rest that cannot run in a pod.
  desktop.personalWorkstation = {
    enable = true;
    # What tux and lenovo run next to Sway: Nextcloud client, herdr.
    session.enable = true;
  };

  # --- Applications the workstations get from their GNOME layer -----------
  #
  # tux and lenovo run Sway next to a full GNOME install, and a good part of
  # what is used inside Sway comes from that layer. The GNOME session itself
  # (shell, GDM, settings daemon) and its hardware services (NetworkManager,
  # bluetooth, udisks, upower, fwupd, printing) stay out: in a privileged
  # pod they would act on the node.
  programs.firefox = {
    enable = true;
    package = pkgs.firefox-bin;
  };
  services.gnome = {
    # Nautilus, Loupe, Papers, text editor, calculator, system monitor, ...
    core-apps.enable = true;
    # Secret service for the Nextcloud client and Evolution. Nobody logs in,
    # so the keyring is not unlocked by PAM; it asks on first use.
    gnome-keyring.enable = true;
    evolution-data-server.enable = true;
  };
  # Trash and network locations in Nautilus.
  services.gvfs.enable = true;
  environment.gnome.excludePackages = [
    pkgs.gnome-disk-utility # the pod sees the node's block devices
    pkgs.simple-scan # no scanner
    pkgs.snapshot # no camera
  ];
  programs.gnupg.agent = {
    enable = true;
    enableSSHSupport = true;
  };
  environment.variables.EDITOR = lib.mkForce "vim";
  environment.systemPackages = [
    pkgs.vim
    pkgs.wget
    pkgs.gnome-terminal
    # Icon theme GTK applications fall back to (tab installs it by hand).
    pkgs.adwaita-icon-theme
    pkgs.xdg-user-dirs
    # Dropped with the minimal container profile.
    pkgs.rsync
    pkgs.strace
    # From the gaming module, which is off here; the chat client is not a game.
    pkgs.discord
    # tux only.
    pkgs.mumble
  ];
  # tux only: Kubernetes desktop UI.
  home-manager.users.${linuxUser}.programs.headlamp.enable = true;

  lukasf.selkies = {
    enable = true;
    # Reached through the k8s Service; Authelia on the ingress is the login
    # and a NetworkPolicy restricts pod ingress to traefik.
    public = true;
    openFirewall = true;
    basicAuth.enable = false;
    # Capture the Sway session (screencopy + virtual input), no Xorg dummy.
    wayland.enable = true;
    headless.enable = false;
    # srv4's RX 7900 XTX: with DCC on exported buffers, Sway cannot import
    # the capture buffers pixelflux hands it (EGL_BAD_MATCH twenty times a
    # second, and the browser stays on "Waiting for stream..."). The reason
    # is in the option's description. Checked on the live pod: with this
    # set the picture is there, encoded on VA-API as before, and Sway logs
    # no import error. Sunshine is a different process and is not affected.
    #
    # Should the GPU path fail again, `settings.use_cpu = "true|locked"`
    # is the way out that was tested alongside: capture through shm and
    # x264, about a quarter of one core for an idle 1280x712 desktop.
    environment.AMD_DEBUG = "noexporteddcc";
  };

  # Moonlight's way into the same session. Reached on srv4's hostPorts as
  # sunshine.lab.h4xx.io (static record on the routers' DNS, LAN/WireGuard
  # only), web UI on 47990 included.
  lukasf.sunshine = {
    enable = true;
    headless.enable = false;
    portal.enable = true;
    containerInput.enable = true;
    # The default is the hostname, i.e. the pod name of the day.
    serverName = "cloud-desktop";
    # HEADLESS-1 takes the Moonlight client's size while it streams and
    # goes back to the pinned 1920x1080 afterwards.
    swayOutputMode.enable = true;
    # srv4's RX 7900 XTX encodes through Vulkan (RADV: H.264, HEVC, AV1).
    # Left to auto-detection Sunshine tries nvenc first on every start and
    # connect; that probe's portal stream fails negotiation and takes
    # xdg-desktop-portal-wlr down with it. Naming the encoder skips the
    # probe. Should Vulkan fail validation (no render node), Sunshine drops
    # it and walks the remaining encoders as before, ending at libx264.
    settings.encoder = "vulkan";
    # Mounted from the sunshine-web-credentials Secret (flux-apps).
    credentialsDir = "/var/lib/sunshine-credentials";
    # Sunshine's CSRF check only knows localhost; without this every POST
    # from the web UI (PIN pairing, settings) fails with "CSRF Protection
    # Error". localhost stays for the port-forward fallback.
    settings.csrf_allowed_origins = "https://sunshine.lab.h4xx.io:47990,https://localhost:47990";
  };
  # The nixpkgs module turns mDNS on for discovery; multicast does not leave
  # the pod network and Moonlight adds the host by address anyway.
  services.avahi.enable = false;
}
