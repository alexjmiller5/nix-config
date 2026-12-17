"""Show what fills this Mac's disk and whether each item looks removable.

Read-only. Verdicts come from the path alone, so they are leads: whoever deletes
still has to check that the item is idle. Sizes are allocated decimal GB; APFS
clones are counted in full, so freeing an item can return less than its size.
"""

import argparse
import json
import os
import shutil
import subprocess
import sys
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path, PurePath

GB = 10**9
HOME = str(Path.home())
# The per-user /var/folders/xx/yyy directory; _CS_DARWIN_USER_DIR is its 0/ child.
USER_DIR = os.path.dirname(os.path.realpath(os.confstr(65536))) if sys.platform == "darwin" else "/nonexistent"
DATA = "/System/Volumes/Data"
ORDER = ["SAFE", "ASK", "LOOK", "KEEP"]
COLORS = {"SAFE": 32, "ASK": 33, "LOOK": 36, "KEEP": 90}

# First match wins. `*` matches exactly one path component. A rule nested inside
# another rule's directory is reported on its own and subtracted from the parent.
RULES = [
    ("SAFE", "~/.cache/uv", "uv downloads: uv cache prune"),
    ("SAFE", "~/.cache/.bun", "Bun downloads: bun pm cache rm"),
    ("SAFE", "~/.bun/install/cache", "Bun downloads: bun pm cache rm"),
    ("SAFE", "~/.npm", "npm downloads: npm cache clean --force"),
    ("SAFE", "~/.cargo/registry", "Rust downloads, fetched again on demand"),
    ("SAFE", "~/.cache/nix", "Nix evaluation and download cache"),
    ("SAFE", "~/Library/Caches/Homebrew", "brew cleanup -s"),
    ("SAFE", "~/Library/Developer/Xcode/DerivedData", "Xcode build output, if no build is running"),
    ("SAFE", "~/Library/Developer/Xcode/*DeviceSupport", "device symbols, copied again on next connect"),
    ("SAFE", "{user}/X/*.code_sign_clone", "browser launch copies; usually APFS clones that free little"),
    ("SAFE", "~/.local/state/session-recovery/restic-cache", "backup cache: restic cache --cleanup while backups are idle"),
    ("ASK", "~/.Trash", "Trash: empty it if nothing needs restoring"),
    ("ASK", "~/Library/Mobile Documents/.Trash", "iCloud Trash: empty it if nothing needs restoring"),
    ("ASK", "~/Downloads", "old downloads"),
    ("ASK", "~/.cache/*", "rebuildable by convention; check the owning tool first"),
    ("ASK", "~/Library/Caches/*", "app cache; quit the app first"),
    ("ASK", "{user}/T/*", "temp files; leftovers if no process has them open"),
    ("ASK", "{user}/C/*", "app cache; quit the app first"),
    ("ASK", "/private/tmp/*", "temp files; may belong to a running agent"),
    ("ASK", "/private/var/tmp/*", "temp files, test logs"),
    ("ASK", "~/.local/state/agent-scratch/*", "agent scratch, named by session ID; leftover if that session is finished"),
    ("ASK", "~/.local/state/agent-scratch", "smaller agent scratch folders, named by session ID"),
    ("ASK", "~/.claude/codex-imports/*", "evidence copied from converted Codex sessions"),
    ("ASK", "~/Library/Developer/CoreSimulator", "simulators: xcrun simctl delete unavailable"),
    ("ASK", "/Library/Developer/CoreSimulator", "simulator runtimes: xcrun simctl runtime list"),
    ("ASK", "~/Library/Developer/Xcode/Archives", "release archives with crash symbols"),
    ("ASK", "~/Library/Application Support/MobileSync", "iPhone backups"),
    ("KEEP", "~/.local/state/session-recovery", "session backups"),
    ("ASK", "~/.local/state/*", "app state; old migrations and rollouts inside are often finished"),
    ("KEEP", "~/.local/share/*", "app data"),
    ("KEEP", "~/.colima", "Linux VM disk for containers: docker system df"),
    ("KEEP", "~/.codex", "Codex sessions and state"),
    ("KEEP", "~/.claude", "Claude sessions and state"),
    ("KEEP", "~/Pictures/Photos Library.photoslibrary", "Photos, its previews and search index; managed by Photos"),
    ("KEEP", "~/Library/Messages", "message history and attachments"),
    ("KEEP", "~/Library/Group Containers/*", "app data"),
    ("KEEP", "~/Library/Containers/*", "app data"),
    ("KEEP", "~/Library/Daemon Containers", "macOS service data"),
    ("KEEP", "~/Library/Metadata", "Spotlight index"),
    ("KEEP", "~/Library/Application Support/*", "app data"),
    ("KEEP", "~/Desktop", "personal files (iCloud)"),
    ("KEEP", "~/Documents", "personal files (iCloud)"),
    ("KEEP", "/Applications/*", "installed app"),
    ("KEEP", "/Library/Developer/CommandLineTools", "Apple developer tools"),
    ("KEEP", "/opt/homebrew", "Homebrew packages, declared in nix-config"),
    ("KEEP", "/private/var/db", "macOS logs and databases, rotated by macOS"),
    ("KEEP", DATA + "/System", "macOS downloaded assets"),
]

# Work that makes a cleanup unsafe or misleading, by executable or argument.
BUSY = {
    "nix-store", "nix-collect-garbage", "nix-build", "darwin-rebuild", "xcodebuild",
    "restic", "session-recovery", "brew",
}
# These also run long-lived apps, so only their package commands count.
PACKAGE_MANAGERS = {"uv", "bun", "npm"}
PACKAGE_COMMANDS = {"install", "add", "sync", "ci", "cache", "update"}


def compile_rules(home=HOME, user=USER_DIR):
    return [(v, p.replace("~", home, 1).replace("{user}", user), n) for v, p, n in RULES]


def classify(path, rules):
    parts = len(PurePath(path).parts)
    for verdict, pattern, note in rules:
        # An absolute pattern matches component by component over the whole path.
        if len(PurePath(pattern).parts) == parts and PurePath(path).match(pattern):
            return verdict, note
    return None


def parse_du(text):
    sizes = {}
    for line in text.splitlines():
        kib, tab, path = line.partition("\t")
        if tab and kib.strip().isdigit():
            sizes[path] = int(kib) * 1024
    return sizes


def attribute(root, sizes, children, rules, minimum, covered=False):
    """Non-overlapping rows for root: each byte is reported in at most one row."""
    # Cleanup candidates are worth listing at a fifth of the normal size.
    if sizes[root] < minimum / 5:
        return []
    rule = classify(root, rules)
    rows = []
    for child in children.get(root, ()):
        rows += attribute(child, sizes, children, rules, minimum, covered or bool(rule))
    rest = sizes[root] - sum(row["bytes"] for row in rows)
    verdict, note = rule or ("LOOK", "many smaller items; du -hd1 to look inside")
    floor = minimum * {"SAFE": 0.2, "KEEP": 2}.get(verdict, 1)
    if (rule or not covered) and rest >= floor:
        rows.append({"bytes": rest, "verdict": verdict, "path": root, "note": note})
    return rows


def targets():
    """Directories to measure, split so the large ones run in parallel."""
    found = []
    for base in (HOME, HOME + "/Library"):
        for entry in os.scandir(base):
            if entry.is_dir(follow_symlinks=False) and entry.path != HOME + "/Library":
                found.append(entry.path)
    system = [
        "/Applications", "/Library", "/opt", "/Users/Shared", "/private/tmp",
        "/private/var/tmp", "/private/var/db", DATA + "/System", USER_DIR,
    ]
    return found + [p for p in system if os.path.isdir(p)]


def measure(path, timeout):
    """Return (sizes, finished). Unreadable folders are skipped by du."""
    try:
        done = subprocess.run(["/usr/bin/du", "-xk", "-d", "6", path],
                              stdout=subprocess.PIPE, stderr=subprocess.DEVNULL,
                              errors="surrogateescape", timeout=timeout)
    except subprocess.TimeoutExpired:
        return {}, False
    return parse_du(done.stdout), True


def busy(ps_output):
    names = set()
    for line in ps_output.splitlines():
        words = [os.path.basename(w) for w in line.split()[:3]]
        names.update(BUSY.intersection(words))
        if words[:1] and words[0] in PACKAGE_MANAGERS and PACKAGE_COMMANDS.intersection(words[1:]):
            names.add(words[0])
        if words[:1] == ["nix"] and {"build", "store", "flake"}.intersection(words):
            names.add("nix")
    return sorted(names)


def collect(minimum, timeout):
    rules = compile_rules()
    roots = targets()
    with ThreadPoolExecutor(8) as pool:
        results = list(pool.map(lambda p: measure(p, timeout), roots))
    rows, unfinished, measured = [], [], 0
    for root, (sizes, finished) in zip(roots, results):
        if not finished:
            unfinished.append(root)
        if root not in sizes:
            continue
        measured += sizes[root]
        children = {}
        for path in sizes:
            children.setdefault(os.path.dirname(path), []).append(path)
        rows += attribute(root, sizes, children, rules, minimum)
    rows.sort(key=lambda r: (ORDER.index(r["verdict"]), -r["bytes"]))

    df = subprocess.run(["/bin/df", "-k", DATA, "/nix"], capture_output=True, text=True).stdout
    volumes = {f[-1]: f for f in (line.split() for line in df.splitlines()[1:])}
    data = volumes[DATA]
    ps = subprocess.run(["/bin/ps", "-axo", "command="], capture_output=True,
                        text=True, errors="replace").stdout
    return {
        "free": int(data[3]) * 1024,
        "total": int(data[1]) * 1024,
        "data_used": int(data[2]) * 1024,
        "nix_used": int(volumes["/nix"][2]) * 1024 if "/nix" in volumes else 0,
        "unlisted": max(0, int(data[2]) * 1024 - sum(r["bytes"] for r in rows)),
        "unmeasured": max(0, int(data[2]) * 1024 - measured),
        "busy": busy(ps),
        "unfinished": unfinished,
        "items": rows,
    }


def render(report, color, width):
    def gb(n):
        return f"{n / GB:6.1f}"

    def short(path):
        path = path.replace(USER_DIR, "$TMPDIR/..").replace(HOME, "~", 1)
        return path if len(path) <= 52 else path[:24] + "..." + path[-25:]

    out = [f"{report['free'] / GB:.1f} GB free of {report['total'] / GB:.0f}   "
           f"(files {report['data_used'] / GB:.0f}, Nix {report['nix_used'] / GB:.0f}, rest macOS)"]
    if report["busy"]:
        out.append("Running now, so leave their files alone: " + ", ".join(report["busy"]))
    heads = {"SAFE": "comes back by itself", "ASK": "probably removable, check first",
             "LOOK": "mixed folders with no rule", "KEEP": "leave alone"}
    for verdict in ORDER:
        rows = [r for r in report["items"] if r["verdict"] == verdict]
        if not rows:
            continue
        head = f"{verdict}  {heads[verdict]}, {sum(r['bytes'] for r in rows) / GB:.1f} GB"
        out += ["", f"\033[1;{COLORS[verdict]}m{head}\033[0m" if color else head]
        for r in rows:
            line = f"{gb(r['bytes'])}  {short(r['path']):<52}  {r['note']}"
            out.append(line[:width].rstrip() if width else line.rstrip())
    out += ["", f"{gb(report['nix_used'])}  /nix: old builds go with nix-collect-garbage",
            f"{gb(report['unlisted'])}  not listed: small items, plus {report['unmeasured'] / GB:.1f} GB this user cannot read"]
    out += [f"Timed out, not counted: {p}" for p in report["unfinished"]]
    return "\n".join(out)


def main():
    ap = argparse.ArgumentParser(prog="hogs", description=__doc__.splitlines()[0] + " Never deletes anything.")
    ap.add_argument("--min", type=float, default=0.5, metavar="GB", help="smallest item to list (default 0.5; a fifth of that for SAFE, double for KEEP)")
    ap.add_argument("--timeout", type=float, default=90, metavar="S", help="limit per folder, for stalled iCloud reads (default 90)")
    ap.add_argument("--json", action="store_true", help="full paths and bytes, for agents")
    args = ap.parse_args()
    report = collect(args.min * GB, args.timeout)
    if args.json:
        print(json.dumps(report, indent=1))
    else:
        tty = sys.stdout.isatty()
        print(render(report, tty, shutil.get_terminal_size().columns if tty else 0))


if __name__ == "__main__":
    main()
