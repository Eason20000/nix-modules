{
  lib,
  stdenv,
  fetchurl,
  meson,
  ninja,
  pkg-config,
  python312,
  python3Packages,
  bison,
  flex,
  libdrm,
  wayland,
  expat,
  zlib,
  cmake,
  llvmPackages,
  patchelf,
}:

# Minimal libgbm from Mesa 21.0.1, built against current nixpkgs.
#
# The vendor libEGL_zx is a Mesa 21 fork and casts the gbm_device to
# "struct gbm_dri_device" to read driver_name.  Mesa >= 23 changed that
# layout, so the vendor EGL crashes on a current libgbm.  We only need
# GBM, so disable every other Mesa component.
let
  # Mesa's build scripts need mako/ply in the same interpreter meson uses.
  python = python312.withPackages (
    ps: with ps; [
      mako
      ply
      setuptools
    ]
  );
in
stdenv.mkDerivation {
  pname = "mesa21-gbm";
  version = "21.0.1";

  src = fetchurl {
    url = "https://archive.mesa3d.org/mesa-21.0.1.tar.xz";
    sha256 = "sha256-N5/JhEWTlPKrLYQEnv3DplmGncEyjOcu8FmFBmEXErs=";
  };

  nativeBuildInputs = [
    meson
    ninja
    pkg-config
    patchelf
    bison
    flex
    python
    cmake
  ];

  buildInputs = [
    libdrm
    wayland
    expat
    zlib
    llvmPackages.clang
    llvmPackages.llvm
  ];

  mesonFlags = [
    "-Dgbm=enabled"
    "-Dplatforms="
    "-Dgallium-drivers="
    "-Ddri-drivers=i965"
    "-Dvulkan-drivers="
    "-Dglx=disabled"
    "-Dopengl=false"
    "-Dgles1=disabled"
    "-Dgles2=disabled"
    "-Dllvm=disabled"
    "-Dglvnd=false"
    "-Ddri3=false"
    "-Dosmesa=false"
    "-Dtools="
    "-Dmicrosoft-clc=disabled"
  ];

  # glibc 2.44 (C23) declares call_once() in <stdlib.h>, which clashes
  # with Mesa 21's C11 threads shim. Rename the shim and all users.
  postPatch = ''
        grep -rl --include='*.c' --include='*.h' -E '\b(call_once|once_flag)\b' . \
          | xargs sed -i -E 's/\bcall_once\b/mtx_call_once/g; s/\bonce_flag\b/mtx_once_flag/g'

        # Mutter 51 links against GBM entry points added after Mesa 21.
        # Add them without touching struct gbm_device, so the vendor EGL's
        # compiled-in gbm_dri_device offsets stay valid.
        cat >> src/gbm/main/gbm.c <<'PATCH_EOF'

    GBM_EXPORT struct gbm_bo *
    gbm_bo_create_with_modifiers2(struct gbm_device *gbm,
                                  uint32_t width, uint32_t height,
                                  uint32_t format,
                                  const uint64_t *modifiers,
                                  const unsigned int count,
                                  uint32_t flags);

    GBM_EXPORT struct gbm_bo *
    gbm_bo_create_with_modifiers2(struct gbm_device *gbm,
                                  uint32_t width, uint32_t height,
                                  uint32_t format,
                                  const uint64_t *modifiers,
                                  const unsigned int count,
                                  uint32_t flags)
    {
       (void)flags;
       return gbm_bo_create_with_modifiers(gbm, width, height, format,
                                           modifiers, count);
    }

    GBM_EXPORT int
    gbm_bo_get_fd_for_plane(struct gbm_bo *bo, int plane);

    GBM_EXPORT int
    gbm_bo_get_fd_for_plane(struct gbm_bo *bo, int plane)
    {
       if (plane < 0 || plane >= gbm_bo_get_plane_count(bo)) {
          errno = EINVAL;
          return -1;
       }
       /* Mesa 21 exports one fd per BO; all planes share it. */
       return gbm_bo_get_fd(bo);
    }
    PATCH_EOF
  '';

  # Only build the libgbm target; the classic DRI megadriver and the rest
  # of Mesa are irrelevant here and fail against modern glibc/glapi.
  buildPhase = ''
    runHook preBuild
    ninja src/gbm/libgbm.so.1.0.0
    runHook postBuild
  '';

  # Only libgbm.so is interesting here.
  installPhase = ''
    runHook preInstall
    mkdir -p $out/lib
    cp src/gbm/libgbm.so.1.0.0 $out/lib/
    # Keep RUNPATH for libdrm/wayland/expat, but drop the Mesa 21 glibc
    # (loading a second libc in the same process breaks everything).
    rp=$(patchelf --print-rpath $out/lib/libgbm.so.1.0.0 \
         | tr ':' '\n' | grep -v '/glibc' | paste -sd: -)
    patchelf --set-rpath "$rp" $out/lib/libgbm.so.1.0.0
    ln -sfn libgbm.so.1.0.0 $out/lib/libgbm.so.1
    ln -sfn libgbm.so.1 $out/lib/libgbm.so
    runHook postInstall
  '';

  meta = with lib; {
    description = "Mesa 21.0.1 libgbm for the Zhaoxin vendor EGL stack";
    license = licenses.mit;
    platforms = platforms.linux;
  };
}
