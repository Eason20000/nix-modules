{
  config,
  lib,
  pkgs,
  ...
}:

let
  cfg = config.my.nixos.graphical;
in
{
  # GNOME session. GNOME Remote Desktop is deliberately not configured here:
  # current nixpkgs enables the daemon package dormantly through
  # services.gnome.core-os-services whenever the GNOME desktop manager is on,
  # but with no declarative configuration and no graphical.target want the
  # daemon never starts and no RDP listener exists.
  config = lib.mkIf (cfg.enable && cfg.type == "gnome") {
    services.desktopManager.gnome.enable = true;
    environment.gnome.excludePackages = [ pkgs.gnome-tour ];
    services.gnome.gnome-software.enable = lib.mkForce false;
  };
}
