"""Single-question Pi client. Only explicit, reviewed text reaches the provider."""
import argparse
import ctypes as c
import hmac
import json
import os
from pathlib import Path
import re
import subprocess
import sys
import tempfile
import time
import urllib.error
import urllib.request

BASE = "https://api.nano-gpt.com/api/v1"
MODEL = "moonshotai/kimi-k3.1-pro"
SERVICE = b"pi-kimi.nanogpt"
ACCOUNT = b"api"


def keychain(action, value=None):
    lib = c.CDLL("/System/Library/Frameworks/Security.framework/Security")
    lib.SecKeychainSetUserInteractionAllowed(False)
    item, data, size = c.c_void_p(), c.c_void_p(), c.c_uint32()
    args = (None, len(SERVICE), SERVICE, len(ACCOUNT), ACCOUNT)
    status = lib.SecKeychainFindGenericPassword(*args, c.byref(size), c.byref(data), c.byref(item))
    if status == -25300:
        if action != "save":
            return None
        blob = value.encode()
        status = lib.SecKeychainAddGenericPassword(*args, len(blob), blob, None)
        if not status:
            return True
    if status:
        raise RuntimeError(f"Keychain unavailable ({status}). Unlock it on this Mac and retry.")
    try:
        if action == "read":
            return c.string_at(data, size.value).decode()
        if action == "delete":
            status = lib.SecKeychainItemDelete(item)
        elif action == "save":
            blob = value.encode()
            status = lib.SecKeychainItemModifyAttributesAndData(item, None, len(blob), blob)
        if status:
            raise RuntimeError(f"Keychain change failed ({status}).")
        return True
    finally:
        lib.SecKeychainItemFreeContent(None, data)
        c.CDLL("/System/Library/Frameworks/CoreFoundation.framework/CoreFoundation").CFRelease(item)


def device_start():
    req = urllib.request.Request("https://nano-gpt.com/api/cli-login/start",
        data=json.dumps({"client_name": "pi-kimi"}).encode(),
        headers={"Content-Type": "application/json"})
    with urllib.request.urlopen(req, timeout=30) as resp:
        return json.load(resp)


def device_poll(device_code, interval, expires_in):
    deadline = time.monotonic() + min(max(int(expires_in or 600), 1), 900)
    wait = max(int(interval or 2), 2)
    while time.monotonic() < deadline:
        time.sleep(wait)
        req = urllib.request.Request("https://nano-gpt.com/api/cli-login/poll",
            data=json.dumps({"device_code": device_code}).encode(),
            headers={"Content-Type": "application/json"})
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
                raise RuntimeError("Sign-in code expired or was already used. Run pi-kimi login again.")
            if err.code == 404 or detail == "invalid_code":
                raise RuntimeError("Sign-in code was rejected. Run pi-kimi login again.")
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
    print("(your MacBook is fine - it need not be this Mac):\n", flush=True)
    print("  " + url + "\n", flush=True)
    if info.get("user_code"):
        print(f"Confirm the page shows this code: {info['user_code']}\n", flush=True)
    print("Approve there, then leave this running - it finishes on its own.", flush=True)
    key = device_poll(info["device_code"], info.get("interval", 2), info.get("expires_in", 600))
    if not isinstance(key, str) or not key.isascii() or len(key) < 16 or any(x.isspace() for x in key):
        raise RuntimeError("NanoGPT returned no usable credential.")
    keychain("save", key)
    if not hmac.compare_digest(keychain("read") or "", key):
        raise RuntimeError("Keychain verification failed.")
    print("Saved and verified in this Mac's Keychain. No inference request made.")


def invoke(question, key, role):
    with tempfile.TemporaryDirectory(prefix="pi-kimi-") as tmp:
        cfg = {"providers":{"nano-text":{"baseUrl":BASE,"api":"openai-completions",
               "apiKey":"$KIMI_SESSION_KEY","models":[{"id":MODEL,"contextWindow":1048576,
               "maxTokens":4096,"input":["text"]}]}}}
        Path(tmp,"models.json").write_text(json.dumps(cfg))
        env = {"HOME":tmp,"PATH":"/usr/bin:/bin","PI_CODING_AGENT_DIR":tmp,
               "PI_OFFLINE":"1","KIMI_SESSION_KEY":key,"LANG":"en_US.UTF-8"}
        res = subprocess.run([os.environ["PI_KIMI_BIN"],"--no-tools","--no-mcp","--no-session",
            "--no-skills","--no-context-files","--no-extensions","--no-themes","--no-prompt-templates",
            "--no-approve","--provider","nano-text","--model",MODEL,"--system-prompt",role,"-p"],
            cwd=tmp,env=env,input=question,text=True,capture_output=True,timeout=600)
        if res.returncode or not res.stdout.strip():
            raise RuntimeError("Pi request failed. Check NanoGPT authorization, model access and balance.")
        return res.stdout.replace(key,"[redacted]")


def ask(message):
    with open("/dev/tty","r") as tty, open("/dev/tty","w") as output:
        output.write(message + " [y/N] ")
        output.flush()
        return tty.readline().strip().lower()=="y"


def review(question):
    if not question.strip() or len(question.encode())>12000 or re.search(
        r"(?i)authorization:|\bbearer\s+|\bsk-[\w-]{10,}|-----BEGIN .*PRIVATE KEY|\bcookie:|\bop://|\bgh[pousr]_", question):
        raise ValueError("Use non-sensitive text up to 12,000 bytes. Remove any credentials.")
    print("Standard Kimi via NanoGPT. Text only. No files, browser or tools.\n",question,flush=True)
    if not ask("Send this text and the Kimi role for one metered answer?"):
        print("Canceled.")
        return
    role = Path(os.environ["PI_KIMI_ROLE"]).read_text()
    host = {"mini":"Mac mini","macbook":"MacBook Air"}.get(os.getenv("AGENT_MACHINE"),"unknown")
    role += f"\nCurrent host: {host}. Text-only consultation. You have no tools. Never request secrets. Do not claim to take actions."
    key = keychain("read")
    if not key:
        raise RuntimeError("Sign in first with pi-kimi login.")
    print(clean(invoke(question,key,role)))


def clean(text):
    return "".join(ch for ch in text if ch.isprintable() or ch in "\n\t")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("action",choices=["login","status","logout","ask"],default="ask",nargs="?")
    action=parser.parse_args().action
    if action=="status":
        print("Credential present (local check only)." if keychain("read") else "Not signed in.")
    elif action=="login":
        if not keychain("read") or ask("Replace this Mac's existing credential?"):
            login()
    elif action=="logout":
        if ask("Remove this Mac's credential? Revoke the key separately at NanoGPT."):
            keychain("delete")
    else:
        prompt = input("Public question: ") if sys.stdin.isatty() else sys.stdin.read(12001)
        review(clean(prompt))


if __name__=="__main__":
    try:
        main()
    except (KeyboardInterrupt,EOFError):
        sys.exit("Canceled.")
    except (RuntimeError,ValueError) as err:
        sys.exit(str(err))
    except (OSError,subprocess.SubprocessError):
        sys.exit("Could not complete the request. Check Keychain, Chrome, connectivity and terminal access.")
