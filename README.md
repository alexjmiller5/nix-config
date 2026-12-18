# nix-config

Declarative macOS machine configs via [nix-darwin](https://github.com/nix-darwin/nix-darwin) + [home-manager](https://github.com/nix-community/home-manager).

| Host          | Config                                                                                | Status                      |
| ------------- | ------------------------------------------------------------------------------------- | --------------------------- |
| `mac-mini`    | `hosts/mac-mini.nix` (system) + `home/mac-mini.nix` (user)                            | active                      |
| `macbook-air` | `hosts/macbook-air.nix` + `home/macbook-air.nix` (full shell/dotfiles/agents profile) | **active since 2026-07-28** |

Day-to-day: edit config, then `just switch-laptop` (on the laptop), `just deploy` (mini, from the laptop), or `just switch` (on the mini). `just check` validates the flake.

On the laptop, `just -- switch-laptop --max-jobs 1 --cores 1` passes the
resource limits to both the proof build and the root rebuild. Standard Nix
flags are optional; `just switch-laptop` keeps its usual behavior.

The flake also exports `homeModules.*` (zsh, git, alias categories) for
consumption by other flakes — e.g. a work-machine config pinning this repo.

## Tailscale SSH and Rex

The laptop GUI owns system traffic, DNS and exit nodes. The independent
`tailscale-ssh-node` command controls the incoming userspace daemon only.
After a fresh switch, enroll it from the laptop account with
`tailscale-ssh-node up --operator="$USER" --hostname=macbook-air-ssh --advertise-tags=tag:laptop-ssh --ssh --accept-dns=false --accept-routes=false`.
Open the sign-in URL and confirm the correct tailnet and tag. For a replacement
machine, revoke the old device, enroll again and verify the host key from the
authenticated network map before trusting it. No device state belongs in Git.
The daemon stores its node state under root-only /var/db/tailscale-ssh on the
FileVault volume. Keep FileVault on.

On the mini, keep the enrollment tag and add `tag:mini-ssh`. Grant the owner
access to the normal login on both tags and allow the mini tag to reach
the laptop tag for that login. Allow only `AGENT_SHELL` in the SSH
rule’s `acceptEnv` for the optional agent marker. Avoid grants to root or the bootstrap tag.
Test each direction with `ssh -o BatchMode=yes -o IdentityAgent=none -o PubkeyAuthentication=no HOST whoami`.
The laptop GUI address and its SSH address are different devices.

Rex also serves each Mac through its own owner-only Tailscale node. The
mini starts it through Home Manager. On the MacBook, enable built-in
Tailscale in Rex. On each Mac, use `rex server tailscale login` when
reenrollment is needed, then verify `rex server status`. On iOS, sign in
to the same account in Rex under Settings > Tailscale. Reuse the saved
hosts or scan each Mac's `rex server tailscale pair` code. The MacBook's
SSH shortcut to the mini remains available independently.

## Native Herdr and phone access

The native Herdr iOS app connects directly to Herdr Core and shares its sessions
with the desktop app. Existing sessions remain owned by Core when a client disconnects.

In the Terminals layout, press Cmd+N to create and name a space on the
selected machine. Right-click a space and choose Rename, or press
Cmd+Option+R for the current space. Drag a session in the sidebar
to another space on the same machine. Drop on its heading to append, or drop
between its sessions to choose a position.

`hdr` opens the native desktop app locally. Over SSH, it uses Core's own terminal
picker and attach interface. `hdr attach <terminal-id>` attaches directly.

`hdr new` opens a window in the Mac mini's Rex Default session. For example,
`hdr new codex --no-daemon` starts Codex there. Existing Herdr Core sessions
remain available to native desktop and iOS clients. Other arguments pass to
`herdr-core`, for example `hdr ls`.

In a Rex shell, `cdx` launches Codex directly so its session hook can name
that tab. The tab starts with the shell login name, shows `cdx` while Codex
starts, then takes the conversation's title. Resuming restores the saved task
title or the conversation's Codex title. Manually named tabs keep their labels.

After a Mac reboots, Herdr Core restores kept terminal shells. The configured
zsh hook resumes registered Codex, Claude, and Pi conversations in their
original panes from the local transcript. Regular shells return to their prompt.

Synapse's exact `$ agent` context sets `dispatch = Requested`. The mini's
Agent Dispatch service uses the native core and the configured native space,
so dispatched work appears in the desktop and phone picker. Runtime selection
and space assignment are declared in `services.agent-dispatch`.

Moshi can also open native Herdr Core spaces directly from its session picker.
The mini runs the declared `moshi-hook` service (0.4.45 or newer required);
reconnect the phone after upgrading. Check discovery with
`moshi-hook mux ls --json`. Core provides the shared sessions; clients provide their own view and scrolling.

## Legacy Herdr in Ghostty

Run the standalone `herdr` shell function from a project directory to open a dedicated Ghostty
window; in an ssh or Moshi shell on the mini it attaches to Herdr in place. Hammerspoon (`herdrHotkeys.lua`) gives that window macOS-style shortcuts,
typing Herdr's ctrl+b prefix for each one:

| Shortcut | Action |
| --- | --- |
| Cmd+T | New tab |
| Cmd+Shift+[ / ] | Previous / next tab |
| Cmd+1 through 9 | Jump to tab |
| Cmd+W | Close tab |
| Cmd+D / Cmd+Shift+D | Split right / down |
| Cmd+[ / ] | Previous / next pane |
| Cmd+Shift+Enter | Toggle pane zoom |
| Cmd+Shift+N | New workspace |
| Cmd+P | Workspace and tab picker |
| Cmd+Option+[ / ] | Previous / next agent |
| Cmd+Backslash | Toggle sidebar |
| Cmd+Shift+W | Detach, leaving processes running |
| Cmd+, | Settings |

Ordinary Ghostty windows keep their native shortcuts: the hotkeys are enabled
only while a window `herdr-window` opened is focused (it claims the window
through a sentinel file that Hammerspoon consumes). A Ghostty key table would
also work, but an active one paints an indicator pill Ghostty cannot hide. To
adopt a herdr window opened before this - or any other way - focus it and run
`hs -c 'require("herdrHotkeys").markFocusedWindow()'`. The prefix keys the
hotkeys type are pinned in `home/herdr.nix`, so a changed Herdr default cannot
silently move a shortcut. Bare `herdr` is a shell function that runs
`herdr-window` too, so the shortcuts are never missed by forgetting the alias;
`herdr <subcommand>` still hits the real binary, as does any host without
Ghostty. Preferences
are managed in `home/herdr.nix`; edit that module rather than saving changes
in Herdr's settings screen. Closing a client preserves running processes;
a machine restart restores saved layout and resumes supported Claude/Codex
conversations captured by Claude's SessionStart integration or Codex's pane-local
relay. Start or resume those agents inside Herdr so their IDs are captured.
`python3 tests/herdr-integrations.py` checks the installed hooks against an
isolated socket. Codex may request review of a changed hook in `/hooks`.

Codex launches inside Herdr use the PATH wrapper from exported
`homeModules.herdr-codex`. It relays the terminal client's connection to the
existing shared daemon and registers only thread IDs returned to that client
by start, resume or fork. Native queue/wake operations and other CLI commands
pass through. Explicit remote endpoints and `--no-daemon` also pass through.
`programs.herdrCodex.executable` selects the underlying native executable.
Codex SessionStart hooks do not report pane identity because their environment
belongs to the shared daemon. Existing terminals adopt the wrapper on their next launch; no daemon restart
is needed. `python3 tests/herdr-codex.py` verifies registration selection.

[Auto Title](https://github.com/kryptamine/herdr-auto-title) provides fallback
tab names from directory and terminal context, capped at 24 columns. Agent names
are omitted because the sidebar already shows them. Agents following the global
AGENTS.md name their own tabs with 2-3 words describing the task, at most 24
characters. These names stay stable during the task and omit position numbers;
Cmd+1 through 9 still selects tabs by their current position. Auto Title preserves
agent-written and manual names; clear a name to resume fallback naming.
The plugin and its configuration are managed by `home/herdr.nix` on both Macs.
It starts with the Herdr server. For the first activation into an already-running
server, invoke `herdr plugin action invoke herdr.auto-title.start` once, after
checking `herdr plugin log list --plugin herdr.auto-title` has no running entry.
This starts naming without stopping any panes. Configuration is read on plugin
startup, from `~/Library/Application Support/herdr-auto-title/config.env` on macOS
or `$XDG_CONFIG_HOME/herdr-auto-title/config.env` on Linux.

## Manual setup steps (per host)

Everything nix *cannot* do, per machine — TCC grants, first-boot quirks,
one-time app setup, bootstrap order:

* **MacBook Air**: [MANUAL-macbook-air.md](MANUAL-macbook-air.md)
* **Mac mini (headless, from scratch)**: [MANUAL-mac-mini.md](MANUAL-mac-mini.md)

Both files are generated by `just manual` from `manual.steps` entries declared
next to the module that needs each step (`modules/manual-steps.nix`); on a
machine, `manual-check` reports which verifiable steps are still owed.

### Finder preferences

`homeModules.macos-finder` exports the Finder defaults as a standalone
home-manager module. Both hosts use its baseline; the laptop enables
`macos.finder.desktop.enable = true` for its desktop preferences and 32px
list icons. Values use `mkDefault` and can be overridden by consuming flakes.
Sidebar selections and iCloud setup are documented in the laptop manual.

## Pi

`home/pi.nix` installs Pi from its pinned upstream flake on both hosts. It
loads Calm, web access, Codex fast mode and Rosé Pine Moon, plus the shared
Superpowers and Ponytail integrations. It uses the companion agent-config
repo's live instructions, skills, writable settings and lifecycle adapter,
and the same declarative MCP server registry as the other agents.

Run `pi` in Herdr. `/calm` toggles quiet tool rendering; `/codex-fast on`
requests the priority tier on supported Codex models. `/codex-fast off`
returns to the normal tier. No terminal-title extension is installed.
Provider sign-in is native user state; see the generated machine manual.
App-bundled Codex/Claude tools and plugins are specific to those hosts;
portable skills and their installed CLI/browser tools remain available.

## Automatic updates

Both Macs start Homebrew updates at 10:15, restarting only running services
whose package version changed. Nix updates check at 10:30 on the laptop and
12:30 on the mini and run when the last success is at least a week old. They use
an isolated clone, build the target system, commit and push the lockfile,
then activate. Failed builds or pushes stop activation. Each job can retry
four and eight hours after its first attempt. A network outage only alerts
after a day, with at most one notification per job per day. Work in progress
in the normal checkout is preserved.

Inspect `~/Library/Logs/package-updates.log` and `system-updates.log`, or
`launchctl print gui/$(id -u)/local.system-updates`. Package versions pinned
inside custom `.nix` derivations still require explicit version changes.

### Optional Kimi (NanoGPT) Pi agent on macOS

With the `nanogpt` module enabled, run `nanogpt login` on each Mac. It prints a
NanoGPT approval URL and a short code; approve in any browser signed in to
NanoGPT (a different device, such as the laptop, is fine). The device-login key
is saved in the local login Keychain - no browser opens on the signing Mac and
no key is needed in Nix. `nanogpt status` checks local enrollment. On a
replacement machine, enroll again. To disconnect, revoke the key at NanoGPT and
run `nanogpt logout`. Replacing a local key does not revoke the old server
credential.

The second Kimi agent is a full interactive Pi on standard Kimi via the custom
`nano` provider (defined in `home/pi.nix`, additive to Pi's catalog). Launch it
with `nanogpt exec pi --provider nano --model moonshotai/kimi-k3.1-pro
--append-system-prompt ~/.config/agent-config/pi/kimi/AGENTS.md`; `nanogpt exec`
sets `NANOGPT_API_KEY` from the Keychain, and a wiped key prints a `run: nanogpt
login` message instead of a raw 401. The overlay tells the agent to ask before
sensitive actions. Use the provider's own spending limits. The ordinary `pi`
command keeps its existing behavior.

Run `python3 -B tests/nanogpt.py` for offline tests.
