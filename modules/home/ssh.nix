{
  config,
  lib,
  my,
  osConfig,
  inputs,
  ...
}:

let
  cfg = config.my.home.ssh;
  currentHost = osConfig.networking.hostName;

  blocks =
    let
      attrSets = my.lib.queryHosts inputs {
        pred =
          h: (h.config.my.nixos.tailnet.enable or false) && h.config.networking.hostName != currentHost;
        map =
          name: h:
          let
            r = h.config.my.nixos;
            aliasName = lib.toLower (lib.removePrefix "ESN20-" name);
            dnsName = lib.toLower name;
            hostName = if cfg.domain == "" then dnsName else "${dnsName}.${cfg.domain}";
            lan = my.lib.lanAddress h.config;

            runtime = {
              hostname = hostName;
              port = lib.head (r.ssh.ports or [ 22 ]);
            }
            // lib.optionalAttrs ((r.base.primaryUser or "") != "") {
              # The remote host's own primary user, not the local one.
              user = r.base.primaryUser;
            };

            rdu = {
              hostname = lan;
              port = r.remoteDiskUnlock.port;
              user = "root";
            };
          in
          {
            "${aliasName}" = runtime;
            "${name}" = runtime;
          }
          // lib.optionalAttrs ((r.remoteDiskUnlock.enable or false) && lan != null) {
            "${aliasName}.rdu" = rdu;
            "${name}.rdu" = rdu;
          };
      };
    in
    lib.foldl' (a: b: a // b) { } attrSets;
in
{
  options.my.home.ssh = {
    enable = lib.mkEnableOption "" // {
      default = my.lib.on osConfig "ssh";
    };

    domain = lib.mkOption {
      type = lib.types.str;
      default = "";
      description = ''
        MagicDNS suffix used for generated host aliases. When empty, the
        aliases use the short hostname and rely on the search domain.
      '';
    };
  };

  config = lib.mkIf cfg.enable {
    programs.ssh.enable = true;
    # The home-manager defaults match OpenSSH's built-in defaults; opt out
    # of the deprecated implicit config instead of duplicating them here.
    programs.ssh.enableDefaultConfig = false;
    programs.ssh.settings = blocks;
  };
}
