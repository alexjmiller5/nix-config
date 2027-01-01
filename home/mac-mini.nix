{
  config,
  osConfig,
  lib,
  pkgs,
  shared-album-reminders,
  ...
}:

# Mini home profile: full dev parity with the laptop at the shell level -
# shared base + dev toolbox + the laptop's shell (zsh/starship/all alias
# categories) + ssh config + the agent-config fan-out, so agents on the mini
# get the same skills, settings, AGENTS.md and hooks. What stays laptop-only
# is the interactive desktop layer (Hammerspoon, Hyper key, menu bar, VS Code).
#
# agent-config is cloned by bootstrap-companion-repos and synced by the same
# daily job as the laptop (home/agent-config-sync.nix): Claude memory written
# here is adopted into the repo and pushed. No iCloud is involved. Pushes
# auth via the AI Agent vault PAT (gh wrapper), same as the laptop.
{
  peopleSyncOperator.commTokenReference = "op://ug25zl4cfxnyk7rnwkyhea752i/5xs6y3x5sxkhmvbjlredlpk7oi/SOMA_COMM_HUB_TOKEN_MAC_MINI";

  # People Sync attaches to this machine's own shared agent Chrome.
  programs.people-sync.endpoint = "127.0.0.1:${toString osConfig.services.agent-chrome.port}";
  programs.bookmark-mirror.enable = true;
  # The mini's own Contacts hold only a handful of entries; `people-sync comm`
  # resolves message and call participants with the laptop's address book too.
  programs.people-sync.addressBookHost = "macbook-air-tailscale";

  programs.rex-server = {
    enable = true;
    resumeExactAgents = true;
    tailscaleHostname = "mac-mini-rex";
  };
  programs.rex-launcher.enable = true;

  # Silence the mini by default; the laptop keeps its own volume settings.
  macos.audioVolume = {
    labelPrefix = "com.${config.home.username}";
    output = 0;
    alert = 0;
  };

  # Quiet headless host; the laptop keeps its own notification preferences.
  macos.notificationPrefs.apps = {
    "com.apple.FaceTime" = {
      enable = false;
      flags = 312483854;
    };
    "com.apple.MobileSMS" = {
      enable = false;
      flags = 9523691530;
    };
    "com.apple.mobilephone" = {
      enable = false;
      flags = 278929422;
    };
  };

  services.automatic-updates = {
    host = "mac-mini";
    # Keep the two flake refreshes outside the same GitHub API quota window.
    systemUpdateHour = 12;
  };

  # This host is the storage-maintenance target; the laptop keeps pruning opt-in.
  programs.hogs.sweep.chromeIdleHours = 12;
  programs.hogs.sweep.pruneUvCache = true;
  programs.hogs.sweep.scratchRoots = [ "/private/tmp/claude-501/s" ];
  programs.hogs.sweep.scratchIdleHours = 24;

  imports = [
    shared-album-reminders.homeModules.default
    ./common.nix
    ./rex-server.nix
    ./mobile-traffic-capture.nix
    ./apple-agent.nix
    # Headless: no idle screen saver, so the desktop agents drive never locks.
    ./macos/screensaver.nix
    ./macos/audio-volume.nix
    ./macos/notification-prefs.nix
    ./heartbeat.nix
    ./agent-config-sync.nix
    ./simulator-prune.nix
  ];

  programs.mobile-traffic-capture.enable = true;

  # Continuous archival runs only on the always-on mini. The laptop does not
  # run a second consumer; the app's dedicated credential lives in Keychain.
  programs.page-archiver = {
    enable = true;
    service.enable = true;
    settings = {
      credential_command = [
        "/usr/bin/security"
        "find-generic-password"
        "-s"
        "page-archiver.hub"
        "-a"
        "4947e554-dd02-4d66-9046-3cbc1a4b3a67"
        "-w"
      ];
    };
  };

  # The name this Mac's wakes carry in the shared list.
  services.vagus.environment = {
    VAGUS_HOST = "mac-mini";
    # This Mac checks the schedule and due-date rows of the Soma triggers table.
    VAGUS_RULES = "1";
    # The worker's own PATH has no Axon; rules carry no caller environment.
    VAGUS_AXON_COMMAND = builtins.toJSON [ "/run/current-system/sw/bin/axon" ];
    # A due date starts at the rule's time of day where the newest location fix is.
    VAGUS_ZONE_COMMAND = builtins.toJSON [
      "/run/current-system/sw/bin/axon"
      "zone"
    ];
  };

  # Expected email goes to the agent working on its task. Mini only: agent
  # conversations and Axon run here.
  services.dendrite = {
    enable = true;
    url = "https://dendrite.nqipomyrjb.workers.dev";
    tokenCommand = [
      "/usr/bin/security"
      "find-generic-password"
      "-s"
      "dendrite"
      "-a"
      "mac-mini"
      "-w"
    ];
    claudeCommand = [
      "agent-account"
      "run"
      "claude"
    ];
    # A finished Cortex page goes to the conversation that published it.
    hooks.cortex = "Cortex page {key} is done. Read it with `cortex show {key}`, apply the answers, then `cortex close {key}`.";
    # Soma trigger rows name a source; this Mac has the command for each.
    watch = {
      enable = true;
      interval = 600;
      launchdLabel = "com.${config.home.username}.dendrite.watch";
      sources.messenger = [
        "${config.home.homeDirectory}/.claude/skills/marketplace-listing/scripts/marketplace-inbox"
      ];
    };
    worker = {
      enable = true;
      launchdLabel = "com.${config.home.username}.dendrite";
      path = "/etc/profiles/per-user/${config.home.username}/bin:/run/current-system/sw/bin:/opt/homebrew/bin:/usr/bin:/bin:/usr/sbin:/sbin";
    };
  };

  # Photos discovery runs only on the mini; the app owns its baseline and enrollment.
  services.shared-album-reminders = {
    enable = true;
    healthcheckUrlCommand = [
      "/usr/bin/security"
      "find-generic-password"
      "-s"
      "shared-album-reminders"
      "-a"
      "healthchecks"
      "-w"
    ];
  };

  # healthchecks.io check "mac-mini" (account: the primary Gmail, API key in
  # the AI Agent vault) emails when these pings stop for 5 minutes.
  services.heartbeat = {
    enable = true;
    urlFile = "${config.home.homeDirectory}/.config/nix-secrets/heartbeat/mac-mini";
  };

  # Soma's Healthchecks project check for the background sync runner
  # (10 min period, 90 min grace). The ping URL lives in the login Keychain
  # (service soma-heartbeat-url, stored with -A so rebuilds keep access).
  services.soma.watch.heartbeatCommand = ''/usr/bin/curl -fsS -m 8 -o /dev/null "$(/usr/bin/security find-generic-password -s soma-heartbeat-url -w)"'';

  # Only keyed hosts use this fallback. The private Tailscale SSH host
  # blocks disable the agent. The mini has no 1Password desktop socket.
  programs.ssh.settings."*".IdentityAgent = lib.mkForce "SSH_AUTH_SOCK";

  # Capability sheet this machine's agent sessions load (home/agent-machine.nix).
  agentMachine.profile = lib.mkDefault "mini";

  # Local Connect for this machine's agent reads (agent-1password-auth op-connect), its own
  # server and token: routine reads never touch the account SA quota.
  opConnect = {
    serverItemId = "5c5nayec7aqs6dai5l4amj725a";
    tokenOpRef = "op://${config.opAuth.vaultId}/uyrwaqz6v5k7z5py7d5u7fmp2u/credential";
  };

  # The agent Chrome (hosts/mac-mini.nix services.agent-chrome) is local here:
  # chrome-control drives 127.0.0.1:9222 directly, no ssh forward.
  programs.user-clipboard.targetHost = lib.mkDefault "macbook-air-tailscale";

  home.sessionVariables.CHROME_CONTROL_HOST = "local";
  # Same reach as AGENT_MACHINE: Rex panes here are non-login shells.
  programs.zsh.envExtra = lib.mkAfter "export CHROME_CONTROL_HOST=local\n";

  # Explicit initial cloning only (home/machine-vault-git.nix): the mini's
  # machine PAT is read-only on these repos. nix-config (public) +
  # nix-secrets make the mini self-sufficient for dev: /etc/nix-darwin
  # resolves (infra aliases), ssh host blocks resolve.
  machineVaultGit = {
    patOpRef = "op://g532a3e4zyqqrc7b2v3lhv4zmy/k55oo3omg6yvrjmj7akdjakrwm/credential";
  };

  # Pending write approvals pop up on the laptop (Hammerspoon opApprove.lua
  # watches this file); the phone uses op-approve over ssh.
  programs.op-broker = {
    enable = true;
    label = "com.alexmiller.op-broker";
    ownerName = "Alex";
    # The laptop's Secure Enclave approver key (op-approve-key pubkey); only it signs approvals.
    approvalPublicKey = "BHuKPMb8B2GSdYQXA0BKpE/8TTDB+oRDSzLYzJSbroeOI3/FmbPRLd2xz2ntfa5kOIVFSA5+YfrFmfW8aqALhLA=";
    notifyCommand = "ssh -o BatchMode=yes -o ConnectTimeout=5 macbook-air-tailscale 'mkdir -p ~/.local/state/op-approve && cat > ~/.local/state/op-approve/request'";
  };

  # Headless user auth for agents. Alex runs `op-unlock` from any ssh shell
  # (or answers the laptop prompt that `op-unlock request` raises) and the
  # session goes to op-broker, in memory only: reads run at once, every write
  # and `op run` waits for the laptop popup (Enter + Touch ID) or op-approve
  # with the account password (agent-1password-auth). The laptop's Hammerspoon
  # opUnlock.lua watches the request file.
  programs.op-unlock = {
    enable = true;
    requestCommand = "AGENT_SHELL=\"\${AGENT_SHELL:-claude}\" ssh -o BatchMode=yes -o ConnectTimeout=5 macbook-air-tailscale 'mkdir -p ~/.local/state/op-unlock && cat > ~/.local/state/op-unlock/request'";
  };

  # 30min after the laptop's run, so the two rarely race. Claude Code
  # rewrites claude/settings.json in place on this host (model, theme) and the
  # laptop is authoritative for that file, so this host's churn is dropped
  # rather than pushed. nix-secrets carries the private ssh host blocks: a new
  # peer alias must land here too, or ssh cannot resolve it on this machine.
  services.agent-config-sync = {
    enable = true;
    minute = 30;
    discardPaths = [ "claude/settings.json" ];
    pullOnlyRepos = [ "${config.home.homeDirectory}/.config/nix-secrets" ];
  };

  # Human steps nix cannot do (rendered into MANUAL-<host>.md; verified by manual-check).
  manual.steps = {
    call-relay-off = {
      title = "Disable iPhone call relay";
      owner = "macos-notifications";
      desktop = true;
      body = ''
        In Phone > Settings > Calls, turn off Calls from iPhone.
        Quit and reopen Phone, then verify that the switch remains off.
        This is native device calling state: Notification Center permissions
        do not disable call relay. A com.apple.TTY preference write alone does
        not change the Phone switch. Keep the Mac signed in for other services.
        Verify with an incoming cellular call while the iPhone is nearby on
        the same network: the iPhone should ring and this Mac should stay silent.
      '';
      redo = "on replacement machines or after re-enabling Calls from iPhone";
    };
    shared-album-reminders-access = {
      title = "Shared Album Reminders Photos access and enrollment";
      owner = "shared-album-reminders";
      desktop = true;
      body = ''
        Preserve the app's XDG baseline/adoption state when replacing the machine.
        Enroll its independently minted Soma credential using the installed app's
        `--enroll-token` interface from the logged-in desktop. Run the installed
        job in dry-run mode, then approve the Photos library prompt in Screen Sharing.
        macOS may identify the Nix launcher as `bash`; the permission covers the
        library although the app reads only shared-album metadata.
        Verify the launchd job `org.shared-album-reminders.daily` exits 0 and its
        log reports checked deduplication before disabling dry-run mode.
      '';
      verify = "launchctl print gui/$(id -u)/org.shared-album-reminders.daily | grep -q 'last exit code = 0'";
      redo = "on replacement machines, credential revocation, or a changed launcher identity";
    };
    people-sync-sessions = {
      title = "People Sync browser sessions";
      owner = "people-sync";
      desktop = true;
      body = ''
        Chrome owns saved social sessions. Sign in through the
        site's normal interface on a replacement machine or after session expiry.
        `people-sync-mini` supplies the local browser endpoint and state directory;
        it does not fetch credentials. For file capture, inject `~/.config/people-sync/operator.env` through desktop-auth
        `op run`, using `op-unlock` for direct mini operator access. From the laptop,
        forward only the required app values over SSH stdin, never an operator or
        CI service-account token. Soma's background runner syncs local table rows
        separately using its own enrolled credential. Do not run `soma sync` inside
        People Sync's file-token environment.
      '';
      redo = "after session expiry";
    };
    op-account = {
      title = "1Password CLI account (for op-unlock)";
      owner = "op-unlock";
      body = ''
        Once, over ssh, register the
        account on this machine so `op signin` works headlessly (no desktop app on
        the mini): `op account add --address my.1password.com --email <1P email>`
        - it prompts for the Secret Key and account password (password: the
        "1Password Account" item, Personal vault; Secret Key: 1Password app →
        account name in the sidebar → Manage Accounts → the account → Set Up
        Another Device, or the Emergency Kit PDF). Afterwards `op-unlock [hours]`
        from any ssh shell (phone terminal included) gives agent sessions
        time-boxed vault reads via `op-personal`, with each write or `op run`
        waiting for the laptop popup (Enter, then Touch ID) or `op-approve`
        with the account password; `op-unlock lock` ends
        it, `op-unlock status` checks. From an agent session here,
        `op-unlock request "<reason>"` pops the password prompt on the laptop
        (Hammerspoon `opUnlock.lua`); from a phone, run `op-unlock` in any ssh shell.
      '';
      verify = "op account list | grep -q my.1password.com";
    };
  };

}
