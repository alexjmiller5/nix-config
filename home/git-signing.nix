{ config, lib, ... }:
{
  # Agent shells sign with the AI Agent key (agent-1password-auth's op-ssh-sign).
  programs.op-ssh-sign = {
    enable = true;
    keyRef = "op://${config.opAuth.vaultId}/o4tzeux2s6pdl4ougagx5pzie4/private key?ssh-format=openssh";
    publicKeyFile = "${config.home.homeDirectory}/.ssh/claude-code-signing.pub";
  };
  programs.git.settings = {
    user.signingkey = lib.mkDefault "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIKWqJ5X61r/CFl99qjU/rZyIB4DCQpVI+cF0y33WSSMC";
    commit.gpgsign = lib.mkDefault true;
  };
}
