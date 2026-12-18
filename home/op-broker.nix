# op-broker: the headless replacement for desktop-app user auth. It holds the
# unlocked session (from op-unlock) in memory only, runs reads at once and
# holds every other op command, `op run` included, until the owner approves
# it with op-approve. Body in scripts/op-broker.py, test tests/op-broker.py.
{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.programs.op-broker;
  broker = pkgs.writeShellScriptBin "op-broker" ''
    export OP_BROKER_OP="''${OP_BROKER_OP:-${pkgs._1password-cli}/bin/op}"
    export OP_BROKER_SIGNIN_EXP="''${OP_BROKER_SIGNIN_EXP:-${../scripts/op-signin-pty.exp}}"
    export PATH="${pkgs.expect}/bin:$PATH"
    ${lib.optionalString (cfg.notifyCommand != null) ''
      export OP_BROKER_NOTIFY="''${OP_BROKER_NOTIFY:-${cfg.notifyCommand}}"
    ''}
    exec ${pkgs.python3}/bin/python3 ${../scripts/op-broker.py} "$@"
  '';
  approve = pkgs.writeShellScriptBin "op-approve" ''exec ${broker}/bin/op-broker approve "$@"'';
in
{
  options.programs.op-broker = {
    enable = lib.mkEnableOption "op-broker, approval-gated 1Password user auth for agents";
    notifyCommand = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
      description = "Shell command run with the pending requests on stdin (first line: ids) whenever an agent asks for approval.";
    };
  };

  config = lib.mkIf cfg.enable {
    home.packages = [
      broker
      approve
    ];
    opAuth.broker = "${broker}/bin/op-broker";
    launchd.agents.op-broker = {
      enable = true;
      config = {
        Label = "com.alexmiller.op-broker";
        ProgramArguments = [
          "${broker}/bin/op-broker"
          "serve"
        ];
        RunAtLoad = true;
        KeepAlive = true;
        StandardErrorPath = "${config.home.homeDirectory}/Library/Logs/op-broker.log";
      };
    };
  };
}
