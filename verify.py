"""Exercise only discovery and reads on the local server."""
import json
from urllib.parse import quote
from urllib.request import Request, build_opener, ProxyHandler

local = build_opener(ProxyHandler({}))


def fetch(path, method="GET"):
    req = Request("http://127.0.0.1:8000" + path, method=method)
    with local.open(req, timeout=120) as response:
        return json.load(response)


if __name__ == "__main__":
    found = fetch("/discover", "POST")
    inventory = fetch("/devices")
    ids = {d["id"] for d in found}
    if not ids or len(ids) != len(found) or ids != {d["id"] for d in inventory}:
        raise SystemExit("Empty or inconsistent inventory")
    for device in inventory:
        values = fetch("/devices/" + quote(device["id"], safe="") + "/state")
        device.update(values)
    print(json.dumps(inventory, indent=2))
