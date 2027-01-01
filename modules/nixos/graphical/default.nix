{
  config,
  lib,
  pkgs,
  ...
}:

let
  cfg = config.my.nixos.graphical;
  desktop = cfg.form == "desktop";
in
{
  imports = [
    ./denial.nix
    ./gnome.nix
    ./phosh.nix
  ];

  options.my.nixos.graphical = {
    enable = lib.mkEnableOption "";

    type = lib.mkOption {
      type = lib.types.enum [
        "gnome"
        "denial"
        "phosh"
      ];
      default = "gnome";
      example = "gnome";
      description = ''
        The graphical session to enable. Exactly one session is selected and
        the shared base under `enable` stays on regardless. `"gnome"` selects
        GNOME Shell (desktop only), `"denial"` selects the Denial compositor,
        and `"phosh"` selects Phosh (mobile only). This axis only describes
        the session/shell; device preset policy lives in `form`.
      '';
    };

    form = lib.mkOption {
      type = lib.types.enum [
        "desktop"
        "mobile"
      ];
      default = "desktop";
      description = ''
        The fixed system preset. `"desktop"` adds GDM, Plymouth/desktop boot
        defaults, the GDM dconf profile and the heavy workstation
        home-manager application bundle. `"mobile"` leaves GDM, Plymouth and
        desktop boot defaults off and uses the session's own greeter where
        needed. Shared graphical services (CUPS with drivers, Flatpak,
        ratbagd, Resources, common apps) are installed for both forms.
      '';
    };

    monitorLayout = lib.mkOption {
      type = lib.types.nullOr lib.types.path;
      default = null;
      description = ''
        Mutter monitor configuration installed as /etc/xdg/monitors.xml.
        Mutter reads it as a system configuration in every session, including
        the GDM greeter, so it sets both the login screen and the desktop
        layout. Session-level changes made in GNOME Settings are written to
        `~/.config/monitors.xml` and shadow this file until the next reboot.

        Only valid with `form = "desktop"`. Do not persist
        `~/.config/monitors.xml` with impermanence instead: Mutter replaces it
        with `rename()`, which fails with EBUSY on a bind mount.
      '';
    };

    avatar = lib.mkOption {
      type = lib.types.nullOr lib.types.path;
      default = null;
      description = ''
        User avatar image installed as `~/.face` by the home-manager
        graphical module. AccountsService reports `~/.face` as the
        `IconFile` whenever no per-user icon is recorded in
        `/var/lib/AccountsService/users/`, so GDM, the GNOME lock screen
        and Phosh/Stevia all pick it up without persisting AccountsService
        state (which a tmpfs root would drop on every reboot). Valid for
        both forms; changes made in GNOME Settings are overwritten on the
        next activation.
      '';
    };
  };

  config = lib.mkIf cfg.enable {
    assertions = [
      {
        assertion = !(cfg.type == "gnome" && cfg.form == "mobile");
        message = ''
          my.nixos.graphical: GNOME Shell is not a mobile shell; use
          type = "phosh" or type = "denial" with form = "mobile".
        '';
      }
      {
        assertion = !(cfg.type == "phosh" && cfg.form == "desktop");
        message = ''
          my.nixos.graphical: there is no Phosh workstation form; use
          type = "phosh" with form = "mobile" (or gnome/denial for desktop).
        '';
      }
      {
        assertion = !(cfg.monitorLayout != null && cfg.form == "mobile");
        message = ''
          my.nixos.graphical.monitorLayout is only supported with
          form = "desktop"; configure outputs through the session's own
          configuration instead.
        '';
      }
      {
        assertion = !(cfg.form == "mobile" && config.my.nixos.base.primaryUser == "");
        message = ''
          my.nixos.graphical.form = "mobile" requires
          my.nixos.base.primaryUser to be set.
        '';
      }
    ];

    services = {
      ratbagd.enable = true;
      flatpak.enable = true;
      printing = {
        enable = true;
        drivers = with pkgs; [
          gutenprint
          hplipWithPlugin
          splix
        ];
      };

      # mDNS printer discovery: only nss-mdns makes `*.local` resolvable
      # through getaddrinfo. Without it CUPS cannot add a discovered printer:
      # "Unable to connect to <name>.local:631: Name or service not known".
      # IPv4 only; mDNS printers rarely publish AAAA records, and a stale
      # link-local address would be worse than no address. The GNOME module
      # also turns Avahi on, but the base enables it explicitly so non-GNOME
      # sessions keep mDNS as well.
      avahi = {
        enable = true;
        nssmdns4 = true;
      };

      # GDM follows the desktop preset for every session type: its greeter is
      # gnome-shell/Mutter based and reads the system monitors.xml and the gdm
      # dconf profile below. Mobile sessions use their own greeter instead.
      displayManager.gdm = lib.mkIf desktop {
        enable = true;
        autoSuspend = false;
      };
    };

    # Queues live in /var/lib/cups/printers.conf, which the tmpfs root
    # would drop on every reboot. /var/cache/cups is regenerated by cupsd,
    # so it is not persisted.
    my.nixos.impermanence.extraDirectories = [ "/var/lib/cups" ];

    security.rtkit.enable = true;
    programs.dconf.enable = true;
    services.pipewire = {
      enable = true;
      alsa.enable = true;
      alsa.support32Bit = true;
      pulse.enable = true;
    };

    hardware.bluetooth = {
      enable = true;
      powerOnBoot = true;
      settings = {
        General = {
          Experimental = true;
          FastConnectable = true;
        };
      };
    };

    fonts = {
      fontDir.enable = true;
      enableDefaultPackages = true;
      packages = with pkgs; [
        corefonts
        adwaita-fonts
        nerd-fonts.adwaita-mono
        noto-fonts
        noto-fonts-cjk-sans
        noto-fonts-cjk-serif
        noto-fonts-color-emoji
      ];
      fontconfig = {
        defaultFonts = {
          sansSerif = [
            "Adwaita Sans"
            "Noto Sans CJK SC"
          ];
          serif = [
            "Noto Serif"
            "Noto Serif CJK SC"
          ];
          monospace = [
            "AdwaitaMono Nerd Font"
            "Noto Sans Mono CJK SC"
          ];
        };
      };
    };

    environment.systemPackages = [
      pkgs.file-roller
      pkgs.resources
    ];

    i18n.inputMethod = {
      enable = true;
      type = "ibus";
      # Phosh uses Stevia Rime; other sessions use IBus-Rime.
      ibus.engines = lib.optional (cfg.type != "phosh") (
        pkgs.ibus-engines.rime.override {
          rimeDataPkgs = with pkgs; [
            rime-data
            rime-zhwiki
            rime-moegirl
            rime-ice
          ];
        }
      );
    };

    environment.variables = {
      "GTK_IM_MODULE" = lib.mkForce null;
      "QT_IM_MODULE" = lib.mkForce null;
    };

    boot = lib.mkIf desktop {
      kernelParams = [
        "quiet"
        "rd.udev.log_level=3"
        "rd.systemd.show_status=auto"
      ];
      consoleLogLevel = 3;
      plymouth.enable = true;
      loader.timeout = 0;
    };

    # Greeter-side defaults for the gdm user: GNOME fonts and Mutter's
    # framebuffer scaling (the greeter runs Mutter too, on high-DPI panels).
    programs.dconf.profiles.gdm.databases = lib.mkIf desktop [
      {
        lockAll = true;
        settings = {
          "org/gnome/desktop/interface" = {
            document-font-name = "Sans 11";
            font-name = "Sans 11";
            monospace-font-name = "Monospace 11";
          };
          "org/gnome/mutter" = {
            experimental-features = [ "scale-monitor-framebuffer" ];
          };
        };
      }
    ];

    environment.etc."xdg/monitors.xml" = lib.mkIf (cfg.monitorLayout != null) {
      source = cfg.monitorLayout;
    };
  };
}
