{
  pkgs,
  lib,
  macUser,
  linuxUser,
  ...
}:
let
  fallbackUser = if pkgs.stdenv.hostPlatform.isDarwin then macUser else linuxUser;
  fallbackHome =
    if pkgs.stdenv.hostPlatform.isDarwin then "/Users/${macUser}" else "/home/${linuxUser}";
in
{
  home = {
    username = lib.mkDefault fallbackUser;
    # User-local scripts and tools (pipx, cargo install --root, ad-hoc bins).
    sessionPath = [ "$HOME/.local/bin" ];
    homeDirectory = lib.mkDefault fallbackHome;
    stateVersion = "25.05";
    file."hushlogin".text = "";
  };

  home.packages =
    let
      basePackages = with pkgs; [
        zip
        xz
        unzip
        p7zip
        jq
        yq
        fzf
        tmux
        ripgrep
        dnsutils
        # Plain-text HTTP requests with assertions, kept in git next to the
        # manifests they exercise - also runnable unchanged in CI.
        hurl
        file
        which
        tree
        gnupg
        gnused
        gnutar
        nixfmt
        nixfmt-tree
        btop
        lsof
      ];

      linuxPackages = with pkgs; [
        iftop
        pciutils
        usbutils
        wl-clipboard
        intel-gpu-tools
        iotop
        (linuxPackages_latest.turbostat or linuxPackages.turbostat)
      ];
      # Linux-only desktop extras. python3 stays off the macOS path: the Mac
      # gets a single python env from platform/macos/home.nix, because a bare
      # python3 plus a withPackages env both provide bin/pydoc3.13 and
      # buildEnv refuses to merge two such store paths.
      desktopPackages = with pkgs; [
        python3
      ];
    in
    basePackages
    ++ lib.optionals (!pkgs.stdenv.hostPlatform.isDarwin) (linuxPackages ++ desktopPackages);

  home.sessionVariables = {
    LANG = "en_US.UTF-8";
    LC_ALL = "en_US.UTF-8";
    EDITOR = "vi";
    VISUAL = "vi";
  };

}
