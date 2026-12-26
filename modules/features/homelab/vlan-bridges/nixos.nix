{
  config,
  lib,
  ...
}:

let
  cfg = config.homelab.vlanBridges;
  inherit (lib)
    mkEnableOption
    mkIf
    mkMerge
    mkOption
    types
    ;

  nets = import ../../../../resources/homelab/networks.nix;
  mgmtVlan = cfg.vlans.mgmt;
  mgmtGateway = mgmtVlan.gateway;
  # VLANs that reach the host as tagged sub-interfaces of the uplink. The
  # management VLAN is one of them only where the switch port has no native
  # management network (mgmtTagged).
  taggedVlans = lib.filterAttrs (name: _: cfg.mgmtTagged || name != "mgmt") cfg.vlans;

  bridgeName = vlan: "brvlan${toString vlan.id}";
  subInterface = vlan: "${cfg.uplink}.${toString vlan.id}";

  mgmtBridge = bridgeName mgmtVlan;
  serverBridge = bridgeName cfg.vlans.server;
  storageBridge = bridgeName cfg.vlans.storage;

  isStatic = name: cfg.staticAddresses ? ${name};
  # Network unit body for a bridge with a fixed address instead of a lease.
  staticNetwork = name: {
    matchConfig.Name = bridgeName cfg.vlans.${name};
    networkConfig.DHCP = "no";
    address = [ cfg.staticAddresses.${name} ];
  };

  bondEnabled = cfg.bond != null;

  # Only the management gateway may hand out DNS: kubelet keeps at most 3
  # nameservers and floods DNSConfigForming events beyond that.
  noLeaseDns = {
    dhcpV4Config.UseDNS = false;
    ipv6AcceptRAConfig.UseDNS = false;
  };
in
{
  options.homelab.vlanBridges = {
    enable = mkEnableOption "libvirt-friendly VLAN bridges on the homelab uplink";

    uplink = mkOption {
      type = types.str;
      example = "eno1";
      description = ''
        Physical uplink (or bond) carrying the tagged homelab VLANs.
        The untagged management VLAN is bridged onto ${mgmtBridge}.
      '';
    };

    vlans = mkOption {
      type = types.attrsOf types.attrs;
      default = nets.vlans;
      defaultText = lib.literalExpression "(import resources/homelab/networks.nix).vlans";
      description = ''
        VLAN set of the site the host stands at; needs at least `mgmt`,
        `server` and `storage`. Every VLAN in the set gets a bridge. The
        default is the cluster site; a host elsewhere passes that site's
        set from resources/homelab/networks.nix.
      '';
    };

    mgmtTagged = mkOption {
      type = types.bool;
      default = false;
      description = ''
        The management VLAN arrives tagged like the others, because the
        switch port's native network is something else. ${mgmtBridge} then
        sits on the tagged sub-interface, and the bare uplink carries no
        address at all.
      '';
    };

    staticAddresses = mkOption {
      type = types.attrsOf types.str;
      default = { };
      example = {
        mgmt = "10.1.30.14/24";
        server = "10.1.20.14/24";
      };
      description = ''
        Fixed address (CIDR) per VLAN name. A VLAN listed here gets that
        address on its bridge and requests no DHCP lease; for `mgmt` the
        default route via the management gateway stays in place. For hosts
        without a DHCP reservation.
      '';
    };

    mgmtMtu = mkOption {
      type = types.nullOr types.int;
      default = null;
      example = 1420;
      description = ''
        MTU of ${mgmtBridge}. flannel derives the pod network MTU from the
        interface that holds the node IP (this bridge, minus 50 for VXLAN),
        so a node that reaches the cluster through a tunnel sets the
        tunnel's MTU here.
      '';
    };

    mgmtMac = mkOption {
      type = types.nullOr types.str;
      default = null;
      example = "0c:c4:7a:6c:38:02";
      description = ''
        MAC address assigned to the management bridge so the DHCP
        reservation keeps matching the physical NIC.
      '';
    };

    bond = mkOption {
      type = types.nullOr (
        types.submodule {
          options = {
            members = mkOption {
              type = types.listOf types.str;
              description = "Physical interfaces enslaved to the bond uplink.";
            };
            mode = mkOption {
              type = types.str;
              default = "active-backup";
              description = "Bonding mode.";
            };
            primary = mkOption {
              type = types.nullOr types.str;
              default = null;
              description = "Preferred active member in active-backup mode.";
            };
            miimon = mkOption {
              type = types.str;
              default = "100";
              description = "MII link monitoring interval in milliseconds.";
            };
          };
        }
      );
      default = null;
      description = ''
        When set, the uplink is created as a bond over the given members
        instead of using a plain NIC.
      '';
    };

    pinBridgeMac = mkOption {
      type = types.bool;
      default = true;
      description = ''
        Pin the management bridge (and bond, if any) MAC via systemd
        netdev units in addition to networking.interfaces.macAddress.
      '';
    };

    routeMetrics = mkOption {
      type = types.bool;
      default = true;
      description = ''
        Apply the networkd route policy: RouteMetric 100/200/300 on
        ${mgmtBridge}/${serverBridge}/${storageBridge}, a metric-100
        default route via the management gateway, and static routes for
        mgmtRoutedNetworks. Disable to keep a host on the minimal
        DHCP-only behavior.
      '';
    };

    dhcpBridges = mkOption {
      type = types.listOf types.str;
      default =
        lib.optional (!isStatic "server") serverBridge ++ lib.optional (!isStatic "storage") storageBridge;
      description = ''
        Bridges (besides the management bridge) that request a DHCP lease.
        VLANs with a static address are left out by default.
      '';
    };

    noGatewayDhcpBridges = mkOption {
      type = types.listOf types.str;
      default = [ ];
      example = [ "brvlan12" ];
      description = ''
        Additional bridges that request a DHCP lease but never install a
        default route from it (DHCPv4 UseGateway=false, IPv6 RA default
        routes ignored). For device networks like the IoT VLAN where the
        host only needs an on-link presence.
      '';
    };

    mgmtRoutedNetworks = mkOption {
      type = types.listOf types.str;
      default = [ "10.1.90.0/24" ];
      description = ''
        Networks that are only reachable via the management gateway and
        need an explicit route (applied when routeMetrics is enabled).
      '';
    };
  };

  config = mkIf cfg.enable (mkMerge [
    {
      assertions = [
        {
          assertion = !bondEnabled || cfg.bond.members != [ ];
          message = "homelab.vlanBridges.bond.members must not be empty.";
        }
        {
          assertion = !cfg.pinBridgeMac || cfg.mgmtMac != null;
          message = "homelab.vlanBridges.pinBridgeMac requires mgmtMac to be set.";
        }
      ];

      networking = {
        useNetworkd = true;
        networkmanager.enable = false;
        defaultGateway = lib.mkForce null;
        nameservers = [ mgmtGateway ];
        hosts."127.0.0.2" = lib.mkForce [ ];

        vlans = lib.mapAttrs' (
          _: vlan:
          lib.nameValuePair (subInterface vlan) {
            inherit (vlan) id;
            interface = cfg.uplink;
          }
        ) taggedVlans;

        # Libvirt-friendly bridges for each VLAN (mgmt untagged on ${mgmtBridge}).
        bridges =
          lib.mapAttrs' (
            _: vlan: lib.nameValuePair (bridgeName vlan) { interfaces = [ (subInterface vlan) ]; }
          ) taggedVlans
          // lib.optionalAttrs (!cfg.mgmtTagged) {
            ${mgmtBridge}.interfaces = [ cfg.uplink ];
          };

        interfaces =
          # Bring VLAN subinterfaces up even without an IP so bridges attach cleanly.
          lib.mapAttrs' (_: vlan: lib.nameValuePair (subInterface vlan) { useDHCP = false; }) taggedVlans
          # DHCP should run on the bridges, not on the uplink/slaves.
          // (
            if bondEnabled then
              lib.genAttrs cfg.bond.members (_: {
                useDHCP = lib.mkForce false;
              })
            else
              { ${cfg.uplink}.useDHCP = lib.mkForce false; }
          )
          // lib.genAttrs cfg.dhcpBridges (_: {
            useDHCP = true;
          })
          // lib.genAttrs cfg.noGatewayDhcpBridges (_: {
            useDHCP = true;
          })
          // {
            ${mgmtBridge} = {
              useDHCP = !isStatic "mgmt";
            }
            // lib.optionalAttrs (cfg.mgmtMac != null) { macAddress = cfg.mgmtMac; };
          }
          # With a tagged management VLAN the uplink only carries VLANs.
          // lib.optionalAttrs (cfg.mgmtTagged && bondEnabled) {
            ${cfg.uplink}.useDHCP = lib.mkForce false;
          };
      };

      # Use MAC-based DHCP client ID on the management bridge so the
      # reservation matches the physical NIC.
      systemd.network.networks."30-${mgmtBridge}" =
        (
          if isStatic "mgmt" then
            staticNetwork "mgmt"
          else
            {
              matchConfig.Name = mgmtBridge;
              networkConfig.DHCP = "yes";
              dhcpV4Config = {
                ClientIdentifier = "mac";
              }
              // lib.optionalAttrs cfg.routeMetrics { RouteMetric = 100; };
            }
        )
        // lib.optionalAttrs (cfg.mgmtMtu != null) {
          linkConfig.MTUBytes = toString cfg.mgmtMtu;
        }
        // lib.optionalAttrs cfg.routeMetrics {
          routes = [
            {
              Destination = "0.0.0.0/0";
              Gateway = mgmtGateway;
              Metric = 100;
            }
          ]
          ++ map (network: {
            Destination = network;
            Gateway = mgmtGateway;
          }) cfg.mgmtRoutedNetworks;
        };
    }

    {
      # On-link presence without route competition: lease an address on the
      # bridge, but never a default route (neither DHCPv4 nor IPv6 RA).
      systemd.network.networks = lib.listToAttrs (
        map (
          bridge:
          lib.nameValuePair "25-${bridge}" (
            lib.recursiveUpdate noLeaseDns {
              matchConfig.Name = bridge;
              networkConfig.DHCP = "yes";
              dhcpV4Config.UseGateway = false;
              ipv6AcceptRAConfig.UseGateway = false;
            }
          )
        ) cfg.noGatewayDhcpBridges
      );
    }

    {
      # Networks generated by networking.interfaces.<bridge>.useDHCP.
      systemd.network.networks = lib.listToAttrs (
        map (bridge: lib.nameValuePair "40-${bridge}" noLeaseDns) cfg.dhcpBridges
      );
    }

    (mkIf cfg.mgmtTagged {
      # The uplink's untagged network belongs to someone else (on srv4 it is
      # the lab VLAN): no lease, no router advertisements, no link-local.
      systemd.network.networks."40-${cfg.uplink}".networkConfig = {
        DHCP = lib.mkForce "no";
        IPv6AcceptRA = false;
        LinkLocalAddressing = "no";
      };
    })

    (mkIf bondEnabled {
      networking.bonds.${cfg.uplink} = {
        interfaces = cfg.bond.members;
        driverOptions = {
          inherit (cfg.bond) mode miimon;
        }
        // lib.optionalAttrs (cfg.bond.primary != null) { inherit (cfg.bond) primary; };
      };
    })

    (mkIf (bondEnabled && cfg.pinBridgeMac) {
      systemd.network.netdevs."40-${cfg.uplink}".netdevConfig = {
        Name = cfg.uplink;
        Kind = "bond";
        MACAddress = cfg.mgmtMac;
      };
    })

    (mkIf cfg.pinBridgeMac {
      systemd.network.netdevs."40-${mgmtBridge}".netdevConfig = {
        Name = mgmtBridge;
        Kind = "bridge";
        MACAddress = cfg.mgmtMac;
      };
    })

    (mkIf cfg.routeMetrics {
      # Keep server/storage VLAN addresses, but avoid competing default routes.
      systemd.network.networks = {
        "20-${serverBridge}" =
          if isStatic "server" then
            staticNetwork "server"
          else
            lib.recursiveUpdate noLeaseDns {
              matchConfig.Name = serverBridge;
              networkConfig.DHCP = "yes";
              dhcpV4Config.RouteMetric = 200;
            };
        "40-${storageBridge}" =
          if isStatic "storage" then
            staticNetwork "storage"
          else
            lib.recursiveUpdate noLeaseDns {
              matchConfig.Name = storageBridge;
              networkConfig.DHCP = "yes";
              dhcpV4Config.RouteMetric = 300;
            };
      };
    })
  ]);
}
