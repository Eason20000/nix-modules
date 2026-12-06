{
  config,
  lib,
  ...
}:

let
  cfg = config.my.nixos.headscale;

  portSuffix = lib.optionalString (cfg.port != 443) ":${toString cfg.port}";
in
{
  options.my.nixos.headscale = {
    enable = lib.mkEnableOption "Headscale coordination server";

    domain = lib.mkOption {
      type = lib.types.str;
      example = "headscale.example.com";
      description = ''
        Public name clients use for the control server. It must resolve to
        this host and match the TLS certificate.
      '';
    };

    port = lib.mkOption {
      type = lib.types.port;
      default = 8443;
      description = ''
        TLS port for the control server and the embedded DERP endpoint. 443
        is often blocked on residential lines; a high port avoids ACME
        HTTP-01/TLS-ALPN-01 and still works with Tailscale clients.
      '';
    };

    address = lib.mkOption {
      type = lib.types.str;
      default = "0.0.0.0";
      description = "Listen address. Keep the default so remote clients can reach it.";
    };

    tls = {
      certPath = lib.mkOption {
        type = lib.types.path;
        description = ''
          Certificate chain. Headscale reads it at startup, so a renewal
          must restart the service.
        '';
      };
      keyPath = lib.mkOption {
        type = lib.types.path;
        description = "Private key matching tls.certPath.";
      };
    };

    policyPath = lib.mkOption {
      type = lib.types.nullOr lib.types.path;
      default = null;
      description = ''
        HuJSON/JSON policy file. Generate it with my.lib.mkHeadscalePolicy and
        reload Headscale after it changes. When null, Headscale applies its
        default allow-all policy.
      '';
    };

    derp = {
      enable = lib.mkOption {
        type = lib.types.bool;
        default = true;
        description = ''
          Serve an embedded DERP region. The upstream DERP map is never
          fetched: derp.urls is always empty, so the tailnet does not depend
          on an external control plane.
        '';
      };
      regionCode = lib.mkOption {
        type = lib.types.str;
        default = "home";
      };
      regionName = lib.mkOption {
        type = lib.types.str;
        default = "Home";
      };
      stunPort = lib.mkOption {
        type = lib.types.port;
        default = 3478;
        description = "UDP port for STUN. Open it, or rely on direct connections.";
      };
    };

    magicDns = {
      enable = lib.mkOption {
        type = lib.types.bool;
        default = true;
      };
      baseDomain = lib.mkOption {
        type = lib.types.str;
        default = "";
        example = "tailnet.example.com";
        description = ''
          MagicDNS suffix. Must differ from `domain`; hostnames become
          `hostname.baseDomain`.
        '';
      };
      overrideLocalDns = lib.mkOption {
        type = lib.types.bool;
        default = false;
        description = ''
          Let clients override their local DNS with the servers below. Keep
          it false when a transparent proxy (mihomo) owns port 53; resolving
          MagicDNS then needs a matching TUN/route exclusion.
        '';
      };
      nameservers = lib.mkOption {
        type = lib.types.listOf lib.types.str;
        default = [ ];
        example = [ "1.1.1.1" ];
        description = "Global resolvers advertised to clients. Required when overrideLocalDns is true.";
      };
    };

    extraRecords = lib.mkOption {
      type = lib.types.listOf (
        lib.types.submodule {
          options = {
            name = lib.mkOption { type = lib.types.str; };
            type = lib.mkOption {
              type = lib.types.enum [
                "A"
                "AAAA"
              ];
            };
            value = lib.mkOption { type = lib.types.str; };
          };
        }
      );
      default = [ ];
      example = [
        {
          name = "nas";
          type = "A";
          value = "192.168.1.10";
        }
      ];
      description = ''
        Extra MagicDNS records, typically a LAN service reached through a
        subnet router.
      '';
    };

    openFirewall = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = "Open the control and STUN ports in the local firewall.";
    };
  };

  config = lib.mkIf cfg.enable {
    assertions = [
      {
        assertion = cfg.magicDns.enable -> cfg.magicDns.baseDomain != "";
        message = "my.nixos.headscale.magicDns.baseDomain must be set when MagicDNS is enabled.";
      }
      {
        assertion = cfg.magicDns.baseDomain != cfg.domain;
        message = "my.nixos.headscale.magicDns.baseDomain must differ from my.nixos.headscale.domain.";
      }
      {
        assertion = cfg.magicDns.overrideLocalDns -> cfg.magicDns.nameservers != [ ];
        message = "my.nixos.headscale.magicDns.nameservers must not be empty when overrideLocalDns is true.";
      }
    ];

    services.headscale = {
      enable = true;
      address = cfg.address;
      port = cfg.port;

      settings = lib.mkMerge [
        {
          server_url = "https://${cfg.domain}${portSuffix}";
          tls_cert_path = cfg.tls.certPath;
          tls_key_path = cfg.tls.keyPath;

          derp = {
            # Never fetch the upstream DERP map.
            urls = [ ];
            server = lib.mkIf cfg.derp.enable {
              enabled = true;
              region_code = cfg.derp.regionCode;
              region_name = cfg.derp.regionName;
              stun_listen_addr = "0.0.0.0:${toString cfg.derp.stunPort}";
            };
          };

          dns = {
            magic_dns = cfg.magicDns.enable;
            base_domain = cfg.magicDns.baseDomain;
            override_local_dns = cfg.magicDns.overrideLocalDns;
            nameservers.global = cfg.magicDns.nameservers;
          }
          // lib.optionalAttrs (cfg.extraRecords != [ ]) {
            extra_records = cfg.extraRecords;
          };
        }
        (lib.optionalAttrs (cfg.policyPath != null) {
          policy = {
            mode = "file";
            path = cfg.policyPath;
          };
        })
      ];
    };

    networking.firewall = {
      allowedTCPPorts = lib.optional cfg.openFirewall cfg.port;
      allowedUDPPorts = lib.optional (cfg.openFirewall && cfg.derp.enable) cfg.derp.stunPort;
    };
  };
}
