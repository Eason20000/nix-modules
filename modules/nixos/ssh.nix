{
  config,
  lib,
  ...
}:

let
  cfg = config.my.nixos.ssh;
in
{
  options.my.nixos.ssh = {
    enable = lib.mkEnableOption "" // {
      default = true;
    };
    ports = lib.mkOption {
      type = lib.types.listOf lib.types.port;
      default = [ 22 ];
    };
  };

  config = lib.mkIf cfg.enable {
    services.openssh = {
      enable = true;
      ports = cfg.ports;
      settings = {
        PasswordAuthentication = false;
        X11Forwarding = true;
      };
    };
  };
}
