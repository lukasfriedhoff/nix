# OpenCode 2.x from the upstream prebuilt binaries (npm @opencode/cli-<platform>).
# nixpkgs still ships the 1.x line, whose plugin API v2 plugins don't load
# against. Mirrors the wrapper of nixpkgs' opencode (ripgrep on PATH, no
# self-update). Drop once nixpkgs packages 2.x.
{
  lib,
  stdenv,
  fetchurl,
  makeWrapper,
  autoPatchelfHook,
  ripgrep,
  sysctl,
  darwin,
}:

let
  version = "2.4.5";

  sources = {
    aarch64-darwin = {
      platform = "darwin-arm64";
      hash = "sha256-bTV0NHsFYW2sppFT6jsOVxiTRmWCvmDCn1DnplG8B5o=";
    };
    x86_64-linux = {
      platform = "linux-x64";
      hash = "sha256-uCZ7Yg3Jb/Gwk8JaYBIm4xXDRrnrmlqwqL5YSayHHH4=";
    };
  };

  source =
    sources.${stdenv.hostPlatform.system}
      or (throw "opencode-v2: unsupported system ${stdenv.hostPlatform.system}");
in
stdenv.mkDerivation {
  pname = "opencode";
  inherit version;

  src = fetchurl {
    url = "https://registry.npmjs.org/@opencode/cli-${source.platform}/-/cli-${source.platform}-${version}.tgz";
    inherit (source) hash;
  };

  sourceRoot = "package";

  nativeBuildInputs = [
    makeWrapper
  ]
  ++ lib.optionals stdenv.hostPlatform.isLinux [ autoPatchelfHook ]
  ++ lib.optionals stdenv.hostPlatform.isDarwin [ darwin.sigtool ];

  buildInputs = lib.optionals stdenv.hostPlatform.isLinux [ stdenv.cc.cc.lib ];

  dontConfigure = true;
  dontBuild = true;
  # Bun single-file executable: stripping drops the embedded app payload.
  dontStrip = true;

  installPhase = ''
    runHook preInstall

    install -Dm755 bin/opencode $out/libexec/opencode
    makeWrapper $out/libexec/opencode $out/bin/opencode \
      --suffix PATH : ${lib.makeBinPath [ ripgrep ]} \
      ${lib.optionalString stdenv.hostPlatform.isDarwin "--prefix PATH : ${lib.makeBinPath [ sysctl ]}"} \
      --set OPENCODE_DISABLE_AUTOUPDATE true
    ln -s opencode $out/bin/opencode2

    runHook postInstall
  '';

  postFixup = lib.optionalString stdenv.hostPlatform.isDarwin ''
    codesign --force --sign - $out/libexec/opencode
  '';

  doInstallCheck = true;
  installCheckPhase = ''
    runHook preInstallCheck
    HOME=$TMPDIR $out/bin/opencode --version | grep -F ${version}
    runHook postInstallCheck
  '';

  meta = {
    description = "AI coding agent built for the terminal (2.x prebuilt)";
    homepage = "https://opencode.ai";
    license = lib.licenses.mit;
    sourceProvenance = [ lib.sourceTypes.binaryNativeCode ];
    platforms = builtins.attrNames sources;
    mainProgram = "opencode";
  };
}
