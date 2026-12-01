{
  config,
  lib,
  pkgs,
  ...
}:

let
  cfg = config.my.nixos.hardware.zhaoxin.gl;
  extra = lib.generators.toKeyValue { } cfg.extraVariables;
in
{
  options.my.nixos.hardware.zhaoxin.gl = {
    enable = lib.mkEnableOption ''
      the vendor Zhaoxin EGL/GLES stack for the whole session (GDM greeter
      included). GTK4 uses the Cairo GSK renderer, see
      {option}`gskRenderer`; test `zhaoxin-gl-env mutter --headless` first'';

    package = lib.mkOption {
      type = lib.types.package;
      default = pkgs.zhaoxin-gl-runtime;
      description = "Runtime with the glvnd vendor JSON, shims and libgbm";
    };

    vendorPackage = lib.mkOption {
      type = lib.types.package;
      default = pkgs.zhaoxin-gl-vendor;
      description = "Unpacked vendor EGL/GLX/glapi libraries";
    };

    gskRenderer = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = "cairo";
      example = null;
      description = ''
        Value for `GSK_RENDERER`. GSK's GL renderer misrenders on the
        vendor driver, so GTK4 uses the Cairo renderer by default. Set
        `null` to leave GSK on its GL renderer (not recommended).
      '';
    };

    mesaVendorLibraryFile = lib.mkOption {
      type = lib.types.str;
      default = "/run/opengl-driver/share/glvnd/egl_vendor.d/50_mesa.json";
      description = ''
        Mesa's glvnd EGL vendor file, kept after the Zhaoxin one so glvnd can
        fall back to software rendering when the vendor EGL fails to
        initialise (including in the GDM greeter).
      '';
    };

    mesaDriPath = lib.mkOption {
      type = lib.types.str;
      default = "/run/opengl-driver/lib/dri";
      description = "Mesa DRI driver directory kept as the second entry of LIBGL_DRIVERS_PATH";
    };

    extraVariables = lib.mkOption {
      type = lib.types.attrsOf lib.types.str;
      default = { };
      example = {
        MESA_LOADER_DRIVER_OVERRIDE = "zx";
      };
      description = "Extra `KEY=value` entries appended to the environment.d file";
    };
  };

  config = lib.mkIf cfg.enable {
    my.nixos.hardware.zhaoxin.enable = lib.mkDefault true;
    hardware.graphics.enable = lib.mkDefault true;

    environment.systemPackages = [ cfg.package ];

    # /etc/environment.d is read by the systemd user manager, so this covers
    # every user session, including the GDM greeter. SSH login shells do not
    # read it; use zhaoxin-gl-env for those.
    environment.etc."environment.d/10-zhaoxin-gl.conf".text =
      lib.concatStringsSep "\n" (
        [
          "LD_PRELOAD=${cfg.package}/lib/libzx-hide.so:${cfg.package}/lib/libzx-egl-guard.so"
          "LD_LIBRARY_PATH=${cfg.package}/lib:${cfg.vendorPackage}/lib"
          "__EGL_VENDOR_LIBRARY_FILENAMES=${cfg.package}/share/glvnd/egl_vendor.d/10_zx.json:${cfg.mesaVendorLibraryFile}"
          "LIBGL_DRIVERS_PATH=${cfg.package}/lib/dri:${cfg.mesaDriPath}"
        ]
        ++ lib.optional (cfg.gskRenderer != null) "GSK_RENDERER=${cfg.gskRenderer}"
        ++ lib.optional (cfg.extraVariables != { }) extra
      )
      + "\n";
  };
}
