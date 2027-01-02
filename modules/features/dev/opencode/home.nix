{
  config,
  lib,
  options,
  pkgs,
  secrets ? { },
  ...
}:

# OpenCode 2 and its plugin set, on top of Home Manager's programs.opencode.
# OpenCode installs every npm entry in `plugins` by itself on startup; entries
# are version-pinned so nothing moves without a commit here. V2 still reads
# the 1.x-shaped settings the hosts set (provider, agent, disabled_providers)
# and normalises them in memory, but 1.x plugins no longer load, so every
# plugin below targets the V2 plugin API.
let
  cfg = config.lukasf.opencode;
  pcfg = cfg.plugins;

  pin = name: version: "${name}@${version}";

  dgx = cfg.dgxSpark;
  # Declared well under the engine's 1,048,576-token window on purpose:
  # opencode compacts on its own relative to this size, while DCP only
  # nudges the model. With the full window declared a session grew to
  # 804k tokens (2027-01-02): 6-11 s before every answer instead of 1-2 s,
  # an 11 minute read after an engine restart, and three quarters of the
  # KV pool that the Spark's four slots share. Measured with 40,000/8,000:
  # compaction fires at roughly 60% of the declared context.
  sparkDeepSeekLimit = {
    context = 360000;
    output = 32768;
  };
  sparkPruneMax = m: lib.min dgx.pruneAbove ((m.limit.context or dgx.pruneAbove) * 3 / 4);
  # Decrypted at activation; opencode reads it via {file:} at startup, so
  # the key never enters the store or the generated opencode.json.
  dgxKeyPath = "${config.xdg.configHome}/secrets/dgx-spark-api-key";

  forgejoMcp = pkgs.writeShellScript "forgejo-mcp-sops" ''
    export SOPS_AGE_KEY_FILE="''${SOPS_AGE_KEY_FILE:-$HOME/.config/sops/age/keys.txt}"
    t=""
    for f in ${lib.escapeShellArgs cfg.forgejoMcp.tokenFiles}; do
      [ -r "$f" ] || continue
      t=$(${lib.getExe pkgs.sops} -d --input-type binary --output-type binary "$f" 2>/dev/null | tr -d '\n')
      [ -n "$t" ] && break
    done
    [ -n "$t" ] || { echo "forgejo-mcp: no readable token file" >&2; exit 1; }
    # Token files hold `user:token`; the API only wants the token.
    export FORGEJO_ACCESS_TOKEN="''${t#*:}"
    export FORGEJO_URL=${lib.escapeShellArg cfg.forgejoMcp.url}
    exec ${lib.getExe pkgs.forgejo-mcp} -d=false
  '';

  pluginEntries =
    lib.optional pcfg.snippets.enable (pin "opencode-snippets" "3.5.1")
    ++ lib.optional pcfg.caveman.enable (pin "@mumme-it/opencode-caveman" "1.0.3")
    ++ lib.optional pcfg.contextPruning.enable (pin "@tarquinen/opencode-dcp" "3.2.1")
    ++ lib.optional pcfg.sessionRecap.enable (pin "@kitlangton/opencode-session-recap" "0.1.2")
    ++ lib.optional pcfg.prTracker.enable (pin "@kitlangton/opencode-pr-tracker" "0.1.1")
    ++ lib.optional pcfg.gitlab.enable (pin "opencode-gitlab-plugin" "3.2.2")
    ++ lib.optional pcfg.otel.enable {
      package = pin "@devtheops/opencode-plugin-otel" "2.1.0";
      options = {
        enabled = true;
        inherit (pcfg.otel) endpoint protocol;
      };
    };
in
{
  options.lukasf.opencode = {
    enable = lib.mkEnableOption "OpenCode 2 with the curated plugin set";

    package = lib.mkPackageOption pkgs "opencode-v2" { };

    plugins = {
      snippets.enable = lib.mkEnableOption "#hashtag snippet expansion (opencode-snippets)" // {
        default = true;
      };
      caveman.enable = lib.mkEnableOption "terse caveman replies, toggled with /caveman" // {
        default = true;
      };
      contextPruning.enable = lib.mkEnableOption "dynamic context pruning (DCP)" // {
        default = true;
      };
      # Off: 0.1.x bundles an August opentui snapshot that clashes with
      # 2.4.3's ("OPENTUI_FORCE_UNICODE is already registered"), so both
      # kitlangton plugins fail to load. Re-enable on an upstream fix.
      sessionRecap.enable = lib.mkEnableOption "one-line session recap above the composer";
      prTracker.enable = lib.mkEnableOption "GitHub PR/CI tracker in the sidebar (needs `gh auth login`)";

      gitlab = {
        enable = lib.mkEnableOption "GitLab MR/issue/pipeline tools";
        instanceUrl = lib.mkOption {
          type = lib.types.str;
          default = "https://gitlab.com";
          description = ''
            GitLab instance the tools talk to. The token comes from
            `GITLAB_TOKEN` or the plugin's own credential store, never Nix.
          '';
        };
      };

      otel = {
        enable = lib.mkEnableOption "OpenTelemetry export of sessions, model calls and tokens";
        endpoint = lib.mkOption {
          type = lib.types.str;
          description = "OTLP collector URL (with scheme). Prompts are not exported.";
          example = "http://127.0.0.1:4317";
        };
        protocol = lib.mkOption {
          type = lib.types.enum [
            "grpc"
            "http/protobuf"
            "http/json"
          ];
          default = "grpc";
          description = "OTLP transport.";
        };
      };
    };

    servicePort = lib.mkOption {
      type = lib.types.nullOr lib.types.port;
      default = 4096;
      description = ''
        Port of the V2 background service. Its own default sits in the
        ephemeral range (49374 here), where llama.cpp's router puts model
        workers, so a loaded model can block opencode from starting.
        `null` leaves the port to opencode.
      '';
    };

    contextLimit = lib.mkOption {
      type = lib.types.int;
      default = 65536;
      description = ''
        Context window of the default model. DCP's stock thresholds assume
        100k+ windows; scale them to this so local 64k models get nudged to
        compress before the server rejects the request.
      '';
    };

    snippets = lib.mkOption {
      type = lib.types.attrsOf lib.types.lines;
      default = { };
      description = "Global snippets: `#<name>` in a prompt expands to the text.";
      example = {
        review = "Review the staged diff for bugs, then list findings by severity.";
      };
    };

    pctx = {
      enable = lib.mkEnableOption "the homelab pctx Code Mode MCP gateway";
      url = lib.mkOption {
        type = lib.types.str;
        default = "http://10.3.20.49:8080/mcp";
        description = ''
          pctx MCP endpoint (flux-apps `apps/pctx`, MetalLB VIP `pctx_vip`).
          The endpoint is unauthenticated by design upstream — it must only
          ever be reachable on the LAN or over WireGuard.
        '';
      };
    };

    dgxSpark = {
      enable = lib.mkEnableOption "the DGX Spark TensorFold server as an opencode provider";
      tunnel = {
        enable = lib.mkOption {
          type = lib.types.bool;
          default = pkgs.stdenv.hostPlatform.isLinux;
          defaultText = lib.literalExpression "pkgs.stdenv.hostPlatform.isLinux";
          description = ''
            Reach the API through an on-demand SSH forward (user socket
            dgx-spark-tunnel) instead of plain HTTP to the public port. It
            rides on the `dgx` SSH host entry, so it works wherever SSH does
            (over wg-homelab, direct, or through ionos1: see resources/ssh/hosts/shared.nix),
            and the key and prompts no longer cross the network in clear.
          '';
        };
        localPort = lib.mkOption {
          type = lib.types.port;
          default = 18888;
          description = "Loopback port on this machine that opencode connects to.";
        };
        sshHost = lib.mkOption {
          type = lib.types.str;
          default = "dgx";
          description = "SSH host alias of the Spark.";
        };
      };
      baseUrl = lib.mkOption {
        type = lib.types.str;
        default =
          if dgx.tunnel.enable then
            "http://127.0.0.1:${toString dgx.tunnel.localPort}/v1"
          else
            "http://slopp.ipv64.de:8888/v1";
        defaultText = lib.literalExpression ''
          if tunnel.enable then "http://127.0.0.1:''${toString tunnel.localPort}/v1"
          else "http://slopp.ipv64.de:8888/v1"
        '';
        description = "OpenAI-compatible endpoint of the Spark (key-gated).";
      };
      pruneAbove = lib.mkOption {
        type = lib.types.int;
        default = 200000;
        description = ''
          Prompt size in tokens above which DCP pushes the model to compress
          when a Spark model is selected (capped at 3/4 of the model's
          window); reminders start at half of it. Without this the Spark
          models inherit `contextLimit`, which is sized for the small local
          default model: on a 150k-400k token session DCP then nudges after
          nearly every step, and more than half of the model's time goes
          into `compress` calls (measured 2026-12-31: 165 of 316 steps).
          Keep it well under the 1M window: warm requests cost the same at
          any size, but a cold read runs at about 1,400 tokens/s.
        '';
      };
      apiKeyFile = lib.mkOption {
        type = lib.types.nullOr lib.types.str;
        default = if secrets ? shared then "${secrets.shared}/dgx-spark/api-key.txt" else null;
        defaultText = lib.literalExpression ''"''${secrets.shared}/dgx-spark/api-key.txt"'';
        description = ''
          sops-encrypted API key (common/shared, so personal and work desktops
          can both decrypt it). On the Spark it lives in
          ~/.local/state/dsv41-tensorfold/api-key; rotate both together.
        '';
      };
      models = lib.mkOption {
        type = lib.types.attrsOf lib.types.anything;
        default = {
          "DeepSeek-V4.1-Flash-1214" = {
            name = "DeepSeek V4.1 Flash (DGX Spark, vision)";
            limit = sparkDeepSeekLimit;
            modalities = {
              input = [
                "text"
                "image"
              ];
              output = [ "text" ];
            };
          };
          # Same engine and window, abliterated weights
          # (~/DeepSeek-V4.1-Flash-1214-abliterated/start.sh on the Spark).
          "DeepSeek-V4.1-Flash-1214-abliterated" = {
            name = "DeepSeek V4.1 Flash abliterated (DGX Spark, vision)";
            limit = sparkDeepSeekLimit;
            modalities = {
              input = [
                "text"
                "image"
              ];
              output = [ "text" ];
            };
          };
          # Staged on the Spark beside DeepSeek (~/Inkling-2-Mini/start.sh,
          # vLLM): same port and key, so this provider serves whichever model
          # is running. vLLM caps the window at 256k on the Spark.
          "Inkling-2-Mini" = {
            name = "Inkling 2 Mini (DGX Spark, 256k, vision)";
            limit = {
              context = 262144;
              output = 32768;
            };
            modalities = {
              input = [
                "text"
                "image"
              ];
              output = [ "text" ];
            };
          };
        };
        description = ''
          Models the Spark can serve (ids as /v1/models reports them). Only
          one fits in memory at a time; the others answer 404 until started.
        '';
      };
    };

    forgejoMcp = {
      enable = lib.mkEnableOption "the Forgejo MCP server (PRs, issues, repos)";
      url = lib.mkOption {
        type = lib.types.str;
        description = "Forgejo base URL.";
        example = "https://codeberg.org";
      };
      tokenFiles = lib.mkOption {
        type = lib.types.listOf lib.types.str;
        default = [ ];
        description = ''
          sops-encrypted `user:token` files, tried in order; decrypted at
          server start, never written to the store.
        '';
      };
    };
  };

  config = lib.mkIf cfg.enable (
    lib.mkMerge [
      {
        assertions = [
          {
            assertion = !cfg.forgejoMcp.enable || cfg.forgejoMcp.tokenFiles != [ ];
            message = "lukasf.opencode.forgejoMcp needs at least one token file.";
          }
          {
            assertion = !dgx.enable || dgx.apiKeyFile != null;
            message = "lukasf.opencode.dgxSpark needs apiKeyFile (no secrets.shared here).";
          }
        ];

        programs.opencode = {
          inherit (cfg) package;
          settings.plugins = pluginEntries;
        }
        # OpenCode 2 ignores tui.json, which Stylix still writes, and warns
        # about it on Home Manager releases that know `cli`. cli.json itself
        # stays unmanaged: OpenCode rewrites it when settings change, and it
        # already selects the Stylix theme.
        // lib.optionalAttrs (options.programs.opencode ? cli) {
          tui = lib.mkForce { };
        };
      }

      (lib.mkIf pcfg.contextPruning.enable {
        xdg.configFile."opencode/dcp.jsonc".text = builtins.toJSON {
          "$schema" =
            "https://raw.githubusercontent.com/Opencode-DCP/opencode-dynamic-context-pruning/master/dcp.schema.json";
          # Pinned above; a self-update would fight the Nix pin.
          autoUpdate = false;
          compress = {
            minContextLimit = cfg.contextLimit / 2;
            maxContextLimit = cfg.contextLimit * 3 / 4;
          }
          # Per-model overrides win over the global pair above.
          // lib.optionalAttrs dgx.enable {
            modelMaxLimits = lib.mapAttrs' (
              id: m: lib.nameValuePair "dgx-spark/${id}" (sparkPruneMax m)
            ) dgx.models;
            modelMinLimits = lib.mapAttrs' (
              id: m: lib.nameValuePair "dgx-spark/${id}" (sparkPruneMax m / 2)
            ) dgx.models;
          };
        };
      })

      # service.json stays user-writable (`opencode service set` edits it), so
      # merge the port in instead of linking a store file over it.
      (lib.mkIf (cfg.servicePort != null) {
        home.activation.opencodeServicePort = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
          f="${config.xdg.configHome}/opencode/service.json"
          run mkdir -p "$(dirname "$f")"
          [ -s "$f" ] || echo '{}' > "$f"
          tmp=$(mktemp)
          ${lib.getExe pkgs.jq} '.port = ${toString cfg.servicePort}' "$f" > "$tmp" && run mv "$tmp" "$f"
        '';
      })

      (lib.mkIf pcfg.prTracker.enable { home.packages = [ pkgs.gh ]; })

      (lib.mkIf pcfg.gitlab.enable {
        home.sessionVariables.GITLAB_INSTANCE_URL = pcfg.gitlab.instanceUrl;
      })

      {
        xdg.configFile = lib.mapAttrs' (
          name: text: lib.nameValuePair "opencode/snippets/${name}.md" { inherit text; }
        ) cfg.snippets;
      }

      (lib.mkIf cfg.forgejoMcp.enable {
        programs.opencode.settings.mcp.forgejo = {
          type = "local";
          command = [ "${forgejoMcp}" ];
        };
      })

      (lib.mkIf dgx.enable {
        programs.opencode.settings.provider.dgx-spark = {
          npm = "@ai-sdk/openai-compatible";
          name = "DGX Spark";
          options = {
            baseURL = dgx.baseUrl;
            apiKey = "{file:${dgxKeyPath}}";
          };
          inherit (dgx) models;
        };

        home.activation.opencodeDgxSparkKey = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
          export SOPS_AGE_KEY_FILE="''${SOPS_AGE_KEY_FILE:-${config.xdg.configHome}/sops/age/keys.txt}"
          if [ -f ${lib.escapeShellArg dgx.apiKeyFile} ]; then
            tmp=$(mktemp)
            if ${lib.getExe pkgs.sops} -d --input-type binary --output-type binary \
                ${lib.escapeShellArg dgx.apiKeyFile} > "$tmp"; then
              run ${pkgs.coreutils}/bin/install -D -m 600 "$tmp" ${lib.escapeShellArg dgxKeyPath}
            else
              echo "[HM][opencode] could not decrypt the DGX Spark API key" >&2
            fi
            rm -f "$tmp"
          fi
        '';
      })

      (lib.mkIf (dgx.enable && dgx.tunnel.enable) (
        let
          # ssh forwards here; the socket on localPort hands connections on.
          innerPort = toString (dgx.tunnel.localPort + 1);
        in
        {
          # On demand: the socket listens all the time, the first connection
          # starts the proxy, which pulls up the SSH forward. The proxy exits
          # after 15 idle minutes and the forward stops with it, so an idle
          # desktop holds no connection to the Spark.
          systemd.user.sockets.dgx-spark-tunnel = {
            Unit.Description = "DGX Spark API on 127.0.0.1:${toString dgx.tunnel.localPort}";
            Socket.ListenStream = "127.0.0.1:${toString dgx.tunnel.localPort}";
            Install.WantedBy = [ "sockets.target" ];
          };

          systemd.user.services.dgx-spark-tunnel = {
            Unit = {
              Description = "Proxy to the DGX Spark SSH forward";
              Requires = [ "dgx-spark-ssh.service" ];
              After = [ "dgx-spark-ssh.service" ];
            };
            Service.ExecStart = lib.escapeShellArgs [
              "${pkgs.systemd}/lib/systemd/systemd-socket-proxyd"
              "--exit-idle-time=15min"
              "127.0.0.1:${innerPort}"
            ];
          };

          systemd.user.services.dgx-spark-ssh = {
            Unit = {
              Description = "SSH forward to the DGX Spark API (${dgx.tunnel.sshHost})";
              StopWhenUnneeded = true;
            };
            Service = {
              # The host entry's ProxyCommand (sh, nc, and ssh again for the
              # ionos1 fallback) needs these on PATH.
              Environment = [
                "PATH=${
                  lib.makeBinPath [
                    pkgs.openssh
                    pkgs.netcat-openbsd
                    pkgs.coreutils
                    pkgs.bash
                  ]
                }"
              ];
              # Keepalives make a dead path visible within a minute. No
              # connection sharing, so the forward does not live and die
              # inside an interactive session's master.
              ExecStart = lib.escapeShellArgs [
                (lib.getExe' pkgs.openssh "ssh")
                "-N"
                "-o"
                "BatchMode=yes"
                "-o"
                "ExitOnForwardFailure=yes"
                "-o"
                "ConnectTimeout=15"
                "-o"
                "ServerAliveInterval=15"
                "-o"
                "ServerAliveCountMax=3"
                "-o"
                "ControlMaster=no"
                "-o"
                "ControlPath=none"
                "-L"
                "127.0.0.1:${innerPort}:127.0.0.1:8888"
                dgx.tunnel.sshHost
              ];
              # Hold the proxy back until the forward listens (the ProxyCommand
              # can take up to 6 s before the SSH handshake even starts).
              ExecStartPost = "${pkgs.bash}/bin/bash -c 'for i in $(seq 1 60); do (echo > /dev/tcp/127.0.0.1/${innerPort}) 2>/dev/null && exit 0; sleep 0.5; done; exit 1'";
              Restart = "on-failure";
              RestartSec = 5;
            };
          };
        }
      ))

      (lib.mkIf cfg.pctx.enable {
        # pctx is itself a Code Mode runtime (few tools, sandboxed execution
        # server-side), so opencode's own codemode wrapper stays off for it.
        programs.opencode.settings.mcp.pctx = {
          type = "remote";
          url = cfg.pctx.url;
        };
      })
    ]
  );
}
