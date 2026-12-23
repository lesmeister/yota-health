"""BLE transport for a Veepeak OBDCheck BLE (and similar ELM327 BLE adapters).

Uses bleak, which talks to Windows Bluetooth through WinRT. The Veepeak BLE
adapters expose a serial-style GATT service (commonly FFF0 with FFF1 notify /
FFF2 write; some firmwares use FFE0/FFE1). This class discovers whichever
notify + write characteristics the device offers and frames ELM replies on the
'>' prompt.
"""
from __future__ import annotations

import asyncio
from typing import List, Optional

try:
    from bleak import BleakClient, BleakScanner
    from bleak.backends.characteristic import BleakGATTCharacteristic
    _HAVE_BLEAK = True
except Exception:  # bleak missing (e.g. during pure-logic testing)
    _HAVE_BLEAK = False

# Characteristic/service UUIDs seen on these adapters.
FFF0 = "0000fff0-0000-1000-8000-00805f9b34fb"
FFF1 = "0000fff1-0000-1000-8000-00805f9b34fb"
FFF2 = "0000fff2-0000-1000-8000-00805f9b34fb"
FFE0 = "0000ffe0-0000-1000-8000-00805f9b34fb"
FFE1 = "0000ffe1-0000-1000-8000-00805f9b34fb"

_SKIP_SERVICES = {
    "00001800-0000-1000-8000-00805f9b34fb",
    "00001801-0000-1000-8000-00805f9b34fb",
    "0000180a-0000-1000-8000-00805f9b34fb",
    "0000180f-0000-1000-8000-00805f9b34fb",
}

_NAME_HINTS = ("OBD", "VEEPEAK", "ELM", "VLINK", "V-LINK", "IOS-VLINK", "VIECAR")


async def scan(timeout: float = 8.0) -> List[dict]:
    """Return discovered devices as [{address, name, rssi, likely_obd}], OBD-looking first."""
    if not _HAVE_BLEAK:
        raise RuntimeError("Bluetooth support (bleak) is not installed.")
    found = await BleakScanner.discover(timeout=timeout, return_adv=True)
    devices = []
    for address, (dev, adv) in found.items():
        name = (dev.name or (adv.local_name if adv else None) or "").strip()
        if not name:
            continue
        rssi = adv.rssi if adv and adv.rssi is not None else -127
        likely = any(h in name.upper() for h in _NAME_HINTS)
        devices.append({"address": address, "name": name, "rssi": rssi, "likely_obd": likely})
    devices.sort(key=lambda d: (0 if d["likely_obd"] else 1, -d["rssi"]))
    return devices


class BLETransport:
    """One connected adapter. Create via BLETransport.connect(address)."""

    def __init__(self, client: "BleakClient", write_uuid: str, notify_uuid: str,
                 write_no_response: bool) -> None:
        self._client = client
        self._write = write_uuid
        self._notify = notify_uuid
        self._write_no_response = write_no_response
        self._buffer = bytearray()
        self._prompt = asyncio.Event()
        self._lock = asyncio.Lock()

    @classmethod
    async def connect(cls, address: str, timeout: float = 20.0) -> "BLETransport":
        if not _HAVE_BLEAK:
            raise RuntimeError("Bluetooth support (bleak) is not installed.")
        client = BleakClient(address, timeout=timeout)
        await client.connect()
        try:
            write_uuid, notify_uuid, no_resp = cls._choose(client)
            self = cls(client, write_uuid, notify_uuid, no_resp)
            await client.start_notify(notify_uuid, self._on_notify)
            return self
        except Exception:
            await client.disconnect()
            raise

    @staticmethod
    def _choose(client: "BleakClient"):
        notify = write = None
        no_resp = False
        # Prefer the known serial pairs, then fall back to any suitable characteristic.
        prefer_notify = [FFF1, FFE1]
        prefer_write = [FFF2, FFE1]
        chars = []
        for service in client.services:
            if service.uuid.lower() in _SKIP_SERVICES:
                continue
            for ch in service.characteristics:
                chars.append(ch)

        def can_notify(ch) -> bool:
            return "notify" in ch.properties or "indicate" in ch.properties

        def can_write(ch) -> bool:
            return "write" in ch.properties or "write-without-response" in ch.properties

        for want in prefer_notify:
            for ch in chars:
                if ch.uuid.lower() == want and can_notify(ch):
                    notify = ch
                    break
            if notify:
                break
        if notify is None:
            notify = next((ch for ch in chars if can_notify(ch)), None)

        for want in prefer_write:
            for ch in chars:
                if ch.uuid.lower() == want and can_write(ch):
                    write = ch
                    break
            if write:
                break
        if write is None:
            write = next((ch for ch in chars if can_write(ch)), None)

        if notify is None or write is None:
            raise RuntimeError("This device doesn't expose a serial (notify + write) characteristic.")
        no_resp = "write-without-response" in write.properties and "write" not in write.properties
        return write.uuid, notify.uuid, no_resp

    @property
    def is_connected(self) -> bool:
        try:
            return bool(self._client.is_connected)
        except Exception:
            return False

    def _on_notify(self, _char, data: bytearray) -> None:
        self._buffer.extend(data)
        if b">" in self._buffer:
            self._prompt.set()

    async def send(self, command: str, timeout: float = 4.0) -> str:
        if not self.is_connected:
            raise ConnectionError("not connected")
        async with self._lock:
            self._buffer.clear()
            self._prompt.clear()
            payload = (command + "\r").encode("ascii")
            # Write in <=20 byte chunks for compatibility with small MTUs.
            for i in range(0, len(payload), 20):
                await self._client.write_gatt_char(
                    self._write, payload[i:i + 20], response=not self._write_no_response)
            try:
                await asyncio.wait_for(self._prompt.wait(), timeout=timeout)
            except asyncio.TimeoutError:
                # Return whatever arrived; the parser treats incomplete data as no-data.
                pass
            text = self._buffer.decode("ascii", errors="ignore").replace(">", "")
            return text

    async def disconnect(self) -> None:
        try:
            await self._client.stop_notify(self._notify)
        except Exception:
            pass
        try:
            await self._client.disconnect()
        except Exception:
            pass
