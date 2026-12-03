{
  config,
  lib,
  ...
}:

let
  cfg = config.macos.audioVolume;
  levels = lib.optional (cfg.output != null) "output volume ${toString cfg.output}"
    ++ lib.optional (cfg.alert != null) "alert volume ${toString cfg.alert}";
  command = [
    "/usr/bin/osascript"
    "-e"
    "set volume ${lib.concatStringsSep " " levels}"
  ];
  level = description: lib.mkOption {
    type = lib.types.nullOr (lib.types.ints.between 0 100);
    default = null;
    inherit description;
  };
in
{
  options.macos.audioVolume = {
    output = level "Default output volume percentage at activation and login.";
    alert = level "Default alert volume percentage at activation and login.";
  };

  config = lib.mkIf (levels != [ ]) {
    home.activation.macosAudioVolume = lib.hm.dag.entryAfter [ "setDarwinDefaults" ] ''
      run ${lib.escapeShellArgs command}
    '';

    launchd.agents.macos-audio-volume = {
      enable = true;
      config = {
        Label = "org.nix-community.home.macos-audio-volume";
        ProgramArguments = command;
        RunAtLoad = true;
      };
    };
  };
}
