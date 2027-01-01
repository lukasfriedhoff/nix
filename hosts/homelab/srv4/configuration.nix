{
  config,
  secrets,
  inputs,
  lib,
  pkgs,
  ...
}:

let
  hostName = "srv4";
  clusterDomain = "lab.h4xx.io";
  kioskVlans = (import ../../../resources/homelab/networks.nix).sites.kiosk.vlans;
  # srv4 stayed at the kiosk site when the cluster moved to Hiesfelder and
  # reaches it over the site-to-site tunnel. Its two cabled 10G ports are
  # trunks: management (30), server (20) and storage (40) arrive tagged on
  # both, checked from the installer on 2026-12-26. The kiosk router routes
  # the management network to the cluster already.
  prodApiHost = "srv9.lab.h4xx.io";
  uplinkMembers = [
    "enp1s0f0"
    "enp1s0f1"
  ];
  uplinkMac = "0c:c4:7a:d3:0b:a4";
  # No DHCP reservations exist for this host; the three addresses were free
  # on 2026-12-26 (no answer, no lease on the kiosk router).
  nodeAddress = "10.1.30.14";
  serverAddress = "10.1.20.14";
  storageAddress = "10.1.40.14";
  # WireGuard MTU of the site-to-site tunnel every packet to another node
  # crosses. flannel takes the MTU of the interface holding the node IP minus
  # 50 for VXLAN, so pods here get 1370 and nothing has to be fragmented.
  tunnelMtu = 1420;
  # Stage 1 (remote LUKS unlock) cannot use the tagged management VLAN: the
  # scripted initrd configures plain interfaces only (kernel `ip=`, klibc
  # ipconfig). It uses the UNTAGGED network of the first port instead, which
  # is the lab VLAN 5. The address is the one DHCP has always given this MAC
  # there; the gateway is the kiosk router's own address in that network
  # (the DHCP gateway 10.0.11.254 is a NATing lab router). The running
  # system keeps nothing in that network.
  initrdInterface = "enp1s0f0";
  initrdAddress = "10.0.10.104";
  initrdNetmask = "255.255.254.0";
  initrdGateway = "10.0.10.1";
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

  # Active-backup bond over both trunk ports, the three kiosk networks as
  # tagged VLANs with fixed addresses, default route via management.
  homelab.vlanBridges = {
    enable = true;
    uplink = "bond0";
    bond = {
      members = uplinkMembers;
      primary = "enp1s0f0";
    };
    mgmtMac = uplinkMac;
    vlans = kioskVlans;
    mgmtTagged = true;
    staticAddresses = {
      mgmt = "${nodeAddress}/24";
      server = "${serverAddress}/24";
      storage = "${storageAddress}/24";
    };
    mgmtMtu = tunnelMtu;
  };

  # No DHCP anywhere: nixos-facter defaults every physical port to DHCP, and
  # each uncabled one would wait for a lease at the unlock prompt.
  networking.useDHCP = false;
  networking.interfaces = {
    enp3s0f0.useDHCP = false;
    enp3s0f1.useDHCP = false;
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
    # Remote LUKS unlock: stage 1 gets a static address through the kernel
    # `ip=` parameter (klibc ipconfig) and runs no DHCP, as on srv9, but in
    # the untagged lab network (see initrdAddress above). Unlock therefore
    # goes to ${initrdAddress}:2222, not to the node address.
    # boot.initrd.network.flushBeforeStage2 drops the address again before
    # the bond takes the port over.
    # <client-ip>:<server-ip>:<gateway>:<netmask>:<hostname>:<device>:<autoconf>
    kernelParams = lib.optionals (lib.versionOlder lib.trivial.release "26.11") [
      "ip=${initrdAddress}::${initrdGateway}:${initrdNetmask}:${hostName}:${initrdInterface}:off"
    ];
    initrd = {
      availableKernelModules = lib.mkAfter [
        "ixgbe"
        "mpt3sas"
        "nvme"
      ];
      # ixgbe must be loaded before the stage-1 network setup runs.
      kernelModules = [ "ixgbe" ];
      network = lib.optionalAttrs (lib.versionOlder lib.trivial.release "26.11") {
        udhcpc.enable = false;
      };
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
    interface = initrdInterface;
    address = "${initrdAddress}/23";
    gateway = initrdGateway;
  };

  # k8s node: no swap.
  swapDevices = lib.mkForce [ ];

  # Radeon RX 7900 XTX: the node Jellyfin (VAAPI) and the cloud desktop move
  # to. amdgpu needs its firmware blobs; Mesa provides the VAAPI driver for
  # anything that renders on the host. Pods bring their own userspace.
  hardware.enableRedistributableFirmware = true;
  hardware.graphics.enable = true;

  # Tools to look at the GPU from the host. There is no NVIDIA card in this
  # machine, so no nvidia-smi: nvtop (AMD build) is the equivalent, live or
  # one-shot as JSON with `nvtop -s`. rocm-smi runs but reports N/A for
  # temperature, power and clocks on this card (checked 2026-12-27).
  environment.systemPackages = with pkgs; [
    nvtopPackages.amd # utilisation, memory, temperature, power, per-process
    rocmPackages.rocm-smi
    amdgpu_top # detailed engine and memory usage
    radeontop
    libva-utils # vainfo: which codecs the GPU can decode and encode
    vulkan-tools # vulkaninfo
    clinfo
    lm_sensors
    pciutils # lspci
  ];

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
    extraFlags = [
      "--kubelet-arg=max-pods=250"
      # The other nodes sit at Hiesfelder, 21 ms away through the tunnel. An
      # empty 88-thread node would otherwise attract whatever reschedules
      # next, volumes and database traffic included. Only workloads that
      # tolerate this taint land here (Jellyfin and the cloud desktop are
      # planned); DaemonSets that should run here need the toleration too.
      # k3s applies node taints at first registration only.
      "--node-taint=h4xx.io/site=kiosk:NoSchedule"
    ];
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
