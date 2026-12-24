{
  config,
  lib,
  pkgs,
  username,
  ...
}:

# Shared base (stateVersion, unfree predicate, /etc/nix-darwin, brew zap, …)
# comes from modules/darwin-base.nix via mkHost.
let
  somaHubUrl = "https://soma.nqipomyrjb.workers.dev";
  # argv that prints one login Keychain secret
  keychain = service: account: [
    "/usr/bin/security"
    "find-generic-password"
    "-s"
    service
    "-a"
    account
    "-w"
  ];
in
{
  # Human steps nix cannot do render into MANUAL-mac-mini.md (modules/manual.nix).
  manual.host = "mac-mini";
  manual.docs = [
    "docs/machine-vaults.md"
    "docs/tcc.md"
    "https://github.com/alexjmiller5/agent-1password-auth/blob/main/docs/op-auth.md"
  ];

  # Headless box: never sleep, come back after power loss.
  power.sleep.computer = "never";
  power.sleep.display = "never";
  power.restartAfterPowerFailure = true;
  # Boot straight to the desktop (FileVault is off): agents need the console
  # session, its launchd agents and Keychain without a human at the login
  # window. The password half is the autologin manual step below. The laptop
  # keeps the login window.
  system.defaults.loginwindow.autoLoginUser = username;

  system.defaults.dock.persistent-apps =
    import ../modules/dock-apps.nix {
      inherit lib username;
    }
    ++ [
      { app = "/Applications/Flighty.app"; }
      { app = "/Applications/ChatGPT.app"; }
      { app = "/Applications/Xcode.app"; }
    ];

  # Apple build host for agents: Xcode 27 (App Store), Apple's headless MCP
  # server, simulators. The laptop stays on Xcode 26.3 until its macOS passes
  # 26.2 (Screen Time backup hold), so it does not enable this yet.
  services.xcode-agent = {
    enable = true;
    user = username;
    allowedFolders = [ "/Users/${username}/Desktop/coding" ];
    # `codesign -dv <binary>` prints both values.
    approvedAgents = [
      {
        team = "Q6L2SF6YDW";
        identifier = "com.anthropic.claude-code";
      }
      {
        team = "2DC432GLL2";
        identifier = "codex";
      }
    ];
  };

  # Headless tailscaled (no GUI app). scripts/bootstrap.sh joins the tailnet
  # after the first activation.
  services.tailscale.enable = true;

  # Only tailnet port 22 changes hands. Screen Sharing remains available on the LAN.
  system.activationScripts.postActivation.text = lib.mkAfter ''
    if ${config.services.tailscale.package}/bin/tailscale status >/dev/null 2>&1; then
      ${config.services.tailscale.package}/bin/tailscale set --ssh --accept-risk=lose-ssh
    fi
  '';

  # Wi-Fi is this box's only uplink and sometimes degrades to near-total
  # packet loss while staying associated; the watchdog power-cycles it
  # (modules/wifi-watchdog.nix). Mini only: on the laptop, captive portals
  # and travel networks would trip it.
  services.wifi-watchdog.enable = true;

  # Agents switch this host many times a day, so generations pile up fast on
  # a small disk: prune and collect daily (the laptop keeps the weekly default).
  services.nix-gc.interval = [
    {
      Hour = 3;
      Minute = 15;
    }
  ];

  # trusted = true feeds Homebrew's tap-trust store at activation.
  homebrew.taps = [
    {
      name = "rjyo/moshi";
      trusted = true;
    }
    {
      name = "openclaw/tap";
      trusted = true;
    }
  ];
  homebrew.brews = [
    # Native UI batch automation for headless operators; no laptop UI control.
    "openclaw/tap/peekaboo"
    # Moshi (phone terminal) agent daemon: surfaces Claude Code sessions on
    # this Mac in the Moshi app (inbox, waiting-state pushes, diffs). Runs as
    # a brew launchd service. One-time pairing: the moshi-pairing
    # manual step below; the Claude Code hooks it wants live in
    # agent-config's settings.json (nix-managed, read-only here).
    {
      name = "rjyo/moshi/moshi-hook";
      restart_service = "changed";
    }
  ];

  # Flighty Sync reads the mini's local Flighty copy. The laptop already
  # installs Flighty; only the always-on mini will run the nightly mirror.
  homebrew.masApps."Flighty" = 1358823008;
  # MAS relies on Spotlight; the App Store receipt also proves installation.
  # Keep the declaration so a replacement Mac still installs Flighty.
  homebrew.masSkipInstalled = true;
  services.flighty-sync = {
    enable = true;
    user = username;
    credentialCommands.FLIGHTY_SYNC_HEALTHCHECK_URL = keychain "flighty-sync.monitor" "healthchecks";
  };

  # Weekly Apple-data snapshots (Sun 05:00 / 05:05). Each module installs a
  # signed .app + launchd agent; the one manual step per app is a Full Disk
  # Access grant (its own manual step). Output lands in iCloud-synced ~/Documents.
  services.screentime-backup = {
    enable = true;
    user = username;
    # After every snapshot (weekly, or kicked by a dashboard refresh) rebuild
    # and push the dashboard's series - inside the FDA-holding backup process.
    postRun = config.services.screentime-ingest.syncCommand;
    skipDumpFlag = config.services.screentime-ingest.skipDumpFlag;
  };
  services.screentime-ingest = {
    enable = true;
    user = username;
    url = "https://screentime-dashboard.nqipomyrjb.workers.dev";
  };
  # Tasks marked dispatch Requested (Synapse's `$ agent` context) open an agent in
  # a new Rex window here. Outbound long poll on the hub subscription over
  # tasks.dispatch; the job's own profile token (agent-dispatch-v3) is in the
  # login Keychain (manual step below). The prompt template is user state at
  # ~/.config/agent-dispatch/prompt.md (absent = the built-in default).
  services.agent-dispatch = {
    enable = true;
    user = username;
    hubUrl = somaHubUrl;
    subscriptionId = "32f827d5-59d0-47c5-a613-e7df09daba01";
    credentialCommand = keychain "agent-dispatch" "hub-location-v3";
    runtime = "rex";
    rex = {
      session = "Captures";
      createSession = true;
    };
    path = "/etc/profiles/per-user/${username}/bin:/run/current-system/sw/bin:/opt/homebrew/bin:/usr/bin:/bin:/usr/sbin:/sbin";
    # Dedicated Healthchecks ping URL. Enroll it in the login Keychain in
    # the same native session as the dispatch credential.
    healthcheckUrlCommand = keychain "agent-dispatch" "healthchecks";
    # Agents read their task from the local soma replica; pull it first.
    replicaSyncCommand = [
      "soma"
      "sync"
    ];
    triggers.disk-cleanup = {
      enable = true;
      taskTemplate = "c62adcb33f8e41f5a5405be9af077018";
      source = {
        type = "disk";
        path = "/System/Volumes/Data";
        below_bytes = 10000000000;
        step_bytes = 1000000000;
        rearm_bytes = 11000000000;
      };
    };
    # The explicit-request task day follows the producer calendars.
    timeZone = "America/New_York";
    dayStartMinutes = 180;
    # Automatic due-task dispatch is separate from explicit Requested tasks.
    dueTasks = {
      enable = true;
      since = "2026-12-03";
    };
    # Claude while at least 5% of its quota is left, then Codex.
    minQuotaPercent = 5;
  };
  # Find My friends -> soma stream friend_city_checks, one city-grade check per
  # resolved friend every 10 minutes. Reads the console's Find My window, so it
  # needs the unlocked session (screen-lock-off) and its own Accessibility
  # grant; the append-only hub token is in the login Keychain (manual steps).
  services.friend-location-collector = {
    enable = true;
    user = username;
    hubUrl = somaHubUrl;
    tokenCommand = toString (keychain "friend-location-collector" "soma-hub");
    # Unattended: restart Find My when it stops refreshing friends.
    repair = true;
  };
  # Circle nearby, hangout, and saved-city arrival reminders: Find My checks + this
  # owner's location -> APNs, sent from here with Circle's own key. Phones register
  # over the tailnet (owner only).
  services.circle-push = {
    enable = true;
    user = username;
    hubUrl = somaHubUrl;
    hubTokenCommand = toString (keychain "circle-push" "soma-hub-arrivals");
    apnsKeyCommand = toString (keychain "circle-push" "apns-key");
    teamId = "467A4PRB8F";
    keyId = "S6T4WB56FR";
    checksStream = "friend_city_checks";
    locationStream = "location";
    findMyRosterFile = "/Users/${username}/.local/state/friend-location-collector/handles.json";
    bindings = {
      people = {
        table = "people";
        fields = {
          id = "id";
          name = "name";
          deleted = "deleted_at";
          hangoutCadence = "hangout_cadence";
        };
      };
      locations = {
        table = "person_locations";
        fields = {
          id = "id";
          person = "person_id";
          city = "city";
          country = "country";
          end = "end";
          deleted = "deleted_at";
        };
      };
      hangouts = {
        table = "hangouts";
        fields = {
          id = "id";
          date = "date";
          people = "person_ids";
          deleted = "deleted_at";
        };
      };
      arrivalReminders = {
        table = "circle_arrival_reminders";
        fields = {
          id = "id";
          person = "person_id";
          city = "override_city";
          country = "override_country";
          deleted = "deleted_at";
        };
      };
    };
    tailscaleHttpsPort = 8445;
  };
  services.callhistory-backup = {
    enable = true;
    user = username;
    healthcheckUrlCommand = keychain "callhistory-backup" "healthchecks";
    # WhatsApp cask + keep-alive come from the module (its runtime dep for
    # third-party call durations). One-time QR link: `whatsapp-companion` manual step.
    installWhatsApp = true;
  };

  # The one browser every agent job on this Mac drives (modules/agent-chrome.nix):
  # a headed Chrome on its own data dir, remote debugging on 9222, started at
  # login. Logins done in its window - by a job or by Alex over Screen
  # Sharing - persist for everything that attaches later.
  services.agent-chrome = {
    enable = true;
    user = username;
    label = "com.alexmiller.agent-chrome";
    # Claude in Chrome: its tabGroups permission is what chrome-control's
    # cdp-group.mjs borrows to give every agent session its own tab group.
    # Sign-in is manual (agent-chrome-login manual step below).
    extensions = [ "fcoeoabgfenejglbffodgkkbkcdhcgfn" ];
  };

  services.chatgpt-chrome = {
    enable = true;
    user = username;
  };

  # The mini's ONE agenix secret: the mac-mini-machine 1P service-account
  # token (read-only on the "Mac Mini" vault), used only by explicit initial
  # bootstrap commands; see secrets/secrets.nix.
  age.secrets.machine-sa.file = ../secrets/machine-sa-mini.age;

  # Human steps nix cannot do (rendered into MANUAL-<host>.md; verified by manual-check).
  manual.steps = {
    onepassword-passkeys = {
      title = "Connect 1Password Desktop to Chrome for passkeys";
      owner = "1password";
      desktop = true;
      body = ''
        Sign into 1Password Desktop. In the Chrome profile that needs passkeys,
        install the official 1Password extension, then enable Settings > Browser >
        Connect with 1Password in the browser in the desktop app. Unlock 1Password
        and use the extension's "Use passkey" prompt when a site asks for an
        existing passkey saved in an enrolled vault.
      '';
    };
    agent-wake-token = {
      title = "Agent Wake client token";
      owner = "agent-wake";
      desktop = true;
      body = ''
        In the agent-wake repo run `cd cloud && ../scripts/client-token.py mac-mini`, then
        `security add-generic-password -s agent-wake -a mac-mini -T /usr/bin/security -w`
        and paste the token at its prompt. `agent-wake doctor` then lists this Mac.
      '';
      verify = "/usr/bin/security find-generic-password -s agent-wake -a mac-mini -w >/dev/null";
      redo = "On a replacement Mac.";
    };
    agent-email-token = {
      title = "Agent Email client token";
      owner = "agent-email";
      desktop = true;
      body = ''
        In the agent-email repo run `scripts/client-token.py mac-mini`, then
        `security add-generic-password -s agent-email -a mac-mini -T /usr/bin/security -w`
        and paste the token at its prompt. `agent-email status` then answers.
      '';
      verify = "/usr/bin/security find-generic-password -s agent-email -a mac-mini -w >/dev/null";
      redo = "On a replacement Mac.";
    };
    autologin = {
      title = "Auto-login password";
      owner = "loginwindow";
      desktop = true;
      body = ''
        Nix sets `autoLoginUser`; macOS also needs the password in
        `/etc/kcpassword`. In a terminal on the mini (Screen Sharing), run
        `sudo sysadminctl -autologin set -userName ${username} -password -`;
        `-` makes it prompt for the account password instead of taking it as an
        argument.
      '';
      verify = "defaults read /Library/Preferences/com.apple.loginwindow autoLoginUser | grep -qx ${username} && test -e /etc/kcpassword";
      redo = "After changing the account password, or on a replacement Mac.";
    };
    screen-lock-off = {
      title = "No password after screen saver or display sleep";
      owner = "loginwindow";
      desktop = true;
      body = ''
        With a screen lock delay set, the screen locks again after a reboot's
        auto-login and whenever a Screen Sharing session that started on a
        locked screen disconnects. Over Screen Sharing: System Settings >
        Lock Screen > "Require password after screen saver begins or display
        is turned off" > Never. Or, in any terminal on the mini with a TTY
        (ssh included): `sysadminctl -screenLock off -password -`,
        which prompts for the account password (without a TTY it only
        prints "Password is required!"). The setting is the keybag grace
        period, so it always needs the password: the `com.apple.screensaver`
        `askForPassword` / `askForPasswordDelay` keys (either domain) and
        loginwindow `DisableScreenLock` do not change it.
      '';
      verify = "sysadminctl -screenLock status 2>&1 | grep -q 'screenLock is off'";
      redo = "On a replacement Mac.";
    };
    tcc-grants = {
      title = "TCC grants";
      owner = "tcc";
      phase = "snapshot";
      desktop = true;
      verify = "capture-snapshot tcc --diff ${../snapshots/mac-mini/tcc.txt}";
      body = ''
        System Settings → Privacy & Security (over Screen Sharing). The committed
        capture `snapshots/mac-mini/tcc.txt` IS the intended grant set
        (`capture-snapshot tcc`; refresh with `just snapshot tcc mac-mini`); audit
        and purge per docs/tcc.md.
      '';
    };
    ssh-screen-control = {
      title = "Remote access and screen control";
      owner = "mac-control";
      desktop = true;
      body = ''
        Confirm the system Tailscale daemon serves SSH as described in
        [Tailscale SSH and Rex](README.md#tailscale-ssh-and-rex).
        Enroll Rex separately and check `rex server status`. From the other Mac,
        run `ssh -o BatchMode=yes -o IdentityAgent=none -o PubkeyAuthentication=no mac-mini-tailscale whoami`.
        Verify replacement host keys against the authenticated tailnet map
        before updating `nix-secrets/ssh/tailscale_known_hosts`.

        Test screen access from the session that will use it. Tailscale SSH,
        Apple Remote Login and the persistent Rex server can have different
        macOS permissions. Run `osascript -e 'tell application "System Events" to get UI elements enabled'`
        there. Check the requesting process in System Settings > Privacy & Security
        for Automation (System Events), Accessibility and Screen Recording.
        Grant Full Disk Access only for work that needs protected files.
        Repeat the check from Rex if you also use Rex for screen control.
      '';
      verify = ''
        screencapture -x /tmp/manual-check.png && file /tmp/manual-check.png | grep -q PNG &&
        osascript -e 'tell application "System Events" to get UI elements enabled' | grep -qx true &&
        /usr/bin/sqlite3 -readonly "/Library/Application Support/com.apple.TCC/TCC.db" 'select 1' >/dev/null
      '';
    };
    moshi-pairing = {
      title = "Moshi pairing";
      owner = "moshi-hook";
      body = ''
        The brew formula, its
        launchd service, and the Claude/Codex hooks are declared. Moshi owns its
        pairing and recovery; no machine vault or service account restores it.
        An already-paired machine keeps its current native state: preserve
        `~/.config/moshi/` and `~/Library/Application Support/Moshi/`, including
        `secrets.json`, `config.json` and any `config.toml`. Do not re-pair or
        unpair it as part of a Nix rebuild.

        On a new or unpaired machine, get a pairing token from the Moshi iPhone
        app's Settings → Integrations. Check `moshi-hook pair --help` for the
        installed version. In an interactive zsh session, use a hidden prompt
        and Moshi's `MOSHI_PAIRING_TOKEN` environment input so the token is not
        entered in command history or passed as a command-line argument:

        ```zsh
        (
          read -rs 'moshi_pairing_token?Moshi pairing token: ' || exit
          printf '\n'
          MOSHI_PAIRING_TOKEN="$moshi_pairing_token" moshi-hook pair --store file
        )
        ```

        `--store file` uses Moshi's native 0600 `~/.config/moshi/secrets.json`
        storage for headless sessions where Keychain is unavailable. Moshi
        remembers the selected store; macOS otherwise defaults to Keychain.
        Keep native files writable by the user and outside the Nix store.
        Do not run `moshi-hook install` here: its Claude/Codex hooks are already
        declared. After pairing a new host, restart its existing Homebrew service
        and verify pairing with `moshi-hook status` and the phone app.
      '';
      verify = "/opt/homebrew/bin/moshi-hook status";
      redo = "on a new or unpaired machine only";
    };
    messages-sms-forwarding = {
      title = "Messages sign-in + SMS forwarding";
      owner = "messages";
      desktop = true;
      body = ''
        Via Screen Sharing sign Messages
        into iMessage, then on the iPhone Settings → Messages → **Text Message
        Forwarding** → enable this mini. Verify with
        `sqlite3 ~/Library/Messages/chat.db "select count(*) from message where service='SMS'"`
        (non-zero = forwarding works; `imsg`/sqlite readers need Full Disk Access).
      '';
      verify = "[ \"$(sqlite3 ~/Library/Messages/chat.db \"select count(*) from message where service='SMS'\")\" -gt 0 ]";
    };
    messages-icloud = {
      title = "Enable Messages in iCloud";
      owner = "messages";
      desktop = true;
      body = ''
        After signing in to Messages, open **Messages → Settings → iMessage**
        and confirm **Enable Messages in iCloud** is checked. macOS manages
        local attachment storage through this Apple Account setting.
      '';
      redo = "After replacing this Mac or signing back in to Messages.";
    };
    tv-optimize-storage = {
      title = "Optimize Apple TV storage";
      owner = "tv";
      desktop = true;
      body = ''
        Open **TV → Settings → Files** and select
        **Automatically delete watched movies and TV shows**. The mini's
        macOS preference service restricts writes from system activation.
      '';
      verify = ''
        [ "$(/usr/bin/plutil -extract automaticallyDeleteVideoAssetsAfterWatching raw \
          "$HOME/Library/Preferences/com.apple.TV.plist" 2>/dev/null)" = true ]
      '';
      redo = "After replacing this Mac or resetting TV settings.";
    };
    agent-chrome-login = {
      title = "Sign the agent Chrome into Claude in Chrome and Google";
      owner = "agent-chrome";
      desktop = true;
      body = ''
        The extension itself is policy-installed (`services.agent-chrome.extensions`
        → `chrome.policy`, mandatory via Managed Preferences; it appears a minute or
        two after the first switch + Chrome relaunch). Its sign-in is per profile and
        manual: over Screen Sharing, in the **agent Chrome's** window (the one on
        port 9222, not the default profile), click the Claude toolbar icon → sign in.
        Also sign that browser into Google (Chrome profile menu) - the Web Store and
        Google-backed sites ask for it. Its `tabGroups` permission is what
        chrome-control's `cdp-group.mjs` borrows to give every agent session its own
        window + tab group; verify from the laptop:
        `ssh -N -L 9223:127.0.0.1:9222 mac-mini-tailscale &` then
        `node ~/.claude/skills/chrome-control/scripts/cdp-group.mjs test https://example.com --port 9223`
        (prints `window=… group=…`), then the same with `--close`.
      '';
    };
    agent-chrome-sync-types = {
      title = "Agent Chrome sync types for the compliance skill";
      owner = "agent-chrome";
      desktop = true;
      body = ''
        The compliance skill's browser scan reads the iPhone's synced tabs and the
        saved tab groups from this agent Chrome profile, and its remote group
        deletion (closes the group on the phone too) needs the same sync. Sync state
        is per profile and manual; Nix cannot force sync types on. In the **agent
        Chrome's** window, open `chrome://settings/syncSetup/advanced` and turn on
        **Open tabs** and **Saved tab groups** only; leave History off. On builds
        where the page shows one combined "History and tabs" switch, the per-type
        rows are still there with zero size - drive them from the laptop through
        CDP (`cdp-eval.mjs` with a synthetic `.click()` on the `cr-toggle` whose row
        text starts with the type name). Leave the settings page afterwards: an open
        sync setup page holds the type from starting. Verify on
        `chrome://sync-internals/`: Sessions and Saved Tab Group = Running, History
        = Not Running. Then, in an agent shell on this machine, point the skill at
        its local Chrome and the phone (IDs from a first `compliance scan browser`):
        `compliance connections set browser port 9222`,
        `compliance connections set browser phone-session <foreign_session.id>` and
        `compliance connections set browser group-script <chrome-control>/scripts/cdp-group.mjs`.
      '';
    };
  };

}
