{
  config,
  secrets,
  inputs,
  lib,
  ...
}:

let
  hostName = "srv4";
  clusterDomain = "lab.h4xx.io";
  # srv4 stayed at the kiosk site when the cluster moved to Hiesfelder. It
  # sits in the lab network (VLAN 5, 10.0.10.0/23) behind the TP-Link lab
  # switch and reaches the cluster over the site-to-site tunnel.
  prodApiHost = "srv9.lab.h4xx.io";
  uplinkInterface = "enp1s0f0";
  uplinkMac = "0c:c4:7a:d3:0b:a4";
  nodeAddress = "10.0.10.104";
  nodePrefixLength = 23;
  nodeNetmask = "255.255.254.0";
  # The kiosk RB5009, not the TP-Link lab router at 10.0.11.254 that DHCP
  # hands out: that one NATs (connections from this network arrive elsewhere
  # as 192.168.88.254), which a Kubernetes node must not sit behind.
  nodeGateway = "10.0.10.1";
  k3sTokenSecret = "${secrets.primary}/k3s-server-token.txt";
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

  networking.extraHosts = ''
    ${nodeAddress} srv4 srv4.lab.h4xx.io
  '';

  # One static address on the first 10G port. No DHCP anywhere: the lease
  # would bring the NATing gateway back, and nixos-facter defaults every
  # physical port to DHCP (each uncabled one then waits for a lease at the
  # unlock prompt).
  networking.useDHCP = false;
  networking.interfaces = {
    enp1s0f0.useDHCP = false;
    enp1s0f1.useDHCP = false;
    enp3s0f0.useDHCP = false;
    enp3s0f1.useDHCP = false;
  };
  systemd.network.networks."10-uplink" = {
    matchConfig.MACAddress = uplinkMac;
    address = [ "${nodeAddress}/${toString nodePrefixLength}" ];
    routes = [ { Gateway = nodeGateway; } ];
    dns = [ nodeGateway ];
    domains = [ clusterDomain ];
    linkConfig.RequiredForOnline = "routable";
  };

  homelab.personalServer = {
    enable = true;
    managementPubKey = null;
    usePasswordAuth = false;
  };

  users.groups.sudo = { };
  users.users = {
    root = {
      initialHashedPassword = lib.mkForce null;
      hashedPasswordFile = config.sops.secrets."login-password-hash".path;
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
      hashedPasswordFile = config.sops.secrets."login-password-hash".path;
    };
  };

  boot = {
    loader = {
      systemd-boot.enable = true;
      efi.canTouchEfiVariables = true;
    };
    # Remote LUKS unlock: stage 1 gets the node's static address through the
    # kernel `ip=` parameter (klibc ipconfig) and runs no DHCP, as on srv9.
    # <client-ip>:<server-ip>:<gateway>:<netmask>:<hostname>:<device>:<autoconf>
    kernelParams = [
      "ip=${nodeAddress}::${nodeGateway}:${nodeNetmask}:${hostName}:${uplinkInterface}:off"
    ];
    initrd = {
      availableKernelModules = lib.mkAfter [
        "ixgbe"
        "mpt3sas"
        "nvme"
      ];
      # ixgbe must be loaded before the stage-1 network setup runs.
      kernelModules = [ "ixgbe" ];
      network.udhcpc.enable = false;
      # Only cryptroot is unlocked in initrd. Disko registers every LUKS
      # content type in boot.initrd.luks.devices, which would make stage 1
      # ask for eight Longhorn passphrases before the root prompt. Those are
      # unlocked in stage 2 by srv4-longhorn-disks.service.
      luks.devices = lib.mkForce {
        cryptroot = {
          device = "/dev/disk/by-partlabel/disk-main-root";
          allowDiscards = true;
        };
      };
    };
  };

  homelab.initrdSsh = {
    enable = true;
    authorizedKeyFile = ./initrd-authorized.pub;
  };

  # k8s node: no swap.
  swapDevices = lib.mkForce [ ];

  # Radeon RX 7900 XTX: the node Jellyfin (VAAPI) and the cloud desktop move
  # to. amdgpu needs its firmware blobs; Mesa provides the VAAPI driver for
  # anything that renders on the host. Pods bring their own userspace.
  hardware.enableRedistributableFirmware = true;
  hardware.graphics.enable = true;

  # The data disks are formatted and mounted for Longhorn already, but the
  # node must not receive replicas yet: every write would cross the tunnel
  # to the other site. Scheduling is switched off per disk in flux-cluster
  # (longhorn-node-config/node-srv4.yaml) before the node joins.
  homelab.longhornDisks = {
    enable = true;
    sopsFile = "${secrets.profileShared}/luks/srv4-longhorn.txt";
  };

  homelab.kubernetes = lib.mkIf hasK3sToken {
    enable = true;
    longhorn.enable = true;
    # Worker only: etcd stays on the three servers at Hiesfelder. An agent
    # must not set gitops (the servers bootstrap Flux).
    role = "agent";
    serverAddr = "https://${prodApiHost}:6443";
    tokenFile = config.sops.secrets."k3s-server-token".path;
    nodeName = hostName;
    nodeIP = nodeAddress;
    # Dual E5-2699A v4 with 314 GB RAM.
    powerClass = "performance";
    # The cloud desktop (Sunshine, uinput) is meant to move here.
    ignoreCtrlAltDel = true;
    # Lets workloads that belong next to the kiosk NAS select this site.
    # gpu.* labels and the GPU taint derive from ./facter.json.
    nodeLabels = [ "h4xx.io/site=kiosk" ];
    extraFlags = [ "--kubelet-arg=max-pods=250" ];
  };

  sops.secrets = {
    "k3s-server-token" = lib.mkIf hasK3sToken {
      sopsFile = k3sTokenSecret;
      format = "binary";
      mode = "0400";
      owner = "root";
    };
    "login-password-hash" = {
      sopsFile = "${secrets.profileShared}/login-password-hash.txt";
      format = "binary";
      neededForUsers = true;
    };
  };
}
