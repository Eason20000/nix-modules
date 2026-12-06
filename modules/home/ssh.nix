{
  config,
  lib,
  my,
  osConfig,
  ...
}:

let
  cfg = config.my.home.ssh;
in
{
  options.my.home.ssh = {
    enable = lib.mkEnableOption "" // {
      default = my.lib.on osConfig "ssh";
    };
  };

  config = lib.mkIf cfg.enable {
    programs.ssh.enable = true;
    # The home-manager defaults match OpenSSH's built-in defaults; opt out
    # of the deprecated implicit config instead of duplicating them here.
    programs.ssh.enableDefaultConfig = false;
  };
}
