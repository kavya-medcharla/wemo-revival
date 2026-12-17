from datetime import datetime
from unittest.mock import Mock

import pywemo
import pytest
from fastapi.testclient import TestClient

import api
import routines
from routines import Plan, Store

PAIRS = [{"name":"Sample", "ids":["uuid:demo-a", "uuid:demo-b"]}]

client = TestClient(api.app)


@pytest.fixture
def pair(tmp_path, monkeypatch):
    monkeypatch.setattr(routines, "PAIRS", PAIRS)
    monkeypatch.setattr(api, "PAIRS", PAIRS)
    dev = {}
    for uid in PAIRS[0]["ids"]:
        d = Mock(spec=pywemo.LightSwitch)
        d.basic_state_params = {"BinaryState": "1"}
        d.get_state.return_value = 1
        d.set_state.side_effect = lambda state, device=d: setattr(device.get_state, "return_value", state)
        dev[uid] = d
    dev["plug"] = Mock(spec=pywemo.Switch)
    monkeypatch.setattr(api, "devices", dev)
    monkeypatch.setattr(api, "store", Store(tmp_path / "plans.json"))
    monkeypatch.setattr(api, "writes_enabled", True)
    return list(dev.values())


def test_off(pair):
    a,b,plug = pair
    uid = PAIRS[0]["ids"][0]
    assert client.get("/routines").json()["lights"] == [uid]
    assert client.put("/lights/off", json=[uid, "plug"]).json()["failed"] == [uid, "plug"]
    a.set_state.assert_called_once_with(0)
    b.set_state.assert_not_called()
    plug.set_state.assert_not_called()
    assert client.put("/lights/off", json=[uid]).json()["failed"] == [uid]
    a.set_state.assert_called_once()


def test_scene(pair, monkeypatch):
    a,b,_ = pair
    uid = PAIRS[0]["ids"][0]
    body = dict(kind="scene", name="Bedtime", actions={uid: False})
    item = client.put("/routines", json=body).json()
    a.set_state.assert_not_called()
    b.get_state.side_effect = [1,0]
    path = "/routines/" + item["id"]
    assert client.put(path+"/run").json() == {"failed":[]}
    assert client.delete(path).is_success
    assert client.put(path+"/run").status_code == 404
    monkeypatch.setattr(api, "writes_enabled", False)
    assert client.put("/routines", json=body).status_code == 403
    assert client.put("/lights/off", json=[uid]).status_code == 403


def test_clock(tmp_path):
    store = Store(tmp_path / "plans.json")
    now = datetime(2026, 12, 10, 10, 0).timestamp()
    execute = Mock(return_value=[])
    for values in [dict(kind="daily", time="10:01"), dict(kind="timer", minutes=1),
                   dict(kind="timer", minutes=2)]:
        store.add(Plan(name="test", actions={"x":True}, **values), now)
    store.tick(now, execute)
    execute.assert_not_called()
    store.tick(now+60, execute)
    store = Store(store.path)
    store.tick(now+65, execute)
    assert execute.call_count == 2
    store.tick(now+86460, execute)
    assert execute.call_count == 3
    assert store.items[-1].result == "Missed"


def test_local_pair_config(tmp_path):
    import json
    path = tmp_path / "pairs.local.json"
    assert routines.load_pairs(path) == []
    path.write_text(json.dumps(PAIRS))
    assert routines.load_pairs(path) == PAIRS
    path.write_text(json.dumps(PAIRS * 2))
    with pytest.raises(ValueError):
        routines.load_pairs(path)
