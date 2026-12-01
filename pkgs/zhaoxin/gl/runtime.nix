{
  lib,
  stdenv,
  gcc,
  mesa21-gbm,
  vendorGl,
}:

# Runtime for using the Zhaoxin C-960 vendor GL stack under glvnd/Wayland.
#
# Pieces:
#   libgbm.so.1          Mesa 21.0.1 GBM (the layout vendor EGL expects),
#                        with gbm_bo_create_with_modifiers2 and
#                        gbm_bo_get_fd_for_plane backported for Mutter 51.
#   libglapi.so.0        plain glapi names forwarded to libglapi_zx; the
#                        vendor driver dlopens this and dlsyms them.
#   libzx-hide.so        hides gbm_bo_create_with_modifiers2 from the
#                        vendor EGL's dlsym() probe so it keeps using its
#                        working compatibility path.
#   libzx-egl-guard.so   reports no EGL_BUFFER_AGE_EXT, which avoids the
#                        vendor buffer-age path that crashes Mutter.
#   libzx-gsk-fix.so     rewrites GSK's Rect/RoundedRect array types into
#                        structs; the vendor GLSL compiler rejects array
#                        return/parameter types.
#   libzx-exec-clean.so  strips the vendor env for child processes.
#   lib/dri/zx_vndri.so  the vendor DRI driver.
stdenv.mkDerivation {
  pname = "zhaoxin-gl-runtime";
  version = "21.00.91";

  dontUnpack = true;

  nativeBuildInputs = [ gcc ];

  buildPhase = ''
    runHook preBuild
    mkdir -p $out/lib/dri $out/share/glvnd/egl_vendor.d $out/bin

    gcc -O2 -fPIC -shared -Wl,-soname,libglapi.so.0 \
      -o $out/lib/libglapi.so.0 ${./src/glapi-compat.c} -ldl
    gcc -O2 -fPIC -shared -o $out/lib/libzx-hide.so \
      ${./src/hide-gbm-modifiers2.c} -ldl
    gcc -O2 -fPIC -shared -o $out/lib/libzx-egl-guard.so \
      ${./src/egl-guard.c} -ldl
    gcc -O2 -fPIC -shared -o $out/lib/libzx-gsk-fix.so \
      ${./src/zx-gsk-shader-fix.c} -ldl
    gcc -O2 -fPIC -shared -o $out/lib/libzx-exec-clean.so \
      ${./src/exec-clean.c} -ldl

    cp ${mesa21-gbm}/lib/libgbm.so.1.0.0 $out/lib/
    ln -s libgbm.so.1.0.0 $out/lib/libgbm.so.1
    ln -s libgbm.so.1 $out/lib/libgbm.so

    ln -s ${vendorGl}/lib/dri/zx_vndri.so $out/lib/dri/zx_vndri.so
    ln -s ${vendorGl}/lib/dri/zx_vndri.so $out/lib/dri/zx_dri.so

    cat > $out/share/glvnd/egl_vendor.d/10_zx.json <<EOF
    {
      "file_format_version": "1.0.0",
      "ICD": {
        "library_path": "${vendorGl}/lib/libEGL_zx.so.0"
      }
    }
    EOF

    cat > $out/bin/zhaoxin-gl-env <<EOF
    #!/bin/sh
    export LD_PRELOAD=$out/lib/libzx-gsk-fix.so:$out/lib/libzx-hide.so:$out/lib/libzx-egl-guard.so:$out/lib/libzx-exec-clean.so
    export LD_LIBRARY_PATH=$out/lib:${vendorGl}/lib''${LD_LIBRARY_PATH:+:\$LD_LIBRARY_PATH}
    export __EGL_VENDOR_LIBRARY_FILENAMES=$out/share/glvnd/egl_vendor.d/10_zx.json
    export LIBGL_DRIVERS_PATH=$out/lib/dri''${LIBGL_DRIVERS_PATH:+:\$LIBGL_DRIVERS_PATH}
    export MESA_LOADER_DRIVER_OVERRIDE=zx
    exec "\$@"
    EOF
    chmod +x $out/bin/zhaoxin-gl-env

    runHook postBuild
  '';

  meta = with lib; {
    description = "Zhaoxin C-960 vendor GL under glvnd/Wayland (shim runtime)";
    license = licenses.unfree;
    platforms = platforms.linux;
  };
}
