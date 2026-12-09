{
  stdenvNoCC,
  fetchurl,
  undmg,
}:
stdenvNoCC.mkDerivation {
  pname = "rex-server";
  version = "1.0.1";
  src = fetchurl {
    url = "https://blob.superlogical.com/public/rex-app/stable-arm64/Rex-1.0.0-2275.dmg";
    sha256 = "c34b74e98ccdbeb318945534f23cb49330d9a45a3ec4d7e5d71f5db12479ab62";
  };
  nativeBuildInputs = [ undmg ];
  sourceRoot = ".";
  dontFixup = true;

  installPhase = ''
    mkdir -p "$out/libexec" "$out/bin"
    cp -R 'Rex.app/Contents/Helpers/Rex Server.rex' "$out/libexec/"
    ln -s '../libexec/Rex Server.rex/Contents/MacOS/rex' "$out/bin/rex"
  '';

  meta = {
    description = "Superlogical Rex terminal multiplexer server and CLI";
    homepage = "https://www.superlogical.com/rex";
    platforms = [ "aarch64-darwin" ];
    mainProgram = "rex";
  };
}
