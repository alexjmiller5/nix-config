{
  config,
  pkgs,
  lib,
  ...
}:

# User launchd agents (laptop): login items as RunAtLoad agents (no TCC
# prompts, fully declarative - the System Settings login-item list stays
# empty; the login-items-empty manual step below covers the one-time clear),
# plus the shared agent-config sync and simulator prune jobs.
let
  # Use Launch Services for Hammerspoon so login-agent reloads reuse its
  # running instance and its single IPC port. Raycast starts directly so its
  # global hooks are ready sooner.
  directLoginApps = [
    "Raycast"
  ];

  slug = app: lib.toLower (lib.replaceStrings [ " " ] [ "-" ] app);
  loginItem =
    app:
    let
      label = "login-${slug app}";
    in
    {
      enable = true;
      config = {
        Label = "com.alexmiller.login.${slug app}";
        ProgramArguments =
          if lib.elem app directLoginApps then
            [ "/Applications/${app}.app/Contents/MacOS/${app}" ]
          else
            [
              "/usr/bin/open"
              "-g"
              "-j"
              "-a"
              app
            ];
        RunAtLoad = true;
        # A launch failure (app missing or renamed) is otherwise invisible.
        StandardOutPath = "${config.home.homeDirectory}/Library/Logs/${label}.log";
        StandardErrorPath = "${config.home.homeDirectory}/Library/Logs/${label}.log";
      }
      // lib.optionalAttrs (lib.elem app directLoginApps) {
        ProcessType = "Interactive";
      };
    };
in
{
  imports = [
    ../modules/manual-steps.nix
    ./agent-config-sync.nix
    ./simulator-prune.nix
  ];

  # The laptop is authoritative for every agent-config path, so nothing is
  # discarded here. nix-secrets carries the private ssh host blocks.
  services.agent-config-sync = {
    enable = true;
    pullOnlyRepos = [ "${config.home.homeDirectory}/.config/nix-secrets" ];
  };

  launchd.agents = lib.listToAttrs (
    map (app: lib.nameValuePair "login-${slug app}" (loginItem app))
      # Current Open-at-Login list (2026-08-01 screenshot), minus:
      #  - FigmaAgent: Figma's self-registered helper — Figma owns it, leave it.
      [
        "1Password"
        "AltTab"
        "BetterDisplay"
        "CodexBar"
        "Google Chrome"
        "Hammerspoon"
        "Iris"
        "Notion Calendar"
        "Raycast"
        "Receptor"
        "Spotify"
      ]
  );

  # Human steps nix cannot do (rendered into MANUAL-<host>.md; verified by manual-check).
  manual.steps.login-items-empty = {
    title = "Empty the System Settings login-item list";
    owner = "agents";
    desktop = true;
    body = ''
      Login items are declared here as RunAtLoad launchd agents, so the native
      list (System Settings → General → Login Items & Extensions → Open at Login)
      must be empty - remove anything an app installer added, or it launches twice.
    '';
    verify = "[ -z \"$(osascript -e 'tell application \"System Events\" to get the name of every login item')\" ]";
  };

}
