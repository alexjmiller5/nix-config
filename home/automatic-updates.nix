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
  job = name: args: hour: minute: extraEnv: {
    enable = true;
    config = {
      Label = "local.${name}";
      ProgramArguments = args;
      EnvironmentVariables = env // extraEnv;
      StartCalendarInterval = map (retryHour: {
        Hour = retryHour;
        Minute = minute;
      }) (lib.filter (retryHour: retryHour < 24) [ hour (hour + 4) (hour + 8) ]);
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
    repository = lib.mkOption {
      type = lib.types.str;
      default = "${config.xdg.configHome}/nix-config";
    };
  };
  config = lib.mkIf cfg.enable {
    launchd.agents.package-updates = job "package-updates" [
      "${pkgs.python3}/bin/python3"
      "${scripts}/package-updates.py"
      "/opt/homebrew/bin/brew"
      "--state"
      "${config.xdg.stateHome}/package-updates"
    ] 10 15 { HOMEBREW_NO_AUTO_UPDATE = "1"; };
    launchd.agents.system-updates = job "system-updates" [
      "${pkgs.python3}/bin/python3"
      "${scripts}/system-updates.py"
      "--repo"
      cfg.repository
      "--host"
      cfg.host
      "--state"
      "${config.xdg.stateHome}/system-updates"
    ] cfg.systemUpdateHour 30 { };
  };
}
