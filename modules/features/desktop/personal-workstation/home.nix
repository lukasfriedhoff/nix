# Home Manager side of desktop.personalWorkstation.session: what tux and
# lenovo run next to Sway, and the streamed cloud-desktop with them.
{
  lib,
  options,
  osConfig ? { },
  ...
}:
let
  enabled = osConfig.desktop.personalWorkstation.session.enable or false;
in
{
  config = lib.mkIf enabled (
    lib.mkMerge [
      {
        # A user unit rather than ~/.config/autostart, so it starts in Sway
        # and GNOME alike and comes back after a crash.
        services.nextcloud-client = {
          enable = true;
          startInBackground = true;
        };

        assertions = [
          {
            assertion = options.programs ? herdr;
            message = "desktop.personalWorkstation.session needs a Home Manager release with programs.herdr.";
          }
        ];
      }
      # Stable Home Manager has no programs.herdr, so only define it where
      # the option exists; the assertion explains a mismatch.
      (lib.optionalAttrs (options.programs ? herdr) {
        # Terminal multiplexer that restores workspaces, tabs and panes after
        # a reboot and resumes agent chats. pane_history stays off: it would
        # write terminal output, secrets included, to disk.
        programs.herdr = {
          enable = true;
          mutableSettings = true;
          settings = {
            session.resume_agents_on_restore = true;
            theme.name = "catppuccin";
          };
        };
      })
    ]
  );
}
