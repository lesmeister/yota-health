"""Health-check rule engine: scores running data and flags problems.

Ported and expanded from the iOS app's HealthEngine + DiagCollector.
"""
from __future__ import annotations

import math
import time
from dataclasses import dataclass, field
from typing import Dict, List, Optional

from . import dtc_db
from . import vehicles
from ..obd import pids


class DiagCollector:
    """Accumulates (t, value) samples per PID during a health check."""

    def __init__(self) -> None:
        self.series: Dict[int, List[tuple]] = {}
        self.voltage: List[float] = []
        self._start = time.monotonic()

    def add(self, pid: int, v: float) -> None:
        self.series.setdefault(pid, []).append((time.monotonic() - self._start, v))

    @property
    def total_samples(self) -> int:
        return sum(len(s) for s in self.series.values())

    def stat(self, pid: int) -> Optional[dict]:
        s = self.series.get(pid)
        if not s or len(s) < 3:
            return None
        vals = [v for _, v in s]
        mean = sum(vals) / len(vals)
        var = sum((v - mean) ** 2 for v in vals) / len(vals)
        dur = s[-1][0] - s[0][0]
        return {"min": min(vals), "max": max(vals), "mean": mean,
                "stdev": math.sqrt(var), "count": len(vals), "duration": dur}

    def crossings(self, pid: int, low: float = 0.35, high: float = 0.55) -> int:
        s = self.series.get(pid)
        if not s:
            return 0
        above = None
        n = 0
        for _, v in s:
            if v > high:
                if above is False:
                    n += 1
                above = True
            elif v < low:
                if above is True:
                    n += 1
                above = False
        return n


@dataclass
class Finding:
    severity: int
    title: str
    detail: str
    action: str
    good: bool = False

    def as_dict(self) -> dict:
        return {"severity": self.severity, "severity_label": dtc_db.SEVERITY_LABEL[self.severity],
                "title": self.title, "detail": self.detail, "action": self.action, "good": self.good}


def _temp(celsius: float, imperial: bool) -> str:
    v, u = pids.convert(celsius, "°C", imperial)
    return f"{pids.number_text(v, u)} {u}"


def evaluate(collector: DiagCollector, dtcs: List[str], pending: List[str],
             readiness: Optional[dict], engine: str, maintenance: List[dict],
             has_history: bool, imperial: bool) -> dict:
    f: List[Finding] = []
    disp = vehicles.engine_disp(engine)
    two_bank = vehicles.engine_has_two_banks(engine)

    def pct(v: float) -> str:
        return f"{v:+.1f}%"

    coolant = collector.stat(0x05)
    warm = (coolant["max"] if coolant else 90) >= 80
    if coolant:
        if coolant["max"] >= 108:
            f.append(Finding(dtc_db.SEVERE, "Engine is overheating",
                             f"Coolant reached {_temp(coolant['max'], imperial)}.",
                             "Stop and let it cool. Check coolant level, radiator fan, thermostat, radiator flow "
                             "and water pump. Don't open the radiator cap while hot."))
        elif coolant["max"] >= 100:
            f.append(Finding(dtc_db.MODERATE, "Engine is running hot",
                             f"Coolant reached {_temp(coolant['max'], imperial)} - normal is roughly 80-95 °C.",
                             "Check coolant level and fan operation; flush the cooling system if old; test the thermostat."))
        elif coolant["max"] < 80:
            f.append(Finding(dtc_db.INFO, "Engine was not fully warmed up",
                             f"Coolant only reached {_temp(coolant['max'], imperial)}, so fuel-trim and O2 results "
                             "below may be unreliable.",
                             "Re-run after a 10-15 minute drive. If it never passes ~71 °C on a long drive, suspect "
                             "a stuck-open thermostat."))
        else:
            f.append(Finding(dtc_db.INFO, "Coolant temperature is normal",
                             f"Peaked at {_temp(coolant['max'], imperial)}.", "Nothing to do.", good=True))

    ltft = collector.stat(0x07)
    if warm and ltft:
        m = ltft["mean"]
        a = abs(m)
        if a >= 5:
            sev = dtc_db.SEVERE if a >= 20 else (dtc_db.MODERATE if a >= 10 else dtc_db.MINOR)
            if m > 0:
                f.append(Finding(sev, f"Long-term fuel trim is high ({pct(m)})",
                                 "The ECU is adding extra fuel to compensate for a lean condition.",
                                 "Look for intake/vacuum leaks (cracked intake boot, PCV and vacuum hoses), a dirty "
                                 "air flow meter, low fuel pressure or an exhaust leak before the O2 sensor."))
            else:
                f.append(Finding(sev, f"Long-term fuel trim is low ({pct(m)})",
                                 "The ECU is removing fuel to compensate for a rich condition.",
                                 "Check for a clogged air filter, leaking injector, stuck-open EVAP purge valve, "
                                 "high fuel pressure, or a failing O2 sensor."))
        else:
            f.append(Finding(dtc_db.INFO, f"Long-term fuel trim is healthy ({pct(m)})",
                             "The fuel mixture is well matched to airflow.", "Nothing to do.", good=True))

    stft = collector.stat(0x06)
    if warm and stft and abs(stft["mean"]) >= 10:
        f.append(Finding(dtc_db.MINOR, f"Short-term fuel trim is pegged ({pct(stft['mean'])})",
                         "The ECU is working hard right now to correct the mixture.",
                         "Treat it like the long-term trim finding above."))

    if warm and two_bank:
        l1, l2 = collector.stat(0x07), collector.stat(0x09)
        if l1 and l2 and abs(l1["mean"] - l2["mean"]) > 8:
            f.append(Finding(dtc_db.MODERATE, "The two cylinder banks disagree",
                             f"Bank 1 trim {pct(l1['mean'])} vs bank 2 trim {pct(l2['mean'])}.",
                             "A problem on just one side: check that bank's vacuum lines, injectors, plugs and O2 sensor."))

    o2 = collector.stat(0x14)
    if warm and o2:
        rng = o2["max"] - o2["min"]
        cross = collector.crossings(0x14)
        if o2["max"] < 0.3:
            f.append(Finding(dtc_db.MODERATE, "Upstream O2 sensor is stuck low",
                             f"Never rose above {o2['max']:.2f} V - reads lean the whole time.",
                             "Check for a real lean condition (vacuum leak, fuel pressure) first; then the sensor and wiring."))
        elif o2["min"] > 0.6:
            f.append(Finding(dtc_db.MODERATE, "Upstream O2 sensor is stuck high",
                             f"Never dropped below {o2['min']:.2f} V - reads rich the whole time.",
                             "Check for a real rich condition (injectors, purge valve, fuel pressure); then the sensor."))
        elif rng < 0.4 or (cross < 4 and o2["duration"] >= 30):
            f.append(Finding(dtc_db.MINOR, "Upstream O2 sensor looks sluggish",
                             f"Voltage swing was only {rng:.2f} V with {cross} crossings.",
                             "Typical of an aged sensor (80k-100k+ miles). This samples a few times a second, so "
                             "confirm with a longer data log before buying parts, then fit an OEM-quality (Denso/NTK) sensor."))
        else:
            f.append(Finding(dtc_db.INFO, "Upstream O2 sensor is switching normally",
                             f"Swung {o2['min']:.2f}-{o2['max']:.2f} V.", "Nothing to do.", good=True))

        rear = collector.stat(0x15)
        if rear:
            rear_cross = collector.crossings(0x15)
            if rear["max"] - rear["min"] > 0.5 and cross >= 4 and rear_cross >= max(4, int(cross * 0.6)):
                f.append(Finding(dtc_db.MODERATE, "Downstream O2 sensor mirrors the upstream one",
                                 "The rear sensor should be steadier. This suggests the catalytic converter is no "
                                 "longer storing oxygen well.",
                                 "Rule out exhaust leaks and misfires; if it persists, expect a P0420 and plan on a cat."))

    if collector.voltage:
        v = sum(collector.voltage) / len(collector.voltage)
        vs = f"{v:.1f} V"
        if v < 12.0:
            f.append(Finding(dtc_db.SEVERE, f"Battery is discharging while running ({vs})",
                             "The charging system is not keeping up.",
                             "Test the alternator and check the drive belt, battery terminals and ground/charging cables."))
        elif v < 13.0:
            f.append(Finding(dtc_db.MODERATE, f"Charging voltage is low ({vs})",
                             "A healthy system reads about 13.5-14.7 V running.",
                             "Load-test the battery, test alternator output, clean/tighten terminals and grounds."))
        elif v > 15.0:
            f.append(Finding(dtc_db.SEVERE, f"Charging voltage is too high ({vs})",
                             "Overcharging can boil the battery and damage electronics.",
                             "Test the alternator voltage regulator and the battery sense wiring."))
        else:
            f.append(Finding(dtc_db.INFO, f"Charging system looks healthy ({vs})",
                             "Measured at the OBD port with the engine running.", "Nothing to do.", good=True))

    rpm = collector.stat(0x0C)
    if rpm:
        if rpm["mean"] > 1500:
            f.append(Finding(dtc_db.INFO, "Engine was above idle during the test",
                             f"Average {int(rpm['mean'])} rpm, so idle-quality checks were skipped.",
                             "For the best result run the test parked, warm, A/C and accessories off."))
        elif warm:
            if rpm["mean"] > 1000:
                f.append(Finding(dtc_db.MODERATE, f"Idle speed is high ({int(rpm['mean'])} rpm)",
                                 "A warm idle should be roughly 600-850 rpm.",
                                 "Check for vacuum leaks and a cracked intake boot, clean the throttle body/idle "
                                 "passages, and check the idle control valve and throttle cable slack."))
            elif rpm["mean"] < 550:
                f.append(Finding(dtc_db.MODERATE, f"Idle speed is low ({int(rpm['mean'])} rpm)",
                                 "The engine may stall at stops.",
                                 "Clean the throttle body and idle air passages and check the idle control valve."))
            elif rpm["stdev"] > 80:
                f.append(Finding(dtc_db.MODERATE, f"Idle is unstable (\u00b1{int(rpm['stdev'])} rpm)",
                                 "RPM wandered more than a smooth-running engine should.",
                                 "Check for vacuum leaks, a dirty throttle body, worn plugs/wires and misfires."))
            else:
                f.append(Finding(dtc_db.INFO, f"Idle is steady ({int(rpm['mean'])} rpm)",
                                 "Speed and stability look good.", "Nothing to do.", good=True))

            maf = collector.stat(0x10)
            if maf and rpm["mean"] < 1500:
                ratio = maf["mean"] / disp
                if ratio < 0.5:
                    f.append(Finding(dtc_db.MINOR, f"Idle airflow is lower than expected ({maf['mean']:.1f} g/s)",
                                     f"Rule of thumb: ~1 g/s per litre (about {disp:.1f} g/s for this engine).",
                                     "Check for a dirty air flow meter, a clogged air filter or an intake restriction."))
                elif ratio > 2.2:
                    f.append(Finding(dtc_db.MINOR, f"Idle airflow is higher than expected ({maf['mean']:.1f} g/s)",
                                     "Extra air at idle usually means unmetered or leaking air, or a high idle.",
                                     "Look for vacuum leaks and check the idle control valve."))

    iat = collector.stat(0x0F)
    if iat and (iat["min"] <= -39 or iat["max"] >= 150):
        f.append(Finding(dtc_db.MINOR, "Intake air temperature reads out of range",
                         "A reading near -40 °C or very high usually means a disconnected or shorted sensor.",
                         "Check the IAT sensor connector and wiring."))

    for code in dtcs:
        i = dtc_db.info_for(code, engine)
        f.append(Finding(i["severity"], f"{code} - {i['title']}",
                         i["causes"][0] if i["causes"] else "", i["fixes"][0] if i["fixes"] else ""))
    for code in pending:
        if code in dtcs:
            continue
        i = dtc_db.info_for(code, engine)
        f.append(Finding(min(i["severity"], dtc_db.MODERATE), f"Pending: {code} - {i['title']}",
                         "Detected but not yet confirmed. " + (i["causes"][0] if i["causes"] else ""),
                         i["fixes"][0] if i["fixes"] else ""))

    if readiness:
        incomplete = [m["name"] for m in readiness.get("monitors", []) if m["supported"] and not m["complete"]]
        if incomplete:
            f.append(Finding(dtc_db.INFO, f"{len(incomplete)} emissions monitor(s) not ready",
                             ", ".join(incomplete),
                             "Normal after clearing codes or disconnecting the battery. A mix of city and highway "
                             "driving completes them; needed before an emissions test."))

    for m in maintenance:
        if m["state"] == "overdue":
            f.append(Finding(dtc_db.MINOR, f"Overdue: {m['name']}", m["note"],
                             "Do this service and log it in the Garage tab."))

    if not has_history:
        f.append(Finding(dtc_db.INFO, "No service history logged yet",
                         "Maintenance reminders need a starting point.",
                         "In the Garage tab set the odometer and mark the services you know have been done."))

    score = max(0, 100 - sum(dtc_db.SEVERITY_PENALTY[x.severity] for x in f if not x.good))
    f.sort(key=lambda x: (x.good, -x.severity))
    return {"score": score, "findings": [x.as_dict() for x in f],
            "warmed_up": warm, "sample_count": collector.total_samples}
