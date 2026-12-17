{
  lib,
  stdenvNoCC,
  fetchFromGitHub,
}:

stdenvNoCC.mkDerivation (finalAttrs: {
  pname = "adw-xfwm4";
  version = "0-unstable-2023-01-24";

  src = fetchFromGitHub {
    owner = "FabianOvrWrt";
    repo = "adw-xfwm4";
    rev = "b0b163bac7d74e5c2d69451d9b1315389bb3c361";
    hash = "sha256-NSpISiwZQ9wt4lHNmA7lluOZiWPd9Dhe4i1iUTqg3Dg=";
  };

  dontBuild = true;

  installPhase = ''
    runHook preInstall
    mkdir -p $out/share/themes
    cp -r themes/* $out/share/themes/
    find $out/share/themes -name '*~' -delete
    runHook postInstall
  '';

  meta = {
    description = "Libadwaita window decoration theme for xfwm4";
    homepage = "https://github.com/FabianOvrWrt/adw-xfwm4";
    license = lib.licenses.lgpl21Only;
    platforms = lib.platforms.unix;
  };
})
