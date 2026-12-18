{ config, lib, pkgs, ... }:
let
  cfg = config.programs.nanogpt;
in
{
  options.programs.nanogpt = {
    enable = lib.mkEnableOption "NanoGPT account login and key delivery for Pi";
  };
  config = lib.mkIf cfg.enable {
    home.packages = [
      (pkgs.writeShellScriptBin "nanogpt" ''
        exec ${pkgs.python3}/bin/python3 -I -B ${../scripts/nanogpt.py} "$@"
      '')
    ];
  };
}
