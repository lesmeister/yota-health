import Foundation

struct MaintenanceItem: Identifiable {
    let id: String
    let name: String
    let miles: Int?
    let months: Int?
    let note: String
    let applies: (EngineType) -> Bool
}

enum DueState: Int {
    case overdue = 0
    case soon = 1
    case ok = 2
    case unknown = 3
}

struct MaintenanceStatus: Identifiable {
    var id: String { item.id }
    let item: MaintenanceItem
    let last: ServiceRecord?
    let milesLeft: Int?
    let monthsLeft: Int?
    let state: DueState
}

enum MaintenanceCatalog {
    // Conservative intervals for 20-30 year old trucks. Always defer to your owner's manual / Toyota FSM.
    static let items: [MaintenanceItem] = [
        MaintenanceItem(id: "oil", name: "Engine oil & filter", miles: 5000, months: 6,
                        note: "Check the level every fuel stop - high-mileage engines burn some oil.",
                        applies: { _ in true }),
        MaintenanceItem(id: "rotate", name: "Rotate tires, check pressure & tread", miles: 5000, months: 6,
                        note: "Uneven wear points to worn steering/suspension parts or bad alignment.",
                        applies: { _ in true }),
        MaintenanceItem(id: "air", name: "Engine air filter", miles: 30000, months: 24,
                        note: "A clogged filter hurts power and can skew fuel trims.",
                        applies: { _ in true }),
        MaintenanceItem(id: "plugs", name: "Spark plugs", miles: 60000, months: nil,
                        note: "Use the exact OEM-spec plug (NGK/Denso). Inspect wires/cap/rotor at the same time where fitted.",
                        applies: { _ in true }),
        MaintenanceItem(id: "coolant", name: "Coolant drain & fill", miles: 30000, months: 36,
                        note: "Replace upper/lower hoses and thermostat when it's due - rubber this age fails without warning.",
                        applies: { _ in true }),
        MaintenanceItem(id: "atf", name: "Automatic transmission fluid", miles: 30000, months: 36,
                        note: "Drain & fill (not a pressure flush on neglected units). Skip if you have a manual.",
                        applies: { _ in true }),
        MaintenanceItem(id: "diff", name: "Differential & transfer case fluid", miles: 30000, months: 36,
                        note: "Front and rear differentials; transfer case on 4WD trucks.",
                        applies: { _ in true }),
        MaintenanceItem(id: "brakefluid", name: "Brake fluid flush", miles: nil, months: 24,
                        note: "Brake fluid absorbs moisture and corrodes calipers and ABS parts.",
                        applies: { _ in true }),
        MaintenanceItem(id: "brakes", name: "Brake pads/rotors/lines inspection", miles: 15000, months: 12,
                        note: "Look closely at steel brake lines for rust, especially in salted regions.",
                        applies: { _ in true }),
        MaintenanceItem(id: "timingbelt", name: "Timing belt + tensioner + water pump", miles: 90000, months: 108,
                        note: "5VZ-FE only. A failed belt can wreck the engine - do not stretch this one.",
                        applies: { $0.hasTimingBelt }),
        MaintenanceItem(id: "belts", name: "Drive belts & hoses inspection", miles: 30000, months: 12,
                        note: "Look for cracks, glazing, soft or swollen hoses.",
                        applies: { _ in true }),
        MaintenanceItem(id: "pcv", name: "PCV valve & hoses", miles: 60000, months: nil,
                        note: "A stuck PCV or cracked hose causes oil leaks and lean codes (P0171/P0174).",
                        applies: { _ in true }),
        MaintenanceItem(id: "throttle", name: "Clean throttle body / idle air passages", miles: 60000, months: nil,
                        note: "Carbon build-up causes rough or hunting idle. Use throttle-body cleaner, never on a hot engine.",
                        applies: { _ in true }),
        MaintenanceItem(id: "o2", name: "Upstream O2 sensor(s)", miles: 100000, months: nil,
                        note: "Narrowband sensors get lazy with age. Replace if the Health Check shows sluggish switching.",
                        applies: { _ in true }),
        MaintenanceItem(id: "battery", name: "Battery load test / replacement", miles: nil, months: 48,
                        note: "Test every year after year 3. Clean terminals and check the ground straps.",
                        applies: { _ in true }),
        MaintenanceItem(id: "steering", name: "Ball joints, tie rods, CV boots, steering play", miles: 30000, months: 12,
                        note: "Torn CV boots and loose tie rods are cheap to fix early and expensive later.",
                        applies: { _ in true }),
        MaintenanceItem(id: "frame", name: "Frame & undercarriage rust inspection", miles: nil, months: 12,
                        note: "Tap the frame with a hammer near the rear leaf-spring hangers and cross-members. Flaking or soft metal = get it checked.",
                        applies: { _ in true })
    ]

    static func statuses(for v: VehicleProfile, records: [ServiceRecord], now: Date = Date()) -> [MaintenanceStatus] {
        var out: [MaintenanceStatus] = []
        for item in items where item.applies(v.engine) {
            let last = records
                .filter { $0.vehicleID == v.id && $0.itemID == item.id }
                .max { $0.date < $1.date }

            guard let last else {
                out.append(MaintenanceStatus(item: item, last: nil, milesLeft: nil, monthsLeft: nil, state: .unknown))
                continue
            }

            var milesLeft: Int? = nil
            if let m = item.miles {
                milesLeft = m - max(0, v.odometer - last.odometer)
            }
            var monthsLeft: Int? = nil
            if let mo = item.months {
                let elapsed = Calendar.current.dateComponents([.month], from: last.date, to: now).month ?? 0
                monthsLeft = mo - elapsed
            }

            var state: DueState = .ok
            if (milesLeft ?? 1) <= 0 || (monthsLeft ?? 1) <= 0 {
                state = .overdue
            } else {
                if let left = milesLeft, let total = item.miles, left <= total / 10 { state = .soon }
                if let left = monthsLeft, left <= 1 { state = .soon }
            }
            out.append(MaintenanceStatus(item: item, last: last, milesLeft: milesLeft, monthsLeft: monthsLeft, state: state))
        }
        return out.sorted { $0.state.rawValue < $1.state.rawValue }
    }
}

enum KnownIssues {
    struct Issue: Identifiable {
        let id = UUID()
        let title: String
        let detail: String
    }

    static func items(for v: VehicleProfile) -> [Issue] {
        var list: [Issue] = [
            Issue(title: "Frame rust",
                  detail: "These generations of Tacoma and 4Runner are well known for frame rust. Toyota ran frame service campaigns on some of these years, so ask a Toyota dealer whether your VIN is covered. Inspect the frame yearly and consider undercoating."),
            Issue(title: "Cracked intake air-duct boot",
                  detail: "The rubber duct between the air flow meter and throttle body cracks with age and leaks unmetered air. Symptoms: lean codes (P0171/P0174), rough idle, high idle. Flex it by hand and look for splits on the underside."),
            Issue(title: "Aged vacuum hoses and PCV hoses",
                  detail: "Brittle rubber is the most common root cause of lean codes and idle problems on 20+ year old Toyotas. Replace suspect hoses rather than patching them."),
            Issue(title: "Original-age O2 sensors and catalytic converter",
                  detail: "If the sensors are original they are well past their service life. Rule out sensors and exhaust leaks before blaming the catalytic converter (P0420).")
        ]
        if v.engine == .vz34 {
            list.append(Issue(title: "5VZ-FE: timing belt interval",
                              detail: "The 3.4L V6 uses a timing belt. Replace belt, tensioner, idler and water pump together on schedule - if you don't have proof it was done, assume it wasn't."))
            list.append(Issue(title: "5VZ-FE: EGR passage carbon",
                              detail: "Clogged EGR passages commonly trigger P0401 on this engine. Cleaning the passages is often enough - replace the valve only if it tests bad."))
        } else {
            list.append(Issue(title: "Idle air control & throttle body deposits",
                              detail: "A gummed-up throttle body or idle circuit causes surging, stalling when cold, or a hunting idle. Clean before replacing parts."))
        }
        return list
    }

    static let generalTips: [String] = [
        "Let the engine warm up with gentle driving before heavy throttle - skip long idling.",
        "Frequent short trips never fully warm the engine and build up moisture and sludge. Take a longer drive regularly.",
        "Check oil and coolant levels monthly. A slow drop is an early warning of leaks or burning.",
        "Don't ignore a flashing check-engine light - misfires can destroy the catalytic converter quickly.",
        "Fix small leaks and codes early; neglected lean/rich conditions wear out O2 sensors and the catalyst.",
        "Keep tires inflated and aligned; it protects the drivetrain and improves mileage.",
        "Use quality fuel and replace the fuel filter / inspect fuel lines if you see stumbling or hard starts.",
        "Wash the undercarriage after winter salt exposure and touch up rust early."
    ]
}
