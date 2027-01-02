{ ... }:

{
  imports = [
    ./base.nix
    ./home-manager.nix
    ./bash.nix
    ./homebrew.nix
    ./graphical
    ./ssh.nix
    ./headless.nix
    ./tailnet.nix
    ./build-machine.nix
    ./cache-client.nix
  ];
}
