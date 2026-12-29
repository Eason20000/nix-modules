{
  config,
  lib,
  pkgs,
  ...
}:

let
  cfg = config.my.nixos.graphical;
  phosh = config.services.desktopManager.phosh;
in
{
  config = lib.mkIf (cfg.enable && cfg.type == "phosh") {
    # Nixpkgs' Phosh module installs pkgs.stevia; use the Rime build for the
    # session OSK as well as the greeter.
    nixpkgs.overlays = lib.mkAfter [
      (final: _prev: {
        stevia = final.stevia-rime;
      })
    ];

    services.desktopManager.phosh = {
      enable = true;
      user = lib.mkDefault config.my.nixos.base.primaryUser;
      group = lib.mkDefault config.my.nixos.base.primaryUser;
    };

    # Phosh is a GNOME-based shell, so use the upstream GNOME application
    # preset rather than maintaining a second phone app list.
    services.gnome.core-apps.enable = true;

    # Upstream's Phosh module starts phosh-session directly on tty1 and
    # assumes no display manager. The session is launched either by GDM
    # (desktop form) or greetd/phrog (mobile form), so suppress the direct
    # unit.
    systemd.services.phosh.wantedBy = lib.mkForce [ ];

    # Nixpkgs' Phosh module pulls GNOME's service set through core-shell and
    # core-os-services. These desktop-only pieces are unused by Phosh.
    services.gnome = {
      gnome-initial-setup.enable = false;
      gnome-remote-desktop.enable = false;
      gnome-user-share.enable = false;
      rygel.enable = false;
    };

    environment.gnome.excludePackages = [
      pkgs.gnome-tour
      pkgs.gnome-extensions-app
      pkgs.gnome-software
    ];

    services.displayManager.phrog = lib.mkIf (cfg.form == "mobile") {
      enable = true;
      osk = {
        enable = true;
        package = pkgs.stevia-rime;
      };
    };

    environment.systemPackages = lib.optional (cfg.form == "mobile") pkgs.phosh-mobile-settings;

    # Panel DRM, input and audio access for the session user.
    users.users.${phosh.user}.extraGroups = [
      "input"
      "render"
      "video"
      "audio"
    ];
  };
}
