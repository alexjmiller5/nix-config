{
  config,
  osConfig,
  lib,
  username,
  pkgs,
  ...
}:

# Shared home-manager base for every host. The package list lives in
# cli-tools.nix (exported via homeModules); this file adds only the
# machine-identity bits external consumers set themselves.
# machine-vault-git requires its options set per host; agent-config-links
# and op-wrappers are zero-config (op-wrappers needs nix-openclaw-tools in
# extraSpecialArgs).
{
  programs.nanogpt.enable = lib.mkDefault true;

  imports = [
    ../modules/manual-steps.nix
    ./macos/finder.nix
    ./git.nix
    ./git-signing.nix
    ./git-hooks.nix
    ./scripts.nix
    ./user-clipboard.nix
    ./cli-tools.nix
    ./mcp.nix
    ./op-wrappers.nix
    ./agent-config-links.nix
    ./agent-accounts.nix
    ./claude-plugins.nix
    ./codex.nix
    ./pi.nix
    ./nanogpt.nix
    ./machine-vault-git.nix
    ./people-sync-operator.nix
    ./hogs.nix
    ./finance-scrape.nix
    ./automatic-updates.nix
    ./log-rotation.nix
    ./rex-launcher.nix
    ./agent-machine.nix
    ./ai-agent.nix
    ./claude-rc.nix
    ./dev-tools.nix
    ./zsh.nix
    ./aliases/dev.nix
    ./aliases/ai.nix
    ./aliases/infra.nix
    ./spotify-player.nix
    ./ssh.nix
  ];

  # Both Macs use the full Finder profile, including desktop preferences.
  macos.finder.desktop.enable = true;

  home.file.".hushlogin".text = "";

  programs.user-clipboard.enable = true;

  services.session-recovery.enable = true;

  # Keep the shared iCloud ~/Desktop materialized (never evicted): symlink
  # targets and working clones live under it, and Session Recovery reads
  # their Git metadata from launchd, which cannot download dataless files.
  home.activation.pinDesktop = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
    # File Provider may store the flag as com.apple.fileprovider.pinned#PX.
    # ls lists the names even where macOS privacy denies xattr on Desktop.
    # In a background switch macOS may ask for Desktop access first, and ls
    # waits for the answer: give up so the switch finishes; the next one retries.
    if desktopFlags=$(${pkgs.coreutils}/bin/timeout -k 5 10 /bin/ls -ld@ "$HOME/Desktop"); then
      if [[ "$desktopFlags" != *com.apple.fileprovider.pinned* ]]; then
        /usr/bin/xattr -w com.apple.fileprovider.pinned 1 "$HOME/Desktop"
      fi
    else
      warnEcho "Could not read the Desktop folder's flags; left its iCloud pin as is"
    fi
  '';

  programs.hogs.sweep.enable = true;
  programs.compliance.enable = lib.mkDefault true;
  programs.places-sync.enable = true;
  # Agents publish iPhone builds to the cloud Install Page with their own
  # Access service token (AI Agent vault item, Install Page AGENTS.md).
  programs.ota-install = {
    enable = true;
    accessCommand = "op read op://4eeyrkqibibn7k4j6rz2fbzvxm/4traubnrpxfcap5futs6ooykvq/client-id && op read op://4eeyrkqibibn7k4j6rz2fbzvxm/4traubnrpxfcap5futs6ooykvq/client-secret";
  };

  services.log-rotation = {
    enable = true;
    labelPrefix = "com.${username}";
  };
  services.automatic-updates.enable = true;
  services.automatic-updates.labelPrefix = "com.${username}";

  # The operator vault and the items its CLI wrappers read, by stable ID.
  opAuth = {
    vaultId = "4eeyrkqibibn7k4j6rz2fbzvxm";
    items = {
      cloudflare = "mxxpo6neiz3grdyrjj7rv7nume";
      gcloud = "iqywn6he6twhyonw3fhnqmot5i";
      github = "spmkea5afgjzcekuahclmwowxq";
      gitguardian = "oezu63v4l5i7j6dy5iellelxju";
      gog-bu = "yw7xqkajftvkhtodswblptrcea";
      gog-oauth-client = "4x66lrvreiljbmepa6esgkyu2e";
      gog-personal = "jjc6xu22cew46e6zpyfdsdjv3e";
      modal = "2sfxybjpv3c3ohzxhf5qeken4a";
      notion = "nhsh73sfidj4cdowvbaayaq7tq";
      posthog = "mmwl3dsd7kbsfc62osuj43ovvm";
      spotify-oauth-client = "2gtd2wehp4iqhzhcswyvjiwlvu";
      spotify-player = "et2pkys6ffiobdbjshnz3xenpy";
      whatsapp-session = "rnq2u2njglpcgtgbaw3ijdcuau";
    };
  };

  # Local Connect for agent reads (agent-1password-auth op-connect). Each host adds its
  # own server item and token reference.
  opConnect = {
    enable = true;
    inherit (config.opAuth) vaultId;
  };

  # Explicit initial cloning only (home/machine-vault-git.nix). Each host adds
  # its own machine PAT reference; the PAT is read-only on patRepos, and the
  # public clones are anonymous.
  machineVaultGit = {
    patAuthFile = osConfig.age.secrets.machine-sa.path;
    patRepos = [
      "alexjmiller5/agent-config"
      "alexjmiller5/nix-secrets"
    ];
    companionRepos = {
      "alexjmiller5/agent-config" = config.agentConfig.path;
      "alexjmiller5/agent-config-public" = "${config.home.homeDirectory}/.config/agent-config-public";
      "alexjmiller5/nix-config" = "${config.home.homeDirectory}/.config/nix-config";
      "alexjmiller5/nix-secrets" = "${config.home.homeDirectory}/.config/nix-secrets";
    };
  };

  # Launchd labels follow com.alexmiller.<slug>; both hosts enable Connect.
  opConnect.label = "com.alexmiller.op-connect";

  # People Sync's hub credential, in its own project vault. The field labels
  # predate the Soma name; the 1Password fields keep them.
  peopleSyncOperator = {
    hubUrlReference = "op://ug25zl4cfxnyk7rnwkyhea752i/5xs6y3x5sxkhmvbjlredlpk7oi/LIFE_HUB_URL";
    hubTokenReference = "op://ug25zl4cfxnyk7rnwkyhea752i/5xs6y3x5sxkhmvbjlredlpk7oi/LIFE_HUB_TOKEN";
  };

  # Soma supplies the installed background runner and its CLI toggle.
  # Interactive agent auth remains separate; background credentials are
  # configured through `soma background enable` on each device.
  services.soma.enable = true;

  # Axon delivers to conversations and keeps their Rex tabs. A closed
  # conversation reopens on an account with usage left.
  programs.axon-tabs = {
    enable = true;
    helpers = true;
    settings = {
      claude_command = [
        "agent-account"
        "run"
        "claude"
      ];
      rex_reopen_session = "Default";
    };
  };

  services.vagus = {
    enable = true;
    environment = {
      # Every Mac's wakes are rows of the Soma `wakes` table.
      VAGUS_SOMA_COMMAND = builtins.toJSON [ (lib.getExe' config.services.soma.package "soma") ];
      VAGUS_LAPTOP_HOST = "macbook-air-tailscale";
      VAGUS_TRIGGER_ALIASES = builtins.toJSON { op-unlock = "unlock"; };
      VAGUS_UNLOCK_CHECK = ''
        case "$(op-unlock status)" in unlocked*) exit 0 ;; *) exit 1 ;; esac
      '';
      # A conversation has no open work when no open Soma task lists it.
      VAGUS_DONE_CHECK = ''
        case "$2" in "" | *[!A-Za-z0-9/._-]*) exit 1 ;; esac
        ${lib.getExe' config.services.soma.package "soma"} sql "SELECT count(*) AS n FROM tasks
          WHERE deleted_at IS NULL AND ifnull(status, ''') NOT IN ('Completed', 'Canceled')
          AND instr(agent_sessions, '$2')" | /usr/bin/grep -q '"n": 0$'
      '';
    };
  };

  # Both Macs use their own login Keychain with the hosted HTTPS origin.
  # Keep the origin and the command paired when changing the route.
  programs.cortex =
    let
      cortexWaiting = pkgs.writeShellScript "cortex-waiting" ''
        who=$(axon whoami 2>/dev/null) || exit 0
        agent=''${who%% *} rest=''${who#* }
        session=''${rest%% *}
        exec axon waiting "$agent" "$session" --source "hook-cortex-$CORTEX_REVIEW_ID" "$@"
      '';
    in
    {
      enable = true;
      url = "https://cortex.nqipomyrjb.workers.dev";
      proxyHeadersCommand = [
        (lib.getExe' config.programs.cortex.package "cortex")
        "macos-credentials"
        "read"
      ];
      # A finished page reaches its publisher through Dendrite and Axon; the
      # hooks only tell Axon the conversation is waiting on that page.
      replyToCommand = [
        "axon"
        "whoami"
      ];
      # Store paths, not shell text: session variables are expanded when a shell starts.
      publishHook = "${cortexWaiting} --kind review";
      closeHook = "${cortexWaiting} --clear";
    };

  # The generated configuration manual serializes option defaults after dropping
  # their store context. Use online option lookup; package man pages stay enabled.
  manual.manpages.enable = false;

  home.stateVersion = "25.05";
  home.username = username;
  home.homeDirectory = "/Users/${username}";

  # Human steps nix cannot do (rendered into MANUAL-<host>.md; verified by manual-check).
  manual.steps = {
    soma-background-sync = {
      title = "Soma login and background sync";
      owner = "soma";
      desktop = true;
      body = ''
        Nix installs Soma, its configuration and the login-time background runner
        through `home/common.nix` and Soma's Home Manager module. It does **not**
        restore the local Keychain entry or the user's sync toggle. A fresh machine
        starts with sync off; a normal Nix rebuild preserves an existing toggle.

        After the machine bootstrap, sign the Mac into Soma from its logged-in desktop
        Terminal (over Screen Sharing on the headless mini):

        ```sh
        soma login --name "<this Mac's name>"
        ```

        The command opens the Soma browser sign-in flow. Complete the email one-time
        code challenge and approve the displayed device. Soma stores the scoped device
        credential in macOS Keychain. This login does not enable background sync.

        Then opt into background sync explicitly:

        ```sh
        soma background enable
        ```

        If the browser did not open automatically, copy the URL printed by `soma login`
        into the signed-in browser. Run enrollment and the enable command in a Terminal
        attached to the logged-in desktop so macOS can authorize Keychain access. Do
        not recover or copy a Soma token through a machine vault, a service account, a
        shell literal, a file, Git or the Nix store.

        1. Let the background runner initialize and download the replica, then run:

           ```sh
           soma background status
           ```

           Verify `enabled: true`, `running: true`, a populated `last_success`,
           `last_error: null` and zero rejected rows in `stats`. `enabled` alone is
           not proof that data synced. Large first downloads take longer. Do not
           start a concurrent `soma sync` while the background round is running.
           Check status again after logout/login to verify automatic startup.

        If both Macs are lost, install Nix from GitHub and enroll each replacement
        through the Soma browser sign-in flow. The surviving Soma hub supplies synced
        schema, tables and history. Edits that never reached the hub need an
        independent backup; Nix cannot recover them. This procedure assumes the hub is
        healthy and reachable.
      '';
      verify = "soma background status | jq -e '.enabled and .running' >/dev/null";
      redo = "on a replacement machine";
    };
  };

}
