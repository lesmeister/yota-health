import Foundation

// MARK: - Data collected during a Health Check

struct DiagStat {
    var min: Double
    var max: Double
    var mean: Double
    var stdev: Double
    var count: Int
    var duration: TimeInterval
}

final class DiagCollector {
    private(set) var series: [UInt8: [(t: TimeInterval, v: Double)]] = [:]
    var voltage: [Double] = []
    private let start = Date()

    func add(_ pid: UInt8, _ v: Double) {
        series[pid, default: []].append((Date().timeIntervalSince(start), v))
    }

    var totalSamples: Int { series.values.reduce(0) { $0 + $1.count } }

    func stat(_ pid: UInt8) -> DiagStat? {
        guard let s = series[pid], s.count >= 3 else { return nil }
        let vals = s.map { $0.v }
        let mean = vals.reduce(0, +) / Double(vals.count)
        let variance = vals.map { ($0 - mean) * ($0 - mean) }.reduce(0, +) / Double(vals.count)
        let dur = (s.last?.t ?? 0) - (s.first?.t ?? 0)
        return DiagStat(min: vals.min() ?? 0, max: vals.max() ?? 0, mean: mean, stdev: variance.squareRoot(), count: vals.count, duration: dur)
    }

    /// Number of times a signal crosses the middle band (with hysteresis) - used for O2 sensor switching.
    func crossings(_ pid: UInt8, low: Double = 0.35, high: Double = 0.55) -> Int {
        guard let s = series[pid] else { return 0 }
        var above: Bool? = nil
        var n = 0
        for (_, v) in s {
            if v > high {
                if above == false { n += 1 }
                above = true
            } else if v < low {
                if above == true { n += 1 }
                above = false
            }
        }
        return n
    }
}

// MARK: - Report

struct HealthFinding: Identifiable {
    let id = UUID()
    let severity: Severity
    let title: String
    let detail: String
    let action: String
    var good = false
}

struct HealthReport {
    var score: Int
    var findings: [HealthFinding]
    var warmedUp: Bool
    var date = Date()
    var sampleCount: Int
}

// MARK: - Rules

enum HealthEngine {
    static func evaluate(collector c: DiagCollector,
                         dtcs: [String],
                         pending: [String],
                         readiness: ReadinessStatus?,
                         vehicle: VehicleProfile?,
                         maintenance: [MaintenanceStatus],
                         hasServiceHistory: Bool,
                         system: UnitSystem) -> HealthReport {
        var f: [HealthFinding] = []
        let displacement = vehicle?.engine.displacement ?? 2.7
        let isV6 = vehicle?.engine.isV6 ?? false

        func temp(_ celsius: Double) -> String { Units.string(celsius, unit: "°C", system: system) }
        func pct(_ v: Double) -> String { String(format: "%+.1f%%", v) }

        // Warm-up / coolant
        let coolant = c.stat(0x05)
        let warm = (coolant?.max ?? 90) >= 80
        if let cool = coolant {
            if cool.max >= 108 {
                f.append(HealthFinding(severity: .severe, title: "Engine is overheating",
                                       detail: "Coolant reached \(temp(cool.max)).",
                                       action: "Stop and let it cool. Check coolant level, radiator fan operation, thermostat, radiator flow and water pump. Don't open the radiator cap while hot."))
            } else if cool.max >= 100 {
                f.append(HealthFinding(severity: .moderate, title: "Engine is running hot",
                                       detail: "Coolant reached \(temp(cool.max)) at idle - normal is roughly 80-95 \u{00B0}C (176-203 \u{00B0}F).",
                                       action: "Check coolant level and radiator fan operation; flush the cooling system if it is old; test the thermostat."))
            } else if cool.max < 80 {
                f.append(HealthFinding(severity: .info, title: "Engine was not fully warmed up",
                                       detail: "Coolant only reached \(temp(cool.max)), so fuel-trim and O2 results below may not be reliable.",
                                       action: "Re-run after a 10-15 minute drive. If the truck never gets past about 160 \u{00B0}F (71 \u{00B0}C) on a long drive, suspect a stuck-open thermostat."))
            } else {
                f.append(HealthFinding(severity: .info, title: "Coolant temperature is normal",
                                       detail: "Peaked at \(temp(cool.max)).", action: "Nothing to do.", good: true))
            }
        }

        // Fuel trims (only valid when warm / closed loop)
        if warm, let ltft = c.stat(0x07) {
            let m = ltft.mean
            let a = abs(m)
            if a >= 5 {
                let sev: Severity = a >= 20 ? .severe : (a >= 10 ? .moderate : .minor)
                if m > 0 {
                    f.append(HealthFinding(severity: sev, title: "Long-term fuel trim is high (\(pct(m)))",
                                           detail: "The ECU is adding extra fuel to compensate for a lean condition.",
                                           action: "Look for intake/vacuum leaks (cracked intake boot, PCV and vacuum hoses), a dirty air flow meter, low fuel pressure or an exhaust leak before the O2 sensor."))
                } else {
                    f.append(HealthFinding(severity: sev, title: "Long-term fuel trim is low (\(pct(m)))",
                                           detail: "The ECU is removing fuel to compensate for a rich condition.",
                                           action: "Check for a clogged air filter, leaking injector, stuck-open EVAP purge valve, high fuel pressure, or a failing O2 sensor."))
                }
            } else {
                f.append(HealthFinding(severity: .info, title: "Long-term fuel trim is healthy (\(pct(m)))",
                                       detail: "The fuel mixture is well matched to airflow.", action: "Nothing to do.", good: true))
            }
        }
        if warm, let stft = c.stat(0x06), abs(stft.mean) >= 10 {
            f.append(HealthFinding(severity: .minor, title: "Short-term fuel trim is pegged (\(pct(stft.mean)))",
                                   detail: "The ECU is working hard right now to correct the mixture.",
                                   action: "Treat it like the long-term trim finding above."))
        }
        if warm, isV6, let l1 = c.stat(0x07), let l2 = c.stat(0x09), abs(l1.mean - l2.mean) > 8 {
            f.append(HealthFinding(severity: .moderate, title: "The two cylinder banks disagree",
                                   detail: "Bank 1 trim \(pct(l1.mean)) vs bank 2 trim \(pct(l2.mean)).",
                                   action: "A problem on just one side: check that bank's vacuum lines, injectors, spark plugs and O2 sensor."))
        }

        // Upstream O2 sensor
        if warm, let o2 = c.stat(0x14) {
            let range = o2.max - o2.min
            let cross = c.crossings(0x14)
            if o2.max < 0.3 {
                f.append(HealthFinding(severity: .moderate, title: "Upstream O2 sensor is stuck low",
                                       detail: "Never rose above \(String(format: "%.2f", o2.max)) V - reads lean the whole time.",
                                       action: "Check for a real lean condition (vacuum leak, fuel pressure) first; then check the sensor and wiring."))
            } else if o2.min > 0.6 {
                f.append(HealthFinding(severity: .moderate, title: "Upstream O2 sensor is stuck high",
                                       detail: "Never dropped below \(String(format: "%.2f", o2.min)) V - reads rich the whole time.",
                                       action: "Check for a real rich condition (injectors, purge valve, fuel pressure); then check the sensor."))
            } else if range < 0.4 || (cross < 4 && o2.duration >= 30) {
                f.append(HealthFinding(severity: .minor, title: "Upstream O2 sensor looks sluggish",
                                       detail: "Voltage swing was only \(String(format: "%.2f", range)) V with \(cross) crossings.",
                                       action: "Typical of an aged sensor (80k-100k+ miles). This test samples a few times per second, so confirm with a longer data log before buying parts - then replace with an OEM-quality (Denso/NTK) sensor."))
            } else {
                f.append(HealthFinding(severity: .info, title: "Upstream O2 sensor is switching normally",
                                       detail: "Swung \(String(format: "%.2f", o2.min))-\(String(format: "%.2f", o2.max)) V.", action: "Nothing to do.", good: true))
            }

            if let rear = c.stat(0x15) {
                let rearCross = c.crossings(0x15)
                if rear.max - rear.min > 0.5 && cross >= 4 && rearCross >= max(4, Int(Double(cross) * 0.6)) {
                    f.append(HealthFinding(severity: .moderate, title: "Downstream O2 sensor mirrors the upstream one",
                                           detail: "The rear sensor should be steadier. This pattern suggests the catalytic converter is no longer storing oxygen well.",
                                           action: "Rule out exhaust leaks and misfires; if the pattern persists, expect a P0420 and plan on a catalytic converter."))
                }
            }
        }

        // Charging system
        if !c.voltage.isEmpty {
            let v = c.voltage.reduce(0, +) / Double(c.voltage.count)
            let vs = String(format: "%.1f V", v)
            if v < 12.0 {
                f.append(HealthFinding(severity: .severe, title: "Battery is discharging while running (\(vs))",
                                       detail: "The charging system is not keeping up.",
                                       action: "Test the alternator and check the drive belt, battery terminals and the main ground and charging cables."))
            } else if v < 13.0 {
                f.append(HealthFinding(severity: .moderate, title: "Charging voltage is low (\(vs))",
                                       detail: "A healthy system reads about 13.5-14.7 V with the engine running.",
                                       action: "Load-test the battery, test the alternator output, and clean/tighten battery terminals and grounds."))
            } else if v > 15.0 {
                f.append(HealthFinding(severity: .severe, title: "Charging voltage is too high (\(vs))",
                                       detail: "Overcharging can boil the battery and damage electronics.",
                                       action: "Test the alternator voltage regulator and the battery sense wiring."))
            } else {
                f.append(HealthFinding(severity: .info, title: "Charging system looks healthy (\(vs))",
                                       detail: "Measured at the OBD port with the engine running.", action: "Nothing to do.", good: true))
            }
        }

        // Idle quality
        if let rpm = c.stat(0x0C) {
            if rpm.mean > 1500 {
                f.append(HealthFinding(severity: .info, title: "Engine was above idle during the test",
                                       detail: "Average \(Int(rpm.mean)) rpm, so idle-quality checks were skipped.",
                                       action: "For the best result run the test parked, engine warm, A/C and accessories off."))
            } else if warm {
                if rpm.mean > 1000 {
                    f.append(HealthFinding(severity: .moderate, title: "Idle speed is high (\(Int(rpm.mean)) rpm)",
                                           detail: "A warm idle should be roughly 600-850 rpm.",
                                           action: "Check for vacuum leaks and a cracked intake boot, clean the throttle body/idle passages, and check the idle control valve and throttle cable slack."))
                } else if rpm.mean < 550 {
                    f.append(HealthFinding(severity: .moderate, title: "Idle speed is low (\(Int(rpm.mean)) rpm)",
                                           detail: "The engine may stall at stops.",
                                           action: "Clean the throttle body and idle air passages and check the idle control valve."))
                } else if rpm.stdev > 80 {
                    f.append(HealthFinding(severity: .moderate, title: "Idle is unstable (\u{00B1}\(Int(rpm.stdev)) rpm)",
                                           detail: "RPM wandered more than a smooth-running engine should.",
                                           action: "Check for vacuum leaks, a dirty throttle body, worn plugs/wires and misfires."))
                } else {
                    f.append(HealthFinding(severity: .info, title: "Idle is steady (\(Int(rpm.mean)) rpm)",
                                           detail: "Speed and stability look good.", action: "Nothing to do.", good: true))
                }

                if let maf = c.stat(0x10), rpm.mean < 1500 {
                    let ratio = maf.mean / displacement
                    if ratio < 0.5 {
                        f.append(HealthFinding(severity: .minor, title: "Idle airflow is lower than expected (\(String(format: "%.1f", maf.mean)) g/s)",
                                               detail: "Rule of thumb: roughly 1 g/s per litre of displacement at warm idle (about \(String(format: "%.1f", displacement)) g/s for this engine).",
                                               action: "Check for a dirty air flow meter, a clogged air filter or an intake restriction."))
                    } else if ratio > 2.2 {
                        f.append(HealthFinding(severity: .minor, title: "Idle airflow is higher than expected (\(String(format: "%.1f", maf.mean)) g/s)",
                                               detail: "Extra air at idle usually means unmetered or leaking air, or a high idle.",
                                               action: "Look for vacuum leaks and check the idle control valve."))
                    }
                }
            }
        }

        // Sensor sanity
        if let iat = c.stat(0x0F), iat.min <= -39 || iat.max >= 150 {
            f.append(HealthFinding(severity: .minor, title: "Intake air temperature reads out of range",
                                   detail: "A reading near -40 \u{00B0}C or very high usually means a disconnected or shorted sensor.",
                                   action: "Check the IAT sensor connector and wiring."))
        }

        // Trouble codes
        for code in dtcs {
            let i = DTCDatabase.info(for: code, vehicle: vehicle)
            f.append(HealthFinding(severity: i.severity, title: "\(code) - \(i.title)",
                                   detail: i.causes.first ?? "", action: i.fixes.first ?? ""))
        }
        for code in pending where !dtcs.contains(code) {
            let i = DTCDatabase.info(for: code, vehicle: vehicle)
            f.append(HealthFinding(severity: min(i.severity, .moderate), title: "Pending: \(code) - \(i.title)",
                                   detail: "Detected but not yet confirmed. \(i.causes.first ?? "")", action: i.fixes.first ?? ""))
        }

        // Readiness
        if let r = readiness {
            let incomplete = r.monitors.filter { $0.supported && !$0.complete }.map { $0.name }
            if !incomplete.isEmpty {
                f.append(HealthFinding(severity: .info, title: "\(incomplete.count) emissions monitor(s) not ready",
                                       detail: incomplete.joined(separator: ", "),
                                       action: "Normal after clearing codes or disconnecting the battery. A mix of city and highway driving completes them; needed before an emissions test."))
            }
        }

        // Maintenance
        for m in maintenance where m.state == .overdue {
            f.append(HealthFinding(severity: .minor, title: "Overdue: \(m.item.name)",
                                   detail: m.item.note, action: "Do this service and log it in the Garage tab."))
        }
        if !hasServiceHistory {
            f.append(HealthFinding(severity: .info, title: "No service history logged yet",
                                   detail: "Maintenance reminders need a starting point.",
                                   action: "In the Garage tab set the odometer and mark the services you know have been done."))
        }

        let score = max(0, 100 - f.filter { !$0.good }.map { $0.severity.penalty }.reduce(0, +))
        let sorted = f.sorted {
            if $0.good != $1.good { return !$0.good }
            return $0.severity > $1.severity
        }
        return HealthReport(score: score, findings: sorted, warmedUp: warm, sampleCount: c.totalSamples)
    }
}
