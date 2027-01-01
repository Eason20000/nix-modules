{
  lib,
  osConfig,
  pkgs,
  ...
}:

let
  wallpaper = import ../../wallpaper.nix { inherit pkgs; };
  graphical = osConfig.my.nixos.graphical;
  inputMethodSource =
    if graphical.type == "phosh" then
      lib.gvariant.mkTuple [
        "ibus"
        "rime:cn"
      ]
    else
      lib.gvariant.mkTuple [
        "ibus"
        "rime"
      ];
in
{
  home.file.".face" = lib.mkIf (graphical.avatar != null) {
    source = graphical.avatar;
  };

  dconf.settings = {
    "org/gnome/desktop/a11y".always-show-universal-access-status = true;

    "org/gnome/desktop/background" = {
      picture-uri = "file://${wallpaper}";
      picture-uri-dark = "file://${wallpaper}";
    };

    "org/gnome/desktop/input-sources" = {
      per-window = true;
      sources = [
        (lib.gvariant.mkTuple [
          "xkb"
          "us"
        ])
        inputMethodSource
      ];
      xkb-options = [ "caps:ctrl_shifted_capslock" ];
    };

    "org/gnome/desktop/media-handling" = {
      automount = false;
      automount-open = false;
    };

    "org/gnome/desktop/peripherals/keyboard" = {
      delay = lib.gvariant.mkUint32 250;
      repeat-interval = lib.gvariant.mkUint32 32;
    };

    "org/gnome/desktop/peripherals/mouse".accel-profile = "flat";

    "org/gnome/desktop/peripherals/touchpad" = {
      accel-profile = "flat";
      speed = 0.6;
    };

    "org/gnome/desktop/interface" = {
      show-battery-percentage = true;
      accent-color = "orange";
      gtk-theme = "adw-gtk3-dark";
      color-scheme = "prefer-dark";
      document-font-name = "Sans 11";
      font-name = "Sans 11";
      monospace-font-name = "Monospace 11";
    }
    // lib.optionalAttrs (graphical.type == "phosh") {
      clock-show-date = false;
      clock-show-weekday = false;
    };

    "org/gnome/desktop/wm/preferences" = {
      button-layout = "appmenu:minimize,maximize,close";
      resize-with-right-button = true;
      titlebar-font = "Sans Bold 11";
    };

    "org/gnome/settings-daemon/plugins/color" = {
      night-light-enabled = true;
      night-light-schedule-automatic = true;
      night-light-temperature = lib.gvariant.mkUint32 3700;
    };

    "org/gnome/settings-daemon/plugins/housekeeping".donation-reminder-enabled = false;

    "org/gnome/system/location".enabled = true;

    "org/gnome/nautilus/list-view" = {
      default-visible-columns = [
        "name"
        "size"
        "date_modified"
      ];
      use-tree-view = true;
    };

    "org/gnome/nautilus/preferences" = {
      default-folder-viewer = "list-view";
      show-create-link = true;
      show-delete-permanently = true;
    };

    "org/gnome/TextEditor" = {
      discover-settings = false;
      highlight-current-line = true;
      indent-style = "space";
      restore-session = false;
      show-line-numbers = true;
      show-map = graphical.form != "mobile";
      show-right-margin = true;
      tab-width = lib.gvariant.mkUint32 2;
    };

    "org/gnome/file-roller/ui".view-sidebar = true;
  };
}
