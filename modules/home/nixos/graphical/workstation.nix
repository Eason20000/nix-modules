{
  pkgs,
  inputs,
  lib,
  ...
}:

{
  home.packages =
    with pkgs;
    [
      firefox
      godotPackages_4_6.godot
      gimp3-with-plugins
      prismlauncher
      libreoffice
      alsa-utils
      crosspipe
      waypipe
      xwayland-satellite
      moonlight-qt
      blender
    ]
    ++ lib.optionals stdenv.hostPlatform.isx86_64 (
      with pkgs;
      [
        inputs.gamemaker-flake.packages.x86_64-linux.ide-lts-2026
        wineWow64Packages.staging
        winetricks
        netease-cloud-music-gtk
        domino
        inputs.prelude.packages.x86_64-linux.default
        osu-lazer
      ]
    );

  programs.lutris = lib.mkIf pkgs.stdenv.hostPlatform.isx86_64 {
    enable = true;
    extraPackages = with pkgs; [
      mangohud
      winetricks
      gamescope
    ];
    protonPackages = with pkgs; [
      proton-ge-bin
      dwproton-bin
    ];
    winePackages = [ pkgs.wineWow64Packages.full ];
  };

  programs.obs-studio = {
    enable = true;
    plugins = with pkgs.obs-studio-plugins; [
      obs-vaapi
      obs-move-transition
    ];
  };

  my.home.impermanence.extraDirectories = [
    ".mozilla"
    ".cache/mozilla"
    ".config/mozilla"
    ".config/obs-studio"
    ".local/share/PrismLauncher"
    ".wine"
    ".local/share/wineprefixes"
    ".cache/netease-cloud-music-gtk4"
    ".local/share/GameMakerStudio2-LTS2026"
    ".config/GameMakerStudio2-LTS2026"
    ".local/share/netease-cloud-music-gtk4"
    ".local/share/lutris"
    ".local/share/umu"
    ".config/lutris"
    "Games"
    ".config/Moonlight Game Streaming Project"
    ".config/domino"
    ".cache/mkWindowsApp"
  ];

  dconf.settings = {
    "com/gitee/gmg137/NeteaseCloudMusicGtk4" = {
      music-rate = lib.gvariant.mkUint32 4;
      desktop-lyrics = true;
      exit-switch = true;
    };
  };
}
