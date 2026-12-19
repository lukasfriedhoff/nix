{
  config,
  lib,
  pkgs,
  ...
}:

let
  cfg = config.lukasf.kvm;
in
{
  options.lukasf.kvm = {
    enable = lib.mkEnableOption "QEMU/KVM host";
  };

  config = lib.mkIf cfg.enable {
    environment.systemPackages = [
      pkgs.libvirt
      pkgs.qemu_kvm
      pkgs.virtiofsd
      pkgs.virt-top
    ];

    virtualisation.libvirtd.enable = true;
    virtualisation.libvirtd.nss.enableGuest = true;
    virtualisation.libvirtd.qemu = {
      package = pkgs.qemu_kvm;
      runAsRoot = true;
    };

    # NixOS's libvirtd module puts pkgs.cloud-hypervisor on the PATH of the
    # virtchd unit (libvirt's Cloud Hypervisor driver) whether or not that
    # driver is used. cloud-hypervisor 53.1 is marked insecure
    # (GHSA-v7p5-939x-236r), so every libvirt host failed to evaluate on the
    # 2026-12-16 stable pin. Only QEMU/KVM guests run here: drop the package
    # from the unit and keep the unused daemon off, instead of allowing an
    # insecure package.
    systemd.services.virtchd = {
      path = lib.mkForce [ ];
      wantedBy = lib.mkForce [ ];
    };
  };
}
