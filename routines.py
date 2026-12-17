"""Local, single-worker lighting routines. Call store methods under the API lock."""
from datetime import datetime
from pathlib import Path
from typing import Literal
from uuid import uuid4

import pywemo
from pydantic import BaseModel, Field, StrictBool, TypeAdapter, model_validator

from discover import readings

class Pair(BaseModel):
    name: str = Field(min_length=1, max_length=48)
    ids: tuple[str, str]


def load_pairs(path):
    if not path.exists():
        return []
    pairs = TypeAdapter(list[Pair]).validate_json(path.read_bytes())
    ids = [uid for pair in pairs for uid in pair.ids]
    if len(set(ids)) != len(ids) or any(not uid.startswith("uuid:") for uid in ids):
        raise ValueError("Each switch UDN must occur exactly once in pairs.local.json")
    return [pair.model_dump(mode="json") for pair in pairs]


PAIRS = load_pairs(Path(__file__).with_name("pairs.local.json"))


def circuits(devices):
    remaining = {key: d for key, d in devices.items()
                 if isinstance(d, (pywemo.LightSwitch, pywemo.Dimmer))}
    groups = {}
    for pair in PAIRS:
        members = [remaining.pop(key) for key in pair["ids"] if key in remaining]
        if members:
            groups[pair["ids"][0]] = members
    groups.update({key: [d] for key, d in remaining.items()})
    return groups


def apply(devices, actions):
    groups = circuits(devices)
    failed = []
    for key, on in actions.items():
        try:
            members = groups.get(key, [])
            usable = [(d, readings(d)["state"]) for d in members]
            usable = [(d, state) for d, state in usable if state in (0, 1)]
            if len({state for _, state in usable}) != 1:
                failed.append(key)
                continue
            target, state = usable[0]
            if state != on:
                target.set_state(int(on))
                if any(readings(d)["state"] != on for d, _ in usable):
                    failed.append(key)
        except Exception:
            failed.append(key)
    return failed


class Plan(BaseModel):
    name: str = Field(min_length=1, max_length=48, pattern=r"\S")
    kind: Literal["scene", "daily", "timer"]
    actions: dict[str, StrictBool] = Field(min_length=1, max_length=100)
    time: str | None = Field(None, pattern=r"^(?:[01]\d|2[0-3]):[0-5]\d$")
    minutes: int | None = Field(None, strict=True, ge=1, le=1440)

    @model_validator(mode="after")
    def validate_when(self):
        if (self.kind == "daily") != (self.time is not None) or (self.kind == "timer") != (self.minutes is not None):
            raise ValueError("Check schedule or timer")
        return self


class Saved(Plan):
    id: str
    due: float | None = None
    last: str = ""
    result: str = ""


class Store:
    def __init__(self, path: Path):
        self.path = path
        self.items = TypeAdapter(list[Saved]).validate_json(path.read_bytes()) if path.exists() else []

    def save(self):
        tmp = self.path.with_suffix(".tmp")
        tmp.write_bytes(TypeAdapter(list[Saved]).dump_json(self.items))
        tmp.replace(self.path)

    def add(self, plan, now):
        due = now + 60 * plan.minutes if plan.minutes else None
        item = Saved(**plan.model_dump(), id=uuid4().hex, due=due)
        if item.time == datetime.fromtimestamp(now).strftime("%H:%M"):
            item.last = datetime.fromtimestamp(now).date().isoformat()
        self.items.append(item)
        self.save()
        return item

    def tick(self, now, execute):
        local = datetime.fromtimestamp(now)
        today = local.date().isoformat()
        for item in self.items:
            if item.kind == "daily":
                if item.time != local.strftime("%H:%M") or item.last == today:
                    continue
            elif item.kind == "timer":
                if item.last or now < item.due:
                    continue
            else:
                continue
            item.last = today
            item.result = "Unconfirmed"
            self.save()  # Claim before dispatch to avoid a repeat after restart.
            if item.due and now - item.due >= 60:
                item.result = "Missed"
            else:
                try:
                    failed = execute(item.actions)
                    item.result = f"{len(failed)} unconfirmed" if failed else "Completed"
                except Exception:
                    item.result = "Unconfirmed"
            self.save()
