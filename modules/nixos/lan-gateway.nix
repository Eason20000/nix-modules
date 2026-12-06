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

    routes = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [ ];
      example = [ "192.168.1.10/32" ];
      description = ''
        Subnet routes to advertise. Use /32 entries for individual services
        so the tailnet cannot reach the rest of the LAN.
      '';
    };

    tags = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [ "tag:router" ];
      description = ''
        Tags advertised at registration. Keep the router tagged so the policy
        can auto-approve its routes with `autoApprovers`.
      '';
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
      tags = lib.mkAfter cfg.tags;
      advertiseRoutes = lib.mkAfter cfg.routes;
      useRoutingFeatures = lib.mkForce "server";
    };
  };
}
