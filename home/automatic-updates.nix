{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.services.automatic-updates;
  env = {
    PATH = "/etc/profiles/per-user/${config.home.username}/bin:/run/current-system/sw/bin:/nix/var/nix/profiles/default/bin:/opt/homebrew/bin:/usr/bin:/bin:/usr/sbin:/sbin";
    AGENT_SHELL = "repo-sync";
  };
  scripts = pkgs.runCommand "automatic-update-scripts" { } ''
    mkdir -p "$out"
    cp ${../scripts/package-updates.py} "$out/package-updates.py"
    cp ${../scripts/system-updates.py} "$out/system-updates.py"
    cp ${../scripts/update_schedule.py} "$out/update_schedule.py"
  '';
  # The URL is a capability, so it is read at run time from a file outside the store.
  pingUrlFile =
    job:
    lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
      description = ''
        File whose first line is a Healthchecks-style ping URL. The ${job} job
        pings it after a successful run and `<url>/fail` after a failed one;
        null disables the ping.
      '';
    };
  ping =
    file:
    lib.optionals (file != null) [
      "--ping-url-file"
      file
    ];
  job = name: args: hour: minute: extraEnv: {
    enable = true;
    config = {
      Label = "${cfg.labelPrefix}.${name}";
      ProgramArguments = args;
      EnvironmentVariables = env // extraEnv;
      StartCalendarInterval =
        map
          (retryHour: {
            Hour = retryHour;
            Minute = minute;
          })
          (
            lib.filter (retryHour: retryHour < 24) [
              hour
              (hour + 4)
              (hour + 8)
            ]
          );
      StandardOutPath = "${config.home.homeDirectory}/Library/Logs/${name}.log";
      StandardErrorPath = "${config.home.homeDirectory}/Library/Logs/${name}.log";
    };
  };
in
{
  options.services.automatic-updates = {
    enable = lib.mkEnableOption "automatic Homebrew upgrades and weekly verified Nix activation";
    host = lib.mkOption {
      type = lib.types.str;
      description = "Darwin flake configuration name.";
    };
    systemUpdateHour = lib.mkOption {
      type = lib.types.ints.between 0 23;
      default = 10;
      description = "Local hour for the daily scheduled Nix update attempt.";
    };
    labelPrefix = lib.mkOption {
      type = lib.types.str;
      default = "local";
      description = "Reverse-DNS prefix of the launchd labels (<prefix>.package-updates, <prefix>.system-updates).";
    };
    greedyCasks = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [ ];
      description = ''
        Casks the package job also upgrades with `--greedy` (casks that update
        themselves are skipped by a plain `brew upgrade`) and strips of the
        quarantine flag, so their CLIs launch from unattended shells.
      '';
    };
    packagePingUrlFile = pingUrlFile "package";
    systemPingUrlFile = pingUrlFile "system";
    repository = lib.mkOption {
      type = lib.types.str;
      default = "${config.xdg.configHome}/nix-config";
    };
  };
  config = lib.mkIf cfg.enable {
    launchd.agents.package-updates = job "package-updates" (
      [
        "${pkgs.python3}/bin/python3"
        "${scripts}/package-updates.py"
        "/opt/homebrew/bin/brew"
        "--state"
        "${config.xdg.stateHome}/package-updates"
      ]
      ++ lib.concatMap (cask: [
        "--greedy-cask"
        cask
      ]) cfg.greedyCasks
      ++ ping cfg.packagePingUrlFile
    ) 10 15 { HOMEBREW_NO_AUTO_UPDATE = "1"; };
    launchd.agents.system-updates = job "system-updates" (
      [
        "${pkgs.python3}/bin/python3"
        "${scripts}/system-updates.py"
        "--repo"
        cfg.repository
        "--host"
        cfg.host
        "--state"
        "${config.xdg.stateHome}/system-updates"
      ]
      ++ ping cfg.systemPingUrlFile
    ) cfg.systemUpdateHour 30 { };
  };
}
