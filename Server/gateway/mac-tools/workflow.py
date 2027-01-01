"""Ephemeral evidence for a single attended Mac task. No window text or links are retained."""
from hashlib import blake2s
import re
from urllib.parse import parse_qsl, urlsplit

_SINGLE = re.compile(r"\b(?:song|track|single|(?:ال)?[أا]غني[هة]|(?:ال)?تراك)\b", re.I)
_COLLECTION = re.compile(r"\b(?:play\s*list|album|بلاي\s*ليست|قائم[ةه]\s+تشغيل|[أا]لبوم)\b", re.I)
_PLAY = re.compile(r'^\s*button “(?:Play|تشغيل)\s+.+?” .*?\[(ax_[a-f0-9]{16})\]', re.I)
_KIND = re.compile(r'^\s*(?:group|text) “(Playlist|Album|Song|Track|Video|قائمة تشغيل|ألبوم|أغنية|فيديو)(?:[” ,،·•]|$)', re.I)


def choices(output):
    """Recognise explicit adjacent result types. Never associate across another button or a gap."""
    lines = output.splitlines()
    for i, line in enumerate(lines):
        play = _PLAY.match(line)
        if not play:
            continue
        for other in lines[i+1:i+4]:
            if not other.lstrip().startswith(("group ", "text ", "link ", "image ")):
                break
            if match := _KIND.match(other):
                yield play[1], match[1]
                break


def opening(command, key):
    """Identify a single direct Launch Services request, never interpret shell text."""
    if command[0] not in ("open", "/usr/bin/open") or "--args" in command:
        return
    app, links = "", []
    args = iter(command[1:])
    for arg in args:
        if arg in ("-a", "-b"):
            app = next(args, "").casefold()
        elif arg not in ("-g", "-j", "--"):
            links.append(arg)
    if len(links) != 1:
        return
    try:
        u = urlsplit(links[0])
        if u.scheme not in ("https", "http") or not u.hostname or u.username is not None:
            return
        base = (app, u.scheme, u.hostname, u.port, u.path or "/")
    except ValueError:
        return

    def digest(parts):
        return blake2s(repr(parts).encode(), key=key, digest_size=16).digest()

    exact = digest((*base, u.query, u.fragment))
    search = None
    if u.path.rstrip("/").endswith("/search"):
        params = parse_qsl(u.query, keep_blank_values=True)
        if any(k in {"q", "query", "search", "term"} and v for k, v in params):
            search = digest((*base, tuple(sorted(k for k, v in params))))
    return exact, search


class Task:
    """Access under the caller's lock. The object is discarded on the next owner turn."""
    def __init__(self, scope):
        self.key = scope.encode()
        self.opened = {}
        self.stale = False
        self.single = False
        self.collections = {}
        self.last_controls = frozenset()

    def inspected(self, bundle, reference):
        return (isinstance(bundle, str) and isinstance(reference, str)
                and (bundle, reference) in self.last_controls)

    def intent(self, text):
        if _COLLECTION.search(text):
            self.single = False
        elif _SINGLE.search(text):
            self.single = True

    def reserve(self, command):
        info = opening(command, self.key)
        if not info:
            return None, None
        exact, search = info
        if exact in self.opened:
            return None, "duplicate_open"
        if self.stale and search and search in self.opened.values():
            return None, "reuse_search_tab"
        if len(self.opened) >= 64:
            del self.opened[next(iter(self.opened))]
        self.opened[exact] = search
        return exact, None

    def report(self, bundle, result):
        # Only opaque references from the most recent native view. Do not keep labels or values.
        self.last_controls = frozenset((bundle, ref) for ref in re.findall(
            r"(?:^Window |\(\d+,\d+\) )\[((?:ax|win)_[a-f0-9]{16})\]", result.get("output", ""), re.M))
        typed = dict(choices(result.get("output", "")))
        if not self.single or not typed:
            return
        avoid = {ref for ref, kind in typed.items() if _COLLECTION.fullmatch(kind)}
        self.collections.setdefault(bundle, set()).update(avoid)
        if avoid:
            result["collection_buttons"] = sorted(avoid)
            result["guidance"] = ("These controls start a collection. For a single item, check the exact "
                                  "title, creator and type. Filter or search inside this tab if needed.")
