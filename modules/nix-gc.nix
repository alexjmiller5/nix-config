{
  config,
  lib,
  pkgs,
  ...
}:

# Scheduled Nix store cleanup for hosts whose installer, not nix-darwin,
# manages Nix (nix.enable = false). nix-darwin's nix.gc / nix.optimise assert
# nix.enable, so this is their equivalent: a root LaunchDaemon (same label,
# org.nixos.nix-gc) that prunes each profile to its newest `keepGenerations`,
# runs the installed Nix's collect-garbage, then a store optimise
# (auto-optimise-store is unsafe on darwin). Old generations are what pin the
# store. Pruning is by count, not age: a host that switches many times a week
# never has a generation old enough for --delete-older-than to free anything.
let
  cfg = config.services.nix-gc;
  # The default profile holds the Nix that owns the store, whichever
  # multi-user installer put it there (Determinate or upstream).
  nixBin = "/nix/var/nix/profiles/default/bin";
  run = pkgs.writeShellScript "nix-gc" ''
    set -eu
    # Final disk reporting must run on failure without replacing the original
    # collect/optimise exit status. A failed collection skips optimisation.
    trap 'status=$?; trap - EXIT; echo "nix-gc finished with status $status"; /bin/df -h /nix || true; exit "$status"' EXIT
    echo "== $(/bin/date)"
    /bin/df -h /nix
    for profile in ${lib.escapeShellArgs cfg.profiles}; do
      [ -e "$profile" ] || continue
      ${nixBin}/nix-env -p "$profile" --delete-generations +${toString cfg.keepGenerations} \
        || echo "could not prune $profile"
    done
    ${nixBin}/nix-collect-garbage ${cfg.options}
    ${nixBin}/nix-store --optimise
  '';
in
{
  options.services.nix-gc = {
    enable = lib.mkEnableOption "scheduled Nix generation pruning, garbage collection and store optimisation";
    keepGenerations = lib.mkOption {
      type = lib.types.ints.positive;
      default = 5;
      description = "Newest generations kept in each of `profiles`, whatever their age; this bounds how far rollbacks reach.";
    };
    profiles = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [
        "/nix/var/nix/profiles/system"
      ]
      ++ lib.mapAttrsToList (
        name: _: "${config.users.users.${name}.home}/.local/state/nix/profiles/home-manager"
      ) (config.home-manager.users or { });
      defaultText = lib.literalMD "the system profile and each home-manager user's profile";
      description = "Profiles pruned to `keepGenerations` before collecting; absent ones are skipped.";
    };
    options = lib.mkOption {
      type = lib.types.str;
      default = "";
      description = "Extra arguments to nix-collect-garbage. An age flag here applies to every profile and can cut below `keepGenerations`.";
    };
    interval = lib.mkOption {
      type = lib.types.listOf (lib.types.attrsOf lib.types.int);
      default = [
        {
          Weekday = 7;
          Hour = 3;
          Minute = 15;
        }
      ];
      description = "launchd StartCalendarInterval entries for the run.";
    };
  };

  config = lib.mkIf cfg.enable {
    launchd.daemons.nix-gc = {
      command = "${run}";
      serviceConfig = {
        StartCalendarInterval = cfg.interval;
        StandardOutPath = "/var/log/nix-gc.log";
        StandardErrorPath = "/var/log/nix-gc.log";
      };
    };
  };
}
