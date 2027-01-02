{
  config,
  lib,
  inputs,
  my,
  ...
}:

let
  cfg = config.my.darwin.atticClient;
in
{
  options.my.darwin.atticClient = {
    enable = lib.mkEnableOption "using the cluster Attic caches published by my.nixos.attic hosts" // {
      default = true;
    };

    servers = lib.mkOption {
      type = lib.types.listOf (
        lib.types.submodule {
          options = {
            url = lib.mkOption { type = lib.types.str; };
            endpoint = lib.mkOption { type = lib.types.str; };
            cacheName = lib.mkOption { type = lib.types.str; };
            publicKey = lib.mkOption { type = lib.types.str; };
          };
        }
      );
      readOnly = true;
      default = my.lib.queryAtticServers inputs;
      description = ''
        Cluster Attic caches discovered from hosts with `my.nixos.attic.enable`
        and a non-empty public key, in declaration order.
      '';
    };
  };

  config = lib.mkIf (cfg.enable && cfg.servers != [ ]) {
    nix.settings = {
      substituters = lib.mkBefore (map (s: s.url) cfg.servers);
      extra-trusted-public-keys = map (s: s.publicKey) cfg.servers;
    };
  };
}
