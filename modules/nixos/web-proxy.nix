{
  config,
  lib,
  ...
}:

let
  cfg = config.my.nixos.webProxy;
in
{
  options.my.nixos.webProxy = {
    enable = lib.mkEnableOption "HTTPS reverse proxy for tailnet web services on this host";

    domain = lib.mkOption {
      type = lib.types.str;
      example = "tailnet.example.com";
      description = ''
        DNS suffix for public service names. Each service `<name>` is
        reachable as `https://<name>.<domain>/`.
      '';
    };

    certificateName = lib.mkOption {
      type = lib.types.str;
      default = "tailnet-wildcard";
      description = ''
        Name of the shared ACME certificate (`security.acme.certs.<name>`)
        issued for `*.<domain>`.
      '';
    };

    dnsProvider = lib.mkOption {
      type = lib.types.str;
      description = "Lego DNS-01 provider code for the wildcard certificate.";
    };

    credentialsEnvFile = lib.mkOption {
      type = lib.types.path;
      description = ''
        Environment file with DNS provider credentials for ACME. Its group
        must be readable by the acme service (group `nginx` here).
      '';
    };

    services = lib.mkOption {
      type = lib.types.attrsOf (
        lib.types.submodule {
          options = {
            backendAddress = lib.mkOption {
              type = lib.types.str;
              default = "127.0.0.1";
              description = "Loopback address of the backend service.";
            };
            backendPort = lib.mkOption {
              type = lib.types.port;
              description = "TCP port of the backend service.";
            };
            websocket = lib.mkEnableOption "proxy WebSocket upgrades to this service";
            extraConfig = lib.mkOption {
              type = lib.types.lines;
              default = "";
              description = "Additional Nginx location configuration.";
            };
          };
        }
      );
      default = { };
      description = ''
        Web services to publish as `https://<name>.<domain>/`. Backends are
        expected to listen only on loopback; this proxy is the only public
        tailnet entry point.
      '';
    };

    exports = lib.mkOption {
      type = lib.types.listOf (
        lib.types.submodule {
          options = {
            name = lib.mkOption { type = lib.types.str; };
            hostName = lib.mkOption { type = lib.types.str; };
          };
        }
      );
      readOnly = true;
      default = lib.mapAttrsToList (name: _: {
        inherit name;
        hostName = config.networking.hostName;
      }) cfg.services;
      description = ''
        Remaining service records for the Headscale host to turn into
        dynamic MagicDNS entries. Only `webProxy` services on this host are
        exported; the FQDN is added by the edge aggregator.
      '';
    };
  };

  config = lib.mkIf cfg.enable {
    security.acme.certs.${cfg.certificateName} = {
      domain = "*.${cfg.domain}";
      dnsProvider = cfg.dnsProvider;
      environmentFile = cfg.credentialsEnvFile;
      group = "nginx";
      reloadServices = [ "nginx.service" ];
    };

    services.nginx = {
      enable = true;
      recommendedProxySettings = true;
      virtualHosts = lib.mapAttrs (name: svc: {
        serverName = "${name}.${cfg.domain}";
        forceSSL = true;
        useACMEHost = cfg.certificateName;
        locations."/" = {
          proxyPass = "http://${svc.backendAddress}:${toString svc.backendPort}/";
          proxyWebsockets = svc.websocket;
          extraConfig = svc.extraConfig;
        };
      }) cfg.services;
    };
  };
}
