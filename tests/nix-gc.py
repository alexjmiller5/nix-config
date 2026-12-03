"""Exercise the module's actual shell body with fixture Nix, date and df only."""

import os
import shlex
import subprocess
import tempfile
from pathlib import Path

repo = Path(__file__).resolve().parent.parent
module = (repo / "modules/nix-gc.nix").read_text()
body = module.split('run = pkgs.writeShellScript "nix-gc" \'\'', 1)[1].split("'';", 1)[0]
with tempfile.TemporaryDirectory() as directory:
    root = Path(directory)
    calls = root / "calls"
    for command, text in {
        "nix-collect-garbage": 'echo "gc:$*" >> "$CALLS"; exit "$GC_STATUS"',
        "nix-store": 'echo "optimise:$*" >> "$CALLS"; exit "$OPTIMISE_STATUS"',
        "df": 'echo df >> "$CALLS"; echo fixture-disk',
        "date": "echo fixture-date",
    }.items():
        p = root / command
        p.write_text("#!/bin/sh\n" + text + "\n")
        p.chmod(0o755)
    shell = body.replace("${nixBin}", str(root)).replace("${cfg.options}", "--delete-older-than 14d")
    shell = shell.replace("/bin/df", shlex.quote(str(root / "df"))).replace("/bin/date", shlex.quote(str(root / "date")))
    for gc, optimise, expected in [(29, 0, 29), (0, 17, 17), (0, 0, 0)]:
        calls.write_text("")
        result = subprocess.run(["/bin/sh", "-c", shell], capture_output=True, text=True,
                                env={**os.environ, "CALLS": str(calls), "GC_STATUS": str(gc), "OPTIMISE_STATUS": str(optimise)})
        assert result.returncode == expected, (gc, optimise, result.returncode, result.stdout, result.stderr)
        lines = calls.read_text().splitlines()
        assert lines.count("df") == 2, lines
        assert (any(line.startswith("optimise:") for line in lines)) == (gc == 0), lines
        assert "gc:--delete-older-than 14d" in lines, lines
        assert f"status {expected}" in result.stdout, result.stdout
print("nix-gc: failure propagation and final disk logging PASS")
