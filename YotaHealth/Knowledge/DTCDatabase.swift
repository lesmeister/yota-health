import Foundation

struct DTCInfo {
    let code: String
    let title: String
    let severity: Severity
    let drive: String
    let causes: [String]
    let fixes: [String]
    var toyota: String? = nil
}

/// Built-in trouble-code library: what it means, likely causes (most common first),
/// and a fix order (cheapest / most likely first). Works offline.
enum DTCDatabase {
    private static let okDrive = "Usually fine to drive short-term, but get it fixed soon."
    private static let careDrive = "Drive gently and diagnose soon - ignoring it can cause further damage."
    private static let stopDrive = "Avoid driving until this is diagnosed."

    static func info(for code: String, vehicle: VehicleProfile? = nil) -> DTCInfo {
        let c = code.uppercased()
        if var found = table[c] {
            if c == "P0401" || c == "P0402", vehicle?.engine == .vz34 {
                found = DTCInfo(code: found.code, title: found.title, severity: found.severity, drive: found.drive,
                                causes: found.causes, fixes: found.fixes,
                                toyota: "On the 5VZ-FE, carbon-clogged EGR passages are the usual culprit - clean them before replacing the valve.")
            }
            return found
        }
        return generic(for: c)
    }

    static func severity(of code: String) -> Severity { info(for: code).severity }

    // MARK: Generic fallback

    private static func generic(for code: String) -> DTCInfo {
        let first = code.first ?? "P"
        var system = "powertrain"
        var manufacturer = false
        switch first {
        case "P":
            let digit = code.dropFirst().first ?? "0"
            manufacturer = (digit == "1" || digit == "3")
            let block = code.count >= 3 ? String(code.prefix(3)).dropFirst(2) : ""
            switch block {
            case "0" where code.hasPrefix("P00"): system = "fuel & air metering / auxiliary controls"
            case "1": system = "fuel & air metering"
            case "2": system = "injector circuits"
            case "3": system = "ignition system / misfire"
            case "4": system = "auxiliary emission controls"
            case "5": system = "vehicle speed, idle control & inputs"
            case "6": system = "computer & output circuits"
            case "7", "8", "9": system = "transmission"
            default: system = "powertrain"
            }
        case "C": system = "chassis (ABS/brakes/suspension)"
        case "B": system = "body (airbags, lighting, comfort)"
        case "U": system = "network / module communication"
        default: break
        }
        let title = manufacturer ? "Toyota-specific \(system) code" : "Generic \(system) code"
        return DTCInfo(
            code: code, title: title, severity: .moderate,
            drive: "Unknown - treat as moderate until you know what it is.",
            causes: ["This code isn't in the built-in library, so the exact meaning depends on the system listed above."],
            fixes: [
                "Look the code up in the Toyota factory repair manual (FSM) for your exact year, model and engine.",
                "Check the related sensor/actuator wiring and connectors first - most faults on trucks this age are connectors, grounds and vacuum leaks.",
                "Note the freeze-frame data (Codes tab) - it records the conditions when the fault happened."
            ],
            toyota: manufacturer ? "Manufacturer-specific codes (P1xxx) differ between makes; Toyota's meaning may not match other brands." : nil)
    }

    // MARK: Table

    static let table: [String: DTCInfo] = Dictionary(all.map { ($0.code, $0) }, uniquingKeysWith: { a, _ in a })

    private static var all: [DTCInfo] {
        var list: [DTCInfo] = base
        list += o2Group(sensor: "Bank 1 Sensor 1", codes: ["P0130", "P0131", "P0132", "P0133", "P0134", "P0135"], front: true)
        list += o2Group(sensor: "Bank 1 Sensor 2", codes: ["P0136", "P0137", "P0138", "P0139", "P0140", "P0141"], front: false)
        list += o2Group(sensor: "Bank 2 Sensor 1", codes: ["P0150", "P0151", "P0152", "P0153", "P0154", "P0155"], front: true)
        list += o2Group(sensor: "Bank 2 Sensor 2", codes: ["P0156", "P0157", "P0158", "P0159", "P0160", "P0161"], front: false)
        for n in 1...6 {
            list.append(DTCInfo(
                code: "P020\(n)", title: "Injector Circuit Malfunction - Cylinder \(n)", severity: .moderate, drive: careDrive,
                causes: ["Injector connector unplugged or corroded", "Open or shorted injector coil", "Damaged wiring to the injector", "Failed ECU driver (rare)"],
                fixes: ["Check and re-seat the injector connector for cylinder \(n).",
                        "Measure injector resistance against the Toyota spec and compare with the other injectors.",
                        "Check the wiring for chafing at the intake manifold.",
                        "Replace the injector if its resistance is out of spec."]))
            list.append(DTCInfo(
                code: "P030\(n)", title: "Cylinder \(n) Misfire Detected", severity: .severe,
                drive: "If the check-engine light is FLASHING, stop driving - raw fuel can destroy the catalytic converter. Steady light: drive gently and fix soon.",
                causes: ["Worn spark plug or damaged plug wire on cylinder \(n)", "Weak coil / igniter, or worn distributor cap & rotor (where fitted)", "Clogged or leaking injector", "Vacuum leak near that cylinder", "Low compression (valves, rings, head gasket)"],
                fixes: ["Inspect plug and wire for cylinder \(n); replace plugs/wires if old.",
                        "Swap the coil/wire with a neighbouring cylinder - if the misfire follows, that part is bad.",
                        "Check injector operation (listen with a stethoscope, test resistance).",
                        "Look for vacuum leaks, then do a compression test if it persists."]))
        }
        for n in 1...6 {
            list.append(DTCInfo(
                code: "P130\(n)", title: "Igniter Circuit Malfunction - No. \(n) (Toyota-specific)", severity: .severe, drive: careDrive,
                causes: ["No ignition confirmation (IGF) signal back to the ECU", "Failed igniter / coil assembly", "Open or shorted wiring or poor connector", "Weak battery or bad ground"],
                fixes: ["Check connectors and grounds at the igniter/coil.",
                        "Test the igniter and coil per the Toyota manual.",
                        "Check the IGF wire for continuity back to the ECU.",
                        "Replace the failed igniter/coil."],
                toyota: "Pre-2002 Toyotas report ignition problems as P13xx codes; the number maps to a cylinder or coil group in the factory manual."))
        }
        return list
    }

    private static func o2Group(sensor: String, codes: [String], front: Bool) -> [DTCInfo] {
        let titles = ["Circuit Malfunction", "Low Voltage", "High Voltage", "Slow Response", "No Activity Detected", "Heater Circuit Malfunction"]
        var out: [DTCInfo] = []
        for (i, code) in codes.enumerated() {
            let causes: [String]
            let fixes: [String]
            switch i {
            case 0:
                causes = ["Damaged or melted sensor wiring", "Corroded connector", "Failed sensor"]
                fixes = ["Inspect the harness and connector, especially near the exhaust.", "Check for exhaust leaks near the sensor.", "Replace the sensor if its signal is flat or erratic."]
            case 1:
                causes = ["Engine running lean (vacuum leak, low fuel pressure, weak injector)", "Exhaust leak ahead of the sensor", "Failed or contaminated sensor", "Shorted signal wire"]
                fixes = ["Check live fuel trims - high positive trims point to a lean condition, not a bad sensor.", "Smoke-test or spray-test for vacuum/intake leaks.", "Inspect the exhaust upstream of the sensor for leaks.", "Replace the sensor only if trims are normal."]
            case 2:
                causes = ["Engine running rich (leaking injector, stuck purge valve, high fuel pressure)", "Contaminated sensor (silicone, coolant, oil)", "Signal wire shorted to voltage"]
                fixes = ["Check live fuel trims - strongly negative trims point to a rich condition.", "Inspect air filter and fuel-pressure regulator.", "Check the sensor for contamination and the wiring for shorts.", "Replace the sensor if fuel mixture is confirmed normal."]
            case 3:
                causes = ["Aged sensor (common near 100k miles)", "Contamination from oil, coolant or silicone", "Exhaust leak", "Wiring resistance or poor connection"]
                fixes = ["Graph the sensor live - a healthy upstream sensor swings quickly between ~0.1 V and ~0.9 V.", "Fix any exhaust leaks first.", "Replace with an OEM-quality (Denso/NTK) sensor."]
            case 4:
                causes = ["Open circuit in the sensor or harness", "Failed sensor or failed heater", "Blown heater fuse"]
                fixes = ["Check connector and wiring continuity.", "Check the heater fuse and heater resistance.", "Replace the sensor."]
            default:
                causes = ["Failed heater element in the sensor", "Blown heater fuse or relay", "Open or shorted heater wiring", "Corroded connector"]
                fixes = ["Check the heater fuse.", "Measure heater resistance across the sensor heater pins against the Toyota spec.", "Check for battery voltage and ground at the heater connector.", "Replace the sensor if the heater is open."]
            }
            out.append(DTCInfo(
                code: code, title: "O2 Sensor \(titles[i]) (\(sensor))",
                severity: front ? .moderate : .minor, drive: okDrive, causes: causes, fixes: fixes,
                toyota: front ? "An upstream sensor on a truck this old is likely original - confirm the fuel mixture before spending money on a sensor." : nil))
        }
        return out
    }

    // MARK: Hand-written entries

    private static var base: [DTCInfo] {
        [
        DTCInfo(code: "P0100", title: "Air Flow Meter Circuit Malfunction", severity: .moderate, drive: careDrive,
                causes: ["Unplugged or corroded sensor connector", "Damaged wiring", "Failed air flow meter"],
                fixes: ["Inspect the connector and harness.", "Check the sensor power/ground per the Toyota manual.", "Clean a hot-wire MAF only with proper MAF cleaner.", "Replace the meter if signal is out of range."]),
        DTCInfo(code: "P0101", title: "Air Flow Meter Range/Performance", severity: .moderate, drive: okDrive,
                causes: ["Air leak after the meter (cracked intake boot)", "Dirty or failing air flow meter", "Clogged air filter or restricted intake", "Exhaust restriction"],
                fixes: ["Inspect the intake duct between the meter and throttle body for cracks.", "Replace the air filter if dirty.", "Clean the meter with proper cleaner.", "Compare live airflow at idle with expected (roughly 1 g/s per litre of displacement)."],
                toyota: "Cracked rubber intake boots are a classic cause on these trucks."),
        DTCInfo(code: "P0102", title: "Air Flow Meter Low Input", severity: .moderate, drive: okDrive,
                causes: ["Open circuit or poor connection", "Failed meter"], fixes: ["Check connector and wiring.", "Replace the meter if the wiring tests good."]),
        DTCInfo(code: "P0103", title: "Air Flow Meter High Input", severity: .moderate, drive: okDrive,
                causes: ["Shorted wiring", "Failed meter"], fixes: ["Check the harness for shorts.", "Replace the meter if the wiring tests good."]),
        DTCInfo(code: "P0105", title: "Manifold Pressure / Barometric Circuit Malfunction", severity: .moderate, drive: okDrive,
                causes: ["Vacuum hose to the sensor cracked or off", "Sensor connector or wiring fault", "Failed sensor"],
                fixes: ["Check the vacuum line to the sensor.", "Inspect the connector and wiring.", "Replace the sensor."]),
        DTCInfo(code: "P0106", title: "Manifold Pressure Sensor Range/Performance", severity: .moderate, drive: okDrive,
                causes: ["Vacuum leak", "Clogged sensor hose", "Failed sensor"], fixes: ["Check vacuum hose.", "Compare live MAP with a vacuum gauge.", "Replace the sensor."]),
        DTCInfo(code: "P0107", title: "Manifold Pressure Sensor Low Input", severity: .moderate, drive: okDrive,
                causes: ["Open/short in the circuit", "Failed sensor"], fixes: ["Check wiring and 5V reference.", "Replace the sensor."]),
        DTCInfo(code: "P0108", title: "Manifold Pressure Sensor High Input", severity: .moderate, drive: okDrive,
                causes: ["Shorted wiring", "Failed sensor"], fixes: ["Check wiring.", "Replace the sensor."]),
        DTCInfo(code: "P0110", title: "Intake Air Temperature Circuit Malfunction", severity: .minor, drive: okDrive,
                causes: ["Connector or wiring problem", "Failed IAT sensor"], fixes: ["Check connector and wiring.", "Replace the sensor."]),
        DTCInfo(code: "P0112", title: "Intake Air Temperature Sensor Low Input (reads hot)", severity: .minor, drive: okDrive,
                causes: ["Signal wire shorted to ground", "Failed sensor"], fixes: ["Check wiring.", "Replace the sensor."]),
        DTCInfo(code: "P0113", title: "Intake Air Temperature Sensor High Input (reads cold)", severity: .minor, drive: okDrive,
                causes: ["Open circuit or unplugged sensor", "Failed sensor"], fixes: ["Check connector and wiring.", "Replace the sensor."]),
        DTCInfo(code: "P0115", title: "Engine Coolant Temperature Circuit Malfunction", severity: .moderate, drive: careDrive,
                causes: ["Connector or wiring fault", "Failed coolant temperature sensor"],
                fixes: ["Check connector and wiring.", "Compare the live reading with a known temperature (cold engine = ambient).", "Replace the sensor."]),
        DTCInfo(code: "P0116", title: "Coolant Temperature Range/Performance", severity: .minor, drive: okDrive,
                causes: ["Thermostat stuck open", "Failing temperature sensor", "Low coolant"], fixes: ["Check coolant level.", "Check thermostat operation.", "Replace the sensor if its reading doesn't match reality."]),
        DTCInfo(code: "P0117", title: "Coolant Temperature Sensor Low Input (reads hot)", severity: .moderate, drive: careDrive,
                causes: ["Signal wire shorted to ground", "Failed sensor"], fixes: ["Check wiring.", "Replace the sensor."],
                toyota: "A false-hot reading makes the ECU run rich and cooling fans run constantly."),
        DTCInfo(code: "P0118", title: "Coolant Temperature Sensor High Input (reads cold)", severity: .moderate, drive: careDrive,
                causes: ["Open circuit or unplugged sensor", "Failed sensor"], fixes: ["Check connector and wiring.", "Replace the sensor."],
                toyota: "A false-cold reading causes hard hot-starts and poor mileage because the ECU keeps enriching the mixture."),
        DTCInfo(code: "P0120", title: "Throttle Position Sensor Circuit Malfunction", severity: .moderate, drive: careDrive,
                causes: ["Worn throttle position sensor", "Wiring/connector fault"], fixes: ["Check connector and wiring.", "Check the sensor sweep with a meter or live data (smooth 0-100%).", "Replace the sensor."]),
        DTCInfo(code: "P0121", title: "Throttle Position Sensor Range/Performance", severity: .moderate, drive: okDrive,
                causes: ["Worn sensor track", "Sticky throttle plate / carbon build-up"], fixes: ["Clean the throttle body.", "Check the sensor sweep.", "Replace the sensor."]),
        DTCInfo(code: "P0122", title: "Throttle Position Sensor Low Input", severity: .moderate, drive: okDrive,
                causes: ["Open circuit", "Failed sensor"], fixes: ["Check wiring.", "Replace the sensor."]),
        DTCInfo(code: "P0123", title: "Throttle Position Sensor High Input", severity: .moderate, drive: okDrive,
                causes: ["Short to voltage", "Failed sensor"], fixes: ["Check wiring.", "Replace the sensor."]),
        DTCInfo(code: "P0125", title: "Insufficient Coolant Temperature for Closed-Loop Fuel Control", severity: .minor, drive: okDrive,
                causes: ["Thermostat stuck open", "Low coolant", "Faulty coolant temperature sensor"],
                fixes: ["Replace the thermostat (cheap and the most common fix).", "Top off and bleed the cooling system.", "Verify the sensor reading against a known temperature."],
                toyota: "Mileage drops and the heater blows lukewarm when the thermostat is stuck open."),
        DTCInfo(code: "P0128", title: "Coolant Thermostat Below Regulating Temperature", severity: .minor, drive: okDrive,
                causes: ["Thermostat stuck open", "Low coolant", "Faulty coolant temperature sensor"],
                fixes: ["Replace the thermostat with an OEM-quality part.", "Check coolant level."]),
        DTCInfo(code: "P0171", title: "System Too Lean (Bank 1)", severity: .moderate, drive: okDrive,
                causes: ["Vacuum or intake leak (cracked intake boot, brittle hoses, PCV hose)", "Dirty or failing air flow meter", "Weak fuel pump or clogged fuel filter/strainer", "Exhaust leak before the upstream O2 sensor", "Worn O2 sensor"],
                fixes: ["Check live fuel trims - high positive LTFT confirms a lean condition.", "Inspect the intake boot and vacuum/PCV hoses for cracks; smoke-test if available.", "Clean the air flow meter and check airflow at idle.", "Test fuel pressure.", "Check for exhaust leaks, then evaluate the O2 sensor."],
                toyota: "On 20+ year old Toyotas the cracked rubber intake boot and aged vacuum hoses cause most lean codes."),
        DTCInfo(code: "P0172", title: "System Too Rich (Bank 1)", severity: .moderate, drive: okDrive,
                causes: ["Leaking or stuck-open injector", "Clogged air filter", "Stuck-open EVAP purge valve", "High fuel pressure / bad regulator", "Failing O2 sensor"],
                fixes: ["Check live fuel trims - strongly negative LTFT confirms rich.", "Replace a dirty air filter.", "Check the EVAP purge valve and fuel-pressure regulator (oil or fuel in the vacuum hose).", "Check injectors for leaking."]),
        DTCInfo(code: "P0174", title: "System Too Lean (Bank 2)", severity: .moderate, drive: okDrive,
                causes: ["Vacuum or intake leak", "Dirty air flow meter", "Low fuel pressure", "Exhaust leak before the sensor"],
                fixes: ["If P0171 is also set, look at common causes: intake boot, PCV, air flow meter, fuel pressure.", "If only bank 2: check bank-2 vacuum lines, injectors and the bank-2 O2 sensor."],
                toyota: "V6 only. Both banks lean together nearly always means an intake leak or air-flow problem, not an O2 sensor."),
        DTCInfo(code: "P0175", title: "System Too Rich (Bank 2)", severity: .moderate, drive: okDrive,
                causes: ["Leaking injector", "Clogged air filter", "Stuck-open purge valve", "High fuel pressure"], fixes: ["Check live trims.", "Check air filter, purge valve and fuel-pressure regulator."]),
        DTCInfo(code: "P0300", title: "Random / Multiple Cylinder Misfire", severity: .severe,
                drive: "If the check-engine light is FLASHING, stop driving - raw fuel can destroy the catalytic converter. Steady light: drive gently and fix soon.",
                causes: ["Worn spark plugs or plug wires", "Failing coil/igniter or worn distributor cap and rotor (where fitted)", "Vacuum leak or lean condition", "Low fuel pressure / clogged filter", "EGR stuck open", "Low compression"],
                fixes: ["Replace spark plugs and inspect wires/cap/rotor if they are old.", "Check fuel trims for a lean condition and look for vacuum leaks.", "Test fuel pressure.", "Check the EGR valve for sticking.", "Do a compression test if the above are fine."]),
        DTCInfo(code: "P0325", title: "Knock Sensor Circuit Malfunction", severity: .minor, drive: okDrive,
                causes: ["Damaged wiring or connector", "Failed knock sensor", "Loose sensor mounting"], fixes: ["Check wiring and torque of the sensor bolt.", "Replace the sensor."]),
        DTCInfo(code: "P0335", title: "Crankshaft Position Sensor Circuit Malfunction", severity: .severe, drive: stopDrive,
                causes: ["Failed crank position sensor", "Damaged wiring", "Damaged reluctor ring"], fixes: ["Check connector and wiring.", "Check sensor air gap/condition.", "Replace the sensor."],
                toyota: "Can cause stalling and no-start."),
        DTCInfo(code: "P0340", title: "Camshaft Position Sensor Circuit Malfunction", severity: .moderate, drive: careDrive,
                causes: ["Failed cam position sensor / distributor pickup", "Wiring fault", "Timing issue"], fixes: ["Check wiring and connector.", "Test the sensor per the Toyota manual.", "Replace the sensor.", "Verify timing is correct if recently serviced."]),
        DTCInfo(code: "P0351", title: "Ignition Coil/Igniter 'A' Primary Circuit", severity: .severe, drive: careDrive,
                causes: ["Failed igniter or coil", "Wiring or connector fault"], fixes: ["Check connectors and grounds.", "Test the igniter/coil.", "Replace the failed part."]),
        DTCInfo(code: "P0401", title: "EGR Flow Insufficient", severity: .minor, drive: okDrive,
                causes: ["Clogged EGR passages (carbon)", "Stuck EGR valve", "Vacuum hose/modulator fault", "Faulty EGR temperature sensor"],
                fixes: ["Clean the EGR passages and valve.", "Check vacuum lines and the vacuum modulator.", "Test the EGR valve and EGR temperature sensor."]),
        DTCInfo(code: "P0402", title: "EGR Flow Excessive", severity: .moderate, drive: okDrive,
                causes: ["EGR valve stuck open", "Vacuum control fault"], fixes: ["Check for rough idle that smooths when the EGR vacuum line is blocked.", "Clean or replace the EGR valve."]),
        DTCInfo(code: "P0403", title: "EGR Circuit Malfunction", severity: .minor, drive: okDrive,
                causes: ["EGR solenoid/vacuum switching valve fault", "Wiring fault"], fixes: ["Check connectors and wiring.", "Test the solenoid.", "Replace if out of spec."]),
        DTCInfo(code: "P0420", title: "Catalyst Efficiency Below Threshold (Bank 1)", severity: .moderate, drive: okDrive,
                causes: ["Aged or damaged catalytic converter", "Exhaust leak near the sensors", "Failing downstream O2 sensor", "Engine misfire or rich/lean condition damaging the cat"],
                fixes: ["Fix any misfire, fuel-trim or exhaust-leak problems first.", "Compare the live B1S2 with B1S1 - a downstream sensor that mirrors the upstream one points to a worn cat.", "Replace the downstream O2 sensor only if it is slow or flat.", "Replace the catalytic converter as a last step."],
                toyota: "Check for exhaust leaks and rule out the sensors before buying a catalytic converter."),
        DTCInfo(code: "P0430", title: "Catalyst Efficiency Below Threshold (Bank 2)", severity: .moderate, drive: okDrive,
                causes: ["Aged catalytic converter", "Exhaust leak", "Failing downstream sensor", "Misfire or fuel problem"], fixes: ["Same process as P0420 for bank 2."]),
        DTCInfo(code: "P0440", title: "EVAP System Malfunction", severity: .minor, drive: "Safe to drive.",
                causes: ["Loose or faulty fuel cap", "Cracked EVAP hose", "Failed purge or vent valve", "Charcoal canister fault"], fixes: ["Tighten or replace the fuel cap.", "Inspect hoses and valves.", "Smoke-test the EVAP system."]),
        DTCInfo(code: "P0441", title: "EVAP Purge Flow Incorrect", severity: .minor, drive: "Safe to drive.",
                causes: ["Stuck purge valve", "Blocked or cracked hose"], fixes: ["Test the purge valve.", "Check hoses."]),
        DTCInfo(code: "P0442", title: "EVAP System Small Leak", severity: .minor, drive: "Safe to drive.",
                causes: ["Loose or worn fuel cap", "Cracked hose or filler neck", "Leaking valve or canister"], fixes: ["Replace the fuel cap first - it is the cheapest and most common cause.", "Inspect hoses; smoke-test for the leak."]),
        DTCInfo(code: "P0443", title: "EVAP Purge Valve Circuit Malfunction", severity: .minor, drive: "Safe to drive.",
                causes: ["Failed purge valve", "Wiring fault"], fixes: ["Check wiring and connector.", "Replace the valve."]),
        DTCInfo(code: "P0446", title: "EVAP Vent Control Circuit Malfunction", severity: .minor, drive: "Safe to drive.",
                causes: ["Failed vent valve", "Blocked vent line", "Wiring fault"], fixes: ["Check wiring.", "Test or replace the vent valve."]),
        DTCInfo(code: "P0455", title: "EVAP System Large Leak", severity: .minor, drive: "Safe to drive.",
                causes: ["Fuel cap missing or loose", "Disconnected or cracked hose", "Damaged filler neck"], fixes: ["Check the fuel cap first.", "Inspect all EVAP hoses and the filler neck."]),
        DTCInfo(code: "P0456", title: "EVAP System Very Small Leak", severity: .info, drive: "Safe to drive.",
                causes: ["Aging fuel cap seal", "Tiny leak in a hose or valve"], fixes: ["Replace the fuel cap.", "Smoke-test if it returns."]),
        DTCInfo(code: "P0500", title: "Vehicle Speed Sensor Malfunction", severity: .moderate, drive: okDrive,
                causes: ["Failed speed sensor", "Wiring fault", "Faulty instrument cluster signal"], fixes: ["Check live speed against the speedometer.", "Check the sensor and wiring.", "Replace the sensor."]),
        DTCInfo(code: "P0505", title: "Idle Control System Malfunction", severity: .moderate, drive: okDrive,
                causes: ["Carbon in the throttle body or idle air passages", "Vacuum leak", "Faulty idle air control valve"], fixes: ["Clean the throttle body and idle passages.", "Look for vacuum leaks.", "Test or replace the idle control valve."]),
        DTCInfo(code: "P0506", title: "Idle RPM Lower Than Expected", severity: .minor, drive: okDrive,
                causes: ["Dirty throttle body/idle circuit", "Vacuum leak", "Weak idle control valve"], fixes: ["Clean throttle body.", "Check for vacuum leaks.", "Reset idle after cleaning."]),
        DTCInfo(code: "P0507", title: "Idle RPM Higher Than Expected", severity: .minor, drive: okDrive,
                causes: ["Vacuum leak", "Sticking throttle or idle control valve", "Cracked intake boot"], fixes: ["Check vacuum hoses and intake boot.", "Clean throttle body.", "Check idle control valve."]),
        DTCInfo(code: "P0560", title: "System Voltage Malfunction", severity: .moderate, drive: careDrive,
                causes: ["Weak battery or alternator", "Loose or corroded battery terminals", "Poor grounds"], fixes: ["Test the battery and charging voltage (should be ~13.5-14.7 V running).", "Clean terminals and grounds."]),
        DTCInfo(code: "P0705", title: "Transmission Range Sensor Circuit Malfunction", severity: .moderate, drive: careDrive,
                causes: ["Misadjusted or failed neutral start / range switch", "Wiring fault"], fixes: ["Check shifter linkage adjustment.", "Adjust or replace the switch."]),
        DTCInfo(code: "P0710", title: "Transmission Fluid Temperature Sensor Circuit", severity: .minor, drive: okDrive,
                causes: ["Failed sensor", "Wiring fault"], fixes: ["Check wiring.", "Replace the sensor."]),
        DTCInfo(code: "P0715", title: "Input/Turbine Speed Sensor Circuit", severity: .moderate, drive: careDrive,
                causes: ["Failed speed sensor", "Wiring fault", "Internal transmission wear"], fixes: ["Check wiring.", "Replace the sensor.", "Check fluid condition."]),
        DTCInfo(code: "P0720", title: "Output Speed Sensor Circuit Malfunction", severity: .moderate, drive: careDrive,
                causes: ["Failed sensor", "Wiring fault"], fixes: ["Check wiring.", "Replace the sensor."]),
        DTCInfo(code: "P0730", title: "Incorrect Gear Ratio", severity: .severe, drive: stopDrive,
                causes: ["Low or burnt fluid", "Worn clutches", "Failed solenoid"], fixes: ["Check fluid level and condition.", "Service the transmission.", "Have it diagnosed by a transmission specialist."]),
        DTCInfo(code: "P0740", title: "Torque Converter Clutch Circuit Malfunction", severity: .moderate, drive: careDrive,
                causes: ["Failed TCC solenoid", "Wiring fault", "Dirty or low fluid"], fixes: ["Check fluid.", "Check wiring and solenoid."]),
        DTCInfo(code: "P0741", title: "Torque Converter Clutch Performance/Stuck Off", severity: .moderate, drive: careDrive,
                causes: ["Worn TCC", "Dirty fluid", "Solenoid fault"], fixes: ["Change the fluid and filter.", "Test the solenoid."]),
        DTCInfo(code: "P0750", title: "Shift Solenoid 'A' Malfunction", severity: .moderate, drive: careDrive,
                causes: ["Failed shift solenoid", "Wiring fault", "Dirty fluid"], fixes: ["Check wiring.", "Replace the solenoid.", "Change the fluid and filter."]),
        DTCInfo(code: "P0755", title: "Shift Solenoid 'B' Malfunction", severity: .moderate, drive: careDrive,
                causes: ["Failed shift solenoid", "Wiring fault", "Dirty fluid"], fixes: ["Check wiring.", "Replace the solenoid.", "Change the fluid and filter."]),
        DTCInfo(code: "P1135", title: "Air/Fuel Sensor Heater Circuit - Bank 1 Sensor 1 (Toyota-specific)", severity: .moderate, drive: okDrive,
                causes: ["Failed sensor heater", "Blown heater fuse", "Wiring/connector fault"], fixes: ["Check the heater fuse.", "Measure heater resistance.", "Replace the sensor."],
                toyota: "Pre-2002 Toyotas report some sensor heater faults with this P11xx code - confirm in the factory manual for your engine."),
        DTCInfo(code: "P1335", title: "Crankshaft Position Sensor - No Signal While Running (Toyota-specific)", severity: .severe, drive: stopDrive,
                causes: ["Failed crank position sensor", "Wiring fault", "Damaged reluctor"], fixes: ["Check wiring and connector.", "Replace the sensor."])
        ]
    }
}
