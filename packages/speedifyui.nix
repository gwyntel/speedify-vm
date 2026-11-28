# 速網之面：取官方 deb（與 daemon 同版），補綴 WebKit 之殼而行。
{ lib
, stdenv
, dpkg
, fetchurl
, autoPatchelfHook
, wrapGAppsHook3
, libgcc
, webkitgtk_6_0
, libnotify
, gsettings-desktop-schemas
, glib-networking
}:
stdenv.mkDerivation {
  pname = "speedifyui";
  version = "17.3.0-12956";          # 必與 pkgs.speedify 同版

  src = fetchurl {
    url = "https://apt.connectify.me/pool/main/s/speedifyui/speedifyui_17.3.0-12956_amd64.deb";
    hash = "sha256-VlJ4KzkV9ptCSyxMtRY8+WW6I/KvMC2jHBK29JaMyiA=";
  };

  nativeBuildInputs = [ dpkg autoPatchelfHook wrapGAppsHook3 ];
  buildInputs = [
    libgcc
    webkitgtk_6_0
    libnotify
    gsettings-desktop-schemas
    glib-networking
  ];

  # 官方 speedify_ui 腳本倚 ldconfig 與 /usr 路徑，NixOS 不宜；改直呼 webkit60 之殼
  installPhase = ''
    runHook preInstall
    mkdir -p $out
    cp -r usr/share $out/share
    mkdir -p $out/bin
    ln -s $out/share/speedifyui/speedify_ui_webkit60 $out/bin/speedifyui
    runHook postInstall
  '';

  preFixup = ''
    makeWrapperArgs+=(
      "--set WEBKIT_DISABLE_SANDBOX_THIS_IS_DANGEROUS 1"
      "--set WEBKIT_DISABLE_COMPOSITING_MODE 1"
    )
  '';

  meta = with lib; {
    description = "Speedify client GUI (official deb repack)";
    homepage = "https://speedify.com/";
    platforms = [ "x86_64-linux" ];
    license = licenses.unfree;
    sourceProvenance = with sourceTypes; [ binaryNativeCode ];
  };
}
