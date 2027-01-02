{
  config,
  lib,
  pkgs,
  ...
}:

let
  cfg = config.my.nixos.headscale;
  port = 8443;

  staticRecordsJson = pkgs.writeText "headscale-static-records.json" (
    builtins.toJSON cfg.extraRecords
  );

  dynamicLookupJson = pkgs.writeText "headscale-dynamic-lookups.json" (
    builtins.toJSON cfg.dynamicRecords
  );

  tailscaleBin =
    if config.services.tailscale.enable then
      lib.getExe' config.services.tailscale.package "tailscale"
    else
      lib.getExe' pkgs.tailscale "tailscale";

  # Resolves declared service names to the current tailnet IPs of their
  # target hosts at runtime and writes an atomic JSON file for Headscale to
  # watch. No tailnet address is baked into the Nix configuration.
  generateDynamicRecords = pkgs.writeShellScriptBin "headscale-generate-records" ''
    set -u
    target="${cfg.dynamicRecordsPath}"
    tmp="$(mktemp "$(dirname "$target")/.extra-records.json.tmp.XXXXXX")"
    trap 'rm -f "$tmp"' EXIT

    status="$(${tailscaleBin} status --json 2>/dev/null || true)"
    selfV4="$(${tailscaleBin} ip -4 2>/dev/null | head -n1 || true)"
    selfV6="$(${tailscaleBin} ip -6 2>/dev/null | head -n1 || true)"

    ${lib.getExe pkgs.jq} -n -S \
      --slurpfile static "${staticRecordsJson}" \
      --slurpfile lookups "${dynamicLookupJson}" \
      --arg status "$status" \
      --arg selfV4 "$selfV4" \
      --arg selfHost "${config.networking.hostName}" \
      --arg selfV6 "$selfV6" '
      def ip4: select(test("^[0-9]+(\\.[0-9]+){3}$"));
      def ip6: select(contains(":"));
      (($status | if . == "" then {} else fromjson end) as $st
       | ([$st.Self] + [($st.Peer // {} | values[])]) as $nodes
       | ($static[0] // [])
         + ([ $lookups[0][]
             | . as $want
             | ($want.hostName | ascii_downcase) as $target
             | ($nodes
                | map(select(
                    (((.HostName // "") | ascii_downcase) == $target)
                    or (((.DNSName // "") | ascii_downcase) | startswith($target + "."))))
                | .[0]) as $node
             | if $node == null then
                 if $want.hostName == $selfHost then
                   ([{ name: $want.name, type: "A", value: $selfV4 } | select($selfV4 != "")]
                    + [{ name: $want.name, type: "AAAA", value: $selfV6 } | select($selfV6 != "")])
                 else []
                 end
               else
                 (($node.TailscaleIPs // []) | map(ip4) | .[0]) as $v4
                 | (($node.TailscaleIPs // []) | map(ip6) | .[0]) as $v6
                 | ([{ name: $want.name, type: "A", value: $v4 } | select($v4 != null and $v4 != "")]
                    + [{ name: $want.name, type: "AAAA", value: $v6 } | select($v6 != null and $v6 != "")])
               end
         ] | flatten)
         | unique_by([.name, .type, .value])
         | sort_by([.name, .type, .value])
      )' > "$tmp"
    chmod 0640 "$tmp"
    chown headscale:headscale "$tmp" 2>/dev/null || true
    if ! cmp -s "$tmp" "$target" 2>/dev/null; then
      mv "$tmp" "$target"
      trap - EXIT
    fi
    exit 0
  '';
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

    dynamicRecords = lib.mkOption {
      type = lib.types.listOf (
        lib.types.submodule {
          options = {
            name = lib.mkOption {
              type = lib.types.str;
              description = "Fully qualified MagicDNS name to publish.";
            };
            hostName = lib.mkOption {
              type = lib.types.str;
              description = ''
                Target host whose current tailnet addresses are published
                for `name`. Resolved at runtime, never baked into Nix.
              '';
            };
          };
        }
      );
      default = [ ];
      description = ''
        Service names resolved to the current tailnet IPs of their target
        hosts at runtime. When non-empty, records are written to
        `dynamicRecordsPath` (which also carries `extraRecords`) and
        Headscale watches that file instead of using static `extra_records`.
      '';
    };

    dynamicRecordsPath = lib.mkOption {
      type = lib.types.str;
      default = "/var/lib/headscale/extra-records.json";
      description = "Path of the generated dynamic extra-records JSON file.";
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
          // lib.optionalAttrs (cfg.dynamicRecords == [ ] && cfg.extraRecords != [ ]) {
            extra_records = cfg.extraRecords;
          }
          // lib.optionalAttrs (cfg.dynamicRecords != [ ]) {
            extra_records_path = cfg.dynamicRecordsPath;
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

    systemd.tmpfiles.rules = lib.mkIf (cfg.dynamicRecords != [ ]) [
      "f ${cfg.dynamicRecordsPath} 0640 headscale headscale - []"
    ];

    systemd.services.headscale.serviceConfig.ExecStartPre = lib.mkIf (cfg.dynamicRecords != [ ]) [
      "+${lib.getExe generateDynamicRecords}"
    ];

    systemd.services.headscale-dns-records = lib.mkIf (cfg.dynamicRecords != [ ]) {
      description = "Refresh dynamic Headscale MagicDNS records from current tailnet IPs";
      after = [ "tailscaled.service" ];
      wants = [ "tailscaled.service" ];
      serviceConfig = {
        Type = "oneshot";
        ExecStart = lib.getExe generateDynamicRecords;
      };
    };

    systemd.timers.headscale-dns-records = lib.mkIf (cfg.dynamicRecords != [ ]) {
      wantedBy = [ "timers.target" ];
      timerConfig = {
        OnBootSec = "2min";
        OnUnitActiveSec = "5min";
        Unit = "headscale-dns-records.service";
      };
    };
  };
}
