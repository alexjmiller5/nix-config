{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.programs.rex-server;
  dataDir = "${config.home.homeDirectory}/Library/Application Support/rex";
  logsDir = "${config.home.homeDirectory}/Library/Logs";
  serverConfig = pkgs.writeText "rex-server.lua" (
    if cfg.resumeExactAgents then builtins.readFile ../dotfiles/rex/agent-resume.lua else ''
      rex.set("resume.defaults", false)
    ''
  );
  # Launch the signed Rex binary directly (no Nix shell in between): macOS
  # credits TCC grants to the first non-Apple program launchd starts, so a
  # store-path bash here made every rebuild need fresh Screen Recording,
  # Accessibility and Automation approvals.
  serverArgs = [
    (lib.getExe cfg.package)
    "server"
    "run"
    "--state-dir"
    dataDir
    "--config"
    (toString serverConfig)
    "--socket-mode"
    "0600"
    "--no-fs"
  ]
  ++ lib.optionals (cfg.tailscaleHostname != null) [
    "--tailscale"
    "--tailscale-hostname"
    cfg.tailscaleHostname
  ];
in
{
  options.programs.rex-server = {
    enable = lib.mkEnableOption "the local Rex terminal server";
    resumeExactAgents = lib.mkEnableOption "resuming Claude and Codex terminals launched with an exact conversation ID";
    tailscaleHostname = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
      description = "The hostname of the enrolled owner-only Rex Tailscale node.";
    };
    package = lib.mkPackageOption pkgs "rex-server" {
      default = null;
    } // {
      default = pkgs.callPackage ../pkgs/rex-server.nix { };
    };
  };

  config = lib.mkIf cfg.enable {
    home.packages = [ cfg.package ];

    # The launch agent owns the default socket and the saved sessions.
    # An SSH client arriving before login startup must wait for that server.
    home.sessionVariables.REX_AUTOSTART = "0";

    # Unloading a running multiplexer would terminate the user's shells.
    # Stage its next-login definition before Home Manager compares agents.
    home.activation.preserveRexSessions =
      lib.hm.dag.entryBetween [ "setupLaunchAgents" ] [ "writeBoundary" ] ''
        rexPlist=org.nix-community.rex-server.plist
        rexDest="$HOME/Library/LaunchAgents/$rexPlist"
        if [ -f "$rexDest" ] && /bin/launchctl print "gui/$(id -u)/org.nix-community.rex-server" | grep 'state = running' >/dev/null; then
          if ! cmp -s "$newGenPath/LaunchAgents/$rexPlist" "$rexDest"; then
            run install -Dm444 -T "$newGenPath/LaunchAgents/$rexPlist" "$rexDest"
          fi
        fi
      '';

    home.activation.rexServerStateDir = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
      run install -d -m 700 ${lib.escapeShellArg dataDir}
    '';

    launchd.agents.rex-server = {
      enable = true;
      config = {
        Label = "org.nix-community.rex-server";
        ProgramArguments = serverArgs;
        RunAtLoad = true;
        KeepAlive = true;
        ThrottleInterval = 10;
        EnvironmentVariables.PATH = lib.concatStringsSep ":" [
          "${config.home.profileDirectory}/bin"
          "/run/current-system/sw/bin"
          "/usr/bin"
          "/bin"
        ];
        StandardOutPath = "${logsDir}/rex-server.log";
        StandardErrorPath = "${logsDir}/rex-server.log";
      };
    };
  };
}
