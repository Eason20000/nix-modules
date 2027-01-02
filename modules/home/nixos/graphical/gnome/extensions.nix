{
  lib,
  pkgs,
  config,
  ...
}:

let
  # Both extensions declare shell-version only through GNOME 50. Top Bar
  # Organizer's metadata-only fix is upstream MR !5 (tested on 51.1); App Grid
  # Wizard has only upstream issue #16, so verify it at runtime. Drop these
  # overrides once nixpkgs ships versions that include "51".
  allowGnome51 =
    pkg:
    pkg.overrideAttrs (old: {
      postPatch = (old.postPatch or "") + ''
        if ! grep -q '"51"' metadata.json; then
          substituteInPlace metadata.json \
            --replace-fail '"50"' '"50", "51"'
        fi
      '';
    });

  extensionsList = with pkgs.gnomeExtensions; [
    appindicator
    caffeine
    blur-my-shell
    dash-to-dock
    desktop-lyric
    removable-drive-menu
    clipboard-indicator
    system-monitor
    windownavigator
    power-off-options
    middle-click-to-close-in-overview
    keep-pinned-apps-in-appgrid
    native-window-placement
    (allowGnome51 app-grid-wizard)
    launch-new-instance
    alphabetical-app-grid
    just-perfection
    (allowGnome51 top-bar-organizer)
    rounded-window-corners-native
  ];

in
{
  programs.gnome-shell.extensions = map (extension: {
    package = extension;
  }) extensionsList;

  dconf.settings = {

    "org/gnome/shell/extensions/appindicator" = {
      icon-opacity = 255;
    };

    "org/gnome/shell/extensions/dash-to-dock" = {
      dash-max-icon-size = 64;
      show-trash = false;
      show-mounts = false;
      click-action = "focus-minimize-or-previews";
      scroll-action = "cycle-windows";
      require-pressure-to-show = false;
      intellihide = false;
      hide-delay = 0.0;
      show-delay = 0.0;
    };

    "org/gnome/shell/extensions/desktop-lyric" = {
      minimize = true;
      show-progress = true;
      online-lyrics = true;
      lyric-location = "${config.home.homeDirectory}/.lyrics";
      refresh-interval = lib.gvariant.mkUint32 20;
    };

    "org/gnome/shell/extensions/system-monitor" = {
      show-swap = false;
    };

    "org/gnome/shell/extensions/alphabetical-app-grid" = {
      folder-order-position = "start";
    };

    "org/gnome/shell/extensions/just-perfection" = {
      support-notifier-type = 0;
      clock-menu-position = 1;
      clock-menu-position-offset = 20;
      notification-banner-position = 2;
    };

    "org/gnome/shell/extensions/app-grid-wizard" = {
      enabled = true;
      show-quick-settings = false;
      folder-chrome-apps = false;
    };

    "org/gnome/shell/extensions/power-off-options" = {
      show-hybrid-sleep = true;
      show-settings = false;
    };

    "org/gnome/shell/extensions/rounded-window-corners-native" = {
      sharp-windows = true;
    };

    "org/gnome/shell/extensions/blur-my-shell/panel" = {
      override-background-dynamically = true;
    };

    "org/gnome/shell/extensions/top-bar-organizer" = {
      left-box-order = [
        "activities"
        "system-monitor@gnome-shell-extensions.gcampax.github.com"
        "desktop-lyric@tuberry"
      ];
      center-box-order = [ ];
      right-box-order = [
        "drive-menu"
        "clipboardIndicator"
        "keyboard"
        "screenRecording"
        "screenSharing"
        "dwellClick"
        "a11y"
        "quickSettings"
        "dateMenu"
      ];
    };

  };

}
