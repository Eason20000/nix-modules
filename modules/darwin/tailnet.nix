{
  config,
  lib,
  pkgs,
  ...
}:

let
  cfg = config.my.darwin.tailnet;
  tailscale = config.services.tailscale.package;

  upFlags = [
    "--reset"
    "--login-server=${cfg.loginServer}"
  ]
  ++ lib.optional cfg.acceptRoutes "--accept-routes";

  # nix-darwin's services.tailscale only starts tailscaled; it has no login
  # options, so drive `tailscale up` from a oneshot. sops-install-secrets and
  # tailscaled are both RunAtLoad daemons, so wait for the key file and the
  # daemon socket instead of racing them.
  autoconnect = pkgs.writeShellApplication {
    name = "tailscale-autoconnect";
    runtimeInputs = [
      tailscale
      pkgs.coreutils
    ];
    text = ''
      key=${lib.escapeShellArg cfg.authKeyFile}

      for _ in {1..300}; do
        if [ -s "$key" ] && tailscale status >/dev/null 2>&1; then
          break
        fi
        sleep 1
      done

      if [ ! -s "$key" ]; then
        echo "tailscale-autoconnect: $key is missing" >&2
        exit 1
      fi

      exec tailscale up ${lib.escapeShellArgs upFlags} --auth-key="file:$key"
    '';
  };
in
{
  options.my.darwin.tailnet = {
    enable = lib.mkEnableOption "Tailscale client pointed at a self-hosted control server";

    loginServer = lib.mkOption {
      type = lib.types.str;
      example = "https://headscale.example.com:8443";
      description = ''
        URL of the coordination server. Passed to `tailscale up
        --login-server`.
      '';
    };

    authKeyFile = lib.mkOption {
      type = lib.types.nullOr lib.types.path;
      default = null;
      description = ''
        File containing a pre-authorization key. Required: declarative hosts
        must not depend on an interactive login. Nodes register untagged, so
        the key must not carry tags.
      '';
    };

    acceptRoutes = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = ''
        Pass `--accept-routes`, so routes advertised by a subnet router (such
        as a NAS behind the edge) are installed.
      '';
    };
  };

  config = lib.mkIf cfg.enable {
    assertions = [
      {
        assertion = cfg.authKeyFile != null;
        message = "my.darwin.tailnet.authKeyFile must be set for declarative registration.";
      }
    ];

    services.tailscale.enable = true;

    launchd.daemons.tailscale-autoconnect = {
      command = lib.getExe autoconnect;
      serviceConfig = {
        RunAtLoad = true;
        KeepAlive = false;
        StandardOutPath = "/var/log/tailscale-autoconnect.log";
        StandardErrorPath = "/var/log/tailscale-autoconnect.err";
      };
    };
  };
}
