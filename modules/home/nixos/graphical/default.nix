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
    ./common.nix
    ./ghostty.nix
    ./ime.nix
    ./settings.nix
    ./theme.nix
  ]
  ++ lib.optional (graphical.type == "gnome") ./gnome
  ++ lib.optional (graphical.form == "desktop") ./workstation.nix
  ++ lib.optional (graphical.form == "desktop") ./flatpak.nix
  ++ lib.optional (graphical.type == "phosh") ./phosh.nix
  ++ lib.optional (graphical.type == "denial" && graphical.form == "mobile") ./denial.nix;
}
