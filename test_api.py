from unittest.mock import Mock

import pytest
from fastapi.testclient import TestClient

import api

client = TestClient(api.app)


@pytest.fixture
def switch(monkeypatch):
    d = Mock(spec=api.pywemo.Switch)
    for key in ("udn", "name", "host", "manufacturer", "model_name",
                "model", "serial_number", "firmware_version"):
        setattr(d, key, key)
    d.supports_long_press.return_value = True
    d.port = 49153
    d.list_services.return_value = ["basicevent"]
    d.basic_state_params = {"BinaryState": "1"}
    d.get_state.return_value = 1
    monkeypatch.setattr(api, "devices", {})
    monkeypatch.setattr(api, "scan", Mock(return_value={"udn": d}))
    monkeypatch.setattr(api, "writes_enabled", False)
    return d


path = "/devices/udn/state"


def test_inventory(switch):
    assert client.get(path).status_code == 404
    found = client.post("/discover").json()
    assert found[0]["firmware"] == "firmware_version"
    assert client.get("/devices").json() == found
    assert client.get(path).json() == {"state": 1}
    switch.get_state.assert_called_with(force_update=True)
    switch.set_state.assert_not_called()


def test_failure(switch):
    client.post("/discover")
    api.scan.side_effect = OSError("unreachable")
    assert client.post("/discover").status_code == 503
    switch.get_state.side_effect = TimeoutError
    assert client.get(path).json() == {"state": None}


def test_protection(switch, monkeypatch):
    client.post("/discover")
    assert client.put(path, json={"on": True}).status_code == 403
    monkeypatch.setattr(api, "writes_enabled", True)
    assert client.put(path, json={"on": "yes"}).status_code == 422
    switch.set_state.assert_not_called()
    assert client.put(path, json={"on": True}).json() == {"state": 1}
    switch.set_state.assert_called_once_with(1)
    assert client.put(path, json={"on": False}).status_code == 502


def test_offline_docs():
    assert "https://" not in client.get("/docs").text
    for asset in ("swagger-ui-bundle.js", "swagger-ui.css", "favicon-32x32.png"):
        assert client.get("/swagger/" + asset).status_code == 200


def test_blocked_multicast(monkeypatch):
    import discover
    from unittest.mock import MagicMock

    monkeypatch.setattr(discover.pywemo, "discover_devices", lambda **kw: [])
    monkeypatch.setattr(discover.pywemo.ssdp, "interface_addresses", lambda: ["192.0.2.1"])
    sock = MagicMock()
    monkeypatch.setattr(discover.socket, "socket", sock)
    send = sock.return_value.__enter__.return_value.sendto
    send.side_effect = OSError(65, "No route to host")
    with pytest.raises(OSError, match="No route"):
        discover.scan()
    send.side_effect = None
    assert discover.scan() == {}


def test_direct_lookup(monkeypatch, switch):
    import discover

    url = "http://192.0.2.1:49153/setup.xml"
    monkeypatch.setattr(discover.pywemo, "setup_url_for_address", lambda host: url)
    fetch = Mock(return_value=switch)
    monkeypatch.setattr(discover.pywemo.discovery, "device_from_description", fetch)
    assert discover.scan("192.0.2.1") == {"udn": switch}
    fetch.assert_called_once_with(url)


def test_dimmer_and_duplicate_names(switch):
    d = Mock(spec=api.pywemo.DimmerV2)
    d.__dict__.update({key: getattr(switch, key) for key in
                       ("name", "host", "port", "manufacturer", "model_name",
                        "model", "serial_number", "firmware_version")})
    d.udn = "uuid:second"
    d.session = Mock()
    d.session.get.return_value.data = b'<root xmlns="urn:test"><device><modelNumber>42</modelNumber></device></root>'
    d.get_state.return_value = 0
    d.basic_state_params = {"BinaryState": "0", "brightness": "53"}
    d.get_brightness.return_value = 53
    d.supports_long_press.return_value = False
    d.list_services.return_value = ["basicevent"]
    api.scan.return_value[d.udn] = d
    records = client.post("/discover").json()
    assert len(records) == 2 and records[1]["model_number"] == "42"
    url = "/devices/uuid:second/state"
    assert client.get(url).json() == {"state": 0, "brightness": 53}
    del d.basic_state_params["brightness"]
    assert client.get(url).json()["brightness"] is None
    d.set_state.assert_not_called()


def test_dashboard_and_dimming(switch, monkeypatch):
    assert client.get("/").status_code == 200
    assert client.get("/status").json() == {"writes_enabled": False, "count": 0}
    d = Mock(spec=api.pywemo.Dimmer)
    api.devices["dim"] = d
    url = "/devices/dim/brightness"
    body = {"level": 60}
    assert client.put(url, json=body).status_code == 403
    monkeypatch.setattr(api, "writes_enabled", True)
    for level in (0, 101, True):
        assert client.put(url, json={"level": level}).status_code == 422
    d.basic_state_params = {"BinaryState": "0", "brightness": "40"}
    d.get_state.return_value = 0
    d.get_brightness.return_value = 40
    assert client.put(url, json=body).status_code == 409
    d.set_brightness.assert_not_called()
    d.basic_state_params["BinaryState"] = "1"
    d.get_state.return_value = 1
    d.get_brightness.side_effect = [40, 60]
    assert client.put(url, json=body).json() == {"state": 1, "brightness": 60}
    d.set_brightness.assert_called_once_with(60)
