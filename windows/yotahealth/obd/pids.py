"""OBD-II Mode 01 parameter catalog and unit handling.

Ported from the iOS app's PIDs. Each PID carries a decode function that
turns raw data bytes into an engineering value in SI-ish base units.
"""
from __future__ import annotations

from dataclasses import dataclass
from typing import Callable, Dict, List


@dataclass(frozen=True)
class PIDDef:
    id: int
    name: str
    short: str
    unit: str          # SI-ish base unit
    nbytes: int
    vmin: float
    vmax: float
    decode: Callable[[List[int]], float]


ALL: List[PIDDef] = [
    PIDDef(0x04, "Calculated Engine Load", "Load", "%", 1, 0, 100, lambda b: b[0] * 100 / 255),
    PIDDef(0x05, "Coolant Temperature", "Coolant", "°C", 1, -40, 130, lambda b: b[0] - 40),
    PIDDef(0x06, "Short Term Fuel Trim (Bank 1)", "STFT B1", "%", 1, -25, 25, lambda b: b[0] * 100 / 128 - 100),
    PIDDef(0x07, "Long Term Fuel Trim (Bank 1)", "LTFT B1", "%", 1, -25, 25, lambda b: b[0] * 100 / 128 - 100),
    PIDDef(0x08, "Short Term Fuel Trim (Bank 2)", "STFT B2", "%", 1, -25, 25, lambda b: b[0] * 100 / 128 - 100),
    PIDDef(0x09, "Long Term Fuel Trim (Bank 2)", "LTFT B2", "%", 1, -25, 25, lambda b: b[0] * 100 / 128 - 100),
    PIDDef(0x0A, "Fuel Pressure (gauge)", "Fuel P", "kPa", 1, 0, 765, lambda b: b[0] * 3),
    PIDDef(0x0B, "Intake Manifold Pressure", "MAP", "kPa", 1, 0, 105, lambda b: float(b[0])),
    PIDDef(0x0C, "Engine RPM", "RPM", "rpm", 2, 0, 7000, lambda b: (b[0] * 256 + b[1]) / 4),
    PIDDef(0x0D, "Vehicle Speed", "Speed", "km/h", 1, 0, 200, lambda b: float(b[0])),
    PIDDef(0x0E, "Ignition Timing Advance", "Timing", "°", 1, -20, 60, lambda b: b[0] / 2 - 64),
    PIDDef(0x0F, "Intake Air Temperature", "IAT", "°C", 1, -40, 100, lambda b: b[0] - 40),
    PIDDef(0x10, "Mass Air Flow", "MAF", "g/s", 2, 0, 50, lambda b: (b[0] * 256 + b[1]) / 100),
    PIDDef(0x11, "Throttle Position", "Throttle", "%", 1, 0, 100, lambda b: b[0] * 100 / 255),
    PIDDef(0x14, "O2 Sensor B1S1 (upstream)", "O2 B1S1", "V", 1, 0, 1.0, lambda b: b[0] / 200),
    PIDDef(0x15, "O2 Sensor B1S2 (downstream)", "O2 B1S2", "V", 1, 0, 1.0, lambda b: b[0] / 200),
    PIDDef(0x18, "O2 Sensor B2S1 (upstream)", "O2 B2S1", "V", 1, 0, 1.0, lambda b: b[0] / 200),
    PIDDef(0x19, "O2 Sensor B2S2 (downstream)", "O2 B2S2", "V", 1, 0, 1.0, lambda b: b[0] / 200),
    PIDDef(0x1F, "Run Time Since Start", "Run time", "s", 2, 0, 3600, lambda b: float(b[0] * 256 + b[1])),
    PIDDef(0x21, "Distance With MIL On", "MIL dist", "km", 2, 0, 1000, lambda b: float(b[0] * 256 + b[1])),
    PIDDef(0x2F, "Fuel Level", "Fuel", "%", 1, 0, 100, lambda b: b[0] * 100 / 255),
    PIDDef(0x33, "Barometric Pressure", "Baro", "kPa", 1, 60, 105, lambda b: float(b[0])),
    PIDDef(0x42, "Control Module Voltage", "ECU V", "V", 2, 8, 16, lambda b: (b[0] * 256 + b[1]) / 1000),
    PIDDef(0x43, "Absolute Load Value", "Abs load", "%", 2, 0, 100, lambda b: (b[0] * 256 + b[1]) * 100 / 255),
    PIDDef(0x46, "Ambient Air Temperature", "Ambient", "°C", 1, -40, 50, lambda b: b[0] - 40),
    PIDDef(0x5C, "Engine Oil Temperature", "Oil temp", "°C", 1, -40, 150, lambda b: b[0] - 40),
]

BY_ID: Dict[int, PIDDef] = {p.id: p for p in ALL}

DEFAULT_LIVE: List[int] = [0x0C, 0x0D, 0x05, 0x04, 0x11, 0x06, 0x07, 0x14, 0x10, 0x0B, 0x0F, 0x0E]


# ---- units -----------------------------------------------------------------

def convert(value: float, unit: str, imperial: bool) -> tuple[float, str]:
    """Convert an SI-ish value to the chosen unit system."""
    if not imperial:
        return value, unit
    if unit == "°C":
        return value * 9 / 5 + 32, "°F"
    if unit == "km/h":
        return value * 0.621371, "mph"
    if unit == "km":
        return value * 0.621371, "mi"
    if unit == "kPa":
        return value * 0.145038, "psi"
    return value, unit


def number_text(value: float, unit: str) -> str:
    if unit == "V":
        return f"{value:.2f}"
    if abs(value) >= 100:
        return f"{value:.0f}"
    return f"{value:.1f}"


def display(value: float, unit: str, imperial: bool) -> tuple[str, str]:
    """(number string, unit string) already converted."""
    v, u = convert(value, unit, imperial)
    return number_text(v, u), u
