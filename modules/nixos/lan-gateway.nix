{
  config,
  lib,
  ...
}:

let
  cfg = config.my.nixos.lanGateway;
in
{
  options.my.nixos.lanGateway = {
    enable = lib.mkEnableOption "Tailscale subnet router for LAN services";

    # Internal plumbing: the consuming configuration generates the /32s and
    # sets them from the private edge registry.
    routes = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [ ];
      internal = true;
    };
  };

  config = lib.mkIf cfg.enable {
    assertions = [
      {
        assertion = config.my.nixos.tailnet.enable;
        message = "my.nixos.lanGateway requires my.nixos.tailnet.enable = true.";
      }
      {
        assertion = cfg.routes != [ ];
        message = "my.nixos.lanGateway.routes must not be empty.";
      }
    ];

    my.nixos.tailnet = {
      tags = lib.mkAfter [ "tag:router" ];
      advertiseRoutes = lib.mkAfter cfg.routes;
      useRoutingFeatures = lib.mkForce "server";
      openFirewall = lib.mkForce true;
    };
  };
}
