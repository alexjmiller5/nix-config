{
  config,
  lib,
  ...
}:
let
  cfg = config.macos.skydiveLauncher;
  shortcut = builtins.toJSON { inherit (cfg) key keyCode modifiers; };
in
{
  # Global shortcut of the ChatGPT desktop app's Skydive launcher. The app
  # stores it as JSON bytes in its preferences and reads it at launch.
  options.macos.skydiveLauncher = {
    enable = lib.mkEnableOption "a declared shortcut for ChatGPT's Skydive launcher";
    key = lib.mkOption {
      type = lib.types.str;
      default = "Space";
      description = "Display name of the key.";
    };
    keyCode = lib.mkOption {
      type = lib.types.ints.unsigned;
      default = 49;
      description = "macOS virtual key code (49 is Space).";
    };
    modifiers = lib.mkOption {
      type = lib.types.ints.unsigned;
      # Shift 131072 + Control 262144 + Option 524288 + Command 1048576
      default = 1966080;
      description = ''
        Sum of NSEvent modifier flags. The default is all four, a chord no
        keyboard shortcut uses by hand, meant to be pressed by a hotkey tool.
      '';
    };
  };

  config = lib.mkIf cfg.enable {
    home.activation.skydiveLauncherShortcut = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
      run /usr/bin/defaults write com.openai.Tinysky skydive.launcherShortcut -data \
        "$(printf %s ${lib.escapeShellArg shortcut} | /usr/bin/xxd -p | /usr/bin/tr -d '\n')"
    '';
  };
}
