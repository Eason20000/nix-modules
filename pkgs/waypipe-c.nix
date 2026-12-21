{
  lib,
  stdenv,
  meson,
  ninja,
  pkg-config,
  python3,
  libgbm,
  libdrm,
  lz4,
  zstd,
  ffmpeg_8,
  libva,
  wayland,
  wayland-scanner,
  waypipe,
}:

# The C implementation of waypipe (waypipe-c) from the same source tree as
# nixpkgs' Rust waypipe. Only the C implementation supports VA-API video
# encoding/decoding; the Rust port is Vulkan Video only. Build the shared
# source once with meson, Rust disabled.
stdenv.mkDerivation {
  pname = "waypipe-c";
  version = waypipe.version;
  src = waypipe.src;

  strictDeps = true;
  nativeBuildInputs = [
    meson
    ninja
    pkg-config
    python3
    wayland-scanner.dev
  ];
  buildInputs = [
    libgbm
    libdrm
    lz4
    zstd
    # FFmpeg 9 dropped AVVulkanDeviceContext fields waypipe 0.11 still uses.
    ffmpeg_8
    libva
    wayland
    wayland-scanner
  ];

  mesonFlags = [
    "-Dbuild_c=true"
    "-Dbuild_rs=false"
    "-Dwith_video=enabled"
    "-Dwith_vaapi=enabled"
    "-Dwith_dmabuf=enabled"
    "-Dwith_lz4=enabled"
    "-Dwith_zstd=enabled"
    "-Dtests=false"
    "-Dman-pages=disabled"
  ];

  meta = {
    description = "Waypipe C implementation with VA-API and dmabuf video support";
    homepage = "https://mstoeckl.com/notes/gsoc/blog.html";
    license = lib.licenses.mit;
    platforms = lib.platforms.linux;
    mainProgram = "waypipe-c";
  };
}
