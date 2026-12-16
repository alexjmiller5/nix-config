{ config, lib, pkgs, ... }:
let
  cfg = config.programs.pi-kimi;
in
{
  options.programs.pi-kimi = {
    enable = lib.mkEnableOption "manual text-only Kimi consultations through Pi";
    roleFile = lib.mkOption {
      type = lib.types.str;
      description = "Absolute path to reviewed Kimi instructions.";
    };
    package = lib.mkOption {
      type = lib.types.package;
      description = "Pi CLI package with support for disabling MCP and tools.";
    };
  };
  config = lib.mkIf cfg.enable {
    home.packages = [
      (pkgs.writeShellScriptBin "pi-kimi" ''
        export PI_KIMI_BIN=${lib.getExe cfg.package}
        export PI_KIMI_ROLE=${lib.escapeShellArg cfg.roleFile}
        exec ${pkgs.python3}/bin/python3 -I -B ${../scripts/pi-kimi.py} "$@"
      '')
    ];
  };
}
