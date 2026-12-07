{
  lib,
  stdenvNoCC,
  fetchurl,
  makeWrapper,
  uv,
}:

stdenvNoCC.mkDerivation (finalAttrs: {
  pname = "reqcove";
  version = "1.3.1";

  src = fetchurl {
    url = "https://github.com/mh-mobile/reqcove/releases/download/v${finalAttrs.version}/reqcove_${finalAttrs.version}_darwin_arm64.tar.gz";
    hash = "sha256-hRjMR8ltXX0BTvBIbOdnoCEVOXTSArByitTJg6vUYUo=";
  };

  nativeBuildInputs = [ makeWrapper ];
  # Keep the upstream Developer ID signature intact.
  dontFixup = true;

  installPhase = ''
    runHook preInstall
    install -Dm755 reqcove "$out/libexec/reqcove"
    makeWrapper "$out/libexec/reqcove" "$out/bin/reqcove" \
      --prefix PATH : ${lib.makeBinPath [ uv ]}
    runHook postInstall
  '';

  doInstallCheck = true;
  installCheckPhase = ''
    runHook preInstallCheck
    "$out/bin/reqcove" version | grep -F "v${finalAttrs.version}"
    runHook postInstallCheck
  '';

  meta = {
    description = "On-demand Tailscale exit node for HTTP capture";
    homepage = "https://github.com/mh-mobile/reqcove";
    license = lib.licenses.mit;
    platforms = [ "aarch64-darwin" ];
    mainProgram = "reqcove";
  };
})
