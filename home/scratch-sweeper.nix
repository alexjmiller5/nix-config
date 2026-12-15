{
  config,
  lib,
  pkgs,
  ...
}:

# Daily sweep of scratch that never cleans itself up: Chrome's per-launch
# app-bundle clones (left behind by every killed Chrome) and Xcode
# DerivedData entries untouched for `derivedDataMaxAgeDays`. Selection rules
# live in scratch-sweeper.py; run it with --dry-run to preview.
let
  cfg = config.services.scratch-sweeper;
in
{
  options.services.scratch-sweeper = {
    enable = lib.mkEnableOption "a daily sweep of Chrome bundle clones and stale Xcode DerivedData";
    chromeIdleHours = lib.mkOption {
      type = lib.types.ints.positive;
      default = 24;
      description = "Minimum idle hours before removing a Chrome signing clone.";
    };
    derivedDataMaxAgeDays = lib.mkOption {
      type = lib.types.ints.positive;
      default = 14;
      description = "Remove a DerivedData entry once nothing in it changed for this many days.";
    };
    commandTimeoutSeconds = lib.mkOption {
      type = lib.types.ints.positive;
      default = 30;
      description = "Maximum wait per external inventory or supported prune command.";
    };
    workingTargetGiB = lib.mkOption {
      type = lib.types.ints.positive;
      default = 25;
      description = "Free-space planning target reported in logs; never widens cleanup scope or acts as a hard floor.";
    };
    pruneUvCache = lib.mkEnableOption "periodic supported uv cache prune (without --force)";
  };

  config = lib.mkIf cfg.enable {
    launchd.agents.scratch-sweeper = {
      enable = true;
      config = {
        Label = "com.alexmiller.scratch-sweeper";
        ProgramArguments = [
          (lib.getExe pkgs.python3)
          "${./scratch-sweeper.py}"
          "--chrome-hours"
          (toString cfg.chromeIdleHours)
          "--derived-data-days"
          (toString cfg.derivedDataMaxAgeDays)
          "--command-timeout"
          (toString cfg.commandTimeoutSeconds)
          "--working-target-gib"
          (toString cfg.workingTargetGiB)
        ] ++ lib.optional cfg.pruneUvCache "--prune-uv-cache";
        EnvironmentVariables.PATH = lib.concatStringsSep ":" (
          lib.optional cfg.pruneUvCache (lib.makeBinPath [ pkgs.uv ])
          ++ [ "/usr/bin" "/bin" "/usr/sbin" "/sbin" ]
        );
        StartCalendarInterval = [
          {
            Hour = 4;
            Minute = 30;
          }
        ];
        ProcessType = "Background";
        StandardOutPath = "${config.home.homeDirectory}/Library/Logs/scratch-sweeper.log";
        StandardErrorPath = "${config.home.homeDirectory}/Library/Logs/scratch-sweeper.log";
      };
    };
  };
}
