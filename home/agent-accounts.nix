# Agent accounts: which Claude and Codex logins agents may use, in preference
# order. agent-account (agent-dispatch's homeModules.agent-accounts) picks the
# first one with usage left; `claude` and `cc` start through it, `cc-<n>` pins
# one. Extra homes share conversations and settings with the default home, so
# any account can resume any session. Docs: agent-config docs/agent-accounts.md.
{ config, lib, pkgs, ... }:

let
  claudeAccounts = builtins.filter (a: a.provider == "claude") config.programs.agent-accounts.accounts;
  extraClaude = builtins.filter (a: a.home != null) claudeAccounts;
in
{
  programs.agent-accounts = {
    enable = true;
    minPercent = 5;
    routeClaude = true;
    claudeCommand = "/opt/homebrew/bin/claude";
    accounts = [
      { name = "claude-1"; provider = "claude"; }
      { name = "claude-2"; provider = "claude"; home = ".claude-2"; }
      { name = "codex-1"; provider = "codex"; home = ".codex"; }
    ];
  };

  # cc-1, cc-2, ...: the same agent on one named account.
  programs.zsh.shellAliases = lib.listToAttrs (lib.imap1 (i: a: {
    name = "cc-${toString i}";
    value = "claude --account ${a.name}";
  }) claudeAccounts);

  # Each extra Claude home keeps its own .claude.json (it holds the account);
  # seed the same home-dir trust and computer-use enablement as ~/.claude.json.
  home.activation.agentAccountClaudeTrust = lib.hm.dag.entryAfter [ "agentAccountHomes" ] (
    lib.concatMapStrings (a: ''
      claudeJson="$HOME/${a.home}/.claude.json"
      [ -s "$claudeJson" ] || echo '{}' > "$claudeJson"
      want='.projects[$d].hasTrustDialogAccepted = true
        | .projects[$d].enabledMcpServers = ((.projects[$d].enabledMcpServers // []) as $e | $e + (["computer-use"] - $e))'
      if [ "$(${pkgs.jq}/bin/jq -c --arg d "$HOME" "$want" "$claudeJson")" != "$(${pkgs.jq}/bin/jq -c . "$claudeJson")" ]; then
        ${pkgs.jq}/bin/jq --arg d "$HOME" "$want" "$claudeJson" \
          > "$claudeJson.tmp" && mv "$claudeJson.tmp" "$claudeJson" && chmod 600 "$claudeJson"
      fi
    '') extraClaude
  );

  manual.steps = lib.listToAttrs (map (a: {
    name = "${a.name}-login";
    value = {
      title = "Sign into Claude Code as ${a.name}";
      owner = "claude-code";
      desktop = true;
      body = ''
        Run `claude --account ${a.name}`, then `/login` with that account's
        subscription, and approve the Keychain prompt. Then run
        `CLAUDE_CONFIG_DIR=~/${a.home} quota-axi --provider claude --allow-keychain-prompt`
        and choose Always Allow, so agent-account can read its usage.
        `agent-account status` shows a percentage for ${a.name} when both are done.
      '';
      verify = "agent-account status --json | jq -e '.[] | select(.name == \"${a.name}\") | .percent_left != null' >/dev/null";
      redo = "on a new machine";
    };
  }) extraClaude);
}
