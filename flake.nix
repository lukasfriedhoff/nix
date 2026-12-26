{
  description = "Lukas Friedhoff's Nix monorepo";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-26.05";
    # Rolling-update hold for the k3s etcd voters. A nixpkgs bump changes the
    # k3s unit on every server, and comin would restart all voters at once.
    # Hosts listed in `nixpkgsHoldHosts` keep building from this rev. To roll
    # a nixpkgs bump: point this at the outgoing nixpkgs rev, list srv8+srv9,
    # push (srv1 rolls), then drop one host per develop push.
    nixpkgs-hold.url = "github:NixOS/nixpkgs/1f607aa79b6356ed45d3cd3c8079c196e79efa2c";

    # Rolling channel for the hosts built with `mkUnstableDesktopHost`. Home
    # Manager and Stylix must track the same release as nixpkgs, so they get
    # matching inputs; every other host stays on the stable set.
    nixos-unstable.url = "github:NixOS/nixpkgs/nixos-unstable";
    home-manager-unstable.url = "github:nix-community/home-manager/master";
    home-manager-unstable.inputs.nixpkgs.follows = "nixos-unstable";
    stylix-unstable.url = "github:nix-community/stylix/master";
    stylix-unstable.inputs.nixpkgs.follows = "nixos-unstable";

    flake-parts.url = "github:hercules-ci/flake-parts";
    treefmt-nix.url = "github:numtide/treefmt-nix";
    treefmt-nix.inputs.nixpkgs.follows = "nixpkgs";
    home-manager.url = "github:nix-community/home-manager/release-26.05";
    home-manager.inputs.nixpkgs.follows = "nixpkgs";

    # Keep Stylix on the matching release branch so its release checks align with Home Manager.
    stylix.url = "github:nix-community/stylix/release-26.05";
    stylix.inputs.nixpkgs.follows = "nixpkgs";

    darwin.url = "github:nix-darwin/nix-darwin/nix-darwin-26.05";
    darwin.inputs.nixpkgs.follows = "nixpkgs";

    # Spotlight/Dock-compatible trampolines for nix-installed .app bundles.
    mac-app-util.url = "github:hraban/mac-app-util";
    # mac-app-util is an SBCL program; SBCL < 2.6.6 cannot map its heap on
    # macOS 27 ("failed to allocate ... at 0x300100000", hraban/mac-app-util#45).
    # Build it against unstable until the stable channel ships SBCL >= 2.6.6.
    mac-app-util.inputs.nixpkgs.follows = "nixpkgs-unstable";
    nixpkgs-unstable.url = "github:NixOS/nixpkgs/nixpkgs-unstable";

    disko.url = "github:nix-community/disko";
    disko.inputs.nixpkgs.follows = "nixpkgs";

    sops-nix.url = "github:Mic92/sops-nix";
    sops-nix.inputs.nixpkgs.follows = "nixpkgs";

    # SOPS-encrypted secrets, kept in a private repo so this one can be
    # public. flake = false because it is a plain source tree, and shallow=1
    # keeps evaluation from cloning its whole history.
    #
    # Anything that evaluates this flake needs read access, and nix evaluates
    # as root, so the key must be readable by root and not only by your user.
    # comin's own auth setting does not cover this: that authenticates comin's
    # fetch of this repo, while flake inputs are fetched separately by nix.
    nix-secrets.url = "git+ssh://git@github.com/lukasfriedhoff/nix-secrets?ref=main&shallow=1";
    nix-secrets.flake = false;

    # Pinned to release tags: the default branch carries unreleased work, and
    # a plain `nix flake update` pulled it onto every server's deploy agent.
    # The release after v0.15.0 is breaking: the module stops providing its
    # package, so add `nixpkgs.overlays = [ comin.overlays.default ]` next to
    # comin.nixosModules.comin when bumping this tag.
    comin.url = "github:nlewo/comin/v0.15.0";
    comin.inputs.nixpkgs.follows = "nixpkgs";

    nixos-facter-modules.url = "github:nix-community/nixos-facter-modules";

    witr.url = "github:pranshuparmar/witr";
    witr.inputs.nixpkgs.follows = "nixpkgs";

    # Kubernetes TUI (k9s reimagining, Rust). Not in nixpkgs; upstream ships
    # a flake, so consume its package directly on desktops.
    sofka.url = "github:nklmilojevic/sofka";
    sofka.inputs.nixpkgs.follows = "nixpkgs";

    nix-vscode-extensions.url = "github:nix-community/nix-vscode-extensions";
    nix-vscode-extensions.inputs.nixpkgs.follows = "nixpkgs";

    # Vendored agent skills, linked into ~/.claude and ~/.opencode by
    # modules/features/ai/home.nix. Plain source trees, not flakes.
    flux-agent-skills.url = "github:fluxcd/agent-skills";
    flux-agent-skills.flake = false;
    anthropic-skills.url = "github:anthropics/skills";
    anthropic-skills.flake = false;
    nixos-management-skill.url = "github:michalzubkowicz/nixos-management-skill";
    nixos-management-skill.flake = false;
    community-claude-skills.url = "github:foxj77/claude-code-skills";
    community-claude-skills.flake = false;
    # ADHD-friendly output-style skill (MIT); user-invoked via /i-have-adhd.
    i-have-adhd-skill.url = "github:ayghri/i-have-adhd";
    i-have-adhd-skill.flake = false;
  };

  outputs =
    inputs@{
      self,
      nixpkgs,
      flake-parts,
      home-manager,
      stylix,
      darwin,
      disko,
      sops-nix,
      comin,
      ...
    }:
    flake-parts.lib.mkFlake { inherit inputs; } {
      systems = [
        "x86_64-linux"
        "aarch64-darwin"
      ];

      imports = [
        ./nix/treefmt.nix
        ./nix/tests.nix
      ];

      perSystem =
        {
          system,
          pkgs,
          lib,
          ...
        }:
        {
          _module.args.pkgs = import nixpkgs {
            inherit system;
            overlays = [ (import ./overlays/local-packages.nix) ];
            config = {
              allowUnfree = false;
              allowUnfreePredicate = pkg: lib.getName pkg == "shadow-client-appimage";
            };
          };

          packages = {
            inherit (pkgs) velero_1_9_4 bpytop tsuzuri;
          }
          // lib.optionalAttrs pkgs.stdenv.hostPlatform.isDarwin {
            inherit (pkgs) macmon;
          }
          // lib.optionalAttrs pkgs.stdenv.hostPlatform.isLinux {
            shadow-client-appimage = pkgs.callPackage ./pkgs/shadow-client-appimage { };
            tuxedo-control-center = pkgs.callPackage ./pkgs/tuxedo-control-center { };
            virtual-05-stream-image = pkgs.callPackage ./pkgs/virtual-05-stream-image { };
            inherit (pkgs) selkies selkies-desktop-image;
            # The personal desktop as an OCI image: proper layers + baked
            # Entrypoint/StopSignal (docker import of the system tarball
            # would lose both). Output is a stream script; push with
            # `nix run .#cloud-desktop-image | skopeo copy docker-archive:/dev/stdin ...`
            cloud-desktop-image =
              let
                toplevel = inputs.self.nixosConfigurations.cloud-desktop.config.system.build.toplevel;
              in
              pkgs.dockerTools.streamLayeredImage {
                name = "cloud-desktop";
                tag = "latest";
                # Register the closure in the image's nix database. Without
                # it every nix operation inside the container fails ("no
                # substituter can build it"), which takes Home Manager
                # activation — and with it the whole user environment — down.
                #
                # This is dockerTools' own includeNixDB body, inlined because
                # that option derives its closure from `contents`, and putting
                # the toplevel in `contents` copies NixOS' /etc symlink farm
                # to the image root, which containerd rejects when unpacking
                # ("openat etc/passwd: path escapes from parent"). The
                # Entrypoint's absolute store path is what the system boots
                # from, so nothing needs to live at the root.
                extraCommands = ''
                  export NIX_REMOTE=local?root=$PWD
                  export USER=nobody
                  ${lib.getExe' pkgs.buildPackages.nix "nix-store"} --load-db < ${
                    pkgs.closureInfo { rootPaths = [ toplevel ]; }
                  }/registration
                  ${lib.getExe pkgs.buildPackages.sqlite} nix/var/nix/db/db.sqlite \
                    "UPDATE ValidPaths SET registrationTime = ''${SOURCE_DATE_EPOCH}"
                  mkdir -p nix/var/nix/gcroots/docker
                  ln -s ${toplevel} nix/var/nix/gcroots/docker/system
                '';
                config = {
                  Entrypoint = [ "${toplevel}/init" ];
                  Env = [ "container=docker" ];
                  StopSignal = "SIGRTMIN+3";
                  ExposedPorts."8080/tcp" = { };
                };
              };
          };

          devShells.default = pkgs.mkShell {
            packages =
              (with pkgs; [
                git
                nixfmt
                sops
              ])
              ++ lib.optionals pkgs.stdenv.hostPlatform.isLinux (with pkgs; [ sysstat ]);
          };

          devShells.versatelalerting = pkgs.mkShell {
            packages = with pkgs; [
              jdk21
              maven
            ];

            shellHook = ''
              export JAVA_HOME="${pkgs.jdk21}"
              export PATH="$JAVA_HOME/bin:$PATH"
            '';
          };
        };

      flake =
        let
          linuxSystem = "x86_64-linux";
          darwinSystem = "aarch64-darwin";

          localPackagesOverlay = import ./overlays/local-packages.nix;
          nixpkgsWorkaroundsOverlay = import ./overlays/nixpkgs-workarounds.nix;
          # Skip flaky openldap tests (test017-syncreplication-refresh).
          # Overriding openldap makes every dependent package uncached, so
          # libvirt gets rebuilt from source — where virt-aa-helper-test
          # fails deterministically in the build sandbox. Skip its checks
          # too, or no desktop closure can ever be built by Hydra.
          openldapOverlay = _final: prev: {
            openldap = prev.openldap.overrideAttrs (_old: {
              doCheck = false;
            });
            libvirt = prev.libvirt.overrideAttrs (_old: {
              doCheck = false;
            });
            # Same story: two of its dbus/pipewire tests are flaky in the
            # build sandbox and dep-fail every desktop closure on Hydra.
            xdg-desktop-portal = prev.xdg-desktop-portal.overrideAttrs (_old: {
              doCheck = false;
            });
          };
          # Shared by every system so Home Manager sees the same package set
          # everywhere (vscode-marketplace included on Linux and Darwin alike).
          commonOverlays = [
            localPackagesOverlay
            inputs.nix-vscode-extensions.overlays.default
          ];
          linuxOverlays = commonOverlays ++ [
            nixpkgsWorkaroundsOverlay
            openldapOverlay
          ];
          linuxPkgs = import nixpkgs {
            system = linuxSystem;
            config.allowUnfree = true;
            overlays = linuxOverlays;
          };
          mkHomeManagerBackupCommand =
            pkgs: defaultExtension:
            pkgs.writeShellScript "home-manager-backup" ''
              set -eu
              target="$1"
              ext="''${HOME_MANAGER_BACKUP_EXT:-${defaultExtension}}"
              ts="$(date +%Y%m%d-%H%M%S)"
              backup="$target.$ts.$ext"
              i=1
              while [ -e "$backup" ]; do
                backup="$target.$ts-$i.$ext"
                i=$((i + 1))
              done
              mv "$target" "$backup"
            '';

          myLib = import ./lib { inherit (nixpkgs) lib; };
          featureRoot = ./modules/features;
          featureModules = {
            nixos = myLib.importTreeByName featureRoot "nixos.nix";
            home = myLib.importTreeByName featureRoot "home.nix";
            darwin = myLib.importTreeByName featureRoot "darwin.nix";
          };

          linuxUser = "lukasf";
          macUser = "lukasfriedhoff";

          # Sourced from the private nix-secrets input rather than this repo.
          # The layout there is unchanged, so every path_regex in its
          # .sops.yaml still matches and nothing needed re-encrypting.
          profilesRoot = "${inputs.nix-secrets}/secrets/profiles";
          sharedCommonRoot = "${profilesRoot}/common/shared";
          personalProfileRoot = "${profilesRoot}/personal";
          workProfileRoot = "${profilesRoot}/work";
          personalCommonDesktopRoot = "${personalProfileRoot}/desktops/common";
          personalSharedRoot = "${personalProfileRoot}/shared";
          workSharedRoot = "${workProfileRoot}/shared";

          # Secret roots per host / profile. Every personal profile gets the
          # same layout; only the primary root differs (desktop vs server).
          mkPersonalSecrets = primary: {
            inherit primary;
            shared = sharedCommonRoot;
            profileShared = personalSharedRoot;
            profileCommon = personalCommonDesktopRoot;
            root = primary;
            personal = primary;
          };
          mkPersonalDesktopSecrets = host: mkPersonalSecrets "${personalProfileRoot}/desktops/${host}";
          mkPersonalServerSecrets = host: mkPersonalSecrets "${personalProfileRoot}/servers/${host}";

          mkWorkSecrets = primary: {
            inherit primary;
            shared = sharedCommonRoot;
            profileShared = workSharedRoot;
            root = primary;
          };

          # Homelab hosts whose flake attr, secrets profile and host directory
          # all share one name.
          homelabHosts = [
            "srv1"
            # srv2 left the cluster 2026-09-24 and became nuc-h4xx-04, a
            # personal workstation (see hosts/personal/nuc-h4xx-04).
            "srv3"
            "srv4"
            "srv5-k3s-stg1"
            "srv6-k3s-stg2"
            "srv7-k3s-stg3"
            "srv8"
            "srv9"
            "testingrke2-01"
            "testingrke2-02"
            "testingrke2-03"
          ];

          secretsByProfile = nixpkgs.lib.genAttrs homelabHosts mkPersonalServerSecrets // {
            # Desktop VM that used to run on srv4. Its profile was called
            # "srv4" until the bare-metal host joined homelabHosts.
            srv4-vm = mkPersonalServerSecrets "srv4-vm-01";
            tux = mkPersonalDesktopSecrets "tux-h4xx-01";
            tab = mkPersonalDesktopSecrets "tab-h4xx-02";
            lenovo = mkPersonalDesktopSecrets "lenovo-h4xx-03";
            nuc = mkPersonalDesktopSecrets "nuc-h4xx-04";
            mac = mkWorkSecrets "${workProfileRoot}/desktops/work-mbp-01";
            docker-host-01 = mkWorkSecrets "${workProfileRoot}/servers/docker-host-01";
            timebutler-test-vm = mkWorkSecrets "${workProfileRoot}/servers/timebutler-test-vm";
          };

          workProfiles = [
            "mac"
            "docker-host-01"
            "timebutler-test-vm"
          ];

          mkSpecialArgs = profile: {
            inherit
              inputs
              linuxUser
              macUser
              myLib
              ;
            inherit profile;
            workSystem = builtins.elem profile workProfiles;
            repoRoot = self;
            secrets = secretsByProfile.${profile};
          };

          mkDesktopHome = profile: extraImports: {
            home-manager.useGlobalPkgs = true;
            home-manager.useUserPackages = true;
            home-manager.backupFileExtension = "hm-backup";
            home-manager.backupCommand = mkHomeManagerBackupCommand linuxPkgs "hm-backup";
            home-manager.extraSpecialArgs = mkSpecialArgs profile;
            home-manager.users.${linuxUser} = {
              imports = featureModules.home ++ extraImports;
            };
          };

          # Shared by ALL NixOS hosts
          coreModules = featureModules.nixos ++ [
            sops-nix.nixosModules.sops
            comin.nixosModules.comin
            inputs.nixos-facter-modules.nixosModules.facter
          ];

          # Additional modules for desktop hosts
          desktopExtras = [
            stylix.nixosModules.stylix
            home-manager.nixosModules.home-manager
          ];

          # Composed from layers
          baseDesktopDefaults = [
            (
              { lib, ... }:
              {
                lukasf.pipewire.enable = lib.mkDefault true;
              }
            )
          ];
          baseDesktopModules = coreModules ++ desktopExtras ++ baseDesktopDefaults;

          plasmaDesktopModules = baseDesktopModules ++ [
            (
              { lib, ... }:
              {
                desktop.plasma.enable = lib.mkDefault true;
              }
            )
          ];

          gnomeDesktopDefaults = baseDesktopDefaults ++ [
            (
              { lib, ... }:
              {
                desktop.gnome.enable = lib.mkDefault true;
                desktop.laptop.enable = lib.mkDefault true;
              }
            )
          ];
          gnomeDesktopModules = coreModules ++ desktopExtras ++ gnomeDesktopDefaults;

          serverDefaultsModule =
            { lib, ... }:
            {
              lukasf.serverDeployment.enable = lib.mkDefault true;
            };

          workServerDefaultsModule =
            { lib, ... }:
            {
              work.server.enable = lib.mkDefault true;
            };

          baseServerModules = coreModules ++ [
            serverDefaultsModule
            workServerDefaultsModule
          ];

          homelabServerModules = coreModules ++ [
            serverDefaultsModule
          ];

          # Etcd voters still on the previous nixpkgs (see nixpkgs-hold).
          nixpkgsHoldHosts = [ ];

          mkNixosHostWith =
            pkgsInput: profile: extraModules:
            pkgsInput.lib.nixosSystem {
              system = linuxSystem;
              specialArgs = mkSpecialArgs profile;
              modules = extraModules ++ [
                { nixpkgs.overlays = linuxOverlays; }
              ];
            };

          mkNixosHost = mkNixosHostWith nixpkgs;

          # GNOME desktop on nixos-unstable. Modules see the unstable inputs
          # under their usual names, so e.g. the nix registry matches the host.
          mkUnstableDesktopHost =
            profile: extraModules:
            let
              unstableInputs = inputs // {
                nixpkgs = inputs.nixos-unstable;
                home-manager = inputs.home-manager-unstable;
                stylix = inputs.stylix-unstable;
              };
              specialArgs = mkSpecialArgs profile // {
                inputs = unstableInputs;
              };
            in
            unstableInputs.nixpkgs.lib.nixosSystem {
              system = linuxSystem;
              inherit specialArgs;
              modules =
                coreModules
                ++ [
                  unstableInputs.stylix.nixosModules.stylix
                  unstableInputs.home-manager.nixosModules.home-manager
                ]
                ++ gnomeDesktopDefaults
                ++ [
                  (mkDesktopHome profile [ unstableInputs.stylix.homeModules.stylix ])
                  (
                    { lib, ... }:
                    {
                      home-manager.extraSpecialArgs = lib.mkForce specialArgs;
                      # Stylix master bumps its release later than Home
                      # Manager and nixpkgs, so the check always trips here.
                      stylix.enableReleaseChecks = false;
                      home-manager.sharedModules = [ { stylix.enableReleaseChecks = false; } ];
                      # No openldapOverlay: it only skips tests, but every
                      # dependent (GNOME, flatpak, libvirt, ...) then misses
                      # cache.nixos.org and compiles locally.
                      nixpkgs.overlays = commonOverlays ++ [ nixpkgsWorkaroundsOverlay ];
                    }
                  )
                ]
                ++ extraModules;
            };

          mkHomelabHost =
            host:
            mkNixosHostWith (if builtins.elem host nixpkgsHoldHosts then inputs.nixpkgs-hold else nixpkgs) host
              (
                homelabServerModules
                ++ [
                  ./hosts/homelab/${host}/configuration.nix
                ]
              );

          virtual05Modules = gnomeDesktopModules ++ [
            ./hosts/personal/virtual-05/configuration.nix
            (mkDesktopHome "tux" [
              stylix.homeModules.stylix
            ])
          ];

          virtual05ContainerModules = virtual05Modules ++ [
            "${nixpkgs}/nixos/modules/virtualisation/docker-image.nix"
            (
              { lib, ... }:
              {
                # docker-image profile defaults to host resolv.conf, which conflicts
                # with systemd-resolved from the desktop profile.
                boot.loader.systemd-boot.enable = lib.mkForce false;
                boot.loader.efi.canTouchEfiVariables = lib.mkForce false;
                networking.useHostResolvConf = lib.mkForce false;
                services.resolved.enable = lib.mkForce false;
                documentation.doc.enable = lib.mkForce false;
              }
            )
          ];

          cloudDesktopModules = baseDesktopModules ++ [
            ./hosts/personal/cloud-desktop/configuration.nix
            "${nixpkgs}/nixos/modules/virtualisation/docker-image.nix"
            ./hosts/personal/cloud-desktop/container.nix
            (mkDesktopHome "tux" [
              stylix.homeModules.stylix
            ])
          ];
        in
        {
          nixosConfigurations = nixpkgs.lib.genAttrs homelabHosts mkHomelabHost // {
            srv4-vm-01 = mkNixosHost "srv4-vm" (
              plasmaDesktopModules
              ++ [
                ./hosts/personal/srv4-vm-01/configuration.nix
                (mkDesktopHome "srv4-vm" [
                  stylix.homeModules.stylix
                ])
              ]
            );

            virtual-05 = mkNixosHost "tux" virtual05Modules;

            virtual-05-container = mkNixosHost "tux" virtual05ContainerModules;

            cloud-desktop = mkNixosHost "tux" cloudDesktopModules;

            tux-h4xx-01 = mkUnstableDesktopHost "tux" [
              ./hosts/personal/tux-h4xx-01/configuration.nix
            ];

            tab-h4xx-02 = mkNixosHost "tab" (
              gnomeDesktopModules
              ++ [
                ./hosts/personal/tab-h4xx-02/configuration.nix
                (mkDesktopHome "tab" [
                  stylix.homeModules.stylix
                  ./hosts/personal/tab-h4xx-02/home.nix
                ])
              ]
            );

            # On nixos-unstable like tux: its Sway setup (Noctalia shell, herdr)
            # needs Home Manager options the stable release does not have.
            lenovo-h4xx-03 = mkUnstableDesktopHost "lenovo" [
              ./hosts/personal/lenovo-h4xx-03/configuration.nix
            ];

            # Formerly srv2 (k3s agent + Longhorn). Decommissioned from the
            # cluster 2026-09-24 after its replicas were evicted to srv1/srv9;
            # the three USB disks are gone and only the internal NVMe remains.
            nuc-h4xx-04 = mkNixosHost "nuc" (
              gnomeDesktopModules
              ++ [
                ./hosts/personal/nuc-h4xx-04/configuration.nix
                (mkDesktopHome "nuc" [
                  stylix.homeModules.stylix
                ])
              ]
            );

            docker-host-01 = mkNixosHost "docker-host-01" (
              baseServerModules
              ++ [
                disko.nixosModules.disko
                ./hosts/work/docker-host-01/configuration.nix
              ]
            );

            lf-timebutler-testvm-01 = mkNixosHost "timebutler-test-vm" (
              baseServerModules
              ++ [
                disko.nixosModules.disko
                ./hosts/work/timebutler-test-vm/configuration.nix
              ]
            );
          };

          hydraJobs.nixosConfigurations = builtins.mapAttrs (
            _name: nixosConfiguration: nixosConfiguration.config.system.build.toplevel
          ) self.nixosConfigurations;

          darwinConfigurations.work-mbp-01 = darwin.lib.darwinSystem {
            system = darwinSystem;
            modules = featureModules.darwin ++ [
              ./hosts/work/work-mbp-01/configuration.nix
              home-manager.darwinModules.home-manager
              inputs.mac-app-util.darwinModules.default
              sops-nix.darwinModules.sops
              (
                { pkgs, ... }:
                {
                  nixpkgs.config.allowUnfree = true;
                  nixpkgs.overlays = commonOverlays;

                  home-manager = {
                    useGlobalPkgs = true;
                    useUserPackages = true;
                    backupFileExtension = "nixbak";
                    backupCommand = mkHomeManagerBackupCommand pkgs "nixbak";
                    extraSpecialArgs = mkSpecialArgs "mac";
                    users.${macUser} = {
                      imports = featureModules.home ++ [
                        stylix.homeModules.stylix
                        inputs.mac-app-util.homeManagerModules.default
                      ];
                    };
                  };
                }
              )
            ];
            specialArgs = mkSpecialArgs "mac" // {
              inherit self;
            };
          };

          # Reusable Home Manager modules for different profiles
          homeModules = {
            # Core shared configuration
            core = ./modules/features/profile/core/home.nix;
            # Desktop profile (full GUI and development tools)
            desktop = ./modules/features/profile/desktop/home.nix;
          };

          homeConfigurations =
            let
              mkStandaloneHome =
                {
                  system,
                  profile,
                  extraImports ? [ ],
                }:
                let
                  hmPkgs = import nixpkgs {
                    inherit system;
                    overlays = if system == linuxSystem then linuxOverlays else commonOverlays;
                    config.allowUnfree = true;
                  };
                in
                home-manager.lib.homeManagerConfiguration {
                  pkgs = hmPkgs;
                  extraSpecialArgs = mkSpecialArgs profile;
                  modules = featureModules.home ++ extraImports;
                };
            in
            {
              "${linuxUser}@desktop" = mkStandaloneHome {
                system = linuxSystem;
                profile = "tux";
                extraImports = [
                  stylix.homeModules.stylix
                ];
              };
              "${macUser}@work-mbp-01" = mkStandaloneHome {
                system = darwinSystem;
                profile = "mac";
                extraImports = [
                  stylix.homeModules.stylix
                  inputs.mac-app-util.homeManagerModules.default
                ];
              };
            };
        };
    };
}
