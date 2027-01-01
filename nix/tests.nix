{ self, inputs, ... }:
{
  perSystem =
    {
      lib,
      pkgs,
      ...
    }:
    let
      withIntegrationTests = lib.filterAttrs (
        _: configuration: builtins.hasAttr "integrationTests" configuration.options
      ) self.nixosConfigurations;

      extractIntegrationTests = lib.mapAttrsToList (
        _: config: lib.attrsToList config.config.integrationTests
      ) withIntegrationTests;

      collectAndMerge = list: builtins.listToAttrs (builtins.concatLists list);

      pipewireTest = pkgs.testers.nixosTest {
        name = "pipewire-stack";
        nodes.machine =
          { ... }:
          {
            imports = [
              ../modules/features/audio/pipewire/nixos.nix
            ];
            lukasf.pipewire.enable = true;
            system.stateVersion = "25.05";
          };
        testScript = ''
          machine.succeed("test -e /etc/systemd/user/pipewire.service")
          machine.succeed("test -e /etc/systemd/user/pipewire-pulse.service")
        '';
      };

      # Remote LUKS unlock: a server that cannot do this stays down after a
      # reboot. Waits past systemd's 90 s default device timeout first, and
      # answers the prompt with the code scripts/homelab/unlock.sh sends.
      initrdSshUnlockTest =
        let
          keys = pkgs.path + "/nixos/tests/initrd-network-ssh";
          # Its own store path, so the closure of the VM image can carry it.
          hostKey = builtins.path {
            name = "ssh_host_ed25519_key";
            path = keys + "/ssh_host_ed25519_key";
          };
        in
        pkgs.testers.nixosTest {
          name = "initrd-ssh-unlock";
          nodes.server =
            { config, lib, ... }:
            {
              imports = [ ../modules/features/homelab/initrd-ssh/nixos.nix ];
              virtualisation = {
                emptyDiskImages = [ 512 ];
                useBootLoader = true;
                mountHostNixStore = true;
                useEFIBoot = true;
              };
              boot.loader.systemd-boot.enable = true;
              environment.systemPackages = [ pkgs.cryptsetup ];
              system.extraDependencies = [ hostKey ];
              users.users.nixos.isNormalUser = true;
              homelab.initrdSsh = {
                enable = true;
                authorizedKeyFile = keys + "/id_ed25519.pub";
                hostKeys = [ (builtins.unsafeDiscardStringContext hostKey) ];
                interface = "eth1";
                address = "${config.networking.primaryIPAddress}/24";
                gateway = "192.168.1.254";
              };
              specialisation.boot-luks.configuration = {
                boot.initrd.luks.devices = lib.mkVMOverride { cryptroot.device = "/dev/vdb"; };
                virtualisation.rootDevice = "/dev/mapper/cryptroot";
              };
              system.stateVersion = "26.05";
            };
          nodes.client = _: {
            environment.etc.sshKey = {
              source = keys + "/id_ed25519";
              mode = "0600";
            };
            environment.etc."unlock-remote.sh".source = ../scripts/homelab/unlock-remote.sh;
            system.stateVersion = "26.05";
          };
          testScript =
            { nodes, ... }:
            let
              bootLuks = nodes.server.specialisation.boot-luks.configuration.system.build.toplevel;
            in
            ''
              start_all()
              client.wait_for_unit("network.target")
              server.wait_for_unit("multi-user.target")
              server.succeed("echo -n supersecret | cryptsetup luksFormat -q --iter-time=1 /dev/vdb -")
              server.succeed("echo -n supersecret | cryptsetup luksOpen -q /dev/vdb cryptroot")
              server.succeed("mkfs.ext4 /dev/mapper/cryptroot")
              server.succeed("${bootLuks}/bin/switch-to-configuration boot")
              server.succeed("sync")
              server.crash()

              server.start()
              client.wait_until_succeeds("nc -z server 2222", timeout=120)
              client.succeed("sleep 120")
              client.succeed(
                  ". /etc/unlock-remote.sh; echo -n supersecret | ssh -i /etc/sshKey -p 2222 "
                  "-o StrictHostKeyChecking=no -o BatchMode=yes root@server \"$(unlock_remote_script)\" >&2"
              )
              server.wait_for_unit("multi-user.target")
              assert "/dev/mapper/cryptroot on / type ext4" in server.succeed("mount")
              client.fail("nc -z -w 3 server 2222")
            '';
        };

      # The secret has to win over a password that is already set on the host;
      # with mutable users a rotated hash never arrives.
      loginPasswordTest =
        let
          fixture = pkgs.runCommand "login-password-fixture" { } ''
            export HOME=$TMPDIR
            mkdir $out
            ${pkgs.age}/bin/age-keygen -o $out/key.txt
            printf 'correct horse battery' | ${pkgs.mkpasswd}/bin/mkpasswd -m yescrypt -s > hash
            ${lib.getExe pkgs.sops} encrypt --age "$(${pkgs.age}/bin/age-keygen -y $out/key.txt)" \
              --input-type binary --output-type binary hash > $out/login-password-hash.txt
          '';
        in
        pkgs.testers.nixosTest {
          name = "login-password";
          nodes.machine = _: {
            imports = [
              inputs.sops-nix.nixosModules.sops
              ../modules/features/login-password/nixos.nix
              ../modules/features/homelab/personal-server/nixos.nix
            ];
            homelab.personalServer.enable = true;
            lukasf.loginPassword = {
              enable = true;
              sopsFile = "${fixture}/login-password-hash.txt";
            };
            users.users.lukasf = {
              isNormalUser = true;
              extraGroups = [ "wheel" ];
            };
            sops.validateSopsFiles = false;
            sops.age.keyFile = "/run/age-key.txt";
            boot.initrd.systemd = {
              contents."/etc/age-key.txt".source = "${fixture}/key.txt";
              services.age-key = {
                wantedBy = [ "initrd.target" ];
                before = [ "initrd.target" ];
                unitConfig.DefaultDependencies = false;
                serviceConfig.Type = "oneshot";
                script = "cp /etc/age-key.txt /run/age-key.txt";
              };
            };
            system.stateVersion = "26.05";
          };
          testScript = ''
            machine.wait_for_unit("multi-user.target")

            def shadow(user):
                return machine.succeed(f"getent shadow {user} | cut -d: -f2").strip()

            expected = machine.succeed("cat /run/secrets-for-users/login-password-hash").strip()
            assert expected.startswith("$y$")
            assert shadow("root") == expected
            assert shadow("lukasf") == expected
            machine.fail("id nixos")

            # State of an installed host: another password, a leftover account.
            machine.succeed("echo root:old-password | chpasswd; echo lukasf:old-password | chpasswd")
            machine.succeed("useradd -m -G wheel nixos")
            assert shadow("root") != expected
            machine.succeed("/run/current-system/activate")
            assert shadow("root") == expected
            assert shadow("lukasf") == expected
            machine.fail("id nixos")

            machine.wait_until_tty_matches("1", "login: ")
            machine.send_chars("lukasf\n")
            machine.wait_until_tty_matches("1", "Password: ")
            machine.send_chars("correct horse battery\n")
            machine.wait_until_succeeds("pgrep -u lukasf bash")
          '';
        };

      gcRootsCleanerTest = pkgs.testers.nixosTest {
        name = "nix-gc-roots-cleaner";
        nodes.machine =
          { ... }:
          {
            imports = [
              ../modules/features/nix/gc-roots-cleaner/nixos.nix
            ];
            nix.gc = {
              automatic = true;
              dates = "hourly";
            };
            system.stateVersion = "25.05";
          };
        testScript = ''
          machine.wait_for_unit("nix-gc-roots-cleaner.timer")
          machine.succeed("test -e /etc/systemd/system/nix-gc-roots-cleaner.service")
        '';
      };

      # Every family the Sway workstation session names must resolve to
      # itself, not to a fallback: a missing one shows as boxes in the bar
      # or as proportional glyphs in terminal cells.
      desktopFontsTest = pkgs.testers.nixosTest {
        name = "desktop-fonts";
        nodes.machine = _: {
          imports = [ ../modules/features/desktop/fonts/nixos.nix ];
          desktop.fonts.enable = true;
          environment.systemPackages = [ pkgs.fontconfig ];
          system.stateVersion = "26.05";
        };
        testScript = ''
          machine.wait_for_unit("multi-user.target")
          families = [
              "Cantarell",
              "Fira Code",
              "Adwaita Sans",
              "Adwaita Mono",
              "Symbols Nerd Font",
              "Symbols Nerd Font Mono",
              "Noto Color Emoji",
              "DejaVu Sans",
              "DejaVu Sans Mono",
              "Liberation Sans",
              "Fixed",
          ]
          for family in families:
              got = machine.succeed(f"fc-match -f '%{{family[0]}}' '{family}'").strip()
              assert got == family, f"{family!r} resolves to {got!r}"
          # The major version is part of the family name and moves with nixpkgs.
          machine.succeed("fc-list : family | grep -E '^Font Awesome [0-9]+ Free'")
          machine.succeed("fc-list : family | grep -E '^Font Awesome [0-9]+ Brands'")
          # Generic aliases as on the workstations.
          assert machine.succeed("fc-match -f '%{family[0]}' monospace").strip() == "DejaVu Sans Mono"
          assert machine.succeed("fc-match -f '%{family[0]}' emoji").strip() == "Noto Color Emoji"
        '';
      };

      # The build-time free-space floor reaches nix.conf where the desktop
      # layers turn it on, and nowhere else: a server or the cloud-desktop
      # must keep Nix's default of never collecting during a build.
      nixFreeSpaceFloorTest = pkgs.testers.nixosTest {
        name = "nix-free-space-floor";
        nodes = {
          desktop = _: {
            imports = [ ../modules/features/base/nixos.nix ];
            profiles.base.nixFreeSpaceFloor.enable = true;
            system.stateVersion = "25.05";
          };
          server = _: {
            imports = [ ../modules/features/base/nixos.nix ];
            system.stateVersion = "25.05";
          };
        };
        testScript = ''
          start_all()
          desktop.wait_for_unit("multi-user.target")
          server.wait_for_unit("multi-user.target")
          assert desktop.succeed("nix config show min-free").strip() == str(10 * 1024**3)
          assert desktop.succeed("nix config show max-free").strip() == str(30 * 1024**3)
          assert server.succeed("nix config show min-free").strip() == "0"
          server.fail("grep -E '^(min|max)-free' /etc/nix/nix.conf")
        '';
      };

      # lukasf.selkies renders three kinds of input into the user unit:
      # its own options, `settings` (SELKIES_<NAME>) and `environment`
      # (verbatim). The last one carries the switch without which the
      # browser path of the cloud desktop has no picture on a Radeon, so a
      # refactor that drops it must fail here and not on the live desktop.
      selkiesUnitTest = pkgs.testers.nixosTest {
        name = "selkies-unit";
        nodes.machine = _: {
          imports = [ ../modules/features/selkies/nixos.nix ];
          users.users.alice.isNormalUser = true;
          lukasf.selkies = {
            enable = true;
            # The unit file is the subject; nothing is started.
            package = pkgs.writeShellScriptBin "selkies" "exec sleep infinity" // {
              web = pkgs.emptyDirectory;
            };
            basicAuth.enable = false;
            wayland.enable = true;
            headless = {
              enable = false;
              user = "alice";
            };
            settings.use_cpu = "true|locked";
            environment.AMD_DEBUG = "noexporteddcc";
          };
          system.stateVersion = "26.05";
        };
        testScript = ''
          unit = "/etc/systemd/user/selkies.service"
          machine.succeed(f"grep -F 'AMD_DEBUG=noexporteddcc' {unit}")
          machine.succeed(f"grep -F 'SELKIES_USE_CPU=true|locked' {unit}")
          machine.succeed(f"grep -F 'SELKIES_WAYLAND=true' {unit}")
          machine.succeed(f"grep -F 'SELKIES_ENABLE_BASIC_AUTH=false' {unit}")
          machine.succeed(f"grep -Fx 'PartOf=graphical-session.target' {unit}")
        '';
      };

      nixRegistryTest = pkgs.testers.nixosTest {
        name = "nix-registry";
        nodes.machine =
          { ... }:
          {
            imports = [
              ../modules/features/nix/registry/nixos.nix
            ];
            _module.args.inputs = inputs;
            lukasf.nixRegistry.enable = true;
            system.stateVersion = "25.05";
          };
        testScript = ''
          machine.succeed("test -s /etc/nix/registry.json")
        '';
      };

      rke2ModuleTest = pkgs.testers.nixosTest {
        name = "homelab-rke2-module";
        nodes.machine =
          { lib, ... }:
          {
            imports = [
              ../modules/features/homelab/kubernetes/nixos.nix
            ];

            networking.hostName = "rke2-test";
            homelab.kubernetes = {
              enable = true;
              distribution = "rke2";
              role = "server";
              serverAddr = "https://192.168.124.10:9345";
              tokenFile = "/run/secrets/rke2-token";
              nodeName = "rke2-test";
              nodeIP = "192.168.124.11";
              nodeLabels = [
                "h4xx.io/cluster=testingrke2"
                "h4xx.io/storage.longhorn=true"
              ];
              tlsSans = [
                "192.168.124.10"
                "testingrke2-api"
              ];
              extraFlags = [ "--flannel-iface=eth0" ];
              longhorn.enable = true;
              rke2 = {
                cni = "canal";
                disable = [ "rke2-ingress-nginx" ];
              };
              highAvailability = {
                enable = true;
                virtualIP = "192.168.124.10";
                virtualIPPrefixLength = 24;
                interface = "eth0";
                nodeIPs = [
                  "192.168.124.11"
                  "192.168.124.12"
                  "192.168.124.13"
                ];
                priority = 130;
                virtualRouterId = 72;
              };
              gitops = {
                enable = true;
                repoURL = "https://example.invalid/flux-cluster.git";
                path = "./overlays/testingrke2";
              };
            };

            systemd.services.rke2-server.wantedBy = lib.mkForce [ ];
            systemd.services.keepalived.wantedBy = lib.mkForce [ ];
            systemd.services.flux-gitops.wantedBy = lib.mkForce [ ];
            system.stateVersion = "26.05";
          };
        nodes.agent =
          { lib, ... }:
          {
            imports = [
              ../modules/features/homelab/kubernetes/nixos.nix
            ];

            networking.hostName = "rke2-agent-test";
            homelab.kubernetes = {
              enable = true;
              distribution = "rke2";
              role = "agent";
              serverAddr = "https://192.168.124.10:9345";
              tokenFile = "/run/secrets/rke2-token";
              nodeName = "rke2-agent-test";
              nodeIP = "192.168.124.12";
              nodeLabels = [ "h4xx.io/cluster=testingrke2" ];
              extraFlags = [ "--flannel-iface=eth0" ];
            };

            systemd.services.rke2-agent.wantedBy = lib.mkForce [ ];
            system.stateVersion = "26.05";
          };
        nodes.standalone =
          { lib, ... }:
          {
            imports = [
              ../modules/features/homelab/kubernetes/nixos.nix
            ];

            networking.hostName = "rke2-standalone-test";
            homelab.kubernetes = {
              enable = true;
              distribution = "rke2";
              role = "server";
              tokenFile = "/run/secrets/rke2-token";
              nodeName = "rke2-standalone-test";
            };

            systemd.services.rke2-server.wantedBy = lib.mkForce [ ];
            system.stateVersion = "26.05";
          };
        testScript = ''
          machine.wait_for_unit("multi-user.target")
          machine.succeed("systemctl cat rke2-server.service | grep -F -- '--server https://192.168.124.10:9345'")
          machine.succeed("systemctl cat rke2-server.service | grep -F -- '--cni=canal'")
          machine.succeed("systemctl cat rke2-server.service | grep -F -- '--disable=rke2-ingress-nginx'")
          machine.succeed("systemctl cat rke2-server.service | grep -F -- '--tls-san=testingrke2-api'")
          machine.succeed("systemctl cat rke2-server.service | grep -F -- '--node-label=h4xx.io/storage.longhorn=true'")
          machine.succeed("systemctl show flux-gitops.service -p Restart --value | grep -Fx on-failure")
          machine.succeed("config=$(systemctl show keepalived.service -p ExecStart --value | sed -n 's/.* -f \\([^ ;]*\\).*/\\1/p'); test -n \"$config\"; grep -F '192.168.124.10/24' \"$config\"")
          machine.succeed("config=$(systemctl show keepalived.service -p ExecStart --value | sed -n 's/.* -f \\([^ ;]*\\).*/\\1/p'); test -n \"$config\"; grep -F '192.168.124.12' \"$config\"")
          machine.succeed("test -x /run/current-system/sw/bin/rke2")
          machine.succeed("test -x /run/current-system/sw/bin/iscsiadm")
          machine.succeed("test -x /run/current-system/sw/bin/mount.nfs")

          agent.wait_for_unit("multi-user.target")
          agent.succeed("systemctl cat rke2-agent.service | grep -F -- '--server https://192.168.124.10:9345'")
          agent.succeed("systemctl cat rke2-agent.service | grep -F -- '/run/secrets/rke2-token'")
          agent.fail("systemctl cat rke2-agent.service | grep -F -- '--cni='")
          agent.fail("systemctl cat rke2-agent.service | grep -F -- '--disable='")

          standalone.wait_for_unit("multi-user.target")
          standalone.fail("systemctl cat rke2-server.service | grep -F -- '--server'")
        '';
      };

      shadowClientTest = pkgs.testers.nixosTest {
        name = "shadow-client-appimage";
        nodes.machine =
          { ... }:
          {
            imports = [
              ../modules/features/shadow-tech/nixos.nix
            ];
            lukasf.shadowTech.enable = true;
            system.stateVersion = "25.05";
          };
        testScript = ''
          machine.wait_for_unit("multi-user.target")
          machine.succeed("test -x /run/current-system/sw/bin/shadow")
          machine.succeed("test -f /run/current-system/sw/share/applications/shadow-client-appimage.desktop")
          machine.succeed("test -u /run/wrappers/bin/chrome-sandbox || test -u /run/wrappers/bin/shadow-chrome-sandbox")
        '';
      };

      icarusVmRunner = pkgs.writeShellScriptBin "run-imm-xvfb" ''
        set -euo pipefail

        display="''${IMM_XVFB_DISPLAY:-:99}"
        ${pkgs.xvfb}/bin/Xvfb "$display" -screen 0 1280x720x24 -nolisten tcp >/tmp/imm-xvfb.log 2>&1 &
        xvfb_pid="$!"

        cleanup() {
          ${pkgs.wineWow64Packages.full}/bin/wineserver -k >/dev/null 2>&1 || true
          sleep 1
          ${pkgs.procps}/bin/pkill -u "$(id -u)" -f 'IcarusModManager\.exe|explorer\.exe|wine|wineboot|services\.exe|rpcss\.exe|winedevice\.exe|wineserver' >/dev/null 2>&1 || true
          kill "$xvfb_pid" >/dev/null 2>&1 || true
        }
        trap cleanup EXIT

        sleep 1
        export DISPLAY="$display"
        "$@"
      '';

      icarusUpdateDatabaseTest = pkgs.writeShellScriptBin "imm-update-database-test" ''
        set -euo pipefail

        icarus-mod-manager >/tmp/imm-update-db.log 2>&1 &
        app_pid="$!"

        cleanup() {
          status="$?"
          if [ "$status" -ne 0 ]; then
            echo "imm-update-database-test failed with status $status" >&2
            echo "--- windows before ---" >&2
            cat /tmp/imm-window-names >&2 || true
            echo "--- windows after ---" >&2
            cat /tmp/imm-window-name-after >&2 || true
            echo "--- processes ---" >&2
            ps -ef | grep -E 'Icarus|wine|wineserver|explorer' >&2 || true
            echo "--- app log ---" >&2
            cat /tmp/imm-update-db.log >&2 || true
          fi
          kill "$app_pid" >/dev/null 2>&1 || true
          exit "$status"
        }
        trap cleanup EXIT

        i=0
        while [ "$i" -lt 60 ]; do
          ${pkgs.xdotool}/bin/xdotool search --name '.*' 2>/dev/null | while read -r window_id; do
            ${pkgs.xdotool}/bin/xdotool getwindowname "$window_id" 2>/dev/null || true
          done >/tmp/imm-window-names
          if ${pkgs.xdotool}/bin/xdotool search --name 'Icarus|Mod Downloads' >/tmp/imm-window-id 2>/dev/null; then
            break
          fi
          i=$((i + 1))
          sleep 1
        done

        if [ ! -s /tmp/imm-window-id ]; then
          cat /tmp/imm-window-names >&2 || true
          cat /tmp/imm-update-db.log >&2 || true
          exit 1
        fi
        window_id="$(head -n 1 /tmp/imm-window-id)"
        ${pkgs.xdotool}/bin/xdotool windowactivate "$window_id" || true
        ${pkgs.xdotool}/bin/xdotool mousemove --window "$window_id" 62 50 click 1
        sleep 20
        if ! ${pkgs.xdotool}/bin/xdotool getwindowname "$window_id" >/tmp/imm-window-name-after 2>/dev/null; then
          cat /tmp/imm-update-db.log >&2 || true
          exit 1
        fi
        if ps -p "$app_pid" -o stat= | grep -q R; then
          echo "Icarus Mod Manager stayed CPU-runnable after Update Database click." >&2
          cat /tmp/imm-window-names >&2 || true
          cat /tmp/imm-window-name-after >&2 || true
          cat /tmp/imm-update-db.log >&2 || true
          exit 1
        fi
      '';

      icarusModManagerTest = pkgs.testers.nixosTest {
        name = "icarus-mod-manager";
        nodes.machine =
          { ... }:
          {
            imports = [
              inputs.home-manager.nixosModules.home-manager
            ];

            users.users.icarus = {
              isNormalUser = true;
              password = "icarus-test";
            };

            home-manager.useGlobalPkgs = true;
            home-manager.useUserPackages = true;
            home-manager.users.icarus = {
              imports = [
                ../modules/features/gaming/icarus-mod-manager/home.nix
              ];

              home.stateVersion = "26.05";
              programs.icarusModManager = {
                enable = true;
                icarusContentDir = "/home/icarus/Icarus/Icarus/Content";
                mutableDataDir = "/home/icarus/.local/share/icarus-mod-manager-test";
                winePrefix = "/home/icarus/.local/share/wineprefixes/icarus-mod-manager-test";
                smokeTestSeconds = 15;
              };
            };

            environment.systemPackages = [
              icarusUpdateDatabaseTest
              icarusVmRunner
              pkgs.procps
              pkgs.xdotool
              pkgs.xvfb
            ];

            virtualisation = {
              cores = 2;
              memorySize = 4096;
            };

            system.stateVersion = "26.05";
          };
        testScript = ''
          machine.wait_for_unit("multi-user.target")
          machine.wait_for_unit("home-manager-icarus.service")
          machine.succeed("su - icarus -c 'mkdir -p /home/icarus/Icarus/Icarus/Content/Data /home/icarus/Icarus/Icarus/Content/Paks/mods && touch /home/icarus/Icarus/Icarus/Content/Data/data.pak'")
          machine.succeed("su - icarus -c 'IMM_VERBOSE=1 run-imm-xvfb timeout 240s icarus-mod-manager --self-test'")
          machine.succeed("su - icarus -c 'printf %s trailing-bytes > /home/icarus/.local/share/icarus-mod-manager-test/repos.json'")
          machine.succeed("su - icarus -c 'IMM_VERBOSE=1 run-imm-xvfb timeout 120s imm-update-database-test'")
          machine.succeed("su - icarus -c 'IMM_VERBOSE=1 run-imm-xvfb timeout 180s icarus-mod-manager --smoke-test'")
          machine.succeed("su - icarus -c 'test ! -e /home/icarus/.local/share/icarus-mod-manager-test/repos.json || ${pkgs.python3}/bin/python3 -m json.tool /home/icarus/.local/share/icarus-mod-manager-test/repos.json >/dev/null'")
          machine.succeed("su - icarus -c 'find /home/icarus/.local/share/icarus-mod-manager-test -maxdepth 1 -name repos.json.corrupt.\\* -print -quit | grep -q .'")
          machine.succeed("su - icarus -c 'test -f /home/icarus/.local/share/icarus-mod-manager-test/UnrealPak/Engine/Binaries/Win64/UnrealPak.exe'")
          machine.succeed("su - icarus -c 'test -f /home/icarus/.local/share/icarus-mod-manager-test/data/Items/D_ItemsStatic.json'")
          machine.succeed("su - icarus -c 'grep -F \"IcarusContent=Z:\\\\home\\\\icarus\\\\Icarus\\\\Icarus\\\\Content\" /home/icarus/.local/share/icarus-mod-manager-test/IcarusModManager.ini'")
          machine.succeed("su - icarus -c 'grep -F \"UE4PakEXE=Z:\\\\home\\\\icarus\\\\.local\\\\share\\\\icarus-mod-manager-test\\\\UnrealPak\\\\Engine\\\\Binaries\\\\Win64\\\\UnrealPak.exe\" /home/icarus/.local/share/icarus-mod-manager-test/IcarusModManager.ini'")
          machine.succeed("su - icarus -c '${pkgs.python3}/bin/python3 - <<\"PY\"\nimport json\nimport zipfile\nfrom pathlib import Path\n\napp = Path(\"/home/icarus/.local/share/icarus-mod-manager-test\")\narchive = Path(\"/tmp/Test_Mod.EXMODZ\")\nwith zipfile.ZipFile(archive, \"w\") as handle:\n    handle.writestr(\"Extracted Mods/Test_Mod.EXMOD\", \"test exmod\")\n    handle.writestr(\"Test_Mod/readme.txt\", \"test readme\")\n(app / \"repos.json\").write_text(\"{}\\n\", encoding=\"utf-8\")\n(app / \"mods.json\").write_text(json.dumps({\"documents\": [{\"fields\": {\"name\": {\"stringValue\": \"Test Mod\"}, \"author\": {\"stringValue\": \"Nix\"}, \"version\": {\"stringValue\": \"1.0\"}, \"compatibility\": {\"stringValue\": \"All\"}, \"files\": {\"mapValue\": {\"fields\": {\"exmodz\": {\"stringValue\": archive.as_uri()}}}}}}]}) + \"\\n\", encoding=\"utf-8\")\nPY'")
          machine.succeed("su - icarus -c 'IMM_VERBOSE=1 run-imm-xvfb timeout 120s icarus-mod-manager --download-mod \"Test Mod\"'")
          machine.succeed("su - icarus -c 'grep -F \"test exmod\" /home/icarus/.local/share/icarus-mod-manager-test/Extracted_Mods/Test_Mod.EXMOD'")
          machine.succeed("su - icarus -c 'grep -F \"test readme\" /home/icarus/.local/share/icarus-mod-manager-test/Test_Mod/readme.txt'")
        '';
      };

      # The container image behind the cloud-desktop flux app. The nix build
      # only proves evaluation; what broke in production was runtime session
      # wiring (XDG dirs, xfconfd D-Bus activation, fonts), so the test boots
      # the real image and asserts the desktop actually comes up.
      selkiesDesktopImageTest = pkgs.testers.nixosTest {
        name = "selkies-desktop-image";
        nodes.machine = _: {
          virtualisation.docker.enable = true;
          virtualisation.memorySize = 4096;
          virtualisation.diskSize = 8192;
          environment.systemPackages = [ pkgs.curl ];
          system.stateVersion = "26.05";
        };
        testScript = ''
          machine.wait_for_unit("docker.service")
          machine.succeed("docker load < ${pkgs.selkies-desktop-image}")
          machine.succeed(
              "docker run -d --name sd -e PASSWORD=test -p 127.0.0.1:8080:8080 selkies-desktop:latest"
          )

          # Server up, basic auth enforced: 401 anonymous, 200 with the password.
          machine.wait_until_succeeds(
              "curl -sf -u ubuntu:test -o /dev/null http://127.0.0.1:8080/", timeout=300
          )
          machine.succeed(
              "test \"$(curl -s -o /dev/null -w '%{http_code}' http://127.0.0.1:8080/)\" = 401"
          )

          # The XFCE session is genuinely running: xfwm4 owns the EWMH check
          # window, and xfconfd was D-Bus-activated (both were broken when the
          # image shipped without XDG_CONFIG_DIRS/XDG_DATA_DIRS).
          machine.wait_until_succeeds(
              "docker exec sd xprop -root -display :0 _NET_SUPPORTING_WM_CHECK | grep -q 'window id'",
              timeout=120,
          )
          machine.succeed(
              "wid=$(docker exec sd xprop -root -display :0 _NET_SUPPORTING_WM_CHECK | grep -o '0x[0-9a-f]*'); "
              + "docker exec sd xprop -id $wid -display :0 _NET_WM_NAME | grep -q Xfwm4"
          )
          machine.succeed("docker exec sd sh -c 'cat /proc/[0-9]*/comm' | grep -qx xfconfd")
          machine.succeed("docker exec sd sh -c 'cat /proc/[0-9]*/comm' | grep -q pulseaudio")

          # Regression guards for the exact failures seen in production.
          # Grep a dump, not the live pipe: grep -q closing the pipe early
          # kills `docker logs` with SIGPIPE (exit 141) under pipefail.
          machine.succeed("docker logs sd > /tmp/sd.log 2>&1")
          machine.fail("grep -qi 'failsafe session' /tmp/sd.log")
          machine.fail("grep -q 'Fontconfig error' /tmp/sd.log")

          # The VA-API vendor detection ran and fell back cleanly (no GPU here).
          machine.succeed("grep -q 'VA-API driver: none' /tmp/sd.log")
        '';
      };

      # Two machines, a real Sunshine and a real Moonlight: the autopair unit
      # has to get from "never seen each other" to a working pairing with no
      # display and nobody typing a PIN. Sunshine has nothing to capture here
      # and says so, but its pairing and web API do not depend on that.
      moonlightAutopairTest = pkgs.testers.nixosTest {
        name = "moonlight-autopair";
        nodes.server = _: {
          networking.firewall.allowedTCPPorts = [
            47984
            47989
            47990
          ];
          users.users.sunshine = {
            isNormalUser = true;
            uid = 1000;
          };
          environment.systemPackages = [
            pkgs.curl
            pkgs.jq
          ];
          systemd.services.sunshine = {
            wantedBy = [ "multi-user.target" ];
            after = [ "network.target" ];
            environment.HOME = "/home/sunshine";
            serviceConfig = {
              User = "sunshine";
              ExecStartPre = "${lib.getExe pkgs.sunshine} --creds admin test-password";
              ExecStart = lib.getExe pkgs.sunshine;
              Restart = "on-failure";
            };
          };
          system.stateVersion = "26.05";
        };
        nodes.client = _: {
          imports = [
            inputs.sops-nix.nixosModules.sops
            ../modules/features/gaming/moonlight-autopair/nixos.nix
          ];
          users.users.alice = {
            isNormalUser = true;
            uid = 1000;
          };
          environment.systemPackages = [ pkgs.moonlight-qt ];
          # Stands in for the sops secret.
          environment.etc."moonlight-autopair.netrc".text = ''
            machine server login admin password test-password
          '';
          lukasf.moonlightAutopair = {
            enable = true;
            user = "alice";
            credentialsFile = "/etc/moonlight-autopair.netrc";
            hosts.server = { };
          };
          system.stateVersion = "26.05";
        };
        testScript = ''
          api = "curl -sk -u admin:test-password https://localhost:47990"
          run = "systemctl --user --machine=alice@.host start moonlight-autopair.service"
          journal = "journalctl --no-pager -t moonlight-autopair"


          def clients():
              return server.succeed(f"{api}/api/clients/list | jq -c '[.named_certs[] | .name]'").strip()


          start_all()
          server.wait_for_open_port(47989)
          server.wait_for_open_port(47990)
          client.wait_for_unit("multi-user.target")
          client.succeed("loginctl enable-linger alice")
          client.wait_for_unit("user@1000.service")
          client.succeed("systemctl --user --machine=alice@.host is-active moonlight-autopair.timer")

          with subtest("first run pairs under the client's host name"):
              assert clients() == "[]"
              client.succeed(run)
              assert clients() == '["client"]', clients()
              client.succeed(f"{journal} | grep -q 'server: paired as client'")
              # The pairing is real: Moonlight fetches the app list over
              # mutually authenticated TLS.
              client.succeed(
                  "su - alice -c 'QT_QPA_PLATFORM=offscreen SDL_VIDEODRIVER=dummy timeout 45 moonlight list server'"
              )

          with subtest("second run is quiet and changes nothing"):
              client.succeed(run)
              assert clients() == '["client"]', clients()
              assert client.succeed(f"{journal} | grep -c 'not paired'").strip() == "1"

          with subtest("a lost client identity replaces its record instead of duplicating it"):
              client.succeed("rm -rf '/home/alice/.config/Moonlight Game Streaming Project'")
              client.succeed(run)
              assert clients() == '["client"]', clients()
              assert client.succeed(f"{journal} | grep -c 'paired as client'").strip() == "2"

          with subtest("a client the host forgot is paired again"):
              server.succeed(
                  f"{api}/api/clients/unpair-all -X POST -H 'Content-Type: application/json' -d '{{}}'"
              )
              assert clients() == "[]", clients()
              client.succeed(run)
              assert clients() == '["client"]', clients()

          with subtest("an unreachable host is not an error"):
              server.succeed("systemctl stop sunshine.service")
              client.succeed(run)
              client.fail(f"{journal} | grep -qi 'fail'")
        '';
      };

      x86_64LinuxOnlyChecks = lib.optionalAttrs (pkgs.stdenv.hostPlatform.system == "x86_64-linux") {
        homelab-rke2-module = rke2ModuleTest;
        shadow-client-appimage = shadowClientTest;
        icarus-mod-manager = icarusModManagerTest;
        selkies-desktop-image = selkiesDesktopImageTest;
        moonlight-autopair = moonlightAutopairTest;
      };
      linuxChecks = lib.optionalAttrs pkgs.stdenv.hostPlatform.isLinux (
        {
          pipewire-stack = pipewireTest;
          initrd-ssh-unlock = initrdSshUnlockTest;
          login-password = loginPasswordTest;
          nix-gc-roots-cleaner = gcRootsCleanerTest;
          nix-registry = nixRegistryTest;
          nix-free-space-floor = nixFreeSpaceFloorTest;
          desktop-fonts = desktopFontsTest;
          selkies-unit = selkiesUnitTest;
        }
        // x86_64LinuxOnlyChecks
        // collectAndMerge extractIntegrationTests
      );
      # Guard the mac config with `nix flake check` on darwin. Kept behind
      # optionalAttrs so Linux runs never evaluate darwinConfigurations.
      darwinChecks = lib.optionalAttrs (pkgs.stdenv.hostPlatform.system == "aarch64-darwin") {
        work-mbp-01-eval = self.darwinConfigurations.work-mbp-01.system;
      };
    in
    {
      checks = linuxChecks // darwinChecks;
    };

  flake.nixosModules.integrationTests =
    { lib, ... }:
    {
      options.integrationTests = lib.mkOption {
        type = lib.types.attrsOf lib.types.package;
        default = { };
        description = "pkgs.nixosTest derivations to include in nix flake check.";
      };
    };
}
