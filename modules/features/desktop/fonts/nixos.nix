# The font set of the Sway workstation session, as system fonts.
#
# On tux and lenovo these families arrive by three routes: stylix and the
# desktop profile put theirs into the user profile (found through
# XDG_DATA_DIRS in a login session), GNOME adds the Adwaita families, and
# the X server adds the bitmap core fonts. A host without GNOME, without X
# and without a login session (the streamed cloud-desktop) gets none of
# them, and bar glyphs render as boxes. This module is the one definition
# all of them enable; fontconfig lists every package's directory itself, so
# no session environment is involved.
{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.desktop.fonts;
in
{
  options.desktop.fonts = {
    enable = lib.mkEnableOption "the workstation font set as system fonts";

    extraPackages = lib.mkOption {
      type = lib.types.listOf lib.types.package;
      default = [ ];
      description = "Further font packages for this host.";
    };
  };

  config = lib.mkIf cfg.enable {
    fonts = {
      # DejaVu, FreeFont, Gyre, Liberation, Unifont and Noto Color Emoji:
      # the families applications fall back to. Graphical hosts have this
      # on already; a host without a desktop module does not.
      enableDefaultPackages = lib.mkDefault true;
      fontconfig.enable = lib.mkDefault true;

      packages = [
        # stylix (modules/features/theming/stylix/home.nix): UI and terminal.
        pkgs.cantarell-fonts
        pkgs.fira-code
        # GNOME's interface and monospace families; GTK4/libadwaita
        # applications ask for them by name.
        pkgs.adwaita-fonts
        # Bar and prompt glyphs (Waybar, Noctalia widgets, starship, nvim).
        pkgs.font-awesome
        pkgs.nerd-fonts.symbols-only
        pkgs.noto-fonts-color-emoji
        pkgs.dejavu_fonts
        # The X core fonts ("Fixed", cursor) Xwayland clients still name.
        pkgs.font-misc-misc
        pkgs.font-cursor-misc
        pkgs.font-alias
      ]
      ++ cfg.extraPackages;
    };
  };
}
