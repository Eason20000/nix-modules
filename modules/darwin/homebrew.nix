{
  config,
  lib,
  inputs,
  ...
}:

let
  cfg = config.my.darwin.homebrew;

in
{
  imports = [ inputs.nix-homebrew.darwinModules.nix-homebrew ];

  options.my.darwin.homebrew = {
    enable = lib.mkEnableOption "" // {
      default = true;
    };
    user = lib.mkOption {
      type = lib.types.str;
      default = if (config.system.primaryUser or null) != null then config.system.primaryUser else "";
      description = "Homebrew/nix-homebrew user; defaults to system.primaryUser when set.";
    };
  };

  config = lib.mkMerge [
    (lib.mkIf cfg.enable {
      nix-homebrew = {
        enable = true;
        enableRosetta = true;
        user = cfg.user;
        taps = {
          "homebrew/homebrew-core" = inputs.homebrew-core;
          "homebrew/homebrew-cask" = inputs.homebrew-cask;
        };
        mutableTaps = false;
      };

      homebrew.taps = builtins.attrNames config.nix-homebrew.taps;
      homebrew.enable = true;
      homebrew.onActivation.cleanup = "zap";
    })

    (lib.mkIf (cfg.enable && config.my.darwin.graphical.enable) {
      homebrew.casks = [
        "blackhole-2ch"
        "neteasemusic"
        "xquartz"
        "linearmouse"
        "hiddenbar"
        "keepingyouawake"
        "gimp"

        "qq"
        "wechat"
        "obs"
      ];
    })
  ];
}
