{
  config,
  lib,
  pkgs,
  ...
}:

let
  cfg = config.my.nixos.tailnet;

  localRouteRulesScript = pkgs.writeShellScript "tailnet-local-route-rules" (
    lib.concatStringsSep "\n" (
      lib.imap1 (
        i: cidr:
        let
          priority = toString (2499 + i);
        in
        ''
          ${pkgs.iproute2}/bin/ip rule del priority ${priority} to ${cidr} lookup main suppress_prefixlength 0 2>/dev/null || true
          ${pkgs.iproute2}/bin/ip rule add priority ${priority} to ${cidr} lookup main suppress_prefixlength 0
        ''
      ) cfg.localSubnets
    )
  );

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

    localSubnets = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [ ];
      example = [ "192.168.51.0/24" ];
      description = ''
        Destination CIDRs for which a priority-2500 IP rule looks up the main
        routing table while ignoring its default route. Linux Tailscale
        installs advertised subnet routes in table 52 ahead of main, so a
        host on a local LAN would otherwise send local LAN traffic through
        tailscale0. A connected LAN route in main wins when the host is on
        that subnet; off-LAN hosts fall through to Tailscale's table 52.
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

  config = lib.mkMerge [
    (lib.mkIf cfg.enable {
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

    })

    (lib.mkIf (cfg.enable && cfg.localSubnets != [ ]) {
      systemd.services.tailnet-local-route-priority = {
        description = "Prefer local routes over Tailscale routes for local subnets";
        wantedBy = [ "multi-user.target" ];
        after = [ "local-fs.target" ];
        before = [ "tailscaled.service" ];
        serviceConfig = {
          Type = "oneshot";
          RemainAfterExit = true;
          ExecStart = localRouteRulesScript;
        };
      };
    })
  ];
}
