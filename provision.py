"""One pending setup session. Never accept an arbitrary destination."""
import logging
import os
import secrets
import time
from threading import Lock

from fastapi import APIRouter, HTTPException, Request, Response
from pydantic import BaseModel, SecretStr, ValidationError
from starlette.concurrency import run_in_threadpool
import pywemo

from discover import scan

router = APIRouter(prefix="/setup", include_in_schema=False)
enabled = os.getenv("WEMO_SETUP") == "1"
if enabled:
    # Even warnings and debug output from setup can contain the SSID.
    logger = logging.getLogger("pywemo")
    logger.handlers = [logging.NullHandler()]
    logger.propagate = False

lock = Lock()
pending = None
gateway = "10.22.22.1"


class Join(BaseModel):
    token: str
    ssid: str
    password: SecretStr
    serial: str


def guard(request):
    if not enabled:
        raise HTTPException(403, "Restart with ./run-local.sh --setup")
    origin = request.headers.get("origin")
    if origin not in ("http://localhost:8000", "http://127.0.0.1:8000") or origin != str(request.base_url).rstrip("/"):
        raise HTTPException(403, "Use the local dashboard on port 8000")


def probe():
    if not any(ip.startswith("10.22.22.") for ip in pywemo.ssdp.interface_addresses()):
        raise HTTPException(409, "Join the Wemo setup network first. Expected a 10.22.22.x address.")
    try:
        device, = scan(gateway).values()
        if device.host != gateway or not device.serial_number or not device.udn:
            raise ValueError
        raw = device.get_service("WiFiSetup").GetApList()["ApList"]
    except Exception:
        raise HTTPException(502, "Cannot identify a compatible setup device. Check the Wi-Fi connection.") from None
    networks = {}
    for line in raw.splitlines()[1:]:
        fields = line.strip().rstrip(",").split("|")
        if len(fields) >= 3 and fields[0]:
            # pyWeMo selects the first matching SSID.
            networks.setdefault(fields[0], fields[-1].strip())
    return device, sorted(name for name, mode in networks.items()
                          if mode in ("WPA2PSK/AES", "WPA2/AES", "WPAPSKWPA2PSK/AES"))


@router.get("/mode")
def mode():
    return {"enabled": enabled}


@router.post("/find")
def find(request: Request, response: Response):
    global pending
    guard(request)
    response.headers["Cache-Control"] = "no-store"
    with lock:
        pending = None
        device, networks = probe()
        if not networks:
            raise HTTPException(409, "No compatible WPA2/AES networks found. Check 2.4 GHz coverage.")
        token = secrets.token_urlsafe()
        pending = (token, device.udn, device.serial_number, networks, time.monotonic() + 300)
        return dict(token=token, id=device.udn, serial=device.serial_number,
                    model=device.model_name, networks=networks)


def connect(data):
    global pending
    with lock:
        if not pending or pending[0] != data.token or time.monotonic() > pending[4]:
            raise HTTPException(409, "Setup expired. Find the device again.")
        _, uid, serial, networks, _ = pending
        if data.serial != serial or data.ssid not in networks:
            raise HTTPException(409, "Check the serial number and selected network.")
        pending = None
        device, current = probe()
        if (device.udn, device.serial_number) != (uid, serial) or data.ssid not in current:
            raise HTTPException(409, "Device or network changed. Find the device again.")
        try:
            device.setup(ssid=data.ssid, password=data.password.get_secret_value(),
                         connection_attempts=1)
        except Exception:
            # The AP can disappear before the setup response arrives.
            return {"confirmed": False}
        return {"confirmed": True}


@router.post("/join")
async def join(request: Request):
    guard(request)
    # Avoid FastAPI validation responses echoing sensitive request bodies.
    try:
        data = Join.model_validate_json(await request.body())
        if not 8 <= len(data.password.get_secret_value()) <= 63:
            raise ValueError
    except (ValidationError, ValueError):
        raise HTTPException(400, "Check the setup fields and password length.") from None
    return await run_in_threadpool(connect, data)
