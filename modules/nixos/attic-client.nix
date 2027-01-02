{
  config,
  lib,
  pkgs,
  inputs,
  my,
  ...
}:

let
  cfg = config.my.nixos.atticClient;
  server = lib.head cfg.servers;

  atticConfig = pkgs.writeTextDir "attic/config.toml" ''
    default-server = "cluster"

    [servers.cluster]
    endpoint = "${server.endpoint}"
    token-file = "${toString cfg.watchStore.pushTokenFile}"
  '';
in
{
  options.my.nixos.atticClient = {
    enable = lib.mkEnableOption "using the cluster Attic caches published by my.nixos.attic hosts" // {
      default = true;
    };

    servers = lib.mkOption {
      type = lib.types.listOf (
        lib.types.submodule {
          options = {
            url = lib.mkOption { type = lib.types.str; };
            endpoint = lib.mkOption { type = lib.types.str; };
            cacheName = lib.mkOption { type = lib.types.str; };
            publicKey = lib.mkOption { type = lib.types.str; };
          };
        }
      );
      readOnly = true;
      default = my.lib.queryAtticServers inputs;
      description = ''
        Cluster Attic caches discovered from hosts with `my.nixos.attic.enable`
        and a non-empty public key, in declaration order.
      '';
    };

    watchStore = {
      enable = lib.mkEnableOption "pushing new Nix store paths to the cluster Attic cache";

      pushTokenFile = lib.mkOption {
        type = lib.types.nullOr lib.types.path;
        default = null;
        description = ''
          File containing an Attic push token. The consumer owns this path
          (for example a sops-nix secret). Required when watchStore is enabled.
        '';
      };

      ignoreUpstreamCacheFilter = lib.mkOption {
        type = lib.types.bool;
        default = true;
        description = ''
          Push paths that already carry an upstream cache signature too.
          This is required to archive paths substituted from cache.nixos.org
          and other upstream caches.
        '';
      };

      jobs = lib.mkOption {
        type = lib.types.ints.positive;
        default = 5;
        description = "Maximum number of parallel upload processes.";
      };
    };
  };

  config = lib.mkMerge [
    (lib.mkIf (cfg.enable && cfg.servers != [ ]) {
      nix.settings = {
        # Prepend so known paths are fetched from the tailnet cache before
        # the public upstream caches.
        substituters = lib.mkBefore (map (s: s.url) cfg.servers);
        extra-trusted-public-keys = map (s: s.publicKey) cfg.servers;
      };
    })

    (lib.mkIf (cfg.watchStore.enable && cfg.servers != [ ]) {
      assertions = [
        {
          assertion = cfg.watchStore.pushTokenFile != null;
          message = "my.nixos.atticClient.watchStore.pushTokenFile must be set when watchStore is enabled.";
        }
      ];

      systemd.services.attic-watch-store = {
        description = "Push new Nix store paths to the cluster Attic cache";
        after = [ "network-online.target" ];
        wants = [ "network-online.target" ];
        wantedBy = [ "multi-user.target" ];
        environment = {
          XDG_CONFIG_HOME = atticConfig;
        };
        serviceConfig = {
          Type = "simple";
          ExecStart =
            "${lib.getExe' pkgs.attic-client "attic"} watch-store ${server.cacheName}"
            + lib.optionalString cfg.watchStore.ignoreUpstreamCacheFilter " --ignore-upstream-cache-filter"
            + " -j ${toString cfg.watchStore.jobs}";
          Restart = "always";
          RestartSec = 5;
        };
      };
    })
  ];
}
