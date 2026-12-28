# Home Manager side of the Sway session. Renders the shared tiling
# definition (modules/features/desktop/tiling/def.nix) into Sway config,
# mirroring the AeroSpace bindings on macOS with Super instead of alt.
# Stylix themes sway, waybar, swaylock, wofi and foot on its own.
{
  lib,
  pkgs,
  options,
  osConfig ? { },
  ...
}:
let
  enabled = (osConfig.desktop.sway.enable or false) && !pkgs.stdenv.hostPlatform.isDarwin;
  noctalia = (osConfig.desktop.sway.shell or "waybar") == "noctalia";
  noctaliaMsg = cmd: "exec ${lib.getExe pkgs.noctalia} msg ${cmd}";
  tiling = import ../tiling/def.nix { inherit lib; };
  mod = if (osConfig.desktop.sway.modifier or "super") == "alt" then "Mod1" else "Mod4";
  renderKey = tiling.renderKey {
    prefix = mod;
    sep = "+";
    shift = "Shift";
    keyNames = {
      "esc" = "Escape";
      "tab" = "Tab";
      "return" = "Return";
    };
  };
  # Guarded entry into the remote-desktop passthrough mode (see `modes`
  # below): only hands the keyboard over while a Selkies window is focused,
  # because entering passthrough anywhere else leaves every local binding
  # dead until the exit chord. swaymsg comes from the session PATH on
  # purpose; listing sway here would pull a second copy into the closure.
  passthroughEnter = pkgs.writeShellApplication {
    name = "sway-passthrough-enter";
    runtimeInputs = [ pkgs.jq ] ++ lib.optional noctalia pkgs.noctalia;
    text = ''
      focused=$(swaymsg -t get_tree \
        | jq -r '.. | objects | select(.focused? == true) | "\(.app_id // "")|\(.name // "")"' \
        | head -n1)
      case "$focused" in
        *Selkies*)
          swaymsg mode passthrough
          ${lib.optionalString noctalia ''
            # Noctalia has no Sway mode indicator, so name the exit chord.
            noctalia msg osd-show keyboard "Passthrough on, Super+Shift+Esc exits" || true
          ''}
          ;;
        *) exit 0 ;;
      esac
    '';
  };
  # def key -> sway command, dropping entries without a Sway equivalent
  screenshotDir = "$HOME/Nextcloud/Media/Screenshots";
  screenshotFull = pkgs.writeShellScript "screenshot-full" ''
    set -eu
    mkdir -p "${screenshotDir}"
    f="${screenshotDir}/$(date +%Y%m%d-%H%M%S).png"
    ${lib.getExe pkgs.grim} "$f"
    ${pkgs.wl-clipboard}/bin/wl-copy < "$f"
  '';
  screenshotRegion = pkgs.writeShellScript "screenshot-region" ''
    set -eu
    mkdir -p "${screenshotDir}"
    f="${screenshotDir}/$(date +%Y%m%d-%H%M%S).png"
    geom="$(${lib.getExe pkgs.slurp})" || exit 0
    ${lib.getExe pkgs.grim} -g "$geom" "$f"
    ${pkgs.wl-clipboard}/bin/wl-copy < "$f"
  '';
  # Region capture that opens in swappy for annotation (arrows, crop, text);
  # swappy's own copy/save buttons take over from there.
  screenshotAnnotate = pkgs.writeShellScript "screenshot-annotate" ''
    set -eu
    mkdir -p "${screenshotDir}"
    f="${screenshotDir}/$(date +%Y%m%d-%H%M%S).png"
    geom="$(${lib.getExe pkgs.slurp})" || exit 0
    ${lib.getExe pkgs.grim} -g "$geom" "$f"
    exec ${lib.getExe pkgs.swappy} -f "$f"
  '';
  # Quake-style dropdown: first press launches, later presses toggle the
  # scratchpad copy. The matching window rule floats/centers it.
  dropdownToggle = pkgs.writeShellScript "dropdown-terminal" ''
    if ! ${pkgs.sway}/bin/swaymsg '[app_id="dropdown-terminal"] scratchpad show'; then
      ${lib.getExe pkgs.alacritty} --class dropdown-terminal &
    fi
  '';
  clipboardPick = pkgs.writeShellScript "clipboard-pick" ''
    set -eu
    sel="$(${lib.getExe pkgs.cliphist} list | ${lib.getExe pkgs.wofi} --dmenu --prompt clipboard)" || exit 0
    printf '%s' "$sel" | ${lib.getExe pkgs.cliphist} decode | ${pkgs.wl-clipboard}/bin/wl-copy
  '';
  # Jump or move to any workspace: pick an existing one or type a number or
  # name. Numbers go through "workspace number", so they match the
  # autonamed "N: app" workspaces instead of creating a second "N".
  workspacePrompt = pkgs.writeShellApplication {
    name = "sway-workspace-prompt";
    runtimeInputs = [
      pkgs.jq
      pkgs.wofi
    ];
    text = ''
      case "''${1:-go}" in
        go) cmd="workspace"; prompt="go to workspace" ;;
        move) cmd="move container to workspace"; prompt="move to workspace" ;;
        *) exit 2 ;;
      esac
      sel=$(swaymsg -t get_workspaces | jq -r '.[].name' \
        | wofi --dmenu --prompt "$prompt") || exit 0
      sel=''${sel//[\"\\]/}
      [ -n "$sel" ] || exit 0
      if [[ "$sel" =~ ^([0-9]+)(:.*)?$ ]]; then
        swaymsg "$cmd number ''${BASH_REMATCH[1]}"
      else
        swaymsg "$cmd \"$sel\""
      fi
    '';
  };
  # Super+Ctrl+1..0 reaches workspaces 11-20; Shift moves the window there.
  highWorkspaceBindings = lib.listToAttrs (
    lib.concatMap (
      n:
      let
        key = toString (lib.mod n 10);
        ws = toString (n + 10);
      in
      [
        (lib.nameValuePair "--to-code ${mod}+Ctrl+${key}" "workspace number ${ws}")
        (lib.nameValuePair "--to-code ${mod}+Ctrl+Shift+${key}" "move container to workspace number ${ws}")
      ]
    ) (lib.range 1 10)
  );
  # Renames workspaces to "N: app app" so the waybar workspace list shows
  # what runs where; number-based switching keeps working because the
  # bindings use "workspace number N". Text labels instead of glyph icons
  # to match the bar's plain-text style (and no icon-font dependency).
  autonamePython = pkgs.python3.withPackages (ps: [ ps.i3ipc ]);
  autonameScript = pkgs.writeText "workspace-autoname.py" ''
    import i3ipc

    LABELS = {
        "alacritty": "term",
        "dropdown-terminal": "term",
        "foot": "term",
        "firefox": "web",
        "chromium-browser": "web",
        "code": "code",
        "code-url-handler": "code",
        "org.gnome.nautilus": "files",
        "thunderbird": "mail",
        "signal": "chat",
        "org.telegram.desktop": "chat",
        "discord": "chat",
        "spotify": "music",
        "mpv": "video",
        "steam": "game",
        "virt-manager": "vm",
    }


    def label(win):
        app = (win.app_id or win.window_class or "").lower()
        if not app:
            return None
        return LABELS.get(app, app.split(".")[-1][:10])


    def refresh(conn, _event=None):
        for ws in conn.get_tree().workspaces():
            if ws.num < 0:  # scratchpad
                continue
            seen = []
            for win in ws.leaves():
                tag = label(win)
                if tag and tag not in seen:
                    seen.append(tag)
            new = "%d: %s" % (ws.num, " ".join(seen)) if seen else "%d" % ws.num
            if ws.name != new:
                conn.command(
                    'rename workspace "%s" to "%s"'
                    % (ws.name.replace('"', ""), new.replace('"', ""))
                )


    conn = i3ipc.Connection()
    for ev in ("window::new", "window::close", "window::move"):
        conn.on(ev, refresh)
    refresh(conn)
    conn.main()
  '';
  # Bind helpers to the sway session so none of this leaks into a parallel
  # GNOME login (kanshi would fight mutter's display config, gammastep
  # would double GNOME's night light).
  swaySessionService = description: execStart: {
    Unit = {
      Description = description;
      PartOf = [ "sway-session.target" ];
      After = [ "sway-session.target" ];
    };
    Service = {
      ExecStart = execStart;
      Restart = "on-failure";
    };
    Install.WantedBy = [ "sway-session.target" ];
  };
  # Exit 0 when running on AC (any mains adapter online), else 1. Idle
  # timeout commands call this so a single swayidle config behaves
  # differently on AC vs battery, re-checked at each timeout's fire time
  # (so unplugging mid-idle takes effect immediately).
  onAC = pkgs.writeShellScript "on-ac" ''
    # Use the `read` builtin, not `cat`: swayidle runs timeout commands with
    # a minimal PATH where coreutils is absent, so `cat` fails, the check
    # falls through to "battery", and the 5min battery-lock fires on AC.
    for f in /sys/class/power_supply/*/online; do
      [ -r "$f" ] || continue
      read -r online < "$f" || continue
      [ "$online" = 1 ] && exit 0
    done
    exit 1
  '';
  lock = "${lib.getExe pkgs.swaylock} -f";
  suspend = "${pkgs.systemd}/bin/systemctl suspend";
  # --to-code binds by physical keycode, so shifted symbol keys work:
  # with plain keysym matching, Shift+semicolon arrives as "colon" and a
  # Mod4+Shift+semicolon binding never fires (same for minus/equal).
  renderBindings =
    defs:
    lib.filterAttrs (_: cmd: cmd != null) (
      lib.mapAttrs' (key: cmds: lib.nameValuePair "--to-code ${renderKey key}" cmds.sway) defs
    );
in
{
  config = lib.mkIf enabled (
    lib.mkMerge [
      {
        wayland.windowManager.sway = {
          enable = true;
          config = {
            modifier = mod;
            terminal = "${lib.getExe pkgs.alacritty}";
            menu = "wofi --show drun";
            # Merged over Sway's stock bindings (mkOptionDefault), so anything
            # the shared definition does not cover keeps its upstream default.
            keybindings = lib.mkOptionDefault (
              renderBindings tiling.mainBindings
              // highWorkspaceBindings
              // {
                "${mod}+g" = "exec ${lib.getExe workspacePrompt} go";
                "${mod}+Ctrl+g" = "exec ${lib.getExe workspacePrompt} move";
                # Screenshots (Linux-only; macOS ships its own): capture once,
                # then copy the written file — never prompt or grab twice.
                # MOD+Print additionally opens the capture in swappy to annotate.
                "Print" = "exec ${screenshotFull}";
                "Shift+Print" = "exec ${screenshotRegion}";
                "${mod}+Print" = "exec ${screenshotAnnotate}";
                # Quake-style dropdown terminal and clipboard history picker.
                "${mod}+grave" = "exec ${dropdownToggle}";
                "${mod}+p" = "exec ${clipboardPick}";
                # Cycle keyboard layouts (us -> de -> us); waybar shows the
                # active one.
                "${mod}+i" = "input type:keyboard xkb_switch_layout next";
                # Lock the screen on demand. Super+L is "focus right" in the shared
                # tiling bindings, so the lock lives on Super+Escape instead.
                "${mod}+Escape" = "exec ${lock}";
                # Escape hatch from keyboard-shortcuts-inhibit. A client that
                # inhibits shortcuts (a remote desktop taking the keyboard, e.g.
                # Selkies' gaming mode in Chromium) takes EVERY binding below
                # with it — including any way back. --inhibited bindings are the
                # documented exception that still fires, so this one always
                # returns the keyboard.
                "--inhibited --to-code ${mod}+Shift+Escape" = "seat - shortcuts_inhibitor deactivate";
                # Remote-desktop passthrough. Local Sway matches its own bindings
                # before any client sees the key, so Super+<n> never reaches the
                # streamed session (the Selkies cloud desktop in a browser).
                # The passthrough mode owns nothing but its exit; waybar's
                # sway/mode module shows it while active. Tested 2026-11-15:
                # Selkies' own gaming mode did not keep Super away from Sway.
                "--to-code ${mod}+Shift+p" = "exec ${lib.getExe passthroughEnter}";
                # Media and brightness keys (no modifier, work when locked too
                # via the locked variants sway provides by default for XF86).
                # swayosd-client changes the value AND draws the on-screen bar;
                # --max-volume 140 matches the old wpctl -l 1.4 headroom.
                "XF86AudioRaiseVolume" =
                  "exec ${pkgs.swayosd}/bin/swayosd-client --max-volume 140 --output-volume raise";
                "XF86AudioLowerVolume" = "exec ${pkgs.swayosd}/bin/swayosd-client --output-volume lower";
                "XF86AudioMute" = "exec ${pkgs.swayosd}/bin/swayosd-client --output-volume mute-toggle";
                "XF86AudioMicMute" = "exec ${pkgs.swayosd}/bin/swayosd-client --input-volume mute-toggle";
                "XF86MonBrightnessUp" = "exec ${pkgs.swayosd}/bin/swayosd-client --brightness raise";
                "XF86MonBrightnessDown" = "exec ${pkgs.swayosd}/bin/swayosd-client --brightness lower";
                "XF86AudioPlay" = "exec ${lib.getExe pkgs.playerctl} play-pause";
                "XF86AudioNext" = "exec ${lib.getExe pkgs.playerctl} next";
                "XF86AudioPrev" = "exec ${lib.getExe pkgs.playerctl} previous";
              }
              // lib.optionalAttrs noctalia {
                "${mod}+d" = noctaliaMsg "panel-toggle launcher";
                "${mod}+p" = noctaliaMsg "panel-toggle clipboard";
                "${mod}+n" = noctaliaMsg "panel-toggle control-center";
                "XF86AudioRaiseVolume" = noctaliaMsg "volume-up";
                "XF86AudioLowerVolume" = noctaliaMsg "volume-down";
                "XF86AudioMute" = noctaliaMsg "volume-mute";
                "XF86AudioMicMute" = noctaliaMsg "mic-mute";
                "XF86MonBrightnessUp" = noctaliaMsg "brightness-up";
                "XF86MonBrightnessDown" = noctaliaMsg "brightness-down";
              }
            );
            input = {
              "type:touchpad" = {
                tap = "enabled";
              };
              # Same layouts as the GNOME/Plasma modules; sway does not read
              # services.xserver.xkb, so they must be repeated here. MOD+i
              # cycles (MOD+space is taken by sway's stock focus mode_toggle).
              "type:keyboard" = {
                xkb_layout = "us,de";
              };
            };
            window = {
              titlebar = false;
              border = 2;
              commands = [
                {
                  criteria.app_id = "dropdown-terminal";
                  command = "floating enable, resize set 60 ppt 60 ppt, move position center, move to scratchpad, scratchpad show";
                }
              ];
            };
            floating.titlebar = false;
            modes = {
              service = lib.filterAttrs (_: cmd: cmd != null) (
                lib.mapAttrs' (
                  key: cmds:
                  lib.nameValuePair (if key == "esc" then "Escape" else "--to-code ${renderKey key}") cmds.sway
                ) tiling.serviceBindings
              );
              # Everything but this exit reaches the focused window; entered via
              # the guarded ${mod}+Shift+p binding above.
              passthrough = {
                "--to-code ${mod}+Shift+Escape" = "mode default";
              };
            };
            gaps = {
              inner = 10;
              smartGaps = true;
            };
            bars = [ ]; # waybar runs as a user service bound to sway-session.target
            # Workspace->output pinning intentionally omitted: output names are
            # per-host; add workspaceOutputAssign in the host config once the
            # monitor names are known (swaymsg -t get_outputs).
          };
        };

        # GNOME starts a keyring for its session; Sway must bring its own or
        # apps like VS Code find no org.freedesktop.secrets provider.
        services.gnome-keyring.enable = true;

        # Desktop notifications (GNOME ships its own daemon; Sway needs one).
        services.mako = {
          enable = !noctalia;
          settings.default-timeout = 8000;
        };

        # Systemd-managed so it survives config reloads and comes back
        # restarted (not orphaned) after every Home Manager activation.
        programs.waybar = {
          enable = !noctalia;
          systemd.enable = true;
          # graphical-session.target is also reached by a GNOME login; bind to
          # the sway target so GNOME sessions stay waybar-free.
          systemd.targets = [ "sway-session.target" ];
          settings.mainBar = {
            layer = "top";
            position = "top";
            height = 26;
            modules-left = [
              "sway/workspaces"
              "sway/mode"
            ];
            modules-center = [ "sway/window" ];
            modules-right = [
              "sway/language"
              "wireplumber"
              "network"
              "battery"
              "clock"
              "tray"
            ];
            "sway/language".format = "{short}";
            wireplumber = {
              format = "vol {volume}%";
              format-muted = "muted";
            };
            network = {
              format-wifi = "{essid} {signalStrength}%";
              format-ethernet = "eth {ifname}";
              format-disconnected = "offline";
            };
            battery = {
              format = "bat {capacity}%";
              states.warning = 25;
              states.critical = 10;
            };
            clock.format = "{:%a %d.%m %H:%M}";
            tray.spacing = 8;
          };
        };
        programs.swaylock.enable = true;
        # Power-aware idle: each command gates on ${onAC}, so the battery-side
        # timeouts (|| = only when NOT on AC) and AC-side timeouts (&& = only
        # when on AC) coexist in one config. before-sleep locks on any suspend.
        #   battery: lock 5min,  suspend 10min
        #   AC:      lock 30min, suspend 3h
        services.swayidle = {
          enable = true;
          events.before-sleep = lock;
          timeouts = [
            {
              timeout = 300; # battery: lock after 5min
              command = "${onAC} || ${lock}";
            }
            {
              timeout = 600; # battery: suspend after 10min
              command = "${onAC} || ${suspend}";
            }
            {
              timeout = 1800; # AC: lock after 30min
              command = "${onAC} && ${lock}";
            }
            {
              timeout = 10800; # AC: suspend after 3h
              command = "${onAC} && ${suspend}";
            }
          ];
        };

        # Output profiles switch on hotplug (dock/undock); hosts define the
        # actual profiles via services.kanshi.settings next to their hardware.
        services.kanshi = {
          enable = true;
          systemdTarget = "sway-session.target";
        };

        # Clipboard history (text and images); MOD+p opens the wofi picker.
        services.cliphist = {
          enable = !noctalia;
          systemdTargets = [ "sway-session.target" ];
        };

        # OSD daemon behind the volume/brightness keybindings. Idle outside
        # Sway: under GNOME nothing calls swayosd-client, so no target gating
        # is needed (the HM module offers none).
        services.swayosd.enable = !noctalia;

        # AeroSpace tiles automatically; autotiling brings Sway closest to that
        # by alternating split direction to follow the focused window's shape.
        systemd.user.services.autotiling = swaySessionService "autotiling" "${lib.getExe pkgs.autotiling}";

        # Night light for the Sway session (GNOME keeps its own). Central
        # European coordinates; precision is irrelevant for color temperature.
        # A plain unit, not services.gammastep: hosts switch it off through
        # desktop.sway.nightLight (a headless output has no gamma control).
        systemd.user.services.gammastep = lib.mkIf (osConfig.desktop.sway.nightLight.enable or true) (
          swaySessionService "gammastep" "${lib.getExe pkgs.gammastep} -l 50.1:8.7 -t 6500:4200"
        );

        systemd.user.services.workspace-autoname = swaySessionService "workspace autoname" "${autonamePython}/bin/python ${autonameScript}";

        # Swappy's Save button writes to its own save_dir (default ~/Desktop);
        # point it at the same synced folder as the raw captures.
        xdg.configFile."swappy/config".text = ''
          [Default]
          save_dir=${screenshotDir}
          save_filename_format=swappy-%Y%m%d-%H%M%S.png
        '';

        home.packages = [
          pkgs.playerctl
          pkgs.wofi
          pkgs.wl-clipboard
          pkgs.grim
          pkgs.slurp
          pkgs.swappy
          pkgs.brightnessctl
        ];
      }
      # Stable Home Manager has no programs.noctalia, so only define it where the
      # option exists; the assertion explains a mismatch.
      (lib.optionalAttrs (options.programs ? noctalia) (
        lib.mkIf noctalia {
          programs.noctalia = {
            enable = true;
            systemd.enable = true;
            settings = {
              audio.enable_overdrive = true; # up to 150%
              bar.main = {
                margin_ends = 10;
                margin_edge = 6;
                thickness = 36;
                background_opacity = 0.85;
                capsule = true;
                start = [
                  "launcher"
                  "workspaces"
                  "active_window"
                ];
                center = [ "clock" ];
                end = [
                  "media"
                  "tray"
                  "sysmon"
                  "network"
                  "bluetooth"
                  "volume"
                  "keyboard_layout"
                  "battery"
                  "clipboard"
                  "notifications"
                  "control-center"
                  "session"
                ];
              };
              widget = {
                network = {
                  vpn_status = "both";
                  show_label = true;
                };
                # Names come from workspace-autoname ("3: web term").
                workspaces = {
                  label_source = "name";
                  max_label_chars = 20;
                };
              };
            };
          };
          # The module binds to graphical-session.target, which a GNOME login
          # reaches too.
          systemd.user.services.noctalia = {
            Unit.PartOf = lib.mkForce [ "sway-session.target" ];
            Unit.After = lib.mkForce [ "sway-session.target" ];
            Install.WantedBy = lib.mkForce [ "sway-session.target" ];
          };
        }
      ))
      {
        assertions = [
          {
            assertion = !noctalia || options.programs ? noctalia;
            message = "desktop.sway.shell = \"noctalia\" needs a Home Manager release with programs.noctalia.";
          }
        ];
      }
    ]
  );
}
