{ config, lib, pkgs, ... }:

let
  cfg = config.services.agent-wake;
  agentWake = pkgs.writeShellApplication {
    name = "agent-wake";
    text = ''
      export AGENT_WAKE_STATE_DIR="''${AGENT_WAKE_STATE_DIR:-${config.xdg.stateHome}/agent-wake}"
      exec ${pkgs.python3}/bin/python3 "${cfg.script}" "$@"
    '';
  };
in
{
  options.services.agent-wake = {
    enable = lib.mkEnableOption "the supervised Agent Wake CLI and login worker";
    script = lib.mkOption {
      type = lib.types.str;
      default = "${config.xdg.configHome}/agent-config/skills/agent-wake/scripts/agent-wake";
      description = "Absolute path to the managed Agent Wake entry point";
    };
    environment = lib.mkOption {
      type = lib.types.attrsOf lib.types.str;
      default = { };
      description = "Extra nonsecret environment for the local Agent Wake worker";
    };
  };

  config = lib.mkIf cfg.enable {
    home.packages = [ agentWake ];
    launchd.agents.agent-wake = {
      enable = true;
      config = {
        Label = "org.agent-config.agent-wake";
        ProgramArguments = [ (lib.getExe agentWake) "worker" ];
        EnvironmentVariables = cfg.environment;
        RunAtLoad = true;
        KeepAlive = true;
        ThrottleInterval = 10;
        StandardErrorPath = "${config.home.homeDirectory}/Library/Logs/agent-wake.log";
      };
    };
  };
}
