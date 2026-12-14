# Strata inference engine (release tarballs, patched for NixOS).
#
# Only the Qwen4 q4_lite HIP engine and the control/Terminal bundle are
# packaged. The official `.strata` model packs need AVX-512 VNNI/VBMI on the
# CPU expert path (Zen 4+), so the module feeds the engine Unsloth i-quant
# GGUFs instead; those are prepared at runtime by strata-qwen4-prepare.
#
# The prebuilt binaries expect /lib64/ld-linux-x86-64.so.2 and carry no
# libstdc++/libgcc (they assume a host ROCm/userland), so every ELF gets the
# nixpkgs loader and an rpath that keeps `$ORIGIN` (the ROCm libs sit beside
# the engine binary). libstdc++/libgcc are symlinked next to the engine so the
# rpath's `$ORIGIN` resolves them for the `libamd_comgr` dlopen as well.
{
  lib,
  stdenv,
  fetchurl,
  patchelf,
  glibc,
  gcc,
  zlib,
}:

let
  control = fetchurl {
    url = "https://github.com/Niko1221/Strata/releases/download/v0.2.30/strata-control-0.1.79-linux-x86_64.tar.gz";
    hash = "sha256-9kcS0vmY4rvCJNeVju/3POiZISbQDsmmTUOl2otCSZc=";
  };

  q4lite = fetchurl {
    url = "https://github.com/Niko1221/Strata/releases/download/v0.2.30/strata-q4-lite-0.1.79-linux-x86_64-hip-rx7900.tar.gz";
    hash = "sha256-+HNU/OhnNN4JFGdfEB+ayE+Ak4/1dRgnfB2Q4dSfLiM=";
  };

  ldso = "${glibc}/lib64/ld-linux-x86-64.so.2";
  gccLib = gcc.cc.lib;
in
stdenv.mkDerivation {
  pname = "strata";
  version = "0.2.30";

  srcs = [
    control
    q4lite
  ];
  dontConfigure = true;
  dontBuild = true;
  dontFixup = true;
  nativeBuildInputs = [ patchelf ];

  unpackPhase = ''
    runHook preUnpack
    mkdir -p control engine/qwen4
    tar -xzf ${control} -C control
    tar -xzf ${q4lite} -C engine/qwen4
    runHook postUnpack
  '';

  installPhase = ''
    runHook preInstall
    mkdir -p $out/bin $out/share/strata
    mv control engine $out/

    # Bundled CPython: fix the interpreter and add glibc/gcc to the rpath.
    patchelf --set-interpreter ${ldso} \
      --set-rpath '$ORIGIN/../lib:${glibc}/lib:${gccLib}/lib' \
      $out/control/python/bin/python3.12

    # Engine ELFs: executables get the loader; every ELF keeps $ORIGIN so the
    # ROCm libraries that ship next to the binary are found.
    for f in $out/engine/qwen4/*; do
      [ -f "$f" ] || continue
      if patchelf --print-interpreter "$f" >/dev/null 2>&1; then
        patchelf --set-interpreter ${ldso} \
          --set-rpath '$ORIGIN:${glibc}/lib:${gccLib}/lib' "$f"
      elif patchelf --print-needed "$f" >/dev/null 2>&1; then
        patchelf --set-rpath '$ORIGIN:${glibc}/lib:${gccLib}/lib' "$f" || true
      fi
    done

    # The engine tarball omits libstdc++/libgcc; libamd_comgr dlopens them.
    ln -s ${gccLib}/lib/libstdc++.so.6 $out/engine/qwen4/libstdc++.so.6
    ln -s ${gccLib}/lib/libgcc_s.so.1 $out/engine/qwen4/libgcc_s.so.1

    # numpy's C extensions want libz; give every invocation the search path.
    cat > $out/bin/strata-python <<WRAP
    #!${stdenv.shell}
    export LD_LIBRARY_PATH="${zlib}/lib:${glibc}/lib:${gccLib}/lib:$out/control/python/lib:$out/engine/qwen4''${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"
    exec "$out/control/python/bin/python3.12" "\$@"
    WRAP
    chmod +x $out/bin/strata-python

    cp ${./strata-qwen4-profile.py} $out/share/strata/qwen4-profile.py
    runHook postInstall
  '';

  meta = {
    description = "Strata MoE inference engine (Qwen4 q4_lite HIP) and control bundle";
    homepage = "https://github.com/Niko1221/Strata";
    license = lib.licenses.mit;
    platforms = [ "x86_64-linux" ];
    mainProgram = "strata-python";
  };
}
