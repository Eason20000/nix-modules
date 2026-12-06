{
  config,
  lib,
  ...
}:

let
  cfg = config.my.nixos.headscale;
  port = 8443;
in
{
  options.my.nixos.headscale = {
    enable = lib.mkEnableOption "Headscale coordination server";

    domain = lib.mkOption {
      type = lib.types.str;
      example = "headscale.example.com";
      description = ''
        Public name clients use for the control server. It must resolve to
        this host and match the ACME certificate.
      '';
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

    acme = lib.mkOption {
      type = lib.types.submodule {
        options = {
          dnsProvider = lib.mkOption {
            type = lib.types.str;
            example = "route53";
            description = "Lego DNS provider code for the ACME DNS-01 challenge.";
          };
          environmentFile = lib.mkOption {
            type = lib.types.path;
            description = ''
              File with the provider credentials. Its group must be readable
              by the acme service, which runs with the headscale group.
            '';
          };
        };
      };
      description = ''
        ACME settings. Headscale serves TLS on 8443, so a DNS-01 certificate
        is issued and renewed by NixOS' security.acme module.
      '';
    };

    magicDns = {
      baseDomain = lib.mkOption {
        type = lib.types.str;
        example = "tailnet.example.com";
        description = ''
          MagicDNS suffix. Must differ from `domain`; hostnames become
          `hostname.baseDomain`.
        '';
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

    # Read by the private network defaults to build the client login URL.
    port = lib.mkOption {
      type = lib.types.port;
      default = port;
      internal = true;
    };
  };

  config = lib.mkIf cfg.enable {
    assertions = [
      {
        assertion = config.security.acme.acceptTerms;
        message = "my.nixos.headscale requires security.acme.acceptTerms = true.";
      }
      {
        assertion = cfg.magicDns.baseDomain != cfg.domain;
        message = "my.nixos.headscale.magicDns.baseDomain must differ from my.nixos.headscale.domain.";
      }
    ];

    security.acme.certs.${cfg.domain} = {
      dnsProvider = cfg.acme.dnsProvider;
      environmentFile = cfg.acme.environmentFile;
      group = "headscale";
      reloadServices = [ "headscale.service" ];
    };

    services.headscale = {
      enable = true;
      address = "0.0.0.0";
      port = cfg.port;

      settings = lib.mkMerge [
        {
          server_url = "https://${cfg.domain}:${toString cfg.port}";
          tls_cert_path = "/var/lib/acme/${cfg.domain}/fullchain.pem";
          tls_key_path = "/var/lib/acme/${cfg.domain}/key.pem";

          derp = {
            # Never fetch the upstream DERP map.
            urls = [ ];
            server = {
              enabled = true;
              region_id = 999;
              region_code = "home";
              region_name = "Home";
              stun_listen_addr = "0.0.0.0:3478";
            };
          };

          dns = {
            magic_dns = true;
            base_domain = cfg.magicDns.baseDomain;
            override_local_dns = false;
            nameservers.global = [ ];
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

    my.nixos.impermanence.extraDirectories = [
      {
        directory = "/var/lib/headscale";
        user = "headscale";
        group = "headscale";
        mode = "0750";
      }
      {
        directory = "/var/lib/acme";
        user = "acme";
        group = "acme";
        mode = "0750";
      }
    ];

    networking.firewall = {
      allowedTCPPorts = [ cfg.port ];
      allowedUDPPorts = [ 3478 ];
    };
  };
}
