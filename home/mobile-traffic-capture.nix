{
  config,
  lib,
  pkgs,
  ...
}:

{
  options.programs.mobile-traffic-capture.enable = lib.mkEnableOption "on-demand mitmproxy and Reqcove capture tools";

  config = lib.mkIf config.programs.mobile-traffic-capture.enable {
    home.packages = [
      pkgs.mitmproxy
      (pkgs.callPackage ../pkgs/reqcove.nix { })
    ];
  };
}
