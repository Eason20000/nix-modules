{
  config,
  lib,
  inputs,
  ...
}:

let
  cfg = config.my.nixos.comin;
in
{
  imports = [ inputs.comin.nixosModules.comin ];

  options.my.nixos.comin = {
    enable = lib.mkEnableOption "comin GitOps deployment from a Forgejo remote";

    remoteUrl = lib.mkOption {
      type = lib.types.str;
      description = "HTTPS Git URL comin polls for this host's configuration.";
    };

    branchName = lib.mkOption {
      type = lib.types.str;
      default = "master";
      description = "Branch to deploy.";
    };

    operation = lib.mkOption {
      type = lib.types.enum [
        "switch"
        "test"
        "boot"
      ];
      default = "switch";
      description = "switch-to-configuration operation for the deployed branch.";
    };

    username = lib.mkOption {
      type = lib.types.str;
      default = "";
      description = "HTTP basic-auth username paired with the access token.";
    };

    accessTokenPath = lib.mkOption {
      type = lib.types.nullOr lib.types.path;
      default = null;
      description = ''
        File containing a read-only repository access token. Comin reads it
        on every fetch, so rotation needs no restart. Required when enabled.
      '';
    };

    buildAttemptsLimit = lib.mkOption {
      type = lib.types.ints.unsigned;
      default = 3;
      description = "Build attempts before comin gives up (0 retries forever).";
    };

    pollerPeriod = lib.mkOption {
      type = lib.types.ints.positive;
      default = 60;
      description = "Seconds between remote polls.";
    };

    postDeploymentCommand = lib.mkOption {
      type = lib.types.nullOr lib.types.path;
      default = null;
      description = ''
        Script run by comin after each deployment (see upstream
        `services.comin.postDeploymentCommand` for the `COMIN_*` env).
      '';
    };

    persist = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = ''
        Persist `/var/lib/comin` through `my.nixos.impermanence`. Harmless
        when impermanence is disabled.
      '';
    };
  };

  config = lib.mkIf cfg.enable {
    assertions = [
      {
        assertion = cfg.accessTokenPath != null;
        message = "my.nixos.comin.accessTokenPath must be set when comin is enabled.";
      }
    ];

    nixpkgs.overlays = [ inputs.comin.overlays.default ];

    services.comin = {
      enable = true;
      buildAttemptsLimit = cfg.buildAttemptsLimit;
      postDeploymentCommand = cfg.postDeploymentCommand;
      remotes = [
        {
          name = "origin";
          url = cfg.remoteUrl;
          auth = {
            access_token_path = cfg.accessTokenPath;
          }
          // lib.optionalAttrs (cfg.username != "") {
            username = cfg.username;
          };
          branches.main = {
            name = cfg.branchName;
            operation = cfg.operation;
          };
          poller.period = cfg.pollerPeriod;
        }
      ];
    };

    my.nixos.impermanence.extraDirectories = lib.optional cfg.persist "/var/lib/comin";
  };
}
