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
  ++ lib.optional (
    cfg.tags != [ ]
  ) "--advertise-tags=${lib.concatStringsSep "," (lib.unique cfg.tags)}"
  ++ lib.optional (
    cfg.advertiseRoutes != [ ]
  ) "--advertise-routes=${lib.concatStringsSep "," (lib.unique cfg.advertiseRoutes)}"
  ++ lib.optionals cfg.ssh [ "--ssh" ]
  ++ cfg.extraUpFlags;

  setFlags = lib.optionals cfg.acceptRoutes [ "--accept-routes" ] ++ cfg.extraSetFlags;
in
{
  options.my.nixos.tailnet = {
    enable = lib.mkEnableOption "Tailscale client pointed at a self-hosted control server";

    loginServer = lib.mkOption {
      type = lib.types.str;
      example = "https://headscale.example.com";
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
        is responsible for supplying the file (for example from sops).
      '';
    };

    tags = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [ ];
      example = [ "tag:infra" ];
      description = ''
        Tags advertised at registration. Every entry must start with `tag:`.
        A tagged node is no longer a personal device, so access must be
        granted to the tag explicitly in the policy.
      '';
    };

    acceptRoutes = lib.mkOption {
      type = lib.types.bool;
      default = false;
      description = ''
        Accept subnet routes advertised by other nodes. Applied with
        `tailscale set --accept-routes`, so it also works on nodes that were
        registered interactively.
      '';
    };

    advertiseRoutes = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [ ];
      example = [ "192.168.1.10/32" ];
      description = ''
        Subnet routes to advertise. Prefer /32 entries over a whole LAN so
        the tailnet only sees the declared services.
      '';
    };

    ssh = lib.mkOption {
      type = lib.types.bool;
      default = false;
      description = ''
        Enable Tailscale SSH on the tailnet interface. This lets tailnet
        clients log in without an sshd listener on the underlay. The
        Headscale policy needs matching `ssh` rules.
      '';
    };

    useRoutingFeatures = lib.mkOption {
      type = lib.types.enum [
        "client"
        "server"
        "both"
      ];
      default = "client";
      description = ''
        Forwarded to services.tailscale.useRoutingFeatures. Set to `server`
        on a subnet router; the NixOS module then enables IP forwarding and
        a loose reverse-path check.
      '';
    };

    openFirewall = lib.mkOption {
      type = lib.types.bool;
      default = false;
      description = ''
        Open the local WireGuard port in the firewall. Only the edge or
        another directly reachable node needs this.
      '';
    };

    extraUpFlags = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [ ];
      description = "Extra flags appended to `tailscale up`.";
    };

    extraSetFlags = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [ ];
      description = "Extra flags appended to `tailscale set`.";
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
