{
  config,
  lib,
  ...
}:

let
  cfg = config.my.nixos.rdu;
  net = config.my.nixos.net;

  # Initrd networking is independent of stage2: stage2 may move the static
  # address to a different interface (e.g. wireless) while RDU stays on the
  # wired NIC. Each option falls back to my.nixos.net when unset.
  interface =
    if cfg.interface != null then
      cfg.interface
    else if net.interface != null then
      net.interface
    else
      "en*";
  address = if cfg.address != null then cfg.address else net.address;
  gateway = if cfg.gateway != null then cfg.gateway else net.gateway;
  dns =
    if cfg.dns != null then
      cfg.dns
    else if net.dns != null then
      net.dns
    else
      net.gateway;

in
{
  options.my.nixos.rdu = {
    enable = lib.mkEnableOption "remote disk unlock over initrd SSH";

    interface = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
      example = "eno1";
      description = ''
        Initrd network interface. Defaults to my.nixos.net.interface.
        Set explicitly when stage2 uses a different interface for the
        static address (e.g. wireless) than initrd does.
      '';
    };
    address = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
      example = "192.168.1.2/24";
      description = "Initrd static address. Defaults to my.nixos.net.address.";
    };
    gateway = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
      example = "192.168.1.1";
      description = "Initrd gateway. Defaults to my.nixos.net.gateway.";
    };
    dns = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
      example = "192.168.1.1";
      description = "Initrd DNS. Defaults to my.nixos.net.dns or gateway.";
    };

    hostKeys = lib.mkOption {
      type = lib.types.listOf lib.types.path;
      default = [ ];
      description = "Host keys for the initrd sshd.";
    };
  };

  config = lib.mkIf cfg.enable {
    boot.initrd.systemd.network = {
      enable = true;
      networks."10-wired" = {
        matchConfig.Name = interface;
        networkConfig = lib.mkMerge [
          (lib.mkIf (address == null) { DHCP = "yes"; })
          (lib.mkIf (address != null) {
            Address = address;
            Gateway = gateway;
            DNS = dns;
          })
        ];
      };
    };

    boot.initrd.network.ssh = {
      enable = true;
      port = 2222;
      authorizedKeys = lib.map (
        key: ''command="systemctl default" '' + key
      ) config.users.users.${config.my.nixos.base.primaryUser}.openssh.authorizedKeys.keys;
      hostKeys = cfg.hostKeys;
    };
  };
}
