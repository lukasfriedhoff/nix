{
  config,
  lib,
  pkgs,
  ...
}:

let
  cfg = config.hardwareProfiles.tuxedo.infinitybookPro16Gen8;
in
{
  options.hardwareProfiles.tuxedo.infinitybookPro16Gen8 = {
    enable = lib.mkEnableOption "TUXEDO InfinityBook Pro 16 Gen8 hardware profile";

    # The dGPU intermittently drops off the PCIe bus (Xid 79 -> Xid 154) under
    # sustained load with Dynamic Boost on, with no PCIe/GSP warning first.
    # Capping the core clock below the top boost bins is the only workaround
    # with positive reports on RTX 40 laptops that keeps Dynamic Boost on
    # (forums.developer.nvidia.com/t/383449, bbs.archlinux.org/viewtopic.php?id=313284).
    gpuClockLock = {
      enable = lib.mkEnableOption "locking the dGPU core clock range to avoid Xid 79 drops" // {
        default = true;
      };
      minMHz = lib.mkOption {
        type = lib.types.ints.positive;
        default = 210;
        description = "Lower bound of the locked core clock range (keeps idle clocks).";
      };
      maxMHz = lib.mkOption {
        type = lib.types.ints.positive;
        default = 2400;
        description = "Upper bound of the locked core clock range (top boost bin is 3105 MHz).";
      };
    };
  };

  config = lib.mkIf cfg.enable {
    # Firmware & platform services
    hardware.enableAllFirmware = true;
    services.fwupd.enable = true;
    # TUXEDO OS runs power-profiles-daemon alongside tccd.
    services.power-profiles-daemon.enable = lib.mkDefault true;
    services.thermald.enable = true;
    services.hardware.bolt.enable = true;
    services.logind.settings.Login.KillUserProcesses = false;

    hardware.sensor.iio.enable = true;
    hardware.bluetooth.enable = true;
    # Mirror TUXEDO OS kernel module stack (tuxedo_keyboard + related modules).
    hardware.tuxedo-drivers.enable = true;

    hardware.tuxedo-rs = {
      enable = false; # Use tccd instead for full TDP/fan/cTGP control
      tailor-gui.enable = false;
    };

    # TUXEDO OS uses kernel/systemd backlight handling, not acpilight.
    hardware.acpilight.enable = lib.mkForce false;

    # Match TUXEDO OS NetworkManager defaults for Intel CNVi Wi-Fi.
    networking.networkmanager.wifi = {
      powersave = lib.mkDefault true;
      scanRandMacAddress = lib.mkDefault false;
    };
    # Match TUXEDO OS GRUB kernel verbosity defaults.
    boot.kernelParams = [
      "loglevel=3"
      "udev.log_level=3"
    ];

    # Graphics: Intel iGPU + NVIDIA RTX 4070 Max-Q (01:00.0)
    hardware.graphics = {
      enable = true;
      extraPackages = with pkgs; [
        intel-media-driver
        intel-vaapi-driver
        libva-vdpau-driver
        libvdpau-va-gl
      ];
    };

    hardware.nvidia = {
      modesetting.enable = true;
      powerManagement.enable = true;
      powerManagement.finegrained = false; # Incompatible with PRIME sync
      open = lib.mkDefault false;
      dynamicBoost.enable = lib.mkDefault true;
      package = config.boot.kernelPackages.nvidiaPackages.stable;
      prime = {
        offload.enable = false;
        sync.enable = true; # Use dGPU for all rendering (better gaming perf)
        intelBusId = "PCI:0:2:0";
        nvidiaBusId = "PCI:1:0:0";
      };
    };

    # Match TUXEDO OS sysctl defaults.
    boot.kernel.sysctl = {
      "vm.swappiness" = 10;
      "vm.max_map_count" = lib.mkForce 1048576;
    };

    services.xserver.videoDrivers = [
      "nvidia"
      "modesetting"
    ];

    boot.blacklistedKernelModules = [
      "nouveau"
      "snd-mixer-oss"
      "snd-pcm-oss"
    ];

    environment.systemPackages = with pkgs; [
      mesa-demos # provides glxinfo for quick renderer checks
      # Newer nixpkgs ships one nvtop for all GPU families.
      (pkgs.nvtop or pkgs.nvtopPackages.intel)
      powertop
    ];

    programs.gamemode.enable = true;

    # Re-apply the lock at boot and after every resume. NixOS 26.05 removed
    # post-resume.target, so hook the sleep services themselves: ordered after
    # them, the unit runs once the machine is awake again.
    systemd.services.nvidia-gpu-clock-lock = lib.mkIf cfg.gpuClockLock.enable {
      description = "Lock NVIDIA dGPU core clock range (Xid 79 workaround)";
      wantedBy = [
        "multi-user.target"
        "systemd-suspend.service"
        "systemd-hibernate.service"
      ];
      after = [
        "systemd-modules-load.service"
        "systemd-suspend.service"
        "systemd-hibernate.service"
        "nvidia-resume.service"
      ];
      serviceConfig = {
        Type = "oneshot";
        ExecStart = "${lib.getExe' config.hardware.nvidia.package.bin "nvidia-smi"} --lock-gpu-clocks=${toString cfg.gpuClockLock.minMHz},${toString cfg.gpuClockLock.maxMHz}";
        Restart = "on-failure";
        RestartSec = 5;
      };
      startLimitIntervalSec = 120;
      startLimitBurst = 10;
    };
  };
}
