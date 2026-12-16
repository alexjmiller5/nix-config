{ config, lib, ... }:

# SSH client config, split for privacy: this public module declares the
# structure (1Password agent by default); the actual host blocks — tailnet
# hostnames, server IPs, per-host key selectors — live in the private
# nix-secrets repo and are pulled in via Include, which ssh resolves at
# runtime. Nothing sensitive enters this repo or the nix store, and a fresh
# machine (before the private clone exists) just ignores the missing include.
{
  programs.ssh = {
    enable = true;
    enableDefaultConfig = false;

    # Tailscale SSH hosts disable the agent. For keyed hosts, the per-host
    # IdentityFile *.pub entries in the included file select among them.
    settings."*" = {
      IdentityAgent = ''"~/Library/Group Containers/2BUA8C4S2C.com.1password/t/agent.sock"'';

      # Two files, space-separated: ssh reads both and only ever WRITES to the
      # first, so ~/.ssh/known_hosts stays the mutable trust-on-first-use store
      # while the declared file below pins the hosts we already know. Without
      # it, a machine whose ~/.ssh/known_hosts is missing fails every git push
      # and fetch with "Host key verification failed".
      UserKnownHostsFile = "~/.ssh/known_hosts ${../dotfiles/ssh/known_hosts}";
    };

    includes = [
      "${config.home.homeDirectory}/.config/nix-secrets/ssh/hosts"
      # 1Password SSH bookmarks: app-generated host→key map (Settings →
      # Developer → SSH bookmarks config file). Ignored while absent, like
      # the nix-secrets include above.
      "${config.home.homeDirectory}/.ssh/1Password/config"
    ];
  };

  # Public-key selectors for the 1Password SSH agent — public by nature (GitHub
  # serves them at github.com/<user>.keys), so they live in this public repo
  # and a fresh machine gets them without any copying.
  home.file.".ssh/github.pub".source = ../dotfiles/ssh/github.pub;
  home.file.".ssh/gcp_vm.pub".source = ../dotfiles/ssh/gcp_vm.pub;
  home.file.".ssh/claude-code-signing.pub".source = ../dotfiles/ssh/claude-code-signing.pub;
  # Remove only the exact managed key sets. Preserve independently added keys.
  home.activation.retirePeerKeys = lib.hm.dag.entryAfter [ "linkGeneration" ] ''
    file="$HOME/.ssh/authorized_keys"
    if [ -f "$file" ] && [ ! -L "$file" ]; then
      case "$(/usr/bin/shasum -a 256 "$file" | cut -d ' ' -f1)" in
        a8fc39f815ddf125f51e70bc905a3416caeba188402ea5ada5ff841bd97c4b88|8037da5729f20ca5c06f8dd31b071e4314a5c76d2b4e02187a02a7d45b88944a)
          run /bin/unlink "$file"
          ;;
      esac
    fi
  '';
}
