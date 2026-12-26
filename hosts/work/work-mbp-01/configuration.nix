{
  config,
  inputs,
  lib,
  pkgs,
  secrets,
  ...
}:
let
  llamaBaseUrl = "http://127.0.0.1:11434";
  # llama.cpp preset used by the neovim/Ollama-style env (port 11434).
  llamaModel = "qwen3.6:35b";
  # Default for opencode and its agents. llama.cpp is the only runtime here:
  # MLX was dropped (nixpkgs build is CPU-only; the Metal PyPI build has no
  # memory guard and panicked the machine with a 27B under a real prompt).
  defaultOpencodeModel = "llama-cpp/${llamaModel}";
in
{
  networking.hostName = "work-mbp-01";

  # Let root fetch the private nix-secrets flake input during
  # `sudo darwin-rebuild switch` (deploy key installed out of band).
  lukasf.nixSecretsAccess.enable = true;

  # Remote Login, key-only, for lukasfriedhoff. tux-h4xx-01 logs in with the
  # shared personal desktop key.
  lukasf.sshServer = {
    enable = true;
    user = "lukasfriedhoff";
    authorizedKeyFiles = [ ../../../resources/ssh/authorized/tux-h4xx-01.pub ];
  };

  # Hugging Face token for model downloads (anonymous pulls are throttled).
  # Decrypted by sops-nix at activation; the user-level LLM servers read it.
  sops.age.keyFile = "/Users/lukasfriedhoff/.config/sops/age/keys.txt";
  sops.secrets.hf-token = {
    sopsFile = "${secrets.primary}/hf-token.txt";
    format = "binary";
    owner = "lukasfriedhoff";
    mode = "0400";
  };

  # Local llama.cpp API for GUI apps (terminal apps get it via home-manager
  # session variables).
  launchd.user.envVariables = {
    OLLAMA_HOST = llamaBaseUrl;
    NVIM_OLLAMA_URL = llamaBaseUrl;
    NVIM_OLLAMA_MODEL = llamaModel;
    NVIM_LLM_BASE_URL = "${llamaBaseUrl}/v1";
    NVIM_LLM_MODEL = llamaModel;
  };

  home-manager.users.lukasfriedhoff = {
    # Push access to the Forgejo primary (git.h4xx.io) from this Mac. The
    # lukasf token is host-scoped (work-mbp-01 desktop secret, format
    # `user:token`) and decrypted at use time - nothing lands on disk. The
    # host-wide section also answers for second-brain before the workmac
    # helper, which is fine: lukasf can reach that repo too.
    # The leading "" resets the helper list, dropping the CommandLineTools
    # osxkeychain helper: it otherwise answers first with a cached workmac
    # login (host-wide, so it 403s on every repo but second-brain).
    programs.git.settings."credential \"https://git.h4xx.io\"".helper = [
      ""
      "${config.users.users.lukasfriedhoff.home}/.config/git/forgejo-lukasf-credential-helper.sh"
    ];
    home.file.".config/git/forgejo-lukasf-credential-helper.sh" = {
      executable = true;
      text = ''
        #!/bin/sh
        [ "$1" = "get" ] || exit 0
        export SOPS_AGE_KEY_FILE="''${SOPS_AGE_KEY_FILE:-$HOME/.config/sops/age/keys.txt}"
        # Pinned input first; the local checkout covers a token committed
        # but not yet pinned (pushing it is what this helper is for).
        for f in "${secrets.primary}/git.h4xx.io.token.txt" \
          "$HOME/git/lukasfriedhoff/nix-secrets/secrets/profiles/work/desktops/work-mbp-01/git.h4xx.io.token.txt"; do
          [ -r "$f" ] || continue
          t=$(${lib.getExe pkgs.sops} -d --input-type binary --output-type binary "$f" 2>/dev/null | tr -d '\n')
          [ -n "$t" ] && break
        done
        # Stay silent on failure: an empty credential is cached as a failed attempt.
        case "$t" in *:?*) ;; *) exit 0 ;; esac
        printf 'username=%s\npassword=%s\n' "''${t%%:*}" "''${t#*:}"
      '';
    };

    # Local llama.cpp server, started on demand (llama-start, see
    # docs/services/local-llm.md).
    lukasf.llamaCppServer = {
      enable = true;
      autoStart = false;
      defaultModel = llamaModel;
      hfTokenFile = config.sops.secrets.hf-token.path;
      # Stable nixpkgs' llama.cpp (May 2026) predates Metal 4 tensor-API
      # support and leaves the M5 Neural Accelerators idle; the build from
      # the pinned nixpkgs-unstable enables them (prefill 2.3x on this Mac).
      package = inputs.nixpkgs-unstable.legacyPackages.${pkgs.stdenv.hostPlatform.system}.llama-cpp;
    };

    # Local ComfyUI for AI video generation, also on demand (video-start;
    # llama-stop first, see docs/services/video-gen.md). RunAtLoad stays
    # off: one AI runtime at a time, llama-server owns the session.
    lukasf.videoGen = {
      enable = true;
      # ComfyUI is only packaged for aarch64-darwin in newer nixpkgs; pin
      # the same input as the llama.cpp override (both need fresh PyTorch
      # Metal for the M5).
      package = inputs.nixpkgs-unstable.legacyPackages.${pkgs.stdenv.hostPlatform.system}.comfyui;
      hfTokenFile = config.sops.secrets.hf-token.path;
    };

    # Expose the local AI servers on tux via reverse tunnels (mac
    # initiates; tux then reaches llama-server as localhost:11434 and
    # ComfyUI as localhost:8188). Requires llama-start / video-start.
    # For llama-server tux can also open the tunnel itself (llama-mac-up
    # there), which is the way that works when tux is away on the VPN.
    # tux has no stable address, so the target is an argument (default: mDNS);
    # -o Hostname overrides only the address while the ssh aliases keep
    # supplying user and tunnel key.
    # tux sits on WiFi and drops off the LAN for seconds at a time (dhcpcd
    # rebinds, ARP timeouts surface as "No route to host"), so the functions
    # retry until ctrl+c and reconnect when an established tunnel dies.
    # Keepalives make a dead link visible within a minute; tux's sshd reaps
    # the stale session just as fast so the remote port is free again.
    # ssh -4 on purpose: the .local name also resolves to IPv6 link-local
    # addresses, and a stale one makes ssh fail with "No route to host" even
    # though the host is up and pingable over IPv4.
    programs.bash.initExtra = ''
      llama-share-tux() {
        local host="''${1:-tux-h4xx-01.local}"
        echo "reverse tunnel: ''${host} -> localhost:11434 (retries until ctrl+c)" >&2
        while true; do
          ssh -4 -N -o ExitOnForwardFailure=yes -o ConnectTimeout=10 \
            -o ServerAliveInterval=15 -o ServerAliveCountMax=3 \
            -o "Hostname=''${host}" -R 127.0.0.1:11434:127.0.0.1:11434 tux
          echo "tunnel down (ssh exit $?), retrying in 5s..." >&2
          sleep 5
        done
      }
      video-share-tux() {
        local host="''${1:-tux-h4xx-01.local}"
        echo "reverse tunnel: ''${host} -> localhost:8188 (retries until ctrl+c)" >&2
        while true; do
          ssh -4 -N -o ExitOnForwardFailure=yes -o ConnectTimeout=10 \
            -o ServerAliveInterval=15 -o ServerAliveCountMax=3 \
            -o "Hostname=''${host}" -R 127.0.0.1:8188:127.0.0.1:8188 tux
          echo "tunnel down (ssh exit $?), retrying in 5s..." >&2
          sleep 5
        done
      }
    '';

    home.sessionVariables = {
      OLLAMA_HOST = llamaBaseUrl;
      NVIM_OLLAMA_URL = llamaBaseUrl;
      NVIM_OLLAMA_MODEL = llamaModel;
      NVIM_LLM_BASE_URL = "${llamaBaseUrl}/v1";
      NVIM_LLM_MODEL = llamaModel;
      OPENCODE_MODEL = defaultOpencodeModel;
    };

    # OpenCode 2 + plugin set. Forgejo MCP reuses the host-scoped git token
    # the credential helper above decrypts; GitLab reads GITLAB_TOKEN.
    lukasf.opencode = {
      enable = true;
      # DeepSeek on the DGX Spark (slopp.ipv64.de), key from nix-secrets.
      dgxSpark.enable = true;
      plugins.gitlab = {
        enable = true;
        instanceUrl = "https://gitlab.apps.new-academy.group24.de";
      };
      forgejoMcp = {
        enable = true;
        url = "https://git.h4xx.io";
        tokenFiles = [
          "${secrets.primary}/git.h4xx.io.token.txt"
          "${config.users.users.lukasfriedhoff.home}/git/lukasfriedhoff/nix-secrets/secrets/profiles/work/desktops/work-mbp-01/git.h4xx.io.token.txt"
        ];
      };
    };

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
        provider.llama-cpp = {
          npm = "@ai-sdk/openai-compatible";
          name = "llama.cpp (local)";
          options.baseURL = "${llamaBaseUrl}/v1";
          # limit.context must match the llama-server preset window (c in
          # modules/features/llama-cpp-server/home.nix): without it opencode
          # assumes a huge default, never compacts proactively, and requests
          # grow until the server rejects them - the compaction loop.
          # limit.output caps max_tokens; thinking presets need room for the
          # reasoning trace (an 8k cap truncated Qwen3.6 mid-thought).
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
              "qwen3.6:35b" = mkModel "qwen3.6:35b (fast, no thinking)" 65536 8192;
              "qwen3.6:35b-think" = mkModel "qwen3.6:35b (thinking)" 65536 32768;
              "qwen3.8:27b" = mkModel "qwen3.8:27b (thinking medium, vision, 128k)" 131072 32768;
              "qwen4:35b" = mkModel "qwen4:35b (thinking)" 65536 32768;
              "qwen4:35b-vision" = mkModel "qwen4:35b (thinking, vision, experimental)" 65536 32768;
              "gpt-oss:20b" = mkModel "gpt-oss:20b (reasoning medium)" 65536 16384;
              "gemma4:26b" = mkModel "gemma4:26b" 65536 16384;
            };
        };
      };
    };

    programs.dockerHeadless.enable = true;
    # Start the Docker VM on demand (docker-start), not at login; see
    # docs/services/docker-colima.md.
    programs.dockerHeadless.startAtLogin = false;

    # GPU/SoC monitoring (local macmon package; nixpkgs' 0.6.1 panics on M5 Max)
    programs.macmon.enable = true;

    # Keep-awake menu bar app
    programs.caffeine.enable = true;
  };
}
