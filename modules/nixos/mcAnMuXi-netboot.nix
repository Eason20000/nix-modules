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
      "bin-x86_64-efi/ipxe.efi" = null;
    };
    firmwareBinary = "ipxe.efi";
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
    (pkgs.writeShellScriptBin "mcAnMuXi-clients" ''exec ${ctlScript} clients "$@"'')
    (pkgs.writeShellScriptBin "mcAnMuXi-wake" ''exec ${ctlScript} wake "$@"'')
    (pkgs.writeShellScriptBin "mcAnMuXi-force-next-boot" ''
      exec ${ctlScript} force-next-boot "$@"
    '')
  ];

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

  registerScript = pkgs.writeShellScript "mcAnMuXi-register" ''
    coreutils="${pkgs.coreutils}/bin"
    server="http://${serverAddress}:${toString cfg.controlPort}"
    while true; do
      target_hostname=""
      for o in $($coreutils/cat /proc/cmdline); do
        case "$o" in
          mcAnMuXi.hostname=*) target_hostname="''${o#mcAnMuXi.hostname=}" ;;
        esac
      done
      target_hostname="''${target_hostname:-mcAnMuXi-unknown}"
      current_hostname="$($coreutils/cat /proc/sys/kernel/hostname 2>/dev/null || true)"
      if [ "$current_hostname" != "$target_hostname" ]; then
        ${pkgs.systemd}/bin/hostnamectl set-hostname "$target_hostname" >/dev/null 2>&1 || true
      fi
      boot_id="$($coreutils/cat /proc/sys/kernel/random/boot_id 2>/dev/null || echo unknown)"
      macs=""
      for f in /sys/class/net/*/address; do
        [ -r "$f" ] || continue
        iface="$($coreutils/basename "$($coreutils/dirname "$f")")"
        [ "$iface" = "lo" ] && continue
        mac="$($coreutils/tr 'A-F' 'a-f' < "$f" | $coreutils/tr -d '\n')"
        case "$mac" in
          ""|00:00:00:00:00:00) continue ;;
        esac
        if [ -z "$macs" ]; then
          macs="$mac"
        else
          macs="$macs,$mac"
        fi
      done
      ips=""
      while read -r _ _ _ addr _; do
        [ -n "$addr" ] || continue
        ip="''${addr%%/*}"
        case "$ip" in
          127.*) continue ;;
        esac
        if [ -z "$ips" ]; then
          ips="$ip"
        else
          ips="$ips,$ip"
        fi
      done < <(${pkgs.iproute2}/bin/ip -4 -o addr show scope global 2>/dev/null)
      ${pkgs.curl}/bin/curl --silent --show-error --fail --max-time 8 \
        --data-urlencode "hostname=$target_hostname" \
        --data-urlencode "boot_id=$boot_id" \
        --data-urlencode "macs=$macs" \
        --data-urlencode "ips=$ips" \
        "$server/v1/register" >/dev/null || true
      $coreutils/sleep 15
    done
  '';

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
                matchConfig.Name = "en*";
                linkConfig.WakeOnLan = "magic";
              };
              "10-mcAnMuXi-wol-eth" = {
                matchConfig.Name = "eth*";
                linkConfig.WakeOnLan = "magic";
              };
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
            i18n.defaultLocale = "zh_CN.UTF-8";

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
              hmcl
              x11vnc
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
      description = "Known machine hostnames mapped to their NIC MAC addresses for naming and mcAnMuXi-wake.";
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
        assertion = lib.all (name: builtins.match "[A-Za-z0-9-]+" name != null) (
          builtins.attrNames cfg.machines
        );
        message = "my.nixos.mcAnMuXi-netboot.server.machines keys must be hostname-safe (letters, digits, hyphen).";
      }
    ];

    environment.etc."mcAnMuXi-netboot/config.json".source = configFile;
    environment.systemPackages = ctlBins;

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
        "${ipxeBoot}/ipxe.efi"
      ];
    };

    systemd.tmpfiles.rules = [
      "d /var/lib/mcAnMuXi-netboot 0755 root root -"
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
        ExecStart = "${controlScript} --config /etc/mcAnMuXi-netboot/config.json --state-dir /run/mcAnMuXi-netboot";
        Restart = "always";
        RestartSec = 3;
        RuntimeDirectory = "mcAnMuXi-netboot";
        RuntimeDirectoryMode = "0700";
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
