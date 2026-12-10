{ config, lib, pkgs, ... }:

let
  cfg = config.programs.tor-browser-safest;
  preferencesPath = "tor-browser/user.js";
in
{
  options.programs.tor-browser-safest.enable = lib.mkEnableOption "Tor Browser's Safest security level";

  config = lib.mkIf cfg.enable {
    xdg.configFile.${preferencesPath}.text = ''
      user_pref("browser.security_level.security_slider", 1);
      user_pref("browser.security_level.security_custom", false);
    '';

    # Tor selects a randomly named profile. Read its default from profiles.ini.
    home.activation.torBrowserSafest = lib.hm.dag.entryAfter [ "linkGeneration" ] ''
      run ${pkgs.python3}/bin/python3 ${../../scripts/tor-browser-safest.py} \
        "$HOME/Library/Application Support/TorBrowser-Data/Browser" \
        ${lib.escapeShellArg "${config.xdg.configHome}/${preferencesPath}"}
    '';
  };
}
