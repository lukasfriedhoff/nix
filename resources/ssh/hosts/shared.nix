# Hosts reachable from every desktop, personal and work alike. Their keys
# come from secrets/profiles/common/shared (the only root both profiles can
# decrypt) and land in ~/.ssh/shared, outside both per-profile key dirs.
[
  # DGX Spark. Key: ssh/dgx-spark.priv in nix-secrets common/shared; its
  # public half must be in the Spark's ~/.ssh/authorized_keys.
  #
  # Direct first; when that does not connect within 3 s, jump through ionos1
  # over IPv6. The Spark can sit on an IPv6-only uplink (YoloColo) while its
  # A record points at an address that takes no inbound connections, so an
  # IPv4-only client (phone hotspot) has no direct path. `nc -6` makes
  # ionos1 resolve the AAAA record: its gai.conf prefers IPv4, which is why
  # a plain `-J ionos1` hangs on the dead A record. ionos1 exists only in
  # the personal host list; on work desktops the fallback just fails.
  {
    match = "slopp.ipv64.de";
    alias = "dgx";
    hostName = "slopp.ipv64.de";
    user = "slop";
    identityFile = "~/.ssh/shared/dgx-spark";
    extraOptions = {
      ProxyCommand = "sh -c 'nc -z -w 3 %h %p 2>/dev/null && exec nc %h %p; exec ssh ionos1 nc -6 %h %p'";
    };
  }
]
