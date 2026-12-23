"""Local JSON persistence: vehicle profiles, service records, scan history, settings.

Stored in the per-user app data folder so it survives app updates:
  Windows:  %APPDATA%\\YotaHealth\\data.json
  other:    ~/.yotahealth/data.json
"""
from __future__ import annotations

import json
import os
import threading
import uuid
from datetime import datetime
from typing import Any, Dict, List


def _data_dir() -> str:
    base = os.environ.get("APPDATA")
    if base:
        d = os.path.join(base, "YotaHealth")
    else:
        d = os.path.join(os.path.expanduser("~"), ".yotahealth")
    os.makedirs(d, exist_ok=True)
    return d


class Store:
    def __init__(self) -> None:
        self._path = os.path.join(_data_dir(), "data.json")
        self._lock = threading.Lock()
        self._data = self._load()

    def _load(self) -> Dict[str, Any]:
        try:
            with open(self._path, "r", encoding="utf-8") as f:
                data = json.load(f)
            if isinstance(data, dict) and data.get("vehicles"):
                data.setdefault("records", [])
                data.setdefault("scans", [])
                data.setdefault("settings", {})
                return data
        except Exception:
            pass
        return self._defaults()

    @staticmethod
    def _defaults() -> Dict[str, Any]:
        tacoma = {"id": str(uuid.uuid4()), "nickname": "Tacoma", "year": 1996,
                  "model": "Tacoma", "engine": "3rz", "odometer": 0, "vin": ""}
        runner = {"id": str(uuid.uuid4()), "nickname": "4Runner", "year": 2000,
                  "model": "4Runner", "engine": "5vz", "odometer": 0, "vin": ""}
        return {"vehicles": [tacoma, runner], "records": [], "scans": [],
                "active_id": tacoma["id"],
                "settings": {"units": "imperial", "protocol": "0",
                             "ai_api_key": "", "ai_model": "claude-sonnet-4-5",
                             "ai_tool": "web_search_20250305"}}

    def _save(self) -> None:
        tmp = self._path + ".tmp"
        with open(tmp, "w", encoding="utf-8") as f:
            json.dump(self._data, f, indent=2)
        os.replace(tmp, self._path)

    # ---- accessors --------------------------------------------------------

    def snapshot(self) -> Dict[str, Any]:
        """A copy safe to send to the UI, with the API key masked."""
        with self._lock:
            data = json.loads(json.dumps(self._data))
        s = data.get("settings", {})
        s["ai_api_key_set"] = bool(s.get("ai_api_key"))
        s.pop("ai_api_key", None)   # never send the key back to the browser
        return data

    def settings(self) -> Dict[str, Any]:
        with self._lock:
            return dict(self._data.get("settings", {}))

    def active_vehicle(self) -> Dict[str, Any]:
        with self._lock:
            vs = self._data["vehicles"]
            aid = self._data.get("active_id")
            for v in vs:
                if v["id"] == aid:
                    return dict(v)
            return dict(vs[0]) if vs else {}

    def set_active(self, vehicle_id: str) -> None:
        with self._lock:
            if any(v["id"] == vehicle_id for v in self._data["vehicles"]):
                self._data["active_id"] = vehicle_id
                self._save()

    def add_vehicle(self) -> str:
        new = {"id": str(uuid.uuid4()), "nickname": "New vehicle", "year": 2000,
               "model": "", "engine": "3rz", "odometer": 0, "vin": ""}
        with self._lock:
            self._data["vehicles"].append(new)
            self._data["active_id"] = new["id"]
            self._save()
        return new["id"]

    def remove_vehicle(self, vehicle_id: str) -> None:
        with self._lock:
            vs = self._data["vehicles"]
            if len(vs) <= 1:
                return  # keep at least one vehicle
            self._data["vehicles"] = [v for v in vs if v["id"] != vehicle_id]
            self._data["records"] = [r for r in self._data["records"] if r["vehicle_id"] != vehicle_id]
            self._data["scans"] = [s for s in self._data["scans"] if s["vehicle_id"] != vehicle_id]
            if self._data.get("active_id") == vehicle_id:
                self._data["active_id"] = self._data["vehicles"][0]["id"]
            self._save()

    def update_vehicle(self, vehicle_id: str, fields: Dict[str, Any]) -> None:
        allowed = {"nickname", "year", "model", "engine", "odometer", "vin"}
        with self._lock:
            for v in self._data["vehicles"]:
                if v["id"] == vehicle_id:
                    for k, val in fields.items():
                        if k in allowed:
                            v[k] = val
                    self._save()
                    return

    def add_record(self, vehicle_id: str, item_id: str, odometer: int, note: str = "") -> None:
        with self._lock:
            self._data["records"].append({
                "id": str(uuid.uuid4()), "vehicle_id": vehicle_id, "item_id": item_id,
                "date": datetime.now().isoformat(), "odometer": odometer, "note": note})
            self._save()

    def records_for(self, vehicle_id: str) -> List[Dict[str, Any]]:
        with self._lock:
            return [dict(r) for r in self._data["records"] if r["vehicle_id"] == vehicle_id]

    def add_scan(self, vehicle_id: str, stored: List[str], pending: List[str]) -> None:
        with self._lock:
            self._data["scans"].append({
                "id": str(uuid.uuid4()), "vehicle_id": vehicle_id,
                "date": datetime.now().isoformat(), "stored": stored, "pending": pending})
            self._data["scans"] = self._data["scans"][-100:]
            self._save()

    def scans_for(self, vehicle_id: str) -> List[Dict[str, Any]]:
        with self._lock:
            out = [dict(s) for s in self._data["scans"] if s["vehicle_id"] == vehicle_id]
        out.sort(key=lambda s: s["date"], reverse=True)
        return out[:10]

    def update_settings(self, fields: Dict[str, Any]) -> None:
        allowed = {"units", "protocol", "ai_api_key", "ai_model", "ai_tool"}
        with self._lock:
            s = self._data.setdefault("settings", {})
            for k, val in fields.items():
                if k in allowed:
                    # An empty api key means "leave unchanged" unless explicitly clearing.
                    if k == "ai_api_key" and val == "":
                        continue
                    s[k] = val
            self._save()

    def clear_api_key(self) -> None:
        with self._lock:
            self._data.setdefault("settings", {})["ai_api_key"] = ""
            self._save()
