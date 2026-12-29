{
  lib,
  osConfig,
  ...
}:

let
  graphical = osConfig.my.nixos.graphical;
in
{
  imports = [
    ./alacritty.nix
    ./applications.nix
    ./common.nix
    ./flatpak.nix
    ./ghostty.nix
    ./settings.nix
    ./theme.nix
  ]
  ++ lib.optional (graphical.type == "gnome") ./gnome
  ++ lib.optional (graphical.form == "desktop") ./workstation.nix
  ++ lib.optional (graphical.type != "phosh") ./ibus-rime.nix
  ++ lib.optional (graphical.type == "phosh") ./phosh.nix
  ++ lib.optional (graphical.type == "denial" && graphical.form == "mobile") ./denial.nix;
}
