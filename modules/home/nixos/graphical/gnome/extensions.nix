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

    # The six built-in pipelines mirror the schema defaults; the last one is
    # a custom strong-blur pipeline for the overview.
    "org/gnome/shell/extensions/blur-my-shell" = {
      pipelines = {
        pipeline_default = lib.gvariant.mkVariant {
          name = lib.gvariant.mkVariant "Default";
          effects = lib.gvariant.mkVariant [
            (lib.gvariant.mkVariant {
              type = lib.gvariant.mkVariant "dual_kawase_blur";
              id = lib.gvariant.mkVariant "effect_000000000000";
              params = lib.gvariant.mkVariant {
                unscaled_radius = lib.gvariant.mkVariant 30;
                brightness = lib.gvariant.mkVariant 0.6;
              };
            })
          ];
        };
        pipeline_default_light = lib.gvariant.mkVariant {
          name = lib.gvariant.mkVariant "Default (Light mode)";
          effects = lib.gvariant.mkVariant [
            (lib.gvariant.mkVariant {
              type = lib.gvariant.mkVariant "dual_kawase_blur";
              id = lib.gvariant.mkVariant "effect_default_light_blur";
              params = lib.gvariant.mkVariant {
                unscaled_radius = lib.gvariant.mkVariant 30;
                brightness = lib.gvariant.mkVariant 1;
              };
            })
            (lib.gvariant.mkVariant {
              type = lib.gvariant.mkVariant "color";
              id = lib.gvariant.mkVariant "effect_default_light_color";
              params = lib.gvariant.mkVariant {
                color = lib.gvariant.mkVariant (
                  lib.gvariant.mkTuple [
                    1.0
                    1.0
                    1.0
                    0.5
                  ]
                );
                blend_mode = lib.gvariant.mkVariant 3;
              };
            })
          ];
        };
        pipeline_liquid_glass = lib.gvariant.mkVariant {
          name = lib.gvariant.mkVariant "Liquid Glass";
          effects = lib.gvariant.mkVariant [
            (lib.gvariant.mkVariant {
              type = lib.gvariant.mkVariant "luminosity";
              id = lib.gvariant.mkVariant "effect_liquid_glass_luminosity";
              params = lib.gvariant.mkVariant {
                saturation_multiplicator = lib.gvariant.mkVariant 1.1;
              };
            })
            (lib.gvariant.mkVariant {
              type = lib.gvariant.mkVariant "refraction";
              id = lib.gvariant.mkVariant "effect_liquid_glass_refraction";
              params = lib.gvariant.mkVariant {
                tint = lib.gvariant.mkVariant 0;
              };
            })
            (lib.gvariant.mkVariant {
              type = lib.gvariant.mkVariant "noise";
              id = lib.gvariant.mkVariant "effect_liquid_glass_noise";
              params = lib.gvariant.mkVariant {
                noise = lib.gvariant.mkVariant 0.1;
              };
            })
          ];
        };
        pipeline_vapor_glass = lib.gvariant.mkVariant {
          name = lib.gvariant.mkVariant "Vapor Glass";
          effects = lib.gvariant.mkVariant [
            (lib.gvariant.mkVariant {
              type = lib.gvariant.mkVariant "luminosity";
              id = lib.gvariant.mkVariant "effect_vapor_glass_luminosity";
              params = lib.gvariant.mkVariant {
                saturation_multiplicator = lib.gvariant.mkVariant 1.1;
              };
            })
            (lib.gvariant.mkVariant {
              type = lib.gvariant.mkVariant "wave";
              id = lib.gvariant.mkVariant "effect_vapor_glass_wave";
            })
            (lib.gvariant.mkVariant {
              type = lib.gvariant.mkVariant "refraction";
              id = lib.gvariant.mkVariant "effect_vapor_glass_refraction";
              params = lib.gvariant.mkVariant {
                tint = lib.gvariant.mkVariant 0;
              };
            })
            (lib.gvariant.mkVariant {
              type = lib.gvariant.mkVariant "noise";
              id = lib.gvariant.mkVariant "effect_vapor_glass_noise";
              params = lib.gvariant.mkVariant {
                noise = lib.gvariant.mkVariant 0.1;
              };
            })
          ];
        };
        pipeline_classic_light_background = lib.gvariant.mkVariant {
          name = lib.gvariant.mkVariant "Classic Light Background";
          effects = lib.gvariant.mkVariant [
            (lib.gvariant.mkVariant {
              type = lib.gvariant.mkVariant "dual_kawase_blur";
              id = lib.gvariant.mkVariant "effect_classic_light_blur";
              params = lib.gvariant.mkVariant {
                unscaled_radius = lib.gvariant.mkVariant 30;
                brightness = lib.gvariant.mkVariant 0.6;
              };
            })
            (lib.gvariant.mkVariant {
              type = lib.gvariant.mkVariant "color";
              id = lib.gvariant.mkVariant "effect_classic_light_color";
              params = lib.gvariant.mkVariant {
                color = lib.gvariant.mkVariant (
                  lib.gvariant.mkTuple [
                    1.0
                    1.0
                    1.0
                    0.25
                  ]
                );
                blend_mode = lib.gvariant.mkVariant 17;
              };
            })
          ];
        };
        pipeline_classic_dark_background = lib.gvariant.mkVariant {
          name = lib.gvariant.mkVariant "Classic Dark Background";
          effects = lib.gvariant.mkVariant [
            (lib.gvariant.mkVariant {
              type = lib.gvariant.mkVariant "dual_kawase_blur";
              id = lib.gvariant.mkVariant "effect_classic_dark_blur";
              params = lib.gvariant.mkVariant {
                unscaled_radius = lib.gvariant.mkVariant 30;
                brightness = lib.gvariant.mkVariant 0.6;
              };
            })
            (lib.gvariant.mkVariant {
              type = lib.gvariant.mkVariant "color";
              id = lib.gvariant.mkVariant "effect_classic_dark_color";
              params = lib.gvariant.mkVariant {
                color = lib.gvariant.mkVariant (
                  lib.gvariant.mkTuple [
                    0.4
                    0.4
                    0.4
                    0.35
                  ]
                );
                blend_mode = lib.gvariant.mkVariant 17;
              };
            })
          ];
        };
        "pipeline_b3f96c26-d687-4e90-bc6d-3f13d9176524" = lib.gvariant.mkVariant {
          name = lib.gvariant.mkVariant "Wallpaper";
          effects = lib.gvariant.mkVariant [
            (lib.gvariant.mkVariant {
              type = lib.gvariant.mkVariant "dual_kawase_blur";
              id = lib.gvariant.mkVariant "effect_4c164764-752a-4bd3-9abb-af29934cf64c";
              params = lib.gvariant.mkVariant {
                unscaled_radius = lib.gvariant.mkVariant 100;
                brightness = lib.gvariant.mkVariant 0.4;
              };
            })
          ];
        };
      };
    };

    "org/gnome/shell/extensions/blur-my-shell/overview" = {
      pipeline = "pipeline_b3f96c26-d687-4e90-bc6d-3f13d9176524";
    };

    "org/gnome/shell/extensions/blur-my-shell/dash-to-dock" = {
      static-blur = false;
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
