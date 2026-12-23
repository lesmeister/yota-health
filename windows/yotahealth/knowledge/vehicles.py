"""Vehicle profiles, engine types, maintenance schedule and known issues.

Ported from the iOS app's Models/Maintenance/KnownIssues.
"""
from __future__ import annotations

from dataclasses import dataclass, field
from datetime import datetime
from typing import Callable, Dict, List, Optional

# Engine types. banks=2 means two cylinder banks (V6/V8) with per-bank fuel
# trims and O2 sensors; belt=True means a timing belt on a service interval
# (otherwise a maintenance-free chain).
ENGINES: Dict[str, dict] = {
    "2rz": {"label": "2.4L 2RZ-FE (I4)", "disp": 2.4, "belt": False, "v6": False, "banks": 1},
    "3rz": {"label": "2.7L 3RZ-FE (I4)", "disp": 2.7, "belt": False, "v6": False, "banks": 1},
    "5vz": {"label": "3.4L 5VZ-FE (V6)", "disp": 3.4, "belt": True, "v6": True, "banks": 2},
    "2uz": {"label": "4.7L 2UZ-FE (V8)", "disp": 4.7, "belt": True, "v6": False, "banks": 2},
    "1gr": {"label": "4.0L 1GR-FE (V6)", "disp": 4.0, "belt": False, "v6": True, "banks": 2},
}


def engine_label(key: str) -> str:
    return ENGINES.get(key, ENGINES["3rz"])["label"]


def engine_disp(key: str) -> float:
    return ENGINES.get(key, ENGINES["3rz"])["disp"]


def engine_is_v6(key: str) -> bool:
    return ENGINES.get(key, ENGINES["3rz"])["v6"]


def engine_has_belt(key: str) -> bool:
    return ENGINES.get(key, ENGINES["3rz"])["belt"]


def engine_has_two_banks(key: str) -> bool:
    return ENGINES.get(key, ENGINES["3rz"]).get("banks", 1) >= 2


@dataclass
class MaintenanceItem:
    id: str
    name: str
    miles: Optional[int]
    months: Optional[int]
    note: str
    applies: Callable[[str], bool]  # engine key -> bool


# Conservative intervals for 20-30 year old trucks. Defer to the owner's manual / Toyota FSM.
MAINTENANCE: List[MaintenanceItem] = [
    MaintenanceItem("oil", "Engine oil & filter", 5000, 6,
                    "Check the level every fuel stop - high-mileage engines burn some oil.", lambda e: True),
    MaintenanceItem("rotate", "Rotate tires, check pressure & tread", 5000, 6,
                    "Uneven wear points to worn steering/suspension parts or bad alignment.", lambda e: True),
    MaintenanceItem("air", "Engine air filter", 30000, 24,
                    "A clogged filter hurts power and can skew fuel trims.", lambda e: True),
    MaintenanceItem("plugs", "Spark plugs", 60000, None,
                    "Use the exact OEM-spec plug (NGK/Denso). Inspect wires/cap/rotor where fitted.", lambda e: True),
    MaintenanceItem("coolant", "Coolant drain & fill", 30000, 36,
                    "Replace hoses and thermostat when due - rubber this age fails without warning.", lambda e: True),
    MaintenanceItem("atf", "Automatic transmission fluid", 30000, 36,
                    "Drain & fill (not a pressure flush on neglected units). Skip if manual.", lambda e: True),
    MaintenanceItem("diff", "Differential & transfer case fluid", 30000, 36,
                    "Front and rear diffs; transfer case on 4WD trucks.", lambda e: True),
    MaintenanceItem("brakefluid", "Brake fluid flush", None, 24,
                    "Brake fluid absorbs moisture and corrodes calipers and ABS parts.", lambda e: True),
    MaintenanceItem("brakes", "Brake pads/rotors/lines inspection", 15000, 12,
                    "Look closely at steel brake lines for rust, especially in salted regions.", lambda e: True),
    MaintenanceItem("timingbelt", "Timing belt + tensioner + water pump", 90000, 108,
                    "Belt engines only (3.4L V6, 4.7L V8). Replace as a kit; don't stretch the interval. "
                    "The 4.0L V6 and the four-cylinders use a maintenance-free chain instead.", engine_has_belt),
    MaintenanceItem("belts", "Drive belts & hoses inspection", 30000, 12,
                    "Look for cracks, glazing, soft or swollen hoses.", lambda e: True),
    MaintenanceItem("pcv", "PCV valve & hoses", 60000, None,
                    "A stuck PCV or cracked hose causes oil leaks and lean codes (P0171/P0174).", lambda e: True),
    MaintenanceItem("throttle", "Clean throttle body / idle air passages", 60000, None,
                    "Carbon build-up causes rough or hunting idle. Never clean a hot engine.", lambda e: True),
    MaintenanceItem("o2", "Upstream O2 sensor(s)", 100000, None,
                    "Narrowband sensors get lazy with age. Replace if the Health Check shows sluggish switching.", lambda e: True),
    MaintenanceItem("battery", "Battery load test / replacement", None, 48,
                    "Test every year after year 3. Clean terminals and check ground straps.", lambda e: True),
    MaintenanceItem("steering", "Ball joints, tie rods, CV boots, steering play", 30000, 12,
                    "Torn CV boots and loose tie rods are cheap to fix early and costly later.", lambda e: True),
    MaintenanceItem("frame", "Frame & undercarriage rust inspection", None, 12,
                    "Tap the frame near the rear spring hangers and cross-members. Soft/flaking metal = get it checked.", lambda e: True),
]


def maintenance_status(engine: str, odometer: int, records: List[dict], now: Optional[datetime] = None) -> List[dict]:
    """Compute due state for each applicable maintenance item.

    records: list of {item_id, date (ISO str), odometer}. Returns a list of
    dicts with state in {overdue, soon, ok, unknown} sorted worst-first.
    """
    now = now or datetime.now()
    out = []
    for item in MAINTENANCE:
        if not item.applies(engine):
            continue
        last = None
        for r in records:
            if r.get("item_id") == item.id:
                if last is None or r.get("date", "") > last.get("date", ""):
                    last = r
        if last is None:
            out.append({"id": item.id, "name": item.name, "note": item.note,
                        "state": "unknown", "miles_left": None, "months_left": None,
                        "miles": item.miles, "months": item.months, "last": None})
            continue
        miles_left = None
        if item.miles is not None:
            miles_left = item.miles - max(0, odometer - int(last.get("odometer", 0)))
        months_left = None
        if item.months is not None:
            try:
                last_date = datetime.fromisoformat(last["date"])
                elapsed = (now.year - last_date.year) * 12 + (now.month - last_date.month)
            except Exception:
                elapsed = 0
            months_left = item.months - elapsed
        state = "ok"
        if (miles_left is not None and miles_left <= 0) or (months_left is not None and months_left <= 0):
            state = "overdue"
        else:
            if miles_left is not None and item.miles and miles_left <= item.miles // 10:
                state = "soon"
            if months_left is not None and months_left <= 1:
                state = "soon"
        out.append({"id": item.id, "name": item.name, "note": item.note, "state": state,
                    "miles_left": miles_left, "months_left": months_left,
                    "miles": item.miles, "months": item.months, "last": last})
    rank = {"overdue": 0, "soon": 1, "ok": 2, "unknown": 3}
    out.sort(key=lambda s: rank[s["state"]])
    return out


def known_issues(engine: str, model: str = "") -> List[dict]:
    items = [
        {"title": "Frame rust",
         "detail": "These generations of Tacoma, 4Runner and Tundra are well known for frame rust - a $3.4B "
                   "class-action settlement covered frame inspection and replacement on affected trucks "
                   "(Tundra 2000-2003 were hit hardest). Ask a Toyota dealer whether your VIN was covered, "
                   "inspect the frame yearly, and consider undercoating."},
        {"title": "Front lower ball joints",
         "detail": "A recall covered front lower ball joints on 2004-2006 Tundra/Sequoia and the related "
                   "Tacoma/4Runner of this era (inadequate housing hardness, risk of separation). Check for "
                   "clunking or loose steering; confirm the recall was done for your VIN."},
        {"title": "Cracked intake air-duct boot",
         "detail": "The rubber duct between the air flow meter and throttle body cracks with age and leaks "
                   "unmetered air. Symptoms: lean codes (P0171/P0174), rough or high idle. Flex it by hand and "
                   "look for splits on the underside."},
        {"title": "Aged vacuum and PCV hoses",
         "detail": "Brittle rubber is the most common root cause of lean codes and idle problems on 20+ year old "
                   "Toyotas. Replace suspect hoses rather than patching them."},
        {"title": "Original-age O2 sensors and catalytic converter",
         "detail": "If the sensors are original they are well past service life. Rule out sensors and exhaust "
                   "leaks before blaming the catalytic converter (P0420). The V6/V8 have two banks, so there are "
                   "upstream and downstream sensors on each side."},
    ]
    if engine_has_belt(engine):
        items.append({"title": "Timing belt interval",
                       "detail": "This engine uses a timing belt. Replace the belt, tensioner, idler and water pump "
                                 "together on schedule - if you have no proof it was done, assume it wasn't."})
    if engine == "5vz":
        items.append({"title": "5VZ-FE: EGR passage carbon",
                       "detail": "Clogged EGR passages commonly trigger P0401 on this engine. Cleaning the passages "
                                 "is often enough - replace the valve only if it tests bad."})
    if engine in ("2rz", "3rz"):
        items.append({"title": "Idle air control & throttle body deposits",
                       "detail": "A gummed-up throttle body or idle circuit causes surging, cold stalling, or a "
                                 "hunting idle. Clean before replacing parts."})
    if "tundra" in (model or "").lower():
        items.append({"title": "Tundra: radiator / transmission (automatics)",
                       "detail": "The original-style radiator can fail internally and let coolant into the "
                                 "automatic transmission fluid ('strawberry milkshake'), which destroys the "
                                 "transmission. Watch for coolant loss, overheating or ATF discoloration; many "
                                 "owners preemptively fit an upgraded radiator."})
    return items


GENERAL_TIPS: List[str] = [
    "Let the engine warm up with gentle driving before heavy throttle - skip long idling.",
    "Frequent short trips never fully warm the engine and build moisture and sludge. Take a longer drive regularly.",
    "Check oil and coolant levels monthly. A slow drop is an early warning of leaks or burning.",
    "Don't ignore a flashing check-engine light - misfires can destroy the catalytic converter quickly.",
    "Fix small leaks and codes early; neglected lean/rich conditions wear out O2 sensors and the catalyst.",
    "Keep tires inflated and aligned; it protects the drivetrain and improves mileage.",
    "Use quality fuel and inspect fuel lines / replace the filter if you see stumbling or hard starts.",
    "Wash the undercarriage after winter salt exposure and touch up rust early.",
]
