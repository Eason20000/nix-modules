{
  config,
  lib,
  pkgs,
  ...
}:

let
  cfg = config.my.nixos.hardware.zhaoxin;

  gl = pkgs.zhaoxin-gl-runtime;
  vendor = pkgs.zhaoxin-gl-vendor;

  # The vendor EGL is a Mesa 21 fork: it needs the Mesa 21 libgbm, its own DRI
  # driver and the glapi forwarder. The session file and the console service
  # use the same set.
  glEnv = {
    LD_LIBRARY_PATH = "${gl}/lib:${vendor}/lib";
    __EGL_VENDOR_LIBRARY_FILENAMES = "${gl}/share/glvnd/egl_vendor.d/10_zx.json:/run/opengl-driver/share/glvnd/egl_vendor.d/50_mesa.json";
    LIBGL_DRIVERS_PATH = "${gl}/lib/dri:/run/opengl-driver/lib/dri";
  };

  # libzx-hide keeps the vendor EGL on its working GBM path, libzx-egl-guard
  # reports no buffer age so Cogl repaints whole frames.
  preload = "${gl}/lib/libzx-hide.so:${gl}/lib/libzx-egl-guard.so";
in
{
  options.my.nixos.hardware.zhaoxin = {
    enable = lib.mkEnableOption ''
      the Zhaoxin C-960 hardware support: the vendor kernel modules, the VA-API
      backend and the vendor EGL/GLES stack. The GL stack covers every systemd
      user session (GDM greeter included) and the kmscon VTs, keeps Mesa as the
      glvnd fallback, and pins GTK4 to the Cairo GSK renderer'';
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

    hardware.graphics.enable = lib.mkDefault true;
    hardware.graphics.extraPackages = [ pkgs.zhaoxin-userspace-driver ];

    environment.systemPackages = [ gl ];

    # Override the standard commands inside the Zhaoxin configuration only.
    # Specialisations evaluate their own package set, and Home Manager's
    # useGlobalPkgs = true inherits it, so the desktop module's Rust waypipe
    # is replaced too. Keep this overlay after the nix-modules package overlay
    # so waypipe-c's pinned source package is still the original Rust waypipe
    # and prev.mpv is the unwrapped nixpkgs package.
    nixpkgs.overlays = lib.mkAfter [
      (final: prev: {
        waypipe = prev.writeShellScriptBin "waypipe" ''
          export LIBVA_DRIVER_NAME=''${LIBVA_DRIVER_NAME:-zx}
          exec ${final.waypipe-c}/bin/waypipe-c --video=h264,hw "$@"
        '';

        mpv = prev.writeShellScriptBin "mpv" ''
          export LIBVA_DRIVER_NAME=zx
          export LD_PRELOAD=${final.zhaoxin-va-wayland-shim}/lib/va-wayland-shim.so''${LD_PRELOAD:+:$LD_PRELOAD}
          export ZX_VA_DEVICE=''${ZX_VA_DEVICE:-/dev/dri/renderD128}
          exec ${prev.mpv}/bin/mpv --hwdec=vaapi --vo=gpu --gpu-context=wayland "$@"
        '';
      })
    ];

    environment.variables = {
      # VA-API: libva scans /run/opengl-driver/lib/dri/*_drv_video.so
      LIBVA_DRIVER_NAME = "zx";
    };

    # /etc/environment.d is read by the systemd user manager, so this covers
    # every user session, including the GDM greeter. SSH login shells do not
    # read it; use zhaoxin-gl-env there.
    environment.etc."environment.d/10-zhaoxin-gl.conf".text =
      lib.concatStringsSep "\n" (
        [ "LD_PRELOAD=${preload}" ]
        ++ lib.mapAttrsToList (name: value: "${name}=${value}") glEnv
        ++ [ "GSK_RENDERER=cairo" ]
      )
      + "\n";

    # kmscon is a system service, so environment.d does not reach it.
    # exec-clean keeps the vendor stack out of the login session it spawns.
    systemd.services."kmsconvt@" =
      lib.mkIf (config.services.kmscon.enable && config.services.kmscon.config.hwaccel)
        {
          environment = glEnv // {
            LD_PRELOAD = "${preload}:${gl}/lib/libzx-exec-clean.so";
          };
        };
  };
}
