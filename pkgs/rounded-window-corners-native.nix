{
  lib,
  stdenvNoCC,
  fetchFromGitHub,
  glib,
  gettext,
}:

stdenvNoCC.mkDerivation {
  pname = "gnome-shell-extension-rounded-window-corners-native";
  version = "51.4";

  extensionUuid = "rounded-window-corners@ztrahmet.github.io";

  src = fetchFromGitHub {
    owner = "ztrahmet";
    repo = "rounded-window-corners";
    rev = "v51.4";
    hash = "sha256-ZYGb15zSGinMeDGiqyiuqqG4wQaE3U89DTIjybZmyMk=";
  };

  nativeBuildInputs = [
    glib
    gettext
  ];

  installPhase = ''
    runHook preInstall
    uuid="rounded-window-corners@ztrahmet.github.io"
    dest="$out/share/gnome-shell/extensions/$uuid"
    mkdir -p "$dest"
    cp -r extension.js metadata.json prefs.js lib prefs LICENSE schemas "$dest"/
    glib-compile-schemas --strict "$dest/schemas"
    for po in po/*.po; do
      lang=$(basename "$po" .po)
      dir="$dest/locale/$lang/LC_MESSAGES"
      mkdir -p "$dir"
      msgfmt --check -o "$dir/$uuid.mo" "$po"
    done
    runHook postInstall
  '';

  meta = {
    description = "Rounds every window to match libadwaita, with live gtk.css styling";
    homepage = "https://github.com/ztrahmet/rounded-window-corners";
    license = lib.licenses.gpl3Plus;
    platforms = lib.platforms.linux;
  };
}
