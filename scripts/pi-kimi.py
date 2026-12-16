"""Single-question Pi client. Only explicit, reviewed text reaches the provider."""
import argparse
from contextlib import contextmanager
import base64
import ctypes as c
import hashlib
import hmac
from http.server import BaseHTTPRequestHandler, HTTPServer
import json
import os
from pathlib import Path
import re
import secrets
import subprocess
import sys
import tempfile
import time
import urllib.parse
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


def pkce():
    verifier = secrets.token_urlsafe(48)
    digest = hashlib.sha256(verifier.encode()).digest()
    return verifier, base64.urlsafe_b64encode(digest).decode().rstrip("=")


@contextmanager
def open_browser(url):
    # A separate Chrome profile with no remote debugging or model control.
    with tempfile.TemporaryDirectory(prefix="kimi-login-") as folder:
        browser = subprocess.Popen(
            ["/Applications/Google Chrome.app/Contents/MacOS/Google Chrome",
             "--user-data-dir=" + folder, "--no-first-run", "--no-default-browser-check",
             "--disable-sync", "--disable-background-mode", "--incognito", url],
            stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, stdin=subprocess.DEVNULL)
        try:
            yield browser
        finally:
            if browser.poll() is None:
                browser.terminate()
                try:
                    browser.wait(timeout=5)
                except subprocess.TimeoutExpired:
                    browser.kill()
                    browser.wait()


def authorize(timeout=480):
    state = secrets.token_urlsafe(32)
    verifier, challenge = pkce()
    result = []
    class Callback(BaseHTTPRequestHandler):
        def log_message(self, *args):
            pass

        def setup(self):
            self.request.settimeout(3)
            super().setup()

        def do_GET(self):
            parsed = urllib.parse.urlsplit(self.path)
            params = urllib.parse.parse_qs(parsed.query)
            valid = (self.headers.get("Host") == host and parsed.path == "/callback"
                     and params.get("state") == [state] and len(params.get("code", [])) == 1)
            self.send_response(200 if valid else 400)
            self.send_header("Cache-Control", "no-store")
            self.send_header("Referrer-Policy", "no-referrer")
            self.end_headers()
            if valid:
                result.append(params["code"][0])
                self.wfile.write(b"Return to Pi to check enrollment.")
            else:
                self.wfile.write(b"Invalid callback.")
    with HTTPServer(("127.0.0.1", 0), Callback) as server:
        host = f"127.0.0.1:{server.server_port}"
        url = "https://nano-gpt.com/auth?" + urllib.parse.urlencode({
            "callback_url": "http://" + host + "/callback", "state": state,
            "scope": "api.use models.read", "code_challenge": challenge,
            "code_challenge_method": "S256"})
        server.timeout = 1
        with open_browser(url) as browser:
            deadline = time.monotonic() + timeout
            while not result and time.monotonic() < deadline and browser.poll() is None:
                server.handle_request()
    if not result:
        raise RuntimeError("Sign-in closed or timed out. No new credential saved.")
    return result[0], verifier


class NoRedirect(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, *args):
        return None


def login():
    print("Sign in and approve NanoGPT in the separate Chrome window on this Mac.", flush=True)
    code, verifier = authorize()
    req = urllib.request.Request("https://nano-gpt.com/api/v1/auth/keys",
        data=json.dumps({"grant_type":"authorization_code","code":code,"code_verifier":verifier}).encode(),
        headers={"Content-Type":"application/json"})
    with urllib.request.build_opener(NoRedirect()).open(req, timeout=30) as resp:
        obj = json.load(resp)
    key = obj.get("key") or obj.get("access_token")
    if not isinstance(key,str) or not key.isascii() or len(key)<16 or any(x.isspace() for x in key):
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
