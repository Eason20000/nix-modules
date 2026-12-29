{
  pkgs,
  lib,
  config,
  ...
}:

let
  cfg = config.my.nixos.kmscon;

  font-size = builtins.floor (11.0 / 72 * cfg.dpi + 0.5);

in
{
  options.my.nixos.kmscon = {
    enable = lib.mkEnableOption "" // {
      default = true;
    };
    dpi = lib.mkOption {
      type = lib.types.int;
      default = 96;
    };
  };

  config = lib.mkIf cfg.enable {
    # kmscon 10 falls back per glyph through fontconfig, but only to fonts
    # that are installed. Desktop hosts get the CJK font from
    # my.nixos.graphical; kmscon hosts without a desktop need it here, otherwise
    # CJK text on the console renders as boxes.
    fonts.packages = [
      pkgs.nerd-fonts.adwaita-mono
      pkgs.noto-fonts-cjk-sans
    ];

    services.kmscon = {
      enable = true;
      config = {
        term = "xterm-direct";
        font-name = "AdwaitaMono Nerd Font";
        font-size = font-size;
        hwaccel = lib.mkDefault config.hardware.graphics.enable;
        palette = "custom";
        palette-black = "36,31,49";
        palette-red = "192,28,40";
        palette-green = "46,194,126";
        palette-yellow = "245,194,17";
        palette-blue = "30,120,228";
        palette-magenta = "152,65,187";
        palette-cyan = "10,185,220";
        palette-light-grey = "192,191,188";
        palette-dark-grey = "94,92,100";
        palette-light-red = "237,51,59";
        palette-light-green = "87,227,137";
        palette-light-yellow = "248,228,92";
        palette-light-blue = "81,161,255";
        palette-light-magenta = "192,97,203";
        palette-light-cyan = "79,210,253";
        palette-white = "246,245,244";
        # Match GNOME Console (kgx) 51 default dark livery foreground.
        palette-foreground = "255,255,255";
        palette-background = "28,28,31";
        xkb-options = "caps:ctrl_shifted_capslock";
        xkb-repeat-delay = 250;
        xkb-repeat-rate = 32;
        multi-monitor = "largest";
        dpms-timeout = 300;
      };
    };

  };

}
