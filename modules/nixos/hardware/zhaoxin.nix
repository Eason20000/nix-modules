{
  config,
  lib,
  pkgs,
  ...
}:

let
  cfg = config.my.nixos.hardware.zhaoxin;
in
{
  options.my.nixos.hardware.zhaoxin = {
    enable = lib.mkEnableOption "the Zhaoxin C-960 kernel driver";

    vaapi.enable = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = ''
        Install the vendor VA-API backend (`zx_drv_video.so`) and select it
        with `LIBVA_DRIVER_NAME=zx`. This only covers hardware decode and
        encode; 3D stays on Mesa unless {option}`my.nixos.hardware.zhaoxin.gl.enable`
        is set.
      '';
    };
  };

  config = lib.mkIf cfg.enable {
    boot.initrd.kernelModules = [
      "zx_core"
      "zx"
    ];
    boot.extraModulePackages = with config.boot.kernelPackages; [ zhaoxin ];

    # Matches upstream etc/modprobe.d/zx_gfx.conf from the driver .deb.
    boot.extraModprobeConfig = ''
      options zx_core zx_freezable_patch=2 zx_hotplug_polling_enable=1 zx_vesa_tempbuffer_enable=1 zx_recovery_enable=1 zx_pwm_mode=2 zx_force_3dblt=1
    '';

    hardware.graphics.extraPackages = lib.mkIf cfg.vaapi.enable [
      pkgs.zhaoxin-userspace-driver
    ];

    environment.variables = lib.mkIf cfg.vaapi.enable {
      # VA-API: libva scans /run/opengl-driver/lib/dri/*_drv_video.so
      LIBVA_DRIVER_NAME = "zx";
    };
  };
}
