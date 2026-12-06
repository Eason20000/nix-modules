{ lib }:

rec {
  # Is this osConfig from a NixOS host?
  isNixOS = osConfig: osConfig.my ? nixos;

  # Is this osConfig from a Darwin host?
  isDarwin = osConfig: osConfig.my ? darwin;

  # Safely get a NixOS module's entire option set. Returns {} if not NixOS.
  nixos = osConfig: name: (osConfig.my.nixos or { }).${name} or { };

  # Safely get a NixOS module's enable flag. Returns false if not NixOS.
  on = osConfig: name: (nixos osConfig name).enable or false;

  # Safely get a Darwin module's entire option set. Returns {} if not Darwin.
  darwin = osConfig: name: (osConfig.my.darwin or { }).${name} or { };

  # Safely get a Darwin module's enable flag. Returns false if not Darwin.
  darwinOn = osConfig: name: (darwin osConfig name).enable or false;

  # Query across all NixOS hosts.
  #
  # Type: inputs -> { pred, map, first } -> value | [value] | null
  #
  # pred  = hostConfig -> bool       — filter which hosts to query
  # map   = hostname -> hostConfig -> value  — extract data from matching hosts
  # first = bool (default: false)    — true: return single result (or null);
  #                                    false: return list of results (nulls filtered)
  #
  # Examples:
  #
  #   # Find the host that owns the public name
  #   queryHosts inputs {
  #     pred  = h: h.config.my.nixos.base.publicHost or null != null;
  #     map   = _: h: h.config.my.nixos.base.publicHost;
  #     first = true;
  #   }
  #   # => "example.com" | null
  #
  #   # Collect the initrd SSH ports of all hosts with remote unlock
  #   queryHosts inputs {
  #     pred = h: h.config.my.nixos.remoteDiskUnlock.enable or false;
  #     map  = _: h: h.config.my.nixos.remoteDiskUnlock.port;
  #   }
  #   # => [ 2222 38422 ]
  queryHosts =
    inputs:
    {
      pred,
      map,
      first ? false,
    }:
    let
      all = inputs.self.nixosConfigurations or { };
      matching = lib.filterAttrs (_: h: pred h) all;
      mapped = lib.mapAttrsToList map matching;
    in
    if first then lib.head (mapped ++ [ null ]) else lib.filter (v: v != null) mapped;

  # LAN address of a NixOS host without the CIDR suffix, or null when the
  # host does not use my.nixos.staticIpv4.
  lanAddress =
    osConfig:
    let
      cfg = osConfig.my.nixos.staticIpv4 or { };
    in
    if (cfg.enable or false) && (cfg.address or null) != null then
      lib.head (lib.splitString "/" cfg.address)
    else
      null;

  # Initrd SSH port used by my.nixos.remoteDiskUnlock, or null when the
  # module is not enabled.
  rduPort = osConfig: osConfig.my.nixos.remoteDiskUnlock.port or null;

  # Build a Headscale policy document from structured inputs.
  # See lib/headscale-policy.nix for the accepted arguments.
  mkHeadscalePolicy = import ./headscale-policy.nix { inherit lib; };

}
