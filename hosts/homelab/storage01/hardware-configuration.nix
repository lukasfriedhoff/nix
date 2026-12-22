# DRAFT — written without access to the box (SSH is broken as of
# 2026-12-22). Lenovo ThinkServer TS130 (Intel Xeon E3 / C20x, onboard AHCI,
# Intel NICs). Replace with the installer's `nixos-facter` report
# (hosts/homelab/storage01/facter.json, auto-wired by lukasf.facter) or
# `nixos-generate-config --show-hardware-config` during the install, then
# keep only what facter does not cover.
{
  config,
  lib,
  modulesPath,
  ...
}:

{
  imports = [
    (modulesPath + "/installer/scan/not-detected.nix")
  ];

  boot.initrd.availableKernelModules = [
    "ahci"
    "ehci_pci"
    "xhci_pci"
    "usb_storage"
    "usbhid"
    "sd_mod"
  ];
  boot.kernelModules = [ "kvm-intel" ];

  nixpkgs.hostPlatform = lib.mkDefault "x86_64-linux";
  hardware.cpu.intel.updateMicrocode = lib.mkDefault config.hardware.enableRedistributableFirmware;
}
