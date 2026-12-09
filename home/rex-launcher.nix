{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.programs.rex-launcher;
in
{
  options.programs.rex-launcher = {
    enable = lib.mkEnableOption "the Rex terminal launcher";
    session = lib.mkOption {
      type = lib.types.str;
      default = "Default";
      description = "Rex session in which to open new terminal windows.";
    };
    server = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
      description = "Explicit Rex server address when the launcher targets a remote machine.";
    };
  };

  config = lib.mkIf cfg.enable {
    home.packages = [
      (pkgs.writeShellApplication {
        name = "hdr";
        text = ''
          unset REX_SERVER REX_BLOCK
          rex=(rex --autostart=false)
          ${lib.optionalString (cfg.server != null) ''
            rex+=(--server ${lib.escapeShellArg cfg.server})
          ''}
          if [[ ${"$"}{1:-} == new ]]; then
            shift
            if (( $# )); then
              exec "${"$"}{rex[@]}" run -s ${lib.escapeShellArg cfg.session} -- "$@"
            fi
            exec "${"$"}{rex[@]}" window new -s ${lib.escapeShellArg cfg.session} Terminal
          fi
          if (( $# == 0 )); then
            exec "${"$"}{rex[@]}" ls
          fi
          exec "${"$"}{rex[@]}" "$@"
        '';
      })
    ];
  };
}
