{
  config,
  lib,
  ...
}:

let
  cfg = config.my.nixos.tailnet;

  # Both `up` and `set` need it: `tailscale up --reset` clears RouteAll, so a
  # re-registration by tailscaled-autoconnect would otherwise leave the node
  # with accept-routes off until the set-flags unit runs again. The set flags
  # are kept for later toggles that do not go through `up`.
  upFlags = [
    "--reset"
    "--login-server=${cfg.loginServer}"
  ]
  ++ lib.optional cfg.acceptRoutes "--accept-routes"
  ++ lib.optional (
    cfg.advertiseRoutes != [ ]
  ) "--advertise-routes=${lib.concatStringsSep "," (lib.unique cfg.advertiseRoutes)}";

  setFlags = lib.optionals cfg.acceptRoutes [ "--accept-routes" ];
in
{
  options.my.nixos.tailnet = {
    enable = lib.mkEnableOption "Tailscale client pointed at a self-hosted control server";

    loginServer = lib.mkOption {
      type = lib.types.str;
      example = "https://headscale.example.com:8443";
      description = ''
        URL of the coordination server. Passed to `tailscale up
        --login-server`.
      '';
    };

    authKeyFile = lib.mkOption {
      type = lib.types.nullOr lib.types.path;
      default = null;
      description = ''
        File containing a pre-authorization key. Required: declarative hosts
        must not depend on an interactive login. Nodes register untagged, so
        the key must not carry tags; Headscale also rejects `--advertise-tags`
        on the client.
      '';
    };

    # Internal plumbing. Set by my.nixos.lanGateway; not part of the host API.
    acceptRoutes = lib.mkOption {
      type = lib.types.bool;
      default = true;
      internal = true;
    };

    advertiseRoutes = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [ ];
      internal = true;
    };

    useRoutingFeatures = lib.mkOption {
      type = lib.types.enum [
        "client"
        "server"
        "both"
      ];
      default = "client";
      internal = true;
    };

    openFirewall = lib.mkOption {
      type = lib.types.bool;
      default = false;
      internal = true;
    };
  };

  config = lib.mkIf cfg.enable {
    assertions = [
      {
        assertion = cfg.authKeyFile != null;
        message = "my.nixos.tailnet.authKeyFile must be set for declarative registration.";
      }
    ];

    # The tailnet is the trust boundary. Services may keep listening on
    # 0.0.0.0; the host firewall only accepts tailnet traffic, and the
    # Headscale policy decides which ports are reachable.
    networking.firewall.trustedInterfaces = lib.mkAfter [ "tailscale0" ];

    services.tailscale = {
      enable = true;
      authKeyFile = cfg.authKeyFile;
      useRoutingFeatures = cfg.useRoutingFeatures;
      openFirewall = cfg.openFirewall;
      extraUpFlags = upFlags;
      extraSetFlags = setFlags;
    };

    # tailscaled derives the node identity from its machine key, stored under
    # /var/lib/tailscale. An impermanent host recreates that directory on every
    # boot, so Headscale would see a brand-new node (new ID and tailnet address)
    # after each reboot. Persist it like the Headscale state.
    my.nixos.impermanence.extraDirectories = [
      {
        directory = "/var/lib/tailscale";
        mode = "0700";
      }
    ];
  };
}
