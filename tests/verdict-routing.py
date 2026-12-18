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
          verdict = home.programs.verdict;
        in {
          inherit (verdict) url;
          proxyHeadersCommand = verdict.proxyHeadersCommand or null;
          package = toString verdict.package;
          env = builtins.intersectAttrs {
            VERDICT_URL = null;
            VERDICT_PROXY_HEADERS_COMMAND = null;
            VERDICT_PROXY_HEADERS = null;
          } home.home.sessionVariables;
          zshenv = builtins.filter (line: builtins.match ".*VERDICT_(URL|PROXY_HEADERS.*)=.*" line != null)
            (builtins.filter builtins.isString (builtins.split "\\n" home.programs.zsh.envExtra));
          miniServer = config.services.verdict.enable;
        }""",
            ],
            cwd=Path(__file__).resolve().parents[1],
            text=True,
        )
    )
    url = "https://verdict.nqipomyrjb.workers.dev"
    argv = [f"{route['package']}/bin/verdict", "macos-credentials", "read"]
    assert route["url"] == url, (host, route)
    assert route["proxyHeadersCommand"] == argv, (host, route)
    assert route["env"] == {
        "VERDICT_URL": url,
        "VERDICT_PROXY_HEADERS_COMMAND": json.dumps(argv, separators=(",", ":")),
    }, (host, route)
    exports = [shlex.split(line) for line in route["zshenv"]]
    assert exports == [
        ["export", f"{key}={route['env'][key]}"]
        for key in (
            "VERDICT_URL",
            "VERDICT_PROXY_HEADERS_COMMAND",
        )
    ], (host, route)
    assert route["miniServer"] is False, (host, route)
    print(f"{host}: paired HTTPS and installed credential helper, mini listener disabled")


for hostname in ("mac-mini", "macbook-air"):
    test_host(hostname)
