{
  callPackage,
  librime,
  rime-data,
  rime-ice,
  stevia,
  symlinkJoin,
  ...
}:

let
  defaultCustom = builtins.toFile "default.custom.yaml" ''
    patch:
      schema_list:
        - schema: rime_ice
        - schema: luna_pinyin
      menu/page_size: 9
  '';
  rimeData = symlinkJoin {
    name = "stevia-rime-data";
    paths = [
      rime-data
      rime-ice
    ];
    postBuild = ''
      install -Dm644 ${defaultCustom} $out/share/rime-data/default.custom.yaml
    '';
  };
in
stevia.overrideAttrs (old: {
  pname = "stevia-rime";
  patches = (old.patches or [ ]) ++ [ ./0001-completers-add-Rime.patch ];
  buildInputs = (old.buildInputs or [ ]) ++ [ librime ];
  mesonFlags = (old.mesonFlags or [ ]) ++ [
    "-Drime=enabled"
    "-Drime_data_dir=${rimeData}/share/rime-data"
  ];
  passthru = (old.passthru or { }) // {
    inherit rimeData;
  };
})
