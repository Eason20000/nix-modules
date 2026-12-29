{ ... }:

{
  programs.ghostty = {
    enable = true;
    systemd.enable = true;
    enableBashIntegration = true;
    # Match GNOME Console (kgx) 51 default dark livery: black-ish
    # background, white foreground, and inverse cursor/selection cells.
    themes.adwaita = {
      background = "1c1c1f";
      foreground = "ffffff";
      cursor-color = "ffffff";
      cursor-text = "1c1c1f";
      selection-background = "ffffff";
      selection-foreground = "1c1c1f";
      palette = [
        "0=241f31"
        "1=c01c28"
        "2=2ec27e"
        "3=f5c211"
        "4=1e78e4"
        "5=9841bb"
        "6=0ab9dc"
        "7=c0bfbc"
        "8=5e5c64"
        "9=ed333b"
        "10=57e389"
        "11=f8e45c"
        "12=51a1ff"
        "13=c061cb"
        "14=4fd2fd"
        "15=f6f5f4"
      ];
    };

  };

  xdg.configFile."ghostty/config".text = ''
    font-family = AdwaitaMono Nerd Font
    font-family = Noto Sans Mono CJK SC
    font-size = 11
    theme = adwaita
  '';
}
