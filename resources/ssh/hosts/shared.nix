# Hosts reachable from every desktop, personal and work alike. Their keys
# come from secrets/profiles/common/shared (the only root both profiles can
# decrypt) and land in ~/.ssh/shared, outside both per-profile key dirs.
[
  # DGX Spark. Key: ssh/dgx-spark.priv in nix-secrets common/shared; its
  # public half must be in the Spark's ~/.ssh/authorized_keys.
  #
  # Three paths, first that connects within 3 s wins:
  # 1. 192.168.10.22, the Spark's LAN address where it sits now. Reached
  #    over wg-homelab: the kiosk RB5009 holds the WireGuard client into
  #    that site. Off the homelab VPN this just times out. A stranger
  #    answering on that address elsewhere fails the host key check, which
  #    stays keyed to %h.
  # 2. Direct to the public name.
  # 3. Through ionos1 over IPv6, for an IPv6-only uplink seen from an
  #    IPv4-only client. `nc -6` makes ionos1 resolve the AAAA record: its
  #    gai.conf prefers IPv4. ionos1 is only in the personal host list.
  {
    match = "slopp.ipv64.de";
    alias = "dgx";
    hostName = "slopp.ipv64.de";
    user = "slop";
    identityFile = "~/.ssh/shared/dgx-spark";
    extraOptions = {
      ProxyCommand = "sh -c 'nc -z -w 3 192.168.10.22 %p 2>/dev/null && exec nc 192.168.10.22 %p; nc -z -w 3 %h %p 2>/dev/null && exec nc %h %p; exec ssh ionos1 nc -6 %h %p'";
    };
  }
]
