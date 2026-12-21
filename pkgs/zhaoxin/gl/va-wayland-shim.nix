{
  lib,
  stdenv,
  libva,
}:

# Redirect mpv's Wayland VA-API display probe to the vendor DRM display.
# mpv 0.42's hwdec_vaapi only tries vaGetDisplayDRM() when the GPU context
# provides drm_params_v2 (X11/DRM), not on Wayland, so the Zhaoxin vendor
# driver is never reached under a Wayland compositor without this shim.
stdenv.mkDerivation {
  pname = "zhaoxin-va-wayland-shim";
  version = "0.1.0";
  src = ./src/va-wayland-shim.c;

  dontUnpack = true;
  buildInputs = [ libva ];
  buildPhase = ''
    runHook preBuild
    $CC -shared -fPIC -O2 -I${libva.dev}/include $src \
      -o va-wayland-shim.so -ldl
    runHook postBuild
  '';
  installPhase = ''
    runHook preInstall
    install -Dm755 va-wayland-shim.so $out/lib/va-wayland-shim.so
    runHook postInstall
  '';

  meta = {
    description = "Redirect mpv's Wayland VA-API display probe to Zhaoxin DRM";
    platforms = lib.platforms.linux;
    license = lib.licenses.mit;
  };
}
