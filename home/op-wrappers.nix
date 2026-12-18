{
  config,
  lib,
  pkgs,
  nix-openclaw-tools,
  ...
}:

# The op-authed CLI wrapper family - one paradigm, one file. PATH-level
# shadows (not aliases/functions, so scripts, launchd, justfiles, and agent
# shells all get auth; the real binary must not be installed anywhere else
# or PATH order decides) that inject credentials from the operator vault via
# `op read` at call time. The env-var wrappers (gh, modal, wrangler, ntn,
# posthog-cli, gog) keep the credential in memory only. Two cannot:
#  - gcloud needs a key file: a 0600 mktemp file, removed by an EXIT trap.
#  - wacli needs its linked-device session.db in a 0700 state directory while
#    it runs; the file is removed after the run and survives only when the
#    write-back to 1Password failed (the next run's retry needs it).
#
# Shared shape: caller-set env vars win → agent-detect.sh maps agent CLIs to
# AGENT_SHELL → agent-op-env.sh arms the SA token in agent contexts and
# defines op_has_auth → op read (desktop-app auth, Touch ID, in the owner's own
# terminals) → exec the real binary. Both seams are interpolated
# (builtins.readFile) because wrapper callers may skip zshrc entirely.
# opAuth.package is the op they call: it selects local Connect for supported
# operator-vault reads when enabled; document operations and writes keep
# direct authentication.
# EVERY op call in here sits behind op_has_auth: with no auth source at all
# (the owner's own ssh shells on a headless machine) op prompts on /dev/tty
# and hangs headless callers, and 2>/dev/null does not suppress a prompt.
#
# No vault or item id lives here: the vault is opAuth.vaultId and each item is
# opAuth.items.<key>, set by the owner's config. Keys read by this file:
# github (field token), modal (token_id, token_secret), cloudflare, gcloud,
# notion, posthog, gog-oauth-client (credential), gog-personal and gog-bu
# (the gog token items), whatsapp-session (document).
#
# Exported via homeModules; consumers must pass `nix-openclaw-tools` through
# extraSpecialArgs (for gog).
let
  op = config.opAuth.package;
  items = config.opAuth.items;
  ref = item: field: "op://${config.opAuth.vaultId}/${items.${item}}/${field}";
  authSeams = ''
    ${builtins.readFile ./agent-detect.sh}
    ${builtins.readFile ./agent-op-env.sh}
  '';
  # The env-var wrappers' one shape: when any `unlessSet` variable is already
  # set the caller's credentials win; otherwise every `env` variable is read
  # from its op:// ref and exported only if all of them came back non-empty.
  # `run` is the tail that execs the real binary.
  mkOpEnvWrapper =
    {
      name,
      env,
      unlessSet,
      run,
      runtimeInputs ? [ ],
    }:
    let
      vars = builtins.attrNames env;
    in
    pkgs.writeShellApplication {
      inherit name;
      runtimeInputs = [ op ] ++ runtimeInputs;
      text = ''
        if [ -z "${lib.concatMapStrings (v: "\${${v}:-}") unlessSet}" ]; then
          ${authSeams}
          if op_has_auth; then
            ${lib.concatMapStringsSep "\n" (v: "${v}=\"$(op read '${env.${v}}')\"") vars}
            if ${
              lib.concatMapStringsSep " && " (v: "[ -n \"\$${v}\" ]") vars
            }; then export ${toString vars}; fi
          fi
        fi
        ${run}
      '';
    };
  # gogcli from the openclaw flake - tracks upstream releases; nixpkgs' copy
  # lags months behind at gog's weekly cadence.
  gogcliPkg = nix-openclaw-tools.packages.${pkgs.stdenv.hostPlatform.system}.gogcli;
  posthogCli = pkgs.callPackage ../pkgs/posthog-cli.nix { };
  # The gog wrapper's token step: prints a valid Google access token for gog's
  # OAuth client (logic and cache notes in gog-access-token.sh). Run only by
  # store path from the gog wrapper, never put on PATH.
  gogAccessToken = pkgs.writeShellApplication {
    name = "gog-access-token";
    runtimeInputs = [
      op
      pkgs.jq
      pkgs.curl
    ];
    text = ''
      ${authSeams}
      op_vault_id=${config.opAuth.vaultId}
      gog_item_personal=${items.gog-personal}
      gog_item_bu=${items.gog-bu}
      gog_client_item_id=${items.gog-oauth-client}
      ${builtins.readFile ./gog-access-token.sh}
    '';
  };
  # wacli (WhatsApp linked-device CLI) from its GitHub release - not in
  # nixpkgs or nix-openclaw-tools. Installed under libexec on purpose: the
  # `wacli` on PATH must be the wrapper below, never the raw binary.
  wacliBin = pkgs.stdenvNoCC.mkDerivation rec {
    pname = "wacli";
    version = "0.18.0";
    src = pkgs.fetchurl {
      url = "https://github.com/openclaw/wacli/releases/download/v${version}/wacli_${version}_universal_darwin_all.tar.gz";
      hash = "sha256-oKrqBuApgmsrYZAwc2sFXZMETovnjWJUl5jKGkU5QR0=";
    };
    sourceRoot = ".";
    dontStrip = true;
    installPhase = ''
      mkdir -p $out/libexec/wacli
      install -m755 wacli $out/libexec/wacli/wacli
    '';
    meta.platforms = [
      "aarch64-darwin"
      "x86_64-darwin"
    ];
  };
in
{
  imports = [
    ../modules/manual-steps.nix
    ./op-connect.nix
  ];
  xdg.dataFile."posthog/skills".source = "${posthogCli.skills}/skills";
  home.packages = [
    # Agent-wide PostHog access, using the existing broad personal API key.
    (pkgs.writeShellApplication {
      name = "posthog-cli";
      runtimeInputs = [ op ];
      text = ''
        ${authSeams}
        posthog_op_ref=${ref "posthog" "credential"}
        ${builtins.readFile ./posthog-auth.sh}
        exec ${posthogCli}/bin/posthog-cli "$@"
      '';
    })

    # gh, ALWAYS authed via 1Password (PAT item in the operator vault) - the
    # keyring is not used.
    (mkOpEnvWrapper {
      name = "gh";
      unlessSet = [
        "GH_TOKEN"
        "GITHUB_TOKEN"
      ];
      env.GH_TOKEN = ref "github" "token";
      run = ''exec ${pkgs.gh}/bin/gh "$@"'';
    })

    # modal, ALWAYS authed via 1Password (operator vault) - ~/.modal.toml is
    # never written. Inside a uv project the project's pinned modal wins; the
    # sentinel stops `uv run modal` re-entering this wrapper when the project
    # has no modal dependency.
    (mkOpEnvWrapper {
      name = "modal";
      runtimeInputs = [ pkgs.uv ];
      unlessSet = [ "MODAL_TOKEN_ID" ];
      env = {
        MODAL_TOKEN_ID = ref "modal" "token_id";
        MODAL_TOKEN_SECRET = ref "modal" "token_secret";
      };
      run = ''
        in_uv_project=0
        d=$PWD
        while [ "$d" != "/" ]; do
          if [ -f "$d/pyproject.toml" ]; then in_uv_project=1; break; fi
          d=$(dirname "$d")
        done
        if [ "$in_uv_project" = 0 ] || [ -n "''${_MODAL_WRAPPED:-}" ]; then
          exec uvx modal "$@"
        fi
        export _MODAL_WRAPPED=1
        exec uv run modal "$@"
      '';
    })

    # gog (Google CLI), wrapped with 1P-ONLY credential storage: gog itself
    # never sees a refresh token. gogAccessToken (above) owns the OAuth
    # refresh and its cache; gog runs in --access-token mode throughout
    # (bypasses stored tokens). The macOS keychain backend stays banned:
    # structurally broken for nix binaries (adhoc-signed, store path changes
    # each rebuild → ACL prompt flood). Caller-set GOG_ACCESS_TOKEN or GOG_HOME
    # bypasses everything (the consent bootstrap uses GOG_HOME; see the gog
    # skill). An explicitly requested profile requires its own token.
    (pkgs.writeShellApplication {
      name = "gog";
      text = ''
        if [ -z "''${GOG_ACCESS_TOKEN:-}''${GOG_HOME:-}" ]; then
          if at="$(${gogAccessToken}/bin/gog-access-token)"; then
            export GOG_ACCESS_TOKEN="$at"
          elif [ -n "''${GOG_PROFILE:-}" ]; then
            exit 4
          fi
        fi
        exec ${gogcliPkg}/bin/gog "$@"
      '';
    })

    # wacli (WhatsApp CLI, tier 2 of the whatsapp skill) with the linked-device
    # SESSION in 1Password, so one pairing serves every machine. A WhatsApp
    # linked device is Signal ratchet state that advances on every message -
    # it must have exactly ONE live copy, so the wrapper round-trips it:
    # fetch session.db from the opAuth.items.whatsapp-session document → run
    # wacli against a local store → write session.db back iff it changed →
    # remove the local session.db. Only session.db travels; wacli.db (its
    # message mirror) stays per machine. A failed write-back keeps session.db,
    # leaves an .unsynced marker and the next run pushes before pulling, so a
    # newer local session is never clobbered by the stale 1P copy. NEVER run
    # wacli on two machines at the same time - nothing here serializes
    # writers (ponytail: discipline, not a lock; add a 1P lock field if it
    # ever bites). Caller-set WACLI_STORE_DIR bypasses the round-trip
    # (local/manual store). Body in wacli.sh, test in tests/wacli.sh.
    (pkgs.writeShellApplication {
      name = "wacli";
      runtimeInputs = [
        op
        pkgs.sqlite
        pkgs.coreutils
      ];
      text = ''
        if [ -n "''${WACLI_STORE_DIR:-}" ]; then
          exec ${wacliBin}/libexec/wacli/wacli "$@"
        fi
        ${authSeams}
        wacli_bin=${wacliBin}/libexec/wacli/wacli
        op_vault_id=${config.opAuth.vaultId}
        wacli_item_id=${items.whatsapp-session}
        ${builtins.readFile ./wacli.sh}
      '';
    })

    # wrangler, ALWAYS authed via 1Password (the operator's Cloudflare API
    # token) - CLOUDFLARE_API_TOKEN takes precedence over wrangler's cached
    # OAuth config, so ~/.wrangler/config/default.toml is never written or read.
    # The token is account-scoped, so wrangler infers the account ID itself.
    (mkOpEnvWrapper {
      name = "wrangler";
      unlessSet = [ "CLOUDFLARE_API_TOKEN" ];
      env.CLOUDFLARE_API_TOKEN = ref "cloudflare" "credential";
      run = ''exec ${pkgs.wrangler}/bin/wrangler "$@"'';
    })

    # gcloud, ALWAYS authed via 1Password (GCP SA key item in the operator
    # vault). Replaces the brew gcloud-cli cask and the interactive-only op
    # plugin alias. The key JSON transits a 0600 mktemp file removed on exit
    # (same mechanism `op plugin run` uses internally); gcloud is not exec'd,
    # so the EXIT trap runs.
    (pkgs.writeShellApplication {
      name = "gcloud";
      runtimeInputs = [ op ];
      text = ''
        if [ -n "''${CLOUDSDK_AUTH_CREDENTIAL_FILE_OVERRIDE:-}''${GOOGLE_APPLICATION_CREDENTIALS:-}" ]; then
          exec ${pkgs.google-cloud-sdk}/bin/gcloud "$@"
        fi
        ${authSeams}
        keyfile="$(mktemp "''${TMPDIR:-/tmp}/gcloud-key-XXXXXX")"
        trap 'rm -f "$keyfile"' EXIT
        if op_has_auth; then
          op read '${ref "gcloud" "credential"}' > "$keyfile"
          [ -s "$keyfile" ] || exit 1
          export CLOUDSDK_AUTH_CREDENTIAL_FILE_OVERRIDE="$keyfile"
        fi
        ${pkgs.google-cloud-sdk}/bin/gcloud "$@"
      '';
    })

    # ntn (Notion CLI), ALWAYS authed via 1Password (the operator's Notion
    # internal-integration secret). NOTION_API_TOKEN overrides ntn's own
    # workspace login, which is deliberately never established - without this
    # wrapper every caller had to paste the op:// ref out of a skill.
    # The binary is a Homebrew cask (not in nixpkgs), so this execs it by
    # absolute path; the nix profile sorts ahead of Homebrew on PATH, so
    # plain `ntn` resolves to this wrapper.
    (mkOpEnvWrapper {
      name = "ntn";
      unlessSet = [ "NOTION_API_TOKEN" ];
      env.NOTION_API_TOKEN = ref "notion" "credential";
      run = ''exec "''${HOMEBREW_PREFIX:-/opt/homebrew}/bin/ntn" "$@"'';
    })
  ];

  # Human steps nix cannot do (rendered into MANUAL-<host>.md; verified by manual-check).
  manual.steps = {
    wacli-pairing = {
      title = "wacli WhatsApp linked-device pairing";
      owner = "wacli";
      body = ''
        One pairing shared by both Macs via 1Password: `wacli auth` in a terminal, scan the QR from
        the phone (WhatsApp → Linked devices → Link a device), Ctrl+C once the
        bootstrap sync idles. The wrapper (`op-wrappers.nix`) pushes the session to
        the "AI Agent WhatsApp Linked Device Session" document and pulls it before
        every run, so the mini needs no pairing of its own - just never run wacli
        on both machines at the same moment. If the phone is offline 14 days
        WhatsApp unlinks the device → re-run `wacli auth` anywhere.
      '';
      redo = "if WhatsApp unlinks the device (phone offline 14 days)";
    };
  };

}
