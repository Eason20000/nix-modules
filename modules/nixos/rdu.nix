{
  config,
  lib,
  ...
}:

let
  cfg = config.my.nixos.rdu;
  net = config.my.nixos.net;

  interface = if net.interface != null then net.interface else "en*";
  dns = if net.dns != null then net.dns else net.gateway;

in
{
  options.my.nixos.rdu = {
    enable = lib.mkEnableOption "remote disk unlock over initrd SSH";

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
          (lib.mkIf (net.address == null) { DHCP = "yes"; })
          (lib.mkIf (net.address != null) {
            Address = net.address;
            Gateway = net.gateway;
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
