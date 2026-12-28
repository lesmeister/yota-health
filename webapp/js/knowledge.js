"use strict";
// Vehicles, maintenance, known issues, the trouble-code library, and the health
// rule engine. Ported from the Python app. Works fully offline.
window.YH = window.YH || {};
(function (YH) {
  const INFO = 0, MINOR = 1, MODERATE = 2, SEVERE = 3;
  const SEV_LABEL = ["Info", "Minor", "Moderate", "Severe"];
  const SEV_PENALTY = [0, 5, 12, 25];

  // ---- engines / vehicles ---------------------------------------------
  const ENGINES = {
    "2rz": { label: "2.4L 2RZ-FE (I4)", disp: 2.4, belt: false, v6: false, banks: 1 },
    "3rz": { label: "2.7L 3RZ-FE (I4)", disp: 2.7, belt: false, v6: false, banks: 1 },
    "5vz": { label: "3.4L 5VZ-FE (V6)", disp: 3.4, belt: true, v6: true, banks: 2 },
    "2uz": { label: "4.7L 2UZ-FE (V8)", disp: 4.7, belt: true, v6: false, banks: 2 },
    "1gr": { label: "4.0L 1GR-FE (V6)", disp: 4.0, belt: false, v6: true, banks: 2 },
  };
  const eng = k => ENGINES[k] || ENGINES["3rz"];
  const engDisp = k => eng(k).disp;
  const engBelt = k => eng(k).belt;
  const engTwoBanks = k => eng(k).banks >= 2;

  const M = (id, name, miles, months, note, applies) => ({ id, name, miles, months, note, applies });
  const ALL_TRUE = () => true;
  const MAINT = [
    M("oil", "Engine oil & filter", 5000, 6, "Check the level every fuel stop - high-mileage engines burn some oil.", ALL_TRUE),
    M("rotate", "Rotate tires, check pressure & tread", 5000, 6, "Uneven wear points to worn steering/suspension parts or bad alignment.", ALL_TRUE),
    M("air", "Engine air filter", 30000, 24, "A clogged filter hurts power and can skew fuel trims.", ALL_TRUE),
    M("plugs", "Spark plugs", 60000, null, "Use the exact OEM-spec plug (NGK/Denso). Inspect wires/cap/rotor where fitted.", ALL_TRUE),
    M("coolant", "Coolant drain & fill", 30000, 36, "Replace hoses and thermostat when due - rubber this age fails without warning.", ALL_TRUE),
    M("atf", "Automatic transmission fluid", 30000, 36, "Drain & fill (not a pressure flush on neglected units). Skip if manual.", ALL_TRUE),
    M("diff", "Differential & transfer case fluid", 30000, 36, "Front and rear diffs; transfer case on 4WD trucks.", ALL_TRUE),
    M("brakefluid", "Brake fluid flush", null, 24, "Brake fluid absorbs moisture and corrodes calipers and ABS parts.", ALL_TRUE),
    M("brakes", "Brake pads/rotors/lines inspection", 15000, 12, "Look closely at steel brake lines for rust, especially in salted regions.", ALL_TRUE),
    M("timingbelt", "Timing belt + tensioner + water pump", 90000, 108, "Belt engines only (3.4L V6, 4.7L V8). Replace as a kit; don't stretch the interval. The 4.0L V6 and four-cylinders use a maintenance-free chain.", engBelt),
    M("belts", "Drive belts & hoses inspection", 30000, 12, "Look for cracks, glazing, soft or swollen hoses.", ALL_TRUE),
    M("pcv", "PCV valve & hoses", 60000, null, "A stuck PCV or cracked hose causes oil leaks and lean codes (P0171/P0174).", ALL_TRUE),
    M("throttle", "Clean throttle body / idle air passages", 60000, null, "Carbon build-up causes rough or hunting idle. Never clean a hot engine.", ALL_TRUE),
    M("o2", "Upstream O2 sensor(s)", 100000, null, "Narrowband sensors get lazy with age. Replace if the Health Check shows sluggish switching.", ALL_TRUE),
    M("battery", "Battery load test / replacement", null, 48, "Test every year after year 3. Clean terminals and check ground straps.", ALL_TRUE),
    M("steering", "Ball joints, tie rods, CV boots, steering play", 30000, 12, "Torn CV boots and loose tie rods are cheap to fix early and costly later.", ALL_TRUE),
    M("frame", "Frame & undercarriage rust inspection", null, 12, "Tap the frame near the rear spring hangers and cross-members. Soft/flaking metal = get it checked.", ALL_TRUE),
  ];

  function maintenanceStatus(engine, odometer, records, now) {
    now = now || new Date();
    const out = [];
    for (const it of MAINT) {
      if (!it.applies(engine)) continue;
      let last = null;
      for (const r of records) if (r.item_id === it.id) { if (!last || r.date > last.date) last = r; }
      if (!last) { out.push({ id: it.id, name: it.name, note: it.note, state: "unknown", miles_left: null, months_left: null, miles: it.miles, months: it.months, last: null }); continue; }
      let milesLeft = null;
      if (it.miles != null) milesLeft = it.miles - Math.max(0, odometer - (last.odometer | 0));
      let monthsLeft = null;
      if (it.months != null) { const d = new Date(last.date); const elapsed = (now.getFullYear() - d.getFullYear()) * 12 + (now.getMonth() - d.getMonth()); monthsLeft = it.months - elapsed; }
      let state = "ok";
      if ((milesLeft != null && milesLeft <= 0) || (monthsLeft != null && monthsLeft <= 0)) state = "overdue";
      else { if (milesLeft != null && it.miles && milesLeft <= it.miles / 10) state = "soon"; if (monthsLeft != null && monthsLeft <= 1) state = "soon"; }
      out.push({ id: it.id, name: it.name, note: it.note, state, miles_left: milesLeft, months_left: monthsLeft, miles: it.miles, months: it.months, last });
    }
    const rank = { overdue: 0, soon: 1, ok: 2, unknown: 3 };
    out.sort((a, b) => rank[a.state] - rank[b.state]);
    return out;
  }

  function knownIssues(engine, model) {
    model = (model || "").toLowerCase();
    const items = [
      { title: "Frame rust", detail: "These generations of Tacoma, 4Runner and Tundra are well known for frame rust - a $3.4B class-action settlement covered frame inspection and replacement on affected trucks (Tundra 2000-2003 hit hardest). Ask a Toyota dealer whether your VIN was covered, inspect yearly, and consider undercoating." },
      { title: "Front lower ball joints", detail: "A recall covered front lower ball joints on 2004-2006 Tundra/Sequoia and the related Tacoma/4Runner of this era (inadequate housing hardness, risk of separation). Check for clunking or loose steering; confirm the recall was done for your VIN." },
      { title: "Cracked intake air-duct boot", detail: "The rubber duct between the air flow meter and throttle body cracks with age and leaks unmetered air. Symptoms: lean codes (P0171/P0174), rough or high idle. Flex it by hand and look for splits on the underside." },
      { title: "Aged vacuum and PCV hoses", detail: "Brittle rubber is the most common root cause of lean codes and idle problems on 20+ year old Toyotas. Replace suspect hoses rather than patching them." },
      { title: "Original-age O2 sensors and catalytic converter", detail: "If the sensors are original they are well past service life. Rule out sensors and exhaust leaks before blaming the catalytic converter (P0420). The V6/V8 have two banks, so there are upstream and downstream sensors on each side." },
    ];
    if (engBelt(engine)) items.push({ title: "Timing belt interval", detail: "This engine uses a timing belt. Replace belt, tensioner, idler and water pump together on schedule - if you have no proof it was done, assume it wasn't." });
    if (engine === "5vz") items.push({ title: "5VZ-FE: EGR passage carbon", detail: "Clogged EGR passages commonly trigger P0401 on this engine. Cleaning the passages is often enough - replace the valve only if it tests bad." });
    if (engine === "2rz" || engine === "3rz") items.push({ title: "Idle air control & throttle body deposits", detail: "A gummed-up throttle body or idle circuit causes surging, cold stalling, or a hunting idle. Clean before replacing parts." });
    if (model.includes("tundra")) items.push({ title: "Tundra: radiator / transmission (automatics)", detail: "The original-style radiator can fail internally and let coolant into the automatic transmission fluid ('strawberry milkshake'), which destroys the transmission. Watch for coolant loss, overheating or ATF discoloration; many owners fit an upgraded radiator." });
    return items;
  }

  const TIPS = [
    "Let the engine warm up with gentle driving before heavy throttle - skip long idling.",
    "Frequent short trips never fully warm the engine and build moisture and sludge. Take a longer drive regularly.",
    "Check oil and coolant levels monthly. A slow drop is an early warning of leaks or burning.",
    "Don't ignore a flashing check-engine light - misfires can destroy the catalytic converter quickly.",
    "Fix small leaks and codes early; neglected lean/rich conditions wear out O2 sensors and the catalyst.",
    "Keep tires inflated and aligned; it protects the drivetrain and improves mileage.",
    "Use quality fuel and inspect fuel lines / replace the filter if you see stumbling or hard starts.",
    "Wash the undercarriage after winter salt exposure and touch up rust early.",
  ];

  // ---- DTC database ----------------------------------------------------
  const OK = "Usually fine to drive short-term, but get it fixed soon.";
  const CARE = "Drive gently and diagnose soon - ignoring it can cause further damage.";
  const STOP = "Avoid driving until this is diagnosed.";
  const MIS = "If the check-engine light is FLASHING, stop driving - raw fuel can destroy the catalytic converter. Steady light: drive gently and fix soon.";
  const D = (code, title, severity, drive, causes, fixes, toyota) => ({ code, title, severity, drive, causes, fixes, toyota: toyota || null });

  function o2Group(sensor, codes, front) {
    const titles = ["Circuit Malfunction", "Low Voltage", "High Voltage", "Slow Response", "No Activity Detected", "Heater Circuit Malfunction"];
    const out = [];
    codes.forEach((code, i) => {
      let causes, fixes;
      if (i === 0) { causes = ["Damaged or melted sensor wiring", "Corroded connector", "Failed sensor"]; fixes = ["Inspect the harness and connector, especially near the exhaust.", "Check for exhaust leaks near the sensor.", "Replace the sensor if its signal is flat or erratic."]; }
      else if (i === 1) { causes = ["Engine running lean (vacuum leak, low fuel pressure, weak injector)", "Exhaust leak ahead of the sensor", "Failed or contaminated sensor", "Shorted signal wire"]; fixes = ["Check live fuel trims - high positive trims point to a lean condition, not a bad sensor.", "Smoke-test or spray-test for vacuum/intake leaks.", "Inspect the exhaust upstream of the sensor for leaks.", "Replace the sensor only if trims are normal."]; }
      else if (i === 2) { causes = ["Engine running rich (leaking injector, stuck purge valve, high fuel pressure)", "Contaminated sensor (silicone, coolant, oil)", "Signal wire shorted to voltage"]; fixes = ["Check live fuel trims - strongly negative trims point to a rich condition.", "Inspect air filter and fuel-pressure regulator.", "Check the sensor for contamination and the wiring for shorts.", "Replace the sensor if the mixture is confirmed normal."]; }
      else if (i === 3) { causes = ["Aged sensor (common near 100k miles)", "Contamination from oil, coolant or silicone", "Exhaust leak", "Wiring resistance or poor connection"]; fixes = ["Graph the sensor live - a healthy upstream sensor swings quickly between ~0.1 V and ~0.9 V.", "Fix any exhaust leaks first.", "Replace with an OEM-quality (Denso/NTK) sensor."]; }
      else if (i === 4) { causes = ["Open circuit in the sensor or harness", "Failed sensor or failed heater", "Blown heater fuse"]; fixes = ["Check connector and wiring continuity.", "Check the heater fuse and heater resistance.", "Replace the sensor."]; }
      else { causes = ["Failed heater element in the sensor", "Blown heater fuse or relay", "Open or shorted heater wiring", "Corroded connector"]; fixes = ["Check the heater fuse.", "Measure heater resistance across the sensor heater pins against the Toyota spec.", "Check for battery voltage and ground at the heater connector.", "Replace the sensor if the heater is open."]; }
      out.push(D(code, "O2 Sensor " + titles[i] + " (" + sensor + ")", front ? MODERATE : MINOR, OK, causes, fixes,
        front ? "An upstream sensor on a truck this old is likely original - confirm the fuel mixture before spending money on a sensor." : null));
    });
    return out;
  }

  const BASE = [
    D("P0100", "Air Flow Meter Circuit Malfunction", MODERATE, CARE, ["Unplugged or corroded sensor connector", "Damaged wiring", "Failed air flow meter"], ["Inspect the connector and harness.", "Check sensor power/ground per the manual.", "Clean a hot-wire MAF only with proper MAF cleaner.", "Replace the meter if signal is out of range."]),
    D("P0101", "Air Flow Meter Range/Performance", MODERATE, OK, ["Air leak after the meter (cracked intake boot)", "Dirty or failing air flow meter", "Clogged air filter or restricted intake", "Exhaust restriction"], ["Inspect the intake duct between meter and throttle body for cracks.", "Replace the air filter if dirty.", "Clean the meter with proper cleaner.", "Compare live airflow at idle (roughly 1 g/s per litre of displacement)."], "Cracked rubber intake boots are a classic cause on these trucks."),
    D("P0102", "Air Flow Meter Low Input", MODERATE, OK, ["Open circuit or poor connection", "Failed meter"], ["Check connector and wiring.", "Replace the meter if the wiring tests good."]),
    D("P0103", "Air Flow Meter High Input", MODERATE, OK, ["Shorted wiring", "Failed meter"], ["Check the harness for shorts.", "Replace the meter if the wiring tests good."]),
    D("P0105", "Manifold Pressure / Barometric Circuit Malfunction", MODERATE, OK, ["Vacuum hose to the sensor cracked or off", "Sensor connector or wiring fault", "Failed sensor"], ["Check the vacuum line to the sensor.", "Inspect the connector and wiring.", "Replace the sensor."]),
    D("P0110", "Intake Air Temperature Circuit Malfunction", MINOR, OK, ["Connector or wiring problem", "Failed IAT sensor"], ["Check connector and wiring.", "Replace the sensor."]),
    D("P0115", "Engine Coolant Temperature Circuit Malfunction", MODERATE, CARE, ["Connector or wiring fault", "Failed coolant temperature sensor"], ["Check connector and wiring.", "Compare the live reading with a known temperature (cold = ambient).", "Replace the sensor."]),
    D("P0116", "Coolant Temperature Range/Performance", MINOR, OK, ["Thermostat stuck open", "Failing temperature sensor", "Low coolant"], ["Check coolant level.", "Check thermostat operation.", "Replace the sensor if it disagrees with reality."]),
    D("P0117", "Coolant Temperature Sensor Low Input (reads hot)", MODERATE, CARE, ["Signal wire shorted to ground", "Failed sensor"], ["Check wiring.", "Replace the sensor."], "A false-hot reading makes the ECU run rich and cooling fans run constantly."),
    D("P0118", "Coolant Temperature Sensor High Input (reads cold)", MODERATE, CARE, ["Open circuit or unplugged sensor", "Failed sensor"], ["Check connector and wiring.", "Replace the sensor."], "A false-cold reading causes hard hot-starts and poor mileage because the ECU keeps enriching."),
    D("P0120", "Throttle Position Sensor Circuit Malfunction", MODERATE, CARE, ["Worn throttle position sensor", "Wiring/connector fault"], ["Check connector and wiring.", "Check the sensor sweep (smooth 0-100%).", "Replace the sensor."]),
    D("P0121", "Throttle Position Sensor Range/Performance", MODERATE, OK, ["Worn sensor track", "Sticky throttle plate / carbon build-up"], ["Clean the throttle body.", "Check the sensor sweep.", "Replace the sensor."]),
    D("P0125", "Insufficient Coolant Temperature for Closed-Loop Fuel Control", MINOR, OK, ["Thermostat stuck open", "Low coolant", "Faulty coolant temperature sensor"], ["Replace the thermostat (cheap and the most common fix).", "Top off and bleed the cooling system.", "Verify the sensor reading against a known temperature."], "Mileage drops and the heater blows lukewarm when the thermostat is stuck open."),
    D("P0128", "Coolant Thermostat Below Regulating Temperature", MINOR, OK, ["Thermostat stuck open", "Low coolant", "Faulty coolant temperature sensor"], ["Replace the thermostat with an OEM-quality part.", "Check coolant level."]),
    D("P0171", "System Too Lean (Bank 1)", MODERATE, OK, ["Vacuum or intake leak (cracked intake boot, brittle hoses, PCV hose)", "Dirty or failing air flow meter", "Weak fuel pump or clogged fuel filter/strainer", "Exhaust leak before the upstream O2 sensor", "Worn O2 sensor"], ["Check live fuel trims - high positive LTFT confirms lean.", "Inspect the intake boot and vacuum/PCV hoses for cracks; smoke-test if available.", "Clean the air flow meter and check airflow at idle.", "Test fuel pressure.", "Check for exhaust leaks, then evaluate the O2 sensor."], "On 20+ year old Toyotas the cracked intake boot and aged vacuum hoses cause most lean codes."),
    D("P0172", "System Too Rich (Bank 1)", MODERATE, OK, ["Leaking or stuck-open injector", "Clogged air filter", "Stuck-open EVAP purge valve", "High fuel pressure / bad regulator", "Failing O2 sensor"], ["Check live fuel trims - strongly negative LTFT confirms rich.", "Replace a dirty air filter.", "Check the EVAP purge valve and fuel-pressure regulator.", "Check injectors for leaking."]),
    D("P0174", "System Too Lean (Bank 2)", MODERATE, OK, ["Vacuum or intake leak", "Dirty air flow meter", "Low fuel pressure", "Exhaust leak before the sensor"], ["If P0171 is also set, look at common causes: intake boot, PCV, air flow meter, fuel pressure.", "If only bank 2: check bank-2 vacuum lines, injectors and the bank-2 O2 sensor."], "V6/V8 only. Both banks lean together nearly always means an intake leak, not an O2 sensor."),
    D("P0175", "System Too Rich (Bank 2)", MODERATE, OK, ["Leaking injector", "Clogged air filter", "Stuck-open purge valve", "High fuel pressure"], ["Check live trims.", "Check air filter, purge valve and fuel-pressure regulator."]),
    D("P0300", "Random / Multiple Cylinder Misfire", SEVERE, MIS, ["Worn spark plugs or plug wires", "Failing coil/igniter or worn cap and rotor", "Vacuum leak or lean condition", "Low fuel pressure / clogged filter", "EGR stuck open", "Low compression"], ["Replace spark plugs and inspect wires/cap/rotor if old.", "Check fuel trims for a lean condition and look for vacuum leaks.", "Test fuel pressure.", "Check the EGR valve for sticking.", "Do a compression test if the above are fine."]),
    D("P0325", "Knock Sensor Circuit Malfunction", MINOR, OK, ["Damaged wiring or connector", "Failed knock sensor", "Loose sensor mounting"], ["Check wiring and torque of the sensor bolt.", "Replace the sensor."]),
    D("P0335", "Crankshaft Position Sensor Circuit Malfunction", SEVERE, STOP, ["Failed crank position sensor", "Damaged wiring", "Damaged reluctor ring"], ["Check connector and wiring.", "Check sensor air gap/condition.", "Replace the sensor."], "Can cause stalling and no-start."),
    D("P0340", "Camshaft Position Sensor Circuit Malfunction", MODERATE, CARE, ["Failed cam position sensor / distributor pickup", "Wiring fault", "Timing issue"], ["Check wiring and connector.", "Test the sensor per the Toyota manual.", "Replace the sensor.", "Verify timing if recently serviced."]),
    D("P0351", "Ignition Coil/Igniter 'A' Primary Circuit", SEVERE, CARE, ["Failed igniter or coil", "Wiring or connector fault"], ["Check connectors and grounds.", "Test the igniter/coil.", "Replace the failed part."]),
    D("P0401", "EGR Flow Insufficient", MINOR, OK, ["Clogged EGR passages (carbon)", "Stuck EGR valve", "Vacuum hose/modulator fault", "Faulty EGR temperature sensor"], ["Clean the EGR passages and valve.", "Check vacuum lines and the vacuum modulator.", "Test the EGR valve and EGR temperature sensor."]),
    D("P0402", "EGR Flow Excessive", MODERATE, OK, ["EGR valve stuck open", "Vacuum control fault"], ["Check for rough idle that smooths when the EGR vacuum line is blocked.", "Clean or replace the EGR valve."]),
    D("P0420", "Catalyst Efficiency Below Threshold (Bank 1)", MODERATE, OK, ["Aged or damaged catalytic converter", "Exhaust leak near the sensors", "Failing downstream O2 sensor", "Misfire or rich/lean condition damaging the cat"], ["Fix any misfire, fuel-trim or exhaust-leak problems first.", "Compare live B1S2 with B1S1 - a downstream sensor that mirrors the upstream points to a worn cat.", "Replace the downstream O2 sensor only if it is slow or flat.", "Replace the catalytic converter as a last step."], "Check for exhaust leaks and rule out the sensors before buying a catalytic converter."),
    D("P0430", "Catalyst Efficiency Below Threshold (Bank 2)", MODERATE, OK, ["Aged catalytic converter", "Exhaust leak", "Failing downstream sensor", "Misfire or fuel problem"], ["Same process as P0420 for bank 2."]),
    D("P0440", "EVAP System Malfunction", MINOR, "Safe to drive.", ["Loose or faulty fuel cap", "Cracked EVAP hose", "Failed purge or vent valve", "Charcoal canister fault"], ["Tighten or replace the fuel cap.", "Inspect hoses and valves.", "Smoke-test the EVAP system."]),
    D("P0441", "EVAP Purge Flow Incorrect", MINOR, "Safe to drive.", ["Stuck purge valve", "Blocked or cracked hose"], ["Test the purge valve.", "Check hoses."]),
    D("P0442", "EVAP System Small Leak", MINOR, "Safe to drive.", ["Loose or worn fuel cap", "Cracked hose or filler neck", "Leaking valve or canister"], ["Replace the fuel cap first - cheapest and most common cause.", "Inspect hoses; smoke-test for the leak."]),
    D("P0446", "EVAP Vent Control Circuit Malfunction", MINOR, "Safe to drive.", ["Failed vent valve", "Blocked vent line", "Wiring fault"], ["Check wiring.", "Test or replace the vent valve."]),
    D("P0455", "EVAP System Large Leak", MINOR, "Safe to drive.", ["Fuel cap missing or loose", "Disconnected or cracked hose", "Damaged filler neck"], ["Check the fuel cap first.", "Inspect all EVAP hoses and the filler neck."]),
    D("P0456", "EVAP System Very Small Leak", INFO, "Safe to drive.", ["Aging fuel cap seal", "Tiny leak in a hose or valve"], ["Replace the fuel cap.", "Smoke-test if it returns."]),
    D("P0500", "Vehicle Speed Sensor Malfunction", MODERATE, OK, ["Failed speed sensor", "Wiring fault", "Faulty instrument cluster signal"], ["Check live speed against the speedometer.", "Check the sensor and wiring.", "Replace the sensor."]),
    D("P0505", "Idle Control System Malfunction", MODERATE, OK, ["Carbon in the throttle body or idle air passages", "Vacuum leak", "Faulty idle air control valve"], ["Clean the throttle body and idle passages.", "Look for vacuum leaks.", "Test or replace the idle control valve."]),
    D("P0506", "Idle RPM Lower Than Expected", MINOR, OK, ["Dirty throttle body/idle circuit", "Vacuum leak", "Weak idle control valve"], ["Clean throttle body.", "Check for vacuum leaks.", "Reset idle after cleaning."]),
    D("P0507", "Idle RPM Higher Than Expected", MINOR, OK, ["Vacuum leak", "Sticking throttle or idle control valve", "Cracked intake boot"], ["Check vacuum hoses and intake boot.", "Clean throttle body.", "Check idle control valve."]),
    D("P0560", "System Voltage Malfunction", MODERATE, CARE, ["Weak battery or alternator", "Loose or corroded battery terminals", "Poor grounds"], ["Test the battery and charging voltage (~13.5-14.7 V running).", "Clean terminals and grounds."]),
    D("P0705", "Transmission Range Sensor Circuit Malfunction", MODERATE, CARE, ["Misadjusted or failed neutral start / range switch", "Wiring fault"], ["Check shifter linkage adjustment.", "Adjust or replace the switch."]),
    D("P0710", "Transmission Fluid Temperature Sensor Circuit", MINOR, OK, ["Failed sensor", "Wiring fault"], ["Check wiring.", "Replace the sensor."]),
    D("P0715", "Input/Turbine Speed Sensor Circuit", MODERATE, CARE, ["Failed speed sensor", "Wiring fault", "Internal transmission wear"], ["Check wiring.", "Replace the sensor.", "Check fluid condition."]),
    D("P0720", "Output Speed Sensor Circuit Malfunction", MODERATE, CARE, ["Failed sensor", "Wiring fault"], ["Check wiring.", "Replace the sensor."]),
    D("P0730", "Incorrect Gear Ratio", SEVERE, STOP, ["Low or burnt fluid", "Worn clutches", "Failed solenoid"], ["Check fluid level and condition.", "Service the transmission.", "Have it diagnosed by a transmission specialist."]),
    D("P0740", "Torque Converter Clutch Circuit Malfunction", MODERATE, CARE, ["Failed TCC solenoid", "Wiring fault", "Dirty or low fluid"], ["Check fluid.", "Check wiring and solenoid."]),
    D("P0741", "Torque Converter Clutch Performance/Stuck Off", MODERATE, CARE, ["Worn TCC", "Dirty fluid", "Solenoid fault"], ["Change the fluid and filter.", "Test the solenoid."]),
    D("P0750", "Shift Solenoid 'A' Malfunction", MODERATE, CARE, ["Failed shift solenoid", "Wiring fault", "Dirty fluid"], ["Check wiring.", "Replace the solenoid.", "Change the fluid and filter."]),
    D("P0755", "Shift Solenoid 'B' Malfunction", MODERATE, CARE, ["Failed shift solenoid", "Wiring fault", "Dirty fluid"], ["Check wiring.", "Replace the solenoid.", "Change the fluid and filter."]),
    D("P1135", "Air/Fuel Sensor Heater Circuit - Bank 1 Sensor 1 (Toyota-specific)", MODERATE, OK, ["Failed sensor heater", "Blown heater fuse", "Wiring/connector fault"], ["Check the heater fuse.", "Measure heater resistance.", "Replace the sensor."], "Pre-2002 Toyotas report some sensor heater faults with this P11xx code - confirm in the manual."),
    D("P1300", "Igniter Circuit Malfunction (Toyota-specific)", SEVERE, CARE, ["Failed igniter/coil", "IGF signal wiring fault", "Poor ground"], ["Check connectors and grounds.", "Test the igniter/coil.", "Replace the failed part."], "Toyota reports ignition faults as P13xx on these trucks; see the FSM for the cylinder mapping."),
    D("P1335", "Crankshaft Position Sensor - No Signal While Running (Toyota-specific)", SEVERE, STOP, ["Failed crank position sensor", "Wiring fault", "Damaged reluctor"], ["Check wiring and connector.", "Replace the sensor."]),
  ];

  function buildTable() {
    let items = BASE.slice();
    items = items.concat(o2Group("Bank 1 Sensor 1", ["P0130", "P0131", "P0132", "P0133", "P0134", "P0135"], true));
    items = items.concat(o2Group("Bank 1 Sensor 2", ["P0136", "P0137", "P0138", "P0139", "P0140", "P0141"], false));
    items = items.concat(o2Group("Bank 2 Sensor 1", ["P0150", "P0151", "P0152", "P0153", "P0154", "P0155"], true));
    items = items.concat(o2Group("Bank 2 Sensor 2", ["P0156", "P0157", "P0158", "P0159", "P0160", "P0161"], false));
    for (let n = 1; n <= 6; n++) {
      items.push(D("P020" + n, "Injector Circuit Malfunction - Cylinder " + n, MODERATE, CARE,
        ["Injector connector unplugged or corroded", "Open or shorted injector coil", "Damaged wiring to the injector", "Failed ECU driver (rare)"],
        ["Check and re-seat the injector connector for cylinder " + n + ".", "Measure injector resistance against spec and compare with the others.", "Check the wiring for chafing at the intake manifold.", "Replace the injector if resistance is out of spec."]));
      items.push(D("P030" + n, "Cylinder " + n + " Misfire Detected", SEVERE, MIS,
        ["Worn spark plug or damaged plug wire on cylinder " + n, "Weak coil / igniter, or worn cap & rotor (where fitted)", "Clogged or leaking injector", "Vacuum leak near that cylinder", "Low compression (valves, rings, head gasket)"],
        ["Inspect plug and wire for cylinder " + n + "; replace plugs/wires if old.", "Swap the coil/wire with a neighbour - if the misfire follows, that part is bad.", "Check injector operation (stethoscope, resistance).", "Look for vacuum leaks, then do a compression test if it persists."]));
    }
    for (let n = 1; n <= 6; n++) {
      items.push(D("P130" + n, "Igniter Circuit Malfunction - No. " + n + " (Toyota-specific)", SEVERE, CARE,
        ["No ignition confirmation (IGF) signal back to the ECU", "Failed igniter / coil", "Open or shorted wiring or poor connector", "Weak battery or bad ground"],
        ["Check connectors and grounds at the igniter/coil.", "Test the igniter and coil per the Toyota manual.", "Check the IGF wire for continuity back to the ECU.", "Replace the failed igniter/coil."],
        "Pre-2002 Toyotas report ignition problems as P13xx codes; the number maps to a cylinder or coil group in the factory manual."));
    }
    const table = {};
    items.forEach(it => table[it.code] = it);
    return table;
  }
  const TABLE = buildTable();

  function generic(code) {
    const first = code[0] || "P";
    let system = "powertrain", manufacturer = false;
    if (first === "P") {
      const digit = code[1] || "0"; manufacturer = (digit === "1" || digit === "3");
      const block = code[2] || "";
      system = { "0": "fuel & air metering / auxiliary controls", "1": "fuel & air metering", "2": "injector circuits", "3": "ignition system / misfire", "4": "auxiliary emission controls", "5": "vehicle speed, idle control & inputs", "6": "computer & output circuits", "7": "transmission", "8": "transmission", "9": "transmission" }[block] || "powertrain";
    } else if (first === "C") system = "chassis (ABS/brakes/suspension)";
    else if (first === "B") system = "body (airbags, lighting, comfort)";
    else if (first === "U") system = "network / module communication";
    return D(code, (manufacturer ? "Toyota-specific" : "Generic") + " " + system + " code", MODERATE,
      "Unknown - treat as moderate until you know what it is.",
      ["This code isn't in the built-in library, so the exact meaning depends on the system above."],
      ["Look the code up in the Toyota factory repair manual (FSM) for your exact year/engine.", "Check the related sensor/actuator wiring and connectors first - most faults on trucks this age are connectors, grounds and vacuum leaks.", "Note the freeze-frame data - it records the conditions when the fault happened."],
      manufacturer ? "Manufacturer-specific P1xxx codes differ between makes; Toyota's meaning may not match other brands." : null);
  }

  function dtcInfo(code, engine) {
    const c = (code || "").toUpperCase();
    let found = TABLE[c] || generic(c);
    const d = Object.assign({}, found, { severity_label: SEV_LABEL[found.severity] });
    if ((c === "P0401" || c === "P0402") && engine === "5vz")
      d.toyota = "On the 5VZ-FE, carbon-clogged EGR passages are the usual culprit - clean them before replacing the valve.";
    return d;
  }

  // ---- health engine ---------------------------------------------------
  class DiagCollector {
    constructor() { this.series = {}; this.voltage = []; this._start = performance.now(); }
    add(pid, v) { (this.series[pid] = this.series[pid] || []).push([(performance.now() - this._start) / 1000, v]); }
    get totalSamples() { return Object.values(this.series).reduce((a, s) => a + s.length, 0); }
    stat(pid) {
      const s = this.series[pid]; if (!s || s.length < 3) return null;
      const vals = s.map(x => x[1]); const mean = vals.reduce((a, b) => a + b, 0) / vals.length;
      const varc = vals.reduce((a, v) => a + (v - mean) * (v - mean), 0) / vals.length;
      return { min: Math.min(...vals), max: Math.max(...vals), mean, stdev: Math.sqrt(varc), count: vals.length, duration: s[s.length - 1][0] - s[0][0] };
    }
    crossings(pid, low = 0.35, high = 0.55) {
      const s = this.series[pid]; if (!s) return 0; let above = null, n = 0;
      for (const [, v] of s) { if (v > high) { if (above === false) n++; above = true; } else if (v < low) { if (above === true) n++; above = false; } }
      return n;
    }
  }

  function tempStr(c, imperial) { const [v, u] = YH.Units.convert(c, "°C", imperial); return YH.Units.fmt(v, u) + " " + u; }

  function evaluate(col, dtcs, pending, readiness, engine, maintenance, hasHistory, imperial) {
    const f = []; const disp = engDisp(engine); const twoBank = engTwoBanks(engine);
    const F = (sev, title, detail, action, good) => f.push({ severity: sev, severity_label: SEV_LABEL[sev], title, detail, action, good: !!good });
    const pct = v => (v >= 0 ? "+" : "") + v.toFixed(1) + "%";

    const coolant = col.stat(0x05); const warm = (coolant ? coolant.max : 90) >= 80;
    if (coolant) {
      if (coolant.max >= 108) F(SEVERE, "Engine is overheating", "Coolant reached " + tempStr(coolant.max, imperial) + ".", "Stop and let it cool. Check coolant level, radiator fan, thermostat, radiator flow and water pump. Don't open the radiator cap while hot.");
      else if (coolant.max >= 100) F(MODERATE, "Engine is running hot", "Coolant reached " + tempStr(coolant.max, imperial) + " - normal is roughly 80-95 °C.", "Check coolant level and fan operation; flush the cooling system if old; test the thermostat.");
      else if (coolant.max < 80) F(INFO, "Engine was not fully warmed up", "Coolant only reached " + tempStr(coolant.max, imperial) + ", so fuel-trim and O2 results below may be unreliable.", "Re-run after a 10-15 minute drive. If it never passes ~71 °C on a long drive, suspect a stuck-open thermostat.");
      else F(INFO, "Coolant temperature is normal", "Peaked at " + tempStr(coolant.max, imperial) + ".", "Nothing to do.", true);
    }
    const ltft = col.stat(0x07);
    if (warm && ltft) {
      const m = ltft.mean, a = Math.abs(m);
      if (a >= 5) { const sev = a >= 20 ? SEVERE : (a >= 10 ? MODERATE : MINOR);
        if (m > 0) F(sev, "Long-term fuel trim is high (" + pct(m) + ")", "The ECU is adding extra fuel to compensate for a lean condition.", "Look for intake/vacuum leaks (cracked intake boot, PCV and vacuum hoses), a dirty air flow meter, low fuel pressure or an exhaust leak before the O2 sensor.");
        else F(sev, "Long-term fuel trim is low (" + pct(m) + ")", "The ECU is removing fuel to compensate for a rich condition.", "Check for a clogged air filter, leaking injector, stuck-open EVAP purge valve, high fuel pressure, or a failing O2 sensor.");
      } else F(INFO, "Long-term fuel trim is healthy (" + pct(m) + ")", "The fuel mixture is well matched to airflow.", "Nothing to do.", true);
    }
    const stft = col.stat(0x06);
    if (warm && stft && Math.abs(stft.mean) >= 10) F(MINOR, "Short-term fuel trim is pegged (" + pct(stft.mean) + ")", "The ECU is working hard right now to correct the mixture.", "Treat it like the long-term trim finding above.");
    if (warm && twoBank) { const l1 = col.stat(0x07), l2 = col.stat(0x09); if (l1 && l2 && Math.abs(l1.mean - l2.mean) > 8) F(MODERATE, "The two cylinder banks disagree", "Bank 1 trim " + pct(l1.mean) + " vs bank 2 trim " + pct(l2.mean) + ".", "A problem on just one side: check that bank's vacuum lines, injectors, plugs and O2 sensor."); }
    const o2 = col.stat(0x14);
    if (warm && o2) {
      const rng = o2.max - o2.min, cross = col.crossings(0x14);
      if (o2.max < 0.3) F(MODERATE, "Upstream O2 sensor is stuck low", "Never rose above " + o2.max.toFixed(2) + " V - reads lean the whole time.", "Check for a real lean condition (vacuum leak, fuel pressure) first; then the sensor and wiring.");
      else if (o2.min > 0.6) F(MODERATE, "Upstream O2 sensor is stuck high", "Never dropped below " + o2.min.toFixed(2) + " V - reads rich the whole time.", "Check for a real rich condition (injectors, purge valve, fuel pressure); then the sensor.");
      else if (rng < 0.4 || (cross < 4 && o2.duration >= 30)) F(MINOR, "Upstream O2 sensor looks sluggish", "Voltage swing was only " + rng.toFixed(2) + " V with " + cross + " crossings.", "Typical of an aged sensor (80k-100k+ miles). This samples a few times a second, so confirm with a longer data log before buying parts, then fit an OEM-quality (Denso/NTK) sensor.");
      else F(INFO, "Upstream O2 sensor is switching normally", "Swung " + o2.min.toFixed(2) + "-" + o2.max.toFixed(2) + " V.", "Nothing to do.", true);
      const rear = col.stat(0x15);
      if (rear) { const rc = col.crossings(0x15); if (rear.max - rear.min > 0.5 && cross >= 4 && rc >= Math.max(4, Math.floor(cross * 0.6))) F(MODERATE, "Downstream O2 sensor mirrors the upstream one", "The rear sensor should be steadier. This suggests the catalytic converter is no longer storing oxygen well.", "Rule out exhaust leaks and misfires; if it persists, expect a P0420 and plan on a cat."); }
    }
    if (col.voltage.length) {
      const v = col.voltage.reduce((a, b) => a + b, 0) / col.voltage.length, vs = v.toFixed(1) + " V";
      if (v < 12.0) F(SEVERE, "Battery is discharging while running (" + vs + ")", "The charging system is not keeping up.", "Test the alternator and check the drive belt, battery terminals and ground/charging cables.");
      else if (v < 13.0) F(MODERATE, "Charging voltage is low (" + vs + ")", "A healthy system reads about 13.5-14.7 V running.", "Load-test the battery, test alternator output, clean/tighten terminals and grounds.");
      else if (v > 15.0) F(SEVERE, "Charging voltage is too high (" + vs + ")", "Overcharging can boil the battery and damage electronics.", "Test the alternator voltage regulator and the battery sense wiring.");
      else F(INFO, "Charging system looks healthy (" + vs + ")", "Measured at the OBD port with the engine running.", "Nothing to do.", true);
    }
    const rpm = col.stat(0x0C);
    if (rpm) {
      if (rpm.mean > 1500) F(INFO, "Engine was above idle during the test", "Average " + Math.round(rpm.mean) + " rpm, so idle-quality checks were skipped.", "For the best result run the test parked, warm, A/C and accessories off.");
      else if (warm) {
        if (rpm.mean > 1000) F(MODERATE, "Idle speed is high (" + Math.round(rpm.mean) + " rpm)", "A warm idle should be roughly 600-850 rpm.", "Check for vacuum leaks and a cracked intake boot, clean the throttle body/idle passages, and check the idle control valve and throttle cable slack.");
        else if (rpm.mean < 550) F(MODERATE, "Idle speed is low (" + Math.round(rpm.mean) + " rpm)", "The engine may stall at stops.", "Clean the throttle body and idle air passages and check the idle control valve.");
        else if (rpm.stdev > 80) F(MODERATE, "Idle is unstable (\u00b1" + Math.round(rpm.stdev) + " rpm)", "RPM wandered more than a smooth-running engine should.", "Check for vacuum leaks, a dirty throttle body, worn plugs/wires and misfires.");
        else F(INFO, "Idle is steady (" + Math.round(rpm.mean) + " rpm)", "Speed and stability look good.", "Nothing to do.", true);
        const maf = col.stat(0x10);
        if (maf && rpm.mean < 1500) { const ratio = maf.mean / disp;
          if (ratio < 0.5) F(MINOR, "Idle airflow is lower than expected (" + maf.mean.toFixed(1) + " g/s)", "Rule of thumb: ~1 g/s per litre (about " + disp.toFixed(1) + " g/s for this engine).", "Check for a dirty air flow meter, a clogged air filter or an intake restriction.");
          else if (ratio > 2.2) F(MINOR, "Idle airflow is higher than expected (" + maf.mean.toFixed(1) + " g/s)", "Extra air at idle usually means unmetered or leaking air, or a high idle.", "Look for vacuum leaks and check the idle control valve.");
        }
      }
    }
    const iat = col.stat(0x0F);
    if (iat && (iat.min <= -39 || iat.max >= 150)) F(MINOR, "Intake air temperature reads out of range", "A reading near -40 °C or very high usually means a disconnected or shorted sensor.", "Check the IAT sensor connector and wiring.");

    for (const code of dtcs) { const i = dtcInfo(code, engine); F(i.severity, code + " - " + i.title, i.causes[0] || "", i.fixes[0] || ""); }
    for (const code of pending) { if (dtcs.includes(code)) continue; const i = dtcInfo(code, engine); F(Math.min(i.severity, MODERATE), "Pending: " + code + " - " + i.title, "Detected but not yet confirmed. " + (i.causes[0] || ""), i.fixes[0] || ""); }
    if (readiness) { const inc = readiness.monitors.filter(m => m.supported && !m.complete).map(m => m.name); if (inc.length) F(INFO, inc.length + " emissions monitor(s) not ready", inc.join(", "), "Normal after clearing codes or disconnecting the battery. A mix of city and highway driving completes them; needed before an emissions test."); }
    for (const m of maintenance) if (m.state === "overdue") F(MINOR, "Overdue: " + m.name, m.note, "Do this service and log it in the Garage tab.");
    if (!hasHistory) F(INFO, "No service history logged yet", "Maintenance reminders need a starting point.", "In the Garage tab set the odometer and mark the services you know have been done.");

    const score = Math.max(0, 100 - f.filter(x => !x.good).reduce((a, x) => a + SEV_PENALTY[x.severity], 0));
    f.sort((a, b) => (a.good === b.good ? b.severity - a.severity : (a.good ? 1 : -1)));
    return { score, findings: f, warmed_up: warm, sample_count: col.totalSamples };
  }

  YH.ENGINES = ENGINES; YH.engDisp = engDisp; YH.engBelt = engBelt; YH.engTwoBanks = engTwoBanks;
  YH.maintenanceStatus = maintenanceStatus; YH.knownIssues = knownIssues; YH.TIPS = TIPS;
  YH.dtcInfo = dtcInfo; YH.SEV_LABEL = SEV_LABEL;
  YH.Health = { DiagCollector, evaluate };
})(window.YH);
