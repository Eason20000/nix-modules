{ ... }:

{
  xdg.configFile = {
    "ibus/rime/ibus_rime.custom.yaml".text = ''
      patch:
        style:
          horizontal: true
    '';
    "ibus/rime/default.custom.yaml".text = ''
      patch:
        schema_list:
          - schema: rime_ice
    '';
  };

  my.home.impermanence.extraDirectories = [ ".config/ibus/rime" ];
}
