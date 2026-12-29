{ pkgs, ... }:

{
  # Applications that work in every shell/type and both desktop and mobile
  # forms.  Keep desktop-only heavy bundles in workstation.nix and GNOME
  # Shell/extension packages in gnome/.
  home.packages = with pkgs; [
    alacritty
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
