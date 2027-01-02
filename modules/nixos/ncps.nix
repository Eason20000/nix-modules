{
  config,
  lib,
  ...
}:

let
  cfg = config.my.nixos.ncps;
in
{
  options.my.nixos.ncps = {
    enable = lib.mkEnableOption "the cluster Nix binary cache proxy (ncps)";

    hostName = lib.mkOption {
      type = lib.types.str;
      default = config.networking.hostName;
      example = "cache.tailnet.example";
      description = ''
        Hostname clients use to reach this cache. Set the tailnet FQDN when
        the cache is exposed on the tailnet; the server listens on all
        interfaces and the tailnet module's trusted `tailscale0` interface is
        the access boundary.
      '';
    };

    port = lib.mkOption {
      type = lib.types.port;
      default = 8501;
      description = "TCP port the cache server listens on.";
    };

    addr = lib.mkOption {
      type = lib.types.str;
      default = ":8501";
      description = "Listen address passed to ncps.";
    };

    endpoint = lib.mkOption {
      type = lib.types.str;
      readOnly = true;
      default = "http://${cfg.hostName}:${toString cfg.port}";
      description = "Cache URL clients use as a substituter.";
    };

    uploadUrl = lib.mkOption {
      type = lib.types.str;
      readOnly = true;
      default = "${cfg.endpoint}/upload";
      description = ''
        URL for `nix copy --to` uploads. ncps serves the PUT verb under
        `/upload`; copies to the bare endpoint fail with HTTP 405.
      '';
    };

    publicKey = lib.mkOption {
      type = lib.types.str;
      default = "";
      example = "cache.example-1:...";
      description = ''
        Nix public key clients trust for cache signatures. The matching
        private key is supplied by `secretKeyPath`; consumers own both.
        Required when the cache role is enabled.
      '';
    };

    secretKeyPath = lib.mkOption {
      type = lib.types.nullOr lib.types.path;
      default = null;
      description = ''
        Path to the Nix binary-cache signing secret key (for example a SOPS
        secret path). Required when the cache role is enabled.
      '';
    };

    upstreams = lib.mkOption {
      type = lib.types.listOf (
        lib.types.submodule {
          options = {
            url = lib.mkOption {
              type = lib.types.str;
              description = "Upstream cache URL.";
            };
            publicKey = lib.mkOption {
              type = lib.types.str;
              description = "Public key used to verify the upstream cache.";
            };
          };
        }
      );
      default = [
        {
          url = "https://cache.nixos.org";
          publicKey = "cache.nixos.org-1:6NCHdD59X431o0gWypbMrAURkbJ16ZPMQFGspcDShjY=";
        }
      ];
      description = ''
        Upstream binary caches that ncps pulls through on a miss. The
        default is cache.nixos.org; consumers add other caches with their
        public keys.
      '';
    };

    dataDir = lib.mkOption {
      type = lib.types.str;
      default = "/var/lib/ncps";
      description = ''
        State directory owned by the ncps user. It holds the SQLite database,
        temporary downloads and the local NAR storage.
      '';
    };

    databaseURL = lib.mkOption {
      type = lib.types.str;
      default = "sqlite:${cfg.dataDir}/db/db.sqlite";
      description = "ncps database URL (SQLite only in this module).";
    };

    tempPath = lib.mkOption {
      type = lib.types.str;
      default = "${cfg.dataDir}/tmp";
      description = ''
        Download scratch directory. Kept under the persisted data directory
        rather than the tmpfs `/tmp` so large NARs do not consume RAM.
      '';
    };

    maxSize = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
      example = "150G";
      description = ''
        Size cap for the local cache; when set, LRU eviction is scheduled
        with `lruSchedule`. `null` means unlimited.
      '';
    };

    lruSchedule = lib.mkOption {
      type = lib.types.str;
      default = "0 2 * * *";
      description = "Cron schedule for LRU eviction (only used when `maxSize` is set).";
    };

    persist = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = ''
        Persist `dataDir` through `my.nixos.impermanence` on an impermanent
        host. Harmless on a host where impermanence is disabled.
      '';
    };

    allowPut = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = ''
        Allow PUT uploads under `/upload` (the tailnet is the trust
        boundary). Set to false for a read-only pull-through mirror.
      '';
    };

    signNarinfo = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = ''
        Re-sign served narinfos with this cache's key. Required for clients
        to trust pushed paths under `require-sigs = true`.
      '';
    };
  };

  config = lib.mkIf cfg.enable {
    assertions = [
      {
        assertion = cfg.publicKey != "";
        message = "my.nixos.ncps.publicKey must be set when the cache role is enabled.";
      }
      {
        assertion = cfg.secretKeyPath != null;
        message = "my.nixos.ncps.secretKeyPath must be set when the cache role is enabled.";
      }
    ];

    services.ncps = {
      enable = true;
      # Keep anonymous analytics off on the self-hosted cluster cache.
      analytics.reporting.enable = false;
      server.addr = cfg.addr;
      cache = {
        hostName = cfg.hostName;
        allowPutVerb = cfg.allowPut;
        signNarinfo = cfg.signNarinfo;
        secretKeyPath = cfg.secretKeyPath;
        databaseURL = cfg.databaseURL;
        tempPath = cfg.tempPath;
        storage.local = cfg.dataDir;
        upstream = {
          urls = map (u: u.url) cfg.upstreams;
          publicKeys = map (u: u.publicKey) cfg.upstreams;
        };
      }
      // lib.optionalAttrs (cfg.maxSize != null) {
        maxSize = cfg.maxSize;
        lru.schedule = cfg.lruSchedule;
      };
    };

    # The upstream ncps module puts tempPath in ReadWritePaths but creates
    # neither it nor the SQLite parent directory; on a fresh dataDir the
    # unit then fails during mount namespace setup (226/NAMESPACE).
    systemd.tmpfiles.rules = [
      "d ${cfg.dataDir} 0750 ncps ncps -"
      "d ${cfg.dataDir}/db 0750 ncps ncps -"
      "d ${cfg.tempPath} 0750 ncps ncps -"
    ];

    my.nixos.impermanence.extraDirectories = lib.optional cfg.persist {
      directory = cfg.dataDir;
      user = "ncps";
      group = "ncps";
      mode = "0750";
    };
  };
}
