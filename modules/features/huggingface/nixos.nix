{
  config,
  lib,
  secrets,
  ...
}:
let
  cfg = config.lukasf.huggingface;
in
{
  options.lukasf.huggingface = {
    enable = lib.mkEnableOption "the read-only Hugging Face token for model downloads";
    user = lib.mkOption {
      type = lib.types.str;
      default = "lukasf";
      description = "User who may read the token.";
    };
  };

  config = lib.mkIf cfg.enable {
    sops.secrets.hf-token = {
      sopsFile = "${secrets.profileShared}/hf-token.txt";
      format = "binary";
      owner = cfg.user;
      mode = "0400";
    };

    # huggingface_hub (and everything on top of it: hf, transformers, open_clip)
    # reads the token from this file itself, so it stays out of the environment.
    environment.sessionVariables.HF_TOKEN_PATH = config.sops.secrets.hf-token.path;
  };
}
