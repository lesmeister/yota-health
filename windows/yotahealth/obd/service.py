"""OBD service: protocol init, supported-PID discovery, live polling, trouble
codes, freeze frame, readiness monitors, VIN and the guided health check.

Ported from the iOS app's OBDService; async to match bleak.
"""
from __future__ import annotations

import asyncio
import time
from typing import Callable, Dict, List, Optional

from . import elm, pids
from ..knowledge.health import DiagCollector


class OBDService:
    def __init__(self, transport) -> None:
        self.transport = transport
        self.protocol_name = ""
        self.is_can = False
        self.supported: set[int] = set()
        self.vin = ""

    # ---- low level --------------------------------------------------------

    async def command(self, cmd: str, timeout: float = 4.0) -> str:
        if self.transport is None or not self.transport.is_connected:
            raise elm.OBDError("Not connected to an OBD adapter.")
        return await self.transport.send(cmd, timeout)

    # ---- init -------------------------------------------------------------

    async def initialize(self, protocol_code: str = "0") -> None:
        """protocol_code '0'=auto, '3'=ISO 9141-2 (typical for 1996-2000 Toyota)."""
        await self.command("ATZ", timeout=6)
        for c in ("ATE0", "ATL0", "ATS0", "ATH0", "ATAT1"):
            await self.command(c)
        await self.command(f"ATSP{protocol_code}")

        # First real request wakes the ECU; slow on ISO 9141 (can take 5-30 s).
        raw = await self.command("0100", timeout=45)
        if elm.response(raw, 0x41, 0x00) is None:
            why = elm.adapter_error(raw) or ("No data" if elm.has_no_data(raw) else "No valid reply")
            raise elm.OBDError(
                f"Adapter is connected, but the vehicle did not answer ({why}). Turn the key to ON "
                "(or start the engine) and try again. If it keeps failing, pick the protocol manually.")

        try:
            dp = await self.command("ATDP")
            ls = elm.lines(dp)
            self.protocol_name = ls[0].replace("AUTO, ", "") if ls else ""
        except Exception:
            pass
        try:
            n = elm.lines(await self.command("ATDPN"))
            digit = (n[0].replace("A", "") if n else "")
            self.is_can = (int(digit) if digit.isdigit() else 0) >= 6
        except Exception:
            pass

    async def load_supported_pids(self) -> None:
        found: set[int] = set()
        base = 0x00
        while True:
            bytes_ = await self.mode01(base, timeout=6)
            if not bytes_ or len(bytes_) < 4:
                break
            for i in range(32):
                if (bytes_[i // 8] >> (7 - (i % 8))) & 1:
                    found.add(base + i + 1)
            if (base + 0x20) not in found or base >= 0x60:
                break
            base += 0x20
        self.supported = found

    # ---- mode 01 ----------------------------------------------------------

    async def mode01(self, pid: int, timeout: float = 4.0) -> Optional[List[int]]:
        raw = await self.command(f"01{pid:02X}", timeout)
        return elm.response(raw, 0x41, pid)

    async def read(self, pid: int) -> Optional[float]:
        d = pids.BY_ID.get(pid)
        if d is None:
            return None
        b = await self.mode01(pid)
        if not b or len(b) < d.nbytes:
            return None
        try:
            return d.decode(b)
        except Exception:
            return None

    async def read_voltage(self) -> Optional[float]:
        try:
            raw = await self.command("ATRV", timeout=3)
        except Exception:
            return None
        cleaned = "".join(ch for ch in raw if ch in "0123456789.")
        try:
            v = float(cleaned)
            return v if v > 0 else None
        except ValueError:
            return None

    # ---- trouble codes ----------------------------------------------------

    async def read_dtcs(self, mode: int) -> List[str]:
        raw = await self.command(f"{mode:02X}", timeout=10)
        codes: List[str] = []
        for line in elm.payload_lines(raw):
            if not line or line[0] != mode + 0x40:
                continue
            b = line[1:]
            if len(b) % 2 == 1:   # CAN replies start with a count byte
                b = b[1:]
            for i in range(0, len(b) - 1, 2):
                c = elm.decode_dtc(b[i], b[i + 1])
                if c and c not in codes:
                    codes.append(c)
        return codes

    async def clear_dtcs(self) -> bool:
        raw = await self.command("04", timeout=10)
        return any(line and line[0] == 0x44 for line in elm.payload_lines(raw))

    # ---- freeze frame -----------------------------------------------------

    async def freeze_frame(self) -> Optional[dict]:
        try:
            raw = await self.command("0202", timeout=8)
        except Exception:
            return None
        data = elm.response(raw, 0x42, 0x02)
        if not data or len(data) < 3:
            return None
        dtc = elm.decode_dtc(data[1], data[2])
        values = []
        for pid in (0x04, 0x05, 0x06, 0x07, 0x0B, 0x0C, 0x0D, 0x0F, 0x11):
            if self.supported and pid not in self.supported:
                continue
            d = pids.BY_ID.get(pid)
            if d is None:
                continue
            try:
                r = await self.command(f"02{pid:02X}00")
            except Exception:
                continue
            b = elm.response(r, 0x42, pid)
            if not b or len(b) < d.nbytes + 1:
                continue
            try:
                values.append({"pid": pid, "name": d.name, "unit": d.unit, "value": d.decode(b[1:])})
            except Exception:
                pass
        return {"dtc": dtc, "values": values}

    # ---- readiness --------------------------------------------------------

    async def readiness(self) -> Optional[dict]:
        b = await self.mode01(0x01)
        if not b or len(b) < 4:
            return None
        a, bb, c, d = b[0], b[1], b[2], b[3]
        mons = [
            {"name": "Misfire", "supported": bool(bb & 0x01), "complete": not (bb & 0x10)},
            {"name": "Fuel system", "supported": bool(bb & 0x02), "complete": not (bb & 0x20)},
            {"name": "Components", "supported": bool(bb & 0x04), "complete": not (bb & 0x40)},
        ]
        names = ["Catalyst", "Heated catalyst", "EVAP system", "Secondary air",
                 "A/C refrigerant", "O2 sensor", "O2 sensor heater", "EGR system"]
        for i, name in enumerate(names):
            mask = 1 << i
            mons.append({"name": name, "supported": bool(c & mask), "complete": not (d & mask)})
        return {"mil_on": bool(a & 0x80), "dtc_count": a & 0x7F,
                "compression": bool(bb & 0x08), "monitors": mons}

    # ---- VIN --------------------------------------------------------------

    async def read_vin(self) -> Optional[str]:
        try:
            raw = await self.command("0902", timeout=8)
        except Exception:
            return None
        chars: List[int] = []
        for line in elm.payload_lines(raw):
            if len(line) >= 3 and line[0] == 0x49 and line[1] == 0x02:
                chars += line[3:]
            elif line and line[0] != 0x49:
                chars += line
        filtered = [x for x in chars if (0x30 <= x <= 0x39) or (0x41 <= x <= 0x5A)]
        s = bytes(filtered).decode("ascii", errors="ignore")
        return s if len(s) == 17 else None

    # ---- guided health-check capture -------------------------------------

    async def run_health_check(self, duration: float, progress: Callable[[float], None]) -> DiagCollector:
        collector = DiagCollector()
        # O2 appears often so switching is sampled frequently.
        wanted = [0x14, 0x0C, 0x15, 0x05, 0x14, 0x04, 0x06, 0x14, 0x07, 0x18, 0x10,
                  0x14, 0x11, 0x0B, 0x19, 0x14, 0x0F, 0x08, 0x09, 0x0E]
        order = wanted if not self.supported else [p for p in wanted if p in self.supported]
        if not order:
            return collector
        start = time.monotonic()
        i = 0
        while time.monotonic() - start < duration:
            pid = order[i % len(order)]
            i += 1
            v = await self.read(pid)
            if v is not None:
                collector.add(pid, v)
            if i % 15 == 0:
                volt = await self.read_voltage()
                if volt is not None:
                    collector.voltage.append(volt)
            progress(min(1.0, (time.monotonic() - start) / duration))
            if not self.transport.is_connected:
                break
        progress(1.0)
        return collector

    # ---- snapshot of a set of PIDs (for live polling) --------------------

    async def read_many(self, pid_list: List[int]) -> Dict[int, float]:
        out: Dict[int, float] = {}
        for pid in pid_list:
            v = await self.read(pid)
            if v is not None:
                out[pid] = v
        return out
