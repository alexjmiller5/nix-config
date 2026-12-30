"""NanoGPT account sign-in and key delivery.

Device-login flow: `nanogpt login` prints an approval URL, you approve in any
browser signed in to NanoGPT, and the resulting key is stored only in this
Mac's login Keychain. The key is never printed by login. `nanogpt exec <cmd>`
runs a command with NANOGPT_API_KEY set from the Keychain, so Pi (or any
OpenAI-compatible client) can reach NanoGPT without the key touching argv.
"""

import argparse
import ctypes as c
import hmac
import json
import os
import re
import subprocess
import sys
import time
import urllib.error
import urllib.request

SERVICE = "NanoGPT"
ACCOUNT = "api"
SECURITY = "/usr/bin/security"
NOT_FOUND = 44
REAUTH = "NanoGPT sign-in missing or expired. Run: nanogpt login"


def unlocked():
    # Asked first: `security` would block on a password sheet for a locked Keychain.
    status = c.c_uint32()
    lib = c.CDLL("/System/Library/Frameworks/Security.framework/Security")
    return lib.SecKeychainGetStatus(None, c.byref(status)) == 0 and bool(status.value & 1)


def security(*args, stdin=None):
    return subprocess.run(
        [SECURITY, *args], input=stdin, capture_output=True, text=True, check=False
    )


def keychain(action, value=None):
    """Go through Apple's `security`: macOS ties an item to the program that made
    it, and a Nix Python is a different program after every update."""
    if not unlocked():
        raise RuntimeError("Keychain is locked. Unlock it on this Mac and retry.")
    item = ("-s", SERVICE, "-a", ACCOUNT)
    if action == "read":
        found = security("find-generic-password", *item, "-w")
        if found.returncode == NOT_FOUND:
            return None
        if found.returncode:
            raise RuntimeError(f"Keychain read failed ({found.returncode}).")
        return found.stdout.removesuffix("\n")
    gone = security("delete-generic-password", *item)
    if gone.returncode not in (0, NOT_FOUND):
        raise RuntimeError(f"Keychain change failed ({gone.returncode}).")
    if action == "save":
        # Over stdin, so the key never reaches argv. login() reads it back.
        security(
            "-i",
            stdin=f"add-generic-password -s {SERVICE} -a {ACCOUNT} -T {SECURITY} -w {value}\n",
        )
    return True


def device_start():
    req = urllib.request.Request(
        "https://nano-gpt.com/api/cli-login/start",
        data=json.dumps({"client_name": "nanogpt-cli"}).encode(),
        headers={"Content-Type": "application/json"},
    )
    with urllib.request.urlopen(req, timeout=30) as resp:
        return json.load(resp)


def device_poll(device_code, interval, expires_in):
    deadline = time.monotonic() + min(max(int(expires_in or 600), 1), 900)
    wait = max(int(interval or 2), 2)
    while time.monotonic() < deadline:
        time.sleep(wait)
        req = urllib.request.Request(
            "https://nano-gpt.com/api/cli-login/poll",
            data=json.dumps({"device_code": device_code}).encode(),
            headers={"Content-Type": "application/json"},
        )
        try:
            with urllib.request.urlopen(req, timeout=30) as resp:
                obj = json.load(resp)
        except urllib.error.HTTPError as err:
            try:
                body = json.load(err.fp)
            except (ValueError, OSError):
                body = {}
            detail = body.get("status") or body.get("error") or ""
            if err.code in (409, 410) or detail in ("expired", "consumed"):
                raise RuntimeError(
                    "Sign-in code expired or was already used. Run nanogpt login again."
                )
            if err.code == 404 or detail == "invalid_code":
                raise RuntimeError("Sign-in code was rejected. Run nanogpt login again.")
            raise
        if obj.get("status") == "approved":
            return obj.get("key")
    raise RuntimeError("Sign-in timed out with no approval. No new credential saved.")


def login():
    info = device_start()
    url = info.get("verification_uri_complete") or info.get("verification_uri")
    if not url or not info.get("device_code"):
        raise RuntimeError("NanoGPT did not return a usable sign-in request.")
    print("Open this URL in any browser already signed in to NanoGPT", flush=True)
    print("(a different device, such as your laptop, is fine):\n", flush=True)
    print("  " + url + "\n", flush=True)
    if info.get("user_code"):
        print(f"Confirm the page shows this code: {info['user_code']}\n", flush=True)
    print("Approve there, then leave this running - it finishes on its own.", flush=True)
    key = device_poll(info["device_code"], info.get("interval", 2), info.get("expires_in", 600))
    if not isinstance(key, str) or not re.fullmatch(r"[A-Za-z0-9._~+/=-]{16,}", key):
        raise RuntimeError("NanoGPT returned no usable credential.")
    keychain("save", key)
    if not hmac.compare_digest(keychain("read") or "", key):
        raise RuntimeError("Keychain verification failed.")
    print("Saved and verified in this Mac's Keychain. No inference request made.")


def run_exec(argv):
    if not argv:
        sys.exit("Usage: nanogpt exec <command> [args...]")
    key = keychain("read")
    if not key:
        sys.exit(REAUTH)
    os.execvpe(argv[0], argv, dict(os.environ, NANOGPT_API_KEY=key))


def ask(message):
    with open("/dev/tty", "r") as tty, open("/dev/tty", "w") as output:
        output.write(message + " [y/N] ")
        output.flush()
        return tty.readline().strip().lower() == "y"


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument(
        "action",
        choices=["login", "status", "logout", "print-key", "exec"],
        default="status",
        nargs="?",
    )
    if len(sys.argv) >= 2 and sys.argv[1] == "exec":
        return run_exec(sys.argv[2:])
    action = parser.parse_args().action
    if action == "status":
        print("Credential present (local check only)." if keychain("read") else "Not signed in.")
    elif action == "login":
        if not keychain("read") or ask("Replace this Mac's existing credential?"):
            login()
    elif action == "logout":
        if ask("Remove this Mac's credential? Revoke the key separately at NanoGPT."):
            keychain("delete")
    elif action == "print-key":
        key = keychain("read")
        if not key:
            sys.exit(REAUTH)
        print(key)


if __name__ == "__main__":
    try:
        main()
    except (KeyboardInterrupt, EOFError):
        sys.exit("Canceled.")
    except (RuntimeError, ValueError) as err:
        sys.exit(str(err))
    except (OSError, urllib.error.URLError):
        sys.exit(
            "Could not complete the request. Check Keychain, connectivity and terminal access."
        )
