{
  config,
  lib,
  ...
}:

# Size-triggered rotation for user-owned logs. Nothing else rotates the
# launchd StandardOutPath files under ~/Library/Logs, and they grew until the
# disk filled. An hourly user agent copies each oversized log to a gzip
# generation and truncates it in place (home/log-rotate.sh; test
# tests/log-rotate.sh). Not newsyslog: it rotates by rename and has no
# copy-truncate mode, and launchd never reopens a job's log, so a long-running
# job would keep writing to the renamed (then deleted) file.
let
  cfg = config.services.log-rotation;
in
{
  options.services.log-rotation = {
    enable = lib.mkEnableOption "hourly size-triggered rotation of user-owned logs";
    labelPrefix = lib.mkOption {
      type = lib.types.str;
      default = "org.nix-community.home";
      description = "Reverse-DNS prefix of the launchd label (<prefix>.log-rotation).";
    };
    logs = lib.mkOption {
      type = lib.types.listOf (
        lib.types.submodule {
          options = {
            path = lib.mkOption {
              type = lib.types.str;
              description = "Absolute log path; shell globs are expanded at run time.";
            };
            maxSizeKB = lib.mkOption {
              type = lib.types.ints.positive;
              default = 10240;
              description = "Rotate once the log reaches this size.";
            };
            count = lib.mkOption {
              type = lib.types.ints.positive;
              default = 3;
              description = "Compressed generations to keep.";
            };
          };
        }
      );
      # Every launchd job in this configuration logs to ~/Library/Logs/<name>.log;
      # Homebrew services log under its prefix.
      default = [
        { path = "${config.home.homeDirectory}/Library/Logs/*.log"; }
        { path = "/opt/homebrew/var/log/*.log"; }
      ];
      description = "Logs to rotate. Writers must append (launchd's StandardOutPath does).";
    };
  };

  config = lib.mkIf cfg.enable {
    launchd.agents.log-rotation = {
      enable = true;
      config = {
        Label = "${cfg.labelPrefix}.log-rotation";
        ProgramArguments = [
          "/bin/sh"
          "${./log-rotate.sh}"
        ]
        ++ lib.concatMap (log: [
          log.path
          (toString log.maxSizeKB)
          (toString log.count)
        ]) cfg.logs;
        StartInterval = 3600;
        RunAtLoad = true;
        ProcessType = "Background";
        StandardOutPath = "${config.home.homeDirectory}/Library/Logs/log-rotation.log";
        StandardErrorPath = "${config.home.homeDirectory}/Library/Logs/log-rotation.log";
      };
    };
  };
}
