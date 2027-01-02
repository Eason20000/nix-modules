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
  #   # Find the first tailnet-enabled host
  #   queryHosts inputs {
  #     pred  = h: h.config.my.nixos.tailnet.enable or false;
  #     map   = _: h: h.config.networking.hostName;
  #     first = true;
  #   }
  #   # => "example" | null
  #
  #   # Collect the LAN addresses of all hosts with a static address
  #   queryHosts inputs {
  #     pred = h: (h.config.my.nixos.net.address or null) != null;
  #     map  = _: h: lanAddress h.config;
  #   }
  #   # => [ "192.168.51.101" "192.168.51.102" ]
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

  # Collect every build machine exported by the flake's NixOS and Darwin
  # configurations. Builders declare themselves through
  # my.nixos.buildMachine.builder or my.darwin.buildMachine.{builder,linuxBuilder};
  # clients call this to build nix.buildMachines without a central host list.
  # `exclude` is normally the querying host's networking.hostName.
  queryBuildMachines =
    inputs:
    {
      exclude ? null,
    }:
    let
      keep = name: exclude == null || name != exclude;
      nixos = lib.filterAttrs (name: _: keep name) (inputs.self.nixosConfigurations or { });
      darwin = lib.filterAttrs (name: _: keep name) (inputs.self.darwinConfigurations or { });
      fromNixos = lib.concatLists (
        lib.mapAttrsToList (_: h: h.config.my.nixos.buildMachine.exports or [ ]) nixos
      );
      fromDarwin = lib.concatLists (
        lib.mapAttrsToList (_: h: h.config.my.darwin.buildMachine.exports or [ ]) darwin
      );
    in
    fromNixos ++ fromDarwin;

  # Collect every cluster Attic cache published by a NixOS host with
  # my.nixos.attic.enable and a non-empty public key. Each entry has the
  # cache URL, API endpoint, cache name and public key.
  queryAtticServers =
    inputs:
    let
      nixos = inputs.self.nixosConfigurations or { };
      servers = lib.filterAttrs (
        _: h: (h.config.my.nixos.attic.enable or false) && (h.config.my.nixos.attic.publicKey or "") != ""
      ) nixos;
    in
    lib.mapAttrsToList (_: h: {
      inherit (h.config.my.nixos.attic)
        endpoint
        cacheName
        publicKey
        ;
      url = h.config.my.nixos.attic.cacheUrl;
    }) servers;

  # LAN address of a NixOS host without the CIDR suffix, or null when
  # my.nixos.net.address is unset.
  lanAddress =
    osConfig:
    let
      address = osConfig.my.nixos.net.address or null;
    in
    if address != null then lib.head (lib.splitString "/" address) else null;

  # Build a Headscale policy document from structured inputs.
  # See lib/headscale-policy.nix for the accepted arguments.
  mkHeadscalePolicy = import ./headscale-policy.nix { inherit lib; };

}
