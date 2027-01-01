{
  inputs,
  ...
}:

{
  imports = [
    inputs.disko.nixosModules.disko
    ../../common/default.nix
    ../common.nix
    ./hardware-configuration.nix
    ./disko.nix
  ];

  # Replace these with the new server's details.
  networking.hostName = "changeme-short";
  shared.network.domain = "changeme.domain";

  # Personal homelab defaults (DHCP, SSH) live here.
  homelab.personalServer = {
    enable = true;
    # managementPubKey is resolved relative to secrets.specialArgs; leave null when you feed initrd-authorized.pub directly.
    managementPubKey = null;
    # Set to true only if you need temporary SSH password auth.
    usePasswordAuth = false;
  };

  # Console password of root and lukasf, written with
  # scripts/personal/set-login-password.sh <host>.
  lukasf.loginPassword.enable = true;
  users.groups.sudo = { };
  users.users.lukasf = {
    isNormalUser = true;
    group = "users";
    extraGroups = [
      "sudo"
      "wheel"
    ];
  };

  boot.loader.systemd-boot.enable = true;
  boot.loader.efi.canTouchEfiVariables = true;

  homelab.initrdSsh = {
    enable = true;
    authorizedKeyFile = ./initrd-authorized.pub;
  };

  networking.extraHosts = ''
    # changeme-short changeme.domain <ip-optional>
  '';
}
