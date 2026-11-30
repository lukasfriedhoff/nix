{
  config,
  lib,
  pkgs,
  ...
}:

# Declarative oh-my-opencode setup (5.x, OpenCode 2 plugin API). The upstream `bunx oh-my-opencode
# install` wizard only adds the plugin to opencode.json and writes an
# oh-my-opencode.json with agent/category model routing - but it cannot edit
# the Home Manager-managed opencode.json (read-only store symlink), so both
# files are generated here instead. OpenCode installs plugins listed in its
# config by itself on startup.
let
  cfg = config.programs.oh-my-opencode;

  agentNames = [
    "sisyphus"
    "sisyphus-junior"
    "hephaestus"
    "oracle"
    "librarian"
    "explore"
    "multimodal-looker"
    "prometheus"
    "metis"
    "momus"
    "atlas"
  ];

  categoryNames = [
    "visual-engineering"
    "ultrabrain"
    "deep"
    "artistry"
    "quick"
    "unspecified-low"
    "unspecified-high"
    "writing"
  ];

  modelRouting = lib.optionalAttrs (cfg.agentModel != null) {
    agents = lib.genAttrs agentNames (_: {
      model = cfg.agentModel;
    });
    categories = lib.genAttrs categoryNames (_: {
      model = cfg.agentModel;
    });
  };

  settings = lib.recursiveUpdate (
    {
      "$schema" =
        "https://raw.githubusercontent.com/code-yeongyu/oh-my-openagent/dev/assets/oh-my-opencode.schema.json";
      # On by default upstream (PostHog). Nix pins the version, so the
      # plugin must not update itself either.
      telemetry = false;
      auto_update = false;
    }
    // modelRouting
  ) cfg.extraSettings;
in
{
  options.programs.oh-my-opencode = {
    enable = lib.mkEnableOption "oh-my-opencode opencode plugin (declarative)";

    version = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = "5.1.88";
      description = "oh-my-opencode npm version pinned in the plugin entry (null follows latest).";
      example = "5.1.88";
    };

    agentModel = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
      description = ''
        opencode model (provider/model) all oh-my-opencode agents and
        categories route to. null leaves the plugin's own defaults, which
        assume hosted providers.
      '';
      example = "llama-cpp/qwen3-coder:30b";
    };

    extraSettings = lib.mkOption {
      type = lib.types.attrs;
      default = { };
      description = "Extra oh-my-opencode.json settings merged over the generated routing.";
    };
  };

  config = lib.mkIf cfg.enable {
    home.packages = [ pkgs.bun ];

    # OpenCode 2 key; 1.x read `plugin` (singular).
    programs.opencode.settings.plugins = [
      ("oh-my-opencode" + lib.optionalString (cfg.version != null) "@${cfg.version}")
    ];

    xdg.configFile."opencode/oh-my-opencode.json".text = builtins.toJSON settings;
  };
}
