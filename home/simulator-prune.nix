{ config, pkgs, ... }:

# Monthly, on every host with Xcode: delete iOS simulator runtimes unused for
# 30+ days (each is 5-8 GB; Xcode re-downloads on demand so over-deleting
# costs a download, not breakage) and clear simulator devices orphaned by
# removed runtimes.
let
  simulatorPrune = pkgs.writeShellScript "simulator-prune" ''
    set -uo pipefail
    echo "== $(/bin/date)"
    /usr/bin/xcrun simctl runtime delete --notUsedSinceDays 30 || true
    /usr/bin/xcrun simctl delete unavailable || true
  '';
in
{
  launchd.agents.simulator-prune = {
    enable = true;
    config = {
      Label = "com.alexmiller.simulator-prune";
      ProgramArguments = [ "${simulatorPrune}" ];
      StartCalendarInterval = [
        {
          Day = 1;
          Hour = 9;
          Minute = 45;
        }
      ];
      StandardOutPath = "${config.home.homeDirectory}/Library/Logs/simulator-prune.log";
      StandardErrorPath = "${config.home.homeDirectory}/Library/Logs/simulator-prune.log";
    };
  };
}
