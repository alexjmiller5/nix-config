# requires: nix
"""Verify that only the host with a managed Rex server disables autostart."""

import json
import subprocess
from pathlib import Path


repo = Path(__file__).resolve().parents[1]
for host, expected in (("mac-mini", "0"), ("macbook-air", None)):
    actual = json.loads(
        subprocess.check_output(
            [
                "nix",
                "eval",
                "--json",
                f".#darwinConfigurations.{host}.config",
                "--apply",
                """config:
              config.home-manager.users.${config.system.primaryUser}
                .home.sessionVariables.REX_AUTOSTART or null
            """,
            ],
            cwd=repo,
            text=True,
        )
    )
    assert actual == expected, (host, actual, expected)
