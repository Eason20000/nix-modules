{
  lib,
  pkgs,
  my,
  osConfig,
  ...
}:

{
  home.file = lib.mkIf (my.lib.darwinOn osConfig "graphical") {
    "Pictures/wallpaper".source = import ../wallpaper.nix { inherit pkgs; };
  };

}
