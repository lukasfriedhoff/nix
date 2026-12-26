# Hosts reachable from every desktop, personal and work alike. Their keys
# come from secrets/profiles/common/shared (the only root both profiles can
# decrypt) and land in ~/.ssh/shared, outside both per-profile key dirs.
[
  # DGX Spark. Key: ssh/dgx-spark.priv in nix-secrets common/shared; its
  # public half must be in the Spark's ~/.ssh/authorized_keys.
  {
    match = "slopp.ipv64.de";
    alias = "dgx";
    hostName = "slopp.ipv64.de";
    user = "lukasf";
    identityFile = "~/.ssh/shared/dgx-spark";
  }
]
