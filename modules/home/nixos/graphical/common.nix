{ ... }:

{
  dconf.enable = true;

  my.home.impermanence.extraDirectories = [
    ".config/dconf"
    ".local/share/keyrings"
  ];
}
