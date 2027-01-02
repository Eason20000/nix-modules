{
  config,
  lib,
  inputs,
  my,
  ...
}:

let
  cfg = config.my.nixos.cacheClient;
in
{
  options.my.nixos.cacheClient = {
    enable = lib.mkEnableOption "using the cluster Nix cache published by my.nixos.ncps hosts" // {
      default = true;
    };

    servers = lib.mkOption {
      type = lib.types.listOf (
        lib.types.submodule {
          options = {
            url = lib.mkOption { type = lib.types.str; };
            publicKey = lib.mkOption { type = lib.types.str; };
          };
        }
      );
      readOnly = true;
      default = my.lib.queryNcpsServers inputs;
      description = ''
        Cluster caches discovered from hosts with `my.nixos.ncps.enable`, in
        declaration order. Empty when no cache host is enabled.
      '';
    };
  };

  config = lib.mkIf (cfg.enable && cfg.servers != [ ]) {
    nix.settings = {
      # Prepend rather than append so public paths go through the tailnet
      # pull-through cache before attempting cache.nixos.org directly.
      substituters = lib.mkBefore (map (s: s.url) cfg.servers);
      extra-trusted-public-keys = map (s: s.publicKey) cfg.servers;
    };
  };
}
