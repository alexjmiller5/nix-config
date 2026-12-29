# requires: macos
"""The switch reloads the update job's own launchd agent; the update must still finish."""

import os
from pathlib import Path
import plistlib
import subprocess
import sys
import tempfile
import time

script = Path(__file__).parents[1] / "scripts/system-updates.py"
domain = f"gui/{os.getuid()}"
label = f"test.system-updates-reload.{os.getpid()}"

with tempfile.TemporaryDirectory() as tmp:
    root = Path(tmp)
    stubs = root / "bin"
    stubs.mkdir()
    for name in ("git", "gh", "nix", "just"):
        (stubs / name).write_text("#!/bin/sh\nexit 0\n")
    # Stands in for darwin-rebuild, whose activation boots the agent out.
    (stubs / "sudo").write_text(
        f"#!/bin/sh\n/bin/launchctl bootout {domain}/{label}\nsleep 2\ntouch {root}/switched\n"
    )
    for stub in stubs.iterdir():
        stub.chmod(0o755)
    plist = root / f"{label}.plist"
    plist.write_bytes(
        plistlib.dumps(
            {
                "Label": label,
                "ProgramArguments": [
                    sys.executable,
                    str(script),
                    "--repo",
                    tmp,
                    "--host",
                    "test-host",
                    "--state",
                    f"{tmp}/state",
                ],
                "EnvironmentVariables": {"PATH": f"{stubs}:/usr/bin:/bin"},
                "RunAtLoad": True,
                "StandardOutPath": f"{tmp}/log",
                "StandardErrorPath": f"{tmp}/log",
            }
        )
    )
    subprocess.run(["/bin/launchctl", "bootstrap", domain, plist], check=True)
    try:
        success = root / "state/last-success"
        deadline = time.time() + 20
        while time.time() < deadline and not success.exists():
            time.sleep(0.2)
        loaded = (
            subprocess.run(
                ["/bin/launchctl", "print", f"{domain}/{label}"], capture_output=True
            ).returncode
            == 0
        )
        log = (root / "log").read_text()
        assert not loaded, f"the stub never booted the job out:\n{log}"
        assert (root / "switched").exists(), f"the reload killed the switch:\n{log}"
        assert success.exists(), f"the reload killed the update before it recorded success:\n{log}"
    finally:
        subprocess.run(["/bin/launchctl", "bootout", f"{domain}/{label}"], capture_output=True)
print("system-updates-reload: passed")
