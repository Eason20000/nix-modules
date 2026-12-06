{
  config,
  lib,
  ...
}:

let
  cfg = config.my.nixos.tailnet;

  upFlags = [
    "--login-server=${cfg.loginServer}"
  ]
  ++
    lib.optional (cfg.tags != [ ] || cfg.router)
      "--advertise-tags=${
        lib.concatStringsSep "," (lib.unique (cfg.tags ++ lib.optionals cfg.router [ "tag:router" ]))
      }"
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
        must not depend on an interactive login. The consuming configuration
        supplies the file (for example from sops).
      '';
    };

    tags = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [ "tag:infra" ];
      description = ''
        Tags advertised at registration. Every entry must start with `tag:`.
        The default marks the host as infrastructure; `my.nixos.lanGateway`
        appends `tag:router`.
      '';
    };

    # Internal plumbing. Set by my.nixos.lanGateway; not part of the host API.
    router = lib.mkOption {
      type = lib.types.bool;
      default = false;
      internal = true;
    };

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
      {
        assertion = lib.all (tag: lib.hasPrefix "tag:" tag) cfg.tags;
        message = "my.nixos.tailnet.tags entries must start with `tag:`.";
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
  };
}
