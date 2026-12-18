# nix-config

Declarative config for Alex's Macs: nix-darwin + home-manager, nixpkgs-unstable.
Hosts: `macbook-air` (daily driver, full profile) and `mac-mini` (headless
server). The `nix` skill (wrapper → nix-mechanics + dev-env) carries the full
routing table and workflow; this file is the in-repo map.

## Remote access

The laptop GUI owns ordinary Tailscale networking. The exported
`darwinModules.tailscale-ssh` serves incoming SSH on an isolated userspace
node with its own socket and state. Use `tailscale-ssh-node` for that node.
The mini uses the system daemon. See README for enrollment and Rex.

## Layout

* `flake.nix` — `mkHost { host, home }`; exports `homeModules.*` for external
  flakes (planned work-laptop config pins this repo); `formatter` = nixfmt-tree
  (`just fmt`)
* `common.nix` enables the Agent Wake flake module on both Macs and supplies
  local integration settings. The Agent Wake repository ships the CLI, login
  worker and Rex hooks. `codex.nix` registers the hooks for Codex.
* `hosts/*.nix` — system layer DIFFS from `modules/darwin-base.nix`: brew
  taps/brews/casks/masApps (zap cleanup: the lists ARE the machine), power,
  per-host defaults
* `home/macos/tor-browser-safest.nix` sets Tor Browser's built-in Safest level
  at browser launch using a managed `user.js` in its default profile. The
  MacBook enables it. Activation preserves an independently managed `user.js`.
* `home/people-sync-operator.nix` renders the operator credential seam from stable field IDs;
  each host sets `peopleSyncOperator.commTokenReference` to its independent exact-stream credential.
* `home/` — home-manager modules by concern: `common` (base identity; pulls
  `git.nix`, `git-signing.nix`, `git-hooks.nix`, `scripts.nix`, `cli-tools.nix`, `op-wrappers.nix`,
  `agent-config-links.nix`, `machine-vault-git.nix`, `mcp.nix`),
  `herdr-app.nix` (native app/core, shared keys/themes and opt-in pinned Threads/Pasture examples and a minimal Terminals sidebar grouped by machine and space, including ordinary terminal panes, persistent configured machines, agent logos and native status dots, with always-available local navigation, a collapsible top tab bar, shared range selection, and drag reordering for tabs and spaces in the sidebar),
  `herdr-codex.nix` (exported pane-local TUI Codex registration relay over the shared daemon; native core clients run without the daemon and interactive launches discard inherited NO_COLOR so input shading remains visible; their Herdr marker forwards copies to attached viewers while stale TUI pane/socket identity is cleared),
  `rex-server.nix` (exported owner-only launchd service on the mini, using the signed upstream server helper from a pinned download; SSH clients wait for launchd with `REX_AUTOSTART=0`, exact Codex resumes are enabled on the mini, and file transfer is disabled),
  `zsh.nix` (full shell + starship), `aliases/{dev,ai,infra}`,
  `agent-env.nix` (shared credential initialization in `.zshenv` and
  `~/.config/agent-shell/env.sh`; Claude's native SessionStart environment
  hook supplies its session ID and sources this initializer for each tool call),
  `op-broker.nix` (exported `programs.op-broker`, enabled on the mini only:
  the laptop has the 1Password app. Holds the `op-unlock` session in memory in
  a private op config dir, so other op clients' daemons cannot end it; every
  user-auth call goes through it; reads run at once, every other command
  and `op run` wait up to 3 days for `op-approve` or the laptop Hammerspoon
  popup (`opApprove.lua`, fed by `notifyCommand`). A broker restart (a switch
  that changes it) locks the window. Test `tests/op-broker.py`),
  `op-auth.nix` (exported operator auth module; installs `op`, `op-personal`
  and `op-auth`. Confirmed direct-SA quota errors select desktop mode for
  that session, with one retry for reads. Writes and `op run` are never
  replayed. Explicit project credentials retain their scope. Only a mode
  marker is persisted under `$XDG_STATE_HOME/op/auth-sessions`;
  `op-auth desktop` selects it and `op-auth status` inspects it),
  `git-signing.nix` (shared signing settings, `.agents/skills` signer),
  `git-hooks.nix` (global `core.hooksPath` pre-commit: ggshield scans every
  staged change with GitGuardian's detectors using the AI Agent vault scan
  key read at commit time; fails closed without auth; `FALSE_POSITIVE="<what
  the value is>" git commit` is the exit for heuristic findings and never
  passes a known credential format; chains a repo's own
  `.git/hooks/pre-commit`; body in `git-pre-commit.sh`, test in
  `tests/git-hooks.sh`),
  `mcp.nix` (one `programs.mcp.servers` registry generates the native MCP
  plugin loaded by Claude and Codex and Pi's native MCP config; the NixOS
  server is a pinned flake package built with the system, so connecting does
  not fetch/build dependencies; direct Codex MCP entries stay app-owned),
  `op-wrappers.nix` (the op-authed CLI shadow family: gh, modal, gog, wacli,
  wrangler, gcloud, ntn, posthog-cli - AI Agent vault creds in every context, read per call
  so nothing credential-shaped touches disk. Every op call in the family sits
  behind `op_has_auth` (agent-op-env.sh) - with no auth source at all, op
  prompts on /dev/tty and hangs headless callers. `opConnect.cliPackage`
  routes supported AI Agent vault reads through local Connect when enabled.
  Writes, documents, other vaults, explicit project SAs and desktop auth
  keep the direct path. Direct SA rate limits are handled by the shared auth router),
  `op-connect.nix` (opt-in, exported local Connect deployment on a colima VM,
  enabled on both hosts. Official API/sync images share Connect's encrypted cache;
  API binds only 127.0.0.1. A login service restores the encrypted credentials
  Document when absent, reads the Connect token once through the independently
  enrolled agent SA (never the machine bootstrap SA),
  starts colima and runs Compose. The token stays in memory behind a 0600
  Unix socket, delivered only to the op child process. No token in shell init,
  Docker environment, Git, Nix store or an additional plaintext file.
  `op-connect-start` restarts the login service after rotation or failure;
  supported reads fail closed when it is unavailable. `op run`/`inject` and
  item reads without explicit vault ID plus JSON format remain direct.
  Its launch PATH includes /usr/bin, /usr/sbin and /sbin: colima shells out
  to macOS ssh and the Lima tooling by name),
  `posthog-auth.sh` (PostHog credential aliases and API-host normalization;
  the agent CLI uses the existing broad AI Agent key. Explicit
  `POSTHOG_CLI_API_KEY` / `POSTHOG_CLI_HOST` override it; an app's public
  ingestion token does not. `pkgs/posthog-cli.nix` pins the official binary,
  Node API bundle, and upstream skills exposed at
  `$XDG_DATA_HOME/posthog/skills` with the usual `~/.local/share` default),
  `agent-config-links.nix` (the agent-config fan-out symlinks, one list for
  both machines),
  `claude-plugins.nix` (Claude Code plugins as pinned flake inputs, linked
  into the agent-config skills dir and loaded in place via `@skills-dir`:
  `claude plugin install` is imperative and `enabledPlugins` never fetches
  anything, so a restored machine got none; git-ignored on the agent-config
  side),
  `pi.nix` (Pi CLI via its upstream flake, Calm, web access, Codex fast mode
  and Rosé Pine Moon; writable settings and the hook adapter come from
  agent-config/pi, with shared AGENTS.md, native ~/.agents/skills discovery
  and the native MCP registry; apple-agent adds short Pi discovery summaries
  pointing to the original Apple instructions;
  activation installs the native Herdr and Moshi Pi adapters),
  `codex.nix` (Codex CLI - the ChatGPT-subscription seat; skills and
  AGENTS.md are left to `agent-config-links.nix` so both stay editable
  without a rebuild, and `programs.codex.context` stays at its "" default
  so the module writes no competing AGENTS.md),
  `machine-vault-git.nix` (per-host options for explicit initial cloning via
  `bootstrap-companion-repos`; machine PAT helper passed only to individual
  allowed clones, never installed in Git config or run by activation),
  `people-sync-operator.nix` (shared operator injection manifest containing
  only the dedicated app credential references; the mini launcher owns no
  credential supplier and retains Chrome's native social sessions),
  `go.nix` (exported `homeModules.go`; opt-in
  `programs.go-development.enable` installs Go; `GOTOOLCHAIN=local` keeps SDK selection Nix-owned;
  enabled by dev-tools on both hosts),
  `rust.nix` (exported `homeModules.rust`; opt-in
  `programs.rust-development.enable` installs rustc, Cargo, rustfmt, Clippy,
  rust-analyzer, nextest and cargo-audit with Nix-owned standard-library
  sources through `RUST_SRC_PATH`; enabled by dev-tools on both hosts),
  `mobile-traffic-capture.nix` (exported opt-in CLI tools, enabled on the mini;
  adds Nixpkgs mitmproxy and a hash-pinned Reqcove release. Reqcove uses the
  Nix-provided uv to launch its own locked mitmproxy runtime on demand),
  `dev-tools.nix` (portable dev toolbox + memo wrapper, shared by BOTH
  hosts — laptop-only tooling stays in `macbook-air.nix`),
  `herdr-app.nix` (exported `programs.herdr-desktop`: pinned, signed native
  app on the laptop and herdr-core on both Macs. The app uses a separate
  runtime from the TUI. Native key bindings live in
  `dotfiles/herdr-app/keys.json`; Cmd+Shift+W closes the window safely,
  Cmd+Alt+[/] selects agents, Cmd+[/] selects left/right panes.
  Cmd+P and Cmd+K both open the agent/session picker.
  Native Catppuccin Latte/Mocha themes follow system appearance; the
  magenta accent is part of each palette. Declared `settings` merge during
  activation without making native settings read-only. Herdr is pinned
  immediately after VS Code in the laptop Dock.
  `herdr-navigate next/previous` uses the native command API to cycle every
  open tab across all machines/spaces, including shells, in display order.
  Hammerspoon dispatches Cmd+Shift+[/] directly to the custom layout for
  in-process global traversal, with `herdr-navigate` as the fallback for other
  layouts. Native hotkeys launch installed executables without login shells.
  Remote create/restore/split/pane shortcuts use an asynchronous bounded read-only
  connection preflight; restore resolves its saved machine by stable ID.
  Close relies on its own durable snapshot and exact identity revalidation,
  reuses the selected tab list and overlaps independent metadata reads.
  Explicit close ends captured processes even when advisory agent status remains working.
  Local navigation and reconnect remain available offline.
  Naming has an independent lock, so it cannot delay close/restore; redundant
  activation refreshes skip a naming pass already in progress. Session metadata
  uses Core's full terminal-list snapshot rather than per-terminal CLI reads;
  reopen duplicate checks query the saved identity labels directly.
  Tests: `tests/herdr-navigate.py`, `tests/herdr-native.py`.
  `herdr-native` registers exact Claude/Codex/Pi conversation identities.
  `close-session --agent <kind> --session <identity> [--dry-run]` safely
  closes only the caller's single-pane tab through Core on headless hosts,
  matching the exact terminal in the versioned layout, saving its resume
  snapshot and rejecting document-version conflicts.
  It records Cmd+W closures and resumes them through Cmd+Shift+T with tab names,
  pane working directories and split topology. Unregistered Codex/Claude tabs reopen through their resume picker.
  It refuses malformed identities and duplicate/uncertain restores; it never replays arbitrary foreground jobs.
  After a macOS reboot, the root shell in a kept Core terminal resumes a unique
  registered Claude, Codex, or Pi conversation in place when its saved directory
  and nonempty transcript are available. The first-prompt hook makes one attempt
  per boot and works without a desktop viewer or offsite backup.
  Shells reopen as fresh shells. Native close buttons bypass the undo snapshot.
  Native agent task titles are validated without truncating prompts or longer names. The sidebar shows all spaces. In the Terminals layout, Shift-click selects a range in either bar. The sidebar moves selected tabs within or between spaces on the same machine, previews the new order immediately, and restores the saved order on failure. Drops on another machine explain that the session stays on its host. The sidebar qualifies matching space names across machines, and the Core watcher suffixes duplicate names on the same host without changing space IDs or tabs. For automation, pass the exact existing destination space ID to `tab.new`, prefixed with the machine alias for remote spaces. Omitting it can place work in the viewer’s local Home. Drag a space heading to reorder spaces on its machine. Cmd+Shift+B toggles the top tab bar. Cmd+B toggles the sidebar. When both are hidden, a narrow left gutter clears the macOS window controls. Cmd+N creates and names a space, and Cmd+Option+R renames the active space. Native shell tabs retain the last command through a shared zsh title hook; manual tab names are preserved.
  Both Macs run the event-driven `herdr-native-titles` launchd agent. It persists local task names through version-checked Core document writes even without a desktop viewer, adopts live dispatched terminals into their labeled spaces once, then refreshes visible app tabs from
  explicit agent-written task labels (exactly two complete words, at most 24 characters), or `New Session` until named,
  preserving manual labels. Hammerspoon activation refreshes names on reopen.
  Cmd+[/] cycles panes, including mod panes; Cmd+Shift+R reconnects the selected
  remote core. Native identities are resolved before TUI fallback by the shared
  lifecycle helper. Legacy adapters ignore core terminals; zsh clears inherited
  TUI context. Pi emits native OSC 7501 state from the shared adapter.
  `hdr` opens existing Herdr sessions in the native desktop locally or
  through Core over SSH. `hdr new [command...]` opens a new Rex window
  in the Mac mini's Default session. The MacBook declares the mini as a Rex
  host in Home Manager.
  `programs.herdr-desktop.spaces` ensures named Core spaces at activation while preserving their tabs. New Agent Dispatch workers use Rex on the mini.
  App/core versions are Nix-owned; do not apply in-app updates.
  Option+H launches the app through Hammerspoon; Option+T keeps Ghostty),
  `herdr.nix` (native `programs.herdr` settings and Claude/Codex session
  restoration hooks shared by both hosts; Claude's installer runs during
  activation against its writable settings, while Codex hooks are HM-managed;
  `ghostty.nix` adds `herdr-window`, which claims its window for the
  Hammerspoon hotkeys that translate macOS tab/split shortcuts into Herdr
  prefix keys (pinned in `herdr.nix`). The pinned Undo Close plugin
  restores closed tabs through Cmd+Shift+T, mapped to prefix+t. Cmd+W snapshots
  the current agent sessions before closing; the plugin patch adds this action
  and Codex resume support. Closed panes are excluded from its history.
  Native selection copying stays enabled; clipboard feedback comes from
  Hammerspoon, so Herdr's clipboard toast is disabled. The pinned Auto Title
  plugin provides fallback top-tab names capped at 24 columns, omits redundant
  agent names, and preserves custom labels. Agents follow global AGENTS.md to
  write their own 2-3 word task names without separate model calls.
  The packaged `herdr.auto-title.start` action can start it in a live server;
  check plugin logs first to avoid starting a duplicate),
  `herdr-takeover.nix` (optional Claude mirroring module; neither host enables it),
  `agents.nix` (launchd: companion-repo sync (agent-config + agent-config-public), weekly updates, login items;
  both hosts' repo-sync jobs set `AGENT_SHELL=repo-sync` so the gh wrapper
  uses the independently enrolled AI Agent token without shell startup; the
  sync repairs mangled SKILL.md frontmatter before staging, since that damage
  silently disables a skill and has twice ridden a snapshot into history),
  `ai-agent.nix` (node for hooks, `op` on PATH and `agent-env.nix` for
  independently enrolled operator credentials. The existing 0600
  `~/.local/state/op/agent-sa-token` interface serves agent shells, agent SSH
  and Connect without a login Keychain. Enrollment/rotation belongs to the
  AI Agent credential owner, using native user authentication and its
  authoritative record, separate from Nix bootstrap; see both host manuals.
  Nix never populates or refreshes this file. Claude/Codex subscription login
  remains native app state, separate from operator tool credentials.
  Host-layer sibling = `claude-code` + `codex` + `notion-cli` casks; a daily
  launchd upgrade keeps the two agent CLI casks current on both hosts and strips
  their quarantine flags, including after partial upgrades. Codex launches use
  the complete signed upstream package from `pkgs/codex-native.nix` in the Nix
  store; the cask remains available for existing sessions that use its paths.
  Update the pinned native package when upgrading the installed Codex version),
  `macos/{finder,menu-bar,duti,nightlight,spotlight-raycast,chrome-extension-storage,chrome-remote-debugging,audio-volume,notification-prefs,screensaver}.nix`
  (activation-script defaults by concern, each exported via `homeModules`;
  the mini disables Messages, FaceTime and Phone notifications;
  its `call-relay-off` manual step disables nearby-iPhone cellular calls in
  Phone's native settings, independently of Notification Center permissions;
  `screensaver.nix` keeps the idle screen saver, and so the idle lock, off
  and is imported only on the headless mini),
  `heartbeat.nix` (`services.heartbeat`: a launchd ping to a dead-man's-switch
  URL read from a file; the mini pings its healthchecks.io check from
  nix-secrets `heartbeat/mac-mini`),
  `scratch-sweeper.nix` (`services.scratch-sweeper`, both hosts: daily
  launchd sweep of Chrome's per-launch bundle clones that killed Chromes
  leave in the user temp dir's sibling `X` dir after `chromeIdleHours`
  (12 on the mini, 24 on the laptop), and Xcode DerivedData
  entries idle for `derivedDataMaxAgeDays`; log
  `~/Library/Logs/scratch-sweeper.log`; script `scratch-sweeper.py`
  (`--dry-run`, `--chrome-only`, `--protect-path`); bounded single open-file
  inventory requires complete NUL field framing and fails closed on errors;
  deletion uses a verified root descriptor and rechecks identities after the
  final age walk. `.keep`/`.pending` markers at a candidate root retain it.
  JSON logs report exact roots/candidates/skips/errors and free
  space against configurable `workingTargetGiB` (25 by default, a reporting
  target only). Supported `uv cache prune` is opt-in and enabled on the mini
  as the storage-maintenance target; the laptop keeps it disabled. No arbitrary
  cache, Trash or personal-state pruning. Test `tests/scratch-sweeper.py`),
  `macos/finder.nix` owns the shared Finder baseline and nested list defaults.
  Tags are hidden in both native default list-column layouts.
  Both hosts enable the full Finder profile through `home/common.nix`.
  Window controls are implemented by Hammerspoon; the exported
  `macos-window-management` module declares native Control-arrow navigation
  on the laptop. The headless mini does not import desktop interaction settings.
  `macos.finder.desktop.enable` adds desktop-specific preferences and large
  list icons; enabled on both Macs. Defaults
  use `mkDefault` so other flakes can override individual values. Sidebar
  selections and iCloud enrollment remain native user state. Activation does
  not restart Finder or change per-folder `.DS_Store` settings,
  `ssh.nix` (programs.ssh + private Include),
  `user-clipboard.nix` (exported `programs.user-clipboard`: `user-copy` reads stdin
  and writes to the configured local or SSH clipboard; both hosts enable it,
  with the mini targeting the laptop and the laptop using its own clipboard;
  SSH failures propagate without local fallback; test: `tests/user-copy.py`),
  `hogs.nix` (folder rules for the `hogs` disk CLI; the tool itself is the
  `hogs` flake input),
  `scripts.nix` (standalone commands as writeShellApplication — shell-state
  functions and command shadows stay in `zsh/functions.zsh`),
  per-host `macbook-air.nix` / `mac-mini.nix`. The mini alone imports
  Shared Album Reminders; it stays disabled until its Soma task integration
  and launch-context access are ready. Page Archiver is enabled only on the
  mini; its background service uses a dedicated hub subscription and a
  consumer credential in the login Keychain through Apple security. Enrollment
  uses the mini desktop session; SSH shells cannot access its Keychain. The
  laptop runs no second consumer
* `modules/` — darwin modules: `darwin-base.nix` + `macos-defaults.nix`
  (both injected for every host by mkHost), `chrome-policy.nix` (declared
  extension policy on both Macs and PWAs on the laptop), `chatgpt-chrome.nix`
  (opt-in Chrome Web Store install and native messaging manifests for the
  ChatGPT desktop app, enabled on the mini for Computer Use),
  `notunes.nix` (laptop-only import),
  `xcode-agent.nix` (Xcode build host setup, headless MCP grants and Apple's
  bundled WWDR public intermediates in the System keychain; private signing
  material belongs to disposable build keychains, not Nix activation),
  `wifi-watchdog.nix` (root daemon power-cycling Wi-Fi when the gateway
  answers <15/20 pings over it; enabled on the mini only; logs to
  `/var/log/wifi-watchdog.log`; test `tests/wifi-watchdog.sh`),
  `nix-gc.nix` (`services.nix-gc`, enabled for both hosts in darwin-base:
  weekly root daemon `org.nixos.nix-gc` running the installed Nix's
  `nix-collect-garbage --delete-older-than 14d` then `nix-store --optimise`;
  nix-darwin's own `nix.gc`/`nix.optimise` assert `nix.enable`, which is
  false here; collection failure skips optimisation and preserves its exit
  status while final disk usage is logged to `/var/log/nix-gc.log`;
  fixture test `tests/nix-gc.py`)
* `snapshots/<host>/` - committed read-only captures of state nix cannot own
  (TCC decisions from both system and user databases, Chrome UI prefs); `scripts/capture-snapshot` produces them,
  `just snapshot <name> [host]` refreshes one, and the matching `snapshot`
  manual step's verify diffs live against committed
* `pkgs/` - custom package derivations (`callPackage`d from home files).
  `imsg.nix` pins the official macOS release with its signed executable,
  bridge helper and adjacent Swift resources, installed on both Macs by cli-tools.
* `dotfiles/` - file payloads (nvim, vscode, ssh pubs, duti list)
  Hyper uses the exported `homeModules.macos-hyper-key` module: hidutil maps
  Caps Lock to F19 at activation, at login and, because macOS silently drops
  the map across sleep/wake, from a 60s launchd agent that re-sets it only
  when it is actually gone (`hidutil --get` empty = dead Hyper), pins the
  keyboard's native modifier preference to the identity pair so macOS's own remap layer leaves Caps alone, and writes
  Hammerspoon's native-hyper marker, which makes Hammerspoon hold the Hyper
  bindings in an F19 modal. **The first activation, and any change to the
  Caps target, needs a logout: macOS caches its native modifier remap until
  login, so Caps keeps arriving as the old key while `hidutil --get` already
  shows F19** (declared as a `manual.steps` entry beside the module). Enabled
  only on the interactive laptop. Mail, WhatsApp and Spotify remaps belong to
  the personal Hammerspoon profile.
* `secrets/` - agenix: exactly ONE secret per machine (its 1P machine-vault
  SA token). Machine vaults and their service accounts are exclusively for
  initial Nix bootstrap. Applications own enrollment, credential storage
  and recovery through their supported interfaces. Git uses the machine
  vault only through the explicit initial bootstrap command. Routine pulls,
  pushes and switches do not invoke its credential helper.
  Soma background sync imports its own device token once into Keychain via
  the installed CLI. Edit = recreate-not-decrypt (see
  `secrets/secrets.nix` header); no master key exists.
  Screentime ingest enrolls through its own browser approval and Keychain;
  its watcher and backup hook use the same native app credential.
* `home/automatic-updates.nix` exports `services.automatic-updates` on both hosts.
  Homebrew formulae and casks update once a day, starting at 10:15. Only
  changed running services restart. Nix inputs update and activate when the last successful
  update is at least seven days old. The laptop checks at 10:30 and the mini at
  12:30 to spread GitHub API requests across separate hourly windows.
  A temporary clone rerenders both host manuals after updating inputs, checks
  the flake, and builds the host before pushing the lockfile and changed manuals
  together. It then switches with passwordless sudo. Failed checks, builds, or
  pushes never switch.
  GitHub connection errors during clone or input refresh get two short retries.
  Both jobs have two later attempts, four and eight hours after the first.
  Recognized network failures and GitHub rate limits defer to the next
  attempt. An outage lasting a day triggers a notification. Other failures
  alert immediately, with at most one notification per job per day.
  Working checkouts are preserved; only clean ones fast-forward afterward.
  Logs: `package-updates.log` and `system-updates.log` in `~/Library/Logs`.
  Custom package version pins are not advanced by flake input updates.

* Moshi on the Mini uses its declared Homebrew formula/service and native
  pairing store. Nix does not restore or rewrite Moshi credentials. Existing
  machines retain their pairing; replacement machines pair through Moshi.
  The Air does not install the Moshi daemon. Claude/Codex hook wiring stays
  declared independently of pairing.
* `MANUAL-macbook-air.md`, `MANUAL-mac-mini.md` - GENERATED by `just manual` from
  `manual.steps` (modules/manual-steps.nix; declare a step next to the module that
  needs it, verify it with `manual-check` on the machine; bootstrap prose lives in
  docs/manual/<host>-bootstrap.md) - steps outside Nix (TCC,
  SIP, sign-ins, bootstrap order), including Soma browser enrollment, desktop
  Keychain setup and verification after replacing a machine.

Flighty on the mini remains declared in masApps. The Brewfile skips reinstallation
when its native App Store receipt exists, so missing Spotlight metadata does not
block activation. A missing app is still installed normally.

Receptor on the laptop uses its app-owned flake package and Darwin module.
`programs.receptor.migrateFromHomebrew` guards an app-only cask removal before
normal Homebrew activation; quit Receptor after preserving drafts before a
switch that transitions an existing cask. The installed app is exposed through
`/Applications/Nix Apps/Receptor.app`. The mini does not enable Receptor.

Media Center on the laptop uses its app-owned flake package and Darwin module
(`programs.media-center.enable`), installing the signed release unmodified as
`/Applications/Nix Apps/MediaCenter.app`; its `media-center-enroll` manual step
covers the app's own browser enrollment. No cask is declared. The mini does
not enable it.

## Conventions

Both Macs run the managed Verdict CLI against hosted HTTPS. In
`home/common.nix`, keep `programs.verdict.url` and the installed
`macos-credentials read` argv together. Each Mac enrolls its own login
Keychain credential through Verdict. The mini has no managed Verdict
listener in this configuration. Test both profiles with
`python3 tests/verdict-routing.py`.

* **Two-machine parity rule**: every change to a host file or per-host home
  profile must explicitly consider the OTHER machine — does this belong on
  both (→ a shared module: `dev-tools`, `cli-tools`, `ai-agent`, ...), or on
  one only, and why? State the answer when making the change, and when it
  isn't obvious, ASK Alex before committing. Never let a capability land on
  one machine just because that's where it was developed — that's how the
  configs drifted apart before.

* **File-management modes, chosen per file**: native HM module
  (`programs.*` — check it exists via mcp-nixos before falling back; zsh,
  git, ssh, neovim, fzf, ghostty, spotify-player, vscode) > store symlink
  from `dotfiles/` (configs apps never write and no module covers) >
  `mkOutOfStoreSymlink` into a companion working clone (files apps DO write:
  VS Code settings, Claude config/skills). Never manage runtime auth state
  (`~/.claude.json`, `gh hosts.yml`) — sole exception: `ai-agent.nix`'s
  activation script seeds the home-dir trust flag into `~/.claude.json`
  (Claude Code won't persist it itself); it merges that one key and owns
  nothing else in the file.
* **Privacy split**: this repo is PUBLIC. Personal context → `agent-config`
  repo; runtime values with hostnames/IPs → `nix-secrets` repo (ssh Include).
* nixpkgs first for CLI tools (verify attr names — brew names differ:
  sevenzip→`_7zz`, yq→`yq-go`); brew for casks and brew-only formulae.
* New files must be `git add`ed before `nix build` sees them (flake rule).

## Verify + apply

```Shell
just check                                            # nix flake check
nix build .#darwinConfigurations.macbook-air.system   # proof-build (laptop)
nix build .#darwinConfigurations.mac-mini.system      # proof-build (mini)
```

Activate with the `switch-macbook` / `switch-mini` aliases from either
machine: each applies its host locally when run there and over ssh (`just
deploy <host> <attr>`) from the other one. Both are passwordless via the
NOPASSWD sudoers rule in `modules/darwin-base.nix`, so agents run them
directly after a green proof-build.
Laptop-local `just -- switch-laptop --max-jobs 1 --cores 1` forwards optional
standard Nix flags to both the user proof build and the root rebuild.

Session Recovery is installed on both hosts through its exported Home Manager module. `services.session-recovery.enable` owns five-minute backups, weekly integrity checks and monthly isolated archive restore drills. User configuration and native credentials are managed by the installed CLI, outside this repository.
