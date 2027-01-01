{
  config,
  lib,
  pkgs,
  ...
}:

let
  cfg = config.my.nixos.graphical;
  user = config.my.nixos.base.primaryUser;
in
{
  # Denial session, through the Denial flake's programs.denial module. On
  # desktop form GDM starts the selected Denial session. On mobile form
  # Denial owns its session profile and starts locked through greetd, since
  # there is no display manager authenticating the session.
  config = lib.mkIf (cfg.enable && cfg.type == "denial") {
    programs.denial.enable = true;

    environment.etc."denial/session.conf" = lib.mkIf (cfg.form == "mobile") {
      text = ''
        # Managed by my.nixos.graphical (type = "denial", form = "mobile").
        DENIAL_SHELL_PROFILE=mobile
      '';
    };

    services.greetd = lib.mkIf (cfg.form == "mobile") {
      enable = true;
      settings = {
        # greetd >= 0.10 requires default_session.command even when an
        # initial_session is configured; agreety is the bounded fallback
        # greeter if the initial session ever exits.
        default_session.command = "${pkgs.greetd}/bin/agreety";
        initial_session = {
          command = "${config.programs.denial.package}/bin/denial-session --start-locked";
          user = user;
        };
      };
    };

    users.users.${user}.extraGroups = lib.mkIf (cfg.form == "mobile") [
      "input"
      "render"
      "video"
      "audio"
    ];
  };
}
