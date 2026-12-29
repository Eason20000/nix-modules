{ ... }:

{
  # Match GNOME Console (kgx) 51 default dark livery: #1c1c1f background,
  # #ffffff foreground, the same 16-color palette, and inverse cursor/selection.
  programs.alacritty = {
    enable = true;
    settings = {
      window.opacity = 1.0;
      colors = {
        primary = {
          background = "#1c1c1f";
          foreground = "#ffffff";
        };
        cursor = {
          text = "#1c1c1f";
          cursor = "#ffffff";
        };
        selection = {
          text = "#1c1c1f";
          background = "#ffffff";
        };
        normal = {
          black = "#241f31";
          red = "#c01c28";
          green = "#2ec27e";
          yellow = "#f5c211";
          blue = "#1e78e4";
          magenta = "#9841bb";
          cyan = "#0ab9dc";
          white = "#c0bfbc";
        };
        bright = {
          black = "#5e5c64";
          red = "#ed333b";
          green = "#57e389";
          yellow = "#f8e45c";
          blue = "#51a1ff";
          magenta = "#c061cb";
          cyan = "#4fd2fd";
          white = "#f6f5f4";
        };
      };
    };
  };
}
