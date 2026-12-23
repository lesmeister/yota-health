"""Transport abstraction: anything that can send an ELM327 command line and
return the raw text reply. Real adapter (ble.py) and the demo simulator both
implement it.
"""
from __future__ import annotations

import asyncio
import math
from typing import Protocol


class Transport(Protocol):
    @property
    def is_connected(self) -> bool: ...
    async def send(self, command: str, timeout: float = 4.0) -> str: ...
    async def disconnect(self) -> None: ...


class SimulatedTransport:
    """A pretend adapter + truck so every screen works with no hardware.

    Answers real ELM327 commands with realistic OBD-II replies, so the exact
    parsing/decoding code is exercised. Models a warm, slightly lean (+11% LTFT)
    idling 3.4L V6 with a stored P0171 + P0401 until codes are cleared.
    """

    SUPPORTED = [0x04, 0x05, 0x06, 0x07, 0x0B, 0x0C, 0x0D, 0x0E, 0x0F, 0x11, 0x14, 0x15, 0x1C]

    def __init__(self) -> None:
        self._connected = True
        self._t0 = asyncio.get_event_loop().time()
        self._cleared = False

    @property
    def is_connected(self) -> bool:
        return self._connected

    async def disconnect(self) -> None:
        self._connected = False

    async def send(self, command: str, timeout: float = 4.0) -> str:
        await asyncio.sleep(0.05)
        if not self._connected:
            raise ConnectionError("not connected")
        cmd = command.upper().replace(" ", "")
        t = asyncio.get_event_loop().time() - self._t0

        fixed = {
            "ATZ": "\r\rELM327 v1.5 (demo)\r\r",
            "ATE0": "OK\r\r", "ATL0": "OK\r\r", "ATS0": "OK\r\r", "ATH0": "OK\r\r", "ATAT1": "OK\r\r",
            "ATSP0": "OK\r\r", "ATSP3": "OK\r\r",
            "ATDP": "ISO 9141-2\r\r", "ATDPN": "A3\r\r",
            "0A": "NO DATA\r\r",
        }
        if cmd in fixed:
            return fixed[cmd]
        if cmd == "ATRV":
            return f"{13.9 + 0.1 * math.sin(t):.1f}V\r\r"
        if cmd == "04":
            self._cleared = True
            return "44\r\r"
        if cmd == "03":
            return "43 00 00 00 00 00 00\r\r" if self._cleared else "43 01 71 04 01 00 00\r\r"
        if cmd == "07":
            return "47 00 00 00 00 00 00\r\r" if self._cleared else "47 03 00 00 00 00 00\r\r"
        if cmd == "0100":
            return "41 00 BE 3E B8 10\r\r"
        if cmd == "0101":
            return "41 01 00 07 65 04\r\r" if self._cleared else "41 01 82 07 65 04\r\r"
        if cmd == "0202":
            return "NO DATA\r\r" if self._cleared else "42 02 00 01 71\r\r"
        if cmd == "0902":
            return ("49 02 01 00 00 00 4A\r\r49 02 02 54 34 44 45\r\r49 02 03 4D 4F 30 30\r\r"
                    "49 02 04 30 30 30 30\r\r49 02 05 30 30 30 30\r\r")

        # Supported-PID bitmasks (01 00 / 01 20 ...)
        if len(cmd) == 4 and cmd.startswith("01"):
            try:
                pid = int(cmd[2:], 16)
            except ValueError:
                return "NO DATA\r\r"
            if pid % 0x20 == 0:
                mask = 0
                for p in self.SUPPORTED:
                    if pid < p <= pid + 0x20:
                        mask |= 1 << (32 - (p - pid))
                bb = [(mask >> 24) & 0xFF, (mask >> 16) & 0xFF, (mask >> 8) & 0xFF, mask & 0xFF]
                return f"41 {pid:02X} " + " ".join(f"{x:02X}" for x in bb) + "\r\r"
            data = self._value(pid, t)
            if data is None:
                return "NO DATA\r\r"
            return f"41 {pid:02X} " + " ".join(f"{x:02X}" for x in data) + "\r\r"

        if len(cmd) == 6 and cmd.startswith("02"):
            if self._cleared:
                return "NO DATA\r\r"
            try:
                pid = int(cmd[2:4], 16)
            except ValueError:
                return "NO DATA\r\r"
            data = self._value(pid, 5)
            if data is None:
                return "NO DATA\r\r"
            return f"42 {pid:02X} 00 " + " ".join(f"{x:02X}" for x in data) + "\r\r"

        return "OK\r\r"

    @staticmethod
    def _clamp(v: float) -> int:
        return max(0, min(255, round(v)))

    def _value(self, pid: int, t: float):
        c = self._clamp
        if pid == 0x04:
            return [c((24 + 3 * math.sin(t * 0.7)) * 255 / 100)]
        if pid == 0x05:
            return [c(90 + 40)]
        if pid == 0x06:
            return [c((4 * math.sin(t * 1.9) + 100) * 128 / 100)]
        if pid == 0x07:
            return [c((11 + 100) * 128 / 100)]
        if pid == 0x0B:
            return [c(33 + 2 * math.sin(t))]
        if pid == 0x0C:
            raw = int((760 + 22 * math.sin(t * 1.3) + 9 * math.sin(t * 4.1)) * 4)
            return [(raw >> 8) & 0xFF, raw & 0xFF]
        if pid == 0x0D:
            return [0]
        if pid == 0x0E:
            return [c((11 + 64) * 2)]
        if pid == 0x0F:
            return [c(38 + 40)]
        if pid == 0x11:
            return [c(14 * 255 / 100)]
        if pid == 0x14:
            return [c((0.45 + 0.38 * math.sin(t * 5.3)) * 200), 0xFF]
        if pid == 0x15:
            return [c((0.68 + 0.04 * math.sin(t * 0.9)) * 200), 0xFF]
        if pid == 0x1C:
            return [0x01]
        return None
