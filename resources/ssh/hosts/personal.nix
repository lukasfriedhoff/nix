[
  {
    match = "storage01";
    alias = "storage01";
    user = "lukasf";
    identityFile = "~/.ssh/personal/storage01";
  }
  {
    match = "docker-host";
    alias = "docker-host";
    user = "root";
    identityFile = "~/.ssh/personal/docker-host";
  }
  {
    match = "cisrv4";
    alias = "cisrv4";
    user = "ci";
    identityFile = "~/.ssh/personal/ci";
    extraOptions = {
      IPQoS = "none";
    };
  }
  {
    match = "rem-srv4";
    alias = "rem-srv4";
    port = 61348;
    user = "lukasf";
    identityFile = "~/.ssh/personal/srv4";
  }
  {
    match = "ionos1";
    alias = "ionos1";
    user = "h4xx";
    identityFile = "~/.ssh/personal/ionos1";
  }
  {
    match = "ionos2";
    alias = "ionos2";
    user = "h4xx";
    identityFile = "~/.ssh/personal/ionos2";
  }
  {
    # OpenWrt lab router (LabRouterBuero, TP-Link Archer C7), gateway of the
    # 10.0.11.0/24 lab network. Formerly listed as router01.h4xx.local.
    match = "labrouter";
    alias = "labrouter";
    hostName = "10.0.11.254";
    user = "root";
    keyName = "labrouter";
  }
  {
    match = "nas01";
    alias = "nas01";
    user = "h4xx";
    identityFile = "~/.ssh/personal/nas01";
  }
  {
    match = "unlock-nas01";
    alias = "unlock-nas01";
    port = 2222;
    user = "root";
    identityFile = "~/.ssh/personal/nas01-unlock";
  }
  {
    match = "srv1";
    alias = "srv1";
    hostName = "srv1.lab.h4xx.io";
    user = "root";
    keyName = "srv1-personal-mgmt";
  }
  {
    match = "unlock-srv1";
    alias = "unlock-srv1";
    hostName = "srv1.lab.h4xx.io";
    port = 2222;
    user = "root";
    keyName = "srv1-personal-mgmt";
  }
  # srv2 became the nuc-h4xx-04 workstation on 2026-09-24. No initrd-SSH
  # unlock entry: that is a server feature and the desktop profile drops it.
  {
    match = "nuc-h4xx-04";
    alias = "nuc";
    hostName = "nuc-h4xx-04.lab.h4xx.io";
    user = "lukasf";
  }
  {
    match = "mikrotikrb5009";
    alias = "mikrotikrb5009";
    hostName = "mikrotikrb5009.lab.h4xx.io";
    user = "admin";
    keyName = "mikrotikrb5009";
  }
  {
    match = "srv3";
    alias = "srv3";
    hostName = "srv3.lab.h4xx.io";
    user = "root";
    keyName = "srv3-personal-mgmt";
  }
  {
    match = "unlock-srv3";
    alias = "unlock-srv3";
    hostName = "srv3.lab.h4xx.io";
    port = 2222;
    user = "root";
    keyName = "srv3-personal-mgmt";
  }
  {
    match = "srv5-k3s-stg1";
    alias = "srv5-k3s-stg1";
    hostName = "srv5-k3s-stg1.lab.h4xx.io";
    user = "root";
    keyName = "srv5-k3s-stg1-personal-mgmt";
  }
  {
    match = "unlock-srv5-k3s-stg1";
    alias = "unlock-srv5-k3s-stg1";
    hostName = "srv5-k3s-stg1.lab.h4xx.io";
    port = 2222;
    user = "root";
    keyName = "srv5-k3s-stg1-personal-mgmt";
  }
  {
    match = "srv6-k3s-stg2";
    alias = "srv6-k3s-stg2";
    hostName = "srv6-k3s-stg2.lab.h4xx.io";
    user = "root";
    keyName = "srv6-k3s-stg2-personal-mgmt";
  }
  {
    match = "unlock-srv6-k3s-stg2";
    alias = "unlock-srv6-k3s-stg2";
    hostName = "srv6-k3s-stg2.lab.h4xx.io";
    port = 2222;
    user = "root";
    keyName = "srv6-k3s-stg2-personal-mgmt";
  }
  {
    match = "srv7-k3s-stg3";
    alias = "srv7-k3s-stg3";
    hostName = "srv7-k3s-stg3.lab.h4xx.io";
    user = "root";
    keyName = "srv7-k3s-stg3-personal-mgmt";
  }
  {
    match = "unlock-srv7-k3s-stg3";
    alias = "unlock-srv7-k3s-stg3";
    hostName = "srv7-k3s-stg3.lab.h4xx.io";
    port = 2222;
    user = "root";
    keyName = "srv7-k3s-stg3-personal-mgmt";
  }
  {
    match = "srv8";
    alias = "srv8";
    hostName = "srv8.lab.h4xx.io";
    user = "root";
    keyName = "srv8-personal-mgmt";
  }
  {
    match = "unlock-srv8";
    alias = "unlock-srv8";
    hostName = "srv8.lab.h4xx.io";
    port = 2222;
    user = "root";
    keyName = "srv8-personal-mgmt";
  }
  {
    match = "nix-builder";
    alias = "nix-builder";
    hostName = "srv8.lab.h4xx.io";
    port = 30610;
    user = "root";
    keyName = "srv3-personal-mgmt";
    extraOptions = {
      StrictHostKeyChecking = "yes";
    };
  }
  {
    match = "nix-builder-prod";
    alias = "nix-builder-prod";
    hostName = "srv8.lab.h4xx.io";
    port = 30610;
    user = "root";
    keyName = "srv3-personal-mgmt";
    extraOptions = {
      StrictHostKeyChecking = "yes";
    };
  }
  {
    match = "nix-builder-testing";
    alias = "nix-builder-testing";
    hostName = "srv3.lab.h4xx.io";
    port = 30610;
    user = "root";
    keyName = "srv3-personal-mgmt";
    extraOptions = {
      StrictHostKeyChecking = "yes";
    };
  }
  {
    # Hiesfelder site router (L009UiGS, labelled "MikroTikKeller"), reachable on
    # its mgmt-vlan (VLAN30) gateway address. The site was relocated 2026-10-18
    # and re-IP'd from 10.1.30.x to 10.3.30.x under 10.<site>.<vlan>.<host>
    # (kiosk = 1, hiesfelder = 3); 192.168.2.1 was the pre-relocation address.
    # Hiesfelder is behind CGNAT, so this only resolves over the
    # wg-s2s-hiesfelder site-to-site tunnel via the kiosk RB5009 hub.
    match = "mikrotikhiesfelder";
    alias = "mikrotikhiesfelder";
    hostName = "10.3.30.1";
    port = 22;
    user = "admin";
    keyName = "MikrotikHiesfelder";
    extraOptions = {
      StrictHostKeyChecking = "yes";
    };
  }
  {
    # rue110 site router (L009UiGS). Reachable at its WIFI-vlan gateway, routed
    # across the s2s mesh (10.2.0.0/16). Key provisioned 2026-10-18.
    match = "mikrotikrue";
    alias = "mikrotikrue";
    hostName = "10.2.11.1";
    port = 22;
    user = "admin";
    keyName = "MikrotikRue";
    extraOptions = {
      StrictHostKeyChecking = "accept-new";
    };
  }
  {
    match = "testingrke2-01";
    alias = "testingrke2-01";
    hostName = "testingrke2-01";
    user = "root";
    keyName = "testingrke2-01-personal-mgmt";
  }
  {
    match = "unlock-testingrke2-01";
    alias = "unlock-testingrke2-01";
    hostName = "testingrke2-01";
    port = 2222;
    user = "root";
    keyName = "testingrke2-01-personal-mgmt";
  }
  {
    match = "testingrke2-02";
    alias = "testingrke2-02";
    hostName = "testingrke2-02";
    user = "root";
    keyName = "testingrke2-02-personal-mgmt";
  }
  {
    match = "unlock-testingrke2-02";
    alias = "unlock-testingrke2-02";
    hostName = "testingrke2-02";
    port = 2222;
    user = "root";
    keyName = "testingrke2-02-personal-mgmt";
  }
  {
    match = "testingrke2-03";
    alias = "testingrke2-03";
    hostName = "testingrke2-03";
    user = "root";
    keyName = "testingrke2-03-personal-mgmt";
  }
  {
    match = "unlock-testingrke2-03";
    alias = "unlock-testingrke2-03";
    hostName = "testingrke2-03";
    port = 2222;
    user = "root";
    keyName = "testingrke2-03-personal-mgmt";
  }
  {
    match = "srv9";
    alias = "srv9";
    hostName = "srv9.lab.h4xx.io";
    user = "root";
    keyName = "srv9-personal-mgmt";
  }
  {
    match = "unlock-srv9";
    alias = "unlock-srv9";
    hostName = "srv9.lab.h4xx.io";
    port = 2222;
    user = "root";
    keyName = "srv9-personal-mgmt";
  }
  # Codeberg: force-synced mirror of the Forgejo primary — never push here
  # (mirror sync prunes/overwrites); SSH is for clone/fetch. Uses the default
  # personal identity, which is registered on codeberg.org.
  {
    match = "codeberg.org";
    alias = "codeberg.org";
    user = "git";
  }
  # Forgejo primary (git.h4xx.io). Its SSH listens on a ClusterIP-only
  # Service (no route from workstations), so hop through srv9, which reaches
  # the service network. Host/Port match the ssh://git@git.h4xx.io:2222/...
  # clone URLs Forgejo advertises. 10.43.4.217 = forgejo Service ClusterIP —
  # stable unless the Service is recreated; re-check with
  # `kubectl -n forgejo get svc forgejo` if this stops connecting.
  {
    match = "git.h4xx.io";
    alias = "git.h4xx.io";
    port = 2222;
    user = "git";
    extraOptions = {
      ProxyCommand = "ssh -W 10.43.4.217:2222 srv9";
    };
  }
  # Work MacBook. On its LAN the current DHCP lease is looked up through
  # Avahi at connect time (tux's resolver only returns the link-local IPv6
  # for the .local name). Away from it, over the VPN, mDNS answers nothing
  # and the address falls back to the HostName from hostnames-private.conf
  # in nix-secrets, so no address lives in this repo.
  {
    match = "work-mbp-01";
    alias = "mac";
    user = "lukasfriedhoff";
    identityFile = "~/.ssh/id_ed25519";
    extraOptions = {
      HostKeyAlias = "work-mbp-01";
      ProxyCommand = "sh -c 'a=$(timeout 3 avahi-resolve -4 -n work-mbp-01.local 2>/dev/null | cut -f2); exec nc \"\${a:-%h}\" %p'";
    };
  }
  {
    match = "srv4";
    alias = "srv4";
    hostName = "srv4.lab.h4xx.io";
    user = "root";
    keyName = "srv4-personal-mgmt";
  }
  {
    match = "unlock-srv4";
    alias = "unlock-srv4";
    hostName = "srv4.lab.h4xx.io";
    port = 2222;
    user = "root";
    keyName = "srv4-personal-mgmt";
  }

]
