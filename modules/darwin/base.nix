{
  config,
  lib,
  pkgs,
  inputs,
  ...
}:

let
  cfg = config.my.darwin.base;

in
{
  options.my.darwin.base = {
    hostname = lib.mkOption { type = lib.types.str; };
    stateVersion = lib.mkOption { type = lib.types.int; };
  };

  config = {
    networking.hostName = cfg.hostname;
    system.stateVersion = cfg.stateVersion;
    system.configurationRevision = inputs.self.rev or inputs.self.dirtyRev or null;

    nix.settings = lib.mkMerge [
      (import ../../common/nix-substituters.nix)
      {
        experimental-features = [
          "nix-command"
          "flakes"
        ];
      }
    ];

    nixpkgs.hostPlatform = "aarch64-darwin";

    environment.systemPackages = with pkgs; [
      git
      home-manager
    ];

    fonts.packages = with pkgs; [
      nerd-fonts.fira-code
      noto-fonts
      noto-fonts-cjk-sans
      noto-fonts-cjk-serif
      noto-fonts-color-emoji
    ];

    environment.enableAllTerminfo = true;

    nixpkgs.config.allowUnfree = true;

  };

}
