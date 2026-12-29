{ pkgs, ... }:

{
  home.packages = with pkgs; [
    alsa-utils
    amberol
    firefox
    gnome-sound-recorder
    kooha
    moonlight-qt
    piper
    waypipe
    xwayland-satellite
  ];
}
