"""Authenticated desktop issues short-lived grants for the owner's configured iolite endpoint."""
from collections import OrderedDict
from dataclasses import dataclass, field
from hashlib import sha256
from pathlib import Path
from threading import Lock
import re
import secrets
import time

from fastapi import Request
from fastapi.responses import JSONResponse

TTL = 120
LIMIT = 64
CODE = re.compile(r"[A-Za-z0-9_-]{43}")
HOST = re.compile(r"https://(?:[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?\.)+ts\.net")
ALPHABET = "ABCDEFGHJKLMNPQRSTUVWXYZ23456789"
BROWSER_CODE = re.compile("[" + ALPHABET + "]{12}")
PUBLIC = re.compile(r"https://(?:[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?\.)+[a-z][a-z0-9-]{0,61}[a-z0-9]")
ORIGIN_PATH = Path("/opt/data/.iolite-phone-origin")


def origin():
    if not ORIGIN_PATH.is_file() or ORIGIN_PATH.is_symlink():
        return None
    value = ORIGIN_PATH.read_text().strip()
    if len(value) > 261:
        return None
    if HOST.fullmatch(value):
        return value
    if PUBLIC.fullmatch(value) and not value.endswith((".localhost", ".local", ".internal", ".ts.net", "/ts.net")):
        return value
    return None


@dataclass
class Grant:
    subject: tuple
    expires: float
    access: str = field(repr=False)
    kind: str = "native"
    status: str = "pending"


class Pairings:
    def __init__(self, clock=time.monotonic):
        self.entries = OrderedDict()
        self.lock = Lock()
        self.clock = clock

    def _expire(self, now):
        for key in [k for k, v in self.entries.items() if v.expires <= now]:
            del self.entries[key]

    def expire(self):
        with self.lock:
            self._expire(self.clock())

    def issue(self, subject, access, kind="native"):
        with self.lock:
            now = self.clock()
            self._expire(now)
            if len(self.entries) >= LIMIT:
                return None
            if kind not in ("browser", "native"):
                return None
            code = (secrets.token_urlsafe(32) if kind == "native" else
                    "".join(secrets.choice(ALPHABET) for _ in range(12)))
            key = sha256(code.encode()).digest()
            if key in self.entries:
                return None
            self.entries[key] = Grant(subject, now + TTL, access, kind)
            return code

    def status(self, code, subject, cancel=False):
        with self.lock:
            self._expire(self.clock())
            key = sha256(code.encode()).digest()
            item = self.entries.get(key)
            if not item or item.subject != subject:
                return "expired"
            if cancel and item.status == "pending":
                del self.entries[key]
                return "expired"
            return item.status

    def redeem(self, code, consume, kind="native"):
        with self.lock:
            self._expire(self.clock())
            key = sha256(code.encode()).digest()
            item = self.entries.get(key)
            if not item or item.kind != kind or item.status != "pending":
                return None
            del self.entries[key]
            result = consume(item)
            if result is not None:
                item.status = "paired"
                item.access = ""
                self.entries[key] = item
            return result


def response(data, status=200):
    return JSONResponse(data, status_code=status, headers={"Cache-Control":"no-store", "Referrer-Policy":"no-referrer"})


def failure(status):
    return response({"ok":False}, status)


async def payload(request):
    if (request.url.query or request.headers.get("content-type","").split(";")[0].strip().lower() != "application/json"
            or request.headers.get("content-encoding")):
        return None
    raw = bytearray()
    async for chunk in request.stream():
        if len(raw) + len(chunk) > 256:
            return None
        raw.extend(chunk)
    import json
    try:
        data = json.loads(raw)
    except (ValueError, UnicodeError, RecursionError):
        return None
    return data if isinstance(data,dict) else None


def get_code(data):
    if data and set(data) == {"code"} and isinstance(data["code"], str) and (CODE.fullmatch(data["code"]) or BROWSER_CODE.fullmatch(data["code"])):
        return data["code"]
    return None


def register(routes):
    grants = Pairings()

    def authority(request, address):
        if (not address or request.headers.get("x-forwarded-iolite-pair") != "issue"
                or request.headers.get("origin") != "http://localhost:9120"):
            return None
        sess = routes._require_session(request)
        if sess.provider != "basic" or not sess.access_token or not sess.user_id:
            return None
        provider = routes.get_provider(sess.provider)
        verified = provider.verify_session(access_token=sess.access_token) if provider else None
        if verified is None or verified.user_id != sess.user_id:
            return None
        return (sess.provider, sess.user_id, address), sess.access_token

    @routes.router.post("/api/iolite/pairings")
    async def issue(request: Request):
        routes._refuse_private_launch_browser_login(request)
        address = origin()
        identity = authority(request, address)
        data = await payload(request)
        if not identity or data not in ({}, {"kind":"browser"}):
            return failure(403)
        kind = "browser" if data else "native"
        if kind == "browser" and HOST.fullmatch(address):
            return failure(403)
        code = grants.issue(*identity, kind)
        if not code:
            return failure(429)
        import asyncio
        asyncio.get_running_loop().call_later(TTL + 1, grants.expire)
        return response({"code": code, "origin": address, "expires_in":TTL})

    async def control(request, cancel):
        routes._refuse_private_launch_browser_login(request)
        identity = authority(request, origin())
        code = get_code(await payload(request))
        if not identity or not code:
            return failure(403)
        return response({"status":grants.status(code, identity[0], cancel)})

    @routes.router.post("/api/iolite/pairings/status")
    async def status(request: Request):
        return await control(request,False)

    @routes.router.post("/api/iolite/pairings/cancel")
    async def cancel(request: Request):
        return await control(request,True)

    @routes.router.post("/auth/iolite/pair")
    async def redeem(request: Request):
        routes._refuse_private_launch_browser_login(request)
        address = origin()
        kind = request.headers.get("x-forwarded-iolite-pair")
        if (not address or request.url.query or kind not in ("native", "browser")
                or request.headers.get("x-forwarded-proto") != "https"
                or request.headers.get("x-forwarded-host") != address[8:]
                or "authorization" in request.headers):
            return failure(403)
        if kind == "browser":
            if (HOST.fullmatch(address) or request.headers.get("origin") != address
                    or request.headers.get("sec-fetch-site") != "same-origin"):
                return failure(403)
        elif any(h in request.headers for h in ("origin","sec-fetch-site","referer")):
            return failure(403)
        code = get_code(await payload(request))
        if not code or not (BROWSER_CODE if kind == "browser" else CODE).fullmatch(code):
            return failure(401)

        def complete(grant):
            # A logout, expiry, change of provider or host invalidates unclaimed codes.
            name, user, expected = grant.subject
            if name != "basic" or expected != address:
                return None
            provider = routes.get_provider(name)
            if not provider:
                return None
            parent = provider.verify_session(access_token=grant.access)
            if not parent or parent.user_id != user:
                return None
            # Fresh provider login, with its own login ID and independent logout.
            session = routes.keyed_identity(provider._mint_session(parent.user_id), name)
            res = response({"ok": True})
            routes._set_session(res, request, session)
            routes._login_success(request, session, name)
            return res

        return grants.redeem(code, complete, kind) or failure(401)
