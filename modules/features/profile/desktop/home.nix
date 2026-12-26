# Desktop profile for personal Linux workstations
# Enables GUI applications, development tools, and AI assistants
{
  config,
  inputs,
  lib,
  pkgs,
  profile ? null,
  ...
}:

let
  # Single source of truth lives in profile/core/home.nix.
  desktopEnabled = config.profiles.desktop.enable;

  # Workstation profiles get extra development tools
  personalWorkstationProfiles = [
    "tux"
    "lenovo"
  ];

  # LLM backend configuration per profile. srv4 runs llama.cpp on the
  # historical Ollama port so existing network paths stay stable.
  llmApiBaseUrlByProfile = {
    srv4 = "http://127.0.0.1:11434/v1";
    tux = "http://srv4.lab.h4xx.io:11434/v1";
    tab = "http://srv4.lab.h4xx.io:11434/v1";
    lenovo = "http://srv4.lab.h4xx.io:11434/v1";
  };
  llmOpenWebUiByProfile = {
    srv4 = "http://127.0.0.1:3000";
    tux = "http://srv4.lab.h4xx.io:3000";
    tab = "http://srv4.lab.h4xx.io:3000";
    lenovo = "http://srv4.lab.h4xx.io:3000";
  };
  defaultLlmApiBaseUrl = "http://srv4.lab.h4xx.io:11434/v1";
  defaultOpenWebUiUrl = "http://srv4.lab.h4xx.io:3000";
  defaultLlmModel = "qwen3:8b";
  defaultOpencodeLlmModel = defaultLlmModel;
  srv4ContextLimit = 32768;
  defaultOpencodeModel = "llama-cpp/${defaultOpencodeLlmModel}";
  kimiApiModel = "kimi-k3";
  favoriteLlmModels = [
    "qwen3:8b"
    "qwen3-coder:30b"
    "qwen3-coder:30b-quality"
    "qwen3:30b"
    "qwen3.8:27b"
    "qwen3-coder-next"
  ];
  kimiApiModels = [
    kimiApiModel
    "kimi-k2.7-code"
    "kimi-k2.7-code-highspeed"
  ];
  resolvedLlmApiBaseUrl =
    if profile != null && builtins.hasAttr profile llmApiBaseUrlByProfile then
      llmApiBaseUrlByProfile.${profile}
    else
      defaultLlmApiBaseUrl;
  resolvedOpenWebUiUrl =
    if profile != null && builtins.hasAttr profile llmOpenWebUiByProfile then
      llmOpenWebUiByProfile.${profile}
    else
      defaultOpenWebUiUrl;
  resolvedLlamaCppHost = lib.removeSuffix "/v1" (lib.removeSuffix "/" resolvedLlmApiBaseUrl);

  isLinuxDesktop = desktopEnabled && (!pkgs.stdenv.hostPlatform.isDarwin);
  isPersonalWorkstation = profile != null && lib.elem profile personalWorkstationProfiles;
  isLinuxWorkstation = isPersonalWorkstation && (!pkgs.stdenv.hostPlatform.isDarwin);
in
{
  config = lib.mkMerge [
    (lib.mkIf isLinuxDesktop {
      programs.kubeconfig = {
        enable = lib.mkDefault true;
        defaultContext = lib.mkDefault "homelab-prod";
        clusters = lib.mkDefault [
          {
            name = "homelab-prod";
            mode = "ssh";
            # srv2 is an agent since the 2026-09-21 control-plane surgery -
            # agents have no admin kubeconfig. Fetch from srv9 and target the
            # MetalLB apiserver VIP (survives any single control-plane node).
            sshHost = "srv9";
            apiServer = "https://prod.k8s.lab.h4xx.io:6443";
            contextName = "homelab-prod";
          }
          {
            name = "homelab-testing";
            mode = "ssh";
            sshHost = "srv3";
            apiServer = "https://srv3.lab.h4xx.io:6443";
            contextName = "homelab-testing";
          }
          {
            name = "homelab-staging";
            mode = "ssh";
            sshHost = "srv5-k3s-stg1";
            apiServer = "https://srv5-k3s-stg1.lab.h4xx.io:6443";
            contextName = "homelab-staging";
          }
        ];
      };

      programs.bash.shellAliases = {
        scrcpy = "env -u DRI_PRIME -u __NV_PRIME_RENDER_OFFLOAD SDL_VIDEODRIVER=x11 scrcpy --render-driver=opengl --video-codec=h264";
      };

      programs.evolution.enable = lib.mkDefault true;
      programs.evolution.nextcloud.enable = lib.mkDefault true;

      # zathura for PDFs (vim-keys document viewer); feh for images.
      # feh has no PDF backend, so PDFs deliberately do not point at it.
      programs.zathura.enable = lib.mkDefault true;
      programs.feh.enable = lib.mkDefault true;

      xdg.mimeApps = {
        enable = true;
        defaultApplications = {
          "application/pdf" = [ "org.pwmt.zathura.desktop" ];
          "image/jpeg" = [ "feh.desktop" ];
          "image/png" = [ "feh.desktop" ];
          "image/gif" = [ "feh.desktop" ];
          "image/webp" = [ "feh.desktop" ];
          "image/bmp" = [ "feh.desktop" ];
          "text/html" = [ "firefox.desktop" ];
          "x-scheme-handler/http" = [ "firefox.desktop" ];
          "x-scheme-handler/https" = [ "firefox.desktop" ];
          "x-scheme-handler/about" = [ "firefox.desktop" ];
          "x-scheme-handler/unknown" = [ "firefox.desktop" ];
          "x-scheme-handler/mailto" = [ "org.gnome.Evolution.desktop" ];
          "message/rfc822" = [ "org.gnome.Evolution.desktop" ];
          # file-roller for archives; without an explicit default, zathura's
          # comic-book plugin (CBZ = zip) wins application/zip via mimeinfo.cache.
          "application/zip" = [ "org.gnome.FileRoller.desktop" ];
          "application/x-tar" = [ "org.gnome.FileRoller.desktop" ];
          "application/x-compressed-tar" = [ "org.gnome.FileRoller.desktop" ];
          "application/x-bzip-compressed-tar" = [ "org.gnome.FileRoller.desktop" ];
          "application/x-xz-compressed-tar" = [ "org.gnome.FileRoller.desktop" ];
          "application/x-zstd-compressed-tar" = [ "org.gnome.FileRoller.desktop" ];
          "application/x-7z-compressed" = [ "org.gnome.FileRoller.desktop" ];
          "application/vnd.rar" = [ "org.gnome.FileRoller.desktop" ];
          "application/gzip" = [ "org.gnome.FileRoller.desktop" ];
          "application/zstd" = [ "org.gnome.FileRoller.desktop" ];
        };
      };

      programs.moonlight.enable = lib.mkDefault true;

      home.packages = [
        # Read-only disk-diagnostics TUI: IO-latency histogram + SMART in one
        # view. SMART reads need root (`sudo diskwatch`); smartmontools gives
        # it the full attribute tables. From overlays/local-packages.nix.
        pkgs.diskwatch
        pkgs.smartmontools
        # Block-based Markdown notebook TUI; notes stay plain .md files.
        # From overlays/local-packages.nix (pkgs/tsuzuri).
        pkgs.tsuzuri
        pkgs.file-roller
        pkgs.gpodder
        pkgs.obsidian
        pkgs.prusa-slicer
        pkgs.cloudflared
        pkgs.go
        pkgs.gopls
        pkgs.gcc
        pkgs.jameica
        pkgs.masterpdfeditorLicenseCompatible
        pkgs.nodejs_22
        pkgs.noto-fonts-color-emoji
        pkgs.font-awesome
        pkgs.nerd-fonts.symbols-only
        inputs.witr.packages.${pkgs.stdenv.hostPlatform.system}.default
        inputs.sofka.packages.${pkgs.stdenv.hostPlatform.system}.default
      ];

      home.sessionVariables = {
        LLAMA_CPP_HOST = resolvedLlamaCppHost;
        LLAMA_CPP_BASE_URL = resolvedLlmApiBaseUrl;
        NVIM_LLM_BASE_URL = resolvedLlmApiBaseUrl;
        NVIM_LLM_MODEL = defaultLlmModel;
        NVIM_LLM_MODELS = lib.concatStringsSep "," favoriteLlmModels;
        OPENCODE_MODEL = defaultOpencodeModel;
        OPENCODE_KIMI_API_MODEL = "kimi-api/${kimiApiModel}";
        OPENWEBUI_URL = resolvedOpenWebUiUrl;
      }
      // lib.optionalAttrs config.profiles.desktop.nixLd.enable {
        # Required for opencode plugins with native node modules (onnxruntime, etc.)
        # Only meaningful on NixOS hosts with nix-ld; see profiles.desktop.nixLd.
        LD_LIBRARY_PATH = "/run/current-system/sw/share/nix-ld/lib";
      };

      # Enable Nix-managed AI agents and skills (uses config.profiles.desktop from core)
      ai.enable = lib.mkDefault true;

      # OpenCode 2 + plugin set (modules/features/dev/opencode/home.nix).
      lukasf.opencode.enable = lib.mkDefault true;
      # DCP compression thresholds follow the default (srv4) model window.
      lukasf.opencode.contextLimit = lib.mkDefault srv4ContextLimit;
      # Homelab pctx Code Mode MCP gateway (flux-apps apps/pctx) is the
      # default MCP endpoint on personal systems. LAN/WireGuard-only VIP.
      lukasf.opencode.pctx.enable = lib.mkDefault true;
      # DeepSeek on the DGX Spark (slopp.ipv64.de), key from nix-secrets.
      lukasf.opencode.dgxSpark.enable = lib.mkDefault true;

      # Declarative opencode configuration (uses built-in Home Manager module)
      programs.opencode = {
        enable = true;
        settings = {
          model = defaultOpencodeModel;
          disabled_providers = [
            "anthropic"
            "openai"
            "github-copilot"
            "google"
            "opencode"
          ];
          provider."llama-cpp" = {
            npm = "@ai-sdk/openai-compatible";
            name = "llama.cpp";
            options.baseURL = resolvedLlmApiBaseUrl;
            # limit.context must match the llama-server window on srv4
            # (c = 32768 for every preset in
            # scripts/servers/setup-srv4-llm-runtime.sh): without it opencode
            # assumes a huge window, never compacts, and requests grow until
            # the server rejects them.
            models = builtins.listToAttrs (
              map (model: {
                name = model;
                value = {
                  name = model;
                  limit = {
                    context = srv4ContextLimit;
                    output = 8192;
                  };
                };
              }) favoriteLlmModels
            );
          };
          # llama.cpp server on the work MacBook, reachable through an SSH
          # tunnel from either side: llama-mac-up here (works over the VPN)
          # or llama-share-tux on the Mac (same LAN only). Only meaningful
          # while a tunnel and the Mac's server are up; presets/windows mirror
          # modules/features/llama-cpp-server/home.nix.
          provider.llama-tunnel = lib.mkIf (profile == "tux") {
            npm = "@ai-sdk/openai-compatible";
            name = "llama.cpp via work-mbp-01";
            options.baseURL = "http://127.0.0.1:11434/v1";
            models =
              let
                mkModel = name: context: output: {
                  inherit name;
                  limit = {
                    inherit context output;
                  };
                };
              in
              {
                "qwen3.6:35b" = mkModel "qwen3.6:35b (mac tunnel, fast)" 65536 8192;
                "qwen3.6:35b-think" = mkModel "qwen3.6:35b (mac tunnel, thinking)" 65536 32768;
                "qwen3.8:27b" = mkModel "qwen3.8:27b (mac tunnel, thinking medium, vision, 128k)" 131072 32768;
                "qwen4:35b" = mkModel "qwen4:35b (mac tunnel, thinking)" 65536 32768;
                "qwen4:35b-vision" = mkModel "qwen4:35b (mac tunnel, thinking, vision, experimental)" 65536 32768;
                "gpt-oss:20b" = mkModel "gpt-oss:20b (mac tunnel)" 65536 16384;
                "gemma4:26b" = mkModel "gemma4:26b (mac tunnel)" 65536 16384;
              };
          };
          provider."kimi-api" = {
            npm = "@ai-sdk/openai-compatible";
            name = "Kimi API";
            api = "https://api.moonshot.cn/v1";
            env = [ "MOONSHOT_API_KEY" ];
            options.apiKey = "{env:MOONSHOT_API_KEY}";
            models = builtins.listToAttrs (
              map (model: {
                name = model;
                value.name = model;
              }) kimiApiModels
            );
          };
          agent = {
            explore.skills = [
              "flake"
              "flux"
              "git-master"
              "helm"
              "home-manager"
              "kubernetes"
              "neovim-config"
              "nix"
              "sops-secrets"
              "ssh"
              "wireguard"
            ];
            build.skills = [
              "cert-manager"
              "cilium"
              "flake"
              "flux"
              "git-master"
              "helm"
              "home-manager"
              "kubernetes"
              "kustomize"
              "neovim-config"
              "nix"
              "podman"
              "sops-secrets"
              "ssh"
              "systemd"
              "wireguard"
            ];
            plan.skills = [
              "flake"
              "flux"
              "git-master"
              "home-manager"
              "kubernetes"
              "neovim-config"
              "nix"
            ];
          };
        };
        # Skills are managed by lukasf.ai module and installed to ~/.opencode/skills/
      };

      dconf.settings."org/gnome/desktop/wm/keybindings" = {
        "switch-windows" = [ "<Alt>Tab" ];
        "switch-windows-backward" = [ "<Shift><Alt>Tab" ];
        "switch-applications" = [ ];
        "switch-applications-backward" = [ ];
        "switch-input-source" = [ "<Control>space" ];
        "switch-input-source-backward" = [ "<Shift><Control>space" ];
      };

      dconf.settings."org/gnome/desktop/input-sources" = {
        "xkb-options" = [ "grp:ctrl_space_toggle" ];
      };

      # Prevent immediate re-suspend after long idle periods across sleep/resume cycles.
      dconf.settings."org/gnome/settings-daemon/plugins/power" = {
        "sleep-inactive-ac-type" = "nothing";
        "sleep-inactive-battery-type" = "nothing";
        "idle-dim" = false;
      };

      # Keep displays from dimming/blanking while idle.
      dconf.settings."org/gnome/desktop/session" = {
        "idle-delay" = lib.hm.gvariant.mkUint32 0;
      };
    })
    (lib.mkIf isLinuxWorkstation {
      programs.bash.shellAliases = {
        llm-srv4-models = "ssh srv4 'curl -fsS http://127.0.0.1:11434/v1/models'";
        opencode-qwen3-coder = "OPENCODE_MODEL=llama-cpp/qwen3-coder:30b opencode";
        opencode-kimi-api = "OPENCODE_MODEL=kimi-api/${kimiApiModel} opencode";
      };

      home.packages = lib.mkAfter [
        pkgs.podman
        pkgs.btop
        # Thunderstore mod manager: profiles, one-click installs, and it puts
        # BepInEx in place for you. Note it does NOT support Icarus - the
        # supported list is 308 games and Icarus is not on it. Icarus is
        # covered by programs.icarusModManager below, which is a different
        # tool (Jimk72's Windows app under Wine). This is for Valheim and
        # friends, where the server now has BepInEx enabled.
        pkgs.r2modman
        # GUI display configurator for wlroots (Sway): arrange outputs, pick
        # mode/scale/rotation. Worth knowing for the LG Ultra HD on HDMI-A-1:
        # the link only offers 3840x2160 at max 30Hz (HDMI 1.4 bandwidth -
        # cable, port or monitor input), while 2560x1440@60 is available and
        # usually the better desktop pick. wdisplays makes that a click
        # instead of a swaymsg incantation.
        pkgs.wdisplays
      ];

      programs.icarusModManager = {
        enable = true;
      };

      # Daily git backup of the second-brain Obsidian vault to Forgejo.
      # Inert (ConditionPathExists) until the vault repo is cloned on the host.
      lukasf.secondBrainBackup.enable = lib.mkDefault true;
    })
    (lib.mkIf (profile == "tux") {
      # AI video from ComfyUI on work-mbp-01: the Mac starts the reverse
      # tunnel (video-share-tux there, same mechanism as llama-share-tux),
      # tux consumes the web UI through localhost. Only tux gets these: the
      # tunnel key is trusted on its sshd alone, so the tunnel can only
      # terminate here. See docs/services/video-gen.md.
      programs.bash.shellAliases = {
        video-open = "xdg-open http://127.0.0.1:8188/";
        video-wait = "echo -n 'waiting for the video tunnel'; until curl -fsSo /dev/null http://127.0.0.1:8188/; do printf '.'; sleep 2; done; echo ' up'";
        video-fetch = "mkdir -p ~/media/Videos/ai && curl -fsSLo \"~/media/Videos/ai/\$(basename \$1)\" \"http://127.0.0.1:8188/view?filename=\$1&type=output\"";
      };
    })
  ];
}
