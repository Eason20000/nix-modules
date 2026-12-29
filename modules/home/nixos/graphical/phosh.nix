{ ... }:

{
  # Phosh applications come from the system-side GNOME core-apps preset.
  # Only persist their user data here.
  my.home.impermanence.extraDirectories = [
    ".config/epiphany"
    ".local/share/epiphany"
    ".cache/epiphany"
    ".config/evolution"
    ".local/share/evolution"
    ".local/share/stevia/rime"
  ];
}
