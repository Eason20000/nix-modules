{ lib, pkgs, ... }:

{
  imports = [ ./extensions.nix ];

  programs.gnome-shell.enable = true;

  home.packages = with pkgs; [
    piper
    amberol
    kooha
    gnome-sound-recorder
  ];

  dconf.settings = {
    "org/gnome/mutter" = {
      experimental-features = [
        "scale-monitor-framebuffer"
        "kms-modifiers"
        "variable-refresh-rate"
        "xwayland-native-scaling"
      ];
      workspaces-only-on-primary = false;
    };

    "org/gnome/shell/app-switcher".current-workspace-only = true;

    "org/gnome/shell".always-show-log-out = true;
  };
}
