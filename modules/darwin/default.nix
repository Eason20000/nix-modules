{ ... }:

{
  imports = [
    ./base.nix
    ./home-manager.nix
    ./bash.nix
    ./homebrew.nix
    ./desktop
    ./ssh.nix
    ./headless.nix
    ./tailnet.nix
    ./build-machine.nix
  ];
}
