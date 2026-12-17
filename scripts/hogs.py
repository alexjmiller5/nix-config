"""Show what fills this Mac's disk and whether each item looks removable.

The report never deletes. `hogs clean` deletes the SAFE section, `hogs clean ask`
the ASK section, `hogs clean --pick` chosen ASK items, each after one question.
Verdicts come from the path alone, so cleaning first skips whatever is in use and
flags recent or uncommitted work. Sizes are allocated decimal GB; APFS
clones are counted in full, so freeing an item can return less than its size.
"""

import argparse
import glob
import json
import os
import plistlib
import re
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
    ("KEEP", "~/Library/Developer/Xcode/Archives", "release archives with crash symbols"),
    ("KEEP", "~/Library/Application Support/MobileSync", "iPhone backups"),
    ("KEEP", "~/.local/state/session-recovery", "session backups"),
    ("KEEP", "~/.local/state/people-sync/comm", "import outbox, may hold events not uploaded yet"),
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

# Cleanup through the owning tool instead of deleting files.
COMMANDS = {
    "~/.cache/uv": ["uv", "cache", "prune"],
    "~/.cache/.bun": ["bun", "pm", "cache", "rm"],
    "~/.bun/install/cache": ["bun", "pm", "cache", "rm"],
    "~/.npm": ["npm", "cache", "clean", "--force"],
    "~/Library/Caches/Homebrew": ["brew", "cleanup", "-s"],
    "~/Library/Developer/CoreSimulator": ["xcrun", "simctl", "delete", "unavailable"],
}
# Skip the item while any of these run; open files alone would not show it.
NEEDS_IDLE = {
    "~/.cache/uv": {"uv"},
    "~/.cache/.bun": {"bun"},
    "~/.bun/install/cache": {"bun"},
    "~/.npm": {"npm"},
    "~/Library/Caches/Homebrew": {"brew"},
    "~/.cache/nix": {"nix", "nix-store", "nix-build", "darwin-rebuild"},
    "~/.cargo/registry": {"cargo"},
    "~/Library/Developer/Xcode/DerivedData": {"xcodebuild", "Xcode"},
    "~/Library/Developer/CoreSimulator": {"xcodebuild", "Xcode"},
    "{user}/X/*.code_sign_clone": {"Google Chrome"},
    "~/.local/state/session-recovery/restic-cache": {"restic", "session-recovery"},
}

# Work that makes a cleanup unsafe or misleading, by executable or argument.
BUSY = {
    "nix-store", "nix-collect-garbage", "nix-build", "darwin-rebuild", "xcodebuild",
    "restic", "session-recovery", "brew", "cargo",
}
# These also run long-lived apps, so only their package commands count.
PACKAGE_MANAGERS = {"uv", "bun", "npm"}
PACKAGE_COMMANDS = {"install", "add", "sync", "ci", "cache", "update"}


def compile_rules(home=HOME, user=USER_DIR):
    return [(v, p.replace("~", home, 1).replace("{user}", user), n, p) for v, p, n in RULES]


def classify(path, rules):
    parts = len(PurePath(path).parts)
    for verdict, pattern, note, rule in rules:
        # An absolute pattern matches component by component over the whole path.
        if len(PurePath(pattern).parts) == parts and PurePath(path).match(pattern):
            return verdict, note, rule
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
    verdict, note, pattern = rule or ("LOOK", "many smaller items; du -hd1 to look inside", None)
    floor = minimum * {"SAFE": 0.2, "KEEP": 2}.get(verdict, 1)
    if (rule or not covered) and rest >= floor:
        rows.append({"bytes": rest, "verdict": verdict, "path": root, "note": note, "rule": pattern})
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
    system = subprocess.run(["nix", "path-info", "-S", "/run/current-system"], capture_output=True, text=True).stdout.split()
    return {
        "nix_current": int(system[1]) if len(system) > 1 else 0,
        "free": int(data[3]) * 1024,
        "total": int(data[1]) * 1024,
        "data_used": int(data[2]) * 1024,
        "nix_used": int(volumes["/nix"][2]) * 1024 if "/nix" in volumes else 0,
        "unlisted": max(0, int(data[2]) * 1024 - sum(r["bytes"] for r in rows)),
        "unmeasured": max(0, int(data[2]) * 1024 - measured),
        "busy": busy(processes()),
        "unfinished": unfinished,
        "items": rows,
    }


def processes():
    return subprocess.run(["/bin/ps", "-axwwo", "command="], capture_output=True,
                          text=True, errors="replace").stdout


def running(ps_output):
    names = set(busy(ps_output))
    for app in ("Google Chrome", "Xcode"):
        if f"/{app}.app/Contents/MacOS/{app}" in ps_output:
            names.add(app)
    return names


def open_paths():
    result = subprocess.run(["/usr/sbin/lsof", "-nP", "-w", "-Fn"], capture_output=True,
                            text=True, errors="surrogateescape", timeout=120)
    paths = {line[1:] for line in result.stdout.splitlines() if line.startswith("n/")}
    if not paths:
        raise SystemExit("hogs: lsof returned nothing, so open files are unknown. Nothing deleted.")
    return paths


def job_paths(directory=HOME + "/Library/LaunchAgents"):
    """Paths that scheduled jobs use; they are idle between runs, not abandoned."""
    def strings(value):
        if isinstance(value, dict):
            value = list(value.values())
        if isinstance(value, list):
            return [s for item in value for s in strings(item)]
        return [value] if isinstance(value, str) else []

    found = set()
    for name in glob.glob(directory + "/*.plist"):
        with open(name, "rb") as handle:
            for text in strings(plistlib.load(handle)):
                found.add(text)
                found.update(re.findall(r"/[^\s\"';:]+", text))
    return {path.rstrip("/") for path in found if path.startswith("/")}


def inside(path, parent):
    return path == parent or path.startswith(parent + "/")


def in_use(path, ps_output, opened):
    # Agent folders are named by session ID, which a live session has in its command.
    name = os.path.basename(path)
    if re.fullmatch(r"[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}", name) and name in ps_output:
        return "its agent session is running"
    if any(inside(entry, path) for entry in opened):
        return "has open files"
    return None


def busy_children(item, ps_output, opened):
    """A fixed folder (Trash, agent-scratch) holds unrelated things, so judge each alone."""
    if item["rule"] in COMMANDS or "*" in item["rule"]:
        return set()
    try:
        children = [os.path.join(item["path"], name) for name in os.listdir(item["path"])]
    except OSError:
        return set()  # deleting reports the same error
    return {child for child in children if in_use(child, ps_output, opened)}


def skip_reason(item, ps_output, names, opened, jobs):
    active = NEEDS_IDLE.get(item["rule"], set()) & names
    if active:
        return "in use by " + ", ".join(sorted(active))
    if item["rule"] in COMMANDS:
        tool = COMMANDS[item["rule"]][0]
        return None if shutil.which(tool) else f"{tool} is not installed"
    if item["path"] in jobs:
        return "used by a scheduled job"
    if "*" not in item["rule"]:
        return None
    return in_use(item["path"], ps_output, opened)


def warnings(path):
    found = []
    recent = subprocess.run(["/usr/bin/find", path, "-type", "f", "-mtime", "-2", "-print", "-quit"],
                            capture_output=True).stdout
    if recent:
        found.append("changed in the last 2 days")
    repos = subprocess.run(["/usr/bin/find", path, "-maxdepth", "4", "-name", ".git", "-prune", "-print"],
                           capture_output=True, text=True, errors="surrogateescape").stdout.splitlines()
    for repo in map(os.path.dirname, repos):
        git = ["git", "-C", repo]
        dirty = subprocess.run(git + ["status", "--porcelain"], capture_output=True)
        unpushed = subprocess.run(git + ["log", "-1", "--format=%h", "HEAD", "--branches", "--not", "--remotes"],
                                  capture_output=True)
        if dirty.returncode or dirty.stdout or unpushed.returncode or unpushed.stdout:
            found.append("has uncommitted or unpushed code")
            break
    return found


def protected_paths(verdict, rules, unchosen, jobs):
    """Everything a chosen folder may contain that this cleanup must leave."""
    ruled = {path for _, pattern, _, _ in rules for path in glob.glob(pattern, include_hidden=True)}
    return {p for p in ruled if classify(p, rules)[0] != verdict} | set(unchosen) | set(jobs)


def delete(path, protected, errors):
    """Remove path except protected descendants. Never follows symlinks."""
    if any(inside(path, keep) for keep in protected):
        return
    if os.path.isdir(path) and not os.path.islink(path):
        if any(inside(keep, path) for keep in protected):
            delete_contents(path, protected, errors)
        else:
            shutil.rmtree(path, onexc=lambda _f, name, error: errors.append(f"{name}: {error.strerror or error}"))
        return
    try:
        os.unlink(path)
    except OSError as error:
        errors.append(f"{path}: {error.strerror}")


def delete_contents(path, protected, errors):
    try:
        names = os.listdir(path)
    except OSError as error:
        errors.append(f"{path}: {error.strerror}")
        return
    for name in names:
        delete(os.path.join(path, name), protected, errors)


def clean_item(item, protected):
    errors = []
    # A protected parent (KEEP around a SAFE cache) says nothing about this item.
    protected = {p for p in protected if inside(p, item["path"])}
    command = COMMANDS.get(item["rule"])
    if command:
        done = subprocess.run(command, capture_output=True, text=True, errors="replace")
        if done.returncode:
            errors.append((done.stderr or done.stdout).strip()[-300:] or f"{command[0]} failed")
    # A rule naming one fixed folder (Trash, DerivedData) empties it; its owner expects it to exist.
    elif "*" not in item["rule"]:
        delete_contents(item["path"], protected, errors)
    else:
        delete(item["path"], protected, errors)
    return errors


def parse_pick(text, count):
    numbers = [int(n) for n in re.split(r"[\s,]+", text.strip()) if n]
    if any(not 1 <= n <= count for n in numbers):
        raise ValueError(text)
    return sorted(set(numbers))


def free_bytes():
    stat = os.statvfs(HOME)
    return stat.f_bavail * stat.f_frsize


def clean(report, verdict, pick, yes):
    rules = compile_rules()
    items = [row for row in report["items"] if row["verdict"] == verdict]
    listed = {row["path"] for row in items}
    ps_output = processes()
    names, opened, jobs = running(ps_output), open_paths(), job_paths()
    ready = []
    for item in items:
        reason = skip_reason(item, ps_output, names, opened, jobs)
        label = f"{item['bytes'] / GB:6.1f}  {item['path'].replace(HOME, '~', 1)}"
        if reason:
            print(f"  -  {label}\n             skipped: {reason}")
            continue
        ready.append(item)
        print(f"{len(ready):>3}  {label}")
        kept = len(busy_children(item, ps_output, opened))
        if kept:
            print(f"             keeps {kept} in use")
        notes = warnings(item["path"]) if verdict == "ASK" else []
        if notes:
            print("             WARNING: " + "; ".join(notes))
    if not ready:
        print("Nothing to clean.")
        return 0
    if not (yes or sys.stdin.isatty()):
        print("Nothing deleted. Run in a terminal, or add --yes.")
        return 1
    try:
        if pick:
            chosen = parse_pick(input("\nNumbers to delete for good (Enter cancels): "), len(ready))
            ready = [ready[n - 1] for n in chosen]
        elif not yes:
            total = sum(row["bytes"] for row in ready) / GB
            if input(f"\nDelete these {len(ready)} for good, about {total:.1f} GB? [y/N] ").strip().lower() not in ("y", "yes"):
                ready = []
    except ValueError:
        print("Not a number from the list. Nothing deleted.")
        return 1
    except (EOFError, KeyboardInterrupt):
        print()
        ready = []
    if not ready:
        print("Nothing deleted.")
        return 0

    chosen_paths = {row["path"] for row in ready}
    protected = protected_paths(verdict, rules, listed - chosen_paths, jobs)
    before, failed = free_bytes(), False
    for item in ready:
        # The question may have waited a long time, so look again right before deleting.
        ps_output, opened = processes(), open_paths()
        reason = skip_reason(item, ps_output, running(ps_output), opened, jobs)
        errors = [] if reason else clean_item(item, protected | busy_children(item, ps_output, opened))
        short = item["path"].replace(HOME, "~", 1)
        print(f"skipped  {short}: {reason}" if reason else f"{'PARTIAL' if errors else 'cleaned'}  {short}")
        for error in errors[:3]:
            print(f"         {error}")
        failed = failed or bool(errors)
    after = free_bytes()
    print(f"\n{after / GB:.1f} GB free ({(after - before) / GB:+.1f})")
    return int(failed)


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
    out += ["", f"{gb(report['nix_used'])}  /nix: {report['nix_current'] / GB:.1f} GB is the installed system; the rest is old builds, "
            "often held by forgotten links (nix-store --gc --print-roots)",
            f"{gb(report['unlisted'])}  not listed: small items, plus {report['unmeasured'] / GB:.1f} GB this user cannot read"]
    out += [f"Timed out, not counted: {p}" for p in report["unfinished"]]
    return "\n".join(out)


def main():
    ap = argparse.ArgumentParser(prog="hogs", description=__doc__.splitlines()[0], epilog="Deleting is permanent and always asks first unless --yes is given.")
    ap.add_argument("action", nargs="?", choices=["clean"], help="delete a section instead of only reporting")
    ap.add_argument("section", nargs="?", choices=["safe", "ask"], help="section to clean (default safe)")
    ap.add_argument("--pick", action="store_true", help="clean: choose ASK items by number")
    ap.add_argument("--yes", action="store_true", help="clean: do not ask")
    ap.add_argument("--min", type=float, default=0.5, metavar="GB", help="smallest item to list (default 0.5; a fifth of that for SAFE, double for KEEP)")
    ap.add_argument("--timeout", type=float, default=90, metavar="S", help="limit per folder, for stalled iCloud reads (default 90)")
    ap.add_argument("--json", action="store_true", help="full paths and bytes, for agents")
    args = ap.parse_args()
    if not args.action and (args.pick or args.yes):
        ap.error("--pick and --yes go with clean")
    if args.pick and (args.yes or args.section == "safe"):
        ap.error("--pick chooses ASK items and always asks")
    if args.action and args.json:
        ap.error("--json is for the report")
    report = collect(args.min * GB, args.timeout)
    if args.action:
        sys.exit(clean(report, "ASK" if args.pick or args.section == "ask" else "SAFE", args.pick, args.yes))
    if args.json:
        print(json.dumps(report, indent=1))
    else:
        tty = sys.stdout.isatty()
        print(render(report, tty, shutil.get_terminal_size().columns if tty else 0))


if __name__ == "__main__":
    main()
