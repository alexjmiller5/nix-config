{
  pkgs,
  lib,
  username,
  ...
}:

# Shared darwin host base — everything identical on every machine, injected
# for each host by mkHost (flake.nix). Host files carry only their diffs.
{
  system.stateVersion = 6;
  system.primaryUser = username;
  nixpkgs.hostPlatform = "aarch64-darwin";

  # 1password-cli: op (home/ai-agent.nix). terraform: BSL, shared dev
  # toolbox. vscode-extension- prefix: licensed/platform-specific extensions
  # from pkgs.vscode-extensions (laptop's home/vscode.nix; a no-op on hosts
  # that don't import it).
  nixpkgs.config.allowUnfreePredicate =
    pkg:
    builtins.elem (lib.getName pkg) [
      "1password-cli"
      "terraform"
    ]
    || lib.hasPrefix "vscode-extension-" (lib.getName pkg);

  # Both machines' nix installs (standalone installer on the laptop,
  # Determinate on the mini) manage the nix daemon themselves; nix-darwin
  # must not.
  nix.enable = false;
  # ...so the weekly GC + optimise is modules/nix-gc.nix, not nix.gc.
  services.nix-gc.enable = lib.mkDefault true;

  users.users.${username} = {
    name = username;
    home = "/Users/${username}";
  };

  environment.systemPackages = [
    pkgs.git
    pkgs.just
  ];

  # Passwordless rebuilds: switch-macbook / switch-mini (justfile) and any
  # agent shell can activate without a sudo prompt. Root-equivalent for
  # ${username} by construction (the flake IS the system), so the rule is
  # scoped to the one stable binary path rather than a blanket NOPASSWD.
  security.sudo.extraConfig = ''
    ${username} ALL=(root) NOPASSWD: /run/current-system/sw/bin/darwin-rebuild
  '';

  # Canonical flake location: darwin-rebuild and the infra aliases
  # (switch-*, valiases, …) resolve /etc/nix-darwin on either machine. A
  # string (not a path literal) keeps the symlink out-of-store; it points at
  # the machine's own working clone (companionRepos, machine-vault-git.nix).
  environment.etc."nix-darwin".source = "/Users/${username}/.config/nix-config";

  # Dedicated peer-agent keys set this marker so remote commands use the
  # agent's existing credential and signing routes. Keep other key-supplied
  # environment variables disabled.
  environment.etc."ssh/sshd_config.d/098-agent-environment.conf".text = ''
    PermitUserEnvironment AGENT_SHELL
  '';

  # De-quarantine declared casks — successor to brew's removed
  # --no-quarantine (Homebrew/brew#20755). Runs after brew bundle
  # (postActivation is last), so freshly installed casks are covered. Both
  # machines: the mini's agent-launched Chrome hits the same Gatekeeper
  # prompt a GUI login would. Covers every top-level entry of a cask
  # version dir, not just *.app: a bare-binary cask (claude-code@latest's
  # `claude`) exec'd from an ssh shell blocks in _dyld_start forever, since
  # Gatekeeper's first-launch prompt has no GUI session to land in. A
  # launch that already blocked BEFORE the strip stays blocked, and so does
  # every later exec of that path (syspolicyd keeps the verdict per path;
  # copying, replacing or touching the file does not clear it): restart it
  # from another installed distribution or reboot; SIP blocks restarting
  # syspolicyd on current macOS. Scoped to the Caskroom on purpose: anything else in
  # /Applications keeps its
  # Gatekeeper prompt. Quarantine-flag check on the root keeps re-runs
  # cheap (no recursive walk unless there's something to strip).
  system.activationScripts.postActivation.text = ''
    for link in /opt/homebrew/Caskroom/*/*/*; do
      app=$(/usr/bin/readlink "$link" || echo "$link")
      if [ -e "$app" ] && /usr/bin/xattr -p com.apple.quarantine "$app" >/dev/null 2>&1; then
        echo "de-quarantining $app" >&2
        # A half-upgraded bundle (brew's *.upgrading leftovers) can hold dangling
        # symlinks; a failed strip must not abort the whole activation.
        /usr/bin/xattr -dr com.apple.quarantine "$app" || true
      fi
    done
  '';

  # Homebrew itself is installed/pinned by nix-homebrew (flake.nix). zap:
  # anything not in a host's declared lists is uninstalled at switch — the
  # lists ARE the machine.
  homebrew.enable = true;
  homebrew.onActivation.cleanup = "zap";
}
