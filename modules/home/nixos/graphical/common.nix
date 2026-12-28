{ ... }:

{
  dconf.enable = true;

  # Keep desktop state that is not declarative in the persisted home: dconf
  # holds session settings, while the keyring stores application passwords.
  my.home.impermanence.extraDirectories = [
    ".config/dconf"
    ".local/share/keyrings"
  ];
}
