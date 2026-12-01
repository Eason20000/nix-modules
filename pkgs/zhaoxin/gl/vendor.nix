{
  lib,
  stdenv,
  debSrc,
  dpkg,
  autoPatchelfHook,
  libdrm,
  libgbm,
  wayland,
  expat,
  udev,
  libx11,
  libxau,
  libxcb,
  libxdmcp,
  libxext,
  libxfixes,
  libxrandr,
  libxrender,
  libxshmfence,
  libxxf86vm,
  libglvnd,
}:

stdenv.mkDerivation {
  pname = "zhaoxin-gl-vendor";
  version = "21.00.91";

  src = debSrc;

  nativeBuildInputs = [
    dpkg
    autoPatchelfHook
  ];
  buildInputs = [
    libdrm
    libgbm
    wayland
    expat
    udev
    libx11
    libxau
    libxcb
    libxdmcp
    libxext
    libxfixes
    libxrandr
    libxrender
    libxshmfence
    libxxf86vm
    libglvnd
    stdenv.cc.cc.lib
  ];

  dontBuild = true;
  dontStrip = true;

  unpackPhase = ''
    dpkg -x $src .
  '';

  installPhase = ''
    mkdir -p $out
    cp -a usr/lib/x86_64-linux-gnu/. $out/lib/
    cp -a usr/lib/xorg $out/lib/
    cp -a usr/share/. $out/share/

    for l in libEGL_zx libGLX_zx libglapi_zx libkeinterface_zx; do
      ln -sfn "$l.so.0.0.0" "$out/lib/$l.so.0"
      ln -sfn "$l.so.0" "$out/lib/$l.so"
    done

    mkdir -p $out/share/glvnd/egl_vendor.d
    cat > $out/share/glvnd/egl_vendor.d/10_zx.json <<EOF
    {
      "file_format_version": "1.0.0",
      "ICD": {
        "library_path": "$out/lib/libEGL_zx.so.0"
      }
    }
    EOF
  '';

  preFixup = ''
    addAutoPatchelfSearchPath "$out/lib"
  '';

  meta = {
    description = "Zhaoxin C-960 vendor EGL/GLX/GBM stack";
    platforms = [ "x86_64-linux" ];
    license = lib.licenses.unfree;
  };
}
