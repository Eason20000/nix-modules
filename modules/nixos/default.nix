{ ... }:

{
  imports = [
    ./base.nix
    ./data.nix
    ./desktop.nix
    ./headscale.nix
    ./impermanence.nix
    ./kmscon.nix
    ./lan-gateway.nix
    ./mcc-netboot.nix
    ./remote-disk-unlock.nix
    ./secure-boot.nix
    ./ssh.nix
    ./tailnet.nix
    ./virtualisation.nix
    ./waydroid.nix
    ./home-manager.nix
    ./hardware
    ./build-machine.nix
    ./norgb.nix
    ./static-ipv4.nix
    ./llama-cpp.nix
  ];
}
