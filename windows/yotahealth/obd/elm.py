"""ELM327 reply parsing and SAE J2012 trouble-code decoding.

Ported from the iOS app's ELMParser. Pure functions, no I/O - unit-testable.
"""
from __future__ import annotations

from typing import List, Optional


class OBDError(Exception):
    """Raised for adapter/vehicle communication problems."""


def lines(raw: str) -> List[str]:
    """Split a raw ELM reply into trimmed, uppercased, non-empty lines."""
    out = []
    for part in raw.replace("\n", "\r").split("\r"):
        s = part.strip().upper()
        if s:
            out.append(s)
    return out


def _is_hex(s: str) -> bool:
    return len(s) > 0 and all(c in "0123456789ABCDEF" for c in s)


def payload_lines(raw: str) -> List[List[int]]:
    """Every line that is only hex bytes, as lists of ints.

    Drops noise such as SEARCHING..., BUS INIT, NO DATA. Strips the
    "0:" / "1:" frame counters that CAN multi-frame replies prepend.
    """
    out: List[List[int]] = []
    for original in lines(raw):
        line = original
        if len(line) > 2 and line[1] == ":":
            line = line[2:]
        line = line.replace(" ", "")
        if not line or len(line) % 2 != 0 or not _is_hex(line):
            continue
        out.append([int(line[i:i + 2], 16) for i in range(0, len(line), 2)])
    return out


def response(raw: str, mode: int, pid: Optional[int]) -> Optional[List[int]]:
    """Data bytes of a service reply, e.g. mode 0x41 pid 0x0C -> bytes after 41 0C."""
    for line in payload_lines(raw):
        if not line or line[0] != mode:
            continue
        if pid is not None:
            if len(line) >= 2 and line[1] == pid:
                return line[2:]
        else:
            return line[1:]
    return None


def has_no_data(raw: str) -> bool:
    return "NO DATA" in raw.upper()


def adapter_error(raw: str) -> Optional[str]:
    u = raw.upper()
    for key in ("UNABLE TO CONNECT", "CAN ERROR", "BUS ERROR", "BUS BUSY",
                "FB ERROR", "DATA ERROR", "BUFFER FULL"):
        if key in u:
            return key.title()
    return None


def decode_dtc(a: int, b: int) -> Optional[str]:
    """Two J2012 bytes -> e.g. 'P0171'. Returns None for 00 00 (empty slot)."""
    if a == 0 and b == 0:
        return None
    letter = ["P", "C", "B", "U"][a >> 6]
    d1 = (a >> 4) & 0x03
    d2 = a & 0x0F
    return f"{letter}{d1}{d2:X}{b:02X}"
