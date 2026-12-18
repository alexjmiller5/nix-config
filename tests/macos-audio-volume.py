#!/usr/bin/env python3
# requires: nix
"""Check the macOS audio volume policy without changing the test host's volume."""

import json
from pathlib import Path
import shlex
import subprocess
import tempfile

root = Path(__file__).resolve().parents[1]
expression = r"""
let
  flake = builtins.getFlake ROOT;
  make = volume: (flake.inputs.home-manager.lib.homeManagerConfiguration {
    pkgs = flake.inputs.nixpkgs.legacyPackages.aarch64-darwin;
    modules = [ flake.homeModules.macos-audio-volume {
      home.username = "fixture";
      home.homeDirectory = "/tmp/audio-volume-fixture";
      home.stateVersion = "26.05";
      macos.audioVolume = volume;
    } ];
  }).config;
  capture = volume: let config = make volume; in {
    activation = config.home.activation.macosAudioVolume.data or null;
    job = config.launchd.agents.macos-audio-volume.config or null;
  };
in {
  inactive = capture {};
  silent = capture { output = 0; alert = 0; };
  outputOnly = capture { output = 25; };
  alertOnly = capture { alert = 45; };
  prefixed = capture { alert = 45; labelPrefix = "com.example"; };
}
""".replace("ROOT", json.dumps(str(root)))

values = json.loads(
    subprocess.check_output(
        ["nix", "eval", "--impure", "--json", "--expr", expression],
        text=True,
    )
)

assert values["inactive"] == {"activation": None, "job": None}
expected = {
    "silent": "set volume output volume 0 alert volume 0",
    "outputOnly": "set volume output volume 25",
    "alertOnly": "set volume alert volume 45",
}
with tempfile.TemporaryDirectory() as directory:
    for case, script in expected.items():
        result = values[case]
        arguments = ["/usr/bin/osascript", "-e", script]
        assert result["job"]["RunAtLoad"] is True
        assert result["job"]["Label"] == "org.nix-community.home.macos-audio-volume"
        log = "/tmp/audio-volume-fixture/Library/Logs/macos-audio-volume.log"
        assert result["job"]["StandardOutPath"] == result["job"]["StandardErrorPath"] == log
        assert result["job"]["ProgramArguments"] == arguments
        assert shlex.split(result["activation"]) == ["run", *arguments]
        subprocess.run(
            ["/usr/bin/osacompile", "-o", str(Path(directory) / f"{case}.scpt"), "-e", script],
            check=True,
        )

assert values["prefixed"]["job"]["Label"] == "com.example.macos-audio-volume"

print(
    "macOS audio volume: optional defaults, zero, independent levels, and AppleScript syntax passed"
)
