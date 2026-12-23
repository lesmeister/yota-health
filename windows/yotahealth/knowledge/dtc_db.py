"""Trouble-code library: meaning, drive-safety, likely causes and fix order.

Ported and expanded from the iOS app's DTCDatabase. Works fully offline.
Severity: 0 info, 1 minor, 2 moderate, 3 severe.
"""
from __future__ import annotations

from dataclasses import dataclass, field
from typing import Dict, List, Optional

INFO, MINOR, MODERATE, SEVERE = 0, 1, 2, 3
SEVERITY_LABEL = {INFO: "Info", MINOR: "Minor", MODERATE: "Moderate", SEVERE: "Severe"}
SEVERITY_PENALTY = {INFO: 0, MINOR: 5, MODERATE: 12, SEVERE: 25}

_OK = "Usually fine to drive short-term, but get it fixed soon."
_CARE = "Drive gently and diagnose soon - ignoring it can cause further damage."
_STOP = "Avoid driving until this is diagnosed."
_MISFIRE_DRIVE = ("If the check-engine light is FLASHING, stop driving - raw fuel can destroy the catalytic "
                  "converter. Steady light: drive gently and fix soon.")


@dataclass
class DTCInfo:
    code: str
    title: str
    severity: int
    drive: str
    causes: List[str]
    fixes: List[str]
    toyota: Optional[str] = None

    def as_dict(self) -> dict:
        return {"code": self.code, "title": self.title, "severity": self.severity,
                "severity_label": SEVERITY_LABEL[self.severity], "drive": self.drive,
                "causes": self.causes, "fixes": self.fixes, "toyota": self.toyota}


def _o2_group(sensor: str, codes: List[str], front: bool) -> List[DTCInfo]:
    titles = ["Circuit Malfunction", "Low Voltage", "High Voltage", "Slow Response",
              "No Activity Detected", "Heater Circuit Malfunction"]
    out: List[DTCInfo] = []
    for i, code in enumerate(codes):
        if i == 0:
            causes = ["Damaged or melted sensor wiring", "Corroded connector", "Failed sensor"]
            fixes = ["Inspect the harness and connector, especially near the exhaust.",
                     "Check for exhaust leaks near the sensor.",
                     "Replace the sensor if its signal is flat or erratic."]
        elif i == 1:
            causes = ["Engine running lean (vacuum leak, low fuel pressure, weak injector)",
                      "Exhaust leak ahead of the sensor", "Failed or contaminated sensor", "Shorted signal wire"]
            fixes = ["Check live fuel trims - high positive trims point to a lean condition, not a bad sensor.",
                     "Smoke-test or spray-test for vacuum/intake leaks.",
                     "Inspect the exhaust upstream of the sensor for leaks.",
                     "Replace the sensor only if trims are normal."]
        elif i == 2:
            causes = ["Engine running rich (leaking injector, stuck purge valve, high fuel pressure)",
                      "Contaminated sensor (silicone, coolant, oil)", "Signal wire shorted to voltage"]
            fixes = ["Check live fuel trims - strongly negative trims point to a rich condition.",
                     "Inspect air filter and fuel-pressure regulator.",
                     "Check the sensor for contamination and the wiring for shorts.",
                     "Replace the sensor if the mixture is confirmed normal."]
        elif i == 3:
            causes = ["Aged sensor (common near 100k miles)", "Contamination from oil, coolant or silicone",
                      "Exhaust leak", "Wiring resistance or poor connection"]
            fixes = ["Graph the sensor live - a healthy upstream sensor swings quickly between ~0.1 V and ~0.9 V.",
                     "Fix any exhaust leaks first.",
                     "Replace with an OEM-quality (Denso/NTK) sensor."]
        elif i == 4:
            causes = ["Open circuit in the sensor or harness", "Failed sensor or failed heater", "Blown heater fuse"]
            fixes = ["Check connector and wiring continuity.", "Check the heater fuse and heater resistance.",
                     "Replace the sensor."]
        else:
            causes = ["Failed heater element in the sensor", "Blown heater fuse or relay",
                      "Open or shorted heater wiring", "Corroded connector"]
            fixes = ["Check the heater fuse.",
                     "Measure heater resistance across the sensor heater pins against the Toyota spec.",
                     "Check for battery voltage and ground at the heater connector.",
                     "Replace the sensor if the heater is open."]
        toyota = ("An upstream sensor on a truck this old is likely original - confirm the fuel mixture before "
                  "spending money on a sensor.") if front else None
        out.append(DTCInfo(code, f"O2 Sensor {titles[i]} ({sensor})",
                           MODERATE if front else MINOR, _OK, causes, fixes, toyota))
    return out


def _build_table() -> Dict[str, DTCInfo]:
    items: List[DTCInfo] = list(_BASE)
    items += _o2_group("Bank 1 Sensor 1", ["P0130", "P0131", "P0132", "P0133", "P0134", "P0135"], True)
    items += _o2_group("Bank 1 Sensor 2", ["P0136", "P0137", "P0138", "P0139", "P0140", "P0141"], False)
    items += _o2_group("Bank 2 Sensor 1", ["P0150", "P0151", "P0152", "P0153", "P0154", "P0155"], True)
    items += _o2_group("Bank 2 Sensor 2", ["P0156", "P0157", "P0158", "P0159", "P0160", "P0161"], False)
    for n in range(1, 7):
        items.append(DTCInfo(f"P020{n}", f"Injector Circuit Malfunction - Cylinder {n}", MODERATE, _CARE,
                             ["Injector connector unplugged or corroded", "Open or shorted injector coil",
                              "Damaged wiring to the injector", "Failed ECU driver (rare)"],
                             [f"Check and re-seat the injector connector for cylinder {n}.",
                              "Measure injector resistance against spec and compare with the others.",
                              "Check the wiring for chafing at the intake manifold.",
                              "Replace the injector if resistance is out of spec."]))
        items.append(DTCInfo(f"P030{n}", f"Cylinder {n} Misfire Detected", SEVERE, _MISFIRE_DRIVE,
                             [f"Worn spark plug or damaged plug wire on cylinder {n}",
                              "Weak coil / igniter, or worn cap & rotor (where fitted)",
                              "Clogged or leaking injector", "Vacuum leak near that cylinder",
                              "Low compression (valves, rings, head gasket)"],
                             [f"Inspect plug and wire for cylinder {n}; replace plugs/wires if old.",
                              "Swap the coil/wire with a neighbour - if the misfire follows, that part is bad.",
                              "Check injector operation (stethoscope, resistance).",
                              "Look for vacuum leaks, then do a compression test if it persists."]))
    for n in range(1, 7):
        items.append(DTCInfo(f"P130{n}", f"Igniter Circuit Malfunction - No. {n} (Toyota-specific)", SEVERE, _CARE,
                             ["No ignition confirmation (IGF) signal back to the ECU", "Failed igniter / coil",
                              "Open or shorted wiring or poor connector", "Weak battery or bad ground"],
                             ["Check connectors and grounds at the igniter/coil.",
                              "Test the igniter and coil per the Toyota manual.",
                              "Check the IGF wire for continuity back to the ECU.",
                              "Replace the failed igniter/coil."],
                             "Pre-2002 Toyotas report ignition problems as P13xx codes; the number maps to a "
                             "cylinder or coil group in the factory manual."))
    return {it.code: it for it in items}


def _generic(code: str) -> DTCInfo:
    first = code[0] if code else "P"
    system = "powertrain"
    manufacturer = False
    if first == "P":
        digit = code[1] if len(code) > 1 else "0"
        manufacturer = digit in ("1", "3")
        block = code[2] if len(code) > 2 else ""
        system = {
            "0": "fuel & air metering / auxiliary controls",
            "1": "fuel & air metering",
            "2": "injector circuits",
            "3": "ignition system / misfire",
            "4": "auxiliary emission controls",
            "5": "vehicle speed, idle control & inputs",
            "6": "computer & output circuits",
            "7": "transmission", "8": "transmission", "9": "transmission",
        }.get(block, "powertrain")
    elif first == "C":
        system = "chassis (ABS/brakes/suspension)"
    elif first == "B":
        system = "body (airbags, lighting, comfort)"
    elif first == "U":
        system = "network / module communication"
    title = f"{'Toyota-specific' if manufacturer else 'Generic'} {system} code"
    return DTCInfo(code, title, MODERATE, "Unknown - treat as moderate until you know what it is.",
                   ["This code isn't in the built-in library, so the exact meaning depends on the system above."],
                   ["Look the code up in the Toyota factory repair manual (FSM) for your exact year/engine.",
                    "Check the related sensor/actuator wiring and connectors first - most faults on trucks this "
                    "age are connectors, grounds and vacuum leaks.",
                    "Note the freeze-frame data (Codes tab) - it records the conditions when the fault happened."],
                   "Manufacturer-specific P1xxx codes differ between makes; Toyota's meaning may not match other "
                   "brands." if manufacturer else None)


def info_for(code: str, engine: Optional[str] = None) -> dict:
    c = code.upper()
    found = _TABLE.get(c)
    if found is None:
        found = _generic(c)
    d = found.as_dict()
    if c in ("P0401", "P0402") and engine == "5vz":
        d = dict(d)
        d["toyota"] = ("On the 5VZ-FE, carbon-clogged EGR passages are the usual culprit - clean them before "
                       "replacing the valve.")
    return d


def severity_of(code: str, engine: Optional[str] = None) -> int:
    return info_for(code, engine)["severity"]


_BASE: List[DTCInfo] = [
    DTCInfo("P0100", "Air Flow Meter Circuit Malfunction", MODERATE, _CARE,
            ["Unplugged or corroded sensor connector", "Damaged wiring", "Failed air flow meter"],
            ["Inspect the connector and harness.", "Check sensor power/ground per the manual.",
             "Clean a hot-wire MAF only with proper MAF cleaner.", "Replace the meter if signal is out of range."]),
    DTCInfo("P0101", "Air Flow Meter Range/Performance", MODERATE, _OK,
            ["Air leak after the meter (cracked intake boot)", "Dirty or failing air flow meter",
             "Clogged air filter or restricted intake", "Exhaust restriction"],
            ["Inspect the intake duct between meter and throttle body for cracks.",
             "Replace the air filter if dirty.", "Clean the meter with proper cleaner.",
             "Compare live airflow at idle (roughly 1 g/s per litre of displacement)."],
            "Cracked rubber intake boots are a classic cause on these trucks."),
    DTCInfo("P0102", "Air Flow Meter Low Input", MODERATE, _OK,
            ["Open circuit or poor connection", "Failed meter"],
            ["Check connector and wiring.", "Replace the meter if the wiring tests good."]),
    DTCInfo("P0103", "Air Flow Meter High Input", MODERATE, _OK,
            ["Shorted wiring", "Failed meter"],
            ["Check the harness for shorts.", "Replace the meter if the wiring tests good."]),
    DTCInfo("P0105", "Manifold Pressure / Barometric Circuit Malfunction", MODERATE, _OK,
            ["Vacuum hose to the sensor cracked or off", "Sensor connector or wiring fault", "Failed sensor"],
            ["Check the vacuum line to the sensor.", "Inspect the connector and wiring.", "Replace the sensor."]),
    DTCInfo("P0110", "Intake Air Temperature Circuit Malfunction", MINOR, _OK,
            ["Connector or wiring problem", "Failed IAT sensor"],
            ["Check connector and wiring.", "Replace the sensor."]),
    DTCInfo("P0115", "Engine Coolant Temperature Circuit Malfunction", MODERATE, _CARE,
            ["Connector or wiring fault", "Failed coolant temperature sensor"],
            ["Check connector and wiring.", "Compare the live reading with a known temperature (cold = ambient).",
             "Replace the sensor."]),
    DTCInfo("P0116", "Coolant Temperature Range/Performance", MINOR, _OK,
            ["Thermostat stuck open", "Failing temperature sensor", "Low coolant"],
            ["Check coolant level.", "Check thermostat operation.", "Replace the sensor if it disagrees with reality."]),
    DTCInfo("P0117", "Coolant Temperature Sensor Low Input (reads hot)", MODERATE, _CARE,
            ["Signal wire shorted to ground", "Failed sensor"],
            ["Check wiring.", "Replace the sensor."],
            "A false-hot reading makes the ECU run rich and cooling fans run constantly."),
    DTCInfo("P0118", "Coolant Temperature Sensor High Input (reads cold)", MODERATE, _CARE,
            ["Open circuit or unplugged sensor", "Failed sensor"],
            ["Check connector and wiring.", "Replace the sensor."],
            "A false-cold reading causes hard hot-starts and poor mileage because the ECU keeps enriching."),
    DTCInfo("P0120", "Throttle Position Sensor Circuit Malfunction", MODERATE, _CARE,
            ["Worn throttle position sensor", "Wiring/connector fault"],
            ["Check connector and wiring.", "Check the sensor sweep (smooth 0-100%).", "Replace the sensor."]),
    DTCInfo("P0121", "Throttle Position Sensor Range/Performance", MODERATE, _OK,
            ["Worn sensor track", "Sticky throttle plate / carbon build-up"],
            ["Clean the throttle body.", "Check the sensor sweep.", "Replace the sensor."]),
    DTCInfo("P0125", "Insufficient Coolant Temperature for Closed-Loop Fuel Control", MINOR, _OK,
            ["Thermostat stuck open", "Low coolant", "Faulty coolant temperature sensor"],
            ["Replace the thermostat (cheap and the most common fix).", "Top off and bleed the cooling system.",
             "Verify the sensor reading against a known temperature."],
            "Mileage drops and the heater blows lukewarm when the thermostat is stuck open."),
    DTCInfo("P0128", "Coolant Thermostat Below Regulating Temperature", MINOR, _OK,
            ["Thermostat stuck open", "Low coolant", "Faulty coolant temperature sensor"],
            ["Replace the thermostat with an OEM-quality part.", "Check coolant level."]),
    DTCInfo("P0171", "System Too Lean (Bank 1)", MODERATE, _OK,
            ["Vacuum or intake leak (cracked intake boot, brittle hoses, PCV hose)",
             "Dirty or failing air flow meter", "Weak fuel pump or clogged fuel filter/strainer",
             "Exhaust leak before the upstream O2 sensor", "Worn O2 sensor"],
            ["Check live fuel trims - high positive LTFT confirms lean.",
             "Inspect the intake boot and vacuum/PCV hoses for cracks; smoke-test if available.",
             "Clean the air flow meter and check airflow at idle.", "Test fuel pressure.",
             "Check for exhaust leaks, then evaluate the O2 sensor."],
            "On 20+ year old Toyotas the cracked intake boot and aged vacuum hoses cause most lean codes."),
    DTCInfo("P0172", "System Too Rich (Bank 1)", MODERATE, _OK,
            ["Leaking or stuck-open injector", "Clogged air filter", "Stuck-open EVAP purge valve",
             "High fuel pressure / bad regulator", "Failing O2 sensor"],
            ["Check live fuel trims - strongly negative LTFT confirms rich.", "Replace a dirty air filter.",
             "Check the EVAP purge valve and fuel-pressure regulator.", "Check injectors for leaking."]),
    DTCInfo("P0174", "System Too Lean (Bank 2)", MODERATE, _OK,
            ["Vacuum or intake leak", "Dirty air flow meter", "Low fuel pressure", "Exhaust leak before the sensor"],
            ["If P0171 is also set, look at common causes: intake boot, PCV, air flow meter, fuel pressure.",
             "If only bank 2: check bank-2 vacuum lines, injectors and the bank-2 O2 sensor."],
            "V6 only. Both banks lean together nearly always means an intake leak, not an O2 sensor."),
    DTCInfo("P0175", "System Too Rich (Bank 2)", MODERATE, _OK,
            ["Leaking injector", "Clogged air filter", "Stuck-open purge valve", "High fuel pressure"],
            ["Check live trims.", "Check air filter, purge valve and fuel-pressure regulator."]),
    DTCInfo("P0300", "Random / Multiple Cylinder Misfire", SEVERE, _MISFIRE_DRIVE,
            ["Worn spark plugs or plug wires", "Failing coil/igniter or worn cap and rotor",
             "Vacuum leak or lean condition", "Low fuel pressure / clogged filter", "EGR stuck open",
             "Low compression"],
            ["Replace spark plugs and inspect wires/cap/rotor if old.",
             "Check fuel trims for a lean condition and look for vacuum leaks.", "Test fuel pressure.",
             "Check the EGR valve for sticking.", "Do a compression test if the above are fine."]),
    DTCInfo("P0325", "Knock Sensor Circuit Malfunction", MINOR, _OK,
            ["Damaged wiring or connector", "Failed knock sensor", "Loose sensor mounting"],
            ["Check wiring and torque of the sensor bolt.", "Replace the sensor."]),
    DTCInfo("P0335", "Crankshaft Position Sensor Circuit Malfunction", SEVERE, _STOP,
            ["Failed crank position sensor", "Damaged wiring", "Damaged reluctor ring"],
            ["Check connector and wiring.", "Check sensor air gap/condition.", "Replace the sensor."],
            "Can cause stalling and no-start."),
    DTCInfo("P0340", "Camshaft Position Sensor Circuit Malfunction", MODERATE, _CARE,
            ["Failed cam position sensor / distributor pickup", "Wiring fault", "Timing issue"],
            ["Check wiring and connector.", "Test the sensor per the Toyota manual.", "Replace the sensor.",
             "Verify timing if recently serviced."]),
    DTCInfo("P0351", "Ignition Coil/Igniter 'A' Primary Circuit", SEVERE, _CARE,
            ["Failed igniter or coil", "Wiring or connector fault"],
            ["Check connectors and grounds.", "Test the igniter/coil.", "Replace the failed part."]),
    DTCInfo("P0401", "EGR Flow Insufficient", MINOR, _OK,
            ["Clogged EGR passages (carbon)", "Stuck EGR valve", "Vacuum hose/modulator fault",
             "Faulty EGR temperature sensor"],
            ["Clean the EGR passages and valve.", "Check vacuum lines and the vacuum modulator.",
             "Test the EGR valve and EGR temperature sensor."]),
    DTCInfo("P0402", "EGR Flow Excessive", MODERATE, _OK,
            ["EGR valve stuck open", "Vacuum control fault"],
            ["Check for rough idle that smooths when the EGR vacuum line is blocked.",
             "Clean or replace the EGR valve."]),
    DTCInfo("P0420", "Catalyst Efficiency Below Threshold (Bank 1)", MODERATE, _OK,
            ["Aged or damaged catalytic converter", "Exhaust leak near the sensors",
             "Failing downstream O2 sensor", "Misfire or rich/lean condition damaging the cat"],
            ["Fix any misfire, fuel-trim or exhaust-leak problems first.",
             "Compare live B1S2 with B1S1 - a downstream sensor that mirrors the upstream points to a worn cat.",
             "Replace the downstream O2 sensor only if it is slow or flat.",
             "Replace the catalytic converter as a last step."],
            "Check for exhaust leaks and rule out the sensors before buying a catalytic converter."),
    DTCInfo("P0430", "Catalyst Efficiency Below Threshold (Bank 2)", MODERATE, _OK,
            ["Aged catalytic converter", "Exhaust leak", "Failing downstream sensor", "Misfire or fuel problem"],
            ["Same process as P0420 for bank 2."]),
    DTCInfo("P0440", "EVAP System Malfunction", MINOR, "Safe to drive.",
            ["Loose or faulty fuel cap", "Cracked EVAP hose", "Failed purge or vent valve", "Charcoal canister fault"],
            ["Tighten or replace the fuel cap.", "Inspect hoses and valves.", "Smoke-test the EVAP system."]),
    DTCInfo("P0441", "EVAP Purge Flow Incorrect", MINOR, "Safe to drive.",
            ["Stuck purge valve", "Blocked or cracked hose"], ["Test the purge valve.", "Check hoses."]),
    DTCInfo("P0442", "EVAP System Small Leak", MINOR, "Safe to drive.",
            ["Loose or worn fuel cap", "Cracked hose or filler neck", "Leaking valve or canister"],
            ["Replace the fuel cap first - cheapest and most common cause.", "Inspect hoses; smoke-test for the leak."]),
    DTCInfo("P0446", "EVAP Vent Control Circuit Malfunction", MINOR, "Safe to drive.",
            ["Failed vent valve", "Blocked vent line", "Wiring fault"],
            ["Check wiring.", "Test or replace the vent valve."]),
    DTCInfo("P0455", "EVAP System Large Leak", MINOR, "Safe to drive.",
            ["Fuel cap missing or loose", "Disconnected or cracked hose", "Damaged filler neck"],
            ["Check the fuel cap first.", "Inspect all EVAP hoses and the filler neck."]),
    DTCInfo("P0456", "EVAP System Very Small Leak", INFO, "Safe to drive.",
            ["Aging fuel cap seal", "Tiny leak in a hose or valve"],
            ["Replace the fuel cap.", "Smoke-test if it returns."]),
    DTCInfo("P0500", "Vehicle Speed Sensor Malfunction", MODERATE, _OK,
            ["Failed speed sensor", "Wiring fault", "Faulty instrument cluster signal"],
            ["Check live speed against the speedometer.", "Check the sensor and wiring.", "Replace the sensor."]),
    DTCInfo("P0505", "Idle Control System Malfunction", MODERATE, _OK,
            ["Carbon in the throttle body or idle air passages", "Vacuum leak", "Faulty idle air control valve"],
            ["Clean the throttle body and idle passages.", "Look for vacuum leaks.",
             "Test or replace the idle control valve."]),
    DTCInfo("P0506", "Idle RPM Lower Than Expected", MINOR, _OK,
            ["Dirty throttle body/idle circuit", "Vacuum leak", "Weak idle control valve"],
            ["Clean throttle body.", "Check for vacuum leaks.", "Reset idle after cleaning."]),
    DTCInfo("P0507", "Idle RPM Higher Than Expected", MINOR, _OK,
            ["Vacuum leak", "Sticking throttle or idle control valve", "Cracked intake boot"],
            ["Check vacuum hoses and intake boot.", "Clean throttle body.", "Check idle control valve."]),
    DTCInfo("P0560", "System Voltage Malfunction", MODERATE, _CARE,
            ["Weak battery or alternator", "Loose or corroded battery terminals", "Poor grounds"],
            ["Test the battery and charging voltage (~13.5-14.7 V running).", "Clean terminals and grounds."]),
    DTCInfo("P0705", "Transmission Range Sensor Circuit Malfunction", MODERATE, _CARE,
            ["Misadjusted or failed neutral start / range switch", "Wiring fault"],
            ["Check shifter linkage adjustment.", "Adjust or replace the switch."]),
    DTCInfo("P0710", "Transmission Fluid Temperature Sensor Circuit", MINOR, _OK,
            ["Failed sensor", "Wiring fault"], ["Check wiring.", "Replace the sensor."]),
    DTCInfo("P0715", "Input/Turbine Speed Sensor Circuit", MODERATE, _CARE,
            ["Failed speed sensor", "Wiring fault", "Internal transmission wear"],
            ["Check wiring.", "Replace the sensor.", "Check fluid condition."]),
    DTCInfo("P0720", "Output Speed Sensor Circuit Malfunction", MODERATE, _CARE,
            ["Failed sensor", "Wiring fault"], ["Check wiring.", "Replace the sensor."]),
    DTCInfo("P0730", "Incorrect Gear Ratio", SEVERE, _STOP,
            ["Low or burnt fluid", "Worn clutches", "Failed solenoid"],
            ["Check fluid level and condition.", "Service the transmission.",
             "Have it diagnosed by a transmission specialist."]),
    DTCInfo("P0740", "Torque Converter Clutch Circuit Malfunction", MODERATE, _CARE,
            ["Failed TCC solenoid", "Wiring fault", "Dirty or low fluid"],
            ["Check fluid.", "Check wiring and solenoid."]),
    DTCInfo("P0741", "Torque Converter Clutch Performance/Stuck Off", MODERATE, _CARE,
            ["Worn TCC", "Dirty fluid", "Solenoid fault"], ["Change the fluid and filter.", "Test the solenoid."]),
    DTCInfo("P0750", "Shift Solenoid 'A' Malfunction", MODERATE, _CARE,
            ["Failed shift solenoid", "Wiring fault", "Dirty fluid"],
            ["Check wiring.", "Replace the solenoid.", "Change the fluid and filter."]),
    DTCInfo("P0755", "Shift Solenoid 'B' Malfunction", MODERATE, _CARE,
            ["Failed shift solenoid", "Wiring fault", "Dirty fluid"],
            ["Check wiring.", "Replace the solenoid.", "Change the fluid and filter."]),
    DTCInfo("P1135", "Air/Fuel Sensor Heater Circuit - Bank 1 Sensor 1 (Toyota-specific)", MODERATE, _OK,
            ["Failed sensor heater", "Blown heater fuse", "Wiring/connector fault"],
            ["Check the heater fuse.", "Measure heater resistance.", "Replace the sensor."],
            "Pre-2002 Toyotas report some sensor heater faults with this P11xx code - confirm in the manual."),
    DTCInfo("P1300", "Igniter Circuit Malfunction (Toyota-specific)", SEVERE, _CARE,
            ["Failed igniter/coil", "IGF signal wiring fault", "Poor ground"],
            ["Check connectors and grounds.", "Test the igniter/coil.", "Replace the failed part."],
            "Toyota reports ignition faults as P13xx on these trucks; see the FSM for the cylinder mapping."),
    DTCInfo("P1335", "Crankshaft Position Sensor - No Signal While Running (Toyota-specific)", SEVERE, _STOP,
            ["Failed crank position sensor", "Wiring fault", "Damaged reluctor"],
            ["Check wiring and connector.", "Replace the sensor."]),
]

_TABLE: Dict[str, DTCInfo] = _build_table()


def all_codes() -> List[str]:
    return sorted(_TABLE.keys())
