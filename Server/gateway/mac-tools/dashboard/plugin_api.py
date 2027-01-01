"""Hermes mounts this router behind dashboard authentication. The paired
client also proves possession of its token on every request. Never put request
bodies in validation exceptions or expose an endpoint for submitting a task.
"""
from __future__ import annotations

import asyncio
import importlib.util
import json
from pathlib import Path
import time

from fastapi import APIRouter, HTTPException, Request
from fastapi.responses import JSONResponse

_spec = importlib.util.spec_from_file_location("mac_tools_bridge", Path(__file__).resolve().parents[1] / "bridge.py")
bridge = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(bridge)
router = APIRouter()
POLL_SECONDS = 16
_last_delivery = None


def _poll_delay(now):
    # Catch a follow-up inspect or field edit quickly. Idle polling stays inexpensive.
    return 0.06 if _last_delivery is not None and 0 <= now - _last_delivery < 3 else 0.35


def _response(**value):
    return JSONResponse(value, headers={"Cache-Control": "no-store"})


async def _receive(request, *fields):
    limit = 150000 if "result" in fields else 256
    if fields == ("id", "data"):
        limit = 4 * ((bridge.IMAGE_LIMIT + 2) // 3) + 256
    if request.headers.get("content-type", "").partition(";")[0].strip().lower() != "application/json":
        raise HTTPException(415, "Expected JSON")
    raw = bytearray()
    async for block in request.stream():
        if len(raw) + len(block) > limit:
            raise HTTPException(413, "Payload too large")
        raw.extend(block)
    try:
        data = json.loads(raw)
    except (ValueError, RecursionError):
        raise HTTPException(400, "Invalid request") from None
    if not isinstance(data, dict) or not bridge.paired(data.get("token")):
        raise HTTPException(403, "Pair this Mac")
    if set(data) != {"token", *fields}:
        raise HTTPException(400, "Invalid request")
    return data


@router.post("/poll")
async def poll(request: Request):
    global _last_delivery
    data = await _receive(request)
    until = time.monotonic() + POLL_SECONDS
    try:
        key = bridge.begin_poll()
        while time.monotonic() < until:
            if await request.is_disconnected() or not bridge.paired(data["token"]):
                bridge.offline(key)
                break
            wait, item = bridge.claim(key)
            if not wait:
                if item is not None:
                    _last_delivery = time.monotonic()
                return _response(request=item)
            await asyncio.sleep(_poll_delay(time.monotonic()))
        return _response(request=None)
    except (OSError, ValueError, KeyError):
        raise HTTPException(503, "Mac unavailable") from None


@router.post("/answer")
async def answer(request: Request):
    data = await _receive(request, "id", "result")
    result = data["result"]
    if not bridge.valid_result(result) or data["token"] in result.get("output", ""):
        return _response(accepted=False)
    try:
        return _response(accepted=bridge.answer(data["id"], result))
    except (OSError, ValueError, KeyError):
        raise HTTPException(503, "Mac unavailable") from None


@router.post("/image")
async def image(request: Request):
    data = await _receive(request, "id", "data")
    try:
        accepted = await asyncio.to_thread(bridge.answer_image, data["id"], data["data"])
        return _response(accepted=accepted)
    except (OSError, ValueError, KeyError):
        raise HTTPException(503, "Mac unavailable") from None


@router.post("/receipt")
async def receipt(request: Request):
    data = await _receive(request, "id")
    try:
        return _response(state=bridge.receipt(data["id"]))
    except (OSError, ValueError, KeyError):
        raise HTTPException(503, "Mac unavailable") from None


@router.post("/active")
async def active(request: Request):
    data = await _receive(request, "id")
    try:
        return _response(active=bridge.active(data["id"]))
    except (OSError, ValueError, KeyError):
        raise HTTPException(503, "Mac unavailable") from None


@router.post("/offline")
async def offline(request: Request):
    await _receive(request)
    try:
        bridge.offline()
        return _response(accepted=True)
    except (OSError, ValueError, KeyError):
        raise HTTPException(503, "Mac unavailable") from None
