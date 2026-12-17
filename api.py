import os
import time
import logging
from contextlib import asynccontextmanager
from threading import Thread, Event
from routines import PAIRS, Plan, Store, apply, circuits
from pathlib import Path
from fastapi.responses import FileResponse
from pydantic import Field
from threading import Lock

from fastapi import FastAPI, HTTPException, Request
from fastapi.openapi.docs import get_swagger_ui_html
from fastapi.staticfiles import StaticFiles
from swagger_ui_bundle import swagger_ui_path
from pydantic import BaseModel, StrictBool
import pywemo

from provision import guard, router as setup_router
from discover import readings, scan, snapshot

store = Store(Path(__file__).with_name("routines.json"))


def dispatch(actions):
    if not actions.keys() <= circuits(devices).keys():
        devices.update(scan(os.getenv("WEMO_HOST")))
    return apply(devices, actions)


def scheduler(stop):
    while not stop.wait(3):
        try:
            with lock:
                store.tick(time.time(), dispatch)
        except Exception:
            logging.exception("Could not process local routines")


@asynccontextmanager
async def lifespan(app):
    stop = Event()
    if writes_enabled:
        Thread(target=scheduler, args=(stop,), daemon=True).start()
    try:
        yield
    finally:
        stop.set()


app = FastAPI(lifespan=lifespan, title="Wemo Revival", docs_url=None, redoc_url=None)
app.include_router(setup_router)
app.openapi_version = "3.0.3"  # Local Swagger UI 4 supports OpenAPI 3.0.
app.mount("/swagger", StaticFiles(directory=swagger_ui_path))


@app.get("/docs", include_in_schema=False)
def docs():
    return get_swagger_ui_html(
        openapi_url="/openapi.json", title=app.title,
        swagger_js_url="/swagger/swagger-ui-bundle.js",
        swagger_css_url="/swagger/swagger-ui.css",
        swagger_favicon_url="/swagger/favicon-32x32.png",
        swagger_ui_parameters={"validatorUrl": None},
    )



devices = {}
lock = Lock()
writes_enabled = os.getenv("WEMO_ALLOW_WRITES") == "1"


@app.get("/", include_in_schema=False)
def dashboard():
    return FileResponse(Path(__file__).with_name("dashboard.html"), headers={
        "Cache-Control": "no-store", "X-Frame-Options": "DENY",
    })


@app.get("/status")
def status():
    return {"writes_enabled": writes_enabled, "count": len(devices)}


class Brightness(BaseModel):
    level: int = Field(strict=True, ge=1, le=100)


class Power(BaseModel):
    on: StrictBool


def lookup(device_id):
    if device_id not in devices:
        raise HTTPException(404, "Unknown device. Run discovery first.")
    return devices[device_id]


@app.post("/discover")
def discover():
    with lock:
        try:
            found = scan(os.getenv("WEMO_HOST"))
        except OSError as exc:
            raise HTTPException(503, f"Discovery failed: {exc}") from None
        devices.clear()
        devices.update(found)
        return [snapshot(d) for d in devices.values()]


@app.get("/devices")
def inventory():
    with lock:
        return [snapshot(d) for d in devices.values()]


@app.get("/devices/{device_id}/state")
def state(device_id: str):
    with lock:
        return readings(lookup(device_id))


@app.put("/devices/{device_id}/state")
def set_power(device_id: str, power: Power):
    if not writes_enabled:
        raise HTTPException(403, "Physical writes disabled")
    with lock:
        device = lookup(device_id)
        if not isinstance(device, pywemo.Switch):
            raise HTTPException(409, "Unsupported switch")
        try:
            device.set_state(int(power.on))
        except Exception:
            raise HTTPException(502, "Write outcome unknown") from None
        observed = readings(device)["state"]
        if observed != int(power.on):
            raise HTTPException(502, "Requested state could not be verified")
        return {"state": observed}


@app.put("/devices/{device_id}/brightness")
def set_brightness(device_id: str, request: Brightness):
    if not writes_enabled:
        raise HTTPException(403, "Physical writes disabled")
    with lock:
        device = lookup(device_id)
        if not isinstance(device, pywemo.Dimmer):
            raise HTTPException(409, "This switch cannot dim")
        # pyWeMo turns on an off dimmer when setting brightness.
        if readings(device)["state"] != 1:
            raise HTTPException(409, "Turn on the light before adjusting brightness")
        try:
            device.set_brightness(request.level)
        except Exception:
            raise HTTPException(502, "Brightness change unconfirmed") from None
        actual = readings(device)
        if actual.get("brightness") != request.level:
            raise HTTPException(502, "Brightness change unconfirmed")
        return actual


@app.post("/setup/verify", include_in_schema=False)
def verify_setup(request: Request, target: dict[str, str]):
    guard(request)
    if any(ip.startswith("10.22.22.") for ip in pywemo.ssdp.interface_addresses()):
        raise HTTPException(409, "Reconnect to home Wi-Fi before verifying.")
    with lock:
        try:
            found = scan()
        except Exception:
            raise HTTPException(503, "Discovery failed. Check your home Wi-Fi.") from None
        if target.get("id") not in found:
            raise HTTPException(404, "Device not found yet. Check Wi-Fi and retry verification.")
        devices.update(found)
        return [snapshot(d) for d in devices.values()]


def require_control():
    if not writes_enabled:
        raise HTTPException(403, "Physical writes disabled")


@app.get("/routines")
def routines():
    with lock:
        return {"pairs": PAIRS, "lights": list(circuits(devices)), "items": store.items}


@app.put("/routines")
def add_plan(plan: Plan):
    require_control()
    with lock:
        if not plan.actions.keys() <= circuits(devices).keys():
            raise HTTPException(409, "Refresh your lights first")
        return store.add(plan, time.time())


@app.delete("/routines/{key}")
def remove_plan(key: str):
    require_control()
    with lock:
        store.items = [item for item in store.items if item.id != key]
        store.save()
        return {"removed": key}


@app.put("/routines/{key}/run")
def run_scene(key: str):
    require_control()
    with lock:
        for item in store.items:
            if item.id == key and item.kind == "scene":
                return {"failed": apply(devices, item.actions)}
        raise HTTPException(404, "Scene not found")


@app.put("/lights/off")
def all_off(targets: list[str]):
    require_control()
    with lock:
        return {"failed": apply(devices, dict.fromkeys(targets, False))}
