{
  config,
  lib,
  pkgs,
  inputs,
  my,
  ...
}:

let
  cfg = config.my.darwin.buildMachine;

  builderActive = cfg.builder.enable || cfg.linuxBuilder.enable;
  discoveredMachines = my.lib.queryBuildMachines inputs { exclude = config.networking.hostName; };

  transport = {
    hostName = "${cfg.builder.hostName}:${toString cfg.builder.port}";
    inherit (cfg.builder) sshUser publicHostKey;
  };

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
  options.my.darwin.buildMachine = {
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
      enable = lib.mkEnableOption "serving this Darwin host as a distributed Nix builder";

      uid = lib.mkOption {
        type = lib.types.nullOr lib.types.ints.positive;
        default = null;
        description = "UID of the Darwin nix-builder user. Required when either builder role is enabled.";
      };

      hostName = lib.mkOption {
        type = lib.types.nullOr lib.types.str;
        default = null;
        description = ''
          Address clients use to reach this host (for example its tailnet
          FQDN). Required when either builder role is enabled.
        '';
      };

      port = lib.mkOption {
        type = lib.types.port;
        default = 22;
        description = "SSH port clients use to reach this host.";
      };

      systems = lib.mkOption {
        type = lib.types.listOf lib.types.str;
        default = [ pkgs.stdenv.hostPlatform.system ];
        description = "Native Darwin systems this builder can build for.";
      };

      maxJobs = lib.mkOption {
        type = lib.types.ints.positive;
        default = 4;
        description = "Maximum number of concurrent native build jobs advertised to clients.";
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
          System features this Darwin builder really supports. Match
          `nix show-config system-features`; do not advertise Linux kvm here.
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
        description = "SSH user clients use to reach this host.";
      };

      publicHostKey = lib.mkOption {
        type = lib.types.nullOr lib.types.str;
        default = null;
        description = ''
          Base64-encoded SSH host public key of this host, used by clients as
          `publicHostKey`. Required when either builder role is enabled.
        '';
      };

      authorizedKeys = lib.mkOption {
        type = lib.types.listOf lib.types.str;
        default = [ ];
        description = "SSH public keys allowed to use this host as nix-builder.";
      };
    };

    # Darwin's SSH Service ACL (pam_sacl) rejects non-admin accounts such as
    # nix-builder unless they are allowed in com.apple.access_ssh. Consumers
    # must set services.openssh.allowUsers (keeping their own admin user) or
    # otherwise add nix-builder to that group.
    linuxBuilder = {
      enable = lib.mkEnableOption "an on-demand aarch64-linux builder VM via vzvm";

      systems = lib.mkOption {
        type = lib.types.listOf lib.types.str;
        default = [ "aarch64-linux" ];
        description = "Systems the VM advertises to clients.";
      };

      maxJobs = lib.mkOption {
        type = lib.types.ints.positive;
        default = 4;
        description = "Maximum number of concurrent build jobs the VM advertises.";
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
          System features the VM really supports. Do not advertise kvm unless
          nestedVirtualization is enabled and /dev/kvm works in the guest.
        '';
      };

      mandatoryFeatures = lib.mkOption {
        type = lib.types.listOf lib.types.str;
        default = [ ];
        description = "Features a derivation must require for this VM to be selected.";
      };

      protocol = lib.mkOption {
        type = lib.types.str;
        default = "ssh-ng";
        description = "Nix remote store protocol.";
      };

      cores = lib.mkOption {
        type = lib.types.ints.positive;
        default = 1;
        description = "Guest vCPU count.";
      };

      memorySize = lib.mkOption {
        type = lib.types.ints.positive;
        default = 3072;
        description = "Guest memory in MiB.";
      };

      diskSize = lib.mkOption {
        type = lib.types.ints.positive;
        default = 20480;
        description = "Guest writable data disk in MiB.";
      };

      idleTimeout = lib.mkOption {
        type = lib.types.nullOr (lib.types.ints.between 1 (7 * 24 * 60 * 60));
        default = 600;
        description = ''
          Seconds without an open forwarded connection before the guest is
          powered off and its memory returned. `null` keeps it running while
          vzvm runs.
        '';
      };

      ephemeral = lib.mkOption {
        type = lib.types.bool;
        default = false;
        description = ''
          Wipe the guest data disk when the launchd service starts. This does
          not control idle memory reclamation.
        '';
      };

      nestedVirtualization = lib.mkOption {
        type = lib.types.bool;
        default = false;
        description = ''
          Boot the guest at EL2 so it gets /dev/kvm. Requires macOS 15+ and
          M3 or newer; only advertise kvm/nixos-test when this is enabled.
        '';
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
      my.darwin.buildMachine.exports =
        lib.optionals (cfg.builder.enable && cfg.builder.hostName != null) [
          (
            transport
            // {
              inherit (cfg.builder)
                systems
                maxJobs
                speedFactor
                supportedFeatures
                mandatoryFeatures
                protocol
                ;
            }
          )
        ]
        ++ lib.optionals (cfg.linuxBuilder.enable && cfg.builder.hostName != null) [
          (
            transport
            // {
              inherit (cfg.linuxBuilder)
                systems
                maxJobs
                speedFactor
                supportedFeatures
                mandatoryFeatures
                protocol
                ;
            }
          )
        ];
    }

    (lib.mkIf builderActive {
      assertions = [
        {
          assertion = cfg.builder.hostName != null;
          message = "my.darwin.buildMachine.builder.hostName must be set when a builder role is enabled.";
        }
        {
          assertion = cfg.builder.publicHostKey != null;
          message = "my.darwin.buildMachine.builder.publicHostKey must be set when a builder role is enabled.";
        }
        {
          assertion = cfg.builder.authorizedKeys != [ ];
          message = "my.darwin.buildMachine.builder.authorizedKeys must not be empty when a builder role is enabled.";
        }
        {
          assertion = cfg.builder.uid != null;
          message = "my.darwin.buildMachine.builder.uid must be set when a builder role is enabled.";
        }
      ];
    })

    (lib.mkIf (builderActive && cfg.builder.uid != null) {
      users.users.nix-builder = {
        uid = cfg.builder.uid;
        shell = "/bin/zsh";
        isHidden = true;
        createHome = false;
        openssh.authorizedKeys.keys = cfg.builder.authorizedKeys;
      };
      # nix-darwin only creates users listed in knownUsers (and only runs
      # its user activation script when the list is non-empty).
      users.knownUsers = [ "nix-builder" ];
      nix.settings.trusted-users = [ "nix-builder" ];
    })

    (lib.mkIf cfg.linuxBuilder.enable {
      nix.linux-builder = {
        enable = true;
        package = pkgs.darwin.linux-builder-vz;
        inherit (cfg.linuxBuilder)
          systems
          maxJobs
          speedFactor
          supportedFeatures
          mandatoryFeatures
          protocol
          ephemeral
          ;

        config = {
          virtualisation.cores = cfg.linuxBuilder.cores;
          virtualisation.darwin-builder.memorySize = cfg.linuxBuilder.memorySize;
          virtualisation.darwin-builder.diskSize = cfg.linuxBuilder.diskSize;
          virtualisation.vz.idleTimeout = cfg.linuxBuilder.idleTimeout;
          # The guest only builds aarch64-linux; Rosetta is not installed and
          # the VM refuses to boot while Rosetta is enabled.
          virtualisation.vz.rosetta.enable = false;
          virtualisation.vz.nestedVirtualization = cfg.linuxBuilder.nestedVirtualization;
        };
      };
    })

    (lib.mkIf cfg.enable {
      assertions = [
        {
          assertion = discoveredMachines == [ ] || cfg.sshKeyFile != null;
          message = "my.darwin.buildMachine.sshKeyFile must be set when remote builders are discovered.";
        }
      ];

      nix.distributedBuilds = discoveredMachines != [ ];
      nix.buildMachines = lib.map toBuildMachine discoveredMachines;
      nix.settings = lib.optionalAttrs (discoveredMachines != [ ]) {
        builders-use-substitutes = true;
      };
    })
  ];
}
