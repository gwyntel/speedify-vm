# 速網之面：取官方 deb（與 daemon 同版），補綴 WebKit 之殼而行。
{ lib
, stdenv
, dpkg
, fetchurl
, autoPatchelfHook
, makeWrapper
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

  nativeBuildInputs = [ dpkg autoPatchelfHook makeWrapper ];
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
    mkdir -p $out/share $out/bin
    cp -r usr/share/* $out/share/
    # 只用 webkit60 之殼；webkit40 與官方更新器無用，且其舊依賴不可補，故去之
    rm -f $out/share/speedifyui/speedify_ui_webkit40 $out/share/speedifyui/speedify_updater
    makeWrapper $out/share/speedifyui/speedify_ui_webkit60 $out/bin/speedifyui \
      --set WEBKIT_DISABLE_SANDBOX_THIS_IS_DANGEROUS 1 \
      --set WEBKIT_DISABLE_COMPOSITING_MODE 1 \
      --prefix GIO_EXTRA_MODULES : "${glib-networking}/lib/gio/modules" \
      --prefix XDG_DATA_DIRS : "$out/share:${gsettings-desktop-schemas}/share/gsettings-schemas/${gsettings-desktop-schemas.name}"
    runHook postInstall
  '';

  meta = with lib; {
    description = "Speedify client GUI (official deb repack)";
    homepage = "https://speedify.com/";
    platforms = [ "x86_64-linux" ];
    license = licenses.unfree;
    sourceProvenance = with sourceTypes; [ binaryNativeCode ];
  };
}
