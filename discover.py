"""Read-only LAN inventory."""
import argparse
import socket
import json
import logging
from xml.etree import ElementTree

import pywemo

logging.getLogger("pywemo").setLevel(logging.WARNING)


def scan(host=None):
    if host:
        url = pywemo.setup_url_for_address(host)
        device = pywemo.discovery.device_from_description(url) if url else None
        if not device:
            raise OSError("No supported Wemo at supplied address")
        return {device.udn: device}

    devices = pywemo.discover_devices(timeout=6)
    if not devices:
        # pyWeMo silently skips interfaces on bind/send failures.
        ssdp = pywemo.ssdp
        error = OSError("No IPv4 LAN interface available")
        for address in ssdp.interface_addresses():
            try:
                with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as sock:
                    sock.bind((address, 0))
                    sock.sendto(ssdp.build_ssdp_request(ssdp.ST, ssdp_mx=1),
                                (ssdp.MULTICAST_GROUP, ssdp.MULTICAST_PORT))
                break
            except OSError as exc:
                error = exc
        else:
            raise error
    return {d.udn: d for d in devices}


def readings(d):
    try:
        state = d.get_state(force_update=True)
        if not d.basic_state_params.get("BinaryState", "").isdigit():
            state = None
    except Exception:
        state = None
    result = {"state": state}
    if isinstance(d, pywemo.Dimmer):
        raw = d.basic_state_params.get("brightness") if state is not None else None
        result["brightness"] = d.get_brightness() if raw and raw.isdigit() else None
    return result


def model_number(d):
    # pyWeMo maps modelDescription to model and omits modelNumber.
    try:
        xml = d.session.get(d.session.url).data
        root = ElementTree.fromstring(xml)
        return root.findtext("./{*}device/{*}modelNumber") or None
    except Exception:
        return None


def snapshot(d):
    return {
        "device_class": type(d).__name__,
        "dimmable": isinstance(d, pywemo.Dimmer),
        "long_press": d.supports_long_press(),
        "id": d.udn, "name": d.name, "host": d.host, "port": d.port,
        "manufacturer": d.manufacturer, "model": d.model_name,
        "model_number": model_number(d), "description": d.model, "serial": d.serial_number,
        "firmware": d.firmware_version or None,
        "services": sorted(d.list_services()),
        "switch": isinstance(d, pywemo.Switch), **readings(d),
    }


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("--host", help="Known Wemo LAN address")
    try:
        devices = scan(parser.parse_args().host)
    except OSError as exc:
        raise SystemExit(f"Discovery failed: {exc}") from None
    print(json.dumps([snapshot(d) for d in devices.values()], indent=2))
