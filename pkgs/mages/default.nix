{
  appimageTools,
  fetchurl,
  lib,
  stdenv,
}:

let
  pname = "mages";
  version = "5.6.2";

  # Upstream publishes one AppImage per architecture; the hashes match the
  # sha256 digests on the GitHub release.
  srcs = {
    x86_64-linux = {
      arch = "x86_64";
      hash = "sha256-Qyq+z9FmB/4JXgvNJ7lXtJ+tGyyIigbQItTlxJsBuWU=";
    };
    aarch64-linux = {
      arch = "aarch64";
      hash = "sha256-bj3p0sgKjc653s+OPeydYh8+iFEPXu614dgucxRT6LM=";
    };
  };

  inherit (stdenv.hostPlatform) system;
  srcInfo = srcs.${system} or (throw "mages: unsupported system ${system}");

  src = fetchurl {
    url = "https://github.com/mlm-games/Mages/releases/download/${version}/mages-${version}-${srcInfo.arch}.AppImage";
    inherit (srcInfo) hash;
  };

  appimageContents = appimageTools.extract { inherit pname version src; };
in
appimageTools.wrapType2 {
  inherit pname version src;

  # The AppImage is a jpackage bundle with its own JRE; wrapType2 provides
  # the FHS env it expects. Install the shipped desktop entry, AppStream
  # metadata and icon, and point Exec= at the wrapper instead of the bundled
  # `Mages` launcher name.
  extraInstallCommands = ''
    install -Dm444 ${appimageContents}/usr/share/applications/io.github.mlm_games.mages.desktop \
      -t $out/share/applications
    substituteInPlace $out/share/applications/io.github.mlm_games.mages.desktop \
      --replace-fail "Exec=Mages %U" "Exec=mages %U" \
      --replace-fail "StartupWMClass=Mages" "StartupWMClass=org-mlm-mages-DesktopMainKt"
    install -Dm444 ${appimageContents}/usr/share/metainfo/io.github.mlm_games.mages.metainfo.xml \
      -t $out/share/metainfo
    install -Dm444 ${appimageContents}/lib/Mages.png \
      $out/share/icons/hicolor/512x512/apps/mages.png
  '';

  meta = {
    description = "Matrix client built with Compose Multiplatform and the Matrix Rust SDK (upstream AppImage)";
    homepage = "https://github.com/mlm-games/Mages";
    license = lib.licenses.agpl3Only;
    platforms = builtins.attrNames srcs;
    mainProgram = "mages";
    sourceProvenance = with lib.sourceTypes; [
      binaryNativeCode
      binaryBytecode
    ];
  };
}
