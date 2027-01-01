{
  config,
  secrets,
  inputs,
  lib,
  ...
}:

let
  hostName = "srv9";
  clusterDomain = "lab.h4xx.io";
  prodApiHost = "srv8.lab.h4xx.io";
  # Hiesfelder: the uplink moved from the 10G SFP NIC (eno1np0, i40e) to the
  # onboard 1G RJ45 ports (i350, igb). Active-backup bond over both RJ45
  # ports so either one may be cabled; the bridge/bond MAC stays pinned so
  # the DHCP reservation keeps matching.
  managementBondMembers = [
    "eno3"
    "eno4"
  ];
  managementMac = "e4:43:4b:f2:1a:42";
  managementAddress = "10.3.30.31";
  managementGateway = "10.3.30.1";
  # Remote LUKS unlock: the initrd has no bond, and the router's DHCP
  # reservation for managementAddress is bound to managementMac — eno1np0's
  # burned-in address, which no RJ45 port presents in stage 1 (eno3 is
  # e4:43:4b:f2:1a:62 and drew a pool lease on 2026-11-11). Stage 1 therefore
  # gets a static address on eno3 via the kernel `ip=` parameter (consumed by
  # klibc ipconfig; the NixOS kernel has IP_PNP=n) and runs no DHCP at all.
  # boot.initrd.network.flushBeforeStage2 (default true) drops it again before
  # the bond takes the port over; in stage 2 the 40-eno3 bond-member unit
  # outranks the 70-eno3 unit systemd-network-generator derives from `ip=`.
  # Cable the first RJ45 port (Gb1/eno3) — remote unlock depends on it.
  initrdUnlockInterface = "eno3";
  systemDiskId = "scsi-35002538b11337b60";
  k3sTokenSecret = "${secrets.primary}/k3s-server-token.txt";
  loginPasswordHashSecret = "${secrets.primary}/login-password-hash.txt";
  hasK3sToken = builtins.pathExists k3sTokenSecret;
in
{
  imports = [
    inputs.disko.nixosModules.disko
    ../../common/default.nix
    ../common.nix
    ./hardware-configuration.nix
    ./disko.nix
  ];

  networking.hostName = hostName;
  shared.network.domain = clusterDomain;

  homelab.vlanBridges = {
    enable = true;
    uplink = "bond0";
    bond = {
      members = managementBondMembers;
      primary = "eno3";
    };
    mgmtMac = managementMac;
    # IoT VLAN presence for the hostNetwork Home Assistant pod (mDNS/Matter
    # backbone; see the HA migration plan in the second-brain vault).
    noGatewayDhcpBridges = [ "brvlan12" ];
  };

  # HA on the IoT VLAN: mDNS discovery now, MQTT + HA API for IoT devices at
  # cutover. Covers local vlan12 and the rue110 site (10.2.12.0/24 routes in
  # over wg-s2s-rue and arrives on this interface).
  networking.firewall.interfaces.brvlan12 = {
    allowedUDPPorts = [ 5353 ];
    allowedTCPPorts = [
      1883
      8123
    ];
  };

  # Cross-node traefik -> hostNetwork Home Assistant (8123): pod egress from
  # other nodes SNATs to their mgmt IPs and lands on brvlan30; same-node
  # traffic never leaves the host. Without this, ha.h4xx.io only works when
  # cloudflared happens to hit the traefik replica running on srv9.
  networking.firewall.interfaces.brvlan30.allowedTCPPorts = [ 8123 ];

  # L2 leg into the KIOSK IoT VLAN (10.1.12.0/24, the other site) for the WiFi
  # Matter bridges that stayed there (Aqara Hub M2, SwitchBot Hub 2): the
  # hostNetwork matter-server / HA zeroconf need mDNS + IPv6 link-local
  # adjacency. VXLAN to the kiosk RB5009, where `vxlan-iot-srv9` is a pvid-12
  # port in its bridge. Deliberately NOT bridged into brvlan12: merging the two
  # routers' VLAN12 with EoIP stormed the kiosk router on 2026-10-28.
  homelab.vxlanLegs.vxlan-iot-kiosk = {
    vni = 12;
    localAddress = managementAddress;
    remoteAddress = "10.1.30.1";
  };

  homelab.personalServer = {
    enable = true;
    managementPubKey = null;
    usePasswordAuth = false;
  };

  users.users = {
    root = {
      initialHashedPassword = lib.mkForce null;
      hashedPasswordFile = config.sops.secrets."srv9-login-password-hash".path;
      openssh.authorizedKeys.keyFiles = [ ./initrd-authorized.pub ];
    };
    nixos.openssh.authorizedKeys.keyFiles = [ ./initrd-authorized.pub ];
    lukasf = {
      isNormalUser = true;
      group = "users";
      extraGroups = [
        "sudo"
        "wheel"
      ];
      hashedPasswordFile = config.sops.secrets."srv9-login-password-hash".path;
    };
  };
  users.groups.sudo = { };

  boot = {
    loader = {
      systemd-boot.enable = true;
      efi.canTouchEfiVariables = true;
    };
    # <client-ip>:<server-ip>:<gateway>:<netmask>:<hostname>:<device>:<autoconf>
    kernelParams = lib.optionals (lib.versionOlder lib.trivial.release "26.11") [
      "ip=${managementAddress}::${managementGateway}:255.255.255.0:${hostName}:${initrdUnlockInterface}:off"
    ];
    initrd = {
      availableKernelModules = lib.mkAfter [
        "i40e"
        "igb"
        "megaraid_sas"
      ];
      kernelModules = [
        "i40e"
        "igb"
        "megaraid_sas"
      ];
      # The `ip=` line above is the whole stage-1 network config. With udhcpc
      # on, nixpkgs' initrd-network.nix loops `udhcpc -i $iface … <extraArgs>`
      # over every NIC in /sys/class/net; a trailing `-i eno3` only redirected
      # all four runs at eno3, whose own MAC has no reservation (pool lease).
      network = lib.optionalAttrs (lib.versionOlder lib.trivial.release "26.11") {
        udhcpc.enable = false;
      };
      luks.devices = lib.mkForce {
        cryptroot = {
          device = "/dev/disk/by-id/${systemDiskId}-part2";
          allowDiscards = true;
        };
      };
    };
  };

  # k8s node: no swap (etcd fsync latency + kubelet semantics); the disko
  # swap partition stays dormant.
  swapDevices = lib.mkForce [ ];

  # Stage 1 runs DHCP on every NIC while networking.useDHCP is on, regardless
  # of udhcpc.enable; with it off, only the per-interface DHCP entries remain
  # (the brvlan* bridges from homelab.vlanBridges and the stale eno1np0.*
  # VLAN entries in facter.json — none exist in the initrd, so they fail
  # instantly without a lease). Runtime no-op: every physical port already
  # has its own networkd unit — eno3/eno4 via the bond, and the uncabled 10G
  # ports below, which nixos-facter defaults to DHCP (each would otherwise
  # spend ~9 s at the unlock prompt waiting for a lease that never comes).
  networking.useDHCP = false;
  networking.interfaces = {
    eno1np0.useDHCP = false;
    eno2np1.useDHCP = false;
  };

  homelab.initrdSsh = {
    enable = true;
    authorizedKeyFile = ./initrd-authorized.pub;
    interface = initrdUnlockInterface;
    address = "${managementAddress}/24";
    gateway = managementGateway;
  };

  sops.secrets = {
    "flux-cluster-token" = {
      sopsFile = "${secrets.primary}/flux-cluster-bootstrap-token.txt";
      format = "binary";
    };
    "flux-sops-age-key" = {
      sopsFile = "${secrets.primary}/flux-sops-age.key";
      format = "binary";
    };
    "srv9-login-password-hash" = {
      sopsFile = loginPasswordHashSecret;
      format = "binary";
      neededForUsers = true;
    };
    "k3s-server-token" = lib.mkIf hasK3sToken {
      sopsFile = k3sTokenSecret;
      format = "binary";
      mode = "0400";
      owner = "root";
    };
  };

  homelab.longhornDisks = {
    enable = true;
    sopsFile = "${secrets.profileShared}/luks/srv9-longhorn.txt";
    mode = "0755";
  };

  homelab.kubernetes = lib.mkIf hasK3sToken {
    enable = true;
    longhorn.enable = true;
    embeddedRegistry = true;
    # Flux bootstrap ownership moved here from srv2 (2026-09-21, srv2 etcd
    # demotion). Idempotent: only (re)creates the flux-system source if absent.
    gitops = {
      enable = true;
      repoURL = "https://github.com/lukasfriedhoff/flux-cluster.git";
      branch = "main";
      path = "./overlays/homelab";
      tokenFile = config.sops.secrets."flux-cluster-token".path;
      sopsAgeKeyFile = config.sops.secrets."flux-sops-age-key".path;
      username = "lukasfriedhoff";
      sourceName = "flux-cluster";
      kustomizationName = "homelab";
    };
    # Dual Xeon Gold R740xd: the node heavy batch work should land on.
    powerClass = "performance";
    # The cloud desktop (Sunshine, uinput) schedules on performance nodes.
    ignoreCtrlAltDel = true;
    # Control-plane peer: joins srv2's embedded etcd. srv2 must be migrated
    # off sqlite (clusterInit) before this role change is deployed
    # (docs/deployment/k3s-ha-migration.md).
    role = "server";
    serverAddr = "https://${prodApiHost}:6443";
    tokenFile = config.sops.secrets."k3s-server-token".path;
    nodeName = hostName;
    nodeIP = managementAddress;
    tlsSans = [
      "prod.k8s.lab.h4xx.io"
      "srv9.lab.h4xx.io"
      "srv9"
      managementAddress
    ];
    extraFlags = [ "--kubelet-arg=max-pods=250" ];
  };
}
