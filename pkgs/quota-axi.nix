{
  lib,
  stdenv,
  fetchFromGitHub,
  nodejs,
  pnpm_11,
  pnpmConfigHook,
  fetchPnpmDeps,
  makeWrapper,
}:

stdenv.mkDerivation (finalAttrs: {
  pname = "quota-axi";
  version = "0.1.43";
  src = fetchFromGitHub {
    owner = "kunchenguid";
    repo = "quota-axi";
    tag = "quota-axi-v${finalAttrs.version}";
    hash = "sha256-+WP7FhGz1i3bxM80GBiXvJoM5SCpI/KFJI2BdY74IE8=";
  };
  pnpmDeps = fetchPnpmDeps {
    inherit (finalAttrs) pname version src;
    pnpm = pnpm_11;
    fetcherVersion = 4;
    hash = "sha256-dWRK3kNESr8osq8FDIVTeE4IcHAR/0lBudUZOrDXl9M=";
  };
  # Codex CLI >= 0.149 dropped the `untrusted` approval policy; upstream still
  # passes it (kunchenguid/quota-axi#177), so every Codex read fails.
  postPatch = ''
    substituteInPlace src/providers/codex.ts \
      --replace-fail '"-a", "untrusted"' '"-a", "never"'
    # Pi's ChatGPT login answers before the Codex CLI's. A caller naming a
    # CODEX_HOME asks about that login only, so Pi is skipped for it.
    substituteInPlace src/providers/codex.ts \
      --replace-fail 'piResolution = await dependencies.piCodexBroker.resolve();' \
        'piResolution = process.env.CODEX_HOME ? { status: "missing" } : await dependencies.piCodexBroker.resolve();'
    # The Keychain-grant marker is a record of a human approval, not a cache:
    # cache and state cleanups must not make Claude quota unreadable again.
    substituteInPlace src/lib/fs.ts \
      --replace-fail $'    cacheDirPath(),\n    `claude-keychain-access-granted' \
        $'    process.env.XDG_CONFIG_HOME || join(homedir(), ".config"),\n    "quota-axi",\n    `claude-keychain-access-granted'
  '';
  nativeBuildInputs = [
    nodejs
    pnpm_11
    pnpmConfigHook
    makeWrapper
  ];
  buildPhase = ''
    runHook preBuild
    pnpm run build
    pnpm prune --prod --ignore-scripts
    runHook postBuild
  '';
  installPhase = ''
    runHook preInstall
    mkdir -p $out/lib/quota-axi
    cp -r dist node_modules package.json $out/lib/quota-axi/
    makeWrapper ${lib.getExe nodejs} $out/bin/quota-axi \
      --add-flags $out/lib/quota-axi/dist/bin/quota-axi.js
    runHook postInstall
  '';
  meta = {
    description = "Report local Claude, Codex, Cursor, Copilot and other agent-provider quota windows";
    homepage = "https://github.com/kunchenguid/quota-axi";
    license = lib.licenses.mit;
    mainProgram = "quota-axi";
  };
})
