{
  config,
  lib,
  pkgs,
  secrets ? { },
  myLib ? import ../../../../lib { inherit lib; },
  ...
}:

let
  cfg = config.homelab.kubernetes;
  inherit (lib)
    mkEnableOption
    mkIf
    mkMerge
    mkOption
    types
    ;

  # h4xx.io/gpu.* node labels derived from the host's nixos-facter report.
  # Only render-capable vendors count; BMC framebuffers (ASPEED 1a03,
  # Matrox 102b on the Dell) are display-only and deliberately excluded, so
  # absence of a label means absence of the capability and workloads select
  # on presence (e.g. nodeSelector h4xx.io/gpu.vaapi: "true").
  gpuVendors = {
    "8086" = "intel";
    "1002" = "amd";
    "10de" = "nvidia";
  };
  facterGraphics = lib.attrByPath [ "hardware" "graphics_card" ] [ ] (
    config.hardware.facter.report or { }
  );
  realGpus = lib.filter (g: gpuVendors ? "${g.vendor.hex or ""}") facterGraphics;
  gpuVendor = if realGpus == [ ] then null else gpuVendors.${(lib.head realGpus).vendor.hex};
  derivedGpuLabels = lib.optionals (gpuVendor != null) (
    [
      "h4xx.io/gpu.present=true"
      "h4xx.io/gpu.vendor=${gpuVendor}"
    ]
    # NVIDIA encodes via NVENC, not VA-API; grow a gpu.nvenc label when a
    # consumer exists.
    ++ lib.optional (gpuVendor == "intel" || gpuVendor == "amd") "h4xx.io/gpu.vaapi=true"
  );

  # kubelet re-asserts labels on restart but never removes dropped ones;
  # deleting a label here needs a one-time `kubectl label node <n> <key>-`.
  effectiveNodeLabels = lib.unique (
    cfg.nodeLabels
    ++ derivedGpuLabels
    ++ lib.optional (cfg.powerClass != null) "h4xx.io/power.class=${cfg.powerClass}"
  );

  # GPU nodes repel everything that does not need the GPU, softly: the
  # scheduler places ordinary pods elsewhere while other nodes have room, but
  # DaemonSets, spread constraints (CNPG instances) and GPU consumers (which
  # select h4xx.io/gpu.* labels) still land here. k3s applies --node-taint
  # only at node registration; on an existing node set it once with
  # `kubectl taint node <n> h4xx.io/gpu=true:PreferNoSchedule`.
  effectiveNodeTaints = lib.optional (
    cfg.gpuTaint && gpuVendor != null
  ) "h4xx.io/gpu=true:PreferNoSchedule";

  # open-iscsi drops node parameters between releases: 2.1.12 removed
  # node.session.conn_reopen_log_freq, which 2.1.11 had written into every
  # record under /etc/iscsi/nodes. iscsiadm then rejects the *whole* tree as
  # invalid and exits 7, so Longhorn's engine frontend cannot start and every
  # volume on the node is stuck "attaching" with an empty /dev/longhorn.
  #
  # Only three stale records were enough to take srv9 out entirely. Records are
  # recreated on the next attach, so purging them is safe and self-healing —
  # which matters because every node still on the older open-iscsi will hit
  # this the moment it upgrades.
  purgeIncompatibleIscsiNodes = pkgs.writeShellScript "purge-incompatible-iscsi-nodes" ''
    set -u
    nodes=/etc/iscsi/nodes
    [ -d "$nodes" ] || exit 0

    # A healthy tree (or a genuinely empty one) needs no action. Note that
    # "No records found" is also a non-zero exit, hence matching on the text
    # rather than the status.
    # Deliberately the package this system activates, not an arbitrary one:
    # the records must be judged by the exact iscsiadm that will read them.
    err="$(${config.services.openiscsi.package}/bin/iscsiadm -m node -o show 2>&1 >/dev/null || true)"
    case "$err" in
      *"Unknown parameter name"*)
        echo "iscsid: purging /etc/iscsi/nodes records rejected by this open-iscsi version"
        rm -rf "''${nodes:?}"/* || true
        ;;
    esac
    exit 0
  '';

  isK3s = cfg.distribution == "k3s";
  isRke2 = cfg.distribution == "rke2";
  isServer = cfg.role == "server";
  serviceName = if isK3s then "k3s" else "rke2-${cfg.role}";
  kubeconfig = if isK3s then "/etc/rancher/k3s/k3s.yaml" else "/etc/rancher/rke2/rke2.yaml";

  primaryRoot = secrets.primary or secrets.root or null;
  resolveSecret =
    path:
    myLib.resolveSecretPath {
      root = primaryRoot;
      inherit path;
    };

  gitAuthSecretName = "${cfg.gitops.sourceName}-auth";
  tlsSanFlags = map (san: "--tls-san=${san}") cfg.tlsSans;

  fluxBin = lib.getExe pkgs.fluxcd;
  kubectlBin = lib.getExe pkgs.kubectl;
in
{
  options.homelab.kubernetes = {
    enable = mkEnableOption "Kubernetes node managed by k3s or RKE2";

    distribution = mkOption {
      type = types.enum [
        "k3s"
        "rke2"
      ];
      default = "k3s";
      description = "Kubernetes distribution to run.";
    };

    role = mkOption {
      type = types.enum [
        "server"
        "agent"
      ];
      default = "server";
      description = "Whether this node is a Kubernetes server or agent.";
    };

    serverAddr = mkOption {
      type = types.nullOr types.str;
      default = null;
      example = "https://192.168.124.10:9345";
      description = "Registration endpoint used when joining an existing cluster.";
    };

    clusterInit = mkOption {
      type = types.bool;
      default = false;
      description = "Initialize a new HA cluster using the embedded etcd datastore (k3s servers only).";
    };

    embeddedRegistry = mkOption {
      type = types.bool;
      default = false;
      description = "Enable k3s' embedded Spegel registry mirror (P2P image cache between nodes).";
    };

    tokenFile = mkOption {
      type = types.nullOr types.str;
      default = null;
      description = "Absolute path to the shared cluster token.";
    };

    nodeName = mkOption {
      type = types.nullOr types.str;
      default = null;
      description = "Kubernetes node name. Defaults to the NixOS hostname.";
    };

    nodeIP = mkOption {
      type = types.nullOr types.str;
      default = null;
      description = "IPv4 or IPv6 address advertised by the node.";
    };

    nodeLabels = mkOption {
      type = types.listOf types.str;
      default = [ ];
      example = [ "h4xx.io/gpu.vendor=virtual" ];
      description = "Extra labels registered on the Kubernetes node, on top of the h4xx.io/* labels derived from the facter report and powerClass.";
    };

    gpuTaint = mkOption {
      type = types.bool;
      default = true;
      description = "Taint nodes with a render-capable GPU (per the facter report) h4xx.io/gpu=true:PreferNoSchedule, so pods that do not need the GPU prefer other nodes.";
    };

    powerClass = mkOption {
      type = types.nullOr (
        types.enum [
          "performance"
          "efficient"
        ]
      );
      default = null;
      description = "h4xx.io/power.class node label: heavy batch work (builds, transcode) is steered to `performance` nodes, always-on light services fit `efficient` ones.";
    };

    ignoreCtrlAltDel = mkEnableOption ''
      ignoring Ctrl+Alt+Del on the node's console. Needed where a privileged
      pod injects input through uinput (the cloud desktop's Sunshine): uinput
      devices are not namespaced, so the node's own kernel sees that virtual
      keyboard and a Ctrl+Alt+Del typed into the streamed desktop would
      reboot the node
    '';

    tlsSans = mkOption {
      type = types.listOf types.str;
      default = [ ];
      description = "Additional names and addresses included in the API server certificate.";
    };

    extraFlags = mkOption {
      type = types.listOf types.str;
      default = [ ];
      description = "Additional distribution-specific command-line flags.";
    };

    longhorn.enable = mkEnableOption "Longhorn node prerequisites (open-iscsi + NFS client support)";

    rke2 = {
      cni = mkOption {
        type = types.enum [
          "none"
          "canal"
          "cilium"
          "calico"
          "flannel"
        ];
        default = "canal";
        description = "CNI deployed by RKE2.";
      };

      disable = mkOption {
        type = types.listOf types.str;
        default = [ "rke2-ingress-nginx" ];
        description = "Bundled RKE2 components to disable.";
      };

      cisHardening = mkOption {
        type = types.bool;
        default = false;
        description = "Enable the RKE2 CIS profile and NixOS hardening prerequisites.";
      };
    };

    highAvailability = {
      enable = mkEnableOption "a keepalived registration and API virtual IP";

      virtualIP = mkOption {
        type = types.nullOr types.str;
        default = null;
        example = "192.168.124.10";
        description = "Stable registration and Kubernetes API address.";
      };

      virtualIPPrefixLength = mkOption {
        type = types.ints.between 0 128;
        default = 24;
        description = "Network prefix length used when assigning the virtual IP.";
      };

      interface = mkOption {
        type = types.str;
        default = "enp1s0";
        description = "Interface that owns the virtual IP.";
      };

      nodeIPs = mkOption {
        type = types.listOf types.str;
        default = [ ];
        description = "Addresses of all keepalived peers, including this node.";
      };

      priority = mkOption {
        type = types.ints.between 1 255;
        default = 100;
        description = "Keepalived election priority for this node.";
      };

      virtualRouterId = mkOption {
        type = types.ints.between 1 255;
        default = 52;
        description = "VRRP router identifier shared by the cluster nodes.";
      };
    };

    gitops = {
      enable = mkEnableOption "FluxCD GitOps bootstrap";
      repoURL = mkOption {
        type = types.nullOr types.str;
        default = null;
        example = "ssh://git@github.com/lukasfriedhoff/gitops.git";
        description = "Git repository URL containing Flux manifests.";
      };
      branch = mkOption {
        type = types.str;
        default = "main";
        description = "Git branch Flux should track.";
      };
      path = mkOption {
        type = types.str;
        default = "./clusters/<cluster-name>";
        description = "Kustomization path within the GitOps repository.";
      };
      interval = mkOption {
        type = types.str;
        default = "1m";
        description = "Flux reconciliation interval (e.g. 1m, 5m).";
      };
      sshKeyFile = mkOption {
        type = types.nullOr types.str;
        default = null;
        description = "Path (absolute or relative to secrets.primary) to the Flux SSH deploy key.";
      };
      tokenFile = mkOption {
        type = types.nullOr types.str;
        default = null;
        description = "Path to a file containing GitHub PAT for HTTPS authentication.";
      };
      sopsAgeKeyFile = mkOption {
        type = types.nullOr types.str;
        default = null;
        description = "Path to an Age private key file used to create/update flux-system/sops-age.";
      };
      username = mkOption {
        type = types.str;
        default = "git";
        description = "Username for HTTPS authentication (typically GitHub username or 'git').";
      };
      sourceName = mkOption {
        type = types.str;
        default = "gitops";
        description = "Flux GitRepository name.";
      };
      kustomizationName = mkOption {
        type = types.str;
        default = "gitops";
        description = "Flux Kustomization name.";
      };
    };
  };

  config = mkIf cfg.enable (mkMerge [
    (mkIf cfg.ignoreCtrlAltDel {
      # ctrl-alt-del.target is a symlink NixOS writes from ctrlAltDelUnit, so
      # masking it means pointing that symlink at /dev/null (disabling the
      # target unit instead collides with the symlink and fails the build).
      # A single press then does nothing. The burst action is
      # separate (seven presses in two seconds force an immediate reboot by
      # default) and has to be switched off as well.
      systemd.ctrlAltDelUnit = "/dev/null";
      systemd.settings.Manager.CtrlAltDelBurstAction = "none";
    })
    {
      assertions = [
        {
          assertion = !cfg.gitops.enable || cfg.gitops.repoURL != null;
          message = "homelab.kubernetes.gitops.repoURL must be set when GitOps is enabled.";
        }
        {
          assertion = !cfg.gitops.enable || isServer;
          message = "homelab.kubernetes.gitops can only run on a server node.";
        }
        {
          assertion = cfg.role != "agent" || (cfg.serverAddr != null && cfg.tokenFile != null);
          message = "Kubernetes agents require homelab.kubernetes.serverAddr and tokenFile.";
        }
        {
          assertion = !cfg.clusterInit || (isK3s && isServer);
          message = "homelab.kubernetes.clusterInit is only supported on k3s server nodes.";
        }
        {
          assertion = cfg.serverAddr == null || cfg.tokenFile != null;
          message = "Kubernetes nodes joining through serverAddr require homelab.kubernetes.tokenFile.";
        }
        {
          assertion = cfg.gitops.sshKeyFile == null || cfg.gitops.tokenFile == null;
          message = "Configure only one of homelab.kubernetes.gitops.sshKeyFile or tokenFile.";
        }
        {
          assertion = !cfg.highAvailability.enable || (isRke2 && isServer);
          message = "homelab.kubernetes.highAvailability is supported on RKE2 server nodes.";
        }
        {
          assertion = !cfg.highAvailability.enable || cfg.highAvailability.virtualIP != null;
          message = "homelab.kubernetes.highAvailability.virtualIP must be set.";
        }
        {
          assertion = !cfg.highAvailability.enable || cfg.nodeIP != null;
          message = "homelab.kubernetes.nodeIP must be set when high availability is enabled.";
        }
        {
          assertion =
            !cfg.highAvailability.enable || builtins.elem cfg.highAvailability.virtualIP cfg.tlsSans;
          message = "The high-availability virtual IP must be included in homelab.kubernetes.tlsSans.";
        }
        {
          assertion =
            !cfg.highAvailability.enable
            || (
              builtins.length cfg.highAvailability.nodeIPs >= 2
              && builtins.elem cfg.nodeIP cfg.highAvailability.nodeIPs
            );
          message = "highAvailability.nodeIPs must include this nodeIP and at least one peer.";
        }
      ];

      boot.kernelModules = [
        "br_netfilter"
        "rbd"
        "nbd"
      ];
      boot.kernel.sysctl = {
        "net.ipv4.ip_forward" = 1;
        "net.bridge.bridge-nf-call-iptables" = 1;
        "net.bridge.bridge-nf-call-ip6tables" = 1;
      };
      swapDevices = lib.mkForce [ ];

      environment.systemPackages =
        with pkgs;
        [
          kubectl
          fluxcd
          git
          cilium-cli
        ]
        ++ lib.optionals cfg.longhorn.enable [
          nfs-utils
        ];

      services.openiscsi = mkIf cfg.longhorn.enable {
        enable = true;
        name = lib.mkDefault "iqn.2026-04.io.h4xx.${config.networking.hostName}:longhorn";
      };
      systemd.sockets.iscsid = mkIf cfg.longhorn.enable {
        enable = lib.mkForce false;
      };
      systemd.services.iscsid = mkIf cfg.longhorn.enable {
        serviceConfig.ExecStartPre = lib.mkBefore [
          "-${pkgs.procps}/bin/pkill -x iscsid"
          "-${purgeIncompatibleIscsiNodes}"
        ];
      };
      boot.supportedFilesystems = lib.optionals cfg.longhorn.enable [
        "nfs"
        "nfs4"
      ];

      systemd.tmpfiles.rules = lib.optionals cfg.longhorn.enable [
        "L+ /bin/mount - - - - /run/wrappers/bin/mount"
        "L+ /usr/bin/mount - - - - /run/wrappers/bin/mount"
        "L+ /usr/bin/iscsiadm - - - - /run/current-system/sw/bin/iscsiadm"
        "L+ /sbin/iscsiadm - - - - /run/current-system/sw/bin/iscsiadm"
        "L+ /sbin/mount.nfs - - - - /run/current-system/sw/bin/mount.nfs"
        "L+ /sbin/mount.nfs4 - - - - /run/current-system/sw/bin/mount.nfs4"
      ];

      networking.firewall = {
        allowedTCPPorts = lib.mkAfter (
          [
            6443
            2379
            2380
            10250
            # MetalLB speaker memberlist. Blocked, every speaker forms its own
            # one-node cluster and ALL of them answer ARP for EVERY VIP
            # (split-brain, found 2026-09-21: three MACs answering for the
            # apiserver VIP).
            7946
            # node_exporter. The monitoring DaemonSet runs with hostNetwork, so
            # its listener is on the host and the node firewall applies. Without
            # this the pod runs and reports healthy while every scrape fails —
            # srv2 and srv8 served no node metrics at all (no CPU, memory, disk
            # or network) and the node-exporter dashboards covered one node out
            # of three, which is also why disk-pressure alerts only ever fired
            # for the node that happened to be reachable.
            9100
          ]
          ++ lib.optional isRke2 9345
          ++ lib.optional isRke2 2381
        );
        allowedUDPPorts = lib.mkAfter (
          [
            8472
            51820
            # MetalLB memberlist (see allowedTCPPorts)
            7946
          ]
          ++ lib.optional isRke2 51821
        );
        checkReversePath = "loose";
      };
    }

    (mkIf isK3s {
      services.k3s = {
        enable = true;
        # Kubernetes minor the fleet runs (1.36.4+k3s1 since 2026-11-11, rolled one
        # etcd node at a time). nixpkgs' plain `k3s` lags a minor behind; bump this
        # here, never per host, and roll it the same way.
        package = lib.mkDefault pkgs.k3s_1_36;
        inherit (cfg) role clusterInit;
        nodeLabel = effectiveNodeLabels;
        nodeTaint = effectiveNodeTaints;
        # --disable, --write-kubeconfig-mode and --tls-san are server-only
        # k3s flags; agents reject them.
        extraFlags = lib.concatStringsSep " " (
          lib.optionals isServer [
            "--disable traefik"
            "--disable servicelb"
            "--write-kubeconfig-mode 640"
          ]
          ++ lib.optional (isServer && cfg.embeddedRegistry) "--embedded-registry"
          ++ lib.optionals isServer tlsSanFlags
          ++ cfg.extraFlags
        );
      }
      // lib.optionalAttrs (cfg.tokenFile != null) {
        inherit (cfg) tokenFile;
      }
      // lib.optionalAttrs (cfg.nodeName != null) {
        inherit (cfg) nodeName;
      }
      // lib.optionalAttrs (cfg.nodeIP != null) {
        inherit (cfg) nodeIP;
      }
      // lib.optionalAttrs (cfg.serverAddr != null) {
        inherit (cfg) serverAddr;
      };
    })

    (mkIf isRke2 {
      services.rke2 = {
        enable = true;
        inherit (cfg) role;
        nodeLabel = effectiveNodeLabels;
        nodeTaint = effectiveNodeTaints;
        inherit (cfg.rke2) cisHardening;
        extraFlags = [
          "--write-kubeconfig-mode=0640"
        ]
        ++ tlsSanFlags
        ++ cfg.extraFlags;
      }
      // lib.optionalAttrs (cfg.tokenFile != null) {
        inherit (cfg) tokenFile;
      }
      // lib.optionalAttrs (cfg.nodeName != null) {
        inherit (cfg) nodeName;
      }
      // lib.optionalAttrs (cfg.nodeIP != null) {
        inherit (cfg) nodeIP;
      }
      // lib.optionalAttrs isServer {
        inherit (cfg.rke2) cni disable;
      }
      // lib.optionalAttrs (cfg.serverAddr != null) {
        inherit (cfg) serverAddr;
      };
    })

    (mkIf cfg.highAvailability.enable {
      services.keepalived = {
        enable = true;
        openFirewall = true;
        vrrpScripts.check-rke2 = {
          script = "${pkgs.systemd}/bin/systemctl is-active --quiet rke2-server.service";
          interval = 2;
          timeout = 2;
          rise = 2;
          fall = 2;
          user = "root";
        };
        vrrpInstances.rke2-api = {
          interface = cfg.highAvailability.interface;
          state = "BACKUP";
          inherit (cfg.highAvailability) priority virtualRouterId;
          unicastSrcIp = cfg.nodeIP;
          unicastPeers = builtins.filter (ip: ip != cfg.nodeIP) cfg.highAvailability.nodeIPs;
          virtualIps = [
            {
              addr = "${cfg.highAvailability.virtualIP}/${toString cfg.highAvailability.virtualIPPrefixLength}";
              dev = cfg.highAvailability.interface;
            }
          ];
          trackScripts = [ "check-rke2" ];
        };
      };
    })

    (mkIf cfg.gitops.enable {
      systemd.services.flux-gitops = {
        description = "FluxCD GitOps bootstrap";
        after = [
          "network-online.target"
          "${serviceName}.service"
        ];
        requires = [ "${serviceName}.service" ];
        wants = [ "network-online.target" ];
        environment = {
          KUBECONFIG = kubeconfig;
        };
        serviceConfig = {
          Type = "oneshot";
          RemainAfterExit = true;
          Restart = "on-failure";
          RestartSec = "30s";
          ExecStart = pkgs.writeShellScript "flux-gitops-bootstrap" ''
            set -euo pipefail

            api_ready=false
            for ((attempt = 1; attempt <= 120; attempt++)); do
              if [[ -r ${kubeconfig} ]] \
                && ${kubectlBin} --kubeconfig ${kubeconfig} get --raw=/readyz >/dev/null 2>&1; then
                api_ready=true
                break
              fi
              ${pkgs.coreutils}/bin/sleep 5
            done
            if [[ "$api_ready" != true ]]; then
              echo "Kubernetes API did not become ready through ${kubeconfig}" >&2
              exit 1
            fi

            if ! ${kubectlBin} --kubeconfig ${kubeconfig} get namespace flux-system >/dev/null 2>&1; then
              ${fluxBin} install --namespace flux-system
            fi

            ${lib.optionalString (cfg.gitops.sopsAgeKeyFile != null) ''
              ${kubectlBin} --kubeconfig ${kubeconfig} --namespace flux-system \
                create secret generic sops-age \
                --from-file=age.agekey=${resolveSecret cfg.gitops.sopsAgeKeyFile} \
                --dry-run=client -o yaml \
                | ${kubectlBin} --kubeconfig ${kubeconfig} apply -f -
            ''}

            ${
              if cfg.gitops.sshKeyFile != null && cfg.gitops.tokenFile == null then
                ''
                  if ! ${fluxBin} --namespace flux-system get sources git ${cfg.gitops.sourceName} >/dev/null 2>&1; then
                    ${fluxBin} create source git ${cfg.gitops.sourceName} \
                      --url=${cfg.gitops.repoURL} \
                      --branch=${cfg.gitops.branch} \
                      --interval=${cfg.gitops.interval} \
                      --private-key-file=${resolveSecret cfg.gitops.sshKeyFile}
                  else
                    ${fluxBin} reconcile source git ${cfg.gitops.sourceName}
                  fi
                ''
              else
                ''
                  # Create-only, exactly like the ssh branch above. This block
                  # used to re-stamp both the auth secret and the GitRepository
                  # on EVERY activation and reboot, which fought the
                  # `repositories` Kustomization in flux-cluster: nix wrote the
                  # GitHub URL plus a long-dead PAT, Flux wrote Codeberg back,
                  # and the object sat at generation 50 flapping between them.
                  # A snapshot taken mid-flap looks exactly like a broken
                  # source - "authentication required: Invalid username or
                  # token" - and sends you hunting a credential problem that
                  # does not exist.
                  #
                  # Bootstrap should establish state, not keep re-asserting it;
                  # once the cluster is up, git is the owner.
                  if ! ${fluxBin} --namespace flux-system get sources git ${cfg.gitops.sourceName} >/dev/null 2>&1; then
                    ${lib.optionalString (cfg.gitops.tokenFile != null) ''
                      ${kubectlBin} --kubeconfig ${kubeconfig} --namespace flux-system \
                        create secret generic ${gitAuthSecretName} \
                        --from-literal=username=${lib.escapeShellArg cfg.gitops.username} \
                        --from-file=password=${resolveSecret cfg.gitops.tokenFile} \
                        --dry-run=client -o yaml \
                        | ${kubectlBin} --kubeconfig ${kubeconfig} apply -f -
                    ''}

                    ${fluxBin} create source git ${cfg.gitops.sourceName} \
                      --url=${cfg.gitops.repoURL} \
                      --branch=${cfg.gitops.branch} \
                      --interval=${cfg.gitops.interval} \
                      ${lib.optionalString (cfg.gitops.tokenFile != null) "--secret-ref=${gitAuthSecretName}"} \
                      --export \
                      | ${kubectlBin} --kubeconfig ${kubeconfig} apply -f -
                  fi

                  ${fluxBin} reconcile source git ${cfg.gitops.sourceName}
                ''
            }

            # Deliberately NOT guarded like the source above. Nothing in
            # flux-cluster declares this root Kustomization - it exists only
            # because this unit creates it - so there is no second writer to
            # fight, and keeping it unconditional is what lets `path` and
            # `branch` changes made here actually reach the cluster.
            ${fluxBin} create kustomization ${cfg.gitops.kustomizationName} \
              --target-namespace flux-system \
              --source=GitRepository/${cfg.gitops.sourceName} \
              --path='${cfg.gitops.path}' \
              --prune=true \
              --interval=${cfg.gitops.interval} \
              --export \
              | ${kubectlBin} --kubeconfig ${kubeconfig} apply -f -

            ${fluxBin} reconcile kustomization ${cfg.gitops.kustomizationName}
          '';
        };
        wantedBy = [ "multi-user.target" ];
      };
    })
  ]);
}
