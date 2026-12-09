{
  config,
  lib,
  options,
  pkgs,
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
