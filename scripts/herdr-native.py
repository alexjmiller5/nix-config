"""Native Herdr session identity, automatic titles, and close/resume history."""

import argparse
import fcntl
import json
import os
import re
import subprocess
import sys
import tempfile
import uuid
from pathlib import Path
from concurrent.futures import ThreadPoolExecutor

STATE = Path(
    os.environ.get(
        "HERDR_NATIVE_STATE_DIR",
        Path(os.environ.get("XDG_STATE_HOME", Path.home() / ".local/state"))
        / "herdr-native",
    )
)
APP = os.environ.get("HERDR_APP_BIN", "herdr-app")
HC = os.environ.get("HERDR_CORE_BIN", "hc")


def run(argv, timeout=15, **kwargs):
    result = subprocess.run(
        argv, capture_output=True, text=True, timeout=timeout, check=True, **kwargs
    )
    return json.loads(result.stdout) if result.stdout.strip() else {}


def app(command, **args):
    if command in ("ls", "status"):
        return run([APP, command])
    result = run([APP, "do", command, json.dumps(args)])
    if "error" in result:
        raise ValueError(result["error"])
    return result


def rpc(method, timeout=None, **params):
    result = run(
        [HC, "connect"],
        input=json.dumps(
            {"jsonrpc": "2.0", "id": 1, "method": method, "params": params}
        )
        + "\n",
        **({"timeout": timeout} if timeout is not None else {}),
    )
    if "error" in result:
        raise ValueError(result["error"].get("message", "Core request failed"))
    return result["result"]


def load(path):
    return json.loads(path.read_text()) if path.exists() else []


def save(path, value):
    text = json.dumps(value, ensure_ascii=False, indent=2) + "\n"
    path.parent.mkdir(parents=True, exist_ok=True)
    fd, temporary = tempfile.mkstemp(dir=path.parent)
    try:
        with os.fdopen(fd, "w") as stream:
            stream.write(text)
            stream.flush()
            os.fsync(stream.fileno())
        os.replace(temporary, path)
    finally:
        Path(temporary).unlink(missing_ok=True)


def short_title(text):
    title = " ".join(text.split())
    if len(title) > 24 or not re.fullmatch(r"[\w]+(?:[-'][\w]+)* [\w]+(?:[-'][\w]+)*", title):
        return ""
    return title.title()


def replace_title(current, previous, desired, named=True):
    return bool(desired and current != desired and (not named or current == previous))


def register(agent, session, terminal=None, cwd=None, title=None, session_file=None):
    terminal = terminal or os.environ.get("HC_TERMINAL_ID", "")
    if not re.fullmatch(r"t[0-9a-z]+", terminal):
        raise ValueError(
            "Registration needs the actual core terminal, from its client/hook"
        )
    if agent in ("codex", "claude"):
        uuid.UUID(session)
    elif not session_file or not Path(session_file).is_absolute():
        raise ValueError("Pi registration needs its absolute session file")
    previous = run([HC, "get", terminal]).get("labels", {})
    labels = {"session.agent": agent, "session.id": session}
    if previous.get("session.id") != session:
        labels.update(
            {
                "session.title": previous.get("session.title", "")
                if not previous.get("session.id") else "",
                "session.explicit-title": "",
                "session.file": "",
            }
        )
    if cwd:
        labels["session.cwd"] = cwd
    if session_file:
        labels["session.file"] = session_file
    run([HC, "label", terminal, *[key + "=" + value for key, value in labels.items()]])


def clear(terminal, session):
    record = run([HC, "get", terminal])
    if record.get("labels", {}).get("session.id") == session:
        run(
            [
                HC,
                "label",
                terminal,
                "session.agent=",
                "session.id=",
                "session.title=",
                "session.cwd=",
                "session.file=",
                "session.explicit-title=",
            ]
        )


def live_records():
    # Core's API includes labels and foreground metadata; the CLI ls omits them.
    return [
        record for record in rpc("terminal.list")["terminals"]
        if record.get("state", "live") == "live"
    ]


def title_event(event):
    return "terminals" in event or event.get("params", event).get("type") in (
        "created",
        "labels",
        "label",
        "title",
        "doc",
    )


def locate(agent, session):
    matches = [
        record
        for record in live_records()
        if record.get("labels", {}).get("session.agent") == agent
        and session
        in (record["labels"].get("session.id"), record["labels"].get("session.file"))
    ]
    if not matches:
        raise LookupError("No native core session match")
    if len(matches) != 1:
        raise ValueError("Multiple native core session matches")
    record = matches[0]
    labels = record["labels"]
    prefix = (
        record["address"].split("/", 1)[0] + "/" if "/" in record["address"] else ""
    )
    return {
        "runtime": "core",
        "terminal_id": record["address"],
        "tab_id": prefix + labels.get("herdr.tab", ""),
        "workspace_id": prefix + labels.get("herdr.space", ""),
        "agent": agent,
        "agent_session": {"value": session},
    }


def hook(agent):
    event = json.load(sys.stdin)
    if not os.environ.get("HC_TERMINAL_ID") or event.get("agent_id"):
        return
    # Shared Codex daemon hook environments cannot identify a terminal.
    if agent == "codex" and os.environ.get("HERDR_NATIVE_DIRECT") != "1":
        return
    session = event.get("session_id")
    if not session:
        return
    if event.get("hook_event_name") == "SessionEnd":
        clear(os.environ["HC_TERMINAL_ID"], session)
        return
    register(agent, session, cwd=event.get("cwd"), title=event.get("prompt"))


def resume_record(record):
    status = record.get("status") or {}
    labels = record.get("labels") or {}
    foreground = (record.get("foreground") or {}).get("name", "")
    agent = labels.get("session.agent") or status.get("app")
    cwd = (
        labels.get("session.cwd")
        or (record.get("foreground") or {}).get("cwd")
        or record.get("cwd")
    )
    if not cwd or not Path(cwd).is_absolute():
        raise ValueError("Cannot capture the terminal working directory")
    if agent in ("codex", "claude", "claude-code"):
        agent = "claude" if agent == "claude-code" else agent
        session = labels.get("session.id", "")
        if not session:
            # A conversation may not exist until the first prompt. Never guess one.
            return {
                "cwd": cwd,
                "argv": [agent, "resume" if agent == "codex" else "--resume"],
                "working": status.get("state") == "working",
            }
        try:
            uuid.UUID(session)
        except ValueError:
            raise ValueError(
                "Agent identity is not enrolled; leaving the tab open"
            ) from None
        return {
            "cwd": cwd,
            "argv": [agent, "resume" if agent == "codex" else "--resume", session],
            "working": status.get("state") == "working",
            "title": labels.get("session.title", ""),
            "explicit_title": bool(labels.get("session.explicit-title")),
        }
    if agent == "pi":
        session_file = labels.get("session.file", "")
        if not Path(session_file).is_absolute():
            raise ValueError("Pi session file is not enrolled; leaving the tab open")
        return {
            "cwd": cwd,
            "argv": ["pi", "--session", session_file],
            "working": status.get("state") == "working",
            "title": labels.get("session.title", ""),
            "explicit_title": bool(labels.get("session.explicit-title")),
        }
    if agent or foreground not in ("sh", "bash", "zsh", "fish", "nu", "pwsh"):
        raise ValueError("Cannot safely resume this program; leaving the tab open")
    return {"cwd": cwd, "argv": []}


def leaves(node):
    if "content" in node:
        return [node]
    return [leaf for child in node.get("children", []) for leaf in leaves(child)]


def validate_spec(spec):
    if not Path(spec["cwd"]).is_absolute():
        raise ValueError("Invalid archived working directory")
    argv = spec["argv"]
    if not argv:
        return
    if argv in (["codex", "resume"], ["claude", "--resume"]):
        return
    if len(argv) != 3 or (argv[0], argv[1]) not in [
        ("codex", "resume"),
        ("claude", "--resume"),
        ("pi", "--session"),
    ]:
        raise ValueError("Unsupported archived resume command")
    if argv[0] == "pi":
        if not Path(argv[2]).is_absolute():
            raise ValueError("Invalid archived Pi session file")
    else:
        uuid.UUID(argv[2])


def boot_time_ms():
    output = subprocess.check_output(
        ["/usr/sbin/sysctl", "-n", "kern.boottime"], text=True, timeout=2
    )
    match = re.search(r"sec = (\d+), usec = (\d+)", output)
    if not match:
        raise ValueError("Could not identify the macOS boot time")
    return int(match[1]) * 1000 + int(match[2]) // 1000


def has_transcript(argv):
    agent, _, session = argv
    if agent == "pi":
        candidates = [Path(session)]
    elif agent == "codex":
        root = Path(os.environ.get("CODEX_HOME") or Path.home() / ".codex")
        candidates = (root / "sessions").glob(f"*/*/*/rollout-*-{session}.jsonl")
    else:
        root = Path(os.environ.get("CLAUDE_CONFIG_DIR") or Path.home() / ".claude")
        candidates = (root / "projects").glob(f"*/{session}.jsonl")
    files = [path for path in candidates if path.is_file() and not path.is_symlink()]
    return len(files) == 1 and files[0].stat().st_size > 0


def resume_after_boot():
    terminal = os.environ.get("HC_TERMINAL_ID", "")
    if not re.fullmatch(r"t[0-9a-z]+", terminal) or os.tcgetpgrp(0) != os.getpgrp():
        return
    record = run([HC, "get", terminal], timeout=5)
    labels = record["labels"]
    if (
        record.get("state") != "live"
        or record.get("keep") is not True
        or record.get("pid") != os.getppid()
        or not labels.get("session.agent")
        or not labels.get("session.id")
    ):
        return
    boot = boot_time_ms()
    created = record.get("created_ms")
    if type(created) is not int or not 0 < created < boot or labels.get("herdr.resume-boot") == str(boot):
        return
    spec = resume_record(record)
    validate_spec(spec)
    argv = spec["argv"]
    if len(argv) != 3 or not Path(spec["cwd"]).is_dir() or not has_transcript(argv):
        return
    matches = rpc("terminal.list", timeout=5, labels={"session.id": labels["session.id"]})
    if [item["address"] for item in matches["terminals"] if item.get("state") == "live"] != [terminal]:
        return
    # The root shell is executing this helper at its first prompt. Claim this
    # boot before launching in place so a failed resume cannot replay in a loop.
    os.chdir(spec["cwd"])
    run([HC, "label", terminal, f"herdr.resume-boot={boot}"], timeout=5)
    os.execvp(argv[0], argv)


def label_restored(result, spec):
    if len(spec.get("argv", [])) != 3:
        return
    argv = spec["argv"]
    labels = {
        "session.agent": argv[0],
        "session.id": argv[2],
        "session.cwd": spec["cwd"],
    }
    if argv[0] == "pi":
        labels["session.file"] = argv[2]
    if spec.get("title"):
        labels["session.title"] = spec["title"]
        if spec.get("explicit_title"):
            labels["session.explicit-title"] = "1"
    run(
        [
            HC,
            "label",
            result["terminal"],
            *[key + "=" + value for key, value in labels.items()],
        ]
    )


def first_spec(node, records):
    leaf = leaves(node)[0]
    content = leaf["content"]
    if "terminal" in content:
        spec = records[content["terminal"]]
        validate_spec(spec)
        return spec
    if "mod" in content:
        return {"mod": content["mod"], "props": content.get("props", {})}
    raise ValueError("Unsupported pane content; leaving the tab open")


def ensure_closed(entry):
    for space in app("ls")["spaces"]:
        if any(tab["id"] == entry["original_tab"] for tab in space["tabs"]):
            raise ValueError(
                "Original tab is still open; refusing a duplicate conversation"
            )
    identities = {
        record["argv"][-1]
        for record in entry.get("records", {}).values()
        if len(record["argv"]) == 3
    }
    # Query labels in Core instead of hydrating every unrelated terminal.
    for identity in sorted(identities):
        for label in ("session.id", "session.file"):
            if run([HC, "ls", "--label", label + "=" + identity])["terminals"]:
                raise ValueError(
                    "This conversation is already running; refusing a duplicate"
                )
    if entry.get("restoring"):
        raise ValueError(
            "An interrupted restore has a receipt; inspect it before retrying"
        )


def cycle_pane(step):
    world, status = app("ls"), app("status")
    space = next((space for space in world["spaces"] if space.get("active")), None)
    if not space:
        return
    tab = next((tab for tab in space["tabs"] if tab.get("active")), None)
    if not tab:
        return
    machine = space.get("machine")
    prefix = machine + "/" if machine else ""
    document = rpc("doc.get", name="herdr-app", **({"on": machine} if machine else {}))[
        "value"
    ]
    tree = next(
        t["root"]
        for s in document["spaces"]
        for t in s["tabs"]
        if prefix + t["id"] == tab["id"]
    )
    panes = [prefix + leaf["id"] for leaf in leaves(tree)]
    if panes:
        current = (
            panes.index(status["focused_pane"])
            if status.get("focused_pane") in panes
            else (0 if step < 0 else -1)
        )
        app("pane.focus", pane=panes[(current + step) % len(panes)])


def reconnect():
    space = next((space for space in app("ls")["spaces"] if space.get("active")), None)
    if not space or not space.get("machine"):
        raise ValueError("Select a remote session before reconnecting")
    result = rpc("machine.connect", machine=space["machine"])
    if result.get("state") != "connected":
        raise ValueError("Remote machine needs attention; check hc machine ls")


def check_connection(action):
    def selection():
        world = run([APP, "ls"], timeout=0.35)
        space = next((s for s in world["spaces"] if s.get("active")), {})
        tab = next((t for t in space.get("tabs", []) if t.get("active")), {})
        return space.get("machine"), (space.get("id"), tab.get("id"))

    try:
        if action == "reopen":
            history = load(STATE / "archive.json")
            if not history or not history[-1].get("machine"):
                return
            entry = history[-1]
            machines = run([HC, "machine", "ls"], timeout=0.35)["machines"]
            remote = next((m for m in machines if m["id"] == entry.get("machine_id")), None)
            if remote is None:
                raise ValueError("Saved machine is unavailable. Action cancelled; history retained.")
            machine = remote["name"]
        else:
            machine, original = selection()
            if not machine:
                return
            machines = run([HC, "machine", "ls"], timeout=0.35)["machines"]
            remote = next((m for m in machines if m["name"] == machine), None)
        state = remote.get("state", "unavailable") if remote else "unavailable"
        if state != "connected":
            raise ValueError(f"{machine} is {state.replace('_', ' ')}. Action cancelled. Cmd+Shift+R reconnects.")
        try:
            # An absent-document read probes the link without fetching session data.
            rpc("doc.get", name="herdr-hotkey-check", on=machine, timeout=0.8)
        except (OSError, ValueError, subprocess.SubprocessError):
            raise ValueError(f"{machine} is not responding. Action cancelled. Cmd+Shift+R reconnects.") from None
        if action == "reopen":
            current = load(STATE / "archive.json")
            unchanged = bool(current) and current[-1].get("id") == entry.get("id")
        else:
            unchanged = selection()[1] == original
        if not unchanged:
            raise ValueError("Herdr selection changed during the check. Action cancelled; press the shortcut again.")
    except (OSError, subprocess.SubprocessError):
        raise ValueError("Herdr is busy or unavailable. Action cancelled.") from None


def capture(tab_id=None, world=None):
    world = app("ls") if world is None else world
    selected = [
        (space, tab)
        for space in world["spaces"]
        for tab in space["tabs"]
        if (
            tab["id"] == tab_id if tab_id else space.get("active") and tab.get("active")
        )
    ]
    if len(selected) != 1:
        raise ValueError("No unique selected tab")
    space, tab = selected[0]
    machine = space.get("machine")
    # These reads are independent; remote latency should be paid once per phase.
    with ThreadPoolExecutor(max_workers=3) as pool:
        document_read = pool.submit(rpc, "doc.get", name="herdr-app", **({"on": machine} if machine else {}))
        focus_read = pool.submit(app, "status")
        machines_read = pool.submit(run, [HC, "machine", "ls"]) if machine else None
        document = document_read.result()["value"]
        focused = focus_read.result().get("focused_pane")
        machines = machines_read.result()["machines"] if machines_read else []
    local_id = tab["id"].split("/", 1)[-1] if machine else tab["id"]
    matches = [
        (s, t) for s in document["spaces"] for t in s["tabs"] if t["id"] == local_id
    ]
    if len(matches) != 1:
        raise ValueError("Could not capture the exact tab layout")
    source_space, source_tab = matches[0]
    machine_id = None
    if machine:
        machine_id = next(
            (
                item["id"]
                for item in machines
                if item["name"] == machine
            ),
            None,
        )
        if not machine_id:
            raise ValueError("Cannot capture the machine identity; tab left open")
    records = {}
    for leaf in leaves(source_tab["root"]):
        terminal = leaf["content"].get("terminal")
        if terminal:
            address = machine + "/" + terminal if machine else terminal
            records[terminal] = resume_record(run([HC, "get", address]))
    for leaf in leaves(source_tab["root"]):
        first_spec(leaf, records)
    return {
        "id": uuid.uuid4().hex,
        "original_tab": tab["id"],
        "space": space["id"],
        "space_name": source_space["name"],
        "space_folder": source_space["folder"],
        "machine": machine,
        "machine_id": machine_id,
        "name": source_tab["name"],
        "auto_title": dict(load(STATE / "titles.json")).get(tab["id"])
        == source_tab["name"],
        "tree": source_tab["root"],
        "records": records,
        "focused": focused,
        "index": next(
            i for i, t in enumerate(space["tabs"], 1) if t["id"] == tab["id"]
        ),
    }


def check_snapshot(entry):
    machine = entry.get("machine")
    with ThreadPoolExecutor(max_workers=min(16, len(entry.get("records", {})) + 1)) as pool:
        document_read = pool.submit(rpc, "doc.get", name="herdr-app", **({"on": machine} if machine else {}))
        record_reads = {
            terminal: pool.submit(run, [HC, "get", machine + "/" + terminal if machine else terminal])
            for terminal in entry.get("records", {})
        }
        document = document_read.result()["value"]
        current_records = {terminal: resume_record(future.result()) for terminal, future in record_reads.items()}
    local_id = (
        entry["original_tab"].split("/", 1)[-1] if machine else entry["original_tab"]
    )
    matches = [
        tab
        for space in document["spaces"]
        for tab in space["tabs"]
        if tab["id"] == local_id
    ]
    if len(matches) != 1 or matches[0]["root"] != entry["tree"]:
        raise ValueError("Tab layout changed while saving; tab left open")
    for terminal, saved in entry.get("records", {}).items():
        current = current_records[terminal]
        if current.get("argv") != saved.get("argv"):
            raise ValueError("Conversation changed while saving; tab left open")
        saved["working"] = current.get("working", False)


def close_session(agent, session, dry_run=False):
    """Close only this conversation through Core, including on headless hosts."""
    native = {"codex": os.environ.get("CODEX_THREAD_ID"),
              "claude": os.environ.get("AGENT_OP_SESSION", "").removeprefix("claude-"),
              "pi": os.environ.get("PI_SESSION_FILE")}.get(agent)
    if not native or native != session:
        raise ValueError("Self-close requires this agent's exact native identity")
    owned = locate(agent, session)
    terminal = owned["terminal_id"]
    if "/" in terminal:
        raise ValueError("Self-close must run on the conversation's own Core host")
    document = rpc("doc.get", name="herdr-app")
    value = document.get("value") or {}
    # Tab labels can be absent or out of date. The versioned layout owns pane membership.
    tabs = []
    for space in value.get("spaces", []):
        for tab in space.get("tabs", []):
            panes = leaves(tab["root"])
            if any(pane.get("content", {}).get("terminal") == terminal for pane in panes):
                tabs.append((space, tab, panes))
    if len(tabs) != 1:
        raise ValueError("No unique native tab; leaving the session open")
    space, tab, panes = tabs[0]
    if len(panes) != 1:
        raise ValueError("Shared tab: refusing to close other panes")
    if panes[0].get("content") != {"terminal": terminal}:
        raise ValueError("Native tab ownership changed; leaving the session open")
    spec = resume_record(run([HC, "get", terminal]))
    if spec["argv"] != [agent, "--session" if agent == "pi" else
                        "resume" if agent == "codex" else "--resume", session]:
        raise ValueError("Native conversation identity changed; leaving the session open")
    owned.update(tab_id=tab["id"], workspace_id=space["id"])
    if dry_run:
        print(json.dumps({**owned, "action": "would_close"}), flush=True)
        return
    path = STATE / "archive.json"
    history = [item for item in load(path) if item["original_tab"] != tab["id"]]
    history.append({"id": uuid.uuid4().hex, "original_tab": tab["id"],
                    "space": space["id"], "space_name": space["name"],
                    "space_folder": space.get("folder"), "machine": None,
                    "machine_id": None, "name": tab.get("name", ""),
                    "tree": tab["root"], "records": {terminal: spec},
                    "index": space["tabs"].index(tab) + 1})
    save(path, history)
    # Prevent the dispatch naming service from adopting this terminal again.
    run([HC, "label", terminal, "dispatch.task="])
    space["tabs"].remove(tab)
    rpc("doc.set", name="herdr-app", version=document["version"], value=value)
    print(json.dumps({**owned, "action": "closing"}), flush=True)
    run([HC, "kill", terminal])


def close_group(path, tab_ids):
    if not tab_ids or len(set(tab_ids)) != len(tab_ids):
        raise ValueError("Select distinct open tabs")
    world = app("ls")
    if not any(set(tab_ids) <= {t["id"] for t in s["tabs"]} for s in world["spaces"]):
        raise ValueError("Selected tabs must still be open in the same space")
    entries = [capture(tab_id, world=world) for tab_id in tab_ids]
    for tab_id, entry in zip(tab_ids, entries):
        close_tab(path, tab_id, entry=entry)


def close_tab(path, tab_id=None, entry=None):
    entry = capture(tab_id) if entry is None else entry
    history = load(path)
    history = [
        item for item in history if item["original_tab"] != entry["original_tab"]
    ]
    history.append(entry)
    save(path, history)  # A durable snapshot is required before ending any process.
    check_snapshot(entry)
    # Explicit close ends the process; advisory agent status can remain stale after stop.
    app("tab.close", id=entry["original_tab"], confirmed=True)
    # The window queues its kills; finish them before an immediate undo-close.
    for terminal in entry.get("records", {}):
        address = entry["machine"] + "/" + terminal if entry["machine"] else terminal
        try:
            record = run([HC, "get", address])
        except subprocess.CalledProcessError:
            continue
        if record.get("state") == "live":
            try:
                run([HC, "kill", address])
            except subprocess.CalledProcessError:
                if run([HC, "get", address]).get("state") == "live":
                    raise


def restore_splits(node, pane, records):
    children = node.get("children", [])
    if not children:
        return {node["id"]: pane}
    anchors = [pane]
    direction = "right" if node.get("type") == "row" else "down"
    # Create siblings before nesting, so a row of columns stays a row of columns.
    for child in children[1:]:
        spec = first_spec(child, records)
        if "mod" in spec:
            result = app("pane.split", pane=anchors[-1], direction=direction, **spec)
        else:
            app("pane.focus", pane=anchors[-1])
            result = app(
                "terminal.open",
                place=direction,
                folder=spec["cwd"],
                **({"argv": spec["argv"]} if spec["argv"] else {}),
            )
        label_restored(result, spec)
        anchors.append(result["pane"])
    mapped = {}
    for child, anchor in zip(children, anchors):
        mapped.update(restore_splits(child, anchor, records))
    return mapped


def reopen(path):
    history = load(path)
    if not history:
        return
    entry = history[-1]
    ensure_closed(entry)
    for record in entry.get("records", {}).values():
        validate_spec(record)
    world = app("ls")
    spec = first_spec(entry["tree"], entry["records"])
    machine = None
    if entry.get("machine"):
        machine = next(
            (
                item["name"]
                for item in run([HC, "machine", "ls"])["machines"]
                if item["id"] == entry.get("machine_id")
            ),
            None,
        )
        if not machine:
            raise ValueError("The saved machine is not enrolled here; history retained")
    entry["restoring"] = True
    save(path, history)  # An uncertain create is never automatically replayed.
    args = {
        "name": entry["name"],
        **({"argv": spec["argv"]} if spec.get("argv") else {}),
        **({"folder": spec["cwd"]} if "cwd" in spec else {}),
        **({k: v for k, v in spec.items() if k in ("mod", "props")}),
    }
    if any(s["id"] == entry["space"] for s in world["spaces"]):
        result = app("tab.new", space=entry["space"], **args)
    else:
        machine = {"machine": machine} if machine else {}
        if "mod" in spec:
            seed = app(
                "space.new",
                name=entry["space_name"],
                **machine,
                **(
                    {"folder": entry["space_folder"]}
                    if entry.get("space_folder")
                    else {}
                ),
            )
            entry["restored_tab"] = seed["tab"]
            save(path, history)
            result = app("tab.new", space=seed["space"], **args)
            app("tab.close", id=seed["tab"], confirmed=True)
        else:
            args["tab"] = args.pop("name")
            result = app("space.new", name=entry["space_name"], **machine, **args)
    label_restored(result, spec)
    created = result["tab"]
    entry["restored_tab"] = created
    save(path, history)
    world = app("ls")
    pane = result.get("pane") or next(
        p["pane"]
        for s in world["spaces"]
        for t in s["tabs"]
        if t["id"] == created
        for p in t["terminals"]
    )
    mapped = restore_splits(entry["tree"], pane, entry["records"])
    focused = (entry.get("focused") or "").split("/", 1)[-1]
    if focused in mapped:
        app("pane.focus", pane=mapped[focused])
    restored_space = next(s for s in world["spaces"] if any(t["id"] == created for t in s["tabs"]))
    app("tab.move", id=created, index=min(entry["index"], len(restored_space["tabs"])))
    if entry.get("auto_title"):
        previous = dict(load(STATE / "titles.json"))
        previous[created] = entry["name"]
        save(STATE / "titles.json", list(previous.items()))
    history.pop()
    for previous in history:
        if previous["space"] == entry["space"] and previous.get("machine_id") == entry.get("machine_id"):
            previous["space"] = restored_space["id"]
    save(path, history)


def preferred_title(record):
    labels = record.get("labels", {})
    argv = record.get("argv") or []
    if not labels.get("session.agent") and argv and Path(argv[0]).name in ("zsh", "bash", "fish"):
        return " ".join(record.get("title", "").split())[:120]
    if labels.get("session.explicit-title"):
        return short_title(labels.get("session.title", "")) or "New Session"
    return "New Session" if labels.get("session.agent") else ""


def new_space():
    world = app("ls")
    active = next((space for space in world.get("spaces", []) if space.get("active")), {})
    created = app("space.new", machine=active.get("machine") or "", folder="", name="New Space")
    app("space.rename", id=created["space"])


def move_tab(tab_id, space_id):
    move_tabs([tab_id], space_id)


def move_tabs(tab_ids, space_id, before=None, source_space=None):
    world = app("ls")
    ids = set(tab_ids)
    sources = [space for space in world["spaces"]
               if ids <= {tab["id"] for tab in space.get("tabs", [])}]
    targets = [space for space in world["spaces"] if space["id"] == space_id]
    if not ids or len(sources) != 1 or len(targets) != 1:
        raise ValueError("The tabs and destination must still exist")
    origin, target = sources[0], targets[0]
    if source_space and origin["id"] != source_space:
        raise ValueError("The tabs have already moved")
    machine = origin.get("machine")
    if machine != target.get("machine"):
        raise ValueError("Moving tabs requires spaces on the same machine")
    on = {"on": machine} if machine else {}
    document = rpc("doc.get", name="herdr-app", **on)
    value = document["value"]

    def local(identity):
        return identity.split("/", 1)[-1] if machine else identity

    spaces = {space["id"]: space for space in value["spaces"]}
    source = spaces.get(local(origin["id"]))
    destination = spaces.get(local(space_id))
    local_ids = {local(identity) for identity in ids}
    source_tabs = source.get("tabs", []) if source else []
    tabs = [tab for tab in source_tabs if tab["id"] in local_ids]
    if len(tabs) != len(ids) or destination is None:
        raise ValueError("Tab or destination changed; refresh the spaces")
    remaining = [tab for tab in source_tabs if tab["id"] not in local_ids]
    target_tabs = remaining if source is destination else list(destination.get("tabs", []))
    index = len(target_tabs)
    if before:
        index = next((i for i, tab in enumerate(target_tabs) if tab["id"] == local(before)), None)
        if index is None:
            raise ValueError("The drop position changed; try again")
    target_tabs[index:index] = tabs
    if source is destination and target_tabs == source_tabs:
        return
    source["tabs"] = remaining
    destination["tabs"] = target_tabs
    rpc("doc.set", name="herdr-app", version=document["version"], value=value, **on)


def unique_space_names(spaces):
    home = Path.home()

    def display_name(space):
        folder = Path(space.get("folder") or home)
        name = (space.get("name") or "").strip() or ("Home" if folder == home else folder.name)
        return "Home" if name == "~" else name

    names = [display_name(space) for space in spaces]
    first_names = {}
    reserved = {name.casefold() for name in names}
    changed = False
    for space, name in zip(spaces, names):
        key = name.casefold()
        if key not in first_names:
            first_names[key] = name
            continue
        base = first_names[key]
        suffix = 2
        while f"{base} ({suffix})".casefold() in reserved:
            suffix += 1
        space["name"] = f"{base} ({suffix})"
        reserved.add(space["name"].casefold())
        changed = True
    return changed


def configure_spaces(declared):
    document = rpc("doc.get", name="herdr-app")
    value = document.get("value") or {"spaces": []}
    spaces = value.setdefault("spaces", [])
    changed = False
    for identity, name in declared.items():
        space = next((space for space in spaces if space["id"] == identity), None)
        if space is None:
            spaces.append({"id": identity, "name": name, "folder": str(Path.home()), "tabs": []})
            changed = True
        elif not space.get("name"):
            space["name"] = name
            changed = True
    if unique_space_names(spaces) or changed:
        rpc("doc.set", name="herdr-app", version=document["version"], value=value)


def core_titles(path):
    """Persist local task names even when no desktop viewer is running."""
    document = rpc("doc.get", name="herdr-app")
    value = document.get("value") or {}
    records = {record["address"]: record for record in live_records()}
    previous = dict(load(path))

    def terminals(node):
        terminal = node.get("content", {}).get("terminal")
        if terminal:
            yield terminal
        for child in node.get("children", []):
            yield from terminals(child)

    spaces = value.get("spaces", [])
    changed = unique_space_names(spaces)
    represented = {terminal for space in spaces for tab in space.get("tabs", [])
                   for terminal in terminals(tab.get("root", {}))}
    for terminal, record in records.items():
        labels = record.get("labels", {})
        destination = next((space for space in spaces
                            if space.get("id") == labels.get("herdr.space")), None)
        if terminal in represented or not labels.get("dispatch.task") or destination is None:
            continue
        identity = "tb" + uuid.uuid4().hex
        destination.setdefault("tabs", []).append({
            "id": identity, "name": "", "root": {
                "id": identity, "type": "row", "children": [{
                    "id": "p" + uuid.uuid4().hex, "type": "block",
                    "content": {"terminal": terminal},
                }],
            },
        })
        changed = True

    for space in spaces:
        for tab in space.get("tabs", []):
            names = (preferred_title(records.get(terminal, {}))
                     for terminal in terminals(tab.get("root", {})))
            desired = next((name for name in names if name), "")
            if replace_title(
                tab.get("name", ""), previous.get(tab["id"]), desired,
                named=bool(tab.get("name")),
            ):
                tab["name"] = desired
                previous[tab["id"]] = desired
                changed = True
    if changed:
        rpc("doc.set", name="herdr-app", version=document["version"], value=value)
        save(path, list(previous.items()))
    for space in spaces:
        for tab in space.get("tabs", []):
            for terminal in terminals(tab.get("root", {})):
                labels = records.get(terminal, {}).get("labels", {})
                if labels.get("dispatch.task") and labels.get("herdr.tab") != tab["id"]:
                    run([HC, "label", terminal, "herdr.tab=" + tab["id"]])


def titles(path):
    try:
        world = app("ls")
    except (OSError, ValueError, subprocess.SubprocessError):
        return  # Never open a window just to rename it.
    records = {r["address"]: r for r in live_records()}
    previous = dict(load(path))
    named, available = set(), set()
    for machine in {space.get("machine") for space in world["spaces"]}:
        try:
            document = (
                rpc(
                    "doc.get", name="herdr-app", **({"on": machine} if machine else {})
                )["value"]
                or {}
            )
        except (ValueError, subprocess.SubprocessError):
            continue
        available.add(machine)
        for space in document.get("spaces", []):
            for tab in space["tabs"]:
                if tab.get("name"):
                    named.add(machine + "/" + tab["id"] if machine else tab["id"])
    for space in world["spaces"]:
        if space.get("machine") not in available:
            continue
        for tab in space["tabs"]:
            names = [
                preferred_title(records.get(t["terminal"], {}))
                for t in tab["terminals"]
            ]
            desired = next((name for name in names if name), "")
            if replace_title(
                tab["name"], previous.get(tab["id"]), desired, named=tab["id"] in named
            ):
                previous[tab["id"]] = desired
                save(path, list(previous.items()))
                app("tab.rename", id=tab["id"], name=desired)


def refresh_titles(wait=False):
    # Naming is best-effort background work; never queue it behind close/restore.
    with (STATE / "titles.lock").open("a") as lock:
        try:
            fcntl.flock(lock, fcntl.LOCK_EX | (0 if wait else fcntl.LOCK_NB))
        except BlockingIOError:
            return
        core_titles(STATE / "titles.json")
        titles(STATE / "titles.json")


def watch():
    with subprocess.Popen([HC, "events"], stdout=subprocess.PIPE, text=True) as process:
        try:
            for line in process.stdout:
                event = json.loads(line)
                if title_event(event):
                    refresh_titles(wait=True)
        finally:
            process.terminate()
            process.wait()


def guard_legacy(root):
    # Provider installers own these files; the Nix activation reapplies compatibility guards.
    paths = [
        (
            root / ".claude/hooks/herdr-agent-state.sh",
            "set -eu\n",
            'set -eu\n[ -z "${HC_TERMINAL_ID:-}" ] || exit 0\n',
        ),
        (
            root / ".pi/agent/extensions/herdr-agent-state.ts",
            'return HERDR_ENV === "1"',
            'return !process.env.HC_TERMINAL_ID && HERDR_ENV === "1"',
        ),
    ]
    for path, before, after in paths:
        if path.exists():
            text = path.read_text()
            if "HC_TERMINAL_ID" not in text:
                if before not in text:
                    raise ValueError(
                        "Legacy Herdr adapter changed; review its native guard"
                    )
                path.write_text(text.replace(before, after, 1))


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument(
        "command",
        choices=[
            "check-connection",
            "guard-legacy",
            "register",
            "clear",
            "locate",
            "name",
            "hook",
            "close",
            "close-session",
            "close-group",
            "reopen",
            "resume-after-boot",
            "titles",
            "spaces",
            "new-space",
            "move-tab",
            "watch",
            "pane-next",
            "pane-previous",
            "reconnect",
        ],
    )
    parser.add_argument(
        "--tab", help="Explicit tab to close; defaults to the selected tab"
    )
    parser.add_argument("--tabs", nargs="+")
    parser.add_argument("--agent", choices=["codex", "claude", "pi"])
    parser.add_argument("--session")
    parser.add_argument("--terminal")
    parser.add_argument("--cwd")
    parser.add_argument("--title")
    parser.add_argument("--space")
    parser.add_argument("--before")
    parser.add_argument("--source-space")
    parser.add_argument("--spaces-file", type=Path)
    parser.add_argument("--session-file")
    parser.add_argument("--dry-run", action="store_true")
    parser.add_argument("--action", choices=["new", "close", "reopen", "pane-next", "pane-previous", "split-right", "split-down"], default="close")
    args = parser.parse_args()
    if args.command in ("register", "hook", "locate", "name", "close-session") and not args.agent:
        parser.error("--agent is required")
    if args.command in ("register", "clear", "locate", "name", "close-session") and not args.session:
        parser.error("--session is required")
    if args.command == "clear" and not args.terminal:
        parser.error("--terminal is required")
    try:
        STATE.mkdir(parents=True, exist_ok=True)
        if args.command == "check-connection":
            check_connection(args.action)
        elif args.command == "guard-legacy":
            guard_legacy(Path.home())
        elif args.command == "resume-after-boot":
            resume_after_boot()
        elif args.command == "register":
            register(
                args.agent,
                args.session,
                args.terminal,
                args.cwd,
                args.title,
                args.session_file,
            )
        elif args.command in ("locate", "name"):
            found = locate(args.agent, args.session)
            if args.command == "locate":
                print(json.dumps(found))
            else:
                title = short_title(args.title or "")
                if not title:
                    raise ValueError("A task title needs exactly two complete words, at most 24 characters")
                run(
                    [
                        HC,
                        "label",
                        found["terminal_id"],
                        "session.title=" + title,
                        "session.explicit-title=1",
                    ]
                )
        elif args.command == "clear":
            clear(args.terminal, args.session)
        elif args.command == "hook":
            hook(args.agent)
        elif args.command == "new-space":
            new_space()
        elif args.command == "move-tab":
            tab_ids = args.tabs or ([args.tab] if args.tab else [])
            if not tab_ids or not args.space:
                parser.error("--tab or --tabs and --space are required")
            move_tabs(tab_ids, args.space, args.before, args.source_space)
        elif args.command == "spaces":
            if not args.spaces_file:
                parser.error("--spaces-file is required")
            configure_spaces(json.loads(args.spaces_file.read_text()))
        elif args.command == "watch":
            watch()
        elif args.command in ("pane-next", "pane-previous"):
            cycle_pane(1 if args.command == "pane-next" else -1)
        elif args.command == "reconnect":
            reconnect()
        elif args.command == "titles":
            refresh_titles()
        elif args.command == "close" and not args.tab and app("status").get("layout") == "terminals-agents":
            app("compact-terminals-bar.close")
        else:
            with (STATE / "lock").open("a") as lock:
                fcntl.flock(lock, fcntl.LOCK_EX)
                if args.command == "close":
                    close_tab(STATE / "archive.json", args.tab)
                elif args.command == "close-session":
                    close_session(args.agent, args.session, args.dry_run)
                elif args.command == "close-group":
                    close_group(STATE / "archive.json", args.tabs)
                elif args.command == "reopen":
                    reopen(STATE / "archive.json")
                else:
                    titles(STATE / "titles.json")
    except LookupError as error:
        print("Herdr: " + str(error), file=sys.stderr)
        return 3
    except (OSError, ValueError, TypeError, subprocess.SubprocessError) as error:
        print("Herdr: " + str(error), file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
