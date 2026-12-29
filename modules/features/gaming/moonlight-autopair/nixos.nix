# Pairs this desktop's Moonlight with the owner's Sunshine hosts without the
# PIN dance: a user timer runs `moonlight pair --pin` and submits the same PIN
# to Sunshine's web API. Nothing happens while the host is unreachable, while
# Moonlight is open, or once the pairing exists.
#
# Checked against Sunshine v2026.914.233613 and moonlight-qt 6.2.0:
# - `POST /api/pin` wants the `pairing_id` that `GET /api/pin` lists; every
#   Moonlight client announces the same uniqueid, so Sunshine holds at most
#   one pending Moonlight pairing at a time.
# - Sunshine's CSRF check lets requests without Origin/Referer through, so a
#   script needs basic auth only.
# - Sunshine never deduplicates: two records with the same certificate lock
#   that client out. Records carrying this device's name are therefore
#   removed before pairing again.
# - `moonlight pair` is a QML view that waits on a dialog after success; it
#   runs on the offscreen platform and is terminated once Sunshine confirms.
{
  config,
  lib,
  pkgs,
  secrets ? { },
  profile ? null,
  linuxUser ? "lukasf",
  ...
}:

let
  cfg = config.lukasf.moonlightAutopair;

  # Profiles whose age keys are recipients of the credentials file. Work
  # hosts, the Mac and the server VMs are not; the cloud desktop and
  # virtual-05 share the "tux" profile but are Sunshine hosts themselves.
  # nuc-h4xx-04 has no tunnel key yet, so it stays off until its host config
  # enables this explicitly (and its age key can decrypt the file).
  personalDesktopProfiles = [
    "tux"
    "tab"
    "lenovo"
    "nuc"
  ];
  enabledByDefault =
    profile != null
    && lib.elem profile personalDesktopProfiles
    && (config.desktop.wireguardHomelab.enable or false)
    && !(config.lukasf.sunshine.enable or false);

  secretRoot = secrets.profileCommon or null;
  sopsFile = if secretRoot != null then "${secretRoot}/${cfg.sopsFile}" else null;
  hasSopsFile = sopsFile != null && builtins.pathExists sopsFile;
  useSops = cfg.credentialsFile == null && hasSopsFile;
  credentialsFile =
    if cfg.credentialsFile != null then
      toString cfg.credentialsFile
    else if hasSopsFile then
      config.sops.secrets."sunshine-web-credentials".path
    else
      null;
  active = cfg.enable && credentialsFile != null && cfg.hosts != { };

  hostArgs = lib.concatMapStringsSep "\n" (
    host:
    "pair_host ${
      lib.escapeShellArgs [
        host.address
        (toString host.httpPort)
        (toString host.webPort)
        (if host.pinnedPublicKey == null then "" else host.pinnedPublicKey)
      ]
    }"
  ) (lib.attrValues cfg.hosts);

  autopair = pkgs.writeShellApplication {
    name = "moonlight-autopair";
    runtimeInputs = [
      pkgs.coreutils
      pkgs.curl
      pkgs.jq
      pkgs.procps
    ];
    text = ''
      moonlight=${lib.escapeShellArg (lib.getExe' cfg.package "moonlight")}
      name=${lib.escapeShellArg cfg.deviceName}
      creds=${lib.escapeShellArg credentialsFile}

      log() { echo "moonlight-autopair: $*" >&2; }

      # Moonlight needs a Qt platform even for `pair`; offscreen with the
      # software scene graph works with no display and no GPU at all.
      ml() {
        env QT_QPA_PLATFORM=offscreen QT_QUICK_BACKEND=software \
          SDL_VIDEODRIVER=dummy SDL_AUDIODRIVER=dummy "$@"
      }

      # api <address> <port> <pin|""> <method> <path> [json]
      # The certificate is self-signed, so verification is replaced by the
      # public-key pin when one is set. The password comes from the netrc
      # file and never appears in argv.
      api() {
        local args=(
          --silent --fail --max-time 30 --insecure
          --netrc-file "$creds"
          --header "Content-Type: application/json"
          --request "$4"
        )
        if [ -n "$3" ]; then
          args+=(--pinnedpubkey "$3")
        fi
        if [ -n "''${6:-}" ]; then
          args+=(--data "$6")
        fi
        curl "''${args[@]}" "https://$1:$2$5"
      }

      pair_host() {
        local addr=$1 http_port=$2 web_port=$3 pubkey=$4
        local clients uuid pin pid pending id body result

        # Offline (no tunnel, pod rolling): say nothing, the timer returns.
        if ! curl --silent --fail --max-time 5 --output /dev/null \
          "http://$addr:$http_port/serverinfo"; then
          return 0
        fi

        # `list` fetches the app list with the client certificate: it only
        # succeeds when both sides trust each other.
        if ml timeout --kill-after=5 45 "$moonlight" list "$addr" >/dev/null 2>&1; then
          return 0
        fi

        log "$addr: not paired, pairing as $name"

        if ! clients=$(api "$addr" "$web_port" "$pubkey" GET /api/clients/list); then
          log "$addr: web API refused the request (credentials, or the certificate no longer matches pinnedPublicKey)"
          return 0
        fi
        for uuid in $(jq -r --arg n "$name" '.named_certs[]? | select(.name == $n) | .uuid' <<<"$clients"); do
          body=$(jq -cn --arg uuid "$uuid" '{uuid: $uuid}')
          api "$addr" "$web_port" "$pubkey" POST /api/clients/unpair "$body" >/dev/null || true
        done

        pin=$(printf '%04d' "$(shuf --random-source=/dev/urandom -i 0-9999 -n 1)")
        ml timeout --kill-after=5 90 "$moonlight" pair "$addr" --pin "$pin" >/dev/null 2>&1 &
        pid=$!

        id=""
        for _ in $(seq 1 30); do
          sleep 1
          kill -0 "$pid" 2>/dev/null || break
          pending=$(api "$addr" "$web_port" "$pubkey" GET /api/pin) || continue
          if [ "$(jq '.pairings | length' <<<"$pending")" = 1 ]; then
            id=$(jq -r '.pairings[0].id' <<<"$pending")
            break
          fi
        done

        result=""
        if [ -n "$id" ]; then
          body=$(jq -cn --arg id "$id" --arg pin "$pin" --arg name "$name" \
            '{pairing_id: $id, pin: $pin, name: $name}')
          result=$(api "$addr" "$web_port" "$pubkey" POST /api/pin "$body" | jq -r '.status' || true)
          # Moonlight writes the host entry from a worker thread.
          sleep 3
        fi

        # After success Moonlight sits on a dialog; SIGTERM makes it flush
        # its settings and leave.
        kill -TERM "$pid" 2>/dev/null || true
        wait "$pid" 2>/dev/null || true

        if [ "$result" = true ] \
          && ml timeout --kill-after=5 45 "$moonlight" list "$addr" >/dev/null 2>&1; then
          log "$addr: paired as $name"
        elif [ -z "$id" ]; then
          log "$addr: Sunshine saw no pairing request (stale host entry in Moonlight, or another pairing in flight); trying again later"
        else
          log "$addr: pairing did not complete; trying again later"
        fi
        return 0
      }

      if [ ! -r "$creds" ]; then
        log "credentials file $creds is not readable; nothing to do"
        exit 0
      fi

      # A running Moonlight rewrites the whole host list from memory and
      # would drop what a second process just paired.
      if pgrep -u "$(id -u)" -f '/\.?moonlight(-wrapped)?( |$)' >/dev/null; then
        exit 0
      fi

      ${hostArgs}
    '';
  };
in
{
  options.lukasf.moonlightAutopair = {
    enable = lib.mkOption {
      type = lib.types.bool;
      default = enabledByDefault;
      defaultText = lib.literalMD ''
        true on the personal desktop profiles (tux, tab, lenovo, nuc) whose
        host has the homelab WireGuard tunnel enabled and is not a Sunshine
        host itself; false everywhere else
      '';
      description = "Whether to pair Moonlight with the Sunshine hosts automatically.";
    };

    package = lib.mkPackageOption pkgs "moonlight-qt" { };

    user = lib.mkOption {
      type = lib.types.str;
      default = linuxUser;
      description = "User whose Moonlight configuration is paired.";
    };

    deviceName = lib.mkOption {
      type = lib.types.str;
      default = config.networking.hostName;
      defaultText = lib.literalExpression "config.networking.hostName";
      description = ''
        Name of this client in Sunshine's client list. Records with this
        name are replaced when the pairing has to be redone.
      '';
    };

    hosts = lib.mkOption {
      description = "Sunshine hosts to pair with.";
      default = {
        cloud-desktop = {
          address = "sunshine.lab.h4xx.io";
          pinnedPublicKey = "sha256//LuD7M+MmyT2uLp+6NKC6bwtL7cfELcNjXGzShEYaYdQ=";
        };
      };
      type = lib.types.attrsOf (
        lib.types.submodule (
          { name, ... }:
          {
            options = {
              address = lib.mkOption {
                type = lib.types.str;
                default = name;
                description = ''
                  Host name or address Moonlight connects to. It is also the
                  `machine` the credentials file must name.
                '';
              };
              httpPort = lib.mkOption {
                type = lib.types.port;
                default = 47989;
                description = "Sunshine's plain GameStream port.";
              };
              webPort = lib.mkOption {
                type = lib.types.port;
                default = 47990;
                description = "Sunshine's web UI and API port.";
              };
              pinnedPublicKey = lib.mkOption {
                type = lib.types.nullOr (lib.types.strMatching "sha256//[A-Za-z0-9+/]{43}=");
                default = null;
                example = "sha256//AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=";
                description = ''
                  Public-key pin of the host's self-signed certificate, in
                  curl's `--pinnedpubkey` form. Public material. Null sends
                  the web credentials to whatever answers at
                  {option}`address` — acceptable on a trusted tunnel only.
                  A host whose state was wiped gets a new certificate; the
                  pairing then stops until this value is updated.
                '';
              };
            };
          }
        )
      );
    };

    sopsFile = lib.mkOption {
      type = lib.types.str;
      default = "sunshine/web-credentials.netrc";
      description = ''
        Path, relative to `secrets.profileCommon`, of the sops-encrypted
        (binary) netrc file with Sunshine's web credentials: one
        `machine <address> login <user> password <password>` line per host.
        While the file does not exist the module only warns.
      '';
    };

    credentialsFile = lib.mkOption {
      type = lib.types.nullOr lib.types.path;
      default = null;
      example = "/run/secrets/sunshine-web-credentials";
      description = ''
        Runtime path of a netrc file to use instead of {option}`sopsFile`
        (never a store path).
      '';
    };

    interval = lib.mkOption {
      type = lib.types.str;
      default = "15min";
      description = "How often the pairing is checked while the user is logged in.";
    };
  };

  config = lib.mkIf cfg.enable (
    lib.mkMerge [
      (lib.mkIf (credentialsFile == null) {
        warnings = [
          ''
            lukasf.moonlightAutopair is enabled on ${config.networking.hostName} but the credentials secret
            `secrets/profiles/personal/desktops/common/${cfg.sopsFile}` does not exist in nix-secrets;
            Moonlight will not be paired automatically until it does.
          ''
        ];
      })

      (lib.mkIf useSops {
        sops.secrets."sunshine-web-credentials" = {
          inherit sopsFile;
          format = "binary";
          owner = cfg.user;
          mode = "0400";
        };
      })

      (lib.mkIf active {
        systemd.user.services.moonlight-autopair = {
          description = "Pair Moonlight with the Sunshine hosts";
          unitConfig.ConditionUser = cfg.user;
          serviceConfig = {
            Type = "oneshot";
            ExecStart = lib.getExe autopair;
            SyslogIdentifier = "moonlight-autopair";
            TimeoutStartSec = "10min";
          };
        };

        systemd.user.timers.moonlight-autopair = {
          description = "Check the Moonlight pairing with the Sunshine hosts";
          wantedBy = [ "timers.target" ];
          unitConfig.ConditionUser = cfg.user;
          timerConfig = {
            OnStartupSec = "1min";
            OnUnitActiveSec = cfg.interval;
            # Desktops share one pending-pairing slot on the host.
            RandomizedDelaySec = "1min";
          };
        };
      })
    ]
  );
}
