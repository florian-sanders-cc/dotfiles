{ config, lib, ... }:

{
  options.tuxedo.enable = lib.mkEnableOption "TUXEDO EC driver (tuxedo-drivers)";

  config = lib.mkIf config.tuxedo.enable {
    # TUXEDO EC driver: required for proper power limit negotiation with the EC.
    # Without it, the EC falls back to a conservative 35W PL1 cap, throttling
    # all cores to ~1.2 GHz regardless of load or AC state.
    hardware.tuxedo-drivers.enable = true;
    boot.kernelModules = [ "tuxedo_io" ];

    # TUXEDO Control Center — disabled: Electron version is EOL and the package
    # (modules/packages/tuxedo-control-center.nix) currently has a placeholder hash.
    # The driver above is what lifts the EC power cap; TCC is only the UI/profiles.
    # To restore it, add `pkgs` to the module args and uncomment:
    #
    # services.dbus.packages = [ pkgs.tuxedo-control-center ];
    # services.udev.packages = [ pkgs.tuxedo-control-center ];
    # systemd.packages = [ pkgs.tuxedo-control-center ];
    # # systemd.packages does not set wantedBy — must be explicit
    # systemd.services.tccd.wantedBy = [ "multi-user.target" ];
    # systemd.services.tccd-sleep.wantedBy = [ "sleep.target" ];
    # # Add nvidia-smi to tccd PATH so GPU stats polling works
    # systemd.services.tccd.path = lib.mkIf config.nvidia.enable [
    #   config.hardware.nvidia.package
    # ];
    # environment.systemPackages = [ pkgs.tuxedo-control-center ];
  };
}
