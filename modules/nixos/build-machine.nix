{
  config,
  lib,
  pkgs,
  inputs,
  my,
  ...
}:

let
  cfg = config.my.nixos.buildMachine;

  # Every builder in the flake declares itself; clients collect those
  # declarations and exclude their own hostname. Keep this lazy: it is only
  # forced when the client side is enabled.
  discoveredMachines = my.lib.queryBuildMachines inputs { exclude = config.networking.hostName; };

  # Nix always prefers remote builders over local builds (and a localhost
  # remote-builder entry deadlocks on the output lock). Builder hosts
  # therefore keep their own system local by excluding remote builders that
  # support that system; builders for other systems remain available.
  remoteMachines = lib.filter (
    m: !(cfg.builder.enable && builtins.elem pkgs.stdenv.hostPlatform.system m.systems)
  ) discoveredMachines;

  toBuildMachine =
    m:
    {
      inherit (m)
        hostName
        systems
        maxJobs
        speedFactor
        supportedFeatures
        mandatoryFeatures
        protocol
        sshUser
        ;
    }
    // lib.optionalAttrs (m.publicHostKey != null) { inherit (m) publicHostKey; }
    // lib.optionalAttrs (cfg.sshKeyFile != null) { sshKey = cfg.sshKeyFile; };
in
{
  options.my.nixos.buildMachine = {
    enable = lib.mkEnableOption "using the builders declared by other cluster hosts" // {
      default = true;
    };

    sshKeyFile = lib.mkOption {
      type = lib.types.nullOr lib.types.path;
      default = null;
      description = ''
        Private SSH key used by Nix to connect to remote builders. The
        consumer owns this path (for example a SOPS secret).
      '';
    };

    builder = {
      enable = lib.mkEnableOption "serving this host as a distributed Nix builder";

      hostName = lib.mkOption {
        type = lib.types.nullOr lib.types.str;
        default = null;
        description = ''
          Address clients use to reach this builder (for example its tailnet
          FQDN). Required when the builder role is enabled.
        '';
      };

      port = lib.mkOption {
        type = lib.types.port;
        default = 22;
        description = "SSH port clients use to reach this builder.";
      };

      systems = lib.mkOption {
        type = lib.types.listOf lib.types.str;
        default = [ pkgs.stdenv.hostPlatform.system ];
        description = "Systems this builder can build for.";
      };

      maxJobs = lib.mkOption {
        type = lib.types.ints.positive;
        default = 4;
        description = "Maximum number of concurrent build jobs advertised to clients.";
      };

      speedFactor = lib.mkOption {
        type = lib.types.ints.positive;
        default = 1;
        description = "Relative speed advertised to Nix' builder scheduler.";
      };

      supportedFeatures = lib.mkOption {
        type = lib.types.listOf lib.types.str;
        default = [ ];
        description = ''
          System features this builder really supports. Match the builder's
          own `nix show-config system-features`; do not advertise kvm unless
          the host has working /dev/kvm.
        '';
      };

      mandatoryFeatures = lib.mkOption {
        type = lib.types.listOf lib.types.str;
        default = [ ];
        description = "Features a derivation must require for this builder to be selected.";
      };

      protocol = lib.mkOption {
        type = lib.types.str;
        default = "ssh-ng";
        description = "Nix remote store protocol.";
      };

      sshUser = lib.mkOption {
        type = lib.types.str;
        default = "nix-builder";
        description = "SSH user clients use to reach this builder.";
      };

      publicHostKey = lib.mkOption {
        type = lib.types.nullOr lib.types.str;
        default = null;
        description = ''
          Base64-encoded SSH host public key of this builder, used by clients
          as `publicHostKey`. Required when the builder role is enabled.
        '';
      };

      authorizedKeys = lib.mkOption {
        type = lib.types.listOf lib.types.str;
        default = [ ];
        description = "SSH public keys allowed to use this builder as nix-builder.";
      };
    };

    # Internal normalized machine entries consumed by my.lib.queryBuildMachines.
    exports = lib.mkOption {
      type = lib.types.listOf lib.types.attrs;
      default = [ ];
      internal = true;
    };
  };

  config = lib.mkMerge [
    {
      my.nixos.buildMachine.exports = lib.optional (cfg.builder.enable && cfg.builder.hostName != null) {
        hostName = "${cfg.builder.hostName}:${toString cfg.builder.port}";
        inherit (cfg.builder)
          systems
          maxJobs
          speedFactor
          supportedFeatures
          mandatoryFeatures
          protocol
          sshUser
          publicHostKey
          ;
      };
    }

    (lib.mkIf cfg.builder.enable {
      assertions = [
        {
          assertion = cfg.builder.hostName != null;
          message = "my.nixos.buildMachine.builder.hostName must be set when the builder role is enabled.";
        }
        {
          assertion = cfg.builder.publicHostKey != null;
          message = "my.nixos.buildMachine.builder.publicHostKey must be set when the builder role is enabled.";
        }
        {
          assertion = cfg.builder.authorizedKeys != [ ];
          message = "my.nixos.buildMachine.builder.authorizedKeys must not be empty when the builder role is enabled.";
        }
      ];

      users.users.nix-builder = {
        isSystemUser = true;
        group = "nix-builder";
        openssh.authorizedKeys.keys = cfg.builder.authorizedKeys;
        useDefaultShell = true;
      };
      users.groups.nix-builder = { };
      nix.settings.trusted-users = [ "nix-builder" ];
    })

    (lib.mkIf cfg.enable {
      assertions = [
        {
          assertion = remoteMachines == [ ] || cfg.sshKeyFile != null;
          message = "my.nixos.buildMachine.sshKeyFile must be set when remote builders are discovered.";
        }
      ];

      nix.distributedBuilds = remoteMachines != [ ];
      nix.buildMachines = lib.map toBuildMachine remoteMachines;
      nix.settings = lib.optionalAttrs (remoteMachines != [ ]) {
        builders-use-substitutes = true;
      };
    })
  ];
}
