#!/usr/bin/env python3
# requires: nix
"""Check the native Hyper key module's evaluated config; never remap input."""

import json
from pathlib import Path
import subprocess

ROOT = Path(__file__).resolve().parents[1]
expression = r"""
let
  flake = builtins.getFlake ROOT;
  make = extra: (flake.inputs.home-manager.lib.homeManagerConfiguration {
    pkgs = flake.inputs.nixpkgs.legacyPackages.aarch64-darwin;
    modules = [ flake.homeModules.macos-hyper-key {
      home.username = "fixture";
      home.homeDirectory = "/tmp/hyper-key-fixture";
      home.stateVersion = "26.05";
    } extra ];
  }).config;
  active = make { macos.hyperKey.enable = true; };
  script = config: builtins.readFile (builtins.head config.launchd.agents.native-hyper-key.config.ProgramArguments);
in {
  inactive = {
    hasActivation = (make {}).home.activation ? nativeHyperKey;
    agents = (make {}).launchd.agents;
    hasMarker = (make {}).xdg.configFile ? "hammerspoon/native-hyper";
  };
  marker = active.xdg.configFile."hammerspoon/native-hyper".text;
  job = builtins.removeAttrs active.launchd.agents.native-hyper-key.config [ "ProgramArguments" ];
  program = builtins.head active.launchd.agents.native-hyper-key.config.ProgramArguments;
  activation = active.home.activation.nativeHyperKey.data;
  custom = (make { macos.hyperKey = { enable = true; keyboardKey = "1234-5678-0"; labelPrefix = "com.example"; }; }).launchd.agents.native-hyper-key.config;
}
""".replace("ROOT", json.dumps(str(ROOT)))
result = subprocess.run(
    ["nix", "eval", "--impure", "--json", "--expr", expression], text=True, capture_output=True
)
assert result.returncode == 0, result.stderr
config = json.loads(result.stdout)
assert config["inactive"] == {"hasActivation": False, "agents": {}, "hasMarker": False}
assert config["marker"] == "f19\n"
log = "/tmp/hyper-key-fixture/Library/Logs/native-hyper-key.log"
assert {k: v for k, v in config["job"].items() if v is not None} == {
    "Label": "org.nix-community.home.native-hyper-key",
    "RunAtLoad": True,
    "StartInterval": 60,
    "StandardOutPath": log,
    "StandardErrorPath": log,
}, config["job"]
# Activation and the launchd agent apply the same script, and the keyboard's
# native modifier preference is pinned to the identity pair.
assert f"run {config['program']}" in config["activation"]
assert "com.apple.keyboard.modifiermapping.0-0-0" in config["activation"]
assert config["custom"]["Label"] == "com.example.native-hyper-key"
assert config["custom"]["ProgramArguments"][0] != config["program"]
print("hyper-key: opt-in, marker, label prefix, logs and shared apply script passed")
