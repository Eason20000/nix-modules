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

    networking.networkmanager.ensureProfiles.profiles.static-ipv4 = {
      connection = {
        id = "static-ipv4";
        interface-name = cfg.interface;
        type = "ethernet";
        autoconnect = true;
      };
      ipv4 = {
        method = "manual";
        addresses = cfg.address;
        gateway = cfg.gateway;
        dns = if cfg.dns != null then cfg.dns else cfg.gateway;
      };
    };
  };
}
