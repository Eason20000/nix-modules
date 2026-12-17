{
  config,
  lib,
  pkgs,
  inputs,
  ...
}:

let
  cfg = config.my.nixos.mcAnMuXi-netboot.server;

  serverAddress =
    if cfg.serverAddress != "" then
      cfg.serverAddress
    else if config.my.nixos.net.address != null then
      lib.head (lib.splitString "/" config.my.nixos.net.address)
    else
      "";

  archive = pkgs.requireFile {
    name = "mcAnMuXi-netboot.tar";
    sha256 = "8c4468b1b2a3f09ed5ffc64dab8e57d3c337bd7a87eba77560a185e97a142290";
    message = "please add mcAnMuXi-netboot.tar";
  };

  baseCmdline = "init=${sys.config.system.build.toplevel}/init host_ip=${serverAddress} loglevel=4";

  timeModule = {
    options = {
      start = lib.mkOption {
        type = lib.types.str;
        example = "08:00";
        description = "Start time (HH:MM), inclusive.";
      };
      end = lib.mkOption {
        type = lib.types.str;
        example = "18:00";
        description = "End time (HH:MM), exclusive. A start after end wraps overnight.";
      };
      weekdays = lib.mkOption {
        type = lib.types.listOf (lib.types.ints.between 1 7);
        default = [
          1
          2
          3
          4
          5
          6
          7
        ];
        description = "ISO weekday numbers to match (1 = Monday, 7 = Sunday).";
      };
      tz = lib.mkOption {
        type = lib.types.str;
        default = "Asia/Shanghai";
        description = "Timezone used to evaluate the time window.";
      };
    };
  };

  matchModule = {
    options = {
      macs = lib.mkOption {
        type = lib.types.listOf lib.types.str;
        default = [ ];
        description = "Matches when any of the client's NIC MAC addresses is in this list.";
      };
      any = lib.mkOption {
        type = lib.types.listOf (lib.types.submodule matchModule);
        default = [ ];
        description = "Matches when at least one nested matcher matches.";
      };
      all = lib.mkOption {
        type = lib.types.listOf (lib.types.submodule matchModule);
        default = [ ];
        description = "Matches when every nested matcher matches.";
      };
      not = lib.mkOption {
        type = lib.types.nullOr (lib.types.submodule matchModule);
        default = null;
        description = "Matches when the nested matcher does not match.";
      };
      time = lib.mkOption {
        type = lib.types.nullOr (lib.types.submodule timeModule);
        default = null;
        description = "Matches while the current server time is inside the window.";
      };
    };
  };

  ruleModule = {
    options = {
      name = lib.mkOption {
        type = lib.types.str;
        default = "";
        description = "Optional label used in control-server logs.";
      };
      match = lib.mkOption {
        type = lib.types.submodule matchModule;
        default = { };
        description = "Condition to evaluate. An empty condition matches every client.";
      };
      action = lib.mkOption {
        type = lib.types.enum [
          "netboot"
          "menu"
          "local"
        ];
        description = "Action taken when this rule is the first match.";
      };
    };
  };

  ipxeScript =
    lib.replaceStrings [ "@SERVER@" "@PORT@" ] [ serverAddress (toString cfg.controlPort) ]
      (builtins.readFile ./mcAnMuXi-netboot.ipxe);

  ipxeBoot = pkgs.ipxe.override {
    enableDefaultPlatformTargets = false;
    additionalTargets = {
      "bin-x86_64-efi/ipxe-legacy.efi" = null;
    };
    firmwareBinary = "ipxe-legacy.efi";
    embedScript = pkgs.writeText "mcAnMuXi-netboot.ipxe" ipxeScript;
  };

  controlScript = pkgs.writeScript "mcAnMuXi-netboot-control" ''
    #!${pkgs.python3.interpreter}
    ${builtins.readFile ./mcAnMuXi-netboot-control.py}
  '';

  ctlScript = pkgs.writeScript "mcAnMuXi-netboot-ctl" ''
    #!${pkgs.python3.interpreter}
    ${builtins.readFile ./mcAnMuXi-netboot-ctl.py}
  '';

  ctlBins = [
    (pkgs.writeShellScriptBin "amxcli" ''exec ${ctlScript} "$@"'')
    (pkgs.writeShellScriptBin "mcAnMuXi-clients" ''exec ${ctlScript} clients "$@"'')
    (pkgs.writeShellScriptBin "mcAnMuXi-wake" ''exec ${ctlScript} wake "$@"'')
    (pkgs.writeShellScriptBin "mcAnMuXi-force-next-boot" ''
      exec ${ctlScript} force "$@"
    '')
    (pkgs.writeShellScriptBin "mcAnMuXi-hosts" ''exec ${ctlScript} hosts "$@"'')
  ];

  completionFiles = pkgs.runCommand "amxcli-completions" { } ''
    mkdir -p \
      $out/share/bash-completion/completions \
      $out/share/zsh/site-functions \
      $out/share/fish/vendor_completions.d
    ${ctlScript} completion bash > $out/share/bash-completion/completions/amxcli
    ${ctlScript} completion zsh > $out/share/zsh/site-functions/_amxcli
    ${ctlScript} completion fish > $out/share/fish/vendor_completions.d/amxcli.fish
  '';

  hmclSlim = pkgs.hmcl.override {
    minecraftJdks = [ (pkgs.jdk.override { enableJavaFX = true; }) ];
  };

  xfcePanelDefault = pkgs.writeText "xfce4-panel-default.xml" ''
    <?xml version="1.0" encoding="UTF-8"?>

    <channel name="xfce4-panel" version="1.0">
      <property name="configver" type="int" value="2"/>
      <property name="panels" type="array">
        <value type="int" value="1"/>
        <property name="dark-mode" type="bool" value="true"/>
        <property name="panel-1" type="empty">
          <property name="position" type="string" value="p=10;x=0;y=0"/>
          <property name="length" type="uint" value="100"/>
          <property name="length-adjust" type="bool" value="false"/>
          <property name="position-locked" type="bool" value="true"/>
          <property name="icon-size" type="uint" value="22"/>
          <property name="size" type="uint" value="36"/>
          <property name="plugin-ids" type="array">
            <value type="int" value="1"/>
            <value type="int" value="2"/>
            <value type="int" value="3"/>
            <value type="int" value="4"/>
            <value type="int" value="5"/>
            <value type="int" value="6"/>
            <value type="int" value="7"/>
          </property>
        </property>
      </property>
      <property name="plugins" type="empty">
        <property name="plugin-1" type="string" value="whiskermenu"/>
        <property name="plugin-2" type="string" value="docklike"/>
        <property name="plugin-3" type="string" value="separator">
          <property name="style" type="uint" value="0"/>
          <property name="expand" type="bool" value="true"/>
        </property>
        <property name="plugin-4" type="string" value="systray">
          <property name="square-icons" type="bool" value="true"/>
        </property>
        <property name="plugin-5" type="string" value="pulseaudio"/>
        <property name="plugin-6" type="string" value="notification-plugin"/>
        <property name="plugin-7" type="string" value="clock"/>
      </property>
    </channel>
  '';

  xsettingsDefault = pkgs.writeText "xfce4-xsettings-default.xml" ''
    <?xml version="1.0" encoding="UTF-8"?>

    <channel name="xsettings" version="1.0">
      <property name="Net" type="empty">
        <property name="ThemeName" type="string" value="adw-gtk3-dark"/>
        <property name="IconThemeName" type="string" value="MoreWaita"/>
      </property>
      <property name="Gtk" type="empty">
        <property name="FontName" type="string" value="Noto Sans 10"/>
        <property name="MonospaceFontName" type="string" value="Noto Sans Mono 10"/>
        <property name="CursorThemeName" type="string" value="Adwaita"/>
        <property name="CursorThemeSize" type="int" value="24"/>
      </property>
    </channel>
  '';

  xfwm4Default = pkgs.writeText "xfwm4-default.xml" ''
    <?xml version="1.0" encoding="UTF-8"?>

    <channel name="xfwm4" version="1.0">
      <property name="general" type="empty">
        <property name="theme" type="string" value="adw-gtk3-dark"/>
        <property name="button_layout" type="string" value="O|HMC"/>
        <property name="title_font" type="string" value="Noto Sans Bold 10"/>
      </property>
    </channel>
  '';

  docklikeRcDefault = pkgs.writeText "docklike.rc" ''
    [user]
    indicatorStyle=0
    indicatorOrientation=0
    indicatorColor=rgb(53,132,228)
    pinned=/run/current-system/sw/share/applications/firefox.desktop;/run/current-system/sw/share/applications/HMCL.desktop;/run/current-system/sw/share/applications/xfce4-terminal.desktop;/run/current-system/sw/share/applications/thunar.desktop;
  '';

  configFile = pkgs.writeText "mcAnMuXi-netboot-config.json" (
    builtins.toJSON {
      inherit (cfg)
        defaultAction
        httpPort
        controlPort
        menuTimeout
        machines
        rules
        ;
      inherit serverAddress;
      prefixLength = cfg.prefixLength;
      broadcastAddress = cfg.broadcastAddress;
      kernelCmdline = baseCmdline;
    }
  );

  registerScript = pkgs.writeScript "mcAnMuXi-register" (
    "#!${pkgs.python3.interpreter}\n"
    +
      lib.replaceStrings
        [ "@SERVER@" "@IP@" ]
        [
          "http://${serverAddress}:${toString cfg.controlPort}"
          "${pkgs.iproute2}/bin/ip"
        ]
        (builtins.readFile ./mcAnMuXi-netboot-register.py)
  );

  x11vncScript = pkgs.writeShellScript "mcAnMuXi-x11vnc-start" ''
    display="$DISPLAY"
    [ -n "$display" ] || display=":0"
    if [ -n "$XAUTHORITY" ] && [ -r "$XAUTHORITY" ]; then
      auth="$XAUTHORITY"
    else
      auth="guess"
    fi
    exec ${pkgs.x11vnc}/bin/x11vnc \
      -display "$display" -auth "$auth" \
      -localhost -forever -shared -nopw -rfbport 5900 -quiet
  '';

  sys = inputs.nixpkgs.lib.nixosSystem {
    system = "x86_64-linux";
    specialArgs = { inherit inputs; };
    modules = [
      (
        {
          config,
          pkgs,
          lib,
          modulesPath,
          ...
        }:
        {
          imports = [
            (modulesPath + "/installer/netboot/netboot-base.nix")
            ../../pkgs
            ./hardware
          ];
          config = {
            netboot.squashfsCompression = "zstd -Xcompression-level 6";

            boot.initrd.availableKernelModules = [
              "r8169"
              "e1000e"
            ];

            boot.initrd.systemd.emergencyAccess = true;

            boot.initrd.systemd.network = {
              enable = true;
              networks."10-wired" = {
                matchConfig.Name = "en*";
                networkConfig = {
                  DHCP = "yes";
                };
              };
              networks."11-wired-eth" = {
                matchConfig.Name = "eth*";
                networkConfig = {
                  DHCP = "yes";
                };
              };
            };

            boot.initrd.systemd.storePaths = [ pkgs.aria2 ];
            boot.initrd.systemd.services.download-squashfs = {
              description = "Download Nix Store SquashFS";
              wantedBy = [ "initrd-fs.target" ];
              after = [
                "network-online.target"
                "sysroot.mount"
              ];
              requires = [
                "network-online.target"
                "sysroot.mount"
              ];
              before = [ "sysroot-nix-.ro\\x2dstore.mount" ];
              requiredBy = [ "sysroot-nix-.ro\\x2dstore.mount" ];
              unitConfig.DefaultDependencies = "no";
              serviceConfig = {
                Type = "oneshot";
                RemainAfterExit = true;
              };
              script = ''
                HOST_IP=""
                for o in $(cat /proc/cmdline); do
                  case "$o" in
                    host_ip=*)  HOST_IP="''${o#host_ip=}" ;;
                  esac
                done
                [ -n "$HOST_IP" ]  || { echo "FATAL: no host_ip=";  exit 1; }
                rm -f /sysroot/nix-store.squashfs.*
                ${pkgs.aria2}/bin/aria2c \
                  --allow-overwrite=true \
                  --auto-file-renaming=false \
                  --follow-torrent=false \
                  --dir=/sysroot \
                  --out=nix-store.squashfs.torrent \
                  "http://$HOST_IP:${toString cfg.httpPort}/nix-store.squashfs.torrent"
                ${pkgs.aria2}/bin/aria2c \
                  --allow-overwrite=true \
                  --auto-file-renaming=false \
                  --enable-dht=false \
                  --bt-enable-lpd=true \
                  --bt-tracker="http://$HOST_IP:6969/announce" \
                  --seed-time=0 \
                  --dir=/sysroot \
                  -T "/sysroot/nix-store.squashfs.torrent" \
                  "http://$HOST_IP:${toString cfg.httpPort}/nix-store.squashfs"
                touch /nix-store.squashfs
                mount -o bind /sysroot/nix-store.squashfs /nix-store.squashfs
              '';
            };

            systemd.services.mcAnMuXi-netboot-seeder = {
              description = "mcAnMuXi Netboot SquashFS Seeder";
              wantedBy = [ "multi-user.target" ];
              after = [ "network-online.target" ];
              requires = [ "network-online.target" ];
              serviceConfig = {
                Type = "simple";
                Restart = "always";
              };
              script = ''
                HOST_IP=""
                for o in $(cat /proc/cmdline); do
                  case "$o" in
                    host_ip=*)  HOST_IP="''${o#host_ip=}" ;;
                  esac
                done
                [ -n "$HOST_IP" ]  || { echo "FATAL: no host_ip=";  exit 1; }
                ${pkgs.aria2}/bin/aria2c \
                  --enable-dht=false \
                  --bt-enable-lpd=true \
                  --bt-tracker="http://$HOST_IP:6969/announce" \
                  --seed-ratio=0.0 \
                  --bt-seed-unverified \
                  --listen-port=6890 \
                  --dir=/ \
                  /nix-store.squashfs.torrent
              '';
            };
            networking.firewall.allowedTCPPorts = [ 6890 ];

            systemd.services.extract-mcAnMuXi-archive = {
              wantedBy = [ "multi-user.target" ];
              serviceConfig = {
                Type = "oneshot";
                RemainAfterExit = true;
                User = "nixos";
                Group = "users";
              };

              script = ''
                ${pkgs.gnutar}/bin/tar -xvf ${archive} -C /home/nixos
              '';
            };

            services.openssh = {
              enable = true;
              settings = {
                PasswordAuthentication = true;
                PermitEmptyPasswords = true;
                KbdInteractiveAuthentication = false;
                PermitRootLogin = "no";
              };
            };
            security.pam.services.sshd.allowNullPassword = true;

            # LightDM derives its Xauthority entry from the hostname when it
            # starts the X server. Apply the cmdline alias first, as a
            # deterministic oneshot; the long-running reporter below is
            # Type=simple and cannot order the hostname change.
            systemd.services.mcAnMuXi-netboot-hostname = {
              description = "Set the netboot client hostname before the display manager";
              wantedBy = [ "multi-user.target" ];
              wants = [ "systemd-hostnamed.service" ];
              after = [ "systemd-hostnamed.service" ];
              before = [
                "display-manager.service"
                "mcAnMuXi-netboot-register.service"
              ];
              serviceConfig = {
                Type = "oneshot";
                RemainAfterExit = true;
              };
              script = ''
                exec ${registerScript} --hostname-only
              '';
            };

            systemd.services.display-manager = {
              wants = [ "mcAnMuXi-netboot-hostname.service" ];
              after = [ "mcAnMuXi-netboot-hostname.service" ];
            };

            systemd.services.mcAnMuXi-netboot-register = {
              description = "Register this netboot client with the control server";
              wantedBy = [ "multi-user.target" ];
              after = [ "network-online.target" ];
              wants = [ "network-online.target" ];
              serviceConfig = {
                Type = "simple";
                Restart = "always";
                RestartSec = 5;
              };
              script = ''
                exec ${registerScript}
              '';
            };

            systemd.network.links = {
              "10-mcAnMuXi-wol-en" = {
                matchConfig.OriginalName = "en*";
                linkConfig.WakeOnLan = "magic";
              };
              "10-mcAnMuXi-wol-eth" = {
                matchConfig.OriginalName = "eth*";
                linkConfig.WakeOnLan = "magic";
              };
            };

            systemd.services.mcAnMuXi-netboot-wol = {
              description = "Enable Wake-on-LAN on physical wired interfaces";
              wantedBy = [ "multi-user.target" ];
              after = [ "network.target" ];
              serviceConfig.Type = "oneshot";
              script = ''
                for path in /sys/class/net/*; do
                  [ -e "$path/device" ] || continue
                  [ ! -e "$path/wireless" ] || continue
                  iface="$(${pkgs.coreutils}/bin/basename "$path")"
                  ${pkgs.ethtool}/bin/ethtool -s "$iface" wol g >/dev/null 2>&1 || true
                done
              '';
            };

            environment.etc."xdg/autostart/mcAnMuXi-x11vnc.desktop".text = ''
              [Desktop Entry]
              Type=Application
              Name=mcAnMuXi remote desktop (x11vnc)
              Exec=${x11vncScript}
              OnlyShowIn=XFCE;
              NoDisplay=true
              X-GNOME-Autostart-enabled=true
            '';

            time.timeZone = "Asia/Shanghai";
            time.hardwareClockInLocalTime = true;
            i18n.defaultLocale = "zh_CN.UTF-8";

            # This is a live netboot client, not an installer image.
            system.installer.channel.enable = false;
            documentation.enable = lib.mkForce false;
            documentation.nixos.enable = lib.mkForce false;
            documentation.man.enable = lib.mkForce false;

            services.speechd.enable = lib.mkForce false;
            services.gvfs.enable = lib.mkForce false;
            services.tumbler.enable = lib.mkForce false;

            environment.etc = {
              "xdg/xfce4/panel/default.xml".source = xfcePanelDefault;
              "xdg/xfce4/panel/docklike.rc".source = docklikeRcDefault;
              "xdg/xfce4/xfconf/xfce-perchannel-xml/xsettings.xml".source = xsettingsDefault;
              "xdg/xfce4/xfconf/xfce-perchannel-xml/xfwm4.xml".source = xfwm4Default;
              "xdg/gtk-4.0/settings.ini".text = ''
                [Settings]
                gtk-theme-name=adw-gtk3-dark
                gtk-application-prefer-dark-theme=1
                gtk-icon-theme-name=MoreWaita
                gtk-font-name=Noto Sans 10
                gtk-cursor-theme-name=Adwaita
                gtk-cursor-theme-size=24
              '';
            };

            # GTK3/GTK4 and libadwaita apps resolve schemas from
            # $XDG_DATA_DIRS, not from the system-path symlink tree. Point the
            # session at the schema directories so dconf color-scheme and
            # gtk-theme defaults reach GTK4/GTK3 apps too.
            environment.sessionVariables.XDG_DATA_DIRS = [
              "${pkgs.gsettings-desktop-schemas}/share/gsettings-schemas/${pkgs.gsettings-desktop-schemas.name}"
              "${pkgs.gtk3}/share/gsettings-schemas/${pkgs.gtk3.name}"
              "${pkgs.gtk4}/share/gsettings-schemas/${pkgs.gtk4.name}"
            ];

            programs.dconf.profiles.user.databases = [
              {
                settings."org/gnome/desktop/interface" = {
                  color-scheme = "prefer-dark";
                  gtk-theme = "adw-gtk3-dark";
                  icon-theme = "MoreWaita";
                  cursor-theme = "Adwaita";
                  font-name = "Noto Sans 10";
                  document-font-name = "Noto Sans 10";
                  monospace-font-name = "Noto Sans Mono 10";
                };
              }
            ];

            system.stateVersion = config.system.nixos.release;

            nixpkgs.config.allowUnfree = true;
            my.nixos = {
              hardware = {
                # Follows the default kernel (my.nixos.hardware.zhaoxin
                # no longer pins linuxPackages_6_6). Big-initrd boot
                # issues (nixpkgs#203593) were bypassed with the initrd
                # squashfs download below; re-verify on real machines
                # after kernel bumps.
                # https://github.com/NixOS/nixpkgs/issues/203593
                # https://github.com/NixOS/nixpkgs/pull/203750
                zhaoxin.enable = true;
                zramSwap.enable = true;
              };
            };

            services.xserver = {
              enable = true;
              desktopManager = {
                xterm.enable = false;
                xfce = {
                  enable = true;
                  enableScreensaver = false;
                };
              };
            };
            services.displayManager = {
              defaultSession = "xfce";
              autoLogin.user = "nixos";
            };

            i18n.inputMethod = {
              type = "fcitx5";
              enable = true;
              fcitx5.addons = with pkgs; [
                fcitx5-gtk
                qt6Packages.fcitx5-chinese-addons
              ];
            };

            programs.firefox.enable = true;

            environment.systemPackages = with pkgs; [
              hmclSlim
              x11vnc
              adw-gtk3
              adw-xfwm4
              adwaita-icon-theme
              morewaita-icon-theme
              xfce4-whiskermenu-plugin
              xfce4-docklike-plugin
              gsettings-desktop-schemas
            ];

            boot = {
              kernelParams = [
                "quiet"
                "rd.udev.log_level=3"
                "rd.systemd.show_status=auto"
              ];
              consoleLogLevel = 3;
              plymouth.enable = true;
            };

            security.rtkit.enable = true;
            services.pipewire = {
              enable = true;
              alsa.enable = true;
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
                noto-fonts
                noto-fonts-cjk-sans
                noto-fonts-cjk-serif
                noto-fonts-color-emoji
              ];
              fontconfig = {
                defaultFonts = {
                  sansSerif = [
                    "Noto Sans"
                    "Noto Sans CJK SC"
                  ];
                  serif = [
                    "Noto Serif"
                    "Noto Serif CJK SC"
                  ];
                  monospace = [
                    "Noto Sans Mono"
                    "Noto Sans Mono CJK SC"
                  ];
                };
              };
            };

          };
        }
      )
    ];
  };

  squashfsTorrent =
    pkgs.runCommand "nix-store.squashfs.torrent" { nativeBuildInputs = [ pkgs.mktorrent ]; }
      ''
        ln -s "${sys.config.system.build.squashfsStore}" nix-store.squashfs
        mktorrent -o $out nix-store.squashfs
      '';

in
{
  options.my.nixos.mcAnMuXi-netboot.server = {
    enable = lib.mkEnableOption "PXE netboot server for Minecraft club";

    serverAddress = lib.mkOption {
      type = lib.types.str;
      default =
        if config.my.nixos.net.address != null then
          lib.head (lib.splitString "/" config.my.nixos.net.address)
        else
          "";
      description = "Server IPv4 address used by iPXE, kernel arguments, and clients.";
    };

    prefixLength = lib.mkOption {
      type = lib.types.ints.between 0 32;
      default = 24;
      description = "IPv4 prefix length used to derive the Wake-on-LAN broadcast address.";
    };

    broadcastAddress = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
      description = "Optional Wake-on-LAN broadcast address. Derived from serverAddress/prefixLength when null.";
    };

    httpPort = lib.mkOption {
      type = lib.types.port;
      default = 8080;
      description = "Port served by darkhttpd for kernel, initrd, squashfs, and torrent files.";
    };

    controlPort = lib.mkOption {
      type = lib.types.port;
      default = 8081;
      description = "Port served by the boot decision, registration, and management HTTP API.";
    };

    menuTimeout = lib.mkOption {
      type = lib.types.ints.positive;
      default = 10;
      description = "Seconds before the iPXE boot menu selects the local-boot default.";
    };

    defaultAction = lib.mkOption {
      type = lib.types.enum [
        "netboot"
        "menu"
        "local"
      ];
      default = "menu";
      description = "Action when no force-next-boot rule and no configured rule matches.";
    };

    machines = lib.mkOption {
      type = lib.types.attrsOf (lib.types.listOf lib.types.str);
      default = { };
      example = {
        "pc-01" = [ "aa:bb:cc:dd:ee:ff" ];
      };
      description = "Optional one-time seed hostnames mapped to NIC MAC lists. Imported only when the persistent host database is first created; runtime host management and the CLI/API are authoritative afterwards.";
    };

    rules = lib.mkOption {
      type = lib.types.listOf (lib.types.submodule ruleModule);
      default = [ ];
      example = [
        {
          name = "boot-lab-pc-at-night";
          match = {
            macs = [ "aa:bb:cc:dd:ee:ff" ];
            time = {
              start = "22:00";
              end = "06:00";
              weekdays = [
                1
                2
                3
                4
                5
              ];
            };
          };
          action = "netboot";
        }
      ];
      description = "Ordered boot rules. The first matching rule wins.";
    };
  };

  config = lib.mkIf cfg.enable {
    assertions = [
      {
        assertion = serverAddress != "";
        message = "my.nixos.mcAnMuXi-netboot.server.serverAddress must be set (or set my.nixos.net.address).";
      }
      {
        assertion = lib.all (
          name: builtins.match "[A-Za-z0-9]([A-Za-z0-9-]{0,61}[A-Za-z0-9])?" name != null
        ) (builtins.attrNames cfg.machines);
        message = "my.nixos.mcAnMuXi-netboot.server.machines keys must be hostname-safe (1-63 letters, digits, hyphen; no leading/trailing hyphen).";
      }
    ];

    environment.etc."mcAnMuXi-netboot/config.json".source = configFile;
    environment.systemPackages = ctlBins ++ [ completionFiles ];
    # Persist only the host/force state subdirectory. The parent directory
    # also holds tmpfiles-owned symlinks to the kernel/initrd/squashfs; a
    # bind mount over the parent would hide them on switch/boot.
    my.nixos.impermanence.extraDirectories = [
      {
        directory = "/var/lib/mcAnMuXi-netboot/state";
        user = "mcAnMuXi-netboot";
        group = "mcAnMuXi-netboot";
        mode = "0700";
      }
    ];

    users.groups.mcAnMuXi-netboot = { };
    users.users.mcAnMuXi-netboot = {
      description = "mcAnMuXi netboot control daemon";
      group = "mcAnMuXi-netboot";
      isSystemUser = true;
    };

    services.pixiecore = {
      enable = true;
      openFirewall = true;
      dhcpNoBind = true;
      kernel = "${sys.config.system.build.kernel}/bzImage";
      initrd = "${sys.config.system.build.initialRamdisk}/initrd";
      cmdLine = baseCmdline;
      extraArguments = [
        "--ipxe-efi64"
        "${ipxeBoot}/ipxe-legacy.efi"
      ];
    };

    systemd.tmpfiles.rules = [
      "d /var/lib/mcAnMuXi-netboot 0755 root root -"
      "d /var/lib/mcAnMuXi-netboot/state 0700 mcAnMuXi-netboot mcAnMuXi-netboot -"
      "L+ /var/lib/mcAnMuXi-netboot/nix-store.squashfs.torrent - - - - ${squashfsTorrent}"
      "L+ /var/lib/mcAnMuXi-netboot/nix-store.squashfs - - - - ${sys.config.system.build.squashfsStore}"
      "L+ /var/lib/mcAnMuXi-netboot/bzImage - - - - ${sys.config.system.build.kernel}/bzImage"
      "L+ /var/lib/mcAnMuXi-netboot/initrd - - - - ${sys.config.system.build.initialRamdisk}/initrd"
    ];

    systemd.services.mcAnMuXi-netboot-files = {
      description = "mcAnMuXi Netboot SquashFS HTTP Server";
      wantedBy = [ "multi-user.target" ];
      after = [ "network.target" ];
      serviceConfig = {
        ExecStart = "${pkgs.darkhttpd}/bin/darkhttpd /var/lib/mcAnMuXi-netboot --port ${toString cfg.httpPort} --no-server-id";
        Restart = "always";
      };
    };

    systemd.services.mcAnMuXi-netboot-control = {
      description = "mcAnMuXi Netboot Boot Control Server";
      wantedBy = [ "multi-user.target" ];
      after = [
        "network.target"
        "mcAnMuXi-netboot-files.service"
      ];
      wants = [ "mcAnMuXi-netboot-files.service" ];
      serviceConfig = {
        ExecStart = "${controlScript} --config /etc/mcAnMuXi-netboot/config.json --state-dir /var/lib/mcAnMuXi-netboot/state";
        Restart = "always";
        RestartSec = 3;
        RequiresMountsFor = [ "/var/lib/mcAnMuXi-netboot/state" ];
        UMask = "0077";
        User = "mcAnMuXi-netboot";
        Group = "mcAnMuXi-netboot";
        Environment = [ "PYTHONTZPATH=${pkgs.tzdata}/share/zoneinfo" ];
      };
      restartTriggers = [ configFile ];
    };

    services.opentracker.enable = true;
    networking.firewall.allowedTCPPorts = [
      cfg.httpPort
      cfg.controlPort
      6969
    ];
  };
}
