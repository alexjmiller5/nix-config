{
  description = "Alex's nix-darwin machine configs";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixpkgs-unstable";
    nix-darwin = {
      url = "github:nix-darwin/nix-darwin/master";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    home-manager = {
      url = "github:nix-community/home-manager";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    # Installs and pins Homebrew itself declaratively (no curl|bash installer).
    nix-homebrew.url = "github:zhaofengli/nix-homebrew";
    # Python packaging toolchain, declared once: every uv2nix-built app input
    # below follows these three instead of locking its own copy.
    pyproject-nix = {
      url = "github:pyproject-nix/pyproject.nix";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    uv2nix = {
      url = "github:pyproject-nix/uv2nix";
      inputs.nixpkgs.follows = "nixpkgs";
      inputs.pyproject-nix.follows = "pyproject-nix";
    };
    pyproject-build-systems = {
      url = "github:pyproject-nix/build-system-pkgs";
      inputs.nixpkgs.follows = "nixpkgs";
      inputs.pyproject-nix.follows = "pyproject-nix";
      inputs.uv2nix.follows = "uv2nix";
    };
    # Weekly Screen Time + call history snapshots (each provides a nix-darwin module).
    screentime-backup.url = "github:alexjmiller5/screentime-backup";
    flighty-sync = {
      url = "github:alexjmiller5/flighty-sync";
      inputs.nixpkgs.follows = "nixpkgs";
      inputs.pyproject-nix.follows = "pyproject-nix";
      inputs.uv2nix.follows = "uv2nix";
      inputs.pyproject-build-systems.follows = "pyproject-build-systems";
    };
    callhistory-backup.url = "github:alexjmiller5/callhistory-backup";
    # Verdict CLI and native credential helper on both Macs.
    verdict = {
      url = "github:alexjmiller5/verdict/0e33d854845cdae71d1c85929e164125230a2a74";
      inputs.nixpkgs.follows = "nixpkgs";
      inputs.pyproject-nix.follows = "pyproject-nix";
      inputs.uv2nix.follows = "uv2nix";
      inputs.pyproject-build-systems.follows = "pyproject-build-systems";
    };
    hogs = {
      url = "github:alexjmiller5/hogs";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    finance-scrape = {
      url = "github:alexjmiller5/finance-scrape";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    compliance = {
      url = "github:alexjmiller5/compliance";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    places-sync = {
      url = "github:alexjmiller5/places-sync";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    agent-wake = {
      url = "github:alexjmiller5/agent-wake";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    # Agent Email (home module, mini only): sends expected email to the agent
    # conversation whose Soma task registered for it.
    agent-email = {
      url = "github:alexjmiller5/agent-email";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    agent-1password-auth = {
      url = "github:alexjmiller5/agent-1password-auth";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    # Screentime Dashboard's ingest job: rebuilds the dashboard's series from
    # the mini's snapshots on request (nix-darwin module + screentime-ingest).
    screentime-dashboard = {
      url = "github:alexjmiller5/screentime-dashboard";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    # Weekly iMessage sticker sync into Documents (nix-darwin module).
    sticker-sync = {
      url = "github:alexjmiller5/sticker-sync";
      inputs.nixpkgs.follows = "nixpkgs";
      inputs.pyproject-nix.follows = "pyproject-nix";
      inputs.uv2nix.follows = "uv2nix";
      inputs.pyproject-build-systems.follows = "pyproject-build-systems";
    };
    # Daily social-profile scraping into Soma on the mini (nix-darwin module).
    people-sync = {
      url = "github:alexjmiller5/people-sync";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    # age-encrypted secrets, decrypted at activation via the host SSH key.
    agenix = {
      url = "github:ryantm/agenix";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    # Cherri language compiler (iOS Shortcuts) — not in nixpkgs; upstream ships a flake.
    cherri = {
      url = "github:electrikmilk/cherri";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    # Nightly-updated VS Code marketplace mirror — extension set declared in
    # home/vscode.nix; versions ride the weekly input bump.
    nix-vscode-extensions = {
      url = "github:nix-community/nix-vscode-extensions";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    # openclaw tool packages (gogcli et al.) at upstream release cadence —
    # nixpkgs lags gogcli by months at its weekly release pace.
    nix-openclaw-tools = {
      url = "github:openclaw/nix-openclaw-tools";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    # soma — schema-agnostic personal data store; ships its own
    # home-manager module (wired via sharedModules), enabled in home/common.nix.
    soma = {
      url = "github:alexjmiller5/soma";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    iris = {
      url = "github:alexjmiller5/iris";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    cochlea = {
      url = "github:alexjmiller5/cochlea";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    receptor = {
      url = "github:alexjmiller5/receptor";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    bookmark-mirror = {
      url = "github:alexjmiller5/bookmark-mirror";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    page-archiver = {
      url = "github:alexjmiller5/page-archiver";
      inputs.nixpkgs.follows = "nixpkgs";
      inputs.pyproject-nix.follows = "pyproject-nix";
      inputs.uv2nix.follows = "uv2nix";
      inputs.pyproject-build-systems.follows = "pyproject-build-systems";
    };
    ota-install = {
      url = "github:alexjmiller5/ios-app";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    # Find My friend-city collector (nix-darwin module, mini only): appends
    # city-grade checks to the soma stream friend_city_checks.
    findmy-cli = {
      url = "github:alexjmiller5/findmy-cli";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    # Circle's nearby-alert push service (mini). Keeps its own nixpkgs: the
    # service needs Swift 6, which this flake's nixpkgs pin does not have yet.
    circle.url = "github:alexjmiller5/circle";
    # Agent Dispatch (nix-darwin module, mini only): long-polls the Soma hub
    # for tasks marked dispatch Requested and opens an agent in a Rex tab.
    agent-dispatch = {
      url = "github:alexjmiller5/agent-dispatch";
      inputs.nixpkgs.follows = "nixpkgs";
      inputs.pyproject-nix.follows = "pyproject-nix";
      inputs.uv2nix.follows = "uv2nix";
      inputs.pyproject-build-systems.follows = "pyproject-build-systems";
    };
    session-recovery = {
      url = "github:alexjmiller5/session-recovery";
      inputs.nixpkgs.follows = "nixpkgs";
      inputs.pyproject-nix.follows = "pyproject-nix";
      inputs.uv2nix.follows = "uv2nix";
      inputs.pyproject-build-systems.follows = "pyproject-build-systems";
    };
    # Shared album reminder module, imported only by the mini profile.
    shared-album-reminders = {
      url = "github:alexjmiller5/shared-album-reminders";
      inputs.nixpkgs.follows = "nixpkgs";
      inputs.soma.follows = "soma";
    };
    # Build the shared MCP server with the system, never during an agent's
    # connection timeout window.
    mcp-nixos = {
      url = "github:utensils/mcp-nixos";
      inputs.nixpkgs.follows = "nixpkgs";
      inputs.flake-parts.inputs.nixpkgs-lib.follows = "nixpkgs";
    };
    # Pi's upstream flake carries its current runtime and model catalog.
    pi = {
      url = "github:earendil-works/pi/v1.0.4";
      inputs.nixpkgs.follows = "nixpkgs";
      inputs.nixpkgs-darwin-x64.follows = "nixpkgs";
    };
    pi-calm = {
      url = "github:kunchenguid/dotfiles";
      flake = false;
    };
    pi-web-access = {
      url = "github:nicobailon/pi-web-access";
      flake = false;
    };
    pi-fast-mode = {
      url = "github:Jonghakseo/pi-extension";
      flake = false;
    };
    # Claude Code plugins, pinned and loaded in place (see home/claude-plugins.nix).
    # `claude plugin install` is an imperative install that leaves a fresh
    # machine with nothing, so the sources are inputs and ride the weekly bump.
    # Not flakes: these are plugin repos, consumed as plain source trees.
    claude-plugins-official = {
      url = "github:anthropics/claude-plugins-official";
      flake = false;
    };
    claude-plugin-ponytail = {
      url = "github:DietrichGebert/ponytail";
      flake = false;
    };
  };

  outputs =
    inputs@{
      self,
      nixpkgs,
      nix-darwin,
      home-manager,
      ...
    }:
    let
      username = "alexmiller";
      system = "aarch64-darwin";
      pkgs = nixpkgs.legacyPackages.${system};
      manualOf = host: self.darwinConfigurations.${host}.config.system.build.manual;
      mkHost =
        { host, home }:
        nix-darwin.lib.darwinSystem {
          specialArgs = { inherit username inputs; };
          modules = [
            host
            ./modules/darwin-base.nix
            ./modules/manual.nix
            (
              { config, ... }:
              {
                manual = {
                  user = username;
                  repoUrl = "https://github.com/alexjmiller5/nix-config";
                  rev = self.rev or null;
                  bootstrapFile = ./docs/manual + "/${config.manual.host}-bootstrap.md";
                };
              }
            )
            ./modules/macos-defaults.nix
            ./modules/agent-chrome.nix
            ./modules/chatgpt-chrome.nix
            ./modules/chrome-policy.nix
            ./modules/xcode-agent.nix
            ./modules/wifi-watchdog.nix
            ./modules/nix-gc.nix
            inputs.agenix.darwinModules.default
            inputs.screentime-backup.darwinModules.default
            inputs.screentime-dashboard.darwinModules.default
            inputs.agent-dispatch.darwinModules.default
            inputs.flighty-sync.darwinModules.default
            inputs.callhistory-backup.darwinModules.default
            inputs.verdict.darwinModules.default
            inputs.sticker-sync.darwinModules.default
            inputs.receptor.darwinModules.default
            inputs.iris.darwinModules.default
            inputs.cochlea.darwinModules.default
            inputs.findmy-cli.darwinModules.default
            inputs.circle.darwinModules.default
            inputs.nix-homebrew.darwinModules.nix-homebrew
            {
              nix-homebrew = {
                enable = true;
                user = username;
              };
            }
            home-manager.darwinModules.home-manager
            {
              home-manager.useGlobalPkgs = true;
              home-manager.useUserPackages = true;
              home-manager.backupFileExtension = "backup";
              home-manager.sharedModules = [
                inputs.bookmark-mirror.homeModules.default
                inputs.soma.homeModules.default
                inputs.people-sync.homeModules.default
                inputs.page-archiver.homeModules.default
                inputs.ota-install.homeModules.default
                inputs.verdict.homeModules.default
                inputs.agent-wake.homeManagerModules.default
                inputs.agent-email.homeManagerModules.default
                inputs.agent-1password-auth.homeManagerModules.default
                inputs.hogs.homeManagerModules.default
                inputs.finance-scrape.homeManagerModules.default
                inputs.compliance.homeManagerModules.default
                inputs.places-sync.homeManagerModules.default
                inputs.session-recovery.homeModules.default
                inputs.agent-dispatch.homeModules.agent-accounts
              ];
              # Explicit per-input args (not `inherit inputs`) on purpose: each
              # exported homeModule documents exactly what a consumer must pass.
              home-manager.extraSpecialArgs = {
                inherit username;
                inherit (inputs)
                  cherri
                  pi
                  mcp-nixos
                  pi-calm
                  pi-web-access
                  pi-fast-mode
                  nix-vscode-extensions
                  nix-openclaw-tools
                  soma
                  shared-album-reminders
                  claude-plugins-official
                  claude-plugin-ponytail
                  ;
              };
              home-manager.users.${username} = import home;
            }
          ];
        };
    in
    {
      # RFC 166 formatting: `nix fmt` (also `just fmt`).
      formatter.aarch64-darwin = nixpkgs.legacyPackages.aarch64-darwin.nixfmt-tree;

      darwinConfigurations."mac-mini" = mkHost {
        host = ./hosts/mac-mini.nix;
        home = ./home/mac-mini.nix;
      };
      darwinConfigurations."macbook-air" = mkHost {
        host = ./hosts/macbook-air.nix;
        home = ./home/macbook-air.nix;
      };

      # Rendered MANUAL-<host>.md files (modules/manual.nix); `just manual`
      # copies them into the repo, and the check below fails when a committed
      # body (everything after the header line) has drifted from its render.
      packages.${system} = {
        codex-native = pkgs.callPackage ./pkgs/codex-native.nix { };
        rex-server = pkgs.callPackage ./pkgs/rex-server.nix { };
        manual-macbook-air = manualOf "macbook-air";
        manual-mac-mini = manualOf "mac-mini";
      };
      checks.${system}.manual-fresh = pkgs.runCommand "manual-fresh" { } ''
        cmp <(tail -n +2 ${manualOf "macbook-air"}) <(tail -n +2 ${./MANUAL-macbook-air.md}) \
          || { echo "MANUAL-macbook-air.md is stale: run just manual" >&2; exit 1; }
        cmp <(tail -n +2 ${manualOf "mac-mini"}) <(tail -n +2 ${./MANUAL-mac-mini.md}) \
          || { echo "MANUAL-mac-mini.md is stale: run just manual" >&2; exit 1; }
        touch $out
      '';

      # Reusable nix-darwin modules, same audience.
      darwinModules = {
        tailscale-ssh = ./modules/tailscale-ssh.nix;
        agent-chrome = ./modules/agent-chrome.nix;
        # needs home-manager's nix-darwin module
        chatgpt-chrome = ./modules/chatgpt-chrome.nix;
        chrome-policy = ./modules/chrome-policy.nix;
        xcode-agent = ./modules/xcode-agent.nix;
        wifi-watchdog = ./modules/wifi-watchdog.nix;
        nix-gc = ./modules/nix-gc.nix;
        notunes = ./modules/notunes.nix;
        macos-defaults = ./modules/macos-defaults.nix;
        # manual renders manual.steps into system.build.manual; manual-steps
        # is the bare option, for modules that only declare steps.
        manual = ./modules/manual.nix;
        manual-steps = ./modules/manual-steps.nix;
      };

      # Reusable home-manager modules, for consumption by other flakes
      # (e.g. a work-laptop config pinning this repo as an input).
      # git.nix identity uses mkDefault, so consumers can override the email.
      homeModules = {
        git = ./home/git.nix;
        git-signing = ./home/git-signing.nix;
        # git-hooks, git-signing, op-wrappers, spotify-player and ai-agent need
        # agent-1password-auth's homeManagerModules.default
        git-hooks = ./home/git-hooks.nix;
        zsh = ./home/zsh.nix;
        scripts = ./home/scripts.nix;
        user-clipboard = ./home/user-clipboard.nix;
        agent-1password-auth = inputs.agent-1password-auth.homeManagerModules.default;
        ai-agent = ./home/ai-agent.nix;
        automatic-updates = ./home/automatic-updates.nix;
        claude-rc = ./home/claude-rc.nix;
        agent-machine = ./home/agent-machine.nix;
        # needs an Xcode 27 install on the host (modules/xcode-agent.nix)
        apple-agent = ./home/apple-agent.nix;
        cli-tools = ./home/cli-tools.nix;
        mobile-traffic-capture = ./home/mobile-traffic-capture.nix;
        rust = ./home/rust.nix;
        go = ./home/go.nix;
        rex-server = ./home/rex-server.nix;
        rex-launcher = ./home/rex-launcher.nix;
        agent-config-links = ./home/agent-config-links.nix;
        # needs agent-dispatch's homeModules.agent-accounts
        agent-accounts = ./home/agent-accounts.nix;
        agent-wake = inputs.agent-wake.homeManagerModules.default;
        # needs pi, pi-calm, pi-web-access and pi-fast-mode inputs
        pi = ./home/pi.nix;
        nanogpt = ./home/nanogpt.nix;
        # needs mcp-nixos in extraSpecialArgs
        mcp = ./home/mcp.nix;
        # claude-plugins needs the consumer to pass claude-plugins-official
        # and claude-plugin-ponytail via extraSpecialArgs
        claude-plugins = ./home/claude-plugins.nix;
        machine-vault-git = ./home/machine-vault-git.nix;
        people-sync-operator = ./home/people-sync-operator.nix;
        # op-wrappers needs the consumer to pass nix-openclaw-tools via extraSpecialArgs
        op-wrappers = ./home/op-wrappers.nix;
        # dev-tools needs the consumer to pass cherri via extraSpecialArgs
        dev-tools = ./home/dev-tools.nix;
        ghostty = ./home/ghostty.nix;
        spotify-player = ./home/spotify-player.nix;
        # vscode needs the consumer to pass nix-vscode-extensions via extraSpecialArgs
        vscode = ./home/vscode.nix;
        aliases-dev = ./home/aliases/dev.nix;
        aliases-ai = ./home/aliases/ai.nix;
        aliases-infra = ./home/aliases/infra.nix;
        macos-duti = ./home/macos/duti.nix;
        macos-finder = ./home/macos/finder.nix;
        macos-hyper-key = ./home/macos/hyper-key.nix;
        macos-skydive-launcher = ./home/macos/skydive-launcher.nix;
        macos-window-management = ./home/macos/window-management.nix;
        macos-menu-bar = ./home/macos/menu-bar.nix;
        macos-spotlight-raycast = ./home/macos/spotlight-raycast.nix;
        macos-tor-browser-safest = ./home/macos/tor-browser-safest.nix;
        macos-nightlight = ./home/macos/nightlight.nix;
        macos-chrome-remote-debugging = ./home/macos/chrome-remote-debugging.nix;
        macos-audio-volume = ./home/macos/audio-volume.nix;
        macos-notification-prefs = ./home/macos/notification-prefs.nix;
        macos-screensaver = ./home/macos/screensaver.nix;
        heartbeat = ./home/heartbeat.nix;
        log-rotation = ./home/log-rotation.nix;
      };
    };
}
