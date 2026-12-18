{
  config,
  lib,
  pkgs,
  ...
}:

# Daily snapshot + sync of the agent-config working clones, the same job on
# every machine: adopt Claude auto-memory dirs into the repo and link them
# back, commit, pull --rebase, push (scripts/agent-config-sync.sh; tests
# tests/agent-config-sync.sh, claude-memory.sh, wait-for-remote.sh). Daily +
# RunAtLoad; launchd runs missed calendar jobs on wake. Hosts stagger `minute`
# so they rarely race, and the script rebases and retries when they do.
let
  cfg = config.services.agent-config-sync;
  # writeShellApplication: shellcheck at build time, strict mode with it.
  sync = pkgs.writeShellApplication {
    name = "agent-config-sync";
    text = ''
      export PATH="${pkgs.python3}/bin:/etc/profiles/per-user/${config.home.username}/bin:/run/current-system/sw/bin:/usr/bin:/bin"
      ${builtins.readFile ../scripts/agent-config-sync.sh}
    '';
  };
in
{
  options.services.agent-config-sync = {
    enable = lib.mkEnableOption "the daily agent-config snapshot and sync job";
    minute = lib.mkOption {
      type = lib.types.ints.between 0 59;
      default = 0;
      description = "Minute past 10:00 local time of the daily run.";
    };
    discardPaths = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [ ];
      description = "Tracked agent-config paths whose local edits are dropped before each snapshot (another machine is authoritative for them).";
    };
    pullOnlyRepos = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [ ];
      description = "Extra clones the job only fast-forwards.";
    };
  };

  config = lib.mkIf cfg.enable {
    launchd.agents.agent-config-sync = {
      enable = true;
      config = {
        Label = "com.alexmiller.agent-config-sync";
        EnvironmentVariables = {
          # launchd does not source shell init; select the gh wrapper's enrolled
          # operator credential through the existing agent-op-env.sh seam.
          AGENT_SHELL = "repo-sync";
          AGENT_CONFIG_SYNC_DISCARD = lib.concatStringsSep " " cfg.discardPaths;
          AGENT_CONFIG_SYNC_PULL_ONLY = lib.concatStringsSep ":" cfg.pullOnlyRepos;
        };
        ProgramArguments = [ (lib.getExe sync) ];
        RunAtLoad = true;
        StartCalendarInterval = [
          {
            Hour = 10;
            Minute = cfg.minute;
          }
        ];
        StandardOutPath = "${config.home.homeDirectory}/Library/Logs/agent-config-sync.log";
        StandardErrorPath = "${config.home.homeDirectory}/Library/Logs/agent-config-sync.log";
      };
    };
  };
}
