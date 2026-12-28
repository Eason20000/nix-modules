{ lib, ... }:

{
  imports = [ ./system-defaults.nix ];

  options.my.darwin.graphical = {
    enable = lib.mkEnableOption "";
  };
}
