"""A single short-lived hand-off between Hermes workers and the paired Mac.

The gateway runs both endpoints under one uid, but not necessarily one PID.
Use a private tmpfs directory in this container. No requests go into a backup,
a URL, logs or a browser session. A fresh poll never replays a leased request.
"""
from __future__ import annotations

import base64
import hashlib
import tempfile
import fcntl
import hmac
import json
import os
from pathlib import Path
import re
import secrets
import stat
import time
import unicodedata
from contextlib import contextmanager

ACTIONS = ("machine_info", "disk_space", "system_uptime", "memory_info",
           "list_folder", "folder_summary", "read_file", "file_info")
COMMAND = "run_command"
# Each carries positional arguments: [path], [path, needle] or [path, content, expected].
PROJECT = {"project_list": 1, "project_read": 1, "project_search": 2, "project_write": 3}
SHARE_IMAGE = "mac_share_image"
IMAGE_LIMIT = 8 * 1024 * 1024
IMAGE_CACHE = Path(os.environ.get("HERMES_HOME", "/opt/data")) / "cache" / "images"
# [operation, bundle identifier] or [operation, "name:" + exact display name]. The Mac resolves a name to one
# bundle identifier before it applies its separate permission for apps.
APP = "mac_app"
APP_NAME = "name:"
APP_OPERATIONS = ("status", "open", "activate")
# [operation, bundle identifier], then the reference and the text where the operation takes them.
WINDOW = "mac_window"
POINTER = {"click", "double_click", "right_click", "move", "drag", "scroll"}
WINDOW_OPERATIONS = {"press_sequence": 4, "inspect": 2, "press": 3, "set_text": 4, "screenshot": 3, "read_screen": 3, "key": 4, "type": 4,
                     **{op: 4 for op in sorted(POINTER)}}
ERRORS = {"invalid_request", "mac_unavailable", "expired", "cancelled", "declined", "read_failed",
          "command_unavailable", "run_failed", "result_withheld", "policy_denied", "workspace_unavailable",
          "accessibility_required", "screen_recording_required", "window_unavailable", "stale_reference",
          "foreground_required", "computer_use_off"}
MAX_OUTPUT = 24 * 1024
MAX_WRITE = 16 * 1024
MAX_PATH = 1024
MAX_NEEDLE = 256
MAX_TEXT = 2048
MAX_NAME = 96
LIFETIME = 90
# Time to choose a folder and approve, run for at most five minutes, then review the output.
COMMAND_LIFETIME = 600
TIMEOUT = 120
MAX_TIMEOUT = 300
# A command ends early if either side disappears. The Mac checks in every five seconds.
ABANDONED = 30
FRESH = 5
# A poll can briefly fall behind while the desktop is covered or changing connections.
# Keep a single pending job until the next authenticated poll. Never extend a lease.
POLL_GRACE = 8
RECEIPT_TTL = 60
MAX_RECEIPTS = 64
TOKEN = Path("/opt/data/work-context/mac-pair.token")
ROOT = Path("/dev/shm") / ("hermes-mac-tools-" + str(os.geteuid()))
ID = re.compile(r"[a-f0-9]{32}")
# The owner's answers to one foreground card. Only the plugin sets one, after the approval settles.
FOREGROUND_CHOICES = {"once", "task", "always"}
PAIR = re.compile(r"[a-zA-Z0-9_-]{43}")
DIGEST = re.compile(r"[a-f0-9]{64}")
BUNDLE = re.compile(r"[A-Za-z0-9][A-Za-z0-9-]*(?:\.[A-Za-z0-9][A-Za-z0-9-]*)+")
# An opaque name the Mac gave one element in its latest inspect. Only the Mac can resolve it.
REFERENCE = re.compile(r"[A-Za-z0-9_-]{1,80}")
# The same credential shapes and file names the Mac refuses. It checks again.
CREDENTIAL = re.compile(
    r"(?i)-----BEGIN [^\n]*PRIVATE KEY-----|\bBearer\s+\S+"
    r"|(?:password|passwd|private[-_ ]?key|secret|token|authorization|cookie"
    r"|api[-_ ]?key|access[-_ ]?key(?:[-_ ]?id)?|client[-_ ]?secret)[\"']?\s*[:=]"
    r"|\b(?:sk-|ghp_|github_pat_|xox[baprs]-|npm_|glpat-)[\w-]{12,}"
    r"|\bAKIA[A-Z0-9]{16}\b|\beyJ[\w-]{10,}\.[\w-]{10,}\.|://[^\s/:@]*:[^\s/@]+@")
PRIVATE_SUFFIXES = {"pem", "p12", "pfx", "key", "env", "kdbx", "keychain", "keychain-db", "jks", "keystore"}
PRIVATE_NAMES = ("id_rsa", "id_ed25519", "id_ecdsa", "credentials", "password", "secret", "token", "cookie",
                 "wp-config.php", "private_key", "private-key", ".env.")
# Account paths cover the person's own source trees, so whole names count here, never substrings.
ACCOUNT_FOLDERS = {".ssh", ".aws", ".gnupg", ".kube", ".azure", ".password-store", "keychains"}
ACCOUNT_FILES = {".netrc", ".npmrc", ".pypirc", ".pgpass", ".my.cnf", ".git-credentials", ".vault-token",
                 "wp-config.php", "cookies.binarycookies", "login data", "key4.db", "logins.json"}
ACCOUNT_TAILS = ("/.docker/config.json", "/.config/gh/hosts.yml", "/.config/gcloud", "/.cargo/credentials.toml")
# A file named exactly secrets, or secrets.json, but not Secrets.swift.
ACCOUNT_SECRET = re.compile(
    r"\.?(?:credentials?|passwords?|secrets?|(?:access|auth|api)?[-_]?tokens?|cookies?|private[-_]?key)"
    r"(?:\.(?:json|ya?ml|toml|ini|cfg|conf|txt|csv|xml|plist|db|sqlite3?))?")
ACCOUNT_KEY = re.compile(r"id_(?:rsa|dsa|ecdsa|ed25519)(?:_sk)?")
# Running as administrator is refused in every mode. This catches the plain forms early;
# the Mac still has the final say, because text inside a shell or a script can hide one.
ELEVATE = {"sudo", "sudoedit", "su", "doas"}
RUNNERS = {"sh", "bash", "zsh", "dash", "ksh", "csh", "tcsh", "fish", "env", "nohup", "nice", "time", "xargs",
           "caffeinate", "script", "osascript", "exec", "command", "arch"}
ELEVATE_TEXT = re.compile(
    r"(?i)(?:^|[;&|(`{\n!]|\b(?:then|do|else|exec|env|command|nohup|xargs|time)\s)\s*"
    r"(?:\w+=\S*\s+)*(?:/[^\s;&|]*/)?(?:sudo|sudoedit|su|doas)(?=$|[\s;&|)`}])"
    r"|with\s+administrator\s+privileges")


def _token():
    """The pairing key, or None if its file is missing or not private."""
    try:
        fd = os.open(TOKEN, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK)
        try:
            info = os.fstat(fd)
            if (not stat.S_ISREG(info.st_mode) or info.st_uid != os.geteuid()
                    or stat.S_IMODE(info.st_mode) != 0o600 or info.st_nlink != 1):
                return None
            actual = os.read(fd, 46).removesuffix(b"\n")
            return actual if len(actual) == 43 else None
        finally:
            os.close(fd)
    except OSError:
        return None


def paired(value):
    if not isinstance(value, str) or not PAIR.fullmatch(value):
        return False
    actual = _token()
    return actual is not None and hmac.compare_digest(value.encode("ascii"), actual)


def has_pair(text):
    actual = _token()
    return actual is not None and actual.decode("ascii", "replace") in text


def safe_text(value, limit, multiline=False):
    if not isinstance(value, str) or len(value) > limit or not value.strip():
        return False
    return all((multiline and c in "\t\r\n") or unicodedata.category(c) not in
               {"Cc", "Cf", "Cs", "Zl", "Zp"} for c in value)


def valid_reason(value):
    # The note has no authority. Never let the service's credential travel
    # through the model, even if a caller put it in a "reason".
    return (safe_text(value, 512) and not re.search(r"[a-zA-Z0-9_-]{43,}", value)
            and not re.search(r"(?i)(?:https?://|file://|/Users/|~/|\b(?:token|password|secret)\s*[:=])", value))


def absolute_path(value):
    """/ itself, or plain segments after it. The Mac resolves it and decides whether it is allowed."""
    if not safe_text(value, MAX_PATH) or len(value.encode("utf-8")) > MAX_PATH or not value.startswith("/"):
        return False
    return value == "/" or all(part.strip() and part not in (".", "..") for part in value[1:].split("/"))


def valid_cwd(value):
    return absolute_path(value) and not has_pair(value)


def elevates(command):
    """Whether a valid command plainly asks for administrator rights on the Mac."""
    # The default macOS file system ignores case, so /usr/bin/SUDO is sudo.
    name = command[0].rpartition("/")[2].casefold()
    return name in ELEVATE or name in RUNNERS and any(ELEVATE_TEXT.search(part) for part in command[1:])


def valid_command(command, timeout):
    """Literal arguments for review on the Mac, which decides what each program may run."""
    if (type(command) is not list or not 1 <= len(command) <= 64
            or type(timeout) is not int or not 1 <= timeout <= MAX_TIMEOUT
            or not all(isinstance(part, str) for part in command)
            or not (re.fullmatch(r"[A-Za-z0-9][A-Za-z0-9._+-]{0,63}", command[0])
                    or command[0] != "/" and absolute_path(command[0]))):
        return False
    text = " ".join(command)
    # The Mac applies its own project limits. Keep script line breaks for an account shell.
    shell = command[0].rpartition("/")[2] in {"sh","zsh","bash","dash","ksh","csh","tcsh","fish"}
    script = shell and len(command) >= 3 and command[1].startswith("-") and "c" in command[1]
    if any(unicodedata.category(c) in {"Cc", "Cf", "Cs", "Zl", "Zp"}
           and not (script and i == 2 and c in "\n\t") for i, part in enumerate(command) for c in part):
        return False
    return (sum(len(part.encode("utf-8")) for part in command) <= 16 * 1024
            and not any(paired(word) for word in re.findall(r"[a-zA-Z0-9_-]{43}", text))
            and not re.search(r"(?i)\b(?:token|password|secret|authorization|api[-_]?key)[\"']?\s*[:=]", text))


def valid_account_path(path, root=False):
    """An absolute path. The Mac refuses it unless account access is on, and checks credentials again."""
    if not absolute_path(path) or path == "/":
        return root and path == "/"
    folded = path.casefold()
    parts = folded[1:].split("/")
    return not (any(part in ACCOUNT_FOLDERS or part in ACCOUNT_FILES or part.startswith(".env.")
                    or "." in part and part.rpartition(".")[2] in PRIVATE_SUFFIXES for part in parts)
                or any((folded + "/").find(tail + "/") >= 0 for tail in ACCOUNT_TAILS)
                or ACCOUNT_SECRET.fullmatch(parts[-1]) or ACCOUNT_KEY.fullmatch(parts[-1]))


def valid_path(path, root=False):
    """A plain relative path, or an absolute one for account access. The Mac resolves it and refuses links."""
    if root and path == ".":
        return True
    if isinstance(path, str) and path.startswith("/"):
        return valid_account_path(path, root)
    if not safe_text(path, MAX_PATH) or len(path.encode("utf-8")) > MAX_PATH or path.startswith("~"):
        return False
    for part in path.split("/"):
        # An empty part means a doubled slash or a trailing one.
        name = part.casefold()
        if (not name.strip() or name.startswith(".") or name.rpartition(".")[2] in PRIVATE_SUFFIXES and "." in name
                or any(private in name for private in PRIVATE_NAMES)):
            return False
    return True


def valid_project(action, arguments):
    if (action not in PROJECT or type(arguments) is not list or len(arguments) != PROJECT[action]
            or not all(isinstance(value, str) for value in arguments)
            or not valid_path(arguments[0], root=action in ("project_list", "project_search"))):
        return False
    if action == "project_search":
        needle = arguments[1]
        if not safe_text(needle, MAX_NEEDLE) or len(needle.encode("utf-8")) > MAX_NEEDLE:
            return False
    elif action == "project_write":
        content, expected = arguments[1:]
        # An empty file is valid. Anything else must be text the Mac would also read back.
        if content.strip("\t\r\n ") and not safe_text(content, MAX_WRITE, True):
            return False
        if len(content.encode("utf-8")) > MAX_WRITE or not (expected == "new" or DIGEST.fullmatch(expected)):
            return False
    return not any(CREDENTIAL.search(value) or has_pair(value) for value in arguments)


def valid_bundle(value):
    return (isinstance(value, str) and 3 <= len(value) <= 155
            and BUNDLE.fullmatch(value) is not None and not has_pair(value))


def valid_app_name(value):
    """A display name as the Mac accepts it: no paths, colons, quotes, wildcards or shell characters."""
    return (isinstance(value, str) and 1 <= len(value.encode("utf-8", "replace")) <= MAX_NAME
            and value == value.strip() and unicodedata.category(value[0])[0] in "LMN"
            and all(c in " ._()&+'-" or unicodedata.category(c)[0] in "LMN" for c in value)
            and not CREDENTIAL.search(value) and not has_pair(value))


def valid_app(arguments):
    if (type(arguments) is not list or len(arguments) != 2 or not all(isinstance(value, str) for value in arguments)
            or arguments[0] not in APP_OPERATIONS):
        return False
    # A bundle identifier can't contain a colon, so the two forms never overlap.
    if arguments[1].startswith(APP_NAME):
        return valid_app_name(arguments[1].removeprefix(APP_NAME))
    return valid_bundle(arguments[1])


def app_bundle(output):
    """The bundle identifier in a successful open or activate report, or None if it names none."""
    match = re.match(r"(?:Opened )?(" + BUNDLE.pattern + r")(?=\.?(?:\s|$))", output)
    return match[1] if match and valid_bundle(match[1]) else None


def valid_label(value):
    return (safe_text(value,80) and len(value.encode()) <= 80 and value == value.strip()
            and "”" not in value and "“" not in value and not has_pair(value) and not CREDENTIAL.search(value))


def valid_buttons(labels):
    return type(labels) is list and 2 <= len(labels) <= 12 and all(valid_label(x) for x in labels)


def valid_focus(value):
    return safe_text(value, 96) and not has_pair(value) and not CREDENTIAL.search(value)


def valid_window(arguments):
    """One element action by reference, never by position. The Mac refuses password fields itself."""
    if (type(arguments) is not list or len(arguments) < 2 or not all(isinstance(value, str) for value in arguments)
            or not valid_bundle(arguments[1])):
        return False
    if arguments[0] == "inspect" and len(arguments) == 3:
        return valid_focus(arguments[2])
    if len(arguments) != WINDOW_OPERATIONS.get(arguments[0]):
        return False
    if arguments[0] == "press_sequence":
        if not re.fullmatch("current|win_[a-f0-9]{16}", arguments[2]) or len(arguments[3]) > 4096:
            return False
        try:
            return valid_buttons(json.loads(arguments[3]))
        except (ValueError, RecursionError):
            return False
    if arguments[0] == "screenshot" and arguments[2] == "front":
        return True
    if len(arguments) > 2 and (not REFERENCE.fullmatch(arguments[2]) or has_pair(arguments[2])):
        return False
    op = arguments[0]
    if op in POINTER or op in {"key", "type", "screenshot", "read_screen"}:
        if not re.fullmatch(r"win_[a-f0-9]{16}", arguments[2]):
            return False
    if op in POINTER:
        parts = arguments[3].split(",")
        if len(parts) != (4 if op in {"drag","scroll"} else 2) or not all(
                re.fullmatch(r" *-?[0-9]{1,5} *", v) for v in parts):
            return False
        n = list(map(int,parts))
        if not all(0 <= v < 32768 for v in n[:2]):
            return False
        if op == "scroll":
            return any(n[2:]) and all(abs(v) <= 3000 for v in n[2:])
        return all(0 <= v < 32768 for v in n[2:])
    if len(arguments) > 3:
        text = arguments[3]
        return (safe_text(text, MAX_TEXT) and len(text.encode("utf-8")) <= MAX_TEXT
                and not CREDENTIAL.search(text) and not has_pair(text))
    return True


def valid_request(action, arguments, timeout, cwd=None):
    if cwd is not None and (action != COMMAND or not valid_cwd(cwd)):
        return False
    if action == COMMAND:
        return valid_command(arguments, timeout)
    if action in PROJECT:
        return valid_project(action, arguments)
    if action == SHARE_IMAGE:
        return (type(arguments) is list and len(arguments) == 1 and isinstance(arguments[0], str)
                and valid_account_path(arguments[0]) and not CREDENTIAL.search(arguments[0])
                and not has_pair(arguments[0])
                and Path(arguments[0]).suffix.lower() in (".png", ".jpg", ".jpeg", ".gif", ".webp"))
    if action == APP:
        return valid_app(arguments)
    if action == WINDOW:
        return valid_window(arguments)
    return action in ACTIONS and arguments is None


def valid_foreground(value):
    """The Mac's one-time offer to finish an operation that sent nothing, once its owner agrees."""
    return (type(value) is dict and set(value) == {"app", "bundle", "ticket"}
            and safe_text(value["app"], MAX_NAME) and not any(c in value["app"] for c in "“”")
            and not CREDENTIAL.search(value["app"]) and not has_pair(value["app"])
            and valid_bundle(value["bundle"])
            and isinstance(value["ticket"], str) and ID.fullmatch(value["ticket"]) is not None)


def valid_result(result):
    if type(result) is not dict:
        return False
    if "foreground" in result:
        return (set(result) == {"ok", "error", "foreground"} and result["ok"] is False
                and result["error"] == "foreground_required" and valid_foreground(result["foreground"]))
    if result.get("ok") is True and set(result) == {"ok", "output"}:
        text = result["output"]
        return safe_text(text, MAX_OUTPUT, True) and len(text.encode("utf-8")) <= MAX_OUTPUT
    return (result.get("ok") is False and set(result) == {"ok", "error"}
            and isinstance(result["error"], str) and result["error"] in ERRORS)


def _read(path):
    # All names come from the directory owner or a validated random id.
    try:
        with path.open("rb") as stream:
            return json.load(stream)
    except FileNotFoundError:
        return None


def _write(path, record):
    tmp = ROOT / ".pending"
    tmp.unlink(missing_ok=True)
    try:
        fd = os.open(tmp, os.O_WRONLY | os.O_CREAT | os.O_EXCL | os.O_NOFOLLOW, 0o600)
        with os.fdopen(fd, "w", encoding="utf-8") as stream:
            json.dump(record, stream, ensure_ascii=False, allow_nan=False)
        os.replace(tmp, path)
    finally:
        tmp.unlink(missing_ok=True)


@contextmanager
def _locked():
    ROOT.mkdir(mode=0o700, exist_ok=True)
    fd = os.open(ROOT, os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW)
    try:
        info = os.fstat(fd)
        if info.st_uid != os.geteuid() or stat.S_IMODE(info.st_mode) != 0o700:
            raise PermissionError("Bad Mac state directory")
        fcntl.flock(fd, fcntl.LOCK_EX)
        (ROOT / ".pending").unlink(missing_ok=True)
        now = time.monotonic()
        active = None
        for path in ROOT.glob("*.job"):
            job = _read(path)
            if (not job or now >= job["until"] or time.time() >= job["expiresAt"]
                    or now - job.get("waiter", now) > ABANDONED or now - job.get("seen", now) > ABANDONED):
                path.unlink(missing_ok=True)
            else:
                active = path, job
        yield active
    finally:
        os.close(fd)


def _online(pulse):
    return bool(pulse and 0 <= time.monotonic() - pulse["at"] < FRESH)


def _can_wait_for_poll(pulse):
    # Explicit disconnect removes the pulse and the pending job immediately.
    return bool(pulse and 0 <= time.monotonic() - pulse["at"] < FRESH + POLL_GRACE)


def status():
    with _locked() as active:
        return {"online": _online(_read(ROOT / "pulse")) or bool(active and active[1]["state"] == "leased"),
                "busy": active is not None}


def begin_poll():
    key = secrets.token_hex(16)
    with _locked():
        _write(ROOT / "pulse", {"poll": key, "at": time.monotonic()})
        _receipts()
    return key


def claim(key):
    """Return (keep waiting, payload). A newer poll or offline event fences this poll."""
    with _locked() as active:
        pulse = _read(ROOT / "pulse")
        if not pulse or pulse["poll"] != key:
            return False, None
        now = time.monotonic()
        if now - pulse["at"] >= 1:
            _write(ROOT / "pulse", {"poll": key, "at": now})
        if not active or active[1]["state"] != "pending":
            return True, None
        path, job = active
        request = {k: job[k] for k in ("id", "action", "arguments", "reason", "expiresAt")}
        if "taskScope" in job:
            request["taskScope"] = job.pop("taskScope")
        if "foreground" in job:
            request["foreground"] = job.pop("foreground")
        if job["action"] == COMMAND:
            request["timeout"] = job["timeout"]
            job["seen"] = now
            # Only present when asked for, so a request without it is unchanged for older Macs.
            if "cwd" in job:
                request["cwd"] = job.pop("cwd")
        if job["action"] == WINDOW and job["arguments"][0] == "screenshot":
            job["snapshot"] = True
        job["state"] = "leased"
        job.pop("reason")
        job.pop("arguments")
        _write(path, job)
        return False, request


def active(identity):
    """Keep a leased command alive, and say whether Hermes still waits for it."""
    if not isinstance(identity, str) or not ID.fullmatch(identity):
        return False
    with _locked() as current:
        if not current or current[1]["id"] != identity or current[1]["state"] != "leased":
            return False
        path, job = current
        if job["action"] == COMMAND:
            job["seen"] = time.monotonic()
            _write(path, job)
        return True


def _receipts(accepted=None):
    """Under the queue lock. Keep only recent random IDs and monotonic times in tmpfs.

    The waiting tool consumes and removes the job before the Mac necessarily
    gets its HTTP response. A failed acknowledgement must not reopen that job.
    """
    path = ROOT / "receipts"
    now = time.monotonic()
    try:
        stored = _read(path)
        current = {key: stamp for key, stamp in (stored.items() if isinstance(stored, dict) else ())
                   if ID.fullmatch(key) and type(stamp) in (int, float) and 0 <= now-stamp < RECEIPT_TTL}
        if accepted is not None:
            current[accepted] = now
        if len(current) > MAX_RECEIPTS:
            current = dict(list(current.items())[-MAX_RECEIPTS:])
        if current and current != stored:
            _write(path, current)
        elif not current and stored is not None:
            path.unlink(missing_ok=True)
        return current
    except (OSError, ValueError):
        # A missing receipt means unknown delivery, never authority to replay.
        return {}


def receipt(identity):
    """A read-only check. Do not claim, heartbeat, extend or return any work."""
    if not isinstance(identity, str) or not ID.fullmatch(identity):
        return "closed"
    with _locked() as current:
        if current and current[1]["id"] == identity:
            return {"leased": "waiting", "answered": "received"}.get(current[1]["state"], "closed")
        return "received" if identity in _receipts() else "closed"


def _answered(path, job):
    """Publish a result. The Mac has just proved it is there, so a follow-up may wait for its next poll."""
    _write(path, job)
    _receipts(job["id"])
    pulse = _read(ROOT / "pulse")
    if pulse:
        _write(ROOT / "pulse", {**pulse, "at": time.monotonic()})


def answer_image(identity, data):
    """Only a live image request can publish. Never write image bodies to the task queue."""
    if not isinstance(data, str) or len(data) > 4 * ((IMAGE_LIMIT + 2) // 3):
        return False
    try:
        raw = base64.b64decode(data, validate=True)
    except ValueError:
        return False
    if len(raw) > IMAGE_LIMIT:
        return False
    if raw.startswith(b"\x89PNG\r\n\x1a\n"):
        ext = "png"
    elif raw.startswith(b"\xff\xd8\xff"):
        ext = "jpg"
    elif raw.startswith((b"GIF87a", b"GIF89a")):
        ext = "gif"
    elif raw.startswith(b"RIFF") and raw[8:12] == b"WEBP":
        ext = "webp"
    else:
        return False
    with _locked() as active:
        if not active:
            return False
        path, job = active
        if job["id"] != identity or job["state"] != "leased" or (job["action"] != SHARE_IMAGE and not job.get("snapshot")):
            return False
        IMAGE_CACHE.mkdir(mode=0o700, parents=True, exist_ok=True)
        target = IMAGE_CACHE / ("iolite-" + hashlib.sha256(raw).hexdigest() + "." + ext)
        with tempfile.NamedTemporaryFile(dir=IMAGE_CACHE, delete=False) as temp:
            try:
                temp.write(raw)
                temp.flush()
                os.replace(temp.name, target)
            finally:
                Path(temp.name).unlink(missing_ok=True)
        job.update(state="answered", result={"ok": True, "output": "MEDIA:" + str(target)})
        _answered(path, job)
        return True


def answer(identity, result):
    if not isinstance(identity, str) or not ID.fullmatch(identity) or not valid_result(result):
        return False
    with _locked() as active:
        if not active or active[1]["id"] != identity or active[1]["state"] != "leased":
            return False
        path, job = active
        if (job["action"] == SHARE_IMAGE or job.get("snapshot")) and result["ok"]:
            return False
        if "foreground" in result and job["action"] not in (APP, WINDOW):
            return False
        job.pop("seen", None)
        job.update(state="answered", result=result)
        _answered(path, job)
        return True


def offline(key=None):
    with _locked() as active:
        pulse = _read(ROOT / "pulse")
        if key is not None and (not pulse or key != pulse["poll"]):
            return
        (ROOT / "pulse").unlink(missing_ok=True)
        # A poll timing out on a different connection must not undo a lease.
        if active and (active[1]["state"] == "pending" or (not key and active[1]["state"] == "leased")):
            active[0].unlink(missing_ok=True)


def submit(action, reason, stopped, arguments=None, timeout=TIMEOUT, cwd=None, *, task_scope=None, foreground=None):
    if task_scope is not None and (action not in (APP,WINDOW) or not isinstance(task_scope,str)
                                   or not ID.fullmatch(task_scope)):
        return {"ok":False, "error":"invalid_request"}
    if foreground is not None and (
            action not in (APP, WINDOW) or type(foreground) is not dict or set(foreground) != {"ticket", "choice"}
            or not isinstance(foreground["ticket"], str) or not ID.fullmatch(foreground["ticket"])
            or foreground["choice"] not in FOREGROUND_CHOICES
            or (foreground["choice"] == "task" and task_scope is None)):
        return {"ok": False, "error": "invalid_request"}
    is_command = action == COMMAND
    if not valid_reason(reason) or not valid_request(action, arguments, timeout, cwd):
        return {"ok": False, "error": "invalid_request"}
    if is_command and elevates(arguments):
        return {"ok": False, "error": "policy_denied"}
    if stopped():
        return {"ok": False, "error": "cancelled"}
    with _locked() as active:
        if active:
            return {"ok": False, "error": "mac_busy"}
        if not _can_wait_for_poll(_read(ROOT / "pulse")):
            return {"ok": False, "error": "mac_offline"}
        identity = secrets.token_hex(16)
        path = ROOT / (identity + ".job")
        lifetime = COMMAND_LIFETIME if is_command else LIFETIME
        beat = time.monotonic()
        stop = beat + lifetime
        expires = time.time() + lifetime
        job = {"id": identity, "action": action, "arguments": arguments or [], "reason": reason,
               "state": "pending", "until": stop, "expiresAt": expires}
        if task_scope is not None:
            job["taskScope"] = task_scope
        if foreground is not None:
            job["foreground"] = foreground
        if is_command:
            job.update(timeout=timeout, waiter=beat)
            if cwd is not None:
                job["cwd"] = cwd
        _write(path, job)
    try:
        while time.monotonic() < stop and time.time() < expires:
            if stopped():
                return {"ok": False, "error": "cancelled"}
            with _locked() as active:
                if not active or active[0] != path:
                    return {"ok": False, "error": "mac_offline"}
                job = active[1]
                if job["state"] == "answered":
                    return job["result"]
                if job["state"] == "pending" and not _can_wait_for_poll(_read(ROOT / "pulse")):
                    return {"ok": False, "error": "mac_offline"}
                if is_command and time.monotonic() - beat >= 5:
                    beat = job["waiter"] = time.monotonic()
                    _write(path, job)
            # Most native reads finish in the first second. Slow back down during review.
            time.sleep(0.045 if time.monotonic() - beat < 1.5 else 0.19)
        return {"ok": False, "error": "expired"}
    finally:
        with _locked():
            path.unlink(missing_ok=True)
