{
  config,
  lib,
  ...
}:

let
  cfg = config.my.nixos.net;

in
{
  options.my.nixos.net = {
    interface = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
      example = "eno1";
      description = "Network interface that carries the static address.";
    };
    address = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
      example = "192.168.1.2/24";
      description = "Static address in CIDR form. Setting this enables the module.";
    };
    gateway = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
      example = "192.168.1.1";
      description = "Default gateway for the static address.";
    };
    dns = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
      example = "192.168.1.1";
      description = "DNS resolver. Defaults to the gateway when null.";
    };
    routeMetric = lib.mkOption {
      type = lib.types.nullOr lib.types.int;
      default = null;
      example = 50;
      description = ''
        IPv4 route metric for the static address. Lower wins over other
        defaults. Null leaves NetworkManager's automatic metric.
      '';
    };
    mtu = lib.mkOption {
      type = lib.types.nullOr lib.types.int;
      default = null;
      example = 1500;
      description = ''
        Interface MTU for the static profile. Some access points advertise
        a bogus DHCP MTU; set this to pin the kernel MTU.
      '';
    };
    wireless = lib.mkOption {
      type = lib.types.nullOr (
        lib.types.submodule {
          options = {
            ssid = lib.mkOption {
              type = lib.types.str;
              example = "MyWiFi";
              description = "Wireless SSID the static address attaches to.";
            };
            pskEnv = lib.mkOption {
              type = lib.types.str;
              default = "WIFI_PSK";
              description = ''
                Name of the environment variable holding the WPA PSK. The
                value is substituted by envsubst at profile-ensure time
                from networking.networkmanager.ensureProfiles.environmentFiles;
                the PSK itself never enters the store.
              '';
            };
          };
        }
      );
      default = null;
      description = ''
        When set, the static profile is a wireless (802-11-wireless)
        connection to this SSID instead of ethernet. The interface option
        still names the physical device.
      '';
    };
  };

  config = lib.mkIf (cfg.address != null) {
    assertions = [
      {
        assertion = cfg.interface != null;
        message = "my.nixos.net.interface must be set when my.nixos.net.address is set.";
      }
      {
        assertion = cfg.gateway != null;
        message = "my.nixos.net.gateway must be set when my.nixos.net.address is set.";
      }
    ];

    networking.networkmanager.settings = {
      main.no-auto-default = cfg.interface;
      device = {
        match-device = "interface-name:${cfg.interface}";
        "keep-configuration" = false;
      };
    };

    networking.networkmanager.ensureProfiles.profiles.static-ipv4 =
      let
        isWireless = cfg.wireless != null;
        typeSection =
          if isWireless then
            {
              wifi = {
                ssid = cfg.wireless.ssid;
                mode = "infrastructure";
              }
              // lib.optionalAttrs (cfg.mtu != null) { mtu = cfg.mtu; };
              wifi-security = {
                key-mgmt = "wpa-psk";
                psk = "$" + cfg.wireless.pskEnv;
              };
            }
          else
            lib.optionalAttrs (cfg.mtu != null) {
              ethernet.mtu = cfg.mtu;
            };
      in
      {
        connection = {
          id = "static-ipv4";
          interface-name = cfg.interface;
          type = if isWireless then "802-11-wireless" else "ethernet";
          autoconnect = true;
        };
      }
      // typeSection
      // {
        ipv4 = {
          method = "manual";
          addresses = cfg.address;
          gateway = cfg.gateway;
          dns = if cfg.dns != null then cfg.dns else cfg.gateway;
        }
        // lib.optionalAttrs (cfg.routeMetric != null) {
          route-metric = cfg.routeMetric;
        };
      };
  };
}
