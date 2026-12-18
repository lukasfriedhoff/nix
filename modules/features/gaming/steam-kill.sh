#!/usr/bin/env bash
# Stop every leftover Steam process so the next start is clean.
# Asks nicely first (TERM), then forces (KILL) whatever is still alive.
set -u
steamroot="$HOME/.local/share/Steam"
patterns=(
  "$steamroot/"                 # client, steam.sh, web helper, runtime tools
  "bwrap .*$steamroot"          # the NixOS sandbox around the client
  "SteamLaunch AppId="          # game launch wrappers (reaper)
  "steam-runtime-launcher-service"
  "pressure-vessel"
)
running() {
  local p
  for p in "${patterns[@]}"; do pgrep -u "$UID" -f -- "$p"; done | sort -un | grep -vx "$$"
}
signal() {
  local pids
  pids=$(running) || true
  [ -n "$pids" ] && kill "-$1" $pids 2>/dev/null
  return 0
}
if [ -z "$(running)" ]; then
  echo "steam-kill: no Steam processes running"
else
  signal TERM
  for _ in 1 2 3 4 5 6 7 8 9 10; do
    [ -z "$(running)" ] && break
    sleep 0.5
  done
  signal KILL
  sleep 0.5
fi
# Stale single-instance markers make the next start say "already running".
rm -f "$HOME/.steam/steam.pid"
[ -e "$HOME/.steam/steam.pipe" ] && [ ! -p "$HOME/.steam/steam.pipe" ] && rm -f "$HOME/.steam/steam.pipe"
rm -f "$steamroot/config/htmlcache/SingletonLock" "$steamroot/config/htmlcache/SingletonSocket" "$steamroot/config/htmlcache/SingletonCookie"
find /tmp -maxdepth 1 -user "$USER" -name '.com.valvesoftware.Steam.*' -exec rm -r -- {} + 2>/dev/null
left=$(running | wc -l)
if [ "$left" -eq 0 ]; then
  echo "steam-kill: clean, Steam can be started"
else
  echo "steam-kill: $left process(es) survived:" >&2
  running | xargs -r ps -o pid=,args= -p | cut -c1-120 >&2
  exit 1
fi
