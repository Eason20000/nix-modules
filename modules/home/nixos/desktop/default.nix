{
  pkgs,
  osConfig,
  inputs,
  lib,
  ...
}:

{
  imports = lib.optionals (osConfig.my.nixos.desktop.type == "gnome") [ ./gnome ] ++ [
    ./obs.nix
    ./flatpak.nix
  ];

  home.packages = with pkgs; [
    firefox
    inputs.gamemaker-flake.packages.x86_64-linux.ide-lts-2026
    godotPackages_4_6.godot
    gimp3-with-plugins
    prismlauncher
    libreoffice
    wineWow64Packages.staging
    winetricks
    netease-cloud-music-gtk
    alsa-utils
    crosspipe
    waypipe
    xwayland-satellite
    moonlight-qt
    domino
    blender
    inputs.prelude.packages.x86_64-linux.default
    osu-lazer
  ];

  programs.lutris = {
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

  xdg.configFile = {
    "ibus/rime/ibus_rime.custom.yaml".text = ''
      patch:
        style:
          horizontal: true
    '';
    "ibus/rime/default.custom.yaml".text = ''
      patch:
        schema_list:
          - schema: rime_ice
    '';
  };

  my.home.impermanence.extraDirectories = [
    ".config/ibus/rime"
    ".mozilla"
    ".cache/mozilla"
    ".config/mozilla"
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

  dconf = {
    enable = true;
    settings = {
      "com/gitee/gmg137/NeteaseCloudMusicGtk4" = {
        music-rate = lib.gvariant.mkUint32 4;
        desktop-lyrics = true;
        exit-switch = true;
      };
    };
  };

}
