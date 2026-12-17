from unittest.mock import Mock

import pytest
from fastapi.testclient import TestClient

import api
import provision as p

origin = "http://127.0.0.1:8000"
client = TestClient(api.app, base_url=origin, headers={"Origin": origin})


@pytest.fixture
def spare(monkeypatch):
    d = Mock(host=p.gateway, serial_number="ABC123", udn="uuid:spare", model_name="Plug")
    d.get_service.return_value.GetApList.return_value = {
        "ApList": "3\nHome|1|80|WPA2PSK/AES,\nOpen|1|80|OPEN/NONE,\nOther|6|90|Unknown,"
    }
    monkeypatch.setattr(p, "enabled", True)
    monkeypatch.setattr(p, "pending", None)
    monkeypatch.setattr(p.pywemo.ssdp, "interface_addresses", lambda: ["10.22.22.5"])
    monkeypatch.setattr(p, "scan", lambda host: {d.udn: d})
    monkeypatch.setattr(api, "devices", {})
    return d


def credentials():
    found = client.post("/setup/find").json()
    assert found["networks"] == ["Home"]
    return dict(token=found["token"], serial="ABC123", ssid="Home", password="fake-only")


def test_setup_and_verify(spare, monkeypatch):
    data = credentials()
    assert client.post("/setup/join", json=data).json() == {"confirmed": True}
    assert client.post("/setup/join", json=data).status_code == 409
    spare.setup.assert_called_once_with(ssid="Home", password="fake-only", connection_attempts=1)
    spare.reset.assert_not_called()
    url = "/setup/verify"
    assert client.post(url, json={"id": spare.udn}).status_code == 409
    monkeypatch.setattr(p.pywemo.ssdp, "interface_addresses", lambda: ["192.168.1.3"])
    monkeypatch.setattr(api, "scan", lambda: {spare.udn: spare})
    monkeypatch.setattr(api, "snapshot", lambda d: {"id": d.udn})
    assert client.post(url, json={"id": "wrong"}).status_code == 404
    assert client.post(url, json={"id": spare.udn}).json() == [{"id": spare.udn}]


def test_guards(spare, monkeypatch):
    assert client.post("/setup/find", headers={"Origin": "http://example.org"}).status_code == 403
    data = credentials()
    for changes in [{"ssid": "Open"}, {"serial": "OTHER"}, {"token": "wrong"}]:
        assert client.post("/setup/join", json=data | changes).status_code == 409
    spare.udn = "changed"
    assert client.post("/setup/join", json=data).status_code == 409
    monkeypatch.setattr(p, "enabled", False)
    assert client.post("/setup/find").status_code == 403
    assert client.post("/setup/join", json=data).status_code == 403
    spare.setup.assert_not_called()


def test_no_echo(spare, caplog):
    data = credentials()
    spare.setup.side_effect = ValueError(data["password"])
    for body in [{"password": data["password"]}, data]:
        result = client.post("/setup/join", json=body)
        assert data["password"] not in result.text + caplog.text
    assert result.json() == {"confirmed": False}
