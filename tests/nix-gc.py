"""Exercise the module's actual shell body with fixture Nix, date and df only."""

import os
import shlex
import subprocess
import tempfile
from pathlib import Path

repo = Path(__file__).resolve().parent.parent
module = (repo / "modules/nix-gc.nix").read_text()
body = module.split("run = pkgs.writeShellScript \"nix-gc\" ''", 1)[1].split("'';", 1)[0]
with tempfile.TemporaryDirectory() as directory:
    root = Path(directory)
    calls = root / "calls"
    for command, text in {
        "nix-collect-garbage": 'echo "gc:$*" >> "$CALLS"; exit "$GC_STATUS"',
        "nix-env": 'echo "prune:$*" >> "$CALLS"; exit "${PRUNE_STATUS:-0}"',
        "nix-store": 'echo "optimise:$*" >> "$CALLS"; exit "$OPTIMISE_STATUS"',
        "df": 'echo df >> "$CALLS"; echo fixture-disk',
        "date": "echo fixture-date",
    }.items():
        p = root / command
        p.write_text("#!/bin/sh\n" + text + "\n")
        p.chmod(0o755)
    kept = root / "kept-profile"
    kept.touch()
    shell = body.replace("${nixBin}", str(root)).replace("${cfg.options}", "--fixture-option")
    shell = shell.replace(
        "${lib.escapeShellArgs cfg.profiles}", shlex.join([str(kept), str(root / "absent-profile")])
    )
    shell = shell.replace("${toString cfg.keepGenerations}", "5")
    assert "${" not in shell, shell
    shell = shell.replace("/bin/df", shlex.quote(str(root / "df"))).replace(
        "/bin/date", shlex.quote(str(root / "date"))
    )
    for gc, optimise, expected in [(29, 0, 29), (0, 17, 17), (0, 0, 0)]:
        calls.write_text("")
        result = subprocess.run(
            ["/bin/sh", "-c", shell],
            capture_output=True,
            text=True,
            env={
                **os.environ,
                "CALLS": str(calls),
                "GC_STATUS": str(gc),
                "OPTIMISE_STATUS": str(optimise),
            },
        )
        assert result.returncode == expected, (
            gc,
            optimise,
            result.returncode,
            result.stdout,
            result.stderr,
        )
        lines = calls.read_text().splitlines()
        assert lines.count("df") == 2, lines
        assert (any(line.startswith("optimise:") for line in lines)) == (gc == 0), lines
        assert "gc:--fixture-option" in lines, lines
        # Only existing profiles are pruned, to the newest 5, before collecting.
        assert [line for line in lines if line.startswith("prune:")] == [
            f"prune:-p {kept} --delete-generations +5"
        ], lines
        assert lines.index(f"prune:-p {kept} --delete-generations +5") < lines.index(
            "gc:--fixture-option"
        ), lines
        assert f"status {expected}" in result.stdout, result.stdout
    # A profile that cannot be pruned never stops the collection.
    calls.write_text("")
    result = subprocess.run(
        ["/bin/sh", "-c", shell],
        capture_output=True,
        text=True,
        env={
            **os.environ,
            "CALLS": str(calls),
            "GC_STATUS": "0",
            "OPTIMISE_STATUS": "0",
            "PRUNE_STATUS": "1",
        },
    )
    assert result.returncode == 0 and "gc:--fixture-option" in calls.read_text(), (
        result.returncode,
        calls.read_text(),
    )
    assert "could not prune" in result.stdout, result.stdout
print("nix-gc: failure propagation and final disk logging PASS")
