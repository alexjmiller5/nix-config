# requires: nix
"""Verify the paired cloud origin and credential argv on both macOS profiles."""

import json
import shlex
import subprocess
from pathlib import Path


def test_host(host):
    route = json.loads(
        subprocess.check_output(
            [
                "nix",
                "eval",
                "--json",
                f".#darwinConfigurations.{host}.config",
                "--apply",
                """config: let
          home = config.home-manager.users.${config.system.primaryUser};
          cortex = home.programs.cortex;
        in {
          inherit (cortex) url;
          proxyHeadersCommand = cortex.proxyHeadersCommand or null;
          package = toString cortex.package;
          env = builtins.intersectAttrs {
            CORTEX_URL = null;
            CORTEX_PROXY_HEADERS_COMMAND = null;
            CORTEX_PROXY_HEADERS = null;
          } home.home.sessionVariables;
          zshenv = builtins.filter (line: builtins.match ".*CORTEX_(URL|PROXY_HEADERS.*)=.*" line != null)
            (builtins.filter builtins.isString (builtins.split "\\n" home.programs.zsh.envExtra));
          miniServer = config.services.cortex.enable;
        }""",
            ],
            cwd=Path(__file__).resolve().parents[1],
            text=True,
        )
    )
    url = "https://cortex.nqipomyrjb.workers.dev"
    argv = [f"{route['package']}/bin/cortex", "macos-credentials", "read"]
    assert route["url"] == url, (host, route)
    assert route["proxyHeadersCommand"] == argv, (host, route)
    assert route["env"] == {
        "CORTEX_URL": url,
        "CORTEX_PROXY_HEADERS_COMMAND": json.dumps(argv, separators=(",", ":")),
    }, (host, route)
    exports = [shlex.split(line) for line in route["zshenv"]]
    assert exports == [
        ["export", f"{key}={route['env'][key]}"]
        for key in (
            "CORTEX_URL",
            "CORTEX_PROXY_HEADERS_COMMAND",
        )
    ], (host, route)
    assert route["miniServer"] is False, (host, route)
    print(f"{host}: paired HTTPS and installed credential helper, mini listener disabled")


for hostname in ("mac-mini", "macbook-air"):
    test_host(hostname)
