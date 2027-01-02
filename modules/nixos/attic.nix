{
  config,
  lib,
  pkgs,
  ...
}:

let
  cfg = config.my.nixos.attic;
in
{
  options.my.nixos.attic = {
    enable = lib.mkEnableOption "the cluster Attic binary cache server";

    hostName = lib.mkOption {
      type = lib.types.str;
      default = config.networking.hostName;
      example = "cache.tailnet.example";
      description = ''
        Hostname clients use for the Attic API and cache. Set the tailnet
        FQDN when the cache is exposed on the tailnet; the server listens on
        all interfaces and the tailnet module's trusted `tailscale0` interface
        is the access boundary.
      '';
    };

    port = lib.mkOption {
      type = lib.types.port;
      default = 8080;
      description = "TCP port the Attic API server listens on.";
    };

    cacheName = lib.mkOption {
      type = lib.types.str;
      default = "cluster";
      description = "Attic cache name created on this server.";
    };

    publicKey = lib.mkOption {
      type = lib.types.str;
      default = "";
      example = "cluster-1:...";
      description = ''
        Public signing key of the Attic cache. Attic generates the cache
        keypair on `attic cache create`; set this after the bootstrap step.
        Clients ignore a cache whose public key is empty.
      '';
    };

    environmentFile = lib.mkOption {
      type = lib.types.nullOr lib.types.path;
      default = null;
      description = ''
        Environment file with `ATTIC_SERVER_TOKEN_RS256_SECRET_BASE64`
        (for example a sops-nix template path). Required when enabled.
      '';
    };

    endpoint = lib.mkOption {
      type = lib.types.str;
      readOnly = true;
      default = "http://${cfg.hostName}:${toString cfg.port}/";
      description = "Attic API endpoint (always ends with a slash).";
    };

    cacheUrl = lib.mkOption {
      type = lib.types.str;
      readOnly = true;
      default = "${cfg.endpoint}${cfg.cacheName}";
      description = "Nix binary cache URL clients configure as a substituter.";
    };

    allowedHosts = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [
        cfg.hostName
        "${cfg.hostName}:${toString cfg.port}"
      ];
      description = "Allowed HTTP Host headers for the Attic API.";
    };

    gcInterval = lib.mkOption {
      type = lib.types.str;
      default = "12 hours";
      description = "How often Attic runs garbage collection.";
    };

    retentionPeriod = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
      example = "90 days";
      description = ''
        Default retention period for unaccessed objects. `null` leaves the
        Attic default (time-based GC disabled) so paths stay until a cache
        retention policy is configured.
      '';
    };

    persist = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = ''
        Persist `/var/lib/atticd` (SQLite database and local storage) through
        `my.nixos.impermanence`. Harmless when impermanence is disabled.
      '';
    };

    settings = lib.mkOption {
      type = (pkgs.formats.toml { }).type;
      default = { };
      description = ''
        Extra atticd settings merged over the defaults, passed through to
        `services.atticd.settings`. For example an S3 storage backend:

        `{ storage = { type = "s3"; bucket = "attic"; endpoint = "https://s3.example/"; region = "us-east-1"; }; }`

        S3 credentials come from `AWS_ACCESS_KEY_ID` /
        `AWS_SECRET_ACCESS_KEY` in the environment file. Top-level tables
        replace the defaults wholesale, except `garbage-collection` which is
        merged key-by-key.
      '';
    };

    memoryMax = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = "4G";
      example = "4G";
      description = ''
        `MemoryMax=` for atticd. `null` leaves it unbounded. A server that
        only receives explicit pushes should never grow without bound.
      '';
    };
  };

  config = lib.mkIf cfg.enable {
    assertions = [
      {
        assertion = cfg.environmentFile != null;
        message = "my.nixos.attic.environmentFile must be set when the Attic server is enabled.";
      }
    ];

    # Use a static user so the persisted state directory has a stable owner.
    users.users.atticd = {
      isSystemUser = true;
      group = "atticd";
      home = "/var/lib/atticd";
    };
    users.groups.atticd = { };

    services.atticd = {
      enable = true;
      environmentFile = cfg.environmentFile;
      user = "atticd";
      group = "atticd";
      settings = {
        listen = "[::]:${toString cfg.port}";
        api-endpoint = cfg.endpoint;
        allowed-hosts = cfg.allowedHosts;
        database.url = "sqlite:///var/lib/atticd/server.db?mode=rwc";
        storage = {
          type = "local";
          path = "/var/lib/atticd/storage";
        };
        garbage-collection = {
          interval = cfg.gcInterval;
        }
        // lib.optionalAttrs (cfg.retentionPeriod != null) {
          default-retention-period = cfg.retentionPeriod;
        };
      }
      // cfg.settings
      // {
        garbage-collection = {
          interval = cfg.gcInterval;
        }
        // lib.optionalAttrs (cfg.retentionPeriod != null) {
          default-retention-period = cfg.retentionPeriod;
        }
        // (cfg.settings.garbage-collection or { });
      };
    };

    systemd.services.atticd.serviceConfig = {
      DynamicUser = lib.mkForce false;
      StateDirectoryMode = "0700";
    }
    // lib.optionalAttrs (cfg.memoryMax != null) {
      MemoryMax = cfg.memoryMax;
    };

    systemd.tmpfiles.rules = [
      "d /var/lib/atticd 0700 atticd atticd -"
      "d /var/lib/atticd/storage 0700 atticd atticd -"
    ];

    my.nixos.impermanence.extraDirectories = lib.optional cfg.persist {
      directory = "/var/lib/atticd";
      user = "atticd";
      group = "atticd";
      mode = "0700";
    };
  };
}
