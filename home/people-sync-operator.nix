{
  config,
  lib,
  pkgs,
  ...
}:

let
  # Keep the release signature intact so the native Keychain enrollment
  # can survive upgrades. The shared operator gog stays on its own path.
  signedGog = pkgs.stdenvNoCC.mkDerivation (finalAttrs: {
    pname = "gogcli-signed";
    version = "0.48.3";
    src = pkgs.fetchurl {
      url = "https://github.com/openclaw/gogcli/releases/download/v${finalAttrs.version}/gogcli_${finalAttrs.version}_darwin_${if pkgs.stdenv.hostPlatform.isAarch64 then "arm64" else "amd64"}.tar.gz";
      hash =
        if pkgs.stdenv.hostPlatform.isAarch64 then
          "sha256-rj3wQHEpDvviJuUzMw7yVeeLmKfC8AyviHuv02vKW64="
        else
          "sha256-mZzOKwXud+4Lyw7xW4tm4PwFkoXRGHxjNOqdRq5lVws=";
    };
    sourceRoot = ".";
    dontBuild = true;
    dontFixup = true;
    installPhase = ''
      install -Dm755 gog "$out/bin/gog"
    '';
    meta.platforms = lib.platforms.darwin;
  });

  contactsClient = pkgs.writeShellApplication {
    name = "people-sync-google";
    text = ''
      unset GOG_ACCESS_TOKEN GOG_ACCOUNT GOG_PROFILE GOG_QUOTA_PROJECT
      export GOG_HOME="''${XDG_CONFIG_HOME:-$HOME/.config}/people-sync/google-gog"
      export GOG_KEYRING_BACKEND=keychain
      export GOG_KEYRING_SERVICE_NAME=people-sync-contacts
      exec ${signedGog}/bin/gog --client people-sync "$@"
    '';
  };
in

# People Sync on both Macs: the app's own home module installs the CLI wrapped
# with the facts only this operator knows. Credentials are injected per run
# from operator.env (ID-based op refs); no secret value is evaluated by Nix,
# and the login credential commands stay unset (sites are signed into by hand
# in the shared Chrome).
# Each host supplies its independently enrolled communication credential reference;
# every other command keeps the existing file-scoped SOMA_HUB_TOKEN.
{
  options.peopleSyncOperator.commTokenReference = lib.mkOption {
    type = lib.types.str;
    description = "Reference to this host's independently enrolled communication credential.";
  };

  config = {
    home.packages = lib.optionals pkgs.stdenv.hostPlatform.isDarwin [ contactsClient ];

    programs.people-sync = {
      enable = true;
      # The mini's shared agent Chrome over the chrome-control ssh forward;
      # home/mac-mini.nix overrides this with the local port.
      endpoint = lib.mkDefault "127.0.0.1:9223";
    };

    xdg.configFile."people-sync/operator.env".text = lib.mkDefault ''
      SOMA_HUB_URL=op://ug25zl4cfxnyk7rnwkyhea752i/5xs6y3x5sxkhmvbjlredlpk7oi/LIFE_HUB_URL
      SOMA_HUB_TOKEN=op://ug25zl4cfxnyk7rnwkyhea752i/5xs6y3x5sxkhmvbjlredlpk7oi/LIFE_HUB_TOKEN
      NOTION_API_TOKEN=op://ug25zl4cfxnyk7rnwkyhea752i/5xs6y3x5sxkhmvbjlredlpk7oi/NOTION_API_TOKEN
      SOMA_COMM_HUB_TOKEN=${config.peopleSyncOperator.commTokenReference}
    '';
  };
}
