{
  config,
  lib,
  pkgs,
  ...
}:

{
  options.programs.go-development.enable = lib.mkEnableOption "the Go development toolchain";

  config = lib.mkIf config.programs.go-development.enable {
    home.packages = with pkgs; [
      go
    ];
    # Toolchain versions are pinned by Nix, including when go.mod asks for newer Go.
    home.sessionVariables.GOTOOLCHAIN = lib.mkDefault "local";
  };
}
