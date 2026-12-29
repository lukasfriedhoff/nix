# Overrides that turn the desktop config into something a pod can run.
#
# Two classes of override live here. The first is the usual container
# trimming: no bootloader, no DHCP, none of the units that want hardware,
# a VPN key or the sops age key (absent in the cluster).
#
# The second matters more: this pod is PRIVILEGED, so several NixOS units
# that look host-local actually reach srv8 itself — /proc/sys is shared
# and not namespaced, /nix/store is an overlayfs lower layer on the node's
# disk, and logind's suspend goes to the node's /sys/power/state. Anything
# in that class is force-disabled below with the reason attached.
{
  inputs,
  lib,
  pkgs,
  linuxUser,
  modulesPath,
  ...
}:
{
  imports = [ (modulesPath + "/virtualisation/docker-image.nix") ];

  boot.loader.systemd-boot.enable = lib.mkForce false;
  boot.loader.efi.canTouchEfiVariables = lib.mkForce false;
  networking.useHostResolvConf = lib.mkForce false;
  services.resolved.enable = lib.mkForce false;
  documentation.doc.enable = lib.mkForce false;

  # kubelet bind-mounts /etc/resolv.conf with the cluster DNS; resolvconf
  # wrote through that bind mount and left the pod with an options-only
  # file and no nameserver at all.
  networking.resolvconf.enable = lib.mkForce false;

  # There is no DHCP in a pod — the address comes from CNI.
  networking.useDHCP = lib.mkForce false;

  # containerd bind-mounts both; setup-etc cannot rename over a bind mount
  # and the k8s versions (pod IP, pod name) are the ones we want.
  environment.etc.hosts.enable = false;
  environment.etc.hostname.enable = false;

  # --- Units that would reach out of the pod and act on srv8 ---------------

  # /proc/sys is rw and shared with the node: applying these would set the
  # node's kernel.core_pattern and kernel.poweroff_cmd to store paths that
  # exist only inside this image.
  systemd.suppressedSystemUnits = [ "systemd-sysctl.service" ];
  boot.kernel.sysctl = lib.mkForce { };

  # The store is the image. Optimising hardlink-dedupes an overlayfs lower
  # layer, which copies the whole closure up into the node's containerd
  # snapshot; GC would collect paths whose gcroots live on the ephemeral
  # layer, including the ones the persisted HM generations point at.
  nix.optimise.automatic = lib.mkForce false;
  nix.gc.automatic = lib.mkForce false;
  nix.gcRootsCleaner.enable = lib.mkForce false;

  # fstrim --listed-in /proc/self/mountinfo resolves to srv8's cryptroot
  # and to the Longhorn volume from in here. Trimming is their job.
  services.fstrim.enable = lib.mkForce false;

  # From the docker-container profile: there is no channel workflow in a
  # pod, the marker it checks is ephemeral so it re-runs every start, and
  # Before=sysinit.target makes its failure block the whole boot.
  systemd.services.nix-channel-init.enable = lib.mkForce false;

  # logind's sleep verbs write the NODE's /sys/power/state from in here.
  # swayidle (below) was the only caller with Waybar; Noctalia's session
  # menu offers suspend to anyone holding the mouse.
  systemd.targets = lib.genAttrs [ "sleep" "suspend" "hibernate" "hybrid-sleep" ] (_: {
    enable = false;
  });

  # kubelet owns this pod's OOM policy.
  systemd.oomd.enable = lib.mkForce false;

  # --- Making the session actually start ----------------------------------

  # loginctl enable-linger starts user@1000 (and with it Sway) as soon as
  # multi-user is up, which beat Home Manager activation: Sway then came up
  # on the stock package config, never started sway-session.target, and
  # selkies — wantedBy=graphical-session.target — stayed dead.
  systemd.services.linger-users = {
    after = [ "home-manager-${linuxUser}.service" ];
    wants = [ "home-manager-${linuxUser}.service" ];
  };

  # The minimal profile (via docker-image.nix) switches these off, but a
  # desktop needs them for xdg-open and icon lookups.
  xdg.mime.enable = lib.mkForce true;
  xdg.icons.enable = lib.mkForce true;

  # /var/log is the container's ephemeral layer, and the repo's journald
  # caps are gated on networkmanager.enable (false here). Audit=no because
  # a privileged pod has CAP_AUDIT_READ and would ingest the NODE's audit
  # stream.
  services.journald.settings.Journal = {
    Storage = "volatile";
    RuntimeMaxUse = "64M";
    RuntimeKeepFree = "64M";
    Audit = "no";
    # journald counts per system unit and per priority, so everything in
    # the session (user@1000.service) shares one budget. The default,
    # 10000 messages in 30 s, lets one looping unit replace the whole 64M
    # in about six minutes. 1000 is just above the busiest 30 s of a
    # normal start (about 900 info lines, most of them Sunshine probing
    # its encoders) and keeps roughly an hour of history whatever a unit
    # does. It is a ceiling, not a filter: the failure it was added for,
    # Sway logging a refused capture buffer 40 times a second because
    # pixelflux retries every 50 ms without giving up, runs at 1200 per
    # 30 s and is only trimmed by it. Per-unit limits (LogRateLimit*) and
    # LogFilterPatterns do not apply to user units.
    RateLimitIntervalSec = "30s";
    RateLimitBurst = 1000;
  };

  systemd.tmpfiles.rules = [
    # Home Manager picks $XDG_STATE_HOME/nix/profiles when it exists, which
    # keeps generations on the home PVC rather than the ephemeral layer.
    "d /home/${linuxUser}/.local 0755 ${linuxUser} users -"
    "d /home/${linuxUser}/.local/state 0755 ${linuxUser} users -"
    "d /home/${linuxUser}/.local/state/nix 0755 ${linuxUser} users -"
    "d /home/${linuxUser}/.local/state/nix/profiles 0755 ${linuxUser} users -"
    # fixSshPerms chmods this unconditionally and a fresh PVC has no ~/.ssh,
    # which aborts HM activation under set -e.
    "d /home/${linuxUser}/.ssh 0700 ${linuxUser} users -"
    "d /home/${linuxUser}/.ssh/config.d 0700 ${linuxUser} users -"
  ];

  # /var/lib/nixos/uid-map is on the ephemeral layer, so the UID is
  # reallocated every start; pin it or the PVC's files stop matching.
  #
  # Login password (sudo, swaylock, polkit prompts). No age key reaches the
  # cluster, so sops cannot deliver the hash the other hosts use; the pod
  # mounts it instead: a Kubernetes Secret with one key, `hash`, holding a
  # single crypt(3) line as written by mkpasswd (the same format as the
  # sops login-password-hash.txt), mounted read-only at
  # /var/lib/login-password.
  #
  # /etc/shadow lives on the container's ephemeral layer, so activation
  # creates the account on every pod start and reads the file then. A
  # missing file only logs "password file ... does not exist" and leaves
  # the account without a password, as before. Rotating the Secret takes
  # effect with the next pod start.
  users.users.${linuxUser} = {
    uid = 1000;
    hashedPasswordFile = "/var/lib/login-password/hash";
  };

  # --- Weight and dead ends ------------------------------------------------

  # personalWorkstation turns gaming on; multi-GB of closure (and srv1's
  # unbuildable-FOD lesson) with nothing to render it in a pod.
  desktop.gaming.enable = lib.mkForce false;
  virtualisation.podman.enable = lib.mkForce false;
  # Wants NetworkManager, which the container profile strips.
  lukasf.protonvpn.enable = lib.mkForce false;
  # No LLM backend in a streamed desktop; pure image weight.
  lukasf.llamaCpp.enable = lib.mkForce false;
  # No generation history in a pod, so the diff only ever fails activation.
  lukasf.nixosUpgradeDiff.enable = lib.mkForce false;

  home-manager.users.${linuxUser} = {
    # Home Manager removes the links of the previous generation by reading
    # that generation, and here it cannot: the generation it remembers on
    # the home volume is a store path of the previous image, which the new
    # image does not contain. Whatever the new profile no longer manages
    # (waybar.service, gammastep.service and swayosd.service after the move
    # to Noctalia, their .wants links, old dotfiles) then stays behind as a
    # link into nothing. Only broken links that point into a
    # home-manager-files store path are removed.
    home.activation.pruneStaleGenerationLinks =
      # Before reloadSystemd, so that the user manager no longer sees the
      # stale unit links when Home Manager reloads it.
      inputs.home-manager.lib.hm.dag.entryBetween [ "reloadSystemd" ] [ "linkGeneration" ] ''
        run find "$HOME" -xdev -maxdepth 6 -xtype l \
          -lname '/nix/store/*-home-manager-files/*' -print -delete
      '';
    # No age key reaches the cluster, and several of this module's
    # activation blocks run `sops -d` under the script-wide `set -e` — so
    # the whole Home Manager activation aborts before it ever links the
    # dotfiles. (Its ssh/gpg/Nextcloud/Cloudflare payloads are all things
    # this pod deliberately does without.)
    programs."sops-age".enable = lib.mkForce false;
    # swayidle's AC probe finds no /sys/class/power_supply entry, takes the
    # battery branch, locks after 5 minutes and asks logind to suspend the
    # node after 10. Even with a password on the account (see
    # hashedPasswordFile above) an idle lock buys nothing here: both ways in
    # authenticate before they show a pixel, and a lock that fires while
    # nobody is connected only adds a second prompt to every reconnect.
    # Super+Escape still locks by hand; it needs the password to get back.
    services.swayidle.enable = lib.mkForce false;
    programs.swaylock.enable = lib.mkForce false;
    # Output hotplug does not exist on a headless output; kanshi
    # restart-loops into a failed unit. (The night light is off through
    # desktop.sway.nightLight below.)
    services.kanshi.enable = lib.mkForce false;
    # Harvesting cluster-admin kubeconfigs over SSH from a browser-reachable
    # pod is not a thing we want; kubectl itself stays.
    programs.kubeconfig.refreshOnActivation = lib.mkForce false;
    # Wine plus two GitHub FODs, for a game that cannot run here.
    programs.icarusModManager.enable = lib.mkForce false;
    # Pin the headless output: wlroots' headless backend defaults to a
    # hardcoded 1280x720 with no mode set anywhere.
    wayland.windowManager.sway.config.output."HEADLESS-1".resolution = "1920x1080";
  };

  # No gamma control on a headless output. This used to be
  # services.gammastep.enable = false in the Home Manager block above, which
  # never matched: the Sway module defines its own gammastep unit, and that
  # one kept running and logged "Zero outputs support gamma adjustment"
  # every five seconds.
  desktop.sway.nightLight.enable = false;

  # PipeWire's X11 bell module connects to Xwayland, which Sway starts on
  # demand and which exits again when its last client leaves. The lost
  # connection is a fatal Xlib I/O error inside the PipeWire daemon: it
  # segfaulted about ten seconds after every Sunshine start, taking the
  # capture stream and the audio of the session with it. Nothing here needs
  # the X11 bell as a sound.
  services.pipewire.extraConfig.pipewire."10-no-x11-bell"."context.properties"."module.x11.bell" =
    false;

  # mesa ships radeonsi_drv_video for srv8's Renoir; add the Intel stack so
  # the same image also hardware-encodes when scheduled on srv2.
  hardware.graphics.extraPackages = with pkgs; [
    intel-media-driver
    libva-vdpau-driver
  ];
}
