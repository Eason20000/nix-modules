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

  # blur-my-shell's `pipelines` key is a{sa{sv}}, which the home-manager
  # gvariant constructors cannot build from a plain attrset (mkValue returns
  # null for dicts). Render the GVariant text directly instead: entries as
  # {'key', {...}} tuples in an @a{sa{sv}} array, inner dicts in sugar form,
  # each leaf value a lib.gvariant.mkVariant. Verified to parse as a{sa{sv}}
  # with GLib.Variant.parse.
  blurPipelines = {
    pipeline_default = {
      name = "Default";
      effects = [
        {
          type = "dual_kawase_blur";
          id = "effect_000000000000";
          params = {
            unscaled_radius = 30;
            brightness = 0.6;
          };
        }
      ];
    };
    pipeline_default_light = {
      name = "Default (Light mode)";
      effects = [
        {
          type = "dual_kawase_blur";
          id = "effect_default_light_blur";
          params = {
            unscaled_radius = 30;
            brightness = 1;
          };
        }
        {
          type = "color";
          id = "effect_default_light_color";
          params = {
            color = [
              1.0
              1.0
              1.0
              0.5
            ];
            blend_mode = 3;
          };
        }
      ];
    };
    pipeline_liquid_glass = {
      name = "Liquid Glass";
      effects = [
        {
          type = "luminosity";
          id = "effect_liquid_glass_luminosity";
          params = {
            saturation_multiplicator = 1.1;
          };
        }
        {
          type = "refraction";
          id = "effect_liquid_glass_refraction";
          params = {
            tint = 0;
          };
        }
        {
          type = "noise";
          id = "effect_liquid_glass_noise";
          params = {
            noise = 0.1;
          };
        }
      ];
    };
    pipeline_vapor_glass = {
      name = "Vapor Glass";
      effects = [
        {
          type = "luminosity";
          id = "effect_vapor_glass_luminosity";
          params = {
            saturation_multiplicator = 1.1;
          };
        }
        {
          type = "wave";
          id = "effect_vapor_glass_wave";
        }
        {
          type = "refraction";
          id = "effect_vapor_glass_refraction";
          params = {
            tint = 0;
          };
        }
        {
          type = "noise";
          id = "effect_vapor_glass_noise";
          params = {
            noise = 0.1;
          };
        }
      ];
    };
    pipeline_classic_light_background = {
      name = "Classic Light Background";
      effects = [
        {
          type = "dual_kawase_blur";
          id = "effect_classic_light_blur";
          params = {
            unscaled_radius = 30;
            brightness = 0.6;
          };
        }
        {
          type = "color";
          id = "effect_classic_light_color";
          params = {
            color = [
              1.0
              1.0
              1.0
              0.25
            ];
            blend_mode = 17;
          };
        }
      ];
    };
    pipeline_classic_dark_background = {
      name = "Classic Dark Background";
      effects = [
        {
          type = "dual_kawase_blur";
          id = "effect_classic_dark_blur";
          params = {
            unscaled_radius = 30;
            brightness = 0.6;
          };
        }
        {
          type = "color";
          id = "effect_classic_dark_color";
          params = {
            color = [
              0.4
              0.4
              0.4
              0.35
            ];
            blend_mode = 17;
          };
        }
      ];
    };
    "pipeline_b3f96c26-d687-4e90-bc6d-3f13d9176524" = {
      name = "Wallpaper";
      effects = [
        {
          type = "dual_kawase_blur";
          id = "effect_4c164764-752a-4bd3-9abb-af29934cf64c";
          params = {
            unscaled_radius = 100;
            brightness = 0.4;
          };
        }
      ];
    };
  };

  blurVariant =
    v:
    toString (
      lib.gvariant.mkVariant (
        if builtins.isInt v then
          lib.gvariant.mkInt32 v
        else if builtins.isFloat v then
          lib.gvariant.mkDouble v
        else
          v
      )
    );
  blurParamValue =
    v:
    if builtins.isList v then
      "@v <(" + lib.concatMapStringsSep ", " toString v + ")>"
    else
      blurVariant v;
  blurDict = entries: "{" + lib.concatMapStringsSep ", " (e: "'${e.name}': ${e.value}") entries + "}";
  blurEffect =
    e:
    blurDict (
      [
        {
          name = "type";
          value = blurVariant e.type;
        }
        {
          name = "id";
          value = blurVariant e.id;
        }
      ]
      ++ lib.optional (e ? params) {
        name = "params";
        value =
          "@v <"
          + blurDict (
            map (k: {
              name = k;
              value = blurParamValue e.params.${k};
            }) (lib.attrNames e.params)
          )
          + ">";
      }
    );
  blurPipeline =
    p:
    blurDict [
      {
        name = "name";
        value = blurVariant p.name;
      }
      {
        name = "effects";
        # Effects elements must be variants (<{...}>), not bare dicts: the
        # extension calls deep_unpack() on each element and rejects the whole
        # pipelines setting (falling back to schema defaults) otherwise.
        value =
          "@v <["
          + lib.concatMapStringsSep ", " (e: "<" + blurEffect e + ">") p.effects
          + "]>"
      }
    ];
  blurPipelinesValue = {
    _type = "gvariant";
    type = "a{sa{sv}}";
    value = map (key: {
      _type = "gvariant";
      type = "{sa{sv}}";
      value = [
        key
        (blurPipeline blurPipelines.${key})
      ];
      __toString = self: "{'${builtins.head self.value}', ${builtins.elemAt self.value 1}}";
    }) (lib.attrNames blurPipelines);
    __toString = self: "@a{sa{sv}} [" + lib.concatMapStringsSep ", " toString self.value + "]";
  };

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
    # a custom strong-blur pipeline for the overview. See blurPipelinesValue.
    "org/gnome/shell/extensions/blur-my-shell" = {
      pipelines = blurPipelinesValue;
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
